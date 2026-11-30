# The protection simulation's seam, measured: the figures README.md gives
# under "The protection simulation's seam".
#
#   .venv/bin/python native/seam.py            (after `make api`)
#
# Two tables.
#
#   1. Per solve, `solve` (the full answer) against `flows` (the narrow one
#      the simulation asks for), case30 at 0.7 with line 9 out, median of 40:
#      the answer's size as JSON, copying results out of pandapower (Python),
#      decoding them (PureScript under purepy), `runpp` itself, and the
#      request side (encoding the description in PureScript, writing it into
#      the working network).
#   2. Solves per protection run, over the 41 single-branch disturbances at
#      0.7, 0.8, 0.9, 1.0 and 1.2: the distribution, and how many solves
#      repeat a topology the same run had already solved.
#
# Timings are one machine's, on one run; they move a few percent between
# runs. Read the shape.

import json
import os
import statistics
import sys
import time
from collections import Counter

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, "columns", "python", "output-py"))

import Check_Entry as ENTRY  # noqa: E402
import Grid_Pandapower_foreign as SEAM  # noqa: E402

REPS = 40
CASE_DATA = ENTRY.caseData()
MACHINES = ENTRY.machines(os.path.join(ROOT, "devices", "machines"))()


def per_solve():
    spec = ENTRY.solveSpecJson(CASE_DATA)(0.7)([9])([])
    rows = {"solve": [], "flows": []}
    for _ in range(REPS):
        for kind, call, decode in (("solve", SEAM.solveImpl, ENTRY.decodesSolve),
                                   ("flows", SEAM.flowsImpl, ENTRY.decodesFlows)):
            t = time.perf_counter()
            described = ENTRY.solveSpecJson(CASE_DATA)(0.7)([9])([])
            encode = time.perf_counter() - t
            SEAM.perf_reset()
            answer = call(described)
            write, copy_out, runpp = SEAM.PERF["copy"], SEAM.PERF["marshal"], SEAM.PERF["foreign"]
            t = time.perf_counter()
            ok = decode(answer)
            decoding = time.perf_counter() - t
            assert ok, f"{kind} did not decode"
            rows[kind].append({"chars": len(json.dumps(answer)), "encode": encode, "write": write,
                               "copy": copy_out, "decode": decoding, "runpp": runpp})
    med = {k: {f: statistics.median(r[f] for r in v) for f in v[0]} for k, v in rows.items()}
    ms = lambda x: f"{x * 1000:.2f} ms"
    print(f"per solve, case30 at 0.7 with line 9 out, median of {REPS}")
    print(f"  {'':52} {'solve':>12} {'flows':>12}")
    for label, f, fmt in (("answer, as JSON (characters)", "chars", lambda x: f"{int(x):,}"),
                          ("copying results out of pandapower (Python)", "copy", ms),
                          ("decoding them (PureScript, under purepy)", "decode", ms),
                          ("runpp itself", "runpp", ms),
                          ("building and encoding the description (PureScript)", "encode", ms),
                          ("writing it into the working network", "write", ms)):
        print(f"  {label:52} {fmt(med['solve'][f]):>12} {fmt(med['flows'][f]):>12}")
    return spec


def topology_at_solves(timeline):
    """The (open branches, shed buses) of each solve, from the entries."""
    opened, shed, seen = set(), set(), []
    for e in timeline["entries"]:
        if e["type"] == "branch-opened":
            opened.add(e["branch"])
        elif e["type"] == "branch-closed":
            opened.discard(e["branch"])
        elif e["type"] == "load-shed":
            shed.add(e["bus"])
        elif e["type"] == "power-flow-solved":
            seen.append((frozenset(opened), frozenset(shed)))
    return seen


def per_run():
    solves, repeats, by_lf = [], 0, {}
    for lf in (0.7, 0.8, 0.9, 1.0, 1.2):
        for line in range(41):
            report = json.loads(ENTRY.encodeProtection(
                ENTRY.protection(MACHINES)(CASE_DATA)(json.dumps({"forcedOut": [line], "loadFactor": lf}))()))
            topologies = topology_at_solves(report["timeline"])
            solves.append(len(topologies))
            by_lf.setdefault(lf, []).append(len(topologies))
            repeats += sum(n - 1 for n in Counter(topologies).values())
    print(f"\nsolves per protection run, {len(solves)} runs (41 branches at 0.7, 0.8, 0.9, 1.0, 1.2)")
    print(f"  {sum(solves)} solves; {min(solves)} to {max(solves)} a run, median {statistics.median(solves):g},"
          f" mean {statistics.mean(solves):.2f}")
    for lf, n in by_lf.items():
        print(f"  at {lf}: median {statistics.median(n):g}")
    print(f"  {repeats} solves repeat a topology the same run had already solved")


if __name__ == "__main__":
    per_solve()
    per_run()
