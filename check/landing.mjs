// The static pages: the landing page (columns/web/public/index.html), the
// static part of The Relays (stepper/index.html: the section #how, on how
// the replay works) and how/, which only sends its visitors to that section.
// Every file each names is there, none loads anything off the site, and only
// The Relays has a script (its own bundle). The landing page tells the
// Pythia story: its claim names Pythia and pandapower, it leads with running
// the demo and points to the replay from one section near the end; its code
// is verbatim from the files it names (so the page cannot drift from the
// code), its line counts are recounted here and its timings are the README's;
// its loop of the Lab is a small local MP4 that plays like a GIF, with a
// still for reduced motion. #how quotes the recording's own figures. (That
// serve.mjs answers the loop's byte ranges is
// checked in check/page.mjs, which runs the server.)
//
//   node check/landing.mjs        (part of `make check`)
//
// Plain file checks: the page is static HTML and CSS with no script.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const repo = path.join(path.dirname(fileURLToPath(import.meta.url)), '..');
const root = path.join(repo, 'columns', 'web', 'public');
let failed = 0;
const check = (name, ok, detail) => {
  if (!ok) failed += 1;
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${detail ? `  (${detail})` : ''}`);
};

// The checks every static page of the site gets: everything it loads is on
// the site and there, and it has no script.
const staticPage = (rel, label, { stylesheet = path.join(root, 'landing.css'), script = null, handful = 6 } = {}) => {
  const html = fs.readFileSync(path.join(root, rel), 'utf8');
  const dir = path.dirname(path.join(root, rel));
  const css = fs.readFileSync(stylesheet, 'utf8');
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
  // A file the build writes (a bundle, the copied stylesheet) is there once
  // `make` has run; the stylesheet's own references resolve from the page's
  // directory, where the copy sits.
  const missing = [...loaded.filter((ref) => !exists(dir, ref)), ...fromCss.filter((ref) => !exists(script ? dir : root, ref))];
  check(`${label}: every file it names exists`, missing.length === 0, missing.join(' '));
  check(`${label}: it names at least ${handful} files`, loaded.length >= handful, `${loaded.length}`);
  const scripts = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)].map((m) => ({ src: (/\bsrc="([^"]*)"/.exec(m[1]) ?? [])[1] ?? null, body: m[2].trim() }));
  if (script) check(`${label}: its one script is its own bundle, ${script}`, scripts.length === 1 && scripts[0].src === script && scripts[0].body === '', JSON.stringify(scripts));
  else check(`${label}: it has no script`, scripts.length === 0);
  return html;
};

const html = staticPage('index.html', 'the landing page');
const live = html.replace(/<!--[\s\S]*?-->/g, '');
const section = (id) => (new RegExp(`<section id="${id}"[\\s\\S]*?</section>`).exec(live) ?? [''])[0];
check('it links to The Relays (stepper/), the Lab and how the replay works (stepper/#how), relatively, and not to the old how/',
  html.includes('href="stepper/"') && html.includes('href="lab/"') && html.includes('href="stepper/#how"') && !html.includes('href="how/"'));
check('its claim names Pythia and pandapower, and the line under it says why pandapower and that the demo runs on your machine',
  /<p class="claim">A demo of <a href="https:\/\/github\.com\/afcondon\/Pythia">Pythia<\/a>, a Python backend for PureScript\. Write PureScript; use pandapower\.<\/p>/.test(html)
  && /<p class="held">pandapower is a power-systems library with no equivalent in JavaScript\. The demo runs on your own machine/.test(html));
check('it leads with running the demo, not with the replay',
  /<div class="head">[\s\S]*?<p class="lead-links"><a class="primary" href="#run">/.test(live));
check('the replay is pointed to from one section near the end, with The Relays and its #how',
  section('replay').includes('href="stepper/"') && section('replay').includes('href="stepper/#how"')
  && ['what', 'seam', 'python', 'why', 'others'].every((id) => section(id) && !section(id).includes('href="stepper/')));
check('"Try it in your browser": short, the replay named as such and by its page\'s name, with The Relays and its #how, and no relay or Glassbox detail',
  /<h2 id="replay-h">Try it in your browser<\/h2>/.test(section('replay')) && section('replay').includes('a replay of the demo, on a page called The Relays')
  && /<a class="secondary" href="stepper\/">Open The Relays<\/a><a class="quiet" href="stepper\/#how">How the replay works<\/a>/.test(section('replay'))
  && !/Glassbox|relay|state machine|<img/i.test(section('replay').replace(/The Relays/g, '').replace(/replay/g, '')));
check('the two pandapower tools "What is simplified" names are the ones the foreign file calls, on a network from pandapower.networks',
  ((f) => f.includes('pp.runpp(net') && f.includes('run_contingency(net') && f.includes('import pandapower.networks as pn'))(fs.readFileSync(path.join(repo, 'columns/python/ffi-py/Grid_Pandapower_foreign.py'), 'utf8'))
  && section('limits').includes('two of pandapower’s tools, its AC power flow and its contingency analysis, on one of the test networks it ships'));
check('the hero points to it, and the nav names The Relays beside the Lab, both pages',
  /<a class="quiet" href="#replay">or try it in your browser<\/a>/.test(live) && /<nav[^>]*>[\s\S]*?<a href="lab\/">Lab<\/a><a href="stepper\/">The Relays<\/a><\/nav>/.test(live));
check('section 2 is "Bridging PureScript analysis code to pandapower", with the four operations as a list, and the nav calls it "The bridge"',
  /<h2 id="seam-h">Bridging PureScript analysis code to pandapower<\/h2>/.test(section('seam'))
  && ['describe', 'solve', 'flows', 'sweep'].every((op) => new RegExp(`<li><code>${op}</code>: `).test(section('seam')))
  && /<a href="#seam">The bridge<\/a>/.test(live));
// The words a visitor reads say "bridge", "binding" or "the Python side", not
// the codebase's own "seam" and "column": prose only, with code, file-path
// labels, the drawing and paths such as columns/python left out.
const prose = (page) => page.replace(/<!--[\s\S]*?-->/g, '').replace(/<head>[\s\S]*?<\/head>/, '')
  .replace(/<(pre|code|svg|figcaption)\b[\s\S]*?<\/\1>/g, ' ').replace(/<[^>]+>/g, ' ').replace(/\S*\b(columns|ffi-py|src)\/\S*/g, ' ');
const jargon = (page) => [...prose(page).matchAll(/[^.]{0,40}\b(seams?|columns?)\b[^.]{0,30}/gi)].map((m) => m[0].trim());
check('the landing page\'s prose says neither "seam" nor "column"', jargon(html).length === 0, jargon(html).join(' | '));
const relaysHtml = fs.readFileSync(path.join(root, 'stepper', 'index.html'), 'utf8');
check('nor does The Relays\' section on how the replay works', jargon(relaysHtml).length === 0, jargon(relaysHtml).join(' | '));
// The hidden words too: a search result shows the description.
const descriptions = [html, relaysHtml].map((page) => (/<meta name="description" content="([^"]*)"/.exec(page) ?? ['', ''])[1]);
const describedJargon = descriptions.flatMap((d) => [...d.matchAll(/[^.]{0,40}\b(seams?|columns?)\b[^.]{0,30}/gi)].map((m) => m[0].trim()));
check('nor do the two pages\' meta descriptions', descriptions.every((d) => d.length > 40) && describedJargon.length === 0, describedJargon.join(' | '));
// The page is called The Relays wherever a visitor reads it: no "Stepper" in
// the prose of either page (a module name in <code>, such as Grid.Stepper,
// and the URL stepper/ are not prose).
const stepperWord = (page) => [...prose(page).matchAll(/[^.]{0,30}\bStepper\b[^.]{0,30}/g)].map((m) => m[0].trim());
check('neither page\'s prose says "Stepper"', [html, relaysHtml].every((page) => stepperWord(page).length === 0), [html, relaysHtml].flatMap(stepperWord).join(' | '));
check('the sections run in the order of the story',
  ['what', 'seam', 'python', 'why', 'others', 'run', 'limits', 'replay', 'credits'].map((id) => live.indexOf(`<section id="${id}"`)).every((at, i, all) => at > 0 && (i === 0 || at > all[i - 1])));
check('"Run the demo" links the public repository and starts its commands with the clone',
  section('run').includes('<a href="https://github.com/afcondon/grid-explorer">github.com/afcondon/grid-explorer</a>')
  && /<pre><code>git clone https:\/\/github\.com\/afcondon\/grid-explorer\ncd grid-explorer\nmake /.test(section('run'))
  && fs.readFileSync(path.join(repo, 'README.md'), 'utf8').includes('git clone https://github.com/afcondon/grid-explorer\ncd grid-explorer\nmake '));
check('Pythia is credited with a link to its repository', /<dt>Pythia<\/dt><dd>[^<]*<code>purepy<\/code>[^<]*<a href="https:\/\/github\.com\/afcondon\/Pythia">/.test(section('credits')));
check('it never calls the replay the demo', !/Stepper is the demo|Relays are the demo|replay is the demo|the demo to use/i.test(html));
check('"What is simplified": a friendly opening and at most four items, the last that agreement is not correctness',
  /<h2 id="limits-h">What is simplified<\/h2>/.test(section('limits')) && !/It is fair to call it/.test(section('limits'))
  && section('limits').includes('The power flows are pandapower’s, and they are the real thing')
  && section('limits').includes('the rest of the library would be reached the same way, through the same kind of binding')
  && (section('limits').match(/<li>/g) ?? []).length <= 4
  && section('limits').includes('Python and JavaScript agreeing says the source means the same on both. It does not say the model is right.'));
check('no credit is set over the photograph', !/<figure class="photo">[\s\S]*?<figcaption/.test(html.split('</figure>')[0] + '</figure>'));
check('the photograph is credited in the credits', /<dt>Photograph<\/dt><dd>[^<]*Andrew Condon/.test(html));

// The code on the page is the code in the files. Each block names its file;
// its text, split at the lines that are only an ellipsis (whole lines left
// out), must be found in that file as it stands, line for line.
const unescape = (s) => s.replace(/<[^>]+>/g, '').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, '&');
const excerpts = [...live.matchAll(/<pre class="src" data-source="([^"]+)"><code>([\s\S]*?)<\/code><\/pre>/g)].map((m) => ({ file: m[1], text: unescape(m[2]) }));
const chunksOf = (text) => text.split('\n').reduce((acc, line) => {
  if (/^\s*…\s*$/.test(line)) acc.push([]); else acc[acc.length - 1].push(line);
  return acc;
}, [[]]).filter((c) => c.length > 0).map((c) => c.join('\n'));
const drift = [];
for (const { file, text } of excerpts) {
  const at = path.join(repo, file);
  const source = fs.existsSync(at) ? fs.readFileSync(at, 'utf8') : null;
  for (const chunk of chunksOf(text)) {
    const lines = source?.split('\n') ?? [];
    const want = chunk.split('\n');
    const found = lines.some((_, i) => want.every((w, k) => lines[i + k] === w));
    if (!found) drift.push(`${file}: "${want[0].trim().slice(0, 60)}"`);
  }
}
// The Pythia film's code slides quote the same files, under the same rule.
const film = JSON.parse(fs.readFileSync(path.join(repo, 'video', 'pythia.json'), 'utf8'));
const filmQuotes = film.slides.flatMap((s) => (s.source ?? []).map((b) => ({ file: b.file, text: b.lines.join('\n'), slide: s.id })));
for (const { file, text, slide } of filmQuotes) {
  const at = path.join(repo, file);
  const lines = fs.existsSync(at) ? fs.readFileSync(at, 'utf8').split('\n') : [];
  for (const chunk of chunksOf(text)) {
    const want = chunk.split('\n');
    if (!lines.some((_, i) => want.every((w, k) => lines[i + k] === w))) drift.push(`film ${slide}, ${file}: "${want[0].trim().slice(0, 60)}"`);
  }
}
check('the Pythia film quotes code on at least four slides', filmQuotes.length >= 4, `${filmQuotes.length}`);
check('it quotes code from at least eight places, in the four files the story turns on',
  excerpts.length >= 8 && ['core/src/Grid/Solver.purs', 'columns/python/src/Grid/Pandapower.purs', 'columns/python/ffi-py/Grid_Pandapower_foreign.py', 'native/grid_native.py'].every((f) => excerpts.some((e) => e.file === f)),
  `${excerpts.length} blocks`);
check('every line of code on the page and in the Pythia film is in the file it names, as it stands', drift.length === 0, drift.join('; '));
const binding = excerpts.find((e) => e.file === 'columns/python/src/Grid/Pandapower.purs')?.text ?? '';
const bindingFile = fs.readFileSync(path.join(repo, 'columns/python/src/Grid/Pandapower.purs'), 'utf8');
const bindingLines = bindingFile.split('\n').length - (bindingFile.endsWith('\n') ? 1 : 0);
check('the binding is shown with its four foreign imports and its call helper, and its length is the file\'s',
  (binding.match(/^foreign import \w+Impl :: EffectFn1 Json Json$/gm) ?? []).length === 4 && binding.includes('call operation foreignCall')
  && section('seam').includes(`Pandapower.purs, ${bindingLines} lines`), `${bindingLines} lines`);
const seamFile = fs.readFileSync(path.join(repo, 'columns/python/ffi-py/Grid_Pandapower_foreign.py'), 'utf8');
const seamLines = seamFile.split('\n').length - (seamFile.endsWith('\n') ? 1 : 0);
check('the Python file\'s length, as the bridge section says it, is the file\'s', section('seam').includes(`${seamLines} lines`), `${seamLines}`);
check('the calls into pandapower and the foreign imports carry the accent',
  /<b>\s*pp\.runpp\(net, \*\*options\)<\/b>/.test(live) && /<b>\s*run_contingency\(/.test(live) && (live.match(/<b>foreign import /g) ?? []).length >= 4);

// The line counts, counted again: every .purs or .py file under each path a
// row names. "lines" is what wc -l counts; "code" leaves out blank lines and
// lines that are only a comment.
const filesUnder = (rel) => {
  const at = path.join(repo, rel);
  if (!fs.existsSync(at)) return [];
  if (fs.statSync(at).isFile()) return [at];
  return fs.readdirSync(at, { recursive: true }).map((f) => path.join(at, f)).filter((f) => /\.(purs|py)$/.test(f) && fs.statSync(f).isFile());
};
const counted = (files) => files.reduce((n, f) => {
  const text = fs.readFileSync(f, 'utf8');
  const comment = f.endsWith('.py') ? '#' : '--';
  const lines = text.split('\n');
  if (text.endsWith('\n')) lines.pop();
  return { lines: n.lines + lines.length, code: n.code + lines.filter((l) => l.trim() && !l.trim().startsWith(comment)).length };
}, { lines: 0, code: 0 });
const figure = (n) => n.toLocaleString('en');
const rows = [...live.matchAll(/<tr data-count="([^"]+)">([\s\S]*?)<\/tr>/g)];
const wrongCounts = rows.flatMap(([, paths, row]) => {
  const n = counted(paths.split(' ').flatMap(filesUnder));
  const cell = (kind) => (new RegExp(`data-kind="${kind}">([^<]*)<`).exec(row) ?? [])[1];
  return ['lines', 'code'].filter((k) => cell(k) !== figure(n[k])).map((k) => `${paths} ${k}: page ${cell(k)}, counted ${figure(n[k])}`);
});
check('the line counts on the page are the files\' as they stand (four rows)', rows.length === 4 && wrongCounts.length === 0, wrongCounts.join('; '));

// The timings on the page are the README's table, row for row.
const readme = fs.readFileSync(path.join(repo, 'README.md'), 'utf8');
const speed = [...live.matchAll(/<tr data-readme="([^"]+)">([\s\S]*?)<\/tr>/g)];
const wrongTimes = speed.flatMap(([, name, row]) => {
  const line = readme.split('\n').find((l) => l.startsWith(`| ${name} |`));
  if (!line) return [`${name}: not in the README's table`];
  const cells = line.split('|').slice(2, -1).map((c) => c.replace(/\*/g, '').trim());
  const page = [...row.matchAll(/<td>([^<]*)<\/td>/g)].map((m) => m[1].trim());
  const want = [cells[0], cells[1], cells[2]];
  return page.join(' ') === want.join(' ') ? [] : [`${name}: page ${page.join(' ')}, README ${want.join(' ')}`];
});
check('the timings on the page are the README\'s (four rows: whole request, inside pandapower, PureScript share)', speed.length === 4 && wrongTimes.length === 0, wrongTimes.join('; '));
// "Why not just write it in Python?": four costs and four benefits, in the
// same form; the costs' figures folded into <details>, closed; and the
// sentence left showing carries the headline figure, which must be the sum of
// the counted rows and the range of the README's.
const why = section('why');
const costs = (/<ul class="notes costs">([\s\S]*?)<\/ul>/.exec(why) ?? ['', ''])[1];
const buys = (/<ul class="notes buys">([\s\S]*?)<\/ul>/.exec(why) ?? ['', ''])[1];
const items = (list) => (list.match(/<li\b[^>]*><b>[^<]+<\/b><p>/g) ?? []).length;
check('four costs and four benefits, each a bold lead and a short paragraph', items(costs) === 4 && items(buys) === 4, `${items(costs)} costs, ${items(buys)} benefits`);
const folds = [...costs.matchAll(/<details\b([^>]*)>\s*<summary>Details<\/summary>([\s\S]*?)<\/details>/g)];
check('the line counts and the timings are each in a closed <details>, under a "Details" summary',
  folds.length === 2 && folds.every(([, a]) => !/\bopen\b/.test(a)) && folds[0][2].includes('id="lines"') && folds[1][2].includes('id="speed"'));
