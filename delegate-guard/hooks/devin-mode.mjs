// devin 模式（2026-12-03 使用者定）：policy.conf 的 order.default=devin 且 agent.cc 不是 off 時，
// 主 session 只規劃與裁決；寫程式、改檔交 ds-dispatch.sh（devin-exec）。子代理寫非規劃路徑時只放行 Haiku；其他模型預設記 shadow，policy guard.subagent=enforce 才 deny。
// 判斷只看「這條指令有沒有寫非規劃路徑」，不靠關鍵字放行整條（審查指出 `echo ds-dispatch.sh; echo x > src/a.js` 之類繞法）。
// 放行：規劃產物（task/SPEC.md 等、/tmp、~/.dcq、~/.config、~/.local、~/.claude）、o 禁區（交給既有流程）、
//   `# deguard:self <理由>`、沒有寫檔動作的 Bash（唯讀、git、跑測試、派工指令）。
// 防鎖死：同一 session 連擋 3 次後放行並記 overridden；派工指令（且沒有寫檔）出現就歸零。
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { WRITE_TOOLS, STATE_DIR, safeId, targetPath, isForbidden, selfReason, stripQuoted, stripComments, log, MECH_SEG, isReadOnly, isMechanical, isRunnerCmd } from './lib.mjs';
import { withLock } from './ledger.mjs';

