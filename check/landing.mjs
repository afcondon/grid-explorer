// The landing page (columns/web/public/index.html): every file it names is
// there, it names nothing off the site, it links to both demos, and its clip
// is a local, faststart MP4 with a poster. (That serve.mjs answers the clip's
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

const html = fs.readFileSync(path.join(root, 'index.html'), 'utf8');
const css = fs.readFileSync(path.join(root, 'landing.css'), 'utf8');

const named = [
  ...[...html.matchAll(/\b(?:src|href|poster)="([^"#][^"]*)"/g)].map((m) => m[1]),
  ...[...html.matchAll(/\bsrcset="([^"]*)"/g)].flatMap((m) => m[1].split(',').map((part) => part.trim().split(/\s+/)[0])),
  ...[...css.matchAll(/url\(\s*["']?([^"')]+)["']?\s*\)/g)].map((m) => m[1]),
].filter((ref) => !ref.startsWith('data:') && !ref.startsWith('#') && !ref.startsWith('%23'));

// Links out of the site are allowed in <a>; nothing the page loads may be.
const loaded = named.filter((ref) => !/^https?:/.test(ref));
const outward = named.filter((ref) => /^https?:/.test(ref));
const anchorsOut = [...html.matchAll(/<a\b[^>]*\bhref="(https?:[^"]*)"/g)].map((m) => m[1]);
check('the page loads nothing from another site', outward.every((ref) => anchorsOut.includes(ref)), outward.filter((ref) => !anchorsOut.includes(ref)).join(' '));

const missing = loaded.filter((ref) => {
  const target = path.join(root, ref.split('#')[0].split('?')[0]);
  const file = ref.endsWith('/') ? path.join(target, 'index.html') : target;
  return !fs.existsSync(file);
});
check('every file the page names exists', missing.length === 0, missing.join(' '));
check('it names more than a handful of files', loaded.length >= 8, `${loaded.length}`);
check('it links to the Stepper and the Lab, relatively', html.includes('href="stepper/"') && html.includes('href="lab/"'));
check('it has no script', !/<script\b/i.test(html));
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
check('it is in "Step through it", with a caption that says it is a recording of the Stepper',
  /<section id="step"[\s\S]*?<video\b[\s\S]*?<figcaption[^>]*>A recording of the Stepper[\s\S]*?<\/section>/.test(live));

console.log(failed === 0 ? '\nlanding check: all passed' : `\nlanding check: ${failed} failed`);
process.exit(failed === 0 ? 0 : 1);
