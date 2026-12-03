# The Julia column

**Write PureScript; use PowerModels.jl.** The same analysis as the Python
column (`core/`, `api/`, `devices/`, unchanged), compiled to Julia by
[Jurist](https://github.com/afcondon/Jurist) (`purejl`), with
[PowerModels.jl](https://github.com/lanl-ansi/PowerModels.jl) 0.21.7 solving
the power flows in pandapower's place, behind the same HTTP API. It is held
to the Python column's answers by checks (below): its own answers to 313
requests are the Python API's, every verdict, order, timeline and refusal
exactly, every number a solver computed to 1e-5 of the other's.

Its front door is the site's `/jl/` (`columns/web/public/jl/index.html`;
the root README, "The front page and the two doors"), whose figures
`check/landing.mjs` reads from this file. The Lab runs against it
unchanged: `make run-julia` serves the pages on :3036 over the Julia API on
:3035.

## Build and run

```bash
make julia            # needs julia (1.12 or later) and a Jurist checkout
make run-julia        # API on 127.0.0.1:3035, pages on http://localhost:3036/lab/
make check-julia      # the three checks below (all part of `make check`)
```

`JULIA=/path/to/julia` if it is not on your `PATH`; on Nix,
`nix build nixpkgs#julia-bin` gives one (Julia 1.13.3 is what was used).
`JURIST=/path/to/Jurist` for the checkout, built there with `stack build`.
It needs Jurist at or after afcondon/Jurist#15 (merged 3 December 2026):
the column's foreign file reads a JSON object, which earlier versions could
not give a foreign file.
`columns/julia/output-jl/PUREJL_REVISION` records which checkout and branch
built it.

`make julia` compiles the PureScript (`spago build`, then `purejl`),
instantiates the Julia packages pinned by `Project.toml` and `Manifest.toml`
(PowerModels 0.21.7, HTTP.jl, PrecompileTools), and precompiles the column
(about 20 s). Where there is no `julia`, `make`, `make julia` and `make
check` say `SKIP` with the reason and carry on: nothing else needs it.

The API is `julia --project=columns/julia columns/julia/main.jl`, with
`GE_API_PORT`, `GE_API_HOST`, `GE_MACHINES_DIR` as on Python and
`GE_CASES_DIR` (default `columns/julia/case`), started from the repository
root. It differs from the Python one in two ways a supervisor would notice:
it takes about 2.5 s to answer (below), and SIGTERM and SIGINT end it with
Julia's own exit codes, 143 and 130, not 0 (`stopOnSignal` does nothing
here). It answers one request at a time.

## Layout

```
src/Main.purs              the Python column's Main over another solver and binding, plus
                             `replay`, `record` and `warm-up` modes for the checks
src/Grid/PowerModels.purs  the solver: the translation, in PureScript, and the N-1 loop
src/Grid/PowerModels.jl    its foreign file: two calls into PowerModels
src/Server/                HTTP.jl (Http), the environment, reading a file
src/Check/Entry.purs       entry points for the timings and the precompile workload
src/GridExplorerJulia.jl   the generated program as a package, and its precompile workload
main.jl                    the entry point
case/                      the network: pandapower's case30, exported (below)
bench/                     timings: compare.jl, native.jl (the plain-Julia reference), startup.py
```

## The seam

The foreign file holds two calls, and everything that is a decision is in
`Grid.PowerModels`, in PureScript:

- `readCaseImpl`: `PowerModels.parse_file`, the case as written.
- `powerFlowImpl`: on a fresh copy of the case, `update_data!` with the
  operating point, `propagate_topology_status!`, `compute_ac_pf` to a stated
  tolerance, and `calc_branch_flow_ac` at its solution. A NaN crosses as
  `null`, every number as a Float64.

In PureScript: the case in `Grid.Solver`'s terms (which are pandapower's:
external grid and generators apart, lines rated by `max_i_ka`); the
operating point in PowerModels' terms (per unit, its ids); which buses have
no path to the slack (PowerModels must be told, as bus type 4, or it tries
to solve an island with no slack; pandapower leaves them without a result);
and PowerModels' answer read as pandapower reports a solve. Those reporting
rules were read off pandapower 3.5.6's answers and its
`results_branch.py`: a line's loading is the larger of its two end
currents, `sqrt(p² + q²) / (vm · kV) / √3` in kA, over `max_i_ka`; an open
line between live buses reports zeros, one touching a dead bus nothing; a
load reports its set-point if in service at a live bus and 0 otherwise; a
generator at a dead bus reports 0.

