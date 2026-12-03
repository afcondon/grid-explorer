# The same analysis in plain Julia, with no PureScript in it: the control for
# the Julia column's timings (bench/compare.jl), as native/grid_native.py is
# for the Python column's.
#
# N-1 and metrics only, over PowerModels directly: its own loop over the
# outages, its own search for what is cut off, its own reading of a line's
# loading (pandapower's formula), the same rules as Grid.Contingency and
# Grid.Metrics. There is no protection reference in Julia: native/
# protection_native.py has a Glassbox interpreter of its own, and porting it
# was not worth the two rows it would time.

module Native

import PowerModels

PowerModels.silence()

const LIMITS = (criticalLoadingPercent = 100.0, warningLoadingPercent = 80.0, criticalVoltagePu = 0.90,
                warningVoltagePu = 0.95, worseningMarginPercent = 5.0, worseningMarginPu = 0.01)
const LOADING_RESOLUTION = 1.0e4
const VOLTAGE_RESOLUTION = 1.0e6
const FTOL = 1e-10   # 1e-8 MVA on a 100 MVA base, as the column uses

mutable struct Clock
    total::Float64
    foreign::Float64
    solves::Int
end
Clock() = Clock(0.0, 0.0, 0)
core(c::Clock) = c.total - c.foreign

const BASE = Dict{String, Any}()
const RAW = Dict{String, Any}()
base(path) = get!(() -> PowerModels.parse_file(path), BASE, path)
raw(path) = get!(() -> PowerModels.parse_file(path; validate = false), RAW, path)

ids(t) = sort!([parse(Int, k) for k in keys(t)])

# The case at a load factor: loads scaled, generator set-points scaled and
# clamped to their limits, the slack's left to the power flow.
function at_load_factor(path, lf)
    d = deepcopy(base(path))
    for (_, l) in d["load"]
        l["pd"] *= lf; l["qd"] *= lf
    end
    for (_, g) in d["gen"]
        g["pandapower_table"] == 2 || continue
        g["pg"] = clamp(g["pg"] * lf, g["pmin"], g["pmax"])
    end
    d
end

function live_buses(d)
    adj = Dict(b => Int[] for b in ids(d["bus"]))
    for (_, br) in d["branch"]
        br["br_status"] == 1 || continue
        push!(adj[br["f_bus"]], br["t_bus"]); push!(adj[br["t_bus"]], br["f_bus"])
    end
    seen = Set(g["gen_bus"] for (_, g) in d["gen"] if g["pandapower_table"] == 1 && g["gen_status"] == 1)
    frontier = collect(seen)
    while !isempty(frontier)
        b = pop!(frontier)
        for n in adj[b]
            n in seen || (push!(seen, n); push!(frontier, n))
        end
    end
    seen
end

# Solve, and read loadings (by line index, carrying flow, not the one out)
# and voltages (by bus index, live), or nothing if it did not converge.
function snapshot!(d, clock, in_service; out = nothing)
    live = live_buses(d)
    for (_, b) in d["bus"]
        b["bus_i"] in live || (b["bus_type"] = 4)
    end
    PowerModels.propagate_topology_status!(d)
    t = time()
    r = PowerModels.compute_ac_pf(d; ftol = FTOL)
    ok = r["termination_status"] === true
    if ok
        PowerModels.update_data!(d, r["solution"])
        flows = PowerModels.calc_branch_flow_ac(d)["branch"]
    end
    clock.foreign += time() - t
    clock.solves += 1
    ok || return nothing
    mva = d["baseMVA"]
    kv(b) = d["bus"][string(b)]["base_kv"]
    vm(b) = d["bus"][string(b)]["vm"]
    loading = Dict{Int, Float64}()
    for i in ids(d["branch"])
        br = d["branch"][string(i)]
        line = br["pandapower_index"]
        (in_service[line] && line != out && br["br_status"] == 1) || continue
        f = flows[string(i)]
        cur(p, q, b) = sqrt((p * mva)^2 + (q * mva)^2) / (vm(b) * kv(b)) / sqrt(3.0)
        loading[line] = max(cur(f["pf"], f["qf"], br["f_bus"]), cur(f["pt"], f["qt"], br["t_bus"])) / br["max_i_ka"] * 100.0
    end
    voltage = Dict{Int, Float64}(b - 1 => vm(b) for b in ids(d["bus"]) if b in live)
    (loading = loading, voltage = voltage)
end

loading_level(v) = v > LIMITS.criticalLoadingPercent ? "critical" : v > LIMITS.warningLoadingPercent ? "warning" : nothing
voltage_level(v) = v < LIMITS.criticalVoltagePu ? "critical" : v < LIMITS.warningVoltagePu ? "warning" : nothing
rank(l) = l == "critical" ? 0 : l == "warning" ? 1 : 2
function charged_loading(before, v)
    level = loading_level(v)
    level === nothing && return nothing
    (before === nothing || rank(level) < rank(loading_level(before))) && return level
    v - before > LIMITS.worseningMarginPercent ? level : nothing
