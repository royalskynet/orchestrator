// issue #2：S1 呼叫數只建議不改派（建議線與改派線共用 st.suggested）、純機械 Bash 不計次、已派未回凍結。
import { test } from 'node:test';
import assert from 'node:assert';
import { newState, onPreTool, onDispatched, onWorkerBack, isMechanical, countsTowardS1, S1_SUGGEST } from '../../hooks/lib.mjs';

const bash = (command) => ({ tool: 'Bash', input: { command }, cwd: '/tmp' });
const run = (st, command) => onPreTool(st, bash(command));

test('純機械 Bash 不計次：cp/mkdir/git 長串不觸發任何動作', () => {
  let st = newState();
  const cmds = [
    'cp a b', 'mkdir -p x/y', 'git add .', 'git commit -m wip', 'mv x z',
    'cd /tmp && git push', 'touch f', 'chmod 755 f', 'rm -rf tmp.d',
    'sed -i.bak s/a/b/ f', 'A=1 cp c d', 'tar czf a.tgz x',
  ];
  for (let i = 0; i < 30; i++) for (const c of cmds) st = run(st, c).st;
  assert.equal(st.calls, 0);
  assert.equal(st.suggested, false);
  assert.equal(st.reroute, null);
});

test('isMechanical：混了非機械段、命令替換就回 false', () => {
  for (const c of ['cp a b && mkdir x', 'git add .; git commit -m x; git push']) assert.equal(isMechanical(c), true, c);
  for (const c of ['cp a b && node build.js', 'cp "$(f)" b', 'cp a `m`', 'mkdir x; echo hi']) assert.equal(isMechanical(c), false, c);
  assert.equal(countsTowardS1('Bash', { command: 'git commit -m x' }), false);
  assert.equal(countsTowardS1('Bash', { command: 'node build.js' }), true);
});

test('S1 到建議線提示一次，之後多少次都不再提示也不改派', () => {
  let st = newState();
  let sawSuggest = false;
  for (let i = 1; i <= S1_SUGGEST * 3; i++) {
    const r = run(st, 'node build.js');
    st = r.st;
    if (r.action?.kind === 'suggest') sawSuggest = true;
    else assert.equal(r.action, null, `call ${i}: ${JSON.stringify(r.action)}`);
    assert.notEqual(r.action?.kind, 'reroute', `call ${i} 不得改派`);
  }
  assert.equal(sawSuggest, true);
  assert.equal(st.calls, S1_SUGGEST * 3);
});

test('改派線（S5）觸發後也算本段那次提示，之後不再建議', () => {
  let st = newState();
  const r0 = run(st, 'npm install');
  st = r0.st;
  assert.equal(r0.action?.kind, 'reroute');
  assert.match(r0.action.via, /^S5/);
  for (let i = 0; i < S1_SUGGEST + 2; i++) {
    const r = run(st, 'node build.js');
    st = r.st;
    assert.notEqual(r.action?.kind, 'suggest', `call ${i}`);
  }
});

test('S5／S3 這種看內容的訊號在本段提示過之後仍可改派', () => {
  let st = newState();
  for (let i = 0; i < S1_SUGGEST; i++) st = run(st, 'node build.js').st; // 先觸發 suggest
  const r = run(st, 'npm install');
  assert.equal(r.action?.kind, 'reroute');
  assert.match(r.action.via, /^S5/);
});

test('已派未回：pending 期間計數凍結不判定，worker 回來恢復', () => {
  let st = newState();
  // 先改派（S5），模擬 Agent 派出：PreToolUse(Agent) 重設計數 → PostToolUse 確認 → pending
  st = run(st, 'npm install').st;
  st = onPreTool(st, { tool: 'Agent', input: { subagent_type: 'o-worker', prompt: 'x' }, cwd: '/tmp' }).st;
  st = onDispatched(st);
  assert.equal(st.reroute?.pending, true);
  assert.equal(st.calls, 0);
  for (let i = 0; i < S1_SUGGEST * 2; i++) {
    const r = run(st, 'node build.js');
    st = r.st;
    assert.equal(r.action, null, `pending 中 call ${i}`);
  }
  assert.equal(st.calls, 0, 'pending 期間不計次');
  st = onWorkerBack(st);
  assert.equal(st.reroute?.pending, false);
  let sawSuggest = false;
  for (let i = 0; i < S1_SUGGEST; i++) {
    const r = run(st, 'node build.js');
    st = r.st;
    if (r.action?.kind === 'suggest') sawSuggest = true;
  }
  assert.equal(sawSuggest, true, 'worker 回來後恢復計數與建議');
});
