# Integrating the protection simulation

**Done in phase 2 of the rework (29 November 2026)**, as described here,
with these differences: the identifiers are this package's, re-exported by
the exhibit's `Grid.Types`; the solver adapter asks for `flows` (voltages and
loadings only) rather than `solve`; the request is
`{forcedOut, loadFactor?, underVoltage?, settings?}` and the answer's
`machines` is an array of artifacts, not an object. `core/src/Grid/
Protection.purs` and the repository's `README.md` and `REPORT.md` say the
rest. Section 5, for the page, still stands.

For whoever wires `devices/` into the API and the page. Read `README.md`,
"Semantics", first: it is the specification. Nothing in `devices/` depends on
the rest of the exhibit, and nothing outside it was edited, so this is a list
of things to add, not to merge.

## 1. Build it into the Python column

Add the package to the column's workspace as a path dependency, as `api/` and
`core/` are, and add `glassbox` to `extraPackages` at the same pin
(`devices/spago.yaml`). The package's `test/` (toy solver, scenarios, `Main`)
stays out of the column; only `src/` is the library. Its dependencies are all
in the registry set the column already uses, plus `glassbox`, `codec`,
`codec-argonaut` and `tailrec`.

The machines are data. The API reads `devices/machines/*.json` at start-up and
decodes them with `Glassbox.Codec.JSON.parseSpec`; a decode failure should stop
the server, not degrade it. Use the `wt-pythia-main` purepy, or rebuild the
`purescript-python` one: at the time of writing its binary predates ADR-0005
and cannot import `Foreign_Object_ST_foreign` (README, "Check it"). The
Makefile's `PUREPY_REVISION` records the checkout's HEAD, not the binary's,
and since phase 4 also the binary's build time and `stale-binary` when the
binary is older than HEAD (`bin/purepy-revision.sh`).

## 2. The real solver

The simulation asks for a `Solver m` (`Grid.Devices.Types`):

```purescript
type Topology = { openBranches :: Array BranchId, shedBuses :: Array BusId }   -- sorted, no duplicates
type Solution = { branches :: Array { branch :: BranchId, loadingPercent :: Number }
                , buses    :: Array { bus :: BusId, voltagePu :: Number } }
data SolveResult = Solved Solution | NotSolved String
type Solver m = Topology -> m SolveResult
```

With today's seam (`Grid.Solver.solve :: SolveSpec -> Effect SolveOutcome`)
the adapter is a few lines in the Python column, and needs no new foreign
code. Adjust the field names to whatever `rework` lands:

```purescript
pandapowerSolver :: String -> Number -> Solver Effect
pandapowerSolver caseName loadFactor topology = do
  outcome <- Grid.Solver.solve
    { caseName
    , loadFactor
    , linesOut: map (\(BranchId i) -> i) topology.openBranches
    , loadsOut: map (\(BusId i) -> i) topology.shedBuses      -- loadsOut takes bus ids
    }
  pure
    if not outcome.converged then NotSolved "pandapower did not converge"
    else Solved
      { branches: map (\l -> { branch: BranchId l.id, loadingPercent: l.loadingPercent })
                      (filter _.energised outcome.lines)
      , buses: map (\b -> { bus: BusId b.id, voltagePu: b.voltagePu })
                   (filter _.energised outcome.buses)
      }
```

Points the adapter must respect:

- **Ids.** `BranchId` is the exhibit's line id, transformers included at their
  +1000 offset; the seam already opens a transformer for an id ≥ 1000.
  `BusId` is the pandapower bus index.
- **Energisation is the simulation's call.** It computes it from the topology:
  a bus is energised when closed branches join it to a slack bus. The solver
  need only answer for energised elements; anything it says about the rest is
  ignored, NaN included. If the solver omits an energised element, the run
  stops with `SolverFailed`, naming it. Mark as `slack` exactly the buses
  pandapower treats as references (its `ext_grid` buses, and any generator
  with `slack=True`); then the two views agree, because pandapower also
  leaves an island without a reference unsolved. Where they disagree, the
  simulation's answer wins, and the README says why.
- **Non-convergence is an answer.** Return `NotSolved`; the run stops with
  `SolverFailed` and keeps its timeline so far. Do not throw.
- **One solve per wave.** A cascade of k breaker operations at distinct times
  costs about k + 2 solves; simultaneous operations share one. At the seam's
  measured cost per solve this is fine for an interactive page.