const countOf = (paths) => counted(paths.split(' ').flatMap(filesUnder)).lines;
const spanOf = (kind, name) => (new RegExp(`data-${kind}="${name}">([^<]*)<`).exec(costs) ?? [])[1];
const psLines = countOf('core/src devices/src') + countOf('api/src columns/python/src');
const headline = { lines: figure(psLines), seam: figure(countOf('columns/python/ffi-py/Grid_Pandapower_foreign.py')), reference: figure(countOf('native/grid_native.py native/protection_native.py')) };
const ratio = (psLines + countOf('columns/python/ffi-py/Grid_Pandapower_foreign.py')) / countOf('native/grid_native.py native/protection_native.py');
check('"More code" says the counted totals and "about five times", and that is the ratio',
  Object.entries(headline).every(([k, v]) => spanOf('sum', k) === v) && /About five times/.test(costs) && Math.round(ratio) === 5,
  `${Object.entries(headline).map(([k, v]) => `${k} ${spanOf('sum', k)}/${v}`).join(', ')}; ratio ${ratio.toFixed(2)}`);
const column = (i) => speed.map(([, , row]) => [...row.matchAll(/<td>([^<]*)<\/td>/g)].map((m) => m[1].trim())[i]).filter(Boolean);
const rangeOf = (cells) => { const n = cells.map((c) => parseFloat(c)); const lo = cells[n.indexOf(Math.min(...n))]; const hi = cells[n.indexOf(Math.max(...n))]; return `${lo} to ${hi}`; };
check('"Some time" says the range of the whole request and of pandapower\'s own time, as the table has them',
  spanOf('range', 'whole') === rangeOf(column(0)) && spanOf('range', 'inside') === rangeOf(column(1)),
  `${spanOf('range', 'whole')} / ${rangeOf(column(0))}; ${spanOf('range', 'inside')} / ${rangeOf(column(1))}`);
