"""How long each API takes to start, and to answer its first requests.

    JULIA=julia .venv/bin/python columns/julia/bench/startup.py [runs]

For the Python column and the Julia column alike: the API is started on a
spare port, and timed until it answers GET / (it has read the case and the
device machines by then), then the first network, N-1 and protection
requests, each the first of its kind, then the same three again. Each run is
a fresh process; the figures are the median of the runs. Read it after
`make julia`, which precompiles the column: a Julia column that has not
been precompiled spends its first start doing that.
"""

import os
import socket
import statistics
import subprocess
import sys
import time
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
JULIA = os.environ.get("JULIA", "julia")
RUNS = int(sys.argv[1]) if len(sys.argv) > 1 else 3
PROTECTION = b'{"forcedOut": [9], "loadFactor": 0.7, "underVoltage": false}'
COMMANDS = {
    "Python": [os.path.join(ROOT, ".venv/bin/python"), "columns/python/output-py"],
    "Julia": [JULIA, "--project=columns/julia", "columns/julia/main.jl"],
}


def spare_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def timed(port, method, path, body=None):
    req = urllib.request.Request(f"http://127.0.0.1:{port}{path}", data=body, method=method,
                                 headers={"Content-Type": "application/json"} if body else {})
    t = time.perf_counter()
    with urllib.request.urlopen(req, timeout=300) as r:
        r.read()
    return time.perf_counter() - t


def run(name):
    port = spare_port()
    t0 = time.perf_counter()
    proc = subprocess.Popen(COMMANDS[name], cwd=ROOT, env={**os.environ, "GE_API_PORT": str(port)},
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        while True:
            if proc.poll() is not None:
                raise SystemExit(f"the {name} API exited")
            try:
                timed(port, "GET", "/")
                break
            except OSError:
                time.sleep(0.05)
        out = {"ready": time.perf_counter() - t0}
        for round_ in ("first", "second"):
            out[f"network ({round_})"] = timed(port, "GET", "/api/network?loadFactor=0.7")
            out[f"N-1 ({round_})"] = timed(port, "GET", "/api/contingency?loadFactor=0.7")
            out[f"protection ({round_})"] = timed(port, "POST", "/api/protection", PROTECTION)
        return out
    finally:
        proc.terminate()
        proc.wait()


def main():
    results = {name: [run(name) for _ in range(RUNS)] for name in COMMANDS}
    keys = list(results["Python"][0])
    print(f"median of {RUNS} fresh starts, seconds")
    print(f"{'':24}" + "".join(f"{n:>10}" for n in results))
    for k in keys:
        print(f"{k:24}" + "".join(f"{statistics.median(r[k] for r in rs):10.3f}" for rs in results.values()))


if __name__ == "__main__":
    main()
