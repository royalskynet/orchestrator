// node hooks/test/devin-mode.test.mjs → ALL PASS
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFile, execFileSync } from 'node:child_process';
const T = fs.mkdtempSync(path.join(os.tmpdir(), 'dm-'));
// 案例裡的 /work/repo 換成真的暫存 repo：擋板只擋確定寫進 repo 的指令，要看得到 .git
const REPO = path.join(fs.realpathSync(T), 'work/repo');
fs.mkdirSync(path.join(REPO, '.git'), { recursive: true });
const real = (x) => JSON.parse(JSON.stringify(x).replaceAll('/work/repo', REPO));
process.env.DEGUARD_STATE = path.join(T, 'state');
process.env.DEGUARD_LOG = path.join(T, 'log');
process.env.DEGUARD_OFF_FILE = path.join(T, 'off');
process.env.DEGUARD_POLICY = path.join(T, 'policy.conf');
process.env.DEGUARD_AGENTS_DIR = path.join(T, 'agents');
fs.mkdirSync(process.env.DEGUARD_AGENTS_DIR, { recursive: true });
fs.writeFileSync(path.join(process.env.DEGUARD_AGENTS_DIR, 'tiny.md'), '---\nname: tiny\nmodel: haiku\n---\nbody\n');
fs.writeFileSync(path.join(process.env.DEGUARD_AGENTS_DIR, 'big.md'), '---\nname: big\n---\nmodel: haiku（內文，不算）\n');
const { devinDecision, subagentModel } = await import('../devin-mode.mjs');
const setPolicy = (s) => fs.writeFileSync(process.env.DEGUARD_POLICY, s);
let n = 0; const sid = () => `s${++n}`;
const d = (s, tool, input, cwd = '/work/repo') => devinDecision(real({ sid: s, tool, input, cwd }));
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
  assert.equal(d(s, 'Bash', { command: 'bash /Users/you/dev/orchestrator/bin/o-run /work/repo /tmp/ticket devin' }), null, 'o-run 放行');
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
  d(s, 'Bash', { command: 'o-run /work/repo /tmp/ticket devin' });
  assert.ok(denied(d(s, 'Edit', { file_path: '/work/repo/a.js' })), '派工後歸零重新擋');
}
{ const s = sid();   // 審查反例：不能靠關鍵字、cd /tmp、git、路徑技巧放行整條
  for (const c of ['echo o-run; echo x > src/a.js', 'mkdir -p src > src/a.js', 'cd /tmp; echo x > /work/repo/src/a.js',
    'git status; echo x > src/a.js; git add src/a.js', 'echo x > src/.config/a.js', 'echo x > task/../src/a.js', 'echo hi > null.txt', 'echo hi &> src/out.txt', 'tee /tmp/log a.js', 'tee /tmp/log README', "echo x > 'src/a b.js'"])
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
  assert.equal(d(s, 'Bash', { command: 'echo o-run' }), null, 'echo o-run 本身放行');
  assert.equal(d(s, 'Bash', { command: 'dcq status' }), null, 'dcq status 本身放行');
  assert.ok(denied(edit()), 'echo o-run／dcq status 不歸零，下一次仍是第 3 次擋');
  assert.equal(edit(), null, '再下一次放行');
}
for (const cmd of ['bash /Users/you/dev/orchestrator/bin/o-run /work/repo /tmp/ticket devin', 'DCQ_MODELS=devin dcq add /tmp/t.md /work/repo mid']) {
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
const run = (extra) => execFileSync('node', [path.join(path.dirname(new URL(import.meta.url).pathname), '..', 'delegate-guard.mjs')], { input: JSON.stringify(real({ session_id: sid(), tool_name: 'Edit', tool_input: { file_path: '/work/repo/a.js' }, cwd: '/work/repo', ...extra })), env: process.env }).toString();
const REMIND = /^\{"hookSpecificOutput":\{"hookEventName":"PreToolUse","additionalContext":"提醒（沒有擋/;   // 只提醒：沒有 permissionDecision
assert.match(run({}), REMIND, '主 session 收到提醒（端到端）');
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
  assert.match(hookSub('e2e', 'opus1', 'general-purpose', 'Edit', editSrc), REMIND, 'enforce：Opus meta 寫程式檔');
  assert.equal(hookSub('e2e', 'hk1', 'general-purpose', 'Edit', editSrc), '', 'enforce：Haiku 別名');
  assert.equal(hookSub('e2e', 'hk2', 'o-worker', 'Edit', editSrc), '', 'enforce：Haiku 完整 id');
  assert.equal(hookSub('e2e', 'nometa1', 'tiny', 'Edit', editSrc), '', 'enforce：frontmatter haiku');
  assert.match(hookSub('e2e', 'nometa2', 'big', 'Edit', editSrc), REMIND, 'enforce：frontmatter 外不算');
  assert.match(hookSub('e2e', 'nometa3', 'general-purpose', 'Edit', editSrc), REMIND, 'enforce：模型查不到當非 Haiku');
  assert.equal(hookSub('e2e', 'opus1', 'general-purpose', 'Write', { file_path: '/tmp/x.md' }), '', 'enforce：/tmp 規劃路徑');
  assert.equal(hookSub('e2e', 'opus1', 'general-purpose', 'Bash', { command: 'ls -la' }), '', 'enforce：唯讀 Bash');
  assert.match(hookSub('e2f', 'opus1', 'general-purpose', 'Bash', { command: 'echo x > src/a.js' }), REMIND, 'enforce：Bash 重導向寫 src');
  let seq = '';
  for (let i = 0; i < 4; i++) seq += hookSub('e2e', 'cnt1', 'general-purpose', 'Edit', editSrc) ? 'D' : 'A';
  assert.equal(seq, 'DAAA', '同一則提醒只說一次，之後安靜放行');
  setPolicy('order.default=od\nguard.subagent=enforce\n');
  assert.equal(hookSub('e2e', 'opus1', 'general-purpose', 'Edit', editSrc), '', 'order=od 時 enforce 不擋');
  setPolicy('order.default=devin\n');
}
{ const s = sid();   // cd 到字面目錄會跟著走；Bash deny 訊息只放靜態指引
  assert.equal(d(s, 'Bash', { command: 'cd /tmp/x && echo hi > out.log' }), null, 'cd 到規劃區後寫相對檔放行');
  const r = d(s, 'Bash', { command: 'cd /work/repo/src && echo hi > out.log' }, '/work');
  assert.ok(denied(r), 'cd 進 repo 後寫相對檔要擋');
  const t = r.text;
  assert.ok(t.includes('session cwd（/work）'), '訊息帶 session cwd');
  assert.ok(t.includes('字面的 cd'), '訊息說明只追蹤字面的 cd');
  assert.ok(t.includes('絕對路徑'), '訊息指引改用絕對路徑');
  assert.ok(/auto mode/.test(t), 'D 界線句');
  assert.ok(!t.includes('skills-archive'), '訊息不含已封存的 skills-archive 指標');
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
// F2c 2026-12-20：派工三件套（SPEC.md/scope.txt/verify.sh）不限 cwd/git 放行；非白名單 task 檔與程式檔照擋
{ setPolicy('order.default=devin\n');
  const x = fs.mkdtempSync(path.join(os.tmpdir(), 'dmf2c-'));   // 無 .git、cwd 也不同
  for (const f of ['task/SPEC.md', 'task/scope.txt', 'task/verify.sh'])
    assert.equal(d(sid(), 'Write', { file_path: path.join(x, f) }, '/somewhere/else'), null, `F2c 三件套放行：${f}`);
  for (const f of ['task/plan.md', 'task/notes.txt', 'task/run.sh'])
    assert.ok(denied(d(sid(), 'Write', { file_path: path.join(x, f) }, '/somewhere/else')), `F2c 非白名單 task 檔照擋：${f}`);
  assert.equal(d(sid(), 'Bash', { command: `cat > ${path.join(x, 'task/SPEC.md')} <<'EOF'\nspec\nEOF` }, '/somewhere/else'), null, 'F2c bash heredoc 寫 SPEC 放行');
  assert.ok(denied(d(sid(), 'Write', { file_path: '/work/repo/src/x.py' })), 'F2c 程式檔 src/x.py 照擋');
  assert.ok(denied(d(sid(), 'Bash', { command: 'echo x > /work/repo/src/x.py' })), 'F2c bash 寫 src/x.py 照擋');
}
// P1-a 2026-12-20：切段尊重引號（單引號全字面、雙引號認 \" 跳脫、引號外 \; 不切）
{ for (const c of [`grep -nE 'cp|mv' ~/dev/a/b.sh`, `echo 'a;rm b'`, `grep -n "x|rm y" ~/dev/a.txt`])
    assert.equal(d(sid(), 'Bash', { command: c }), null, `P1-a 引號內分隔符不誤擋：${c}`);
  for (const c of [`grep x a | rm /work/repo/a/b.js`, `echo a; mv /work/repo/a/x.js /work/repo/b/x.js`, `cat a.txt > /work/repo/out.txt`])
    assert.ok(denied(d(sid(), 'Bash', { command: c })), `P1-a 引號外仍擋：${c}`);
  // P1-a2 2026-12-20：雙引號內 \\ 是字面反斜線，後面的 " 結束字串
  assert.ok(denied(d(sid(), 'Bash', { command: String.raw`grep -F "\\" a.txt; rm /work/repo/a/b.js` })), 'P1-a2 雙引號內 \\\\ 後接 ; rm 必須擋');
  assert.equal(d(sid(), 'Bash', { command: String.raw`echo "a\"; rm b"` }), null, 'P1-a2 雙引號內 \\" 仍在引號內放行');
}
// 誤擋修正 2026-12-23：bot 筆記、被派工的 worker、只是文字的 > 與寫檔字樣。HOME 換成假的，整支 hook 端對端跑。
{ setPolicy('agent.cc=on\norder.default=devin\n');
  const H = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'dmfp-')));
  const wt = path.join(H, 'orca/workspaces/demo/w1'), repo = path.join(H, 'dev/repo'), alice = path.join(H, '.orca/bots/alice');
  for (const x of [path.join(wt, 'src'), path.join(repo, 'src'), path.join(repo, '.git'), path.join(alice, 'memory'), path.join(H, '.orca/bots/bob')]) fs.mkdirSync(x, { recursive: true });
  fs.writeFileSync(path.join(wt, '.git'), 'gitdir: elsewhere\n');
  fs.symlinkSync(path.join(repo, 'src'), path.join(wt, 'out'));
  const PRE = 'You are working inside Orca. You are a dispatched worker.\nYour task ID is: task_0123456789ab\n';
  const user = (content) => ({ type: 'user', message: { content } }), say = { type: 'assistant', message: { content: [] } };
  const transcript = (name, rows) => { const f = path.join(H, `${name}.jsonl`); fs.writeFileSync(f, rows.map((r) => JSON.stringify(r)).join('\n')); return f; };
  const worker = transcript('worker', [user(PRE), say]);
  const hookSays = (tool_name, tool_input, cwd, transcript_path) => {
    const out = execFileSync('node', [path.join(path.dirname(new URL(import.meta.url).pathname), '..', 'delegate-guard.mjs')],
      { input: JSON.stringify({ session_id: sid(), tool_name, tool_input, cwd, transcript_path }), env: { ...process.env, HOME: H } }).toString();
    assert.ok(!/"(permissionDecision|decision)"/.test(out), '流程閘不得做權限決定');
    return out.includes('提醒（沒有擋') ? 'remind' : 'pass';
  };
  const check = (want, name, ...a) => assert.equal(hookSays(...a), want, name);
  const write = (f) => ['Write', { file_path: f, content: 'x' }], bash = (command) => ['Bash', { command }];

  check('pass', 'bot 寫自己的 SOUL.md', ...write(`${alice}/SOUL.md`), alice);
  check('pass', 'bot 寫自己的 memory/*.md', ...write(`${alice}/memory/a.md`), alice);
  check('remind', 'bot 寫別的 bot', ...write(`${H}/.orca/bots/bob/SOUL.md`), alice);
  check('remind', 'bot 寫自己的非筆記檔', ...write(`${alice}/config.json`), alice);
  check('remind', '從別處寫 bot 筆記', ...write(`${alice}/SOUL.md`), repo);
  check('remind', 'memory/../ 跳出', ...write(`${alice}/memory/../../bob/SOUL.md`), alice);

  check('pass', 'worker 寫自己的 worktree', ...write(`${wt}/src/a.js`), wt, worker);
  check('pass', 'worker 用 Bash 寫自己的 worktree', ...bash(`echo x > ${wt}/src/a.js`), wt, worker);
  for (const c of ['cd src && echo x > a.js', 'cd /tmp && echo x > a.txt', `awk '{print $1}' src/a.js > ${wt}/src/b.txt`,
    `v=1; printf '%s' "$v" > src/v.txt`, "cat > README.md <<'EOF'\n  cd ..\nEOF"]) check('pass', `worker 目的地明確：${c}`, ...bash(c), wt, worker);
  for (const c of ['echo x > "$HOME/dev/repo/n.txt"', `cd ${repo} && echo x > src/a.js`, 'cd out && echo x > a.js',
    'echo x > ~bob/a.js', `source /dev/stdin <<'E'\ncd ${repo}\nE\necho x > src/a.js`, `. /tmp/env.sh; echo x > src/a.js`, 'echo "$(cp src/a.js $D)" > src/v.txt', `bash <<'E'\ncd ${repo}\nsed -i s/a/b/ src/a.js\nE`]) check('remind', `worker 目的地不明或在外：${c}`, ...bash(c), wt, worker);
  const ticket = path.join(H, '.local/share/o/tickets/t1');
  for (const d of ['d', 'real']) fs.mkdirSync(path.join(ticket, d), { recursive: true });
  fs.writeFileSync(path.join(ticket, 'a.txt'), 'a');
  const links = { l: `${repo}/src`, m: 'l', 'f.js': `${repo}/src/a.js`, 'new.js': `${repo}/src/new.js`, 'd/l': `${repo}/src`, ok: 'real' };
  for (const [name, to] of Object.entries(links)) fs.symlinkSync(to, path.join(ticket, name));
  fs.symlinkSync(`${repo}/src/new.js`, `${wt}/new.js`); fs.symlinkSync('out', `${wt}/m2`); fs.symlinkSync(`${repo}/src`, `${wt}/n\nk`);
  // 換目錄與動到 .git 的變形；pass 是不能因此誤擋的日常寫法。一次列出全部不符，方便看漏了哪些
  const escapes = JSON.parse(fs.readFileSync(new URL('./worker-escape.json', import.meta.url), 'utf8'));
  const wrong = Object.entries(escapes).flatMap(([want, list]) => list.filter((c) => hookSays(...bash(c.replaceAll('{R}', repo).replaceAll('{W}', wt).replaceAll('{T}', ticket)), wt, worker) !== (want === 'deny' ? 'remind' : want)).map((c) => `${want} ${JSON.stringify(c)}`));
  assert.deepEqual(wrong, [], `worker 變形不符 ${wrong.length}：\n${wrong.join('\n')}`);
  check('remind', '連結指向還不存在的檔', ...write(`${wt}/new.js`), wt, worker);
  check('remind', '.GIT 大小寫', ...write(`${wt}/.GIT`), wt, worker);
  check('remind', '經連結再 ..', ...write(`${wt}/out/../a.js`), wt, worker);
  check('remind', 'worker 寫別的 repo', ...write(`${repo}/src/a.js`), wt, worker);
  check('remind', 'worktree 內連結指到外面', ...write(`${wt}/out/a.js`), wt, worker);
  check('remind', 'worktree 的 .git 指標', ...write(`${wt}/.git`), wt, worker);
  check('remind', 'worker 站在 main checkout', ...write(`${repo}/src/a.js`), repo, worker);
  check('remind', '沒有對話檔', ...write(`${wt}/src/a.js`), wt);
  check('remind', '一般主 session', ...write(`${wt}/src/a.js`), wt, transcript('plain', [user('hi'), say]));
  check('remind', '前言在第一個回覆之後', ...write(`${wt}/src/a.js`), wt, transcript('late', [user('hi'), say, user(PRE)]));
  check('remind', '前言只在工具輸出', ...write(`${wt}/src/a.js`), wt, transcript('tool', [user([{ type: 'tool_result', content: PRE }]), say]));

  const py = (...l) => `python3 - <<'E'\n${l.join('\n')}\nE`;
  for (const c of [`orca automations edit a --prompt 'use sed -i on src/a.js'`, `awk '{print $1" => "$2" x"}' src/a.js > /tmp/o.txt`,
    py("open('/tmp/o','w').write(open('src/a.js').read())"), py("open('/tmp/o','w').write(open('src/a.js', mode='r').read())"), py(`open('/tmp/t.js','w').write('import { writeFileSync } from "node:fs";')`)]) check('pass', `文字不是寫檔：${c}`, ...bash(c), repo);
  for (const c of [`orca automations edit a --prompt 'x' ; sed -i '' s/a/b/ src/a.js`, 'orca automations edit a --prompt "$(sed -i s/a/b/ src/a.js)"',
    `orca automations edit a --prompt x > src/a.js`, `bash -c "echo x > 'src/a.js'"`, `eval "echo x > 'src/a.js'"`, 
    py("open('/tmp/o','w').write('1')", "open('src/a.js','w').write('1')"),
    py("open('/tmp/o','w').write('1')", "print(1, file=open('src/o.txt','x'))"), py("open('/tmp/o','w').write(open('src/a.js').read())", "print(1, file=open('src/o.txt', mode='w'))")]) check('remind', `仍要擋：${c}`, ...bash(c), repo);
  // 交給 bash -c、heredoc、eval、$( ) 執行的文字，主 session 也要判目的地
  fs.mkdirSync(path.join(H, '.local/stage'), { recursive: true });   // 規劃區裡有通到 repo 的同名連結
  fs.mkdirSync(path.join(H, '.local/clean'), { recursive: true });
  fs.symlinkSync(path.join(repo, 'src/a.js'), path.join(H, '.local/stage/a.js'));
  fs.writeFileSync(path.join(repo, 'src/b.js'), 'b');
  fs.symlinkSync(path.join(repo, 'src/new.js'), path.join(H, '.local/stage/new.js'));   // 指向還不存在的檔
  fs.symlinkSync(path.join(repo, 'newdir'), path.join(H, '.local/stage/dirlink'));
  fs.mkdirSync(path.join(H, '.claude/hooks'), { recursive: true });
  const read = (f) => JSON.parse(fs.readFileSync(new URL(f, import.meta.url), 'utf8'));
  const nested = read('./nested-shell.json'), claude = read('./claude-path.json');   // 後者：提到 ~/.claude/ 不代表寫的是 ~/.claude
  for (const k of ['deny', 'pass']) nested[k].push(...claude[k]);
  const off = Object.entries(nested).flatMap(([want, list]) => list.filter((c) => hookSays(...bash(c.replaceAll('{R}', repo).replaceAll('{H}', H)), repo) !== (want === 'deny' ? 'remind' : want)).map((c) => `${want} ${JSON.stringify(c)}`));
  assert.deepEqual(off, [], `巢狀 shell 與 ~/.claude 不符 ${off.length}：\n${off.join('\n')}`);
  // 看不出寫到哪裡的寫法：owner 2026-12-24 定「一切以減少誤擋為原則」，放行並記 shadow。這是已知缺口，不是證明安全
  const unsure = read('./unsure.json');
  const fill = (c) => c.replaceAll('{R}', repo).replaceAll('{W}', wt).replaceAll('{T}', ticket).replaceAll('{H}', H);
  for (const c of unsure.main) check('pass', `看不出目的地：${c}`, ...bash(fill(c)), repo);
  for (const c of unsure.worker) check('pass', `worker 看不出目的地：${c}`, ...bash(fill(c)), wt, worker);
  fs.rmSync(H, { recursive: true });
}
console.log('ALL PASS');
