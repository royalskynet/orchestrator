# R0 減量盤點

基準：`task/base`＝`fc25759`。本報告只做唯讀分析，不改任何程式；行數以 `wc -l` 為準，`bin/dcq` 目前 3889 行。

## 1. 可刪或可合併項目表（依可刪行數由大到小）

| 路徑／函式名 | 行數 | 證據（呼叫點 grep 指令與輸出） | 風險 | 做法 |
|---|---:|---|---|---|
| test/ 全體共用測試樣板 → `test/lib/harness.sh` | 1450 | `grep -l '\. "\$(dirname "\$0")/env\.sh"' test/*_test.sh \| wc -l` → `94`；`grep -l '^chk()' test/*_test.sh \| wc -l` → `67`；`grep -l '^mkrepo()' test/*_test.sh \| wc -l` → `11`；`grep -l '^mktask()' test/*_test.sh \| wc -l` → `3`；`grep -l '^export DC_ZEN_GATE=' test/*_test.sh \| wc -l` → `66`；`grep -l deep-lint test/*_test.sh \| wc -l` → `72`；`grep -l 'T="\$(mktemp -d' test/*_test.sh \| wc -l` → `94`；`ls test/*_test.sh \| wc -l` → `105` | 低 | 抽 `test/lib/harness.sh`：統一 source `env.sh`、隔離變數、`tmpdir`/trap、`chk`/`ok`/`bad`、`mkrepo`/`mktask`、`stub_bins`；估 90 支×約 16 行＝1450 |
| test/ `baseline-red.txt` 20 支列管失敗測試合併／退役 | 1000 | `awk 'NF && $1 !~ /^#/ {print $1}' test/regress/baseline-red.txt \| while read f; do wc -l test/$f; done \| awk '{s+=$1;n++} END{print n" files "s" lines"}'` → `20 files 2538 lines`（例：`test/dcq_test.sh` 512、`test/dcq_budget_test.sh` 189、`test/wo_e_acceptance_test.sh` 186、`test/dcq_handoff_test.sh` 124） | 高 | 先確認每支列管失敗案例是否仍被 baseline 同主題測試覆蓋；可保留案例併入對應 baseline 測試，重複／失修案例移出，保守估 40%＝1000 |
| test/ 重疊案例合併（contract_isolation↔fail_baseline、gate↔gate_vendored、killgrace↔killscene、attempt↔loop、legacy_snapshot↔orphan_restore） | 204 | 共同非空行數：`test/dcq_contract_isolation_test.sh` vs `test/dcq_fail_baseline_test.sh`＝47；`test/gate_test.sh` vs `test/gate_vendored_test.sh`＝37；`test/dcq_killgrace_test.sh` vs `test/dcq_killscene_test.sh`＝50；`test/dcq_attempt_test.sh` vs `test/dcq_loop_test.sh`＝34；`test/dcq_legacy_snapshot_test.sh` vs `test/dcq_orphan_restore_test.sh`＝36（合計 204） | 中 | 先抽共用 fixture 到 `test/lib/harness.sh`，再合併同義案例，只留差異斷言 |
| bin/oc-stdin-lint | 129 | `grep -rn --exclude-dir=.git --exclude-dir=task 'oc-stdin-lint' . \| grep -v '^./bin/oc-stdin-lint:'` → （空輸出，rc=1） | 中 | 0 個自動呼叫者；若已無手動 lint 需求就刪，否則收進 scripts/ 並在文件標明手動入口 |
| test/dcq_f3e_test.sh 重疊案例 | 120 | `wc -l test/dcq_f3e_test.sh` → `630`；`grep -qx dcq_f3e_test.sh test/regress/baseline.txt; echo $?` → `1`；`grep -nE 'deep-lint wo-verify' test/dcq_f3e_test.sh` → 7 處重複 stub（行 23/83/314/393/457/517/587），其 dc-drift、jm、ask、lsof 案例與既有 dc／dcq 測試重疊 | 中高 | 抽 stub 到共用 fixture，重疊案例併入對應 dc/dc_* 或 dcq_* 測試；估省 120，合併前確認未上 baseline 的新回歸不漏掉 |
| delegate-guard/hooks/test/*.mjs 重複 fixture | 110 | `wc -l delegate-guard/hooks/test/*.mjs` → `497 delegate-guard/hooks/test/delegate-guard.test.mjs`、`274 delegate-guard/hooks/test/devin-mode.test.mjs`，合計 771；`grep -nE 'assert\.\|setPolicy\|mkdtemp\|DEGUARD_' delegate-guard/hooks/test/*.mjs \| wc -l` → `316`（兩檔各自重複 tmp/state/policy 設定與斷言樣板） | 低 | 抽 `delegate-guard/hooks/test/helpers.mjs`：共用 tmp 環境、`setPolicy`、assert 包裝、log 擷取；估省 110 |
| oc-probe/bin/oc-free-check 與 bin/freecheck、bin/freepool-guard 重複通知／金鑰／HTTP | 95 | `grep -nE 'urllib\.request\|hpush\|notify\|OPENCODE_ZEN_API_KEY\|OPENCODE_GO_API_KEY' bin/freecheck bin/freepool-guard oc-probe/bin/oc-free-check` → `bin/freecheck:33: hpush ...`、`bin/freecheck:37-38: OPENCODE_GO_API_KEY / OPENCODE_ZEN_API_KEY.txt`、`bin/freepool-guard:73-74,321-323: urllib.request`、`oc-probe/bin/oc-free-check:72-79: def http`、`217-221: def notify → hpush` | 中 | 抽共用 shell／Python helper（通知、金鑰讀取只經環境或既有檔、HTTP request），各處改呼叫同一份；估省 95 |
| oc-probe/test/* 與 test/oc_probe_semantics_test.sh 重複 fixture | 90 | `wc -l oc-probe/test/*` → `314 total`；`grep -rn 'oc-free-check\|freepool-guard' oc-probe/test` → 7 檔中 6 檔重複 stub freepool-guard／go-sync／dcq（`freepool_notify_test.py:27-29`、`oc_probe_schedule_test.sh:9`、`oc_free_check_gate_test.sh:7-17`、`oc_v2_guard_live_test.sh:23` 同型佈局） | 低 | 抽共用 temp layout＋stub builder，與 `test/oc_probe_semantics_test.sh` 共用；估省 90 |
| test/dc_claude_test.sh ↔ test/dcq_claude_test.sh 完全同檔 | 81 | `cmp -s test/dc_claude_test.sh test/dcq_claude_test.sh && echo SAME` → `SAME`；`wc -l test/dc_claude_test.sh test/dcq_claude_test.sh` → `81`／`81` | 低 | 留一份正本，另一支改為呼叫同一測試（或 symlink 等價入口），省 81 |
| delegate-guard/scripts/replay.mjs | 77 | `grep -rn --exclude-dir=.git --exclude-dir=task 'replay.mjs' . \| grep -v '^./delegate-guard/scripts/replay.mjs:'` → （空輸出，rc=1） | 中高 | 0 自動呼叫；若 DESIGN 回放驗證仍要保留，併入 hooks 的測試／工具入口，否則刪除，省 77 |
| skills/ds-claude/scripts/*-test.sh 共用 runner | 70 | `wc -l skills/ds-claude/scripts/*-test.sh` → `188 total`；`grep -nE 'mktemp\|trap\|fail\(\)' skills/ds-claude/scripts/*-test.sh` → 4 支都重複 `T="$(mktemp -d)"; trap ...` 與 `fail() { echo "FAIL: $*"; exit 1; }`（行 4-8） | 低 | 抽 `test-lib.sh` 提供 tmp、trap、fail、policy 設定；估省 70 |
| bin/wo-new | 42 | `grep -rn --exclude-dir=.git --exclude-dir=task 'wo-new' . \| grep -v '^./bin/wo-new:'` → 僅 `./bin/devin-exec:10:  1 寫工單      wo-new --goal ...`（說明文字，無執行呼叫） | 中 | 無呼叫點；若不做對外手動工具就刪，或併入 bin/wo-verify 的說明／子命令，省 42 |
| bin/dc 與 bin/dcq 重複工具（`_sha1`、zen gate 路徑等） | 12 | `grep -n '^_sha1()' bin/dc bin/dcq` → `bin/dc:454:_sha1() { ... }`、`bin/dcq:734:_sha1() { ... }`（逐字相同）；去註解共同非空行 9 行，含 `ZEN_GATE`、`ZG` 與 sqlite/stat fallback 片段 | 低 | 共用者抽到 `bin/lib-scope.sh` 或新 `lib/dcq/core.sh`，兩支改 source，省 12 |
| bin/drift-check | 24 | `grep -rn --exclude-dir=.git --exclude-dir=task 'drift-check' . \| grep -v '^./bin/drift-check:'` → （空輸出，rc=1） | 中 | 0 呼叫；確認 cron／launchd 是否外部引用後刪，省 24 |
| bin/check-sync-freshness.sh | 20 | `grep -rn --exclude-dir=.git --exclude-dir=task 'check-sync-freshness.sh' . \| grep -v '^./bin/check-sync-freshness.sh:'` → （空輸出，rc=1） | 中 | 0 呼叫；確認 launchd 是否外部引用後刪，省 20 |

合計：1450 + 1000 + 204 + 129 + 120 + 110 + 95 + 90 + 81 + 77 + 70 + 42 + 24 + 20 + 12 = 3524。

## 2. bin/dcq 模組切分表（薄入口＋`lib/dcq/<子命令>.sh` 按需 source）

目前 `bin/dcq` 為 3889 行單檔（141 個函式）。切分後 `bin/dcq` 只留參數解析、`case "$1"` 分派與按需 `source "$LIB/dcq/<模組>.sh"`（約 60 行）；共用函式一律放 `lib/dcq/core.sh`，其餘子命令只 source 自己用到的模組與 `lib/dcq/core.sh`。

| 模組 | 包含函式 | 行數 | 被哪些子命令用到 |
|---|---|---:|---|
| `lib/dcq/core.sh` | `dcq_sock()` `not_in()` `prov_of()` `model_max()` `cool_left()` `job_base_head()` `job_limit_uint()` `job_limits_load()` `die()` `init()` `_sha1()` `hash12()` `now()` `fk()` `mtime()` `mask_file()` `runner_alive()` | 320 | 全部子命令（add/run/start/plan/ask/review/contract/status/doctor/modes/rank/rescan/sync-catalog/cancel/wait/clear/help） |
| `lib/dcq/pool.sh` | `od_model_ok()` `cat_pool()` `rank_free()` `rank_layer()` `pool_sync_zen()` `drop_disabled()` `oc_direct_ok()` `or_alive()` `oc_declared()` `oc_part()` `fp_part()` `of_free_ok()` `oo_part()` `oc_first()` `attempt_max_for_model()` `attempt_amax_for()` `bump_fail()` `reset_fail()` `cool_upstream()` `to_midnight()` `quota_alias_cool()` `cool_quota()` `go_resync()` `zen_resync()` `zen_pool_feed()` `model_listed()` `gone_mark()` `gone_recheck()` `err_sig()` `jobmax_verify()` `fit_pool()` `pref_hits()` `pref_ok()` `take_slot()` `pool_summary()` `pool_alert()` `paid_alert()` `miss_split()` `oc_patch()` `runner_strays()` | 810 | add/plan/run/start/doctor/rank/rescan/sync-catalog/status/wait/help |
| `lib/dcq/snapshot.sh` | `dcq_snap_path()` `dcq_snapshot()` `dcq_ensure_snapshot()` `contract_mode()` `contract_digest()` `contract_rel_ok()` `contract_no_symlink_components()` `contract_copy_one()` `contract_snapshot_inputs()` `contract_manifest_valid()` `contract_scan_task()` `contract_hydrate()` `contract_tree_diff()` `prep_task()` `pick_model()` | 205 | add/plan/run/contract |
| `lib/dcq/add.sh` | `cmd_add()` `dcq_gen_dir()` `ask_cwd_busy()` | 250 | add/ask/contract |
| `lib/dcq/plan.sh` | `cmd_plan()` | 48 | plan |
| `lib/dcq/watch.sh` | `oc_busy()` `tree_sig()` `attempt_empty_digest()` `attempt_untracked_digest()` `attempt_contract_digest()` `attempt_state_line()` `attempt_jqget()` `attempt_same_state()` `attempt_is_descendant()` `attempt_classify()` `attempt_log()` `run_watch_attempt()` `attempt_latest_classification()` `zero_output()` `stall_dump()` `dc_usage_from_out()` `oc_usage()` `oc_session()` `oc_loop()` `mark_drift()` `watch_oc()` `bon_pick()` `bon_run()` `cleanup_to_scope_baseline()` `build_handoff()` | 540 | run/start/status |
| `lib/dcq/job.sh` | `run_job()` `fail_loud()` `wt_reason()` `wt_reason_contract()` `oc_git_cache_gc()` `wt_drop()` `wt_setup()` `wt_restore_job()` `wt_gc()` `worker_verify_s()` `merge_verify_tmo()` `gate_group_alive()` `wt_cwd_pids()` `merge_verify_pgroup()` `wt_finish()` `job_result()` `claim_one()` `worker()` `_pending_has_new()` `re_esc()` `rp_esc()` | 920 | run/start/cancel/wait/status |
| `lib/dcq/run.sh` | `cmd_run()` `_killtree_walk()` `killscene()` `killtree()` `cmd_cancel()` `cmd_start()` `cmd_wait()` `cmd_clear()` | 290 | run/start/cancel/wait/clear |
| `lib/dcq/status.sh` | `cmd_status()` `brief_sanitize()` `brief_lines()` `job_brief()` | 105 | status/wait/ask/review/contract |
| `lib/dcq/ask.sh` | `cmd_ask()` `cmd_review()` | 82 | ask/review |
| `lib/dcq/contract.sh` | `cmd_contract()` | 40 | contract |
| `lib/dcq/doctor.sh` | `cmd_doctor()` | 30 | doctor |
| `lib/dcq/rank.sh` | `modes` 報表（原檔 44-78 行的 awk 區塊）與 `rank` 分派（含 `--of-report`） | 40 | modes/rank |
| `lib/dcq/help.sh` | `cmd_help()` `usage()` | 149 | help／無參數／未知子命令 |
| `bin/dcq` 薄入口 | argv 保存、`DC_TEST_MODE`／`DCQ_MODELS=od`／`DCQ_MODELS=devin` 展開、`case "$1"` source 分派 | 60 | 全部子命令入口 |

模組行數合計 3829 + 入口 60 = 3889，與現行 `bin/dcq` 相符（模組含原檔註解與空行）。切分後 `lib/dcq/core.sh` 為唯一共用層，`lib/dcq/pool.sh` 與 `lib/dcq/snapshot.sh` 不含 `init`／目錄建立，避免唯讀子命令 `modes`／`help` 誤碰佇列狀態。

## 保留（不列入可刪）

`bin/mask-transcript.pl` 為無 node 環境的遮罩退路，`test/dcq_mask_test.sh` 比對 `.mjs` 與 `.pl` 輸出，保留；`bin/gate`、`bin/wo-verify`、`bin/deep-lint`、`bin/lib-scope.sh` 與 `delegate-guard/scripts/verify.mjs`、`session-verify.mjs` 均有實際呼叫鏈，不列入刪減。

TOTAL_REMOVABLE=3524
