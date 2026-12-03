// The static pages of the site, as files:
//
//   /          the hub (index.html): the claim neither door can make alone,
//              the two doors, a small comparison of the two, The Relays
//   /py/       the Python door (py/index.html): Pythia and pandapower; it was
//              the front page until December 2026
//   /jl/       the Julia door (jl/index.html): Jurist and PowerModels.jl
//   /stepper/  the static part of The Relays (its section #how, on how the
//              replay works)
//   /how/      only sends its visitors to that section
//
// Every file each names is there, none loads anything off the site, and only
// The Relays has a script (its own bundle), but for the hub's one inline
// script, which sends the old front page's anchors (/#run, ...) to /py/. The
// doors' code is verbatim from the files it names (so a page cannot drift
// from the code); their line counts are recounted here; every timing and
// figure is the README's or the Julia README's, read from them here. Each
// door's loop of the Lab is a small local MP4 that plays like a GIF, with a
// still for reduced motion, and the Julia door's is its own recording, not
// the Python one. #how quotes the recording's own figures. (That serve.mjs
// serves these pages, and the loop's byte ranges, is checked in
// check/page.mjs, which runs the server.)
//
//   node check/landing.mjs        (part of `make check`)

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const repo = path.join(path.dirname(fileURLToPath(import.meta.url)), '..');
const root = path.join(repo, 'columns', 'web', 'public');
const read = (rel) => fs.readFileSync(path.join(repo, rel), 'utf8');
let failed = 0;
const check = (name, ok, detail) => {
  if (!ok) failed += 1;
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${detail ? `  (${detail})` : ''}`);
};

// The checks every static page of the site gets: everything it loads is on
// the site and there, and it has no script (or only the one it is allowed).
const staticPage = (rel, label, { stylesheet = path.join(root, 'landing.css'), script = null, inline = false, handful = 6 } = {}) => {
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
  // `make` has run; the stylesheet's own references resolve from the
  // stylesheet's directory: the root for landing.css, the page's directory
  // for the copy of ge.css beside a bundle.
  const missing = [...loaded.filter((ref) => !exists(dir, ref)), ...fromCss.filter((ref) => !exists(script ? dir : root, ref))];
  check(`${label}: every file it names exists`, missing.length === 0, missing.join(' '));
  check(`${label}: it names at least ${handful} files`, loaded.length >= handful, `${loaded.length}`);
  // A link into another page's part (../py/#run) lands on an id that page has;
  // a link within the page (#run) on one of its own.
  const ids = (file) => new Set([...fs.readFileSync(file, 'utf8').matchAll(/\bid="([^"]+)"/g)].map((m) => m[1]));
  const own = ids(path.join(root, rel));
  const dangling = [...html.matchAll(/<a\b[^>]*\bhref="([^"]*#[^"]+)"/g)].map((m) => m[1]).filter((ref) => !/^https?:/.test(ref)).filter((ref) => {
    const [page, id] = ref.split('#');
    if (page === '') return !own.has(id) && id !== 'app';
    const target = path.join(dir, page.endsWith('/') ? `${page}index.html` : page);
    return !fs.existsSync(target) || !(ids(target).has(id) || (id === 'app' || id === 'how'));
  });
  check(`${label}: every link to a part of a page lands on an id that page has`, dangling.length === 0, dangling.join(' '));
  const scripts = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)].map((m) => ({ src: (/\bsrc="([^"]*)"/.exec(m[1]) ?? [])[1] ?? null, body: m[2].trim() }));
  if (script) check(`${label}: its one script is its own bundle, ${script}`, scripts.length === 1 && scripts[0].src === script && scripts[0].body === '', JSON.stringify(scripts));
  else if (inline) check(`${label}: its one script is inline, loads nothing, and is short`, scripts.length === 1 && scripts[0].src === null && scripts[0].body.length < 700, JSON.stringify(scripts.map((x) => x.body.length)));
  else check(`${label}: it has no script`, scripts.length === 0);
  return html;
};

// ---------------------------------------------------------------- shared rules

const sectionOf = (live) => (id) => (new RegExp(`<section id="${id}"[\\s\\S]*?</section>`).exec(live) ?? [''])[0];
// The words a visitor reads say "bridge", "binding" or "the Python side", not
// the codebase's own "seam" and "column": prose only, with code, file-path
// labels, the drawing and paths such as columns/python left out.
const prose = (page) => page.replace(/<!--[\s\S]*?-->/g, '').replace(/<head>[\s\S]*?<\/head>/, '')
  .replace(/<(pre|code|svg|figcaption|script)\b[\s\S]*?<\/\1>/g, ' ').replace(/<[^>]+>/g, ' ').replace(/\S*\b(columns|ffi-py|src)\/\S*/g, ' ');
const jargon = (page) => [...prose(page).matchAll(/[^.]{0,40}\b(seams?|columns?)\b[^.]{0,30}/gi)].map((m) => m[0].trim());
// The page is called The Relays wherever a visitor reads it: no "Stepper".
const stepperWord = (page) => [...prose(page).matchAll(/[^.]{0,30}\bStepper\b[^.]{0,30}/g)].map((m) => m[0].trim());
// "Simulation" names what the demo does, never the replay; on the doors and
// the hub it is not said at all outside code.
const simulationWord = (page) => [...prose(page).matchAll(/[^.]{0,30}\bsimulat\w*[^.]{0,30}/gi)].map((m) => m[0].trim());
const descriptionOf = (page) => (/<meta name="description" content="([^"]*)"/.exec(page) ?? ['', ''])[1];
// No em-dashes in what a visitor reads.
const dashes = (page) => [...prose(page).matchAll(/[^.]{0,30}—[^.]{0,30}/g)].map((m) => m[0].trim());

// The code on a page is the code in the files. Each block names its file;
// its text, split at the lines that are only an ellipsis (whole lines left
// out), must be found in that file as it stands, line for line.
const unescape = (s) => s.replace(/<[^>]+>/g, '').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, '&');
const excerptsOf = (live) => [...live.matchAll(/<pre class="src" data-source="([^"]+)"><code>([\s\S]*?)<\/code><\/pre>/g)].map((m) => ({ file: m[1], text: unescape(m[2]) }));
const chunksOf = (text) => text.split('\n').reduce((acc, line) => {
  if (/^\s*…\s*$/.test(line)) acc.push([]); else acc[acc.length - 1].push(line);
  return acc;
}, [[]]).filter((c) => c.length > 0).map((c) => c.join('\n'));
const driftOf = (quotes, tag = '') => quotes.flatMap(({ file, text, slide }) => {
  const at = path.join(repo, file);
  const lines = fs.existsSync(at) ? fs.readFileSync(at, 'utf8').split('\n') : [];
  return chunksOf(text).filter((chunk) => {
    const want = chunk.split('\n');
    return !lines.some((_, i) => want.every((w, k) => lines[i + k] === w));
  }).map((chunk) => `${slide ? `${tag} ${slide}, ` : ''}${file}: "${chunk.split('\n')[0].trim().slice(0, 60)}"`);
});

// Line counts: every .purs, .py or .jl file under each path a row names (or
// only those of `data-ext`). "lines" is what wc -l counts; "code" leaves out
// blank lines and lines that are only a comment.
const filesUnder = (rel, ext = null) => {
  const at = path.join(repo, rel);
  if (!fs.existsSync(at)) return [];
  if (fs.statSync(at).isFile()) return [at];
  const wanted = ext ? new RegExp(`\\.${ext}$`) : /\.(purs|py|jl)$/;
  return fs.readdirSync(at, { recursive: true }).map((f) => path.join(at, f)).filter((f) => wanted.test(f) && fs.statSync(f).isFile());
};
const counted = (files) => files.reduce((n, f) => {
  const text = fs.readFileSync(f, 'utf8');
  const comment = f.endsWith('.purs') ? '--' : '#';
  const lines = text.split('\n');
  if (text.endsWith('\n')) lines.pop();
  return { lines: n.lines + lines.length, code: n.code + lines.filter((l) => l.trim() && !l.trim().startsWith(comment)).length };
}, { lines: 0, code: 0 });
const countOf = (paths, ext = null) => counted(paths.split(' ').flatMap((p) => filesUnder(p, ext))).lines;
const figure = (n) => n.toLocaleString('en');
const countRows = (live) => [...live.matchAll(/<tr data-count="([^"]+)"(?: data-ext="([^"]+)")?>([\s\S]*?)<\/tr>/g)];
const wrongCountsOf = (rows) => rows.flatMap(([, paths, ext, row]) => {
  const n = counted(paths.split(' ').flatMap((p) => filesUnder(p, ext ?? null)));
  const cell = (kind) => (new RegExp(`data-kind="${kind}">([^<]*)<`).exec(row) ?? [])[1];
  return ['lines', 'code'].filter((k) => cell(k) !== figure(n[k])).map((k) => `${paths} ${k}: page ${cell(k)}, counted ${figure(n[k])}`);
});

// ---------------------------------------------------------------- the figures
// Every figure the hub and the Julia door quote, as `<span data-figure="key">`,
// is derived here from the READMEs or the files. A page that says something
// else, or a README that changes, fails the check.
const readme = read('README.md');
const jlReadme = read('columns/julia/README.md');
const flat = (text) => text.replace(/\s+/g, ' ');
const grab = (text, re, label) => { const m = re.exec(flat(text)); if (!m) throw new Error(`not found in ${label}: ${re}`); return m[1]; };
const tableRow = (text, name) => {
  const line = text.split('\n').find((l) => l.startsWith(`| ${name} |`));
  return line ? line.split('|').slice(2, -1).map((c) => c.replace(/\*/g, '').trim()) : null;
};
const startup = (name) => tableRow(jlReadme, name) ?? [];
const cost = (name) => tableRow(jlReadme, name) ?? [];
const binding = { py: 'columns/python/src/Grid/Pandapower.purs', jl: 'columns/julia/src/Grid/PowerModels.purs' };
const foreignFile = { py: 'columns/python/ffi-py/Grid_Pandapower_foreign.py', jl: 'columns/julia/src/Grid/PowerModels.jl' };
const FIGURES = (() => {
  const runpp = parseFloat(grab(readme, /\| `runpp` itself \| ([\d.]+) ms/, 'README'));
  return {
    'solve-py': `about ${Math.round(runpp)} ms`,
    'solve-jl': `about ${grab(jlReadme, /PowerModels solves case30 in about ([\d.]+) ms/, 'columns/julia/README.md')} ms`,
    'n1-py': `${parseFloat(startup('second N-1')[0]).toFixed(2)} s`,
    'n1-jl': `${parseFloat(startup('second N-1')[1]).toFixed(2)} s`,
    'start-py': `${startup('start to answering `GET /`')[0]} s`,
    'start-jl': `${startup('start to answering `GET /`')[1]} s`,
    'bind-py': figure(countOf(binding.py)),
    'bind-jl': figure(countOf(binding.jl)),
    'ffi-py': figure(countOf(foreignFile.py)),
    'ffi-jl': figure(countOf(foreignFile.jl)),
    'analysis-lines': figure(countOf('core/src devices/src')),
    'new-purs': figure(countOf('columns/julia/src', 'purs')),
    'new-jl': figure(countOf('columns/julia/src', 'jl')),
    'tax-n1': `${parseFloat(cost('N-1 (42 solves)')[2]).toFixed(1)}x`,
    'tax-metrics': `${Math.round(parseFloat(cost('metrics (1 solve)')[2]))}x`,
    'pm-version': grab(jlReadme, /\[PowerModels\.jl\]\([^)]*\) ([\d.]+)/, 'columns/julia/README.md'),
    'replay-chars': grab(jlReadme, /Python's answers as text, ([\d,]+) characters/, 'columns/julia/README.md'),
    requests: grab(jlReadme, /answers to (\d+) requests/, 'columns/julia/README.md'),
    'tol-rel': grab(jlReadme, /within (1e-\d+) of each other/, 'columns/julia/README.md'),
    'tol-abs': grab(jlReadme, /of each other, or (1e-\d+) apart/, 'columns/julia/README.md'),
    'worst-rel': grab(jlReadme, /largest relative difference \(over 1e-6 apart\) ([\d.]+e-\d+)/, 'columns/julia/README.md'),
    'same-net': grab(jlReadme, /solve the same network to about (1e-\d+)/, 'columns/julia/README.md'),
    'pp-diff': grab(jlReadme, /by up to ([\d.]+e-\d+) of a value/, 'columns/julia/README.md'),
    precompile: `about ${grab(jlReadme, /precompiles the column \(about (\d+) s\)/, 'columns/julia/README.md')} s`,
    'jurist-merged': grab(jlReadme, /afcondon\/Jurist#15 \(merged (\d+ \w+ \d{4})\)/, 'columns/julia/README.md'),
    'julia-version': grab(jlReadme, /\(Julia ([\d.]+) is what was used\)/, 'columns/julia/README.md'),
    'julia-min': grab(jlReadme, /needs julia \(([\d.]+) or later\)/, 'columns/julia/README.md'),
  };
})();
const figuresOn = (live) => [...live.matchAll(/<span data-figure="([^"]+)">([^<]*)<\/span>/g)].map((m) => ({ key: m[1], text: m[2] }));
const checkFigures = (label, live, wanted) => {
  const on = figuresOn(live);
  const wrong = on.filter(({ key, text }) => FIGURES[key] !== text).map(({ key, text }) => `${key}: page "${text}", source "${FIGURES[key]}"`);
  check(`${label}: every figure it quotes is the README's or the files' (${on.length} figures)`, on.length > 0 && wrong.length === 0, wrong.join('; '));
  const keys = new Set(on.map((f) => f.key));
  check(`${label}: it quotes ${wanted.join(', ')}`, wanted.every((k) => keys.has(k)), wanted.filter((k) => !keys.has(k)).join(' '));
};

// ---------------------------------------------------------------- the Python door

const html = staticPage('py/index.html', 'the Python door (py/)');
const live = html.replace(/<!--[\s\S]*?-->/g, '');
const section = sectionOf(live);
check('the Python door links to The Relays, the Lab and how the replay works, relatively, and not to the old how/',
  html.includes('href="../stepper/"') && html.includes('href="../lab/"') && html.includes('href="../stepper/#how"') && !/href="(\.\.\/)?how\/"/.test(html));
check('it links back to the hub (Overview) and across to the Julia door', html.includes('<a href="../">Overview</a>') && html.includes('href="../jl/"'));
check('its claim names Pythia and pandapower, and the line under it says why pandapower and that the demo runs on your machine',
  /<p class="claim">A demo of <a href="https:\/\/github\.com\/afcondon\/Pythia">Pythia<\/a>, a Python backend for PureScript\. Write PureScript; use pandapower\.<\/p>/.test(html)
  && /<p class="held">pandapower is a power-systems library with no equivalent in JavaScript\. The demo runs on your own machine/.test(html));
check('it leads with running the demo, not with the replay',
  /<div class="head">[\s\S]*?<p class="lead-links"><a class="primary" href="#run">/.test(live));
check('the replay is pointed to from one section near the end, with The Relays and its #how',
  section('replay').includes('href="../stepper/"') && section('replay').includes('href="../stepper/#how"')
  && ['what', 'seam', 'python', 'why', 'others'].every((id) => section(id) && !section(id).includes('href="../stepper/')));
check('"Try it in your browser": short, the replay named as such and by its page\'s name, with The Relays and its #how, and no relay or Glassbox detail',
  /<h2 id="replay-h">Try it in your browser<\/h2>/.test(section('replay')) && section('replay').includes('a replay of the demo, on a page called The Relays')
  && /<a class="secondary" href="\.\.\/stepper\/">Open The Relays<\/a><a class="quiet" href="\.\.\/stepper\/#how">How the replay works<\/a>/.test(section('replay'))
  && !/Glassbox|relay|state machine|<img/i.test(section('replay').replace(/The Relays/g, '').replace(/replay/g, '')));
check('the two pandapower tools "What is simplified" names are the ones the foreign file calls, on a network from pandapower.networks',
  ((f) => f.includes('pp.runpp(net') && f.includes('run_contingency(net') && f.includes('import pandapower.networks as pn'))(read(foreignFile.py))
  && section('limits').includes('two of pandapower’s tools, its AC power flow and its contingency analysis, on one of the test networks it ships'));
check('the hero points to it, and the nav names the hub, then The Relays beside the Lab, both pages',
  /<a class="quiet" href="#replay">or try it in your browser<\/a>/.test(live) && /<nav[^>]*><a href="\.\.\/">Overview<\/a>[\s\S]*?<a href="\.\.\/lab\/">Lab<\/a><a href="\.\.\/stepper\/">The Relays<\/a><\/nav>/.test(live));
check('section 2 is "Bridging PureScript analysis code to pandapower", with the four operations as a list, and the nav calls it "The bridge"',
  /<h2 id="seam-h">Bridging PureScript analysis code to pandapower<\/h2>/.test(section('seam'))
  && ['describe', 'solve', 'flows', 'sweep'].every((op) => new RegExp(`<li><code>${op}</code>: `).test(section('seam')))
  && /<a href="#seam">The bridge<\/a>/.test(live));
check('the Python door\'s prose says neither "seam" nor "column"', jargon(html).length === 0, jargon(html).join(' | '));
const relaysHtml = fs.readFileSync(path.join(root, 'stepper', 'index.html'), 'utf8');
check('nor does The Relays\' section on how the replay works', jargon(relaysHtml).length === 0, jargon(relaysHtml).join(' | '));
check('neither page\'s prose says "Stepper"', [html, relaysHtml].every((page) => stepperWord(page).length === 0), [html, relaysHtml].flatMap(stepperWord).join(' | '));
check('the sections run in the order of the story',
  ['what', 'seam', 'python', 'why', 'others', 'run', 'limits', 'replay', 'credits'].map((id) => live.indexOf(`<section id="${id}"`)).every((at, i, all) => at > 0 && (i === 0 || at > all[i - 1])));
check('"Run the demo" links the public repository and starts its commands with the clone',
  section('run').includes('<a href="https://github.com/afcondon/grid-explorer">github.com/afcondon/grid-explorer</a>')
  && /<pre><code>git clone https:\/\/github\.com\/afcondon\/grid-explorer\ncd grid-explorer\nmake /.test(section('run'))
  && readme.includes('git clone https://github.com/afcondon/grid-explorer\ncd grid-explorer\nmake '));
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

const excerpts = excerptsOf(live);
const drift = driftOf(excerpts);
// The Pythia film's code slides quote the same files, under the same rule.
const film = JSON.parse(read('video/pythia.json'));
const filmQuotes = film.slides.flatMap((s) => (s.source ?? []).map((b) => ({ file: b.file, text: b.lines.join('\n'), slide: s.id })));
drift.push(...driftOf(filmQuotes, 'film'));
check('the Pythia film quotes code on at least four slides', filmQuotes.length >= 4, `${filmQuotes.length}`);
check('it quotes code from at least eight places, in the four files the story turns on',
  excerpts.length >= 8 && ['core/src/Grid/Solver.purs', binding.py, foreignFile.py, 'native/grid_native.py'].every((f) => excerpts.some((e) => e.file === f)),
  `${excerpts.length} blocks`);
check('every line of code on the page and in the Pythia film is in the file it names, as it stands', drift.length === 0, drift.join('; '));
const pyBinding = excerpts.find((e) => e.file === binding.py)?.text ?? '';
check('the binding is shown with its four foreign imports and its call helper, and its length is the file\'s',
  (pyBinding.match(/^foreign import \w+Impl :: EffectFn1 Json Json$/gm) ?? []).length === 4 && pyBinding.includes('call operation foreignCall')
  && section('seam').includes(`Pandapower.purs, ${countOf(binding.py)} lines`), `${countOf(binding.py)} lines`);
check('the Python file\'s length, as the bridge section says it, is the file\'s', section('seam').includes(`${countOf(foreignFile.py)} lines`), `${countOf(foreignFile.py)}`);
check('the calls into pandapower and the foreign imports carry the accent',
  /<b>\s*pp\.runpp\(net, \*\*options\)<\/b>/.test(live) && /<b>\s*run_contingency\(/.test(live) && (live.match(/<b>foreign import /g) ?? []).length >= 4);

const rows = countRows(live);
const wrongCounts = wrongCountsOf(rows);
check('the line counts on the page are the files\' as they stand (four rows)', rows.length === 4 && wrongCounts.length === 0, wrongCounts.join('; '));

// The timings on the page are the README's table, row for row.
const speed = [...live.matchAll(/<tr data-readme="([^"]+)">([\s\S]*?)<\/tr>/g)];
const wrongTimes = speed.flatMap(([, name, row]) => {
  const cells = tableRow(readme, name);
  if (!cells) return [`${name}: not in the README's table`];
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
const listOf = (block, kind) => (new RegExp(`<ul class="notes ${kind}">([\\s\\S]*?)<\\/ul>\\s*(?:<h3|<\\/section|<p)`).exec(block) ?? ['', ''])[1];
const costs = listOf(why, 'costs');
const buys = listOf(why, 'buys');
const items = (list) => (list.match(/<li\b[^>]*><b>[^<]+<\/b><p>/g) ?? []).length;
check('four costs and four benefits, each a bold lead and a short paragraph', items(costs) === 4 && items(buys) === 4, `${items(costs)} costs, ${items(buys)} benefits`);
const folds = [...costs.matchAll(/<details\b([^>]*)>\s*<summary>Details<\/summary>([\s\S]*?)<\/details>/g)];
check('the line counts and the timings are each in a closed <details>, under a "Details" summary',
  folds.length === 2 && folds.every(([, a]) => !/\bopen\b/.test(a)) && folds[0][2].includes('id="lines"') && folds[1][2].includes('id="speed"'));
const spanOf = (kind, name) => (new RegExp(`data-${kind}="${name}">([^<]*)<`).exec(costs) ?? [])[1];
const psLines = countOf('core/src devices/src') + countOf('api/src columns/python/src');
const headline = { lines: figure(psLines), seam: figure(countOf(foreignFile.py)), reference: figure(countOf('native/grid_native.py native/protection_native.py')) };
const ratio = (psLines + countOf(foreignFile.py)) / countOf('native/grid_native.py native/protection_native.py');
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
  live.includes('https://github.com/e2nIEE/pandapower/issues/3388') && read('upstream/pandapower-run-contingency-cause.md').includes('e2nIEE/pandapower/issues/3388'));
