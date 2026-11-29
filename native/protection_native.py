# Native reference for the protection simulation.
#
# NO PURESCRIPT. The same timeline `POST /api/protection` answers, computed in
# plain Python straight against pandapower, so `native/compare.py` can diff
# it field by field against the PureScript (`devices/src/Grid/Devices/
# Simulation.purs`, wired by `core/src/Grid/Protection.purs`).
#
# Two parts.
#
#   1. A small Glassbox interpreter (`Machine`): read an artifact's JSON and
#      answer `step` and `alarmFor` as `Glassbox.Run` does. It drives the SAME
#      artifacts the API reads (`devices/machines/*.json`). Before it is
#      trusted with a simulation it is held to Glassbox's own conformance
#      vectors (`devices/vectors/*.json`): `check_vectors` replays every
#      vector and every alarm and compares outcome, refusal, current state,
#      commands and the start commands exactly. That isolates an interpreter
#      bug from a simulation bug. (The vectors' `canonical` text is not
#      compared: that would need Glassbox's canonical printer, and it says
#      nothing about behaviour.)
#
#   2. The simulation (`protect`), to the rules in `devices/README.md`,
#      "Semantics", and the traps in `devices/INTEGRATION.md`, section 6.
#
# Written from the specification and the PureScript source, by the same hand.
# Agreement says purepy compiled the simulation faithfully and that it reads
# pandapower as this file does; it does not say the model is right.

import copy
import json
import math
import os
import time

import numpy as np
import pandapower as pp

from grid_native import Clock, TRAFO_ID_OFFSET, build_net

OVERCURRENT = "overcurrent-relay"
UNDER_VOLTAGE = "under-voltage-shedding"

# The API's limits (`Grid.Protection.apiLimits`): the simulation's defaults
# with a step budget an HTTP request can afford.
LIMITS = {"horizon": 600000, "maxSteps": 200, "maxWavesPerInstant": 100}

_MS_PER = {"milliseconds": 1.0, "seconds": 1000.0, "minutes": 60000.0}


# =============================================================== Glassbox


def value(raw):
    """A Glassbox `Value`: ("number", float) | ("boolean", bool) | ("string", str).
    Tagged, because in Python `True == 1`, and in Glassbox a boolean is never
    a number."""
    if isinstance(raw, bool):
        return ("boolean", raw)
    if isinstance(raw, (int, float)):
        return ("number", float(raw))
    if isinstance(raw, str):
        return ("string", raw)
    raise ValueError(f"not a Glassbox value: {raw!r}")


def plain(v):
    """A `Value` as its bare JSON self."""
    return v[1]


