# Protection devices for the Grid Explorer

The exhibit's old cascade was a threshold rule: a branch tripped the instant it
passed 100 % of its rating. This package replaces it with **protection devices
as Glassbox state machines**, and a cascade that has time in it.

- A device is a [Glassbox](https://github.com/afcondon/purescript-glassbox)
  artifact: a JSON file in `machines/`. Its states, events, facts, commands
  and config are declared there. Its behaviour is the data. No PureScript in
  this package knows what a relay is.
- A discrete-event simulation (`src/Grid/Devices/Simulation.purs`, FFI-free)
  steps every device through `Glassbox.Run`, asks a power-flow solver for new
  loadings after each breaker operation, and reports the result back to the
  devices as facts. The solver is a value passed in.
- The same compiled source runs on Node and on Python (Pythia's `purepy`), and
  gives the same answers to the byte. On Python it sits in the same process as
  pandapower.

`INTEGRATION.md` is for whoever wires this into the API and the page.

## Check it

```bash
./check-vectors.sh          # the machines' conformance tables, Node vs Python vs committed
./check-differential.sh     # the scenarios, Node vs Python, every line
./check-differential.sh --skip-build --keep /tmp/out   # keep node.txt and python.txt
```

Both build first (`bin/build.sh`): `spago build`, then one `purs compile
--codegen corefn,js` over the same sources, then `purepy`. They need `spago`,
`purs`, `node`, `python3`, `direnv` and a Pythia checkout with `purepy` built.
`PYTHIA=/path/to/Pythia` picks the checkout; `PUREPY=...` replaces the whole
command. The build warns if the `purepy` binary is older than its checkout's
HEAD, because `output-py/PUREPY_REVISION` records the source revision and
not what the binary was built from. That trap is real: on 29 November 2026 the
`purescript-python` checkout was at the ADR-0005 merge with a binary from
before it, and the Python failed to import `Foreign_Object_ST_foreign`.

On 30 November 2026, with Glassbox at `31150a4` and purepy built from
`fc2b43c` (`wt-pythia-main`), on registry package set 85.2.0 (the exhibit's;
it was 80.8.0 until phase 2, with the same result):

```
identical  overcurrent-relay.json  (committed = Node = Python)
identical  under-voltage-shedding.json  (committed = Node = Python)
2 vector files byte-identical on Node and Python, 0 not
identical: 320 lines (320 TEST lines) on Node and Python
```

## Layout

```
machines/                 the artifacts (JSON, Glassbox format version 3)
vectors/                  their conformance tables, generated on Node, committed
src/Grid/Devices/
  Types.purs              network, devices, solver interface, timeline       FFI-free
  Host.purs               the host's vocabulary as rows; the load-time check FFI-free
  Simulation.purs         prepare and simulate                               FFI-free
  Codec.purs              the timeline on the wire (codec-argonaut)          FFI-free
test/
  Test/Devices/ToySolver.purs   a PureScript power-flow toy                  FFI-free
  Test/Devices/Scenarios.purs   the scenarios and their TEST lines           FFI-free
  Main.purs               vectors | test; reads files and argv
  Main.js                 Main's foreign code on Node
ffi-py/Main_foreign.py    Main's foreign code on Python
bin/build.sh, bin/node-main.mjs, check-vectors.sh, check-differential.sh
```

The only foreign code is `Main`'s: list a directory, read a file, write a file,
read argv. Everything that decides anything is in `src/`, in Glassbox, or in
the artifacts.

## The machines

### `overcurrent-relay`: definite-time overcurrent with auto-reclose

One per branch. It reads its branch's loading and opens and closes its breaker.

| | |
|---|---|
| **States** | `closed` (initial; entry `reset-reclose-count`) · `picked-up` (trip delay running) · `tripped` (entry `open-breaker`; dead time running) · `reclosing` (entry `close-breaker`, `count-reclose-attempt`; reclaim time running) · `locked-out` (final; entry `open-breaker`) · `taken-out` (final; entry `open-breaker`) |
| **Events** | `current-changed` (the host re-solved) · `forced-open` (the disturbance took this line out) · `trip-delay-elapsed`, `dead-time-elapsed`, `reclaim-elapsed` (deadlines) |
| **Facts** | `loading-percent` (quantity; 0 when open or de-energised) · `reclose-attempts-used` (quantity) |
| **Config** | `pickup-percent` 100 · `dropout-percent` 95 · `trip-delay-ms` 2000 · `dead-time-ms` 5000 · `reclaim-ms` 20000 · `reclose-attempts` 1 |
| **Commands** | `open-breaker` · `close-breaker` · `count-reclose-attempt` · `reset-reclose-count` |
| **Clock** | milliseconds |

The transitions that matter:

- `closed` → `picked-up` when `loading-percent >= pickup-percent`.
- `picked-up` → `closed` when `loading-percent < dropout-percent` (hysteresis).
- `picked-up` on `trip-delay-elapsed` → `tripped` if `reclose-attempts-used <
  reclose-attempts`, otherwise `locked-out`.
- `tripped` on `dead-time-elapsed` → `reclosing`.
- `reclosing` → `picked-up` on overload; on `reclaim-elapsed` → `closed`.
- `forced-open` → `taken-out` from every state. Taken out is final like
  locked out, but the relay did not act: the disturbance opened the line.
  Until 30 November 2026 it went to `locked-out`, and the page called a line
  the disturbance removed "Locked out" (review R8).

### `under-voltage-shedding`: under-voltage load shedding

One per bus where it is wanted. It reads its bus's voltage and sheds the bus's
sheddable load.

| | |
|---|---|
| **States** | `normal` (initial) · `timing` (shed delay running) · `shed` (final; entry `shed-load`) |
| **Events** | `voltage-changed` (the host re-solved) · `shed-delay-elapsed` (deadline) |
| **Facts** | `voltage-percent` (quantity; 0 when de-energised) · `energised` (truth) |
| **Config** | `pickup-percent` 92 · `dropout-percent` 95 · `shed-delay-ms` 1000 · `shed-on-dead-bus` false |
| **Commands** | `shed-load` |
| **Clock** | milliseconds |

`normal` → `timing` when energised and `voltage-percent < pickup-percent`, or
when de-energised and `shed-on-dead-bus`. `timing` → `normal` when energised
and `voltage-percent >= dropout-percent`, or when de-energised and not
`shed-on-dead-bus`. `timing` on `shed-delay-elapsed` → `shed`.

It was cheap and it makes the exhibit better: shedding is the one action in the
model that *reduces* flow, so it is what lets a cascade stop short of losing a
bus. Two scenarios show it (`shedding-arrests-cascade`, `reclose-succeeds`).

Shed is final. A relay that restored load automatically could shed and
restore for ever against a steady-state solver; restoration is left to an
operator, which the model does not have.

### Units

Loading and voltage are in percent (92, not 0.92). Glassbox's conformance
generator tries each quantity at the whole numbers around every constant in
the machine. With fractional thresholds there would be no whole number between
0.92 and 0.95, and the table would not be exhaustive. In percent it is.

## Semantics

This is the specification `Simulation.purs` implements.

**Time.** Simulated, in integer milliseconds from the disturbance. Nothing
waits on a wall clock. The simulation jumps from one pending deadline to the
next.

**What a device is told.** After every solve, every device gets its refresh
event (`current-changed` on a branch, `voltage-changed` on a bus) with its
facts. An open or de-energised branch has `loading-percent` 0. A de-energised
bus has `voltage-percent` 0 and `energised` false. No NaN reaches a machine.

**One step.** A device's decision is `Glassbox.Run.step` on its artifact,
under a world made of its config (artifact defaults, overridden per device by
`DeviceDecl.settings`) and the facts above. The host keeps the state as a
`StateId` and the reclose count as an `Int`, as Glassbox requires (a machine
has no memory beyond its state). The rules follow `Glassbox.Drive.fire`:

- `Stay` and `Refuse` command nothing and leave a running deadline alone. A
  refusal is recorded (`DeviceRefused`); neither machine declares any.
- `Move` sets the new state's alarm (`Glassbox.Run.alarmFor`, under the world
  the step saw), cancelling any other, then carries out the commands
  `Glassbox.Run` lists (exit of the old state, entry of the new), in order.
- At time zero every device enters its initial state: alarm first, then
  `Glassbox.Run.startCommands`.

`Glassbox.Drive` itself is not used. It runs one machine and carries out each
command as it comes. Here the breaker commands of many machines must be
collected and applied together before one solve, which is a decision about
several machines that `Drive` has no place for. The simulation calls the same
`Glassbox.Run` functions `Drive` calls, in the same order.

**Commands.** `count-reclose-attempt` and `reset-reclose-count` change the
host's count at once. `open-breaker`, `close-breaker` and `shed-load` become
actions on the network, applied after the wave (below). Opening an open
branch, closing a closed one or shedding a shed bus changes nothing and
records nothing.

**Waves, and simultaneous events.** A wave delivers at most one event to each
device, in declaration order, **all against the same solved network**. The
breaker and load actions of the whole wave are then applied together, and the
network is solved once. So:

- Two relays whose delays run out at the same instant both trip, and neither
  sees the other's effect first. Physically, both timers expired before either
  breaker moved.
- The outcome of a wave does not depend on the order devices are declared in.
  Only the order of entries within an instant does.
  (`order-independence.entries` and `.final` test this.)

The loop, at the current instant:

1. If the topology changed since the last solve: solve, record a frame, and
   deliver a refresh wave.
2. Else, if the disturbance has not happened: open its branches (cause
   `ByDisturbance`), and deliver `forced-open` to their devices.
3. Else, if any alarm is due now: deliver every due alarm in one wave.
4. Else: advance to the earliest pending alarm, or stop.

At time zero this gives: start every device; solve the intact network and
refresh (a base-case overload picks up here); apply the disturbance; solve;
refresh; and on from there.

**Reclosing onto a line that is still overloaded.** The breaker closes, the
network is solved, the relay sees the overload in `reclosing` and goes to
`picked-up`. It trips again after the full trip delay. If its attempts are
used up, it locks out (`reclose-fails-to-lockout`). There is no
switch-onto-fault instantaneous trip; a real relay would usually have one.

**Termination.** Every run stops. Each pass of the loop either uses one step
of `Limits.maxSteps` (every wave does, and so does every solve), or advances
time to a pending alarm, after which the next pass delivers a wave (or stops).
So a run makes at most `2 × maxSteps + 2` passes, whatever the machines do. Two further
limits stop a run earlier and say why. The run's `termination` is one of:

| | |
|---|---|
| `Settled` | nothing pending: every device is resting in a state with no deadline |
| `HorizonReached` | the next alarm is after `Limits.horizon` |
| `StepBudgetExhausted` | `maxSteps` waves were delivered |
| `InstantUnstable` | `maxWavesPerInstant` waves at one instant (zero delays that never settle) |
| `SolverFailed` | the solver did not converge, or did not answer for an energised element |

Only `Settled` means the protection came to rest. Defaults: horizon 10
minutes, 10 000 steps, 100 waves per instant. A run stopped by a limit can end
mid-instant, between a breaker operation and the solve that would follow it;
its last frame then predates its last breaker entry.

Could a run cycle for ever without the limits? Nothing rules it out. A
pick-up that drops out resets the reclose count (see the gaps below), so a
relay whose loading moves above and below its thresholds as other breakers
operate can trip and reclose without ever reaching lockout, and a relay with
many attempts certainly can (`horizon`, `long-run`). The budget is what
guarantees termination, not an argument about the machines.

**Islands.** A bus is energised when closed branches join it to a slack bus
(pandapower's `ext_grid`), and in no other case. The simulation decides this
from the topology itself; it does not take the solver's word for it. An
island with no slack bus is dead: its load is lost (`BusesDeenergised`, with
the megawatts not already shed), its branches report 0 % and its buses 0 V.

That is a limitation. An island holding generators may survive in reality,
if its generation can meet its load and its frequency holds. This model has no
frequency, no governor response and no island balancing, so it cannot say. It
says the island is lost. A reclose that reconnects an island re-energises it
(`BusesReenergised`) with its unshed load.

**Load.** In each frame, `servedMw + shedMw + lostMw` is the total demand.
Shed is what under-voltage relays disconnected. Lost is what de-energisation
took, not counting load already shed. A bus's sheddable part is a fact about
the bus (`BusDecl.sheddableMw`), so the relay's artifact only says `shed-load`.

**What is refused before anything runs** (`Simulation.prepare`, `Host.check`):
a device on a branch or bus that does not exist; two devices with one id; a
setting the machine does not declare; with `prepareWith`, a device whose
configs, after its settings, break an order the caller gives
(`ConfigOrder`: a relay's drop-out below its pick-up; the format cannot say
it in the artifact, gap 6); a network with no slack bus; a machine
Glassbox's lints reject; a machine whose commands the host cannot carry out at
that attachment, whose facts it does not supply, whose events nothing sends
(the host's own events, or the machine's deadlines), or whose clock it does not
keep (milliseconds, seconds and minutes only). The vocabularies are rows in
`Host.purs`, checked with `Glassbox.Host.report*`, and commands are dispatched
and facts supplied through the same rows (`dispatch`, `supplyDeclaredFacts`),
so a fact field of the wrong type does not compile.
(`refused-at-load` tests this with an under-voltage relay put on a branch.)

## What the physics is, and is not

This is a model of protection **logic** around a **steady-state** power-flow
solver. It is not an electromagnetic transient simulation, and not a dynamic
(stability) simulation.

- Between events the network is in steady state. A solve gives the loadings
  and voltages that would hold if nothing else changed.
- There are no faults. Nothing here computes a fault current. The disturbance
  is a line taken out; the relays respond to **overload**, which is what an
  overcurrent relay sees after a line is lost and its flow moves onto others.
  In real networks that job is usually done by thermal overload or distance
  protection, with delays of seconds to minutes. The settings here are
  illustrative, not taken from any utility's practice.
- Breakers operate instantly. There is no breaker operating time, no arcing,
  no current interruption at a zero crossing.
- Delays are definite-time constants. A real overcurrent relay is usually
  inverse-time: the higher the current, the sooner it trips, and its timer
  integrates as the current changes. See the gaps below.
- Voltage collapse, frequency, generator dynamics, AGC and operator action
  are absent. If a cascade drives the solver to non-convergence, the run stops
  with `SolverFailed`; it does not interpret that as a collapse.
- The toy solver in `test/` is not physics either. It is the smallest thing
  where parallel paths share a fixed flow (`Test/Devices/ToySolver.purs`).

What the exhibit can honestly claim: the device logic is a typed artifact,
checked by Glassbox's lints, held by conformance vectors, and it runs
identically on JavaScript and on Python, where it sits beside pandapower.

## Gaps in Glassbox's format

Written down, as asked, rather than bent around. None of them is a bug in
Glassbox; each is a thing a relay wanted that the format, by design, does not
say. Glassbox's repository was not modified.

1. **No arithmetic in `after`, so no inverse-time curve.** A deadline's
   `after` is an `Expr`: a literal, a config or a fact. An IEC inverse-time
   characteristic needs `t = TMS × k / ((I/Is)^α − 1)`. The host could compute
   it and supply it as a fact, but then the curve, which is the relay's
   behaviour, would live in the host, against Glassbox's rule. Chosen:
   definite time, delay in config. Honest, but less like a real relay.
2. **A deadline is resolved on entry and never re-resolved.** `alarmFor` is
   read when a state is entered; `Stay` leaves the timer alone. A real
   inverse-time relay integrates, so a rising current shortens a running
   delay. Even with gap 1 closed, this would remain. Glassbox's README parks
   the same question for musical tempo ("does the deadline move?").
3. **One deadline per state, and no history state.** A real relay keeps its
   reclaim timer running through a pick-up that drops out before tripping, so
   the reclose count resets only when reclaim succeeds. Saying that needs
   either two timers in one state (reclaim and trip delay), or a pick-up state
   that remembers it was entered from `reclosing`. The timing lint refuses the
   first and the format has no second. Chosen: the count resets on entering
   `closed`, which happens both when reclaim succeeds and when a pick-up drops
   out. The machine's notes say so. Duplicating `picked-up` into a
   `picked-up-after-reclose` state would encode it, at the cost of a second
   copy of every pick-up rule; this was judged worse.
4. **Commands carry no arguments, and none hangs off an arrow.** `shed-load`
   cannot say how much. The amount is a fact about the bus, kept by the host,
   which is defensible (Glassbox: "the machine emits an intent and the host
   resolves the details"). Not a problem in practice here.
5. **Conformance covers config at its defaults only.** The generator varies a
   config only against literals it is compared with. These machines compare
   facts with config (`loading-percent >= pickup-percent`), so the vectors
   hold every runtime to the artifact **at the default settings**. Per-device
   settings (`reclose-attempts` 0, a 4000 ms trip delay) are exercised by the
   differential scenarios, not by the vectors. This is a limit of the
   generator's coverage, not of the format.

6. **No invariant between configs.** A relay with hysteresis needs its
   drop-out below its pick-up (the under-voltage relay the other way round).
   The artifact cannot state that, so no lint or conformance vector holds
   it, and settings that cross gave runs that "settled" with a relay closed
   past its pick-up (review of 30 November, R1). Chosen: the caller states the
   order as data (`ConfigOrder`) and `prepareWith` refuses a layout that
   breaks it. `upstream/glassbox-format-gaps.md` writes this up.

## Pythia

Nothing found wrong in what was compiled, with one condition: Pythia's `Int`
is unbounded, JavaScript's wraps at 32 bits, and which Pythia should do is an
open decision for its maintainer. The simulation adds times in `Int`. Until
30 November 2026 a request could set a delay near 2^31 ms, and then a reclose
fired at once on JavaScript and never on Python (review R3). The exhibit now
bounds every setting so that no sum can reach 2^31
(`core/src/Grid/Protection.purs`, `maximumDurationMs`);
`upstream/pythia-int32-wrap-case.md` records the case for Pythia. Otherwise: The simulation, the codec (codec-argonaut over Pythia's
ADR-0005 `argonaut-core` and `Foreign.Object` shims), Glassbox's runtime, its
lints and its conformance generator all compiled with `purepy` and gave
byte-identical output on the first run, including every `show` of a `Number`
and every `stringify` of the timeline JSON. A 10 000-wave run (`long-run`)
takes about 1.7 s for the whole suite on Python against 0.2 s on Node, with no
recursion trouble.

Two things a user of purepy meets, already known and not bugs:

- The program entry point is always the module `Main` (the generated
  `__main__.py` imports it), so one output directory holds one program. That is
  why `test/Main.purs` has two modes rather than two mains.
- User foreigns must sit in `ffi-py/` at the project root, not beside the
  `.purs` file (Pythia's CLAUDE.md records this gap against the family
  convention).

And one trap in how purepy gets recorded, described under "Check it": a
checkout's HEAD is not proof of what its binary was built from.

## Not done

- **An inverse-time relay.** See gaps 1 and 2.
- **Generated vocabulary.** Glassbox's CLI can emit each machine's alphabet as
  a PureScript module (`vocabulary`). The rows in `Host.purs` are written by
  hand instead and checked against the artifacts at load. Generating them
  would make a renamed fact a compile error rather than a load error.
