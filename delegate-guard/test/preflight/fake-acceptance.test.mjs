// fakeAcceptance: HEAD-bound assertions break pinned re-verify once more commits land.
import { test } from 'node:test';
import assert from 'node:assert';
import { fakeAcceptance } from '../../hooks/ledger.mjs';

test('rejects acceptance bound to the latest commit', () => {
  for (const l of [
    "git log -1 --format=%s | grep -qi 502",
    "git log -1 --name-only --format= | grep -q bin/x.sh",
    "git -C /r log -n 1 --format=%s",
    "git show --name-only HEAD | grep -q x",
    "git diff --stat HEAD~1 | grep -q x",
  ]) assert.match(fakeAcceptance(`set -e\nnode --test t.mjs\n${l}`), /最新一筆 commit/, l);
});

test('accepts history-window and content checks', () => {
  for (const l of [
    "git log --format=%s -20 | grep -qi 502",
    "grep -q errorStatus gateway/src/cascade-server.js",
    "git diff --stat",
  ]) assert.equal(fakeAcceptance(`set -e\nnode --test t.mjs\n${l}`), '', l);
});
