// Generate the page's protection fixtures: the devices package's simulation
// on case30, against pandapower, wrapped as the proposed POST /api/protection
// would wrap it. See README.md in this directory.
//
//   node columns/web/fixtures/generate.mjs        (after `make api` and `spago build` in columns/web)
//
// The simulation runs here, on Node (GE.Fixture.Generate, compiled by purs).
// Its solver answers from a table; every run that asks for a topology the
// table lacks stops and says which. solve.py has pandapower answer those, in
// one Python process, and the runs go again, until none asks for anything new.

import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { generate } from '../output/GE.Fixture.Generate/index.js';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, '..', '..', '..');
const OUT = path.join(HERE, '..', 'public', 'fixtures', 'protection');
const PYTHON = path.join(ROOT, '.venv', 'bin', 'python');
const SCRATCH = fs.mkdtempSync(path.join(process.env.TMPDIR ?? '/tmp', 'ge-fixtures-'));

// What the fixtures cover: every branch out alone, with and without
// under-voltage shedding, at the default operating point.
const LOAD_FACTORS = [0.7];
const BRANCHES = Array.from({ length: 41 }, (_, i) => i);
const requests = LOAD_FACTORS.flatMap((loadFactor) =>
  BRANCHES.flatMap((b) => [true, false].map((underVoltage) => ({ forcedOut: [b], loadFactor, underVoltage }))));

const machine = (name) => fs.readFileSync(path.join(ROOT, 'devices', 'machines', `${name}.json`), 'utf8');
const overcurrent = machine('overcurrent-relay');
const underVoltage = machine('under-voltage-shedding');

const solve = (questions) => {
  const q = path.join(SCRATCH, 'questions.json');
  const a = path.join(SCRATCH, 'answers.json');
  fs.writeFileSync(q, JSON.stringify(questions));
  execFileSync(PYTHON, [path.join(HERE, 'solve.py'), q, a], { stdio: 'inherit' });
  return JSON.parse(fs.readFileSync(a, 'utf8'));
};

const networks = solve(LOAD_FACTORS.map((loadFactor) => ({ key: `network ${loadFactor}`, loadFactor, network: true })))
  .map((answer, i) => ({ loadFactor: LOAD_FACTORS[i], network: answer.network }));
const solutions = [];

for (let pass = 1; ; pass++) {
  const out = JSON.parse(generate(overcurrent)(underVoltage)(JSON.stringify({ networks, solutions, requests })));
  if (out.error) throw new Error(out.error);
  console.log(`pass ${pass}: ${out.fixtures.length} of ${requests.length} runs complete, ${out.missing.length} solves wanted`);
  if (out.missing.length === 0) {
    fs.rmSync(OUT, { recursive: true, force: true });
    fs.mkdirSync(OUT, { recursive: true });
    for (const { name, answer } of out.fixtures) fs.writeFileSync(path.join(OUT, name), JSON.stringify(answer));
    console.log(`wrote ${out.fixtures.length} fixtures to ${path.relative(ROOT, OUT)} (${solutions.length} pandapower solves)`);
    break;
  }
  for (const answer of solve(out.missing)) solutions.push({ key: answer.key, result: answer.result });
  if (pass > 200) throw new Error('more than 200 passes: a run that never stops asking');
}
fs.rmSync(SCRATCH, { recursive: true, force: true });
