// The page, checked in a headless browser against a real API.
//
//   node check/page.mjs          (after `make`; or `make check-page`)
//
// Starts the API and the page server on spare ports, drives the page the way
// a visitor would, and fails on the first thing that is not so:
//
//   1. the network loads: 30 buses and 41 branches drawn, total load shown;
//   2. the load factor moves it: a different operating point, a different load;
//   3. N-1 reports what the API's README says it reports at 0.7;
//   4. breaking a line recomputes: take out line 35, simulate, and the three
//      lines the cascade trips are drawn out of service, with the load shed
//      in the status line and the statistics those of the network left;
//   5. the browser logged no error.
//
// Uses the Chrome that is installed; set CHROME to point at another.
// PAGE_URL=http://host:port checks a page that is already being served.
// SCREENSHOT=file.png also saves the page as it stands after the cascade.

import { spawn } from 'node:child_process';
import { createServer } from 'node:net';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import puppeteer from 'puppeteer-core';

const ROOT = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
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

// PAGE_URL=http://host:port checks a page that is already being served (the
// supervised one, say) instead of starting a private copy.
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

try {
  if (!served) await waitFor(`http://127.0.0.1:${apiPort}/`, 'the API');
  await waitFor(`${pageUrl}/`, 'the page server');
  console.log(`checking ${pageUrl}`);

  browser = await puppeteer.launch({ executablePath: CHROME, headless: true });
  const page = await browser.newPage();
  const errors = [];
  page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
  page.on('pageerror', (e) => errors.push(String(e)));

  const text = (sel) => page.$eval(sel, (el) => el.textContent.trim());
  const count = (sel) => page.$$eval(sel, (els) => els.length);
  const until = (fn, ...args) => page.waitForFunction(fn, { timeout: 30000 }, ...args);

  // 1. the network loads
  await page.goto(`${pageUrl}/`);
  await until(() => document.querySelector('#total-load') || document.querySelector('#error-message'));
  const loadError = await page.$('#error-message');
  check('the network loads', !loadError, loadError ? await text('#error-message') : '');
  if (loadError) throw new Error('the page stopped at its error screen');
  check('30 buses drawn', (await count('#network-container [data-bus-id]')) === 30);
  check('41 branches drawn', (await count('#network-container [data-line-id]')) === 41);
  const loadAt07 = await text('#total-load');
  check('total load at 0.7 is 132.44 MW', loadAt07 === '132.44 MW', loadAt07);

  // 3. N-1 at the default operating point
  await page.click('#run-contingency');
  await until(() => document.querySelector('#contingency-summary'));
  const summary = (await text('#contingency-summary')).replace(/\s+/g, ' ');
  check('N-1 at 0.7: 4 critical, 8 warning, 29 safe',
    summary === '4 Critical8 Warning29 Safe' || summary === '4 Critical 8 Warning 29 Safe', summary);

  // 4. break a line, see it recomputed
  const strokeOf = (id) => page.$eval(`[data-line-id="${id}"]`, (el) => el.getAttribute('stroke'));
  const before = await strokeOf(30);
  await page.$eval('[data-line-id="35"]', (el) => el.dispatchEvent(new MouseEvent('click', { bubbles: true })));
  await until(() => document.querySelector('#simulate-cascade').textContent.includes('(1 lines)'));
  await page.click('#simulate-cascade');
  await until(() => document.querySelector('#status').textContent.startsWith('Cascade:'));
  const status = await text('#status');
  check('line 35 out: 3 more lines lost, 11.55 MW shed', status === 'Cascade: 3 more lines lost, 11.55 MW shed', status);
  const after = await Promise.all([30, 32, 34].map(strokeOf));
  check('the tripped lines 30, 32, 34 are redrawn out of service',
    before !== '#bdbdbd' && after.every((s) => s === '#bdbdbd'), `before ${before}, after ${after.join(' ')}`);
  check('the cascade timeline is drawn', (await count('#cascade-container rect.bar')) === 1);
  const loadAfterCascade = await text('#total-load');
  check('the figures beside the picture are the network after the cascade: 120.89 MW',
    loadAfterCascade === '120.89 MW', loadAfterCascade);
  if (process.env.SCREENSHOT) {
    await page.setViewport({ width: 1280, height: 900 });
    await new Promise((r) => setTimeout(r, 3000)); // let the layout settle
    await page.screenshot({ path: process.env.SCREENSHOT });
  }

  // 2. the load factor moves it (last, because it clears the cascade)
  await page.$eval('#load-factor', (el) => {
    el.value = '1';
    el.dispatchEvent(new Event('change', { bubbles: true }));
  });
  await until((was) => document.querySelector('#total-load').textContent.trim() !== was, loadAfterCascade);
  const loadAt10 = await text('#total-load');
  check('total load at 1.0 is 189.20 MW', loadAt10 === '189.20 MW', loadAt10);
  check('a new operating point clears the cascade', (await count('#cascade-container rect.bar')) === 0);

  // 5. nothing went wrong quietly
  check('no browser errors', errors.length === 0, errors.join(' | '));
} catch (err) {
  console.log(`FAIL  ${err.message}`);
  failures += 1;
} finally {
  await stop();
}

console.log(failures === 0 ? '\npage check: all passed' : `\npage check: ${failures} failed`);
process.exit(failures === 0 ? 0 : 1);
