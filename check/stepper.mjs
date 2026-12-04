// The Stepper, checked in a headless browser, served by a plain static file
// server with no API behind it.
//
//   node check/stepper.mjs          (after `make`; or `make check-stepper`)
//   node check/stepper.mjs julia    the Julia demo's replay, /jl/stepper/
//                                   (`make check-stepper-julia`)
//
// The two replays are one app over two recordings, and this is one check
// over both: below, "Python" and "pandapower" stand for the demo and solver
// of the replay being checked (Julia and PowerModels with `julia`, compared
// with build/stepper-expected-julia from check/record_stepper_julia.sh). The
// figures the story is held to (line 39 trips at 2.0 s, ...) are asked of
// both.
//
// Serves columns/web/public with `python3 -m http.server` on a spare port,
// so there is no /api and no serve.mjs, and drives /stepper/ as a visitor
// would. The run the page shows is compared with the answer the API gave on
// Python against pandapower for the same request (build/stepper-expected,
// written by check/record_stepper.py), not with anything the page computes:
//
//   0. the page, "The Relays", opens on line 9 out at 0.70, shedding off,
//      defaults, at its first event, with its name and a few sentences for
//      someone who has not met a relay above the controls, and what can be
//      varied (the recorded choices); below the app, the section #how says
//      what is running in the browser and what was recorded; it fetches
//      nothing under /api;
//   1. stepped forward one event at a time through the whole run, at every
//      step the clock is the entry's time, the event count moves by one, the
//      list marks the entry, and for a device's move the machine view shows
//      that device, lit in the state it moved to, with the move marked; the
//      story's figures hold (line 39 trips at 2.0 s, recloses at 7.0 s, trips
//      at 9.0 s and locks out; bus 7 lost); stepping back returns;
//   2. the words for the trip say which deadline fired and that the guard
//      held with the values in; the pending deadline is labelled on the
//      machine drawing;
//   3. a lane click keeps that device's machine; play advances by itself;
//   4. another outage (from the diagram) and another load factor give the
//      run Python gave for them;
//   5. a state that was not recorded (two lines out; an unrecorded load
//      factor) says so, and points at the Lab;
//   5b. the replay badge is there, says it is a replay with no Python
//      running, links once, to #how on the same page (which a click brings
//      into view, leaving the run alone), fades in without moving anything,
//      and covers no control at 1440 or 390 px; /stepper/#how opens on the
//      opening run with #how in view;
//   6. nothing is clipped sideways at 390 px; no browser errors; the
//      stepper's directory works served on its own;
//   7. the machine drawing reads: at every event of the opening story and
//      of a busy run (line 27 out at 1.00, shedding off and on, so both
//      machines), at 1440 and at 390 px, every edge label is at least 12 px
//      on screen and every state name at least 14 px, and no label touches
//      another label, a state or an edge (measured from the DOM: text boxes,
//      pill boxes, and each edge's path sampled every 2 px); at 1440x900 the
//      machine, the timeline and the event's words are all in the first
//      900 px; the key names every mark; at 390 px the state the machine is
//      in is in view in its box.
//
// Screenshots go to build/page-screenshots/ (gitignored).

import { spawn } from 'node:child_process';
import { createServer } from 'node:net';
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { fileURLToPath } from 'node:url';
import { launch, newPage } from './browser.mjs';

const ROOT = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const PUBLIC = path.join(ROOT, 'columns/web/public');
const SHOTS = path.join(ROOT, 'build', 'page-screenshots');
// Which replay: its address, the answers its demo gave, and the words its
// page uses for the demo's language and solver.
const REPLAY = process.argv[2] === 'julia'
  ? { at: '/jl/stepper/', directory: 'jl/stepper', expected: 'stepper-expected-julia', title: 'The Relays, from Julia · Grid Explorer', language: 'Julia', solvers: 'PowerModels\'', shots: 'stepper-julia', standsAlone: false }
  : { at: '/stepper/', directory: 'stepper', expected: 'stepper-expected', title: 'The Relays · Grid Explorer', language: 'Python', solvers: 'pandapower\'s', shots: 'stepper', standsAlone: true };
if (process.argv[2] !== undefined && process.argv[2] !== 'julia') {
  console.error('usage: stepper.mjs [julia]');
  process.exit(2);
}
const EXPECTED = path.join(ROOT, 'build', REPLAY.expected);
const CHROME = process.env.CHROME
  ?? ['/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', '/usr/bin/google-chrome', '/usr/bin/chromium']
    .find((p) => fs.existsSync(p));
if (!CHROME) {
  console.error('NOT RUN: no Chrome found; set CHROME to a Chrome or Chromium binary');
  process.exit(2);
}

const sparePort = () => new Promise((resolve, reject) => {
  const s = createServer();
  s.once('error', reject);
  s.listen(0, '127.0.0.1', () => { const { port } = s.address(); s.close(() => resolve(port)); });
});
const waitFor = async (url) => {
  for (let i = 0; i < 80; i++) {
    try { if ((await fetch(url)).ok) return; } catch { /* not yet */ }
    await new Promise((r) => setTimeout(r, 250));
  }
  throw new Error(`nothing answered at ${url}`);
};
const staticServer = async (directory) => {
  const port = await sparePort();
  const child = spawn('python3', ['-m', 'http.server', String(port), '--bind', '127.0.0.1', '--directory', directory], { stdio: 'ignore' });
  await waitFor(`http://127.0.0.1:${port}/`);
  return { child, url: `http://127.0.0.1:${port}` };
};

