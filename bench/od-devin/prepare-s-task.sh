#!/bin/sh
set -eu
usage() { echo "usage: $0 <python|javascript> <slug> <outdir> [--negative]" >&2; exit 2; }
[ $# -ge 3 ] || usage
lang=$1 slug=$2 out=$3 neg=${4:-}
root=${AIDER_POLYGLOT_ROOT:-/tmp/aider-polyglot-benchmark}
src="$root/$lang/exercises/practice/$slug"
[ -d "$src" ] || { echo "missing exercise: $src" >&2; exit 2; }
[ ! -e "$out" ] || { echo "outdir must not exist: $out" >&2; exit 2; }
mkdir -p "$out/task"
( cd "$src" && tar cf - --exclude=.meta --exclude=node_modules . ) | ( cd "$out" && tar xf - )
case "$lang" in
  python) main="$out/$(printf '%s' "$slug" | tr '-' '_').py"; scope='*.py'; check='python3 -m unittest discover -s . -p '"*_test.py"' -q' ;;
  javascript) main="$out/$slug.js"; scope='*.js
package.json
babel.config.js'; check='npm test -- --runInBand' ;;
  *) usage ;;
esac
if [ "$lang" = javascript ]; then perl -pi -e 's/^(\s*)xtest\(/$1test(/' "$out"/*.spec.js 2>/dev/null || true; fi
if [ "$neg" = --negative ]; then
  case "$lang" in
    python) printf 'raise RuntimeError("negative control")\n' > "$main" ;;
    javascript) printf 'throw new Error("negative control");\n' > "$main" ;;
  esac
fi
{
  echo '# Benchmark task'
  echo
  echo "Implement the Exercism-style exercise \`$slug\` in the files already present. Do not weaken, skip, delete, or rewrite tests."
  echo
  cat "$out/.docs/instructions.md" 2>/dev/null || true
  echo
  echo 'Acceptance is exactly the pinned command in `task/verify.sh`.'
} > "$out/task/SPEC.md"
printf '%s\n' "$scope" > "$out/task/scope.txt"
cat > "$out/task/verify.sh" <<EOF
#!/bin/sh
set -e
cd "\$(dirname "\$0")/.."
$check
EOF
chmod +x "$out/task/verify.sh"
{
  echo "Implement exercise $slug in this worktree. Do not weaken, skip, delete, or rewrite tests."
  echo "Acceptance: sh task/verify.sh"
  echo "Scope:"
  cat "$out/task/scope.txt"
} > "$out/task/devin-prompt.md"
printf 'prepared %s %s -> %s\n' "$lang" "$slug" "$out"
