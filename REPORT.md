# Report: Grid Explorer split out, rebuilt and served

29 November 2026, on the Mac Mini. Step 1 of
`docs/kb/plans/pythia-examples-on-the-mini-brief.md`. Its twin is
`embedding-explorer/REPORT.md`; what the two share is said once, here.

## What stands now

- This repository holds the whole app: the API, the page, the contract
  between them, the native reference, and the checks. `make` builds all of it
  from source; nothing built is committed.
- Bosun serves it on the Mini: `grid-explorer-api` on `127.0.0.1:3033` and
  `grid-explorer` on `:3034`, in the Mini's root group
  (`bosun/fixtures/macmini-router/compose.yml`). The page is at
  <http://andrews-mac-mini:3034>.
- Verified on 29 November:
  - a clean clone builds with `make` and passes `make check`;
  - `native/compare.py`: contingency, metrics and cascade identical to the
    native reference, field for field; the four independence checks pass;
  - `check/page.mjs` passes against a private copy and against the supervised
    page over the tailnet (`PAGE_URL=http://andrews-mac-mini:3034`): the
    network loads (30 buses, 41 branches, 132.44 MW), N-1 gives 4 critical,
    8 warning, 29 safe, taking out line 35 trips 30, 32 and 34 and sheds
    11.55 MW, and moving the load factor to 1.0 gives 189.20 MW.

Built with purepy from Pythia `main` (`65b4c08`), registry package set 85.2.0,
Python 3.12, pandapower 3.5.6. The answers are the ones the API's README has
given since July.

## What was changed

1. **One contract, compiled into both sides** (`api/`). `Grid.Types` moved
   here from the core and `Grid.Api` is new: the routes, the load-factor
   parameter's name, and the type of each answer. The Python column annotates
   each response with its `Grid.Api` type; the page decodes at the same type.
   The page's own copies of the shapes (`GE.Types`) are deleted.
2. **The page was repaired to the API.** It decoded `data.network.buses`; the
   API answers `data.buses`. It also read `iteration`, `failedLines` and a
   per-step `totalLoadLostMw` where the API has `round`, `trippedLines` and
   `cumulativeLoadLostMw`, and sent `loadingThreshold` and `maxIterations`,
   which the API never read.
3. **A load-factor control.** The API's README calls the load factor "what
   makes the exhibit an experiment". The page had no way to change it. It
   now does, and a new operating point drops the N-1 and cascade results
   that belonged to the old one.
4. **The API as a supervised service.** Port and interface from the
   environment (`GE_API_PORT`, `GE_API_HOST`); loopback by default; waitress
   in place of Flask's development server; exits 0 on SIGTERM.
5. **`serve.mjs`**: the page, with `/api` forwarded to the API. The `/ge`
   prefix the old edge stripped is gone from both ends.
6. **Pinned Python** (`pyproject.toml`, `uv.lock`) in place of
   `requirements.txt` with open ranges.
7. **`check/page.mjs`**, the headless check.

## What was found

In rough order of how much it matters.

### 1. The drawing is 640 lines of D3 in two foreign files, and the contract does not reach it

`GE/Viz/NetworkGraph.js` and `CascadeTimeline.js` take the API's records and
read their fields in JavaScript. So the shared types protect the Halogen half
of the page and none of the half that draws. The step fields in finding 2
above were wrong inside `CascadeTimeline.js`, where no compiler looks; I
found them by reading.

It also breaks two standing rules: no D3 in our own FFI, and the seam rule
(the layout, the colour scales and the selection state are our logic, in a
foreign file). The page's own header used to badge itself "PSD3", and its
`spago.yaml` took `hylograph-simulation`, of which it used one type alias.

I repaired the foreigns rather than rewrite them, so the page is what Andrew
saw, working. **The coherent fix is to draw it in PureScript** on
`hylograph-selection` (HATS), with the layout from `hylograph-simulation`
2.x or `hylograph-layout`, as the Embedding Explorer's two views already are.
That makes every field access typed against `api/`, removes D3, and lets the
page's selection state live in one place: today it is kept twice, in Halogen
and in a module-level variable in the foreign file.

