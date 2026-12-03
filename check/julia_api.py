"""The Julia API against the Python API: the same requests, every field.

    JULIA=julia .venv/bin/python check/julia_api.py [--report]

Starts both APIs on spare ports (Python as `make run` does, Julia from
columns/julia/output-jl), sends each the same requests, and compares the
answers field by field:

- the status, every key, every array's length, every string and boolean,
  and every number that is not a solver's (counts, ids, times, settings),
  exactly: so every verdict, every ranking, every relay's timeline and
  every refusal is the same;
- a number the two solvers computed, to a relative tolerance of REL, with
  an absolute floor of ABS (a millionth of a MW, a percent or a per-unit
  volt) for numbers that are nearly zero, where a relative difference
  means nothing: a line carrying 0.02 MW differs by 6.5e-6 of itself,
  1.4e-7 MW. A number is
  held exactly where the two agree exactly, which is most of them; the
  output says how many were compared which way and the largest difference.

Why REL is 1e-5: the largest difference measured over every request here,
and over the 525 solver calls the scenarios make, is 3.3e-6 of a value
(columns/julia/README.md, "How close"), and it is pandapower's: run with a
tolerance of 1e-13 MVA instead of its default 1e-8, pandapower agrees with
PowerModels to about 1e-11. So REL is three times the worst case seen, and
any difference larger than that is a fault to read, not noise.

`--report` prints the worst differences and does not fail.
"""

import json
import math
import os
import signal
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
JULIA = os.environ.get("JULIA", "julia")
REL = 1e-5
ABS = 1e-6


def spare_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def ask(port, method, path, body=None, timeout=120):
    data = None if body is None else (body if isinstance(body, bytes) else json.dumps(body).encode())
    req = urllib.request.Request(f"http://127.0.0.1:{port}{path}", data=data, method=method,
                                 headers={"Content-Type": "application/json"} if data is not None else {})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()


def wait_for(port, proc, what, limit):
    t0 = time.time()
    while time.time() - t0 < limit:
        if proc.poll() is not None:
            raise SystemExit(f"FAIL  the {what} API exited ({proc.returncode}) before answering")
        try:
            ask(port, "GET", "/", timeout=5)
            return time.time() - t0
        except (urllib.error.URLError, ConnectionError, socket.timeout, TimeoutError):
            time.sleep(0.25)
    raise SystemExit(f"FAIL  the {what} API did not answer within {limit} s")


def requests():
    out = [("GET", "/", None), ("GET", "/api/nothing-here", None), ("GET", "/api/protection", None),
           ("GET", "/api/network?loadFactor=fast", None), ("GET", "/api/contingency?loadFactor=7", None),
           ("POST", "/api/protection", b"{not json"), ("POST", "/api/protection", {"forcedOut": [99]}),
           ("POST", "/api/protection", b"[" + b"0," * 40000 + b"0]"),
           ("POST", "/api/protection", {"forcedOut": [9], "settings": [
               {"machine": "overcurrent-relay", "config": "pick-up-percent", "value": 90}]})]
    for i in range(1, 31):
        out.append(("GET", f"/api/contingency?loadFactor={i / 10:g}", None))
    for lf in (0.1, 0.5, 0.7, 0.9, 1.0, 1.2, 1.5, 2.0, 3.0):
        out.append(("GET", f"/api/network?loadFactor={lf:g}", None))
        out.append(("GET", f"/api/metrics?loadFactor={lf:g}", None))
    out.append(("GET", "/api/network", None))
    for lf, shed in ((0.7, True), (0.7, False), (0.9, True), (1.0, True), (1.0, False), (1.2, True)):
        for b in range(41):
            out.append(("POST", "/api/protection", {"forcedOut": [b], "loadFactor": lf, "underVoltage": shed}))
    for body in (
        {"forcedOut": [], "loadFactor": 1.0},
        {"forcedOut": [9, 39], "loadFactor": 0.7},
        {"forcedOut": [3, 27], "loadFactor": 1.0, "underVoltage": False},
        {"forcedOut": [9], "loadFactor": 0.7, "underVoltage": False,
         "settings": [{"machine": "overcurrent-relay", "config": "reclose-attempts", "value": 0}]},
        {"forcedOut": [27], "loadFactor": 1.0,
         "settings": [{"machine": "overcurrent-relay", "config": "reclose-attempts", "value": 3}]},
        {"forcedOut": [9], "loadFactor": 0.7, "underVoltage": False,
         "settings": [{"device": "oc-39", "config": "trip-delay-ms", "value": 4000}]},
        {"forcedOut": [9], "loadFactor": 0.7, "settings": [
            {"machine": "overcurrent-relay", "config": "trip-delay-ms", "value": 3600000},
            {"machine": "overcurrent-relay", "config": "reclose-attempts", "value": 10}]},
        {"forcedOut": [40], "loadFactor": 1.2},
        {"forcedOut": [33], "loadFactor": 2.0},
    ):
        out.append(("POST", "/api/protection", body))
    return out


