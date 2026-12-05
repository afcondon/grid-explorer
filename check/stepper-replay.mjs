// The stepper's runs, replayed in JavaScript, against the real solver's answers.
//
//   node check/stepper-replay.mjs [data directory] [expected directory] [language]
//   (or `make check-stepper`; defaults: columns/web/public/py/stepper/data, build/stepper-expected, Python)
//
// `make check-stepper-julia` runs it over the Julia replay's recording
// (columns/web/public/jl/stepper/data, build/stepper-expected-julia, Julia):
// PowerModels' answers, recorded under purejl by check/record_stepper_julia.sh,
// and the answers the API gives on Julia. What follows says Python and
// pandapower for the default.
//
// For every load factor the stepper recorded, reads the recording the page
// loads (data/lf-NNN.json) and the two device artifacts the page loads
// (data/machines/*.json), and replays every scenario of the recorded space
// with the page's own compiled JavaScript: `Grid.Stepper.replayAll` from
// columns/web/output, the modules the page's bundle is made of, which runs
// each scenario with `Grid.Stepper.runFrom` as the page does. Each answer must
// be the text the API gives for the same request on Python against pandapower
// (build/stepper-expected/lf-NNN.json.gz, written by check/record_stepper.py),
// byte for byte, and every scenario must be recorded.

import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { fileURLToPath } from 'node:url';

const ROOT = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const DATA = path.resolve(process.argv[2] ?? path.join(ROOT, 'columns/web/public/py/stepper/data'));
const EXPECTED = path.resolve(process.argv[3] ?? path.join(ROOT, 'build/stepper-expected'));
const LANGUAGE = process.argv[4] ?? 'Python';
const OUTPUT = path.join(ROOT, 'columns/web/output');

let failures = 0;
const check = (name, ok, detail = '') => {
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${detail ? `  (${detail})` : ''}`);
  if (!ok) failures += 1;
};

const { replayAll, stepperLoadFactors, recordingFile } = await import(path.join(OUTPUT, 'Grid.Stepper/index.js'));
const machines = {
  overcurrent: fs.readFileSync(path.join(DATA, 'machines/overcurrent-relay.json'), 'utf8'),
  underVoltage: fs.readFileSync(path.join(DATA, 'machines/under-voltage-shedding.json'), 'utf8'),
};
check('the page\'s machine files are the device artifacts, unchanged',
  machines.overcurrent === fs.readFileSync(path.join(ROOT, 'devices/machines/overcurrent-relay.json'), 'utf8')
    && machines.underVoltage === fs.readFileSync(path.join(ROOT, 'devices/machines/under-voltage-shedding.json'), 'utf8'));

let scenarios = 0;
let characters = 0;
let calls = 0;
const firstDifference = (a, b) => {
  let i = 0;
  while (i < a.length && i < b.length && a[i] === b[i]) i += 1;
  return i;
};
for (const loadFactor of stepperLoadFactors) {
  const file = recordingFile(loadFactor);
  const recordingText = fs.readFileSync(path.join(DATA, file), 'utf8');
  calls += JSON.parse(recordingText).calls.length;
  const expected = JSON.parse(zlib.gunzipSync(fs.readFileSync(path.join(EXPECTED, `${file}.gz`))).toString('utf8'));
  const replayed = replayAll(machines)(recordingText);
  if (replayed.problems.length > 0) {
    check(`${file}: the recording reads`, false, replayed.problems.join('; '));
    continue;
  }
  const keys = (list) => list.map((a) => a.scenario).join('\n');
  check(`${file}: the same ${expected.length} scenarios, in the same order, as the recorder ran`,
    keys(replayed.answers) === keys(expected), `${replayed.answers.length} replayed`);
  const unrecorded = replayed.answers.filter((a) => !a.recorded).map((a) => a.scenario);
  const differing = [];
  replayed.answers.forEach((answer, i) => {
    const want = expected[i];
    if (!want || !answer.recorded) return;
    if (answer.answer !== want.answer) {
      const at = firstDifference(want.answer, answer.answer);
      differing.push(`${answer.scenario} from character ${at}: ${LANGUAGE} ${want.answer.slice(Math.max(0, at - 30), at + 60)} | js ${answer.answer.slice(Math.max(0, at - 30), at + 60)}`);
    }
    scenarios += 1;
    characters += want.answer.length;
  });
  check(`${file}: every scenario's solver calls are in the recording`, unrecorded.length === 0, unrecorded.slice(0, 3).join('; '));
  check(`${file}: every replayed run gives ${LANGUAGE}'s answer, byte for byte`, differing.length === 0, differing.slice(0, 2).join(' || '));
}
console.log(`  ${scenarios} runs replayed from ${calls} recorded calls, ${characters.toLocaleString('en')} characters of answers`);
console.log(failures === 0 ? '\nstepper replay: all passed' : `\nstepper replay: ${failures} failed`);
process.exit(failures === 0 ? 0 : 1);
