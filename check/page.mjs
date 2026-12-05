// The Lab (/lab/), checked in a headless browser against a real API.
//
//   node check/page.mjs          (after `make`; or `make check-page`)
//   PAGE_URL=http://127.0.0.1:3144 node check/page.mjs    (a page already served)
//
// Starts the API and the page server on spare ports (unless PAGE_URL is
// set), drives the page the way a visitor would, and fails on anything that
// is not so:
//
//   0. the page opens on the headline run, asked of POST /api/protection:
//      line 9 out at 0.7 with shedding off; line 39 trips at 2.0 s, recloses
//      at 7.0 s, trips at 9.0 s and locks out, bus 7 and its 21.00 MW lost,
//      at rest at 9.0 s (the figures check/api.py asserts); it says how the
//      run ends apart from the moment on the slider, says case30 and not
//      "IEEE 30-bus test network", and says where the busy operating points
//      are; an open line is drawn thin and dashed whatever is focused; the
//      legend's text is at least 12 px at 1280 wide;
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
//   7. a setting changes the run as the API says: a 4 s trip delay is sent,
//      the run is the API's answer to that request, line 39 trips at 4.0 s
//      and 13.0 s, and the page's countdown uses 4 s, not the default;
//   8. a new operating point redraws and drops answers for the old one:
//      1.0 gives 189.20 MW and N-1 12 / 8 / 21; a run at 1.0 (line 27 out,
//      shedding on) scrubs as in 6 and ends as check/api.py says;
//   9. with nothing answering at /api (serve.mjs with the API down, and a
//      static host that sends its index page for every unknown path, as
//      Cloudflare Pages does) the Lab is its own page: the heading, the
//      sentence, the looping recording (a still under reduced motion), the
//      run lines the Python door gives and the repository, the Julia
//      door's run lines and both doors' instructions, the replay and the
//      overview as links that answer 200, no "seam" or "column" in its
//      prose, no decode error, nothing wider than the window at 1440 and 390;
//      a server that answers /api with a 500 and no JSON is an error, not
//      that page; serve.mjs serves the hub at /, the doors at /py/ and /jl/
//      (and sends /py and /jl there), and the old /#run lands on /py/#run;
//  10. the browser logged no error; and the page's source has no foreign
//      JavaScript and no D3 package.
//
// Screenshots go to build/page-screenshots/ (gitignored). Uses the Chrome
// that is installed; set CHROME to point at another.

import { spawn } from 'node:child_process';
import { createServer } from 'node:net';
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { launch, newPage } from './browser.mjs';

