# Review of the Grid Explorer rework (branch `rework`), 30 November 2026

Reviewer: Opus, independent. I formed these findings from the code and by
running it. I read `REPORT.md` and `reviews/TRIAGE.md` only afterwards, to
check their claims. I modified nothing in the worktree except adding this
file. My experiments ran on ports 3153/3154 and in the scratchpad, and I
stopped my processes afterwards.

## Verdict

1. **Nearly ready.** The build is clean, `make check` passes in full, and the main claims hold. The devices really are driven by their Glassbox artifacts on all three implementations. `core/` has no FFI and gives byte-identical answers on JS. The README's figures are asserted, and the asserted ones are true.
2. **It is not ready to replace the live exhibit until four things are fixed.** A visitor can reach wrong answers from the page's own settings (R1). The API serves a self-contradictory N-1 cause above load factor 1.2 (R2). The two backends disagree on large time settings (R3). Every legend and zone label on the page is smeared by a CSS class collision (R4).
3. **R1 and R3 have one fix:** check the settings in `Grid.Request` (pick-up versus drop-out, an upper bound on times and counts).
4. **R2's fix:** take the worst-case cause from the per-outage rows the sweep already returns, or limit the API to the range the checks sweep.
5. After those, the next improvements are the voltage scale (R5) and a caveat on the page about what the relays model (R8).

## Findings

### R1. Settings with pick-up below drop-out give runs that "settle" with relays above their pick-up. Severity: wrong answer, reachable from the page.

The overcurrent machine picks up at `loading >= pickup-percent` from `closed` and `reclosing`, and drops out at `loading < dropout-percent` from `picked-up`. `Grid.Request.settingChecked` accepts any non-negative finite number for each setting and never relates the two. The page offers "Picks up at" (min 0) but not drop-out, which stays at 95.

So a visitor who sets pick-up to 90 or 70 gets this sequence:
- the intact solve picks the relay up;
- the post-disturbance solve drops it out, because the loading is below 95;
- nothing re-solves, so it sits in `closed` with its loading above its pick-up.

The run is reported `settled`, and the page says "every device is at rest and nothing more happens".

Evidence, via `POST /api/protection` on my instance:
- `{"forcedOut":[0],"loadFactor":0.7,"settings":[{"machine":"overcurrent-relay","config":"pickup-percent","value":70}]}`: line 9 ends at 76.5 % with `oc-9` in `closed`, `settled` at 0 s. This happened in 136 of the 656 runs I tried (load factors 0.7–1.0 × pick-up 90/85/80/70 × 41 branches).
- Pick-up 0 with line 33 out: all 41 relays pick up on the intact solve and 40 drop out on the next. The run settles at 0 s with nothing tripped.
- Pick-up 0 with line 9 out: every line trips, recloses and locks out.

The outcome depends on whether some unrelated action causes a re-solve, not on the physics.

The native reference reproduces this exactly, step for step, so no check can see it. A drop-out of 200 and two contradictory settings for one config are also accepted, the latter silently, last one winning.

**What I would do:** in `Grid.Request`, refuse `pickup <= dropout` for the overcurrent relay and `pickup >= dropout` for the shedding relay, after merging defaults and settings. On the page, either expose drop-out or move it with pick-up. Add the refusal to `check/api.py`. Report to Glassbox that a machine with hysteresis has an invariant between configs (`dropout < pickup`) that the format cannot state or lint (see R13).

### R2. Above load factor 1.2, N-1 names a branch's own outage as its worst case. Severity: wrong answer (API), latent on the page.

`GET /api/contingency?loadFactor=1.5` and `?loadFactor=2.0` answer branch 0 with `worstOutage: 0`. That says line 0 is worst loaded when line 0 is out, which is impossible.

Plain pandapower 3.5.6 at 2.0 reproduces it:
- pandapower's summary: line 0 max 121.25, cause line 0;
- a hand loop: line 0 max 121.25, with line 1 out.

`native/grid_native.contingency("case30", 1.5 / 2.0)` also gives line 1, so the two sides disagree. The cause is pandapower's `_update_contingency_results`:
- it updates `cause_index` only where `val > stored max`;
- the stored max for the branch opened first is NaN until the second outage has been folded in;
- so if the second outage gives that branch its maximum, the cause stays the first outage, which is the branch itself.

