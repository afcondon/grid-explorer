// A silent, scripted screen capture of the exhibit, following the storyboard.
//
//   node video/capture.mjs                 render every beat, then the whole
//   node video/capture.mjs 03-story ...    render only these beats, then the whole
//                                           from the beat files that exist
//   node video/capture.mjs --check         beats.json is sound and the storyboard's
//                                           table is current; renders nothing
//   node video/capture.mjs --storyboard    rewrite the table in video/STORYBOARD.md
//                                           from video/beats.json
//   node video/capture.mjs --beats video/pythia-beats.json [beat ...]
//                                           another film's beats (the Pythia film's
//                                           clips); its whole is named by the file's
//                                           `whole`, and STORYBOARD.md's table, which
//                                           is beats.json's, is neither read nor written
//
//   BASE=http://127.0.0.1:3154   the pages to film (default); the Lab needs its API
//   CHROME=...                   a Chrome or Chromium binary
//   PUPPETEER_DIR=...            a directory whose node_modules has puppeteer-core
//
// The beats are data, in video/beats.json: shots with a length in seconds, the
// narration, and actions (goto, scrollTo, point, click, select, drag, wait,
// cursor, slate) that run from the shot's start; the rest of the shot holds. Change a
// shot's seconds to retime it.
//
// Rendering is frame by frame, not in real time: for frame n the script sets
// the page as it should be at n / fps seconds (the pointer, the scroll, a drag
// in progress) and takes a screenshot, so the timing is exact and no frame can
// be dropped, however slow a screenshot is. Clicks and drags are real mouse
// events on the page's own controls. A frame where nothing was moved and
// nothing was clicked lately repeats the last screenshot, with a fresh one every
// fifth of a second in case the page changed by itself.
//
// Frames are piped to ffmpeg (H.264, every frame at a fixed rate, a keyframe
// each second, so it cuts cleanly). Output, gitignored:
//   build/video/beats/<beat id>.mp4    one file per beat
//   build/video/grid-explorer.mp4      the whole, with chapters
//   build/video/beats.json             each beat's start and length in the whole
//   build/video/stills/                three stills a beat, for checking

import { spawn, spawnSync } from 'node:child_process';
import { createRequire } from 'node:module';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.dirname(HERE);
const OUT = path.join(ROOT, 'build', 'video');
const argv = process.argv.slice(2);
const beatsAt = argv.indexOf('--beats');
const BEATS_FILE = beatsAt >= 0 ? path.resolve(argv[beatsAt + 1]) : path.join(HERE, 'beats.json');
const DEFAULT_BEATS = BEATS_FILE === path.join(HERE, 'beats.json');
const BEATS = JSON.parse(fs.readFileSync(BEATS_FILE, 'utf8'));
const WHOLE = BEATS.whole ?? 'grid-explorer';
const STORYBOARD = path.join(HERE, 'STORYBOARD.md');
const BASE = (process.env.BASE ?? 'http://127.0.0.1:3154').replace(/\/$/, '');
const FPS = BEATS.fps;
const VIEW = BEATS.viewport;

// ---------------------------------------------------------------- the plan

const words = (text) => text.split(/\s+/).filter(Boolean).length;
const clock = (s) => `${Math.floor(s / 60)}:${(s % 60).toFixed(0).padStart(2, '0')}`;

// Every shot's start in the whole, in frames (so the plan and the files agree).
const plan = () => {
  let frame = 0;
  return BEATS.beats.map((beat) => {
    const start = frame;
    const shots = beat.shots.map((shot) => {
      const frames = Math.round(shot.seconds * FPS);
      const s = { ...shot, start: frame, frames };
      frame += frames;
      return s;
    });
    return { ...beat, start, frames: frame - start, shots };
  });
};

// How long an action takes, in seconds, for the check.
const actionSeconds = (a) => a.seconds ?? a.wait ?? 0;