### 2. A real bug in the redraw, masked for as long as the page was broken

`updateImpl` re-bound the API's records onto the drawn lines. That replaced
each link's `source` and `target` objects, and the simulation's tick handler
then threw `Cannot read properties of undefined (reading 'x')` on every
tick. Any cascade would have frozen the layout and filled the console. Fixed:
the drawn elements keep their data and take the new results into it. The page
check has a "no browser errors" line because of this.

### 3. Dead islands were drawn as healthy

The API marks a branch or bus with no source as `energised: false` and
substitutes a defined number for its loading or voltage. The page coloured by
that number, so an islanded line showed in the low-loading blue. They are now
grey. This is the picture-side twin of the NaN bug in the API's README.

### 4. The API was running a debugger on the network

`app.run(host="0.0.0.0", port=port, debug=True)`: Flask's development server
with the Werkzeug debugger enabled, on every interface. The debugger is a
Python console. It was behind Docker's network before; natively it would not
have been.

### 5. Bosun could not see a loopback service on the Mini (fixed in Bosun)

Bosun's probe dialled `macmini` services at `andrews-mac-mini` even when
Bosun itself was running on the Mini, ignoring the targets file that says
otherwise. Every other Mini service binds `0.0.0.0`, so nobody had seen it.
These two APIs bind `127.0.0.1`, were read as never ready, and were
relaunched on a backoff for as long as they ran. The brief's two
instructions ("serve under Bosun", "bind the APIs to loopback") could not
both hold.

Fixed in Bosun rather than worked around: the probe takes its address from
the target map (`afcondon/bosun` `ea46d21`). Tested on a throwaway group
first (a loopback-only service: `starting` forever before, `running` after),
332 tests pass, then the Mini's root supervisor was rebuilt and restarted;
all eleven services came back `running` with no restarts. The MBP's
behaviour is unchanged by construction, and it has not been rebuilt.

### 6. The layout is computed in the solver's foreign file, and then thrown away

`Grid_Solver_foreign.py` has `_layout`, a circular layout "purely for
drawing". The page offsets those coordinates and then runs a force
simulation over them. So bus positions cross the seam, in the solver's
result type, for no effect. They belong to the page. Left as it is, because
removing `x` and `y` from `BusState` changes the native reference too; it is
a small, clean change for step 2.

### 7. The picture has faults a reviewer will see

The graph is clipped at the top and bottom of its box (the force layout is
centred on a 700 x 500 area that the network does not fit), and the legend
sits on top of it. Contingency results are three counts: nothing on the
network shows which lines are the four critical ones, though the API returns
all 41 cases in order. The cascade timeline is one bar for the demo outage.

### 8. Stale documents

- The API's README still said `Grid/Graph.purs` "wants `Data.Map` and cannot
  have it". The module has used `Data.Map` since the recursive-binding fix.
  Removed.
- The README's cost table is from July on the MBP. On the Mini today:
  1.15x, 4.43x, 1.36x (contingency, metrics, cascade). Noted beside the
  table; the table itself is still the July one.
- pandapower warns at every start that numba is missing and it will be slow.
  Not installed: the native reference would need it too, and the comparison
  is between two arms on the same footing.

### 9. A measurement of Pythia#9 on a real program

Building the same source with purepy from the `perf/x1-saturated-calls`
branch (`cdf8e84`) instead of `main`: every field still identical to the
native reference, and the architecture tax went 1.15x to 1.11x
(contingency), 4.43x to 3.01x (metrics), 1.36x to 1.09x (cascade). One run
each, on the Mini, so read the direction and not the digits. Metrics is the
scenario that is mostly PureScript, so it is the one that should move, and
it did.

## What is not done, and why

- **One codec value.** The shape is declared once, but the Python side writes
  JSON by walking the runtime representation (`_to_json_safe`, which knows
  that records are dicts) and the page derives a decoder from the type. A
  single codec used by both needs `Data.Argonaut.Core` on Pythia, which is
  step 3's work. `Grid.Api`'s header says so.
