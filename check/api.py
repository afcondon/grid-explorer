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
#   3. a duplicate initial failure is counted once;
#   4. requests in flight together do not change each other's answers;
#   5. the figures the README quotes are what the API answers.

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
        status, parsed, _ = call("/api/simulate", {"initialFailures": [9], "loadFactor": lf})
        if status != 200 or parsed is None or parsed.get("success") is not True or has_null(parsed):
            bad.append(f"/api/simulate@{lf}:{status}")
    check("four endpoints at five load factors answer strict JSON, with no null", not bad, ", ".join(bad))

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
        ("a loadFactor that is a string", "/api/simulate", {"initialFailures": [9], "loadFactor": "x"}, None),
        ("a loadFactor in the body out of range", "/api/simulate", {"initialFailures": [9], "loadFactor": 9}, None),
        ("an empty body", "/api/simulate", None, b""),
        ("no such route", "/api/nothing", None, None),
    ]
    for name, path, body, raw in refusals:
        status, parsed, text = call(path, body, raw)
        ok = (400 <= status < 500 and parsed is not None and parsed.get("success") is False
              and isinstance(parsed.get("error"), str) and parsed["error"] != "")
        check(f"refused: {name}", ok, f"{status} {text[:70]!r}")

    # 3. duplicates
    _, once, _ = call("/api/simulate", {"initialFailures": [9], "loadFactor": 0.7})
    _, twice, _ = call("/api/simulate", {"initialFailures": [9, 9], "loadFactor": 0.7})
    check("a branch named twice is one failure",
          twice["data"]["totalLinesLost"] == once["data"]["totalLinesLost"] == 1
          and twice["data"]["initialFailures"] == [9],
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

    c9 = once["data"]
    check("a cascade from line 9 at 0.7 trips line 39, islands bus 7 and sheds 21.00 MW",
          [s["trippedLines"] for s in c9["steps"]] == [[39]]
          and [s["islandedBuses"] for s in c9["steps"]] == [[7]]
          and near(c9["totalLoadLostMw"], 21.0) and c9["converged"],
          str([(s["trippedLines"], s["islandedBuses"], s["loadShedMw"]) for s in c9["steps"]]))
    _, c35, _ = call("/api/simulate", {"initialFailures": [35], "loadFactor": 0.7})
    check("line 35 out at 0.7 trips nothing (the old headline cascade)",
          c35["data"]["totalLinesLost"] == 0 and c35["data"]["totalLoadLostMw"] == 0)
finally:
    api.terminate()
    api.wait(timeout=10)

print("\napi check: all passed" if failures == 0 else f"\napi check: {failures} failed")
sys.exit(0 if failures == 0 else 1)
