# Triage of the two reviews of 29 November 2026

Every finding in `2026-11-29-opus.md` (O1 to O21) and `2026-11-29-fable.md`
(F1 to F22) is here once, with what was done about it. Three outcomes:

- **Fixed**: changed in this repository, and held by a check where one
  applies.
- **Ledger**: accepted as true and not changed now, with the reason and
  where it goes.
- **Rejected**: not accepted, with the reason.

Triage by Claude (Fable 5.2), the builder, on the Mini. The reviewers did not
see `REPORT.md`; where a finding repeats something that report already said,
that is noted, because agreement between readers who did not confer is worth
knowing.

## Why the model was not changed

Both reviewers found the physics to be a toy (O2, O3, O4, O11; F12 to F15).
They are right, and I had not seen the worst of it: that the load factor
leaves generation alone, so the headline cascade is produced by the dispatch
and not by the load.

Changing the model is not a repair. Scaling generation makes the line-35
cascade disappear at the default operating point; counting islanded load
changes every N-1 figure this README quotes. That is a redesign of what the
exhibit shows, and the direction for one is already agreed with Andrew
(`docs/kb/research/pythia-demos-review-2026-11.md`): protection devices as
Glassbox machines, N-1 through pandapower's own `run_contingency`, a redrawn
page. It waits on Glassbox running under Pythia.