check('"Run the demo" keeps a marked place for the ready-to-run download, and links none yet',
  /<!-- download: [^>]*-->/.test(sectionOf(html)('run')) && !/\.(zip|tar\.gz|tgz|dmg)"/.test(section('run')));

// The Lab, looping in "What it does": a local MP4, small, that a browser can
// start before it has the whole file, playing like a GIF (autoplay, loop,
// muted, inline, no controls), with a poster; and the same picture as a still,
// shown in its place with reduced motion.
const css = fs.readFileSync(path.join(root, 'landing.css'), 'utf8');
const attr = (tag, name) => (new RegExp(`\\b${name}="([^"]*)"`).exec(tag) ?? [])[1];
const has = (tag, name) => new RegExp(`\\b${name}(?:[\\s=>]|$)`).test(tag);
const loopChecks = (label, page, pageLive, dir, wantSrc, wantCaption) => {
  const videos = [...pageLive.matchAll(/<video\b([^>]*)>/g)].map((m) => m[1]);
  const what = sectionOf(pageLive)('what');
  check(`${label}: one video, the loop in "What it does"`, videos.length === 1 && /<video\b/.test(what), `${videos.length}`);
  const video = videos[0] ?? '';
  const src = attr(video, 'src') ?? '';
  const poster = attr(video, 'poster') ?? '';
  const mp4 = path.join(root, dir, src);
  check(`${label}: its file is local, an MP4, and there (${wantSrc})`, src === wantSrc && fs.existsSync(mp4), src);
  const bytes = src && fs.existsSync(mp4) && fs.statSync(mp4).isFile() ? fs.readFileSync(mp4) : Buffer.alloc(0);
  const at = (box) => bytes.indexOf(Buffer.from(box, 'latin1'));
  check(`${label}: it is an MP4 with its index first (faststart), under 2 MB`,
    bytes.subarray(4, 8).toString('latin1') === 'ftyp' && at('moov') > 0 && at('moov') < at('mdat') && bytes.length < 2e6, `${(bytes.length / 1e6).toFixed(2)} MB`);
  check(`${label}: its poster is local and there`, /\.(jpg|png)$/.test(poster) && !/^https?:/.test(poster) && fs.existsSync(path.join(root, dir, poster)), poster);
  check(`${label}: it plays like a GIF: autoplay, loop, muted, inline, no controls`,
    has(video, 'autoplay') && has(video, 'loop') && has(video, 'muted') && has(video, 'playsinline') && !has(video, 'controls'), video.trim());
  check(`${label}: with reduced motion its still is shown instead: an <img> of the poster, swapped in by CSS`,
    new RegExp(`<img class="still-frame" src="${poster.replace(/[.]/g, '\\.')}"[^>]*\\balt="[^"]+"`).test(what)
    && /@media \(prefers-reduced-motion: reduce\) \{\s*\.loop video \{ display: none; \}\s*\.loop \.still-frame \{ display: block; \}/.test(css));
  check(`${label}: its caption says it is a recording of the Lab running against ${wantCaption}`,
    new RegExp(`<figcaption id="loop-cap">A recording of the Lab running against ${wantCaption.replace(/\./g, '\\.')}\\.`).test(what));
  return { src, bytes };
};
const pyLoop = loopChecks('the Python door\'s loop', html, live, 'py', '../video/lab-loop.mp4', 'pandapower');
check('nothing on the Python door is the Pythia film or a "Watch" section', !/grid-explorer-pythia|id="watch"|href="#watch"/.test(live));

// ---------------------------------------------------------------- the Julia door

const jl = staticPage('jl/index.html', 'the Julia door (jl/)');
const jlLive = jl.replace(/<!--[\s\S]*?-->/g, '');
const jlSection = sectionOf(jlLive);
check('the Julia door\'s claim names Jurist, linked to its repository, and PowerModels.jl',
  /<p class="claim">A demo of <a href="https:\/\/github\.com\/afcondon\/Jurist">Jurist<\/a>, a Julia backend for PureScript\. Write PureScript; use PowerModels\.jl\.<\/p>/.test(jl));
// "a Julia package for steady-state power network optimisation": PowerModels'
// own README says "a Julia/JuMP package for Steady-State Power Network
// Optimization" (0.21.7, the version the Manifest pins).
check('the line under it says what PowerModels.jl is, and that the analysis is the Python demo\'s, unchanged, on your own machine',
  /<p class="held">PowerModels\.jl is a Julia package for steady-state power network optimisation\. This is the <a href="\.\.\/py\/">Python demo<\/a>’s analysis, unchanged, compiled by Jurist instead of Pythia\. It runs on your own machine/.test(jl)
  && /\[\[deps\.PowerModels\]\]\n(?:[^\n]*\n){0,6}version = "0\.21\.7"/.test(read('columns/julia/Manifest.toml')));
check('it leads with running the demo, not with the replay', /<div class="head">[\s\S]*?<p class="lead-links"><a class="primary" href="#run">/.test(jlLive));
check('the nav names the hub, the bridge, running it, the Lab and The Relays',
  /<nav[^>]*><a href="\.\.\/">Overview<\/a><a href="#seam">The bridge<\/a><a href="#run">Run it<\/a><a href="\.\.\/lab\/">Lab<\/a><a href="\.\.\/stepper\/">The Relays<\/a><\/nav>/.test(jlLive));
check('its nine sections run in the order of its story, with "What holds it to the Python demo" third',
  ['what', 'seam', 'held', 'why', 'others', 'run', 'limits', 'replay', 'credits'].map((id) => jlLive.indexOf(`<section id="${id}"`)).every((at, i, all) => at > 0 && (i === 0 || at > all[i - 1]))
  && (jlLive.match(/<section id="/g) ?? []).length === 9
  && ['What it does', 'Bridging PureScript analysis code to PowerModels.jl', 'What holds it to the Python demo', 'Why not just write it in Julia?', 'The other ways to get here', 'Run the demo', 'What is simplified, and what is not checked', 'Try it in your browser', 'Credits']
    .every((h, i) => new RegExp(`<h2 id="[a-z]+-h">${h.replace(/[.?]/g, (c) => `\\${c}`)}</h2>`).test(jlSection(['what', 'seam', 'held', 'why', 'others', 'run', 'limits', 'replay', 'credits'][i]))));
check('the Julia door\'s prose says neither "seam" nor "column", nor "Stepper", nor "simulation"',
  jargon(jl).length === 0 && stepperWord(jl).length === 0 && simulationWord(jl).length === 0, [...jargon(jl), ...stepperWord(jl), ...simulationWord(jl)].join(' | '));
check('nor its meta description', descriptionOf(jl).length > 40 && !/\b(seams?|columns?|simulation)\b/i.test(descriptionOf(jl)), descriptionOf(jl));
check('its prose has no em-dash', dashes(jl).length === 0, dashes(jl).join(' | '));
check('it never calls the replay the demo', !/Relays are the demo|replay is the demo|the demo to use/i.test(jl));

const jlExcerpts = excerptsOf(jlLive);
const jlDrift = driftOf(jlExcerpts);
check('it quotes code from at least eight places: the interface, the binding and its foreign file, the reference',
  jlExcerpts.length >= 8 && ['core/src/Grid/Solver.purs', binding.jl, foreignFile.jl, 'columns/julia/bench/native.jl', 'core/src/Grid/Severity.purs'].every((f) => jlExcerpts.some((e) => e.file === f)),
  `${jlExcerpts.length} blocks`);
check('every line of code on the Julia door is in the file it names, as it stands', jlDrift.length === 0, jlDrift.join('; '));
const jlBindingFile = read(binding.jl);
const jlForeign = (jlBindingFile.match(/^foreign import \w+Impl :: .*$/gm) ?? []);
check('the binding is shown with its foreign imports, all of them (two), and its length is the file\'s',
  jlForeign.length === 2 && jlForeign.every((line) => jlExcerpts.some((e) => e.file === binding.jl && e.text.split('\n').includes(line)))
  && jlSection('seam').includes(`PowerModels.purs, <span data-figure="bind-jl">${countOf(binding.jl)}</span> lines`), `${jlForeign.length} imports`);
check('N-1 is shown as the loop it is: the binding\'s sweep, verbatim, and the page says PowerModels has no contingency analysis',
  jlExcerpts.some((e) => e.file === binding.jl && e.text.includes('sweep s = do') && e.text.includes('outages <- for s.outages'))
  && jlSection('seam').includes('has no contingency analysis, so here <code>sweep</code> is a loop in PureScript')
  && /N-1 is a loop in PureScript/.test(jlReadme) && !/contingenc/i.test(read(foreignFile.jl).replace(/^#.*$/gm, '')));
check('the calls into PowerModels and the foreign imports carry the accent',
  ['update_data!(data, _data', 'propagate_topology_status!', 'compute_ac_pf(', 'calc_branch_flow_ac('].every((call) => new RegExp(`<b>[^<]*${call.replace(/[!(]/g, (c) => `\\${c}`)}`).test(jlLive))
  && (jlLive.match(/<b>foreign import /g) ?? []).length === 2);
const jlFolds = [...jlSection('why').matchAll(/<details\b([^>]*)>\s*<summary>Details<\/summary>([\s\S]*?)<\/details>/g)];
check('"What holds it": the three checks, each a bold lead and a short paragraph, and the Makefile has them',
  ((jlSection('held').match(/<li><b>[^<]+<\/b><p>/g) ?? []).length === 3)
  && ['check-julia-replay', 'check-julia-vectors', 'check-julia-api'].every((t) => new RegExp(`^${t}:`, 'm').test(read('Makefile'))));
const jlWhy = jlSection('why');
const jlCosts = listOf(jlWhy, 'costs');
const jlBuys = listOf(jlWhy, 'buys');
check('"Why not just write it in Julia?": four costs and four benefits, in the Python door\'s form', items(jlCosts) === 4 && items(jlBuys) === 4, `${items(jlCosts)} costs, ${items(jlBuys)} benefits`);
check('three of the costs fold their figures into a closed <details>: the timings, the line counts, the start-up',
  jlFolds.length === 3 && jlFolds.every(([, a]) => !/\bopen\b/.test(a)) && ['id="speed"', 'id="lines"', 'id="startup"'].every((id, i) => jlFolds[i][2].includes(id)));
const jlRows = countRows(jlLive);
const jlWrongCounts = wrongCountsOf(jlRows);
check('the Julia door\'s line counts are the files\' as they stand (four rows)', jlRows.length === 4 && jlWrongCounts.length === 0, jlWrongCounts.join('; '));
const tableAgainst = (attrName, pick) => [...jlLive.matchAll(new RegExp(`<tr ${attrName}="([^"]+)">([\\s\\S]*?)<\\/tr>`, 'g'))].map(([, name, row]) => {
  const cells = tableRow(jlReadme, name);
  const page = [...row.matchAll(/<td>([^<]*)<\/td>/g)].map((m) => m[1].trim());
  return { name, ok: !!cells && page.join('|') === pick(cells).join('|'), detail: `${name}: page ${page.join(' ')}, README ${cells ? pick(cells).join(' ') : 'none'}` };
});
const costRows = tableAgainst('data-jl-cost', (c) => [c[0], c[1], c[2], c[4]]);
check('its timings are the Julia README\'s "What it costs", row for row (four rows: compiled, plain Julia, ratio, PureScript share)',
  costRows.length === 4 && costRows.every((r) => r.ok), costRows.filter((r) => !r.ok).map((r) => r.detail).join('; '));
const startRows = tableAgainst('data-jl-start', (c) => [c[0], c[1]]);
check('its start-up table is the Julia README\'s, row for row (seven rows)', startRows.length === 7 && startRows.every((r) => r.ok), startRows.filter((r) => !r.ok).map((r) => r.detail).join('; '));
checkFigures('the Julia door', jlLive, ['solve-py', 'solve-jl', 'tax-n1', 'tax-metrics', 'n1-py', 'n1-jl', 'start-py', 'start-jl', 'bind-py', 'bind-jl', 'ffi-py', 'ffi-jl',
  'requests', 'tol-rel', 'tol-abs', 'worst-rel', 'same-net', 'pp-diff', 'replay-chars', 'new-purs', 'new-jl', 'julia-version', 'julia-min', 'jurist-merged', 'pm-version', 'precompile']);
check('the Jurist change it names is the one the Julia README names', jl.includes('href="https://github.com/afcondon/Jurist/pull/15"') && /afcondon\/Jurist#15/.test(jlReadme));
check('its worked example sets the same PureScript beside the plain-Julia reference',
  jlWhy.includes('<h3>Example of the costs and benefits</h3>') && /<div class="pair">[\s\S]*data-source="core\/src\/Grid\/Severity\.purs"[\s\S]*data-source="columns\/julia\/bench\/native\.jl"/.test(jlWhy));
const jlRun = jlSection('run');
const runLines = unescape((/<pre><code>([\s\S]*?)<\/code><\/pre>/.exec(jlRun) ?? ['', ''])[1]).split('\n').map((l) => l.split('#')[0].trim());
const makefile = read('Makefile');
check('"Run the demo" (Julia): clone, then make web julia and make run-julia, targets the Makefile has, on the ports it uses, and the Julia README\'s own lines',
  JSON.stringify(runLines) === JSON.stringify(['git clone https://github.com/afcondon/grid-explorer', 'cd grid-explorer', 'make web julia', 'make run-julia'])
  && ['web', 'julia', 'run-julia'].every((t) => new RegExp(`^${t}:`, 'm').test(makefile))
  && /JULIA_API_PORT \?= 3035/.test(makefile) && /JULIA_WEB_PORT \?= 3036/.test(makefile)
  && jlRun.includes('http://localhost:3036/lab/') && /make run-julia\s+# API on 127\.0\.0\.1:3035, pages on http:\/\/localhost:3036/.test(jlReadme),
  JSON.stringify(runLines));
check('it says what you need as the Julia README does: Julia, a Jurist checkout at or after #15, JULIA= and JURIST=',
  ['make JULIA=/path/to/julia', 'make JURIST=/path/to/Jurist', 'at or after Jurist #15', '<code>purejl</code>'].every((w) => jlRun.includes(w))
  && ['JULIA=/path/to/julia', 'JURIST=/path/to/Jurist', 'afcondon/Jurist#15'].every((w) => jlReadme.includes(w)));
check('"Run the demo" (Julia) keeps a marked place for the ready-to-run download, and links none yet',
  /<!-- download: [^>]*-->/.test(sectionOf(jl)('run')) && !/\.(zip|tar\.gz|tgz|dmg)"/.test(jlRun));
check('"What is simplified" names what the Julia README lists as not verified: transformers, other cases, near collapse, one request at a time, Julia versions, the Lab in a browser',
  ['no transformers', 'Only case30', 'near collapse', 'one request at a time', 'Julia 1.13.3 only', 'the Lab has not been driven in a test browser'].every((w) => jlSection('limits').includes(w))
  && ['**Transformers.**', '**Other cases.**', '**Non-convergence beyond the request set.**', '**Concurrency.**', '**The Lab against this API in a browser.**', '**Julia versions.**'].every((w) => jlReadme.includes(w))
  && jlSection('limits').includes('Julia and Python agreeing says the source means the same on both. It does not say the model is right.'));
check('"Try it in your browser" (Julia) says the recorded answers are pandapower\'s, not PowerModels\'',
  jlSection('replay').includes('Its recorded power flows are pandapower’s, from the Python demo, not PowerModels’.')
  && /<a class="secondary" href="\.\.\/stepper\/">Open The Relays<\/a><a class="quiet" href="\.\.\/stepper\/#how">How the replay works<\/a>/.test(jlSection('replay')));
check('Jurist, PowerModels.jl and the photograph are credited', /<dt>Jurist<\/dt><dd>[^<]*<code>purejl<\/code>[^<]*<a href="https:\/\/github\.com\/afcondon\/Jurist">/.test(jlSection('credits'))
  && /<dt>PowerModels\.jl<\/dt>/.test(jlSection('credits')) && /<dt>Photograph<\/dt><dd>[^<]*Andrew Condon/.test(jlSection('credits')));
check('its photograph is the Python door\'s, flipped and on the right, and its accent is its own colour',
  /<body class="own jl">/.test(jl) && /<img src="\.\.\/images\/line-760\.jpg"/.test(jl)
  && /\.jl \{ --signal: #[0-9a-f]{6}; \}/.test(css) && !/\.jl \{ --signal: #c8102e/i.test(css)
  && /\.jl \.photo img \{ transform: scaleX\(-1\); \}/.test(css) && /\.jl \.photo \{ order: 2; \}/.test(css));
const jlLoop = loopChecks('the Julia door\'s loop', jl, jlLive, 'jl', '../video/lab-loop-julia.mp4', 'PowerModels.jl');
check('the Julia door\'s loop is its own recording, not the Python door\'s, made from video/jurist.json',
  jlLoop.bytes.length > 0 && !jlLoop.bytes.equals(pyLoop.bytes)
  && ((j) => j.loop?.file === 'columns/web/public/video/lab-loop-julia.mp4' && j.loop?.clip === 'j0-loop')(JSON.parse(read('video/jurist.json'))));

// ---------------------------------------------------------------- the hub

const hub = staticPage('index.html', 'the hub (/)', { inline: true, handful: 4 });
const hubLive = hub.replace(/<!--[\s\S]*?-->/g, '');
check('the hub\'s claim is the one neither door makes: one analysis, compiled twice, two libraries, held to the same answers',
  /<p class="claim" id="claim">One PureScript analysis, compiled twice: to Python, where it drives pandapower, and to Julia, where it drives PowerModels\.jl\. Checks hold the two to the same answers\.<\/p>/.test(hub));
check('two doors, Python then Julia, each naming its compiler and its library',
  /<a class="door py-door" href="py\/">[\s\S]*?Pythia, with pandapower[\s\S]*?<\/a>\s*<a class="door jl-door" href="jl\/">[\s\S]*?Jurist, with PowerModels\.jl[\s\S]*?<\/a>/.test(hubLive));
check('a quieter way to The Relays, nothing to install, and links to the source, Pythia and Jurist',
  /<a class="quiet" href="stepper\/">[^<]*nothing to install[^<]*The Relays<\/a>/.test(hubLive)
  && ['https://github.com/afcondon/grid-explorer', 'https://github.com/afcondon/Pythia', 'https://github.com/afcondon/Jurist'].every((u) => hubLive.includes(`href="${u}"`)));
check('the hub\'s prose says neither "seam" nor "column", nor "Stepper", nor "simulation", and has no em-dash',
  [jargon, stepperWord, simulationWord, dashes].every((f) => f(hub).length === 0), [jargon, stepperWord, simulationWord, dashes].flatMap((f) => f(hub)).join(' | '));
check('nor its meta description', descriptionOf(hub).length > 40 && !/\b(seams?|columns?|simulation)\b/i.test(descriptionOf(hub)), descriptionOf(hub));
checkFigures('the hub', hubLive, ['solve-py', 'solve-jl', 'n1-py', 'n1-jl', 'start-py', 'start-jl', 'bind-py', 'bind-jl', 'ffi-py', 'ffi-jl', 'analysis-lines']);
check('the comparison has one row per figure pair, four, and both photographs are the one picture',
  (hubLive.match(/<tr><th scope="row">/g) ?? []).length === 4 && (hubLive.match(/src="images\/line-760\.jpg"/g) ?? []).length === 2);
// The old front page's anchors: the hub's one script sends each to /py/. Its
// list is the ids the old page had, every one still on the Python door, and
// every section of the Python door is in it.
const hubScript = (/<script>([\s\S]*?)<\/script>/.exec(hub) ?? ['', ''])[1];
const redirected = JSON.parse((/\[([^\]]*)\]/.exec(hubScript) ?? ['', ''])[0] || '[]');
const pyIds = new Set([...html.matchAll(/\bid="([^"]+)"/g)].map((m) => m[1]));
const pySections = [...live.matchAll(/<section id="([^"]+)"/g)].map((m) => m[1]);
const hubIds = new Set([...hub.matchAll(/\bid="([^"]+)"/g)].map((m) => m[1]));
check('its one script sends the old front page\'s anchors (/#run, /#seam, /#limits, ...) to the same anchor on /py/, and does nothing else',
  /location\.replace\("py\/#" \+ h\)/.test(hubScript) && !/fetch|XMLHttpRequest|document\.write|createElement|addEventListener|import/.test(hubScript)
  && redirected.length > 0 && redirected.every((id) => pyIds.has(id) && !hubIds.has(id))
  && pySections.every((id) => redirected.includes(id) && redirected.includes(`${id}-h`))
  && ['cost-code', 'cost-time', 'cost-toolchain', 'cost-boundary', 'lines', 'speed'].every((id) => redirected.includes(id)),
  `${redirected.length} anchors`);

// ---------------------------------------------------------------- The Relays' #how

// How the replay works: the section #how of The Relays (stepper/index.html),
// static HTML after the app's mount point. The same rules as the doors, but
// for its one script, the page's own bundle.
const relays = staticPage('stepper/index.html', 'The Relays', { stylesheet: path.join(repo, 'columns/web/style/ge.css'), script: 'bundle.js' });
const howSection = (/<section id="how"[\s\S]*<\/section>\s*<script/.exec(relays) ?? [''])[0];
check('The Relays is its title, and the app mounts in #app, before the section #how',
  /<title>The Relays · Grid Explorer<\/title>/.test(relays) && relays.indexOf('<div id="app"></div>') > 0 && relays.indexOf('<div id="app"></div>') < relays.indexOf('<section id="how"')
  && read('columns/web/src/GE/Stepper/Main.purs').includes('HA.selectElement (QuerySelector "#app")'));
const howAnswer = (/<p class="rl-claim" id="how-answer">([\s\S]*?)<\/p>/.exec(howSection) ?? ['', ''])[1];
check('#how opens on the reader\'s question and answers it at once: nothing installed, the relays running in the browser, pandapower\'s answers recorded from the demo',
  /<h2 id="how-h">Where is the Python\?<\/h2>/.test(howSection)
  && ['nothing is installed', 'running in your browser', 'same machine files', 'same PureScript simulation', 'Only pandapower\'s power-flow answers were recorded, from the demo'].every((w) => howAnswer.includes(w)), howAnswer);
const howParts = ['how-why', 'how-compilers', 'how-recorded', 'how-held', 'how-unrecorded', 'how-cannot'];
check('then the six parts, in order: why a replay, one source two compilers, what was recorded, what holds it to the demo, asking for something not recorded, what the replay cannot do',
  howParts.map((id) => howSection.indexOf(`<section id="${id}"`)).every((at, i, all) => at > 0 && (i === 0 || at > all[i - 1])));
check('the architecture is drawn there, wide and narrow, naming the page The Relays',
  /<figure class="arch"[\s\S]*<svg class="wide"[\s\S]*<svg class="narrow"/.test(howSection) && (howSection.match(/>The Relays<\/text>/g) ?? []).length === 2);
check('it links back to the replay and to running the demo, the Python door\'s, since the recorded answers are pandapower\'s',
  howSection.includes('href="#app"') && (howSection.match(/href="\.\.\/py\/#run">Run the demo yourself</g) ?? []).length === 2 && !howSection.includes('href="../#'));
check('it says in one sentence that the same analysis also runs in Julia, linking the Julia door',
  (howSection.match(/href="\.\.\/jl\/"/g) ?? []).length === 1 && /<p>The same analysis also runs in Julia, compiled by Jurist and driving PowerModels\.jl[^<]*<a href="\.\.\/jl\/">/.test(howSection));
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
const descriptions = [html, relaysHtml].map(descriptionOf);
const describedJargon = descriptions.flatMap((d) => [...d.matchAll(/[^.]{0,40}\b(seams?|columns?)\b[^.]{0,30}/gi)].map((m) => m[0].trim()));
check('nor do the Python door\'s and The Relays\' meta descriptions say "seam" or "column"', descriptions.every((d) => d.length > 40) && describedJargon.length === 0, describedJargon.join(' | '));

// how/ moved: on a plain static host its page sends the visitor on, with a
// link to follow by hand, and nothing else.
const moved = staticPage('how/index.html', 'how/, moved', { handful: 1 });
check('how/ sends its visitors to The Relays\' #how, by a meta refresh and a visible link',
  /<meta http-equiv="refresh" content="0; url=\.\.\/stepper\/#how">/.test(moved) && /<body>[\s\S]*<a href="\.\.\/stepper\/#how">/.test(moved)
  && !/<section\b/.test(moved));

console.log(failed === 0 ? '\nlanding check: all passed' : `\nlanding check: ${failed} failed`);
process.exit(failed === 0 ? 0 : 1);