const ROOT = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const SHOTS = path.join(ROOT, 'build', 'page-screenshots');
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

  browser = await launch(CHROME);
  const page = await newPage(browser);
  await page.setViewport({ width: 1440, height: 1000 });
  const errors = [];
  page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
  page.on('pageerror', (e) => errors.push(String(e)));
  // The protection request and answer as the page sent and received them.
  let protectionAnswer = null;
  let protectionRequest = null;
  let protectionAnswers = 0;
  page.on('request', (r) => {
    if (/\/api\/protection$/.test(r.url())) {
      try { protectionRequest = JSON.parse(r.postData()); } catch { protectionRequest = null; }
    }
  });
  page.on('response', async (r) => {
    if (/\/api\/protection$/.test(r.url()) && r.ok()) {
      try { protectionAnswer = JSON.parse(await r.text()); protectionAnswers += 1; } catch { /* not JSON */ }
    }
  });

  const text = (sel) => page.$eval(sel, (el) => el.textContent.trim());
  const count = (sel) => page.$$eval(sel, (els) => els.length);
  const attr = (sel, name) => page.$eval(sel, (el, n) => el.getAttribute(n), name);
  const until = (fn, ...args) => page.waitForFunction(fn, { timeout: 30000 }, ...args);
  const shot = (name) => page.screenshot({ path: path.join(SHOTS, name), fullPage: true });
  const hover = async (sel) => { await page.hover(sel); await new Promise((r) => setTimeout(r, 50)); };

  // The figures of a run, from its timeline.
  const trips = (tl) => tl.entries.filter((e) => e.type === 'branch-opened' && e.cause.type === 'device').map((e) => [e.time, e.branch]);
  const recloses = (tl) => tl.entries.filter((e) => e.type === 'branch-closed').map((e) => [e.time, e.branch]);
  const finalState = (tl, device) => tl.final.devices.find((d) => d.device === device)?.state;
  const lastFrame = (tl) => tl.frames[tl.frames.length - 1];
  // Equal as JSON values, whatever the order of an object's keys.
  const canonical = (v) => Array.isArray(v) ? v.map(canonical)
    : v && typeof v === 'object' ? Object.fromEntries(Object.keys(v).sort().map((k) => [k, canonical(v[k])])) : v;
  const same = (a, b) => JSON.stringify(canonical(a)) === JSON.stringify(canonical(b));
  // The page draws a run before this process has read the response body,
  // so wait for the answer itself as well as for the page.
  const nextAnswer = async (before) => {
    for (let i = 0; i < 300 && protectionAnswers <= before; i++) await new Promise((r) => setTimeout(r, 100));
    if (protectionAnswers <= before) throw new Error('no protection answer arrived');
  };
  const setScrubber = async (k) => {
    await page.$eval('#scrubber', (el, v) => { el.value = String(v); el.dispatchEvent(new Event('input', { bubbles: true })); }, k);
    await until((v) => document.querySelector('#moment-entry')?.textContent.startsWith(`event ${v + 1} `), k);
  };
  // Scrub every event of the run on the page; at each, the drawing must be
  // the timeline's state. Returns the mismatches and the tags of one line.
  const scrubAll = async (timeline, watchBranch, shots = {}) => {
    const tags = [];
    const mismatches = [];
    for (let k = 0; k < timeline.entries.length; k++) {
      await setScrubber(k);
      const want = stateAt(timeline, k);
      const drawn = await page.evaluate((b) => ({
        patterns: Object.fromEntries([...document.querySelectorAll('#diagram [data-branch]')].map((g) => [g.getAttribute('data-branch'), g.getAttribute('data-pattern')])),
        voltages: Object.fromEntries([...document.querySelectorAll('#diagram [data-bus]')].map((g) => [g.getAttribute('data-bus'), g.getAttribute('data-voltage')])),
        tag: document.querySelector(`#diagram [data-branch="${b}"]`).getAttribute('data-tag'),
        clock: document.querySelector('#moment-time').textContent.trim(),
      }), watchBranch);
      tags.push(drawn.tag);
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
      if (shots[k]) for (const name of [].concat(shots[k])) await shotAt(name);
    }
    return { tags, mismatches };
  };
  // A screenshot at a window width, then back to 1440.
  const shotAt = async (name) => {
    const width = Number(/-(\d+)\.png$/.exec(name)?.[1] ?? 1440);
    if (width !== 1440) await page.setViewport({ width, height: 900 });
    await new Promise((r) => setTimeout(r, 80));
    await shot(name);
    if (width !== 1440) await page.setViewport({ width: 1440, height: 1000 });
  };
  // How an open line is drawn: its stroke, and whether a halo widens it.
  const openLineLook = (id) => page.evaluate((b) => {
    const line = document.querySelector(`#diagram [data-branch="${b}"] .ge-line`);
    return {
      pattern: document.querySelector(`#diagram [data-branch="${b}"]`).getAttribute('data-pattern'),
      width: Number(line.getAttribute('stroke-width')),
      dash: line.getAttribute('stroke-dasharray'),
      halos: [...document.querySelectorAll('#diagram .ge-halos line')].filter((h) => {
        const l = line;
        return h.getAttribute('x1') === l.getAttribute('x1') && h.getAttribute('y1') === l.getAttribute('y1')
          && h.getAttribute('x2') === l.getAttribute('x2') && h.getAttribute('y2') === l.getAttribute('y2');
      }).length,
    };
  }, id);

  // Marks drawn outside their drawing's rendered box, by the box the
  // browser lays out, not by the coordinates asked for. Each use is first
  // shown able to fail: a text put deliberately outside must be reported.
  const outsideBox = (svgSelector, itemSelector) => page.evaluate((svgSel, itemSel) => {
    const out = [];
    for (const svg of document.querySelectorAll(svgSel)) {
      const box = svg.getBoundingClientRect();
      for (const el of svg.querySelectorAll(itemSel)) {
        if (getComputedStyle(el).display === 'none' || el.closest('[display="none"]')) continue;
        const r = el.getBoundingClientRect();
        if (r.width === 0 && r.height === 0) continue;
        if (r.left < box.left - 0.5 || r.right > box.right + 0.5 || r.top < box.top - 0.5 || r.bottom > box.bottom + 0.5) {
          out.push(`${el.textContent || el.tagName} at ${r.left.toFixed(0)}..${r.right.toFixed(0)} in ${box.left.toFixed(0)}..${box.right.toFixed(0)}`);
        }
      }
    }
    return out;
  }, svgSelector, itemSelector);
  const selfTest = async (svgSelector, itemSelector) => {
    await page.evaluate((sel) => {
      const svg = document.querySelector(sel);
      const t = document.createElementNS('http://www.w3.org/2000/svg', 'text');
      t.setAttribute('x', '-400'); t.setAttribute('y', '20'); t.setAttribute('id', 'deliberately-outside');
      t.textContent = 'deliberately outside';
      svg.appendChild(t);
    }, svgSelector);
    const found = await outsideBox(svgSelector, itemSelector);
    await page.evaluate(() => document.querySelector('#deliberately-outside')?.remove());
    return found.some((f) => f.startsWith('deliberately outside'));
  };
  // SVG text that is drawn with a stroke. The only stroke allowed on text is
  // the white halo some labels carry under their fill (paint-order: stroke).
  const strokedText = () => page.evaluate(() => [...document.querySelectorAll('svg text')].filter((t) => {
    const cs = getComputedStyle(t);
    if (cs.stroke === 'none' || parseFloat(cs.strokeWidth) === 0) return false;
    const halo = cs.paintOrder.startsWith('stroke') && cs.stroke === 'rgb(255, 255, 255)';
    return !halo;
  }).map((t) => `${t.textContent} (${getComputedStyle(t).stroke} ${getComputedStyle(t).strokeWidth})`));
  const rgb = (c) => (/rgb\((\d+), (\d+), (\d+)\)/.exec(c) ?? []).slice(1).map(Number);
  const lineStroke = (id) => page.$eval(`#diagram [data-branch="${id}"] .ge-line`, (el) => getComputedStyle(el).stroke);
  const busLook = (id) => page.$eval(`#diagram [data-bus="${id}"]`, (g) => ({
    fill: getComputedStyle(g.querySelector('.ge-busbar')).fill,
    state: g.getAttribute('data-voltage-state'),
    voltage: g.getAttribute('data-voltage'),
    // A mark the bus does not carry is not drawn at all (no longer drawn
    // hidden: HATS now removes what a redraw leaves out).
    outline: g.querySelector('.ge-limit-outline') ? getComputedStyle(g.querySelector('.ge-limit-outline')).display : 'none',
    ring: g.querySelector('.ge-limit-ring') ? getComputedStyle(g.querySelector('.ge-limit-ring')).display : 'none',
  }));

  // The page has no D3 and no foreign drawing code: no .js beside its
  // PureScript, and no d3 package among its dependencies.
  const foreignFiles = ['columns/web/src', 'columns/web/machine-drawing/src']
    .flatMap((dir) => fs.readdirSync(path.join(ROOT, dir), { recursive: true }).filter((f) => f.endsWith('.js')).map((f) => `${dir}/${f}`));
  const webPackage = JSON.parse(fs.readFileSync(path.join(ROOT, 'columns/web/package.json'), 'utf8'));
  const d3 = Object.keys({ ...webPackage.dependencies, ...webPackage.devDependencies }).filter((d) => /^d3/.test(d));
  check('the pages (Lab, Stepper, the machine drawing) have no foreign JavaScript and no D3', foreignFiles.length === 0 && d3.length === 0, [...foreignFiles, ...d3].join(' '));

  // 0. the page opens on the headline run, from the endpoint
  await page.goto(`${pageUrl}/lab/`);
  await until(() => (document.querySelector('#scrubber') && document.querySelector('#termination')) || document.querySelector('#run-error') || document.querySelector('#error-message'));
  const loadError = await page.$('#error-message') ?? await page.$('#run-error');
  check('the page loads and opens on a protection run', !loadError, loadError ? await page.evaluate((el) => el.textContent, loadError) : '');
  if (loadError) throw new Error('the page stopped at an error');
  await nextAnswer(0);
  check('the opening run was asked of POST /api/protection: line 9 out, load factor 0.7, shedding off, no settings',
    same(protectionRequest, { forcedOut: [9], loadFactor: 0.7, underVoltage: false }), JSON.stringify(protectionRequest));
  {
    const tl = protectionAnswer.data.timeline;
    check('HEADLINE: line 39 trips at 2.0 s and 9.0 s and recloses at 7.0 s between',
      same(trips(tl), [[2000, 39], [9000, 39]]) && same(recloses(tl), [[7000, 39]]), JSON.stringify(trips(tl)));
    check('HEADLINE: line 39 locks out; bus 7 and its 21.00 MW are lost; at rest at 9.0 s',
      finalState(tl, 'oc-39') === 'locked-out' && same(tl.final.deenergisedBuses, [7])
        && Math.abs(lastFrame(tl).lostMw - 21.0) < 0.005 && tl.termination.type === 'settled' && tl.final.time === 9000);
    const entries = tl.entries.length;
    check('the page opens at the end of the run', (await text('#moment-entry')) === `event ${entries} of ${entries}`, await text('#moment-entry'));
    const ending = await text('#termination');
    check('how the run ends is said as a statement about its end: "At 9.000 s every device is at rest"',
      ending.startsWith('At 9.000 s every device is at rest'), ending);
    check('... with its final totals: 21.00 MW lost', (await text('#ending-totals')).includes('21.00 MW lost'), await text('#ending-totals'));
    check('... and apart from the moment on the slider',
      await page.$eval('#termination', (el) => !el.closest('.ge-moment') && !!el.closest('#ending')));
    check('the run says its conditions: load factor 0.70, shedding off, relays at their defaults',
      (await text('#run-conditions')) === 'Load factor 0.70, under-voltage shedding off. Relays at their defaults.', await text('#run-conditions'));
  }
  const lede = await text('.ge-lede');
  // Which backend answers is the API's to say, and the page says what it says.
  const backendAnswer = await (await fetch(`${pageUrl}/api/backend`)).json().catch(() => ({}));
  const known = { Python: ['Pythia', 'pandapower'], Julia: ['Jurist', 'PowerModels.jl'] };
  const b = backendAnswer.data ?? {};
  check(`the API says which backend answers (${b.language}, ${b.compiler}, ${b.solver}), and the Lab's opening lines say it`,
    backendAnswer.success === true && JSON.stringify(Object.keys(b).sort()) === '["compiler","language","solver"]'
      && JSON.stringify(known[b.language]) === JSON.stringify([b.compiler, b.solver])
      && (await text('#backend')) === `The analysis is PureScript compiled to ${b.language} by ${b.compiler}; ${b.solver} solves the power flows.`,
    `${JSON.stringify(backendAnswer)}; ${await text('#backend')}`);
  check('the page says case30, the MATPOWER case, and not "the IEEE 30-bus test network"',
    lede.includes('case30') && lede.includes('MATPOWER') && !(await page.evaluate(() => document.body.textContent)).includes('IEEE 30-bus test network'), lede);
  const points = await text('#operating-points');
  check('the page says how quiet 0.70 is and where the busy operating points are',
    points.includes('0.70') && points.includes('0.90') && points.includes('1.00'), points);
  const look9 = await openLineLook(9);
  check('an open line is drawn thin and dashed, with no halo', look9.pattern === 'open' && look9.width <= 2.5 && look9.dash !== 'none' && look9.halos === 0, JSON.stringify(look9));
  await shot('opening-1440.png');

  // R4, R5, R8, R14 of the review of 30 November: the drawing itself. N-1
  // is still being asked for in the background, and its answer redraws the
  // legend: let it arrive first, or a text put outside on purpose can be
  // drawn over before it is measured (CI on macOS, 3 December 2026, once the
  // page also asks /api/backend at start).
  await page.waitForNetworkIdle({ idleTime: 500, timeout: 60000 }).catch(() => {});
  {
    const stroked = await strokedText();
    check('no SVG text is drawn with a stroke, other than a white halo under its fill', stroked.length === 0, stroked.slice(0, 4).join(' | '));
    check('the legend\'s "inside the box" check can fail: a text put outside is reported', await selfTest('#legend svg', 'text'));
    const legendOut = await outsideBox('#legend svg', 'text');
    check('every legend label, the end ticks included, is inside its drawing\'s box', legendOut.length === 0, legendOut.slice(0, 4).join(' | '));
    check('the diagram\'s "inside the box" check can fail: a text put outside is reported', await selfTest('#diagram svg', 'text'));
    const diagramOut = await outsideBox('#diagram svg', 'text, [data-bus], [data-branch] .ge-line');
    check('every bus, line and label of the diagram is inside its box', diagramOut.length === 0, diagramOut.slice(0, 4).join(' | '));
    const voltageLegend = await page.$eval('#legend-voltage', (el) => el.textContent);
    const limitsLegend = await page.$eval('#legend-limits', (el) => el.textContent);
    check('the voltage legend marks N-1\'s limits (0.90, 0.95) and the shedding relay\'s pick-up (0.92)',
      voltageLegend.includes('0.90') && voltageLegend.includes('0.95') && voltageLegend.includes('shed 0.92')
        && limitsLegend.includes('under 0.95 pu') && limitsLegend.includes('under 0.90 pu'), `${voltageLegend} | ${limitsLegend}`);
    const tag9 = await attr('#diagram [data-branch="9"]', 'data-tag');
    check('the line the disturbance removed is tagged "Taken out", not "Locked out"', tag9.startsWith('Taken out'), tag9);
    check('the line the relay locked out is tagged "Locked out"', (await attr('#diagram [data-branch="39"]', 'data-tag')).startsWith('Locked out'));
    check('the tripped line 39 is drawn in the open colour, dashed',
      same(rgb(await lineStroke(39)), [107, 113, 123])
        && (await page.$eval('#diagram [data-branch="39"] .ge-line', (el) => el.getAttribute('stroke-dasharray'))) !== 'none');
    const caveat = await text('#relay-caveat');
    check('the page says what the relays model: illustrative, overload not faults, real overload protection slower, no reclose onto an overload',
      caveat.includes('illustrative') && caveat.includes('not on faults') && caveat.includes('minutes') && caveat.includes('reclose'), caveat);
    // Bus 7 with line 9 out, before anything trips: 0.912 pu.
    const tl = protectionAnswer.data.timeline;
    const afterOut = tl.entries.findIndex((e) => e.type === 'power-flow-solved' && e.frame === 1);
    await setScrubber(afterOut);
    const bus7 = await busLook(7);
    const bus0 = await busLook(0);
    // The lowest voltage within the limits on the drawing: the bus nearest 0.95 from above.
    const within = await page.evaluate(() => [...document.querySelectorAll('#diagram [data-bus]')]
      .filter((g) => g.getAttribute('data-voltage-state') === 'within')
      .sort((a, b) => Number(a.getAttribute('data-voltage')) - Number(b.getAttribute('data-voltage')))[0]?.getAttribute('data-bus'));
    check('bus 7 at 0.912 pu carries the under-limit mark (below the 0.95 warning, not the 0.90 critical)',
      Math.abs(Number(bus7.voltage) - 0.912) < 0.0005 && bus7.state === 'below-warning' && bus7.outline !== 'none' && bus7.ring === 'none', JSON.stringify(bus7));
    check('a bus within the limits carries no mark', bus0.state === 'within' && bus0.outline === 'none' && bus0.ring === 'none', JSON.stringify(bus0));
    const near95 = within ? await busLook(Number(within)) : null;
    const darker = (a, b) => rgb(a).reduce((x, y) => x + y, 0) < rgb(b).reduce((x, y) => x + y, 0) - 60;
    check('0.912 pu is drawn clearly darker than the lowest bus within the limits',
      near95 !== null && darker(bus7.fill, near95.fill), `bus 7 ${bus7.fill}, bus ${within} (${near95?.voltage}) ${near95?.fill}`);
    await shot('limits-1440.png');
    await page.setViewport({ width: 1280, height: 900 });
    await new Promise((r) => setTimeout(r, 100));
    await shot('limits-1280.png');
    await page.setViewport({ width: 1440, height: 1000 });
    await setScrubber(tl.entries.length - 1);
  }
  await page.setViewport({ width: 1280, height: 900 });
  await new Promise((r) => setTimeout(r, 100));
  const legendPx = await page.evaluate(() => Math.min(...[...document.querySelectorAll('#legend text')].map((t) => {
    const scale = t.getScreenCTM()?.a ?? 1;
    return parseFloat(getComputedStyle(t).fontSize) * scale;
  })));
  check('at 1280 wide the legend\'s smallest text is at least 12 px', legendPx >= 12, `${legendPx.toFixed(1)} px`);
  await shot('opening-1280.png');
  await page.setViewport({ width: 1440, height: 1000 });

  // 1. the network is drawn
  await page.click('#view-analysis');
  await until(() => document.querySelector('#contingency-summary') || document.querySelector('#error-message'));
  check('the N-1 view loads', !(await page.$('#error-message')));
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
  {
    const [r, g, b] = rgb(await lineStroke(39));
    check('line 39 at 101.7 % is drawn red', r > 150 && g < 80 && b < 80, `rgb ${r} ${g} ${b}`);
  }
  await page.click('#colour-now');
  check('line 39 coloured by its loading now, 18.9 %', (await attr('#diagram [data-branch="39"]', 'data-loading')) === '18.9');
  {
    const [r, g, b] = rgb(await lineStroke(39));
    check('line 39 at 18.9 % is drawn grey', Math.max(r, g, b) - Math.min(r, g, b) < 30 && r > 150, `rgb ${r} ${g} ${b}`);
  }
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
  check('shedding is off, as the page opened', !(await page.$eval('#under-voltage', (el) => el.checked)));
  const before6 = protectionAnswers;
  await page.click('#run-protection');
  await until(() => document.querySelector('#scrubber') && document.querySelector('#moment-entry')?.textContent.startsWith('event 1 '));
  await until(() => !!document.querySelector('#termination'));
  await nextAnswer(before6);
  check('the protection run for line 9 loads', !(await page.$('#run-error')));
  {
    const timeline = protectionAnswer?.data?.timeline;
    check('the page received a timeline', Array.isArray(timeline?.entries) && timeline.entries.length > 0);
    const entries = timeline.entries.length;
    check('the scrubber spans every event', (await attr('#scrubber', 'max')) === String(entries - 1),
      `${await attr('#scrubber', 'max')} vs ${entries - 1}`);
    const tripAt = timeline.entries.findIndex((e) => e.type === 'branch-opened' && e.cause.type === 'device');
    const { tags: tags39, mismatches } = await scrubAll(timeline, 39,
      { [tripAt + 1]: ['protection-tripped-1440.png', 'protection-tripped-1280.png'] });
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
    await shotAt('protection-end-1440.png');
    await shotAt('protection-end-1280.png');
    // Mid-run, the run's ending is still said, as its ending, apart.
    await setScrubber(tripAt);
    check('mid-run, the moment and the ending are both shown, and say different things',
      (await text('#moment-time')) === '2.000 s' && (await text('#termination')).startsWith('At 9.000 s'));
    const look39 = await openLineLook(39);
    check('mid-run, the tripped line 39 is drawn thin and dashed', look39.pattern === 'open' && look39.width <= 2.5 && look39.dash !== 'none', JSON.stringify(look39));
    // Stepping by instant lands on the last event of the next instant.
    await setScrubber(0);
    await page.click('#next-instant');
    const afterStep = await text('#moment-time');
    check('stepping by instant moves the clock to the next time', afterStep === '2.000 s', afterStep);
  }

  // 7. a setting changes the run as the API says
  {
    const field = '#setting-overcurrent-relay-trip-delay-ms';
    check('the trip delay is offered with its machine default, 2.0 s',
      (await page.$eval(field, (el) => el.value)) === '2.0'
        && (await page.$eval(field, (el) => el.closest('.ge-setting').querySelector('.ge-setting-default').textContent)) === 'default 2.0');
    await page.$eval(field, (el) => { el.value = '4'; el.dispatchEvent(new Event('change', { bubbles: true })); });
    const before7 = protectionAnswers;
    await page.click('#run-protection');
    await until(() => document.querySelector('#run-conditions')?.textContent.includes('trip delay 4.0 s'));
    await nextAnswer(before7);
    check('the request carries the setting for every overcurrent relay',
      same(protectionRequest, { forcedOut: [9], loadFactor: 0.7, underVoltage: false,
        settings: [{ machine: 'overcurrent-relay', config: 'trip-delay-ms', value: 4000 }] }), JSON.stringify(protectionRequest));
    const direct = await (await fetch(`${pageUrl}/api/protection`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(protectionRequest),
    })).json();
    check('the page shows the API\'s answer to that request', same(direct.data.timeline, protectionAnswer.data.timeline));
    const tl = protectionAnswer.data.timeline;
    check('with a 4 s trip delay, line 39 trips at 4.0 s and 13.0 s', same(trips(tl), [[4000, 39], [13000, 39]]), JSON.stringify(trips(tl)));
    check('the run says what was changed', (await text('#run-conditions')).includes('trip delay 4.0 s (default 2.0 s)'), await text('#run-conditions'));
    const { tags, mismatches } = await scrubAll(tl, 39);
    check('the drawing is the timeline\'s state at every event of the slower run', mismatches.length === 0, mismatches.slice(0, 4).join('; '));
    check('the countdown uses the run\'s 4 s, not the default 2 s',
      tags.some((t) => /^Picked up · 4\.000 s$/.test(t)) && !tags.some((t) => /^Picked up · 2\.000 s$/.test(t)),
      tags.filter((t) => t.startsWith('Picked up')).join(' | '));
    await page.click('#reset-settings');
    check('"Defaults" puts the trip delay back to 2.0 s', (await page.$eval(field, (el) => el.value)) === '2.0');
    // Pick-up and drop-out: the drop-out is offered beside the pick-up, a
    // pick-up under it is refused with the reason, and the two moved
    // together run.
    const pickup = '#setting-overcurrent-relay-pickup-percent';
    const dropout = '#setting-overcurrent-relay-dropout-percent';
    check('the drop-out is offered beside the pick-up, with its default 95 %',
      (await page.$eval(dropout, (el) => el.value)) === '95'
        && (await page.$eval(dropout, (el) => el.closest('.ge-setting').querySelector('.ge-setting-default').textContent)) === 'default 95');
    check('the page says why pick-up and drop-out must not cross', (await text('#settings-rule')).includes('must not cross'));
    const setField = (sel, v) => page.$eval(sel, (el, value) => { el.value = value; el.dispatchEvent(new Event('change', { bubbles: true })); }, v);
    await setField(pickup, '90');
    const errorsBefore = errors.length;
    await page.click('#run-protection');
    await until(() => document.querySelector('#run-error') || document.querySelector('#scrubber'));
    const refusal = (await page.$('#run-error')) ? await text('#run-error') : '';
    check('a pick-up of 90 % under the drop-out of 95 % is refused, and the page says why, with both values',
      refusal.includes('pickup-percent 90') && refusal.includes('dropout-percent 95') && refusal.includes('must not cross'), refusal);
    // The refusal is a 400, which the browser logs; it is the one error expected.
    const logged = errors.splice(errorsBefore);
    check('the only thing the browser logged for it is the 400', logged.every((e) => e.includes('400')), logged.join(' | '));
    await setField(dropout, '85');
    await page.click('#run-protection');
    await until(() => document.querySelector('#run-conditions')?.textContent.includes('drops out below 85'));
    check('with the drop-out moved to 85 % the run goes ahead', !(await page.$('#run-error')), await text('#run-conditions'));
    await page.click('#reset-settings');
  }

  // 8. a new operating point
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
  await shot('analysis-at-1.0.png');
  await page.click('#view-protection');
  check('the protection run for 0.7 is dropped at 1.0', (await count('#scrubber')) === 0);
  {
    await page.select('#protection-branch', '27');
    await page.$eval('#under-voltage', (el) => { if (!el.checked) el.click(); });
    const before8 = protectionAnswers;
    await page.click('#run-protection');
    await until(() => document.querySelector('#run-conditions')?.textContent.startsWith('Load factor 1.00'));
    await nextAnswer(before8);
    check('the run at 1.0 was asked at 1.0, line 27 out, shedding on',
      same(protectionRequest, { forcedOut: [27], loadFactor: 1, underVoltage: true }), JSON.stringify(protectionRequest));
    const tl = protectionAnswer.data.timeline;
    check('line 27 out at 1.0: eight relay trips over 13 s, lines 29 and 31 lock out, settled at 33 s',
      same(trips(tl), [[2000, 9], [2000, 28], [4000, 29], [4000, 30], [6000, 31], [8000, 34], [11000, 29], [13000, 31]])
        && finalState(tl, 'oc-29') === 'locked-out' && finalState(tl, 'oc-31') === 'locked-out'
        && tl.termination.type === 'settled' && tl.final.time === 33000, JSON.stringify(trips(tl)));
    const { mismatches } = await scrubAll(tl, 29, { 12: 'protection-at-1.0-1440.png' });
    check(`at all ${tl.entries.length} events of the run at 1.0 the drawing is the timeline's state`, mismatches.length === 0, mismatches.slice(0, 4).join('; '));
    check('it says how it ends: at 33.000 s, at rest', (await text('#termination')).startsWith('At 33.000 s every device is at rest'), await text('#termination'));
  }

  // serve.mjs with no API behind it: a 502 in the API's refusal shape.
  if (!served) {
    const deadApi = await sparePort();
    const lonePort = await sparePort();
    const lone = spawn('node', ['serve.mjs'], { cwd: ROOT, env: { ...process.env, GE_WEB_PORT: String(lonePort), GE_WEB_HOST: '127.0.0.1', GE_API_PORT: String(deadApi) }, stdio: 'ignore' });
    children.push(lone);
    await waitFor(`http://127.0.0.1:${lonePort}/`, 'the second page server');
    const answer = await fetch(`http://127.0.0.1:${lonePort}/api/network`);
    const body = await answer.text();
    check('with the API down, serve.mjs answers 502 in the refusal shape, with no null',
      answer.status === 502 && !body.includes('null') && JSON.parse(body).success === false && typeof JSON.parse(body).error === 'string', `${answer.status} ${body.slice(0, 80)}`);
    const root = await fetch(`http://127.0.0.1:${lonePort}/`, { redirect: 'manual' });
    const rootText = root.status === 200 ? await root.text() : '';
    check('serve.mjs serves the hub at /, with its two doors and The Relays', root.status === 200 && rootText.includes('href="py/"') && rootText.includes('href="jl/"') && rootText.includes('href="py/stepper/"') && rootText.includes('href="jl/stepper/"'), `${root.status}`);
    // The two doors, at their directories, and sent there without the slash.
    const doors = await Promise.all(['/py/', '/jl/'].map((p) => fetch(`http://127.0.0.1:${lonePort}${p}`)));
    const doorTexts = await Promise.all(doors.map((d) => d.text()));
    const bare = await Promise.all(['/py', '/jl'].map((p) => fetch(`http://127.0.0.1:${lonePort}${p}`, { redirect: 'manual' })));
    check('serve.mjs serves the Python door at /py/ and the Julia door at /jl/, and sends /py and /jl to them',
      doors.every((d) => d.status === 200 && d.headers.get('content-type').startsWith('text/html'))
        && doorTexts[0].includes('use pandapower.') && doorTexts[1].includes('use PowerModels.jl.')
        && bare.every((b, i) => b.status === 302 && b.headers.get('location') === ['/py/', '/jl/'][i]),
      `${doors.map((d) => d.status).join(' ')}; ${bare.map((b) => `${b.status} ${b.headers.get('location')}`).join(', ')}`);
    // The old front page's anchors, followed in a browser, land on the Python door.
    {
      const old = await newPage(browser);
      await old.goto(`http://127.0.0.1:${lonePort}/#run`, { waitUntil: 'networkidle0' });
      const landed = await old.evaluate(() => ({ url: location.pathname + location.hash, top: Math.round(document.querySelector('#run')?.getBoundingClientRect().top ?? -1e6) }));
      await old.goto(`http://127.0.0.1:${lonePort}/`, { waitUntil: 'networkidle0' });
      const stays = await old.evaluate(() => location.pathname + location.hash);
      await old.close();
      check('the old /#run lands on /py/#run, in view; / itself stays the hub',
        landed.url === '/py/#run' && landed.top >= -1 && landed.top < 200 && stays === '/', `${JSON.stringify(landed)} ${stays}`);
    }
    // How the replay works moved into The Relays (/py/stepper/#how); the old
    // addresses are sent there, and the page they land on carries it.
    const moved = await Promise.all(['/how/', '/how'].map((p) => fetch(`http://127.0.0.1:${lonePort}${p}`, { redirect: 'manual' })));
    const relays = await fetch(`http://127.0.0.1:${lonePort}/py/stepper/`);
    const relaysText = relays.status === 200 ? await relays.text() : '';
    check('serve.mjs sends /how/ and /how to /py/stepper/#how, where the section on how the replay works is',
      moved.every((m) => m.status === 302 && m.headers.get('location') === '/py/stepper/#how')
        && relays.status === 200 && relays.headers.get('content-type').startsWith('text/html') && relaysText.includes('<section id="how"') && relaysText.includes('How the replay works'),
      `${moved.map((m) => `${m.status} ${m.headers.get('location')}`).join(', ')}; ${relays.status}`);
    const photo = await fetch(`http://127.0.0.1:${lonePort}/images/line-760.jpg`);
    const font = await fetch(`http://127.0.0.1:${lonePort}/fonts/OFL.txt`);
    check('and its photograph and fonts, with their types', photo.status === 200 && photo.headers.get('content-type') === 'image/jpeg' && font.status === 200, `${photo.status} ${photo.headers.get('content-type')} ${font.status}`);
    // The landing page's film, as a browser asks for it: in byte ranges. The
    // file is whatever the page's <video> plays.
    const filmSrc = (/<video\b[^>]*\bsrc="([^"]+)"/.exec(doorTexts[0]) ?? [])[1] ?? '../video/lab-loop.mp4';
    const clip = new URL(filmSrc, `http://127.0.0.1:${lonePort}/py/`).href;
    const whole = await fetch(clip, { method: 'HEAD' });
    const size = Number(whole.headers.get('content-length'));
    check(`serve.mjs sends the landing page's film (${filmSrc}) as video/mp4 and says it takes byte ranges`,
      whole.status === 200 && whole.headers.get('content-type') === 'video/mp4' && whole.headers.get('accept-ranges') === 'bytes' && size > 0,
      `${whole.status} ${whole.headers.get('content-type')} ${whole.headers.get('accept-ranges')} ${size}`);
    const part = await fetch(clip, { headers: { range: 'bytes=0-99' } });
    const partBody = Buffer.from(await part.arrayBuffer());
    check('and answers a range with 206, its Content-Range and just those bytes',
      part.status === 206 && part.headers.get('content-type') === 'video/mp4' && part.headers.get('content-range') === `bytes 0-99/${size}`
        && partBody.length === 100 && partBody.subarray(4, 8).toString('latin1') === 'ftyp',
      `${part.status} ${part.headers.get('content-range')} ${partBody.length}`);
    const tail = await fetch(clip, { headers: { range: `bytes=${size - 10}-` } });
    const past = await fetch(clip, { headers: { range: `bytes=${size}-` } });
    check('an open range runs to the end, and one past the end is refused with 416',
      tail.status === 206 && tail.headers.get('content-range') === `bytes ${size - 10}-${size - 1}/${size}` && (await tail.arrayBuffer()).byteLength === 10
        && past.status === 416 && past.headers.get('content-range') === `bytes */${size}`,
      `${tail.status} ${tail.headers.get('content-range')} ${past.status}`);
    // The Lab with nothing answering, as a visitor to the hosted site meets it.
    const landingHtml = fs.readFileSync(path.join(ROOT, 'columns/web/public/py/index.html'), 'utf8');
    const julia = fs.readFileSync(path.join(ROOT, 'columns/web/public/jl/index.html'), 'utf8');
    // Each door's "Run the demo" has two blocks of commands: the ready-to-run
    // archive first, then building from source. The Lab quotes the second.
    const sourceBlock = (html) => ([...((/<section id="run"[\s\S]*?<\/section>/.exec(html) ?? [''])[0]).matchAll(/<pre><code>([\s\S]*?)<\/code><\/pre>/g)].map((m) => m[1]).find((t) => t.includes('git clone')) ?? '');
    const juliaLines = sourceBlock(julia).split('\n').map((l) => l.split('#')[0].trim());
    const landingRun = (/<section id="run"[\s\S]*?<\/section>/.exec(landingHtml) ?? [''])[0];
    const plain = (h) => h.replace(/<[^>]+>/g, '').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&').replace(/\s+/g, ' ').trim();
    const landingNeeds = [...((/<ul class="needs">([\s\S]*?)<\/ul>/.exec(landingRun) ?? ['', ''])[1]).matchAll(/<li>([\s\S]*?)<\/li>/g)].map((m) => plain(m[1]));
    const landingLines = plain(([...landingRun.matchAll(/<pre><code>([\s\S]*?)<\/code><\/pre>/g)].map((m) => m[1]).find((t) => t.includes('git clone')) ?? '').replace(/\n/g, '\u0000')).split('\u0000').map((l) => l.trim());
    const commandOf = (line) => line.split('#')[0].trim();
    const awayPage = async (origin, label, width) => {
      const p = await newPage(browser);
      await p.setViewport({ width, height: 900 });
      await p.goto(`${origin}/lab/`, { waitUntil: 'networkidle0' });
      await p.waitForSelector('#no-api, #error-message, #diagram', { timeout: 15000 }).catch(() => null);
      await new Promise((r) => setTimeout(r, 800));
      const seen = await p.evaluate(() => {
        const q = (s) => document.querySelector(s);
        const v = q('#no-api video');
        // Prose only: code and the command block left out.
        const prose = (() => {
          const copy = q('#no-api')?.cloneNode(true);
          copy?.querySelectorAll('pre, code').forEach((n) => n.remove());
          return copy?.textContent ?? '';
        })();
        return {
          away: !!q('#no-api'), error: q('#error-message')?.textContent ?? null,
          heading: q('#no-api h1')?.textContent.trim() ?? '',
          sentence: q('#no-api-sentence')?.textContent.trim() ?? '',
          video: v ? { src: v.getAttribute('src'), poster: v.getAttribute('poster'), autoplay: v.autoplay, loop: v.loop, muted: v.muted, inline: v.hasAttribute('playsinline'), shown: getComputedStyle(v).display !== 'none', paused: v.paused, time: v.currentTime, ready: v.readyState, network: v.networkState, error: v.error?.code ?? 0, h264: v.canPlayType('video/mp4; codecs="avc1.640028"') } : null,
          still: q('#no-api .ge-away-still') ? getComputedStyle(q('#no-api .ge-away-still')).display !== 'none' : false,
          caption: q('#no-api figcaption')?.textContent.trim() ?? '',
          needs: [...document.querySelectorAll('#lab-needs li')].map((li) => li.textContent.replace(/\s+/g, ' ').trim()),
          lines: (q('#lab-commands')?.textContent ?? '').split('\n').map((l) => l.replace(/\s+/g, ' ').trim()),
          alive: q('#lab-alive')?.textContent ?? '',
          repository: q('#lab-repository')?.href ?? '',
          downloads: {
            python: q('#lab-download-python')?.href ?? '', julia: q('#lab-download-julia')?.href ?? '',
            text: q('#lab-download')?.textContent ?? '',
            before: !!q('#lab-download') && !!q('#lab-needs') && !!(q('#lab-download').compareDocumentPosition(q('#lab-needs')) & Node.DOCUMENT_POSITION_FOLLOWING),
          },
          replay: q('#lab-to-replay')?.href ?? '', overview: q('#lab-to-overview')?.href ?? '',
          julia: q('#lab-julia')?.textContent.replace(/\s+/g, ' ').trim() ?? '',
          pyRun: q('#lab-to-py-run')?.href ?? '', jlRun: q('#lab-to-jl-run')?.href ?? '',
          font: getComputedStyle(q('#no-api') ?? document.body).fontFamily,
          wide: document.documentElement.scrollWidth - document.documentElement.clientWidth,
          prose,
          decodeWords: /decode|JSON|TypeMismatch|Request failed/i.test(document.body.textContent),
        };
      });
      await p.screenshot({ path: path.join(SHOTS, `lab-no-api-${label.replace(/\W+/g, '-')}-${width}.png`), fullPage: true });
      await p.close();
      return seen;
    };
    const awayChecks = async (origin, label) => {
      const wide = await awayPage(origin, label, 1440);
      check(`${label}: the Lab is its own page, "The Lab runs on your own machine", not an error`,
        wide.away && wide.error === null && wide.heading === 'The Lab runs on your own machine' && !wide.decodeWords, `${wide.heading} ${wide.error ?? ''}`);
      check(`${label}: it says the Lab is the demo itself, asks a power-flow library for every answer, pandapower or PowerModels.jl, and that nothing is wrong`,
        ['The Lab is the demo itself', 'for every answer, pandapower in Python or PowerModels.jl in Julia', 'on your own machine', 'Nothing is wrong here'].every((w) => wide.sentence.includes(w)), wide.sentence);
      check(`${label}: the landing page's recording of the Lab plays, looping, muted and inline, captioned as a recording`,
        wide.video?.src === '../video/lab-loop.mp4' && wide.video.poster === '../images/lab-loop.jpg' && wide.video.autoplay && wide.video.loop
          && wide.video.muted && wide.video.inline && wide.video.shown && !wide.video.paused && wide.video.time > 0 && !wide.still
          && wide.caption.startsWith('A recording of the Lab') && landingHtml.includes('src="../video/lab-loop.mp4" poster="../images/lab-loop.jpg"'),
        (wide.video?.h264 === '' ? `this browser cannot play H.264 (Chromium has no H.264; set CHROME to Google Chrome): ${CHROME}; ` : '') + JSON.stringify(wide.video));
      check(`${label}: its run lines are the landing page's (what you need to build it), git clone, make, make run, then /lab/ on localhost:3034`,
        wide.needs.length >= 2 && wide.needs.every((n) => landingNeeds.includes(n))
          && wide.lines.map(commandOf).every((c) => landingLines.map(commandOf).includes(c))
          && ['git clone https://github.com/afcondon/grid-explorer', 'cd grid-explorer', 'make', 'make run'].every((c) => wide.lines.map(commandOf).includes(c))
          && wide.lines.includes(landingLines.find((l) => l.startsWith('make run')))
          && wide.alive.includes('http://localhost:3034/lab/'),
        `${JSON.stringify(wide.needs)} / ${JSON.stringify(landingNeeds)}; ${JSON.stringify(wide.lines)}`);
      check(`${label}: it links the repository`, wide.repository === 'https://github.com/afcondon/grid-explorer', wide.repository);
      const downloads = wide.downloads;
      check(`${label}: before the build instructions it offers the ready-to-run archives, the two the doors link, with their start commands`,
        downloads.before && downloads.python.endsWith('/releases/download/v1.0.0/grid-explorer-python-v1.0.0.tar.gz') && downloads.julia.endsWith('/releases/download/v1.0.0/grid-explorer-julia-v1.0.0.tar.gz')
          && landingHtml.includes(`href="${downloads.python}"`) && julia.includes(`href="${downloads.julia}"`)
          && downloads.text.includes('python3 run.py') && downloads.text.includes('julia run.jl'),
        JSON.stringify(downloads));
      check(`${label}: it names the Julia demo's run lines, the Julia door's, and links each door's instructions`,
        juliaLines.includes('make web julia') && juliaLines.includes('make run-julia')
          && wide.julia.includes('make web julia and make run-julia, then http://localhost:3036/lab/')
          && wide.pyRun === `${origin}/py/#run` && wide.jlRun === `${origin}/jl/#run`,
        `${wide.julia} ${wide.pyRun} ${wide.jlRun}`);
      const answers = await Promise.all([wide.replay, wide.overview, wide.pyRun.split('#')[0], wide.jlRun.split('#')[0], new URL('../video/lab-loop.mp4', `${origin}/lab/`).href, new URL('../images/lab-loop.jpg', `${origin}/lab/`).href]
        .map(async (u) => [u, u ? (await fetch(u, { method: 'HEAD' }).catch(() => ({ status: 0 }))).status : 0]));
      check(`${label}: the replay and the overview are its ways on, and they, the recording and its still answer 200`,
        wide.replay === `${origin}/py/stepper/` && wide.overview === `${origin}/` && answers.every(([, st]) => st === 200), answers.map(([u, st]) => `${u} ${st}`).join(', '));
      check(`${label}: it is set in the landing page's type`, /Plex Sans/.test(wide.font), wide.font);
      const jargon = [...wide.prose.matchAll(/[^.]{0,40}\b(seams?|columns?)\b[^.]{0,30}/gi)].map((m) => m[0].trim());
      check(`${label}: its prose says neither "seam" nor "column"`, jargon.length === 0, jargon.join(' | '));
      const narrow = await awayPage(origin, label, 390);
      check(`${label}: at 390 wide it is the same page, nothing wider than the window`, narrow.away && narrow.heading === wide.heading && narrow.wide <= 0 && wide.wide <= 0, `${narrow.wide} ${wide.wide}`);
    };
    await awayChecks(`http://127.0.0.1:${lonePort}`, 'API down behind serve.mjs');

    // Reduced motion: the still, not the film.
    const calm = await newPage(browser);
    await calm.emulateMediaFeatures([{ name: 'prefers-reduced-motion', value: 'reduce' }]);
    await calm.goto(`http://127.0.0.1:${lonePort}/lab/`, { waitUntil: 'networkidle0' });
    await calm.waitForSelector('#no-api', { timeout: 15000 }).catch(() => null);
    const calmSeen = await calm.evaluate(() => ({
      video: getComputedStyle(document.querySelector('#no-api video')).display,
      still: getComputedStyle(document.querySelector('#no-api .ge-away-still')).display,
    })).catch((e) => ({ error: String(e) }));
    check('with reduced motion the Lab with no API shows the still, not the recording', calmSeen.video === 'none' && calmSeen.still === 'block', JSON.stringify(calmSeen));
    await calm.close();

    // A static host: every file as it is, and its index page with 200 for any
    // path it does not know (Cloudflare Pages with no 404.html); or a server
    // that is there and failing, a 500 with a page, not JSON.
    const PUBLIC = path.join(ROOT, 'columns/web/public');
    const fileServer = (mode) => http.createServer((req, res) => {
      const pathname = decodeURIComponent(new URL(req.url, 'http://x').pathname);
      if (mode === 'broken' && pathname.startsWith('/api/')) { res.writeHead(500, { 'content-type': 'text/html' }).end('<h1>Internal Server Error</h1>'); return; }
      let file = path.join(PUBLIC, pathname.endsWith('/') ? `${pathname}index.html` : pathname);
      if (!file.startsWith(PUBLIC) || !fs.existsSync(file) || !fs.statSync(file).isFile()) file = path.join(PUBLIC, 'index.html');
      const type = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.mp4': 'video/mp4', '.jpg': 'image/jpeg', '.woff2': 'font/woff2' }[path.extname(file)] ?? 'application/octet-stream';
      res.writeHead(200, { 'content-type': type });
      if (req.method === 'HEAD') res.end(); else fs.createReadStream(file).pipe(res);
    });
    const listen = (server) => new Promise((resolve) => server.listen(0, '127.0.0.1', () => resolve(server.address().port)));
    const hosted = fileServer('fallback');
    const broken = fileServer('broken');
    const hostedPort = await listen(hosted);
    const brokenPort = await listen(broken);
    try {
      await awayChecks(`http://127.0.0.1:${hostedPort}`, 'a static host');
      const failing = await newPage(browser);
      await failing.goto(`http://127.0.0.1:${brokenPort}/lab/`, { waitUntil: 'networkidle0' });
      await failing.waitForSelector('#no-api, #error-message', { timeout: 15000 }).catch(() => null);
      const failed = await failing.evaluate(() => ({ away: !!document.querySelector('#no-api'), error: document.querySelector('#error-message')?.textContent ?? null }));
      check('a server that answers /api with a 500 and no JSON is an error, said with its status, not the page for no API',
        !failed.away && (failed.error ?? '').includes('status 500'), JSON.stringify(failed));
      await failing.close();
    } finally {
      hosted.close();
      broken.close();
    }
  }

  // 9. nothing went wrong quietly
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