const problems = () => {
  const found = [];
  for (const beat of plan()) {
    for (const shot of beat.shots) {
      const speech = words(shot.narration) / BEATS.wordsPerSecond;
      if (speech > shot.seconds) found.push(`${shot.id}: ${words(shot.narration)} words need ${speech.toFixed(1)} s, the shot is ${shot.seconds} s`);
      const busy = (shot.actions ?? []).reduce((t, a) => t + actionSeconds(a), 0);
      if (busy > shot.seconds) found.push(`${shot.id}: its actions take ${busy.toFixed(1)} s, the shot is ${shot.seconds} s`);
      if (/—|!/.test(shot.narration)) found.push(`${shot.id}: an em-dash or an exclamation mark in the narration`);
    }
  }
  return found;
};

const table = () => {
  const rows = [
    '| Shot | Time | On screen | Narration | Words / s |',
    '|---|---|---|---|---|',
  ];
  for (const beat of plan()) {
    rows.push(`| **${beat.id}** | **${clock(beat.start / FPS)}–${clock((beat.start + beat.frames) / FPS)}** | **${beat.title}.** *Why:* ${beat.why} | | |`);
    for (const shot of beat.shots) {
      const from = shot.start / FPS;
      const to = (shot.start + shot.frames) / FPS;
      rows.push(`| ${shot.id} | ${clock(from)}–${clock(to)} (${shot.seconds} s) | ${shot.screen.replace(/\|/g, '\\|')} | ${shot.narration} | ${words(shot.narration)} / ${shot.seconds} |`);
    }
  }
  const total = plan().reduce((t, b) => t + b.frames, 0) / FPS;
  const spoken = BEATS.beats.flatMap((b) => b.shots).reduce((t, s) => t + words(s.narration), 0);
  rows.push('');
  rows.push(`Total ${clock(total)} (${total.toFixed(1)} s), ${spoken} words of narration (${(spoken / (total / 60)).toFixed(0)} words a minute over the whole).`);
  return rows.join('\n');
};

const BEGIN = '<!-- beats:begin (generated from video/beats.json by `node video/capture.mjs --storyboard`; edit beats.json, not this table) -->';
const END = '<!-- beats:end -->';
const withTable = (md) => {
  const a = md.indexOf(BEGIN);
  const b = md.indexOf(END);
  if (a < 0 || b < a) throw new Error('STORYBOARD.md has no beats:begin / beats:end markers');
  return `${md.slice(0, a)}${BEGIN}\n${table()}\n${md.slice(b)}`;
};

const args = argv.filter((a, i) => !(beatsAt >= 0 && (i === beatsAt || i === beatsAt + 1)));
if (args.includes('--storyboard')) {
  if (!DEFAULT_BEATS) { console.error('--storyboard writes the table of video/beats.json only'); process.exit(2); }
  fs.writeFileSync(STORYBOARD, withTable(fs.readFileSync(STORYBOARD, 'utf8')));
  console.log(`wrote the table in ${path.relative(ROOT, STORYBOARD)}`);
  process.exit(0);
}
{
  const found = problems();
  const md = fs.readFileSync(STORYBOARD, 'utf8');
  if (DEFAULT_BEATS && withTable(md) !== md) found.push('STORYBOARD.md\'s table is not beats.json: run node video/capture.mjs --storyboard');
  for (const p of found) console.log(`FAIL  ${p}`);
  if (found.length) process.exit(1);
  if (args.includes('--check')) { console.log(DEFAULT_BEATS ? 'beats.json and the storyboard agree; every shot fits its narration and its actions' : `${path.basename(BEATS_FILE)}: every shot fits its narration and its actions`); process.exit(0); }
}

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

// ---------------------------------------------------------------- the film

const ease = (t) => (t < 0.5 ? 4 * t * t * t : 1 - (-2 * t + 2) ** 3 / 2);
const frames = (seconds) => Math.max(0, Math.round(seconds * FPS));

