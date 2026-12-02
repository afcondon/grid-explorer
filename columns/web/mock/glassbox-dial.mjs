// A design mock's dial, written out as inline SVG.
//
//   node columns/web/mock/glassbox-dial.mjs
//
// prints the <svg> that columns/web/public/glassbox/index.html and light.html
// carry between their DIAL markers, and rewrites it there. It is a mock: the
// finished page draws the dial from the artifact. Every label and number here
// is read off devices/machines/overcurrent-relay.json by hand, and the moment
// shown (tripped at 2.000 s, on an overload from t = 0) is a run that file
// allows, not one recorded from it.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const pages = ['index.html', 'light.html'].map((f) => path.join(here, '..', 'public', 'glassbox', f));

const C = 320;                       // centre of a 640 x 640 dial
const f = (n) => Math.round(n * 100) / 100;
const at = (deg, r, cx = C, cy = C) => {
  const a = (deg * Math.PI) / 180;
  return [f(cx + r * Math.sin(a)), f(cy - r * Math.cos(a))];
};
const line = (deg, r1, r2, cls, cx, cy) => {
  const [x1, y1] = at(deg, r1, cx, cy); const [x2, y2] = at(deg, r2, cx, cy);
  return `<line class="${cls}" x1="${x1}" y1="${y1}" x2="${x2}" y2="${y2}"/>`;
};
const arc = (r, d1, d2, cls, extra = '') => {
  const [x1, y1] = at(d1, r); const [x2, y2] = at(d2, r);
  const sweep = d2 > d1 ? 1 : 0; const large = Math.abs(d2 - d1) > 180 ? 1 : 0;
  return `<path class="${cls}" ${extra} d="M${x1} ${y1} A${r} ${r} 0 ${large} ${sweep} ${x2} ${y2}"/>`;
};

const out = [];
const push = (s) => out.push(s);

// ---- the minute track: 60 hairlines; the states stand in for the hours
push('<g class="track">');
for (let i = 0; i < 60; i++) {
  const deg = i * 6;
  if (deg % 90 === 0 || deg === 135 || deg === 225) continue;
  push(line(deg, 300, i % 5 === 0 ? 288 : 294, i % 5 === 0 ? 'tick five' : 'tick'));
}
push('</g>');

// ---- the states. The run's cycle on the cardinals; the two final states on
// the diagonals below, drawn as a final state is in a statechart (a ring
// round a dot). Labels are the first clause of each state's "label".
const states = [
  { id: 'closed', label: 'Closed', deg: 0 },
  { id: 'picked-up', label: 'Picked up', deg: 90 },
  { id: 'tripped', label: 'Tripped', deg: 180 },
  { id: 'reclosing', label: 'Reclosed', deg: 270 },
];
for (const s of states) push(`<g class="state" data-state="${s.id}">${line(s.deg, 302, 274, 'index')}</g>`);
const finals = [
  { id: 'locked-out', label: 'Locked out', deg: 135 },
  { id: 'taken-out', label: 'Taken out', deg: 225 },
];
for (const s of finals) {
  const [x, y] = at(s.deg, 287);
  push(`<g class="state final" data-state="${s.id}"><circle class="final-ring" cx="${x}" cy="${y}" r="7"/><circle class="final-dot" cx="${x}" cy="${y}" r="3"/></g>`);
}
// labels, horizontal, set in from the indices
const label = (txt, x, y, anchor = 'middle', cls = 'state-label') =>
  `<text class="${cls}" x="${x}" y="${y}" text-anchor="${anchor}">${txt}</text>`;
// Labels follow the ring, as a chapter ring's lettering does: clockwise on
// the upper half, anticlockwise on the lower so that nothing is upside down.
const ringLabel = (id, deg, txt, cls = 'state-label', span = 40) => {
  const lower = deg > 100 && deg < 260;
  const r = lower ? (cls === 'state-label' ? 262 : 238) : 250;
  const [x1, y1] = at(lower ? deg + span : deg - span, r);
  const [x2, y2] = at(lower ? deg - span : deg + span, r);
  return `<path id="${id}" class="none" d="M${x1} ${y1} A${r} ${r} 0 0 ${lower ? 0 : 1} ${x2} ${y2}"/><text class="${cls}"><textPath href="#${id}" startOffset="50%" text-anchor="middle">${txt}</textPath></text>`;
};
for (const s of [...states, ...finals]) push(ringLabel(`l-${s.id}`, s.deg, s.label));
push(ringLabel('l-any', 225, 'from any state', 'small-label'));

// ---- the transitions, hairlines inside the chapter ring
// the cycle: closed -> picked-up -> tripped -> reclosing -> closed, at r 214
push('<g class="paths">');
push(arc(214, 4, 86, 'edge', 'marker-end="url(#arrow)"'));
push(arc(214, 94, 176, 'edge', 'marker-end="url(#arrow)"'));
push(arc(214, 184, 266, 'edge', 'marker-end="url(#arrow)"'));
push(arc(214, 274, 356, 'edge', 'marker-end="url(#arrow)"'));
// drop-out: picked-up -> closed, the hysteresis, at r 200
push(arc(200, 82, 8, 'edge quiet', 'marker-end="url(#arrow)"'));
// picked-up -> locked-out, when no reclose is left
{
  const [x1, y1] = at(96, 222); const [x2, y2] = at(131, 278);
  push(`<path id="lockout" class="edge" marker-end="url(#arrow)" d="M${x1} ${y1} Q${at(112, 262).join(' ')} ${x2} ${y2}"/>`);
}
// reclosing -> picked-up, an overload after the reclose: a chord over the top
{
  const [x1, y1] = at(282, 214); const [x2, y2] = at(78, 214);
  push(`<path id="chord" class="edge quiet" marker-end="url(#arrow)" d="M${x1} ${y1} Q${C} 196 ${x2} ${y2}"/>`);
}
push('</g>');
// guard lettering along the paths
const onArc = (id, r, d1, d2, txt, cls = 'guard') => {
  const [x1, y1] = at(d1, r); const [x2, y2] = at(d2, r);
  const sweep = d2 > d1 ? 1 : 0;
  return `<path id="${id}" class="none" d="M${x1} ${y1} A${r} ${r} 0 0 ${sweep} ${x2} ${y2}"/><text class="${cls}"><textPath href="#${id}" startOffset="50%" text-anchor="middle">${txt}</textPath></text>`;
};
push(onArc('g-pick', 222, 10, 80, 'loading at or over 100 %'));
push(onArc('g-drop', 186, 14, 76, 'below 95 %'));
push(onArc('g-lock', 230, 100, 128, 'none left'));

