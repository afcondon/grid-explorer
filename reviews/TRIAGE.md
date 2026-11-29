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

## Fixed

| Finding | What | Held by |
|---|---|---|
| O1, F1 | Concurrent requests corrupted each other: one shared pandapower network, four server threads, wrong answers marked `success: true`. A lock now makes each solve atomic. | `compare.py --check-independence` has a six-thread case: 0 wrong of 246 with the lock, 29 wrong with it removed. `check/api.py` repeats it over HTTP. Re-run against the live service: 0 wrong of 79. |
| F7 | `compare.py` dropped the 41 contingency cases before diffing while the README said they were compared. | The drop is gone; `--sweep` diffs every field of every case at five load factors, and a cascade from each of the 41 branches at two. |
| O6, F2 | `loadFactor=nan` (and `inf`, `-1`) reached the solver; NaN reached the JSON. | `Grid.Request.loadFactorIn` (PureScript) refuses anything not finite or outside 0.1 to 3.0. The JSON encoder refuses a non-finite number. `check/api.py` parses every answer strictly. |
| O7, O8, F3 | Bad requests were answered as good ones at defaults; errors were Flask's HTML pages; unknown branch ids were ignored. | The binding now reports a parameter as absent, malformed or present, and PureScript decides. Refusals are 400 with `{success: false, error}`; 404 and 500 use the same shape. Eleven cases in `check/api.py`. The page reads `success` before `data`. |
| O8, F16 | `totalLinesLost` miscounted a branch named twice, identically in the reference. | Fixed on both sides; `failuresIn` also names each branch once. In `check/api.py`. |
| O15, F4 | One request (`GET /%E0%A4%A`) killed `serve.mjs`. | The handler catches; a malformed URL is a 400. Tested by hand; the same fix is in the Embedding Explorer. Not yet in a committed check. |
| F5 | Any exception in `runpp` was reported as "did not converge". | Only `LoadflowNotConverged` is. Anything else is a 500. |
| F6 | pandapower's numba warning, four lines a solve. | That logger is quietened. Not `numba=False`: it changes the solver's options, and so what both arms of the comparison measure. |
| O5 | The README said `nan > 100.0` being `true` was "identical on the JavaScript backend … verified as such". It is `false` there (purs inlines the comparison); `true` under purepy on `main`. | README and the three comments corrected. The divergence itself is Pythia's and is passed to that triage. |
| F8 | Two statements described code that did not exist (`parse_constant` in `compare.py`; a byte-equality assertion). | The first is now true of `check/api.py` and the README says which file; the second is reworded as history. |
| O9, F17 | The README presented agreement with the reference as evidence the analysis is right. | It now says what the agreement is evidence of (the translation) and what it is not (the model). |
| O10 | The voltage limit was described as a band; only the lower edge is checked. | Comments corrected in both arms. |
| O12, F10 | "IEEE 30-bus reference case": it is pandapower's `case30`, the MATPOWER case. "Comfortable at 0.6": N-1 finds three critical outages there. `Grid.Solver` "the only module with a foreign import". The seam header's "nothing else … contains no analysis". The "deepcopy" label on a cost that is no longer a deepcopy. The "node column" that does not exist. | All corrected. The seam header now lists the decisions of ours that are still in it. |
| O14 | An N-1 answer could arrive after the slider had moved and be shown for the wrong load factor. | An answer is dropped unless the page is still at the load factor it was asked for. Same for a cascade. |
| F15 (part), F18 (part) | A cascade that stopped solving read as "0.00 MW shed"; after a cascade the statistics still showed the intact network. | The status says the power flow no longer solves; the statistics are the final network's, and say so. The second is in `check/page.mjs`. |
| F C | `_to_json_safe` encoded the backend's ADT representation, which a foreign file may not know. | The encoder now refuses anything that is not a record, array or scalar. |
| O18, F22 (part) | Unused binding functions (`route`, `getRequestJson`, the old request readers); an unused import; networkx as a runtime dependency. | Removed; networkx is in a development group. |
| O21 | "7 fields each": there are 8. | The sentence is rewritten. |

## Ledger

| Finding | What | Why not now, and where it goes |
|---|---|---|
| O2, F12 | The load factor scales load and not generation; the slack absorbs 31.9 MW at 0.7. | The rework. Disclosed in the README. |
| O3, F13 | N-1 does not count islanded load or generation. | The rework. Disclosed. |
| O4, F14 | N-1 does not subtract the intact case, so it saturates above 0.8. | The rework. Disclosed. |
| O11, F15 | The cascade is a threshold rule with no time, no balance in islands, no generator limits. | The rework: this is what Glassbox devices replace. Disclosed, on the page too. |
| F17 (remedy) | Check N-1 against pandapower's own `run_contingency`. | The rework uses it as the implementation, which settles it. |
| O13, F18 | The page shows three counts for 41 cases; the picture is clipped, the legend is on the network, the voltage colour is constant, labels are 1-based and ids 0-based, `/api/metrics` is never shown. | The rework. `REPORT.md` found the clipping, the legend and the three counts; the constant voltage colour and the label mismatch are new. |
| O20, F C | 667 lines of D3 drawing logic behind foreign imports; selection state kept twice. | The rework redraws on HATS. `REPORT.md` finding 1; both reviewers reached it independently. |
| O16, F C | About sixty lines of our decisions are still in the solver's foreign file: what a load factor means, the transformer id scheme, `energised`, the NaN substitutes, the totals, the layout. | The rework moves scaling into the spec and the layout to the page. Now listed in the file's header. |
| F C | `Grid.Graph` reimplements what networkx does, at about four times the cost on the metrics scenario; its queue is quadratic. | A position to decide in the rework, not a defect at 30 nodes. My own review argues against keeping it. |
| O17 | `Server.*` live in `core/`, so the package is not FFI-free and cannot compile on JavaScript; nothing tests the analysis there. | True, and it is the benefit the seam rule exists for. Needs the analysis split from the solver effect; with the rework. |
| O17, F10 | Comments that cite files deleted long ago, as history. | Cleanup with the rework, when those modules are rewritten. |
| F10 | The 1.85x history and "9.15 ms to 1.33 ms" cannot be verified from this repository. | Kept as the README's account of July; the implementation it measured is not here. |
| O18, F22 | Unused newtypes (`CaseName`, `LineId`, `BusId`, `LoadFactor`); `severity` and `busType` as strings; unused JavaScript exports; `inServiceLines` naming; `branchCount` and adjacency over different edge sets. | The wire types are rewritten when Pythia has Argonaut (step 3 of the brief): one codec, ADTs for the closed sets. |
| O19, F20 | purepy is not pinned; `PUREPY_REVISION` records whatever checkout was used. | Pythia has no releases to pin to. Belongs with Pythia: a `purepy --version` that names its commit. |
| O19 | The published timings were all taken without numba. | True and now stated in the comment at the solver. Both arms are on the same footing. |
| F21 | No health endpoint that exercises a solve, no request log, no limit on concurrent N-1 runs. | Tailnet-only for now. Before anything is reachable from outside. |
| F19 (part) | The page check pins `#bdbdbd`. | Minor. Goes when the page is redrawn. |
| F C | The Flask binding is byte-identical in the two apps. | One Pythia companion library. `REPORT.md` said the same. |
| O15, F4 (part) | The malformed-URL fix has no committed check. | A page-server check, with F21. |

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