const HOME = os.homedir();
const policyFile = () => process.env.DEGUARD_POLICY || path.join(HOME, '.config/ds-claude/policy.conf');
function policyGet(key) {
  let t = '';
  try { t = fs.readFileSync(policyFile(), 'utf8'); } catch { return undefined; }
  let v;
  for (const line of t.split('\n')) {
    if (/^\s*#/.test(line)) continue;
    const i = line.indexOf('=');
    if (i < 0) continue;
    if (line.slice(0, i) === key) v = line.slice(i + 1).trim();
  }
  return v;
}
export function devinModeActive() {
  return policyGet('order.default') === 'devin' && policyGet('agent.cc') !== 'off';
}

// 子代理模型來源：先看 Claude Code 寫的 subagents meta（非公開格式），讀不到再讀自訂 agent 定義 frontmatter。
export function subagentModel({ transcript_path, session_id, agent_id, agent_type } = {}) {
  try {
    if (typeof transcript_path === 'string' && session_id && /^[\w-]+$/.test(String(agent_id ?? ''))) {
      try {
        const meta = path.join(path.dirname(transcript_path), safeId(session_id), 'subagents', `agent-${agent_id}.meta.json`);
        const model = JSON.parse(fs.readFileSync(meta, 'utf8'))?.model;
        if (typeof model === 'string' && model) return model;
      } catch {}
    }
    if (/^[\w-]+$/.test(String(agent_type ?? ''))) {
      try {
        const file = path.join(process.env.DEGUARD_AGENTS_DIR || path.join(os.homedir(), '.claude/agents'), `${agent_type}.md`);
        const text = fs.readFileSync(file, 'utf8');
        const fm = /^---\r?\n([\s\S]*?)^---/m.exec(text);
        const model = fm && /^model:\s*(\S+)\s*$/m.exec(fm[1])?.[1];
        if (model) return model;
      } catch {}
    }
  } catch {}
  return null;
}

// 先正規化（展開 ~、對 cwd 解析、消掉 ..）再比對，不吃字串片段
const abs = (p, cwd) => path.resolve(cwd || '/', p.startsWith('~/') ? path.join(HOME, p.slice(2)) : p);
const HOME_PLAN = ['.dcq', '.config', '.local', '.claude'].map((d) => path.join(HOME, d) + path.sep);
// 符號連結：解析最近的既存祖先的實體路徑再比對（task -> src 的連結不能拿來寫 src；審計 F2）
function real(a) {
  const tail = [];
  let cur = a;
  for (;;) {
    try { return path.join(fs.realpathSync(cur), ...tail.reverse()); } catch { /* 往上找 */ }
    const up = path.dirname(cur);
    if (up === cur) return a;
    tail.push(path.basename(cur)); cur = up;
  }
}
const realDir = (d) => { try { return fs.realpathSync(d) + path.sep; } catch { return d; } };
export function planPath(p, cwd = '') {
  const a = real(abs(p, cwd));
  const i = a.indexOf('/task/');
  let task = false;
  if (i >= 0 && a.slice(i + '/task/'.length)) {
    const prefix = a.slice(0, i);
    task = (cwd !== '' && prefix === real(abs(cwd, ''))) || fs.existsSync(path.join(prefix, '.git'));
  }
  return task || /^\/(?:private\/)?tmp\//.test(a) || HOME_PLAN.some((d) => a.startsWith(realDir(d)));
}
const DISPATCH_ACTIONS = new Set(['add', 'contract', 'ask']);
const isDispatch = (cmd) => String(cmd ?? '').split(/(?<=[;&|\n])/).some((seg) => {
  let s = seg.replace(/^\s*[;&|]?\s*/, '').replace(/^(?:\w+=\S*\s+)+/, '');
  let w = s.trim().split(/\s+/).filter(Boolean);
  if (!w.length) return false;
  let base = path.basename(w[0]);
  if (['bash', 'sh', 'zsh'].includes(base)) {
    let i = 1;
    while (i < w.length && w[i].startsWith('-')) i++;
    w = w.slice(i);
    if (!w.length) return false;
    base = path.basename(w[0]);
  }
  return base === 'ds-dispatch.sh' || (base === 'dcq' && DISPATCH_ACTIONS.has(w[1]));
});
const HARD_WRITE = /\bsed\s+(?:-\w*i|--in-place)|\bperl\s+-\w*i|\btee\b|\bopen\([^)]*,\s*['"][wa]\+?b?['"]|\.write(?:_text|_bytes)?\(|writeFileSync/;
const STD_WRITE = /\b(?:sys|process)\.std(?:out|err)\.write\(/g;   // 寫 stdout 不算寫檔
const HEREDOC = /<<-?\s*(['"]?)(\w+)\1([^\n]*)\n[\s\S]*?\n\t*\2[ \t]*(?=\n|$)/g;   // 內文不是 shell 語法，判斷重導向前去掉
const REDIR = /(^|[^>\d<])(?:\d|&)?>{1,2}\s*('[^']*'|"[^"]*"|[^\s;&|]+)/g;
const PATH_TOKEN = /(?:~|\.{0,2})\/[\w.\/@+-]+|\b[\w.-]+\/[\w.\/@+-]+|(?<![\w\/.-])[\w-]+\.[A-Za-z0-9]{1,6}\b/g;   // 含沒有斜線的檔名（a.js）

const splitSegments = (cmd) => String(cmd ?? '').split(/(?<=[;&|\n])/);
const segWords = (seg) => {
  const s = seg.replace(/^\s*[;&|]?\s*/, '').replace(/^(?:\w+=\S*\s+)+/, '').trim();
  return s ? s.split(/\s+/) : [];
};
const commandWord = (seg) => {
  const w = segWords(seg);
  return (w[0] === 'rtk' ? w[1] : w[0]) ?? '';
};
const stripRtk = (cmd) => splitSegments(cmd).map((seg) => seg.replace(/^(\s*(?:\w+=\S*\s+)*)rtk\s+/, '$1')).join('');
const unquote = (x) => x.replace(/^['"]|['"]$/g, '');
function mechanicalWriteOutsidePlan(cmd, cwd) {
  // ponytail: 不分辨 cp／mv 的來源與目的地，`cp src/a.js /tmp/a.js` 這種只讀來源也會保守誤擋；要升級需引入 shell lexer 或明確的位置規則。替代做法：`cat src/a.js > /tmp/a.js` 或 `# deguard:self`。
  for (const seg of splitSegments(cmd)) {
    if (!MECH_SEG.test(seg)) continue;
    const words = segWords(seg);
    const base = words[0] ?? '';
    if (!base || ['cd', 'mkdir', 'rmdir', 'sed'].includes(base)) continue;
    let refs = [...(seg.match(PATH_TOKEN) ?? [])];
    if (!refs.length) refs = words.slice(1).filter((x) => !x.startsWith('-'));
    refs = refs.map(unquote).filter(Boolean);
    if (!refs.length || refs.some((r) => !planPath(r, cwd) && !isForbidden(r))) return '搬動／刪改檔';
  }
  return null;
}

const SEARCH_SEG = /^\s*(?:\w+=\S*\s+)*(?:rg|grep|egrep|fgrep|ag|ack|cat|head|tail|wc|ls|less|diff|file|stat)\s/;
const stFile = (sid) => path.join(STATE_DIR, `devin-${safeId(sid)}.json`);
const resetN = (sid) => {
  try {
    withLock(stFile(sid), (d) => {
      const state = d && !d.corrupt && typeof d === 'object' ? { ...d } : {};
      state.main = 0;
      delete state.n;
      return { value: state, result: null };
    });
  } catch {}
};
// G1 的計數交易：同一 session 檔內按 key 各自計數；n>=3 這次放行並歸零。main 相容舊格式 {n}。
const countDeny = (sid, key) => withLock(stFile(sid), (d) => {
  const state = d && !d.corrupt && typeof d === 'object' ? { ...d } : {};
  const n = key === 'main' && !Number.isInteger(state.main) && Number.isInteger(state.n)
    ? state.n
    : (Number.isInteger(state[key]) ? state[key] : 0);
  const result = n >= 3 ? 'rescue' : 'deny';
  state[key] = n >= 3 ? 0 : n + 1;
  if (key === 'main') delete state.n;
  return { value: state, result };
});

const DEGUARD_BOUNDARY = '（僅限即時上下文或碰憑證的小修；若被 auto mode 拒絕，代表不該繞，停手回報，不要換法）';
const DCQ_LOG = () => process.env.DEGUARD_DCQ_LOG || path.join(HOME, '.dcq/logs/runner.log');
const TIMEOUT_HINT = '提示：近期 devin 派工連續逾時（rc=124）。請回報使用者並建議暫時 ds-policy.sh set order.<難度> od（派完改回）；不要用 deguard:self 或子代理繞過。';
// 只讀 dcq 日誌尾端約 200 行：最近 2 筆以上工單結尾都是 FAIL rc=124 且含 devin/ 才給提示；讀不到就靜默略過。
function devinTimeoutHint() {
  try {
    const fd = fs.openSync(DCQ_LOG(), 'r');
    try {
      const size = fs.fstatSync(fd).size;
      const len = Math.min(size, 64 * 1024);
      const buf = Buffer.alloc(len);
      fs.readSync(fd, buf, 0, len, size - len);
      const tail = buf.toString('utf8').split('\n').slice(-200);
      const ends = tail.filter((l) => /\b(?:FAIL|PASS)\b/.test(l) && /\brc=\d+\b/.test(l));
      const last2 = ends.slice(-2);
      if (last2.length >= 2 && last2.every((l) => /\bFAIL\b/.test(l) && /\brc=124\b/.test(l) && /devin\//.test(l))) return TIMEOUT_HINT;
    } finally { fs.closeSync(fd); }
  } catch {}
  return '';
}

const TEXT = (what, cwd) => {
  const base = `devin 模式（policy.conf order.default=devin）：主 session 只規劃與裁決，${what}要交給 devin-exec。\n` +
    '做法：先寫 task/SPEC.md、task/scope.txt、task/verify.sh，再 `bash <ds-claude>/scripts/ds-dispatch.sh <工作目錄> <easy|mid|hard>`（run_in_background）；一次性工單用 `--task <工單.md>`，唯讀問題用 `--ask "問題"`。\n' +
    `Haiku 能 100% 勝任的單步小活：開 \`model: haiku\` 子代理做（子代理內不攔）。確實無法派（要即時上下文、碰憑證）：Bash 加 \`# deguard:self <理由>\`${DEGUARD_BOUNDARY}。同一 session 連擋 3 次後放行並記 overridden。` +
    (what.startsWith('用 Bash')
      ? `\n相對路徑照 session cwd（${cwd || '/'}）解析，不追蹤指令內的 cd；寫入請改用絕對路徑。\n` +
        '--task 工單格式見 ~/.claude/skills-archive/deep/SKILL.md「任務檔」段（驗收 fence 區塊＋fence 外「預期：」行＋「## 禁止」段）'
      : '');
  const hint = devinTimeoutHint();
  return hint ? base + '\n' + hint : base;
};

// 回傳這條 Bash 寫到的、不屬於規劃路徑的東西；沒有就 null
function bashWritesOutsidePlan(cmd, cwd) {
  // 寫到 /dev/null、fd 複製、規劃路徑的重導向不算；引號內的 > 不算
  const full = cmd.replace(STD_WRITE, ' ');
  const bare = full.replace(/(?:\d|&)?>{1,2}\s*\/dev\/null(?=[\s;&|)]|$)/g, ' ').replace(/\d?>&\d/g, ' ')
    .replace(REDIR, (m, pre, t) => (planPath(t.replace(/^['"]|['"]$/g, ''), cwd) ? pre : m));
  // 一般重導向看去掉引號內容後的字串（git -m "<a@b>" 不誤判）；目標本身帶引號（> 'a b.js'）另外抓
  const shell = bare.replace(HEREDOC, '$3');   // 去掉 heredoc 內文後才找重導向
  const redirected = new RegExp(REDIR.source).test(stripQuoted(shell)) || /(?:^|[^>\d<])(?:\d|&)?>{1,2}\s*(?:'[^']*'|"[^"]*")/.test(shell);
  // 搜尋／檢視指令的參數是資料不是語法（rg 'writeFileSync' src 不是寫檔；審計 F5）：該段只從 HARD_WRITE／路徑掃描中拿掉，重導向仍照上面判
  const scan = bare.split(/(?<=[;&|\n])/).filter((seg) => !SEARCH_SEG.test(seg)).join('');
  if (!redirected && !HARD_WRITE.test(scan)) return mechanicalWriteOutsidePlan(scan, cwd);
  if (redirected) return '重導向到非規劃路徑';
  // sed -i／tee／python 寫檔：指令裡出現的每個路徑都在規劃區才放行（沒有任何路徑視為寫到未知處，擋）
  const teeArgs = [...bare.matchAll(/\btee\s+((?:-\S+\s+)*)([^;&|\n]*)/g)].flatMap((m) => m[2].trim().split(/\s+/).filter(Boolean).map((x) => x.replace(/^['"]|['"]$/g, '')));
  if (teeArgs.some((x) => !planPath(x, cwd))) return '寫檔（tee）';
  // 無副檔名的目的地（open('README','w')）抓不到 PATH_TOKEN：另抓寫檔 API 的第一個字串引數，無法辨認就不當成安全（審計 F1）
  const apiDst = [...scan.matchAll(/\b(?:open|writeFileSync|appendFileSync|write_text|write_bytes|Path)\(\s*['"]([^'"]+)['"]/g)].map((m) => m[1]);
  const refs = [...(scan.match(PATH_TOKEN) ?? []), ...apiDst];
  return refs.length > 0 && refs.every((r) => planPath(r, cwd)) ? null : '寫檔';
}

// Edit／Write 看目標路徑；Bash 看自我標註、寫非規劃路徑與禁區。主 session 與子代理共用這套判定。
// ponytail: 不追蹤 cd、不解析路徑——regex 解析 shell 四輪審查找出多條繞道與錯誤指路（fixindex 12499）；保守誤擋、訊息只放靜態指引。要升級需真正的 shell lexer。
function writeVerdict({ sid, tool, input = {}, cwd = '', logUnknown = false }) {
  let verdict = null;
  if (WRITE_TOOLS.has(tool)) {
    const p = targetPath(input);
    if (p && !planPath(p, cwd) && !isForbidden(p)) verdict = `改檔（${path.basename(p)}）`;
  } else if (tool === 'Bash') {
    const cmd = String(input.command ?? '');
    if (selfReason(cmd) !== null) return null;
    const w = bashWritesOutsidePlan(cmd, cwd);
    if (w) {
      if (isForbidden(stripComments(cmd))) { log('overridden\tdevin-forbidden\tBash'); return null; }
      verdict = `用 Bash ${w}`;
    } else if (isDispatch(cmd)) { resetN(sid); return null; } else if (logUnknown) {
      const normalized = stripRtk(cmd);
      if (!isReadOnly(normalized) && !isRunnerCmd(cmd) && !isMechanical(cmd)) {
        const words = splitSegments(cmd).map(commandWord).filter(Boolean).slice(0, 6).join(',');
        if (words) log('shadow\tdevin-unknown\t' + words);
      }
    }
  }
  return verdict;
}

export function devinDecision({ sid, tool, input = {}, cwd = '' }) {
  if (!devinModeActive()) return null;
  const verdict = writeVerdict({ sid, tool, input, cwd, logUnknown: true });
  if (!verdict) return null;
  let outcome;
  try {
    outcome = countDeny(sid, 'main');
  } catch {
    log(`overridden\tdevin-mode-state-unwritable\t${tool}`);   // 狀態寫不下就累計不了，照防鎖死 fail-open
    return null;
  }
  if (outcome === 'rescue') { log(`overridden\tdevin-mode\t${tool}`); return null; }
  return { kind: 'gate', via: 'devin-mode', text: TEXT(verdict, cwd) };
}

const SUB_TEXT = (agentType, model) => 'devin 模式下只有 Haiku 子代理可寫非規劃路徑。\n' +
  `這個子代理（${agentType || '-'}／${model || 'unknown'}）請把要改的內容整理成規格回報主 session，由主 session 派 \`ds-dispatch.sh\`。\n` +
  '`task/`、`/tmp` 等規劃路徑不受限；確實無法派可在 Bash 加 `# deguard:self <理由>`' + DEGUARD_BOUNDARY + '。';

export function devinSubagentDecision(payload = {}) {
  if (!devinModeActive()) return null;
  const sid = payload.session_id;
  const tool = payload.tool_name;
  const verdict = writeVerdict({ sid, tool, input: payload.tool_input ?? {}, cwd: payload.cwd ?? '', logUnknown: false });
  if (!verdict) return null;
  const model = subagentModel(payload);
  if (model && /haiku/i.test(model)) return null;
  if (policyGet('guard.subagent') !== 'enforce') {
    log('shadow\tdevin-subagent\t' + (payload.agent_type || '-') + '\t' + (model || 'unknown') + '\t' + tool);
    return null;
  }
  let outcome;
  try {
    outcome = countDeny(sid, `sub-${payload.agent_id}`);
  } catch {
    log(`overridden\tdevin-subagent-state-unwritable\t${tool}`);
    return null;
  }
  if (outcome === 'rescue') { log(`overridden\tdevin-subagent\t${tool}`); return null; }
  return { kind: 'gate', via: 'devin-subagent', text: SUB_TEXT(payload.agent_type, model) };
}
