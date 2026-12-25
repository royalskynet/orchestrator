// 找出指令裡「會再交給 shell 執行的文字」：bash -c、餵給 bash 的 heredoc／管線、eval、trap、$( ) 與 <( )。
// 一般判斷把引號與 heredoc 內容當資料，這裡補看其中真的會執行的部分。只會讓判定更嚴。
// 看不到的：執行時才組出來的字串、腳本檔內容、遠端執行（ssh、docker）。
import path from 'node:path';
import { createRequire } from 'node:module';
const { parseCommands } = createRequire(import.meta.url)('./vendor/shell-tokenizer.cjs');

const SHELL = /^(?:ba|z|da|k|fi|c|tc)?sh$/;
const NOT_LOCAL = /^(?:ssh|docker|podman|kubectl|echo|printf|[ef]?grep|rg|ag)$/;   // 參數裡的 bash 是遠端指令或文字
const PREFIX = /^(?:if|then|elif|else|do|while|until|!|\{|time|exec|builtin|command|nohup|rtk|\w+\+?=[\s\S]*)$/;
const MAX_DEPTH = 6;

// 字面還原：變數留成 ${名稱}，$( ) 換成看得見的輸出
const partsText = (parts, depth) => (parts ?? []).map((p) => (p.k === 'lit' ? p.v : p.k === 'var' ? (p.name === '((' ? '0' : `\${${p.name}}`) : output(p.src, depth + 1))).join('');
const wordText = (w, depth) => partsText(w?.parts, depth);
const subs = (parts) => (parts ?? []).filter((p) => p.k === 'sub').map((p) => p.src);

function bare(cmd, depth) {
  let args = cmd.words.map((w) => wordText(w, depth));
  while (args.length && PREFIX.test(args[0])) args = args.slice(1);
  return args;
}
// 一條指令送到 stdout 而且看得見的文字：echo／printf 的參數、heredoc 與 here-string
function visible(cmd, depth) {
  const [name = '', ...args] = bare(cmd, depth);
  const said = /^(?:echo|printf)$/.test(path.basename(name)) ? args.map((a) => a.replace(/\\n/g, '\n')) : [];
  return [said.join(' '), ...said, ...stdin(cmd, depth)].filter(Boolean).join('\n');
}
const stdin = (cmd, depth) => cmd.redirs.filter((r) => r.op.startsWith('<<')).map((r) => partsText((r.body ?? r.word)?.parts, depth));
const output = (src, depth) => (depth > MAX_DEPTH ? '' : parseCommands(src).filter((x) => x.type === 'cmd').map((c) => visible(c, depth)).join('\n'));

// 管線前段看得見的輸出，依 { }、( )、if／for 的配對找出前段從哪裡開始。
// 中間經過 sed 之類也照看原文：猜不到轉換結果時，寧可多攔
const OPENS = /^(?:\{|for|while|until|if|case|select)$/, CLOSES = /^(?:\}|done|fi|esac)$/;
// 一個項目讓群組深度變多少（由後往前走：結尾 +1、開頭 -1）
function levelOf(it) {
  if (it.type !== 'cmd') return it.type === 'close' ? 1 : -1;
  let level = 0;
  for (const w of it.words) {
    const v = w.parts.length === 1 && !w.parts[0].q ? w.parts[0].v : '';
    if (OPENS.test(v)) level--; else if (CLOSES.test(v)) level++; else if (!PREFIX.test(v)) break;
  }
  return level;
}
function pipedText(items, i, depth) {
  let from = i, linked = items[i].piped;
  // 自己不在管線上，但外層的 ( )、{ } 在：stdin 是外層接進來的
  for (let j = i - 1, level = 0; !linked && j >= 0; j--) {
    level += levelOf(items[j]);
    if (level >= 0) continue;
    level = 0;
    from = j;
    linked = !!items.slice(j).find((x) => x.type === 'cmd')?.piped;
  }
  const out = [];
  let level = 0;
  for (let j = from - 1; j >= 0 && (linked || level > 0); j--) {
    const it = items[j];
    level += levelOf(it);
    if (it.type === 'cmd') { out.unshift(visible(it, depth)); linked = it.piped; }
    else if (it.type === 'close') linked = false;   // 開括號不清掉：( 前的管線記在括號內第一條指令上
  }
  return out.join('\n');
}

// shell 指令列 → 它會執行的文字；args 不含 shell 本身
function shellRuns(args, fed) {
  let j = 0, code = false, s = false, noexec = false, interactive = false;
  for (; /^[-+]./.test(args[j] ?? ''); j++) {
    if (args[j] === '--') { j++; break; }
    if (args[j].startsWith('--')) { if (/^--(?:rcfile|init-file)$/.test(args[j])) j++; continue; }
    if (/n/.test(args[j])) noexec = args[j][0] === '-';
    if (/i/.test(args[j])) interactive = true;
    if (/c/.test(args[j])) code = true;
    if (/s/.test(args[j])) s = true;
    if (/[oO]$/.test(args[j])) j++;   // -o pipefail
  }
  if (noexec && !interactive) return [];   // -n 只檢查語法；互動模式會忽略 -n
  if (code) return [args[j] ?? ''];
  const file = args[j];
  if (s || file === undefined || /^(?:-|\/dev\/stdin|\/dev\/fd\/0)$/.test(file)) return fed();
  return [];
}

export function nestedScripts(src, depth = 0) {
  if (depth > MAX_DEPTH) return [];
  const items = parseCommands(src);
  const found = [];
  items.forEach((cmd, i) => {
    if (cmd.type !== 'cmd') return;
    const words = [...cmd.words, ...cmd.words.flatMap((w) => w.array ?? [])];
    for (const w of [...words, ...cmd.redirs.map((r) => r.word), ...cmd.redirs.map((r) => r.body)]) found.push(...subs(w?.parts));
    const args = bare(cmd, depth);
    const name = path.basename(args[0] ?? '');
    // heredoc／here-string 取代了 stdin，就讀不到管線；但內容要全是純文字（$(cat) 會把管線讀回來），
    // 也不能有指定 fd 的寫法（解析結果沒有 fd 編號）。不符合就兩邊都看
    const plain = cmd.redirs.some((r) => r.op.startsWith('<<')) && cmd.redirs.every((r) => !r.op.startsWith('<<') || (r.body ?? r.word)?.parts.every((p) => p.k === 'lit'))
      && !/[\d}]<|<&|(?<!\d)0>|>&(?![12](?!\d))/.test(src.replace(/\\\n/g, ''));
    const fed = () => [...stdin(cmd, depth), plain ? '' : pipedText(items, i, depth)];
    // <( ) 當腳本檔：執行的是它的輸出
    const scriptFile = (list) => { const w = cmd.words.slice(-list.length || cmd.words.length).find((x) => x.parts.some((p) => p.proc)); return w ? [wordText(w, depth)] : []; };
    if (name === 'eval') found.push(args.slice(1).join(' '));
    else if (name === 'trap') found.push(args[1] ?? '');
    else if (name === 'source' || name === '.') found.push(...shellRuns(args.slice(1), fed), ...scriptFile(args.slice(1)));
    else if (name === 'watch') found.push(args.slice(1).join(' '));
    else if (name === 'su' && args.includes('-c')) found.push(args[args.indexOf('-c') + 1] ?? '');
    else if (name === 'git' && args.includes('rebase')) found.push(...args.flatMap((a, k) => (/^(?:-x|--exec)$/.test(a) ? [args[k + 1] ?? ''] : a.startsWith('--exec=') ? [a.slice(7)] : [])));
    else if (!NOT_LOCAL.test(name)) {
      const at = args.findIndex((a) => SHELL.test(path.basename(a)));
      if (at >= 0) found.push(...shellRuns(args.slice(at + 1), fed), ...scriptFile(args.slice(at + 1)));
    }
  });
  return found.filter((s) => s.trim()).flatMap((s) => [s, ...nestedScripts(s, depth + 1)]);
}