- **Coerce at the seam.** `loadingPercent` and `voltagePu` must be Python
  `float`, not `numpy.float64` (Pythia's CLAUDE.md, "coerce foreign values at
  the seam"). The existing marshal already does this.

## 3. The network and the devices

From one base solve:

```purescript
network :: SolveOutcome -> Network
network base =
  { buses: map (\b -> { id: BusId b.id, slack: b.busType == "slack", demandMw: b.loadMw
                      , sheddableMw: b.loadMw }) base.buses
  , branches: map (\l -> { id: BranchId l.id, fromBus: BusId l.fromBus, toBus: BusId l.toBus }) base.lines
  }
```

`sheddableMw = loadMw` because `loadsOut` takes a bus's loads out whole. A
partial shed (say 30 %) needs the seam to scale a load rather than remove it;
until then, say on the page that a shed takes the bus's whole load.

Devices, a reasonable default layout:

- an `overcurrent-relay` on **every** branch, id `"oc-<branch>"`, default
  settings;
- an `under-voltage-shedding` relay on every bus with load, id
  `"uv-<bus>"`, or on none, as a page toggle. With it, the page can show
  shedding arresting a cascade; without it, the old exhibit's behaviour with
  time added.

Settings are `Array (Tuple ConfigId Value)` per device, e.g.
`[ Tuple (ConfigId "reclose-attempts") (VNumber 0.0) ]`. A setting the machine
does not declare is refused by `prepare`, so a typo cannot silently do
nothing. Expose at most a few on the page (reclose attempts, trip delay); they
are the knobs that change the story.

Then:

```purescript
case prepare (network base) devices of
  Left problems -> -- a 500 with the problems: a mis-laid device is our bug, not the visitor's
  Right prepared -> simulate (pandapowerSolver name lf) defaultLimits prepared { forcedOut: [ BranchId 35 ] }
```

`prepare` is pure; run it once at start-up if the layout is fixed, and fail
the boot on `Left`. Check each request's disturbance with
`checkDisturbance prepared disturbance` and answer 400 on a non-empty result:
`simulate` skips a branch the network does not have rather than invent one.

## 4. On the wire

`Grid.Devices.Codec` has a codec value for every type that crosses (no type
class instances). Compile it into both columns, as `api/` is, so the page
decodes with the code the API encodes with. Sums are objects with a `"type"`
tag; Glassbox identifiers are bare strings; times are integer milliseconds.

Propose one endpoint:

```
POST /api/protection
  { "forcedOut": [35], "loadFactor": 0.7, "underVoltage": true }      -- disturbanceCodec + the knobs
→ { "machines": { "overcurrent-relay": <artifact JSON>, "under-voltage-shedding": <artifact JSON> },
    "devices":  [ { "id": "oc-35", "machine": "overcurrent-relay", "attachment": { "type": "branch", "branch": 35 } }, … ],
    "timeline": <timelineCodec> }
```

`machines` and `devices` need a small codec of their own (attachment as a
tagged sum like `Cause`); the artifact can go across verbatim
(`Glassbox.Codec.JSON.encodeSpec`), which gives the page labels and lets it
draw the machine with `glassbox-draw`.

The timeline, from the `reclose-succeeds` scenario (key order is the codec's,
alphabetical, and is the same on both runtimes):

```json
{ "entries": [
    {"type": "device-moved", "time": 2000, "device": "oc-2", "from": "picked-up",
     "event": "trip-delay-elapsed", "to": "tripped", "commands": ["open-breaker"],
     "alarm": {"due": 7000, "fires": "dead-time-elapsed"}},
    {"type": "branch-opened", "time": 2000, "branch": 2, "cause": {"type": "device", "device": "oc-2"}},
    {"type": "power-flow-solved", "time": 2000, "frame": 2},
    {"type": "device-moved", "time": 2000, "device": "uv-1", "from": "normal",
     "event": "voltage-changed", "to": "timing", "commands": [],
     "alarm": {"due": 3000, "fires": "shed-delay-elapsed"}},
    {"type": "device-moved", "time": 3000, "device": "uv-1", "from": "timing",
     "event": "shed-delay-elapsed", "to": "shed", "commands": ["shed-load"]} ],
  "frames": [
    {"index": 2, "time": 2000, "servedMw": 240, "shedMw": 0, "lostMw": 0,
     "branches": [{"branch": 3, "closed": true, "energised": true, "loadingPercent": 240}, …],
     "buses": [{"bus": 1, "energised": true, "shed": false, "voltagePu": 0.88, "servedMw": 240}, …]} ],
  "final": {"time": 27000, "openBranches": [1], "shedBuses": [1], "deenergisedBuses": [],
            "devices": [{"device": "oc-2", "state": "closed", "recloseAttemptsUsed": 0}, …]},
  "termination": {"type": "settled"} }
```

Entry types: `device-moved`, `device-refused`, `branch-opened`,
`branch-closed`, `load-shed`, `buses-deenergised`, `buses-reenergised`,
`power-flow-solved`. Termination types: `settled`, `horizon-reached`,
`step-budget-exhausted`, `instant-unstable`, `solver-failed` (with `detail`).
`decodeTimeline` round-trips `encodeTimeline` exactly, on both runtimes (the
`wire.*.round-trip` test).

A frame carries every branch and bus. On case30 that is about 41 + 30 small
objects per frame, and a cascade has a handful of frames. If it ever matters,
send frames as deltas; not before.

## 5. What the page needs for a scrubbing timeline

- **Scrub by entry index, label by time.** Several waves can share one instant
  (a trip, its solve, the pick-ups that follow), and their order matters to
  the story. A time slider alone would collapse them. Use the entry index as
  the cursor and show `time` as the label; snap the slider to distinct times
  and step within an instant with the arrow keys.
- **The network at cursor k** is the frame of the last `power-flow-solved` at
  or before k (`frames[entry.frame]`). Colour branches by `loadingPercent`,
  grey out `closed: false`, hatch `energised: false`.
- **A device's state at cursor k** is its machine's `initial` folded over its
  `device-moved` entries up to k. Label it with the artifact's state label
  (`labelOfState`), not the id. Draw a badge on the branch or bus: picked up
  (timer running), tripped, reclosing, locked out, taken out (by the
  disturbance, not the relay), shed.
- **A running timer** is in the entry: a `device-moved` carries the `alarm`
  the move set (`due`, `fires`), absent when the new state has no deadline.
  It is the simulation's own figure; the page reads it and computes no
  deadline (review of 30 November, R10). Showing the countdown is what makes
  "time" legible.
- **The totals line**: `servedMw`, `shedMw`, `lostMw` of the current frame,
  and the run's `termination` at the end, stated plainly. "Stopped by the step
  budget" is not "settled", and the page must say which.
- **Why** for each trip: the `device-moved` entry's `event` and the loading in
  the frame before it give "oc-12 tripped: 2.0 s at 131 %".

## 6. A plain-Python native reference

The exhibit's check is a second implementation with no PureScript in it,
compared field for field (`native/compare.py`). To extend it to the
protection timeline, the reference must replicate, exactly:

**Glassbox's runtime** for these two machines, read from the same JSON:

- `resolve`: the rule for (state, event); its cases in order; the first whose
  guard holds wins; a case without `when` always holds; no rule or no match
  is `Stay`.
- Guards: `not`, `all` (true when empty), `any` (false when empty), `fact`,
  `config`, comparisons `eq ne lt le gt ge`. A missing fact or config makes a
  `Holds` false and a comparison false. Ordering compares only like with like
  (number with number); otherwise false.
- Commands: `Move` gives the old state's `exit` then the new state's `entry`
  (a move to the same state exits and re-enters); `Stay` and `Refuse` give
  none.
- `alarmFor`: the first deadline declared for the state; `after` evaluated;
  converted with milliseconds 1, seconds 1000, minutes 60000.

Validate this part first against `devices/vectors/*.json`: replay every vector
and alarm, as Glassbox's Rust runtime does (`conformance/README.md`,
"Replaying"). That isolates a runtime bug from a simulation bug.

