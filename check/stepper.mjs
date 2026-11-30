// The Stepper, checked in a headless browser, served by a plain static file
// server with no API behind it.
//
//   node check/stepper.mjs          (after `make`; or `make check-stepper`)
//
// Serves columns/web/public with `python3 -m http.server` on a spare port,
// so there is no /api and no serve.mjs, and drives /stepper/ as a visitor
// would. The run the page shows is compared with the answer the API gave on
// Python against pandapower for the same request (build/stepper-expected,
// written by check/record_stepper.py), not with anything the page computes:
//
//   0. the page opens on line 9 out at 0.70, shedding off, defaults, at its
//      first event, says what is running in the browser and what was
//      recorded, and fetches nothing under /api;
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
//   6. nothing is clipped sideways at 390 px; no browser errors; the
//      stepper's directory works served on its own.
//
// Screenshots go to build/page-screenshots/ (gitignored).

import { spawn } from 'node:child_process';
import { createServer } from 'node:net';
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { fileURLToPath } from 'node:url';
import puppeteer from 'puppeteer-core';

const ROOT = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const PUBLIC = path.join(ROOT, 'columns/web/public');
const SHOTS = path.join(ROOT, 'build', 'page-screenshots');
const EXPECTED = path.join(ROOT, 'build', 'stepper-expected');
const CHROME = process.env.CHROME
  ?? ['/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', '/usr/bin/chromium', '/usr/bin/google-chrome']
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
  const alone = await staticServer(path.join(PUBLIC, 'stepper'));
  servers.push(alone.child);
  console.log(`checking ${site.url}/stepper/ (python3 -m http.server, no API)`);
  fs.mkdirSync(SHOTS, { recursive: true });

  browser = await puppeteer.launch({ executablePath: CHROME, headless: true });
  const page = await browser.newPage();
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
    taken: [...document.querySelectorAll('#machine [data-taken]')].map((e) => `${e.getAttribute('data-from')}>${e.getAttribute('data-to')}`),
    pending: document.querySelector('#machine [data-pending] text')?.textContent ?? null,
    title: document.querySelector('#machine-title')?.textContent ?? null,
  }));

  // 0. the opening
  await page.goto(`${site.url}/stepper/`, { waitUntil: 'networkidle0' });
  await page.waitForSelector('#lanes svg');
  const opening = pythonAnswer('out=9&lf=070&shedding=off&preset=defaults');
  const entries = opening.timeline.entries;
  check('the page opens on line 9 out at 0.70, shedding off', (await text('#story-title')) === 'Line 9 out at load factor 0.70, shedding off', await text('#story-title'));
  check('... with the relays at their defaults', await page.$eval('#preset-defaults', (el) => el.getAttribute('aria-pressed') === 'true'));
  check('... at its first event, of as many as Python\'s run has', (await text('#event-count')) === `event 1 of ${entries.length}`, await text('#event-count'));
  const claim = await text('#claim');
  check('it says the relays run in the browser, from the same machine files and simulation, and that only the power flows were recorded',
    claim.includes('running in your browser') && claim.includes('same machine files') && claim.includes('PureScript simulation') && claim.includes('Only pandapower\'s power-flow answers were recorded'), claim);
  check('it fetched nothing under /api, and the recording for 0.70 only',
    !asked.some((p) => p.startsWith('/api')) && asked.filter((p) => /\/data\/lf-/.test(p)).every((p) => p.endsWith('lf-070.json')), asked.filter((p) => p.includes('data')).join(' '));
  check('the run on the page is Python\'s: how it ends', (await text('#termination')).startsWith('At 9.000 s every device is at rest'), await text('#termination'));
  await shot('stepper-opening-1440.png');

  // 1. step through the whole run
  const mismatches = [];
  let tripText = null;
  let pendingSeen = null;
  for (let k = 0; k < entries.length; k++) {
    if (k > 0) { await page.click('#step-forward'); await settle(); }
    const e = entries[k];
    const clock = await text('#clock');
    if (clock !== seconds(e.time)) mismatches.push(`event ${k + 1}: clock ${clock}, want ${seconds(e.time)}`);
    if ((await text('#event-count')) !== `event ${k + 1} of ${entries.length}`) mismatches.push(`event ${k + 1}: count ${await text('#event-count')}`);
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
      }
    }
    if (k === 6) await shot('stepper-mid-1440.png');
  }
  check(`at each of the ${entries.length} events the clock, the count, the list and the machine view are the timeline's`, mismatches.length === 0, mismatches.slice(0, 4).join('; '));
  const moves = entries.filter((e) => e.type === 'device-moved' && e.device === 'oc-39').map((e) => [e.time, e.to]);
  check('the story: oc-39 picks up at 0 s, trips at 2.0 s, recloses at 7.0 s, picks up, and locks out at 9.0 s',
    same(moves, [[0, 'picked-up'], [2000, 'tripped'], [7000, 'reclosing'], [7000, 'picked-up'], [9000, 'locked-out']]), JSON.stringify(moves));
  check('... and bus 7 is lost', same(opening.timeline.final.deenergisedBuses, [7]));
  check('at the end the drawing has line 39 locked out', (await page.$eval('#diagram [data-branch="39"]', (el) => el.getAttribute('data-tag'))).startsWith('Locked out'));
  check('the trip is explained: the trip delay ran out, set at 0.000 s, 2.000 s long; the guard held with its values; the breaker opens; the dead time is pending',
    tripText !== null && tripText.includes('The trip delay ran out') && tripText.includes('set at 0.000 s') && tripText.includes('2.000 s long')
      && tripText.includes('Held: reclose-attempts-used 0 < reclose-attempts 1') && tripText.includes('open the breaker') && tripText.includes('at 7.000 s'), tripText);
  check('the machine drawing labels the pending deadline with its due time', pendingSeen?.includes('due 7.000 s'), pendingSeen);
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
  await page.click('#shedding-on'); await settle();
  await page.click('#preset-three-recloses');
  await page.waitForFunction(() => location.hash.includes('three-recloses'));
  await settle();
  const r3 = pythonAnswer('out=27&lf=100&shedding=on&preset=three-recloses');
  check('shedding on and three recloses: Python\'s run', (await text('#event-count')) === `event 1 of ${r3.timeline.entries.length}`, await text('#event-count'));
  await shot('stepper-line27-1.00-1440.png');

  // 5. not recorded
  // A fragment alone does not reload a page: leave it first.
  const open = async (fragment) => {
    await page.goto('about:blank');
    await page.goto(`${site.url}/stepper/${fragment}`, { waitUntil: 'networkidle0' });
  };
  await open('#out=9,35&lf=070&shedding=off&preset=defaults');
  await page.waitForSelector('#not-recorded');
  const why = await text('#not-recorded');
  check('two lines out was not recorded, and the page says so, the power flow it needed, and points at the Lab',
    why.includes('This state was not recorded') && why.includes('line 9, 35 out') && why.includes('Lab') && why.includes('real solver'), why);
  await shot('stepper-not-recorded-1440.png');
  await open('#out=9&lf=075&shedding=off&preset=defaults');
  await page.waitForSelector('#not-recorded');
  check('an unrecorded load factor says so', (await text('#not-recorded-why')).includes('Load factor 0.75 was not recorded'), await text('#not-recorded-why'));
  await page.click('#back-to-opening-absent');
  await page.waitForSelector('#lanes svg');
  check('... and goes back to the opening run', (await text('#story-title')) === 'Line 9 out at load factor 0.70, shedding off');

  // 6. narrow, and the directory on its own
  await page.setViewport({ width: 390, height: 900 });
  await settle(); await settle();
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth);
  check('at 390 px nothing runs off the side', overflow <= 0, `${overflow} px`);
  await shot('stepper-opening-390.png');
  for (let k = 0; k < 6; k++) await page.click('#step-forward');
  await settle();
  await shot('stepper-mid-390.png');
  await page.setViewport({ width: 1440, height: 1000 });

  const lone = await browser.newPage();
  const loneErrors = [];
  lone.on('pageerror', (e) => loneErrors.push(e.message));
  await lone.goto(`${alone.url}/`, { waitUntil: 'networkidle0' });
  await lone.waitForSelector('#lanes svg', { timeout: 10000 });
  check('the stepper\'s directory served on its own works', loneErrors.length === 0 && (await lone.$eval('#event-count', (el) => el.textContent)) === `event 1 of ${entries.length}`, loneErrors.join(' | '));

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