// ---- the hand: the current state. The only red on the page. It is drawn
// under the registers, so it never hides the timer that is running.
push(`<g class="hand" transform="rotate(180 ${C} ${C})"><line x1="${C}" y1="${C + 40}" x2="${C}" y2="${C - 232}"/><circle cx="${C}" cy="${C - 228}" r="8.5"/><circle cx="${C}" cy="${C}" r="5.5"/></g>`);

// ---- the registers: one per deadline, a full turn is the deadline
const registers = [
  { id: 'trip-delay', name: 'Trip delay', ms: 2000, minor: 100, major: 500, deg: 90 },
  { id: 'dead-time', name: 'Dead time', ms: 5000, minor: 200, major: 1000, deg: 180, running: true },
  { id: 'reclaim', name: 'Reclaim', ms: 20000, minor: 1000, major: 5000, deg: 270 },
];
for (const reg of registers) {
  const [cx, cy] = at(reg.deg, 128);
  const R = 60;
  push(`<g class="register${reg.running ? ' running' : ''}" data-deadline="${reg.id}">`);
  push(`<circle class="reg-ring" cx="${cx}" cy="${cy}" r="${R}"/>`);
  for (let t = 0; t < reg.ms; t += reg.minor) {
    const deg = (t / reg.ms) * 360;
    push(line(deg, R, t % reg.major === 0 ? R - 10 : R - 5, t % reg.major === 0 ? 'reg-tick major' : 'reg-tick', cx, cy));
  }
  push(`<text class="reg-name" x="${cx}" y="${cy + 22}" text-anchor="middle">${reg.name}</text>`);
  push(`<text class="reg-end" x="${cx}" y="${cy + 37}" text-anchor="middle">${reg.ms / 1000} s</text>`);
  // the hand: at rest on 0 unless this deadline is running
  push(`<g class="reg-hand"><line x1="${cx}" y1="${cy + 9}" x2="${cx}" y2="${cy - R + 6}"/><circle cx="${cx}" cy="${cy}" r="2.6"/></g>`);
  push('</g>');
}

// ---- the reclose count, in a date window under Closed
push(`<g class="window"><rect x="${C - 30}" y="124" width="60" height="26"/><text class="window-num" x="${C}" y="142" text-anchor="middle">0 / 1</text><text class="small-label" x="${C}" y="166" text-anchor="middle">recloses used</text></g>`);

// ---- the maker's line, where a watch has one: the file's id and format
push(`<text class="maker" x="${C}" y="${C - 104}" text-anchor="middle">overcurrent-relay</text>`);
push(`<text class="maker sub" x="${C}" y="${C - 90}" text-anchor="middle">glassbox 3 · milliseconds</text>`);

const svg = `<svg class="dial" viewBox="0 0 640 640" role="img" aria-labelledby="dial-title dial-desc">
<title id="dial-title">The overcurrent relay, drawn as a dial</title>
<desc id="dial-desc">Its four running states sit at twelve, three, six and nine o'clock: Closed, Picked up, Tripped, Reclosed. Its two final states, Locked out and Taken out, sit below at half past four and half past seven. Three small registers time the trip delay (2 s), the dead time (5 s) and the reclaim time (20 s). A window shows the reclose count, 0 of 1. The red hand points at Tripped, and the dead-time register is running.</desc>
<defs><marker id="arrow" viewBox="0 0 8 8" refX="7" refY="4" markerWidth="8" markerHeight="8" markerUnits="userSpaceOnUse" orient="auto"><path d="M1 1 L7 4 L1 7" class="arrowhead"/></marker></defs>
<g id="dial-body">
<circle class="face" cx="${C}" cy="${C}" r="316"/>
${out.join('\n')}
</g>
</svg>`;

// The page carries the dial twice: once on the front, and once beside the
// sections after "The movement" (hidden from assistive technology). The
// second copy's ids are prefixed so that they stay unique.
const copy = (prefix) => svg
  .replace(/\bid="/g, `id="${prefix}`)
  .replace(/href="#/g, `href="#${prefix}`)
  .replace(/url\(#/g, `url(#${prefix}`)
  .replace(/ role="img" aria-labelledby="[^"]*"/, ' aria-hidden="true"')
  .replace(/<title[^]*?<\/desc>\n/, '');

for (const p of pages) {
  if (!fs.existsSync(p)) continue;
  const html = fs.readFileSync(p, 'utf8');
  const next = html
    .replace(/<!-- DIAL -->[\s\S]*?<!-- \/DIAL -->/, `<!-- DIAL -->\n${svg}\n<!-- /DIAL -->`)
    .replace(/<!-- DIAL2 -->[\s\S]*?<!-- \/DIAL2 -->/, `<!-- DIAL2 -->\n${copy('b-')}\n<!-- /DIAL2 -->`);
  fs.writeFileSync(p, next);
  console.log('wrote', path.relative(process.cwd(), p));
}
