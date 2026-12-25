// 派工建議的出現時機：一個 session 一次、compact 後再一次、代理信件不給；s6 判定照舊寫進狀態。
import assert from 'node:assert/strict';
import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
const D = fs.mkdtempSync(path.join(os.tmpdir(), 'dg-prompt-'));
process.on('exit', () => fs.rmSync(D, { recursive: true, force: true }));
fs.writeFileSync(path.join(D, 'policy'), 'agent.cc=on\n');
const HOOK = fileURLToPath(new URL('../prompt.mjs', import.meta.url)), tr = path.join(D, 't.jsonl');
const env = { ...process.env, HOME: D, DEGUARD_STATE: `${D}/st`, DEGUARD_LOG: `${D}/log`, DEGUARD_POLICY: `${D}/policy` };
fs.writeFileSync(tr, '{"type":"user"}\n');
const say = (prompt, transcript_path = tr, session_id = 's') => execFileSync('node', [HOOK], { env, input: JSON.stringify({ session_id, prompt, transcript_path }) }).toString().includes('建議派工');
const s6 = () => fs.readdirSync(`${D}/st`).filter((f) => f.endsWith('.json')).map((f) => JSON.parse(fs.readFileSync(`${D}/st/${f}`, 'utf8')).s6).filter((x) => x !== undefined);
const TASK = '批量把整個 repo 每個檔案的文件都翻譯，全部逐檔重新命名並遷移';
const MAIL = `──── From: DISPATCH (x) (status) ────\n${TASK}\n────────────\n\n[Agent mail. Status never wakes.]`;

assert.equal(say(MAIL), false, '代理信件不給建議');
assert.deepEqual(s6(), [true], '信件仍照舊記 s6');
assert.equal(say(`[Orca: 狀態]\n\n${TASK}`), true, '帶 Orca 區塊的 owner 訊息是第一次，要給');
assert.equal(say(TASK), false, '同一個 session 不重複');
fs.appendFileSync(tr, '{"type":"system","subtype":"compact_boundary"}\n');
assert.equal(say(TASK), true, 'compact 後重給');
assert.equal(say(TASK), false, '重給後不再重複');
assert.equal(say(TASK, `${D}/none`, 'n') && say(TASK, `${D}/none`, 'n'), true, '讀不到對話檔時寧可多給');
console.log('ALL PASS');
