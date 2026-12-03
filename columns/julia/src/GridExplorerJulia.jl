# The program purejl generated (output-jl/), loaded as a package rather than
# included into Main, so that Julia precompiles it once, at build time, and
# caches the result; and a workload run then (Check.Entry.warmUp: one
# answer of each kind), so that the code a request needs is compiled and cached too.
# Measured in columns/julia/README.md, "Start-up".
module GridExplorerJulia

include(Base.joinpath(@__DIR__, "..", "output-jl", "loader.jl"))

import PrecompileTools

PrecompileTools.@compile_workload begin
    Check_Entry.warmUp(Base.normpath(Base.joinpath(@__DIR__, "..", "..", "..")))()
end

end
