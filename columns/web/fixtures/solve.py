# The fixture generator's solver: pandapower, through the API's own seam.
#
#   .venv/bin/python columns/web/fixtures/solve.py <requests.json> <answers.json>
#
# Called by generate.mjs, not by hand. Reads a list of questions, each
#   {"key": ..., "loadFactor": 0.7, "openBranches": [...], "shedBuses": [...]}
# or {"key": ..., "loadFactor": 0.7, "network": true}
# and answers every one in one process (pandapower is slow to import, fast
# to solve).
#
# It builds each solve exactly as the API's analysis does
# (`Check.Entry.solveSpecJson`: the dispatch at that load factor, the
# branches out, every load at the shed buses disconnected) and hands it to the
# same foreign call the API uses (`Grid_Pandapower_foreign.solveImpl`). What it
# returns is the protection simulation's `Solution` (devices/INTEGRATION.md,
# section 2): loadings and voltages for the elements pandapower solved, and
# nothing for the rest. It is the adapter INTEGRATION.md sketches, written in
# Python because this is a script, not the API. The API's own adapter, when it
# exists, is the one that counts.

import json
import os
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "columns", "python", "output-py"))

try:
    import Check_Entry as ENTRY  # noqa: E402
    import Grid_Pandapower_foreign as SEAM  # noqa: E402
except ImportError as e:
    sys.exit(f"Generated PureScript not importable ({e}); run `make api` first")

if len(sys.argv) != 3:
    sys.exit("usage: solve.py <requests.json> <answers.json>")

with open(sys.argv[1], encoding="utf-8") as f:
    questions = json.load(f)

CASE = ENTRY.caseData()
networks = {}


def network(load_factor):
    if load_factor not in networks:
        networks[load_factor] = json.loads(ENTRY.encodeNetwork(ENTRY.network(CASE)(load_factor)()))
    return networks[load_factor]


def solve(load_factor, open_branches, shed_buses):
    base = network(load_factor)
    spec = ENTRY.solveSpecJson(CASE)(load_factor)(list(open_branches))(list(shed_buses))
    result = SEAM.solveImpl(spec)
    if not result["converged"]:
        return {"converged": False}
    line_ids = [b["id"] for b in base["branches"] if b["kind"] == "line"]
    trafo_ids = [b["id"] for b in base["branches"] if b["kind"] == "transformer"]
    bus_ids = [b["id"] for b in base["buses"]]
    branches = [
        {"branch": i, "loadingPercent": float(r["loadingPercent"])}
        for i, r in list(zip(line_ids, result["lines"])) + list(zip(trafo_ids, result["transformers"]))
        if r is not None and i not in open_branches
    ]
    buses = [
        {"bus": i, "voltagePu": float(r["voltagePu"])}
        for i, r in zip(bus_ids, result["buses"])
        if r is not None
    ]
    return {"converged": True, "branches": branches, "buses": buses}


answers = []
for q in questions:
    if q.get("network"):
        answers.append({"key": q["key"], "network": network(q["loadFactor"])})
    else:
        answers.append({"key": q["key"], "result": solve(q["loadFactor"], q["openBranches"], q["shedBuses"])})

with open(sys.argv[2], "w", encoding="utf-8") as f:
    json.dump(answers, f)
