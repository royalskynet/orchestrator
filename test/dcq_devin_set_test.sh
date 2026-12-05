#!/usr/bin/env bash
# 派devin（2026-12-03）：DCQ_MODELS=devin 可入列且 MODELS=devin/swe-2-high；devin-exec NOCHANGE 判定；modes 有 devin 列。
# 全程假 devin（DEVIN_BIN），不打真實服務。
set -u
. "$(dirname "$0")/env.sh"
R="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)" || exit 1; cd "$T" || exit 1
trap 'rm -rf "$T"' EXIT
export DCQ_HOME="$T/q" DC_BIN="$T/bin" PATH="$T/bin:$PATH" DCQ_AUTORANK=0 DCQ_POOLSYNC=0 DCQ_GO_STATE="$T/none.json"
export DC_ZEN_GATE="$T/zen-gate" JEV_ZEN_STATUS_FILE="$T/jev-zen.json" DC_FREECHECK=off DC_NEGCTL=0 DCQ_PAID_OK=all
unset DCQ_OD_CHAIN DCQ_ORDER DCQ_PREFER DCQ_ALLOW_API
mkdir -p "$T/bin" "$T/w"; printf '# t\n' > "$T/gate.md"
for g in deep-lint wo-verify dc; do printf '#!/bin/sh\nexit 0\n' > "$T/bin/$g"; chmod +x "$T/bin/$g"; done
fail=0; chk() { if [ "$2" = "$3" ]; then echo "ok - $1"; else echo "not ok - $1: got '$2' want '$3'"; fail=1; fi; }
# 1 入列
mkdir -p "$T/nohome0"
id="$(HOME="$T/nohome0" DCQ_MODELS=devin "$R/bin/dcq" add "$T/gate.md" "$T/w" mid 2>"$T/e")"; rc=$?
chk "devin 別名可入列" "$rc" 0
chk "無寬限檔 MODELS 展開為 swe-2-high" "$(sed -n 's/^MODELS=//p' "$DCQ_HOME/pending/$id.job")" "devin/swe-2-high"
mkdir -p "$T/home0/.config/ds-claude" && echo 4102444800 > "$T/home0/.config/ds-claude/allow-swe-2-1-high.until"
id0="$(HOME="$T/home0" DCQ_MODELS=devin "$R/bin/dcq" add "$T/gate.md" "$T/w" mid 2>/dev/null)"
chk "寬限內 devin 預設即 swe-2-1-high" "$(sed -n 's/^MODELS=//p' "$DCQ_HOME/pending/$id0.job")" "devin/swe-2-1-high"
# 2 假 devin：執行成功但不改檔
cat > "$T/fake-devin" <<'EOS'
#!/bin/sh
case "$1" in models) echo "  swe-2-high  SWE  [262K context, \$5 / 1M Input]" ;; *) echo done; if [ -n "$FAKE_TOUCH" ]; then touch "$FAKE_TOUCH"; fi ;; esac
EOS
chmod +x "$T/fake-devin"
echo "wo" > "$T/wo.md"
# 3 沒改檔 → Error NOCHANGE
mkdir -p "$T/g" && cd "$T/g" && git init -q . && cd "$T"
out="$(cd "$T/g" && DEVIN_BIN="$T/fake-devin" "$R/bin/devin-exec" "msg" -f "$T/wo.md" -m devin/swe-2-high 2>&1)"; rc3=$?
chk "沒改檔 → rc 1" "$rc3" 1
chk "沒改檔 → Error NOCHANGE 行" "$(printf '%s\n' "$out" | grep -c '^Error: devin-exec: NOCHANGE')" 1
chk "第一行是 dc 認的開工行" "$(printf '%s\n' "$out" | head -1)" "> build · devin/swe-2-high"
# 3b 髒檔再改：同一檔案狀態文字相同但內容變 → 仍算有改
echo a > "$T/g/dirty.txt"; (cd "$T/g" && git add dirty.txt && git -c user.email=a@b -c user.name=a commit -qm d && echo b >> dirty.txt)
cat > "$T/fake-devin2" <<'EOS'
#!/bin/sh
case "$1" in models) echo "  swe-2-high  SWE  [262K, Free]" ;; *) echo c >> dirty.txt ;; esac
EOS
chmod +x "$T/fake-devin2"
(cd "$T/g" && DEVIN_BIN="$T/fake-devin2" "$R/bin/devin-exec" msg -f "$T/wo.md" -m devin/swe-2-high >/dev/null 2>&1); chk "髒檔再改內容 → rc 0" "$?" 0
# 3c 其他 devin 模型一律拒絕
mkdir -p "$T/nohome" "$T/home21/.config/ds-claude"
DEVIN_BIN="$T/fake-devin" HOME="$T/nohome" "$R/bin/devin-exec" msg -f "$T/wo.md" -m devin/swe-2-1-high >/dev/null 2>&1; chk "無 until 檔 2.1 rc 2" "$?" 2
echo 0 > "$T/home21/.config/ds-claude/allow-swe-2-1-high.until"
DEVIN_BIN="$T/fake-devin" HOME="$T/home21" "$R/bin/devin-exec" msg -f "$T/wo.md" -m devin/swe-2-1-high >/dev/null 2>&1; chk "過期 until 2.1 rc 2" "$?" 2
echo 4102444800 > "$T/home21/.config/ds-claude/allow-swe-2-1-high.until"
out21="$(cd "$T/g" && DEVIN_BIN="$T/fake-devin2" HOME="$T/home21" "$R/bin/devin-exec" msg -f "$T/wo.md" -m devin/swe-2-1-high 2>&1)"; chk "寬限內 2.1 放行 rc 0" "$?" 0
chk "寬限內開工行是 swe-2-1-high" "$(printf '%s\n' "$out21" | head -1)" "> build · devin/swe-2-1-high"
# 3d devin21 別名：寬限內展開 swe-2-1-high；無檔降回 swe-2-high 並警告
id21="$(HOME="$T/home21" DCQ_MODELS=devin21 "$R/bin/dcq" add "$T/gate.md" "$T/w" mid 2>/dev/null)"
chk "devin21 寬限內展開" "$(sed -n 's/^MODELS=//p' "$DCQ_HOME/pending/$id21.job")" "devin/swe-2-1-high"
id22="$(HOME="$T/nohome" DCQ_MODELS=devin21 "$R/bin/dcq" add "$T/gate.md" "$T/w" mid 2>"$T/warn")"
chk "devin21 無檔降回 swe-2-high" "$(sed -n 's/^MODELS=//p' "$DCQ_HOME/pending/$id22.job")" "devin/swe-2-high"
# 3e 只問不做 → ASKED
printf '#!/bin/sh\ncase "$1" in models) echo "swe-2-high [262K context, Free]";; *) echo "確認後我就執行";; esac\n' > "$T/fake-ask"; chmod +x "$T/fake-ask"
oa="$(cd "$T/g" && DEVIN_BIN="$T/fake-ask" "$R/bin/devin-exec" msg -f "$T/wo.md" -m devin/swe-2-high 2>&1)"; chk "ASKED 判失敗" "$(printf '%s\n' "$oa" | grep -c 'Error: devin-exec: ASKED')" 1
# 3f 逾時與心跳
printf '#!/bin/sh\ncase "$1" in models) echo "swe-2-high [262K context, Free]";; *) sleep 5;; esac\n' > "$T/fake-slow"; chmod +x "$T/fake-slow"
ot="$(cd "$T/g" && DEVIN_TIMEOUT_S=2 DEVIN_HEARTBEAT_S=1 DEVIN_BIN="$T/fake-slow" "$R/bin/devin-exec" msg -f "$T/wo.md" -m devin/swe-2-high 2>&1)"
chk "逾時判失敗" "$(printf '%s\n' "$ot" | grep -c 'Error: devin-exec: 逾時')" 1
chk "心跳行輸出" "$([ "$(printf '%s\n' "$ot" | grep -c '執行中')" -ge 1 ] && echo yes)" yes
# 3i 忽略 TERM 的 devin 仍被強制終止
printf '#!/bin/sh\ntrap "" TERM\ncase "$1" in models) echo "swe-2-high [262K context, Free]";; *) sleep 20;; esac\n' > "$T/fake-term"; chmod +x "$T/fake-term"
ot2="$(cd "$T/g" && DEVIN_TIMEOUT_S=1 DEVIN_HEARTBEAT_S=1 DEVIN_BIN="$T/fake-term" timeout 60 "$R/bin/devin-exec" msg -f "$T/wo.md" -m devin/swe-2-high 2>&1)"
chk "忽略 TERM 仍判逾時" "$(printf '%s\n' "$ot2" | grep -c 'Error: devin-exec: 逾時')" 1
mkdir -p "$T/g2" && (cd "$T/g2" && git init -q . && echo a > f.txt && git add f.txt)
printf '#!/bin/sh\ncase "$1" in models) echo "swe-2-high [262K context, Free]";; *) echo b >> f.txt; echo done;; esac\n' > "$T/fake-am"; chmod +x "$T/fake-am"
(cd "$T/g2" && DEVIN_BIN="$T/fake-am" "$R/bin/devin-exec" msg -f "$T/wo.md" -m devin/swe-2-high >/dev/null 2>&1); chk "無 commit 的 AM 再改內容 → rc 0" "$?" 0
mkdir -p "$T/ng" && echo a > "$T/ng/f.txt"
printf '#!/bin/sh\ncase "$1" in models) echo "swe-2-high [262K context, Free]";; *) echo b >> f.txt; echo done;; esac\n' > "$T/fake-ng"; chmod +x "$T/fake-ng"
(cd "$T/ng" && DEVIN_BIN="$T/fake-ng" "$R/bin/devin-exec" msg -f "$T/wo.md" -m devin/swe-2-high >/dev/null 2>&1); chk "非 git 目錄改檔 → rc 0" "$?" 0
# 3m 只改了 .gitignore 排除的檔 → 仍算有改
mkdir -p "$T/g3" && (cd "$T/g3" && git init -q . && echo '*.out' > .gitignore && echo a > x.out)
printf '#!/bin/sh\ncase "$1" in models) echo "swe-2-high [262K context, Free]";; *) echo b >> x.out; echo done;; esac\n' > "$T/fake-ig"; chmod +x "$T/fake-ig"
(cd "$T/g3" && DEVIN_BIN="$T/fake-ig" "$R/bin/devin-exec" msg -f "$T/wo.md" -m devin/swe-2-high >/dev/null 2>&1); chk "只改 ignored 檔 → rc 0" "$?" 0
# 3n 只刪檔（git 追蹤）→ 算有改
mkdir -p "$T/g4" && (cd "$T/g4" && git init -q . && echo a > d.txt && git add d.txt && git -c user.email=a@b -c user.name=a commit -qm i)
printf '#!/bin/sh\ncase "$1" in models) echo "swe-2-high [262K context, Free]";; *) rm d.txt; echo done;; esac\n' > "$T/fake-rm"; chmod +x "$T/fake-rm"
(cd "$T/g4" && DEVIN_BIN="$T/fake-rm" "$R/bin/devin-exec" msg -f "$T/wo.md" -m devin/swe-2-high >/dev/null 2>&1); chk "只刪檔 → rc 0" "$?" 0
# 3o 非 git 目錄只刪檔 → 算有改
mkdir -p "$T/ng2" && echo a > "$T/ng2/d.txt"
printf '#!/bin/sh\ncase "$1" in models) echo "swe-2-high [262K context, Free]";; *) rm d.txt; echo done;; esac\n' > "$T/fake-rm2"; chmod +x "$T/fake-rm2"
(cd "$T/ng2" && DEVIN_BIN="$T/fake-rm2" "$R/bin/devin-exec" msg -f "$T/wo.md" -m devin/swe-2-high >/dev/null 2>&1); chk "非 git 只刪檔 → rc 0" "$?" 0
# 3p git repo 內只刪 ignored 檔 → 算有改
printf '#!/bin/sh\ncase "$1" in models) echo "swe-2-high [262K context, Free]";; *) rm x.out; echo done;; esac\n' > "$T/fake-rmi"; chmod +x "$T/fake-rmi"
(cd "$T/g3" && DEVIN_BIN="$T/fake-rmi" "$R/bin/devin-exec" msg -f "$T/wo.md" -m devin/swe-2-high >/dev/null 2>&1); chk "只刪 ignored 檔 → rc 0" "$?" 0
# 4 有改檔 → PASS
out="$(cd "$T/g" && FAKE_TOUCH="$T/g/new.txt" DEVIN_BIN="$T/fake-devin" "$R/bin/devin-exec" "msg" -f "$T/wo.md" -m devin/swe-2-high 2>&1)"; rc4=$?
chk "有改檔 → rc 0" "$rc4" 0
chk "輸出最後一行 dc-usage" "$(printf '%s\n' "$out" | tail -1)" "dc-usage: 0 0 0"
# 5 modes 有 devin 列
# 審計 F4：只 chmod +x 也算改檔
mkdir -p "$T/g4" && (cd "$T/g4" && git init -q . && printf '#!/bin/sh\n' > run.sh)
printf '#!/bin/sh\ncase "$1" in models) echo "swe-2-high [262K context, Free]";; *) chmod +x run.sh; echo done;; esac\n' > "$T/fake-chmod"; chmod +x "$T/fake-chmod"
(cd "$T/g4" && DEVIN_BIN="$T/fake-chmod" "$R/bin/devin-exec" msg -f "$T/wo.md" -m devin/swe-2-high >/dev/null 2>&1); chk "只 chmod +x → rc 0" "$?" 0
# 審計 F7：TMPDIR 在工作區內時，devin-exec 自己的 log 不算改檔（noop 仍判 NOCHANGE）
mkdir -p "$T/g5/tmp" && (cd "$T/g5" && git init -q . && echo a > f.txt)
printf '#!/bin/sh\ncase "$1" in models) echo "swe-2-high [262K context, Free]";; *) echo done;; esac\n' > "$T/fake-noop"; chmod +x "$T/fake-noop"
o7="$(cd "$T/g5" && TMPDIR="$T/g5/tmp" DEVIN_BIN="$T/fake-noop" "$R/bin/devin-exec" msg -f "$T/wo.md" -m devin/swe-2-high 2>&1)"
chk "TMPDIR 在工作區內 noop → NOCHANGE" "$(printf '%s\n' "$o7" | grep -c 'Error: devin-exec: NOCHANGE')" 1
# 3q 慢指紋期間心跳仍輸出；假 cksum 每次睡 2 秒，假 devin 立刻結束
mkdir -p "$T/shim" "$T/hb-edit" "$T/hb-noop"
printf '#!/bin/sh\nsleep 2\nexec /usr/bin/cksum "$@"\n' > "$T/shim/cksum"; chmod +x "$T/shim/cksum"
printf '#!/bin/sh\necho changed > new.txt\necho done\n' > "$T/fake-hb-edit"; chmod +x "$T/fake-hb-edit"
printf '#!/bin/sh\necho nothing to do\n' > "$T/fake-hb-noop"; chmod +x "$T/fake-hb-noop"
ohb="$(cd "$T/hb-edit" && PATH="$T/shim:$PATH" DEVIN_HEARTBEAT_S=1 DEVIN_BIN="$T/fake-hb-edit" "$R/bin/devin-exec" msg -f "$T/wo.md" -m devin/swe-2-high 2>&1)"; rhb=$?
chk "慢指紋＋有改檔 rc 0" "$rhb" 0
chk "慢指紋第一行仍是開工行" "$(printf '%s\n' "$ohb" | head -1)" "> build · devin/swe-2-high"
chk "慢指紋期間有心跳" "$([ "$(printf '%s\n' "$ohb" | grep -c 'devin 執行中')" -ge 1 ] && echo yes)" yes
ohn="$(cd "$T/hb-noop" && PATH="$T/shim:$PATH" DEVIN_HEARTBEAT_S=1 DEVIN_BIN="$T/fake-hb-noop" "$R/bin/devin-exec" msg -f "$T/wo.md" -m devin/swe-2-high 2>&1)"; rhn=$?
chk "慢指紋＋沒改檔 rc 1" "$rhn" 1
chk "慢指紋＋沒改檔仍判 NOCHANGE" "$(printf '%s\n' "$ohn" | grep -c '^Error: devin-exec: NOCHANGE')" 1
# 審計 F8：指定模型時 plan 不印用不到的階層
o8="$(cd "$T" && DCQ_MODELS=devin "$R/bin/dcq" plan "$T/wo.md" 2>&1)"
chk "plan 指定模型不顯示兜底" "$(printf '%s\n' "$o8" | grep -c '兜底')" 0
chk "plan 指定模型說明不換層" "$(printf '%s\n' "$o8" | grep -c '不換層')" 1
chk "plan 顯示 devin provider 上限 2" "$(printf '%s\n' "$o8" | grep -c 'devin=2')" 1
# 3r 報告寫在「原始工單」旁而非 cwd／快照工單旁 → 也算有交付，不判 NOCHANGE（wo-E3 實例）
mkdir -p "$T/origtask" "$T/srcsnap" "$T/g6" && (cd "$T/g6" && git init -q .)
printf '# report\n' > "$T/origtask/wo.md"; cp "$T/origtask/wo.md" "$T/srcsnap/wo.md"
printf '#!/bin/sh\ncase "$1" in models) echo "swe-2-high [262K context, Free]";; *) echo report > "$(dirname "$DC_ORIG_TASK")/report.md"; echo done;; esac\n' > "$T/fake-report"; chmod +x "$T/fake-report"
(cd "$T/g6" && DC_ORIG_TASK="$T/origtask/wo.md" DEVIN_BIN="$T/fake-report" "$R/bin/devin-exec" msg -f "$T/srcsnap/wo.md" -m devin/swe-2-high >/dev/null 2>&1); chk "報告寫在 ORIG_TASK 旁 → rc 0" "$?" 0
chk "回歸確有寫出 report.md" "$([ -s "$T/origtask/report.md" ] && echo yes)" yes
printf 'ORDER=sub\nMODELS=devin/swe-2-high\n' > "$DCQ_HOME/done/dj.job"; mkdir -p "$DCQ_HOME/logs"
printf '%s\tdevin/swe-2-high\t1\t0\texit\t10\tmid\t0\t0\t0\tdj\t1\t0\n' "$(date +%F_%T)" > "$DCQ_HOME/logs/gaps.tsv"
chk "modes 有 devin 列且嘗試 1" "$("$R/bin/dcq" modes 2>/dev/null | awk -F'\t' '$1=="devin"{print $2}')" 1
[ "$fail" = 0 ] && echo PASS
exit "$fail"
