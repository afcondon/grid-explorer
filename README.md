# Grid Explorer

**PureScript expresses the analysis; pandapower does the physics.**

N-1 contingency, cascading failure and topology metrics over pandapower's
`case30` (the MATPOWER case, a modified IEEE 30-bus system), with a page to drive them: move the load factor, take out a
line, watch what the network does. The loops, the classification, the graph
search and the arithmetic are PureScript, compiled to Python by
[Pythia](https://github.com/afcondon/Pythia) (`purepy`). The only thing behind
a `foreign import` in the analysis is one call: *solve this network*.

## Build, check, run

```bash
make          # Python environment, API (PureScript -> Python), page
make check    # the API against its native reference; the page in a headless browser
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
api/src/                 THE CONTRACT, compiled into both columns     FFI-free
  Grid/Types.purs          vocabulary: buses, branches, a solve
  Grid/Api.purs            routes, and the type of every answer
core/src/                the analysis
  Grid/Severity.purs       the violation rule                         FFI-free
  Grid/Graph.purs          BFS, components, degree, diameter          FFI-free
  Grid/Contingency.purs    the N-1 loop
  Grid/Cascade.purs        trip, re-solve, repeat
  Grid/Metrics.purs        topology + loading metrics                 FFI-free
  Grid/Solver.purs         THE SEAM: one foreign import
  Server/Flask.purs        the HTTP binding
  Server/Env.purs          port and interface from the environment
columns/python/          the API server
  src/Main.purs            routes, answered at Grid.Api's types
  ffi-py/                  the foreigns (pandapower, Flask, os.environ)
columns/web/             the page (Halogen)
  src/GE/                  decodes at Grid.Api's types; draws with D3 foreigns
native/                  the same analysis in plain Python, and the differ
serve.mjs                serves the page and forwards /api to the API
check/page.mjs           the headless page check
```

`api/` is the reason the page and the server cannot drift apart: both are
compiled from it, so a field renamed there fails the build of whichever side
was not changed. That is not hypothetical. For four months the page decoded
`data.network.buses` while the server answered `data.buses`, and nothing
noticed, because each side kept its own copy of the shape. See `REPORT.md`.

## Endpoints

```bash
curl -s 'localhost:3033/api/network?loadFactor=0.7'      # solved state
curl -s 'localhost:3033/api/contingency?loadFactor=0.7'  # N-1 over every branch
curl -s 'localhost:3033/api/metrics?loadFactor=0.7'      # topology + loading
curl -s -X POST localhost:3033/api/simulate \
  -H 'Content-Type: application/json' \
  -d '{"initialFailures": [35], "loadFactor": 0.7}'      # cascade
```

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

At the default operating point — **case30 at load factor 0.7** — N-1 returns
**4 critical, 8 warning, 29 safe** across 41 branches. Taking out line 35
cascades: lines 30, 32 and 34 trip and buses 24, 25, 26, 28 and 29 island in
round 0; three lines lost, 11.55 MW shed, and the cascade settles.

None of that is asserted on trust. `native/` holds a **second implementation of
the same analysis with no PureScript in it at all** — straight pandapower,
networkx and numpy — and `native/compare.py` runs both and diffs every field:

```bash
make check-api                                 # correctness, sweep, independence, HTTP
.venv/bin/python native/compare.py --json      # machine-readable
```

All three scenarios agree field for field to 1e-9, including all 41
contingency cases and all 16 metric fields. `--sweep` repeats the diff at five
load factors and for a cascade started from each of the 41 branches.

**What that agreement is evidence of.** That the PureScript, compiled by
purepy, does what the Python does. It is not evidence that the model is
right: the reference was written to the same rules, by the same hand. See
"What the model is, and is not" below.

Until 29 November 2026 the comparison dropped the contingency cases before
diffing them, while this README said they were compared. A reviewer changed
every case in the reference and it still printed IDENTICAL. The cases did
agree; the check that claimed to show it did not exist.

- **The power flow balances.** Generation 133.73 − load 132.44 = 1.29 MW, the
  reported losses.
- **The graph metrics match networkx.** avgDegree 2.733, maxDegree 7,
  diameter 6, one component — the reference computes these with `nx.diameter`
  and friends, and the PureScript agrees.

### The reference has already earned its keep

The cascade above used to report **seven** lines lost over two rounds, and this
README said so. It was wrong, and no smoke test could have caught it because
the exhibit produced a plausible cascading picture either way.

Once a round islands part of the network, the closed branches inside that
island have no defined flow, and pandapower says so by reporting NaN. That NaN
crossed the seam into PureScript, where under purepy **`nan > 100.0`
evaluates to `true`**: `Ord Number` is `unsafeCompare`, which tries `<`, then
`==`, and answers `GT` for anything it cannot order.

This README used to say that was "identical on the JavaScript backend; not a
purepy divergence, and it was verified as such". It is not, and it was not. A
reviewer compiled the expression both ways on 29 November 2026: the JavaScript
backend inlines `>` at a concrete `Number` to the native operator and answers
`false`; only a comparison through the `Ord` dictionary reaches
`unsafeCompare`. purepy did not inline then, so it answered `true`. So the
cascade bug would not have happened on JavaScript: it was a divergence in
Pythia. Pythia#9, merged the same day, gives purepy the same inlining, and a
concrete comparison with NaN is now `false` on both. The `energised` flag
stays: a comparison through a dictionary still answers `true`, on every
backend.

So every de-energised branch read as "over its thermal rating" and the cascade
tripped it. The fix is in two places, both of which are now stated contracts:
the seam substitutes a defined value and sets an `energised` flag (see
`_num` in `Grid_Solver_foreign.py`), and the core filters on that flag rather
than trusting a comparison (`Grid.Types.inServiceLines`).

The same NaNs were also travelling to the browser as bare `NaN` tokens, which
are not valid JSON — `JSON.parse` rejects them. Two things now hold that
shut: the JSON encoder refuses a number that is not finite, and
`check/api.py` parses every endpoint's answer with `parse_constant` set to
raise. (This paragraph used to credit `compare.py` with that check. It never
made an HTTP request.)

### What the architecture costs

Four ratios rather than one number, because they call for different fixes.
Median of three runs, M4 MBP, case30 at load factor 0.7, measured in July
2026 (the Mini on 29 November 2026 gave 1.15x, 4.43x and 1.36x):

| scenario | architecture tax | structural distortion | displaced compute | seam cost |
|---|---:|---:|---:|---:|
| contingency (42 solves) | 1.22x | **1.03x** | 0.7 % | 8.1 % |
| metrics (1 solve) | 4.45x | **0.98x** | 81.9 % | 1.4 % |
| cascade (2 solves) | 1.37x | **1.07x** | 30.8 % | 6.9 % |

Run `.venv/bin/python native/compare.py` to regenerate this table; the numbers move a few
percent between runs, so read the shape rather than the third digit.

**Structural distortion is the number that matters and it is ~1.0 across the
board.** It is `poly_foreign / native_foreign`: time inside pandapower here
against time inside pandapower there, for the same answer. At 1.0 the seam did
not deform the computation — we call the library exactly as well as the
single-language version does. That is the failure mode no in-process profiler
can see, because a deformed computation makes foreign *share* rise and so reads
as "clean architecture, the library dominates".

#### Most of the tax was authoring quality, not architecture

The first measurement read **1.85x** on contingency with **44.7 % seam cost**,
and it was tempting to call that the price of having a boundary. It was not.
Per solve, against ~18 ms of actual `runpp`:

```
per-bus load lookup      3.15 ms   a pandas boolean mask PER BUS
_rating_mva per line     0.98 ms   scalar .at lookup for a constant
.iterrows() loops        0.85 ms   the classic pandas anti-pattern
deepcopy of the net      5.40 ms   the independence guarantee
```

The first three are pure waste. Identity, topology, geometry and thermal
ratings are properties of the network, not of a power flow over it, and were
being recomputed on all 42 solves. They now live in `_static()`, computed once
per case and joined onto each solve's results, with result columns read as
numpy arrays instead of walked with `.iterrows()`. **Marshal 9.15 ms ->
1.33 ms**, and byte-identical output — checked against the previous
implementation over six specs spanning case14, case30 and case57.

The deepcopy went differently. `Grid.Solver`'s guarantee — no mutable handle
crosses the boundary, so solves cannot depend on their order — is a property of
the **interface**; copying was one way to obtain it, never the guarantee
itself. The seam now keeps one working network and resets only the columns a
`SolveSpec` can touch. `INDEPENDENCE = "restore" | "copy"` selects either, and
the claim is proven rather than asserted:

```bash
.venv/bin/python native/compare.py --check-independence
  PASS  restore == copy, spec by spec (45 specs)
  PASS  N-1 sweep forward == reversed
  PASS  N-1 sweep forward == shuffled
  PASS  survives interleaving with other cases/specs
```

Contingency went **1.85x -> 1.22x** and seam cost **44.7 % -> 8.1 %** with no
change to the interface and no change to a single output value. So the polyglot
penalty here was roughly 85 % authoring quality and 15 % architecture — which
is good news, because authoring quality is the fixable kind, and a warning,
because nothing in the type system or the FFI-free-core rule says *you
recomputed the thermal ratings forty-two times*. Only the measurement said it.

#### What is left, and why metrics is different

**Metrics' 4.45x barely moved, correctly.** It was never seam cost: 82 % of it
is PureScript walking a 30-node graph where the reference calls networkx. That
is the exhibit's actual claim — that degree and diameter arithmetic is *our*
analysis, not domain expertise to be borrowed — so it is the price of a
position, not a defect. 4.45x of 23 ms. Report it, never gate on it.

Contingency's residual 22 % is ~1.6 ms per solve marshalling ~1,000 records for
an analysis that reads four scalars from them. A narrower seam operation would
recover part of it; at this size it is not worth a second entry point.

None of these is a "PureScript is slow" result. The one measurement that would
have been is the one that came out clean.

## What the model is, and is not

Two independent reviews on 29 November 2026 (`reviews/`) found the physics
to be a toy presented as an analysis. It is described here as what it is. The
model has not been changed; see `reviews/TRIAGE.md` for why.

- **The load factor scales load and nothing else.** The five generators keep
  their case30 set-points (165.7 MW) at every load factor and the slack bus
  takes the difference: it absorbs 31.9 MW at the default 0.7 and 69.5 MW at
  0.5. No operator would run that dispatch. The headline cascade (line 35)
  happens because a 26.9 MW generator is forced out through 16 MVA lines, not
  because of load. With generation scaled alongside load, a reviewer found
  that taking out line 35 overloads nothing at 0.5 or 0.7.
- **N-1 judges the surviving network only.** An outage that cuts off a load
  bus is "safe" (line 33, 2.45 MW lost); one that strands a 37 MW generator
  is "warning" (line 15). Lost load and lost generation are not counted.
- **N-1 does not subtract the intact case.** At 1.0 the intact network is
  already over a rating, so all 41 outages read "critical", and a cascade
  "from" any branch sheds at least 30 MW whichever was clicked.
- **The cascade is a threshold rule.** Every branch over 100 % of its
  continuous rating trips at once; an island with no slack bus is shed whole,
  even if it has generators; there is no time, no protection delay, no
  generator limit and no redispatch. Only under-voltage is checked.
- **Generator outages are not part of N-1.**

It is fair to call it a topological cascade over AC power flows, built to
show a loop written in PureScript around a solver in Python.

## Why case30, and why a load factor

Two things were wrong with this exhibit before, both easy to reintroduce.

**case14's thermal ratings are placeholders.** Every line reports the same
9900 MVA, reverse-engineered from a `max_i_ka` of 42 kA at 135 kV — and 27,479 kA
at 0.2 kV. Against flows of ~100 MW that is roughly 1 % loading, so no
contingency could ever cross a threshold: the exhibit returned 15 safe out of
15, always. case30 ships six distinct, real ratings, which is the whole
difference between an analysis and a green light.

**`loadFactor` was accepted and ignored.** It appeared in this README's own
smoke test and nowhere in the code; four different load factors returned
byte-identical output. It now scales `p_mw`/`q_mvar` before the solve, and it
is what makes the exhibit an experiment: N-1 finds 3 critical outages at 0.6
and 4 at 0.7, and by 1.0 the intact network already has a line over its
rating.
