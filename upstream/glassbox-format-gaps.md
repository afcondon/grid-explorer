# Glassbox: what the protection relays needed that the format cannot say

Not filed. Glassbox at `31150a4`, artifact format version 3. Each gap is
written up in `devices/README.md`, "Gaps in Glassbox's format", with the
choice made; this file gives each a minimal reproduction for upstream. None
is a bug in Glassbox: each is a thing the format, by design, does not say.

**Checked against Glassbox's source on 30 November 2026** (Glassbox branch
`docs/relay-format-gaps`: `docs/modelling-timed-devices.md` and
`docs/relay-format-gaps-2026-11.md`). Three of the six were wrong or
overstated here as first written; each has a "Checked" paragraph below.
Only gap 6 is left as a question for Glassbox's design.

## 1. No arithmetic in `after`: no inverse-time curve

**Needed.** An IEC inverse-time overcurrent relay trips after
`t = TMS × k / ((I/Is)^α − 1)`.

**Reproduction.** A deadline's `after` is an `Expr`: a literal, a config or a
fact. This does not decode:

```json
{ "in": "picked-up", "fires": "trip-delay-elapsed",
  "after": { "div": [ { "config": "tms-k" }, { "fact": "excess" } ] } }
```

**Instead.** Definite time: `"after": { "config": "trip-delay-ms" }`. The
host could compute the curve and pass it in as a fact, but then the relay's
behaviour would live in the host.

**Checked.** That last objection is wrong. Glassbox's README puts timing
outside its claim, so a delay computed by the host and read by the deadline
as a quantity fact is the intended way, and the vectors enumerate it.
Glassbox's note argues against arithmetic in `after`: it would break the
argument that makes the vectors complete (only the order of quantities
matters) and make agreement between runtimes depend on `pow`.

## 2. A deadline is fixed when its state is entered

**Needed.** An inverse-time relay integrates: a current that rises while the
timer runs shortens it.

**Reproduction.** `Glassbox.Run.alarmFor` is read on entering a state; a
`Stay` leaves the timer alone. In `picked-up`, `current-changed` with a
higher `loading-percent` stays and the alarm keeps its original due time.
There is no rule form that re-resolves it short of leaving and re-entering
the state, which would also re-run entry commands.

**Instead.** Definite time; the notes say a rising loading does not shorten
the delay.

**Checked.** Partly wrong. A `Move` to the same state re-arms the deadline,
and `picked-up` has no entry commands, so re-entering it costs nothing. With
the delay as a host fact (gap 1), a self-move on `current-changed` gives a
timer that follows the current. What remains outside the machine is the
integral itself, which is memory and belongs to the host.

## 3. One deadline per state, and no history state

**Needed.** A real relay keeps its reclaim timer running through a pick-up
that drops out before tripping, so the reclose count resets only when the
reclaim time succeeds.

**Reproduction.** Two deadlines in one state are refused by the timing lint:

```json
"deadlines": [
  { "in": "picked-up", "fires": "trip-delay-elapsed", "after": { "config": "trip-delay-ms" } },
  { "in": "picked-up", "fires": "reclaim-elapsed",    "after": { "config": "reclaim-ms" } } ]
```

and there is no way for `picked-up` to remember it was entered from
`reclosing`.

**Instead.** The count resets on entering `closed`, which also happens when
a pick-up drops out. Duplicating `picked-up` into `picked-up-after-reclose`
would encode it at the cost of a second copy of every pick-up rule.

**Checked.** True for one machine. Glassbox's guide answers it by splitting
the relay into an overcurrent element and an auto-recloser, two machines
wired by the host, as real relays are built.

## 4. Commands carry no arguments

**Needed.** `shed-load` could say how much.

**Reproduction.** `"entry": ["shed-load"]` only; there is no
`{ "command": "shed-load", "args": … }`, and no command on an arrow.

**Instead.** The amount is a fact about the bus kept by the host
(`BusDecl.sheddableMw`). Not a problem in practice.

## 5. Conformance vectors hold config at its defaults only

**Needed.** Vectors that cover per-device settings.

**Reproduction.** `Glassbox.Conformance.suiteFor` varies a config only
against literals it is compared with. A guard `loading-percent >=
pickup-percent` compares a fact with a config, so every vector has
`pickup-percent` at its default, 100.

**Instead.** Settings are exercised by the differential scenarios and
`compare.py --sweep`, not the vectors.

**Checked.** The example is wrong. Config defaults count as constants, so
`loading-percent` is tried at 95, 96, 100 and 101 and both branches of the
guard are taken. The real gap is narrower: a rule that reads two settings is
only tried with them in their default order. That is gap 6.

## 6. No invariant between configs (new, 30 November 2026)

**Needed.** A relay with hysteresis needs `dropout-percent < pickup-percent`
(the under-voltage relay the other way round). If the two cross, a relay can
pick up on one solve, drop out on the next and rest closed past its pick-up
in a run that says it settled. The review of 30 November (R1) found 136 of
656 such runs reachable from the page.

**Reproduction.** Nothing in the format can say it, and no lint objects to
an artifact or a world that breaks it:

```json
"config": [
  { "id": "pickup-percent",  "default": 100 },
  { "id": "dropout-percent", "default": 95 } ]
```

with `setConfig "pickup-percent" (VNumber 90.0)` gives a world the runtime
accepts. What would serve: an `invariants` section, e.g.
`{ "op": "lt", "left": { "config": "dropout-percent" }, "right": { "config": "pickup-percent" } }`,
checked by `setConfig` (or a lint over a world) and by the conformance
generator.

**Instead.** The exhibit states the orders as data
(`Grid.Protection.configOrders`), `Grid.Devices.Simulation.prepareWith`
refuses a layout that breaks them, and the API refuses the request with both
values named.

**Checked.** True. Glassbox's note recommends changing the machine before
the format: drop out only when the loading is below both thresholds, so
crossed settings mean no hysteresis, not oscillation. It argues against an
`invariants` section for now, and says a minimum and maximum per setting
would be the cheaper first step. Not yet decided.
