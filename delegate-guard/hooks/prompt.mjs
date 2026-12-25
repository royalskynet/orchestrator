#!/usr/bin/env node
// delegate-guard — UserPromptSubmit：開新的一段（計數歸零、使用者原話全文存 goal 檔給全權派工單引用），S6 任務層打分。
//   命中（≥S6_HIT）→ 建議派；其餘放行不出聲。
// fail-open：任何例外 exit 0。
import fs from 'node:fs';
import path from 'node:path';
import { isOff, sessionOff, SESSION_OFF_TEXT, isMain, onPrompt, scoreTask, suggestText, goalFile, log, S6_HIT } from './lib.mjs';
import { updateSess } from './ledger.mjs';

// 信件（──── From: … ────）、Orca 事件與派工前言不是 owner 在打字；[Orca: …] 是附在 owner 訊息旁的區塊（以空行分段）
export function ownerText(text) {
  if (/^\s*You are working inside Orca\b/.test(text)) return '';
  const t = text.replace(/^\u2500{2,} From: [^\n]*\u2500{2,}[ \t]*$(?:[\s\S]*^\[Agent mail\b[^\n]*|[\s\S]*)/m, '\n\n').split(/^\[Orca event:/m)[0];
  return t.split(/\n[ \t]*\n/).filter((p) => !/^\s*\[(?:Orca:|Agent mail\b)/.test(p)).join('\n\n').trim();
}

// 上次之後有沒有 compact；只讀逐字稿新增的部分。讀不到就當作有（寧可多講一次）
export function compactedSince(file, offset) {
  const size = fs.statSync(file).size;
  if (size < offset) return { again: true, offset: size };
  const fd = fs.openSync(file, 'r');
  try {
    const buf = Buffer.alloc(size - offset);
    const tail = buf.subarray(0, fs.readSync(fd, buf, 0, buf.length, offset));
    const cut = tail.lastIndexOf(10) + 1;
    return { again: /"subtype":\s*"compact_boundary"|"type":\s*"compacted"/.test(tail.subarray(0, cut).toString('utf8')), offset: offset + cut };
  } finally { fs.closeSync(fd); }
}

export function judgePrompt(prompt) {
  const { score, hits } = scoreTask(prompt);
  if (score >= S6_HIT) return { s6: true, via: `S6 ${score} ${hits.join(',')}` };
  return { s6: false, via: `S6 ${score}` };
}

if (isMain(import.meta.url)) {
  setTimeout(() => process.exit(0), 5500).unref();
  try {
    const payload = JSON.parse(fs.readFileSync(0, 'utf8') || '{}');
    const sid = payload.session_id;
    const prompt = String(payload.prompt ?? '');
    updateSess(sid, (st) => ({ st: onPrompt(st, prompt) }));
    fs.mkdirSync(path.dirname(goalFile(sid)), { recursive: true });
    fs.writeFileSync(goalFile(sid), prompt);
    if (sessionOff(sid)) {
      process.stdout.write(JSON.stringify({ hookSpecificOutput: { hookEventName: 'UserPromptSubmit', additionalContext: SESSION_OFF_TEXT } }));
      process.exit(0);
    }
    if (isOff()) process.exit(0);
    const r = judgePrompt(prompt);
    updateSess(sid, (st) => ({ st: { ...st, s6: r.s6 } }));
    if (r.s6 && ownerText(prompt)) {
      // 建議文字一個 session 給一次，compact 後再給一次；s6 判定照舊寫進狀態
      let seen = false;
      try {
        const file = `${goalFile(sid)}.said`;
        let old = {};
        try { old = JSON.parse(fs.readFileSync(file, 'utf8')); } catch { /* 第一次 */ }
        const c = compactedSince(payload.transcript_path, old.offset ?? 0);
        seen = old.said === true && !c.again;
        fs.writeFileSync(file, JSON.stringify({ said: true, offset: c.offset }));
      } catch { seen = false; }
      if (seen) process.exit(0);
      log(`suggest\t${r.via}\tprompt\t${prompt.slice(0, 100).replace(/\s+/g, ' ')}`);
      process.stdout.write(JSON.stringify({
        hookSpecificOutput: { hookEventName: 'UserPromptSubmit', additionalContext: suggestText(`任務層 ${r.via}`) },
      }));
    }
  } catch (e) {
    log(`fail-open\tprompt\t${String(e?.message ?? e).slice(0, 160)}`);
  }
  process.exit(0);
}
