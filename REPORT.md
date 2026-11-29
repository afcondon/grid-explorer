# Report: Grid Explorer split out, rebuilt and served

29 November 2026, on the Mac Mini. Step 1 of
`docs/kb/plans/pythia-examples-on-the-mini-brief.md`. Its twin is
`embedding-explorer/REPORT.md`; what the two share is said once, here.

## What stands now

- This repository holds the whole app: the API, the page, the contract
  between them, the native reference, and the checks. `make` builds all of it
  from source; nothing built is committed.
- Bosun serves it on the Mini: `grid-explorer-api` on `127.0.0.1:3033` and
  `grid-explorer` on `:3034`, in the Mini's root group
  (`bosun/fixtures/macmini-router/compose.yml`). The page is at
  <http://andrews-mac-mini:3034>.
- Verified on 29 November:
  - a clean clone builds with `make` and passes `make check`;
  - `native/compare.py`: contingency, metrics and cascade identical to the
    native reference, field for field; the four independence checks pass;
  - `check/page.mjs` passes against a private copy and against the supervised
    page over the tailnet (`PAGE_URL=http://andrews-mac-mini:3034`): the
    network loads (30 buses, 41 branches, 132.44 MW), N-1 gives 4 critical,
    8 warning, 29 safe, taking out line 35 trips 30, 32 and 34 and sheds
    11.55 MW, and moving the load factor to 1.0 gives 189.20 MW.

Built with purepy from Pythia `main` (`65b4c08`), registry package set 85.2.0,
Python 3.12, pandapower 3.5.6. The answers are the ones the API's README has
given since July.

## What was changed

1. **One contract, compiled into both sides** (`api/`). `Grid.Types` moved
   here from the core and `Grid.Api` is new: the routes, the load-factor
   parameter's name, and the type of each answer. The Python column annotates
   each response with its `Grid.Api` type; the page decodes at the same type.
   The page's own copies of the shapes (`GE.Types`) are deleted.
2. **The page was repaired to the API.** It decoded `data.network.buses`; the
   API answers `data.buses`. It also read `iteration`, `failedLines` and a
   per-step `totalLoadLostMw` where the API has `round`, `trippedLines` and
   `cumulativeLoadLostMw`, and sent `loadingThreshold` and `maxIterations`,
   which the API never read.
3. **A load-factor control.** The API's README calls the load factor "what
   makes the exhibit an experiment". The page had no way to change it. It
   now does, and a new operating point drops the N-1 and cascade results
   that belonged to the old one.
4. **The API as a supervised service.** Port and interface from the
   environment (`GE_API_PORT`, `GE_API_HOST`); loopback by default; waitress
   in place of Flask's development server; exits 0 on SIGTERM.
5. **`serve.mjs`**: the page, with `/api` forwarded to the API. The `/ge`
   prefix the old edge stripped is gone from both ends.
6. **Pinned Python** (`pyproject.toml`, `uv.lock`) in place of
   `requirements.txt` with open ranges.
7. **`check/page.mjs`**, the headless check.

## What was found

In rough order of how much it matters.

### 1. The drawing is 640 lines of D3 in two foreign files, and the contract does not reach it

`GE/Viz/NetworkGraph.js` and `CascadeTimeline.js` take the API's records and
read their fields in JavaScript. So the shared types protect the Halogen half
of the page and none of the half that draws. The step fields in finding 2
above were wrong inside `CascadeTimeline.js`, where no compiler looks; I
found them by reading.

It also breaks two standing rules: no D3 in our own FFI, and the seam rule
(the layout, the colour scales and the selection state are our logic, in a
foreign file). The page's own header used to badge itself "PSD3", and its
`spago.yaml` took `hylograph-simulation`, of which it used one type alias.

I repaired the foreigns rather than rewrite them, so the page is what Andrew
saw, working. **The coherent fix is to draw it in PureScript** on
`hylograph-selection` (HATS), with the layout from `hylograph-simulation`
2.x or `hylograph-layout`, as the Embedding Explorer's two views already are.
That makes every field access typed against `api/`, removes D3, and lets the
page's selection state live in one place: today it is kept twice, in Halogen
and in a module-level variable in the foreign file.

### 2. A real bug in the redraw, masked for as long as the page was broken

`updateImpl` re-bound the API's records onto the drawn lines. That replaced
each link's `source` and `target` objects, and the simulation's tick handler
then threw `Cannot read properties of undefined (reading 'x')` on every
tick. Any cascade would have frozen the layout and filled the console. Fixed:
the drawn elements keep their data and take the new results into it. The page
check has a "no browser errors" line because of this.

### 3. Dead islands were drawn as healthy

