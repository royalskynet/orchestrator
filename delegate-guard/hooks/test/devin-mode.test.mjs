// node hooks/test/devin-mode.test.mjs → ALL PASS
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFile, execFileSync } from 'node:child_process';
const T = fs.mkdtempSync(path.join(os.tmpdir(), 'dm-'));
process.env.DEGUARD_STATE = path.join(T, 'state');
process.env.DEGUARD_LOG = path.join(T, 'log');
process.env.DEGUARD_POLICY = path.join(T, 'policy.conf');
process.env.DEGUARD_AGENTS_DIR = path.join(T, 'agents');
fs.mkdirSync(process.env.DEGUARD_AGENTS_DIR, { recursive: true });
fs.writeFileSync(path.join(process.env.DEGUARD_AGENTS_DIR, 'tiny.md'), '---\nname: tiny\nmodel: haiku\n---\nbody\n');
fs.writeFileSync(path.join(process.env.DEGUARD_AGENTS_DIR, 'big.md'), '---\nname: big\n---\nmodel: haiku（內文，不算）\n');
const { devinDecision, subagentModel } = await import('../devin-mode.mjs');
const setPolicy = (s) => fs.writeFileSync(process.env.DEGUARD_POLICY, s);
let n = 0; const sid = () => `s${++n}`;
const d = (s, tool, input, cwd = '/work/repo') => devinDecision({ sid: s, tool, input, cwd });
const denied = (r) => r?.kind === 'gate';
const forbiddenLogs = () => { try { return fs.readFileSync(process.env.DEGUARD_LOG, 'utf8').split('\n').filter((l) => l.includes('devin-forbidden')).length; } catch { return 0; } };
const shadowLines = () => { try { return fs.readFileSync(process.env.DEGUARD_LOG, 'utf8').split('\n').filter((l) => l.includes('shadow\tdevin-unknown')); } catch { return []; } };