// The pointer and the click ring, drawn into the page (headless Chrome draws
// no cursor). Plain DOM, outside the app's tree, never under the mouse.
const OVERLAY = () => {
  if (document.getElementById('__video-pointer')) return;
  const pointer = document.createElement('div');
  pointer.id = '__video-pointer';
  pointer.style.cssText = 'position:fixed;left:0;top:0;width:26px;height:26px;z-index:2147483647;pointer-events:none;will-change:transform;';
  pointer.innerHTML = '<svg width="26" height="26" viewBox="0 0 26 26"><path d="M3 2 L3 21 L8.2 16.4 L11.6 24 L15 22.5 L11.6 15 L18.5 15 Z" fill="#111" stroke="#fff" stroke-width="1.6" stroke-linejoin="round"/></svg>';
  const ring = document.createElement('div');
  ring.id = '__video-ring';
  ring.style.cssText = 'position:fixed;left:0;top:0;width:34px;height:34px;margin:-17px 0 0 -17px;border:2.5px solid #c8102e;border-radius:50%;z-index:2147483646;pointer-events:none;opacity:0;';
  document.documentElement.append(ring, pointer);
};

// Number inputs are drawn in the operating system's number format, whatever
// the browser's language: on a machine set to a Spanish region "2.0" shows as
// "2,0", and neither --lang nor a locale override changes it. For a film that
// sets `numbersAsText`, every number input is shown as a text input, which
// draws its value as the page wrote it ("2.0"). Only the film's copy of the
// page changes; the inputs still send the same events.
const NUMBERS_AS_TEXT = () => {
  const swap = () => document.querySelectorAll('input[type=number]').forEach((el) => { el.type = 'text'; });
  swap();
  new MutationObserver(swap).observe(document.body, { childList: true, subtree: true });
};

