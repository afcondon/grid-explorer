// The page, checked in a headless browser against a real API.
//
//   node check/page.mjs          (after `make`; or `make check-page`)
//   PAGE_URL=http://127.0.0.1:3144 node check/page.mjs    (a page already served)
//
// Starts the API and the page server on spare ports (unless PAGE_URL is
// set), drives the page the way a visitor would, and fails on anything that
// is not so:
//
//   1. the network is drawn: 30 buses and 41 lines, the load at 0.7;
//   2. every bus is inside the diagram's box, and the diagram inside the
//      window, at four window sizes; the legend is below the network, not on it;
//   3. the figures the README quotes for N-1 at 0.7: 2 critical, 5 warning,
//      34 safe; line 33 cuts off bus 25 and its 2.45 MW; line 9 puts line 39
//      at 101.7 %; line 15 strands 25.90 MW at bus 12; line 39's worst case
//      under N-1 is 101.7 %, with line 9 out;
//   4. voltage is drawn as it varies: the buses do not all have one fill;
//   5. pointing links both ways: an outage in the list marks its line and
//      what it affects on the diagram; a line on the diagram marks its row;
//      a bus marks the outages that cut it off;
//   6. a protection run (line 9 out, no shedding) scrubs: at every event the
//      drawn breakers, dead buses, dead lines and the clock are what the
//      run's own timeline says at that event, and the relay on line 39 is
//      seen picked up, then tripped, then locked out;
//   7. a new operating point redraws and drops answers for the old one:
//      1.0 gives 189.20 MW and N-1 12 / 8 / 21;
//   8. the browser logged no error.
//
// Screenshots go to build/page-screenshots/ (gitignored). Uses the Chrome
// that is installed; set CHROME to point at another.

import { spawn } from 'node:child_process';
import { createServer } from 'node:net';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import puppeteer from 'puppeteer-core';

const ROOT = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const SHOTS = path.join(ROOT, 'build', 'page-screenshots');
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

const waitFor = async (url, what) => {
  for (let i = 0; i < 120; i++) {
    try { if ((await fetch(url)).ok) return; } catch { /* not yet */ }
    await new Promise((r) => setTimeout(r, 250));
  }
  throw new Error(`${what} did not answer at ${url} within 30 s`);
};

const served = process.env.PAGE_URL?.replace(/\/$/, '');
const apiPort = served ? null : await sparePort();
const webPort = served ? null : await sparePort();
const pageUrl = served ?? `http://127.0.0.1:${webPort}`;
const children = served ? [] : [
  spawn(path.join(ROOT, '.venv/bin/python'), ['columns/python/output-py'],
    { cwd: ROOT, env: { ...process.env, GE_API_PORT: String(apiPort) }, stdio: 'ignore' }),
  spawn('node', ['serve.mjs'],
    { cwd: ROOT, env: { ...process.env, GE_WEB_PORT: String(webPort), GE_WEB_HOST: '127.0.0.1', GE_API_PORT: String(apiPort) }, stdio: 'ignore' }),
];
let browser;
const stop = async () => {
  await browser?.close();
  for (const child of children) child.kill('SIGTERM');
};

