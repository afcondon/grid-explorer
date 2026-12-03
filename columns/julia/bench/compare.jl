# The Julia column's timings, by native/compare.py's method: the analysis as
# compiled by purejl, called in process, against the same analysis written
# in plain Julia (bench/native.jl), both over PowerModels. Median of REPS
# runs, after one untimed run of each to compile.
#
#   julia --project=columns/julia columns/julia/bench/compare.jl [reps]
#
# Four ratios, as there:
#   architecture tax       polyglot total / native total
#   structural distortion  time in PowerModels here / time in PowerModels there
#   displaced compute      PureScript's share of the polyglot wall clock
#   seam cost              crossing, on the Julia side, as a share of it
# and before them, the two must agree: every field, to 1e-9.
#
# The protection runs have no native Julia reference (bench/native.jl says
# why), so for them only the polyglot split is printed.

using GridExplorerJulia
const G = GridExplorerJulia
const E = G.Check_Entry
const PM = G.Grid_PowerModels
include(joinpath(@__DIR__, "native.jl"))

const ROOT = normpath(joinpath(@__DIR__, "..", "..", ".."))
const CASEDIR = joinpath(ROOT, "columns", "julia", "case")
const CASEFILE = joinpath(CASEDIR, "case30.m")
const REPS = length(ARGS) >= 1 ? parse(Int, ARGS[1]) : 3
const TOL = 1e-9

const SOLVER = E.solver(CASEDIR)()
const CASEDATA = E.caseData(SOLVER)()
const MACHINES = E.machines(joinpath(ROOT, "devices", "machines"))()

parse_json(s) = G.Data_Argonaut_Parser._jsonParser(e -> error(e), identity, s)

function timed(f)
    PM.perf_reset()
    t = time()
    r = f()
    total = time() - t
    r, (total = total, foreign = PM.PERF["foreign"], seam = PM.PERF["seam"],
        core = total - PM.PERF["foreign"] - PM.PERF["seam"], solves = Int(PM.PERF["solves"]))
end

poly_contingency(lf) = (r = timed(() -> E.contingency(SOLVER)(CASEDATA)(lf)()); (parse_json(E.encodeContingency(r[1])), r[2]))
poly_metrics(lf) = (r = timed(() -> E.metrics(SOLVER)(CASEDATA)(lf)()); (parse_json(E.encodeMetrics(r[1])), r[2]))
poly_protection(body) = (r = timed(() -> E.protection(SOLVER)(MACHINES)(CASEDATA)(body)()); (parse_json(E.encodeProtection(r[1])), r[2]))
native_stats(c) = (total = c.total, foreign = c.foreign, core = Native.core(c), solves = c.solves)

# Every field: keys, lengths, strings and booleans exactly, numbers to TOL.
function diff(a, b, path, out)
    if (a isa Number && !(a isa Bool)) && (b isa Number && !(b isa Bool))
        abs(a - b) <= TOL * max(1.0, abs(a), abs(b)) || push!(out, (path, a, b))
    elseif a isa AbstractVector && b isa AbstractVector
        length(a) == length(b) ? foreach(i -> diff(a[i], b[i], "$path[$(i-1)]", out), eachindex(a)) : push!(out, (path, length(a), length(b)))
    elseif (a isa G.PurejlRuntime.PSObject || a isa AbstractDict) && (b isa G.PurejlRuntime.PSObject || b isa AbstractDict)
        ka = sort(collect(String.(keys(a)))); kb = sort(collect(String.(keys(b))))
        ka == kb ? foreach(k -> diff(a[k], b[k], "$path.$k", out), ka) : push!(out, (path, ka, kb))
    else
        a == b || push!(out, (path, a, b))
    end
    out
end

median(xs) = (s = sort(xs); n = length(s); isodd(n) ? s[n ÷ 2 + 1] : (s[n ÷ 2] + s[n ÷ 2 + 1]) / 2)
ms(x) = lpad(string(round(x * 1000; digits = 1)), 8)

function report(name, poly, native)
    # One untimed run of each, so the timings are of compiled code.
    pr, _ = poly()
    native === nothing || native()
    pruns = [poly()[2] for _ in 1:REPS]
    p = (; (k => median([getfield(r, k) for r in pruns]) for k in (:total, :foreign, :seam, :core))...)
    println("\n=== $name ===")
    println("  solves:   polyglot $(pruns[1].solves)")
    println("  polyglot: total $(ms(p.total)) ms  = foreign $(ms(p.foreign)) + seam $(ms(p.seam)) + core $(ms(p.core))")
    println("  displaced compute      ", lpad(string(round(100 * p.core / p.total; digits = 1)), 6), " %")
    println("  seam cost              ", lpad(string(round(100 * p.seam / p.total; digits = 1)), 6), " %")
    if native !== nothing
        nr, _ = native()
        nruns = [native_stats(native()[2]) for _ in 1:REPS]
        n = (; (k => median([getfield(r, k) for r in nruns]) for k in (:total, :foreign, :core))...)
        bad = diff(pr, nr, "", Any[])
        println("  agreement with the native reference: ", isempty(bad) ? "IDENTICAL to $TOL" : "$(length(bad)) MISMATCHES")
        foreach(m -> println("    ", m), bad[1:min(end, 8)])
        println("  native:   total $(ms(n.total)) ms  = foreign $(ms(n.foreign))                    + core $(ms(n.core))")
        println("  architecture tax       ", lpad(string(round(p.total / n.total; digits = 2)), 6), "x")
        println("  structural distortion  ", lpad(string(round(p.foreign / n.foreign; digits = 2)), 6), "x")
        return isempty(bad)
    end
    println("  (no native Julia reference for protection: architecture tax and distortion not measured)")
    true
end

ok = true
println("Julia $(VERSION), $(Sys.cpu_info()[1].model), $(Sys.CPU_THREADS) threads; case30 at load factor 0.7; median of $REPS")
ok &= report("contingency (42 solves)", () -> poly_contingency(0.7), () -> Native.contingency(CASEFILE, 0.7))
ok &= report("metrics (1 solve)", () -> poly_metrics(0.7), () -> Native.metrics(CASEFILE, 0.7))
for (name, body) in (("protection, line 9 out at 0.7 (the headline)", """{"forcedOut": [9], "loadFactor": 0.7}"""),
                     ("protection, line 27 out at 1.0 (the longest cascade)", """{"forcedOut": [27], "loadFactor": 1.0}"""))
    global ok &= report(name, () -> poly_protection(body), nothing)
end
println()
println(ok ? "CORRECTNESS: the compiled analysis agrees with the native reference" : "CORRECTNESS: DIVERGED")
exit(ok ? 0 : 1)
