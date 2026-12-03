# Grid Explorer: the video

## Two films, one for each front door (2026-12-02)

The repository has two front doors, and a film for each.

| Film | Door | Story | Built by | Output |
|---|---|---|---|---|
| **The Pythia film** | Pythia (for use off the page; the landing page shows only a loop of the Lab, below) | Write PureScript, use pandapower: the Lab live, the four-call seam in code, why not just Python | `node video/slideshow.mjs video/pythia.json`, then `--web` for a 1280 copy | `build/video/grid-explorer-pythia.mp4`; `build/video/grid-explorer-pythia-1280.mp4` |
| **The Glassbox draft** | Glassbox: relays as data, the Stepper, the replay (its own page is to come) | The relays' story, then the replay, in an appendix | `node video/slideshow.mjs` (`video/slides.json`, unchanged) | `build/video/grid-explorer-slideshow.mp4` |

Both are built by the same machinery: `video/slideshow.mjs` takes a slides
file (default `video/slides.json`), each names its film, its working
directory under `build/video/`, and where its clips come from;
`video/capture.mjs` films the clips from a beats file (default
`video/beats.json`; `--beats video/pythia-beats.json` for the Pythia film's).

### The Pythia film

About 2:15 (135.9 s), silent, 1920x1080. Ten parts, from `video/pythia.json`:

1. **Title and claim**: the photograph; "A demo of Pythia, a Python backend
   for PureScript. Write PureScript; use pandapower."
2. **Why Python**: pandapower, nothing like it in JavaScript; the Lab's N-1
   picture (`images/lab-n1.jpg`, the landing page's).
3. **Clip `p1-lab`**: the Lab against the real API. N-1 analysis, the counts,
   the load factor dragged from 0.70 to 0.90 (every outage solved and judged
   again, 20 critical), the outages worst first.
4. **Where is the Python?** The four operations, `Grid.Solver`, as code.
5. **The binding**: `Grid.Pandapower`'s four foreign imports and the start of
   the solver record, the imports in red.
6. **The Python side**: `_runpp` and the `run_contingency` call from the
   foreign file, the pandapower calls in red.
7. **Everything else is PureScript**: `Grid.Severity.loadingLevel`, the
   PureScript half of the landing page's side-by-side.
8. **Clip `p2-cascade`**: "a larger program on the same four calls": the
   Lab's protection run, line 27 out at load factor 1.00, the scrubber
   dragged to the end, how the run ends.
9. **Why not just write it in Python?**: cost (lines, 1.07x for N-1) and
   what it buys, in three lines.
10. **Run it yourself**: the make lines and the check count.

**Code slides** quote the files verbatim (whole lines left out are an
ellipsis), at 32 to 34 px on the 1920 frame, with the landing page's code
treatment (`.src` in `video/slide.html`, layout `source`).
`check/landing.mjs` holds every quoted line to its file, so the film, like
the page, cannot drift from the code. Holds follow the reading rule below,
with code counted by its words (a token with a letter or digit; `::` and
`->` are seen, not read).

**The clips** need the demo running: start the API and `serve.mjs` on spare
ports and point `BASE` at the pages, for example

    GE_API_PORT=3160 .venv/bin/python columns/python/output-py &
    GE_WEB_PORT=3161 GE_WEB_HOST=127.0.0.1 GE_API_PORT=3160 node serve.mjs &
    BASE=http://127.0.0.1:3161 node video/slideshow.mjs video/pythia.json
    BASE=http://127.0.0.1:3161 node video/slideshow.mjs video/pythia.json --web

and stop both afterwards. A missing clip is filmed first
(`node video/capture.mjs --beats video/pythia-beats.json`). Number inputs
are drawn in the operating system's number format, whatever the browser's
language (on the Mini, region Spain, "2.0" shows as "2,0"; `--lang`, a CDP
locale override and an `AppleLocale` argument all failed to change it), so
`pythia-beats.json` sets `numbersAsText`, which shows them as text inputs in
the film's copy of the page.

**A 1280 copy** (`--web`) is the whole film at 1280x720, CRF 26, faststart,
with a poster (the film's own frame from the title slide), both in
`build/video/`. It was on the landing page for a day (2 December 2026) and
was taken off: the page now opens on a loop of the Lab instead.

### The landing page's loop (2026-12-02)

The owner asked for a GIF of the demo in place of the Lab's still in "What
it does". It is a looping video, which behaves like a GIF and is far smaller
and sharper: `columns/web/public/video/lab-loop.mp4`, 1280x630, 12.0 s,
CRF 23, about 0.4 MB, with its first frame as the poster
(`images/lab-loop.jpg`), shown as an `<img>` in its place with
`prefers-reduced-motion: reduce`, and in print.

It is beat `p0-loop` of `video/pythia-beats.json`: the Lab's N-1 view, the
load factor dragged from 0.70 to 0.90 and back, with rests, so the last
frame is the first. Its first 3 s set the page up and are trimmed off; it is
cropped to the top 944 px of the 1920 frame (the diagram, the operating
point, the counts and the first outages). With the API running and `BASE`
set as above:

    node video/capture.mjs --beats video/pythia-beats.json p0-loop
    node video/slideshow.mjs video/pythia.json --loop

### The Julia door's loop (2026-12-03)

The Julia front page (`/jl/`) has its own loop, not the Python one:
`columns/web/public/video/lab-loop-julia.mp4` and `images/lab-loop-julia.jpg`,
the same beat as `p0-loop` (`j0-loop` in `video/jurist-beats.json`) filmed
against the Lab with the Julia API behind it, cut by `video/jurist.json`,
which has a `loop` and no slides. With `make run-julia` running:

    BASE=http://127.0.0.1:3036 node video/capture.mjs --beats video/jurist-beats.json j0-loop
    BASE=http://127.0.0.1:3036 node video/slideshow.mjs video/jurist.json --loop

The Lab looks the same on both; the counts it shows (2 critical at 0.70, 20
at 0.90) are the same too, as the checks require.

## The Glassbox draft: a slideshow, with two clips (2026-12-01)

This is the Glassbox door's draft. It stays as it was built; its clip of
line 9 (`video/line-9.mp4`) is no longer on the landing page and is kept
for the Glassbox page to come.

The narrated film planned below was captured in full and watched, and
judged less successful as a story than hoped. It is replaced by a silent
**slideshow**: held slides made from the site's own words and pictures,
with the two sequences that do play well as video cut in, each with text
before and after it. Beats **03** (the line 9 story in the Stepper) and
**05** (line 27 at load factor 1.00, then shedding on) survive as those
clips; the beat table below stays as the record of what they contain. The
rest of this file is the film's plan, kept as history.

    node video/slideshow.mjs            build/video/grid-explorer-slideshow.mp4
    node video/slideshow.mjs --check    every slide is held long enough to read
    node video/slideshow.mjs --stills   the slides as PNGs only, for looking at
    node video/slideshow.mjs --web      the landing page's clip and its poster, and
                                        how/'s picture of a state not recorded

It needs `make` first (it serves the built pages itself, on port 3158, and
stops the server when done; set `BASE` to use pages already served), Chrome,
puppeteer-core (found as for the capture) and ffmpeg. About a minute. A
missing clip is filmed first by `video/capture.mjs`.

### The demo and the replay (2026-12-02)

After watching the first slideshow the owner asked for two things kept
apart everywhere, on the site and in the film. **The demo** is the Python
program: PureScript compiled by Pythia, running beside pandapower, a
library with no equivalent in JavaScript; it runs on your own machine, and
its page is the Lab. **The replay** is the website's stand-in for it, the
Stepper: the same PureScript compiled to JavaScript, stepping through
pandapower's recorded answers. ("Simulation" is kept for what the demo
does, the protection simulation, so it never names the replay.) The first
slideshow's "The drawing is the file" and "What was recorded" slides put
the replay's machinery in the main line, as if it were the demo; they now
sit in an appendix, and the site has a page of its own on the replay,
`how/`.

The order now. The main line: title ("A demo of Pythia, a Python backend
for PureScript"); why Python (pandapower; run the demo yourself or step
through the replay; the recordings that follow are of the replay); what
you are looking at; what a relay does; the run you are about to see;
**clip 03**; it is not one scripted story; **clip 05**; what the model is
not; run the demo yourself (the make lines, the check count, the Lab's
own panel). Then **the appendix**, titled as such: how the website replays
the demo (static hosting; the drawing with one source and two compilers),
and what was recorded, with the "not recorded" screen and the path of
`how/`. The main line runs 3:10 and the whole 3:34; the first slideshow
was 3:16 with all of it in one line. Shorten a slide's words, not its
hold, to bring it down.

- **The slides are data**, in `video/slides.json`, drawn by one template,
  `video/slide.html`: the landing page's Plex Sans and Mono, its red rule
  and section numbers, a light ground, picture one side and text the other.
  Body text is 36 to 42 px at 1920 wide, so it reads with the film shown
  800 px wide. Every picture is a screenshot of the built pages taken on the
  run (the Stepper's network, line 39's machine at 2.000 s, the Stepper's
  choices, the Lab's operating-point panel, the drawing on `how/`, the
  Stepper's "This state was not recorded"), never a mock-up; the title uses
  the photograph. The Lab's picture needs the demo running behind the pages:
  start the API and `serve.mjs` on spare ports and set `BASE` to them.
- **Hold times** are in the data, a slide's `seconds` at full strength, with
  a 0.6 s cross-fade added between neighbours. `--check` holds every slide to
  2.5 words a second of its body plus 2 s (headings and captions are glanced
  at, not counted).
- **The clips** are shown at 92.5 % of the frame with a white band under
  them for a small label that says they are the replay ("The replay: line 9
  out, load factor 0.70"; "The replay: line 27 out, load factor 1.00,
  shedding off", then "on" from 17.7 s, when 05c switches it). Laid over
  the picture, a label hid the end of the run that 05 stops on.

Output, gitignored: `build/video/grid-explorer-slideshow.mp4` (1920x1080,
30 fps, H.264 yuv420p, faststart), and under `build/video/slideshow/` the
pictures, the slides, a frame from the middle of every slide and from each
clip's quarter points, and `timing.json`.

### The line 9 clip (was the landing page's)

Until 2 December 2026 section 4 of the landing page ("Step through the
replay") played beat 03 as a `<video>`; for a day its poster stood in
"The relays, and the replay", and now the page has neither: "Try it in your
browser" is two links. What follows is how the
clip was made, kept for the Glassbox page. It was a `<video>` (no autoplay, muted, no script on the page):
`columns/web/public/video/line-9.mp4`, 1280x720 H.264 yuv420p, CRF 24,
faststart, about 2.9 MB, and its poster
`columns/web/public/images/line-9-poster.jpg`, a screenshot of the replay
framed as the clip frames it at 2.000 s, without the pointer. Both are
committed, as the page's images are, and served straight from
`columns/web/public/` (there is no copy step). Regenerate both with
`node video/slideshow.mjs --web` after re-filming beat 03
(`node video/capture.mjs 03-story`). `serve.mjs` answers byte ranges, which
Safari needs to play the clip and every browser uses to seek;
`check/landing.mjs` and `check/page.mjs` now hold the landing page's loop
to the same rules (file, poster, ranges).

## The film (superseded)

A short film for the landing page's "Watch" slot (section 3 of
`columns/web/public/index.html`). The demo will not be hosted with its
backend and few people will install it, so the film has to carry enough
credibility for someone to consider installing and running it. The owner
narrates and cuts it; this file is the plan, and `video/capture.mjs` films
the pictures that follow it.

## What the film must make a viewer believe

That the state machine on the screen is the relay: one definition, as data,
that runs unchanged in the browser and in Python beside a real power-flow
solver, and that a checked build holds the two to the same answers; that
what they are watching is the real code stepping through a real recorded
cascade, not an animation; and that the people who made it know exactly
where it stops being true: the browser replays pandapower's recorded
answers, the protection model is a toy, and two backends agreeing proves
the translation, not the physics. A programmer should come away thinking
"PureScript compiled to Python, sitting beside pandapower, is a real
option"; an engineer with no power-systems background should be able to
follow one relay's life from pick-up to lock-out.

## The beats

Target 2:30 to 3:00. The narration is a first draft in the first person, at
about 150 words a minute (2.5 a second); every shot's words fit its length
(`node video/capture.mjs --check`). Times are in the whole silent capture.
The table is generated from `video/beats.json`, which the capture reads
too: retime a shot there, then `node video/capture.mjs --storyboard`.

<!-- beats:begin (generated from video/beats.json by `node video/capture.mjs --storyboard`; edit beats.json, not this table) -->
| Shot | Time | On screen | Narration | Words / s |
|---|---|---|---|---|
| **01-claim** | **0:00–0:16** | **The claim.** *Why:* Says in two sentences what the exhibit is and what is unusual about it, over the page a visitor lands on. The photograph moving against the page is used once, here, and says this is about real lines. | | |
| 01a | 0:00–0:06 (6 s) | Landing page, top: the headline 'Grid Explorer', the red rule, the claim. Pointer rests below the claim. Eye: the headline. | This is Grid Explorer: protection relays on a small power network. | 11 / 6 |
| 01b | 0:06–0:16 (10 s) | Smooth scroll from the top down to section 1. The photograph slides against the page, from the pylons up the line to the sky. Eye: the photograph, then the claim leaving. | Each relay is defined once, as data, and runs unchanged in Python beside pandapower and in your browser. | 18 / 10 |
| **02-what** | **0:16–0:31** | **What you are looking at.** *Why:* For the engineer who knows nothing of power systems: the four words the rest depends on (bus, line, relay, overload) and the relay's whole life in one breath, so the Stepper needs no further explaining. | | |
| 02a | 0:16–0:31 (15 s) | Landing section 1, 'What you are looking at'. The pointer moves down the two paragraphs as they are spoken, then to the four-line run list (0.0 s, 2.0 s, 7.0 s, 9.0 s). Eye: the paragraph being read, then the list. | A power network is buses joined by lines. Take one out and its power moves onto the others. Each line has a relay: if its line stays overloaded long enough, it opens it, waits, and tries again. | 37 / 15 |
| **03-story** | **0:31–1:24** | **The opening story, event by event.** *Why:* The most impressive thing in the exhibit, shown at the pace of a person reading it. Each event lands where the words name it; the eye is led from the timeline to the event in words to the state machine to the network. | | |
| 03a | 0:31–0:37 (6 s) | Cut to the Stepper as it opens: 'Line 9 out at load factor 0.70, shedding off', event 1 of 18. Pointer at the title, then the page scrolls so the clock, the timeline, the event's words, the machine and the network are all in view. Eye: the title. | This is the Stepper. Line 9 is out, at load factor nought point seven. | 14 / 6 |
| 03b | 0:37–0:51 (14 s) | Four clicks on the forward button: events 2 to 5, all at 0.000 s. 'Line 9 opens'; the power flow solved again, 'Heaviest line: 39 at 101.7 %'; then 'oc-39: Closed to Picked up', with the guard 'loading-percent 101.7 >= pickup-percent 100'. The machine lights Picked up. Eye: the words on the right, then the machine. | Line 9 opens. The power flow is solved again: line 39 is now at a hundred and one point seven per cent of its rating. Its relay picks up and starts a two-second timer. | 34 / 14 |
| 03c | 0:51–1:02 (11 s) | One click: 2.000 s, event 6 of 18, 'oc-39, on line 39: Picked up to Tripped'. The ring on the timeline moves to 2 s. The machine fills Tripped, the move heavy, 'dead-time-elapsed, due 7.000 s' on the pending deadline. Pointer: the lane, then Tripped, then the due time. Eye: the machine. | At two seconds the timer runs out, and the relay trips. On the right is its state machine: Tripped, with the next deadline due at seven seconds. | 27 / 11 |
| 03d | 1:02–1:08 (6 s) | Three clicks: events 7 to 9. 'Line 39 opens', the solve, then 'Bus 7 loses supply: 21.00 MW of load lost'. Pointer goes to bus 7 on the network diagram, drawn dark. Eye: bus 7. | Bus 7 is cut off, and twenty-one megawatts of load are lost. | 12 / 6 |
| 03e | 1:08–1:15 (7 s) | Five clicks: events 10 to 14, all at 7.000 s. Tripped to Reclosed, line 39 closes, the solve (101.7 % again), bus 7 supplied again, Reclosed to Picked up. Eye: the machine stepping round its loop. | At seven seconds it recloses, onto the same overload, and picks up again. | 13 / 7 |
| 03f | 1:15–1:24 (9 s) | One click: 9.000 s, event 15, 'Picked up to Locked out', with 'Did not hold: reclose-attempts-used 1 < reclose-attempts 1'. Pointer on that line. Three more clicks to event 18; 'How the run ends: at 9.000 s every device is at rest'. Eye: the guard that failed, then Locked out. | At nine seconds it trips again. Its one reclose is used, so it locks out, and the run is at rest. | 21 / 9 |
| **04-point** | **1:24–1:43** | **The point: the drawing is the file.** *Why:* The claim for the programmers. The machine on screen is not a picture of the relay; it is the relay's definition, and the same definition runs under pandapower. The architecture diagram shows the one source, the two compilers and what holds them equal. | | |
| 04a | 1:24–1:29 (5 s) | Stepper, still at the end of the run (Locked out filled). The pointer goes round the machine drawing: Closed, Picked up, Tripped, Reclosed. Eye: the machine. | That drawing is made from the file the relay runs from. | 11 / 5 |
| 04b | 1:29–1:43 (14 s) | Cut to the landing page's architecture drawing. The pointer follows the sentence: PureScript source, purs, Stepper, Pythia, API, pandapower, Relay machines, Conformance vectors. Eye: the box under the pointer. | It is written once, in PureScript. purs compiles it to JavaScript for this page; Pythia, to Python beside pandapower. Both load the same two Glassbox machine files, and the same conformance vectors hold both. | 34 / 14 |
| **05-busy** | **1:43–2:12** | **A busier run, and shedding.** *Why:* Shows it is not one scripted story: a line chosen by clicking the diagram, another load factor, twelve relays, and a switch that changes the outcome. Each run is a different recording replayed by the same code. | | |
| 05a | 1:43–1:50 (7 s) | Cut back to the Stepper (opening run, scrolled to the work view). The pointer clicks line 27 on the network diagram, scrolls up, clicks load factor 1.00, scrolls back. Twelve lanes appear. Eye: the click on the line, then the lanes. | A busier run: I click line 27 on the diagram, and set the load factor to one. | 17 / 7 |
| 05b | 1:50–1:59 (9 s) | The pointer drags the scrubber from the start to the end: the cursor sweeps across twelve lanes, the machine view follows each device, the diagram dims line after line. At the end, 'At 42.000 s every device is at rest', '45.40 MW lost'. Eye: the lanes. The page scrolls down so the end of the run is in view. | Twelve relays move. It takes forty-two seconds to come to rest, and forty-five megawatts are lost. | 16 / 9 |
| 05c | 1:59–2:12 (13 s) | Scroll up; click shedding 'on'; scroll back; drag the scrubber to the end. Two under-voltage lanes (uv-7, uv-20) appear; the run ends at 33.000 s with 47.50 MW shed and 3.20 MW lost. Eye: the switch, then the uv lanes, then the end. | A second kind of relay drops a bus's load when its voltage stays low. Turn it on: two buses shed, the run settles sooner, and three point two megawatts are lost. | 31 / 13 |
| **06-honest** | **2:12–2:35** | **What was recorded, and what the model is not.** *Why:* The exhibit's credibility rests on saying what it is not. The hosted page replays recorded solver answers and says so when asked for anything else; the model is a toy; agreement between backends shows the translation, not the physics. | | |
| 06a | 2:12–2:22 (10 s) | Cut to the Stepper asked for two lines out (9 and 35): 'This state was not recorded', the power flow it needed, the pointer on 'Run it in the Lab'. Eye: the heading, then the Lab link. | Only pandapower's answers were recorded. Ask for a run that was not, two lines out say, and the page says so. | 21 / 10 |
| 06b | 2:22–2:35 (13 s) | Cut to the landing page's 'What the model is, and is not'. The pointer moves down the list: no faults, steady state, then the last item, Python and JavaScript agreeing. Eye: the item being read. | The model is a toy: no faults, only overloads, between steady states. Python and JavaScript agreeing says the source means the same on both. It does not say the model is right. | 32 / 13 |
| **07-lab** | **2:35–2:54** | **The Lab, and the checks.** *Why:* Says what installing buys: the live solver behind every choice. Then the checks, which are what make the claim more than a claim. | | |
| 07a | 2:35–2:43 (8 s) | Cut to the Lab, with the API running. Click 'N-1 analysis'; drag the load factor from 0.70 to 0.90; the network recolours from pandapower's answers. Eye: the diagram. | The Lab asks pandapower live, on your own machine: any load factor, any line, any setting. | 16 / 8 |
| 07b | 2:43–2:54 (11 s) | OWNER RECORDS: a terminal in the repository, `make check` (or its last screen), ending in its PASS count. The capture holds a slate here of the same length. | make check holds all of it: the machines, JavaScript against Python, the API against a plain Python reference, and the pages. Three hundred and twenty-four checks pass. | 27 / 11 |
| **08-close** | **2:54–3:00** | **Where to find it.** *Why:* Ends on the page the video sits in, at the commands that install it: the action the video exists to prompt. | | |
| 08a | 2:54–3:00 (6 s) | Cut to the landing page's 'Run it yourself': the three make commands. Pointer on make run. Eye: the commands. | The Stepper, and how to run the Lab, are on this page. | 12 / 6 |

Total 3:00 (180.0 s), 404 words of narration (135 words a minute over the whole).
<!-- beats:end -->

### The arc, in one line a beat

1. **The claim**, over the landing page, the photograph moving once.
2. **What you are looking at**: buses, lines, a relay's life, for a non-engineer.
3. **The opening story** stepped event by event: line 9 out at 0.70, line 39
   picks up, trips at 2.000 s, recloses at 7.000 s, locks out at 9.000 s.
4. **The point**: the drawing is the file; one source, two compilers, the
   same machines and vectors on both.
5. **A busier run**: line 27 out at load factor 1.00 chosen on the
   diagram, twelve relays; then shedding on changes the outcome.
6. **Honesty**: only pandapower's answers were recorded (an unrecorded state
   says so); what the model is not.
7. **The Lab and the checks**: the live solver; `make check`.
8. **Close**: it is all on this page.

## What the owner records

- **07b, the terminal.** A terminal in the repository showing `make check`
  ending in its PASS count. The capture holds a 12 s slate in its place.
  Not filmed here because a rebuild was out of scope and the only checks
  that run in a fresh worktree without one are `node check/landing.mjs`
  (7 PASS) and nothing else: `check/stepper-replay.mjs` needs
  `columns/web/output`, the Stepper's recorded data and
  `build/stepper-expected`, all build products. The last full count
  recorded is **324 PASS, 0 FAIL** (pull request #4, "The landing page is
  the front page", after `make` then `make check`); `REPORT.md` has the
  earlier 316. Read the number off your own recording and change the
  narration if it differs. `make check` prints no grand total; one way to
  get it: `make check 2>&1 | tee build/check.log; grep -c 'PASS ' build/check.log`
  (check the pattern against the log: some scripts indent their PASS lines).
- **The narration**, over the capture.
- **The site's address**, if the film is used anywhere but the landing
  page: 08a says "on this page".

## Every factual claim in the narration, and where it is supported

| Shot | Claim | Support |
|---|---|---|
| 01a | Protection relays on a small power network | `README.md` lines 3 to 18; landing section 1: case30, 30 buses and 41 lines |
| 01b | Each relay is defined once, as data, and runs unchanged in Python beside pandapower and in your browser | Landing page claim (agreed wording); `README.md` "The relays' behaviour is data"; `check/stepper-replay.mjs` first check: the page's machine files are `devices/machines/*.json` unchanged |
| 02a | A network is buses joined by lines; take a line out and its power moves onto the others | Landing section 1 |
| 02a | Each line has a relay | Lab text "Every line has an overcurrent relay"; `core/src/Grid/Protection.purs` (the device layout) |
| 02a | Overloaded long enough, it opens the line, waits, and tries again | Landing section 1; `devices/README.md`, the overcurrent machine; landing section 6: 2 s trip delay, 5 s dead time, one reclose |
| 03a | Line 9 out at load factor 0.7 | `README.md` "It opens on"; `check/stepper.mjs` 0 |
| 03b | Line 39 at 101.7 % of its rating; its relay picks up and starts a two-second timer | Landing run list; `check/stepper.mjs` 2b (the guard "loading-percent 101.7 ≥ pickup-percent 100"); event 5 on screen: "the trip delay ran out at 2.000 s (in 2.000 s)" |
| 03c | At two seconds it trips; the next deadline is due at seven seconds | `check/stepper.mjs` 1 and 2 ("due 7.000 s" on the drawing) |
| 03d | Bus 7 is cut off; 21 MW of load lost | Landing run list (21.00 MW); `check/stepper.mjs` 1 (bus 7 lost) |
| 03e | At seven seconds it recloses onto the same overload and picks up again | Landing run list; `check/stepper.mjs` 1 (the moves of oc-39) |
| 03f | At nine seconds it trips again; its one reclose is used, so it locks out; the run is at rest | Landing run list; event 15 on screen ("Did not hold: reclose-attempts-used 1 < reclose-attempts 1"); `check/stepper.mjs` 0 ("At 9.000 s every device is at rest") |
| 04a | The drawing is made from the file the relay runs from, a Glassbox state machine as JSON | `README.md` "drawn from its artifact by `Glassbox.Draw.Machine`"; landing still's caption; `check/stepper-replay.mjs` first check |
| 04b | The simulation is written once, in PureScript; purs compiles it to JavaScript for this page; Pythia to Python, beside pandapower | Landing section 2 and its drawing; `README.md` "The Stepper", "How" |
| 04b | Both load the same two machine files | Landing section 2 notes ("Both builds read the same two files at start") |
| 04b | The same conformance vectors hold both | Landing claim and section 2 notes; `devices/README.md` "Check it" (committed = Node = Python). See "Unsure" below |
| 05a | Line 27 chosen on the diagram; load factor one | Real clicks; `check/stepper.mjs` 4 does the same |
| 05b | Twelve relays move; 42 s to rest; 45 MW lost | `README.md` "line 27 at 1.00 (108 events, twelve relays)"; the page at the end of the run: "At 42.000 s every device is at rest", "45.40 MW lost" (Python's run: `check/stepper.mjs` 4 holds the page's end to it) |
| 05c | A second kind of relay drops a bus's load when its voltage stays low | Landing section 1; `devices/README.md`, the under-voltage machine |
| 05c | Two buses shed on purpose; it settles sooner; 3.2 MW lost | The page, shedding on: lanes uv-7 and uv-20, "At 33.000 s", "47.50 MW shed, 3.20 MW lost"; `check/stepper.mjs` 4 holds shedding runs to Python's |
| 06a | Only pandapower's answers were recorded | The Stepper's own sentence (`#claim`); `README.md` "The Stepper" |
| 06a | A run that was not recorded (two lines out) says so and points to the Lab | `check/stepper.mjs` 5 |
| 06b | No faults; the relays act on overload between steady states; real overload protection is thermal and slower | Landing section 6, items 1 to 3 |
| 06b | Python and JavaScript agreeing says the source means the same on both; it does not say the model is right | Landing section 6, last item (verbatim); `README.md` "The analysis on two backends" |
| 07a | The Lab asks pandapower live, on your own machine: any load factor, any line, any setting | Landing section 5; the Lab's controls (`#load-factor`, `#protection-branch`, the settings inputs) |
| 07b | make check: the machines, JavaScript against Python, the API against a plain Python reference, the pages | `Makefile` target `check` and its comment |
| 07b | 324 checks pass | Pull request #4's description; not in the repository. See "Unsure" |
| 08a | The Stepper and how to run the Lab are on this page | Landing sections 4 and 5; true where the film is embedded on the landing page |

### Unsure

- **324.** From pull request #4's description, not from a run of mine and
  not from a file in the repository. The owner's terminal recording is the
  source; change the words to match it.
- **"The same conformance vectors hold both." Superseded (2026-12-01).**
  Narration line 04b overstates it, and so did the landing page's claim,
  now corrected. The vectors hold the JavaScript (Node) and Python builds
  of the machines, at default settings; the Stepper's bundle is not run
  against them, it is held to Python's answers run for run by the replay
  check. If 04b is ever narrated, say that instead. The note as first
  written: the vectors are generated
  again on Node and on Python and compared with the committed copy byte for
  byte. "Both" here means the JavaScript and the Python builds of the
  device package; the Stepper's own bundle is held to Python by the replay
  check, not by the vectors. The vectors cover the default settings only.
  The landing claim uses the same words, so they are agreed, but a careful
  viewer could read more into them.
- **"Twelve relays move."** One of the twelve lanes is oc-27, the relay of
  the line taken out, which moves to Taken out because of the disturbance
  and does not act. The README says "twelve relays" too.
- **"Settles sooner"** compares 33 s with 42 s; "fewer lines trip" would
  also be true of the overcurrent lanes (nine against twelve) but is not
  said.
- **45 MW and 3.2 MW** are read off the page (45.40 and 3.20). They are
  Python's answers replayed, but no document in the repository quotes them.

## A 60-second cut

About 150 words. Take, in this order:

1. **01a + 01b** (17 s), unchanged.
2. **03b + 03c** (25 s), with the words shortened to: "Take line 9 out.
   Line 39 is pushed past its rating, and its relay starts a two-second
   timer. At two seconds it trips. This is its state machine: Tripped,
   with the next deadline due at seven."
3. **04b** cut to its last 8 s, words: "The same machine file runs in
   Python beside pandapower, and the same vectors hold both."
4. **06b**, last item only (8 s): "Python and JavaScript agreeing says the
   source means the same on both. It does not say the model is right."
5. **08a** (5 s).

The alternatives: replace 2 with **03f** (the lock-out, 9 s) plus **04a**
(7 s) if the drawing-is-the-file point matters more than the trip; or
replace 3 and 4 with **06a** (11 s) if the honesty is the hook. Each beat is
its own file, so a cut is a matter of choosing files.

## Notes for the narrator

- **pandapower** is lower case and said "panda power". **purs** is said
  "purse"; **Pythia** "PITH-ee-uh"; **Glassbox** as one word; **case30**
  "case thirty".
- **Load factor nought point seven**: the screen says 0.70; "nought point
  seven" is the British reading. "Load factor one" for 1.00.
- **A hundred and one point seven per cent** (03b) is the longest number;
  pause before it and let the screen's "101.7 %" do half the work.
- **Pauses**: after "protection relays on a small power network" (01a, the
  scroll starts); before "On the right is its state machine" (03c, the
  pointer moves there); after "the run is at rest" (03f, a beat of silence
  before the point); before "It does not say the model is right" (06b, the
  sentence the film's credibility hangs on: say it plainly, do not land on
  it).
- **Where the clicks are**: each step in 03 is a click on the forward
  button, ringed in red. The words for an event start on its click; if a
  read runs long, move the next shot later in `beats.json` rather than
  speeding up.
- **make check** is said as two words, "make check", not spelled.
- The film is silent; there is no music track in the capture.

## How the capture is made

`node video/capture.mjs` (about 6 minutes on the Mini) renders the beats
from `video/beats.json` against the pages at `BASE` (default
`http://127.0.0.1:3154`, where the Lab's API must be running) and writes,
gitignored:

- `build/video/beats/<beat>.mp4`: one file per beat;
- `build/video/grid-explorer.mp4`: the whole, with a chapter per beat;
- `build/video/beats.json`: each beat's and shot's start in the whole;
- `build/video/stills/`: the first, middle and last frame of every beat.

1920×1080, H.264 (yuv420p, CRF 14, a keyframe every second so any second is
a clean cut point), 30 frames a second exactly. The browser is 1440×810 CSS
pixels at a device scale of 4/3, which films the pages at 1920×1080 with
their text a third larger than at 1440 wide: the Stepper's work view
(clock, timeline, the event's words, the machine and the network) fits in
one frame, and its 13 px edge labels come out at 17 px. Frames are rendered
one at a time, not recorded in real time, so none is dropped and every
action lands on its planned frame; the script checks every file's frame
count against the plan. `node video/capture.mjs 05-busy` renders one beat
again and rejoins the whole.