let failures = 0;
const check = (name, ok, detail = '') => {
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${detail ? `  (${detail})` : ''}`);
  if (!ok) failures += 1;
};
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);

// Python's answer for a scenario, from the recorder's expected file.
const expectedCache = new Map();
const pythonAnswer = (key) => {
  const lf = /lf=(\d+)/.exec(key)[1];
  if (!expectedCache.has(lf)) {
    const list = JSON.parse(zlib.gunzipSync(fs.readFileSync(path.join(EXPECTED, `lf-${lf}.json.gz`))).toString('utf8'));
    expectedCache.set(lf, new Map(list.map((e) => [e.scenario, e.answer])));
  }
  return JSON.parse(expectedCache.get(lf).get(key));
};
const seconds = (ms) => `${(ms / 1000).toFixed(3)} s`;

const servers = [];
let browser;
try {
  const site = await staticServer(PUBLIC);
  servers.push(site.child);
  // Python's replay is complete in its own directory. Julia's is not: it is
  // the same bundle and stylesheet, taken from ../../stepper/.
  const alone = REPLAY.standsAlone ? await staticServer(path.join(PUBLIC, REPLAY.directory)) : null;
  if (alone) servers.push(alone.child);
  console.log(`checking ${site.url}${REPLAY.at} (python3 -m http.server, no API)`);
  fs.mkdirSync(SHOTS, { recursive: true });

  browser = await launch(CHROME);
  const page = await newPage(browser);
  const errors = [];
  const asked = [];
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
  page.on('request', (r) => asked.push(new URL(r.url()).pathname));
  await page.setViewport({ width: 1440, height: 1000 });
  const text = (sel) => page.$eval(sel, (el) => el.textContent.trim());
  const shot = (name) => page.screenshot({ path: path.join(SHOTS, name), fullPage: true });
  const settle = () => new Promise((r) => setTimeout(r, 60));
  const machineState = () => page.evaluate(() => ({
    machine: document.querySelector('#machine svg')?.getAttribute('data-machine') ?? null,
    current: document.querySelector('#machine [data-current]')?.getAttribute('data-state') ?? null,
    taken: [...document.querySelectorAll('#machine .gbm-edge[data-taken]')].map((e) => `${e.getAttribute('data-from')}>${e.getAttribute('data-to')}`),
    pending: document.querySelector('#machine .gbm-label[data-pending]')?.textContent ?? null,
    title: document.querySelector('#machine-title')?.textContent ?? null,
  }));

  // What the machine drawing looks like on screen, measured from the DOM:
  // the smallest edge label and state name in CSS px as drawn (computed
  // size times the drawing's scale), and every clash between a label and
  // another label, a state's pill, or an edge (its path sampled every 2 px).
  const machineReport = () => page.evaluate(() => {
    const svg = document.querySelector('#machine svg');
    if (!svg) return null;
    const box = (el) => { const r = el.getBoundingClientRect(); return { x: r.left, y: r.top, w: r.width, h: r.height }; };
    const meet = (a, b) => a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;
    const shown = (t) => parseFloat(getComputedStyle(t).fontSize) * t.getScreenCTM().a;
    const labels = [...svg.querySelectorAll('.gbm-label text')].map((t) => ({ ...box(t), name: t.textContent }));
    const pills = [...svg.querySelectorAll('.gbm-pill')].map((p) => ({ ...box(p), name: p.closest('[data-state]').getAttribute('data-state') }));
    const ctm = svg.getScreenCTM();
    const edges = [...svg.querySelectorAll('.gbm-edge-line, .gbm-initial')].map((path) => {
      const points = [];
      const length = path.getTotalLength();
      for (let l = 0; l <= length; l += 2) { const p = path.getPointAtLength(l); points.push({ x: ctm.a * p.x + ctm.e, y: ctm.d * p.y + ctm.f }); }
      const g = path.closest('[data-from]');
      return { points, name: g ? `${g.getAttribute('data-from')}>${g.getAttribute('data-to')}` : 'the initial arrow' };
    });
    const clashes = [];
    labels.forEach((l, i) => {
      labels.slice(i + 1).forEach((m) => { if (meet(l, m)) clashes.push(`"${l.name}" on "${m.name}"`); });
      pills.forEach((p) => { if (meet(l, p)) clashes.push(`"${l.name}" on state ${p.name}`); });
      edges.forEach((e) => { if (e.points.some((p) => p.x >= l.x && p.x <= l.x + l.w && p.y >= l.y && p.y <= l.y + l.h)) clashes.push(`"${l.name}" on edge ${e.name}`); });
    });
    // A state's name inside its own pill.
    svg.querySelectorAll('[data-state]').forEach((g) => {
      const name = box(g.querySelector('.gbm-state-name'));
      const pill = box(g.querySelector('.gbm-pill:last-of-type'));
      if (name.x < pill.x || name.x + name.w > pill.x + pill.w) clashes.push(`state name ${g.getAttribute('data-state')} outside its pill`);
    });
    const holder = document.querySelector('#machine');
    // In two columns the box never scrolls; on a phone (one column, under
    // 1100 px) it may scroll sideways, as designed.
    if (window.innerWidth > 1100 && (holder.scrollWidth > holder.clientWidth || holder.scrollHeight > holder.clientHeight)) clashes.push(`the box scrolls: ${holder.scrollWidth}x${holder.scrollHeight} in ${holder.clientWidth}x${holder.clientHeight}`);
    return {
      machine: svg.getAttribute('data-machine'),
      direction: svg.getAttribute('data-direction'),
      edgeLabel: Math.min(...[...svg.querySelectorAll('.gbm-label text')].map(shown)),
      stateName: Math.min(...[...svg.querySelectorAll('.gbm-state-name')].map(shown)),
      clashes,
    };
  });
  // Every event of the run on the page, from the first: the machine drawing
  // at each, and what failed.
  const machineAtEveryEvent = async (count) => {
    await page.click('#step-first'); await settle();
    const failed = [];
    const machines = new Set();
    let edgeLabel = Infinity;
    let stateName = Infinity;
    for (let k = 0; k < count; k++) {
      if (k > 0) { await page.click('#step-forward'); await settle(); }
      const m = await machineReport();
      if (!m) continue;
      machines.add(m.machine);
      edgeLabel = Math.min(edgeLabel, m.edgeLabel);
      stateName = Math.min(stateName, m.stateName);
      // (a size times a scale of 1 can come back a hair under the size)
      if (m.edgeLabel < 11.99 || m.stateName < 13.99) failed.push(`event ${k + 1}: labels ${m.edgeLabel.toFixed(1)} px, names ${m.stateName.toFixed(1)} px`);
      for (const c of m.clashes) failed.push(`event ${k + 1} (${m.machine}): ${c}`);
    }
    return { failed, machines: [...machines].sort(), edgeLabel, stateName };
  };
  // The bottom of an element on the page, scrolled to the top.
  const bottomOf = (sel) => page.$eval(sel, (el) => el.getBoundingClientRect().bottom + window.scrollY);

  // 0. the opening: a cold visit (this browser has no storage yet) opens
  // the panel over the page, which says what the page is and offers Start
  // once the replay is in.
  await page.goto(`${site.url}${REPLAY.at}`, { waitUntil: 'networkidle0' });
  await page.waitForSelector('#lanes svg');
  await page.waitForSelector('#about-start');
  await settle();
  const panelNow = () => page.evaluate(() => {
    const d = document.querySelector('#about-panel');
    return { open: d?.open ?? false, modal: d ? d.matches(':modal') : false, focusInside: d ? d.contains(document.activeElement) : false, focus: document.activeElement?.id ?? null };
  });
  const cold = await panelNow();
  check('a cold visit opens the panel as a modal dialog, labelled, with the focus inside it, on Start once the replay is in',
    cold.open && cold.modal && cold.focusInside && cold.focus === 'about-start'
      && (await page.$eval('#about-panel', (d) => d.tagName === 'DIALOG' && d.getAttribute('aria-labelledby') === 'about-title')), JSON.stringify(cold));
  const about = await text('#about');
  check('the panel says, for someone who has not met a relay, what the grid is (buses glossed) and what a relay does',
    (await text('#about-title')) === 'The Relays'
      && ['30 buses (the points where lines meet; think of substations) joined by 41 lines', 'Take one line out', 'A relay on each line trips it if the overload lasts too long', 'reclose', 'locks it out'].every((w) => about.includes(w)), about);
  const vary = await text('#about-vary');
  check('... and in one sentence what can be varied, the 2,624 runs that were recorded, then to step',
    ['the line that goes out', 'how heavily the grid is loaded', 'shed load', 'settings', 'the 2,624 runs that were recorded', 'step through'].every((w) => vary.includes(w)), vary);
  check('the page has no introduction or "The Relays" heading of its own: it is in the panel',
    (await page.$('#page-name')) === null && (await page.$('#recorded-space')) === null && (await page.$('.st-intro')) === null);
  await page.screenshot({ path: path.join(SHOTS, `${REPLAY.shots}-panel-1440.png`) });
  await page.click('#about-start');
  await settle();
  const started = await panelNow();
  const ring = await page.evaluate(() => getComputedStyle(document.activeElement).outlineStyle);
  check('Start, clicked, closes it and puts the focus on the transport bar, with no ring', !started.open && started.focus === 'transport' && ring === 'none', `${JSON.stringify(started)} ${ring}`);
  // The page writes this after it closes the panel, so wait for it rather
  // than read it at once: on a slow runner the read could come first.
  const remembered = await page.waitForFunction(() => localStorage.getItem('grid-explorer.relays.opening-panel') === 'dismissed', { timeout: 5000 }).then(() => true, () => false);
  check('... and the browser remembers it was dismissed', remembered);
  const opening = pythonAnswer('out=9&lf=070&shedding=off&preset=defaults');
  const entries = opening.timeline.entries;
  check('the page opens on line 9 out at 0.70, shedding off, default settings: one quiet line', (await text('#story-title')) === 'Line 9 out · load factor 0.70 · shedding off · default settings', await text('#story-title'));
  await page.click('#change-run'); await settle();
  check('... with the relays at their defaults', await page.$eval('#preset-defaults', (el) => el.getAttribute('aria-pressed') === 'true'));
  await page.click('#change-run'); await settle();
  check('... and "Change run" folds the choices away again', (await page.$('#chooser')) === null);
  check('... at its first event, of as many as Python\'s run has', (await text('#event-count')) === `event 1 of ${entries.length}`, await text('#event-count'));
  check('the page is called The Relays: its title and its tab',
    (await page.title()) === REPLAY.title && (await text('#tab-stepper')) === 'The Relays' && (await page.$eval('#tab-stepper', (el) => el.getAttribute('aria-current'))) === 'page',
    `${await page.title()} | ${await text('#tab-stepper')}`);
  const order = await page.evaluate(() => {
    const top = (sel) => document.querySelector(sel)?.getBoundingClientRect().top ?? null;
    return { bar: top('#transport'), network: top('#network'), every: top('#every-event'), machine: top('#machine'), how: top('#how') };
  });
  check('in order: the transport bar, the network, every event, then #how; the machine beside the network',
    order.bar < order.network && order.network < order.every && order.every < order.how && order.machine < order.every, JSON.stringify(order));
  const bar = await page.evaluate(() => {
    const t = document.querySelector('#transport');
    return {
      first: t.getBoundingClientRect().top < document.querySelector('#network').getBoundingClientRect().top && !document.querySelector('.st-intro, .st-run-title'),
      buttons: [...t.querySelectorAll('button')].map((b) => b.id),
      parts: ['#clock', '#event-count', '#scrubber', '#story-title'].every((sel) => t.querySelector(sel)),
      headline: t.querySelector('#now-headline') !== null || t.querySelector('#moment-totals') !== null,
      chooser: document.querySelector('#chooser') !== null || document.querySelector('#lf-070') !== null,
      summary: getComputedStyle(t.querySelector('#story-title')).fontSize,
    };
  });
  check('the bar holds only the transport (time, count, five steps, scrubber) and the run as one small line with "Change run"; the choices are folded away',
    same(bar.buttons, ['step-first', 'step-back', 'play', 'step-forward', 'step-last', 'change-run']) && bar.parts && !bar.headline && !bar.chooser && parseFloat(bar.summary) <= 13,
    JSON.stringify(bar));
  const caption = await page.evaluate(() => ({
    inNetwork: document.querySelector('#network #now-headline') !== null && document.querySelector('#network #moment-totals') !== null,
    before: document.querySelector('#now-headline').getBoundingClientRect().bottom <= document.querySelector('#diagram svg').getBoundingClientRect().top + 1,
    after: document.querySelector('#moment-totals').getBoundingClientRect().top >= document.querySelector('#diagram svg').getBoundingClientRect().bottom - 1,
  }));
  check('the event\'s headline captions the network, and the served, shed and lost figures sit under it', caption.inNetwork && caption.before && caption.after, JSON.stringify(caption));
  const claim = await text('#how-answer');
  check('#how says the relays run in the browser, from the same machine files and simulation, and that only the power flows were recorded, from the demo',
    claim.includes('nothing is installed') && claim.includes('running in your browser') && claim.includes('same machine files') && claim.includes('PureScript simulation') && claim.includes(`Only ${REPLAY.solvers} power-flow answers were recorded, from the demo`), claim);
  check('it fetched nothing under /api, and the recording for 0.70 only',
    !asked.some((p) => p.startsWith('/api')) && asked.filter((p) => /\/data\/lf-/.test(p)).every((p) => p.endsWith('lf-070.json')), asked.filter((p) => p.includes('data')).join(' '));
  const sticky = await page.evaluate(() => getComputedStyle(document.querySelector('#transport')).position);
  await page.evaluate(() => document.querySelector('#every-event').scrollIntoView());
  await settle();
  const stuck = await page.evaluate(() => ({ bar: Math.round(document.querySelector('#transport').getBoundingClientRect().top), side: Math.round(document.querySelector('.st-side').getBoundingClientRect().top), barBottom: Math.round(document.querySelector('#transport').getBoundingClientRect().bottom) }));
  check('the transport bar sticks to the top of the window while the replay scrolls, and the machine stays beside it, below the bar',
    sticky === 'sticky' && stuck.bar === 0 && stuck.side >= stuck.barBottom && stuck.side < 300, `${sticky} ${JSON.stringify(stuck)}`);
  await page.evaluate(() => window.scrollTo(0, 0));
  check('there is no "How the run ends" box', (await page.$('#ending')) === null && !(await page.evaluate(() => document.body.textContent.includes('How the run ends'))));
  check('the current event\'s row is opened out with its reasons, and no other row is',
    (await page.$$eval('#events .ge-event', (rows) => rows.filter((r) => r.querySelector('ul')).map((r) => r.classList.contains('is-current')))).join() === 'true'
      && (await page.$$('#now-reasons')).length === 1 && (await page.$('#events .is-current #now-reasons')) !== null);
  await shot(`${REPLAY.shots}-opening-1440.png`);

  // 1. step through the whole run
  const mismatches = [];
  let tripText = null;
  let tripStatus = null;
  const pastWhileWaiting = [];
  let pendingSeen = null;
  for (let k = 0; k < entries.length; k++) {
    if (k > 0) { await page.click('#step-forward'); await settle(); }
    const e = entries[k];
    const clock = await text('#clock');
    if (clock !== seconds(e.time)) mismatches.push(`event ${k + 1}: clock ${clock}, want ${seconds(e.time)}`);
    if ((await text('#event-count')) !== `event ${k + 1} of ${entries.length}`) mismatches.push(`event ${k + 1}: count ${await text('#event-count')}`);
    const status = (await page.$('#machine-now')) ? await text('#machine-now') : '';
    if (/Waiting: .*ran out/.test(status)) pastWhileWaiting.push(`event ${k + 1}: ${status}`);
    const current = await page.$eval('#events .is-current', (el) => el.getAttribute('data-entry'));
    if (current !== String(k)) mismatches.push(`event ${k + 1}: list marks ${current}`);
    if (e.type === 'device-moved') {
      const m = await machineState();
      if (!m.title?.startsWith(e.device)) mismatches.push(`event ${k + 1}: machine view shows ${m.title}, want ${e.device}`);
      if (m.current !== e.to) mismatches.push(`event ${k + 1}: lit ${m.current}, want ${e.to}`);
      if (!m.taken.includes(`${e.from}>${e.to}`)) mismatches.push(`event ${k + 1}: marked ${m.taken}, want ${e.from}>${e.to}`);
      const ring = await page.$('#lanes .st-current-ring');
      if (!ring) mismatches.push(`event ${k + 1}: no ring on the lane`);
      if (e.device === 'oc-39' && e.to === 'tripped' && e.time === 2000) {
        tripText = (await text('#now-headline')) + ' | ' + (await text('#now-reasons'));
        pendingSeen = m.pending;
        tripStatus = await text('#machine-now');
      }
    }
    }
  check(`at each of the ${entries.length} events the clock, the count, the list and the machine view are the timeline's`, mismatches.length === 0, mismatches.slice(0, 4).join('; '));
  check('the run on the page is Python\'s: at its last event the opened-out row says how it ends', (await text('#termination')).startsWith('At 9.000 s every device is at rest'), await text('#termination'));
  const moves = entries.filter((e) => e.type === 'device-moved' && e.device === 'oc-39').map((e) => [e.time, e.to]);
  check('the story: oc-39 picks up at 0 s, trips at 2.0 s, recloses at 7.0 s, picks up, and locks out at 9.0 s',
    same(moves, [[0, 'picked-up'], [2000, 'tripped'], [7000, 'reclosing'], [7000, 'picked-up'], [9000, 'locked-out']]), JSON.stringify(moves));
  check('... and bus 7 is lost', same(opening.timeline.final.deenergisedBuses, [7]));
  check('at the end the drawing has line 39 locked out', (await page.$eval('#diagram [data-branch="39"]', (el) => el.getAttribute('data-tag'))).startsWith('Locked out'));
  check('the trip is explained: the trip delay ran out, set at 0.000 s, 2.000 s long; the guard held with its values; the breaker opens; the dead time is pending',
    tripText !== null && tripText.includes('The trip delay ran out') && tripText.includes('set at 0.000 s') && tripText.includes('2.000 s long')
      && tripText.includes('Held: reclose-attempts-used 0 < reclose-attempts 1') && tripText.includes('open the breaker') && tripText.includes('Now waiting: the dead time runs out at 7.000 s'), tripText);
  check('the machine drawing labels the pending deadline with its due time', pendingSeen?.includes('due 7.000 s'), pendingSeen);
  check('the machine\'s status says a deadline to come as to come: "Waiting: the dead time runs out at 7.000 s."',
    tripStatus === 'In Tripped since 2.000 s. Waiting: the dead time runs out at 7.000 s.', tripStatus);
  check('... and at no event of the run does it put a deadline still running in the past', pastWhileWaiting.length === 0, pastWhileWaiting.join('; '));
  const invite = await page.evaluate(() => ({ text: document.querySelector('#change-run').textContent, invite: document.querySelector('#change-run').classList.contains('st-change--invite'), weight: getComputedStyle(document.querySelector('#change-run')).fontWeight }));
  check('at the last event the run line invites another: "Try another run", louder', invite.text === 'Try another run' && invite.invite && Number(invite.weight) >= 600, JSON.stringify(invite));
  await shot(`${REPLAY.shots}-last-1440.png`);
  await page.click('#step-back'); await settle();
  check('stepping back returns one event', (await text('#event-count')) === `event ${entries.length - 1} of ${entries.length}`);
  await page.click('#step-first'); await settle();
  check('the first-event button returns to the start', (await text('#event-count')) === `event 1 of ${entries.length}`);

  // 2b. the first trip's pick-up: Glassbox's guard, with the loading in
  await page.click('#step-forward'); await page.click('#step-forward'); await page.click('#step-forward'); await page.click('#step-forward'); await settle();
  const pickup = await text('#now-reasons');
  check('the pick-up is explained by its guard, with the loading Python\'s solve gave: loading-percent 101.7 ≥ pickup-percent 100',
    pickup.includes('Held: loading-percent 101.7 ≥ pickup-percent 100'), pickup);

  // 3. a lane keeps a machine; play advances
  await page.click('#lanes [data-device="oc-9"] .st-lane-hit');
  await settle();
  await page.click('#step-forward'); await settle();
  const kept = await machineState();
  check('a click on a lane keeps that device\'s machine while the events move on', kept.title?.startsWith('oc-9') && (await text('#machine-mode')).includes('Kept'), kept.title);
  await page.click('#lanes [data-device="oc-9"] .st-lane-hit');
  await settle();
  const before = await text('#event-count');
  await page.click('#play');
  await new Promise((r) => setTimeout(r, 2100));
  await page.click('#play');
  const after = await text('#event-count');
  check('play advances by itself, and pause stops it', before !== after, `${before} -> ${after}`);

  // 4. another outage, from the diagram, and another load factor
  await page.click('#step-first');
  await page.$eval('#diagram [data-branch="27"] .ge-hit', (el) => el.dispatchEvent(new MouseEvent('click', { bubbles: true })));
  await page.waitForFunction(() => document.querySelector('#story-title')?.textContent.startsWith('Line 27 out'));
  await settle();
  const r27 = pythonAnswer('out=27&lf=070&shedding=off&preset=defaults');
  check('a line clicked on the diagram becomes the outage: line 27 at 0.70, Python\'s run', (await text('#event-count')) === `event 1 of ${r27.timeline.entries.length}`, await text('#event-count'));
  check('... and the fragment names it', (await page.evaluate(() => location.hash)) === '#out=27&lf=070&shedding=off&preset=defaults', await page.evaluate(() => location.hash));
  await page.click('#change-run');
  await settle();
  const opened = await page.evaluate(() => ({ expanded: document.querySelector('#change-run').getAttribute('aria-expanded'), controls: ['#outage', '#lf-100', '#shedding-on', '#preset-no-reclose'].every((sel) => document.querySelector(`#chooser ${sel}`)) }));
  check('"Change run" opens the four choices under the bar', opened.expanded === 'true' && opened.controls, JSON.stringify(opened));
  await shot(`${REPLAY.shots}-chooser-1440.png`);
  await page.click('#lf-100');
  await page.waitForFunction(() => document.querySelector('#story-title')?.textContent.includes('1.00'));
  await page.waitForSelector('#lanes svg');
  await settle();
  const r27at1 = pythonAnswer('out=27&lf=100&shedding=off&preset=defaults');
  check('load factor 1.00 loads its own recording and gives Python\'s run for line 27',
    (await text('#event-count')) === `event 1 of ${r27at1.timeline.entries.length}` && asked.some((p) => p.endsWith('lf-100.json')), await text('#event-count'));
  await page.click('#step-last'); await settle();
  check('... ending as Python\'s does', (await text('#termination')).startsWith(`At ${seconds(r27at1.timeline.final.time)}`), await text('#termination'));
  const lanes = await page.$$eval('#lanes [data-device]', (els) => els.length);
  const movers = new Set(r27at1.timeline.entries.filter((e) => e.type === 'device-moved').map((e) => e.device));
  check('one lane per device that moves', lanes === movers.size, `${lanes} lanes, ${movers.size} devices`);
  check('... and choosing a run closes them again', (await page.$('#chooser')) === null && (await page.$eval('#change-run', (el) => el.getAttribute('aria-expanded'))) === 'false');
  await page.click('#change-run'); await settle();
  await page.click('#shedding-on'); await settle();
  await page.click('#change-run'); await settle();
  await page.click('#preset-three-recloses');
  await page.waitForFunction(() => location.hash.includes('three-recloses'));
  await settle();
  const r3 = pythonAnswer('out=27&lf=100&shedding=on&preset=three-recloses');
  check('shedding on and three recloses: Python\'s run', (await text('#event-count')) === `event 1 of ${r3.timeline.entries.length}`, await text('#event-count'));
  await shot(`${REPLAY.shots}-line27-1.00-1440.png`);

  // The replay badge: present from the first render, transparent, then
  // shown about a second later without moving anything; it links to pages
  // that exist; at 1440 and 390 it covers no control, tab or heading.
  for (const width of [1440, 390]) {
    const fresh = await newPage(browser);
    fresh.on('pageerror', (e) => errors.push(e.message));
    await fresh.setViewport({ width, height: 900 });
    await fresh.goto(`${site.url}${REPLAY.at}`);
    await fresh.waitForSelector('#replay-badge');
    const look = () => fresh.evaluate(() => {
      const b = document.querySelector('#replay-badge');
      const r = b.getBoundingClientRect();
      const t = document.querySelector('#story-title')?.getBoundingClientRect();
      return { opacity: +getComputedStyle(b).opacity, box: [r.left, r.top, r.width, r.height].map(Math.round), title: t ? Math.round(t.top) : null };
    });
    const early = await look();
    await new Promise((r) => setTimeout(r, 2500));
    const late = await look();
    const words = await fresh.$eval('#replay-badge', (el) => el.textContent.trim());
    const links = await fresh.$$eval('#replay-badge a', (as) => as.map((a) => a.href));
    const answers = await Promise.all(links.map(async (href) => (await fetch(href.split('#')[0])).status));
    const clashes = await fresh.evaluate(() => {
      const meet = (a, b) => a.left < b.right && b.left < a.right && a.top < b.bottom && b.top < a.bottom;
      const badge = document.querySelector('#replay-badge').getBoundingClientRect();
      return [...document.querySelectorAll('.ge-page-tab, .ge-masthead-name, #story-title, .st-controls button, .st-controls select, #step-forward, #play')]
        .filter((el) => meet(badge, el.getBoundingClientRect())).map((el) => el.id || el.className);
    });
    if (width === 1440) {
      check('the replay badge says, in one short statement, that this is a replay with no Python running, then links once, to how this works',
        words === `A replay: no ${REPLAY.language} is running here. How this works`, words);
      check('... its one link goes to #how on this same page, which is there',
        links.length === 1 && links[0] === `${site.url}${REPLAY.at}#how` && answers.every((st) => st === 200) && (await fresh.$('#how')) !== null, `${links.join(' ')} ${answers.join(' ')}`);
      check('... it is transparent at first and shown a moment later, in the same place, with nothing under it moved',
        early.opacity < 0.05 && late.opacity > 0.95 && same(early.box, late.box) && early.title === late.title, `${JSON.stringify(early)} then ${JSON.stringify(late)}`);
      const before = await fresh.$eval('#event-count', (el) => el.textContent);
      await fresh.click('#replay-badge a');
      await new Promise((r) => setTimeout(r, 400));
      const after = await fresh.evaluate(() => ({ how: Math.round(document.querySelector('#how').getBoundingClientRect().top), count: document.querySelector('#event-count').textContent, title: document.querySelector('#story-title').textContent }));
      check('... a click on it brings #how into view and leaves the run as it was',
        after.how >= -1 && after.how < 200 && after.count === before && after.title === 'Line 9 out · load factor 0.70 · shedding off · default settings', JSON.stringify(after));
      await fresh.goto('about:blank');
      await fresh.goto(`${site.url}${REPLAY.at}#how`, { waitUntil: 'networkidle0' });
      await fresh.waitForSelector('#lanes svg');
      await new Promise((r) => setTimeout(r, 400));
      const landed = await fresh.evaluate(() => ({ how: Math.round(document.querySelector('#how').getBoundingClientRect().top), title: document.querySelector('#story-title').textContent }));
      check('/stepper/#how (where /how/ sends) opens on the opening run, with #how in view',
        landed.title === 'Line 9 out · load factor 0.70 · shedding off · default settings' && landed.how >= -1 && landed.how < 200, JSON.stringify(landed));
      await fresh.goto(`${site.url}${REPLAY.at}`);
      await fresh.waitForSelector('#replay-badge');
      await new Promise((r) => setTimeout(r, 2500));
    }
    check(`... at ${width} px it covers no tab, heading or control`, clashes.length === 0 && late.box[2] > 0 && late.box[0] + late.box[2] <= width, clashes.join(' '));
    await fresh.screenshot({ path: path.join(SHOTS, `${REPLAY.shots}-badge-${width}.png`) });
    await fresh.close();
  }

  // 5c. The fragment and the keys. Following a link down the page keeps the
  // run in the address, so a reload opens on it; the page's keys step the
  // replay only while the replay is what is being read.
  {
    const p = await newPage(browser);
    p.on('pageerror', (e) => errors.push(e.message));
    await p.setViewport({ width: 1440, height: 900 });
    await p.goto(`${site.url}${REPLAY.at}#out=27&lf=070&shedding=off&preset=defaults`, { waitUntil: 'networkidle0' });
    await p.waitForSelector('#lanes svg');
    await p.waitForFunction(() => getComputedStyle(document.querySelector('#replay-badge')).opacity > 0.95);
    await p.click('#replay-badge a');
    await new Promise((r) => setTimeout(r, 400));
    const followed = await p.evaluate(() => ({ hash: location.hash, how: Math.round(document.querySelector('#how').getBoundingClientRect().top) }));
    check('following "How this works" brings #how into view and keeps the run in the address',
      followed.hash === '#out=27&lf=070&shedding=off&preset=defaults' && followed.how >= -1 && followed.how < 200, JSON.stringify(followed));
    const count = () => p.$eval('#event-count', (el) => el.textContent);
    const before = await count();
    const y0 = await p.evaluate(() => window.scrollY);
    await p.keyboard.press('ArrowRight');
    await p.keyboard.press('End');
    await new Promise((r) => setTimeout(r, 400));
    const y1 = await p.evaluate(() => window.scrollY);
    check('while #how is being read, the arrows and End are the browser\'s: the run does not step, and End scrolls', (await count()) === before && y1 > y0, `${before} -> ${await count()}, scroll ${y0} -> ${y1}`);
    await p.reload({ waitUntil: 'networkidle0' });
    await p.waitForSelector('#lanes svg');
    check('... and a reload opens on the same run', (await p.$eval('#story-title', (el) => el.textContent)).startsWith('Line 27 out'), await p.$eval('#story-title', (el) => el.textContent));
    await p.evaluate(() => window.scrollTo(0, 0));
    await new Promise((r) => setTimeout(r, 200));
    await p.keyboard.press('ArrowRight');
    await new Promise((r) => setTimeout(r, 200));
    check('... with the replay in view, the right arrow steps', (await count()).startsWith('event 2 of'), await count());
    await p.close();
  }

  // 5d. The opening panel's other ways, each in a browser with no storage.
  const coldPage = async (fragment = '', { hold = false, reduced = false, brokenStorage = false } = {}) => {
    const context = await browser.createBrowserContext();
    const p = await newPage(context);
    const pageErrors = [];
    p.on('pageerror', (e) => pageErrors.push(e.message));
    await p.setViewport({ width: 1440, height: 900 });
    if (reduced) await p.emulateMediaFeatures([{ name: 'prefers-reduced-motion', value: 'reduce' }]);
    if (brokenStorage) {
      await p.evaluateOnNewDocument(() => {
        Storage.prototype.getItem = () => { throw new Error('storage refused'); };
        Storage.prototype.setItem = () => { throw new Error('storage refused'); };
      });
    }
    let release = null;
    if (hold) {
      await p.setRequestInterception(true);
      const held = new Promise((r) => { release = r; });
      p.on('request', (req) => {
        if (req.url().endsWith('/data/lf-070.json')) held.then(() => req.continue());
        else req.continue();
      });
    }
    await p.goto(`${site.url}${REPLAY.at}${fragment}`, { waitUntil: 'domcontentloaded' });
    await p.waitForSelector('#about-panel');
    return { p, context, pageErrors, release };
  };
  const isOpen = (p) => p.$eval('#about-panel', (d) => d.open);
  {
    const { p, context, release } = await coldPage('', { hold: true });
    await p.waitForSelector('#about-panel[open]');
    const waiting = await p.evaluate(() => ({
      loading: document.querySelector('#about-loading')?.textContent ?? null,
      pulse: document.querySelector('#about-loading') ? getComputedStyle(document.querySelector('#about-loading')).animationName : null,
      start: document.querySelector('#about-start') !== null,
      role: document.querySelector('#about-loading')?.getAttribute('role') ?? null,
    }));
    check('while the replay loads the panel says so, pulsing, as a status, and offers no Start',
      waiting.loading === 'Loading the replay…' && waiting.pulse === 'st-pulse' && !waiting.start && waiting.role === 'status', JSON.stringify(waiting));
    await p.screenshot({ path: path.join(SHOTS, `${REPLAY.shots}-panel-loading-1440.png`) });
    await p.click('#about-close');
    check('its × closes it at any time, even while loading', !(await isOpen(p)));
    release();
    await p.waitForSelector('#lanes svg');
    check('... and the replay comes in behind it, at its first event', (await p.$eval('#event-count', (el) => el.textContent)).startsWith('event 1 of'));
    await p.click('#about-open');
    const reopened = await p.evaluate(() => ({ open: document.querySelector('#about-panel').open, modal: document.querySelector('#about-panel').matches(':modal'), inside: document.querySelector('#about-panel').contains(document.activeElement), start: document.querySelector('#about-start') !== null }));
    check('the masthead\'s About opens it again, modal, focus inside, with Start', reopened.open && reopened.modal && reopened.inside && reopened.start, JSON.stringify(reopened));
    await p.keyboard.press('Escape');
    check('Escape closes it', !(await isOpen(p)));
    await p.click('#about-open');
    await p.mouse.click(20, 880);
    check('a click outside it closes it', !(await isOpen(p)));
    await p.reload({ waitUntil: 'networkidle0' });
    await p.waitForSelector('#lanes svg');
    check('once dismissed, a later visit in the same browser does not show it', !(await isOpen(p)));
    await context.close();
  }
  {
    const { p, context, release } = await coldPage('', { hold: true, reduced: true });
    await p.waitForSelector('#about-panel[open]');
    const pulse = await p.$eval('#about-loading', (el) => getComputedStyle(el).animationName);
    check('with reduced motion "Loading the replay…" does not pulse', pulse === 'none', pulse);
    release();
    await context.close();
  }
  {
    const { p, context } = await coldPage('');
    await p.waitForSelector('#about-start');
    await new Promise((r) => setTimeout(r, 200));
    await p.keyboard.press('Enter');
    await new Promise((r) => setTimeout(r, 200));
    const k = await p.evaluate(() => ({ open: document.querySelector('#about-panel').open, focus: document.activeElement?.id, visible: document.activeElement?.matches(':focus-visible') }));
    check('Start from the keyboard closes the panel and puts a visible focus on the next-event button', !k.open && k.focus === 'step-forward' && k.visible, JSON.stringify(k));
    await context.close();
  }
  for (const fragment of ['#out=27&lf=100&shedding=off&preset=defaults', '#how']) {
    const { p, context } = await coldPage(fragment);
    await p.waitForSelector('#lanes svg');
    await new Promise((r) => setTimeout(r, 300));
    check(`a link that names ${fragment === '#how' ? 'a part of the page (#how)' : 'a run'} goes straight to it, with no panel, even on a first visit`, !(await isOpen(p)));
    await context.close();
  }
  {
    const { p, context, pageErrors } = await coldPage('', { brokenStorage: true });
    await p.waitForSelector('#about-start');
    await p.click('#about-start');
    await new Promise((r) => setTimeout(r, 200));
    await p.click('#step-forward');
    await new Promise((r) => setTimeout(r, 200));
    check('where storage refuses, the panel still shows and closes and the replay works, with no error',
      !(await isOpen(p)) && (await p.$eval('#event-count', (el) => el.textContent)).startsWith('event 2 of') && pageErrors.length === 0, pageErrors.join(' | '));
    await context.close();
  }

  // 5. not recorded
  // A fragment alone does not reload a page: leave it first.
  const open = async (fragment) => {
    await page.goto('about:blank');
    await page.goto(`${site.url}${REPLAY.at}${fragment}`, { waitUntil: 'networkidle0' });
  };
  await open('#out=9,35&lf=070&shedding=off&preset=defaults');
  await page.waitForSelector('#not-recorded');
  const why = await text('#not-recorded');
  check('two lines out was not recorded, and the page says so, the power flow it needed, and points at the Lab',
    why.includes('This state was not recorded') && why.includes('line 9, 35 out') && why.includes('Lab') && why.includes('real solver') && why.includes(`only from ${REPLAY.solvers} recorded power flows`), why);
  await shot(`${REPLAY.shots}-not-recorded-1440.png`);
  await open('#out=9&lf=075&shedding=off&preset=defaults');
  await page.waitForSelector('#not-recorded');
  check('an unrecorded load factor says so', (await text('#not-recorded-why')).includes('Load factor 0.75 was not recorded'), await text('#not-recorded-why'));
  await page.click('#back-to-opening-absent');
  await page.waitForSelector('#lanes svg');
  check('... and goes back to the opening run', (await text('#story-title')) === 'Line 9 out · load factor 0.70 · shedding off · default settings');

  // 7. the machine drawing reads, at 1440 (the viewport a film is made at)
  await page.setViewport({ width: 1440, height: 900 });
  await settle(); await settle();
  // After the panel, a laptop's first screen is the chooser, the bar, the
  // network whole and the machine whole beside it; the list is below.
  const fold = async () => ({
    headline: await bottomOf('#now-headline'),
    totals: await bottomOf('#moment-totals'),
    bar: await bottomOf('#transport'),
    network: await bottomOf('#diagram svg'),
    machine: await bottomOf('#machine'),
    machineNow: await bottomOf('#machine-now'),
  });
  const openingFold = await fold();
  check('at 1440x900 the opening shows the transport bar, the whole network and the whole machine without scrolling',
    openingFold.bar <= 900 && openingFold.headline <= 900 && openingFold.network <= 900 && openingFold.machineNow <= 900, JSON.stringify(openingFold));
  const filled = await page.evaluate(() => ({ drawing: Math.round(document.querySelector('#diagram svg').getBoundingClientRect().width), column: Math.round(document.querySelector('#network').getBoundingClientRect().width) }));
  check('... the network fills its column (at least 95 % of its width), with no empty band before the machine', filled.drawing >= 0.95 * filled.column, JSON.stringify(filled));
  const sizes = await page.evaluate(() => {
    const d = document.querySelector('#diagram svg').getBoundingClientRect();
    const m = document.querySelector('#machine svg').getBoundingClientRect();
    return { network: Math.round(d.width * d.height), machine: Math.round(m.width * m.height) };
  });
  check('... the network is the large picture: more than twice the machine\'s area', sizes.network > 2 * sizes.machine, JSON.stringify(sizes));
  check('... the machine drawn at its own size, never scaled', await page.$eval('#machine svg', (el) => Math.abs(el.getBoundingClientRect().width - el.viewBox.baseVal.width) < 0.5));
  check('... its key and how it is drawn are folded away under it', await page.$eval('#machine-more', (el) => el.tagName === 'DETAILS' && !el.open && el.contains(document.querySelector('#machine-key')) && el.contains(document.querySelector('#machine-caption'))));
  await page.$eval('#machine-more summary', (el) => el.click());
  await settle(); await settle();
  const keyed = await page.$$eval('#machine-key [data-key]', (els) => els.map((e) => e.getAttribute('data-key')));
  check('opened, the key names every mark: the state it is in, the move taken, a deadline running, a deadline, an event, the disturbance, a final state',
    same(keyed, ['current', 'taken', 'running', 'deadline', 'event', 'disturbance', 'final']), keyed.join(' '));
  await page.$eval('#machine-more summary', (el) => el.click());
  await settle();
  const story1440 = await machineAtEveryEvent(entries.length);
  check(`every event of the opening story at 1440: edge labels at least 12 px, state names at least 14, no label touching a label, a state or an edge, and the machine's box never scrolls`,
    story1440.failed.length === 0, story1440.failed.length ? story1440.failed.slice(0, 4).join('; ') : `labels ${story1440.edgeLabel.toFixed(1)} px, names ${story1440.stateName.toFixed(1)} px`);
  await page.click('#step-first');
  for (let k = 0; k < 6; k++) await page.click('#step-forward');
  await settle();
  const midFold = await fold();
  check('... and at event 7 the bar, the network and the machine are still in the first 900 px',
    midFold.bar <= 900 && midFold.headline <= 900 && midFold.network <= 900 && midFold.machineNow <= 900, JSON.stringify(midFold));
  await shot(`${REPLAY.shots}-mid-1440.png`);

  await open('#out=27&lf=100&shedding=off&preset=defaults');
  await page.waitForSelector('#machine svg');
  const busyCount = pythonAnswer('out=27&lf=100&shedding=off&preset=defaults').timeline.entries.length;
  const busy1440 = await machineAtEveryEvent(busyCount);
  check(`every event of the busy run (line 27 out at 1.00, ${busyCount} events) at 1440: the same`,
    busy1440.failed.length === 0, busy1440.failed.slice(0, 4).join('; '));
  await page.click('#step-first');
  for (let k = 0; k < 3; k++) await page.click('#step-forward');
  await settle();
  const busyFold = await fold();
  const busyStuck = await page.evaluate(() => {
    const side = document.querySelector('.st-side').getBoundingClientRect();
    const top = parseFloat(getComputedStyle(document.querySelector('.st-side')).top);
    return { height: Math.round(side.height), top: Math.round(top) };
  });
  check('... in a busy run the network and the machine are still in the first 900 px, and the machine, stuck beside the list, fits under the bar',
    busyFold.network <= 900 && busyFold.machineNow <= 900 && busyStuck.top + busyStuck.height <= 900, `${JSON.stringify(busyFold)} ${JSON.stringify(busyStuck)}`);
  await shot(`${REPLAY.shots}-busy-1440.png`);
  await open('#out=27&lf=100&shedding=on&preset=defaults');
  await page.waitForSelector('#machine svg');
  const shedCount = pythonAnswer('out=27&lf=100&shedding=on&preset=defaults').timeline.entries.length;
  const shed1440 = await machineAtEveryEvent(shedCount);
  check(`... and with shedding on (${shedCount} events), both machines: the same`,
    shed1440.failed.length === 0 && same(shed1440.machines, ['overcurrent-relay', 'under-voltage-shedding']), shed1440.failed.slice(0, 4).join('; ') || shed1440.machines.join(' '));

  // 6. narrow, and the directory on its own
  await open('');
  await page.waitForSelector('#machine svg');
  await page.setViewport({ width: 390, height: 900 });
  await settle(); await settle();
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth);
  check('at 390 px nothing runs off the side', overflow <= 0, `${overflow} px`);
  await shot(`${REPLAY.shots}-opening-390.png`);
  check('at 390 px the machine is drawn top to bottom', await page.$eval('#machine svg', (el) => el.getAttribute('data-direction') === 'top-to-bottom'));
  const story390 = await machineAtEveryEvent(entries.length);
  check('every event of the opening story at 390: edge labels at least 12 px, state names at least 14, no label touching a label, a state or an edge',
    story390.failed.length === 0, story390.failed.slice(0, 4).join('; '));
  const hidden = [];
  await page.click('#step-first'); await settle();
  for (let k = 0; k < entries.length; k++) {
    if (k > 0) { await page.click('#step-forward'); await settle(); }
    const inView = await page.evaluate(() => {
      const pill = document.querySelector('#machine [data-current] rect');
      if (!pill) return true;
      const p = pill.getBoundingClientRect();
      const b = document.querySelector('#machine').getBoundingClientRect();
      return p.left >= b.left - 0.5 && p.right <= b.right + 0.5;
    });
    if (!inView) hidden.push(k + 1);
  }
  check('... and at every event the state the machine is in is in view in its box', hidden.length === 0, `hidden at ${hidden.join(', ')}`);
  await page.click('#step-first');
  for (let k = 0; k < 6; k++) await page.click('#step-forward');
  await settle();
  await shot(`${REPLAY.shots}-mid-390.png`);
  await open('#out=27&lf=100&shedding=off&preset=defaults');
  await page.waitForSelector('#machine svg');
  const busy390 = await machineAtEveryEvent(busyCount);
  check(`every event of the busy run at 390: the same`, busy390.failed.length === 0, busy390.failed.slice(0, 4).join('; '));
  await page.click('#step-first');
  for (let k = 0; k < 3; k++) await page.click('#step-forward');
  await settle();
  await shot(`${REPLAY.shots}-busy-390.png`);
  await page.setViewport({ width: 1440, height: 1000 });

  if (alone) {
    const lone = await newPage(browser);
    const loneErrors = [];
    lone.on('pageerror', (e) => loneErrors.push(e.message));
    await lone.goto(`${alone.url}/`, { waitUntil: 'networkidle0' });
    await lone.waitForSelector('#lanes svg', { timeout: 10000 });
    check('the stepper\'s directory served on its own works', loneErrors.length === 0 && (await lone.$eval('#event-count', (el) => el.textContent)) === `event 1 of ${entries.length}`, loneErrors.join(' | '));
  } else {
    // The header's links, which are relative: from two directories down they
    // must still reach the site's own pages, and the Relays tab this page.
    const tabs = await page.$$eval('.ge-masthead-name, .ge-page-tab', (as) => as.map((a) => new URL(a.href).pathname));
    check('the header\'s links reach the overview, this replay and the Lab from two directories down',
      same(tabs, ['/', '/', REPLAY.at, '/lab/']), tabs.join(' '));
    const taken = [...new Set(asked.filter((p) => /bundle\.js$|ge\.css$/.test(p)))].sort();
    check('the page\'s code and stylesheet are the Python replay\'s own files', same(taken, ['/stepper/bundle.js', '/stepper/ge.css']), taken.join(' '));
    check('its recordings and machine files are its own', asked.filter((p) => p.includes('/data/')).every((p) => p.startsWith(`${REPLAY.at}data/`)) && asked.some((p) => p.startsWith(`${REPLAY.at}data/machines/`)), [...new Set(asked.filter((p) => p.includes('/data/')))].slice(0, 4).join(' '));
  }

  check('no browser errors', errors.length === 0, errors.join(' | '));
} catch (err) {
  console.log(`FAIL  ${err.message}`);
  failures += 1;
} finally {
  await browser?.close();
  for (const child of servers) child.kill('SIGTERM');
}

console.log(failures === 0 ? '\nstepper page check: all passed' : `\nstepper page check: ${failures} failed`);
process.exit(failures === 0 ? 0 : 1);
