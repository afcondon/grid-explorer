# Grid.PowerModels: PowerModels.jl, as far as this program uses it.
#
#   readCaseImpl   PowerModels.parse_file, the case as written (MW)
#   powerFlowImpl  PowerModels.update_data! with an operating point,
#                  propagate_topology_status!, compute_ac_pf (NLsolve, to
#                  the tolerance it is given), and
#                  calc_branch_flow_ac at its solution
#
# Library calls, and the copying of their dicts into Json. What the case
# means, the operating point, which buses are cut off, and what the answer
# says in pandapower's terms are decided in PureScript (Grid.PowerModels).
# The seam's contract is the Python column's: a number PowerModels gives as
# NaN (the flow on an open branch) crosses as `null`, and every number
# crosses as a Float64.
#
# Each power flow runs on a fresh deepcopy of the parsed case, so no solve
# can see another's changes and no lock is needed.

import PowerModels

# At load, not only when the module is precompiled: silence() sets a logger
# level, which a precompiled image does not keep.
PowerModels.silence()
__init__() = PowerModels.silence()

# Attribution counters, read by the timings (bench/compare.jl), as the
# Python column's PERF is read by native/compare.py. Not part of any answer.
#   foreign  time inside PowerModels' power flow and branch flows
#   seam     what crossing costs on this side: copying the case, applying
#            the operating point, and converting the request and the answer
const PERF = Base.Dict{Base.String, Base.Float64}("foreign" => 0.0, "seam" => 0.0, "solves" => 0.0)
perf_reset() = (PERF["foreign"] = 0.0; PERF["seam"] = 0.0; PERF["solves"] = 0.0; nothing)

const _CASES = Base.Dict{Base.String, Any}()

_case(path) = Base.get!(() -> PowerModels.parse_file(path), _CASES, path)

# Json in (Dict or PSObject, Vector, Float64, Bool, String, nothing) as
# PowerModels data: objects as Dict{String,Any}, whole numbers as Int (its
# status and type fields are Ints), other numbers as Float64.
function _data(j)
    if j isa Base.AbstractFloat
        return Base.isinteger(j) ? Base.Int(j) : Base.Float64(j)
    elseif j isa Base.AbstractVector
        return Any[_data(x) for x in j]
    elseif j isa PSObject || j isa Base.AbstractDict
        return Base.Dict{Base.String, Any}(Base.String(k) => _data(v) for (k, v) in j)
    end
    j
end

# PowerModels data out as Json: every number a Float64, NaN and the
# infinities as `nothing`.
function _json(x)
    if x isa Base.Bool || x === nothing || x isa Base.AbstractString
        return x
    elseif x isa Base.Real
        f = Base.Float64(x)
        return Base.isfinite(f) ? f : nothing
    elseif x isa Base.AbstractDict
        return Base.Dict{Base.String, Any}(Base.string(k) => _json(v) for (k, v) in x)
    elseif x isa Base.AbstractVector || x isa Base.Tuple
        return Any[_json(v) for v in x]
    end
    Base.string(x)
end

readCaseImpl(path) = _json(PowerModels.parse_file(path; validate = false))

function powerFlowImpl(path, update, ftol)
    t = Base.time_ns()
    data = Base.deepcopy(_case(path))
    PowerModels.update_data!(data, _data(update))
    PowerModels.propagate_topology_status!(data)
    t1 = Base.time_ns()
    result = PowerModels.compute_ac_pf(data; ftol = ftol)
    converged = result["termination_status"] === true
    flows = Base.Dict{Base.String, Any}()
    if converged
        PowerModels.update_data!(data, result["solution"])
        flows = PowerModels.calc_branch_flow_ac(data)
    end
    t2 = Base.time_ns()
    answer = if converged
        sol = result["solution"]
        Base.Dict{Base.String, Any}("converged" => true, "bus" => _json(sol["bus"]), "gen" => _json(sol["gen"]),
                                    "branch" => _json(flows["branch"]))
    else
        Base.Dict{Base.String, Any}("converged" => false, "bus" => Base.Dict(), "gen" => Base.Dict(), "branch" => Base.Dict())
    end
    PERF["foreign"] += (t2 - t1) / 1e9
    PERF["seam"] += ((t1 - t) + (Base.time_ns() - t2)) / 1e9
    PERF["solves"] += 1
    answer
end