class Machine:
    """One artifact, read from its JSON, with `Glassbox.Run`'s semantics."""

    def __init__(self, artifact):
        self.artifact = artifact
        self.id = artifact["id"]
        self.initial = artifact["initial"]
        self.clock = artifact.get("clock")
        self.states = artifact["states"]
        self.events = [e["id"] for e in artifact["events"]]
        self.config = [(c["id"], value(c["default"])) for c in artifact.get("config", [])]
        self.rules = artifact.get("rules", [])
        self.deadlines = artifact.get("deadlines", [])

    @classmethod
    def load(cls, path):
        with open(path, encoding="utf-8") as f:
            return cls(json.load(f))

    # -- lookups, each the first match, as `Glassbox.Spec` finds them

    def _state(self, sid):
        return next((s for s in self.states if s["id"] == sid), None)

    def entry(self, sid):
        s = self._state(sid)
        return list(s.get("entry", [])) if s else []

    def exit(self, sid):
        s = self._state(sid)
        return list(s.get("exit", [])) if s else []

    def world(self, settings=()):
        """`worldFrom`, then `setConfig` for each setting."""
        config = dict(self.config)
        for k, v in settings:
            config[k] = v
        return {"config": config, "facts": {}}

    # -- evaluation

    @staticmethod
    def expr(world, e):
        """`evalExpr`: a literal, a config or a fact; None when missing."""
        if isinstance(e, dict):
            if isinstance(e.get("config"), str):
                return world["config"].get(e["config"])
            if isinstance(e.get("fact"), str):
                return world["facts"].get(e["fact"])
            raise ValueError(f"not an expression: {e!r}")
        return value(e)

    @classmethod
    def guard(cls, world, g):
        """`evalGuard`."""
        if not isinstance(g, dict):
            return cls._truthy(cls.expr(world, g))
        if "not" in g:
            return not cls.guard(world, g["not"])
        if "all" in g:
            return all(cls.guard(world, x) for x in g["all"])
        if "any" in g:
            return any(cls.guard(world, x) for x in g["any"])
        if "op" in g:
            a, b = cls.expr(world, g["left"]), cls.expr(world, g["right"])
            if a is None or b is None:
                return False
            return cls._compare(g["op"], a, b)
        return cls._truthy(cls.expr(world, g))

    @staticmethod
    def _truthy(v):
        return v is not None and v[0] == "boolean" and v[1]

    @staticmethod
    def _compare(op, a, b):
        if op == "eq":
            return a == b
        if op == "ne":
            return a != b
        if a[0] != b[0]:
            return False  # ordering compares only like with like
        x, y = a[1], b[1]
        return {"lt": x < y, "le": x <= y, "gt": x > y, "ge": x >= y}[op]

    def resolve(self, world, sid, event):
        """("move", to) | ("stay", None) | ("refuse", refusal)."""
        rule = next((r for r in self.rules if r["from"] == sid and r["on"] == event), None)
        if rule is None:
            return ("stay", None)
        for case in rule["cases"]:
            if "when" not in case or self.guard(world, case["when"]):
                if isinstance(case.get("to"), str):
                    return ("move", case["to"])
                if "stay" in case:
                    return ("stay", None)
                return ("refuse", case["refuse"])
        return ("stay", None)

    def step(self, world, sid, event):
        """(current, outcome, commands), as `Glassbox.Run.step`."""
        outcome = self.resolve(world, sid, event)
        if outcome[0] == "move":
            return outcome[1], outcome, self.exit(sid) + self.entry(outcome[1])
        return sid, outcome, []

    def alarm(self, world, sid):
        """`alarmFor`: (fires, after) for the state's first deadline whose
        `after` evaluates to a number, or None."""
        d = next((d for d in self.deadlines if d["in"] == sid), None)
        if d is None:
            return None
        after = self.expr(world, d["after"])
        if after is None or after[0] != "number":
            return None
        return d["fires"], after[1]


def check_vectors(machines_dir, vectors_dir):
    """Replay every conformance vector and alarm against the interpreter.
    Returns (vectors checked, alarms checked, failures)."""
    checked = alarms = 0
    failures = []
    for name in sorted(os.listdir(vectors_dir)):
        if not name.endswith(".json"):
            continue
        with open(os.path.join(vectors_dir, name), encoding="utf-8") as f:
            suite = json.load(f)
        machine = Machine.load(os.path.join(machines_dir, name))
        if machine.id != suite["machine"]:
            failures.append(f"{name}: vectors are for {suite['machine']}, the artifact is {machine.id}")
        if machine.entry(machine.initial) != suite["start"]:
            failures.append(f"{name}: start {machine.entry(machine.initial)} != {suite['start']}")

        def world_of(v):
            w = machine.world((k, value(x)) for k, x in v.get("config", {}).items())
            w["facts"] = {k: value(x) for k, x in v.get("facts", {}).items()}
            return w

        for v in suite["vectors"]:
            checked += 1
            current, outcome, commands = machine.step(world_of(v), v["from"], v["event"])
            got = {"outcome": outcome[0], "current": current, "commands": commands}
            want = {"outcome": v["outcome"], "current": v["current"], "commands": v["commands"]}
            if outcome[0] == "refuse" or "refusal" in v:
                got["refusal"] = outcome[1] if outcome[0] == "refuse" else None
                want["refusal"] = v.get("refusal")
            if got != want:
                failures.append(f"{name}: {v['from']} on {v['event']} under {v.get('config')} {v.get('facts')}:"
                                f" got {got}, want {want}")
        for a in suite["alarms"]:
            alarms += 1
            got = machine.alarm(world_of(a), a["state"])
            want = a.get("alarm")
            got_d = None if got is None else {"fires": got[0], "after": got[1], "clock": machine.clock}
            same = (got_d is None and want is None) or (
                got_d is not None and want is not None and got_d["fires"] == want["fires"]
                and float(got_d["after"]) == float(want["after"]) and got_d["clock"] == want.get("clock"))
            if not same:
                failures.append(f"{name}: alarm in {a['state']}: got {got_d}, want {want}")
    return checked, alarms, failures


