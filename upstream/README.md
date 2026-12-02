# Gaps found here, for upstream

One file per gap in a library or tool this exhibit depends on: what was
needed, a minimal reproduction, and what was done here instead. One has been
filed: the pandapower bug, as e2nIEE/pandapower#3388. The rest are for Andrew
to act on.

| File | Upstream | Kind |
|---|---|---|
| `pandapower-run-contingency-cause.md` (+ `.py`, the reproduction) | pandapower 3.5.6 | bug: wrong `cause_index` in `run_contingency`'s summary |
| `pythia-int32-wrap-case.md` | Pythia (purepy) | evidence for the open `INT32-WRAP` decision |
| `glassbox-format-gaps.md` | Glassbox, format version 3 | five things the format cannot say, and one the generator does not cover |
| `HYLOGRAPH-GAPS.md` | hylograph-selection 0.7.0, hylograph-components 0.1.2 | gap A is a correctness bug in HATS `rerender`; B to D are missing pieces. All four fixed on unreleased branches, used here by path |
| `glassbox-machine-drawing.md` | Glassbox `31150a4`, glassbox-draw | bug: `Edges.edgesOf` loses every edge guarded on a number; missing piece: no library draws a machine (one is built here, to move upstream) |
