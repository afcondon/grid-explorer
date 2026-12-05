// The slideshow: held slides made from the site's own words and pictures, with
// two beats of the capture cut in (video/STORYBOARD.md, "The slideshow").
//
//   node video/slideshow.mjs            pictures, slides, then the film
//   node video/slideshow.mjs --check    every slide is held long enough to read;
//                                        renders nothing
//   node video/slideshow.mjs --stills   pictures and slides only, no film
//   node video/slideshow.mjs --web      only the landing page's clip and its poster
//                                        (columns/web/public/video/, images/), committed
//
//   node video/slideshow.mjs video/pythia.json [--check|--stills|--web]
//                                        another slideshow, from its own slides file:
//                                        the Pythia film. Its clips come from the beats
//                                        file it names (`beats`), its film and working
//                                        directory are named in it (`film`, `work`), and
//                                        its --web is the whole film made small for the
//                                        landing page, with a poster from one slide
//   node video/slideshow.mjs video/pythia.json --loop
//                                        the landing page's looping recording of the
//                                        Lab and its still (`loop`), committed
//
//   BASE=http://127.0.0.1:3158   the built pages to photograph; by default this
//                                script serves them itself (serve.mjs, port
//                                3158) and stops the server when it is done
//   CHROME=..., PUPPETEER_DIR=...  as for video/capture.mjs
//
// The slides are data, in video/slides.json, drawn by one template,
// video/slide.html. Pictures are screenshots of the built pages taken on every
// run (the Stepper and the landing page are static, so no API is needed). The
// clips are build/video/beats/<beat>.mp4 from video/capture.mjs; a missing one
// is filmed first. Output, gitignored:
//
//   build/video/grid-explorer-slideshow.mp4   1920x1080, 30 fps, H.264, faststart
//   build/video/slideshow/pictures/           the screenshots
//   build/video/slideshow/slides/             each slide as a PNG
//   build/video/slideshow/frames/             a frame from the middle of every
//                                              slide and clip, for looking at
//   build/video/slideshow/timing.json         where each slide and clip falls

import { spawn, spawnSync } from 'node:child_process';
import { createRequire } from 'node:module';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.dirname(HERE);
const OUT = path.join(ROOT, 'build', 'video');
const SHOW_FILE = process.argv.slice(2).find((a) => !a.startsWith('--')) ?? path.join(HERE, 'slides.json');
const SHOW = JSON.parse(fs.readFileSync(path.resolve(SHOW_FILE), 'utf8'));
const FPS = SHOW.fps;
const { width: W, height: H } = SHOW.size;
const FADE = SHOW.fade;
const FILM = path.join(OUT, SHOW.film ?? 'grid-explorer-slideshow.mp4');
const WORK = path.join(OUT, SHOW.work ?? 'slideshow');

// ---------------------------------------------------------------- the plan

const fill = (s) => String(s).replaceAll('{checks}', String(SHOW.checks));
const slides = SHOW.slides.map((s) => JSON.parse(fill(JSON.stringify(s))));

// What a viewer has to read: the body, the notes' text, the run, the list,
// the code. Headings, captions and the masthead are glanced at. In quoted
// source a word is a token with a letter or digit in it: `::`, `->` and `|`
// are seen, not read.
const countWords = (text) => text.split(/\s+/).filter(Boolean).length;
const reading = (s) => countWords([
  s.body ?? '',
  ...(s.notes ?? []).map(([, t]) => t),
  ...(s.run ?? []).map(([t, x]) => `${t.replace(/\s+/g, '')} ${x}`),
  ...(s.list ?? []),
  ...(s.code ?? []).map(([c, n]) => `${c} ${n}`),
].join(' ')) + (s.source ?? []).flatMap((b) => b.lines).join(' ').split(/\s+/).filter((t) => /[A-Za-z0-9]/.test(t)).length;
const needs = (s) => Math.max(SHOW.minSeconds, reading(s) / SHOW.wordsPerSecond + SHOW.readMargin);

const problems = slides.filter((s) => !s.clip && s.seconds + 1e-9 < needs(s))
  .map((s) => `${s.id}: ${reading(s)} words need ${needs(s).toFixed(1)} s, it is held ${s.seconds} s`);
