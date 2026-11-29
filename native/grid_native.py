# Native reference implementation of the Grid Explorer analysis.
#
# NO PURESCRIPT. This is the control: the same answers (N-1 verdicts,
# topology and loading metrics, the cascade) computed the way a pandapower
# user would write them, with networkx for the graph questions.
#
# It exists for two reasons.
#
#   1. CORRECTNESS. `native/compare.py` diffs every field of every answer
#      against the PureScript. It is a second implementation of the same
#      rules, by the same hand, so agreement says the PureScript does what
#      this does. It does not say the rules are right.
#
#   2. PERFORMANCE. It is the target the polyglot version is timed against.
#
# It is deliberately NOT built on `run_contingency`. The PureScript side's
# N-1 is: pandapower's `run_contingency` loops over the outages and gives the
# worst loading per branch with its cause. This file loops by hand and
# computes the same worst case itself, so a disagreement between the
# library's summary and a plain loop shows up in the diff.
#
# The rules, which must match exactly:
#
#   * Operating point: every load's P and Q times the load factor; every
#     generator's P set-point times the load factor, clamped to its
#     [min_p_mw, max_p_mw]; the slack takes the rest.
#   * Branches are lines and transformers; a transformer's id is 1000 + its
#     index. A branch carries flow if it is in service and its loading is a
#     number. A bus is energised if its voltage is a number.
#   * An outage is charged with a violation (loading over 80 % or 100 %,
#     voltage under 0.95 or 0.90 pu) only if the intact network does not
#     already have it at that level, or the outage makes it worse by more
#     than 5 percentage points of loading or 0.01 pu.
#   * Islanded buses: energised intact, not energised with the branch out.
#     Load lost and generation lost are the set-points at them.
#   * Severity: no solve, load lost, or a charged critical violation is
#     critical; a charged warning, or generation lost, is a warning.
#   * Order: severity, then load lost (most first), then max loading (most
#     first), then branch id.

import copy
import time
from dataclasses import dataclass, field

import networkx as nx
import numpy as np
import pandapower as pp
import pandapower.networks as pn

CASES = {
    "case14": pn.case14,
    "case30": pn.case30,
    "case57": pn.case57,
    "case118": pn.case118,
    "case_ieee30": pn.case_ieee30,
}

LIMITS = {
    "criticalLoadingPercent": 100.0,
    "warningLoadingPercent": 80.0,
    "criticalVoltagePu": 0.90,
    "warningVoltagePu": 0.95,
    "worseningMarginPercent": 5.0,
    "worseningMarginPu": 0.01,
}

TRAFO_ID_OFFSET = 1000
RANK = {"critical": 0, "warning": 1, "safe": 2}


@dataclass
class Clock:
    """Wall clock split into time inside pandapower and everything else."""

    total: float = 0.0
    foreign: float = 0.0
    solves: int = 0
    _t0: float = field(default=0.0, repr=False)

    def start(self):
        self._t0 = time.perf_counter()

    def stop(self):
        self.total = time.perf_counter() - self._t0

    @property
    def core(self):
        return self.total - self.foreign


_BASE_CACHE = {}


def build_net(case_name, load_factor):
    """The intact network at a load factor.

    The reference network is constructed once and copied thereafter, as the
    seam does: constructing case30 costs ~150 ms, which would otherwise
    dominate this side's clock and flatter the polyglot one.
    """
    if case_name not in CASES:
        raise ValueError(f"Unknown case: {case_name}. Available: {sorted(CASES)}")
    if case_name not in _BASE_CACHE:
        net = CASES[case_name]()
        net.name = case_name
        _BASE_CACHE[case_name] = net
    net = copy.deepcopy(_BASE_CACHE[case_name])
    net.load.p_mw = net.load.p_mw * load_factor
    net.load.q_mvar = net.load.q_mvar * load_factor
    p = net.gen.p_mw * load_factor
    if "min_p_mw" in net.gen.columns:
        p = np.where(net.gen.min_p_mw.notna(), np.maximum(p, net.gen.min_p_mw), p)
    if "max_p_mw" in net.gen.columns:
        p = np.where(net.gen.max_p_mw.notna(), np.minimum(p, net.gen.max_p_mw), p)
    net.gen.p_mw = p
    return net


def _run(net, clock):
    t = time.perf_counter()
    try:
        pp.runpp(net)
        ok = True
    except pp.LoadflowNotConverged:
        ok = False
    clock.foreign += time.perf_counter() - t
    clock.solves += 1
    return ok


def _branches(net):
    """(id, table, index) for every branch: lines then transformers."""
    return ([(int(i), "line", int(i)) for i in net.line.index]
            + [(TRAFO_ID_OFFSET + int(i), "trafo", int(i)) for i in net.trafo.index])


