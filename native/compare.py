# The exhibit against its control: same answers, and what the architecture costs.
#
#   python3 native/compare.py            # correctness + performance
#   python3 native/compare.py --json     # machine-readable, for a CI gate
#
# Runs each scenario twice — once through the PureScript core with pandapower
# behind the seam, once through `grid_native.py`, which is the same analysis
# written straight in Python with no PureScript anywhere. Two things come out.
#
# CORRECTNESS. Every field of every case is compared. This is a differential
# test at the application level, the same move the backends make one level down
# when they diff a Julia run against a JavaScript one. It is a far stronger
# check than "did the endpoint return something", and it has already earned its
# keep: it caught the old cascade tripping de-energised branches, because
# `nan > 100.0` is `true` under PureScript's `Ord Number`.
#
# The protection simulation's reference (`protection_native.py`) has a small
# Glassbox interpreter of its own; every mode first holds it to the machines'
# conformance vectors (`devices/vectors/`), so that a disagreement in a
# timeline is a simulation's, not an interpreter's.
#
# PERFORMANCE, as four ratios rather than one number, because they call for
# different fixes:
#
#   architecture tax       poly_total / native_total
#       what the approach costs. The headline honest number.
#   structural distortion  poly_foreign / native_foreign
#       ~1 expected. Above 1 means the seam made us call pandapower BADLY —
#       and this is invisible to in-process profiling, which would report
#       "the library dominates, the architecture is clean" while the exhibit
#       ran ten times slower than it needed to.
#   displaced compute      poly_core / poly_total
#       analysis sitting in the wrong language.
#   seam cost              poly_seam / poly_total
#       crossing overhead proper: the per-solve deepcopy and the marshalling.
#
# A bad tax with distortion ~1 says PureScript is doing work it shouldn't. A
# bad tax with distortion of 5 says the boundary is in the wrong place. Without
# the control you cannot tell those apart, and they call for opposite fixes.

import argparse
import json
import os
import random
import statistics
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
GENERATED = os.path.join(ROOT, "columns", "python", "output-py")
FFI = os.path.join(ROOT, "columns", "python", "ffi-py")

sys.path.insert(0, HERE)
sys.path.insert(0, GENERATED)

import grid_native as native  # noqa: E402
import protection_native as protection  # noqa: E402

try:
    import Check_Entry as ENTRY  # noqa: E402
    import Grid_Pandapower_foreign as SEAM  # noqa: E402
except ImportError as e:
    sys.exit(
        f"Generated PureScript not importable ({e}).\n"
        "Build it first, from the repository root:\n"
        "    make api"
    )

CASE = "case30"
LOAD_FACTOR = 0.7
INITIAL_FAILURE = 9
TOL = 1e-9
MACHINES_DIR = os.path.join(ROOT, "devices", "machines")
VECTORS_DIR = os.path.join(ROOT, "devices", "vectors")

# The case's elements and the device artifacts cross once, as they do in the
# API, outside every timer.
CASE_DATA = ENTRY.caseData()
MACHINES = ENTRY.machines(MACHINES_DIR)()
NATIVE_MACHINES = protection.load_machines(MACHINES_DIR)


# ------------------------------------------------------------------- running


def _timed(fn):
    """Wall clock around a polyglot run, with the seam's counters read out."""
    SEAM.perf_reset()
    t0 = time.perf_counter()
    result = fn()
    total = time.perf_counter() - t0
    return result, {
        "total": total,
        "foreign": SEAM.PERF["foreign"],
        "seam": SEAM.PERF["seam"],
        "core": total - SEAM.PERF["foreign"] - SEAM.PERF["seam"],
        "solves": SEAM.PERF["solves"],
    }


# Each polyglot run is timed up to the PureScript value it returns; printing
# that value as JSON (its `Grid.Api` codec) is outside the timer, as the
# reference builds no JSON. The comparison is of the printed JSON, read back.


def poly_contingency(load_factor=LOAD_FACTOR):
    result, stats = _timed(lambda: ENTRY.contingency(CASE_DATA)(load_factor)())
    return json.loads(ENTRY.encodeContingency(result)), stats


def poly_metrics(load_factor=LOAD_FACTOR):
    result, stats = _timed(lambda: ENTRY.metrics(CASE_DATA)(load_factor)())
    return json.loads(ENTRY.encodeMetrics(result)), stats


