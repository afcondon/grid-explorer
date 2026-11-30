# The API over HTTP, as a browser meets it.
#
#   .venv/bin/python check/api.py        (after `make`; or `make check-api`)
#
# `native/compare.py` calls the generated modules in-process, so it sees
# nothing of the HTTP layer. This starts the API on a spare port and checks:
#
#   1. every endpoint answers strict JSON (no NaN, no Infinity, and no null:
#      the codecs omit an absent value rather than write one) at several
#      load factors;
#   2. a request the API should refuse is refused: a 4xx, a JSON body with
#      `success: false` and a reason, and never a solve at a default;
#   3. a branch named twice is taken out once;
#   4. requests in flight together do not change each other's answers;
#   5. the figures the README quotes are what the API answers, including the
#      protection timelines: one that settles with nothing tripped, line 9
#      out with shedding (it arrests the overload), the page's headline
#      (line 9 out without shedding: a reclose that fails to lockout; the
#      same figures check/page.mjs asserts), a reclose that holds, a
#      cascade, and a run the solver stops; and the page's sentence on
#      where the relays act (only line 9 at 0.7, 19 of 41 at 0.9);
#   6. the API will not start with a machine that does not decode.

import json
import os
import shutil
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


def has_null(value):
    if value is None:
        return True
    if isinstance(value, dict):
        return any(has_null(v) for v in value.values())
    if isinstance(value, list):
        return any(has_null(v) for v in value)
    return False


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
            if status != 200 or parsed is None or parsed.get("success") is not True or has_null(parsed):
                bad.append(f"{path}@{lf}:{status}")
        status, parsed, _ = call("/api/protection", {"forcedOut": [9], "loadFactor": lf})
        if status != 200 or parsed is None or parsed.get("success") is not True or has_null(parsed):
            bad.append(f"/api/protection@{lf}:{status}")
    check("four endpoints at five load factors answer strict JSON, with no null", not bad, ", ".join(bad))

    # 2. refusals
    refusals = [
        ("loadFactor=nan", "/api/contingency?loadFactor=nan", None, None),
        ("loadFactor=inf", "/api/network?loadFactor=inf", None, None),
        ("loadFactor=-1", "/api/network?loadFactor=-1", None, None),
        ("loadFactor=x", "/api/metrics?loadFactor=x", None, None),
        ("a body that is not JSON", "/api/protection", None, b"not json"),
        ("forcedOut not an array", "/api/protection", {"forcedOut": "abc"}, None),
        ("forcedOut [35.9]", "/api/protection", {"forcedOut": [35.9]}, None),
        ("a branch that does not exist", "/api/protection", {"forcedOut": [9999]}, None),
        ("no forcedOut", "/api/protection", {}, None),
        ("a loadFactor that is a string", "/api/protection", {"forcedOut": [9], "loadFactor": "x"}, None),
        ("a loadFactor in the body out of range", "/api/protection", {"forcedOut": [9], "loadFactor": 9}, None),
        ("underVoltage that is not a boolean", "/api/protection", {"forcedOut": [9], "underVoltage": "yes"}, None),
        ("settings not an array", "/api/protection", {"forcedOut": [9], "settings": {}}, None),
        ("a setting for no machine", "/api/protection",
         {"forcedOut": [9], "settings": [{"machine": "distance-relay", "config": "trip-delay-ms", "value": 1}]}, None),
        ("a setting for no device", "/api/protection",
         {"forcedOut": [9], "settings": [{"device": "oc-999", "config": "trip-delay-ms", "value": 1}]}, None),
        ("a setting the machine does not declare", "/api/protection",
         {"forcedOut": [9], "settings": [{"machine": "overcurrent-relay", "config": "trip-delay", "value": 1}]}, None),
        ("a setting of the wrong kind", "/api/protection",
         {"forcedOut": [9], "settings": [{"machine": "overcurrent-relay", "config": "trip-delay-ms", "value": True}]}, None),
        ("a negative setting", "/api/protection",
         {"forcedOut": [9], "settings": [{"device": "oc-39", "config": "trip-delay-ms", "value": -1}]}, None),
        ("a setting naming both a machine and a device", "/api/protection",
         {"forcedOut": [9], "settings": [{"machine": "overcurrent-relay", "device": "oc-39",
                                          "config": "trip-delay-ms", "value": 1}]}, None),
        ("a setting with no value", "/api/protection",
         {"forcedOut": [9], "settings": [{"machine": "overcurrent-relay", "config": "trip-delay-ms"}]}, None),
        ("a setting for an under-voltage relay that is switched off", "/api/protection",
         {"forcedOut": [9], "underVoltage": False,
          "settings": [{"device": "uv-7", "config": "shed-delay-ms", "value": 500}]}, None),
        ("an empty body", "/api/protection", None, b""),
        ("a body over 64 KB", "/api/protection", None, json.dumps({"forcedOut": [0] * 40000}).encode()),
        ("a setting given twice", "/api/protection",
         {"forcedOut": [9], "settings": [{"machine": "overcurrent-relay", "config": "trip-delay-ms", "value": 1000},
                                         {"machine": "overcurrent-relay", "config": "trip-delay-ms", "value": 3000}]}, None),
        ("a delay over an hour", "/api/protection",
         {"forcedOut": [9], "settings": [{"machine": "overcurrent-relay", "config": "dead-time-ms", "value": 2147483000}]}, None),
        ("eleven reclose attempts", "/api/protection",
         {"forcedOut": [9], "settings": [{"machine": "overcurrent-relay", "config": "reclose-attempts", "value": 11}]}, None),
        ("a fraction of a reclose attempt", "/api/protection",
         {"forcedOut": [9], "settings": [{"machine": "overcurrent-relay", "config": "reclose-attempts", "value": 0.5}]}, None),
        ("the retired /api/simulate", "/api/simulate", {"initialFailures": [9]}, None),
        ("no such route", "/api/nothing", None, None),
    ]
    for name, path, body, raw in refusals:
        status, parsed, text = call(path, body, raw)
        ok = (400 <= status < 500 and parsed is not None and parsed.get("success") is False
              and isinstance(parsed.get("error"), str) and parsed["error"] != "")
        check(f"refused: {name}", ok, f"{status} {text[:70]!r}")

    # 2a. settings whose pick-up and drop-out cross (review of 30 November,
    # R1): refused with both values named, whichever way they are reached.
    crossing = [
        ("an overcurrent pick-up of 90 % under the default drop-out of 95 %",
         [{"machine": "overcurrent-relay", "config": "pickup-percent", "value": 90}], ("pickup-percent 90", "dropout-percent 95")),
        ("an overcurrent drop-out of 200 % over the default pick-up of 100 %",
         [{"machine": "overcurrent-relay", "config": "dropout-percent", "value": 200}], ("pickup-percent 100", "dropout-percent 200")),
        ("a pick-up of 0 % on one relay only",
         [{"device": "oc-33", "config": "pickup-percent", "value": 0}], ("oc-33", "pickup-percent 0", "dropout-percent 95")),
        ("an under-voltage pick-up of 96 % over its drop-out of 95 %",
         [{"machine": "under-voltage-shedding", "config": "pickup-percent", "value": 96}], ("pickup-percent 96", "dropout-percent 95")),
    ]
    for name, settings, words in crossing:
        status, parsed, text = call("/api/protection", {"forcedOut": [9], "loadFactor": 0.7, "settings": settings})
        why = parsed.get("error", "") if parsed else ""
        check(f"refused: {name}, naming both values", status == 400 and parsed is not None
              and parsed.get("success") is False and all(w in why for w in words), f"{status} {why[:110]!r}")
    status, parsed, _ = call("/api/protection", {"forcedOut": [0], "loadFactor": 0.7, "settings": [
        {"machine": "overcurrent-relay", "config": "pickup-percent", "value": 70},
        {"machine": "overcurrent-relay", "config": "dropout-percent", "value": 65}]})
    check("pick-up and drop-out moved together, in order, run (70 % and 65 %)", status == 200 and parsed["success"], str(status))
    status, parsed, _ = call("/")
    check("GET / answers in the envelope", status == 200 and parsed is not None and parsed.get("success") is True
          and isinstance(parsed.get("data"), str) and parsed.get("error") == "", str(parsed)[:80])

    # 3. duplicates
    _, once, once_text = call("/api/protection", {"forcedOut": [9], "loadFactor": 0.7})
    _, twice, twice_text = call("/api/protection", {"forcedOut": [9, 9], "loadFactor": 0.7})
    opened_by_disturbance = [e for e in twice["data"]["timeline"]["entries"]
                             if e["type"] == "branch-opened" and e["cause"]["type"] == "disturbance"]
    check("a branch named twice is taken out once",
          twice["data"]["forcedOut"] == [9] and len(opened_by_disturbance) == 1 and once_text == twice_text,
          f"{twice['data']['forcedOut']}, {len(opened_by_disturbance)} opened")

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
    def cascade_text():
        _, parsed, text = call("/api/protection", {"forcedOut": [27], "loadFactor": 1.0})
        return text if parsed else None

    serial_cascade = cascade_text()
    under_load = [n1(0.9) for _ in range(3)]
    cascades_under_load = [cascade_text() for _ in range(3)]
    stop.set()
    for w in workers:
        w.join(timeout=120)
    check("N-1 answers the same with other requests in flight",
          all(a == serial for a in under_load))
    check("a protection run, which solves once per wave, answers the same with other requests in flight",
          serial_cascade is not None and all(c == serial_cascade for c in cascades_under_load))
    check("and those other requests are answered rightly too",
          wrong[0] == 0 and wrong[1] > 0, f"{wrong[0]} wrong of {wrong[1]}")

    # 5. the README's figures
    def near(a, b, tol=0.005):
        return abs(a - b) <= tol

    _, net07, _ = call("/api/network?loadFactor=0.7")
    n = net07["data"]
    slack = [g["pMw"] for g in n["generators"] if g["isSlack"]][0]
    slack_bus = [g["bus"] for g in n["generators"] if g["isSlack"]]
    set_points = sum(g["setPointMw"] for g in n["generators"] if not g["isSlack"])
    check("at 0.7: load 132.44, generation 133.59, losses 1.15 MW; the slack gives 17.62 MW,"
          " the five generators are set to 115.97 MW",
          near(n["totalLoadMw"], 132.44) and near(n["totalGenMw"], 133.59)
          and near(n["totalLossMw"], 1.15) and near(slack, 17.62) and near(set_points, 115.97)
          and slack_bus == [0],
          f"{n['totalLoadMw']:.2f} {n['totalGenMw']:.2f} {n['totalLossMw']:.2f} {slack:.2f} {set_points:.2f}")
    _, net12, _ = call("/api/network?loadFactor=1.2")
    capped = [g for g in net12["data"]["generators"] if not g["isSlack"] and g["setPointMw"] == g["maxPMw"]]
    check("at 1.2 the generator at bus 12 is held at its 40 MW limit, and only that one",
          [(g["bus"], g["setPointMw"]) for g in capped] == [(12, 40)],
          str([(g["bus"], g["setPointMw"]) for g in capped]))

    _, m07, _ = call("/api/metrics?loadFactor=0.7")
    t = m07["data"]["topology"]
    check("the graph at 0.7: 30 buses, 41 branches, average degree 2.733, max degree 7, diameter 6, connected",
          (t["busCount"], t["branchCount"], round(t["averageDegree"], 3), t["maxDegree"], t["diameter"],
           t["componentCount"]) == (30, 41, 2.733, 7, 6, 1), str(t))

    _, n1, _ = call("/api/contingency?loadFactor=0.7")
    r = n1["data"]
    by_outage = {v["outage"]: v for v in r["outages"]}
    check("N-1 at 0.7: 2 critical, 5 warning, 34 safe; nothing over a limit with nothing out,"
          " the heaviest line at 76.5 %",
          (r["criticalCount"], r["warningCount"], r["safeCount"]) == (2, 5, 34)
          and r["intact"]["overloads"] == [] and r["intact"]["underVoltages"] == []
          and near(r["intact"]["maxLoadingPercent"], 76.5, 0.05),
          f"{r['criticalCount']}/{r['warningCount']}/{r['safeCount']}")
    v33, v9, v15 = by_outage[33], by_outage[9], by_outage[15]
    check("line 33 out islands bus 25 and its 2.45 MW of load: critical",
          v33["severity"] == "critical" and v33["islandedBuses"] == [25] and near(v33["loadLostMw"], 2.45),
          f"{v33['severity']} {v33['islandedBuses']} {v33['loadLostMw']:.2f}")
    check("line 9 out puts line 39 over its rating (101.7 %): critical",
          v9["severity"] == "critical"
          and [(o["branch"], o["level"]) for o in v9["overloads"] if o["level"] == "critical"] == [(39, "critical")]
          and near(v9["maxLoadingPercent"], 101.72, 0.01),
          f"{v9['severity']} {v9['overloads']}")
    check("line 15 out strands the 25.9 MW generator at bus 12 and cuts off no load: a warning",
          v15["severity"] == "warning" and v15["islandedBuses"] == [12]
          and near(v15["generationLostMw"], 25.9) and v15["loadLostMw"] == 0,
          f"{v15['severity']} {v15['islandedBuses']} {v15['generationLostMw']:.2f}")
    worst39 = [b for b in r["branches"] if b["branch"] == 39][0]
    check("line 39's worst case under N-1 is 101.7 %, with line 9 out",
          worst39["worstOutage"] == 9 and near(worst39["worstLoadingPercent"], 101.72, 0.01),
          str(worst39))

    _, n1_09, _ = call("/api/contingency?loadFactor=0.9")
    _, n1_10, _ = call("/api/contingency?loadFactor=1.0")
    r9, r10 = n1_09["data"], n1_10["data"]
    intact9 = {o["branch"]: o for o in r9["intact"]["overloads"]}
    intact10 = {o["branch"]: o for o in r10["intact"]["overloads"]}
    check("at 0.9 line 9 carries 99.9 % with nothing out, and N-1 finds 20 critical outages",
          near(intact9[9]["loadingPercent"], 99.9, 0.05) and intact9[9]["level"] == "warning"
          and r9["criticalCount"] == 20,
          f"{intact9[9]['loadingPercent']:.2f} {r9['criticalCount']}")
    check("at 1.0 line 9 is over its rating with nothing out (111.8 %), and N-1 finds 12 critical",
          near(intact10[9]["loadingPercent"], 111.8, 0.05) and intact10[9]["level"] == "critical"
          and r10["criticalCount"] == 12,
          f"{intact10[9]['loadingPercent']:.2f} {r10['criticalCount']}")

    # The protection simulation. Helpers read a timeline the way a reader
    # of the page would.
    def run(body):
        status, parsed, _ = call("/api/protection", body)
        return parsed["data"] if status == 200 and parsed and parsed.get("success") else None

    def relay_trips(tl):
        return [(e["time"], e["branch"]) for e in tl["entries"]
                if e["type"] == "branch-opened" and e["cause"]["type"] == "device"]

    def recloses(tl):
        return [(e["time"], e["branch"]) for e in tl["entries"] if e["type"] == "branch-closed"]

    def sheds(tl):
        return [(e["time"], e["bus"], round(e["megawatts"], 2)) for e in tl["entries"] if e["type"] == "load-shed"]

    def moves(tl, device):
        return [(e["time"], e["from"], e["to"]) for e in tl["entries"]
                if e["type"] == "device-moved" and e["device"] == device]

    def state(tl, device):
        return [d["state"] for d in tl["final"]["devices"] if d["device"] == device][0]

    def last(tl):
        return tl["frames"][-1]

    def loading_at(tl, frame, branch):
        return [b["loadingPercent"] for b in tl["frames"][frame]["branches"] if b["branch"] == branch][0]

    def voltage_at(tl, frame, bus):
        return [b["voltagePu"] for b in tl["frames"][frame]["buses"] if b["bus"] == bus][0]

    headline = once["data"]
    tl = headline["timeline"]
    layout = headline["devices"]
    check("the answer carries both artifacts, a relay on each of the 41 branches and an"
          " under-voltage relay on each of the 20 buses with load",
          [m["id"] for m in headline["machines"]] == ["overcurrent-relay", "under-voltage-shedding"]
          and sum(1 for d in layout if d["machine"] == "overcurrent-relay") == 41
          and sum(1 for d in layout if d["machine"] == "under-voltage-shedding") == 20
          and all(d["settings"] == [] for d in layout),
          f"{len(layout)} devices")

    quiet = run({"forcedOut": [], "loadFactor": 0.7})["timeline"]
    check("intact at 0.7: one solve, no relay moves, settled at 0 s with 132.44 MW served",
          len(quiet["frames"]) == 1 and not any(e["type"] == "device-moved" for e in quiet["entries"])
          and quiet["termination"] == {"type": "settled"} and quiet["final"]["time"] == 0
          and near(last(quiet)["servedMw"], 132.44),
          f"{quiet['termination']} {len(quiet['frames'])} frames")
    radial = run({"forcedOut": [33], "loadFactor": 0.7})["timeline"]
    check("line 33 out at 0.7: bus 25 is cut off (2.45 MW lost), nothing trips, settled at 0 s",
          relay_trips(radial) == [] and radial["termination"] == {"type": "settled"}
          and [(e["buses"], round(e["megawatts"], 2)) for e in radial["entries"] if e["type"] == "buses-deenergised"]
          == [([25], 2.45)] and near(last(radial)["lostMw"], 2.45),
          str(radial["final"]["deenergisedBuses"]))

    # Line 9 out at 0.7, with shedding (the API's default): the disturbance
    # N-1 calls critical at the default operating point, in time.
    check("line 9 out at 0.7, shedding on: line 39 picks up at 101.7 % and bus 7 falls to 0.912 pu at 0 s",
          moves(tl, "oc-39")[0] == (0, "closed", "picked-up") and near(loading_at(tl, 1, 39), 101.72, 0.01)
          and moves(tl, "uv-7")[0] == (0, "normal", "timing") and near(voltage_at(tl, 1, 7), 0.912, 0.0005),
          f"{loading_at(tl, 1, 39):.2f} % {voltage_at(tl, 1, 7):.4f} pu")
    check("line 9 out at 0.7, shedding on: bus 7's relay sheds its 21.00 MW at 1.0 s, line 39 drops out at 1.0 s, before its 2 s"
          " delay; nothing trips, settled at 1.0 s, 111.44 MW served, nothing lost",
          sheds(tl) == [(1000, 7, 21.0)] and moves(tl, "oc-39")[1] == (1000, "picked-up", "closed")
          and relay_trips(tl) == [] and tl["termination"] == {"type": "settled"} and tl["final"]["time"] == 1000
          and near(last(tl)["servedMw"], 111.44) and near(last(tl)["shedMw"], 21.0) and last(tl)["lostMw"] == 0
          and len(tl["frames"]) == 3,
          f"{sheds(tl)} {relay_trips(tl)} {tl['termination']}")
    unshed = run({"forcedOut": [9], "loadFactor": 0.7, "underVoltage": False})["timeline"]
    # THE HEADLINE, which the page opens on and check/page.mjs asserts too.
    check("HEADLINE, line 9 out at 0.7 with shedding off: line 39 trips at 2.0 s (bus 7 and its 21.00 MW lost),"
          " recloses at 7.0 s onto the same overload, trips at 9.0 s and locks out; line 9 is taken out, not locked out",
          relay_trips(unshed) == [(2000, 39), (9000, 39)] and recloses(unshed) == [(7000, 39)]
          and state(unshed, "oc-39") == "locked-out" and state(unshed, "oc-9") == "taken-out"
          and unshed["final"]["deenergisedBuses"] == [7]
          and near(last(unshed)["lostMw"], 21.0) and unshed["termination"] == {"type": "settled"}
          and unshed["final"]["time"] == 9000,
          f"{relay_trips(unshed)} {recloses(unshed)} {state(unshed, 'oc-39')}")

    # The page's sentence on where the relays act. A run "sets the relays
    # going" when a device other than the forced line's own relay moves.
    def busy_outages(lf, under_voltage):
        busy = []
        for branch in range(41):
            tl = run({"forcedOut": [branch], "loadFactor": lf, "underVoltage": under_voltage})["timeline"]
            if any(e["type"] == "device-moved" and e["device"] != f"oc-{branch}" for e in tl["entries"]):
                busy.append(branch)
        return busy
    quiet_on, quiet_off, busy_09 = busy_outages(0.7, True), busy_outages(0.7, False), busy_outages(0.9, True)
    check("at 0.7 line 9 is the only single outage that sets a relay going, with shedding on or off;"
          " at 0.9, 19 of 41 do",
          quiet_on == [9] and quiet_off == [9] and len(busy_09) == 19,
          f"0.7 on {quiet_on}, off {quiet_off}; 0.9: {len(busy_09)}")

    holds = run({"forcedOut": [], "loadFactor": 1.0})["timeline"]
    check("intact at 1.0: line 9 (111.8 %) trips at 2.0 s, bus 7 sheds 30.00 MW at 3.0 s, line 9 recloses"
          " at 7.0 s and holds; the reclaim ends at 27 s and its count resets",
          relay_trips(holds) == [(2000, 9)] and sheds(holds) == [(3000, 7, 30.0)]
          and recloses(holds) == [(7000, 9)] and moves(holds, "oc-9")[-1] == (27000, "reclosing", "closed")
          and state(holds, "oc-9") == "closed"
          and [d["recloseAttemptsUsed"] for d in holds["final"]["devices"] if d["device"] == "oc-9"] == [0]
          and holds["termination"] == {"type": "settled"} and holds["final"]["time"] == 27000,
          f"{relay_trips(holds)} {sheds(holds)} {recloses(holds)}")

    cascade = run({"forcedOut": [27], "loadFactor": 1.0})["timeline"]
    check("line 27 out at 1.0: eight relay trips over 13 s, six recloses, lines 29 and 31 lock out,"
          " 47.50 MW shed at buses 7 and 20, bus 22 (3.20 MW) lost, settled at 33 s",
          relay_trips(cascade) == [(2000, 9), (2000, 28), (4000, 29), (4000, 30), (6000, 31), (8000, 34),
                                   (11000, 29), (13000, 31)]
          and len(recloses(cascade)) == 6
          and sorted(d["device"] for d in cascade["final"]["devices"] if d["state"] == "locked-out")
          == ["oc-29", "oc-31"] and state(cascade, "oc-27") == "taken-out"
          and sheds(cascade) == [(3000, 7, 30.0), (3000, 20, 17.5)]
          and cascade["final"]["deenergisedBuses"] == [22] and near(last(cascade)["lostMw"], 3.2)
          and cascade["termination"] == {"type": "settled"} and cascade["final"]["time"] == 33000
          and len(cascade["frames"]) == 11,
          f"{relay_trips(cascade)} {cascade['final']['time']}")
    no_reclose = run({"forcedOut": [27], "loadFactor": 1.0,
                      "settings": [{"machine": "overcurrent-relay", "config": "reclose-attempts", "value": 0}]})
    nr = no_reclose["timeline"]
    alarms = {e["device"]: e.get("alarm") for e in unshed["entries"]
              if e["type"] == "device-moved" and e["device"] == "oc-39" and e["to"] == "picked-up"}
    check("a relay's move carries the alarm it set: oc-39 picked up at 7.0 s is due to trip at 9.0 s",
          [e.get("alarm") for e in unshed["entries"] if e["type"] == "device-moved" and e["device"] == "oc-39"
           and e["to"] == "picked-up"] == [{"due": 2000, "fires": "trip-delay-elapsed"},
                                            {"due": 9000, "fires": "trip-delay-elapsed"}]
          and all("alarm" not in e for e in unshed["entries"] if e["type"] == "device-moved" and e["to"] == "locked-out"),
          str(alarms))
    check("the same with reclose-attempts 0: no recloses, every tripped relay locks out, 15.40 MW lost",
          recloses(nr) == [] and all(state(nr, f"oc-{b}") == "locked-out" for _, b in relay_trips(nr))
          and near(last(nr)["lostMw"], 15.4)
          and all(d["settings"] == [{"config": "reclose-attempts", "value": 0}]
                  for d in no_reclose["devices"] if d["machine"] == "overcurrent-relay"),
          f"{relay_trips(nr)} lost {last(nr)['lostMw']:.2f}")
    slow = run({"forcedOut": [9], "loadFactor": 0.7, "underVoltage": False,
                "settings": [{"machine": "overcurrent-relay", "config": "trip-delay-ms", "value": 4000},
                             {"device": "oc-39", "config": "trip-delay-ms", "value": 3000}]})
    check("a device's own setting beats its machine's: oc-39 at 3 s trips at 3.0 s and 11.0 s",
          relay_trips(slow["timeline"]) == [(3000, 39), (11000, 39)]
          and [d["settings"] for d in slow["devices"] if d["id"] == "oc-39"]
          == [[{"config": "trip-delay-ms", "value": 3000}]],
          str(relay_trips(slow["timeline"])))

    failed = run({"forcedOut": [40], "loadFactor": 1.2})["timeline"]
    check("line 40 out at 1.2: after the first trips the power flow does not converge; the run says"
          " solver-failed and keeps its timeline",
          failed["termination"] == {"type": "solver-failed", "detail": "the power flow did not converge"}
          and len(failed["frames"]) == 2 and relay_trips(failed) != [],
          f"{failed['termination']} {relay_trips(failed)}")
