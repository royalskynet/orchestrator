#!/usr/bin/env bash
# bin/devin-exec 行為測試：全程假 devin（DEVIN_BIN＋FAKE_MODE），不打真實服務。
# 七案：心跳、逾時、NOCHANGE、ASKED、改檔成功、模型守門、報告寫在工單旁。預期 <40 秒。
set -u
. "$(dirname "$0")/env.sh"
R="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)" || exit 1
trap 'rm -rf "$T"' EXIT
unset DEVIN_BIN DEVIN_HEARTBEAT_S DEVIN_TIMEOUT_S FAKE_MODE

# 暫存 git 工作目錄＋任務檔
W="$T/w"; mkdir -p "$W"; (cd "$W" && git init -q .) || exit 1
printf '# task\n' > "$T/task.md"

# 假 devin：忽略 --permission-mode/--model/-p 等參數，行為由 FAKE_MODE 決定
cat > "$T/fake-devin" <<'EOS'
#!/bin/sh
case "${FAKE_MODE:-noop}" in
  sleep3-edit) sleep 3; echo x > changed.txt ;;
  sleep30)     sleep 30 ;;
  noop)        echo "fake devin did nothing" ;;
  ask)         echo "確認後我就執行" ;;
  edit)        echo x > newfile.txt ;;
  report)      echo x > "$FAKE_REPORT_DIR/report.md" ;;
esac
exit 0
EOS
chmod +x "$T/fake-devin"

fails=0
report() { if [ "$2" = 0 ]; then echo "PASS $1"; else echo "FAIL $1"; fails=1; fi; }
# 預設 HB=1s：devin-exec kill 的是 heartbeat 迴圈 subshell，其 sleep 子行程成孤兒仍握著
# stdout pipe，$( ) 會等到 sleep 結束；用預設 25s 每案多拖最多 25 秒。
dx() { (cd "$W" && DEVIN_HEARTBEAT_S="${DEVIN_HEARTBEAT_S:-1}" DEVIN_BIN="$T/fake-devin" "$R/bin/devin-exec" "msg" -f "$T/task.md" "$@" 2>&1); }

# 1 心跳：HB=1s、假 devin 睡 3s 後改檔 → ≥2 行「… devin 執行中」、rc=0
out="$(DEVIN_HEARTBEAT_S=1 FAKE_MODE=sleep3-edit dx -m devin/swe-2-high)"; rc=$?
ok=0
[ "$rc" = 0 ] || ok=1
[ "$(printf '%s\n' "$out" | grep -c '… devin 執行中')" -ge 2 ] || ok=1
report heartbeat "$ok"

# 2 逾時：TIMEOUT=2s、假 devin 睡 30s → 輸出含「逾時」、rc=1、耗時 <20s
s=$SECONDS
out="$(DEVIN_HEARTBEAT_S=1 DEVIN_TIMEOUT_S=2 FAKE_MODE=sleep30 dx -m devin/swe-2-high)"; rc=$?
el=$((SECONDS - s))
ok=0
[ "$rc" = 1 ] || ok=1
printf '%s\n' "$out" | grep -q '逾時' || ok=1
[ "$el" -lt 20 ] || ok=1
report timeout "$ok"

# 3 NOCHANGE：不改檔、輸出一般文字 → 輸出含 NOCHANGE、rc=1
out="$(FAKE_MODE=noop dx -m devin/swe-2-high)"; rc=$?
ok=0
[ "$rc" = 1 ] || ok=1
printf '%s\n' "$out" | grep -q 'NOCHANGE' || ok=1
report NOCHANGE "$ok"

# 4 ASKED：不改檔、輸出「確認後我就執行」→ 輸出含 ASKED、rc=1
out="$(FAKE_MODE=ask dx -m devin/swe-2-high)"; rc=$?
ok=0
[ "$rc" = 1 ] || ok=1
printf '%s\n' "$out" | grep -q 'ASKED' || ok=1
report ASKED "$ok"

# 5 改檔成功：假 devin 建檔 → 輸出不含 Error:、rc=0
out="$(FAKE_MODE=edit dx -m devin/swe-2-high)"; rc=$?
ok=0
[ "$rc" = 0 ] || ok=1
printf '%s\n' "$out" | grep -q 'Error:' && ok=1
report edit "$ok"

# 6 模型守門：-m devin/swe-2.1 → rc=2、輸出含「只接 devin/swe-2-high」
out="$(dx -m devin/swe-2.1)"; rc=$?
ok=0
[ "$rc" = 2 ] || ok=1
printf '%s\n' "$out" | grep -q '只接 devin/swe-2-1-high 或明確點名的 devin/swe-2-high' || ok=1
report model-gate "$ok"


# 7 報告在工單旁：工作區內不改檔，只在任務檔所在目錄寫報告 → 不得判 NOCHANGE、rc=0
mkdir -p "$T/plans"; printf '# task\n' > "$T/plans/task.md"
out="$(cd "$W" && FAKE_REPORT_DIR="$T/plans" FAKE_MODE=report DEVIN_HEARTBEAT_S=1 DEVIN_BIN="$T/fake-devin" "$R/bin/devin-exec" msg -f "$T/plans/task.md" -m devin/swe-2-high 2>&1)"; rc=$?
ok=0
[ "$rc" = 0 ] || ok=1
printf '%s\n' "$out" | grep -q 'NOCHANGE' && ok=1
report report-beside-task "$ok"
exit "$fails"
