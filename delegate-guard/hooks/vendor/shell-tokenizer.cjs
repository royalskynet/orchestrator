#!/usr/bin/env node
/* vendored 引號感知 tokenizer（工單 v2.1 V1，POSIX §2.2 精神）
 *
 * tokenize(cmd) → [{text, quoted, opaque, pos}]
 *
 * 規則（照 POSIX shell quoting）：
 *  - 單引號 '' 內全字面（不做任何展開），記 quoted=true
 *  - 雙引號 "" 內不是 command-subst，記 quoted=true
 *  - 引號可在 token 中間開始（--grep="X"）
 *  - 引號內空白不當 token 邊界（"a b" 是單一 quoted token）
 *  - $() / <() / 反引號 / 未閉合引號 → 整段 opaque
 *  - 反斜線 escape 下一個字元（連同 escape 目標併入同一 token）
 *  - operator（| & ; < > ( ) 空白）當 token 邊界；'|' 等保留為獨立 token
 *
 * 誤差方向刻意恆為「多攔」：opaque 代表「無法語意化」，呼叫端要保守
 * （整串比對）。quoted 代表「確認是字面值」，呼叫端可安全排除於 regex。
 */
'use strict';

function tokenize(cmd) {
  const s = String(cmd || '');
  const out = [];
  let i = 0;
  const n = s.length;
  let cur = '';
  let curQuoted = false;
  let quoteChar = '';          // 目前開啟的引號種類：' 或 "
  let curOpaque = false;
  let curPos = 0;
  let started = false;

  function pushToken(text, quoted, opaque, pos) {
    out.push({ text, quoted, opaque, pos });
  }

  function flushToken() {
    if (!started) return;
    const opaque = curOpaque;
    const quoted = curQuoted && !opaque;
    pushToken(cur, quoted, opaque, curPos);
    cur = '';
    curQuoted = false;
    quoteChar = '';
    curOpaque = false;
    started = false;
  }

  function isOp(ch) { return /\s/.test(ch) || '|&;<>()'.includes(ch); }

  while (i < n) {
    const ch = s[i];

    if (curOpaque) {
      // 在 opaque 區段內：$() 與 <() 以 ) 結束，反引號以 ` 結束
      const close = (cur.startsWith('`') && ch === '`') || (cur.startsWith('$(') && ch === ')') || (cur.startsWith('<(') && ch === ')');
      cur += ch;
      i++;
      if (close) { pushToken(cur, false, true, curPos); cur = ''; curOpaque = false; started = false; }
      continue;
    }

    if (ch === '$' && s[i + 1] === '(') { flushToken(); cur = '$('; curOpaque = true; curPos = i; started = true; i += 2; continue; }
    if (ch === '<' && s[i + 1] === '(') { flushToken(); cur = '<('; curOpaque = true; curPos = i; started = true; i += 2; continue; }
    if (ch === '`') { flushToken(); cur = '`'; curOpaque = true; curPos = i; started = true; i++; continue; }

    if (ch === "'" || ch === '"') {
      if (curQuoted) {
        if (quoteChar === ch) {        // 閉合
          cur += ch; i++;
          pushToken(cur, true, false, curPos); cur = ''; curQuoted = false; quoteChar = ''; started = false; continue;
        }
        cur += ch; i++; continue;      // 引號內另一種引號，字面累積
      }
      // 開引號（token 中間也允許；POSIX --key="X"）
      if (!started) { curPos = i; started = true; }
      cur += ch; curQuoted = true; quoteChar = ch; i++; continue;
    }
    if (ch === '\\') {
      if (i + 1 < n) { const nx = s[i + 1]; cur += ch + nx; if (!started) { curPos = i; started = true; } i += 2; continue; }
      cur += ch; if (!started) { curPos = i; started = true; } i++; continue;
    }
    if (isOp(ch)) {
      // 引號內空白/運算符：併入當前 quoted token（不當邊界）
      if (curQuoted && !curOpaque) { cur += ch; i++; continue; }
      flushToken();
      // operator 保留為獨立 token（含 '|'）；空白不產 token
      if (!/\s/.test(ch)) { pushToken(ch, false, false, i); }
      i++;
      continue;
    }
    if (!started) { curPos = i; started = true; }
    cur += ch;
    i++;
  }
  if (curQuoted) {
    out.push({ text: cur, quoted: false, opaque: true, pos: curPos });
  } else {
    flushToken();
  }
  return out;
}
/* parseCommands(src) → 指令結構（供 protected-zones.js 判斷「哪個指令、對哪個目標」）
 *
 * tokenize() 是扁平 token，沒有指令邊界（換行、heredoc、註解、cd 範圍都看不出來），
 * 所以另外給一支保留結構的解析；tokenize() 行為不變。
 *
 * 回傳依序的項目：
 *   {type:'cmd', words:[Word], redirs:[{op, word, body}], piped}   piped＝前一個是 |
 *   {type:'open'} / {type:'close'}                                 subshell 邊界
 * Word = {parts:[{k:'lit',v,q} | {k:'var',name,op,q} | {k:'sub',src,q}], array?:[Word]}
 * 解析不了的語法不丟例外，盡量往下走。
 */