const run = async (only) => {
  fs.mkdirSync(path.join(OUT, 'beats'), { recursive: true });
  fs.mkdirSync(path.join(OUT, 'stills'), { recursive: true });
  const browser = await puppeteer.launch({ executablePath: CHROME, headless: true, args: ['--hide-scrollbars', '--font-render-hinting=none'] });
  const page = await browser.newPage();
  await page.setViewport(VIEW);
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));

  const state = { x: VIEW.width / 2, y: VIEW.height / 2, visible: true, ring: -1, settle: 0, sinceShot: 0, last: null, ffmpeg: null, frame: 0, screenshots: 0 };

  const overlay = async () => {
    await page.evaluate(OVERLAY);
    await page.evaluate(({ x, y, visible }) => {
      const p = document.getElementById('__video-pointer');
      p.style.transform = `translate(${x - 3}px, ${y - 2}px)`;
      p.style.display = visible ? 'block' : 'none';
    }, state);
  };

  // One frame of film: the overlay as it is now, then a screenshot or the last one again.
  const RING = frames(0.45);
  const frame = async ({ moved = false } = {}) => {
    const ringOn = state.ring >= 0 && state.ring < RING;
    if (moved || ringOn || state.settle > 0 || state.sinceShot >= frames(0.2) || !state.last) {
      await page.evaluate(({ x, y, visible, ring, RING }) => {
        const p = document.getElementById('__video-pointer');
        if (p) { p.style.transform = `translate(${x - 3}px, ${y - 2}px)`; p.style.display = visible ? 'block' : 'none'; }
        const r = document.getElementById('__video-ring');
        if (r) {
          const t = ring >= 0 && ring < RING ? ring / RING : 1;
          r.style.left = `${x}px`; r.style.top = `${y}px`;
          r.style.opacity = String(ring >= 0 && ring < RING ? 0.9 * (1 - t) : 0);
          r.style.transform = `scale(${0.5 + t})`;
        }
      }, { ...state, RING });
      state.last = await page.screenshot({ type: 'png', optimizeForSpeed: true });
      state.screenshots += 1;
      state.sinceShot = 0;
    } else {
      state.sinceShot += 1;
    }
    if (state.ring >= 0) state.ring += 1;
    if (state.settle > 0) state.settle -= 1;
    state.frame += 1;
    if (!state.ffmpeg.stdin.write(state.last)) await new Promise((r) => state.ffmpeg.stdin.once('drain', r));
  };

  // Where a target is, in CSS pixels of the viewport.
  const locate = async (target) => {
    const t = typeof target === 'string' ? { sel: target } : target;
    const box = await page.evaluate((t) => {
      let el;
      if (t.text) {
        const scope = document.querySelector(t.within ?? 'body');
        el = [...scope.querySelectorAll('text, a, button, span, p, li, h1, h2, h3, code')].find((e) => e.textContent.trim() === t.text);
      } else {
        el = [...document.querySelectorAll(t.sel)][t.nth ?? 0];
      }
      if (!el) return null;
      const r = el.getBoundingClientRect();
      return { left: r.left, top: r.top, width: r.width, height: r.height };
    }, t);
    if (!box) throw new Error(`nothing on the page for ${JSON.stringify(t)}`);
    const x = t.at === 'left' ? box.left : t.at === 'right' ? box.left + box.width : box.left + box.width / 2;
    const y = box.top + box.height / 2;
    return { x: x + (t.dx ?? 0), y: y + (t.dy ?? 0), box };
  };

  const moveTo = async (x, y, seconds) => {
    const n = frames(seconds);
    const from = { x: state.x, y: state.y };
    for (let i = 1; i <= n; i++) {
      const k = ease(i / n);
      state.x = from.x + (x - from.x) * k;
      state.y = from.y + (y - from.y) * k;
      await page.mouse.move(state.x, state.y);
      await frame({ moved: true });
    }
    state.x = x; state.y = y;
  };

  const scrollTop = async (to) => {
    if (typeof to === 'number') return to;
    const t = typeof to === 'string' ? { sel: to } : to;
    return page.evaluate((t) => {
      const el = [...document.querySelectorAll(t.sel)][t.nth ?? 0];
      return Math.max(0, Math.min(el.getBoundingClientRect().top + window.scrollY + (t.dy ?? 0), document.documentElement.scrollHeight - window.innerHeight));
    }, t);
  };

  const act = async (a) => {
    if (a.goto !== undefined) {
      await page.goto('about:blank');
      await page.goto(`${BASE}${a.goto}`, { waitUntil: 'networkidle0' });
      if (a.ready) await page.waitForSelector(a.ready, { timeout: 20000 });
      await page.evaluate(() => document.fonts.ready);
      if (BEATS.numbersAsText) await page.evaluate(NUMBERS_AS_TEXT);
      await new Promise((r) => setTimeout(r, (a.settle ?? 0.3) * 1000));
      await overlay();
      state.settle = frames(0.5);
    } else if (a.cursor) {
      [state.x, state.y] = a.cursor;
      await page.mouse.move(state.x, state.y);
    } else if (a.wait !== undefined) {
      for (let i = 0; i < frames(a.wait); i++) await frame();
    } else if (a.scrollTo !== undefined) {
      const to = await scrollTop(a.scrollTo);
      const from = await page.evaluate(() => window.scrollY);
      const n = frames(a.seconds ?? 0);
      if (n === 0) {
        await page.evaluate((y) => window.scrollTo(0, y), to);
        state.settle = frames(0.3);
      }
      for (let i = 1; i <= n; i++) {
        await page.evaluate((y) => window.scrollTo(0, y), from + (to - from) * ease(i / n));
        await frame({ moved: true });
      }
    } else if (a.point) {
      const { x, y } = await locate(a.point);
      await moveTo(x, y, a.seconds ?? 0.8);
    } else if (a.click) {
      const { x, y } = await locate(a.click);
      await moveTo(x, y, a.seconds ?? 0.6);
      await page.mouse.click(x, y);
      state.ring = 0;
      state.settle = frames(0.6);
      await frame();
    } else if (a.select) {
      // A <select>: the pointer goes to it and the option is chosen, as a
      // keyboard would; headless Chrome draws no open drop-down to film.
      const { x, y } = await locate(a.select);
      await moveTo(x, y, a.seconds ?? 0.8);
      await page.select(a.select, String(a.value));
      state.ring = 0;
      state.settle = frames(0.6);
      await frame();
    } else if (a.drag) {
      // A range input: from its thumb to a fraction of its track, or to a value.
      const range = await page.$eval(a.drag, (el) => {
        const r = el.getBoundingClientRect();
        return { left: r.left, width: r.width, y: r.top + r.height / 2, min: +el.min || 0, max: +el.max || 100, value: +el.value };
      });
      const thumb = 8;
      const xAt = (fraction) => range.left + thumb + (range.width - 2 * thumb) * fraction;
      const fraction = a.value !== undefined ? (a.value - range.min) / (range.max - range.min) : a.to;
      const x0 = xAt((range.value - range.min) / (range.max - range.min));
      await moveTo(x0, range.y, 0.6);
      await page.mouse.down();
      const n = Math.max(1, frames(a.seconds) - frames(0.6));
      for (let i = 1; i <= n; i++) {
        state.x = x0 + (xAt(fraction) - x0) * (i / n);
        await page.mouse.move(state.x, state.y);
        await frame({ moved: true });
      }
      await page.mouse.up();
      state.settle = frames(0.6);
    } else if (a.slate) {
      const [head, ...rest] = a.slate;
      await page.goto('about:blank');
      await page.setContent(`<!doctype html><html><body style="margin:0;height:100vh;display:grid;place-content:center;background:#1b1b1b;color:#eee;font:400 26px/1.5 'IBM Plex Mono',Menlo,monospace;text-align:center"><div><div style="font-weight:600;font-size:34px;margin-bottom:18px;color:#fff">${head}</div>${rest.map((l) => `<div>${l}</div>`).join('')}</div></body></html>`);
      state.visible = false;
      await overlay();
      state.settle = frames(0.3);
    } else {
      throw new Error(`unknown action ${JSON.stringify(a)}`);
    }
  };

  const beats = plan();
  const timing = [];
  for (const beat of beats) {
    if (only.length && !only.includes(beat.id)) continue;
    const file = path.join(OUT, 'beats', `${beat.id}.mp4`);
    state.ffmpeg = spawn('ffmpeg', ['-y', '-loglevel', 'error', '-f', 'image2pipe', '-framerate', String(FPS), '-c:v', 'png', '-i', '-',
      '-c:v', 'libx264', '-preset', 'medium', '-crf', '14', '-tune', 'stillimage', '-pix_fmt', 'yuv420p', '-g', String(FPS), '-r', String(FPS), '-movflags', '+faststart', file],
    { stdio: ['pipe', 'inherit', 'inherit'] });
    const done = new Promise((resolve, reject) => state.ffmpeg.on('close', (code) => (code === 0 ? resolve() : reject(new Error(`ffmpeg ${code} on ${beat.id}`)))));
    state.frame = 0; state.screenshots = 0; state.last = null;
    const started = Date.now();
    for (const shot of beat.shots) {
      const before = state.frame;
      state.visible = true;
      for (const a of shot.actions ?? []) await act(a);
      const used = state.frame - before;
      if (used > shot.frames) throw new Error(`${shot.id}: its actions took ${used} frames, the shot has ${shot.frames}`);
      if (state.last === null) await overlay();
      while (state.frame - before < shot.frames) await frame();
    }
    state.ffmpeg.stdin.end();
    await done;
    const seconds = (Date.now() - started) / 1000;
    timing.push({ beat: beat.id, frames: state.frame, screenshots: state.screenshots, seconds });
    console.log(`${beat.id}: ${state.frame} frames (${(state.frame / FPS).toFixed(2)} s), ${state.screenshots} screenshots, rendered in ${seconds.toFixed(0)} s`);
  }
  await browser.close();
  if (errors.length) console.log(`browser errors: ${errors.join(' | ')}`);
  return timing;
};

