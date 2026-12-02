// The static pages: the landing page (columns/web/public/index.html) and how
// the replay works (how/index.html). Every file each names is there, neither
// loads anything off the site or has a script; the landing page says the
// site is a replay of the demo, links to the Stepper, the Lab and how/, and
// its clip is a local, faststart MP4 with a poster; how/ quotes the
// recording's own figures. (That serve.mjs answers the clip's
// byte ranges is checked in check/page.mjs, which runs the server.)
//
//   node check/landing.mjs        (part of `make check`)
//
// Plain file checks: the page is static HTML and CSS with no script.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'columns', 'web', 'public');
let failed = 0;
const check = (name, ok, detail) => {
  if (!ok) failed += 1;
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${detail ? `  (${detail})` : ''}`);
};

// The checks every static page of the site gets: everything it loads is on
// the site and there, and it has no script.
const staticPage = (rel, label) => {
  const html = fs.readFileSync(path.join(root, rel), 'utf8');
  const dir = path.dirname(path.join(root, rel));
  const css = fs.readFileSync(path.join(root, 'landing.css'), 'utf8');
  const named = [
    ...[...html.matchAll(/\b(?:src|href|poster)="([^"#][^"]*)"/g)].map((m) => m[1]),
    ...[...html.matchAll(/\bsrcset="([^"]*)"/g)].flatMap((m) => m[1].split(',').map((part) => part.trim().split(/\s+/)[0])),
  ].filter((ref) => !ref.startsWith('data:') && !ref.startsWith('#') && !ref.startsWith('%23'));
  // The stylesheet's own references resolve against the stylesheet.
  const fromCss = [...css.matchAll(/url\(\s*["']?([^"')]+)["']?\s*\)/g)].map((m) => m[1]).filter((ref) => !ref.startsWith('data:') && !ref.startsWith('%23'));
  // Links out of the site are allowed in <a>; nothing the page loads may be.
  const loaded = named.filter((ref) => !/^https?:/.test(ref));
  const outward = named.filter((ref) => /^https?:/.test(ref));
  const anchorsOut = [...html.matchAll(/<a\b[^>]*\bhref="(https?:[^"]*)"/g)].map((m) => m[1]);
  check(`${label}: it loads nothing from another site`, outward.every((ref) => anchorsOut.includes(ref)), outward.filter((ref) => !anchorsOut.includes(ref)).join(' '));
  const exists = (base, ref) => {
    const target = path.join(base, ref.split('#')[0].split('?')[0]);
    const file = ref.split('#')[0].endsWith('/') || ref.split('#')[0] === '' ? path.join(target, 'index.html') : target;
    return fs.existsSync(file);
  };
  const missing = [...loaded.filter((ref) => !exists(dir, ref)), ...fromCss.filter((ref) => !exists(root, ref))];
  check(`${label}: every file it names exists`, missing.length === 0, missing.join(' '));
  check(`${label}: it names more than a handful of files`, loaded.length >= 6, `${loaded.length}`);
  check(`${label}: it has no script`, !/<script\b/i.test(html));
  return html;
};

const html = staticPage('index.html', 'the landing page');
check('it links to the Stepper, the Lab and how the replay works, relatively',
  html.includes('href="stepper/"') && html.includes('href="lab/"') && html.includes('href="how/"'));
check('its claim names Pythia and pandapower, and the line under it says the site is a replay',
  /<p class="claim">A demo of Pythia, a Python backend for PureScript[^<]*pandapower/.test(html) && /<p class="held">The demo runs on your own machine\. This site is a replay of it/.test(html));
check('it never calls the Stepper the demo', !/Stepper is the demo|the demo to use/i.test(html));
check('no credit is set over the photograph', !/<figure class="photo">[\s\S]*?<figcaption/.test(html.split('</figure>')[0] + '</figure>'));
check('the photograph is credited in the credits', /<dt>Photograph<\/dt><dd>[^<]*Andrew Condon/.test(html));

// The clip in "Step through it": a local MP4, small enough to commit, that a
// browser can start before it has the whole file, with a poster, and that
// plays only when asked.
const live = html.replace(/<!--[\s\S]*?-->/g, '');
const videos = [...live.matchAll(/<video\b([^>]*)>/g)].map((m) => m[1]);
const attr = (tag, name) => (new RegExp(`\\b${name}="([^"]*)"`).exec(tag) ?? [])[1];
const has = (tag, name) => new RegExp(`\\b${name}(?:[\\s=>]|$)`).test(tag);
check('the page has one video', videos.length === 1, `${videos.length}`);
const video = videos[0] ?? '';
const src = attr(video, 'src') ?? '';
const poster = attr(video, 'poster') ?? '';
const mp4 = path.join(root, src);
check('its file is local, an MP4, and there', /^[^:/][^:]*\.mp4$/.test(src) && fs.existsSync(mp4), src);
const bytes = src && fs.existsSync(mp4) && fs.statSync(mp4).isFile() ? fs.readFileSync(mp4) : Buffer.alloc(0);
const at = (box) => bytes.indexOf(Buffer.from(box, 'latin1'));
check('it is an MP4 with its index first (faststart), under 6 MB',
  bytes.subarray(4, 8).toString('latin1') === 'ftyp' && at('moov') > 0 && at('moov') < at('mdat') && bytes.length < 6e6, `${(bytes.length / 1e6).toFixed(2)} MB`);
check('its poster is local and there', /\.(jpg|png)$/.test(poster) && !/^https?:/.test(poster) && fs.existsSync(path.join(root, poster)), poster);
check('it has controls, is muted, plays inline, loads only its metadata, and never plays by itself',
  has(video, 'controls') && has(video, 'muted') && has(video, 'playsinline') && attr(video, 'preload') === 'metadata' && !has(video, 'autoplay'), video.trim());
check('it is in "Step through the replay", with a caption that says it is a recording of the replay',
  /<section id="step"[\s\S]*?<video\b[\s\S]*?<figcaption[^>]*>A recording of the replay[\s\S]*?<\/section>/.test(live));

// How the replay works (how/): the same rules, links back to both, its
// picture there, and the recording's figures as the page quotes them.
const how = staticPage('how/index.html', 'how the replay works');
check('it links back to the replay and to running the demo', how.includes('href="../stepper/"') && how.includes('href="../#run"'));
check('its picture of a state not recorded is there', how.includes('src="../images/replay-not-recorded.jpg"') && fs.existsSync(path.join(root, 'images/replay-not-recorded.jpg')));
const data = path.join(root, 'stepper', 'data');
const recordings = fs.existsSync(data) ? fs.readdirSync(data).filter((f) => /^lf-\d{3}\.json$/.test(f)) : [];
if (recordings.length === 0) {
  console.log('SKIP  the recording\'s figures: no recordings (run `make` first)');
} else {
  const texts = recordings.map((f) => fs.readFileSync(path.join(data, f)));
  const calls = texts.reduce((n, t) => n + JSON.parse(t).calls.length, 0);
  const megabytes = (texts.reduce((n, t) => n + t.length, 0) / 1e6).toFixed(1);
  check('the figures it quotes are the recording\'s: 8 files, its count of answers, its size',
    recordings.length === 8 && how.includes(`${calls.toLocaleString('en')} recorded answers`) && how.includes(`${megabytes} MB as written`) && how.includes('2,624 runs'),
    `${recordings.length} files, ${calls} answers, ${megabytes} MB`);
}

console.log(failed === 0 ? '\nlanding check: all passed' : `\nlanding check: ${failed} failed`);
process.exit(failed === 0 ? 0 : 1);
