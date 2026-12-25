// devin 模式（2026-12-03 使用者定）：policy.conf 的 order.default=devin 且 agent.cc 不是 off 時，
// 主 session 只規劃與裁決；寫程式、改檔交 o-run。子代理寫非規劃路徑時只放行 Haiku；其他模型預設記 shadow，policy guard.subagent=enforce 才 deny。
// 判斷只看「這條指令有沒有寫非規劃路徑」，不靠關鍵字放行整條（審查指出 `echo o-run; echo x > src/a.js` 之類繞法）。
// 放行：規劃產物（task/SPEC.md 等、/tmp、~/.dcq、~/.config、~/.local、~/.claude）、o 禁區（交給既有流程）、
//   `# deguard:self <理由>`、沒有寫檔動作的 Bash（唯讀、git、跑測試、派工指令）。
// Bash 要「確定寫進 git repo」才擋（write-targets.mjs 的 knownWrites）；看不出寫到哪裡就放行，log 記 shadow devin-unsure（owner 2026-12-24：減少誤擋優先）。
// 防鎖死：同一 session 連擋 3 次後放行並記 overridden；派工指令（且沒有寫檔）出現就歸零。
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { WRITE_TOOLS, STATE_DIR, safeId, targetPath, isForbidden, stripClaudePath, selfReason, stripQuoted, stripComments, log, MECH_SEG, isReadOnly, isMechanical, isRunnerCmd } from './lib.mjs';
import { withLock } from './ledger.mjs';
import { phys, staysInside } from './worker-shell.mjs';
import { maskJq, nestedScripts, redirectWords } from './nested-shell.mjs';
import { literalWrites, inlinePyPaths, knownWrites, inRepo } from './write-targets.mjs';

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
const real = (a) => phys(a, '/');   // 連結指向的檔還不存在也要認出來
const realDir = (d) => { try { return fs.realpathSync(d) + path.sep; } catch { return d; } };
// 派工三件套（F2c 2026-12-20）：task/SPEC.md、task/scope.txt、task/verify.sh 不限 cwd/git 放行——
// deny 訊息叫主 session 先寫這些，不放行就是自相矛盾。只放這三個檔名，其他 task/ 檔照舊規則。
const DISPATCH_DOC_RE = /\/task\/(?:SPEC\.md|scope\.txt|verify\.sh)$/;

// bot 自己的筆記：cwd 在哪個 bot 目錄，就只放行那個 bot 的 SOUL.md、MEMORY.md、memory/ 底下的 .md。
const BOTS = path.join(HOME, '.orca/bots');
function ownBotNote(a, cwd) {
  const root = realDir(BOTS);
  const here = cwd ? real(abs(cwd, '')) + path.sep : '';
  if (!here.startsWith(root) || !a.startsWith(root)) return false;
  const [name, ...rest] = a.slice(root.length).split(path.sep);
  if (!name || here.slice(root.length).split(path.sep)[0] !== name) return false;
  const f = rest.join('/');
  return f === 'SOUL.md' || f === 'MEMORY.md' || /^memory\/.+\.md$/.test(f);
}