for (const s of slides.filter((x) => !x.clip)) console.log(`${s.id.padEnd(12)} ${String(reading(s)).padStart(3)} words, needs ${needs(s).toFixed(1).padStart(4)} s, held ${s.seconds} s`);
for (const p of problems) console.log(`FAIL  ${p}`);
if (problems.length) process.exit(1);
if (process.argv.includes('--check')) { console.log('every slide is held long enough to read'); process.exit(0); }

// ---------------------------------------------------------------- the tools

const requireFrom = [process.env.PUPPETEER_DIR, path.join(ROOT, 'check'), '/Users/andrew/work/tools/puppeteer']
  .filter(Boolean)
  .find((dir) => { try { createRequire(path.join(dir, 'package.json')).resolve('puppeteer-core'); return true; } catch { return false; } });
if (!requireFrom) { console.error('NOT RUN: no puppeteer-core; `cd check && npm ci`, or set PUPPETEER_DIR'); process.exit(2); }
const puppeteer = (await import(createRequire(path.join(requireFrom, 'package.json')).resolve('puppeteer-core'))).default;
const CHROME = process.env.CHROME
  ?? ['/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', '/usr/bin/google-chrome', '/usr/bin/chromium'].find((p) => fs.existsSync(p));
if (!CHROME) { console.error('NOT RUN: no Chrome found; set CHROME'); process.exit(2); }
if (spawnSync('ffmpeg', ['-version']).status !== 0) { console.error('NOT RUN: no ffmpeg on PATH'); process.exit(2); }

const ffmpeg = (args) => {
  const r = spawnSync('ffmpeg', ['-y', '-loglevel', 'error', ...args], { stdio: ['ignore', 'inherit', 'inherit'] });
  if (r.status !== 0) throw new Error(`ffmpeg failed: ${args.join(' ').slice(0, 200)}`);
};
const duration = (file) => +spawnSync('ffprobe', ['-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', file], { encoding: 'utf8' }).stdout.trim();

// The pages: served here unless BASE says where they already are.
let server = null;
const BASE = (process.env.BASE ?? 'http://127.0.0.1:3158').replace(/\/$/, '');
const up = async () => { try { return (await fetch(`${BASE}/py/stepper/`)).ok; } catch { return false; } };
if (!process.env.BASE) {
  if (await up()) { console.error(`something already answers on ${BASE}; set BASE to use it, or free the port`); process.exit(2); }
  const port = new URL(BASE).port;
  server = spawn('node', ['serve.mjs'], { cwd: ROOT, env: { ...process.env, GE_WEB_PORT: port, GE_WEB_HOST: '127.0.0.1', GE_API_PORT: '3159' }, stdio: 'ignore' });
  for (let i = 0; i < 50 && !(await up()); i++) await new Promise((r) => setTimeout(r, 100));
  if (!(await up())) { server.kill(); console.error(`serve.mjs did not come up on ${BASE}: run \`make\` first`); process.exit(2); }
}
const stop = () => { if (server) { server.kill('SIGTERM'); server = null; } };
process.on('exit', stop);

// A screenshot of a built page, cropped to the elements a picture names.
const photograph = async (browser, name, p, file) => {
  const page = await browser.newPage();
  page.on('pageerror', (e) => errors.push(`${name}: ${e.message}`));
  await page.setViewport({ ...p.viewport, deviceScaleFactor: 2 });
  await page.goto(`${BASE}${p.page}`, { waitUntil: 'networkidle0' });
  await page.waitForSelector(p.ready, { timeout: 20000 });
  await page.evaluate(() => document.fonts.ready);
  for (let i = 0; i < (p.times ?? 0); i++) { await page.click(p.click); await new Promise((r) => setTimeout(r, 150)); }
  // The replay badge fades in a second after load; wait it out.
  await new Promise((r) => setTimeout(r, 2200));
  const clip = await page.evaluate((p) => {
    const box = (sel) => { const r = document.querySelector(sel).getBoundingClientRect(); return { left: r.left + scrollX, top: r.top + scrollY, right: r.right + scrollX, bottom: r.bottom + scrollY }; };
    const a = box(p.from); const b = box(p.to);
    const right = p.right ? box(p.right).right : Math.max(a.right, b.right);
    const left = p.left ? box(p.left).left : Math.min(a.left, b.left);
    const top = a.top - (p.above ?? 0);
    const bottom = a.top + (b.bottom - a.top) * (p.heightFraction ?? 1);
    const pad = p.pad ?? 0;
    return { x: Math.max(0, left - pad), y: Math.max(0, top - pad), width: right - left + 2 * pad, height: bottom - top + 2 * pad };
  }, p);
  await page.screenshot({ path: file, clip, captureBeyondViewport: true });
  await page.close();
  return clip;
};
const errors = [];

