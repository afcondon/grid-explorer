# What the page needs from elsewhere

Written by the page's rework (phase 3, branch `rework-page`). The page only
edited `columns/web/` and `check/page.mjs`; everything here is for the
integrator or for a Hylograph library.

## For the integrator

### 1. The protection endpoint

The page asks `POST /api/protection` with

```json
{ "forcedOut": [9], "loadFactor": 0.7, "underVoltage": false }
```

and reads the usual envelope `{success, data, error}` with `data`:

```json
{ "machines": { "overcurrent-relay": <artifact JSON>, "under-voltage-shedding": <artifact JSON> },
  "devices":  [ { "id": "oc-9", "machine": "overcurrent-relay", "attachment": { "type": "branch", "branch": 9 } },
                { "id": "uv-7", "machine": "under-voltage-shedding", "attachment": { "type": "bus", "bus": 7 } } ],
  "timeline": <Grid.Devices.Codec.timelineCodec> }
```

This is `devices/INTEGRATION.md`, section 4, as proposed. `machines` holds
only the machines some device runs.

- **The codecs for the request, `machines` and `devices` exist only in the
  page** (`src/GE/Protection/Wire.purs`), because nothing else defines them
  yet. Move them to `api/` (or `devices/src`), encode with them in the API,
  and have the page import them; delete the page's copy. Two writers of one
  shape is what the shared codecs exist to prevent. The timeline's codec is
  already the devices package's.
- **Then flip one constant**: `protectionSource = Endpoint "/api/protection"`
  in `src/GE/Data/Loader.purs`. If the endpoint lands under another path or
  shape, change the path there and the codecs above; nothing else in the page
  knows where runs come from.
- **The fixtures can go** once the endpoint answers (`public/fixtures/`,
  ~2.5 MB). `check/page.mjs` takes its expectations from whatever answer the
  page received, fixture or endpoint, so it needs no change. Its assertions
  about line 9 at 0.7 (line 39 picks up, trips, recloses, locks out; bus 7
  lost, 21.00 MW) are what the fixture, made through pandapower, says; the
  endpoint should say the same, and if it does not, one of the two adapters
  is wrong.
- **The fixture adapter** (`fixtures/solve.py`) is INTEGRATION.md's section 2
  in Python: `Check.Entry.solveSpecJson` (dispatch at the load factor,
  branches out, loads at shed buses out) into `Grid_Pandapower_foreign.solveImpl`,
  answering only for elements with a result. The API's PureScript adapter
  should agree with it run for run.

### 2. Device settings are not in the request

INTEGRATION.md's request has no settings, so the page cannot offer the trip
delay or the reclose count as knobs, and says the settings are the relays'
defaults. Proposal: an optional `settings` object per machine in the request,
e.g. `{"overcurrent-relay": {"trip-delay-ms": 4000, "reclose-attempts": 0}}`,
refused with a 400 if a key is not a config of that machine (`prepare`
already refuses an unknown setting). The answer's `devices` should then
carry each device's settings, because the page computes a running timer's
time left from the artifact under the device's config
(`GE.Protection.Timeline.timerOf`, which today uses the defaults). The
alternative INTEGRATION.md mentions, a `dueAt` on each `device-moved` entry,
would also do and is simpler for the page.

### 3. Build

- `columns/web/spago.yaml` now takes `../../devices` by path and `glassbox`
  at the commit `devices/spago.yaml` pins. Keep the two pins equal; the
  Python column will need the same pair when it serves protection runs. The
  first `make web` clones glassbox from GitHub.
- `columns/web/package.json` no longer lists the D3 modules: esbuild only.
- The `Makefile` needs no change: `make web` and `make check-page` work as
  they were.

### 4. Documents that are now stale

- `README.md`, "Layout": `columns/web/ ... draws with D3 foreigns until
  phase 3`. It draws with HATS now.
- `README.md`, "What the seam carries": "the page starts its layout from a
  circle of its own". It has fixed coordinates now (`GE.Diagram.Layout`).
- `README.md` could add a line on the page's protection run and on
  `columns/web/README.md`.
- `REPORT.md` findings 1, 3, 6 and 7 and `reviews/TRIAGE.md` rows O13/F18
  and O20 are addressed by this branch.

## For Hylograph

### A. HATS reuses an element by position, whatever its tag, and never removes an attribute

`Hylograph.HATS.InterpreterTick.rerenderTree` (hylograph-selection 0.7.0)
matches an `Elem` to the existing child at the same position and calls
`applyAttrs` on it. It does not compare the tag, and `applyAttrs` only sets.
So:

```purescript
-- first render
rerender "#box" (elem Group [] [ elem Circle [ staticNum "r" 5.0 ] [] ])
-- second render
rerender "#box" (elem Group [] [ elem Line [ staticNum "x2" 10.0 ] [] ])
-- the DOM now holds <circle r="5" x2="10">: a circle, with a line's attribute
```

and a render that leaves out an attribute an earlier one set (say
`stroke-dasharray`) leaves the old value in place. The fix in the library:
replace the element when its tag differs, and remove attributes the new
spec does not name (or document that a tree must keep its shape).

Here: every element is given the same set of attributes on every render
(`stroke-dasharray "none"` rather than nothing), every top-level shape is
fixed, and everything that varies is a keyed `forEach` in a group of its own
(`GE.Diagram.Draw`, module header).

### B. `estimateTextWidth` is not exported

`Hylograph.Components.Legend.estimateTextWidth` (hylograph-components 0.1.2)
exists but is not in the module's export list. The page needs it to size the
white box behind a device's words, and has a local `boldTextWidth` marked as
a stand-in (`GE.Diagram.Draw`).

### C. No legend for continuous scales or line weights

`Hylograph.Components.Legend` draws categorical swatches (marks, or lines of
one width). The page's legend needs two continuous colour ramps with ticks
(loading, voltage), three line weights, and dash styles. It is drawn by hand
in `GE.Diagram.Draw.legendTree`, with HATS.

### D. No multi-stop colour scale

`Hylograph.Scale` has two-colour interpolation (`interpolateRgb`) and the
d3-chromatic schemes, but no scale from a numeric domain with several stops
to colours (d3's `scaleLinear().domain([0, 60, 80, 100, 130]).range([...])`).
The loading colour is built from `interpolateRgb` over a table of stops
(`GE.Diagram.Encoding.loadingColour`).