def poly_protection(request):
    """`request` is the body `POST /api/protection` takes, checked and run by
    the same PureScript the API runs."""
    text = json.dumps(request)
    result, stats = _timed(lambda: ENTRY.protection(MACHINES)(CASE_DATA)(text)())
    return json.loads(ENTRY.encodeProtection(result)), stats


def native_protection(request):
    return protection.protect(NATIVE_MACHINES, CASE, request.get("loadFactor", LOAD_FACTOR),
                              request["forcedOut"], request.get("underVoltage", True),
                              request.get("settings", []))


def check_vectors():
    """The reference's Glassbox interpreter against the committed vectors."""
    checked, alarms, failures = protection.check_vectors(MACHINES_DIR, VECTORS_DIR)
    ok = not failures and checked > 0 and alarms > 0
    print(("  PASS  " if ok else "  FAIL  ")
          + f"the reference's Glassbox interpreter replays {checked} conformance vectors and {alarms} alarms"
          + (f" ({len(failures)} wrong, first: {failures[0]})" if failures else ""))
    return 0 if ok else 1


def _native_stats(clock):
    return {
        "total": clock.total,
        "foreign": clock.foreign,
        "seam": 0.0,
        "core": clock.core,
        "solves": clock.solves,
    }


# --------------------------------------------------------------- correctness


def diff(path, a, b, out):
    """Structural comparison. Floats within TOL; everything else exact."""
    if isinstance(a, float) or isinstance(b, float):
        try:
            if abs(float(a) - float(b)) > TOL:
                out.append((path, a, b))
        except (TypeError, ValueError):
            out.append((path, a, b))
    elif isinstance(a, dict) and isinstance(b, dict):
        for k in sorted(set(a) | set(b)):
            if k not in a or k not in b:
                out.append((f"{path}.{k}", a.get(k, "<missing>"), b.get(k, "<missing>")))
            else:
                diff(f"{path}.{k}", a[k], b[k], out)
    elif isinstance(a, list) and isinstance(b, list):
        if len(a) != len(b):
            out.append((f"{path}.length", len(a), len(b)))
        for i, (x, y) in enumerate(zip(a, b)):
            diff(f"{path}[{i}]", x, y, out)
    elif a != b:
        out.append((path, a, b))
    return out


def _strip(d, drop):
    return {k: v for k, v in d.items() if k not in drop}



# ------------------------------------------------------ independence property