try {
  // Start each run clean, so no slide of an older order is left behind.
  // (Not for --web of a film, which reads what the film's run left.)
  if (!(process.argv.includes('--web') && SHOW.web?.whole)) for (const dir of ['slides', 'labels', 'frames', 'segments']) fs.rmSync(path.join(WORK, dir), { recursive: true, force: true });
  for (const dir of ['pictures', 'slides', 'labels', 'frames', 'segments']) fs.mkdirSync(path.join(WORK, dir), { recursive: true });

  // ---------------------------------------------------------------- the clips

  const clips = [...new Set(slides.filter((s) => s.clip).map((s) => s.clip))];
  const missing = clips.filter((c) => !fs.existsSync(path.join(OUT, 'beats', `${c}.mp4`)));
  if (missing.length) {
    console.log(`filming ${missing.join(', ')} (video/capture.mjs)`);
    const r = spawnSync('node', [path.join(HERE, 'capture.mjs'), ...(SHOW.beats ? ['--beats', path.join(ROOT, SHOW.beats)] : []), ...missing], { cwd: ROOT, env: { ...process.env, BASE }, stdio: 'inherit' });
    if (missing.some((c) => !fs.existsSync(path.join(OUT, 'beats', `${c}.mp4`)))) throw new Error(`capture.mjs did not film ${missing.join(', ')} (exit ${r.status})`);
  }

  const browser = await puppeteer.launch({ executablePath: CHROME, headless: true, args: ['--hide-scrollbars', '--font-render-hinting=none'] });

  // ---------------------------------------------------------------- the landing page's clip

  // --web: beat 03 for the landing page's "Step through it" section, small
  // enough to commit, and its poster: the Stepper as the clip frames it, at
  // 2.000 s (event 6, line 39 trips), screenshotted without the pointer.
  // --loop: the landing page's looping recording of the Lab (`loop` in the
  // slides file): one beat, its set-up trimmed off, cropped to the Lab's
  // diagram and N-1 panel, small, silent, faststart; and its first frame as the
  // poster, which is also the still shown with reduced motion.
  if (process.argv.includes('--loop')) {
    const loop = SHOW.loop;
    if (!loop) throw new Error('this slides file has no `loop`');
    const source = path.join(OUT, 'beats', `${loop.clip}.mp4`);
    if (!fs.existsSync(source)) throw new Error(`no ${path.relative(ROOT, source)}: film it first (video/capture.mjs --beats ${SHOW.beats} ${loop.clip})`);
    const file = path.join(ROOT, loop.file);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    const vf = `crop=${loop.crop},scale=${loop.width}:-2:flags=lanczos,format=yuv420p`;
    ffmpeg(['-ss', String(loop.from), '-i', source, '-vf', vf, '-c:v', 'libx264', '-preset', 'veryslow', '-crf', String(loop.crf),
      '-r', String(FPS), '-g', String(2 * FPS), '-an', '-movflags', '+faststart', '-map_metadata', '-1', file]);
    ffmpeg(['-i', file, '-frames:v', '1', '-q:v', '3', path.join(ROOT, loop.poster)]);
    await browser.close();
    for (const f of [loop.file, loop.poster]) console.log(`${f}: ${(fs.statSync(path.join(ROOT, f)).size / 1e6).toFixed(2)} MB`);
    console.log(`${loop.file}: ${duration(file).toFixed(2)} s`);
    stop();
    process.exit(0);
  }

  // --web for a film (the Pythia one): the whole film, made small for the
  // landing page, and its poster, a slide, made small too. The film must be
  // built first.
  if (process.argv.includes('--web') && SHOW.web?.whole) {
    const web = SHOW.web;
    if (!fs.existsSync(FILM)) throw new Error(`no ${path.relative(ROOT, FILM)}: build the film first`);
    const file = path.join(ROOT, web.file);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    ffmpeg(['-i', FILM, '-vf', `scale=${web.width}:${web.height}:flags=lanczos,format=yuv420p`,
      '-c:v', 'libx264', '-preset', 'veryslow', '-tune', 'stillimage', '-crf', String(web.crf), '-r', String(FPS), '-g', String(4 * FPS),
      '-an', '-movflags', '+faststart', '-map_metadata', '-1', '-metadata', `title=${SHOW.title ?? 'Grid Explorer'}`, file]);
    // The poster is the film's own frame from the middle of one slide.
    const timing = JSON.parse(fs.readFileSync(path.join(WORK, 'timing.json'), 'utf8'));
    const at = timing.slides.find((t) => t.id === web.posterSlide);
    if (!at) throw new Error(`no slide ${web.posterSlide} in ${path.relative(ROOT, path.join(WORK, 'timing.json'))}`);
    ffmpeg(['-ss', (at.start + at.seconds / 2).toFixed(3), '-i', FILM, '-frames:v', '1', '-vf', `scale=${web.width}:${web.height}:flags=lanczos`, '-q:v', '3', path.join(ROOT, web.poster)]);
    await browser.close();
    for (const f of [web.file, web.poster]) console.log(`${f}: ${(fs.statSync(path.join(ROOT, f)).size / 1e6).toFixed(2)} MB`);
    console.log(`${web.file}: ${duration(file).toFixed(1)} s`);
    stop();
    process.exit(0);
  }

  if (process.argv.includes('--web')) {
    const web = SHOW.web;
    const file = path.join(ROOT, web.file);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    ffmpeg(['-i', path.join(OUT, 'beats', `${web.clip}.mp4`), '-vf', `scale=${web.width}:${web.height}:flags=lanczos,format=yuv420p`,
      '-c:v', 'libx264', '-preset', 'veryslow', '-tune', 'stillimage', '-crf', String(web.crf), '-r', String(FPS), '-g', String(2 * FPS),
      '-an', '-movflags', '+faststart', '-map_metadata', '-1', file]);
    const beats = JSON.parse(fs.readFileSync(path.join(HERE, 'beats.json'), 'utf8'));
    const page = await browser.newPage();
    await page.setViewport({ ...beats.viewport, deviceScaleFactor: web.width / beats.viewport.width });
    await page.goto(`${BASE}/py/stepper/`, { waitUntil: 'networkidle0' });
    await page.waitForSelector('#lanes svg', { timeout: 20000 });
    await page.evaluate(() => document.fonts.ready);
    for (let i = 0; i < web.posterSteps; i++) { await page.click('#step-forward'); await new Promise((r) => setTimeout(r, 150)); }
    await page.evaluate(() => window.scrollTo(0, document.querySelector('#clock').getBoundingClientRect().top + scrollY - 14));
    await new Promise((r) => setTimeout(r, 400));
    const png = path.join(WORK, 'poster.png');
    await page.screenshot({ path: png });
    await page.close();
    ffmpeg(['-i', png, '-q:v', '3', path.join(ROOT, web.poster)]);
    // The replay page's picture of a state that was not recorded: the
    // slideshow's own picture of it, as a JPEG.
    const nr = path.join(WORK, 'pictures', 'not-recorded.png');
    await photograph(browser, 'not-recorded', SHOW.pictures['not-recorded'], nr);
    await browser.close();
    ffmpeg(['-i', nr, '-vf', 'scale=1200:-2:flags=lanczos', '-q:v', '3', path.join(ROOT, web.notRecorded)]);
    for (const f of [web.file, web.poster, web.notRecorded]) console.log(`${f}: ${(fs.statSync(path.join(ROOT, f)).size / 1e6).toFixed(2)} MB`);
    stop();
    process.exit(0);
  }

  // ---------------------------------------------------------------- the pictures

  for (const [name, p] of Object.entries(SHOW.pictures)) {
    const clip = await photograph(browser, name, p, path.join(WORK, 'pictures', `${name}.png`));
    console.log(`picture ${name}: ${Math.round(clip.width)}x${Math.round(clip.height)} CSS px`);
  }


  // ---------------------------------------------------------------- the slides

  const dataUrl = (file, type) => `data:${type};base64,${fs.readFileSync(file).toString('base64')}`;
  const fontDir = path.join(ROOT, 'columns', 'web', 'public', 'fonts');
  const fonts = [['Plex Sans', 400, 'IBMPlexSans-Regular'], ['Plex Sans', 500, 'IBMPlexSans-Medium'], ['Plex Sans', 600, 'IBMPlexSans-SemiBold'],
    ['Plex Mono', 400, 'IBMPlexMono-Regular'], ['Plex Mono', 500, 'IBMPlexMono-Medium']]
    .map(([family, weight, file]) => `@font-face { font-family: "${family}"; font-weight: ${weight}; font-style: normal; src: url("${dataUrl(path.join(fontDir, `${file}-Latin1.woff2`), 'font/woff2')}") format("woff2"); }`).join('\n');
  const template = fs.readFileSync(path.join(HERE, 'slide.html'), 'utf8').replace('/*FONTS*/', fonts);
  if (!template.includes('font-family: "Plex Sans"; font-weight: 600')) throw new Error('slide.html has no /*FONTS*/ marker in its style');

  const page = await browser.newPage();
  await page.setViewport({ width: W, height: H, deviceScaleFactor: 1 });
  await page.setContent(template, { waitUntil: 'load' });
  const plex = await page.evaluate(async () => { await document.fonts.load('600 40px "Plex Sans"'); await document.fonts.load('400 40px "Plex Mono"'); return document.fonts.check('600 40px "Plex Sans"') && document.fonts.check('400 40px "Plex Mono"'); });
  if (!plex) throw new Error('the Plex fonts did not load into the slide template');
  const draw = async (slide, file, { label = false } = {}) => {
    await page.evaluate((s) => window.render(s), slide);
    await page.evaluate(async () => { await document.fonts.ready; await Promise.all([...document.images].map((i) => i.decode().catch(() => {}))); });
    const overflow = await page.evaluate(() => [...document.querySelectorAll('.text, figure, pre, .claim')].some((el) => el.scrollWidth > el.clientWidth + 1 || el.getBoundingClientRect().bottom > 1080 - 40));
    if (overflow && !label && slide.layout !== 'title') console.log(`WARN  ${path.basename(file)}: something runs past its box or the bottom margin`);
    if (label) {
      const tag = await page.$('#tag');
      await tag.screenshot({ path: file, omitBackground: true });
    } else {
      await page.screenshot({ path: file });
    }
  };
  for (const s of slides) {
    if (s.clip) {
      const labels = s.labels ?? (s.label ? [{ text: s.label, from: 0 }] : []);
      for (const [i, l] of labels.entries()) await draw({ layout: 'label', text: l.text }, path.join(WORK, 'labels', `${s.id}-${i}.png`), { label: true });
      continue;
    }
    const pictureSrc = s.photo ? dataUrl(path.join(ROOT, s.photo), 'image/jpeg') : s.picture ? dataUrl(path.join(WORK, 'pictures', `${s.picture}.png`), 'image/png') : null;
    await draw({ ...s, pictureSrc }, path.join(WORK, 'slides', `${s.id}.png`));
  }
  await browser.close();
  if (errors.length) console.log(`browser errors: ${errors.join(' | ')}`);
  stop();
  if (process.argv.includes('--stills')) { console.log(`slides in ${path.relative(ROOT, path.join(WORK, 'slides'))}/; no film (--stills)`); process.exit(0); }

  // ---------------------------------------------------------------- the film

  // Each slide and clip becomes a segment of the same form; then the segments
  // are joined with cross-fades. A slide's segment is its hold plus one fade,
  // so it is at full strength for its whole hold.
  const norm = `fps=${FPS},scale=${W}:${H}:flags=lanczos,setsar=1,format=yuv420p`;
  const encode = ['-c:v', 'libx264', '-preset', 'medium', '-crf', '16', '-pix_fmt', 'yuv420p', '-r', String(FPS), '-g', String(FPS)];
  const segments = [];
  for (const s of slides) {
    const file = path.join(WORK, 'segments', `${s.id}.mp4`);
    if (s.clip) {
      const source = path.join(OUT, 'beats', `${s.clip}.mp4`);
      const length = duration(source);
      const labels = s.labels ?? (s.label ? [{ text: s.label, from: 0 }] : []);
      const inputs = ['-i', source, ...labels.flatMap((_, i) => ['-i', path.join(WORK, 'labels', `${s.id}-${i}.png`)])];
      // The clip a little smaller, with a white band under it for its label:
      // laid over the picture, a label would hide what the page says at the end.
      const scale = SHOW.clipScale;
      const cw = Math.round(W * scale / 2) * 2;
      const ch = Math.round(H * scale / 2) * 2;
      const left = Math.round((W - cw) / 2);
      let chain = `[0:v]fps=${FPS},scale=${cw}:${ch}:flags=lanczos,pad=${W}:${H}:${left}:0:white,setsar=1,format=yuv420p[v0]`;
      labels.forEach((l, i) => {
        const to = l.to ?? length + 1;
        chain += `;[v${i}][${i + 1}:v]overlay=x=${left}:y=${ch}+(${H - ch}-h)/2:enable='between(t,${l.from},${to})'[v${i + 1}]`;
      });
      ffmpeg([...inputs, '-filter_complex', chain, '-map', `[v${labels.length}]`, '-an', ...encode, '-tune', 'film', file]);
      segments.push({ id: s.id, file, seconds: duration(file), clip: s.clip });
    } else {
      const seconds = s.seconds + FADE;
      ffmpeg(['-loop', '1', '-framerate', String(FPS), '-t', String(seconds), '-i', path.join(WORK, 'slides', `${s.id}.png`), '-vf', norm, '-an', ...encode, '-tune', 'stillimage', file]);
      segments.push({ id: s.id, file, seconds: duration(file), hold: s.seconds });
    }
  }

  let chain = '';
  let length = segments[0].seconds;
  const timing = [{ id: segments[0].id, start: 0, seconds: segments[0].seconds }];
  for (let i = 1; i < segments.length; i++) {
    const offset = length - FADE;
    chain += `${i === 1 ? '[0:v]' : `[x${i - 1}]`}[${i}:v]xfade=transition=fade:duration=${FADE}:offset=${offset.toFixed(3)}[x${i}];`;
    timing.push({ id: segments[i].id, start: +offset.toFixed(3), seconds: segments[i].seconds });
    length = offset + segments[i].seconds;
  }
  chain = chain.replace(/;$/, '');
  ffmpeg([...segments.flatMap((s) => ['-i', s.file]), '-filter_complex', chain, '-map', `[x${segments.length - 1}]`, '-an',
    '-c:v', 'libx264', '-preset', 'slow', '-crf', '18', '-pix_fmt', 'yuv420p', '-r', String(FPS), '-g', String(FPS), '-movflags', '+faststart',
    '-metadata', `title=${SHOW.title ?? 'Grid Explorer'}`, FILM]);

  // Look at it: a frame from the middle of every slide and clip, and the clips' quarter points.
  for (const t of timing) {
    const marks = segments.find((s) => s.id === t.id).clip ? [0.25, 0.5, 0.75] : [0.5];
    for (const m of marks) ffmpeg(['-ss', (t.start + t.seconds * m).toFixed(3), '-i', FILM, '-frames:v', '1', path.join(WORK, 'frames', `${t.id}${marks.length > 1 ? `-${Math.round(m * 100)}` : ''}.png`)]);
  }
  fs.writeFileSync(path.join(WORK, 'timing.json'), JSON.stringify({ file: path.relative(ROOT, FILM), fade: FADE, slides: timing.map((t) => ({ ...t, hold: segments.find((s) => s.id === t.id).hold })) }, null, 2) + '\n');

  const probe = JSON.parse(spawnSync('ffprobe', ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=width,height,r_frame_rate,codec_name,pix_fmt:format=duration,size', '-of', 'json', FILM], { encoding: 'utf8' }).stdout);
  const v = probe.streams[0];
  const total = +probe.format.duration;
  console.log(`\n${path.relative(ROOT, FILM)}: ${Math.floor(total / 60)}:${(total % 60).toFixed(1).padStart(4, '0')} (${total.toFixed(2)} s, planned ${length.toFixed(2)}), ${v.width}x${v.height} ${v.codec_name} ${v.pix_fmt} at ${v.r_frame_rate}, ${(probe.format.size / 1e6).toFixed(1)} MB`);
  for (const t of timing) console.log(`  ${t.id.padEnd(12)} at ${t.start.toFixed(1).padStart(6)} s, ${t.seconds.toFixed(1)} s`);
} finally {
  stop();
}