// ---------------------------------------------------------------- the whole

const probe = (file) => {
  const r = spawnSync('ffprobe', ['-v', 'error', '-select_streams', 'v:0', '-count_frames', '-show_entries', 'stream=width,height,r_frame_rate,avg_frame_rate,nb_read_frames:format=duration', '-of', 'json', file], { encoding: 'utf8' });
  return JSON.parse(r.stdout);
};

const assemble = () => {
  const beats = plan();
  const missing = beats.filter((b) => !fs.existsSync(path.join(OUT, 'beats', `${b.id}.mp4`)));
  if (missing.length) { console.log(`not assembled: no file yet for ${missing.map((b) => b.id).join(', ')}`); return; }
  const list = path.join(OUT, `${WHOLE}-concat.txt`);
  fs.writeFileSync(list, beats.map((b) => `file 'beats/${b.id}.mp4'`).join('\n') + '\n');
  // Chapters: one a beat, at its start in the whole.
  const meta = path.join(OUT, `${WHOLE}-chapters.txt`);
  fs.writeFileSync(meta, `;FFMETADATA1\ntitle=${BEATS.title ?? 'Grid Explorer, silent capture'}\n` + beats.map((b) =>
    `\n[CHAPTER]\nTIMEBASE=1/${FPS}\nSTART=${b.start}\nEND=${b.start + b.frames}\ntitle=${b.id} ${b.title}`).join('\n') + '\n');
  const whole = path.join(OUT, `${WHOLE}.mp4`);
  const r = spawnSync('ffmpeg', ['-y', '-loglevel', 'error', '-f', 'concat', '-safe', '0', '-i', list, '-i', meta, '-map_metadata', '1', '-map_chapters', '1', '-c', 'copy', '-movflags', '+faststart', whole], { stdio: 'inherit' });
  if (r.status !== 0) throw new Error('ffmpeg could not join the beats');
  fs.writeFileSync(path.join(OUT, DEFAULT_BEATS ? 'beats.json' : `${WHOLE}.json`), JSON.stringify({
    file: `${WHOLE}.mp4`,
    fps: FPS,
    beats: beats.map((b) => ({ id: b.id, title: b.title, start: +(b.start / FPS).toFixed(3), seconds: +(b.frames / FPS).toFixed(3), file: `beats/${b.id}.mp4`,
      shots: b.shots.map((s) => ({ id: s.id, start: +(s.start / FPS).toFixed(3), seconds: s.seconds, narration: s.narration })) })),
  }, null, 2) + '\n');

  // Every file has the frames the plan says, at the rate it says.
  let ok = true;
  for (const b of beats) {
    const p = probe(path.join(OUT, 'beats', `${b.id}.mp4`)).streams[0];
    const good = +p.nb_read_frames === b.frames && p.r_frame_rate === `${FPS}/1` && p.width === Math.round(VIEW.width * VIEW.deviceScaleFactor);
    ok &&= good;
    console.log(`${good ? 'PASS' : 'FAIL'}  ${b.id}: ${p.nb_read_frames} frames (planned ${b.frames}), ${p.width}x${p.height} at ${p.r_frame_rate}`);
  }
  const w = probe(whole);
  const total = beats.reduce((t, b) => t + b.frames, 0);
  const good = +w.streams[0].nb_read_frames === total;
  ok &&= good;
  console.log(`${good ? 'PASS' : 'FAIL'}  the whole: ${w.streams[0].nb_read_frames} frames (planned ${total}), ${(+w.format.duration).toFixed(3)} s, ${w.streams[0].width}x${w.streams[0].height} at ${w.streams[0].r_frame_rate}`);

  // Stills: the first, middle and last frame of each beat, for looking at.
  for (const b of beats) {
    for (const [name, f] of [['a', 2], ['b', Math.floor(b.frames / 2)], ['c', b.frames - 2]]) {
      spawnSync('ffmpeg', ['-y', '-loglevel', 'error', '-ss', ((b.start + f) / FPS).toFixed(3), '-i', whole, '-frames:v', '1', path.join(OUT, 'stills', `${b.id}-${name}.png`)]);
    }
  }
  if (!ok) process.exitCode = 1;
};

const only = args.filter((a) => !a.startsWith('--'));
await run(only);
assemble();
