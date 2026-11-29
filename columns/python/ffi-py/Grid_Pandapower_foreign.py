# The seam: pandapower.
#
# Four calls into the library, each taking a JSON description and answering
# JSON (a `Json` on this backend is the native value: None, bool, float, str,
# list, dict; Pythia ADR-0005):
#
#   describeImpl  the elements of a reference case, as the case defines them
#   solveImpl     one AC power flow (`pp.runpp`) at a described operating point
#   flowsImpl     the same, answering only bus voltages and branch loadings
#   sweepImpl     N-1 over described outages (`run_contingency`), in one call
#
# What is here is library calls and the copying of their tables into JSON.
# What a load factor means, what a branch is called, which bus is the slack,
# what counts as energised, what stands in for a missing result, the totals,
# the limits and the verdict are all in PureScript (`Grid.Dispatch`,
# `Grid.Network`, `Grid.Severity`, `Grid.Contingency`). One decision of ours
# is still here and is the seam's contract: a result pandapower reports as
# NaN (a bus with no source has no voltage) crosses as `null`, never as a
# number. Everything numeric crosses as a Python float.
#
# The other thing here is how a solve is kept independent of the ones before
# it (`INDEPENDENCE`, `_work_net`), and the lock that keeps two requests from
# sharing the working network at once.

import copy
import logging
import threading
import time

import numpy as np
import pandapower as pp
import pandapower.networks as pn
from pandapower.contingency.contingency import run_contingency

# Attribution counters, read by native/compare.py.
#
# `foreign` is time inside pandapower: the same library calls the native
# reference makes, so `poly_foreign / native_foreign` is measurable. That
# ratio says whether the seam deformed the computation rather than merely
# costing something to cross.
#
# `seam` is what crossing costs on this side: resetting the working network,
# writing the description into it, and copying results out. Decoding those
# results into PureScript values happens on the other side, and is counted
# there as PureScript time.
PERF = {"foreign": 0.0, "seam": 0.0, "copy": 0.0, "marshal": 0.0, "solves": 0}


def perf_reset():
    PERF.update(foreign=0.0, seam=0.0, copy=0.0, marshal=0.0, solves=0)


_CASES = {
    "case14": pn.case14,
    "case30": pn.case30,
    "case57": pn.case57,
    "case118": pn.case118,
    "case_ieee30": pn.case_ieee30,
}

_BASE_CACHE = {}


def _base_net(case_name):
    if case_name not in _CASES:
        raise ValueError(f"Unknown case: {case_name}. Available: {sorted(_CASES)}")
    if case_name not in _BASE_CACHE:
        net = _CASES[case_name]()
        net.name = case_name
        _BASE_CACHE[case_name] = net
    return copy.deepcopy(_BASE_CACHE[case_name])


# Which columns a `SolveSpec` is allowed to touch. Everything else about the
# network is immutable, and the result tables are outputs, overwritten by the
# next solve.
_MUTABLE = (
    ("line", "in_service"),
    ("trafo", "in_service"),
    ("load", "in_service"),
    ("load", "p_mw"),
    ("load", "q_mvar"),
    ("gen", "p_mw"),
    ("gen", "in_service"),
    ("ext_grid", "in_service"),
)

_WORK_CACHE = {}

# "copy" deep-copies the reference network per solve; "restore" keeps one
# working network and resets the mutable columns before each. Both give the
# guarantee `Grid.Solver` documents: no mutable handle crosses the boundary,
# so solves cannot depend on their order. Copying costs ~5 ms per solve on
# case30, against ~18 ms of power flow. `native/compare.py
# --check-independence` holds the two to the same answers.
INDEPENDENCE = "restore"


def _work_net(case_name):
    """A network with the mutable columns reset to their reference values."""
    if INDEPENDENCE == "copy":
        return _base_net(case_name)

    if case_name not in _WORK_CACHE:
        net = _base_net(case_name)
        baseline = {
            (f, c): getattr(net, f)[c].values.copy()
            for f, c in _MUTABLE
            if c in getattr(net, f).columns
        }
        _WORK_CACHE[case_name] = (net, baseline)

    net, baseline = _WORK_CACHE[case_name]
    for (f, c), values in baseline.items():
        getattr(net, f)[c] = values.copy()
    return net