def _finite(x):
    return x is not None and bool(np.isfinite(x))


# ---------------------------------------------------------------- contingency


def _snapshot(net, ok, case_in_service, out_id=None):
    """Loading per branch id (carrying flow only) and voltage per bus
    (energised only), or None if the solve failed. Read as numpy columns,
    not cell by cell: a reference that walks pandas with `.at` makes the
    polyglot side look fast."""
    if not ok:
        return None
    loading = {}
    for table, offset in (("line", 0), ("trafo", TRAFO_ID_OFFSET)):
        values = net[f"res_{table}"].loading_percent.values
        for idx, v in zip(net[table].index, values):
            bid = offset + int(idx)
            if case_in_service[bid] and bid != out_id and np.isfinite(v):
                loading[bid] = float(v)
    voltage = {int(b): float(v) for b, v in zip(net.bus.index, net.res_bus.vm_pu.values)
               if np.isfinite(v)}
    return {"loading": loading, "voltage": voltage}


def _loading_level(v):
    if v > LIMITS["criticalLoadingPercent"]:
        return "critical"
    if v > LIMITS["warningLoadingPercent"]:
        return "warning"
    return None


def _voltage_level(v):
    if v < LIMITS["criticalVoltagePu"]:
        return "critical"
    if v < LIMITS["warningVoltagePu"]:
        return "warning"
    return None


def _worse(a, b):
    r = {"critical": 0, "warning": 1, None: 2}
    return r[a] < r[b]


def _charged_loading(before, v):
    level = _loading_level(v)
    if level is None:
        return None
    if before is None or _worse(level, _loading_level(before)):
        return level
    return level if v - before > LIMITS["worseningMarginPercent"] else None


def _charged_voltage(before, v):
    level = _voltage_level(v)
    if level is None:
        return None
    if before is None or _worse(level, _voltage_level(before)):
        return level
    return level if before - v > LIMITS["worseningMarginPu"] else None


def _extreme(values, lower):
    """(key, value) of the largest (or smallest), first on a tie."""
    best = None
    for k, v in values:
        if best is None or (v < best[1] if lower else v > best[1]):
            best = (k, v)
    return best


def _opt(d, key, value):
    if value is not None:
        d[key] = value
    return d