finally:
    api.terminate()
    api.wait(timeout=10)

# 6. a machine that does not decode stops the server
broken = os.path.join(ROOT, "build", "broken-machines")
shutil.rmtree(broken, ignore_errors=True)
shutil.copytree(os.path.join(ROOT, "devices", "machines"), broken)
with open(os.path.join(broken, "overcurrent-relay.json"), encoding="utf-8") as f:
    artifact = json.load(f)
artifact["initial"] = 7
with open(os.path.join(broken, "overcurrent-relay.json"), "w", encoding="utf-8") as f:
    json.dump(artifact, f)
refused_port = spare_port()
refusing = subprocess.Popen(
    [os.path.join(ROOT, ".venv", "bin", "python"), "columns/python/output-py"],
    cwd=ROOT, env={**os.environ, "GE_API_PORT": str(refused_port), "GE_MACHINES_DIR": broken},
    stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
)
try:
    code = refusing.wait(timeout=60)
    why = refusing.stderr.read().decode()
except subprocess.TimeoutExpired:
    refusing.kill()
    code, why = None, ""
check("a machine that does not decode stops the API at start-up",
      code not in (None, 0) and "overcurrent-relay.json does not decode" in why,
      f"exit {code}: {why.strip().splitlines()[-1][:90] if why.strip() else ''}")
shutil.rmtree(broken, ignore_errors=True)

print("\napi check: all passed" if failures == 0 else f"\napi check: {failures} failed")
sys.exit(0 if failures == 0 else 1)
