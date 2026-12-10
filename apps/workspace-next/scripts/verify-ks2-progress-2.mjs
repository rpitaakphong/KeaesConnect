import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { load, score, databaseAnswerKey as multipartKey } from './verify-ks2-science.mjs';

const app = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const test = load(path.join(app, 'src/features/tests/content/ks2-science/progress-test-2.ts')).ks2ScienceProgressTest2;
const questions = test.sections.flatMap(s => s.questions);
// Independently checked against STA 2016 Booklet 2B, mark-scheme printed pp.9–17.
const expected = {
  '1a': { choice1: 'move', choice2: 'breathe' }, '1b-i': 'webbed', '1b-ii': 'camouflage', '1b-iii': 'predators', '1c-i': 'claws_dig', '1c-ii': 'producer',
  '2a': 'ovary', '2b': 'tape_measure', '2c': 'consistent', '2d': 'large_light', '2e': 'air_resistance', '2f': 'animals',
  '3a': { choice1: 'light', choice2: 'air' }, '3b': 'less_light', '3c': { average: 'good_method', different: 'bad_method' }, '3d': 'evap_condense',
  '4a-i': 'prediction', '4a-ii': { next_step: 'infect_smallpox', evidence: 'no_smallpox' }, '4a-iii': 'reliable', '4b': '98', '4c': 'contradiction',
};
const prefix = 'ks2-sci-pt2-';
const fullAnswers = Object.fromEntries(Object.entries(expected).map(([id, answer]) => [prefix + id, answer]));
const cases = [];
function check(q, answer, expectedScore, detail) {
  const actual = score({ ...test, sections: [{ id: 'audit', label: 'Audit', questions: [q] }] }, { [q.id]: answer }).total;
  cases.push({ id: q.id, answer, expected: expectedScore, actual, detail });
}
const databaseAnswerKey = multipartKey;

for (const q of questions) {
  const id = q.id.slice(prefix.length);
  check(q, expected[id], q.points, 'official model answer');
  check(q, undefined, 0, 'blank');
  if (q.type === 'singleChoice') for (const c of q.choices) check(q, c.value, c.value === expected[id] ? 1 : 0, 'choice ' + c.value);
  if (['1a', '3a'].includes(id)) {
    const valid = id === '1a' ? ['move', 'breathe'] : ['light', 'air', 'minerals', 'warmth'];
    const options = q.fields[0].options.map(o => o.value);
    for (const a of options) for (const b of options) if (a !== b) check(q, { choice1: a, choice2: b }, valid.includes(a) && valid.includes(b) ? 1 : 0, 'distinct selection pair');
    check(q, { choice1: valid[0] }, 0, 'incomplete pair');
  }
  if (['3c', '4a-ii'].includes(id)) {
    for (const a of ['', ...q.fields[0].options.map(o => o.value)]) for (const b of ['', ...q.fields[1].options.map(o => o.value)]) {
      const fields = Object.keys(expected[id]);
      const n = Number(a === expected[id][fields[0]]) + Number(b === expected[id][fields[1]]);
      check(q, { [fields[0]]: a, [fields[1]]: b }, id === '4a-ii' ? n : Number(n === 2), 'complete partial-credit matrix');
    }
  }
}
const number = questions.find(q => q.id === prefix + '4b');
for (const value of ['98', '98.0', '098.00', '+98', ' 98.0 ', '\u00a098\ufeff']) check(number, value, 1, 'equivalent numeric reading');
for (const value of ['', ' ', '97.999', '98.001', '99', '98 people', '98junk', '9.8e1', 'NaN', 'Infinity', '9'.repeat(400), 98, ['98'], null, {}]) check(number, value, 0, 'invalid or incorrect number');
assert.equal(test.sections.length, 4);
assert.equal(questions.length, 21);
assert.equal(test.totalPoints, 22);
assert.equal(score(test, fullAnswers).total, 22);
assert.equal(score(test, {}).total, 0);
const assets = new Set();
for (const s of test.sections) {
  assert.equal(s.visualPlacement, 'perQuestion');
  assert.ok(s.questions[0].groupIntro.lead);
  for (const q of s.questions) {
    for (const v of q.visuals || []) assets.add(v.src);
    if (q.backgroundSrc) assets.add(q.backgroundSrc);
  }
}
assert.equal(assets.size, 9);
for (const asset of assets) assert.ok(fs.existsSync(path.join(app, 'public', asset)), asset);
assert.deepEqual(cases.filter(c => c.actual !== c.expected), []);
export { test, questions, cases, fullAnswers, databaseAnswerKey };
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) console.log(`Verified Progress Test 2: 21 parts, 22/22 model answers, zero for blanks, ${cases.length} scoring cases and nine assets.`);