- **The Flask binding exists twice**, here and in the Embedding Explorer.
  It should be one Pythia companion library (`docs/python-shaped-libraries.md`
  in Pythia is the place this is argued).
- **Foreigns are in `columns/python/ffi-py/`**, not beside their `.purs` as
  the family convention has it. Pythia does not support co-location yet; its
  CLAUDE.md lists that as a gap.

## Waiting on Andrew

- **GitHub.** This repository is local only. Proposed: `afcondon/grid-explorer`
  and `afcondon/embedding-explorer`, one repository per app, kept under
  `purescript-hylograph-showcases/`. One per app rather than both inside
  Pythia's `examples/`, because an example of using Pythia should be built
  the way a user builds: against a `purepy` from elsewhere. That is how the
  loopback and environment gaps above were found. Public or private is his
  call; the old showcases repository is private and Pythia is public.
- Until then three commits are local and unpushed: this repository and its
  twin, the retirement of `polyglot-pythia-showcases` (`11ea98a`), and the
  Pythia branch `examples/moved-to-their-own-repos` (`24716ab`) that removes
  the two examples and gives `perf-seam` its own pinned environment.
- No licence file yet. The old `package.json` said MIT.

# Phase 1 of the rework: codecs, an FFI-free core, the dispatch, N-1

29 November 2026, on the Mac Mini, branch `rework`, by Claude (Opus 5.5),
working alone overnight. Phase 1 of three: phase 2 replaces the cascade
with Glassbox protection devices, phase 3 redraws the page. Built with
purepy from Pythia `main` (`fc2b43c`), registry package set 85.2.0.

## What was done

1. **One codec per wire type** (`api/`). Every answer has one
   `codec-argonaut` value. The API prints with it; the page reads with it.
   `_to_json` in the Flask foreign, which walked PureScript values knowing
   that records are dicts, is gone: the binding takes and returns text.
   `Severity`, `BusType` and `BranchKind` are ADTs with explicit wire
   labels. `BusId`, `BranchId`, `GeneratorId`, `CaseName` and `LoadFactor`
   are used throughout. An absent value is an absent field, never `null`.
2. **The analysis split from the server.** `core/` has no foreign import.
   The solver is a record of three operations (`describe`, `solve`,
   `sweep`) over JSON descriptions (`Grid.Solver`). The Python column
   supplies pandapower (`Grid.Pandapower`); `Server.*` moved there.
   `columns/node` compiles the core with purs and runs it against a
   transcript of the solver recorded on Python (`make check-js`): 186
   solver calls, every scenario, the same answers byte for byte. A
   deliberately altered transcript fails it, in either the answers or a
   solver row.
3. **The dispatch** (`Grid.Dispatch`). Generator set-points scale with
   load, clamped to `min_p_mw`/`max_p_mw`; the slack takes the rest. At 0.7
   the slack gives 17.62 MW (it was 31.9 MW); at 1.2 the bus-12 generator
   sits at its 40 MW limit.
4. **N-1 through `run_contingency`**, one crossing. See below.
5. **Layout out of the solver.** No coordinates cross the seam; the page
   starts its force layout from a circle it computes itself.
6. **The native reference** follows the new model with its own N-1 loop.
   `compare.py`, `--sweep` (N-1 at seven load factors, metrics at five,
   cascades from all 41 branches at three) and `--check-independence` (now
   also: the sweep under both strategies, every sweep row against a single
   solve, sweeps among the concurrent threads) pass.
7. **The cascade** is unchanged in rule. Under the new dispatch the old
   headline (line 35) trips nothing; line 9 is the example now (trips 39,
   islands bus 7, 21.00 MW shed).

## What `run_contingency` can and cannot do

It loops, solves, restores, skips elements already out, and survives a
failed solve. It returns one summary per element over all outages: each
branch's maximum and minimum loading and the outage behind the maximum,
each bus's voltage extremes, and a flag per outage, "causes overloading".
It returns **no row per outage**, and its flag charges an outage with every
overload in the network, so at load factor 1.0 it flags 41 of 41.

