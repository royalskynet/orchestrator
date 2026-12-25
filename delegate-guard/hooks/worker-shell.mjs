// 只給 Orca worker 用的收緊檢查：先還原引號與反斜線，再看指令換到哪個目錄、寫到哪裡、有沒有動到 .git 指標檔。
// 看不出來就回 false（照舊攔截）。它只會讓判定更嚴，不會放行原本攔下的東西。
// 不是安全邊界：直譯器程式碼可以在執行時組出任何路徑，這裡只認得看得見的寫法。
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createRequire } from 'node:module';
// 原樣取自 Ether-claude hooks/tokenizer.js（ec2461b），不在這裡改
const { parseCommands } = createRequire(import.meta.url)('./vendor/shell-tokenizer.cjs');

// 逐段走實體路徑：out 是連結時，out/.. 是連結目標的上一層，不是目前目錄。
// 連結自己讀，不靠 realpath：指向「還不存在的檔」的連結，寫下去一樣會在外面建檔。
export function phys(p, cwd) {
  const todo = `${p.startsWith('/') ? '' : cwd}/${p}`.split('/').reverse();
  let cur = '/', hops = 0;
  while (todo.length) {
    const part = todo.pop();
    if (!part || part === '.') continue;
    if (part === '..') { cur = path.dirname(cur); continue; }
    const next = path.join(cur, part);
    let to = null;
    try { to = fs.readlinkSync(next); } catch { /* 不是連結或還不存在 */ }
    if (to === null) { cur = next; continue; }
    if (++hops > 40) return '/';   // 連結繞圈：當成在外面
    todo.push(...to.split('/').reverse());
    if (to.startsWith('/')) cur = '/';
  }
  try { return fs.realpathSync(cur); } catch { return cur; }
}