setPolicy('agent.cc=on\norder.default=devin\n');
{ const s = sid();
  assert.ok(denied(d(s, 'Edit', { file_path: '/work/repo/src/a.js' })), 'Edit 程式檔被擋（即使已 Read）');
  assert.ok(denied(d(s, 'Write', { file_path: '/work/repo/README.md' })), 'README 也要派');
  assert.equal(d(s, 'Write', { file_path: '/work/repo/task/SPEC.md' }), null, 'task/ 規劃產物放行');
  assert.equal(d(s, 'Write', { file_path: '/tmp/spec.md' }), null, '/tmp 規格放行');
  assert.equal(d(s, 'Edit', { file_path: `${os.homedir()}/.claude/agents/o-worker.md` }), null, 'o 禁區放行');
  assert.equal(d(s, 'Bash', { command: 'git commit -qm x && git push' }), null, 'git 放行');
  assert.equal(d(s, 'Bash', { command: 'bash test/foo_test.sh' }), null, '跑測試放行');
  assert.equal(d(s, 'Bash', { command: 'ls -la | head' }), null, '唯讀放行');
  assert.equal(d(s, 'Bash', { command: 'x=1 # deguard:self 要即時上下文\nsed -i s/a/b/ f.js' }), null, 'deguard:self 放行');
}
{ const s = sid();
  assert.ok(denied(d(s, 'Bash', { command: "sed -i '' s/a/b/ src/a.js" })), 'sed -i 被擋');
  assert.ok(denied(d(s, 'Bash', { command: "python3 - <<'EOF'\nopen('src/a.js','w').write('x')\nEOF" })), 'python heredoc 寫檔被擋');
  assert.ok(denied(d(s, 'Bash', { command: 'echo hi > src/out.txt' })), '重導向寫程式檔被擋');
  assert.equal(d(s, 'Bash', { command: 'echo hi > /tmp/out.txt' }), null, '重導向到 /tmp 放行');
  assert.equal(d(s, 'Bash', { command: 'bash ~/dev/ds-claude/skills/ds-claude/scripts/ds-dispatch.sh /work/repo easy' }), null, 'ds-dispatch 放行');
}
{ // G2：搬動／刪改類指令寫非規劃路徑要擋；規劃路徑與禁區仍放行
  for (const c of ['cp /tmp/a.js src/a.js', 'mv /tmp/a.js src/a.js', 'rm -rf src', 'touch src/new.js', 'ln -sf /tmp/a src/a.js', 'chmod +x src/run.sh'])
    assert.ok(denied(d(sid(), 'Bash', { command: c })), `搬動類要擋：${c}`);
  for (const c of ['cp /tmp/a /tmp/b', 'mkdir -p task', 'rm -f /tmp/x', 'chmod +x task/verify.sh', 'touch ~/.claude/delegate-guard.off', 'sed -n 1,5p src/a.js', 'git commit -qm x && git push', 'git checkout -- src/a.js', 'bash test/foo_test.sh'])
    assert.equal(d(sid(), 'Bash', { command: c }), null, `搬動類例外要放行：${c}`);
}
{ // G2：未知 Bash 只記指令字 shadow，不擋、不記參數；唯讀與 rtk 包裝不記
  let before = shadowLines().length;
  for (const c of ['ls -la', 'rtk ls src', 'rtk grep -n x src | head']) assert.equal(d(sid(), 'Bash', { command: c }), null, `唯讀放行：${c}`);
  assert.equal(shadowLines().length, before, '唯讀／rtk 包裝不產生 shadow 行');
  before = shadowLines().length;
  assert.equal(d(sid(), 'Bash', { command: 'frobnicate --out src/a.js' }), null, '未知指令先放行');
  assert.equal(shadowLines().length, before + 1, '未知指令記一行 shadow');
  assert.ok(shadowLines().at(-1).includes('shadow\tdevin-unknown\tfrobnicate'), 'shadow 行有指令字');
  assert.equal(d(sid(), 'Bash', { command: 'frobnicate --token abc123' }), null, '帶參數的未知指令仍放行');
  assert.ok(!shadowLines().at(-1).includes('abc123'), 'shadow 行不含參數');
}
{ const s = sid();
  const before = forbiddenLogs();
  assert.ok(denied(d(s, 'Bash', { command: 'echo x > src/a.js # see ~/.claude/x' })), '註解裡的禁區字樣不放行整條');
  assert.equal(forbiddenLogs(), before, '註解裡的禁區字樣不記 devin-forbidden');
  assert.ok(denied(d(sid(), 'Write', { file_path: '/work/repo/src/task/a.js' })), 'src/task/ 不是規劃路徑（Write）');
  assert.ok(denied(d(sid(), 'Bash', { command: 'echo x > src/task/a.js' })), 'src/task/ 不是規劃路徑（Bash）');
  const r = fs.mkdtempSync(path.join(os.tmpdir(), 'dmr-'));
  fs.mkdirSync(path.join(r, '.git'));
  assert.equal(d(sid(), 'Write', { file_path: path.join(r, 'task/SPEC.md') }, '/somewhere/else'), null, 'git repo 根的 task/ 放行');
  const x = fs.mkdtempSync(path.join(os.tmpdir(), 'dmx-'));
  assert.ok(denied(d(sid(), 'Write', { file_path: path.join(x, 'task/a.md') }, '/somewhere/else')), '非 repo 根、非 cwd 的 task/ 不放行');
}
{ const s = sid();   // 防鎖死：連擋 3 次，第 4 次放行；派工指令歸零
  for (let i = 0; i < 3; i++) assert.ok(denied(d(s, 'Edit', { file_path: '/work/repo/a.js' })));
  assert.equal(d(s, 'Edit', { file_path: '/work/repo/a.js' }), null, '第 4 次放行');
  assert.ok(denied(d(s, 'Edit', { file_path: '/work/repo/a.js' })), '第 5 次重新計數要擋');
  d(s, 'Bash', { command: 'ds-dispatch.sh /work/repo easy' });
  assert.ok(denied(d(s, 'Edit', { file_path: '/work/repo/a.js' })), '派工後歸零重新擋');
}
{ const s = sid();   // 審查反例：不能靠關鍵字、cd /tmp、git、路徑技巧放行整條
  for (const c of ['echo ds-dispatch.sh; echo x > src/a.js', 'mkdir -p src > src/a.js', 'cd /tmp; echo x > /work/repo/src/a.js',
    'git status; echo x > src/a.js; git add src/a.js', 'echo x > src/.config/a.js', 'echo x > task/../src/a.js', 'echo hi > /dev/null.txt', 'echo hi &> src/out.txt', 'tee /tmp/log a.js', 'tee /tmp/log README', "echo x > 'src/a b.js'"])
    assert.ok(denied(d(`${s}${c.length}`, 'Bash', { command: c })), `反例要擋：${c}`);
  assert.equal(d(`${s}t`, 'Write', { file_path: '/work/repo/task/plan.md' }), null, 'task/ 整個目錄放行');
  assert.equal(d(`${s}n`, 'Bash', { command: 'echo hi > /dev/null; echo y 2>/dev/null' }), null, '/dev/null 放行');
  assert.equal(d(`${s}t2`, 'Write', { file_path: '/work/repo/task/sub/plan.md' }), null, 'task/ 子目錄放行');
  assert.ok(denied(d(`${s}e`, 'Edit', { file_path: 'task/../src/a.js' })), 'Edit task/../ 要擋');
  assert.equal(d(`${s}ok`, 'Bash', { command: 'git commit -qm "a <b@c.d>" && git push' }), null, 'git 訊息裡的 < > 不算寫檔');
  assert.equal(d(`${s}ok2`, 'Bash', { command: 'printf "%s -> " x; for o in a b; do echo $o; done' }), null, '引號內 > 不算');
  assert.equal(d(`${s}ok3`, 'Bash', { command: 'bash test/x_test.sh > /tmp/o.txt 2>&1; echo rc=$?' }), null, '跑測試輸出到 /tmp 放行');
}
setPolicy('order.default=od\n');
assert.equal(d(sid(), 'Edit', { file_path: '/work/repo/a.js' }), null, 'order=od 不擋');
setPolicy('order.default=devin\norder.default=od\n');
assert.equal(d(sid(), 'Edit', { file_path: '/work/repo/a.js' }), null, '同 key 取最後一行（od）不擋');
setPolicy('# order.default=devin\norder.default=od\n');
assert.equal(d(sid(), 'Edit', { file_path: '/work/repo/a.js' }), null, '註解行不算');
setPolicy('order.default=devin\nagent.cc=off\n');
assert.equal(d(sid(), 'Edit', { file_path: '/work/repo/a.js' }), null, 'agent.cc=off 不擋');
fs.rmSync(process.env.DEGUARD_POLICY);
assert.equal(d(sid(), 'Edit', { file_path: '/work/repo/a.js' }), null, '沒有 policy.conf 不擋');
// 端到端：真的跑 hook 程序，帶 agent_id（Haiku 子代理）放行、主 session 被擋
setPolicy('order.default=devin\n');
{ const s = sid();
  const edit = () => d(s, 'Edit', { file_path: '/work/repo/a.js' });
  assert.ok(denied(edit()));
  assert.ok(denied(edit()));
  assert.equal(d(s, 'Bash', { command: 'echo ds-dispatch.sh' }), null, 'echo ds-dispatch.sh 本身放行');
  assert.equal(d(s, 'Bash', { command: 'dcq status' }), null, 'dcq status 本身放行');
  assert.ok(denied(edit()), 'echo ds-dispatch.sh／dcq status 不歸零，下一次仍是第 3 次擋');
  assert.equal(edit(), null, '再下一次放行');
}
for (const cmd of ['bash /x/ds-dispatch.sh /work/repo easy', 'DCQ_MODELS=devin dcq add /tmp/t.md /work/repo mid']) {
  const s = sid();
  const edit = () => d(s, 'Edit', { file_path: '/work/repo/a.js' });
  assert.ok(denied(edit()));
  assert.ok(denied(edit()));
  assert.equal(d(s, 'Bash', { command: cmd }), null, `派工指令放行：${cmd}`);
  assert.ok(denied(edit()), `派工後重新計數 1：${cmd}`);
  assert.ok(denied(edit()), `派工後重新計數 2：${cmd}`);
  assert.ok(denied(edit()), `派工後重新計數 3：${cmd}`);
  assert.equal(edit(), null, `派工後第 4 次放行：${cmd}`);
}
const run = (extra) => execFileSync('node', [path.join(path.dirname(new URL(import.meta.url).pathname), '..', 'delegate-guard.mjs')], { input: JSON.stringify({ session_id: sid(), tool_name: 'Edit', tool_input: { file_path: '/work/repo/a.js' }, cwd: '/work/repo', ...extra }), env: process.env }).toString();
assert.match(run({}), /"permissionDecision":"deny"/, '主 session 被擋（端到端）');
assert.equal(run({ agent_id: 'a1' }), '', '預設 shadow，不擋（端到端）');
{ const s = sid();
  const body = "A -> B => C\nn > 3\n> 引用\n";
  assert.equal(d(s, 'Bash', { command: "cat > task/SPEC.md <<'EOF'\n" + body + "EOF" }), null, 'heredoc 內文的 -> => > 不誤判（task/）');
  assert.equal(d(s, 'Bash', { command: "cat > /tmp/spec.md <<'EOF'\n" + body + "EOF" }), null, 'heredoc 寫 /tmp 放行');
  assert.equal(d(s, 'Bash', { command: "python3 -c \"import sys; sys.stdout.write('x')\"" }), null, 'sys.stdout.write 不算寫檔');
  assert.equal(d(s, 'Bash', { command: "node -e \"process.stdout.write('x')\"" }), null, 'process.stdout.write 不算寫檔');
  assert.ok(denied(d(s, 'Bash', { command: "cat > src/a.js <<'EOF'\nx\nEOF" })), 'heredoc 寫 src 仍擋');
  assert.ok(denied(d(s, 'Bash', { command: "python3 - <<'EOF'\nimport sys; sys.stdout.write('x')\nopen('src/a.js','w').write('y')\nEOF" })), 'stdout.write 旁夾真寫檔仍擋');
}
// 審計 2026-12-03（codex）F1/F2/F5/F6 回歸
{ const s = sid();
  assert.ok(denied(d(s, 'Bash', { command: `python3 -c "open('README','w').write('see task/SPEC.md')"` })), 'F1 無副檔名目的地不被內文規劃路徑掩蓋');
  assert.ok(denied(d(s, 'Bash', { command: `node -e "require('fs').writeFileSync('README','see task/SPEC.md')"` })), 'F1 node 同');
  assert.equal(d(s, 'Bash', { command: `python3 -c "open('task/SPEC.md','w').write('x')"` }), null, 'F1 真寫規劃路徑仍放行');
  assert.equal(d(s, 'Bash', { command: `rg -n 'writeFileSync' src` }), null, 'F5 搜尋字串不算寫檔');
  assert.equal(d(s, 'Bash', { command: `grep -rn "tee " src | head` }), null, 'F5 grep tee');
  assert.equal(d(s, 'Bash', { command: `grep -rn ".write(" src` }), null, 'F5 grep .write(');
  assert.ok(denied(d(s, 'Bash', { command: `rg foo src > src/out.txt` })), 'F5 搜尋但重導向到 src 仍擋');
}
{ const s = sid();
  const w = fs.mkdtempSync(path.join(os.tmpdir(), 'dmw-'));
  fs.mkdirSync(path.join(w, 'src')); fs.symlinkSync('src', path.join(w, 'task'));
  assert.ok(denied(d(s, 'Write', { file_path: 'task/a.js' }, w)), 'F2 task 連到 src 不放行');
  fs.rmSync(path.join(w, 'task')); fs.mkdirSync(path.join(w, 'task'));
  assert.equal(d(s, 'Write', { file_path: 'task/a.md' }, w), null, 'F2 真 task 目錄放行');
}
{ const st = process.env.DEGUARD_STATE;
  fs.rmSync(st, { recursive: true, force: true }); fs.writeFileSync(st, 'x');   // 狀態目錄變成檔案＝寫不進去
  assert.equal(d(sid(), 'Edit', { file_path: '/work/repo/a.js' }), null, 'F6 狀態寫不進去時 fail-open，不永遠鎖死');
  fs.rmSync(st, { force: true });
  assert.ok(denied(d(sid(), 'Edit', { file_path: '/work/repo/a.js' })), 'F6 狀態恢復後照擋');
}
{ const dm = new URL('../devin-mode.mjs', import.meta.url).href;
  const one = path.join(T, 'one.mjs');
  fs.writeFileSync(one, `const { devinDecision } = await import(${JSON.stringify(dm)});\nconst r = devinDecision({ sid: process.argv[2], tool: 'Edit', input: { file_path: '/work/repo/a.js' }, cwd: '/work/repo' });\nprocess.stdout.write(r ? 'D' : 'A');\n`);
  const outs = await Promise.all([...Array(8)].map(() => new Promise((resolve) => execFile('node', [one, 'race'], { env: process.env }, (e, stdout) => resolve(String(stdout))))));
  const dn = outs.filter((x) => x === 'D').length;
  const an = outs.filter((x) => x === 'A').length;
  assert.equal(`${dn}/${an}`, '6/2', `8 行程同送應 6 擋 2 放，實得 ${outs.join(',')}`);
}
{ // G3：子代理模型解析與 devin-subagent 端到端
  const proj = path.join(T, 'proj');
  const meta = (s, a, model) => {
    fs.mkdirSync(path.join(proj, s, 'subagents'), { recursive: true });
    fs.writeFileSync(path.join(proj, s, 'subagents', `agent-${a}.meta.json`), JSON.stringify({ model }));
  };
  const sm = (s, a, type = 'general-purpose') => subagentModel({ transcript_path: path.join(proj, `${s}.jsonl`), session_id: s, agent_id: a, agent_type: type });
  meta('sm1', 'opus1', 'claude-haiku-5-5');
  assert.equal(sm('sm1', 'opus1'), 'claude-haiku-5-5', 'meta 的完整模型 id');
  assert.equal(sm('sm2', 'nometa1', 'tiny'), 'haiku', 'agent 定義 frontmatter');
  assert.equal(sm('sm3', 'nometa2', 'big'), null, 'frontmatter 外的 model 不算');
  assert.equal(sm('sm4', 'nometa3'), null, '都沒有回 null');
  assert.equal(sm('sm5', '../x'), null, 'agent_id 含路徑字元不讀檔');

  const hookSub = (s, a, type, tool, input) => run({ session_id: s, transcript_path: path.join(proj, `${s}.jsonl`), cwd: '/work/repo', agent_id: a, agent_type: type, tool_name: tool, tool_input: input });
  const editSrc = { file_path: '/work/repo/src/a.js' };
  setPolicy('order.default=devin\n');
  meta('e2d', 'opus1', 'claude-opus-5-5');
  assert.equal(hookSub('e2d', 'opus1', 'general-purpose', 'Edit', editSrc), '', '預設 shadow：Opus 子代理不擋');
  assert.ok(fs.readFileSync(process.env.DEGUARD_LOG, 'utf8').includes('shadow\tdevin-subagent\tgeneral-purpose\tclaude-opus-5-5\tEdit'), 'shadow 行有 agent_type／model／tool');

  setPolicy('order.default=devin\nguard.subagent=enforce\n');
  meta('e2e', 'opus1', 'claude-opus-5-5'); meta('e2e', 'hk1', 'haiku'); meta('e2e', 'hk2', 'claude-haiku-5-5');
  assert.match(hookSub('e2e', 'opus1', 'general-purpose', 'Edit', editSrc), /"permissionDecision":"deny"/, 'enforce：Opus meta 寫程式檔');
  assert.equal(hookSub('e2e', 'hk1', 'general-purpose', 'Edit', editSrc), '', 'enforce：Haiku 別名');
  assert.equal(hookSub('e2e', 'hk2', 'o-worker', 'Edit', editSrc), '', 'enforce：Haiku 完整 id');
  assert.equal(hookSub('e2e', 'nometa1', 'tiny', 'Edit', editSrc), '', 'enforce：frontmatter haiku');
  assert.match(hookSub('e2e', 'nometa2', 'big', 'Edit', editSrc), /"permissionDecision":"deny"/, 'enforce：frontmatter 外不算');
  assert.match(hookSub('e2e', 'nometa3', 'general-purpose', 'Edit', editSrc), /"permissionDecision":"deny"/, 'enforce：模型查不到當非 Haiku');
  assert.equal(hookSub('e2e', 'opus1', 'general-purpose', 'Write', { file_path: '/tmp/x.md' }), '', 'enforce：/tmp 規劃路徑');
  assert.equal(hookSub('e2e', 'opus1', 'general-purpose', 'Bash', { command: 'ls -la' }), '', 'enforce：唯讀 Bash');
  assert.match(hookSub('e2e', 'opus1', 'general-purpose', 'Bash', { command: 'echo x > src/a.js' }), /"permissionDecision":"deny"/, 'enforce：Bash 重導向寫 src');
  let seq = '';
  for (let i = 0; i < 4; i++) seq += hookSub('e2e', 'cnt1', 'general-purpose', 'Edit', editSrc) ? 'D' : 'A';
  assert.equal(seq, 'DDDA', '子代理每擋 3 次放行 1 次');
  setPolicy('order.default=od\nguard.subagent=enforce\n');
  assert.equal(hookSub('e2e', 'opus1', 'general-purpose', 'Edit', editSrc), '', 'order=od 時 enforce 不擋');
  setPolicy('order.default=devin\n');
}
{ const s = sid();   // W1 第 5 輪：cd 後寫相對檔仍 fail-closed 誤擋；Bash deny 訊息只放靜態指引
  const r = d(s, 'Bash', { command: 'cd /tmp/x && echo hi > out.log' });
  assert.ok(denied(r), 'cd 後寫相對檔仍被擋');
  const t = r.text;
  assert.ok(t.includes('session cwd（/work/repo）'), '訊息帶 session cwd');
  assert.ok(t.includes('不追蹤'), '訊息說明不追蹤指令內的 cd');
  assert.ok(t.includes('絕對路徑'), '訊息指引改用絕對路徑');
  assert.ok(t.includes('skills-archive/deep/SKILL.md'), '訊息給 --task 工單格式指標');
  assert.ok(!t.includes('解析後的寫入目標'), '訊息不含解析後的寫入目標');
  const e = d(sid(), 'Edit', { file_path: '/work/repo/src/a.js' });
  assert.ok(e?.text && !e.text.includes('session cwd'), '非 Bash 的 deny 不加靜態指引');
}
// A：引號內無空白但含 < > 視為資料（只清 < >）；解釋器引數維持保守仍擋
{ const s = sid();
  for (const c of [
    "curl -s https://x.io | grep -oiE '<title>[^<]*|Projects'",
    "grep -E 'a>b' file.txt",
    'git commit -qm "x <a@b.c>"',
    'ls -la 2>&1', 'ls nope 2>/dev/null',
  ]) assert.equal(d(s, 'Bash', { command: c }), null, `A 放行：${c}`);
  for (const c of [
    'echo x > /work/repo/src/a.js',
    'echo x >> /work/repo/a.md',
    "sh -c 'echo>/work/repo/src/a.js'",
    "echo x > '/work/repo/src/a.js'",
  ]) assert.ok(denied(d(sid(), 'Bash', { command: c })), `A 仍擋：${c}`);
}
// C：dcq 日誌尾端最近 2 筆 FAIL rc=124 devin → 追加提示；沒有則不加；讀不到不拋錯
{ const prev = process.env.DEGUARD_DCQ_LOG;
  const log = path.join(T, 'runner.log');
  process.env.DEGUARD_DCQ_LOG = log;
  try {
    fs.rmSync(log, { force: true });
    const noLog = d(sid(), 'Bash', { command: 'echo x > /work/repo/src/b.js' }).text;
    assert.ok(!/連續逾時/.test(noLog), 'C 無日誌不加提示');
    fs.writeFileSync(log,
      'dcq[1-contract-1] FAIL rc=124（試過 1 個模型：devin/swe-2-1-high）\ndcq[2-contract-2] FAIL rc=124（試過 1 個模型：devin/swe-2-1-high）\n');
    const withLog = d(sid(), 'Bash', { command: 'echo x > /work/repo/src/c.js' }).text;
    assert.ok(/連續逾時/.test(withLog) && /order\./.test(withLog), 'C 2 筆 rc=124 加提示');
    // D：deguard:self 說明加界線句
    assert.ok(/auto mode/.test(withLog), 'D 界線句');
    fs.writeFileSync(log, 'dcq[1] PASS rc=0\ndcq[2] FAIL rc=124（試過 1 個模型：devin/swe-2-1-high）\n');
    const mixed = d(sid(), 'Bash', { command: 'echo x > /work/repo/src/d.js' }).text;
    assert.ok(!/連續逾時/.test(mixed), 'C 最近含非逾時不加提示');
    fs.rmSync(log, { force: true });
    assert.equal(d(sid(), 'Bash', { command: 'echo x > /work/repo/src/e.js' }).kind, 'gate', 'C 日誌不存在仍正常擋下');
  } finally {
    if (prev === undefined) delete process.env.DEGUARD_DCQ_LOG; else process.env.DEGUARD_DCQ_LOG = prev;
  }
}
console.log('ALL PASS');
