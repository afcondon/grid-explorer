# Server.Flask: Flask and waitress, as far as this program uses them.
#
# What is here is binding: calls into Flask, a request read as text and an
# answer written as text. What a request means and what an answer says are
# decided, and encoded, in PureScript.

import json
import os
import re
import signal
import sys
import traceback

from flask import Flask, Response, abort, redirect, request, send_from_directory
from werkzeug.exceptions import HTTPException, MethodNotAllowed, NotFound
from werkzeug.security import safe_join

_endpoint_counter = [0]


def _make_endpoint(prefix, path):
    """A unique endpoint name for a path."""
    _endpoint_counter[0] += 1
    return f"{prefix}_{re.sub(r'[^a-zA-Z0-9]', '_', path)}_{_endpoint_counter[0]}"


class _Answer:
    """A status and a JSON text, made wherever PureScript calls `respond`
    and turned into a Flask response inside the request."""

    def __init__(self, status, text):
        self.status = status
        self.text = text


def _send(answer):
    return Response(answer.text, status=answer.status, mimetype="application/json")


def createAppImpl(name, max_body_bytes):
    def effect():
        app = Flask(name)
        # Werkzeug refuses a longer body with a 413 when it is read.
        app.config["MAX_CONTENT_LENGTH"] = int(max_body_bytes)

        # Failures Flask answers itself. These are the binding's own words,
        # not an answer of the API's, so they are written here.
        @app.errorhandler(Exception)
        def failed(err):
            if isinstance(err, HTTPException):
                why = (f"the request body is longer than {int(max_body_bytes)} bytes"
                       if err.code == 413 else err.description)
                return Response(json.dumps({"success": False, "error": why}),
                                status=err.code, mimetype="application/json")
            traceback.print_exc()
            return Response(json.dumps({"success": False, "error": "the server failed to answer"}),
                            status=500, mimetype="application/json")

        return app
    return effect


def getImpl(app, path, handler):
    endpoint = _make_endpoint('get', path)
    def effect():
        app.add_url_rule(path, endpoint, lambda: _send(handler(request)()), methods=['GET'])
    return effect


def postImpl(app, path, handler):
    endpoint = _make_endpoint('post', path)
    def effect():
        app.add_url_rule(path, endpoint, lambda: _send(handler(request)()), methods=['POST'])
    return effect


def serveDirectoryImpl(app, directory):
    # Flask's own file serving: `send_from_directory` keeps the path inside
    # the directory, and answers byte ranges (206, 416) and HEAD itself.
    root = os.path.abspath(directory)

    def files(path=""):
        # A path another route takes by another method is that route's 405.
        try:
            app.url_map.bind_to_environ(request.environ).match(request.path, method="POST")
        except MethodNotAllowed:
            pass
        except NotFound:
            pass
        else:
            abort(405)
        full = safe_join(root, path)
        if full is not None and os.path.isdir(full):
            if path != "" and not path.endswith("/"):
                return redirect("/" + path + "/", code=302)
            path = path + "index.html"
        return send_from_directory(root, path)

    def effect():
        if not os.path.isdir(root):
            raise FileNotFoundError(f"GE_STATIC_DIR: no directory {root}")
        app.add_url_rule("/", "static_index", files, methods=["GET"])
        app.add_url_rule("/<path:path>", "static_files", files, methods=["GET"])
    return effect


def respondImpl(status, text):
    return _Answer(int(status), text)


def queryParamImpl(nothing, just, req, key):
    raw = req.args.get(key)
    return nothing if raw is None else just(raw)


def body(req):
    data = req.get_data(cache=True)
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        return ""


def stopOnSignal():
    def stop(signum, _frame):
        print(f"signal {signum}: stopping", flush=True)
        sys.exit(0)

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)


# waitress, not `app.run`: Flask's own server is a development server, and it
# was once started here with debug=True on 0.0.0.0, which puts the Werkzeug
# debugger (a Python console) on the network.
#
# There is nothing to drain on a stop: each request is self-contained and the
# process holds no lock, file or device.
def serveImpl(app, host, port):
    def effect():
        from waitress import serve

        print(f"Serving on http://{host}:{port}", flush=True)
        serve(app, host=host, port=port, threads=4, ident=None)
    return effect