The choice: use its `contingency_evaluation_function` hook. Ours runs
`runpp` and copies out bus voltages and branch loadings for that outage.
One call then yields the library's per-branch summary (used for each line's
worst case and its cause) and the rows PureScript judges. The flag is not
used. The alternative, using only the summary, could not attribute a
violation to an outage or count what an outage cuts off, which is what O3,
O4, F13 and F14 asked for.

## Headline numbers (case30)

- 0.7 (default): intact network inside every limit, heaviest line 76.5 %.
  N-1: 2 critical (line 33 cuts off bus 25, 2.45 MW; line 9 puts line 39 at
  101.7 %), 5 warning, 34 safe.
- N-1 by load factor (critical / warning / safe): 0.5 1/2/38, 0.6 1/3/37,
  0.7 2/5/34, 0.8 3/11/27, 0.9 20/7/14, 1.0 12/8/21, 1.2 17/18/6.
- The interesting points are 0.8 (line 9 reaches a warning intact), 0.9
  (line 9 at 99.9 % intact: almost any outage tips it over, 20 critical)
  and 1.0 (line 9 over its rating intact, so it is reported as the intact
  network's and the count drops to 12).
- Cost, median of three on the Mini: contingency 1.05x (was 1.15x with 42
  crossings), metrics 3.05x, cascade from line 9 1.25x; structural
  distortion 0.97 to 1.00 throughout.

## What was found

- **The N-1 count is not monotonic in the load factor** (20 critical at
  0.9, 12 at 1.0). It is what "do not charge an outage with the intact
  network's violation" means at a cliff edge, and the README says so rather
  than smoothing it.
- **A latent fault in pandapower's summary, not triggered here.** Reading
  `_update_contingency_results`: an outage's cause is recorded where the
  new loading beats the stored maximum, and for the branch taken out in the
  first outage the stored maximum is NaN until the second outage has been
  folded in, so if the second outage gives that branch its maximum, the
  recorded cause stays the first outage. On case30 at the seven load
  factors swept it does not happen: `compare.py --sweep` diffs the summary
  against a hand loop and they agree. If it ever does, that diff fails.
  `cause_index` is also uninitialised memory where no maximum exists; the
  PureScript side reads the cause only where there is a maximum.
- **The reference can flatter the exhibit.** The first draft of the new
  native N-1 read results cell by cell with pandas `.at` and made the
  polyglot side 0.77x of native. Rewritten with numpy columns, it is 1.05x.
- **A module named `Record` collides with the `record` package**; the
  check entry points are `Check.Entry`.

## Pythia

Nothing needed fixing. `codec-argonaut`, `argonaut-core` and
`foreign-object` compiled and ran under purepy on the first build, and the
JS replay agrees with the purepy run to the byte over 1.36 million
characters of answers, which is a further check of ADR-0005's printer on a
real program.

## Not done

- The page is still the D3 force layout, with three counts for N-1; it does
  not yet colour lines by their exposure, though every branch's summary is
  in the answer. Phase 3.
- Graph metrics are still PureScript where the reference uses networkx
  (3x on that scenario). Kept because the cascade's island search uses the
  same code; phase 2 decides.
- Generator outages are not part of N-1. The slack's limit is not enforced.
- Nothing is pushed. The live service on 3033/3034 runs the code from
  before this phase until Bosun restarts it; this phase did not restart it.

# Phase 2 of the rework: protection devices against pandapower

29 November 2026, on the Mac Mini, branch `rework`, by Claude (Opus 5.5),
working alone overnight. Built with purepy from Pythia `main` (`fc2b43c`,
`wt-pythia-main`), registry package set 85.2.0, Glassbox `31150a4`.

## What was done

1. **The device simulation runs against pandapower and is served.**
   `core/src/Grid/Protection.purs` lays the devices out (an
   `overcurrent-relay` on each of the 41 branches, an
   `under-voltage-shedding` relay on each of the 20 buses with load, or none
   of the latter on request), builds the network they see from the case and
   the operating point, and builds the simulation's solver from the
   analysis's own. `POST /api/protection` checks the request in PureScript
   (`Grid.Request.protectionRequestIn`, 400 with `{success: false, error}`)
   and answers with the timeline. The API reads `devices/machines/*.json` at
   start-up; a machine that does not decode, or a layout that cannot run,
   stops it with exit code 1 (checked).
2. **One codec value, one id type.** The timeline's codecs are the devices
   package's (`Grid.Devices.Codec`), re-exported by `Grid.Api`; the request
   and report codecs are new in `Grid.Api`. `Grid.Types` now re-exports the
   devices package's `BranchId` and `BusId` and their codecs instead of
   declaring a second pair: one branch has one type from the solver to the
   page. (PureScript cannot re-export a single imported type by name, so
   this is `module Grid.Devices.Types` in the export list, with the import
   narrowed to the two ids.)
3. **The threshold cascade is retired.** `/api/simulate`, `Grid.Cascade`,
   its codecs, the native cascade, the page's cascade panel, button, line
   selection and its D3 timeline (`CascadeTimeline.js`, 212 lines) are
   deleted. I could not say in one sentence what keeping it was for. The
   page check's cascade step went with it; it now checks loading, N-1 and
   the load factor, and that a new load factor clears N-1.
4. **A narrow solve.** `Grid.Solver` gained `flows`: the same power flow,
   answering bus voltages and branch loadings only (`OutageRow` renamed
   `Flows`, the shape the N-1 sweep already used). The simulation asks for
   that.
5. **A plain-Python reference** (`native/protection_native.py`): the
   simulation again, from `devices/README.md`, "Semantics", with a Glassbox
   interpreter of about 150 lines that reads the same artifacts. Before any
   timeline is compared, the interpreter replays the committed conformance
   vectors (133 vectors, 4 alarms; a corrupted vector fails it). Then
   `compare.py` diffs every field: two timed scenarios by default; with
   `--sweep`, each of the 41 branches out at 0.6, 0.7, 0.8, 0.9, 1.0 and 1.2
   and eleven variations of layout and settings. All agree. The
   independence checks now include `flows` and protection runs in the
   threads.
6. **The JS replay covers protection** (`make check-js`): 41 disturbances at
   0.7, 0.9 and 1.0 and five variations, on recorded solver answers, byte
   for byte (473 calls, 5.5 million characters of answers). Altering one
   recorded loading makes it fail at the first differing entry.
7. **Checks own the claims.** `check/api.py` asserts the headline and five
   other timelines; the refusals, moved to the new endpoint, with eleven
   new ones (mostly settings, and the retired route's 404); that a
   protection run is unchanged by requests in flight; and the refused boot.
8. **`make check` runs `devices/check-vectors.sh` and
   `devices/check-differential.sh`** first (`make check-devices`).
9. **`devices/` changes**, both checks passing: its package set moved from
   80.8.0 to the exhibit's 85.2.0; the ids derive `Newtype` and `Show`; an
   `attachmentCodec`; and `prepare` lints each distinct machine once per
   kind of attachment rather than once per device (below).

## The headline, and the interesting operating points

At the default operating point (0.7), with default settings, exactly one
single-branch disturbance moves a relay: **line 9**, the outage N-1 calls
critical. Line 39 picks up at 101.7 %; bus 7 falls to 0.912 pu and its
shedding relay sheds 21.00 MW at 1.0 s; line 39 drops out a second before it
would trip. Nothing trips. Without the shedding relays line 39 trips at
2.0 s, recloses at 7.0 s onto the same overload, and locks out at 9.0 s, with
bus 7 lost. `check/api.py` asserts both.

Elsewhere: nothing at 0.6; at 0.9, 19 of 41 disturbances push line 9 over
and it trips, bus 7 sheds and the reclose holds; at 1.0 every disturbance
and the intact network move relays, and line 27 out gives the longest run
(eight trips over 13 s, six recloses, two lockouts, 47.50 MW shed, 3.20 MW
lost, settled at 33 s); at 1.2 line 40 out ends with the solver failing to
converge. Every one of the 246 single-branch runs at those six load factors
settles, except that one. The README's table has the rest.

That default settings at the default operating point give one interesting
disturbance is the honest finding: case30 at 0.7 is lightly loaded. The
exhibit's story is still there at 0.7, and it is a good one, because it is
the N-1 critical outage played out in time.

## Solve counts and the seam

Over 205 single-branch runs (0.7 to 1.2) a run makes 2 to 13 solves, median
3. Only 10 of 881 solves repeat a topology already solved in the same run,
so a per-run cache was not added. Per solve, the full answer is 8,067
characters and costs 1.15 ms to copy out and decode; the narrow one is 1,406
characters and 0.27 ms; `runpp` is about 9 ms. The time is pandapower's.

On the headline, `compare.py` measured architecture tax 1.82x, structural
distortion 1.01x, displaced compute 50 %, seam cost 2.2 % (median of three).
The displaced compute was 63 % before `prepare` stopped re-linting: it was
linting the same two artifacts 61 times per request, 37 ms of 79 ms. It
lints each once per kind of attachment now, 10 ms, and the request takes
56 ms. One machine, one evening; the direction, not the digits.

## Decisions

- **Retire the cascade, not keep it beside the protection simulation.** Two
  cascades on one page with no sentence to tell them apart would be the toy
  the reviews named, with a better one beside it.
- **`underVoltage` defaults to true.** It is what the model has; without it
  the headline is the reclose-to-lockout run. The page can offer the
  toggle; both are asserted.
- **Settings name a machine or a device.** A device's own setting beats its
  machine's. Values must match the kind of the config's default, and
  numbers must be finite and not negative (every config these machines have
  is a threshold, a delay or a count). A device setting for a shedding relay
  the request switched off is refused rather than ignored.
- **A step budget of 200 in the API** (`Grid.Protection.apiLimits`), against
  the simulation's default 10,000, so a request with many recloses cannot
  run for minutes. A run that hits it says `step-budget-exhausted`.
- **A layout that will not run is a 500, not a 400.** The request was
  checked; a mis-laid device is the exhibit's fault.
- **The machines' `canonical` text in the vectors is not compared** by the
  Python interpreter. That would need Glassbox's canonical printer, and it
  says nothing about behaviour.

## Pythia

Nothing found wrong, nothing changed. Glassbox's runtime, the simulation and
the new codecs compiled and agreed with Node on the first build, again.

## Not done

- **The page.** It shows no protection run yet; the other agent's phase 3
  page draws it. What it needs is below.
- **Grid.Graph and networkx** (F C): open, noted in the triage.
- **Nothing is pushed**, and the live service on 3033/3034 was not touched.

## For the page

- `POST /api/protection` (`Grid.Api.protectionPath`), body
  `{ "forcedOut": [Int], "loadFactor"?: Number, "underVoltage"?: Boolean,
  "settings"?: [ { ("machine": String | "device": String), "config": String,
  "value": Number | Boolean } ] }`, encoded with
  `Grid.Api.protectionRequestCodec` (type `ProtectionRequest`; settings are
  `Setting` with `SettingScope = EveryDeviceOf String | OneDevice DeviceId`).
- The answer is the usual envelope around `Grid.Api.ProtectionReport`;
  decode with `envelopeCodec "…" protectionReportCodec` as the page's
  `Loader.answer` does. Inside: `machines :: Array Spec` (Glassbox's
  `specCodec`), `devices :: Array DeviceLayout` (`deviceLayoutCodec`;
  `attachment` via `attachmentCodec`), `timeline :: Timeline`
  (`Grid.Api.timelineCodec`, re-exported from `Grid.Devices.Codec`, which
  also has `entryCodec`, `frameCodec`, `terminationCodec`).
- Types: `Grid.Devices.Types` (`Entry`, `Frame`, `Termination`,
  `Attachment`, `DeviceId`, `Milliseconds`); `BranchId` and `BusId` are the
  same types `Grid.Types` exports.
- `devices/INTEGRATION.md` section 5 is still the guide to drawing it.
