# The pages

Two Halogen pages, each its own bundle in its own directory under `public/`,
drawn with Hylograph's HATS (`hylograph-selection`). There is no D3 and no
foreign drawing code: every mark is placed by PureScript, and every field
read is typed against `api/` and `devices/`.

| Path | Module | Needs |
|---|---|---|
| `public/py/stepper/`, `public/jl/stepper/` | `GE.Stepper.Main` | nothing but static files: one bundle (in `py/stepper/`), each its own `data/` (`make stepper-data`, `make stepper-data-julia`) |
| `public/lab/` | `GE.Main` | the API behind `/api` (`serve.mjs`) |
| `public/index.html` | | nothing: the hub, static HTML and `landing.css` (one inline script: old `/#anchors` to `/py/`) |
| `public/py/index.html`, `public/jl/index.html` | | nothing: the two front doors, Python and Julia, static HTML and `landing.css` |
| `public/how/` | | nothing: a page that sends its visitors to `py/stepper/#how` |
| `public/stepper/` | | nothing: the Python replay's old address, which sends its visitors to `py/stepper/` |

Visitors read the Stepper as **The Relays**: its title, its heading and its
tab say so. The module, the URL, the files and the checks keep "Stepper".

Both carry `GE.Shell.masthead` (Overview, The Relays, Lab) and one stylesheet,
`style/ge.css`, whose colours, type scale and spacing are custom properties;
`make web` copies it beside each page so each directory is complete alone.

`machine-drawing/` is a package of its own, `glassbox-machine-drawing`
(`Glassbox.Draw.Machine`): a Glassbox machine as a HATS tree, depending on
Glassbox and Hylograph only (`upstream/glassbox-machine-drawing.md`).

The libraries: `hylograph-selection` and `hylograph-components` are taken
from GitHub, pinned by commit at the head of their fix branches
(`spago.yaml`), **temporarily, until both release 0.8.0**.

## The Stepper ("The Relays")

`py/stepper/index.html` (and `jl/stepper/index.html`, the same for Julia) holds two things: `#app`, where `GE.Stepper.Main`
mounts the app, and below it `#how`, static HTML with no script: how the
replay works (it was its own page, `how/`, until December 2026). `#how` is
styled in `ge.css` under `.rl-how`, in the light voice of the Glassbox mock
(IBM Plex Sans Light and ExtraLight, small tracked capitals, hairlines), so
nothing else on either page is touched by it. The masthead's badge says
"A replay: no Python is running here." and links once, to `#how`.

`GE.Stepper.App`. A cold visit opens the panel (`#about-panel`, a native
`<dialog>` opened with `showModal` through `Web.HTML.HTMLDialogElement`;
dismissal is kept in `localStorage` through `Effect.Exception.try`). Then
the sticky transport bar (`#transport`: the clock, the steps, the
scrubber, and the run as one line, `#story-title`, with `#change-run`, which
opens `#chooser`), and two columns: the network (`#network`: captioned by
`#now-headline`, the single-line diagram, `GE.Diagram.*`, shared with the
Lab, `#moment-totals` under it, its legends under a "Key" disclosure) and every event
(`#every-event`: the lanes, `GE.Stepper.Lanes`, drawn at the measured width
of their box, and the list, whose current row carries `#now-reasons` from
`GE.Stepper.Narrative`), beside the machine (`.st-side`, sticky, 432 px: one layout, top to
bottom at 14 and 12 px, which fits it, drawn in `quietStyle`, the package's style with its greys a step
lighter; its key and caption in a disclosure). Loads the two device
artifacts and the recording for the load factor shown
(`GE.Stepper.Data`) and runs the scenario with `Grid.Stepper.runFrom`. The
state is in the URL fragment. A state not in the recording shows
`#not-recorded`. Keys: arrows step, Home and End, space plays, except in a field, in `#how`, or while `#how` is being read (its top above the middle of the window).

# The Lab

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
- **A protection run**, from `POST /api/protection`. The page opens on one:
  the headline, line 9 out at load factor 0.70 with under-voltage shedding
  off, at its end. A sentence under the title says that 0.70 is otherwise
  quiet and where the busy operating points are. Choose a line (or click
  one), run, and scrub. The cursor is the entry index; the time is the label
  (`devices/INTEGRATION.md`, section 5). At each event the diagram is the
  network as the timeline has it: breakers from the switching entries so
  far, flows, voltages and dead elements from the last solve, and each
  device that is not resting in its initial state says what it is doing and
  how long its timer has left. The current event's subject is marked.
  Totals at the moment on the slider: served, shed, lost. How the run ends
  is said apart, in its own box, as a statement about its end.
- **The relays' settings**, per machine: the overcurrent relay's pick-up,
  drop-out, trip delay, dead time and reclose attempts; under-voltage
  shedding on or off, its pick-up, drop-out and delay. Each shows the
  machine's own default, read from the artifact in the answer. A changed
  setting is sent for every device of that machine with the next run, and
  the run says what was changed. Pick-up and drop-out must not cross; the
  API refuses a run where they do and the page shows its reason. A running
  timer's due time is the one the simulation reports on the device's last
  move (`DeviceMoved.alarm`); the page computes no deadline.
- **What the relays model** is said under "Take a line out": illustrative
  settings, overload rather than faults, and that a real scheme would not
  reclose onto an overload.

## Conventions

- **Ids are pandapower's, from 0**, as in the API, its README and every
  request. MATPOWER's bus n is bus n − 1 here. A mark is labelled with its id and
  nothing else.
- **One channel, one meaning** (`GE.Diagram.Encoding`): colour of a line is
  loading; weight of a line is the N-1 verdict; fill of a bus is voltage,
  on one purple ramp from 1.05 down to 0.88 pu, with ticks at N-1's limits
  (0.90, 0.95) and the shedding relay's pick-up; a bus under a limit has a
  heavy outline (under 0.95) and a ring as well (under 0.90), drawn apart
  from its fill; shape is identity (bar bus, circle generator, square external grid, arrow
  load); state is drawn apart (dashed with a hollow square: breaker open;
  dotted grey or hollow: no source; words in a box: a device at work; a dark
  halo, or dark dashes on a line that is open or dead: focus; fading: not
  involved). An open line is thin and dashed whatever its N-1 weight.

## Where the state is

`GE.Component.App` holds it all: `hovered`, `selected`, the cursor, the
answers. `GE.Diagram.Scene` turns state into marks with every encoding
decided; `GE.Diagram.Draw` turns marks into a HATS tree and decides nothing.
The drawing has no handlers. One Halogen listener on the diagram's box reads
the `data-branch` or `data-bus` of what the pointer is on.

## Where runs come from

`GE.Data.Loader` posts the request to `Grid.Api.protectionPath` and decodes
the answer with `Grid.Api.protectionReportCodec`: the codecs the API encodes
with, compiled into the page from `api/` and `devices/`. The page has no
codec of its own for any answer.

## What it worked around

Four things the page needed from Hylograph are written up in
`upstream/HYLOGRAPH-GAPS.md`. All four are fixed on the libraries' branches
and the workarounds are gone. With no API behind it (a static host, or the
API down), the Lab says so in one sentence and points at the Stepper and
the install instructions (`GE.Data.Loader.Failure`: `Unreachable`).

## Check

```bash
make check-page                                      # the Lab: own API and page server on spare ports
PAGE_URL=http://127.0.0.1:3144 node check/page.mjs   # a page already served (it opens /lab/)
make check-stepper                                   # the Stepper: every recorded run replayed, then the page
```

Screenshots go to `build/page-screenshots/`.
