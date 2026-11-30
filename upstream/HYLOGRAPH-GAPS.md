# What the page needed from Hylograph and did not find

Found while redrawing the page on HATS (phase 3, 30 November 2026). The
Hylograph libraries were not changed here; each gap has a workaround in this
repository, marked in the code with `WORKAROUND, upstream/HYLOGRAPH-GAPS.md, gap X`.
`git grep "HYLOGRAPH-GAPS.md, gap"` finds them all.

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