The API marks a branch or bus with no source as `energised: false` and
substitutes a defined number for its loading or voltage. The page coloured by
that number, so an islanded line showed in the low-loading blue. They are now
grey. This is the picture-side twin of the NaN bug in the API's README.

### 4. The API was running a debugger on the network

`app.run(host="0.0.0.0", port=port, debug=True)`: Flask's development server
with the Werkzeug debugger enabled, on every interface. The debugger is a
Python console. It was behind Docker's network before; natively it would not
have been.

### 5. Bosun could not see a loopback service on the Mini (fixed in Bosun)

Bosun's probe dialled `macmini` services at `andrews-mac-mini` even when
Bosun itself was running on the Mini, ignoring the targets file that says
otherwise. Every other Mini service binds `0.0.0.0`, so nobody had seen it.
These two APIs bind `127.0.0.1`, were read as never ready, and were
relaunched on a backoff for as long as they ran. The brief's two
instructions ("serve under Bosun", "bind the APIs to loopback") could not
both hold.

Fixed in Bosun rather than worked around: the probe takes its address from
the target map (`afcondon/bosun` `ea46d21`). Tested on a throwaway group
first (a loopback-only service: `starting` forever before, `running` after),
332 tests pass, then the Mini's root supervisor was rebuilt and restarted;
all eleven services came back `running` with no restarts. The MBP's
behaviour is unchanged by construction, and it has not been rebuilt.

### 6. The layout is computed in the solver's foreign file, and then thrown away

`Grid_Solver_foreign.py` has `_layout`, a circular layout "purely for
drawing". The page offsets those coordinates and then runs a force
simulation over them. So bus positions cross the seam, in the solver's
result type, for no effect. They belong to the page. Left as it is, because
removing `x` and `y` from `BusState` changes the native reference too; it is
a small, clean change for step 2.

### 7. The picture has faults a reviewer will see

The graph is clipped at the top and bottom of its box (the force layout is
centred on a 700 x 500 area that the network does not fit), and the legend
sits on top of it. Contingency results are three counts: nothing on the
network shows which lines are the four critical ones, though the API returns
all 41 cases in order. The cascade timeline is one bar for the demo outage.

### 8. Stale documents

- The API's README still said `Grid/Graph.purs` "wants `Data.Map` and cannot
  have it". The module has used `Data.Map` since the recursive-binding fix.
  Removed.
- The README's cost table is from July on the MBP. On the Mini today:
  1.15x, 4.43x, 1.36x (contingency, metrics, cascade). Noted beside the
  table; the table itself is still the July one.
- pandapower warns at every start that numba is missing and it will be slow.
  Not installed: the native reference would need it too, and the comparison
  is between two arms on the same footing.

### 9. A measurement of Pythia#9 on a real program

Building the same source with purepy from the `perf/x1-saturated-calls`
branch (`cdf8e84`) instead of `main`: every field still identical to the
native reference, and the architecture tax went 1.15x to 1.11x
(contingency), 4.43x to 3.01x (metrics), 1.36x to 1.09x (cascade). One run
each, on the Mini, so read the direction and not the digits. Metrics is the
scenario that is mostly PureScript, so it is the one that should move, and
it did.

## What is not done, and why

- **One codec value.** The shape is declared once, but the Python side writes
  JSON by walking the runtime representation (`_to_json_safe`, which knows
  that records are dicts) and the page derives a decoder from the type. A
  single codec used by both needs `Data.Argonaut.Core` on Pythia, which is
  step 3's work. `Grid.Api`'s header says so.
- **The Flask binding exists twice**, here and in the Embedding Explorer.
  It should be one Pythia companion library (`docs/python-shaped-libraries.md`
  in Pythia is the place this is argued).
- **Foreigns are in `columns/python/ffi-py/`**, not beside their `.purs` as
  the family convention has it. Pythia does not support co-location yet; its
  CLAUDE.md lists that as a gap.

## Waiting on Andrew

- **GitHub.** This repository is local only. Proposed: `afcondon/grid-explorer`
  and `afcondon/embedding-explorer`, one repository per app, kept under
  `purescript-hylograph-showcases/`. One per app rather than both inside
  Pythia's `examples/`, because an example of using Pythia should be built
  the way a user builds: against a `purepy` from elsewhere. That is how the
  loopback and environment gaps above were found. Public or private is his
  call; the old showcases repository is private and Pythia is public.
- Until then three commits are local and unpushed: this repository and its
  twin, the retirement of `polyglot-pythia-showcases` (`11ea98a`), and the
  Pythia branch `examples/moved-to-their-own-repos` (`24716ab`) that removes
  the two examples and gives `perf-seam` its own pinned environment.
- No licence file yet. The old `package.json` said MIT.