end
function charged_voltage(before, v)
    level = voltage_level(v)
    level === nothing && return nothing
    (before === nothing || rank(level) < rank(voltage_level(before))) && return level
    before - v > LIMITS.worseningMarginPu ? level : nothing
end
at(per_unit, x) = floor(x * per_unit + 0.5)
function extreme(values, lower, per_unit)
    best = nothing
    for (k, v) in sort(collect(values); by = first)
        if best === nothing || (lower ? at(per_unit, v) < at(per_unit, best[2]) : at(per_unit, v) > at(per_unit, best[2]))
            best = (k, v)
        end
    end
    best
end
opt!(d, k, v) = (v === nothing || (d[k] = v); d)

function contingency(path, lf)
    clock = Clock()
    t0 = time()
    d0 = at_load_factor(path, lf)
    lines = sort([br for (_, br) in d0["branch"]]; by = br -> br["pandapower_index"])
    in_service = Dict(br["pandapower_index"] => br["br_status"] == 1 for br in lines)
    load_at = Dict{Int, Vector{Float64}}()
    for i in ids(d0["load"])
        l = d0["load"][string(i)]
        l["status"] == 1 && push!(get!(load_at, l["load_bus"] - 1, Float64[]), l["pd"] * d0["baseMVA"])
    end
    gen_at = Dict{Int, Vector{Float64}}()
    for (_, g) in d0["gen"]
        g["pandapower_table"] == 2 && g["gen_status"] == 1 && push!(get!(gen_at, g["gen_bus"] - 1, Float64[]), g["pg"] * d0["baseMVA"])
    end
    bus_ids = [b - 1 for b in ids(d0["bus"])]

    intact = snapshot!(deepcopy(d0), clock, in_service)
    il = intact === nothing ? Dict{Int, Float64}() : intact.loading
    iv = intact === nothing ? Dict{Int, Float64}() : intact.voltage
    intact_case = Dict{String, Any}(
        "converged" => intact !== nothing,
        "overloads" => [Dict("branch" => b, "level" => loading_level(v), "loadingPercent" => v) for (b, v) in sort(collect(il); by = first) if loading_level(v) !== nothing],
        "underVoltages" => [Dict("bus" => b, "level" => voltage_level(v), "voltagePu" => v) for (b, v) in sort(collect(iv); by = first) if voltage_level(v) !== nothing])
    w = extreme(il, false, LOADING_RESOLUTION); opt!(intact_case, "maxLoadingPercent", w === nothing ? nothing : w[2])
    w = extreme(iv, true, VOLTAGE_RESOLUTION); opt!(intact_case, "minVoltagePu", w === nothing ? nothing : w[2])

    verdicts = Dict{String, Any}[]
    worst_by_branch = Dict{Int, Tuple{Float64, Int}}()
    for br in lines
        out = br["pandapower_index"]
        in_service[out] || continue
        d = deepcopy(d0)
        d["branch"][string(br["index"])]["br_status"] = 0
        snap = snapshot!(d, clock, in_service; out = out)
        if snap === nothing
            push!(verdicts, Dict{String, Any}("outage" => out, "kind" => "line", "converged" => false, "severity" => "critical",
                                              "overloads" => [], "underVoltages" => [], "islandedBuses" => [],
                                              "loadLostMw" => 0.0, "generationLostMw" => 0.0))
            continue
        end
        for (b, v) in sort(collect(snap.loading); by = first)
            if !haskey(worst_by_branch, b) || at(LOADING_RESOLUTION, v) > at(LOADING_RESOLUTION, worst_by_branch[b][1])
                worst_by_branch[b] = (v, out)
            end
        end
        overloads = Dict{String, Any}[]
        for (b, v) in sort(collect(snap.loading); by = first)
            before = get(il, b, nothing)
            level = charged_loading(before, v)
            level === nothing || push!(overloads, opt!(Dict{String, Any}("branch" => b, "level" => level, "loadingPercent" => v), "intactLoadingPercent", before))
        end
        under = Dict{String, Any}[]
        for (b, v) in sort(collect(snap.voltage); by = first)
            before = get(iv, b, nothing)
            level = charged_voltage(before, v)
            level === nothing || push!(under, opt!(Dict{String, Any}("bus" => b, "level" => level, "voltagePu" => v), "intactVoltagePu", before))
        end
        islanded = [b for b in bus_ids if haskey(iv, b) && !haskey(snap.voltage, b)]
        load_lost = sum((sum(get(load_at, b, Float64[]); init = 0.0) for b in islanded); init = 0.0)
        gen_lost = sum((sum(get(gen_at, b, Float64[]); init = 0.0) for b in islanded); init = 0.0)
        severity = (load_lost > 0 || any(o["level"] == "critical" for o in overloads) || any(u["level"] == "critical" for u in under)) ? "critical" :
                   (!isempty(overloads) || !isempty(under) || gen_lost > 0) ? "warning" : "safe"
        v = Dict{String, Any}("outage" => out, "kind" => "line", "converged" => true, "severity" => severity,
                              "overloads" => overloads, "underVoltages" => under, "islandedBuses" => islanded,
                              "loadLostMw" => load_lost, "generationLostMw" => gen_lost)
        w = extreme(snap.loading, false, LOADING_RESOLUTION)
        w === nothing || (v["maxLoadingPercent"] = w[2]; v["worstLoadedBranch"] = w[1])
        w = extreme(snap.voltage, true, VOLTAGE_RESOLUTION)
        w === nothing || (v["minVoltagePu"] = w[2]; v["worstVoltageBus"] = w[1])
        push!(verdicts, v)
    end
    severity_of = Dict(v["outage"] => v["severity"] for v in verdicts)
    exposure = Dict{String, Any}[]
    for br in lines
        b = br["pandapower_index"]
        e = Dict{String, Any}("branch" => b)
        opt!(e, "intactLoadingPercent", get(il, b, nothing))
        haskey(worst_by_branch, b) && (e["worstLoadingPercent"] = worst_by_branch[b][1]; e["worstOutage"] = worst_by_branch[b][2])
        opt!(e, "outageSeverity", get(severity_of, b, nothing))
        push!(exposure, e)
    end
    ordered = sort(verdicts; by = v -> (rank(v["severity"]), -v["loadLostMw"],
                                        -(haskey(v, "maxLoadingPercent") ? at(LOADING_RESOLUTION, v["maxLoadingPercent"]) : -1.0), v["outage"]))
    count(s) = Base.count(v -> v["severity"] == s, verdicts)
    result = Dict{String, Any}("caseName" => "case30", "loadFactor" => lf, "limits" => Dict{String, Any}(String(k) => v for (k, v) in pairs(LIMITS)),
                               "intact" => intact_case, "totalOutages" => length(verdicts),
                               "criticalCount" => count("critical"), "warningCount" => count("warning"), "safeCount" => count("safe"),
                               "outages" => ordered, "branches" => exposure)
    clock.total = time() - t0
    result, clock