`REPORT.md` describes this exact fault and says it is "not triggered here … if it ever does, that diff fails". That is true only inside the swept range (0.5–1.2). The API accepts 0.1–3.0 (`Grid.Request.loadFactorRange`), and `compare.py --sweep` never goes past 1.2. The page slider stops at 1.2, so the page does not show it today.

**What I would do:**
- Compute each branch's worst loading and cause in `Grid.Contingency` from the 41 per-outage rows the sweep already returns. That is a fold in PureScript, and it is the analysis's to decide. Keep pandapower's summary only as a cross-check.
- Or cap the API at the swept range, and sweep the whole API range in `compare.py`.
- Report the bug to pandapower: it was found, written down and worked around, but not reported.

### R3. Large time settings mean different things on JavaScript and Python. Severity: wrong answer on one backend; breaks the "same meaning on both backends" claim.

`Grid.Devices.Simulation.arm` computes `now + max 0 (round (after * ms))` in `Int`:
- on JS, `Data.Int.round` clamps to 2^31−1 and `+` wraps at 32 bits;
- under purepy, `Int` is unbounded (Pythia's open `INT32-WRAP` decision, in its CLAUDE.md).

The API accepts any non-negative finite delay. With `dead-time-ms: 2147483000` and the overcurrent artifact, I drove `Grid.Devices.Simulation` from `devices/output` (JS, toy solver, two parallel lines, one forced out). The reclose fires at 2.000 s, at the same instant as the trip: the due time wrapped negative.

The Python API, given the same setting on case30 (line 9 out, shedding off), stops at 2.000 s with `horizon-reached`, the line tripped and not reclosed. On JS the reclose would fire at once. The script is `wrap.mjs` in my scratchpad; the API runs are in the session log.

The differential (`columns/node`) replays only `Grid.Scenarios`, so nothing catches this.

**What I would do:** bound times in `Grid.Request` (at most `Limits.horizon`), bound reclose attempts to a small whole number, and refuse fractions where the machine means a count. Add a large-setting scenario to `Grid.Scenarios`. "Pythia: nothing found wrong" (`devices/README.md`, `REPORT.md`) should mention that the exhibit depends on Int staying in 32-bit range.

### R4. All SVG text without a stroke of its own is drawn with a 1.4 px dark stroke. Severity: weakness, visible on every view.

`index.html` defines `.ge-grid` twice:
- as the page's layout grid (`HH.main [ cls "ge-grid" ]`, App.purs:214);
- as the external-grid symbol (`.ge-grid { fill: #fff; stroke: var(--ink); stroke-width: 1.4 }`, line 186).

SVG `stroke` is inherited, so every `<text>` under `<main>` without its own stroke is outlined in ink. Computed styles show `stroke: rgb(29,31,35); stroke-width: 1.4px` on the legend titles and ticks and on `.ge-zone-label`. My 2× capture (`legend-2x.png`) shows the smeared, blobby text, and it shows in every `build/page-screenshots/*.png`.

The legend's left-most tick labels are also clipped: "0" under the loading ramp, and "0.95" reads "95".

`check/page.mjs`'s "legend text ≥ 12 px" passes on this text; it measures size, not legibility or clipping.

**What I would do:** rename the symbol class (for example `.ge-ext-grid`) or scope the symbol rules under `#diagram`. Give the legend an x inset for the end ticks. Add a check that no `#legend text` / `.ge-zone-label` has a computed stroke, and that each tick's bounding box lies inside its SVG.

### R5. The voltage colour scale hides the limits the analysis and the relays use. Severity: misleading.

Bus fill is a diverging ramp from 0.95 to 1.05 pu, centred at 1.00. The limits that matter are below it:
- N-1 critical at 0.90 and warning at 0.95;
- the shedding relay picks up at 0.92.

Bus 7 at 0.912 pu (line 9 out) draws in the same end colour as a bus at 0.95. At the default point nearly every bus is below 1.00, so the diagram is uniformly violet (`analysis-1024.png`). Over-voltage is not checked anywhere, yet half the ramp is spent on it.

**What I would do:** use a domain of about 0.88–1.05, with marks at 0.90, 0.92 and 0.95 on the ramp, and a sequential scale below 1.0 rather than a diverging one.

### R6. The protection reference is presented as a "second implementation", but it is a transliteration. Severity: misleading claim (in the README's emphasis).

The README calls `native/` "a **second implementation of the same analysis with no PureScript in it at all**". For N-1 that is fair: it has its own loop and its own reading of the results, and it is what exposed R2. For protection, `protection_native.py` says itself that it is "`Grid.Devices.Simulation.simulate`, step for step", "written from the specification and the PureScript source, by the same hand". It shares with the PureScript:
- the layout rule;
- the energisation search;
- the wave order;
- the stale-observation semantics;
- the frame arithmetic;
- even JS's `Math.round` (`_js_round`).

So R1 passes on both. The machine JSONs are shared by design; that is the point. Its Glassbox interpreter is held to the 133 vectors and 4 alarms, and fails 8 when the artifact changes (I checked), but only at default config (gap 5).

The README does say "It is not evidence that the model is right". Its bold headline still invites more than the protection agreement shows: purepy compiled the simulation faithfully.

**What I would do:** say in one sentence, at the bold claim, that the protection reference is a port of the same algorithm (evidence about compilation), while the N-1 reference is an independent loop (evidence about the analysis too).

### R7. Some performance figures have no script that produces them. Severity: unverified claim.

- **The per-solve seam table** ("8,067 / 1,406 characters", "0.21 / 0.04 ms", "0.94 / 0.23 ms", "median of 40", the 0.36 and 0.33 ms request side): nothing in `native/`, `check/` or `devices/` produces it (`git log -S"8,067"` finds only the docs commit).
- **"205 runs … 881 solves, median 3, 10 repeats":** also scriptless. I reproduced it over HTTP: 205 runs, 880 frames (plus one failed solve, which has no frame), min 2, max 13, median 3, mean 4.29, 10 repeated topologies. So it is true.
- **The cost table:** `compare.py` gave 1.05 / 3.04 / 1.80 / 1.73 against the README's 1.09 / 3.13 / 1.82 / 1.71. That is consistent.

**What I would do:** add a `compare.py --seam` mode that prints the per-solve table, or drop the table.

### R8. A power engineer would object to how the page describes the relays. Severity: misleading (page), weakness (model).

The README is candid that overload is "usually … thermal or distance protection" and that the settings are illustrative. The page says only: "Every line has an overcurrent relay that trips its breaker on overload and recloses it after a dead time". A power engineer would object to three things:

- **Overcurrent protection is not set at 100 % of the thermal rating with a 2 s delay.** Overload is handled by thermal protection over minutes.
- **Auto-reclose is for transient faults.** "Recloses onto the same overload" is the headline, and real practice blocks reclose on overload trips.
- **"Loading" is pandapower's current-based percentage.** The readout says "% … of its 130 MVA rating".

Two smaller points:
- The line the disturbance removed is tagged "Locked out", the same words as a relay lockout. `oc-9` moved there on `forced-open`, so it looks as if a relay acted.
- An island with generation but no slack is dead. `forcedOut: [0,1]` loses all 132.44 MW although that island holds 116 MW of generation. The README states this; the page does not.

**What I would do:** add one sentence on the page: "illustrative settings: the relays act on overload, not faults; real overload protection is slower and does not reclose onto an overload". Tag a disturbance-opened line "Taken out".

### R9. API edge cases. Severity: weakness / nit.

- **No body-size limit:**
  - `forcedOut` of 1,000,000 zeros took 6.3 s on one of waitress's 4 threads;
  - 100,000 distinct unknown ids give a 400 whose message lists all of them;
  - `reclose-attempts: 1000` gives a 665 KB answer at the step budget.

  Acceptable on the tailnet. The ledger's F21 should include a body limit.
- **`serve.mjs` contradicts "No answer contains null":** its 502 when the API is down is `{success:false, data:null, error}` (serve.mjs:49).
- **`GET /` is not an envelope:** it answers a bare JSON string.
- **`HorizonReached` reads oddly:** it says "It stops at the ten-minute horizon, at 0.000 s" (`trip-delay-ms: 1e300`). `final.time` is the last event's time, not the horizon.
- **Verified good:**
  - every refusal I tried is a 4xx with `{success:false, error}`;
  - a non-UTF-8 body is refused;
  - `GET /api/protection` is a JSON 405;
  - no NaN or Infinity appears at load factors 0.1–3.0;
  - SIGTERM exits 0;
  - a machine that does not decode stops start-up with exit 1.

### R10. The page's timer duplicates the simulation instead of reading it. Severity: weakness (code).

`GE.Protection.Timeline.timerOf` recomputes each device's deadline (`since + max 0 (round (after * perUnit))`), copying `Simulation.arm`. It is a second copy of the semantics that can drift, and it would also differ by backend in R3's range.

The timeline does not carry the pending alarm. Adding `alarm` to `DeviceMoved` (or to the frame) and reading it would leave one owner.

### R11. Documents. Severity: nit / stale.

- **`README.md` contradicts itself:** "Grid/Solver.purs: the solver as an interface: three operations" (layout block) against "a record of four operations" a page later. Four is right.
- **`devices/README.md` "Not done":** it still lists "**The page.** `INTEGRATION.md` says what it needs". The page is done (phases 3–4).
- **`devices/README.md` and `REPORT.md` "Pythia: nothing found wrong":** see R3.
- **`HYLOGRAPH-GAPS.md`** is accurate: gaps A–D are written up plainly and the workarounds are marked.

### R12. Code quality. Severity: nit.

- **Machine ids are bare `String`s in three places:** `"overcurrent-relay"` / `"under-voltage-shedding"` appear in `Grid.Protection`, again in `GE.Component.App` (`overcurrentMachine`, `sheddingMachine`, `machineTitle` by string equality), and in `native/`. A closed set; an ADT or a single exported constant pair would do.
- **Transformer code is dead in this case:** case30 has no transformers. Every transformer path (`1000 + index`, `transformerLoadingPercent`, `trafo` in the sweep) is compiled and never exercised by any check.
- **Two runs can race:** `runProtection` guards only on load factor, so two quick Runs for different lines can arrive out of order. The page then shows the earlier request's run, correctly labelled but not the last one asked.
- **Small leftovers:** `toNumberInt = toNumber` is a pointless alias, and there are two `Data.Int` imports in App.purs.
- **Codecs are right:** one codec per wire type, shared by API and page, and `Severity`, `BusType`, `BranchKind` and `SettingScope` are ADTs.

### R13. Gaps worked around rather than reported upstream. Severity: weakness (process).

- **pandapower:** the `run_contingency` cause bug (R2) was diagnosed in `REPORT.md` and left as "latent". It is not latent at 1.5–2.0, and it is not reported.
- **Glassbox:** gaps 1–5 are written down well. R1 adds one: no way to state or lint an invariant between configs (`dropout < pickup`), which hysteresis machines need.
- **Hylograph:** `HYLOGRAPH-GAPS.md` A–D are documented and marked in code, but per the file they are not filed against the libraries. Gap A (rerender reuses elements regardless of tag, never removes attributes) is a correctness bug in HATS, and every consumer will hit it.
- **Pythia:** `INT32-WRAP` is known there. This exhibit is a concrete case where it changes an answer (R3), and the Pythia ledger should cite it.

### R14. What the checks hold, and where they are weaker than they look. Severity: unverified / weakness.

**Every figure in the README's "What it shows" section has a check that produces it, and I confirmed each:**
- the counts at seven load factors;
- lines 33, 9, 15 and 39;
- the 0.7 / 0.9 / 1.0 / 1.2 protection rows;
- the headline;
- the 19 of 41;
- power balance, metrics, the generator held at its 40 MW limit at 1.2.

`check/api.py` asserts them over HTTP and `compare.py --sweep` diffs them.

The 0.8 row is the one figure not asserted, as the README marks; I checked it by hand and it is true.

**Weaker than they look:**
- **"Every bus inside the diagram's box"** can hardly fail: positions are fixed coordinates inside a viewBox. It does not look at labels, legend ticks (R4) or tags.
- **The page check compares `data-` attributes with the timeline, not the colours drawn.** A wrong colour mapping that kept the attributes right would pass.
- **The sweep covers load factors 0.5–1.2; the API serves 0.1–3.0** (R2).
- **The vectors cover default config only** (documented, gap 5). Nothing covers settings in which drop-out exceeds pick-up (R1), or large values (R3).

A wrong program that passes every check exists: R1's behaviour, and R2 above 1.2.

**Is any assertion vacuous?** I found none that is outright vacuous. The concurrency, duplicate-id and refusal checks have content.

## Answers to the brief, in short

1. **Physics and model:**
   - Dispatch is as stated: pro rata, clamped, slack unlimited. I confirmed 17.62 MW from the slack and 115.97 MW set-points at 0.7, and only bus 12 clamped at 1.2.
   - The N-1 charging rule is implemented as documented. Islanded load is critical and stranded generation a warning, as documented.
   - **Protection semantics:** a wave acts on a stale observation, and a solve is preferred to alarms due at the same instant, so a drop-out beats a trip at the same instant. Termination is guaranteed by the budget. I saw `instant-unstable` with zero delays and 1000 attempts, `step-budget-exhausted` with 1000 attempts, and `horizon-reached` for huge delays.
   - **Model faults:**
     - R1 (pick-up/drop-out);
     - R8 (what the page claims for the relays);
     - an island with no slack is dead even with 116 MW of generation (documented).
2. **Checks:** see R14. The N-1 reference is genuinely independent and caught R2; the protection reference is not (R6). Its Glassbox interpreter is held to the vectors and notices an artifact change.
3. **Devices driven by artifacts:** yes. I changed the overcurrent artifact in a scratch directory: the reclose rule went straight to `tripped`, and the trip delay default became 2500. The Python API (via `GE_MACHINES_DIR`), the native reference (0 differences from the PureScript on two runs) and the JS replay (`node columns/node/run.mjs`, PASS with a transcript recorded on the new artifact) all followed. The native vector check failed 8 vectors against the stale `devices/vectors`, so `make check` would notice. No state name appears in any `case` outside the artifacts.
4. **Seam:**
   - The `ffi-py/` files hold library calls and copying, plus two small decisions: a result row with any NaN becomes `null` whole, and `baseMva or 100.0`.
   - Nothing foreign depends on purepy's ADT or record representation: only `Json` crosses (ADR-0005).
   - `core/`, `api/` and `devices/src` have no foreign import, and give byte-identical answers on JS over 473 replayed calls.
   - Costs: `compare.py` measures four of them, and my run agrees. The per-solve table is scriptless (R7).
5. **API:** see R9. The lock holds (`check/api.py` 0 wrong of 144; `--check-independence` 0 of 261).
6. **Page:**
   - It works and agrees with the API at every scrubbed event in the three checked runs.
   - No D3: none in the bundle, no `.js` in `columns/web/src`, and the only JS dependency is esbuild.
   - State: one selection, one source per field. The duplication is the timer (R10).
   - At 1024 the side panel drops below the diagram, which is fine.
   - Problems: R4 (smeared and clipped legend text), R5 (voltage scale), R8 (wording). The decimal comma in setting fields under a European locale is noted by the builders.
   - **Gallery-ready?** Not quite. **The three changes:** fix R4; redo the voltage scale (R5); validate settings and expose drop-out (R1). Then add the one-sentence caveat (R8).
7. **Code quality:** good overall. See R10–R12.
8. **Upstream gaps:** R13.

## Verified by running it myself

- `make` builds clean (purepy from `wt-pythia-main` fc2b43c, binary built 2026-11-29 21:33 UTC). `make check` passes in full in 1 min 54 s:
  - vectors byte-identical (committed = Node = Python);
  - device differential 318 lines identical;
  - JS replay byte-identical (473 calls);
  - `compare.py`: all scenarios IDENTICAL, sweep PASS, independence PASS;
  - `check/api.py` all pass;
  - `check/page.mjs` all pass.
- README figures at 0.7:
  - 132.44 load, 133.59 generation, 1.15 losses, slack 17.62 MW;
  - N-1 2 / 5 / 34; line 33 → bus 25, 2.45 MW; line 9 → line 39 at 101.72 %; line 15 → 25.90 MW stranded at bus 12;
  - average degree 2.733, maximum 7, diameter 6.
- N-1 counts at 0.5–1.2 as in the README table.
- The headline run: trips at 2.0 and 9.0 s, reclose at 7.0 s, `oc-39` locked out, 21.00 MW lost, settled at 9.0 s. The shedding-on run: 21.00 MW shed at 1.0 s, nothing trips.
- Protection rows at 0.8 (line 9: 24.00 MW shed at 1.0 s; line 39: line 9 trips, recloses, locks out, bus 7 lost), 0.9 (line 1 out: trip 2.0 s, shed 27.00 MW at 3.0 s, reclose 7.0 s holds) and 1.0 / 1.2 (as asserted).
- 205 single-outage runs: 880 frames, median 3, 10 repeated topologies.
- The artifacts drive all three implementations, and a changed artifact is noticed by the vector check.
- Refusals are 4xx with an envelope; no NaN or null in answers from 0.1 to 3.0; SIGTERM exits 0; a bad machine stops start-up.
- No D3 or foreign drawing code in the page.
- Found by running:
  - R1 (136 of 656 runs);
  - R2 (`worstOutage` = self at 1.5 and 2.0, reproduced on plain pandapower);
  - R3 (wrap on JS shown in `devices/output`);
  - R4 (computed stroke 1.4 px on legend and zone text, 2× capture).
