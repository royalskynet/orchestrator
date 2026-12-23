#!/bin/sh
set -u
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
failed=0
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; failed=1; }

root="$tmp/aider"; out="$tmp/out"; slug='toy-task'; ex="$root/python/exercises/practice/$slug"
mkdir -p "$ex/.docs" "$ex/.meta"
cat > "$ex/toy_task.py" <<'PY'
def add(a, b):
    return a + b
PY
cat > "$ex/toy_task_test.py" <<'PY'
import unittest
from toy_task import add
class Toy(unittest.TestCase):
    def test_add(self): self.assertEqual(add(2, 3), 5)
PY
echo '# Toy instructions' > "$ex/.docs/instructions.md"
echo 'solution leak' > "$ex/.meta/example.py"

if AIDER_POLYGLOT_ROOT="$root" bench/od-devin/prepare-s-task.sh python "$slug" "$out" >/dev/null 2>&1; then
  pass python-prepare
else
  fail python-prepare
fi
if [ ! -e "$out/.meta/example.py" ]; then
  pass meta-excluded
else
  fail meta-excluded
fi
if [ -f "$out/task/SPEC.md" ] && [ -f "$out/task/scope.txt" ] && [ -x "$out/task/verify.sh" ] && [ -f "$out/task/devin-prompt.md" ]; then
  pass task-files-present
else
  fail task-files-present
fi
if ( cd "$out" && sh task/verify.sh >/dev/null 2>&1 ); then
  pass python-verify-positive
else
  fail python-verify-positive
fi

out2="$tmp/out-negative"
if AIDER_POLYGLOT_ROOT="$root" bench/od-devin/prepare-s-task.sh python "$slug" "$out2" --negative >/dev/null 2>&1; then
  pass python-negative-prepare
else
  fail python-negative-prepare
fi
if ( cd "$out2" && sh task/verify.sh >/dev/null 2>&1 ); then
  fail negative-control-rejected
else
  pass negative-control-rejected
fi

# JS preparation is pinned too: activate xtest and prove negative sabotage lands.
jsroot="$tmp/js-aider"; jsslug='toy-js'; jsx="$jsroot/javascript/exercises/practice/$jsslug"; jsout="$tmp/js-out"
mkdir -p "$jsx/.docs"
cat > "$jsx/toy-js.js" <<'JS'
export function add(a, b) { return a + b; }
JS
cat > "$jsx/toy-js.spec.js" <<'JS'
import { add } from './toy-js';
describe('toy', () => {
  xtest('adds', () => { expect(add(2, 3)).toBe(5); });
});
JS
printf '{"scripts":{"test":"jest ./*"}}\n' > "$jsx/package.json"
printf 'module.exports = {};\n' > "$jsx/babel.config.js"
echo '# Toy JS' > "$jsx/.docs/instructions.md"

if AIDER_POLYGLOT_ROOT="$jsroot" bench/od-devin/prepare-s-task.sh javascript "$jsslug" "$jsout" --negative >/dev/null 2>&1; then
  pass js-negative-prepare
else
  fail js-negative-prepare
fi
if grep -q '^  test(' "$jsout/toy-js.spec.js" && ! grep -q '^  xtest(' "$jsout/toy-js.spec.js"; then
  pass js-xtest-activated
else
  fail js-xtest-activated
fi
if grep -q 'negative control' "$jsout/toy-js.js"; then
  pass js-negative-sabotage
else
  fail js-negative-sabotage
fi

if [ "$failed" -ne 0 ]; then
  exit 1
fi
echo "PASS all"