function parseCommands(src) {
  const s = String(src || '').replace(/\\\r?\n/g, '');
  const n = s.length;
  const items = [];
  let i = 0;
  let cmd = null, word = null, piped = false, pendingRedir = null, heredocs = [];

  const newCmd = () => { if (!cmd) { cmd = { type: 'cmd', words: [], redirs: [], piped }; piped = false; } return cmd; };
  const newWord = () => { if (!word) word = { parts: [] }; return word; };
  const lit = (v, q) => {
    const ps = newWord().parts, last = ps[ps.length - 1];
    if (last && last.k === 'lit' && last.q === q) last.v += v; else ps.push({ k: 'lit', v, q });
  };
  function endWord() {
    if (!word) return;
    newCmd();
    if (pendingRedir) {
      pendingRedir.word = word;
      if (pendingRedir.op === '<<' || pendingRedir.op === '<<-') heredocs.push(pendingRedir);
      pendingRedir = null;
    } else cmd.words.push(word);
    word = null;
  }
  function endCmd() {
    endWord(); pendingRedir = null;
    if (cmd && (cmd.words.length || cmd.redirs.length)) items.push(cmd);
    cmd = null;
  }
  // 從 at（開括號之後）找對應的 close，跳過引號；回傳 close 的位置（找不到＝n）
  function match(str, at, open, close) {
    let depth = 1, j = at;
    while (j < str.length) {
      const c = str[j];
      if (c === '\\') { j += 2; continue; }
      if (c === "'") { const e = str.indexOf("'", j + 1); j = e < 0 ? str.length : e + 1; continue; }
      if (c === '"') { j++; while (j < str.length && str[j] !== '"') { if (str[j] === '\\') j++; j++; } j++; continue; }
      if (c === open) depth++;
      else if (c === close && --depth === 0) return j;
      j++;
    }
    return str.length;
  }
  // 解析 str[j]==='$' 或反引號；回傳 [part|null, 下一個位置]
  function dollar(str, j, q) {
    if (str[j] === '`') {
      let e = j + 1; while (e < str.length && str[e] !== '`') { if (str[e] === '\\') e++; e++; }
      return [{ k: 'sub', src: str.slice(j + 1, e).replace(/\\([`$\\])/g, '$1'), q }, e + 1];
    }
    const nx = str[j + 1];
    if (nx === '(' && str[j + 2] === '(') { const e = match(str, j + 2, '(', ')'); return [{ k: 'var', name: '((', op: '', q }, e + 1]; }
    if (nx === '(') { const e = match(str, j + 2, '(', ')'); return [{ k: 'sub', src: str.slice(j + 2, e), q }, e + 1]; }
    if (nx === '{') {
      const e = match(str, j + 2, '{', '}');
      const m = str.slice(j + 2, e).match(/^([#!]?)([A-Za-z_]\w*|\d+|[@*#?$!-])(\[[^\]]*\])?([\s\S]*)$/);
      return [m ? { k: 'var', name: m[2], op: m[1] ? m[1] : m[4], q } : { k: 'var', name: '((', op: '', q }, e + 1];
    }
    const m = str.slice(j + 1).match(/^([A-Za-z_]\w*|\d|[@*#?$!-])/);
    if (m) return [{ k: 'var', name: m[1], op: '', q }, j + 1 + m[1].length];
    return [null, j + 1];
  }
  // 雙引號（或未加引號 heredoc）內文 → parts
  function dq(str, isHeredoc) {
    const parts = []; let buf = '', j = 0;
    const flush = () => { if (buf) { parts.push({ k: 'lit', v: buf, q: true }); buf = ''; } };
    while (j < str.length) {
      const c = str[j];
      if (c === '\\' && j + 1 < str.length && (isHeredoc ? '$`\\' : '$`"\\').includes(str[j + 1])) { buf += str[j + 1]; j += 2; continue; }
      if (c === '$' || c === '`') {
        const [p, e] = dollar(str, j, true);
        if (p) { flush(); parts.push(p); } else buf += c;
        j = e; continue;
      }
      buf += c; j++;
    }
    flush();
    return parts;
  }
  function readHeredocs() {
    for (const r of heredocs) {
      const tag = r.word.parts.map(p => p.v || '').join('');
      const quoted = r.word.parts.some(p => p.q);
      const lines = [];
      while (i < n) {
        let e = s.indexOf('\n', i); if (e < 0) e = n;
        const line = s.slice(i, e); i = Math.min(e + 1, n);
        if ((r.op === '<<-' ? line.replace(/^\t+/, '') : line) === tag) break;
        lines.push(line);
      }
      const text = lines.join('\n');
      r.body = { parts: quoted ? [{ k: 'lit', v: text, q: true }] : dq(text, true) };
    }
    heredocs = [];
  }

  while (i < n) {
    const c = s[i];
    if (c === '\n') { endCmd(); i++; readHeredocs(); continue; }
    if (/\s/.test(c)) { endWord(); i++; continue; }
    if (c === '#' && !word) { while (i < n && s[i] !== '\n') i++; continue; }
    if (c === '\\') { if (i + 1 < n) lit(s[i + 1], true); i += 2; continue; }
    if (c === "'") { let e = s.indexOf("'", i + 1); if (e < 0) e = n; lit(s.slice(i + 1, e), true); i = e + 1; continue; }
    if (c === '"') {
      let e = i + 1;
      while (e < n && s[e] !== '"') {
        if (s[e] === '\\') { e += 2; continue; }
        if (s[e] === '$' && s[e + 1] === '(') { e = match(s, e + 2, '(', ')') + 1; continue; }
        e++;
      }
      const parts = dq(s.slice(i + 1, e), false);
      newWord().parts.push(...(parts.length ? parts : [{ k: 'lit', v: '', q: true }]));
      i = e + 1; continue;
    }
    if (c === '$' && s[i + 1] === "'") {
      let e = i + 2; while (e < n && s[e] !== "'") { if (s[e] === '\\') e++; e++; }
      lit(s.slice(i + 2, e).replace(/\\(?:x([0-9a-fA-F]{1,2})|u([0-9a-fA-F]{1,4})|([0-7]{1,3})|([\s\S]))/g,
        (_, h, u, o, x) => h || u ? String.fromCharCode(parseInt(h || u, 16)) : o ? String.fromCharCode(parseInt(o, 8))
          : ({ n: '\n', t: '\t', r: '\r' }[x] || x)), true);
      i = e + 1; continue;
    }
    if (c === '$' && s[i + 1] === '"') { i++; continue; }
    if (c === '$' || c === '`') {
      const [p, e] = dollar(s, i, false);
      if (p) newWord().parts.push(p); else lit('$', false);
      i = e; continue;
    }
    if ((c === '<' || c === '>') && s[i + 1] === '(') {
      const e = match(s, i + 2, '(', ')');
      newWord().parts.push({ k: 'sub', src: s.slice(i + 2, e), q: true, proc: true });
      i = e + 1; continue;
    }
    if (c === '<' || c === '>' || (c === '&' && s[i + 1] === '>')) {
      if (word && word.parts.length === 1 && !word.parts[0].q && /^\d+$/.test(word.parts[0].v || '')) word = null;   // 2>
      endWord(); newCmd();
      const op = s.slice(i).match(/^(?:&>>?|<<<|<<-|<<|<>|<&|>>|>\||>&|<|>)/)[0];
      i += op.length;
      pendingRedir = { op, word: null, body: null };
      cmd.redirs.push(pendingRedir);
      continue;
    }
    if (c === '|' || c === '&' || c === ';') {
      endCmd();
      piped = c === '|' && s[i + 1] !== '|';
      i++;
      if (s[i] === c || (c === '|' && s[i] === '&')) i++;
      continue;
    }
    if (c === '(') {
      const last = word && word.parts[word.parts.length - 1];
      if (last && last.k === 'lit' && !last.q && /=$/.test(last.v)) {            // A=(…)
        const e = match(s, i + 1, '(', ')');
        word.array = [];
        for (const it of parseCommands(s.slice(i + 1, e))) if (it.type === 'cmd') word.array.push(...it.words);
        i = e + 1; endWord(); continue;
      }
      if (word) { word = null; const e = s.indexOf(')', i); i = e < 0 ? n : e + 1; continue; }   // f() 定義
      endCmd(); items.push({ type: 'open' }); i++; continue;
    }
    if (c === ')') { endCmd(); items.push({ type: 'close' }); i++; continue; }
    lit(c, false); i++;
  }
  endCmd();
  return items;
}
module.exports = { tokenize, parseCommands };

// 直接執行時跑單元測試
if (require.main === module) {
  const eq = (name, got, want) => {
    const ok = JSON.stringify(got) === JSON.stringify(want);
    console.log(`${ok ? 'PASS' : 'FAIL'} ${name}`);
    if (!ok) {
      console.log('  got :', JSON.stringify(got));
      console.log('  want:', JSON.stringify(want));
      process.exitCode = 1;
    }
  };
  const shape = t => ({ t: t.text, q: t.quoted, o: t.opaque });

  // 1. 單引號內雙引號：整個是 quoted token
  eq('single-quote-contains-double',
    tokenize("grep '\\.env' file").map(shape),
    [{ t: 'grep', q: false, o: false }, { t: "'\\.env'", q: true, o: false }, { t: 'file', q: false, o: false }]);

  // 2. 雙引號內單引號：quoted token 含單引號
  eq('double-quote-contains-single',
    tokenize('echo "it\'s"').map(shape),
    [{ t: 'echo', q: false, o: false }, { t: '"it\'s"', q: true, o: false }]);

  // 3. escape 引號：反斜線轉義的引號不開啟引號區
  eq('escaped-quote',
    tokenize("echo it\\'s ok").map(shape),
    [{ t: 'echo', q: false, o: false }, { t: "it\\'s", q: false, o: false }, { t: 'ok', q: false, o: false }]);

  // 4. 未閉合引號 → opaque
  eq('unclosed-single-quote-opaque',
    tokenize("echo 'oops").map(shape),
    [{ t: 'echo', q: false, o: false }, { t: "'oops", q: false, o: true }]);

  // 5. $( ) 嵌套 → opaque
  eq('command-subst-opaque',
    tokenize('cat $(ls *.md)').map(shape),
    [{ t: 'cat', q: false, o: false }, { t: '$(ls *.md)', q: false, o: true }]);

  // 6. 賦值前綴：FOO=bar 是 unquoted token 之一
  eq('assignment-prefix',
    tokenize('FOO=bar ls').map(shape),
    [{ t: 'FOO=bar', q: false, o: false }, { t: 'ls', q: false, o: false }]);

  // 7. 管線/&& 分段（operator 保留為獨立 token，join 後分隔語意仍在）
  eq('pipeline-segments',
    tokenize('cat a && echo b | grep c').map(shape),
    [{ t: 'cat', q: false, o: false }, { t: 'a', q: false, o: false }, { t: '&', q: false, o: false },
     { t: '&', q: false, o: false }, { t: 'echo', q: false, o: false }, { t: 'b', q: false, o: false },
     { t: '|', q: false, o: false }, { t: 'grep', q: false, o: false }, { t: 'c', q: false, o: false }]);

  // 8. 空指令 → []
  eq('empty-command', tokenize(''), []);

  // 9. 中文引號內容：單引號包中文
  eq('chinese-quoted',
    tokenize("grep '中文內容' file").map(shape),
    [{ t: 'grep', q: false, o: false }, { t: "'中文內容'", q: true, o: false }, { t: 'file', q: false, o: false }]);

  // 10. 雙引號內變數展開仍是 quoted token（$HOME 在雙引號內展開，但仍標 quoted）
  eq('double-quote-var',
    tokenize('echo "$HOME"').map(shape),
    [{ t: 'echo', q: false, o: false }, { t: '"$HOME"', q: true, o: false }]);

  // 11. 反引號 → opaque
  eq('backtick-opaque',
    tokenize('cat `ls`').map(shape),
    [{ t: 'cat', q: false, o: false }, { t: '`ls`', q: false, o: true }]);

  // 12. 引號內 .env：unquoted join 不含引號內容
  eq('quoted-dot-env-unquoted-tokens',
    tokenize("grep -n '\\.env' guard.js | head -8").filter(t => !t.quoted && !t.opaque).map(t => t.text).join(' '),
    'grep -n guard.js | head -8');

  // 13. 多行（heredoc）→ newline 是 \s
  eq('newline-separates',
    tokenize('echo a\ncat b').map(shape),
    [{ t: 'echo', q: false, o: false }, { t: 'a', q: false, o: false }, { t: 'cat', q: false, o: false }, { t: 'b', q: false, o: false }]);

  // 14. token 中間雙引號（--key="V"）：整段 quoted，閉合後續正常
  eq('mid-token-quote',
    tokenize('git log --grep="DELETE FROM" --oneline -5').map(shape),
    [{ t: 'git', q: false, o: false }, { t: 'log', q: false, o: false },
     { t: '--grep="DELETE FROM"', q: true, o: false },
     { t: '--oneline', q: false, o: false }, { t: '-5', q: false, o: false }]);

  // 15. 引號內空白：整段 quoted（bash -c "git reset --hard"）
  eq('quoted-inner-space',
    tokenize('bash -c "git reset --hard"').map(shape),
    [{ t: 'bash', q: false, o: false }, { t: '-c', q: false, o: false },
     { t: '"git reset --hard"', q: true, o: false }]);

  console.log(process.exitCode ? 'UNIT FAIL' : 'UNIT ALL PASS');
}