end

function metrics(path, lf)
    clock = Clock()
    t0 = time()
    d = at_load_factor(path, lf)
    in_service = Dict(br["pandapower_index"] => br["br_status"] == 1 for (_, br) in d["branch"])
    snap = snapshot!(d, clock, in_service)
    snap === nothing && error("case30 does not converge intact at $lf")
    buses = ids(d["bus"])
    adj = Dict(b => Set{Int}() for b in buses)
    for (_, br) in d["branch"]
        br["br_status"] == 1 || continue
        push!(adj[br["f_bus"]], br["t_bus"]); push!(adj[br["t_bus"]], br["f_bus"])
    end
    degrees = [length(adj[b]) for b in buses]
    function depths(root)
        dist = Dict(root => 0); frontier = [root]
        while !isempty(frontier)
            nxt = Int[]
            for b in frontier, n in adj[b]
                haskey(dist, n) || (dist[n] = dist[b] + 1; push!(nxt, n))
            end
            frontier = nxt
        end
        dist
    end
    reached = depths(first(buses))
    components = 1
    seen = Set(keys(reached))
    for b in buses
        b in seen && continue
        components += 1; union!(seen, keys(depths(b)))
    end
    diameter = components == 1 ? maximum(maximum(values(depths(b))) for b in buses) : 0
    loadings = [v for (_, v) in sort(collect(snap.loading); by = first)]
    mva = d["baseMVA"]
    total_load = sum(l["pd"] * mva for (_, l) in d["load"] if l["status"] == 1)
    total_gen = sum(g["pg"] * mva for (_, g) in d["gen"] if g["gen_status"] == 1)
    total_loss = sum(f["pf"] * mva + f["pt"] * mva for (_, f) in PowerModels.calc_branch_flow_ac(d)["branch"] if !isnan(f["pf"]))
    sorted = sort(loadings); n = length(sorted)
    median = n == 0 ? 0.0 : isodd(n) ? sorted[n ÷ 2 + 1] : (sorted[n ÷ 2] + sorted[n ÷ 2 + 1]) / 2
    result = Dict{String, Any}(
        "caseName" => "case30",
        "topology" => Dict{String, Any}("busCount" => length(buses), "branchCount" => Base.count(br -> br["br_status"] == 1, values(d["branch"])),
                                        "generatorCount" => Base.count(g -> g["gen_status"] == 1, values(d["gen"])),
                                        "averageDegree" => sum(degrees) / length(degrees), "maxDegree" => maximum(degrees),
                                        "diameter" => diameter, "componentCount" => components, "isConnected" => components <= 1),
        "loading" => Dict{String, Any}("maxLoadingPercent" => n == 0 ? 0.0 : maximum(loadings),
                                       "meanLoadingPercent" => n == 0 ? 0.0 : sum(loadings) / n,
                                       "medianLoadingPercent" => median,
                                       "overloadedCount" => Base.count(>(100.0), loadings),
                                       "totalLoadMw" => total_load, "totalGenMw" => total_gen, "totalLossMw" => total_loss,
                                       "lossPercent" => total_gen > 0 ? total_loss / total_gen * 100.0 : 0.0))
    clock.total = time() - t0
    result, clock
end

end
