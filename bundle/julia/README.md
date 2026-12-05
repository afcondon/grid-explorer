# Grid Explorer, ready to run (Julia)

N-1 contingency analysis and a simulation of protection relays over
pandapower's `case30`, written in PureScript and compiled to Julia by
[Jurist](https://github.com/afcondon/Jurist), with
[PowerModels.jl](https://github.com/lanl-ansi/PowerModels.jl) doing the
power flows. This archive is the program already compiled, with its pages
already built: you need **Julia 1.13** and nothing else (no Node, no
PureScript, no Haskell, no Python). 1.13.3 is the version it is checked on,
and the one `Manifest.toml` was resolved with; 1.12 has not been tried.

## Run it

```bash
julia run.jl
```

The first run installs the Julia packages pinned by
`columns/julia/Manifest.toml` (PowerModels.jl, HTTP.jl and their
dependencies) into your Julia depot and precompiles them and the program:
several minutes, once. Later runs answer a few seconds after starting.

Then open **http://localhost:3036/**: the front page, the **Lab** at
`/lab/` (the demo itself: every answer is asked of PowerModels, live) and
**The Relays** at `/jl/stepper/` (a replay that runs in your browser). The
front page is the whole site's: it introduces this demo at `/jl/` and its
Python sibling at `/py/`. The API
answers under `/api/` on the same port. `GE_PORT=8000 julia run.jl` takes
another port. Ctrl-C stops it.

It listens on 127.0.0.1 only. `GE_API_HOST=0.0.0.0` opens it to your
network; the API has no authentication, so do that only where you trust the
network.

## What is here

```
run.jl                     installs the pinned packages, then starts the program:
                             pages and API in one process
columns/julia/             the program as a Julia package:
  output-jl/                 PureScript compiled to Julia by Jurist (the *_foreign.jl
                             files are the hand-written bindings to PowerModels,
                             HTTP.jl and the file system)
  Project.toml, Manifest.toml  its packages, pinned
  case/case30.m              the network: pandapower's case30, written out
columns/web/public/        the pages, built: the Lab, The Relays (with its recorded
                             power flows, from the Python column), the front page
devices/machines/          the two protection relays, as Glassbox state machines
BUILD-INFO                 the source commit and the Jurist commit that built it
```

Nothing here was edited by hand after compiling. The source, and how to
build all of this from it, is https://github.com/afcondon/grid-explorer;
`BUILD-INFO` names the commit. MIT licence (`LICENSE`).