The tolerance is pandapower's default, 1e-8 MVA of mismatch, handed to
PowerModels' Newton solver (NLsolve's `ftol`) per unit. PowerModels'
default is 100 times looser, and with it the two columns differed by up to
8e-6 of a loading (at load factor 3.0).

**N-1 is a loop in PureScript.** PowerModels 0.21.7 has no contingency
analysis: its source (`src/`, read for this) has no function or mention of
one; its power-flow entry points are `compute_ac_pf`, `compute_dc_pf` and
the `solve_*` problems. The probe of December 2026 found the same of
JuliaGrid and of Sienna's PowerFlows. So `sweep` in `Grid.PowerModels` is
the intact network and then one `flows` call per outage, in PureScript, not
code in the foreign file. On Python, `sweep` is one call to pandapower's
`run_contingency`; the analysis above it (`Grid.Contingency`) is the same.

## The network

The Python column solves pandapower's `case30`. The Julia column reads
`case/case30.m`, which is that network written out as a MATPOWER file by
`case/export.py` (pandapower installed): the branch impedances from
pandapower's internal model (`to_ppc`), every other number from its element
tables, and two PowerModels extension tables for what MATPOWER has no
column for (each line's pandapower index and `max_i_ka`; whether a
generator row is pandapower's external grid or a generator, and its index),
which PowerModels' parser merges into its own rows. `make check-julia-case`
(in `make check`, needs pandapower but not Julia) regenerates it and
requires the committed file byte for byte.

The probe had used MATPOWER's own `case30.m`. Compared element by element
with pandapower's network, it is the same network: same buses, types,
loads, shunts, generators and their limits, branches and ratings. Every
difference is either conversion noise in the last bit (r, x or b of 28
branch fields, 1.2e-16 to 2.3e-16 relative; Bs at bus 24, 1.7e-16;
every rateA, about 1e-14, because pandapower stores a rating as `max_i_ka`
and converts back) or the slack generator's Pg (23.54 MW in MATPOWER, which
pandapower's external grid does not have and a power flow does not read).
pandapower keeps MATPOWER's bus *area* as its bus *zone*; the export writes
it back as the area. The export derives the file from pandapower anyway, so
the two columns are given the same doubles.

## How close

**The two columns solve the same network to about 1e-11.** Their answers
differ by more than that, by up to 3.3e-6 of a value, and that is
pandapower's: it stops its Newton iteration at its default tolerance. Run at
1e-13 MVA instead, pandapower agrees with this column to 1.4e-12 (load
factor 0.1, line 23 out), 8.2e-12 (0.1, line 24 out, the worst case at its
default) and 2.0e-13 (1.5, line 23 out).

**What is checked, and how** (`make check-julia`):

| check | compares | how |
|---|---|---|
| `check-julia-replay` | every recorded scenario (`Grid.Scenarios.answers`: networks, metrics, N-1 at nine load factors, 130 protection runs) on Julia, answered from Python's recorded pandapower answers | **exactly**: Python's answers as text, 6,180,948 characters |
| `check-julia-vectors` | the relays' Glassbox conformance vectors generated on Julia; the device scenarios, Julia against Node | **exactly**: byte for byte, 2 files; 320 lines |
| `check-julia-api` (`check/julia_api.py`) | the Julia API against the Python API, live, 313 requests: N-1 at every tenth from 0.1 to 3.0, networks and metrics at nine load factors, each of 41 branches out at six operating points with and without shedding, settings variants, a run that ends `solver-failed`, and refusals (400, 404, 405, 413) | statuses, keys, array lengths, strings, booleans, and numbers that are not a solver's (ids, counts, times, settings) **exactly**; so every verdict, ranking, timeline and refusal. A solver's numbers **to a tolerance**: within 1e-5 of each other, or 1e-6 apart |
| `check-julia-case` | `case/case30.m` against pandapower's case30 now | **exactly** |

The Lab in a browser against this API: `make check-bundle-julia` (in `make
check` where Julia runs) starts the Julia bundle and runs `check/page.mjs`
against it, the same drive of the page as against the Python API; and the
page says which backend it is talking to (`/api/backend`, Julia, Jurist,
PowerModels.jl).

The tolerance is three times the worst relative difference measured over
the request set and the 525 solver calls of the scenarios (3.3e-6, above);
the absolute floor of 1e-6 (a millionth of a MW, a percent or a per-unit
volt) is for numbers near zero, where a relative difference means nothing:
a line carrying 0.022 MW differs by 6.5e-6 of itself, 1.4e-7 MW. A run of
`check/julia_api.py` on 3 December 2026: 208,567 numbers equal exactly,
102,065 within the tolerance, none outside; largest relative difference
(over 1e-6 apart) 5.1e-7, largest absolute 1.2e-5 percentage points (a
branch's worst loading of 121.2 % at load factor 1.4).

**Rankings.** The discrete answers can only agree because `Grid.Contingency`
ranks at a stated resolution (1e-4 percentage points of loading, 1e-6 pu of
voltage) and breaks ties by id. Before that, outages 10 and 13, which load
the network the same, came out in an order decided by the solvers' last
digits, and the probe saw them swap. A tie that falls on both sides of a
step of that grid would still differ; the check would show it, and none
does. Thresholds are the other place a last digit could flip a discrete
answer (a loading of 100.000001 % against 99.999999 %); none does in the
request set, which is all the check can say.

## Start-up

`make julia` precompiles the generated program as a package
(`src/GridExplorerJulia.jl`) with a PrecompileTools workload (one N-1, one
metrics and one protection answer), so that loading it and answering the
first requests reuse compiled code. `bench/startup.py`, median of three
fresh starts on the Mac Mini (M4), 3 December 2026, seconds:

| | Python | Julia |
|---|---:|---:|
| start to answering `GET /` | 0.84 | 2.52 |
| first network | 0.020 | 0.237 |
| first N-1 | 0.404 | 0.189 |
| first protection run | 0.114 | 0.075 |
| second network | 0.014 | 0.004 |
| second N-1 | 0.402 | 0.121 |
| second protection run | 0.091 | 0.029 |

Before the package and the workload, the generated modules were included
into `Main` at every start: 12 s to load them (PowerModels and HTTP.jl
themselves load in 0.9 s), about 20 s before the API answered, then 3.8 s
for the first network. A sysimage (PackageCompiler) was not tried.

## What it costs

`bench/compare.jl`, by `native/compare.py`'s method: the analysis as
compiled, called in process, against `bench/native.jl`, the same N-1 and
metrics written in plain Julia over PowerModels (with which it agrees to
1e-9 in every field). Median of three after a run to compile, Mac Mini (M4),
Julia 1.13.3, 3 December 2026, case30 at 0.7:

| scenario | polyglot | native | architecture tax | structural distortion | displaced compute | seam cost |
|---|---:|---:|---:|---:|---:|---:|
| N-1 (42 solves) | 118.9 ms | 31.4 ms | 3.79x | 1.12x | 74.2 % | 11.2 % |
| metrics (1 solve) | 15.3 ms | 0.9 ms | 17.3x | 1.53x | 94.7 % | 2.6 % |
| protection, line 9 out at 0.7 (3 solves) | 20.7 ms | | not measured | not measured | 88.6 % | 5.0 % |
| protection, line 27 out at 1.0 (11 solves) | 57.4 ms | | not measured | not measured | 83.5 % | 6.3 % |

The same columns as the Python table in the root README, and they say
something different. On Python a power flow is about 9 ms of pandapower and
the PureScript is a small share; PowerModels solves case30 in about 0.4 ms,
so here the PureScript is most of the time, and the tax is large: 3.8x for
N-1, 17x for metrics. Part of the PureScript share is work Python does not
do in PureScript at all: reading PowerModels' answer as pandapower's
(pandapower hands back its own result tables), and the N-1 loop. The seam
cost here includes copying the case for every solve. Structural distortion
over 1 is time inside PowerModels on the polyglot side against the native
one for the same solves (1.12x for N-1; for metrics, one 0.4 ms solve, so a
ratio of small numbers). Against Python in absolute terms, the Julia column
answers N-1 3.4 times sooner (119 ms against 403 ms in-process; 0.12 s
against 0.40 s over HTTP) and every other request sooner once warm; the
PureScript itself runs slower on Julia than on Python for N-1 (88 ms
against 35 ms) and faster for metrics and protection.

There is no protection reference in Julia (`native/protection_native.py`
has a Glassbox interpreter of its own, about 150 lines, not ported), so
those rows have no tax.

## Not verified

- **Transformers.** case30 as pandapower has it has none, and the export
  and the translation refuse one. The Python column's case57 checks have no
  Julia counterpart.
- **Other cases.** Only case30 is exported.
- **Non-convergence beyond the request set.** One run in it ends
  `solver-failed` (line 40 out at 1.2) on both. pandapower and NLsolve are
  different Newton solvers and could disagree on whether a case near
  collapse converges; nothing here looks for such a case.
- **Concurrency.** The server answers one request at a time; a protection
  run holds it for tens of milliseconds.
- **Julia versions.** Built and checked with Julia 1.13.3 only.