# ============================================================ the layout


def load_machines(machines_dir):
    return {m: Machine.load(os.path.join(machines_dir, m + ".json")) for m in (OVERCURRENT, UNDER_VOLTAGE)}


def _js_round(x):
    """`Data.Int.round`, which is JavaScript's `Math.round`: halves go up.
    Python's `round` is banker's rounding."""
    return int(math.floor(x + 0.5))


def network_of(net):
    """Buses (id, slack, demand, sheddable) and in-service branches (id, from,
    to), in table order, from a network already at its operating point."""
    slack = {int(b) for b, s in zip(net.ext_grid.bus.values, net.ext_grid.in_service.values) if s}
    buses = []
    for b in net.bus.index:
        b = int(b)
        demand = 0.0
        for bus, p, on in zip(net.load.bus.values, net.load.p_mw.values, net.load.in_service.values):
            if on and int(bus) == b:
                demand = demand + float(p)
        buses.append({"id": b, "slack": b in slack, "demand": demand, "sheddable": demand})
    branches = [{"id": int(i), "from": int(f), "to": int(t)}
                for i, f, t, on in zip(net.line.index, net.line.from_bus, net.line.to_bus, net.line.in_service) if on]
    branches += [{"id": TRAFO_ID_OFFSET + int(i), "from": int(h), "to": int(l)}
                 for i, h, l, on in zip(net.trafo.index, net.trafo.hv_bus, net.trafo.lv_bus, net.trafo.in_service) if on]
    return buses, branches


def layout(machines, net, under_voltage, settings):
    """The devices, in declaration order: an overcurrent relay per in-service
    branch, then an under-voltage relay per bus with load drawing power (at a
    positive load factor, the same buses as in the case itself).
    `settings` as the request gives them; per device, those for its machine
    then those for the device, the later winning."""
    slots = []
    for b in list(net.line.index[net.line.in_service.values]):
        slots.append((f"oc-{int(b)}", OVERCURRENT, ("branch", int(b))))
    for t in list(net.trafo.index[net.trafo.in_service.values]):
        slots.append((f"oc-{TRAFO_ID_OFFSET + int(t)}", OVERCURRENT, ("branch", TRAFO_ID_OFFSET + int(t))))
    if under_voltage:
        for b in net.bus.index:
            loaded = any(on and int(bus) == int(b) and float(p) > 0.0
                         for bus, p, on in zip(net.load.bus.values, net.load.p_mw.values, net.load.in_service.values))
            if loaded:
                slots.append((f"uv-{int(b)}", UNDER_VOLTAGE, ("bus", int(b))))
    devices = []
    for did, mname, attachment in slots:
        mine = {}
        for s in settings:
            if s.get("machine") == mname:
                mine[s["config"]] = value(s["value"])
        for s in settings:
            if s.get("device") == did:
                mine[s["config"]] = value(s["value"])
        devices.append({"id": did, "machine": mname, "attachment": attachment,
                        "settings": sorted(mine.items())})
    return devices


# ======================================================== the simulation


class _Device:
    def __init__(self, decl, machine):
        self.id = decl["id"]
        self.machine = machine
        self.attachment = decl["attachment"]
        self.configured = machine.world(decl["settings"])
        self.refresh_event = "current-changed" if self.attachment[0] == "branch" else "voltage-changed"
        self.listens_refresh = self.refresh_event in machine.events
        self.listens_forced = self.attachment[0] == "branch" and "forced-open" in machine.events
        self.state = machine.initial
        self.alarm = None  # (due, fires)
        self.reclose = 0