def solver_number(path):
    """Is the number at this path one a solver computed? Everything else
    (ids, counts, times, settings, limits, the load factor, set-points) must
    be equal exactly."""
    exact = ("loadFactor", "limits", "time", "due", "index", "id", "bus", "branch", "outage", "Count",
             "count", "Outages", "attempts", "value", "setPointMw", "minPMw", "maxPMw", "ratingMva",
             "baseMva", "loadMw", "loadMvar", "loadLostMw", "generationLostMw", "step", "worstOutage",
             "worstLoadedBranch", "worstVoltageBus", "Degree", "diameter", "busCount", "settings",
             "forcedOut", "machines", "fromBus", "toBus", "devices")
    last = [p for p in path if isinstance(p, str)]
    return not any(k in exact for k in last[-1:]) and not any(k in ("limits", "machines", "settings", "devices") for k in last)


class Diff:
    def __init__(self):
        self.exact = 0
        self.close = 0
        self.worst = (0.0, None, None, None)
        self.worst_abs = (0.0, None, None, None)
        self.wrong = []

    def walk(self, a, b, path):
        if isinstance(a, bool) or isinstance(b, bool) or not (isinstance(a, (int, float)) and isinstance(b, (int, float))):
            if type(a) is not type(b) and not (isinstance(a, (int, float)) and isinstance(b, (int, float))):
                self.wrong.append((path, a, b))
            elif isinstance(a, dict):
                if list(a) != list(b):
                    self.wrong.append((path, sorted(a), sorted(b)))
                else:
                    for k in a:
                        self.walk(a[k], b[k], path + [k])
            elif isinstance(a, list):
                if len(a) != len(b):
                    self.wrong.append((path, f"{len(a)} items", f"{len(b)} items"))
                else:
                    for i, (x, y) in enumerate(zip(a, b)):
                        self.walk(x, y, path + [i])
            elif a != b:
                self.wrong.append((path, a, b))
            return
        if a == b:
            self.exact += 1
            return
        if not solver_number(path):
            self.wrong.append((path, a, b))
            return
        d = abs(a - b)
        rel = d / max(abs(a), abs(b))
        if rel > self.worst[0] and d > ABS:
            self.worst = (rel, path, a, b)
        if d > self.worst_abs[0]:
            self.worst_abs = (d, path, a, b)
        if d <= REL * max(abs(a), abs(b)) + ABS:
            self.close += 1
        else:
            self.wrong.append((path, a, b))