**The simulation's semantics**, from README "Semantics", including:

- the loop's order of checks (solve if dirty; disturbance; due alarms;
  advance) and what counts as a step (every solve-and-refresh, every
  disturbance wave, every alarm wave);
- devices visited in declaration order within a wave; the whole wave sees one
  network; actions applied in the order they were produced; opening an open
  branch records nothing;
- arm before carrying out commands, with the pre-step world; `Stay` keeps a
  running alarm; a fired alarm is cleared even if its event is a `Stay`;
- the reclose count as host state, changed by the two count commands;
- facts: `loading-percent` 0 when open or de-energised; `voltage-percent` is
  `100.0 * voltagePu`, multiplied, not scaled any other way; 0 when
  de-energised;
- energisation by graph search from slack buses over closed branches;
- entries in exactly this order within a wave: device entries in device
  order, then branch and load entries in action order (except the
  disturbance, whose `branch-opened` entries come first, because the host
  opens the branches before it tells the devices); after a solve,
  `power-flow-solved`, then `buses-deenergised`, then `buses-reenergised`;
  no energisation entries on the first solve;
- every array of ids in ascending order (they come from ordered sets);
- frames: branches and buses in network declaration order; `servedMw`,
  `shedMw` and `lostMw` summed in bus declaration order;
- the termination conditions and the limits.

**Traps** for a Python reimplementation:

- `Data.Int.round` is JavaScript's `Math.round` (half rounds up, towards
  +∞); Python's `round` is banker's rounding. The alarm's `after × factor` is
  rounded this way. Use `math.floor(x + 0.5)`.
- Float sums are order-dependent. Sum in the declared order, or compare with
  the exhibit's existing 1e-9 tolerance and say so.
- A run stopped by a limit can end between a breaker entry and its solve
  (README, "Termination"); the reference must stop at the same point.

What agreement would show: that purepy compiled the simulation faithfully, on
the real network, through the real solver. It would not show that the model
is right; both would be written to the same rules, by the same hand, as the
exhibit's README already says of its N-1 check.