So for now the model is **described as what it is**, in the README ("What
the model is, and is not") and in one sentence on the page. Nothing here
should be hung in public before the rework.

**Phase 1 of the rework, later on 29 November 2026,** changed two parts of
the model: the dispatch (generation scales with load) and the N-1 verdict
(through `run_contingency`, with the intact case subtracted and islanded
load and generation counted). Their rows are now under Fixed, marked
"Phase 1". The cascade (O11, F15) is unchanged and waits for phase 2; the
page (O13, F18, O20) for phase 3. By Claude (Opus 5.5).

**Phase 2, the same night,** replaced the threshold cascade with protection
relays as Glassbox machines, simulated over time against pandapower
(`POST /api/protection`), and deleted the cascade. Its rows are under Fixed,
marked "Phase 2". By Claude (Opus 5.5).

**Phases 3 and 4, 30 November 2026,** redrew the page on HATS with no D3
(phase 3, branch `rework-page`), then merged it and connected it to the
protection endpoint, with the relays' settings on the page (phase 4). Their
rows are under Fixed, marked "Phase 3/4". What is left is under "What
remains after the rework". By Claude (Opus 5.5).

## Fixed

| Finding | What | Held by |
|---|---|---|
| O1, F1 | Concurrent requests corrupted each other: one shared pandapower network, four server threads, wrong answers marked `success: true`. A lock now makes each solve atomic. | `compare.py --check-independence` has a concurrent case (since phase 1, seven threads with sweeps among them: 0 wrong of 249); with the lock removed, 29 of 246 were wrong. `check/api.py` repeats it over HTTP. Re-run against the live service: 0 wrong of 79. |
| F7 | `compare.py` dropped the 41 contingency cases before diffing while the README said they were compared. | The drop is gone; `--sweep` diffs every field of every case at seven load factors, and (since phase 2) every field of a protection timeline with each of the 41 branches out at six. |
| O6, F2 | `loadFactor=nan` (and `inf`, `-1`) reached the solver; NaN reached the JSON. | `Grid.Request.loadFactorIn` (PureScript) refuses anything not finite or outside 0.1 to 3.0. The JSON encoder refuses a non-finite number. `check/api.py` parses every answer strictly. |
| O7, O8, F3 | Bad requests were answered as good ones at defaults; errors were Flask's HTML pages; unknown branch ids were ignored. | The binding now reports a parameter as absent, malformed or present, and PureScript decides. Refusals are 400 with `{success: false, error}`; 404 and 500 use the same shape. Eleven cases in `check/api.py`. The page reads `success` before `data`. |
| O8, F16 | `totalLinesLost` miscounted a branch named twice, identically in the reference. | Fixed on both sides. The cascade has gone (phase 2); the protection request names each branch once (`Grid.Request.protectionRequestIn`), and `check/api.py` asserts `[9, 9]` gives the same answer as `[9]`, with one branch opened. |
| O15, F4 | One request (`GET /%E0%A4%A`) killed `serve.mjs`. | The handler catches; a malformed URL is a 400. Tested by hand; the same fix is in the Embedding Explorer. Not yet in a committed check. |
| F5 | Any exception in `runpp` was reported as "did not converge". | Only `LoadflowNotConverged` is. Anything else is a 500. |
| F6 | pandapower's numba warning, four lines a solve. | That logger is quietened. Not `numba=False`: it changes the solver's options, and so what both arms of the comparison measure. |
| O5 | The README said `nan > 100.0` being `true` was "identical on the JavaScript backend … verified as such". It is `false` there (purs inlines the comparison); `true` under purepy on `main`. | README and the three comments corrected. The divergence itself is Pythia's and is passed to that triage. |
| F8 | Two statements described code that did not exist (`parse_constant` in `compare.py`; a byte-equality assertion). | The first is now true of `check/api.py` and the README says which file; the second is reworded as history. |
| O9, F17 | The README presented agreement with the reference as evidence the analysis is right. | It now says what the agreement is evidence of (the translation) and what it is not (the model). |
| O10 | The voltage limit was described as a band; only the lower edge is checked. | Comments corrected in both arms. |
| O12, F10 | "IEEE 30-bus reference case": it is pandapower's `case30`, the MATPOWER case. "Comfortable at 0.6": N-1 finds three critical outages there. `Grid.Solver` "the only module with a foreign import". The seam header's "nothing else … contains no analysis". The "deepcopy" label on a cost that is no longer a deepcopy. The "node column" that does not exist. | All corrected. The seam header now lists the decisions of ours that are still in it. |
| O14 | An N-1 answer could arrive after the slider had moved and be shown for the wrong load factor. | An answer is dropped unless the page is still at the load factor it was asked for. (The page's cascade went in phase 2.) |
| F15 (part), F18 (part) | A cascade that stopped solving read as "0.00 MW shed"; after a cascade the statistics still showed the intact network. | Fixed then on the page; both went with the cascade in phase 2. A protection run whose power flow stops solving ends with `solver-failed` and keeps its timeline; `check/api.py` asserts it (line 40 out at 1.2). |
| F C | `_to_json_safe` encoded the backend's ADT representation, which a foreign file may not know. | The encoder now refuses anything that is not a record, array or scalar. |
| O18, F22 (part) | Unused binding functions (`route`, `getRequestJson`, the old request readers); an unused import; networkx as a runtime dependency. | Removed; networkx is in a development group. |
| O21 | "7 fields each": there are 8. | The sentence is rewritten. |
| O2, F12 | The load factor scaled load and not generation; the slack absorbed 31.9 MW at 0.7. | Phase 1. Generator set-points scale with load, clamped to their limits, in PureScript (`Grid.Dispatch`). `check/api.py`: the slack gives 17.62 MW at 0.7 with the five generators at 115.97 MW, and at 1.2 only the bus-12 generator is held at its 40 MW limit. The reference applies the same dispatch and `compare.py` diffs every field. |
| O3, F13 | N-1 did not count islanded load or generation. | Phase 1. Each verdict lists the islanded buses with the load and generation lost; lost load is critical, lost generation a warning. `check/api.py`: line 33 (2.45 MW of load, critical) and line 15 (25.9 MW of generation, warning). |
| O4, F14 | N-1 did not subtract the intact case, so it saturated above 0.8. | Phase 1. A violation is charged to an outage only if it is new at that level or worse by more than a margin (5 points, 0.01 pu); the intact network's own violations are reported apart. `check/api.py`: at 1.0 line 9 is over with nothing out and N-1 finds 12 critical, not 41. The count is not monotonic (20 at 0.9); the README says why. |
| F17 (remedy) | Check N-1 against pandapower's own `run_contingency`. | Phase 1 uses it as the implementation: one crossing, with its evaluation hook supplying a row per outage. `compare.py --sweep` diffs its per-branch summary against a hand loop at seven load factors; `--check-independence` checks every row against a single solve. Its own verdict flag is not used, and `--sweep` shows why (41 of 41 at 1.0). |
| O16, F C | About sixty lines of our decisions were in the solver's foreign file. | Phase 1 moved them to PureScript: the load factor (`Grid.Dispatch`), the transformer id offset (`Grid.Solver.branchIdOf`), bus types, ratings, `energised`, the stand-ins for missing results and the totals (`Grid.Network`), and the layout (to the page). Two things stay, named in the file's header: NaN crosses as `null`, and the working network is restored between solves. |
| O17 | `Server.*` lived in `core/`, so the package was not FFI-free and could not compile on JavaScript; nothing tested the analysis there. | Phase 1. `core/` has no foreign import; the solver is a record of functions. `columns/node` compiles the core with purs and replays a transcript of the solver recorded on Python; `make check-js` requires the same answers byte for byte (186 solver calls, every scenario). |
| O11, F15 | The cascade was a threshold rule: every branch over its rating tripped at once, with no time, no balance in islands, no generator limits. | Phase 2. Deleted (`/api/simulate`, `Grid.Cascade`, the native cascade, the page's timeline). In its place, an overcurrent relay with auto-reclose on every branch and an under-voltage shedding relay on every loaded bus, as Glassbox artifacts (`devices/machines/`), stepped by a discrete-event simulation that re-solves pandapower after each wave of breaker operations (`POST /api/protection`). Held by: the machines' conformance vectors on Node and Python and the scenario differential (`make check-devices`); `compare.py`, which diffs every field of the timeline against a plain-Python reference whose own Glassbox interpreter is first held to those vectors, for 41 disturbances at six load factors and eleven variations; the JS replay of the same runs on recorded solver answers, byte for byte; and `check/api.py`, which asserts the headline and five other timelines. Still not modelled, and said in the README: no balance in islands (an island without the slack is lost), no generator limits on the slack, no redispatch, definite-time relays, no faults, steady state between events. |
| F19 (part) | The page check pinned `#bdbdbd`. | Phase 2. The cascade step that pinned it is deleted with the cascade; `check/page.mjs` now checks loading, N-1 and the load factor. Phase 3's page check pins what it draws. |
| O13, F18 (most) | The page showed three counts for 41 cases; the picture was clipped, the legend sat on the network, the voltage colour was constant, labels were 1-based and ids 0-based. | Phase 3/4. The 41 outages are listed worst first with their reasons and linked both ways to a single-line diagram at fixed coordinates; the legend is below the diagram; bus fill is voltage on a diverging scale; every label is the 0-based id the API uses. `check/page.mjs`: 30 buses inside the diagram and the legend below it at 1024, 1280, 1440 and 1920 wide; more than five distinct bus fills; the README's N-1 figures and reasons; pointing from list to diagram and back. `/api/metrics` is still not drawn (below). |
| O20, F C, F22 (part) | 667 lines of D3 drawing logic behind foreign imports, with unused exports; selection state kept twice. | Phase 3/4. The page draws with Hylograph's HATS; there is no D3 dependency and no foreign drawing file (`columns/web/package.json` lists esbuild only). The selection is two fields in the Halogen component and nowhere else; the drawing has no handlers. Held by `check/page.mjs`: linked selection both ways, a click that persists, and a static check that `columns/web/src` has no `.js` file and the page depends on no `d3` package. |
| O12, F10 (page) | The page's header still said "the IEEE 30-bus test network". | Phase 3/4. It says case30, the MATPOWER case as pandapower ships it; `check/page.mjs` asserts the phrase is gone. |
| — (phase 3 screenshots) | A forced-out line drawn as a wide pale band; the run's final status ("Settled") shown while the slider was mid-run; legend text about 10 px at 1280 wide. | Phase 4. An open line is thin and dashed whatever its weight or focus; how a run ends is its own box, phrased as a statement about the end; the legend is drawn at CSS-pixel size. `check/page.mjs` asserts each: an open line's width, dash and halo; the ending box outside the moment, with different times; the legend's smallest text at 1280 (13 px). |
| — (page protection) | The page played committed fixtures (82 files, 2.5 MB) through codecs of its own, at load factor 0.70 only, and assumed the relays' default settings for its timers. | Phase 4. It posts to `/api/protection` with `Grid.Api`'s codecs; the fixtures, their generator and the page's codecs are deleted. Settings are on the page; a timer uses the settings the answer reports for that device. `check/page.mjs`: a run at 1.0, scrubbed event by event; a 4 s trip delay sent, answered as the API answers it directly, and counted down from 4 s. |
| O17, F10 | Comments that cited files deleted long ago, as history. | The modules were rewritten in phase 1; `git grep _foreign.py` finds only the seam's own files. |
| O18, F22 (most) | Unused newtypes; `severity` and `busType` as strings; `inServiceLines` naming; `branchCount` and adjacency over different edge sets. | Phase 1. One codec per wire type in `api/`; `Severity`, `BusType` and `BranchKind` are ADTs with explicit labels; `BusId`, `BranchId`, `GeneratorId`, `CaseName` and `LoadFactor` are used throughout. `carryingFlow` replaces `inServiceLines`; `branchCount` is the closed branches, the same edges the degree is taken over. The Flask binding takes and returns text. `check/api.py` asserts no answer contains `null`. |

## Ledger

| Finding | What | Why not now, and where it goes |
|---|---|---|
| O13, F18 (part) | `/api/metrics` is never shown on the page. | Phases 3 and 4 redrew the page around N-1 and protection; the metrics are still served and checked (`check/api.py`) but not drawn. With the `Grid.Graph` question below: if the metrics move to networkx, decide then what of them the page shows. |
| O19, F20 | purepy is not pinned, and cannot say what it was built from. | Phase 4 made `PUREPY_REVISION` honest about it: the checkout's HEAD, the binary's path and build time, and `stale-binary` when the binary is older than HEAD (`bin/purepy-revision.sh`). Pinning still needs Pythia: a `purepy --version` that names its commit. |
| F C | `Grid.Graph` reimplements what networkx does, at about three times the cost on the metrics scenario; its queue is quadratic. | Phase 2 decided what finds islands: the protection simulation's own search (`Grid.Devices.Simulation.energisedFrom`), so `Grid.Graph` now serves the metrics alone. Whether the metrics move to networkx (a library call, which the seam rule allows) is open; whoever next touches the metrics. |
| F10 | The 1.85x history and "9.15 ms to 1.33 ms" cannot be verified from this repository. | Kept as the README's account of July; the implementation it measured is not here. |
| O19 | The published timings were all taken without numba. | True and now stated in the comment at the solver. Both arms are on the same footing. |
| F21 | No health endpoint that exercises a solve, no request log, no limit on concurrent N-1 runs. | Tailnet-only for now. Before anything is reachable from outside. |
| F C | The Flask binding is byte-identical in the two apps. | One Pythia companion library. `REPORT.md` said the same. |
| O15, F4 (part) | The malformed-URL fix has no committed check. | A page-server check, with F21. |

## What remains after the rework

The ledger above, in short, as of 30 November 2026:

- **`/api/metrics` on the page**, and whether `Grid.Graph` gives way to
  networkx (F C, O13 part).
- **Pinning purepy** (O19, F20): needs a `purepy --version` that names its
  commit; until then `PUREPY_REVISION` says when the binary is stale.
- **Timings without numba** (O19): stated, both arms on the same footing.
- **Before anything faces outside the tailnet** (F21, O15, F4 part): a
  health endpoint that solves, a request log, a limit on concurrent N-1, and
  a committed check of the page server's malformed-URL fix.
- **The duplicated Flask binding** (F C): one Pythia companion library.
- **The July history** (F10): kept as history, not verifiable here.
- **The model's limits**, which the README lists and the page states in a
  sentence: steady state between events, definite-time relays, no faults,
  no balance in islands, shedding takes a bus's whole load.
- **Hylograph's gaps** (`HYLOGRAPH-GAPS.md`): four library changes the page
  works around; for the Hylograph libraries, not this repository.

## Rejected

| Finding | What | Why |
|---|---|---|
| F19 (part) | The page check hard-codes `132.44 MW` and `189.20 MW`, "pinning presentation". | Those are the answers. A page check that did not pin the numbers the README quotes would pass on a page showing wrong ones. |

## What the reviews confirmed

Verified by a reviewer running it, independently of the builder: the
load-factor bug is fixed (94.60 / 132.44 / 189.20 / 227.04 MW at 0.5 / 0.7 /
1.0 / 1.2); 4 critical, 8 warning, 29 safe at 0.7; the line-35 cascade; the
power balance; the graph metrics; the tax table's shape on the Mini (1.13x,
4.22x, 1.34x and 1.14x, 3.95x, 1.30x from the two); clean exit on SIGTERM;
nothing built committed; a clean clone builds.
