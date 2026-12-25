#!/usr/bin/env node
// delegate-guard — Stop：o 已完工但主 session 沒重驗、驗完又被改、或重驗失敗 → 提醒，不擋收尾。
// 提醒寫進 ~/.cache/claude-deferred/<session>/，由 ~/.claude/hooks/deferred-notes.sh 在下一則訊息交給模型（與 jev-gate 共用）。
// Stop 回 block 或 additionalContext 都會多跑一輪，所以只在沒有 session id 或寫不了檔時才用 additionalContext。
// 每筆派工最多提醒 2 次（自己記次數，不靠 stop_hook_active——那旗標代表任何 Stop hook 續跑過）。
// 這是提醒機制，不是硬保證：提醒用完就放行，log 留紀錄。
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { isOff, isMain, log } from './lib.mjs';
import { updateLedger, stopCheck } from './ledger.mjs';

function defer(sid, text) {
  const id = String(sid ?? '').replace(/[^A-Za-z0-9_-]/g, '');   // 同 deferred-notes.sh 的目錄名規則
  if (!id) return false;
  try {
    const dir = path.join(process.env.CLAUDE_DEFERRED_DIR || path.join(os.homedir(), '.cache/claude-deferred'), id);
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(path.join(dir, `delegate-guard-${Date.now()}-${process.pid}.txt`), `${text}\n`);
    return true;
  } catch { return false; }
}

if (isMain(import.meta.url)) {
  setTimeout(() => process.exit(0), 4500).unref();
  try {
    const payload = JSON.parse(fs.readFileSync(0, 'utf8') || '{}');
    if (!isOff(payload.session_id) && !payload.agent_id) {
      const reason = updateLedger(payload.session_id, (l) => stopCheck(l, payload.session_id));
      if (reason) {
        log(`stop-remind\t${reason.split('\n').length - 2} 筆`);
        if (!defer(payload.session_id, reason)) {
          process.stdout.write(JSON.stringify({ hookSpecificOutput: { hookEventName: 'Stop', additionalContext: reason } }));
        }
      }
    }
  } catch (e) {
    log(`fail-open\tstop\t${String(e?.message ?? e).slice(0, 160)}`);
  }
  process.exit(0);
}
