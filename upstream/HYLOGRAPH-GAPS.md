# What the page needed from Hylograph and did not find

Found while redrawing the page on HATS (phase 3, 30 November 2026).

## Status, 30 November 2026 (branch `stepper`): fixed upstream, used here

All four are fixed on unreleased branches of the libraries, and the pages
now build against those checkouts by path (`columns/web/spago.yaml`), with
every workaround below removed. Temporary until both release 0.8.0.

| Gap | Fixed in | Used here as |
|---|---|---|
| A | `hylograph-selection` `fix/hats-rerender-and-friends`, `163be19` (and later commits on that branch) | `GE.Diagram.Draw`: a closed line has no `stroke-dasharray` at all; the limit outline and ring are drawn only on a bus under a limit; the legend's shed marker only when the pick-up is known |
| B | `hylograph-components` `fix/legend-exports-and-ramps`, `db83407` | `boldTextWidth` is `1.1 × estimateTextWidth` (the library's estimate is for regular weight) |
| C | same, `db83407` | the two ramps are `rampLegend`; the weights and dash styles are `legend` with `SwatchStroke` |
| D | `hylograph-selection`, `8459a86` | `loadingColour = piecewise interpolateRgb loadingStops` |

**How they behaved in a real app.** No fix misbehaved. The Lab's page
check (100 assertions, including every event of three runs drawn as their
timelines say, computed styles and rendered boxes) passes against them
unchanged except one helper, which read the limit outline's computed
`display` and now finds the element absent instead of hidden. The Stepper
re-renders its lanes, diagram, legend and machine drawing on every step,
across runs of 4 to 108 events whose lanes, tags and edges come and go,
with no stale attribute or wrong element seen. The screenshots before and
after match, except that the legend's shed label now sits on its own row
below the ramp's labels (better) and the line-state legend is wider.

Two things to know, neither a bug:

- `Legend.legend` and `rampLegend` set their text's size, colour and
  family as attributes from the `Theme`, so a page's stylesheet does not
  reach them; the page passes a theme with its own font and 13 px.
- Neither draws a title; each is placed under one in a drawing of the
  page's (a `Group` with a `transform` around the library's `<svg>`).

The original write-up, kept for the record:


Versions: `hylograph-selection` 0.7.0 (registry 85.2.0), and
`hylograph-components` 0.1.2.

## A. HATS `rerender` reuses an element by position, whatever its tag, and never removes an attribute

`Hylograph.HATS.InterpreterTick.rerenderTree` matches each `Elem` to the
existing child at the same DOM position and calls `applyAttrs` on it. It
does not compare the tag, and `applyAttrs` only calls `setAttribute`.

```purescript
-- first render
rerender "#box" (elem Group [] [ elem Circle [ staticNum "r" 5.0 ] [] ])
-- second render
rerender "#box" (elem Group [] [ elem Line [ staticNum "x2" 10.0 ] [] ])
-- the DOM now holds <circle r="5" x2="10">: a circle, with a line's attribute
```

```purescript
rerender "#box" (elem Line [ staticStr "stroke-dasharray" "4 2" ] [])
rerender "#box" (elem Line [] [])
-- the line is still dashed
```

The fix belongs in the library: replace the element when its tag differs,
and remove the attributes an earlier render set that this one does not name
(or document that a re-rendered tree must keep its shape and its attributes).

**Workaround** (`columns/web/src/GE/Diagram/Draw.purs`, module header): every
element is given the same set of attributes on every render
(`stroke-dasharray "none"` rather than nothing), every top-level shape is
fixed, and everything whose number varies (lines, buses, halos, device tags)
is a keyed `forEach` in a group of its own. The legend is four separate
drawings, each with a fixed shape.

## B. `estimateTextWidth` is not exported

`Hylograph.Components.Legend.estimateTextWidth :: Number -> String -> Number`
exists but is not in the module's export list.

```purescript
import Hylograph.Components.Legend (estimateTextWidth)
-- Error: Cannot import value estimateTextWidth from module Hylograph.Components.Legend
```

The page sizes the white box behind a device's words with it, and to keep
device tags from overlapping one another.

**Workaround**: a local `boldTextWidth` in `GE.Diagram.Draw`.

## C. No legend for continuous scales, line weights or dash styles