def contingency(case_name="case30", load_factor=0.7):
    """N-1 by hand: open each in-service branch in turn, judge the result."""
    clock = Clock()
    clock.start()

    net = build_net(case_name, load_factor)
    branches = _branches(net)
    in_service = {bid: bool(net[table].at[idx, "in_service"]) for bid, table, idx in branches}
    bus_ids = [int(b) for b in net.bus.index]

    load_at = {}
    for _, r in net.load[net.load.in_service].iterrows():
        load_at.setdefault(int(r.bus), []).append(float(r.p_mw))
    gen_at = {}
    for _, r in net.gen[net.gen.in_service].iterrows():
        gen_at.setdefault(int(r.bus), []).append(float(r.p_mw))

    ok = _run(net, clock)
    intact = _snapshot(net, ok, in_service)
    intact_loading = intact["loading"] if intact else {}
    intact_voltage = intact["voltage"] if intact else {}

    intact_case = {
        "converged": ok,
        "overloads": [
            {"branch": bid, "level": _loading_level(v), "loadingPercent": v}
            for bid, v in intact_loading.items() if _loading_level(v)
        ],
        "underVoltages": [
            {"bus": b, "level": _voltage_level(v), "voltagePu": v}
            for b, v in intact_voltage.items() if _voltage_level(v)
        ],
    }
    worst = _extreme(intact_loading.items(), lower=False)
    _opt(intact_case, "maxLoadingPercent", worst[1] if worst else None)
    lowest = _extreme(intact_voltage.items(), lower=True)
    _opt(intact_case, "minVoltagePu", lowest[1] if lowest else None)

    verdicts = []
    worst_by_branch = {}  # branch -> (loading, outage)
    for bid, table, idx in branches:
        if not in_service[bid]:
            continue
        net[table].at[idx, "in_service"] = False
        ok = _run(net, clock)
        snap = _snapshot(net, ok, in_service, out_id=bid)
        net[table].at[idx, "in_service"] = True

        kind = "line" if table == "line" else "transformer"
        if snap is None:
            verdicts.append({
                "outage": bid, "kind": kind, "converged": False, "severity": "critical",
                "overloads": [], "underVoltages": [], "islandedBuses": [],
                "loadLostMw": 0.0, "generationLostMw": 0.0,
            })
            continue

        for b, v in snap["loading"].items():
            if b not in worst_by_branch or v > worst_by_branch[b][0]:
                worst_by_branch[b] = (v, bid)

        overloads = []
        for b, v in snap["loading"].items():
            before = intact_loading.get(b)
            level = _charged_loading(before, v)
            if level:
                overloads.append(_opt({"branch": b, "level": level, "loadingPercent": v},
                                      "intactLoadingPercent", before))
        under = []
        for b, v in snap["voltage"].items():
            before = intact_voltage.get(b)
            level = _charged_voltage(before, v)
            if level:
                under.append(_opt({"bus": b, "level": level, "voltagePu": v},
                                  "intactVoltagePu", before))
        islanded = [b for b in bus_ids if b in intact_voltage and b not in snap["voltage"]]
        load_lost = float(sum(p for b in islanded for p in load_at.get(b, [])))
        gen_lost = float(sum(p for b in islanded for p in gen_at.get(b, [])))

        if load_lost > 0.0 or any(o["level"] == "critical" for o in overloads) \
                or any(u["level"] == "critical" for u in under):
            severity = "critical"
        elif overloads or under or gen_lost > 0.0:
            severity = "warning"
        else:
            severity = "safe"

        verdict = {
            "outage": bid, "kind": kind, "converged": True, "severity": severity,
            "overloads": overloads, "underVoltages": under, "islandedBuses": islanded,
            "loadLostMw": load_lost, "generationLostMw": gen_lost,
        }
        worst = _extreme(snap["loading"].items(), lower=False)
        if worst:
            verdict["maxLoadingPercent"] = worst[1]
            verdict["worstLoadedBranch"] = worst[0]
        lowest = _extreme(snap["voltage"].items(), lower=True)
        if lowest:
            verdict["minVoltagePu"] = lowest[1]
            verdict["worstVoltageBus"] = lowest[0]
        verdicts.append(verdict)

    severity_of = {v["outage"]: v["severity"] for v in verdicts}
    exposure = []
    for bid, _, _ in branches:
        e = {"branch": bid}
        _opt(e, "intactLoadingPercent", intact_loading.get(bid))
        if bid in worst_by_branch:
            e["worstLoadingPercent"], e["worstOutage"] = worst_by_branch[bid]
        _opt(e, "outageSeverity", severity_of.get(bid))
        exposure.append(e)

    ordered = sorted(verdicts, key=lambda v: (RANK[v["severity"]], -v["loadLostMw"],
                                              -v.get("maxLoadingPercent", -1.0), v["outage"]))
    clock.stop()
    counts = {s: sum(1 for v in verdicts if v["severity"] == s) for s in RANK}
    return (
        {
            "caseName": case_name,
            "loadFactor": load_factor,
            "limits": dict(LIMITS),
            "intact": intact_case,
            "totalOutages": len(verdicts),
            "criticalCount": counts["critical"],
            "warningCount": counts["warning"],
            "safeCount": counts["safe"],
            "outages": ordered,
            "branches": exposure,
        },
        clock,
    )


# -------------------------------------------------------------------- metrics


def _graph(net):
    """Bus graph over closed branches. Transformers are edges too."""
    g = nx.Graph()
    g.add_nodes_from(int(i) for i in net.bus.index)
    lines = net.line[net.line.in_service]
    trafos = net.trafo[net.trafo.in_service]
    g.add_edges_from(zip(lines.from_bus.astype(int), lines.to_bus.astype(int)))
    g.add_edges_from(zip(trafos.hv_bus.astype(int), trafos.lv_bus.astype(int)))
    return g