let failures = 0;
const check = (name, ok, detail = '') => {
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${detail ? `  (${detail})` : ''}`);
  if (!ok) failures += 1;
};

// The state a run's timeline gives just after entry k: what the page must
// draw. Written from devices/README.md, "Semantics", not from the page.
const stateAt = (timeline, k) => {
  const open = new Set();
  let frame = null;
  let time = 0;
  for (const entry of timeline.entries.slice(0, k + 1)) {
    time = entry.time;
    if (entry.type === 'branch-opened') open.add(entry.branch);
    if (entry.type === 'branch-closed') open.delete(entry.branch);
    if (entry.type === 'power-flow-solved') frame = timeline.frames.find((f) => f.index === entry.frame);
  }
  const deadBuses = new Set((frame?.buses ?? []).filter((b) => !b.energised).map((b) => b.bus));
  const deadBranches = new Set((frame?.branches ?? []).filter((b) => !b.energised && !open.has(b.branch)).map((b) => b.branch));
  return { open, deadBuses, deadBranches, time, frame };
};

try {
  if (!served) await waitFor(`http://127.0.0.1:${apiPort}/`, 'the API');
  await waitFor(`${pageUrl}/`, 'the page server');
  console.log(`checking ${pageUrl}`);
  fs.mkdirSync(SHOTS, { recursive: true });

  browser = await puppeteer.launch({ executablePath: CHROME, headless: true });
  const page = await browser.newPage();
  await page.setViewport({ width: 1440, height: 1000 });
  const errors = [];
  page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
  page.on('pageerror', (e) => errors.push(String(e)));
  // The protection answer as the page received it, whichever source it came from.
  let protectionAnswer = null;
  page.on('response', async (r) => {
    if (/fixtures\/protection\/|\/api\/protection/.test(r.url()) && r.ok()) {
      try { protectionAnswer = JSON.parse(await r.text()); } catch { /* not JSON */ }
    }
  });

  const text = (sel) => page.$eval(sel, (el) => el.textContent.trim());
  const count = (sel) => page.$$eval(sel, (els) => els.length);
  const attr = (sel, name) => page.$eval(sel, (el, n) => el.getAttribute(n), name);
  const until = (fn, ...args) => page.waitForFunction(fn, { timeout: 30000 }, ...args);
  const shot = (name) => page.screenshot({ path: path.join(SHOTS, name), fullPage: true });
  const hover = async (sel) => { await page.hover(sel); await new Promise((r) => setTimeout(r, 50)); };

  // 1. the network is drawn
  await page.goto(`${pageUrl}/`);
  await until(() => document.querySelector('#contingency-summary') || document.querySelector('#error-message'));
  const loadError = await page.$('#error-message');
  check('the page loads, with N-1', !loadError, loadError ? await text('#error-message') : '');
  if (loadError) throw new Error('the page stopped at its error screen');
  check('30 buses drawn', (await count('#diagram [data-bus]')) === 30);
  check('41 lines drawn', (await count('#diagram [data-branch]')) === 41);
  check('the model is said in one sentence', (await text('#model-sentence')).includes('steady-state power flow'));
  const loadAt07 = await text('#total-load');
  check('total load at 0.7 is 132.44 MW', loadAt07 === '132.44 MW', loadAt07);
  await shot('analysis-1440.png');

  // 2. nothing clipped, the legend off the network
  for (const [width, height] of [[1024, 768], [1280, 800], [1440, 900], [1920, 1080]]) {
    await page.setViewport({ width, height });
    await new Promise((r) => setTimeout(r, 100));
    const geometry = await page.evaluate(() => {
      const svg = document.querySelector('#diagram svg').getBoundingClientRect();
      const legend = document.querySelector('#legend svg').getBoundingClientRect();
      const outside = [...document.querySelectorAll('#diagram [data-bus]')].filter((g) => {
        const r = g.getBoundingClientRect();
        return r.left < svg.left - 0.5 || r.right > svg.right + 0.5 || r.top < svg.top - 0.5 || r.bottom > svg.bottom + 0.5;
      }).map((g) => g.getAttribute('data-bus'));
      return { outside, svgRight: svg.right, svgLeft: svg.left, svgBottom: svg.bottom, legendTop: legend.top, pageWidth: document.documentElement.clientWidth, scrollWidth: document.documentElement.scrollWidth };
    });
    check(`${width}x${height}: every bus inside the diagram's box`, geometry.outside.length === 0, geometry.outside.join(' '));
    check(`${width}x${height}: the diagram inside the window, no sideways scroll`,
      geometry.svgLeft >= 0 && geometry.svgRight <= geometry.pageWidth && geometry.scrollWidth <= geometry.pageWidth,
      `svg ${geometry.svgLeft.toFixed(0)}..${geometry.svgRight.toFixed(0)}, window ${geometry.pageWidth}, content ${geometry.scrollWidth}`);
    check(`${width}x${height}: the legend is below the network`, geometry.legendTop >= geometry.svgBottom - 0.5,
      `legend top ${geometry.legendTop.toFixed(0)}, diagram bottom ${geometry.svgBottom.toFixed(0)}`);
    await shot(`analysis-${width}.png`);
  }
  await page.setViewport({ width: 1440, height: 1000 });

  // 3. the README's figures for N-1 at 0.7
  const counts = await page.$$eval('#contingency-summary [data-count]', (els) =>
    Object.fromEntries(els.map((e) => [e.getAttribute('data-count'), Number(e.querySelector('strong').textContent)])));
  check('N-1 at 0.7: 2 critical, 5 warning, 34 safe',
    counts.critical === 2 && counts.warning === 5 && counts.safe === 34, JSON.stringify(counts));
  check('41 outages listed', (await count('#outages [data-outage]')) === 41);
  const critical = await page.$$eval('#outages [data-severity="critical"]', (els) => els.map((e) => e.getAttribute('data-outage')));
  check('the critical outages are lines 33 and 9, listed first',
    critical.join(',') === '33,9' && (await attr('#outages li:nth-child(1)', 'data-outage')) === '33'
      && (await attr('#outages li:nth-child(2)', 'data-outage')) === '9', critical.join(','));
  const reasons = async (id) => text(`#outages [data-outage="${id}"] .ge-outage-reasons`);
  const r33 = await reasons(33);
  check('line 33 out cuts off bus 25 and its 2.45 MW', r33.includes('bus 25') && r33.includes('2.45 MW'), r33);
  const r9 = await reasons(9);
  check('line 9 out puts line 39 at 101.7 %', r9.includes('ine 39 to 101.7 %'), r9);
  const r15 = await reasons(15);
  check('line 15 out strands 25.90 MW of generation at bus 12, a warning',
    r15.includes('bus 12') && r15.includes('25.90 MW of generation')
      && (await attr('#outages [data-outage="15"]', 'data-severity')) === 'warning', r15);
  await page.click('#colour-n1');
  check("line 39 is coloured by its worst case under N-1, 101.7 %",
    (await attr('#diagram [data-branch="39"]', 'data-loading')) === '101.7');
  await hover('#diagram [data-branch="39"] .ge-hit');
  const read39 = await text('#readout');
  check("the readout gives line 39's worst case and its cause",
    read39.includes('Under N-1 at most 101.7 %, with line 9 out'), read39);
  await page.click('#colour-now');
  check('line 39 coloured by its loading now, 18.9 %', (await attr('#diagram [data-branch="39"]', 'data-loading')) === '18.9');
  await page.click('#colour-n1');

  // 4. voltage varies on the drawing
  const fills = await page.$$eval('#diagram [data-bus] .ge-busbar', (els) => new Set(els.map((e) => e.getAttribute('fill'))).size);
  check('bus fills vary with voltage (more than 5 distinct)', fills > 5, `${fills} distinct fills`);

  // 5. linked both ways
  await page.mouse.move(5, 5);
  await hover('#outages [data-outage="33"]');
  check('pointing at outage 33 in the list focuses line 33 on the diagram',
    (await attr('#diagram [data-branch="33"]', 'data-emphasis')) === 'focused');
  check('... and marks bus 25, which it cuts off',
    (await attr('#diagram [data-bus="25"]', 'data-emphasis')) === 'affected');
  check('... and fades the lines it does not involve',
    (await attr('#diagram [data-branch="0"]', 'data-emphasis')) === 'dimmed');
  await hover('#outages [data-outage="9"]');
  check('pointing at outage 9 marks line 39, which it overloads',
    (await attr('#diagram [data-branch="39"]', 'data-emphasis')) === 'affected');
  await shot('linked-from-list.png');
  await page.mouse.move(5, 5);
  await hover('#diagram [data-branch="9"] .ge-hit');
  check('pointing at line 9 on the diagram marks its row in the list',
    (await page.$eval('#outages [data-outage="9"]', (el) => el.classList.contains('is-focused'))));
  await hover('#diagram [data-bus="25"] .ge-busbar');
  check('pointing at bus 25 marks outage 33, which cuts it off',
    (await page.$eval('#outages [data-outage="33"]', (el) => el.classList.contains('is-affected'))));
  await shot('linked-from-diagram.png');
  await page.click('#diagram [data-branch="9"] .ge-hit');
  await page.mouse.move(5, 5);
  check('clicking line 9 keeps it selected after the pointer leaves',
    (await attr('#diagram [data-branch="9"]', 'data-emphasis')) === 'focused'
      && (await page.$eval('#outages [data-outage="9"]', (el) => el.classList.contains('is-selected'))));

  // 6. a protection run, scrubbed
  await page.click('#view-protection');
  await until(() => document.querySelector('#protection-branch'));
  check('the line clicked is the line the run takes out', (await page.$eval('#protection-branch', (el) => el.value)) === '9');
  await page.click('#run-protection');
  await until(() => document.querySelector('#scrubber') || document.querySelector('#run-error'));
  const runError = await page.$('#run-error');
  check('the protection run for line 9 loads', !runError, runError ? await text('#run-error') : '');
  if (!runError) {
    const timeline = protectionAnswer?.data?.timeline;
    check('the page received a timeline', Array.isArray(timeline?.entries) && timeline.entries.length > 0);
    const entries = timeline.entries.length;
    check('the scrubber spans every event', (await attr('#scrubber', 'max')) === String(entries - 1),
      `${await attr('#scrubber', 'max')} vs ${entries - 1}`);
    const tags39 = [];
    let mismatches = [];
    for (let k = 0; k < entries; k++) {
      await page.$eval('#scrubber', (el, v) => { el.value = String(v); el.dispatchEvent(new Event('input', { bubbles: true })); }, k);
      await until((v) => document.querySelector('#moment-entry')?.textContent.startsWith(`event ${v + 1} `), k);
      const want = stateAt(timeline, k);
      const drawn = await page.evaluate(() => ({
        patterns: Object.fromEntries([...document.querySelectorAll('#diagram [data-branch]')].map((g) => [g.getAttribute('data-branch'), g.getAttribute('data-pattern')])),
        voltages: Object.fromEntries([...document.querySelectorAll('#diagram [data-bus]')].map((g) => [g.getAttribute('data-bus'), g.getAttribute('data-voltage')])),
        tag39: document.querySelector('#diagram [data-branch="39"]').getAttribute('data-tag'),
        clock: document.querySelector('#moment-time').textContent.trim(),
      }));
      tags39.push(drawn.tag39);
      for (const [id, pattern] of Object.entries(drawn.patterns)) {
        const expected = want.open.has(Number(id)) ? 'open' : want.deadBranches.has(Number(id)) ? 'dead' : 'closed';
        if (pattern !== expected) mismatches.push(`event ${k}: line ${id} drawn ${pattern}, timeline says ${expected}`);
      }
      for (const [id, voltage] of Object.entries(drawn.voltages)) {
        const dead = want.deadBuses.has(Number(id));
        if (dead !== (voltage === 'none')) mismatches.push(`event ${k}: bus ${id} drawn ${voltage}, timeline says ${dead ? 'dead' : 'energised'}`);
        const fb = want.frame?.buses.find((b) => b.bus === Number(id));
        if (!dead && fb && Math.abs(Number(voltage) - fb.voltagePu) > 5e-5) mismatches.push(`event ${k}: bus ${id} drawn at ${voltage} pu, frame says ${fb.voltagePu}`);
      }
      const clock = `${(want.time / 1000).toFixed(3)} s`;
      if (drawn.clock !== clock) mismatches.push(`event ${k}: clock ${drawn.clock}, timeline ${clock}`);
      if (k === 7) await shot('protection-tripped.png');
    }
    check(`at all ${entries} events the drawing is the timeline's state (breakers, dead buses and lines, voltages, clock)`,
      mismatches.length === 0, mismatches.slice(0, 6).join('; '));
    const seen = (label) => tags39.findIndex((t) => t.startsWith(label));
    check('the relay on line 39 is seen picked up, then tripped, then locked out',
      seen('Picked up') >= 0 && seen('Tripped') > seen('Picked up') && seen('Locked out') > seen('Tripped'),
      tags39.filter(Boolean).join(' | '));
    check('a running trip delay shows the time it has left',
      tags39.some((t) => /^Picked up · 2\.000 s$/.test(t)), tags39.find((t) => t.startsWith('Picked up')) ?? '');
    const lostAtEnd = await text('#moment-lost');
    check('at the end, bus 7 is cut off: 21.00 MW lost', lostAtEnd === '21.00 MW', lostAtEnd);
    check('the run says how it ended', (await text('#termination')).startsWith('Settled'));
    await shot('protection-end.png');
    // Stepping by instant lands on the last event of the next instant.
    await page.$eval('#scrubber', (el) => { el.value = '0'; el.dispatchEvent(new Event('input', { bubbles: true })); });
    await page.click('#next-instant');
    const afterStep = await text('#moment-time');
    check('stepping by instant moves the clock to the next time', afterStep === '2.000 s', afterStep);
  }

  // 7. a new operating point
  await page.click('#view-analysis');
  await page.$eval('#load-factor', (el) => {
    el.value = '1';
    el.dispatchEvent(new Event('change', { bubbles: true }));
  });
  await until(() => document.querySelector('#total-load')?.textContent.trim() === '189.20 MW' && document.querySelector('#contingency-summary'));
  check('total load at 1.0 is 189.20 MW', (await text('#total-load')) === '189.20 MW');
  const counts10 = await page.$$eval('#contingency-summary [data-count]', (els) =>
    Object.fromEntries(els.map((e) => [e.getAttribute('data-count'), Number(e.querySelector('strong').textContent)])));
  check('N-1 at 1.0: 12 critical, 8 warning, 21 safe',
    counts10.critical === 12 && counts10.warning === 8 && counts10.safe === 21, JSON.stringify(counts10));
  await page.click('#colour-now');
  check('line 9 is drawn over its rating with nothing out at 1.0: 111.8 %', (await attr('#diagram [data-branch="9"]', 'data-loading')) === '111.8');
  await page.click('#view-protection');
  check('the protection run for 0.7 is dropped at 1.0', (await count('#scrubber')) === 0);
  await shot('analysis-at-1.0.png');

  // 8. nothing went wrong quietly
  check('no browser errors', errors.length === 0, errors.join(' | '));
} catch (err) {
  console.log(`FAIL  ${err.message}`);
  failures += 1;
} finally {
  await stop();
}

console.log(failures === 0 ? '\npage check: all passed' : `\npage check: ${failures} failed`);
console.log(`screenshots: ${path.relative(process.cwd(), SHOTS)}/`);
process.exit(failures === 0 ? 0 : 1);
