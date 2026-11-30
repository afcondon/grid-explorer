// The landing page (columns/web/public/index.html): every file it names is
// there, it names nothing off the site, and it links to both demos.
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

console.log(failed === 0 ? '\nlanding check: all passed' : `\nlanding check: ${failed} failed`);
process.exit(failed === 0 ? 0 : 1);