def _value(x):
    """A finite float, or None. The seam's contract: no NaN crosses."""
    try:
        f = float(x)
    except (TypeError, ValueError):
        return None
    return f if np.isfinite(f) else None


def _values(column):
    return [_value(x) for x in column]


def _index(i):
    return float(int(i))


# --------------------------------------------------------------- describe


_DESCRIBED = {}


def describeImpl(case_name):
    """EffectFn1 Json Json: a case's elements, as the case defines them."""
    with _SOLVE_LOCK:
        if case_name not in _DESCRIBED:
            _DESCRIBED[case_name] = _describe(case_name)
        return copy.deepcopy(_DESCRIBED[case_name])


def _describe(case_name):
    net = _base_net(case_name)

    def opt(frame, column, i):
        return _value(frame.at[i, column]) if column in frame.columns else None

    def name(i):
        raw = net.bus.at[i, "name"] if "name" in net.bus.columns else None
        if raw is None or (isinstance(raw, float) and not np.isfinite(raw)):
            return None
        return str(raw)

    return {
        "name": case_name,
        "baseMva": _value(getattr(net, "sn_mva", 100.0)) or 100.0,
        "buses": [
            {"index": _index(i), "name": name(i), "nominalKv": _value(net.bus.at[i, "vn_kv"])}
            for i in net.bus.index
        ],
        "lines": [
            {
                "index": _index(i),
                "fromBus": _index(net.line.at[i, "from_bus"]),
                "toBus": _index(net.line.at[i, "to_bus"]),
                "maxCurrentKa": opt(net.line, "max_i_ka", i),
                "inService": bool(net.line.at[i, "in_service"]),
            }
            for i in net.line.index
        ],
        "transformers": [
            {
                "index": _index(i),
                "hvBus": _index(net.trafo.at[i, "hv_bus"]),
                "lvBus": _index(net.trafo.at[i, "lv_bus"]),
                "ratedMva": opt(net.trafo, "sn_mva", i),
                "inService": bool(net.trafo.at[i, "in_service"]),
            }
            for i in net.trafo.index
        ],
        "loads": [
            {
                "index": _index(i),
                "bus": _index(net.load.at[i, "bus"]),
                "pMw": _value(net.load.at[i, "p_mw"]),
                "qMvar": _value(net.load.at[i, "q_mvar"]),
                "inService": bool(net.load.at[i, "in_service"]),
            }
            for i in net.load.index
        ],
        "generators": [
            {
                "index": _index(i),
                "bus": _index(net.gen.at[i, "bus"]),
                "pMw": _value(net.gen.at[i, "p_mw"]),
                "minPMw": opt(net.gen, "min_p_mw", i),
                "maxPMw": opt(net.gen, "max_p_mw", i),
                "inService": bool(net.gen.at[i, "in_service"]),
            }
            for i in net.gen.index
        ],
        "externalGrids": [
            {
                "index": _index(i),
                "bus": _index(net.ext_grid.at[i, "bus"]),
                "inService": bool(net.ext_grid.at[i, "in_service"]),
            }
            for i in net.ext_grid.index
        ],
    }


# ---------------------------------------------------------- operating point


def _apply(spec):
    """The working network, set to a described operating point."""
    net = _work_net(spec["caseName"])
    loads = spec["loads"]
    if loads:
        idx = [int(l["index"]) for l in loads]
        net.load.loc[idx, "p_mw"] = [l["pMw"] for l in loads]
        net.load.loc[idx, "q_mvar"] = [l["qMvar"] for l in loads]
        net.load.loc[idx, "in_service"] = [bool(l["inService"]) for l in loads]
    gens = spec["generators"]
    if gens:
        net.gen.loc[[int(g["index"]) for g in gens], "p_mw"] = [g["pMw"] for g in gens]
    for branch in spec["branchesOut"]:
        table = net.line if branch["kind"] == "line" else net.trafo
        table.at[int(branch["index"]), "in_service"] = False
    return net


