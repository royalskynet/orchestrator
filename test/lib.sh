#!/usr/bin/env bash
# 測試共用函式庫：環境隔離、暫存 fixture、斷言與常見 stubs。
set -u
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$(dirname "${BASH_SOURCE[0]}")/env.sh"
R="$REPO"; ROOT="$REPO"
WV="$REPO/bin/wo-verify"
export REPO
fail=0
fails=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }
report() { if [ "$2" = 0 ]; then echo "PASS $1"; else echo "FAIL $1"; fail=1; fails=1; fi; }
chk() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got '$2' want '$3'"; fail=1; fi; }
t_stub() { local n; for n in "$@"; do printf '#!/bin/sh\nexit 0\n' > "$T/bin/$n"; chmod +x "$T/bin/$n"; done; }
t_fake() { local n="$1"; mkdir -p "$T/bin"; cat > "$T/bin/$n"; chmod +x "$T/bin/$n"; }
t_init() {
  local a
  T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
  T="$(cd "$T" && pwd -P)"; export T
  fail=0
fails=0
  mkdir -p "$T/bin" "$T/w" "$T/cfg/opencode"
  export DC_BIN="$T/bin" PATH="$T/bin:$PATH" DCQ_HOME="$T/q" XDG_CONFIG_HOME="$T/cfg"
  export DC_ZEN_GATE="$T/zen-gate" JEV_ZEN_STATUS_FILE="$T/jev-zen.json"
  export DC_FREECHECK=off DC_NO_TIMEOUT_WARN=1
  unset DC_LOCK_HELD
  export TRACE="$T/trace"; : > "$TRACE"
  for a in "$@"; do
    case "$a" in
      dl) t_stub deep-lint ;;
      dw) t_stub deep-lint wo-verify ;;
      *=*) eval "export $a" ;;
    esac
  done
}
t_done() { [ "$fail" = 0 ] && echo PASS; exit "$fail"; }
mkrepo() { rm -rf "$T/w"; mkdir -p "$T/w"; git init -q "$T/w"; echo base > "$T/w/base"; git -C "$T/w" add base; git -C "$T/w" -c user.email=t@t -c user.name=t commit -qm init; }
resetq() { rm -rf "$DCQ_HOME"; }
