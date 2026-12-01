#!/usr/bin/env bash
# mutation 測試（P2-6）：拔掉一條防線，對應測試必敗；不敗＝防線是擺設（負向控制）。
# 在副本上動手術，不碰正本。每支 mutation 對應 zero-live 的一個核心斷言。
set -u
. "$(dirname "$0")/../env.sh"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fail=0
cp -R "$ROOT/bin" "$T/bin"
cp -R "$ROOT/test" "$T/test"

# M1: 拔掉 scope strict 的 gate judge（over 檢查）→ stray-write 越界抓不到，rc=5 斷言必敗
python3 - "$T" <<'PY'
import sys
t = sys.argv[1]
p = t + '/bin/dc'
s = open(p).read()
old = '  DC_GATE_SCOPE=only "$OCBIN/gate" judge "$f" "$d" "$pf_dir" || exit $?\n'
assert old in s, "M1 anchor missing"
open(p, 'w').write(s.replace(old, '', 1))
PY
( cd "$T" && timeout 200 bash test/zero_live_fake_test.sh ) >"$T/m1.out" 2>&1
if grep -q '^FAIL stray-write' "$T/m1.out"; then echo "PASS M1 拔scope閘→stray-write 斷言必敗"; else echo "FAIL M1 mutation 沒咬住（防線可能是擺設）"; fail=1; fi

# M2: 拔掉 killtree 孤兒補殺 → crash 孤兒清理斷言必敗
cp -R "$ROOT/bin" "$T/bin2"; cp -R "$ROOT/test" "$T/test2"
python3 - "$T" <<'PY'
import sys
t = sys.argv[1]
p = t + "/bin2/dcq"
lines = open(p).read().splitlines(keepends=True)
# 拔 group kill 行
gk = [i for i, l in enumerate(lines) if 'kill -KILL -"$pid"' in l]
assert len(gk) == 1, "M2 group kill not found"
del lines[gk[0]]
# 拔快照補殺 for-loop：找 'for c in $treesnap' 行，刪掉前一行註解＋本行＋後兩行（if/done）
fi = [i for i, l in enumerate(lines) if "for c in $treesnap" in l]
assert len(fi) == 1, "M2 snapshot loop not found"
i = fi[0]
del lines[i-1:i+3]
open(p, "w").write("".join(lines))
PY
mkdir -p "$T/m2repo"; cp -R "$T/bin2" "$T/m2repo/bin"; cp -R "$T/test2" "$T/m2repo/test"
( cd "$T/m2repo" && timeout 200 bash test/zero_live_fake_test.sh ) >"$T/m2.out" 2>&1
if grep -q '^FAIL crash 孤兒子程序已清理' "$T/m2.out"; then echo "PASS M2 拔孤兒掃→crash 斷言必敗"; else echo "FAIL M2 mutation 沒咬住"; fail=1; fi

exit "$fail"