`Hylograph.Components.Legend` draws categorical swatches: a mark, or a line
of one width, per item. The page's legend needs two continuous colour ramps
with ticks (loading in % of rating, voltage in pu), three line weights (the
N-1 verdict) and three dash styles (closed, open, no source). None of these
is a `LegendItem`.

A minimal request: a `rampLegend` taking a domain, a colour function or a
list of stops, and tick values; and a `LegendItem` that carries a stroke
width and a dash pattern.

**Workaround**: `GE.Diagram.Draw.legendTrees`, drawn by hand in HATS.

## D. No scale from a numeric domain with several stops to colours

`Hylograph.Scale` has two-colour interpolation (`interpolateRgb`) and the
d3-chromatic schemes, and continuous scales from numbers to numbers, but no
piecewise scale from a domain with several stops to colours: d3's

```js
scaleLinear().domain([0, 60, 80, 100, 130]).range(["#cfd4da", "#7c8794", "#e3a21a", "#d1352b", "#6e0f0f"])
```

The loading colour needs exactly that: grey while unremarkable, amber from
the 80 % warning limit, red from the 100 % critical limit.

**Workaround**: `GE.Diagram.Encoding.loadingColour` walks a table of stops
and interpolates between two of them with `interpolateRgb`. The legend's
gradient is drawn from the same table.

## E. The state-machine layout cannot be asked for a legible drawing

Found making the Stepper's machine drawing readable on video (30 November
2026, `hylograph-layout` 0.7.0, `DataViz.Layout.StateMachine`). Open; not
filed. Four limits, each a fixed number or a missing pass inside the
library, none reachable through `LayoutConfig`:

1. **`treeStrategy` fixes the direction and the spacing.** It always lays
   depth out left to right (`orientation: GL.Horizontal`) and spaces nodes
   by `2 * stateRadiusY + 110` and `2 * stateRadiusX + 90`. A tall, narrow
   box (a side column, a phone) cannot ask for top to bottom, and nothing
   can ask for the gaps the labels need.
2. **Every state has one size.** `stateRadiusX`/`Y` are per layout, not per
   state, and nothing sizes a state from its name: the caller guesses a
   radius and the name fits or does not.
3. **An arc bows at most 30 units, whatever is in its way.** `arcPath`
   takes `min 30.0 (dist * edgeCurvature)`. An edge back over two or three
   layers is drawn straight through the states between (the overcurrent
   relay's `reclosing -> closed` passed just under `tripped`), and its
   end points are set from the straight line's direction on an ellipse,
   so on a pill a diagonal edge's arrowhead lands inside the state.
4. **Labels are placed blind.** A label sits `labelOffset` off its arc's
   control point, with no look at other labels, states or edges; and
   `computeBounds` pads every label by a fixed 34 units either side,
   whatever its length. Near a state with five edges (`picked-up`) labels
   met edges and each other at every size tried.

Reproduction: any machine with a state of in- and out-degree four or more
and an edge back over two layers. With the overcurrent relay
(`devices/machines/overcurrent-relay.json`, its 11 edges from
`Glassbox.Draw.Machine.edgesUnder`):

```purescript
layoutWithConfig defaultConfig (treeStrategy (inducedFrom described "closed")) described
-- one orientation; reclosing -> closed bows 30 units across a 570-unit
-- span, through the row of states; labels of picked-up's edges overlap
```

**What was done here**, in `Glassbox.Draw.Machine` (written to move
upstream), using `Data.Graph.Layout.treeLayout` directly and none of the
state-machine layout's geometry: a `Direction` (left to right, top to
bottom) and gaps between layers and between siblings as options; pills as
wide as the widest name measured from the type (`textWidth`); edges routed
as curves clipped at the pills that bow only as far as they must to clear
every other state, with edges back over two layers or more leaving and
arriving sideways (a cubic) when asked; a label placement pass that tries
boxes beside each edge and keeps the cheapest that touches no state, label
or edge; one label for an edge and its reverse, or for the edges a deadline
can take from one state; `fittedLayout` to pick the first of several
layouts that fits a width; and everything drawn at its own size in
pixels. Of these, the direction and spacing, per-state sizes, obstacle-aware
bows and the label pass belong in `hylograph-layout`.
