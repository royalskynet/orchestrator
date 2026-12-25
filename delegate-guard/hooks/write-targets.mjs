// 從指令結構讀出「真正寫到哪裡」，分開來源與目的地。看不出來一律回 null，由呼叫端照舊保守判斷。
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createRequire } from 'node:module';
import { nestedScripts } from './nested-shell.mjs';
const { parseCommands } = createRequire(import.meta.url)('./vendor/shell-tokenizer.cjs');

// 來源是連結或含連結時，複製出來的新連結可能通到別處，不能只看目的地
function holdsLink(p) {
  const todo = [p];
  for (let n = 0; todo.length; n++) {
    if (n > 5000) return true;
    const cur = todo.pop();
    let st; try { st = fs.lstatSync(cur); } catch { continue; }
    if (st.isSymbolicLink()) return true;
    if (st.isDirectory()) try { todo.push(...fs.readdirSync(cur).map((f) => path.join(cur, f))); } catch { return true; }
  }
  return false;
}

const full = (v, cwd) => path.resolve(cwd || '/', v.startsWith('~/') ? path.join(os.homedir(), v.slice(2)) : v);
const isDir = (p) => { try { return fs.statSync(p).isDirectory(); } catch { return false; } };
// sed 程式去掉 s/…/…/、y/…/…/ 的樣式與替換文字後還有 w，就可能寫別的檔
const sedWrites = (prog) => /w/.test((prog ?? 'w').replace(/^([sy])(.)(?:\\.|(?!\2).)*\2(?:\\.|(?!\2).)*\2/, ''));

