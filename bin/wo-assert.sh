# wo-assert.sh — 驗收斷言字彙庫。每個函式失敗即 exit 1 並印出 subject。
# 用法：驗收區塊首行 `. "$(dirname "$0")/wo-assert.sh"` 或絕對路徑 source。
# 設計：失敗訊號由 errexit 與函式內 exit 保證，不依賴呼叫端 shell 語意。

assert_file() {  # assert_file <path> — 檔案存在
  [ -f "$1" ] || { echo "ASSERT FAIL: file missing: $1"; exit 1; }
}
assert_absent() {  # assert_absent <path> — 檔案不存在
  [ ! -e "$1" ] || { echo "ASSERT FAIL: should be absent: $1"; exit 1; }
}
assert_grep() {  # assert_grep <pat> <file> — 檔案內容命中
  grep -q -- "$1" "$2" 2>/dev/null || { echo "ASSERT FAIL: pattern not in $2: $1"; exit 1; }
}
assert_nogrep() {  # assert_nogrep <pat> <file> — 檔案內容不命中
  if grep -q -- "$1" "$2" 2>/dev/null; then echo "ASSERT FAIL: pattern should not be in $2: $1"; exit 1; fi
}
assert_eq() {  # assert_eq <actual> <expected> — 字串相等
  [ "$1" = "$2" ] || { echo "ASSERT FAIL: not equal: [$1] != [$2]"; exit 1; }
}
assert_rc0() {  # assert_rc0 <cmd...> — 指令必須成功
  "$@" >/dev/null 2>&1 || { echo "ASSERT FAIL: rc nonzero: $*"; exit 1; }
}
assert_rcnz() {  # assert_rcnz <cmd...> — 指令必須失敗（取代 ! cmd）
  if "$@" >/dev/null 2>&1; then echo "ASSERT FAIL: rc zero but expected nonzero: $*"; exit 1; fi
}
assert_count() {  # assert_count <n> <pat> <file> — 命中行數恰好 n
  local n pat file c
  n=$1; pat=$2; file=$3
  c=$(grep -c -- "$pat" "$file" 2>/dev/null || true)
  [ "$c" = "$n" ] || { echo "ASSERT FAIL: count $c != $n for $pat in $file"; exit 1; }
}
