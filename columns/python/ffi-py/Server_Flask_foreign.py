# Server.Flask: Flask and waitress, as far as this program uses them.
#
# What is here is binding: calls into Flask, and the translation of a request
# into the three cases `Param` has. What to do with a missing or malformed
# parameter is decided in PureScript.

import math
import re
import signal
import sys
import traceback

from flask import Flask, request, jsonify as flask_jsonify
from werkzeug.exceptions import HTTPException

_endpoint_counter = [0]


def _make_endpoint(prefix, path):
    """A unique endpoint name for a path."""
    _endpoint_counter[0] += 1
    return f"{prefix}_{re.sub(r'[^a-zA-Z0-9]', '_', path)}_{_endpoint_counter[0]}"


class JsonResponse:
    """A value to send, and its status. Made by `jsonify` wherever PureScript
    calls it; turned into a Flask response inside the request."""

    def __init__(self, data, status=200):
        self.data = data
        self.status = status


def _send(result):
    if isinstance(result, JsonResponse):
        return flask_jsonify(_to_json(result.data)), result.status
    return result


def _to_json(val):
    """A PureScript value as JSON: records are dicts, arrays are lists, and
    the scalars are themselves.

    Two things are refused rather than guessed at. A float that is not finite
    is not JSON (`NaN` and `Infinity` are what Python would write, and
    `JSON.parse` rejects both). And an ADT value has no JSON form here: how
    this backend represents one is not something a foreign file may know, so
    the PureScript side must turn it into records and strings first.
    """
    if isinstance(val, dict):
        return {k: _to_json(v) for k, v in val.items()}
    if isinstance(val, list):
        return [_to_json(v) for v in val]
    if isinstance(val, float) and not math.isfinite(val):
        raise ValueError(f"a non-finite number ({val}) reached the JSON encoder")
    if val is None or isinstance(val, (bool, int, float, str)):
        return val
    raise TypeError(f"no JSON form for a {type(val).__name__}; encode it in PureScript first")


def createApp(name):
    def effect():
        app = Flask(name)

        @app.errorhandler(Exception)
        def failed(err):
            if isinstance(err, HTTPException):
                return flask_jsonify({"success": False, "error": err.description}), err.code
            traceback.print_exc()
            return flask_jsonify({"success": False, "error": "the server failed to answer"}), 500

        return app
    return effect


def getImpl(app, path, handler):
    endpoint = _make_endpoint('get', path)
    def effect():
        app.add_url_rule(path, endpoint, lambda: _send(handler()), methods=['GET'])
    return effect


def getWithImpl(app, path, handler):
    endpoint = _make_endpoint('getwith', path)
    def effect():
        app.add_url_rule(path, endpoint, lambda: _send(handler(request)()), methods=['GET'])
    return effect


def postImpl(app, path, handler):
    endpoint = _make_endpoint('post', path)
    def effect():
        app.add_url_rule(path, endpoint, lambda: _send(handler(request)()), methods=['POST'])
    return effect


def jsonify(data):
    return JsonResponse(data)


def jsonifyStatusImpl(status, data):
    return JsonResponse(data, status)


def _body(req):
    """The JSON body as a dict, None if there is no body, or the string
    "malformed" if there is one and it is not a JSON object."""
    if not req.get_data(cache=True):
        return None
    body = req.get_json(silent=True)
    return body if isinstance(body, dict) else "malformed"


def paramNumberImpl(absent, malformed, present, req, key):
    raw = req.args.get(key)
    if raw is None:
        body = _body(req)
        if body == "malformed":
            return malformed("the request body is not a JSON object")
        raw = None if body is None else body.get(key)
    if raw is None:
        return absent
    if isinstance(raw, bool):
        return malformed(f"{key} must be a number, not {raw!r}")
    try:
        return present(float(raw))
    except (TypeError, ValueError):
        return malformed(f"{key} must be a number, not {raw!r}")


def bodyIntArrayImpl(absent, malformed, present, req, key):
    body = _body(req)
    if body == "malformed":
        return malformed("the request body is not a JSON object")
    raw = None if body is None else body.get(key)
    if raw is None:
        return absent
    if not isinstance(raw, list):
        return malformed(f"{key} must be an array of whole numbers")
    out = []
    for x in raw:
        whole = isinstance(x, int) or (isinstance(x, float) and x.is_integer())
        if isinstance(x, bool) or not whole:
            return malformed(f"{key} must be an array of whole numbers, and {x!r} is not one")
        out.append(int(x))
    return present(out)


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