def metrics(case_name="case30", load_factor=0.7):
    """Topology and loading metrics for the intact network."""
    clock = Clock()
    clock.start()

    net = build_net(case_name, load_factor)
    ok = _run(net, clock)
    if not ok:
        raise RuntimeError(f"{case_name} does not converge intact at lf={load_factor}")

    g = _graph(net)
    degrees = [d for _, d in g.degree()]
    components = list(nx.connected_components(g))

    live_line = net.res_line.loading_percent.values[net.line.in_service.values]
    live_trafo = net.res_trafo.loading_percent.values[net.trafo.in_service.values]
    loadings = np.concatenate([live_line, live_trafo])
    loadings = loadings[np.isfinite(loadings)]

    total_load = float(np.nansum(net.res_load.p_mw.values))
    total_gen = float(np.nansum(net.res_gen.p_mw.values) + np.nansum(net.res_ext_grid.p_mw.values))
    total_loss = float(np.nansum(net.res_line.pl_mw.values) + np.nansum(net.res_trafo.pl_mw.values))

    result = {
        "caseName": case_name,
        "topology": {
            "busCount": int(len(net.bus)),
            "branchCount": int(net.line.in_service.sum() + net.trafo.in_service.sum()),
            "generatorCount": int(net.gen.in_service.sum() + net.ext_grid.in_service.sum()),
            "averageDegree": float(np.mean(degrees)) if degrees else 0.0,
            "maxDegree": int(max(degrees)) if degrees else 0,
            "diameter": int(nx.diameter(g)) if len(components) == 1 else 0,
            "componentCount": len(components),
            "isConnected": len(components) <= 1,
        },
        "loading": {
            "maxLoadingPercent": float(np.max(loadings)) if loadings.size else 0.0,
            "meanLoadingPercent": float(np.mean(loadings)) if loadings.size else 0.0,
            "medianLoadingPercent": float(np.median(loadings)) if loadings.size else 0.0,
            "overloadedCount": int(np.sum(loadings > 100.0)),
            "totalLoadMw": total_load,
            "totalGenMw": total_gen,
            "totalLossMw": total_loss,
            "lossPercent": (total_loss / total_gen * 100.0) if total_gen > 0 else 0.0,
        },
    }

    clock.stop()
    return result, clock


# -------------------------------------------------------------------- cascade

LOADING_TRIP = 100.0
MAX_ROUNDS = 10


def _apply_outages(net, lines_out, loads_out_buses):
    net.line.in_service = True
    net.trafo.in_service = True
    net.load.in_service = True
    for bid in lines_out:
        if bid >= TRAFO_ID_OFFSET:
            net.trafo.at[bid - TRAFO_ID_OFFSET, "in_service"] = False
        else:
            net.line.at[bid, "in_service"] = False
    if loads_out_buses:
        mask = net.load.bus.astype(int).isin(list(loads_out_buses))
        net.load.loc[mask, "in_service"] = False


def _overloaded(net):
    """Branches carrying flow past the trip threshold."""
    out = []
    for bid, table, idx in _branches(net):
        v = float(net[f"res_{table}"].at[idx, "loading_percent"])
        if bool(net[table].at[idx, "in_service"]) and np.isfinite(v) and v > LOADING_TRIP:
            out.append(bid)
    return out


def _islanded(net, lines_out):
    """Buses with no path to a slack bus once `lines_out` is open."""
    g = nx.Graph()
    g.add_nodes_from(int(i) for i in net.bus.index)
    for idx, row in net.line.iterrows():
        if int(idx) not in lines_out:
            g.add_edge(int(row.from_bus), int(row.to_bus))
    for idx, row in net.trafo.iterrows():
        if TRAFO_ID_OFFSET + int(idx) not in lines_out:
            g.add_edge(int(row.hv_bus), int(row.lv_bus))

    reachable = set()
    for s in (int(b) for b in net.ext_grid.bus.values):
        if s in g:
            reachable |= nx.node_connected_component(g, s)
    return [int(b) for b in net.bus.index if int(b) not in reachable]


def cascade(case_name="case30", load_factor=0.7, initial_failures=(35,)):
    """Trip what is overloaded, shed what is islanded, re-solve, repeat."""
    clock = Clock()
    clock.start()

    net = build_net(case_name, load_factor)
    seeds = list(dict.fromkeys(int(i) for i in initial_failures))
    out = list(seeds)
    shed_buses = []
    steps = []
    lost = 0.0

    _apply_outages(net, out, shed_buses)
    ok = _run(net, clock)

    for rnd in range(MAX_ROUNDS):
        if not ok:
            break
        overloaded = _overloaded(net)
        tripped = [i for i in overloaded if i not in out]
        islanded = [b for b in _islanded(net, out + tripped) if b not in shed_buses]
        if not tripped and not islanded:
            break

        live = net.load[net.load.in_service]
        shed = float(sum(float(p) for b, p in zip(live.bus.astype(int), live.p_mw) if b in islanded))

        out = out + tripped
        shed_buses = shed_buses + islanded
        lost += shed
        steps.append({
            "round": rnd,
            "overloadedLines": overloaded,
            "trippedLines": tripped,
            "islandedBuses": islanded,
            "loadShedMw": shed,
            "cumulativeLoadLostMw": lost,
        })

        _apply_outages(net, out, shed_buses)
        ok = _run(net, clock)

    clock.stop()
    return (
        {
            "caseName": case_name,
            "loadFactor": load_factor,
            "converged": ok,
            "initialFailures": seeds,
            "steps": steps,
            "totalLoadLostMw": lost,
            "totalLinesLost": len(out) - len(seeds),
            "cascadeDepth": len(steps),
        },
        clock,
    )