def _runpp(net, **options):
    """True if the power flow converged. Only non-convergence is an answer;
    any other exception is a fault and propagates."""
    t = time.perf_counter()
    try:
        pp.runpp(net, **options)
        return True
    except pp.LoadflowNotConverged:
        return False
    finally:
        PERF["foreign"] += time.perf_counter() - t
        PERF["solves"] += 1


def _col(frame, name):
    return frame[name].values if name in frame.columns else np.full(len(frame), np.nan)


# ------------------------------------------------------------------- solve


def solveImpl(spec):
    """EffectFn1 Json Json: one AC power flow."""
    with _SOLVE_LOCK:
        return _solve(spec)


def _solve(spec):
    t = time.perf_counter()
    net = _apply(spec)
    d = time.perf_counter() - t
    PERF["seam"] += d
    PERF["copy"] += d

    converged = _runpp(net)

    t = time.perf_counter()
    out = _result(net, converged)
    d = time.perf_counter() - t
    PERF["seam"] += d
    PERF["marshal"] += d
    return out


def _result(net, converged):
    if not converged:
        return {"converged": False, "buses": [], "lines": [], "transformers": [],
                "loads": [], "generators": [], "externalGrids": []}

    def rows(frame, columns, names):
        cols = [_values(_col(frame, c)) for c in columns]
        out = []
        for values in zip(*cols):
            out.append(None if any(v is None for v in values) else dict(zip(names, values)))
        return out

    branch_names = ["loadingPercent", "pFromMw", "qFromMvar", "lossMw"]
    return {
        "converged": True,
        "buses": rows(net.res_bus, ["vm_pu", "va_degree"], ["voltagePu", "angleDegrees"]),
        "lines": rows(net.res_line, ["loading_percent", "p_from_mw", "q_from_mvar", "pl_mw"], branch_names),
        "transformers": rows(net.res_trafo, ["loading_percent", "p_hv_mw", "q_hv_mvar", "pl_mw"], branch_names),
        "loads": _values(_col(net.res_load, "p_mw")),
        "generators": rows(net.res_gen, ["p_mw", "q_mvar"], ["pMw", "qMvar"]),
        "externalGrids": rows(net.res_ext_grid, ["p_mw", "q_mvar"], ["pMw", "qMvar"]),
    }


def flowsImpl(spec):
    """EffectFn1 Json Json: one AC power flow, answered narrowly: the bus
    voltages and the line and transformer loadings, and nothing else. What
    the protection simulation reads after each wave."""
    with _SOLVE_LOCK:
        t = time.perf_counter()
        net = _apply(spec)
        d = time.perf_counter() - t
        PERF["seam"] += d
        PERF["copy"] += d
        converged = _runpp(net)
        t = time.perf_counter()
        out = _row(net, converged)
        d = time.perf_counter() - t
        PERF["seam"] += d
        PERF["marshal"] += d
        return out


# ------------------------------------------------------------------- sweep


# `run_contingency` logs every outage that fails to solve at ERROR, and the
# sweep reports those itself (as a row with `converged` false).
logging.getLogger("pandapower.contingency.contingency").setLevel(logging.CRITICAL)


def sweepImpl(sweep):
    """EffectFn1 Json Json: N-1, by pandapower's own contingency analysis.

    `run_contingency` takes the outages as `{"line": {"index": [...]},
    "trafo": {...}}`, opens each in turn, solves, and closes it again. What
    it returns is a summary per element over all the outages (the highest
    loading each branch reached, and the outage that gave it); it keeps no
    row per outage. The rows come through its `contingency_evaluation_function`
    parameter, the library's hook for replacing `runpp`: ours calls `runpp`
    and copies out the three quantities the verdict reads. It is called once
    per outage and once more, last, for the intact network.
    """
    with _SOLVE_LOCK:
        return _sweep(sweep)


