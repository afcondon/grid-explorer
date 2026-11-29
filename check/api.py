# The API over HTTP, as a browser meets it.
#
#   .venv/bin/python check/api.py        (after `make`; or `make check-api`)
#
# `native/compare.py` calls the generated modules in-process, so it sees
# nothing of the HTTP layer. This starts the API on a spare port and checks:
#
#   1. every endpoint answers strict JSON (no NaN, no Infinity) at several
#      load factors;
#   2. a request the API should refuse is refused: a 4xx, a JSON body with
#      `success: false` and a reason, and never a solve at a default;
#   3. a duplicate initial failure is counted once;
#   4. requests in flight together do not change each other's answers.

import json
import os
import socket
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
failures = 0


def check(name, ok, detail=""):
    global failures
    print(f"{'PASS' if ok else 'FAIL'}  {name}" + (f"  ({detail})" if detail else ""))
    if not ok:
        failures += 1


def spare_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def no_constants(token):
    raise ValueError(f"{token} is not JSON")


port = spare_port()
base = f"http://127.0.0.1:{port}"


def call(path, body=None, raw=None):
    """(status, parsed strict JSON or None, text)."""
    data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
    req = urllib.request.Request(base + path, data=data,
                                 headers={"Content-Type": "application/json"} if data else {})
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            status, text = r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        status, text = e.code, e.read().decode()
    try:
        return status, json.loads(text, parse_constant=no_constants), text
    except ValueError:
        return status, None, text


api = subprocess.Popen(
    [os.path.join(ROOT, ".venv", "bin", "python"), "columns/python/output-py"],
    cwd=ROOT, env={**os.environ, "GE_API_PORT": str(port)},
    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
)
try:
    for _ in range(240):
        try:
            urllib.request.urlopen(base + "/", timeout=2)
            break
        except OSError:
            time.sleep(0.25)
    else:
        sys.exit("FAIL  the API did not answer within 60 s")

    # 1. strict JSON everywhere
    bad = []
    for lf in (0.5, 0.7, 1.0, 1.2, 2.5):
        for path in ("/api/network", "/api/contingency", "/api/metrics"):
            status, parsed, _ = call(f"{path}?loadFactor={lf}")
            if status != 200 or parsed is None or parsed.get("success") is not True:
                bad.append(f"{path}@{lf}:{status}")
        status, parsed, _ = call("/api/simulate", {"initialFailures": [35], "loadFactor": lf})
        if status != 200 or parsed is None or parsed.get("success") is not True:
            bad.append(f"/api/simulate@{lf}:{status}")
    check("four endpoints at five load factors answer strict JSON", not bad, ", ".join(bad))

    # 2. refusals
    refusals = [
        ("loadFactor=nan", "/api/contingency?loadFactor=nan", None, None),
        ("loadFactor=inf", "/api/network?loadFactor=inf", None, None),
        ("loadFactor=-1", "/api/network?loadFactor=-1", None, None),
        ("loadFactor=x", "/api/metrics?loadFactor=x", None, None),
        ("a body that is not JSON", "/api/simulate", None, b"not json"),
        ("initialFailures not an array", "/api/simulate", {"initialFailures": "abc"}, None),
        ("initialFailures [35.9]", "/api/simulate", {"initialFailures": [35.9]}, None),
        ("a branch that does not exist", "/api/simulate", {"initialFailures": [9999]}, None),
        ("no initialFailures", "/api/simulate", {}, None),
        ("a loadFactor that is a string", "/api/simulate", {"initialFailures": [35], "loadFactor": "x"}, None),
        ("no such route", "/api/nothing", None, None),
    ]
    for name, path, body, raw in refusals:
        status, parsed, text = call(path, body, raw)
        ok = (400 <= status < 500 and parsed is not None and parsed.get("success") is False
              and isinstance(parsed.get("error"), str) and parsed["error"] != "")
        check(f"refused: {name}", ok, f"{status} {text[:70]!r}")

    # 3. duplicates
    _, once, _ = call("/api/simulate", {"initialFailures": [35], "loadFactor": 0.7})
    _, twice, _ = call("/api/simulate", {"initialFailures": [35, 35], "loadFactor": 0.7})
    check("a branch named twice is one failure",
          twice["data"]["totalLinesLost"] == once["data"]["totalLinesLost"] == 3
          and twice["data"]["initialFailures"] == [35],
          f"{twice['data']['initialFailures']} -> {twice['data']['totalLinesLost']} lines")

    # 4. together
    def n1(lf):
        _, parsed, text = call(f"/api/contingency?loadFactor={lf}")
        return text if parsed else None

    serial = n1(0.9)
    _, quiet, _ = call("/api/network?loadFactor=0.5")
    expected_load = quiet["data"]["totalLoadMw"]
    stop = threading.Event()
    wrong = [0, 0]

    def background():
        while not stop.is_set():
            _, parsed, _ = call("/api/network?loadFactor=0.5")
            wrong[1] += 1
            if parsed is None or parsed["data"]["totalLoadMw"] != expected_load:
                wrong[0] += 1

    workers = [threading.Thread(target=background, daemon=True) for _ in range(3)]
    for w in workers:
        w.start()
    under_load = [n1(0.9) for _ in range(3)]
    stop.set()
    for w in workers:
        w.join(timeout=120)
    check("N-1 answers the same with other requests in flight",
          all(a == serial for a in under_load))
    check("and those other requests are answered rightly too",
          wrong[0] == 0 and wrong[1] > 0, f"{wrong[0]} wrong of {wrong[1]}")
finally:
    api.terminate()
    api.wait(timeout=10)

print("\napi check: all passed" if failures == 0 else f"\napi check: {failures} failed")
sys.exit(0 if failures == 0 else 1)