// 被派工的 Orca worker 就是「實作的人」，不再要求它轉派。三個條件都成立才算，且只放行它自己的 worktree：
// 對話最前面的使用者訊息是 Orca 派工前言、cwd 在 ~/orca/workspaces、該處是 linked worktree（.git 是檔案）。
const PREAMBLE = [/^You are a dispatched worker\.$|You are a dispatched worker\./m, /^Your task ID is: task_[0-9a-f]+$/m];
const PREAMBLE_BYTES = 512 * 1024;
export function workerRoot({ transcript_path, cwd } = {}) {
  try {
    const root = realDir(path.join(HOME, 'orca/workspaces'));
    let dir = real(abs(String(cwd || '/'), ''));
    if (!(dir + path.sep).startsWith(root)) return '';
    while (!fs.existsSync(path.join(dir, '.git'))) { dir = path.dirname(dir); if (!(dir + path.sep).startsWith(root)) return ''; }
    if (!fs.statSync(path.join(dir, '.git')).isFile()) return '';
    const fd = fs.openSync(transcript_path, 'r');
    const buf = Buffer.alloc(PREAMBLE_BYTES);
    const len = fs.readSync(fd, buf, 0, buf.length, 0);
    fs.closeSync(fd);
    for (const line of buf.toString('utf8', 0, len).split('\n')) {
      let r; try { r = JSON.parse(line); } catch { continue; }
      if (r?.type === 'assistant') return '';          // 前言只會在第一個回覆之前
      if (r?.type !== 'user') continue;
      const c = r.message?.content;                    // 工具輸出（tool_result）不算使用者訊息
      const text = typeof c === 'string' ? c : (Array.isArray(c) ? c : []).filter((b) => b?.type === 'text').map((b) => b.text).join('\n');
      if (PREAMBLE.every((re) => re.test(text))) return dir + path.sep;
    }
  } catch {}
  return '';
}
let workerDir = '';   // 每次判定開頭重設；'' ＝不是 worker
export function planPath(p, cwd = '') {
  const a = real(abs(p, cwd));
  const i = a.indexOf('/task/');
  let task = false;
  if (i >= 0 && a.slice(i + '/task/'.length)) {
    const prefix = a.slice(0, i);
    task = (cwd !== '' && prefix === real(abs(cwd, ''))) || fs.existsSync(path.join(prefix, '.git'));
  }
  return task || DISPATCH_DOC_RE.test(a) || /^\/(?:private\/)?tmp\//.test(a) || HOME_PLAN.some((d) => a.startsWith(realDir(d)))
    || ownBotNote(a, cwd) || ownWorktree(p, a, cwd);
}
// 字面路徑與實體路徑都要在自己的 worktree 內；.git 指標檔不放行（檔案系統不分大小寫）
function ownWorktree(p, a, cwd) {
  if (workerDir === '') return false;
  const git = `${workerDir}.git`.toLowerCase();
  return [a, phys(p.startsWith('~/') ? path.join(HOME, p.slice(2)) : p, cwd || '/')].every((x) => x.startsWith(workerDir) && x.toLowerCase() !== git);
}
// 寫入目的地合格：規劃路徑，或字面上在 ~/.claude 底下（那裡有些是連到 repo 的連結，照規定由主 session 自己改）
const okDst = (p, cwd) => planPath(p, cwd) || abs(p, cwd).startsWith(path.join(HOME, '.claude') + path.sep);
// 目的地全部看得見而且合格的 sed -i／cp／tee：來源與 sed 樣式裡的路徑只是讀，不用再判
const settled = (seg, cwd) => { const to = literalWrites(seg, cwd); return to !== null && to.every((p) => okDst(p, cwd)); };
const DISPATCH_ACTIONS = new Set(['add', 'contract', 'ask']);
const isDispatch = (cmd) => splitSegments(cmd).some((seg) => {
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
  return base === 'o-run' || (base === 'dcq' && DISPATCH_ACTIONS.has(w[1]));
});
const HARD_WRITE = /\bsed\s+(?:-\w*i|--in-place)|\bperl\s+-\w*i|\btee\b|\bopen\([^)]*,\s*['"][wa]\+?b?['"]|\.write(?:_text|_bytes)?\(|writeFileSync/;
const STD_WRITE = /\b(?:sys|process)\.std(?:out|err)\.write\(/g;   // 寫 stdout 不算寫檔
const HEREDOC = /<<-?\s*(['"]?)(\w+)\1([^\n]*)\n[\s\S]*?\n\t*\2[ \t]*(?=\n|$)/g;   // 內文不是 shell 語法，判斷重導向前去掉
const REDIR = /(^|[^>\d<])(?:\d|&)?>{1,2}\s*('[^']*'|"[^"]*"|[^\s;&|]+)/g;
const PATH_TOKEN = /(?:~|\.{0,2})\/[\w.\/@+-]+|\b[\w.-]+\/[\w.\/@+-]+|(?<![\w\/.-])[\w-]+\.[A-Za-z0-9]{1,6}\b/g;   // 含沒有斜線的檔名（a.js）

function splitShellSegments(cmd) {
  const s = String(cmd ?? '');
  const out = [];
  let cur = '';
  let quote = null;
  for (let i = 0; i < s.length; i++) {
    const ch = s[i];
    if (quote === "'") {
      cur += ch;
      if (ch === "'") quote = null;
      continue;
    }
    if (quote === '"') {
      if (ch === '\\' && '\\"$`\n'.includes(s[i + 1])) { cur += ch + s[++i]; continue; }
      cur += ch;
      if (ch === '"') quote = null;
      continue;
    }
    if (ch === '\\' && i + 1 < s.length) { cur += ch + s[++i]; continue; }
    if (ch === "'" || ch === '"') { quote = ch; cur += ch; continue; }
    cur += ch;
    if (ch === ';' || ch === '&' || ch === '|' || ch === '\n') { out.push(cur); cur = ''; }
  }
  if (cur) out.push(cur);
  return out;
}
const splitSegments = (cmd) => splitShellSegments(cmd);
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
  for (const seg of splitSegments(stripRtk(cmd))) {
    if (!MECH_SEG.test(seg) || settled(seg, cwd)) continue;
    const words = segWords(seg);
    const base = words[0] ?? '';
    if (!base || ['cd', 'mkdir', 'rmdir', 'sed'].includes(base)) continue;
    let refs = [...(seg.match(PATH_TOKEN) ?? [])];
    if (!refs.length) refs = words.slice(1).filter((x) => !x.startsWith('-'));
    // 目的地可能是 src/ 這種路徑樣式抓不到的寫法：cp／mv／install／ln 的最後一個參數與 -t 的值一定要看
    // （worker 的目的地已由會追蹤 cd 的 staysInside 判過）
    if (workerDir === '' && /^(?:cp|mv|install|ln)$/.test(base)) {
      const w = segWords(seg.replace(/\s#[^\n]*/g, '').replace(/\d*>{1,2}\s*(?:&\d|\S+)/g, ' ').replace(/[;&|\s]+$/, ''));
      refs.push(w.filter((x) => !x.startsWith('-')).pop() ?? '', ...w.flatMap((x, i) => (/^-\w*t$|^--target-directory$/.test(x) ? [w[i + 1] ?? ''] : [/^(?:--target-directory=|-t(?=.))(.+)$/.exec(x)?.[1] ?? ''])));
    }
    refs = refs.map(unquote).filter(Boolean).map((r) => (/(?:^|\/)\.{0,2}\/?$/.test(r) ? path.join(r, 'x') : r));   // . 與 src/ 是目錄，寫的是裡面的檔
    if (!refs.length || refs.some((r) => !okDst(r, cwd) && !isForbidden(stripClaudePath(r)))) return '搬動／刪改檔';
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
const TEXT = (what, cwd) => {
  if (what.startsWith('改檔')) {
    return '改動請派 o-run。\n' +
      '先寫 ~/.local/share/o/tickets/<名稱>/ 的 SPEC.md 與 verify.sh，再用背景執行跑 /Users/you/dev/orchestrator/bin/o-run <repo> <工單目錄> [devin]。\n' +
      '不適合派就直接做，不必停下。';
  }
  const base = '改動請派 o-run。\n' +
    '先寫 ~/.local/share/o/tickets/<名稱>/ 的 SPEC.md 與 verify.sh，再用背景執行跑 /Users/you/dev/orchestrator/bin/o-run <repo> <工單目錄> [devin]。\n' +
    '不適合派就直接做；Bash 加 # deguard:self <理由> 可不再提醒（被 auto mode 拒絕就停手回報）。' +
    (what.startsWith('用 Bash')
      ? `\n相對路徑照 session cwd（${cwd || '/'}）與指令內字面的 cd 解析；寫規劃區請用絕對路徑。`
      : '');
  return base;
};

// 回傳這條 Bash 寫到的、不屬於規劃路徑的東西；沒有就 null
function bashWritesOutsidePlan(cmd, cwd) {
  // 寫到 /dev/null、fd 複製、規劃路徑的重導向不算；引號內的 > 不算
  const full = cmd.replace(STD_WRITE, ' ');
  const bare = full.replace(/(?:\d|&)?>{1,2}\s*\/dev\/null(?=[\s;&|)]|$)/g, ' ').replace(/\d?>&\d/g, ' ')
    .replace(REDIR, (m, pre, t) => (okDst(t.replace(/^['"]|['"]$/g, ''), cwd) ? pre : m));
  // 一般重導向看去掉引號內容後的字串（git -m "<a@b>" 不誤判）；目標本身帶引號（> 'a b.js'）另外抓
  const shell = bare.replace(HEREDOC, '$3');   // 去掉 heredoc 內文後才找重導向
  // awk 程式字串裡的 => 是文字（awk 沒有這個運算子）；其他引號內的 > 可能被 bash -c／eval／awk print 執行，照舊判
  const noRepoRedir = redirectWords(cmd).every((to) => planPath(to, cwd));   // 解析器也確認沒有真的重導向到 repo
  const masked = (noRepoRedir ? maskJq(shell, cmd) : shell).replace(/(^|[;&|\n])(\s*awk\s+)('[^']*')/g, (m, sep, awk, prog) => (/\bsystem\s*\(|\|/.test(prog) ? m : sep + awk + prog.replace(/=>/g, '= ')));
  const redirected = new RegExp(REDIR.source).test(stripQuoted(shell)) || /(?:^|[^>\d<])(?:\d|&)?>{1,2}\s*(?:'[^']*'|"[^"]*")/.test(masked);
  // 搜尋／檢視指令的參數是資料不是語法（rg 'writeFileSync' src 不是寫檔；審計 F5）：該段只從 HARD_WRITE／路徑掃描中拿掉，重導向仍照上面判
  // orca automations 的 prompt 也是資料；含 $( ) 或反引號就照舊判，因為那段會被執行
  const scan = splitSegments(inlinePyPaths(bare)).filter((seg) => !settled(seg, cwd) && !SEARCH_SEG.test(seg) && !/^\s*orca\s+automations\s+(?:edit|create)\s(?![\s\S]*(?:\$\(|`))/.test(seg)).join('');
  if (!redirected && !HARD_WRITE.test(scan)) return mechanicalWriteOutsidePlan(scan, cwd);
  if (redirected) return '重導向到非規劃路徑';
  // sed -i／tee／python 寫檔：指令裡出現的每個路徑都在規劃區才放行（沒有任何路徑視為寫到未知處，擋）
  const teeArgs = [...bare.matchAll(/\btee\s+((?:-\S+\s+)*)([^;&|\n]*)/g)].flatMap((m) => m[2].trim().split(/\s+/).filter(Boolean).map((x) => x.replace(/^['"]|['"]$/g, '')));
  if (teeArgs.some((x) => !okDst(x, cwd))) return '寫檔（tee）';
  // 無副檔名的目的地（open('README','w')）抓不到 PATH_TOKEN：另抓寫檔 API 的第一個字串引數，無法辨認就不當成安全（審計 F1）
  const apiDst = [...scan.matchAll(/\b(?:open|writeFileSync|appendFileSync|write_text|write_bytes|Path)\(\s*['"]([^'"]+)['"]/g)].map((m) => m[1]);
  const refs = [...(scan.match(PATH_TOKEN) ?? []), ...apiDst];
  if (refs.length > 0 && refs.every((r) => okDst(r, cwd))) return null;
  // 內文提到 repo 路徑但只是讀：每個 open() 都是唯讀，或字面目的地在規劃區，而且沒有其他寫檔手段，才不算寫檔
  if (OTHER_WRITE.test(scan)) return '寫檔';
  const rest = scan.replace(OPEN_WRITE, (m, _q, dst) => (okDst(dst, cwd) ? ' ' : m)).replace(OPEN_READ, ' ');
  return /\bopen\(/.test(rest) || HARD_WRITE.test(rest) ? '寫檔' : mechanicalWriteOutsidePlan(rest, cwd);
}
// 交給 bash -c、eval、$( ) 等執行的文字：目的地規則跟最外層一樣
function nestedWritesOutsidePlan(cmd, cwd) {
  // trap 'rm -rf "$T"' EXIT 這種清暫存檔的寫法：T 在整條指令只被 mktemp 指派過一次，才當成 /tmp 底下
  const temps = [...cmd.matchAll(MKTEMP)].map((m) => m[2]).filter((v) => cmd.match(new RegExp(`(?<![\\w$\\{/.-])${v}(?![\\w/.-])`, 'g')).length === 1);
  const known = (s) => temps.reduce((t, v) => t.replace(new RegExp(`\\$(?:${v}(?!\\w)|\\{${v}\\})`, 'g'), '/tmp/mktemp'), s);
  for (const s of nestedScripts(cmd).map(known)) {
    if (redirectWords(s).some((to) => !okDst(to, cwd))) return '重導向到非規劃路徑（在 bash -c、heredoc 或 $( ) 裡）';
    const w = mechanicalWriteOutsidePlan(s.replace(HEREDOC, '$3'), cwd);
    if (w) return w;
  }
  return null;
}
const MKTEMP = /(^|[\s;&|])(\w+)="?\$\(mktemp(?: -[dqu]+)*(?: -t [\w.-]+| \/tmp\/[\w.-]+)?\)"?(?=[\s;&|]|$)/g;
const OTHER_WRITE = /\bos\.(?:rename|replace|link|symlink|system|popen|exec\w*|spawn\w*|remove|unlink|open)|\bfrom\s+os\s+import\b|\bshutil\b|\bsubprocess\b|\.rename\(|\bPath\(|\bpathlib\b|\bchild_process\b|\b(?:exec|eval)\(|\.open\(|\bopen\s*(?!\()[=,)\]]/;
const OPEN_WRITE = /\bopen\(\s*(['"])([^'"\n]+)\1\s*,\s*(['"])[wax]b?\3\s*(?:,\s*encoding\s*=\s*(['"])[\w-]+\4\s*)?\)(?:\.write\()?/g;
const OPEN_READ = /\bopen\(\s*[^,()\n]*(?:,\s*(?:mode\s*=\s*)?(['"])rb?\1\s*)?(?:,\s*encoding\s*=\s*(['"])[\w-]+\2\s*)?\)/g;

// worker 的 Bash 只在目的地看得出來時才放行：變數、~名稱、chdir 或 cd 到外面，會讓相對路徑實際落在 worktree 外。
function destinationsAreLiteral(cmd, cwd) {
  if (!staysInside(cmd, real(abs(cwd, '')), planPath, workerDir)) return false;
  let t = cmd.replace(HEREDOC, '$3');
  const runsText = /\b(?:ba|z|da|k)?sh\b|\beval\b|\bssh\b|\bxargs\b/.test(t);   // 引號或 heredoc 內的字會被執行
  if (/(?:^|[;&|\n({])\s*(?:(?:builtin|command)\s+)?(?:source|\.)\s/.test(t)) return false;   // 載入的內容可以換目錄，看不到
  // 只有 cat 寫檔的 heredoc 確定是文件內容；餵給其他指令的都要看裡面的 cd
  const docOnly = t.split('\n').every((l) => !/<<-?\s*['"]?\w/.test(l) || /^\s*cat\s[^;&|]*$/.test(l));
  const cds = runsText || !docOnly ? cmd : t;
  // echo／printf 在 > 之前的變數只是資料，不影響目的地；$( ) 與反引號不算
  if (!runsText) t = t.replace(/(?:^|[;&|\n])\s*(?:echo|printf)\s[^;&|\n<>]*/g, (m) => m.replace(/\$(?:\w+|\{\w+\})/g, ''));
  if (!runsText) t = t.replace(/'[^']*'/g, (q) => (/^'[^$`]*'$/.test(q) ? q : "''"));
  if (/[$`]|(?:^|[\s>=:'"])~[^\/\s]/.test(t) || /\bchdir\(/.test(cmd)) return false;
  return [...cds.matchAll(/(?:^|[\s;&|("'])(?:cd|pushd|popd)(?=$|[\s;&|)])[ \t]*([^\s;&|)]*)/g)].every((m) => {
    const to = unquote(m[1]);
    return to !== '' && !to.startsWith('-') && planPath(path.join(abs(to, cwd), 'x'), cwd);
  });
}

// Edit／Write 看目標路徑；Bash 看自我標註、寫非規劃路徑與禁區。主 session 與子代理共用這套判定。
// 前面的 regex 只當初篩（寧可多抓），最後由 knownWrites 用解析器確認目的地才擋。
function writeVerdict({ sid, tool, input = {}, cwd = '', logUnknown = false }) {
  let verdict = null;
  if (WRITE_TOOLS.has(tool)) {
    const p = targetPath(input);
    if (p && !okDst(p, cwd) && !isForbidden(stripClaudePath(p))) verdict = `改檔（${path.basename(p)}）`;
  } else if (tool === 'Bash') {
    const cmd = String(input.command ?? '');
    if (selfReason(cmd) !== null) return null;
    const w = bashWritesOutsidePlan(cmd, cwd) ?? nestedWritesOutsidePlan(cmd, cwd);
    if (w) {
      // 只提到 ~/.claude/ 不算禁區：那裡本來就可以寫
      if (isForbidden(stripClaudePath(stripComments(cmd)))) { log('overridden\tdevin-forbidden\tBash'); return null; }
      // owner 2026-12-24「一切以減少誤擋為原則」：確定寫進 repo 才擋，看不出寫到哪裡就放行並留紀錄。
      // 依據：近 14 天 18,000 多筆真實指令，「看不出來就擋」擋下的 456 筆裡約九成不是寫 repo。
      if (!knownWrites(cmd, cwd).some(({ p, dir }) => !okDst(p, dir) && inRepo(real(p)))) {
        if (isDispatch(cmd)) resetN(sid);
        log('shadow\tdevin-unsure\tBash');
        return null;
      }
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

export function devinDecision({ sid, tool, input = {}, cwd = '', transcript_path = '' }) {
  if (!devinModeActive()) return null;
  workerDir = '';
  const verdict = writeVerdict({ sid, tool, input, cwd, logUnknown: true });
  if (!verdict) return null;
  workerDir = workerRoot({ transcript_path, cwd });   // 只在要擋時才讀對話檔
  if (workerDir && (tool !== 'Bash' || destinationsAreLiteral(String(input.command ?? ''), cwd)) && !writeVerdict({ sid, tool, input, cwd })) return null;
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
  `這個子代理（${agentType || '-'}／${model || 'unknown'}）請把要改的內容整理成規格回報主 session，由主 session 派 \`o-run\`。\n` +
  '`task/`、`/tmp` 等規劃路徑不受限；確實無法派可在 Bash 加 `# deguard:self <理由>`' + DEGUARD_BOUNDARY + '。';

export function devinSubagentDecision(payload = {}) {
  if (!devinModeActive()) return null;
  workerDir = '';   // 子代理規則不變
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
