# Grid Explorer, ready to run: the API and the pages from one Julia process.
#
#   julia run.jl             then open http://localhost:3036/
#   GE_PORT=8000 julia run.jl
#
# The first run installs the packages pinned by columns/julia/Manifest.toml
# (PowerModels.jl and HTTP.jl among them) into your Julia depot and
# precompiles them and the program: several minutes, once. After that it
# answers within a few seconds of starting.
#
# It starts the program in columns/julia/output-jl, which is PureScript
# compiled to Julia by Jurist, exactly as the repository builds it, with the
# pages (columns/web/public) served by the same process.

cd(@__DIR__)

import Pkg
Pkg.activate(joinpath(@__DIR__, "columns", "julia"); io = devnull)
Pkg.instantiate()

port = get(ENV, "GE_PORT", "3036")
ENV["GE_API_PORT"] = port
get!(ENV, "GE_STATIC_DIR", joinpath("columns", "web", "public"))
get!(ENV, "GE_MACHINES_DIR", joinpath("devices", "machines"))
get!(ENV, "GE_CASES_DIR", joinpath("columns", "julia", "case"))
host = get!(ENV, "GE_API_HOST", "127.0.0.1")

shown = host in ("127.0.0.1", "0.0.0.0") ? "localhost" : host
println("Grid Explorer: once it says 'Serving on', open http://$shown:$port/")
println("  the Lab:        http://$shown:$port/lab/")
println("  The Relays:     http://$shown:$port/jl/stepper/")
println("  Ctrl-C stops it.")
flush(stdout)

empty!(ARGS)
using GridExplorerJulia
GridExplorerJulia.Main_.main()