check('the worked example is titled and introduced as asked',
  why.includes('<h3>Example of the costs and benefits</h3>') && why.includes('Here’s how this all looks in practice: the code in each language, side by side, showing which limit a loading crosses and how two levels compare.'));
check('the pandapower issue it names is the one the upstream note records',
  live.includes('https://github.com/e2nIEE/pandapower/issues/3388') && fs.readFileSync(path.join(repo, 'upstream/pandapower-run-contingency-cause.md'), 'utf8').includes('e2nIEE/pandapower/issues/3388'));

// The Lab, looping in "What it does": a local MP4, small, that a browser can
// start before it has the whole file, playing like a GIF (autoplay, loop,
// muted, inline, no controls), with a poster; and the same picture as a still,
// shown in its place with reduced motion.
const videos = [...live.matchAll(/<video\b([^>]*)>/g)].map((m) => m[1]);
const attr = (tag, name) => (new RegExp(`\\b${name}="([^"]*)"`).exec(tag) ?? [])[1];
const has = (tag, name) => new RegExp(`\\b${name}(?:[\\s=>]|$)`).test(tag);
check('the page has one video, the loop in "What it does"', videos.length === 1 && /<video\b/.test(section('what')), `${videos.length}`);
const video = videos[0] ?? '';
const src = attr(video, 'src') ?? '';
const poster = attr(video, 'poster') ?? '';
const mp4 = path.join(root, src);
check('its file is local, an MP4, and there', /^[^:/][^:]*\.mp4$/.test(src) && fs.existsSync(mp4), src);
const bytes = src && fs.existsSync(mp4) && fs.statSync(mp4).isFile() ? fs.readFileSync(mp4) : Buffer.alloc(0);
const at = (box) => bytes.indexOf(Buffer.from(box, 'latin1'));
check('it is an MP4 with its index first (faststart), under 2 MB',
  bytes.subarray(4, 8).toString('latin1') === 'ftyp' && at('moov') > 0 && at('moov') < at('mdat') && bytes.length < 2e6, `${(bytes.length / 1e6).toFixed(2)} MB`);
