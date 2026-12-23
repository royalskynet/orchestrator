// wo-preflight：派工前用 dcq 同一支驗收抽取（wo-verify --dump）跑一遍。
// 成果類 check 必須全失敗、守護類 guard 必須全通過；已成立的 check＝空轉，退回。
import { test } from 'node:test';
import assert from 'node:assert';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
const here = path.dirname(fileURLToPath(import.meta.url));
const run = f => spawnSync('bash', [path.join(here, '../../scripts/wo-preflight.sh'), path.join(here, 'fixtures/preflight', f + '.md')], { encoding: 'utf8' });

test('good：check 全失敗、guard 全通過 → 0', () => assert.equal(run('good').status, 0, run('good').stdout));
test('vacuous：開工前已成立的 check → 退回', () => { const r = run('vacuous'); assert.equal(r.status, 1); assert.match(r.stdout + r.stderr, /空轉|已成立|vacuous/); });
test('badguard：守護類開工前就失敗 → 退回', () => { const r = run('badguard'); assert.equal(r.status, 1); assert.match(r.stdout + r.stderr, /守護|guard/); });
test('tailrc：`| tail; echo rc=$?` 讀到 tail 的 rc → 退回', () => { const r = run('tailrc'); assert.equal(r.status, 1); assert.match(r.stdout + r.stderr, /rc=|tail/); });
test('nohelper：整段當一條 check，開工前失敗 → 0', () => assert.equal(run('nohelper').status, 0));
