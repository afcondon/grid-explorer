# Grid Explorer

**PureScript judges the network; pandapower does the physics.**

N-1 contingency analysis, a cascading-failure rule and topology metrics over
pandapower's `case30` (the MATPOWER case, a modified IEEE 30-bus system), with
a page to drive them: move the load factor, take out a line, see what the
network does. The operating point, the verdicts, the graph search and the
arithmetic are PureScript, compiled to Python by
[Pythia](https://github.com/afcondon/Pythia) (`purepy`). The power flows, and
the N-1 loop itself, are pandapower's.

## Build, check, run

```bash
make          # Python environment, API (PureScript -> Python), JS test column, page
make check    # the analysis on JS against Python; the API against its native reference; the page
make run      # API on 127.0.0.1:3033, page on http://localhost:3034
```

You need `spago`, `purs`, `node`, [`uv`](https://docs.astral.sh/uv/), and a
Pythia checkout with `purepy` built (`stack build` there). The Makefile looks
for it at `../../purescript-backends/purescript-python`; say
`make PYTHIA=/path/to/Pythia` if yours is elsewhere, or `make PUREPY=purepy` if
the binary is on your `PATH`. `make check` also needs Chrome.

Nothing built is committed: `make` produces the Python from the PureScript and
the page bundle from its source every time. The Python packages are pinned by
`uv.lock`.

## Layout

One shared core and one column per runtime, after
[polyglot-template](https://github.com/afcondon/polyglot-purescript-template):

```
api/src/                 THE CONTRACT, compiled into every column      FFI-free
  Grid/Types.purs          vocabulary and the network's wire types, with codecs
  Grid/Api.purs            routes, and every answer's type and codec
core/src/                THE ANALYSIS                                   FFI-free
  Grid/Solver.purs         the solver as an interface: three operations, their JSON
  Grid/Dispatch.purs       what a load factor means
  Grid/Network.purs        case + results -> the network the page draws
  Grid/Severity.purs       limits, what an outage is charged with, the verdict
  Grid/Contingency.purs    N-1: one sweep, then the verdicts
  Grid/Cascade.purs        trip, re-solve, repeat
  Grid/Graph.purs          BFS, components, degree, diameter
  Grid/Metrics.purs        topology + loading metrics
  Grid/Request.purs        what a request may ask
  Grid/Transcript.purs     record a solver's calls; answer from the record
  Grid/Scenarios.purs      the demo case, and the questions the JS test asks
columns/python/          the API server
  src/Main.purs            routes
  src/Grid/Pandapower.purs the solver: pandapower behind three foreign calls
  src/Server/              Flask and the environment
  src/Check/Entry.purs     entry points for native/compare.py and check/record.py
  ffi-py/                  the foreigns (pandapower, Flask, os.environ)
columns/node/            the same core on the stock JS backend, against a transcript
columns/web/             the page (Halogen; draws with D3 foreigns until phase 3)
native/                  the same analysis in plain Python, and the differ
serve.mjs                serves the page and forwards /api to the API
check/                   the HTTP check, the page check, the transcript recorder
```

**One codec per wire type.** `api/` declares each answer's type and one
`codec-argonaut` codec for it. The API encodes with that codec and prints with
`Data.Argonaut.Core.stringify`; the page parses and decodes with the same
codec. The Flask binding is handed text. Closed sets (`severity`, `busType`,
a branch's `kind`) are ADTs with their wire labels written in the codec. This
became possible when Pythia gained `Foreign.Object` and `Data.Argonaut.Core`
(Pythia ADR-0005).

**The core has no foreign import.** The analysis is handed a solver, a record
of three operations over JSON descriptions (`Grid.Solver`):

- `describe` a case: its buses, lines, transformers, loads and generators;
- `solve` one operating point, described in full (every load, every
  generator set-point, the branches out);
- `sweep` N-1: an operating point and the outages, in one call.

The Python column supplies pandapower (`Grid.Pandapower`). The JS test column
supplies a transcript. So `core/` compiles under the stock JavaScript backend,
and the same analysis source runs on both.

## The analysis on two backends

```bash
make check-js
  recorded 3,270,844 characters in 5.3 s: build/transcript.json
  PASS  the analysis on JavaScript gives Python's answers, byte for byte
        (186 solver calls replayed, 1364334 characters of answers)
```

`check/record.py` runs `Grid.Scenarios.answers` under purepy with a recording
solver: every network, metric and N-1 report at load factors 0.5, 0.7, 0.9,
1.0 and 1.2, and a cascade from each of the 41 branches at 0.7 and 1.0. It
writes down every call to pandapower with its answer, and the analysis's own
answers. `columns/node` runs the same scenarios, compiled by `purs`, with a
solver that answers from the record, and requires the same answers as text.
A request the record does not hold fails the test: the two runs asked
different questions.

This is the differential method the backends use one level down, applied to
this program's logic. It says the PureScript means the same thing on both
backends. It does not say the model is right.

## Endpoints

```bash
curl -s 'localhost:3033/api/network?loadFactor=0.7'      # solved state
curl -s 'localhost:3033/api/contingency?loadFactor=0.7'  # N-1 over every branch
curl -s 'localhost:3033/api/metrics?loadFactor=0.7'      # topology + loading
curl -s -X POST localhost:3033/api/simulate \
  -H 'Content-Type: application/json' \
  -d '{"initialFailures": [9], "loadFactor": 0.7}'       # cascade
```

Every answer is `{success, data, error}`; a refusal is a 4xx with
`{success: false, error}`. No answer contains `null`: an absent value is an
absent field.

## Running it under a supervisor

Two processes, each a prebuilt artifact that takes its port from the
environment and exits 0 on SIGTERM:

```bash
GE_API_PORT=3033 .venv/bin/python columns/python/output-py     # binds 127.0.0.1
GE_WEB_PORT=3034 GE_API_PORT=3033 node serve.mjs               # binds 0.0.0.0
```

`GE_API_HOST` and `GE_WEB_HOST` change the interfaces. The API holds no lock,
file or device, so stopping it is only letting go of the socket.

## What it shows, and how to check it

At the default operating point, **case30 at load factor 0.7**, the intact
network has nothing over a limit; its heaviest line is at 76.5 %. N-1 over the
41 branches gives **2 critical, 5 warning, 34 safe**:

- **line 33** out cuts off bus 25 and its 2.45 MW of load: critical;
- **line 9** out puts line 39 at 101.7 % of its rating: critical. It is also
  line 39's worst case under N-1, which is what the page will colour by;
- **line 15** out strands the generator at bus 12 (25.9 MW) and cuts off no
  load: a warning.

A cascade from line 9 trips line 39, islands bus 7 and sheds 21.00 MW, and
settles. The cascade the README used to lead with, from line 35, now trips
nothing: it came from the dispatch, not the load (see below).

The load factor is what makes it an experiment. N-1 counts (critical,
warning, safe) as `native/compare.py --sweep` prints them:

| load factor | 0.5 | 0.6 | 0.7 | 0.8 | 0.9 | 1.0 | 1.2 |
|---|---|---|---|---|---|---|---|
| N-1 | 1 / 2 / 38 | 1 / 3 / 37 | 2 / 5 / 34 | 3 / 11 / 27 | 20 / 7 / 14 | 12 / 8 / 21 | 17 / 18 / 6 |

The interesting points:

- **0.7**, the default: two outages matter, for two different reasons.
- **0.8**: line 9 reaches the warning level with nothing out.
- **0.9**: line 9 carries 99.9 % with nothing out. Almost any outage pushes it
  over 100 %, and each is charged with that new violation: 20 critical.
- **1.0**: line 9 is over its rating with nothing out (111.8 %). That
  violation belongs to the intact network and is reported there. An outage is
  charged with it only if it makes it more than 5 points worse, so the count
  falls to 12. The count is not monotonic in the load factor, and that is the
  rule doing what it says. It also means every cascade at 1.0 cascades,
  whichever branch is clicked: the intact network trips line 9 by itself.

None of that is asserted on trust. `check/api.py` asserts every figure in
this section over HTTP. `native/` holds a **second implementation of the same
analysis with no PureScript in it at all** (straight pandapower, networkx and
numpy, with its own N-1 loop rather than `run_contingency`), and
`native/compare.py` runs both and diffs every field:

```bash
make check-api                                 # correctness, sweep, independence, HTTP
.venv/bin/python native/compare.py --json      # machine-readable
```

All three scenarios agree field for field to 1e-9, including all 41 outage
verdicts and all 41 branch summaries. `--sweep` repeats the diff for N-1 at
seven load factors, metrics at five, and a cascade from each of the 41
branches at three.

**What that agreement is evidence of.** That the PureScript, compiled by
purepy, does what the Python does, and that pandapower's `run_contingency`
summary (each branch's worst loading and the outage that gives it) agrees
with a loop written by hand. It is not evidence that the model is right: the
reference was written to the same rules, by the same hand. See "What the
model is, and is not" below.

- **The power flow balances.** At 0.7: generation 133.59 − load 132.44 =
  1.15 MW, the reported losses.
- **The graph metrics match networkx.** Average degree 2.733, maximum
  degree 7, diameter 6, one component.

## N-1 through `run_contingency`

The N-1 loop used to be PureScript: 42 calls across the seam, each
marshalling about a thousand records from which the verdict read four
numbers. It is now one call, with a description of the sweep.

**What `run_contingency` gives.** In pandapower 3.5.6,
`pandapower.contingency.run_contingency(net, {"line": {"index": [...]}})`
opens each listed element in turn, solves, closes it again, and finally
solves the intact network. It returns a summary **per element over all the
outages**: for each branch, its intact loading, its maximum and minimum
loading under any outage, and the outage that gave the maximum
(`cause_element`, `cause_index`); for each bus, its minimum and maximum
voltage. It also has a verdict of its own: a flag per outage, "causes
overloading", against the case's `max_loading_percent`.

**What it does not give.** A row per outage. And its verdict is the one this
exhibit must not have: at load factor 1.0 the flag is set for all 41 outages,
because it compares against the limit without asking whether the intact
network already broke it. It does not count load or generation cut off.

**What was chosen.** `run_contingency` takes a
`contingency_evaluation_function`, the library's hook for replacing `runpp`.
Ours calls `runpp` and copies out the three quantities the verdict reads (bus
voltages, line and transformer loadings) for that outage. So one call to
`run_contingency` yields both the library's per-branch summary and a row per
outage, and crosses the seam once. The flag is not used. PureScript reads the
rows and decides:

- **Limits** (`Grid.Severity.defaultLimits`, sent with every answer): 100 %
  of rating is critical and 80 % a warning; 0.90 pu is critical and 0.95 pu a
  warning. Over-voltage is not checked.
- **What is charged to an outage.** A violation counts against an outage only
  if the intact network does not already have it at that level, or the
  outage makes it more than 5 percentage points (0.01 pu) worse. The intact
  network's own violations are reported separately (`intact`).
- **What is cut off.** A bus with a voltage intact and none with the branch
  out is islanded. Its load set-point is load lost; its generators'
  set-points are generation lost.
- **The verdict.** No solve, load lost, or a charged critical violation is
  critical. A charged warning, or generation lost, is a warning. Otherwise
  safe.

Each branch gets a summary the page can colour by: intact loading, worst
loading under N-1 and the outage that causes it (both from `run_contingency`),
and the verdict on taking it out.

Two properties are checked rather than assumed (`compare.py
--check-independence`): each of the sweep's 41 rows equals a single `runpp`
of that outage, and the sweep gives the same answer under either
independence strategy and from several threads at once.

## What the model is, and is not

Two independent reviews on 29 November 2026 (`reviews/`) found the physics to
be a toy presented as an analysis. Phase 1 of the rework fixed the dispatch
and the N-1 verdict. The cascade is still the toy, and phase 2 replaces it.

- **The load factor scales load and generation.** Every load's P and Q is
  multiplied by it. So is every generator's set-point except the slack's,
  clamped to the generator's `min_p_mw` and `max_p_mw`
  (`Grid.Dispatch`). At 1.2 the generator at bus 12 is held at its 40 MW
  limit. The slack (the external grid at bus 0) takes the rest: 17.62 MW at
  0.7, where the five generators are set to 115.97 MW. That is the case's own
  dispatch, scaled. It is pro rata, not economic: case30's cost table is all
  zeros, so there is no merit order to follow. The slack's own limit is not
  enforced; pandapower's power flow does not, and nothing here does.
  Before this phase the load factor scaled load only, the generators held
  their full-load set-points at every factor, and the reviews measured the
  slack absorbing 31.9 MW at 0.7. The line-35 cascade was produced by that.
- **N-1 opens every in-service branch, one at a time.** Generator outages
  are not part of it. Only the lower voltage limit is checked.
- **Lost load is critical, wherever it is.** The model has no notion of a
  radial feeder a planner has accepted: line 33 is the only supply to bus 25.
- **Stranded generation is a warning.** The slack makes it up, without
  limit. Whether that is acceptable depends on reserve, which the model does
  not have.
- **The cascade is a threshold rule.** Every branch over 100 % of its
  continuous rating trips at once; an island with no slack bus is shed whole,
  even if it has generators; there is no time, no protection delay, and no
  redispatch after a trip. Only under-voltage is checked.

It is fair to call it a steady-state N-1 screen and a topological cascade
over AC power flows, built to show analysis written in PureScript around a
solver in Python.

## What the seam carries

The foreign files hold calls into libraries (`ffi-py/`). Everything that is a
decision of ours is PureScript, and most of it moved there in this phase:
what a load factor means, which bus is the slack, a line's rating in MVA, the
transformer id offset (a transformer is branch `1000 + index`), which
elements count as energised and what stands in for a missing result, and the
totals. Bus positions are no longer computed in the solver: the page starts
its layout from a circle of its own.

Two things remain in `Grid_Pandapower_foreign.py` and are said in its header:
a result pandapower reports as NaN crosses as `null` (the seam's contract,
decoded as `Nothing`), and the working network is kept independent between
solves (below).

### The NaN bug, which the reference caught

The cascade above used to report **seven** lines lost over two rounds, and
this README said so. It was wrong, and no smoke test could have caught it
because the exhibit produced a plausible cascading picture either way.

Once a round islands part of the network, the closed branches inside that
island have no defined flow, and pandapower says so by reporting NaN. That
NaN crossed the seam into PureScript, where under purepy **`nan > 100.0`
evaluated to `true`**: `Ord Number` is `unsafeCompare`, which tries `<`,
then `==`, and answers `GT` for anything it cannot order.

The JavaScript backend inlines `>` at a concrete `Number` to the native
operator and answers `false`; only a comparison through the `Ord` dictionary
reaches `unsafeCompare`. purepy did not inline then, so it answered `true`.
Pythia#9 gave purepy the same inlining. A comparison through a dictionary
still answers `true` on every backend, so no NaN crosses the seam: a missing
result is `null` on the wire and `Nothing` in PureScript, and the network's
`energised` flags are derived from that, not from a comparison.

### Independence and the lock

`Grid.Solver`'s guarantee is that no mutable handle crosses the boundary, so
solves cannot depend on their order. The seam keeps one working network and
resets only the columns a description can touch, rather than deep-copying the
network per solve. `INDEPENDENCE = "restore" | "copy"` selects either, and the
claim is proven rather than asserted:

```bash
.venv/bin/python native/compare.py --check-independence
  PASS  restore == copy, spec by spec (45 specs and the N-1 sweep)
  PASS  N-1 solves forward == reversed
  PASS  N-1 solves forward == shuffled
  PASS  survives interleaving with other cases, specs and sweeps
  PASS  each of the sweep's 41 rows equals a single solve of that outage
  PASS  seven threads, two load factors and sweeps: every answer equals the serial one (0 wrong of 249)
```

The working network is shared, and the server answers on several threads,
so each solve and each sweep holds a lock. Without it, both reviewers measured
wrong answers marked `success: true`.

## What the architecture costs

Four ratios rather than one number, because they call for different fixes.
`.venv/bin/python native/compare.py`, median of three runs, on the Mac Mini
(M4), 29 November 2026, case30 at load factor 0.7:

| scenario | architecture tax | structural distortion | displaced compute | seam cost |
|---|---:|---:|---:|---:|
| contingency (42 solves, 1 crossing) | 1.05x | **0.97x** | 8.2 % | 0.6 % |
| metrics (1 solve) | 3.05x | **0.98x** | 74.6 % | 1.5 % |
| cascade from line 9 (2 solves) | 1.25x | **1.00x** | 31.1 % | 4.0 % |

The numbers move a few percent between runs; read the shape rather than the
third digit.

- **Architecture tax** is polyglot wall clock over native wall clock.
- **Structural distortion** is time inside pandapower here over time inside
  pandapower there, for the same answer. At 1.0 the seam did not deform the
  computation. That is the failure no in-process profiler can see.
- **Displaced compute** is the PureScript share of the polyglot wall clock.
  For contingency it now includes decoding the sweep's ~3,000 numbers and
  judging 41 outages; for metrics it is mostly PureScript walking a 30-node
  graph where the reference calls networkx.
- **Seam cost** is the Python side of crossing: resetting the working
  network, writing the description, copying results out.

With 42 crossings, contingency measured 1.15x on the Mini earlier the same
day (`REPORT.md`; the code it measured is in git history, not here); one
crossing brings it to about 1.05x. The
reference's N-1 is a hand loop, written with numpy columns rather than
pandas cell lookups: an earlier draft of it used `.at` per cell and made the
polyglot side look faster than native, which is a reason to look at the
reference, not a result.

Metrics' 3x is the cost of doing graph arithmetic in PureScript that networkx
does well. Whether that belongs in PureScript at all is open: the review of
November 2026 argues it does not. It is kept because the cascade uses the
same graph search to find islands.

## Why case30

**case14's thermal ratings are placeholders.** Every line reports the same
9900 MVA, reverse-engineered from a `max_i_ka` of 42 kA at 135 kV. Against
flows of ~100 MW that is roughly 1 % loading, so no contingency could ever
cross a threshold. case30 ships six distinct, real ratings, which is the
whole difference between an analysis and a green light.
