# Glassbox: drawing a machine, and the edges a number guards

Found building the Stepper's machine view (30 November 2026), against
Glassbox `31150a4` (the pin `devices/spago.yaml` uses), `glassbox-draw` at
the same commit, and `hylograph-layout` 0.7.0. Not filed.

## 1. `Edges.edgesOf` loses every edge guarded on a number (a bug)

`Glassbox.Edges.edgesOf` with `defaultOptions` (`factsUnknown: true`)
enumerates the facts the host has not reported with `assignments`, which
tries every fact at `false` and `true` only. A guard that compares a
quantity fact with a number (`loading-percent >= pickup-percent`) then
compares a boolean with a number, which `compareValues` reads as false on
every row. So the edge it guards is never found.

`Glassbox.Conformance` met the same problem and fixed it there: its
`worldsFor` tries a quantity at every whole number that can change a
comparison (`quantityCandidates`), and its header says why. `Edges` was not
changed with it.

Reproduction (`devices/machines/` here; any machine with a numeric guard):

```js
// node, against a purs build that has Glassbox in output/
const spec = (await import('./output/Glassbox.Codec.JSON/index.js'))
  .parseSpec(fs.readFileSync('devices/machines/overcurrent-relay.json', 'utf8')).value0;
const E = await import('./output/Glassbox.Edges/index.js');
const R = await import('./output/Glassbox.Run/index.js');
E.edgesOf(E.defaultOptions)(R.worldFrom(spec))(spec).length   // 7; the machine has 11
```

Missing from the overcurrent relay: `closed -> picked-up` and
`reclosing -> picked-up` (`current-changed`, guarded on the loading),
`picked-up -> closed` (the drop-out), and `picked-up -> tripped` (the trip,
guarded on the reclose count). Missing from the shedding relay:
`normal -> timing`. That is the relay's whole purpose gone from its drawing,
and `glassbox-draw`, `toStateDiagram` and `unreachableStates` inherit it.

**The fix belongs in `Glassbox.Edges`**: enumerate worlds as
`Conformance.worldsFor` does (by kind), or call it. **Here**,
`Glassbox.Draw.Machine.edgesUnder` (`columns/web/machine-drawing/`) does
exactly that from outside: `edgesOf` with `factsUnknown: false` under each
world `worldsFor` gives for every fact of the configured machine, then
`merge`. It finds all 11 and all 3.

## 2. Nothing draws a machine (a missing piece)

`glassbox-draw` turns an edge set into `DataViz.Layout.StateMachine`'s
vocabulary (`describe`, `inducedFrom`), and `hylograph-layout` lays it out
(`layoutWithConfig`, `treeStrategy`, the path helpers). The step from a
layout to marks exists only inside the state-machine demo
(`purescript-hylograph-demos/state-machine`, `Glassbox.Demo.Render`), an app
with its own palette, hover callbacks and fixed captions. There is no
library function from a machine to a HATS tree, so an app that wants to
show a machine running writes one.

**What was built here**: `Glassbox.Draw.Machine`, a package of its own
(`columns/web/machine-drawing/`, `glassbox-machine-drawing`) so that the
compiler holds it to Glassbox and Hylograph. It reuses `describe`,
`inducedFrom`, `treeStrategy` and the path helpers, and adds:

- `edgesUnder` (above);
- `configured`: the spec with a device's settings as its config defaults,
  so the edges and the values worth trying are the machine as it runs (with
  no reclose, `picked-up -> tripped` is not there);
- `machineLayout`: the tree layout, edges labelled with their events' ids;
- `machineTree :: Style -> (String -> String) -> Spec -> Highlight -> layout -> Tree`:
  a pill per state (two for a final one), each edge with its arrowhead and
  label, the initial arrow, and a `Highlight` from the host: the current
  state lit, the transition just taken marked (an event edge and a deadline
  edge between one pair are told apart), the pending deadline's edge
  labelled. Events whose source is the user (the disturbance) are drawn
  faint and unlabelled. `data-` attributes say what is drawn, for checks.

Nothing is per machine: both relays are drawn by the same code from their
artifacts. Known limits: edge labels can touch an edge near a busy state
(`picked-up` has five edges), and the layout has no label placement of its
own; a label-collision pass would belong in `hylograph-layout`.

Proposed home: `glassbox-draw`, beside `describe`, with `edgesUnder` going
away once `Edges` enumerates by kind.
