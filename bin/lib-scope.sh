# lib-scope.sh — writes! 範圍比對共用函式庫。用 `. "$(dirname "$0")/lib-scope.sh"` 引入。
# inwrites <path> [writes-token...]：path 命中任一 writes token 回 0。
# 規則：精確命中；token 含 glob 字元用 shell case 匹配；目錄項補 /* 前綴比對。
inwrites() {
  local p=$1 w
  p=${p#./}
  shift 2>/dev/null || true
  for w in "$@"; do
    [ -n "$w" ] || continue
    w=${w#./}
    case "$p" in
      "$w") return 0 ;;
      $w) [ "$w" != "${w#*[*?[]}" ] && return 0 ;;
    esac
    case "$p" in "$w"/*) return 0 ;; esac
  done
  return 1
}
