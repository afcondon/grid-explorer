# The page

A Halogen page that draws with Hylograph's HATS (`hylograph-selection`). There
is no D3 and no foreign drawing code: every mark is placed by PureScript, and
every field it reads is typed against `api/` and `devices/`.

## What it shows

- **The network as a single-line diagram** with fixed coordinates
  (`GE.Diagram.Layout`). Laid out by hand: no two branches cross, and the
  three zones of pandapower's case30 (`bus.zone`) sit in three shaded
  regions. The SVG has a `viewBox`, so it scales to its box and is never
  clipped. The legend is a separate drawing below it.
- **N-1, drawn and listed.** Line colour is loading, either now or the worst
  under N-1 (a switch; the worst case is the default). Line weight is the
  verdict on taking that line out. The 41 outages are listed worst first,
  each with its reasons (the lines it overloads, the buses it cuts off or
  leaves under voltage, the load and generation it strands). Pointing at an
  outage marks its line and what it affects on the diagram; pointing at a
  line marks its row; pointing at a bus marks the outages that do something
  to it. A click keeps the selection.
- **Voltage** is the bus fill, purple below 1.00 pu and green above
  (0.95 to 1.05, clamped). Case30 at 0.7 runs from 0.974 to 1.00 pu.
- **The load factor**, as before. An answer for a load factor the slider
  has left is dropped.
- **A protection run.** Choose a line (or click one), run, and scrub. The
  cursor is the entry index; the time is the label (`devices/INTEGRATION.md`,
  section 5). At each event the diagram is the network as the timeline has
  it: breakers from the switching entries so far, flows, voltages and dead
  elements from the last solve, and each device that is not resting in its
  initial state says what it is doing and how long its timer has left. The
  current event's subject is marked. Totals: served, shed, lost, and how the
  run ended.

## Conventions

- **Ids are pandapower's, from 0**, as in the API, its README and every
  request. IEEE bus n is bus n − 1 here. A mark is labelled with its id and
  nothing else.
- **One channel, one meaning** (`GE.Diagram.Encoding`): colour of a line is
  loading; weight of a line is the N-1 verdict; fill of a bus is voltage;
  shape is identity (bar bus, circle generator, square external grid, arrow
  load); state is drawn apart (dashed with a hollow square: breaker open;
  dotted grey or hollow: no source; words in a box: a device at work; a dark
  halo: focus; fading: not involved).

## Where the state is

`GE.Component.App` holds it all: `hovered`, `selected`, the cursor, the
answers. `GE.Diagram.Scene` turns state into marks with every encoding
decided; `GE.Diagram.Draw` turns marks into a HATS tree and decides nothing.
The drawing has no handlers. One Halogen listener on the diagram's box reads
the `data-branch` or `data-bus` of what the pointer is on.

## Protection runs: the fixtures, and connecting the endpoint

The API does not serve protection runs yet. Until it does, the page reads
**fixtures**: runs of the devices package's own simulation on case30, with
the device layout `devices/INTEGRATION.md` recommends (an overcurrent relay
on every line; under-voltage relays on every bus with load, when asked) at
default settings, against power flows pandapower computed through the API's
own seam. One file per request, for each line out alone at load factor 0.70,
with and without shedding: `public/fixtures/protection/`. Each is the
envelope the proposed `POST /api/protection` would answer.

```bash
make api                                  # from the repository root
cd columns/web && spago build && cd ../..
node columns/web/fixtures/generate.mjs    # ~5 s; writes the 82 fixtures
```

`fixtures/generate.mjs` runs `GE.Fixture.Generate` on Node with a solver
that answers from a table; any run that asks for a topology the table lacks
stops and names it, `fixtures/solve.py` has pandapower solve those, and the
runs go again until none asks for anything new. Nothing in `GE.Main`
reaches the generator, so it is not in the bundle.

To connect the endpoint, change one constant in `GE.Data.Loader`:

```purescript
protectionSource = Endpoint "/api/protection"
```

and see `NEEDS.md` for what the API side must match.

## Check

```bash
make check-page                                      # own API and page server on spare ports
PAGE_URL=http://127.0.0.1:3144 node check/page.mjs   # a page already served
```

Screenshots go to `build/page-screenshots/`.