def _world_for(seen, d):
    w = {"config": d.configured["config"], "facts": {}}
    kind, where = d.attachment
    if kind == "branch":
        w["facts"] = {"loading-percent": ("number", seen["loading"].get(where, 0.0)),
                      "reclose-attempts-used": ("number", float(d.reclose))}
    else:
        w["facts"] = {"voltage-percent": ("number", 100.0 * seen["voltage"].get(where, 0.0)),
                      "energised": ("boolean", where in seen["energised"])}
    return w


def _arm(now, world, d):
    a = d.machine.alarm(world, d.state)
    if a is None:
        d.alarm = None
    else:
        fires, after = a
        factor = _MS_PER.get(d.machine.clock, 0.0)
        d.alarm = (now + max(0, _js_round(after * factor)), fires)


def _carry_out(commands, d):
    actions = []
    kind, where = d.attachment
    for c in commands:
        if kind == "branch" and c == "open-breaker":
            actions.append(("open", where, d.id))
        elif kind == "branch" and c == "close-breaker":
            actions.append(("close", where, d.id))
        elif kind == "branch" and c == "count-reclose-attempt":
            d.reclose += 1
        elif kind == "branch" and c == "reset-reclose-count":
            d.reclose = 0
        elif kind == "bus" and c == "shed-load":
            actions.append(("shed", where, d.id))
    return actions


def _energised(buses, branches, open_):
    neighbours = {}
    for b in branches:
        if b["id"] in open_:
            continue
        neighbours.setdefault(b["from"], []).append(b["to"])
        neighbours.setdefault(b["to"], []).append(b["from"])
    reached = {b["id"] for b in buses if b["slack"]}
    todo = list(reached)
    while todo:
        bus = todo.pop()
        for n in neighbours.get(bus, []):
            if n not in reached:
                reached.add(n)
                todo.append(n)
    return reached


class _Solver:
    """pandapower at one operating point, with branches opened and buses'
    loads taken out as a topology says."""

    def __init__(self, net, clock):
        self.net = net
        self.clock = clock
        self.line_on = net.line.in_service.values.copy()
        self.trafo_on = net.trafo.in_service.values.copy()
        self.load_on = net.load.in_service.values.copy()

    def __call__(self, open_, shed):
        net = self.net
        net.line.in_service = self.line_on.copy()
        net.trafo.in_service = self.trafo_on.copy()
        net.load.in_service = self.load_on.copy()
        for b in open_:
            if b >= TRAFO_ID_OFFSET:
                net.trafo.at[b - TRAFO_ID_OFFSET, "in_service"] = False
            else:
                net.line.at[b, "in_service"] = False
        if shed:
            net.load.loc[net.load.bus.astype(int).isin(list(shed)), "in_service"] = False
        t = time.perf_counter()
        try:
            pp.runpp(net)
            ok = True
        except pp.LoadflowNotConverged:
            ok = False
        self.clock.foreign += time.perf_counter() - t
        self.clock.solves += 1
        if not ok:
            return None
        loading = {}
        for i, v in zip(net.line.index, net.res_line.loading_percent.values):
            if np.isfinite(v):
                loading[int(i)] = float(v)
        for i, v in zip(net.trafo.index, net.res_trafo.loading_percent.values):
            if np.isfinite(v):
                loading[TRAFO_ID_OFFSET + int(i)] = float(v)
        voltage = {int(i): float(v) for i, v in zip(net.bus.index, net.res_bus.vm_pu.values) if np.isfinite(v)}
        return loading, voltage


