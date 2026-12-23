// SessionEnd（issue #3/#1）：有 goal 檔就落 supervise .goal（首行＝SESS 列），verify 腳本看派工帳本是否結清。
import { test, after } from 'node:test';
import assert from 'node:assert';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';

const state = fs.mkdtempSync(path.join(os.tmpdir(), 'dg-se-state-'));
const sup = fs.mkdtempSync(path.join(os.tmpdir(), 'dg-se-sup-'));
process.env.DEGUARD_STATE = state;
process.env.DEGUARD_SUPERVISE_STATE = sup;
process.env.DEGUARD_LOG = path.join(state, 'hook.log');

const { writeSessionGoal } = await import('../../hooks/session-end.mjs');

const ledger = (sid, pending) => fs.writeFileSync(path.join(state, `ledger-${sid}.json`), JSON.stringify({ pending, orphanStops: [] }));
const runVerify = (sid) => spawnSync('bash', [path.join(state, `verify-${sid}.sh`)], { encoding: 'utf8' });

test('有 goal 檔 → 寫 .goal：首行 SESS 列、附 goal 全文、無派工時 verify PASS', () => {
  const sid = 'sess-abc';
  fs.writeFileSync(path.join(state, `goal-${sid}.md`), '把 30 個檔搬過去\n');
  const tr = path.join(state, 't.jsonl');
  const out = writeSessionGoal({ session_id: sid, transcript_path: tr });
  assert.equal(out, path.join(sup, `${sid}.goal`));
  const lines = fs.readFileSync(out, 'utf8').split('\n');
  const [name, sock, tgt, transcript, verify] = lines[0].split('|');
  assert.deepEqual([name, sock, tgt, transcript], [sid, '-', '-', tr]);
  assert.equal(verify, path.join(state, `verify-${sid}.sh`));
  assert.match(lines.slice(1).join('\n'), /搬過去/);
  ledger(sid, []);
  const r = runVerify(sid);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.equal(r.stdout.trim().split('\n').at(-1), 'PASS');
});

test('帳本有未結清派工 → verify FAIL（supervise 會標 lost＋通知）', () => {
  const sid = 'sess-open';
  fs.writeFileSync(path.join(state, `goal-${sid}.md`), 'g');
  writeSessionGoal({ session_id: sid, transcript_path: '-' });
  ledger(sid, [{ id: 'd1', kind: 'dcq', status: 'launched', jobId: '1794583085-56219-x', cwd: '/tmp', createdAt: 1 }]);
  const r = runVerify(sid);
  assert.equal(r.status, 1, r.stdout + r.stderr);
  assert.equal(r.stdout.trim().split('\n').at(-1), 'FAIL');
  // 完工＋重驗過 → PASS
  ledger(sid, [{ id: 'd1', kind: 'agent', status: 'terminal', cwd: '/tmp', createdAt: 1, verified: { rc: 0, at: 1, fp: null } }]);
  const r2 = runVerify(sid);
  assert.equal(r2.status, 0, r2.stdout + r2.stderr);
  assert.equal(r2.stdout.trim().split('\n').at(-1), 'PASS');
});

test('沒有 goal 檔 → 不落 .goal；sid 特殊字元會被 safeId 清洗', () => {
  assert.equal(writeSessionGoal({ session_id: 'sess-none' }), null);
  assert.equal(fs.existsSync(path.join(sup, 'sess-none.goal')), false);
  fs.writeFileSync(path.join(state, 'goal-weirdid.md'), 'g');
  const out = writeSessionGoal({ session_id: 'weird/../id', transcript_path: '-' });
  assert.equal(path.basename(out), 'weirdid.goal');
});

after(() => {
  fs.rmSync(state, { recursive: true, force: true });
  fs.rmSync(sup, { recursive: true, force: true });
});