def _sweep(sweep):
    t = time.perf_counter()
    net = _apply(sweep["base"])
    line_base = net.line.in_service.values.copy()
    trafo_base = net.trafo.in_service.values.copy()
    PERF["seam"] += time.perf_counter() - t

    rows = {}

    def evaluate(n, **options):
        out = [("line", int(i)) for i, was, now
               in zip(n.line.index, line_base, n.line.in_service.values) if was and not now]
        out += [("transformer", int(i)) for i, was, now
                in zip(n.trafo.index, trafo_base, n.trafo.in_service.values) if was and not now]
        key = tuple(out)
        converged = _runpp(n, **options)
        t = time.perf_counter()
        rows[key] = _row(n, converged)
        PERF["seam"] += time.perf_counter() - t
        if key and not converged:
            # `run_contingency` must not fold a failed solve's stale tables
            # into its summary; raising is how it is told to skip one.
            raise pp.LoadflowNotConverged("did not converge")

    outages = sweep["outages"]
    cases = {}
    lines = [int(o["index"]) for o in outages if o["kind"] == "line"]
    trafos = [int(o["index"]) for o in outages if o["kind"] == "transformer"]
    if lines:
        cases["line"] = {"index": lines}
    if trafos:
        cases["trafo"] = {"index": trafos}

    summary = run_contingency(net, cases, write_to_net=False,
                              contingency_evaluation_function=evaluate)

    t = time.perf_counter()
    if () not in rows:
        raise RuntimeError("run_contingency did not solve the intact network")
    answer = {
        "intact": rows[()],
        "outages": [
            {"outage": {"kind": o["kind"], "index": o["index"]},
             "row": rows.get(((o["kind"], int(o["index"])),), _row(net, False))}
            for o in outages
        ],
        "lineExtremes": _extremes(summary.get("line"), len(net.line)),
        "transformerExtremes": _extremes(summary.get("trafo"), len(net.trafo)),
    }
    PERF["seam"] += time.perf_counter() - t
    return answer


def _row(net, converged):
    if not converged:
        return {"converged": False, "busVoltagePu": [], "lineLoadingPercent": [],
                "transformerLoadingPercent": []}
    return {
        "converged": True,
        "busVoltagePu": _values(_col(net.res_bus, "vm_pu")),
        "lineLoadingPercent": _values(_col(net.res_line, "loading_percent")),
        "transformerLoadingPercent": _values(_col(net.res_trafo, "loading_percent")),
    }


_KIND = {"line": "line", "trafo": "transformer"}


def _extremes(summary, n):
    """`run_contingency`'s per-element summary, element by element in table
    order: the maximum loading under any outage, and the outage that gave it.
    pandapower leaves `cause_index` uninitialised where no outage gave the
    element a loading; the maximum is NaN there, and the PureScript side
    reads the cause only where there is a maximum."""
    if summary is None:
        return [{"maxLoadingPercent": None, "cause": None} for _ in range(n)]
    out = []
    for mx, element, index in zip(summary["max_loading_percent"],
                                  summary["cause_element"], summary["cause_index"]):
        cause = ({"kind": _KIND[element], "index": _index(index)}
                 if element in _KIND else None)
        out.append({"maxLoadingPercent": _value(mx), "cause": cause})
    return out


# One solve at a time.
#
# The working network is shared and mutated in place (`_work_net`), which is
# what makes a solve cheap, and the server answers on several threads. Without
# this lock two requests in flight overwrote each other's loads, outages and
# result tables: both reviewers of 29 November 2026 measured wrong answers
# marked `success: true`. `compare.py --check-independence` has a concurrent
# case, and so has `check/api.py`.
_SOLVE_LOCK = threading.RLock()

# numba is not installed, and pandapower says so in four lines on every solve.
# Quieten that logger rather than pass `numba=False`, which would change the
# solver's options and so what both arms of the comparison measure.
logging.getLogger("pandapower.auxiliary").setLevel(logging.ERROR)