// 單一指令 sed -i／cp／install／tee 的寫入目的地；其他指令、變數、認不得的選項都回 null
export function literalWrites(seg, cwd) {
  const items = parseCommands(seg);
  if (items.length !== 1 || items[0].type !== 'cmd') return null;
  let words = items[0].words;
  if (words.some((w) => w.array || w.parts.some((p) => p.k !== 'lit'))) return null;
  words = words.map((w) => ({ v: w.parts.map((p) => p.v).join(''), bare: w.parts.map((p) => (p.q ? '' : p.v)).join('') }));
  while (words[0]?.v === 'rtk') words.shift();
  const name = words[0]?.v;
  if (!/^(?:sed|cp|install|tee)$/.test(name ?? '')) return null;
  const flags = [], rest = [];
  let e = false, ended = false;
  for (let i = 1; i < words.length; i++) {
    const w = words[i];
    if (w.v === '') continue;                               // BSD sed 的 -i ''
    if (ended || !w.v.startsWith('-')) { rest.push(w); continue; }
    if (w.v === '--') { ended = true; continue; }
    if (name === 'sed' && w.v === '-e') { e = true; flags.push(w.v); if (sedWrites(words[++i]?.v)) return null; continue; }
    if (name === 'install' && /^-[mog]$/.test(w.v)) { i++; continue; }
    flags.push(w.v);
  }
  const ok = { sed: /^-(?:[nEr]*i(?:\.\w+)?|[nEr]+|e)$/, cp: /^-[rRafpvinX]+$/, install: /^-[pvbCc]+$/, tee: /^-a$/ }[name];
  if (!flags.every((f) => ok.test(f))) return null;
  let to;
  if (name === 'tee') to = rest;
  else if (name === 'sed') {
    if (!flags.some((f) => /i/.test(f))) return null;
    if (!e && sedWrites(rest.shift()?.v)) return null;
    to = rest;
  } else {
    if (rest.length < 2) return null;
    const last = rest.pop();
    to = [last];
    if (rest.some((w) => /[*?[{~]/.test(w.bare.replace(/^~\//, '')) || holdsLink(full(w.v, cwd)))) return null;
    // 目的地是既有目錄：實際寫的是裡面的同名檔，那裡可能是通到別處的連結
    const dir = full(last.v, cwd);
    if (isDir(dir)) {
      if (rest.some((w) => isDir(full(w.v, cwd)) || (flags.some((f) => /[rRa]/.test(f)) && !fs.existsSync(full(w.v, cwd)))) && holdsLink(dir)) return null;   // 整個目錄複製，逐檔對不出來
      to = rest.map((w) => ({ v: path.join(dir, path.basename(full(w.v, cwd))), bare: last.bare }));
    } else if (/\/$/.test(last.v) || rest.length > 1) return null;
  }
  if (!to.length || to.some((w) => /[*?[{]/.test(w.bare))) return null;
  return to.map((w) => w.v);
}

// Python 常見寫法：p = '路徑' 之後 open(p)。p 只指派一次、其餘都只出現在 open(p…) 時，把路徑代回去
export function inlinePyPaths(src) {
  let out = src;
  for (const m of src.matchAll(/^([A-Za-z_]\w*)\s*=\s*(?:(['"])([^'"\n\\{}$`]+)\2|os\.path\.expanduser\(\s*(['"])([^'"\n\\{}$`]+)\4\s*\))[ \t]*$/gm)) {
    const [line, v] = m;
    const uses = src.match(new RegExp(`(?<![\\w.])${v}(?!\\w)`, 'g')).length;
    const opens = src.match(new RegExp(`(?<![\\w.])open\\(\\s*${v}(?=\\s*[,)])`, 'g'))?.length ?? 0;
    if (opens === 0 || uses !== opens + 1) continue;
    out = out.replace(line, '').replace(new RegExp(`(?<![\\w.])open\\(\\s*${v}(?=\\s*[,)])`, 'g'), () => `open('${m[3] ?? m[5]}'`);
  }
  return out;
}

// 確定寫到哪裡的目的地（絕對路徑＋當時所在目錄）。只收看得出來的：字面路徑，或 cd 到字面目錄之後的相對路徑；
// 變數只認同一條指令裡的字面賦值；萬用字元、看不懂的指令都不列。給「看不出來就放行」的情況用，不能拿來證明指令安全。
const PRE = /^(?:if|then|elif|else|do|while|until|!|\{|time|exec|builtin|command|nohup|rtk|\w+\+?=[\s\S]*)$/;
const CODE_DST = /(?:(?<![\w.])open\(\s*(['"])([^'"\n\\{}$`]+)\1\s*,\s*(?:mode\s*=\s*)?['"](?:[wax]|r[bt]*\+)|(?:writeFileSync|appendFileSync)\(\s*(['"])([^'"\n\\{}$`]+)\3|Path\(\s*(['"])([^'"\n\\{}$`]+)\5\s*\)\.write_)/g;
const word = (w, vars) => {
  if (!w || w.array || !w.parts.length) return null;
  let s = '';
  for (const p of w.parts) {
    const v = p.k === 'lit' ? (p.q || !/[*?[{]/.test(p.v) ? p.v : null) : p.k === 'var' && !p.op ? vars.get(p.name) : null;
    if (v === null || v === undefined) return null;
    s += v;
  }
  return s;
};
// NAME=值：記住看得出來的值；看不出來的（$(mktemp -d) 等）忘掉舊值
function remember(it, vars) {
  for (const w of it.words) {
    const first = w.parts[0];
    const m = first?.k === 'lit' && !first.q ? /^(\w+)=([\s\S]*)$/.exec(first.v) : null;
    if (!m) { if (/^(?:export|local|readonly|then|do|else|\{)$/.test(word(w, vars) ?? '')) continue; return; }
    const v = w.array ? null : word({ parts: [{ ...first, v: m[2] }, ...w.parts.slice(1)] }, vars);
    if (v === null) vars.delete(m[1]); else vars.set(m[1], /^~\//.test(v) ? full(v, '/') : v);
  }
}
// Python 的 open(變數, 'w')：取它前面最後一次字面指定
function pyVarWrites(code) {
  const sets = [...code.matchAll(/(?:^|[;\n])[ \t]*(\w+)[ \t]*=[ \t]*(?:os\.path\.expanduser\(\s*)?(['"])([^'"\n\\{}$`]+)\2\s*\)?[ \t]*(?=[;\n#]|$)/g)];
  return [...code.matchAll(/(?<![\w.])open\(\s*(\w+)\s*,\s*(?:mode\s*=\s*)?['"](?:[wax]|r[bt]*\+)/g)].map((m) => sets.filter((x) => x[1] === m[1] && x.index < m.index).at(-1)?.[3]).filter(Boolean);
}
export function knownWrites(src, cwd) {
  const out = [], vars = new Map([['HOME', os.homedir()], ['PWD', cwd || '/']]);
  const walk = (text, start) => {
    let dir = start, moved = false, ran = false, late = false;   // late：先跑過別的指令才換目錄
    const add = (v) => { if (v && v !== '-' && !v.startsWith('/dev/') && (dir !== null || /^(?:\/|~\/)/.test(v))) out.push({ p: full(v, dir ?? '/'), dir: dir ?? '/' }); };
    for (const it of parseCommands(text)) {
      if (it.type !== 'cmd') { if (it.type === 'close' && moved) dir = null; continue; }   // ( ) 結束後回到哪裡不追
      for (const r of it.redirs) if (r.op.includes('>') && !(r.op === '>&' && /^(?:\d+|-)$/.test(word(r.word, vars) ?? ''))) add(word(r.word, vars));
      remember(it, vars);
      let args = it.words.map((w) => word(w, vars));
      while (args.length && args[0] !== null && PRE.test(args[0])) args = args.slice(1);
      if (/^(?:for|read|select)$/.test(args[0] ?? '')) for (const x of args.slice(1)) vars.delete(x);   // 迴圈變數每輪不同
      const name = path.basename(args[0] ?? ''), all = args.slice(1), rest = all.filter((x) => !x?.startsWith('-') && x !== '');
      if (/^(?:cd|pushd|popd)$/.test(name)) {
        const to = rest[0];
        moved = true;
        if (ran) late = true;
        vars.delete('PWD');
        dir = name === 'popd' || !to || (dir === null && !/^(?:\/|~\/)/.test(to)) ? null : full(to, dir ?? '/');
      } else if (/^(?:tee|rm|touch|truncate)$/.test(name) && !all.some((x) => /^-[tr]$/.test(x ?? '') && name === 'touch') || (name === 'perl' && all.some((x) => /^-\w*i/.test(x ?? '')))) rest.forEach(add);
      else if (name === 'sed' && all.some((x) => /^-(?:[nEr]*i|-in-place)/.test(x ?? ''))) (all.includes('-e') ? rest.filter((x, i) => all[all.indexOf(x) - 1] !== '-e') : rest.slice(1)).forEach(add);
      else if (name === 'chmod') rest.slice(1).forEach(add);
      else if (/^(?:cp|mv|install|ln)$/.test(name)) {
        const t = all.findIndex((x) => /^(?:-t|--target-directory)$/.test(x ?? '')), eq = all.map((x) => /^--target-directory=(.+)$/.exec(x ?? '')?.[1]).find(Boolean);
        if (name === 'mv') rest.slice(0, t >= 0 || eq ? undefined : -1).filter((x, i) => t < 0 || x !== all[t + 1]).forEach(add);   // 搬走等於刪掉來源
        const to = eq ?? (t >= 0 ? all[t + 1] : all.includes('-d') ? (rest.forEach(add), null) : rest.length > 1 ? rest.at(-1) : null);
        // 目的地是目錄時，實際寫的是裡面的同名檔
        if (to && dir !== null && isDir(full(to, dir))) rest.filter((x) => x && x !== to).forEach((x) => add(path.join(to, path.basename(x))));
        else add(to);
      }
      if (name && !/^(?:cd|pushd|popd)$/.test(name)) ran = true;
      if (/^(?:python[\d.]*|node|bun)$/.test(name)) for (const code of [...it.redirs.map((r) => word(r.body, vars)), ...all]) {
        const own = /\bchdir\(/.test(code ?? '') ? (v) => { if (/^(?:\/|~\/)/.test(v)) add(v); } : add;   // 程式自己換了目錄，相對路徑就看不出來
        for (const m of (code ?? '').matchAll(CODE_DST)) own(m[2] ?? m[4] ?? m[6]);
        pyVarWrites(code ?? '').forEach(own);
      }
    }
    return late ? null : dir;   // 開頭就換好目錄，內層 shell 的所在目錄才確定
  };
  const inner = walk(src, cwd || '/');
  for (const s of nestedScripts(src)) walk(s, inner);
  return out;
}
export const inRepo = (p) => { for (let d = p; ; d = path.dirname(d)) { if (fs.existsSync(path.join(d, '.git'))) return true; if (d === path.dirname(d)) return false; } };