check('its poster is local and there', /\.(jpg|png)$/.test(poster) && !/^https?:/.test(poster) && fs.existsSync(path.join(root, poster)), poster);
check('it plays like a GIF: autoplay, loop, muted, inline, no controls',
  has(video, 'autoplay') && has(video, 'loop') && has(video, 'muted') && has(video, 'playsinline') && !has(video, 'controls'), video.trim());
const css = fs.readFileSync(path.join(root, 'landing.css'), 'utf8');
check('with reduced motion its still is shown instead: an <img> of the poster, swapped in by CSS',
  new RegExp(`<img class="still-frame" src="${poster.replace(/[.]/g, '\\.')}"[^>]*\\balt="[^"]+"`).test(section('what'))
  && /@media \(prefers-reduced-motion: reduce\) \{\s*\.loop video \{ display: none; \}\s*\.loop \.still-frame \{ display: block; \}/.test(css));
check('its caption says it is a recording of the Lab running against pandapower',
  /<figcaption id="loop-cap">A recording of the Lab running against pandapower\./.test(section('what')));
check('nothing on the page is the Pythia film or a "Watch" section', !/grid-explorer-pythia|id="watch"|href="#watch"/.test(live));

// How the replay works: the section #how of The Relays (stepper/index.html),
// static HTML after the app's mount point. The same rules as the landing
// page, but for its one script, the page's own bundle.
const relays = staticPage('stepper/index.html', 'The Relays', { stylesheet: path.join(repo, 'columns/web/style/ge.css'), script: 'bundle.js' });
const howSection = (/<section id="how"[\s\S]*<\/section>\s*<script/.exec(relays) ?? [''])[0];
check('The Relays is its title, and the app mounts in #app, before the section #how',
  /<title>The Relays · Grid Explorer<\/title>/.test(relays) && relays.indexOf('<div id="app"></div>') > 0 && relays.indexOf('<div id="app"></div>') < relays.indexOf('<section id="how"')
  && fs.readFileSync(path.join(repo, 'columns/web/src/GE/Stepper/Main.purs'), 'utf8').includes('HA.selectElement (QuerySelector "#app")'));
const howAnswer = (/<p class="rl-claim" id="how-answer">([\s\S]*?)<\/p>/.exec(howSection) ?? ['', ''])[1];
check('#how opens on the reader\'s question and answers it at once: nothing installed, the relays running in the browser, pandapower\'s answers recorded from the demo',
  /<h2 id="how-h">Where is the Python\?<\/h2>/.test(howSection)
  && ['nothing is installed', 'running in your browser', 'same machine files', 'same PureScript simulation', 'Only pandapower\'s power-flow answers were recorded, from the demo'].every((w) => howAnswer.includes(w)), howAnswer);
const howParts = ['how-why', 'how-compilers', 'how-recorded', 'how-held', 'how-unrecorded', 'how-cannot'];
check('then the six parts, in order: why a replay, one source two compilers, what was recorded, what holds it to the demo, asking for something not recorded, what the replay cannot do',
  howParts.map((id) => howSection.indexOf(`<section id="${id}"`)).every((at, i, all) => at > 0 && (i === 0 || at > all[i - 1])));
check('the architecture is drawn there, wide and narrow, naming the page The Relays',
  /<figure class="arch"[\s\S]*<svg class="wide"[\s\S]*<svg class="narrow"/.test(howSection) && (howSection.match(/>The Relays<\/text>/g) ?? []).length === 2);
check('it links back to the replay and to running the demo', howSection.includes('href="#app"') && howSection.includes('href="../#run"'));
check('its picture of a state not recorded is there', howSection.includes('src="../images/replay-not-recorded.jpg"') && fs.existsSync(path.join(root, 'images/replay-not-recorded.jpg')));
const data = path.join(root, 'stepper', 'data');
const recordings = fs.existsSync(data) ? fs.readdirSync(data).filter((f) => /^lf-\d{3}\.json$/.test(f)) : [];
if (recordings.length === 0) {
  console.log('SKIP  the recording\'s figures: no recordings (run `make` first)');
} else {
  const texts = recordings.map((f) => fs.readFileSync(path.join(data, f)));
  const calls = texts.reduce((n, t) => n + JSON.parse(t).calls.length, 0);
  const megabytes = (texts.reduce((n, t) => n + t.length, 0) / 1e6).toFixed(1);
  check('the figures #how quotes are the recording\'s: 8 files, its count of answers, its size',
    recordings.length === 8 && howSection.includes(`${calls.toLocaleString('en')} recorded answers`) && howSection.includes(`${megabytes} MB as written`) && howSection.includes('2,624 runs'),
    `${recordings.length} files, ${calls} answers, ${megabytes} MB`);
}

// how/ moved: on a plain static host its page sends the visitor on, with a
// link to follow by hand, and nothing else.
const moved = staticPage('how/index.html', 'how/, moved', { handful: 1 });
check('how/ sends its visitors to The Relays\' #how, by a meta refresh and a visible link',
  /<meta http-equiv="refresh" content="0; url=\.\.\/stepper\/#how">/.test(moved) && /<body>[\s\S]*<a href="\.\.\/stepper\/#how">/.test(moved)
  && !/<section\b/.test(moved));

console.log(failed === 0 ? '\nlanding check: all passed' : `\nlanding check: ${failed} failed`);
process.exit(failed === 0 ? 0 : 1);
