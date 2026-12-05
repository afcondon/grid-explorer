# Grid Explorer

**PureScript judges the network; pandapower does the physics.**

A demo of [Pythia](https://github.com/afcondon/Pythia), a Python backend for
PureScript. The website, with a replay you can step through in your browser:
**https://grid-explorer.hylograph.net**

N-1 contingency analysis, a simulation of protection relays acting over time,
and topology metrics, over pandapower's `case30` (the MATPOWER case, a
modified IEEE 30-bus system), with a page to drive them: move the load
factor, take out a line, change a relay's settings, scrub through what the
relays do. **The demo** is that program, run on your own machine; its page
is the **Lab**, which needs the API running. **The replay** is the website's
stand-in for it, the **Stepper**, which visitors read as **The Relays**: a
protection run stepped event by event in your browser, with no server, the
same PureScript compiled to JavaScript against power flows recorded from
pandapower (its section `#how`, below the replay, says how). The operating point, the
verdicts, the relays' runtime, the graph search and the arithmetic are
PureScript, compiled to Python by [Pythia](https://github.com/afcondon/Pythia)
(`purepy`). The relays' behaviour is data: two
[Glassbox](https://github.com/afcondon/purescript-glassbox) state machines in
`devices/machines/`. The power flows, and the N-1 loop itself, are
pandapower's.

A second backend, **the Julia column** (`columns/julia/`), runs the same
PureScript compiled by [Jurist](https://github.com/afcondon/Jurist) with
PowerModels.jl in pandapower's place, behind the same API, and is held to
the Python column's answers (below, "The Julia column").

## Run it without building it

Each [release](https://github.com/afcondon/grid-explorer/releases/latest)
carries two ready-to-run archives: the program already
compiled, the pages already built, with a start script that serves both
from one process. Neither needs Node, PureScript or Haskell.

- **`grid-explorer-python-<version>.tar.gz`** needs only Python 3.12,
  3.13 or 3.14: `python3 run.py` (the first run makes `.venv` and installs
  the pinned packages, wheels only), then http://localhost:3034/. On any
  other Python it says which to use and stops.
- **`grid-explorer-julia-<version>.tar.gz`** needs only Julia 1.13 (1.13.3
  is the version checked):
  `julia run.jl` (the first run installs the pinned packages, a few
  minutes), then http://localhost:3036/.

Each archive's README says the rest. `make bundles` makes them in `dist/`
from what `make` built, named by `git describe --tags --always --dirty`;
`bundle/` holds their READMEs and start scripts. The start scripts set
`GE_STATIC_DIR`, which has the API serve the pages too
(`Server.Flask.serveDirectory`, `Server.Http.serveDirectory`: Flask's
`send_from_directory` and `HTTP.fileserver`), so no `serve.mjs`.

`make check` checks both (`bundle/check.py`): every generated file in the
archive must be byte for byte a fresh compile of the source, every other
file the repository's, and nothing else in it; then it is unpacked outside
the repository, set up with only what its README says (`python3 run.py`
under each of 3.12, 3.13 and 3.14, each in a fresh copy; `julia run.jl`
with an empty Julia depot), started on a spare port, and its answers to six
API requests must be the repository's build's (made under 3.12), text for
text, its pages the archive's files, and `check/page.mjs` must pass against
it. Under Python 3.11, `run.py` must stop with one sentence and install
nothing. Python 3.15 is refused too: the pinned NumPy and pandas have no
wheels for it.

## Build, check, run

```bash
git clone https://github.com/afcondon/grid-explorer
cd grid-explorer
make          # Python environment, API (PureScript -> Python), JS test column, the two
              # pages, and the Stepper's recorded power flows (about 80 s, needs pandapower)
make check    # the device machines; the analysis on JS against Python; the API against
              # its native reference; every Stepper run replayed in JS against Python;
              # the Stepper from a plain static server; the Lab
make run      # API on 127.0.0.1:3033, pages on http://localhost:3034 (/stepper/, /jl/stepper/, /lab/)
make run-julia  # the Julia API on 127.0.0.1:3035, pages on http://localhost:3036
```

### What it needs, and how to install it

What CI does on every push (`.github/workflows/ci.yml`, with the tools in
`.github/actions/toolchain/action.yml`), on stock GitHub runners and with no
Nix: this list is the one a machine follows.

| tool | version CI uses | installed by |
|---|---|---|
| Node and npm | 22 | nodejs.org, or your package manager |
| `purs`, `spago`, `esbuild` | 0.15.17, 1.0.5, 0.27.2 | `npm install -g purescript@0.15.17 spago@1.0.5 esbuild@0.27.2` |
| Python | 3.12 for the build (`.python-version`); the Python bundle's check also needs 3.11, 3.13 and 3.14 | python.org, or your package manager (`uv python install 3.13` and so on) |
| [`uv`](https://docs.astral.sh/uv/) | latest | `curl -LsSf https://astral.sh/uv/install.sh \| sh` |
| GHC and Stack (to build purepy) | GHC 9.8.4 | [GHCup](https://www.haskell.org/ghcup/): `ghcup install ghc 9.8.4 && ghcup set ghc 9.8.4`, and `ghcup install stack` |
| Pythia (purepy) | the commit in `compilers.env` | `git clone https://github.com/afcondon/Pythia && cd Pythia && git checkout <PYTHIA_COMMIT> && stack build --copy-bins --local-bin-path ~/.local/bin` |
| Google Chrome (for `make check`) | the runner's | found at the usual place on macOS and at `/usr/bin/google-chrome` on Linux; else `CHROME=/path/to/it`. Chromium runs the checks but cannot play the Lab's H.264 recording, so one check fails under it |

Then `make PYTHIA=/path/to/Pythia PUREPY=~/.local/bin/purepy`; `PYTHIA` is
read only to record its commit (`PUREPY_REVISION`). Without `PUREPY` the
Makefile runs `stack exec` in the Pythia checkout; without `PYTHIA` it looks
at `../../purescript-backends/purescript-python`. Building Pythia compiles
the PureScript compiler as a library: about 40 minutes the first time, and a
few GB under `~/.stack`. The Pythia stack.yaml uses the GHC on your `PATH`
(`system-ghc`), hence 9.8.4 there.

Where `julia` runs, `make` also builds the Julia column and `make check`
checks it; elsewhere both say `SKIP` for it and carry on. It needs Julia
(CI: 1.13.3, from julialang.org or `juliaup`) and purejl from a
[Jurist](https://github.com/afcondon/Jurist) checkout at the commit in
`compilers.env`, built the same way (`make JURIST=/path/to/Jurist
PUREJL=~/.local/bin/purejl`, and `JULIA=/path/to/julia` if it is not on
your `PATH`; `columns/julia/README.md`).

`compilers.env` pins Pythia and Jurist by commit, and CI builds exactly
those. To move a pin, change the commit there and push: CI builds the new
compiler once (cached by commit afterwards) and runs every check with it.

On Ubuntu 23.10 and later Chrome finds no usable sandbox (AppArmor
restricts unprivileged user namespaces); the page checks then start it with
`--no-sandbox` and print a `note` saying so (`check/browser.mjs`).

**Where this is known to work.** Ubuntu (GitHub's `ubuntu-latest`, 24.04)
and macOS (`macos-latest`, Apple silicon), both without Nix: CI runs `make`
and `make check` on each, the Julia column and both bundles on Ubuntu. On
the owner's Mac the same tools come from Nix. Windows has never been tried:
the Makefile and the check scripts assume a POSIX shell.

`columns/python/output-py/PUREPY_REVISION` says which purepy built the API:
the Pythia checkout's HEAD, the binary's path and build time, and
`stale-binary` (with a warning) if that binary is older than HEAD's commit.
purepy cannot say what it was built from (`bin/purepy-revision.sh`).

Nothing built is committed: `make` produces the Python from the PureScript,
the page bundles from their source, and the Stepper's recording from
pandapower every time. The Python packages are pinned by `uv.lock`.

**Temporary pins.** `columns/web` takes `hylograph-selection` and
`hylograph-components` from GitHub at the head of their fix branches
(`fix/hats-rerender-and-friends` and `fix/legend-exports-and-ramps`), pinned
by commit in `columns/web/spago.yaml`. This is until both libraries release
0.8.0; then it goes back to the registry (`upstream/HYLOGRAPH-GAPS.md`).

## Layout

One shared core and one column per runtime, after
[polyglot-template](https://github.com/afcondon/polyglot-purescript-template):

```
devices/                 THE PROTECTION DEVICES: its own package and checks (devices/README.md)
  machines/*.json          the two relays, as Glassbox artifacts
  vectors/*.json           their conformance vectors
  src/Grid/Devices/        the discrete-event simulation and its codecs          FFI-free
api/src/                 THE CONTRACT, compiled into every column      FFI-free
  Grid/Types.purs          vocabulary and the network's wire types, with codecs
  Grid/Api.purs            routes, and every answer's type and codec
core/src/                THE ANALYSIS                                   FFI-free
  Grid/Solver.purs         the solver as an interface: four operations, their JSON
  Grid/Dispatch.purs       what a load factor means
  Grid/Network.purs        case + results -> the network the page draws
  Grid/Severity.purs       limits, what an outage is charged with, the verdict
  Grid/Contingency.purs    N-1: one sweep, then the verdicts
  Grid/Protection.purs     the device layout, the settings' bounds and orders, and the
                             simulation's solver over this one
  Grid/Graph.purs          BFS, components, degree, diameter
  Grid/Metrics.purs        topology + loading metrics
  Grid/Request.purs        what a request may ask, and every refusal's words
  Grid/Transcript.purs     record a solver's calls; answer from the record
  Grid/Scenarios.purs      the demo case, and the questions the JS test asks
  Grid/Stepper.purs        the Stepper's recorded space, its recording, and a run from it
columns/python/          the API server
  src/Main.purs            routes
  src/Grid/Pandapower.purs the solver: pandapower behind three foreign calls
  src/Server/              Flask, the environment, reading a file
  src/Check/Entry.purs     entry points for native/compare.py and check/record.py
  ffi-py/                  the foreigns (pandapower, Flask, os.environ, open)
columns/node/            the same core on the stock JS backend, against a transcript
columns/julia/           the same API on Julia (Jurist), PowerModels.jl as the solver
  src/Grid/PowerModels.purs  the solver: two foreign calls into PowerModels, the rest PureScript
  case/                      pandapower's case30, exported for PowerModels, checked against pandapower
  bench/                     its timings, and the same N-1 and metrics in plain Julia
columns/web/             the pages, Stepper and Lab: Halogen, drawn with Hylograph's HATS, no
                           D3 and no foreign drawing code (columns/web/README.md)
  machine-drawing/         Glassbox.Draw.Machine: a Glassbox machine as a HATS tree (Glassbox and
                           Hylograph only; written to move upstream)
  style/ge.css             the one stylesheet: colours, type scale, spacing as custom properties
native/                  the same analysis in plain Python, and the differ
  protection_native.py     the protection simulation, with a small Glassbox interpreter
  seam.py                  the protection seam's per-solve figures, measured
serve.mjs                serves the pages (the hub at /, the doors, the replays, the Lab) and forwards /api to the API
check/                   the HTTP check, the page checks, the transcript and Stepper recorders, and
                           the Julia API against the Python one (julia_api.py)
bin/purepy-revision.sh   records which purepy built the API
upstream/                gaps in pandapower, Pythia, Glassbox and Hylograph, one file
                           each, with a reproduction; the pandapower one filed (upstream/README.md)
```

**One codec per wire type.** `api/` declares each answer's type and one
`codec-argonaut` codec for it. The API encodes with that codec and prints with
`Data.Argonaut.Core.stringify`; the page parses and decodes with the same
codec. The Flask binding is handed text. Closed sets (`severity`, `busType`,
a branch's `kind`) are ADTs with their wire labels written in the codec. This
became possible when Pythia gained `Foreign.Object` and `Data.Argonaut.Core`
(Pythia ADR-0005).

**The core has no foreign import.** The analysis is handed a solver, a record
of four operations over JSON descriptions (`Grid.Solver`):

- `describe` a case: its buses, lines, transformers, loads and generators;
- `solve` one operating point, described in full (every load, every
  generator set-point, the branches out);
- `flows`, the same solve answered narrowly: bus voltages and branch loadings
  only, which is all the protection relays read;
- `sweep` N-1: an operating point and the outages, in one call.

The Python column supplies pandapower (`Grid.Pandapower`). The Julia column
supplies PowerModels.jl (`Grid.PowerModels`), with `sweep` a loop over its
power flow, since it has no contingency analysis. The JS test column
supplies a transcript. So `core/` compiles under the stock JavaScript backend,
and the same analysis source runs on all three.

## The analysis on two backends

```bash
make check-js
  recorded 8,276,909 characters in 14.9 s: build/transcript.json
  PASS  the analysis on JavaScript gives Python's answers, byte for byte
        (525 solver calls replayed, 6181024 characters of answers)
```

`check/record.py` runs `Grid.Scenarios.answers` under purepy with a recording
solver: every network and metric at load factors 0.5, 0.7, 0.9, 1.0 and
1.2, N-1 at those and at 0.1, 1.5, 2.0 and 3.0 (the API's range), and a
protection run with each of the 41 branches out at 0.7, 0.9 and 1.0, plus
seven runs with other settings and layouts. Two of those set every relay at
the bounds a request may give (an hour's delays, ten attempts): before the
bounds, a delay near 2^31 ms wrapped on JavaScript and not on Python
(`upstream/pythia-int32-wrap-case.md`). It writes down
every call to pandapower with its answer, and the analysis's own answers. The
JavaScript side reads the same device artifacts from `devices/machines/`. `columns/node` runs the same scenarios, compiled by `purs`, with a
solver that answers from the record, and requires the same answers as text.
A request the record does not hold fails the test: the two runs asked
different questions.

This is the differential method the backends use one level down, applied to
this program's logic. It says the PureScript means the same thing on both
backends. It does not say the model is right.

## The Julia column

`columns/julia/` is the Python column again on another runtime: the same
`core/`, `api/` and `devices/`, compiled to Julia by Jurist (`purejl`), with
PowerModels.jl 0.21.7 solving the power flows, behind the same routes and
codecs. Its network is pandapower's case30 itself, exported once to a
MATPOWER file and checked against pandapower in `make check`. Its README
has the detail; in short, where Julia runs `make check` adds:

- the analysis on Julia, replayed against Python's recorded pandapower
  answers: Python's answers as text, **byte for byte**;
- the relays' conformance vectors generated on Julia, **byte for byte**,
  and the device scenarios Julia against Node, line for line;
- the Julia API against the Python API, 313 requests: statuses, verdicts,
  orders, timelines, refusals and every number that is not a solver's
  **exactly**, a solver's numbers **within 1e-5** of each other (or 1e-6
  apart). Measured worst: 5.1e-7 relative, 1.2e-5 percentage points. The
  two solve the same network to about 1e-11; the rest is pandapower
  stopping at its default tolerance.

It starts in about 2.5 s (the generated program is precompiled as a package
at `make julia`), then answers N-1 in about 0.12 s where Python takes 0.40 s.
Against a plain-Julia version of the same N-1 its architecture tax is 3.8x
and of metrics 17x (`columns/julia/README.md`, "What it costs"): PowerModels
is so much quicker than pandapower that the PureScript becomes most of the
time.

## The Stepper

`/py/stepper/` and `/jl/stepper/`, a replay of each demo, static: they run
with no `/api` from any file server (`python3 -m http.server` in
`columns/web/public` is enough). What follows describes the Python demo's;
"Two replays, one app", below, says what differs. `/stepper/`, where the
Python demo's replay was until each demo had its own, sends its visitors on
(`_redirects` on Cloudflare Pages and a 302 from `serve.mjs`, both of which
keep the run an old link names; a meta refresh on a plain host). Its visible name is
**The Relays**. Its job, in order: let a curious programmer play with the
replay at once, then answer the question that raises. It is a teaching
page, so it leads through one thing at a time, pictures first, with the
steps as the thing to press. A cold visit opens a panel over the page
while the replay loads (a native `<dialog>`, modal): the page's name, three
sentences for someone who has not met a relay (a small grid of 30 buses,
the points where lines meet, and 41 lines; take one line out and the others
carry its power; a relay on each line trips it if the overload lasts too
long, may reclose, and locks out), and one sentence on what can be varied,
which is the 2,624 runs that were recorded. At its foot "Loading the
replay…" pulses (not under reduced motion) until the replay is in, then
becomes Start. Its ×, Escape and a click outside close it at any time. It
does not open when the address names a run or `#how`, nor again in a
browser that has dismissed it (`localStorage`, read and written in `try`;
without storage it simply shows each time); the masthead's "About" opens
it again. Measured on the Mini, cold cache, from `serve.mjs` (which does
not gzip), 3 December 2026: Start appears 0.13 s after the request (0.49 s
with the CPU slowed 4x); at 9 Mbit/s and 60 ms about 1.4 s, at 1.6 Mbit/s
and 150 ms about 5.0 s, where the panel itself is up at 0.7 s and 3.3 s (it
is drawn by the bundle, so it cannot come before the bundle). It was 0.93 s
(3.7 s at 4x): 80 % of that was the machine drawing placing its edge
labels, which ranked 600 candidate places by a sort that costed each one
at every comparison (`Glassbox.Draw.Machine`, now costed once each), and
laying out two layouts that could not fit the column before the one that
does. With the wait that short the panel keeps a pulsing line rather than a
progress bar, which would only flash.

Under the masthead, the transport bar and nothing else: the time, "event n
of N", first, back, Play, forward, last and the scrubber. It sticks to the
top of the window. The run being shown is one quiet line at its right-hand
end ("Line 9 out · load factor 0.70 · shedding off · default settings") with
"Change run", which opens the four choices under the bar; choosing one
closes them. At the last event it reads "Try another run", in bold. Below
the bar two columns at laptop width. On the left, the network at this
event, captioned by what just happened (the current event's headline),
filling its column and whole in a 1440 x 900 first screen, with the served,
shed and lost totals under it and its key folded; then every event: the timeline
lanes and the list, the current event's row opened out with what the event
did and why (and, at the last event, how the run ends). On the right,
sticky beside both, the machine of the current event's device, in a quieter
style, with its key and how it is drawn folded under it. On a phone, one
column: the network, the machine, every event, the bar still sticky. The badge in the masthead says "A replay: no Python is
running here." and links to `#how`, the section below the replay that
opens on "Where is the Python?" and answers it: nothing is installed; the
relays you are stepping through are running in your browser, from the same
machine files and the same PureScript simulation that run in Python beside
pandapower; only pandapower's power-flow answers were recorded, from the
demo. The rest of `#how` is why a replay, one source and two compilers (with
the architecture drawing), what was recorded, what holds it to the demo,
asking for something not recorded and what the replay cannot do. `/how/`,
where that used to be a page of its own, now sends its visitors to
`/py/stepper/#how` (a meta refresh on a static host, a 302 from `serve.mjs`).

**How.** `Grid.Stepper.runFrom` is `Grid.Protection.protect`, the function
behind `POST /api/protection`, compiled by `purs` into the page and handed
a solver that answers from a recording (`Grid.Transcript.replaying`). The
recording is a build product of `make stepper-data`
(`check/record_stepper.py`): `Grid.Stepper.recordAt`, under purepy, runs
every scenario of the recorded space against pandapower with a solver that
writes each call down, and keeps each question once. A question that is not
in the recording is a typed `NotRecorded`, not a crash: the page says the
state was not recorded, which power flow it needed, and points at the Lab.
Rebuilding the recording needs pandapower; the page itself needs nothing.

**The recorded space** (`Grid.Stepper`): each of the 41 branches out alone;
at load factors 0.70 (the default), 0.80, 0.90, 0.95, 1.00, 1.05, 1.10 and
1.20, closer together where the relays act; with under-voltage shedding off
and on; under four settings presets: defaults, no reclose, three recloses, a
4 s trip delay. 2,624 runs, 3,064 distinct power flows. One file per load
factor, loaded when that load factor is first shown. Measured on 30
November 2026:

| | raw | gzipped |
|---|---:|---:|
| all eight recordings | 9,175,341 B | 1,587,581 B |
| `lf-070.json` (the opening) | 153,405 B | 29,781 B |
| `lf-120.json` (the largest) | 2,549,194 B | 434,029 B |
| the page's bundle (minified) | 393,334 B | 96,113 B |
| first load: page, stylesheet, bundle, both artifacts, `lf-070.json` | 578,755 B | 133,973 B |

The recordings hold the solver's requests whole (every load and generator
set-point), which repeat from call to call and cost almost nothing
gzipped; the answers were not trimmed, so the byte-for-byte check holds
exactly. Recording takes about 80 s on the Mini, one process per load
factor.

**What it shows.** The network is the large picture; the timeline lanes
are one lane per device that moves, its states over the run (a thin rule
while resting, light while a deadline runs, dark when final: tones derived
from the artifact), the moves ticked, the move on the cursor ringed, the
future pale. Step forward and back, play, scrub, or click a move. The
current event's row in the list says which device, which transition, the
event or deadline that set it off, the guard that held and those that did
not, with their values (evaluated by Glassbox's own `evalGuard` on the
device's world at that moment), what entering the state does, and what
alarm is now pending. The state machine of the current event's device (or
a kept one: click its lane) is drawn from its artifact by
`Glassbox.Draw.Machine`, with the state it is in filled, the move just
taken heavy, a running deadline dark with its due time under its name, and
the disturbance's edges dotted, faint and unnamed; its key names each mark.
The drawing is shown at its own size, never scaled, laid out top to
bottom with 12 px labels and 14 px state names; the column is 432 px, wide
enough for the overcurrent relay (423 px), so its box never scrolls. On a
phone, one column narrower than that, it scrolls sideways inside its box,
keeping the state the machine is in in view. A deadline still running is
said as one to come ("Waiting: the dead time runs out at 7.000 s"):
`GE.Protection.Timeline.toCome`, from the artifact's past-tense label. Choose the first outage from
the list or by clicking a line, the load factor, shedding and preset. The
URL fragment holds the state; following a link down the page (`#how`) puts
the run back in it, so a reload opens on the same run. The keys (arrows,
Home, End, space) step the replay unless focus is in a field or in `#how`,
or `#how`'s top is above the middle of the window: then they are the
browser's.

**It opens on** line 9 out at 0.70, shedding off, defaults: the Lab's
opening run. At the default operating point it is the one single outage
that moves a relay, and in 18 events and nine seconds it walks the
overcurrent relay through all three of its deadlines: line 39 picks up,
trips at 2.0 s, recloses at 7.0 s onto the same overload and locks out at
9.0 s, and bus 7 is lost. Considered: line 27 at 1.00 (108 events, twelve
relays) is the richest run recorded but too busy to learn the machine
from; it is two clicks away.

**Two replays, one app.** Each demo has its replay, and they are the same
bundle over two recordings. `/py/stepper/` answers from pandapower's, as
above. `/jl/stepper/` answers from PowerModels': `make stepper-data-julia`
(`check/record_stepper_julia.sh`, `main.jl record-stepper`) runs the same
`Grid.Stepper.recordAt` under purejl, one process a load factor, about half
a minute in all. The Julia page is `jl/stepper/index.html`, with its own
`#how` ("Where is the Julia?") and its own drawing; it takes
`../../py/stepper/bundle.js`, both take the Lab's copy of `ge.css`, and
only `data/` is each page's own. Which
replay a page is, it says itself (`data-replay` on `#app`, read into
`GE.Shell.Replay`), and the app's words for the language and the solver,
its header's links and the command it gives all follow from that. The two
solvers ask and answer the same 3,064 questions; their numbers differ in
the last digits, so the recordings differ, and neither page can be served
the other's. The Julia recording needs Julia: a build without it has the
page and no recording, and the page says so. `make check-stepper-julia`
runs the two checks below over it: all 2,624 runs in JavaScript against
Julia's answers, byte for byte, and the page in a browser
(`check/stepper.mjs julia`).

**Checks.** `check/stepper-replay.mjs` replays all 2,624 runs with the
page's own compiled JavaScript (`columns/web/output`, what the bundle is
made of) from the very files the page loads, and requires each answer to
be the text Python gave against pandapower, byte for byte (153.9 million
characters); a recording with one loading altered by 0.5 fails it.
`check/stepper.mjs` serves `columns/web/public` with `python3 -m
http.server` (no API) and drives the page in headless Chrome: the opening,
every one of its 18 events (clock, count, list, the machine view's device,
lit state and marked move, against Python's timeline), the trip's and the
pick-up's explanations; the opening panel (modal on a cold visit, its
words, "Loading the replay…" pulsing and no Start while the recording is
held back, Start once it is in, focus (clicked: on the bar, with no ring;
from the keyboard: on the next-event button, ringed), ×, Escape, a click
outside, About, not again once dismissed, not on a link to a run or to
`#how`, no pulse under reduced motion, and the page working where storage
throws); the order of the page (bar, network, every event, `#how`); the
bar holding only the transport and the run's one line, "Change run"
opening the choices and choosing closing them, "Try another run" at the
last event; the bar sticky with the machine stuck beside it; the event's
headline captioning the network and the totals under it; no "How the run
ends" box; only the current row opened out; the headline, the network and
the machine whole in the first 900 px, the network filling its column and
more than twice the machine's area, and the machine's box never scrolling
at any event of three runs; the machine's status never putting a deadline
still running in the past; the badge's one
link to `#how` (followed, keeping the run in the address through a reload,
and `/py/stepper/#how` opened cold); the keys left to the browser while `#how`
is read; a kept lane, play, an outage clicked on the diagram,
load factor 1.00, shedding and a preset (each against Python's run), two
unrecorded states, 390 px with nothing off the side, the directory served
alone, and no browser errors. Both are in `make check`.

## Endpoints

```bash
curl -s 'localhost:3033/api/network?loadFactor=0.7'      # solved state
curl -s 'localhost:3033/api/contingency?loadFactor=0.7'  # N-1 over every branch
curl -s 'localhost:3033/api/metrics?loadFactor=0.7'      # topology + loading
curl -s -X POST localhost:3033/api/protection \
  -H 'Content-Type: application/json' \
  -d '{"forcedOut": [9], "loadFactor": 0.7}'             # protection, over time
curl -s 'localhost:3033/api/backend'                     # which backend answers
```

`/api/backend` (`Grid.Api.backendCodec`) names the backend:
`{"language": "Python", "compiler": "Pythia", "solver": "pandapower"}` here,
`{"language": "Julia", "compiler": "Jurist", "solver": "PowerModels.jl"}`
from the Julia column. The Lab's opening lines say what it says. It is a
route of its own so that no other answer differs between the two backends;
`check/julia_api.py` leaves it out of the 313 compared requests and holds it,
by name, to differ.

The protection request (`Grid.Api.protectionRequestCodec`):

```json
{ "forcedOut": [9],              // branches taken out at time zero; may be empty
  "loadFactor": 0.7,             // optional, 0.1 to 3.0
  "underVoltage": true,          // optional: an under-voltage relay on every bus with load
  "settings": [                  // optional: override a machine's config
    { "machine": "overcurrent-relay", "config": "reclose-attempts", "value": 0 },
    { "device": "oc-39", "config": "trip-delay-ms", "value": 3000 } ] }
```

A setting names a machine (every device running it) or one device, a config
the machine declares, and a value of that config's kind
(`Grid.Protection.settingRules`): a delay from 0 to 3,600,000 ms (an hour),
a count from 0 to 10 and whole, a threshold from 0 to 1000 %, or true or
false. One scope and config may be set once. A device's own setting beats
its machine's. With the settings applied over the defaults, every relay's
pick-up and drop-out must not cross: an overcurrent relay picks up above
the loading it drops out below, an under-voltage relay below the voltage it
drops out at. Anything else is refused with a 400 that says why, naming
both values where two cross. A body over 64 KB is refused with a 413. The
bounds keep every sum the simulation computes in `Int` under 2^31, where
JavaScript wraps and Python does not; the arithmetic is in
`Grid.Protection`, and the API will not start if it stops holding. The answer (`Grid.Api.protectionReportCodec`) carries the two artifacts
verbatim, the devices (an `oc-<branch>` relay on each of the 41 branches, a
`uv-<bus>` relay on each of the 20 buses with load, each with its settings)
and the timeline (`Grid.Devices.Codec.timelineCodec`: entries, one frame per
solve, the final state, and why the run stopped). `devices/INTEGRATION.md`
shows the shapes. Each `device-moved` entry carries the alarm the move set
(`alarm: {due, fires}`), so a reader never computes a deadline.

Every answer, `GET /` included, is `{success, data, error}`; a refusal is a
4xx with `{success: false, error}`, and so is `serve.mjs`'s 502 when the API
is down. No answer contains `null`: an absent value is an absent field.

## Running it under a supervisor

Two processes, each a prebuilt artifact that takes its port from the
environment and exits 0 on SIGTERM:

```bash
GE_API_PORT=3033 .venv/bin/python columns/python/output-py     # binds 127.0.0.1
GE_WEB_PORT=3034 GE_API_PORT=3033 node serve.mjs               # binds 0.0.0.0
```

`GE_API_HOST` and `GE_WEB_HOST` change the interfaces. `GE_STATIC_DIR`
(e.g. `columns/web/public`) has the API serve the pages itself, as a plain
static host would, so one process and no Node; then `/` is the site's
front page (the hub, with both doors at `/py/` and `/jl/`) rather than the
API's index. That is how the bundles run. The API reads the
device artifacts once, at start-up, from `GE_MACHINES_DIR` (default
`devices/machines`, relative to the repository root, where it is started); a
machine that does not decode, or a layout the host cannot run, stops it with
exit code 1. It holds no lock, file or device afterwards, so stopping it is
only letting go of the socket.

## The Lab

`make run`, then `http://localhost:3034/lab/`. Halogen, drawn with Hylograph's
HATS, with no D3 and no foreign drawing code (`columns/web/README.md`). It
reads every answer with the API's own codecs.

- **With nothing answering at `/api`** (the hosted site, a static server,
  or the API not started) it is a page of its own in the doors' type and
  red: the Lab is the demo itself and runs on your own machine because it
  asks a power-flow library for every answer, pandapower or PowerModels.jl;
  the looping recording of the Lab; the Python door's run lines (`git
  clone`, `make`, `make run`) and the repository, the Julia demo's
  (`make web julia`, `make run-julia`), each door's `#run`; and the replay
  and the overview as the ways on. "Nothing
  answering" is `GE.Data.Loader`'s `Unreachable`: no response, a 502/503/504
  from the page's server, or a page rather than JSON under status 500 (a
  static host's 404, or its index page sent for an unknown path). Anything
  else that answered (the API's refusal, an answer that does not decode, a
  500 with no JSON) is shown as an error, never as this page; and once the
  Lab is open, a failure later on is reported in place.
- **It opens on a protection run**: the headline below, line 9 out at 0.70
  with shedding off, at its end, and a sentence on where the busy operating
  points are.
- **N-1**: case30 as a single-line diagram at fixed coordinates, line colour
  for loading (now, or the worst under N-1), line weight for the verdict on
  taking that line out, bus fill for voltage, and the 41 outages listed
  worst first with their reasons. Pointing at either side marks the other.
- **Voltage** is one purple ramp, darker for lower, from 1.05 down to
  0.88 pu, with ticks at N-1's limits (0.90 critical, 0.95 warning) and at
  the shedding relay's pick-up (0.92). A bus under a limit also carries a
  mark of its own, apart from the fill: a heavy outline under 0.95, and a
  ring as well under 0.90. So 0.912 pu (bus 7 with line 9 out) does not look
  like 0.95.
- **A protection run** for any line, at any load factor, with or without
  shedding, and with the relays' settings changed (pick-up, drop-out, trip
  delay, dead time, reclose attempts; the shedding relay's pick-up, drop-out
  and delay). The run comes from `POST /api/protection`; a refused one shows
  the API's reason. A slider steps through its events; the diagram is the
  network at that event; a device at work says so, with the time left on
  the timer the run reports. A line the disturbance removed is "Taken out",
  not "Locked out". How the run ends is said apart from the moment on the
  slider.
- **What the relays model** is said on the page: the settings are
  illustrative; the relays act on overload, not faults; real overload
  protection is thermal and acts over minutes, and auto-reclose is for
  transient faults, so a real scheme would not reclose onto an overload.

`check/page.mjs` drives it in headless Chrome against a real API, at
`/lab/`: the
opening run's figures, every event of three runs drawn as their timelines
say (including one at load factor 1.0 and one with a 4 s trip delay, which
it also asks the API for directly and compares), the N-1 figures below, the
diagram unclipped at four window widths, and no browser errors. It reads
what is drawn, not only `data-` attributes: no SVG text has a stroke other
than a white halo (computed style); every legend label and every diagram
mark lies inside its drawing's rendered box, and each of those two checks
is first shown able to fail, on a text put outside on purpose; the colours
of line 39 (red at 101.7 %, grey at 18.9 %, the open colour when tripped);
bus 7 at 0.912 pu marked and darker than the lowest bus within the limits;
"Taken out" on line 9; the drop-out field, the refusal of a pick-up under
it with both values, and the run once both are moved; serve.mjs's 502, its
redirect of `/how/` to `/py/stepper/#how`, and the Lab's page with no API: behind
serve.mjs with the API down and behind a static host that sends its index
page for every unknown path, at 1440 and 390 wide, its recording (and the
still under reduced motion), its run lines against the Python door's and the Julia door's, and
its links answering; and that a 500 with no JSON is an error, not that page.

## The front page and the two doors

The site has one hub and two front doors, one per backend, in the same
design:

- `/` (`columns/web/public/index.html`) is the **hub**, one screen: the
  claim neither door makes alone (one PureScript analysis, compiled twice,
  driving pandapower and PowerModels.jl, held to the same answers), the two
  doors, a small comparison (a power flow, N-1 over HTTP, start-up, the
  binding's lines in PureScript and in the foreign file), and The Relays,
  beside the photograph once, on the left.
  Its one script sends the anchors of the old front page (`/#run`,
  `/#seam`, ...) to the same anchor on `/py/`.
- `/py/` is the **Pythia** door, described below. It was the front page
  until December 2026.
- `/jl/` is the **Jurist** door: "A demo of Jurist, a Julia backend for
  PureScript. Write PureScript; use PowerModels.jl." Shorter than the
  Python door and shaped its own way: both directions (PureScript with
  Julia's numerics; Julia with PureScript where it helps, shown by the
  hand-written Julia that calls the compiled program, `main.jl` and
  `bench/compare.jl`, and ending on an invitation to Jurist's issues), two
  calls into PowerModels and the N-1 loop in PureScript, the same answers
  as the Python demo (the three checks of `make check-julia`), what it
  costs in numbers, running it, what is not checked, the replay, credits.
  Its photograph is the Python door's, flipped and on the right, with a
  teal accent where that door has red. Its loop of the Lab is its own,
  `video/lab-loop-julia.mp4`, filmed against the Julia API
  (`node video/capture.mjs --beats video/jurist-beats.json j0-loop` with
  `BASE` at `make run-julia`'s pages, then
  `node video/slideshow.mjs video/jurist.json --loop`).

Both doors' "Run the demo" keep a marked place (an HTML comment) for a
ready-to-run download, unlinked until one is published.

`columns/web/public/py/index.html` is the
**Pythia** door: "A demo of Pythia, a Python backend for PureScript. Write
PureScript; use pandapower." It says what the program does (N-1 on case30,
with a looping recording of the Lab running against pandapower), then shows the seam in real code (the `Solver`
record, the whole `Grid.Pandapower` binding, the calls into pandapower from
the foreign file), what stays in Python and what does not (the foreign
file's header, the NaN-as-`null` rule and the `Maybe` in the type, JSON as
a choice for this boundary, Flask driven the other way), and why not just
write it in Python: four costs (more code, some time, a younger toolchain,
a boundary to design and keep; the counted lines and the timings, from the
table below, "What the architecture costs", folded under each), four
benefits, a worked example in both languages, and a table of the other ways
to reach a Python library. Then how to run the demo, what is simplified
(including that it uses two of pandapower's tools and the rest would be
reached the same way), and, at the end, "Try it in your browser": a short
pointer to the replay, The Relays (`py/stepper/`), and to its section on how
the replay works (`py/stepper/#how`); the nav names The Relays beside the Lab. The
**Glassbox** door (relays as data, the Stepper, the replay) will get a page
of its own.

Plain HTML and CSS (`landing.css`, shared by the hub and both doors), no
build step and no JavaScript; its fonts (IBM Plex, SIL OFL), its photograph
and its loop are self-hosted, so it makes no third-party requests (it links
out, in the credits and the table of other routes). `serve.mjs` serves it at
`/py/`, and so does any plain static host of `columns/web/public`.

`check/landing.mjs` holds the hub and both doors to the repository the
same way: every figure the hub and the Julia door quote is read from this
README, `columns/julia/README.md` or the files; the Julia door's code is
verbatim, its line counts recounted, its timing and start-up tables the
Julia README's row for row. For the Python door: every code block is
verbatim from the file it names (an ellipsis marks lines left out), and so
is every code slide of the Pythia film; the line counts are counted again
from the files, as are the totals the costs quote; the timings are this
README's table, and the range the costs quote is its range; and the loop is
a local, faststart MP4 under 2 MB with a poster, which is also the still
shown with reduced motion. The loop is `columns/web/public/video/lab-loop.mp4`
(1280x630, 12 s, committed with `images/lab-loop.jpg`), made by
`node video/slideshow.mjs video/pythia.json --loop` from the beat `p0-loop`
of `video/pythia-beats.json` (see `video/STORYBOARD.md`). A static host has
to answer byte ranges for Safari to play it; `serve.mjs` does, and
`check/page.mjs` asks it for them. The Pythia film itself is not on the
page; it builds for use elsewhere.

The photograph is Andrew's, "Pylons looking towards Tarrès, above Sant
Bonifaci". It is far taller than its column, so where the browser supports
scroll-driven animation it moves against the page, from the pylons up the
line to the sky; elsewhere, and with reduced motion, it rests on the pylons.
Grain is drawn over it in CSS. No credit is set over the picture; it is in
the page's credits and in `columns/web/public/CREDITS.md`. `check/landing.mjs`
holds that every file the page names is there and that it names nothing off
the site. It holds The Relays' static part (`py/stepper/index.html`) the same
way, with its one script its own bundle: the app mounts before `#how`;
`#how` opens on "Where is the Python?" and answers it; its six parts are in
order, its drawing names the page The Relays, and its figures (8 files,
3,064 recorded answers, 9.2 MB, 2,624 runs) are the recording's as built.
Neither page's prose says "Stepper", "seam" or "column", nor do their meta
descriptions say "seam" or "column"; `how/` only sends its visitors on.

## What it shows, and how to check it

At the default operating point, **case30 at load factor 0.7**, the intact
network has nothing over a limit; its heaviest line is at 76.5 %. N-1 over the
41 branches gives **2 critical, 5 warning, 34 safe**:

- **line 33** out cuts off bus 25 and its 2.45 MW of load: critical;
- **line 9** out puts line 39 at 101.7 % of its rating: critical. It is also
  line 39's worst case under N-1, which is what the page will colour by;
- **line 15** out strands the generator at bus 12 (25.9 MW) and cuts off no
  load: a warning.

**Line 9 out at 0.7, the one outage there that sets a relay going.** N-1
calls it critical because it puts line 39 over its rating. Line 9 is the
only single outage at 0.7 that moves any relay but its own, with shedding
on or off (asserted). With the under-voltage relays on, the API's default,
the protection simulation says what the relays then do:

- at 0 s line 9's relay goes to "taken out" (the disturbance, not the relay,
  opened it); line 39 carries 101.7 % of its rating and its relay picks up; bus 7,
  now fed through line 39 alone, falls to 0.912 pu, under the shedding
  relay's 92 %, and that relay starts its 1 s delay;
- at 1.0 s bus 7's relay sheds its 21.00 MW; line 39 falls back under 95 %
  and its relay drops out, a second before it would have tripped;
- nothing trips. The run settles at 1.0 s with 111.44 MW served, 21.00 MW
  shed and nothing lost.

**The headline, which the page opens on**: the same disturbance without the
shedding relays (`"underVoltage": false`) goes the other way. Line 39 trips
at 2.0 s and bus 7 goes dark (21.00 MW lost), the relay recloses at 7.0 s
onto the same overload, trips again at 9.0 s and locks out; at rest at
9.0 s. `check/api.py` and `check/page.mjs` both assert these figures. The
old threshold rule, which this replaces, gave the end state and no time.

The page opens on this run, at its end, because at 0.7 it is the one place
the relays do something visible; a quieter opening (nothing trips) would
show no protection at all. It does not pretend 0.7 is busy: a sentence
under the title says that line 9 is the only outage there that sets a relay
going, that with shedding on even that trips nothing, and that the relays
get busy from 0.9 (19 of 41 single outages set them going, asserted) and at
1.0 (line 9 trips with nothing out, asserted).

Other operating points, with the default settings (`compare.py --sweep` lists
them; `check/api.py` asserts the ones marked):

| load factor | what the relays do with one branch out |
|---|---|
| 0.6 | nothing, for any branch |
| 0.7 | only line 9 moves anything (asserted). Line 33 out cuts off bus 25 (2.45 MW lost) with no relay involved (asserted) |
| 0.8 | line 9 as at 0.7 (24.00 MW shed); line 39 out: line 9 trips, recloses onto its overload and locks out, bus 7 lost |
| 0.9 | 19 of 41 branches move something (asserted). Most push line 9 over: it trips at 2.0 s, bus 7 sheds 27.00 MW at 3.0 s, and line 9 recloses at 7.0 s and holds |
| 1.0 | every branch, and the intact network too: line 9 (111.8 %) trips at 2.0 s, bus 7 sheds 30.00 MW at 3.0 s, the reclose at 7.0 s holds, the reclaim ends at 27 s (asserted). Line 27 out is the longest cascade: eight trips over 13 s, six recloses, lines 29 and 31 lock out, 47.50 MW shed at buses 7 and 20, bus 22 lost (3.20 MW), settled at 33 s (asserted) |
| 1.2 | every branch; line 40 out drives the power flow to non-convergence after the first trips, and the run stops with `solver-failed`, keeping its timeline (asserted) |

The cascade this README led with in July, from line 35, does not happen at
all now: it came from the dispatch, not the load (see below).

The load factor is what makes it an experiment. N-1 counts (critical,
warning, safe) as `native/compare.py --sweep` prints them:

| load factor | 0.5 | 0.6 | 0.7 | 0.8 | 0.9 | 1.0 | 1.2 |
|---|---|---|---|---|---|---|---|
| N-1 | 1 / 2 / 38 | 1 / 3 / 37 | 2 / 5 / 34 | 3 / 11 / 27 | 20 / 7 / 14 | 12 / 8 / 21 | 17 / 18 / 6 |

The interesting points:

- **0.7**, the default: two outages matter, for two different reasons.
- **0.8**: line 9 reaches the warning level with nothing out.
- **0.9**: line 9 carries 99.9 % with nothing out. Almost any outage pushes it
  over 100 %, and each is charged with that new violation: 20 critical.
- **1.0**: line 9 is over its rating with nothing out (111.8 %). That
  violation belongs to the intact network and is reported there. An outage is
  charged with it only if it makes it more than 5 points worse, so the count
  falls to 12. The count is not monotonic in the load factor, and that is the
  rule doing what it says. It also means the relays act at 1.0 whichever
  branch is out, and with none: the intact network trips line 9 by itself.

None of that is asserted on trust. `check/api.py` asserts every figure in
this section over HTTP. `native/` holds a **second implementation of the same
analysis with no PureScript in it at all** (straight pandapower, networkx and
numpy, with its own N-1 loop rather than `run_contingency`), and
`native/compare.py` runs both and diffs every field:

```bash
make check-api                                 # correctness, sweep, independence, HTTP
.venv/bin/python native/compare.py --json      # machine-readable
```

All four scenarios agree field for field to 1e-9, including all 41 outage
verdicts and all 41 branch summaries, and every entry and frame of two
protection timelines. `--sweep` covers the range the API serves (load
factor 0.1 to 3.0): it repeats the diff for N-1 at every tenth from 0.1 to
3.0, metrics at seven load factors, the protection simulation with each of
the 41 branches out at eleven (0.1 to 3.0), fifteen runs with other layouts
and settings (no shedding, no reclose, three recloses, per-device delays,
shedding a dead bus, several branches out, the intact network, pick-up and
drop-out moved together, every relay at its bounds), and case57, whose 17
transformers exercise every transformer path (case30 as pandapower loads it
has none; case57's transformers sit at a fraction of a percent, so no relay
on one acts). It also checks that no settled run has a relay resting past
its pick-up, that the requests R1 and R3 found are refused, and pandapower's
own summary against ours (below). It takes about two minutes.

**The protection reference** (`native/protection_native.py`) is the
simulation written again in plain Python against pandapower, from
`devices/README.md`, "Semantics". It drives the same artifacts, through a
small Glassbox interpreter of its own (about 150 lines). That interpreter is
held to Glassbox's conformance vectors first, in every mode of `compare.py`:

```
PASS  the reference's Glassbox interpreter replays 138 conformance vectors and 4 alarms
```

So a disagreement in a timeline is the simulation's, not the interpreter's.
The vectors cover the machines at their default config only (see
`devices/README.md`, gap 5); the settings variations in `--sweep` are what
exercise other configs on both sides.

**What each reference is evidence of.** The two are not the same kind.

- **The N-1 reference is independent.** It is its own loop over pandapower,
  with its own reading of the results; it shares the rules with the
  PureScript but not the code or the library's summary. So agreement checks
  the analysis's arithmetic, and it has found real faults: the NaN that made
  the old cascade trip dead lines, and pandapower's wrong `cause_index`
  (below).
- **The protection reference is a port.** `protection_native.py` is
  `Grid.Devices.Simulation.simulate` written again in Python, step for step,
  by the same hand, down to JavaScript's rounding. It shares the layout
  rule, the energisation search, the wave order and the stale-observation
  semantics. Agreement says purepy compiled the simulation faithfully and
  that the artifacts drive it the same way on both sides. It does not check
  the model: a fault in the semantics would be in both, as the crossing
  pick-up and drop-out of review R1 was.

Neither is evidence that the model is right; see "What the model is, and is
not" below. The checks that look at the model rather than the translation
are properties: no run that says it settled has a relay resting past its
pick-up (`compare.py --sweep`, 466 runs), and the refusals.

- **The power flow balances.** At 0.7: generation 133.59 − load 132.44 =
  1.15 MW, the reported losses.
- **The graph metrics match networkx.** Average degree 2.733, maximum
  degree 7, diameter 6, one component.

## N-1 through `run_contingency`

The N-1 loop used to be PureScript: 42 calls across the seam, each
marshalling about a thousand records from which the verdict read four
numbers. It is now one call, with a description of the sweep.

**What `run_contingency` gives.** In pandapower 3.5.6,
`pandapower.contingency.run_contingency(net, {"line": {"index": [...]}})`
opens each listed element in turn, solves, closes it again, and finally
solves the intact network. It returns a summary **per element over all the
outages**: for each branch, its intact loading, its maximum and minimum
loading under any outage, and the outage that gave the maximum
(`cause_element`, `cause_index`); for each bus, its minimum and maximum
voltage. It also has a verdict of its own: a flag per outage, "causes
overloading", against the case's `max_loading_percent`.

**What it does not give.** A row per outage. And its verdict is the one this
exhibit must not have: at load factor 1.0 the flag is set for all 41 outages,
because it compares against the limit without asking whether the intact
network already broke it. It does not count load or generation cut off.

**Its summary is wrong above load factor 1.3.** At 1.4 and above, on 13 of
the 30 load factors from 0.1 to 3.0, it names line 0's own outage as line
0's worst case: at 2.0, 121.25 % "with line 0 out", where a loop by hand
gives 121.25 % with line 1 out. The stored maximum for the branch taken out
first is NaN until the second outage is folded in, so `val > NaN` never
updates the cause, and the cause stays uninitialised memory
(`upstream/pandapower-run-contingency-cause.md`, with a twenty-line plain
pandapower reproduction; filed as e2nIEE/pandapower#3388). Until 30 November the API served that
cause; the page's slider stops at 1.2, so the page never showed it.

**What was chosen.** `run_contingency` takes a
`contingency_evaluation_function`, the library's hook for replacing `runpp`.
Ours calls `runpp` and copies out the three quantities the verdict reads (bus
voltages, line and transformer loadings) for that outage. So one call to
`run_contingency` yields a row per outage, and crosses the seam once. The
library's summary and its flag are not used. PureScript reads the rows and
decides:

- **Limits** (`Grid.Severity.defaultLimits`, sent with every answer): 100 %
  of rating is critical and 80 % a warning; 0.90 pu is critical and 0.95 pu a
  warning. Over-voltage is not checked.
- **What is charged to an outage.** A violation counts against an outage only
  if the intact network does not already have it at that level, or the
  outage makes it more than 5 percentage points (0.01 pu) worse. The intact
  network's own violations are reported separately (`intact`).
- **What is cut off.** A bus with a voltage intact and none with the branch
  out is islanded. Its load set-point is load lost; its generators'
  set-points are generation lost.
- **The verdict.** No solve, load lost, or a charged critical violation is
  critical. A charged warning, or generation lost, is a warning. Otherwise
  safe.

Each branch gets a summary the page can colour by: intact loading, worst
loading under N-1 and the outage that causes it (a fold over the rows in
`Grid.Contingency`: the highest loading over every outage that solved, the
first in sweep order on a tie, never the branch's own outage), and the
verdict on taking it out. `compare.py --sweep` cross-checks pandapower's
summary against it at every load factor: the maxima agree everywhere, and
the causes agree except where the library names the branch itself, or
breaks a tie (below) by its last digits.

**Ties are ties at a stated resolution.** Every ranking of solver numbers
(the reading order of the outages, each outage's worst branch and bus, each
branch's worst outage) compares loadings at 1e-4 percentage points and
voltages at 1e-6 pu, a millionth of the unit, and breaks a tie by id. Before
3 December 2026 it compared the doubles: outages 10 and 13, which leave
the network loaded the same, differ in pandapower by about 1e-12 %, and
which came first changed from one load factor to the next, and between
pandapower and PowerModels. Making it total moved those two outages' order
at six load factors, and the worst outage named for three branches (one a
line carrying ~1e-15 %); nothing else.

Two properties are checked rather than assumed (`compare.py
--check-independence`): each of the sweep's 41 rows equals a single `runpp`
of that outage, and the sweep gives the same answer under either
independence strategy and from several threads at once.

## What the model is, and is not

Two independent reviews on 29 November 2026 (`reviews/`) found the physics to
be a toy presented as an analysis. Phase 1 of the rework fixed the dispatch
and the N-1 verdict. Phase 2 replaced the threshold cascade with protection
relays that act over time. Phases 3 and 4 redrew the page on HATS and
connected it to the protection endpoint. A third review, on 30 November,
reviewed the rework; `reviews/TRIAGE-2026-11-30.md` says what was done with
each finding.

- **The load factor scales load and generation.** Every load's P and Q is
  multiplied by it. So is every generator's set-point except the slack's,
  clamped to the generator's `min_p_mw` and `max_p_mw`
  (`Grid.Dispatch`). At 1.2 the generator at bus 12 is held at its 40 MW
  limit. The slack (the external grid at bus 0) takes the rest: 17.62 MW at
  0.7, where the five generators are set to 115.97 MW. That is the case's own
  dispatch, scaled. It is pro rata, not economic: case30's cost table is all
  zeros, so there is no merit order to follow. The slack's own limit is not
  enforced; pandapower's power flow does not, and nothing here does.
  Before this phase the load factor scaled load only, the generators held
  their full-load set-points at every factor, and the reviews measured the
  slack absorbing 31.9 MW at 0.7. The line-35 cascade was produced by that.
- **N-1 opens every in-service branch, one at a time.** Generator outages
  are not part of it. Only the lower voltage limit is checked.
- **Lost load is critical, wherever it is.** The model has no notion of a
  radial feeder a planner has accepted: line 33 is the only supply to bus 25.
- **Stranded generation is a warning.** The slack makes it up, without
  limit. Whether that is acceptable depends on reserve, which the model does
  not have.
- **The protection simulation is protection logic around a steady-state
  solver.** It is not a transient (electromagnetic) simulation and not a
  dynamic (stability) one. Between events the network is in steady state: a
  solve gives the flows that would hold if nothing else changed. Time is
  simulated, in integer milliseconds, and jumps from one relay deadline to
  the next.
- **There are no faults.** Nothing computes a fault current. The
  disturbance is a line taken out; the relays respond to overload, which is
  what an overcurrent relay sees after a line is lost and its flow moves onto
  others. Real networks usually leave that job to thermal or distance
  protection.
- **The relays act on overload, not faults, and that is not how a real
  network is protected.** Overcurrent protection is not set at 100 % of the
  thermal rating with a 2 s delay; overload is thermal protection's job,
  over minutes. Auto-reclose is for transient faults, and real practice
  blocks a reclose after an overload trip. The headline, a relay that
  recloses onto the same overload, is what these illustrative settings do,
  not what a utility's would. The page says so.
- **"Loading" is pandapower's current-based percentage** of the line's
  thermal rating, which the page writes as "% of its rating".
- **The relays are definite-time.** A fixed trip delay (2 s), dead time
  (5 s), reclaim time (20 s) and one reclose attempt; pick-up at 100 % of
  rating, drop-out below 95 % (a request may move both, but not across each
  other). A real overcurrent relay is usually
  inverse-time, and integrates as the current changes. Glassbox's format
  cannot say that yet (`devices/README.md`, gaps 1 and 2). The settings are
  illustrative, not any utility's.
- **A pick-up that drops out resets the reclose count**, where a real
  relay's reclaim timer would keep running (`devices/README.md`, gap 3).
- **There is no switch-onto-fault trip.** A relay that recloses onto a line
  still overloaded trips again after its full delay.
- **Breakers operate instantly.** No operating time, no arcing.
- **Under-voltage shedding takes a bus's whole load**, below 92 % for 1 s,
  and never restores it: the seam takes a bus's loads out whole, and
  restoration is an operator's job, which the model does not have.
- **An island with no slack bus is dead,** its load lost, even if it holds
  generators. There is no frequency, no governor response, no island
  balancing and no redispatch after a trip; the slack takes up whatever the
  rest does not balance, without limit.
- **Non-convergence is reported, not interpreted.** A run whose power flow
  stops solving ends with `solver-failed` and keeps its timeline. It is not
  called a collapse.
- **A line the disturbance takes out is "taken out"**, a final state of its
  own in the relay's artifact, not "locked out": the relay did not act.
- **Every run stops.** The API's step budget is 200 (a step is a wave of
  relay events or a solve); a run that would go on longer ends with
  `step-budget-exhausted` and says so. Only `settled` means the protection
  came to rest.

It is fair to call it a steady-state N-1 screen and a protection-logic
simulation over AC power flows, built to show analysis written in PureScript
around a solver in Python, with device behaviour as data.

## What the seam carries

The foreign files hold calls into libraries (`ffi-py/`). Everything that is a
decision of ours is PureScript, and most of it moved there in this phase:
what a load factor means, which bus is the slack, a line's rating in MVA, the
transformer id offset (a transformer is branch `1000 + index`), which
elements count as energised and what stands in for a missing result, and the
totals. Bus positions are no longer computed in the solver: the page draws
a single-line diagram at fixed coordinates of its own (`GE.Diagram.Layout`).

The protection relays' behaviour is not PureScript either: it is the two
artifacts in `devices/machines/`, read at start-up and run by Glassbox's
runtime. What the host decides (which devices sit where, what a relay is
told, when the network is re-solved) is PureScript in `devices/src/` and
`Grid.Protection`.

Two things remain in `Grid_Pandapower_foreign.py` and are said in its header:
a result pandapower reports as NaN crosses as `null` (the seam's contract,
decoded as `Nothing`), and the working network is kept independent between
solves (below).

### The NaN bug, which the reference caught

The old threshold cascade (retired in phase 2) used to report **seven** lines
lost over two rounds from line 35, and this README said so. It was wrong, and no smoke test could have caught it
because the exhibit produced a plausible cascading picture either way.

Once a round islands part of the network, the closed branches inside that
island have no defined flow, and pandapower says so by reporting NaN. That
NaN crossed the seam into PureScript, where under purepy **`nan > 100.0`
evaluated to `true`**: `Ord Number` is `unsafeCompare`, which tries `<`,
then `==`, and answers `GT` for anything it cannot order.

The JavaScript backend inlines `>` at a concrete `Number` to the native
operator and answers `false`; only a comparison through the `Ord` dictionary
reaches `unsafeCompare`. purepy did not inline then, so it answered `true`.
Pythia#9 gave purepy the same inlining. A comparison through a dictionary
still answers `true` on every backend, so no NaN crosses the seam: a missing
result is `null` on the wire and `Nothing` in PureScript, and the network's
`energised` flags are derived from that, not from a comparison. The
protection simulation goes further: it decides energisation from the
topology itself, asks the solver only about energised elements, and tells a
relay 0 % or 0 V for anything dead, so no NaN reaches a machine.

### Independence and the lock

`Grid.Solver`'s guarantee is that no mutable handle crosses the boundary, so
solves cannot depend on their order. The seam keeps one working network and
resets only the columns a description can touch, rather than deep-copying the
network per solve. `INDEPENDENCE = "restore" | "copy"` selects either, and the
claim is proven rather than asserted:

```bash
.venv/bin/python native/compare.py --check-independence
  PASS  restore == copy, spec by spec (45 specs, solved and as flows, and the N-1 sweep)
  PASS  N-1 solves forward == reversed
  PASS  N-1 solves forward == shuffled
  PASS  survives interleaving with other cases, specs and sweeps
  PASS  each of the sweep's 41 rows equals a single solve of that outage
  PASS  flows equals solve, narrowed, for each of 45 specs
  PASS  ten threads, two load factors, sweeps and protection runs: every answer equals the serial one (0 wrong of 261)
```

The working network is shared, and the server answers on several threads,
so each solve and each sweep holds a lock. Without it, both reviewers measured
wrong answers marked `success: true`. A protection run takes the lock once
per solve, not for the whole run, so other requests interleave between its
waves; the threaded case and `check/api.py` both check that a run's answer
does not change when they do.

## What the architecture costs

Four ratios rather than one number, because they call for different fixes.
`.venv/bin/python native/compare.py`, median of three runs, on the Mac Mini
(M4), 30 November 2026, case30 at load factor 0.7:

| scenario | architecture tax | structural distortion | displaced compute | seam cost |
|---|---:|---:|---:|---:|
| contingency (42 solves, 1 crossing) | 1.07x | **1.01x** | 8.9 % | 0.6 % |
| metrics (1 solve) | 3.12x | **0.99x** | 74.9 % | 1.5 % |
| protection, line 9 out at 0.7 (3 solves) | 1.89x | **1.02x** | 51.8 % | 2.1 % |
| protection, line 27 out at 1.0 (11 solves) | 1.72x | **1.01x** | 42.8 % | 2.5 % |

From the run of 30 November 2026, after the review's fixes.

The numbers move a few percent between runs; read the shape rather than the
third digit.

- **Architecture tax** is polyglot wall clock over native wall clock.
- **Structural distortion** is time inside pandapower here over time inside
  pandapower there, for the same answer. At 1.0 the seam did not deform the
  computation. That is the failure no in-process profiler can see.
- **Displaced compute** is the PureScript share of the polyglot wall clock.
  For contingency it now includes decoding the sweep's ~3,000 numbers and
  judging 41 outages; for metrics it is mostly PureScript walking a 30-node
  graph where the reference calls networkx.
- **Seam cost** is the Python side of crossing: resetting the working
  network, writing the description, copying results out.

With 42 crossings, contingency measured 1.15x on the Mini earlier the same
day (`REPORT.md`; the code it measured is in git history, not here); one
crossing brings it to about 1.05x. The
reference's N-1 is a hand loop, written with numpy columns rather than
pandas cell lookups: an earlier draft of it used `.at` per cell and made the
polyglot side look faster than native, which is a reason to look at the
reference, not a result.

Metrics' 3x is the cost of doing graph arithmetic in PureScript that networkx
does well. Whether that belongs in PureScript at all is open: the review of
November 2026 argues it does not. It used to be kept because the cascade used
the same search to find islands; the protection simulation finds them with
its own (`Grid.Devices.Simulation.energisedFrom`), so `Grid.Graph` now serves
the metrics alone.

### The protection simulation's seam

Every figure in this section is printed by `.venv/bin/python
native/seam.py`. They are one machine's (the Mini, 30 November 2026) and
move a few percent between runs.

The simulation solves once per wave of breaker or load actions. Over the 41
single-branch disturbances at 0.7, 0.8, 0.9, 1.0 and 1.2 (205 runs) a run
makes 2 to 13 solves: median 3, mean 4.29. At 0.7 nearly every run makes 2
(the intact network, then the disturbance), and at 1.2 the median is 10.
Only 10 of those 880 solves repeat a topology the same run had already
solved, so caching solves within a run is not worth having. (A solve that
does not converge records no frame and is not counted; the review counted
one such, making 881.)

Each solve crosses the seam twice: the operating point described in full
(every load and generator set-point, the branches out, the buses shed), and
the answer. The simulation reads only bus voltages and branch loadings, so it
asks for `flows`, not `solve`. Measured on case30 with line 9 out, median of
40, on the Mini:

| per solve | `solve` (full answer) | `flows` (narrow) |
|---|---:|---:|
| answer, as JSON | 8,067 characters | 1,406 characters |
| copying results out of pandapower (Python) | 0.18 ms | 0.04 ms |
| decoding them (PureScript, under purepy) | 0.95 ms | 0.24 ms |
| `runpp` itself | 9.05 ms | 9.00 ms |

The request side (building and encoding the description, 0.37 ms, and
writing it into the working network, 0.33 ms) is the same for both. So narrowing saves about
0.9 ms of a ~10 ms solve; the time is pandapower's.

The rest of a request's PureScript share is the simulation itself (a
Glassbox step for each of 61 devices per wave, and the island search), and
`prepare`, which checks the layout before every run. That check used to lint
the same two machines 61 times, once per device: 37 ms of a 79 ms request.
It now lints each machine once per kind of attachment (`devices/`,
`Grid.Devices.Simulation.machineProblems`): 10 ms, and the headline request
went from 79.5 ms to 56.4 ms in `compare.py`. One run each, on one machine;
read the direction.

## Why case30

**case14's thermal ratings are placeholders.** Every line reports the same
9900 MVA, reverse-engineered from a `max_i_ka` of 42 kA at 135 kV. Against
flows of ~100 MW that is roughly 1 % loading, so no contingency could ever
cross a threshold. case30 ships six distinct, real ratings, which is the
whole difference between an analysis and a green light.
