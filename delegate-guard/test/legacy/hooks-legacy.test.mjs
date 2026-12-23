// 把既有 hooks 端對端測試納入 `node --test test/*.test.mjs`；本體仍在 hooks/test/，保留 README 的直接跑法。
import { test } from 'node:test';

test('hooks legacy end-to-end suite', async () => {
  await import('../../hooks/test/delegate-guard.test.mjs');
});
