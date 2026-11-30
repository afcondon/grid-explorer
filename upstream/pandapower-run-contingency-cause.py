import pandapower as pp, pandapower.networks as pn
from pandapower.contingency import run_contingency
net = pn.case30()
net.load.p_mw *= 2.0; net.load.q_mvar *= 2.0; net.gen.p_mw *= 2.0
net.gen.p_mw = net.gen.p_mw.clip(net.gen.min_p_mw, net.gen.max_p_mw)
lines = list(net.line.index)
res = run_contingency(net, {"line": {"index": lines}})
s = res["line"]
print("pandapower", pp.__version__)
print("summary, line 0: max", round(s["max_loading_percent"][0], 2), "cause", s["cause_element"][0], s["cause_index"][0])
best = None
for i in lines:
    net.line.at[i, "in_service"] = False
    try:
        pp.runpp(net); v = net.res_line.loading_percent.at[0]
        if i != 0 and (best is None or v > best[0]): best = (v, i)
    except pp.LoadflowNotConverged: pass
    net.line.at[i, "in_service"] = True
print("by hand, line 0: max", round(best[0], 2), "with line", best[1], "out")
