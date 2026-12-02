#!/usr/bin/env bash
# P2-1：進驗收後不再用 cwd 指紋判 slow（長驗收由 dc 心跳涵蓋）；
# 非 git cwd 的 tree_sig 可用 DCQ_TREE_MAXDEPTH 降 IO。
set -u
. "$(dirname "$0")/env.sh"
R="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export DCQ_HOME="$T/q" DC_BIN="$T/bin" PATH="$T/bin:$PATH"
export DC_FREECHECK=off DC_NEGCTL=0 DCQ_POLL_S=1 DCQ_TOK_POLL_S=1 DCQ_LOOP=0 DCQ_SPIN_S=0
export DCQ_STALL_S=99 DCQ_ATTEMPT_MAX=2 DCQ_PROGRESS_S=1 DCQ_JOB_MAX=20
export DCQ_FREE_ROUNDS=1 DCQ_POOL_PAID="" DCQ_POOL_TAIL="" DCQ_AUTORANK=0 DCQ_POOLSYNC=0 DCQ_GO_STATE="$T/none.json"
mkdir -p "$T/bin" "$T/w"
fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got '$2' want '$3'"; fail=1; fi; }
printf '#!/bin/sh\nexit 0\n' > "$T/bin/deep-lint"; chmod +x "$T/bin/deep-lint"
cat > "$T/bin/dc" <<'EOF'
#!/usr/bin/env bash
n="$(basename "$1" .md)"
echo "IN $n" >> "$TRACE"
echo "dc: 驗收 → fake long verify"
for i in $(seq 7); do echo tick; sleep 1; done
echo "OUT $n" >> "$TRACE"
exit 0
EOF
chmod +x "$T/bin/dc"
cat > "$T/bin/wo-verify" <<'EOF'
#!/bin/sh
case "$*" in *--dry*) exit 0 ;; esac
grep -q "^OUT $(basename "$1" .md)" "$TRACE"
EOF
chmod +x "$T/bin/wo-verify"
export TRACE="$T/trace"; : > "$TRACE"
printf '# vlong\n' > "$T/vlong.md"
"$R/bin/dcq" add "$T/vlong.md" "$T/w" >/dev/null
DCQ_MODELS=m1 "$R/bin/dcq" run -j 1 >"$T/run.out" 2>&1
chk "驗收中不判 slow：長驗收跑完" "$(grep -c '^OUT vlong' "$TRACE")" 1
chk "驗收中不判 slow：工單完成" "$(ls -1 "$DCQ_HOME/done" 2>/dev/null | grep -c vlong)" 1
chk "驗收中不判 slow：無 slow" "$(awk -F'\t' '$5=="slow"' "$DCQ_HOME/logs/gaps.tsv" 2>/dev/null | wc -l | tr -d ' ')" 0

# tree_sig 單測：maxdepth=1 不看 depth≥2 的深檔；不限深度會看
eval "$(sed -n '/^_sha1()/,/^}/p' "$R/bin/dcq" 2>/dev/null)"
if ! command -v _sha1 >/dev/null 2>&1; then _sha1() { shasum | awk '{print $1}'; }; fi
if stat -f %m / >/dev/null 2>&1; then STATFMT=(-f '%m %z %N'); else STATFMT=(-c '%Y %s %n'); fi
eval "$(sed -n '/^tree_sig()/,/^}/p' "$R/bin/dcq")"
mkdir -p "$T/ng/dir"; echo a > "$T/ng/root"; echo a > "$T/ng/dir/deep"
DCQ_TREE_MAXDEPTH=1; shallow1="$(tree_sig "$T/ng")"; echo b > "$T/ng/dir/deep"; shallow2="$(tree_sig "$T/ng")"
unset DCQ_TREE_MAXDEPTH; deep1="$(tree_sig "$T/ng")"; echo ccc > "$T/ng/dir/deep"; deep2="$(tree_sig "$T/ng")"
[ "$shallow1" = "$shallow2" ]; chk "maxdepth 跳過深檔" "$?" 0
[ "$deep1" != "$deep2" ]; chk "不限深度看見深檔" "$?" 0
[ "$fail" = 0 ] && echo PASS
exit "$fail"