const set = (s) => new Set(s.split(' '));
const RESERVED = set('if then elif else do while until ! { } fi done esac time coproc - noglob nocorrect nohup exec builtin command rtk');
const REFUSE = set('chdir popd source . alias unalias setopt unsetopt shopt emulate enable autoload zmodload hash');   // 會改變後面指令的意思
const SHELL = /^(?:ba|z|da|k)?sh$/;
const INTERP = /^(?:python[\d.]*|node|deno|bun|perl|ruby|php|osascript|[gmn]?awk)$/;
const READERS = set('cat ls grep egrep fgrep rg ag head tail wc file stat git find fd echo printf test [ [[ diff tree du sort uniq cut jq for case select');
const COPY = set('cp mv install rsync ditto ln');
const MUTATE = set('rm unlink rmdir tee truncate touch mkdir chmod chown chflags');
const CODE_ESCAPES = /\bchdir\b|\bexpanduser\b|\.home\(|\bhomedir\b|\bcwd\s*=|\bsymlink(?:Sync|_to)?\s*\(|\bimport\b[^\n]*\bsymlink\b|\blink(?:Sync|_to)?\(|(?<![\w*])\.git(?![\w-])|['"/]\.\.(?=['"/])/i;
const READ_ONLY = /\bopen\(\s*(['"])[^'"\n]+\1\s*(?:,\s*(?:mode\s*=\s*)?(['"])rb?\2\s*)?(?:,\s*encoding\s*=\s*(['"])[\w-]+\3\s*)?\)|\breadFileSync\(\s*(['"])[^'"\n]+\4/g;
const GLOB = /[*?[\]]/;
const BRACE = /\{[^}]*(?:,|\.\.)/;

// 只留 shell 語法：引號內容換成 q，去掉註解與 heredoc 內文。由左到右一次掃完，引號裡的 <<E 或 # 不會被當真。
const TEXT = /'[^']*'|"(?:\\[\s\S]|[^"\\])*"|\\[\s\S]|(^|[\s;&|])#[^\n]*|(?<!<)<<-?[ \t]*(['"]?)(\w+)\2(?=[\s;&|<>)])([^\n]*)\n(?:[\s\S]*?\n)??\t*\3(?=\n|$)/g;
const skeleton = (s) => s.replace(TEXT, (m, pre, _q, tag, rest) => (tag !== undefined ? rest : m.startsWith('<<') || pre !== undefined ? pre : 'q'));

export function staysInside(command, startCwd, allowed, root) {
  // 每個 cd 都可能成功、失敗或只在 subshell 生效，所以保留所有可能的目前目錄，目標要全部合格
  const cwds = new Set([startCwd]);
  const chained = !/[;\n|(){}!]|(?<!&)&(?!&)/.test(skeleton(command).trim());   // 整條只用 && 串起來：cd 失敗就不會往下跑
  const repeats = /\b(?:for|while|until|function)\b|\(\s*\)/.test(command);   // 重複執行的 cd .. 會一直往上

  // {v, bare}：v 是還原後的字面值，bare 只含沒加引號的部分；有變數或 $( ) 就是 null
  const text = (w) => {
    if (!w || w.array || w.parts.some((p) => p.k !== 'lit')) return null;
    return { v: w.parts.map((p) => p.v).join(''), bare: w.parts.map((p) => (p.q ? '' : p.v)).join(''), tilde: !w.parts[0]?.q && w.parts[0]?.v.startsWith('~') };
  };
  const expand = (t) => {
    if (!t || !t.v || BRACE.test(t.bare)) return null;
    if (!t.tilde) return t.v;
    return t.v === '~' || t.v.startsWith('~/') ? os.homedir() + t.v.slice(1) : null;
  };
  const isGit = (p) => `${root}.git`.toLowerCase() === p.toLowerCase();
  const inside = (p, cwd) => { const a = phys(p, cwd); return !isGit(a) && allowed(p, cwd) && allowed(a, cwd); };
  function target(t, atRoot = false) {
    const p = expand(t);
    if (p === null) return false;
    return [...cwds].every((cwd) => {
      if (atRoot && phys(p, cwd) + path.sep === root) return true;
      if (!GLOB.test(t.bare)) return inside(p, cwd);
      // 萬用字元只收在最後一段、開頭不能對到 .git，而且該目錄裡沒有通往外面的連結
      const dir = path.dirname(p), last = path.basename(p);
      if (GLOB.test(dir) || !/^[\w*]/.test(last) || !inside(path.join(dir, 'x'), cwd)) return false;
      try { return fs.readdirSync(phys(dir, cwd), { withFileTypes: true }).every((e) => !e.isSymbolicLink() || inside(path.join(dir, e.name), cwd)); } catch { return true; }
    });
  }

  function changeDir(args, certain) {
    const p = args.length === 1 ? expand(args[0]) : null;
    if (p === null || /^[-+]/.test(p) || GLOB.test(args[0].bare) || (repeats && p.split('/').includes('..'))) return false;
    const from = [...cwds];
    if (certain) cwds.clear();
    for (const cwd of from) {
      if (!inside(`${p}/x`, cwd)) return false;
      cwds.add(path.resolve(cwd, p)); cwds.add(phys(p, cwd));
    }
    return cwds.size <= 64;
  }

  // 搬或複製的來源若是連結、或目錄裡有通往外面的連結，新位置還看不到它，只能先看來源
  function hidesLink(p) {
    const todo = [p];
    for (let n = 0; todo.length; n++) {
      if (n > 5000) return true;
      const cur = todo.pop();
      let st; try { st = fs.lstatSync(cur); } catch { continue; }
      if (st.isSymbolicLink() && !allowed(phys(cur, '/'), '/')) return true;
      if (st.isDirectory()) todo.push(...fs.readdirSync(cur).map((f) => path.join(cur, f)));
    }
    return false;
  }

  // 萬用字元只看它會對到的項目；* 與 ? 以外的樣式不解析，整個目錄都看
  function sources(t, p, cwd) {
    if (!GLOB.test(t.bare)) return [path.resolve(cwd, p)];
    const dir = path.resolve(cwd, path.dirname(p)), last = path.basename(p);
    const re = /[[\]\\]/.test(last) ? /^/ : new RegExp(`^${last.replace(/[.+^${}()|]/g, '\\$&').replace(/\*/g, '.*').replace(/\?/g, '.')}$`, 'is');
    try { return fs.readdirSync(dir).filter((f) => re.test(f)).map((f) => path.join(dir, f)); } catch { return []; }
  }

  function copy(name, args) {
    const flags = args.filter((t) => t?.v.startsWith('-')).map((t) => t.v);
    if (flags.some((f) => /^-[a-zA-Z]*t|^--(?:target|del)/.test(f) && !/^--times/.test(f) && !(name === 'rsync' && !f.startsWith('--')))) return false;
    const ops = args.filter((t) => !t?.v.startsWith('-'));
    if (ops.length < 2) return false;
    const dst = ops.pop();
    if (!target(dst, true)) return false;
    const to = expand(dst);
    return ops.every((t) => {
      const p = expand(t);
      if (p === null || (name === 'ln' && p.split('/').includes('..'))) return false;
      if ((name === 'mv' || name === 'ln') && !target(t)) return false;
      if ([...cwds].some((cwd) => sources(t, p, cwd).some(hidesLink))) return false;
      if (GLOB.test(t.bare)) return !GLOB.test(path.dirname(p)) && /^[\w*]/.test(path.basename(p));
      return [...cwds].every((cwd) => inside(path.join(to, path.basename(p)), cwd) || path.basename(p) === '.') && [...cwds].every((cwd) => !fs.existsSync(path.join(phys(p, cwd), '.git')));
    });
  }

  function find(args) {
    const act = args.findIndex((t) => t && /^-(?:delete|exec|execdir|ok|okdir|fprint\w*|fls)$/.test(t.v));
    if (act < 0) return true;
    if (/^-(?:exec|ok)/.test(args[act].v) && READERS.has(path.basename(args[act + 1]?.v ?? ''))) return true;
    const from = args.slice(0, args.findIndex((t) => !t || /^[-(!]/.test(t.v)));
    return from.length > 0 && from.every((t) => target(t));   // 從 worktree 根目錄找會碰到 .git
  }

  function simple(cmd, depth) {
    const bodies = cmd.redirs.filter((r) => r.op.startsWith('<<')).map((r) => r.body ?? r.word);
    for (const w of [...cmd.words, ...cmd.words.flatMap((x) => x.array ?? []), ...cmd.redirs.map((r) => r.word), ...bodies]) {
      for (const p of w?.parts ?? []) if (p.k === 'sub' && !script(p.src, depth + 1)) return false;
    }
    for (const r of cmd.redirs) {
      if (!r.op.includes('>')) continue;
      const t = text(r.word);
      if (!t) return false;
      if (r.op === '>&' && /^(?:\d+|-)$/.test(t.v)) continue;
      if (t.v !== '/dev/null' && (t.bare.startsWith('!') || !target(t))) return false;
    }
    let words = cmd.words;
    for (;;) {
      const t = text(words[0]);
      if (words.length && !t && !/^\w+\+?=/.test(words[0].parts[0]?.v ?? '')) return false;   // 指令名是變數
      const v = t?.v ?? words[0]?.parts[0]?.v;
      if (v === undefined) return true;
      if (/^\w+\+?=/.test(v)) { if (/^(?:HOME|CDPATH|OLDPWD|PWD)\+?=/.test(v)) return false; words = words.slice(1); continue; }
      if (v === 'function') { words = words.slice(2); continue; }
      if (v === 'command' && /^-[vV]$/.test(text(words[1])?.v ?? '')) return true;
      if (v === 'env' || v === 'sudo') { words = words.slice(1); if (/^-(?!i$)/.test(text(words[0])?.v ?? '')) return false; if (text(words[0])?.v === '-i') words = words.slice(1); continue; }
      if (/^g?timeout$/.test(v)) { words = words.slice(1); while (/^-|^[\d.]+[smhd]?$/.test(text(words[0])?.v ?? '')) words = words.slice(1); continue; }
      if (!RESERVED.has(v)) break;
      words = words.slice(1);
    }
    const head = text(words[0]);
    if (GLOB.test(head.bare.replace(/^\[\[?$/, '')) || BRACE.test(head.bare) || head.tilde && /^~[^/]*$/.test(head.v)) return false;
    const name = path.basename(head.v);
    const args = words.slice(1).map(text);
    if (REFUSE.has(name) || name === '..' || head.v.endsWith('/')) return false;
    if (/^(?:export|declare|typeset|local|readonly)$/.test(name)) return !words.slice(1).some((w) => /^(?:HOME|CDPATH|OLDPWD|PWD)\b/.test(w.parts[0]?.v ?? ''));
    if (name === 'set') return args.every((t) => t && /^(?:[-+][euxvo]+|pipefail|errexit|nounset|xtrace)$/.test(t.v));
    if (name === 'cd' || name === 'pushd') return changeDir(args, chained && depth === 0 && words === cmd.words && name === 'cd');
    if (name === 'eval') return args.every(Boolean) && script(args.map((t) => t.v).join(' '), depth + 1);
    if (name === 'trap') return !args.length || (!!args[0] && script(args[0].v, depth + 1));
    if (name === 'xargs') { const sub = args.find((t) => t && !/^-|^\d+$/.test(t.v)); return !sub || READERS.has(path.basename(sub.v)); }
    if (SHELL.test(name) || INTERP.test(name)) {
      const code = bodies.map((b) => (b.parts.every((p) => p.k === 'lit') ? b.parts.map((p) => p.v).join('') : null));
      const c = args.findIndex((t) => t && (SHELL.test(name) ? /^-[a-z]*c$/ : /^-\w*[ceE]$|^--(?:eval|print)$/).test(t.v));
      if (c >= 0) code.push(args[c + 1]?.v ?? null);
      const file = args.some((t) => !t || !t.v.startsWith('-') || t.v === '-m');
      if (cmd.piped && !code.length && !file) return false;   // 程式從管線來，看不到
      if (code.includes(null)) return false;
      if (SHELL.test(name)) return code.every((s) => script(s, depth + 1));
      if (/awk$/.test(name)) code.push(...args.map((t) => t?.v ?? ''));
      if (/awk$/.test(name) && args.some((t) => t && /^-(?![Fvfe]|-?$)/.test(t.v))) return false;   // gawk 的 --profile、-d、-o、-i inplace 會寫檔
      if (/awk$/.test(name) && !code.some((s) => /[|>]|\bsystem\b|\bgetline\b|\binplace\b/.test(s))) return true;   // 純比對，不會寫檔
      if (code.some((s) => CODE_ESCAPES.test(s))) return false;
      // 程式碼裡的相對路徑字串，從任何一個可能的目前目錄看都不能通到外面
      const paths = code.flatMap((s) => [...s.replace(READ_ONLY, ' ').matchAll(/(['"])([^'"\s/~][^'"\s]*)\1/g)].map((m) => m[2]));
      if (paths.some((x) => !/^\.\/?$/.test(x) && [...cwds].some((cwd) => !inside(x, cwd)))) return false;
      if (!/^(?:perl|ruby)$/.test(name) || !args.some((t) => t && /^-\w*i/.test(t.v))) return true;
      return args.filter((t, i) => i !== c + 1 && !t?.v.startsWith('-')).every((t) => target(t));
    }
    if (COPY.has(name)) return copy(name, args);
    if (MUTATE.has(name)) return args.filter((t) => !t || !t.v.startsWith('-')).every((t) => target(t));
    if (/^g?sed$/.test(name) && args.some((t) => t && /^(?:-[a-zA-Z]*i|--in-place)/.test(t.v))) {
      const files = args.filter((t) => !t || (t.v && !t.v.startsWith('-')));
      return files.length > 1 && files.slice(args.some((t) => t?.v === '-e') ? 0 : 1).every((t) => target(t));
    }
    if (name === 'find') return find(args);
    if (name === 'dd') return args.every((t) => t && (!t.v.startsWith('of=') || target({ v: t.v.slice(3), bare: '', tilde: false })));
    // 其他指令不知道會不會寫（curl -o 之類）：只要參數指到 .git 指標檔就攔
    return READERS.has(name) || args.every((t) => !t || [t.v, t.v.replace(/^--?[\w-]+=/, '')].every((p) => !p || [...cwds].every((cwd) => !isGit(phys(p, cwd)))));
  }

  function script(src, depth = 0) {
    if (depth > 5 || /[^\s;&|({!$<>=]\((?!\s*\))/.test(skeleton(src))) return false;   // zsh 的 *(D)、.git(N)，解析器不認得
    return parseCommands(src).every((it) => it.type !== 'cmd' || simple(it, depth));
  }
  try { return script(command); } catch { return false; }
}