def check_independence():
    """Prove `Grid.Solver`'s ordering guarantee, rather than asserting it.

    The seam keeps ONE working network and resets the mutable columns before
    each solve, instead of deep-copying the reference network per call. The
    guarantee documented is a property of the INTERFACE: no mutable handle
    crosses the boundary, so solves cannot depend on the order they were
    issued in. So the check is behavioural: every spec gives the same answer
    whichever strategy is used and whatever ran before it, and the sweep's
    rows are the answers single solves give.
    """
    case14 = ENTRY.describe("case14")()
    case57 = ENTRY.describe("case57")()

    def spec(lf=LOAD_FACTOR, out=(), shed=(), described=CASE_DATA):
        return ENTRY.solveSpecJson(described)(lf)(list(out))(list(shed))

    def solve(s):
        return json.dumps(SEAM.solveImpl(s), sort_keys=True)

    sweep_spec = ENTRY.sweepSpecJson(CASE_DATA)(LOAD_FACTOR)
    sweep = [spec(out=[i]) for i in range(41)]
    mixed = sweep + [
        spec(out=[35, 30, 32, 34], shed=[24, 25, 26, 28, 29]),
        spec(lf=1.2, out=[3], shed=[4], described=case14),
        spec(lf=1.0, out=[1000]),
        spec(lf=0.9, out=[7], described=case57),
    ]

    def flows(s):
        return json.dumps(SEAM.flowsImpl(s), sort_keys=True)

    def run(strategy, specs):
        SEAM.INDEPENDENCE = strategy
        SEAM._WORK_CACHE.clear()
        return ([solve(s) for s in specs] + [flows(s) for s in specs]
                + [json.dumps(SEAM.sweepImpl(sweep_spec), sort_keys=True)])

    checks = []
    checks.append((f"restore == copy, spec by spec ({len(mixed)} specs, solved and as flows, and the N-1 sweep)",
                   run("copy", mixed) == run("restore", mixed)))

    SEAM.INDEPENDENCE = "restore"
    SEAM._WORK_CACHE.clear()
    fwd = {i: solve(spec(out=[i])) for i in range(41)}

    SEAM._WORK_CACHE.clear()
    rev = {}
    for i in reversed(range(41)):
        rev[i] = solve(spec(out=[i]))
    checks.append(("N-1 solves forward == reversed", fwd == rev))

    order = list(range(41))
    random.Random(7).shuffle(order)
    SEAM._WORK_CACHE.clear()
    shf = {i: solve(spec(out=[i])) for i in order}
    checks.append(("N-1 solves forward == shuffled", fwd == shf))

    # The real hazard: other cases, other spec shapes, and a sweep in between.
    inter = {}
    for i in order:
        inter[i] = solve(spec(out=[i]))
        SEAM.solveImpl(spec(out=[35, 30, 32, 34], shed=[24, 25, 26, 28, 29]))
        SEAM.solveImpl(spec(lf=1.2, out=[3], shed=[4], described=case14))
        if i % 10 == 0:
            SEAM.sweepImpl(ENTRY.sweepSpecJson(CASE_DATA)(1.0))
    checks.append(("survives interleaving with other cases, specs and sweeps", fwd == inter))

    # The sweep's rows are what single solves give: run_contingency's loop and
    # our hook change nothing about the answer for each outage.
    swept = SEAM.sweepImpl(sweep_spec)
    single = {i: SEAM.solveImpl(spec(out=[i])) for i in range(41)}
    rows_agree = all(
        o["row"]["lineLoadingPercent"] == [None if x is None else x["loadingPercent"]
                                           for x in single[int(o["outage"]["index"])]["lines"]]
        and o["row"]["busVoltagePu"] == [None if x is None else x["voltagePu"]
                                         for x in single[int(o["outage"]["index"])]["buses"]]
        for o in swept["outages"]
    )
    intact = SEAM.solveImpl(spec())
    intact_agrees = swept["intact"]["lineLoadingPercent"] == [x["loadingPercent"] for x in intact["lines"]]
    checks.append((f"each of the sweep's {len(swept['outages'])} rows equals a single solve of that outage",
                   rows_agree and intact_agrees))

    # `flows` is `solve` narrowed, nothing more: the same numbers for every
    # spec, including ones with islands (None where the solve has none).
    def narrowed(full):
        if not full["converged"]:
            return {"converged": False, "busVoltagePu": [], "lineLoadingPercent": [], "transformerLoadingPercent": []}
        pick = lambda rows, k: [None if r is None else r[k] for r in rows]
        return {"converged": True, "busVoltagePu": pick(full["buses"], "voltagePu"),
                "lineLoadingPercent": pick(full["lines"], "loadingPercent"),
                "transformerLoadingPercent": pick(full["transformers"], "loadingPercent")}
    checks.append((f"flows equals solve, narrowed, for each of {len(mixed)} specs",
                   all(SEAM.flowsImpl(s) == narrowed(SEAM.solveImpl(s)) for s in mixed)))

    # Several threads at once, as the server runs them. Each thread issues the
    # solves in its own order while others solve a different load factor or
    # sweep; every answer must equal the single-threaded one. This is the case
    # that failed in service on 29 November 2026, before the seam took a lock.
    import threading

    other = {i: solve(spec(lf=0.5, out=[i])) for i in range(41)}
    swept_text = json.dumps(swept, sort_keys=True)
    wrong = []
    asked = [0]

    def worker(seed, load_factor, expected):
        mine = list(range(41))
        random.Random(seed).shuffle(mine)
        for i in mine:
            asked[0] += 1
            if solve(spec(lf=load_factor, out=[i])) != expected[i]:
                wrong.append((seed, i))

    def sweeper():
        for _ in range(3):
            asked[0] += 1
            if json.dumps(SEAM.sweepImpl(sweep_spec), sort_keys=True) != swept_text:
                wrong.append(("sweep",))

    # Protection runs solve once per wave, so other requests interleave
    # between one run's solves. Each run must still be the serial one.
    runs = [HEADLINE, LONGEST, {"forcedOut": [15], "loadFactor": 1.0}]
    serial_runs = [ENTRY.encodeProtection(ENTRY.protection(MACHINES)(CASE_DATA)(json.dumps(r))()) for r in runs]

    def protector(seed):
        order = list(range(len(runs))) * 2
        random.Random(seed).shuffle(order)
        for i in order:
            asked[0] += 1
            text = ENTRY.encodeProtection(ENTRY.protection(MACHINES)(CASE_DATA)(json.dumps(runs[i]))())
            if text != serial_runs[i]:
                wrong.append(("protection", seed, i))

    threads = [threading.Thread(target=worker, args=(s, lf, exp))
               for s, (lf, exp) in enumerate([(LOAD_FACTOR, fwd), (0.5, other)] * 3)]
    threads.append(threading.Thread(target=sweeper))
    threads += [threading.Thread(target=protector, args=(s,)) for s in (11, 12)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    checks.append((f"ten threads, two load factors, sweeps and protection runs: every answer equals the serial one"
                   f" ({len(wrong)} wrong of {asked[0]})", not wrong))

    for label, ok in checks:
        print(("  PASS  " if ok else "  FAIL  ") + label)
    return 0 if all(ok for _, ok in checks) else 1


# ------------------------------------------------------------------- sweep


HEADLINE = {"forcedOut": [INITIAL_FAILURE], "loadFactor": LOAD_FACTOR}
LONGEST = {"forcedOut": [27], "loadFactor": 1.0}

PROTECTION_LOAD_FACTORS = (0.6, 0.7, 0.8, 0.9, 1.0, 1.2)

_EVERY_RELAY = "overcurrent-relay"
PROTECTION_VARIATIONS = [
    ("intact at 1.0", {"forcedOut": [], "loadFactor": 1.0}),
    ("intact at 0.7", {"forcedOut": [], "loadFactor": 0.7}),
    ("line 9 out at 0.7, no under-voltage relays", {"forcedOut": [9], "loadFactor": 0.7, "underVoltage": False}),
    ("line 9 out at 1.0, no under-voltage relays", {"forcedOut": [9], "loadFactor": 1.0, "underVoltage": False}),
    ("line 27 out at 1.0, no reclose", {"forcedOut": [27], "loadFactor": 1.0, "settings": [
        {"machine": _EVERY_RELAY, "config": "reclose-attempts", "value": 0}]}),
    ("line 27 out at 1.0, three recloses", {"forcedOut": [27], "loadFactor": 1.0, "settings": [
        {"machine": _EVERY_RELAY, "config": "reclose-attempts", "value": 3}]}),
    ("line 15 out at 1.0, trip delay 4 s, oc-29 at 1 s", {"forcedOut": [15], "loadFactor": 1.0, "settings": [
        {"machine": _EVERY_RELAY, "config": "trip-delay-ms", "value": 4000},
        {"device": "oc-29", "config": "trip-delay-ms", "value": 1000}]}),
    ("line 39 out at 0.8, shedding a dead bus", {"forcedOut": [39], "loadFactor": 0.8, "settings": [
        {"machine": "under-voltage-shedding", "config": "shed-on-dead-bus", "value": True}]}),
    ("lines 9 and 35 out at 0.8", {"forcedOut": [9, 35], "loadFactor": 0.8}),
    ("lines 27, 15 and 9 out at 1.2", {"forcedOut": [27, 15, 9], "loadFactor": 1.2}),
    ("line 9 out at 0.7, UV pickup 80 %", {"forcedOut": [9], "loadFactor": 0.7, "settings": [
        {"machine": "under-voltage-shedding", "config": "pickup-percent", "value": 80}]}),
]


def eventful(report):
    """A relay opened a breaker or a load was shed."""
    return any(e["type"] == "load-shed" or (e["type"] == "branch-opened" and e["cause"]["type"] == "device")
               for e in report["timeline"]["entries"])


def outline(report):
    """One line: what opened, what reclosed, what was shed or lost, how it ended."""
    tl = report["timeline"]
    trips = sum(1 for e in tl["entries"] if e["type"] == "branch-opened" and e["cause"]["type"] == "device")
    closes = sum(1 for e in tl["entries"] if e["type"] == "branch-closed")
    locked = sum(1 for d in tl["final"]["devices"] if d["state"] == "locked-out")
    last = tl["frames"][-1] if tl["frames"] else {"shedMw": 0.0, "lostMw": 0.0}
    return (f"{trips} trips, {closes} recloses, {locked} locked out, {last['shedMw']:.2f} MW shed,"
            f" {last['lostMw']:.2f} MW lost, {tl['termination']['type']} at {tl['final']['time'] / 1000:g} s,"
            f" {len(tl['frames'])} frames")


def check_sweep():
    """Agreement away from the one demo point.

    The timed comparison runs at case30, 0.7, line 9. This runs the same
    diff, every field, across load factors and from every branch: N-1 at
    seven load factors, metrics at five, and the protection simulation with
    each of the 41 branches out at five, plus settings and layouts that
    exercise reclose, lockout and shedding differently. It says nothing about whether the model is
    right: both arms were written to the same rules. It says the PureScript
    does what the Python does, and that pandapower's `run_contingency`
    summary agrees with a loop written by hand.
    """
    failures = 0
    for lf in (0.5, 0.6, 0.7, 0.8, 0.9, 1.0, 1.2):
        poly, _ = poly_contingency(lf)
        nat, _ = native.contingency(CASE, lf)
        bad = diff("contingency", poly, nat, [])
        failures += bool(bad)
        print(("  PASS  " if not bad else "  FAIL  ")
              + f"N-1 at {lf}: {len(poly['outages'])} outages and {len(poly['branches'])} branches, every field"
              + f"  [{poly['criticalCount']} critical, {poly['warningCount']} warning, {poly['safeCount']} safe]"
              + (f" ({len(bad)} mismatches, first {bad[0]})" if bad else ""))
    # pandapower's own verdict, for contrast: the flag `run_contingency` sets
    # on an outage that leaves anything over its limit. It does not ask
    # whether the intact network was already over, which is why it is not
    # used (README, "N-1 through run_contingency").
    from pandapower.contingency.contingency import run_contingency
    for lf in (0.7, 1.0):
        net = native.build_net(CASE, lf)
        summary = run_contingency(net, {"line": {"index": list(net.line.index)}}, write_to_net=False)
        flagged = int(summary["line"]["causes_overloading"].sum())
        # The README says the flag is set on every outage at 1.0.
        held = lf != 1.0 or flagged == len(net.line)
        failures += not held
        print(("  PASS  " if held else "  FAIL  ")
              + f"pandapower's own flag at {lf}: {flagged} of {len(net.line)} outages 'cause overloading'"
              f"  [ours: {poly_contingency(lf)[0]['criticalCount']} critical]")
    for lf in (0.5, 0.7, 1.0, 1.2, 2.0):
        poly, _ = poly_metrics(lf)
        nat, _ = native.metrics(CASE, lf)
        bad = diff("metrics", poly, nat, [])
        failures += bool(bad)
        print(("  PASS  " if not bad else "  FAIL  ") + f"metrics at {lf}, every field"
              + (f" ({len(bad)} mismatches, first {bad[0]})" if bad else ""))
    failures += check_vectors()
    for lf in PROTECTION_LOAD_FACTORS:
        bad_from, moved = [], []
        for line in range(41):
            request = {"forcedOut": [line], "loadFactor": lf}
            poly, _ = poly_protection(request)
            nat, _ = native_protection(request)
            if diff("protection", _strip(poly, {"machines"}), nat, []):
                bad_from.append(line)
            if eventful(poly):
                moved.append(line)
        failures += bool(bad_from)
        print(("  PASS  " if not bad_from else "  FAIL  ")
              + f"protection with each of 41 branches out at {lf}, every field"
              + f"  [a relay trips or a load is shed with {moved or 'none'} out]"
              + (f" (differs with {bad_from} out)" if bad_from else ""))
    for label, request in PROTECTION_VARIATIONS:
        poly, _ = poly_protection(request)
        nat, _ = native_protection(request)
        bad = diff("protection", _strip(poly, {"machines"}), nat, [])
        failures += bool(bad)
        print(("  PASS  " if not bad else "  FAIL  ") + f"protection, {label}, every field"
              + f"  [{outline(poly)}]"
              + (f" ({len(bad)} mismatches, first {bad[0]})" if bad else ""))
    return 1 if failures else 0


# ---------------------------------------------------------------------- main


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--json", action="store_true", help="machine-readable output")
    ap.add_argument("--reps", type=int, default=3, help="timed repetitions (median)")
    ap.add_argument("--sweep", action="store_true",
                    help="correctness only, across load factors and from every branch")
    ap.add_argument("--check-independence", action="store_true",
                    help="prove the restore strategy equals the deepcopy one")
    args = ap.parse_args()

    if args.check_independence:
        return check_independence()
    if args.sweep:
        return check_sweep()

    scenarios = [
        # Every case, every field. This scenario used to drop `cases` before
        # comparing while the README said all 41 were diffed; a reviewer
        # corrupted every case in the reference and it still printed IDENTICAL.
        ("contingency", poly_contingency, lambda: native.contingency(CASE, LOAD_FACTOR),
         set(), None),
        ("metrics", poly_metrics, lambda: native.metrics(CASE, LOAD_FACTOR),
         set(), None),
        # `machines` is the artifacts verbatim, which the reference has no
        # reason to re-encode; everything else is the run.
        ("protection, line 9 out at 0.7 (the headline)",
         lambda: poly_protection(HEADLINE), lambda: native_protection(HEADLINE), {"machines"}, None),
        ("protection, line 27 out at 1.0 (the longest cascade)",
         lambda: poly_protection(LONGEST), lambda: native_protection(LONGEST), {"machines"}, None),
    ]
    failures = check_vectors()

    report = {"case": CASE, "loadFactor": LOAD_FACTOR, "scenarios": {}}

    for name, poly_fn, nat_fn, drop, _ in scenarios:
        poly_runs, nat_runs = [], []
        poly_result = nat_result = None
        for _ in range(args.reps):
            poly_result, pstat = poly_fn()
            poly_runs.append(pstat)
            nat_result, nclock = nat_fn()
            nat_runs.append(_native_stats(nclock))

        med = lambda runs, k: statistics.median(r[k] for r in runs)
        p = {k: med(poly_runs, k) for k in ("total", "foreign", "seam", "core")}
        n = {k: med(nat_runs, k) for k in ("total", "foreign", "core")}
        p["solves"] = poly_runs[0]["solves"]
        n["solves"] = nat_runs[0]["solves"]

        mismatches = diff(name, _strip(poly_result, drop), _strip(nat_result, drop), [])
        if mismatches:
            failures += 1

        ratios = {
            "architectureTax": p["total"] / n["total"] if n["total"] else None,
            "structuralDistortion": p["foreign"] / n["foreign"] if n["foreign"] else None,
            "displacedCompute": p["core"] / p["total"] if p["total"] else None,
            "seamCost": p["seam"] / p["total"] if p["total"] else None,
        }
        report["scenarios"][name] = {
            "polyglot": p, "native": n, "ratios": ratios,
            "mismatches": [{"path": m[0], "polyglot": m[1], "native": m[2]} for m in mismatches],
        }

        if not args.json:
            print(f"\n=== {name} ===")
            print(f"  agreement: {'IDENTICAL' if not mismatches else str(len(mismatches)) + ' MISMATCHES'}")
            for m in mismatches[:8]:
                print(f"    {m[0]}: polyglot={m[1]!r} native={m[2]!r}")
            if len(mismatches) > 8:
                print(f"    … and {len(mismatches) - 8} more")
            print(f"  solves:   polyglot {p['solves']}   native {n['solves']}")
            print(f"  polyglot: total {p['total']*1000:8.1f} ms"
                  f"  = foreign {p['foreign']*1000:7.1f}"
                  f" + seam {p['seam']*1000:7.1f}"
                  f" + core {p['core']*1000:7.1f}")
            print(f"  native:   total {n['total']*1000:8.1f} ms"
                  f"  = foreign {n['foreign']*1000:7.1f}"
                  f"                   + core {n['core']*1000:7.1f}")
            print(f"  architecture tax       {ratios['architectureTax']:6.2f}×"
                  "   (polyglot total / native total)")
            print(f"  structural distortion  {ratios['structuralDistortion']:6.2f}×"
                  "   (same library, both sides — ~1.0 is clean)")
            print(f"  displaced compute      {ratios['displacedCompute']*100:6.1f} %"
                  "   (PureScript share of polyglot wall clock)")
            print(f"  seam cost              {ratios['seamCost']*100:6.1f} %"
                  "   (restore + marshalling)")

    if args.json:
        print(json.dumps(report, indent=2))
    else:
        print("\n" + ("=" * 68))
        print("CORRECTNESS: " + ("all scenarios identical to the native reference"
                                 if not failures else f"{failures} scenario(s) DIVERGED"))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