def main():
    report = "--report" in sys.argv[1:]
    py_port, jl_port = spare_port(), spare_port()
    env = dict(os.environ)
    py = subprocess.Popen([os.path.join(ROOT, ".venv/bin/python"), "columns/python/output-py"], cwd=ROOT,
                          env={**env, "GE_API_PORT": str(py_port)}, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    t0 = time.time()
    jl = subprocess.Popen([JULIA, "--project=columns/julia", "columns/julia/main.jl"], cwd=ROOT,
                          env={**env, "GE_API_PORT": str(jl_port)}, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    try:
        wait_for(py_port, py, "Python", 60)
        ready = wait_for(jl_port, jl, "Julia", 300)
        t = time.time()
        ask(jl_port, "GET", "/api/network?loadFactor=0.7")
        first = time.time() - t
        print(f"      the Julia API answered GET / {ready:.1f} s after it was started, "
              f"and its first network {first:.1f} s after that")

        diff = Diff()
        n = 0
        statuses = {}
        tpy = tjl = 0.0
        for method, path, body in requests():
            t = time.time(); sp, bp = ask(py_port, method, path, body); tpy += time.time() - t
            t = time.time(); sj, bj = ask(jl_port, method, path, body); tjl += time.time() - t
            n += 1
            statuses[sp] = statuses.get(sp, 0) + 1
            where = [f"{method} {path}" + (f" {json.dumps(body)[:80]}" if isinstance(body, dict) else "")]
            if sp != sj:
                diff.wrong.append((where + ["status"], sp, sj))
                continue
            try:
                diff.walk(json.loads(bp), json.loads(bj), where)
            except ValueError:
                diff.walk(bp, bj, where)
        print(f"      {n} requests ({', '.join(f'{c} answered {s}' for s, c in sorted(statuses.items()))}), "
              f"{tpy:.1f} s on Python and {tjl:.1f} s on Julia")
        rel, path, a, b = diff.worst
        print(f"      numbers: {diff.exact} equal exactly, {diff.close} within {REL:g} of each other or {ABS:g} apart")
        print(f"      largest relative difference over {ABS:g} apart {rel:.2g}: {a} against {b}, at {' / '.join(map(str, path or []))[:150]}")
        d, path, a, b = diff.worst_abs
        print(f"      largest absolute difference {d:.2g}: {a} against {b}, at {' / '.join(map(str, path or []))[:150]}")
        if report or diff.wrong:
            for p, a, b in diff.wrong[:20]:
                print(f"      DIFFERS  {' / '.join(map(str, p))[:200]}:  python {json.dumps(a)[:80]}  julia {json.dumps(b)[:80]}")
        ok = not diff.wrong
        # The one answer that must differ: which backend it is. Its own route
        # (Grid.Api.backendPath), not among the requests above, so nothing
        # there changes with the backend. Held here field by field, by name:
        # the same keys, and each the backend's own.
        sp, bp = ask(py_port, "GET", "/api/backend")
        sj, bj = ask(jl_port, "GET", "/api/backend")
        own = {"python": {"language": "Python", "compiler": "Pythia", "solver": "pandapower"},
               "julia": {"language": "Julia", "compiler": "Jurist", "solver": "PowerModels.jl"}}
        said = {"python": json.loads(bp) if sp == 200 else None, "julia": json.loads(bj) if sj == 200 else None}
        named = all(said[k] == {"success": True, "data": own[k], "error": ""} for k in own)
        print(("PASS" if named else "FAIL") + "  /api/backend differs as it must, and only by name: "
              + "; ".join(f"{k} {json.dumps(said[k]['data'] if said[k] else None)}" for k in own))
        ok = ok and named
        print(("PASS" if ok else "FAIL") + "  the Julia API gives the Python API's answers: every status, key, string, "
              f"verdict, order and timeline the same, every solver's number within {REL:g}"
              + ("" if ok else f" ({len(diff.wrong)} fields differ)"))
        return 0 if ok or report else 1
    finally:
        py.send_signal(signal.SIGINT)
        jl.terminate()
        for p in (py, jl):
            try:
                p.wait(timeout=15)
            except subprocess.TimeoutExpired:
                p.kill()


if __name__ == "__main__":
    sys.exit(main())