def simulate(buses, branches, decls, machines, solve, forced_out, limits=LIMITS):
    """`Grid.Devices.Simulation.simulate`, step for step."""
    bus_by_id = {b["id"]: b for b in buses}
    branch_ids = {b["id"] for b in branches}
    devices = [_Device(d, machines[d["machine"]]) for d in decls]
    nothing = {"energised": set(), "loading": {}, "voltage": {}}

    sim = {"now": 0, "open": set(), "shed": set(), "dirty": True, "disturbance": list(forced_out),
           "seen": nothing, "before": None, "entries": [], "frames": [], "steps": 0, "waves": 0}

    def open_branch(b, cause):
        if b not in sim["open"]:
            sim["open"].add(b)
            sim["dirty"] = True
            sim["entries"].append({"type": "branch-opened", "time": sim["now"], "branch": b, "cause": cause})

    def apply(actions):
        for kind, where, did in actions:
            if kind == "open":
                open_branch(where, {"type": "device", "device": did})
            elif kind == "close":
                if where in sim["open"]:
                    sim["open"].discard(where)
                    sim["dirty"] = True
                    sim["entries"].append({"type": "branch-closed", "time": sim["now"], "branch": where,
                                           "cause": {"type": "device", "device": did}})
            elif kind == "shed":
                if where not in sim["shed"]:
                    sim["shed"].add(where)
                    sim["dirty"] = True
                    sim["entries"].append({"type": "load-shed", "time": sim["now"], "bus": where, "device": did,
                                           "megawatts": bus_by_id[where]["sheddable"] if where in bus_by_id else 0.0})

    def deliver(event, d):
        world = _world_for(sim["seen"], d)
        current, outcome, commands = d.machine.step(world, d.state, event)
        if outcome[0] == "stay":
            return [], []
        if outcome[0] == "refuse":
            return [{"type": "device-refused", "time": sim["now"], "device": d.id, "from": d.state,
                     "event": event, "refusal": outcome[1]}], []
        before = d.state
        d.state = current
        _arm(sim["now"], world, d)  # arm before carrying out, under the world the step saw
        actions = _carry_out(commands, d)
        moved = {"type": "device-moved", "time": sim["now"], "device": d.id, "from": before,
                 "event": event, "to": current, "commands": commands}
        if d.alarm is not None:
            moved["alarm"] = {"due": d.alarm[0], "fires": d.alarm[1]}
        return [moved], actions

    def wave(choose):
        entries, actions = [], []
        for d in devices:
            event = choose(d)
            if event is not None:
                e, a = deliver(event, d)
                entries += e
                actions += a
        sim["entries"] += entries
        apply(actions)

    def counted():
        sim["steps"] += 1
        sim["waves"] += 1

    def unserved(bs):
        total = 0.0
        for b in sorted(bs):
            decl = bus_by_id[b]
            total = total + (decl["demand"] - (decl["sheddable"] if b in sim["shed"] else 0.0))
        return total

    def record(seen):
        index = len(sim["frames"])
        fb = [{"branch": b["id"], "closed": b["id"] not in sim["open"], "energised": b["id"] in seen["loading"],
               "loadingPercent": seen["loading"].get(b["id"], 0.0)} for b in branches]
        fbus = []
        for b in buses:
            en = b["id"] in seen["energised"]
            is_shed = b["id"] in sim["shed"]
            fbus.append({"bus": b["id"], "energised": en, "shed": is_shed,
                         "voltagePu": seen["voltage"].get(b["id"], 0.0),
                         "servedMw": (b["demand"] - (b["sheddable"] if is_shed else 0.0)) if en else 0.0})
        shed_mw = served = lost = 0.0
        for b in buses:
            shed_mw = shed_mw + (b["sheddable"] if b["id"] in sim["shed"] else 0.0)
        for f in fbus:
            served = served + f["servedMw"]
        for b in buses:
            lost = lost + (0.0 if b["id"] in seen["energised"]
                           else b["demand"] - (b["sheddable"] if b["id"] in sim["shed"] else 0.0))
        sim["frames"].append({"index": index, "time": sim["now"], "branches": fb, "buses": fbus,
                              "servedMw": served, "shedMw": shed_mw, "lostMw": lost})
        before = sim["before"] if sim["before"] is not None else seen["energised"]
        died = before - seen["energised"]
        revived = seen["energised"] - before
        sim["entries"].append({"type": "power-flow-solved", "time": sim["now"], "frame": index})
        if died:
            sim["entries"].append({"type": "buses-deenergised", "time": sim["now"], "buses": sorted(died),
                                   "megawatts": unserved(died)})
        if revived:
            sim["entries"].append({"type": "buses-reenergised", "time": sim["now"], "buses": sorted(revived),
                                   "megawatts": unserved(revived)})
        sim["seen"] = seen
        sim["before"] = seen["energised"]

    def observe(answer):
        loading, voltage = answer
        energised = _energised(buses, branches, sim["open"])
        seen = {"energised": energised, "loading": {}, "voltage": {}}
        for b in branches:
            if b["id"] not in sim["open"] and b["from"] in energised:
                if b["id"] not in loading:
                    return f"the solver gave no loading for energised branch {b['id']}"
                seen["loading"][b["id"]] = loading[b["id"]]
        for b in buses:
            if b["id"] in energised:
                if b["id"] not in voltage:
                    return f"the solver gave no voltage for energised bus {b['id']}"
                seen["voltage"][b["id"]] = voltage[b["id"]]
        return seen

    def finish(termination):
        return {
            "entries": sim["entries"],
            "frames": sim["frames"],
            "final": {
                "time": sim["now"],
                "devices": [{"device": d.id, "state": d.state, "recloseAttemptsUsed": d.reclose} for d in devices],
                "openBranches": sorted(sim["open"]),
                "shedBuses": sorted(sim["shed"]),
                "deenergisedBuses": [b["id"] for b in buses if b["id"] not in sim["seen"]["energised"]],
            },
            "termination": termination,
        }

    # Time zero: arm, then carry out the entry commands, device by device;
    # the actions of all of them applied together.
    start_actions = []
    for d in devices:
        _arm(0, _world_for(nothing, d), d)
        start_actions += _carry_out(d.machine.entry(d.machine.initial), d)
    apply(start_actions)

    while True:
        if sim["steps"] >= limits["maxSteps"]:
            return finish({"type": "step-budget-exhausted"})
        if sim["dirty"]:
            if sim["waves"] >= limits["maxWavesPerInstant"]:
                return finish({"type": "instant-unstable"})
            answer = solve(sorted(sim["open"]), sorted(sim["shed"]))
            if answer is None:
                return finish({"type": "solver-failed", "detail": "the power flow did not converge"})
            seen = observe(answer)
            if isinstance(seen, str):
                return finish({"type": "solver-failed", "detail": seen})
            record(seen)
            sim["dirty"] = False
            counted()
            wave(lambda d: d.refresh_event if d.listens_refresh else None)
        elif sim["disturbance"] is not None:
            forced = [b for b in sim["disturbance"] if b in branch_ids]
            sim["disturbance"] = None
            for b in forced:
                open_branch(b, {"type": "disturbance"})
            counted()
            wave(lambda d: "forced-open" if d.listens_forced and d.attachment[1] in forced else None)
        elif any(d.alarm is not None and d.alarm[0] <= sim["now"] for d in devices):
            if sim["waves"] >= limits["maxWavesPerInstant"]:
                return finish({"type": "instant-unstable"})
            due = {}
            for d in devices:
                if d.alarm is not None and d.alarm[0] <= sim["now"]:
                    due[d.id] = d.alarm[1]
                    d.alarm = None
            counted()
            wave(lambda d: due.get(d.id))
        else:
            pending = [d.alarm[0] for d in devices if d.alarm is not None]
            if not pending:
                return finish({"type": "settled"})
            t = min(pending)
            if t > limits["horizon"]:
                return finish({"type": "horizon-reached"})
            sim["now"] = t
            sim["waves"] = 0


def protect(machines, case_name, load_factor, forced_out, under_voltage=True, settings=()):
    """The answer `POST /api/protection` gives, without `machines` (the
    artifacts verbatim, which this side has no reason to re-encode)."""
    clock = Clock()
    clock.start()
    net = build_net(case_name, load_factor)
    buses, branches = network_of(net)
    decls = layout(machines, net, under_voltage, list(settings))
    forced = list(dict.fromkeys(int(b) for b in forced_out))
    timeline = simulate(buses, branches, decls, machines, _Solver(net, clock), forced)
    clock.stop()
    return {
        "caseName": case_name,
        "loadFactor": load_factor,
        "forcedOut": forced,
        "underVoltage": under_voltage,
        "devices": [{"id": d["id"], "machine": d["machine"],
                     "attachment": ({"type": "branch", "branch": d["attachment"][1]} if d["attachment"][0] == "branch"
                                    else {"type": "bus", "bus": d["attachment"][1]}),
                     "settings": [{"config": k, "value": plain(v)} for k, v in d["settings"]]}
                    for d in decls],
        "timeline": timeline,
    }, clock