// 把 [[ ]] 與 (( )) 裡的 > 換掉：那是比較，不是重導向。只認指令位置、引號外的寫法；
// 引號結構看不準（heredoc、引號內的 $( )、$'…'）就原樣送回，寧可多攔
const AT_COMMAND = /(?:^|[;&|(\n]|(?:^|[\s;&|(])(?:if|then|elif|else|do|while|until|!|\{|time))\s*$/;
function maskComparisons(src) {
  if (/<<|\$'|\$\{[^}]*['"#`]|`/.test(src)) return src;
  let out = '', i = 0;
  while (i < src.length) {
    const c = src[i];
    if (c === '\\') { out += src.slice(i, i + 2); i += 2; continue; }
    if (c === "'" || c === '"') {
      const m = /^(?:'[^']*'|"(?:\\[\s\S]|[^"\\])*")/.exec(src.slice(i));
      if (!m || (c === '"' && m[0].includes('$('))) return src;
      out += m[0]; i += m[0].length; continue;
    }
    if (c === '#' && /(?:^|[\s;&|(])$/.test(out)) { const e = src.indexOf('\n', i); i = e < 0 ? src.length : e; continue; }
    const arith = src.startsWith('((', i) && (out.endsWith('$') || AT_COMMAND.test(out.replace(/(^|[\s;&|(])for\s*$/, '$1')));
    if (arith || (src.startsWith('[[', i) && /\s/.test(src[i + 2] ?? '') && AT_COMMAND.test(out))) {
      const len = arith ? arithmeticEnd(src.slice(i)) : testEnd(src.slice(i));
      if (len > 0) { out += arith ? '0' : src.slice(i, i + len).replace(/[<>]/g, ' '); i += len; continue; }
    }
    out += c; i++;
  }
  return out;
}
// (( … )) 的長度；第二個 ( 的收尾後面不是緊接 )，就是巢狀 subshell 而不是算術，回 0
function arithmeticEnd(t) {
  let level = 0;
  for (let e = 1; e < t.length; e++) {
    if (/['"\n]/.test(t[e])) return 0;
    if (t[e] === '(') level++;
    else if (t[e] === ')' && --level === 0) return t[e + 1] === ')' ? e + 2 : 0;
  }
  return 0;
}
// [[ … ]] 的長度；裡面有 $( ) 或 <( ) 就回 0
function testEnd(t) {
  const m = /^\[\[\s(?:(?:&&|\|\|)[ \t]*\n|'[^']*'|"[^"\\]*"|\\.|[^'"\\\n;])*?\s\]\](?=[\s;&|)<>]|$)/.exec(t);
  return m && !/[$<>]\(/.test(m[0]) ? m[0].length : 0;
}

// 一段 shell 文字的重導向目標
export function redirectWords(src) {
  return parseCommands(maskComparisons(src)).filter((c) => c.type === 'cmd')
    .flatMap((c) => c.redirs).filter((r) => r.op.includes('>') && r.word).map((r) => ({ op: r.op, to: wordText(r.word, 0) }))
    .filter(({ op, to }) => !(op === '>&' && /^(?:\d+|-)$/.test(to)) && !/^\/dev\/(?:null|stdout|stderr|tty|fd\/\d+)$/.test(to)).map(({ to }) => to);
}

// jq 程式（jq '…'、gh --jq '…'）裡的 > 是比較，jq 語言不能寫檔。輸出可能再交給 shell 執行時不處理
export function maskJq(text, src) {
  if (/\b(?:ba|z|da|k)?sh\b|\beval\b|\bxargs\b|\bsource\b|\$\(|`|<\(/.test(src)) return text;
  const progs = parseCommands(src).filter((c) => c.type === 'cmd').flatMap((cmd) => {
    const words = bare(cmd, 0);
    return words[0] === 'jq' ? words.slice(1) : words[0] === 'gh' ? words.filter((_, i) => /^(?:--jq|-q)$/.test(words[i - 1] ?? '')) : [];
  }).filter((p) => p.includes('>'));
  // 同樣的文字也出現在別的指令（例如 awk 程式）就不遮
  for (const p of new Set(progs)) if (text.split(`'${p}'`).length - 1 === progs.filter((x) => x === p).length) text = text.replaceAll(`'${p}'`, `'${p.replace(/>/g, ' ')}'`);
  return text;
}
