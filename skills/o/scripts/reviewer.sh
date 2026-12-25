#!/usr/bin/env bash
# reviewer 子代理的審查執行器：把審查交給 devin，只印裁決，不登記。
# 登記由 reviewer 子代理自己跑 review-verdict.js（review-commit-gate 只認 agent_type=reviewer）。
# 用法：reviewer.sh <repo> [--spec <工單檔>]... [--diff "<看改動的指令>"]
# 輸出：第一行 `VERDICT: APPROVE|REJECT` 後接理由；失敗印 `REVIEW-ERROR: <原因>` 並 exit 3（不得當成批准）。
# 環境：DS_REVIEWER_MODEL 指定模型（有設就只用它）；DS_REVIEWER_TIMEOUT 秒數（預設 720，逾時後另有 360 秒交結論）；O_REVIEW_CONFIG 隔離用的 devin 設定檔。
set -u
repo="${1:-}"; shift || true
specs=(); diffcmd=""
while [ $# -gt 0 ]; do
  case "$1" in
    --spec) specs+=("${2:-}"); shift 2 ;;
    --diff) diffcmd="${2:-}"; shift 2 ;;
    *) echo "REVIEW-ERROR: 未知參數 $1"; exit 3 ;;
  esac
done
[ -n "$repo" ] && [ -d "$repo" ] || { echo "REVIEW-ERROR: repo 不存在：${repo:-（沒給）}"; exit 3; }
current_branch="$(git -C "$repo" branch --show-current 2>/dev/null || true)"
case "$current_branch" in
  o-*) [ "${O_RUN_REVIEW:-}" = 1 ] || { echo "REVIEW-ERROR: o-run 工單只准由 o-run 審查一次"; exit 3; } ;;
esac
command -v devin >/dev/null || { echo "REVIEW-ERROR: 找不到 devin"; exit 3; }
command -v python3 >/dev/null || { echo "REVIEW-ERROR: 找不到 python3"; exit 3; }
repo_real="$(cd -P "$repo" 2>/dev/null && pwd)" || { echo "REVIEW-ERROR: repo 路徑無法解析"; exit 3; }
common="$(git -C "$repo" rev-parse --git-common-dir 2>/dev/null)" || { echo "REVIEW-ERROR: 找不到 git common dir"; exit 3; }
case "$common" in
  /*) common_real="$(cd -P "$common" 2>/dev/null && pwd)" ;;
  *) common_real="$(cd -P "$repo_real/$common" 2>/dev/null && pwd)" ;;
esac
[ -n "$common_real" ] || { echo "REVIEW-ERROR: git common dir 路徑無法解析"; exit 3; }

script_location="${BASH_SOURCE[0]}"
while [ -L "$script_location" ]; do
  script_link="$(readlink "$script_location")"
  case "$script_link" in
    /*) script_location="$script_link" ;;
    *) script_location="$(dirname "$script_location")/$script_link" ;;
  esac
done
script_dir="$(cd "$(dirname "$script_location")" 2>/dev/null && pwd -P)"
skill_home="$(cd "$script_dir/.." 2>/dev/null && pwd -P)"
review_py="$skill_home/scripts/ds-review.py"
review_reference="$skill_home/references/review-prompt.md"
[ -s "$review_py" ] || { echo "REVIEW-ERROR: 缺 scripts/ds-review.py"; exit 3; }
[ -s "$review_reference" ] || { echo "REVIEW-ERROR: 缺 references/review-prompt.md"; exit 3; }

if [ "${#specs[@]}" -gt 0 ]; then
  spec_list="${specs[*]}"
else
  spec_list="task/SPEC.md task/scope.txt task/verify.sh"
fi
review_timeout="${DS_REVIEWER_TIMEOUT:-720}"
wrapup_timeout="${DS_REVIEWER_WRAPUP_TIMEOUT:-360}"
prompt="$(python3 -B "$review_py" prompt --repo "$repo" --spec "$spec_list")" || { echo "REVIEW-ERROR: 無法產生審查提示詞"; exit 3; }
if [ -n "$diffcmd" ]; then
  prompt="$prompt
Command to inspect the changes: $diffcmd"
else
  prompt="$prompt
Command to inspect the changes: git diff \"\$(cat task/base)\" -- . ':(exclude)task', then inspect untracked files listed by git status --short."
fi
prompt="$prompt
Time budget: the total timeout is ${review_timeout} seconds. Produce the final JSON before half of that time has elapsed. Wrap every command that may take a long time with timeout 60. Do not rerun the full test suite; full verification is run externally."
if [ "${O_RUN_REVIEW:-}" = 1 ]; then
  prompt="$prompt
This is the ONLY REVIEW ROUND. There is no next review round; after this review, only mechanical verification will run. Therefore list every real defect in this single pass. Add one extra string field \"check\" to every blocker: a single-line bash command, run from the repository root, that exits non-zero while the defect exists and exits 0 once it is fixed. It is executed as is, so test the behaviour, not the wording of the code, accept any correct fix, use mktemp -d for scratch files, and finish within 60 seconds. Run it yourself first and confirm it fails now. If a defect has no executable check, mention it only in notes."
fi

out="$(mktemp -t reviewer.XXXXXX)"
log="$(mktemp -t reviewer-log.XXXXXX)"
judged="$(mktemp -t reviewer-judge.XXXXXX)"
list_before="$(mktemp -t reviewer-list-before.XXXXXX)"
list_after="$(mktemp -t reviewer-list-after.XXXXXX)"
list_tmp="$(mktemp -d -t reviewer-list-tmp.XXXXXX)"
list_tmp="$(cd -P "$list_tmp" 2>/dev/null && pwd)"
child=""
trap '[ -z "$child" ] || kill -TERM "$child" 2>/dev/null; rm -f "$out" "$log" "$judged" "$list_before" "$list_after"; [ -z "$list_tmp" ] || rm -rf "$list_tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

limit_kind='usage limit|quota|rate[ -]limit'
limit_error="($limit_kind)( (has been|was|is))? (exceeded|exhausted|reached)|(exceeded|exhausted|reached|hit) ((your|the) (current )?)?($limit_kind)|reached free model rate|insufficient[ _]quota|quota_exceeded|rate_limit_(exceeded|error)|too many requests"
http_429='(HTTP(/[0-9.]+)?([[:blank:]]+error)?|status([ _-]?code)?"?|error)([[:blank:]]*[:=][[:blank:]]*|[[:blank:]]+)429'
unavailable_pattern="model not found|ProviderModelNotFound|Model access is disabled|unauthorized|(^|[^[:alnum:]_])($limit_error|$http_429)([^[:alnum:]_]|$)"

if [ -n "${DS_REVIEWER_MODEL:-}" ]; then
  models=("$DS_REVIEWER_MODEL")
  pinned=1
else
  read -r -a models <<< "${O_MODELS:-swe-2-1-high deepseek-v4-flash-high}"
  pinned=0
fi

sbx_escape() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }
review_cmd=()
build_review_cmd() {
  local m="$1" prompt_text="${2:-$prompt}" resume_id="${3:-}" action="${4:-review}" os h profile rp cp d1 d2 d3 d tp ds devin_state
  local resume_args=() config_args=()
  if [[ "$m" =~ ^(sonnet|haiku)$ ]]; then case "$action" in review)
    [ -z "$resume_id" ] && build_review_cmd "$m" "" "" sandbox || return 1
    [ "${#review_cmd[@]}" -gt 0 ] && d="" || d=ro
    review_cmd+=(bash "$(dirname "$review_py")/claude-run.sh" "$m" "$prompt_text" $d); return ;;
  esac; fi
  [ ! -s "${O_REVIEW_CONFIG:-}" ] || config_args=(--config "$O_REVIEW_CONFIG")
  [ -z "$resume_id" ] || resume_args=(-r "$resume_id")
  os="$(uname -s 2>/dev/null)"
  h="${HOME:-}"
  [ -n "$h" ] && [ -d "$h" ] && h="$(cd -P "$h" && pwd)"
  devin_state="$h/.local/share/devin"
  if [ -d "$devin_state" ]; then devin_state="$(cd -P "$devin_state" && pwd)"; fi
  case "$os" in
    Darwin)
      command -v sandbox-exec >/dev/null 2>&1 || return 1
      rp="$(sbx_escape "$repo_real")"; cp="$(sbx_escape "$common_real")"
      d1="$(sbx_escape "$h/.claude/projects")"; d2="$(sbx_escape "$h/.creds")"; d3="$(sbx_escape "$h/.ssh")"
      if [ "$action" = list ]; then
        tp="$(sbx_escape "$list_tmp")"; ds="$(sbx_escape "$devin_state")"
        profile="(version 1)(allow default)(deny file-write*)(allow file-write* (literal \"/dev/null\"))(allow file-write* (subpath \"$tp\"))(allow file-write* (subpath \"$ds\"))(deny file-write* (subpath \"$rp\"))(deny file-write* (subpath \"$cp\"))(deny file-read* file-write* (subpath \"$d1\"))(deny file-read* file-write* (subpath \"$d2\"))(deny file-read* file-write* (subpath \"$d3\"))"
        review_cmd=(sandbox-exec -p "$profile" env TMPDIR="$list_tmp" devin list --format json)
      else
        profile="(version 1)(allow default)(deny file-write* (subpath \"$rp\"))(deny file-write* (subpath \"$cp\"))(deny file-read* file-write* (subpath \"$d1\"))(deny file-read* file-write* (subpath \"$d2\"))(deny file-read* file-write* (subpath \"$d3\"))"
        review_cmd=(sandbox-exec -p "$profile")
        [ "$action" = sandbox ] || review_cmd+=(devin ${config_args[@]+"${config_args[@]}"} ${resume_args[@]+"${resume_args[@]}"} --permission-mode dangerous --respect-workspace-trust false --model "$m" -p "$prompt_text")
      fi
      ;;
    Linux)
      command -v bwrap >/dev/null 2>&1 || return 1
      if [ "$action" = list ]; then
        review_cmd=(bwrap --die-with-parent --ro-bind / / --dev-bind /dev /dev)
      else
        review_cmd=(bwrap --die-with-parent --dev-bind / / --ro-bind "$repo_real" "$repo_real" --ro-bind "$common_real" "$common_real")
      fi
      for d in "$h/.claude/projects" "$h/.creds" "$h/.ssh"; do
        [ -n "$d" ] && [ -d "$d" ] && review_cmd+=(--tmpfs "$d")
      done
      if [ "$action" = list ]; then
        [ ! -d "$devin_state" ] || review_cmd+=(--bind "$devin_state" "$devin_state")
        review_cmd+=(--bind "$list_tmp" "$list_tmp" env TMPDIR="$list_tmp" devin list --format json)
      elif [ "$action" != sandbox ]; then
        review_cmd+=(devin ${config_args[@]+"${config_args[@]}"} ${resume_args[@]+"${resume_args[@]}"} --permission-mode dangerous --respect-workspace-trust false --model "$m" -p "$prompt_text")
      fi
      ;;
    *)
      if [ "$action" = list ]; then
        review_cmd=(env TMPDIR="$list_tmp" devin list --format json)
      elif [ "$action" = sandbox ]; then
        review_cmd=()
      else
        review_cmd=(devin ${config_args[@]+"${config_args[@]}"} ${resume_args[@]+"${resume_args[@]}"} --permission-mode normal --respect-workspace-trust false --model "$m" -p "$prompt_text")
      fi
      ;;
  esac
}

timeout_perl='use POSIX qw(setsid WNOHANG);
my $timeout = shift;
my $pid = fork();
if (!defined $pid) { exit 127 }
if ($pid == 0) {
  setsid();
  exec @ARGV or exit 127;
}
$SIG{TERM} = sub { kill -15, $pid; exit 143 };
$SIG{INT} = sub { kill -15, $pid; exit 130 };
$SIG{ALRM} = sub {
  kill -15, $pid;
  for (1..20) {
    my $done = waitpid($pid, WNOHANG);
    exit 142 if $done == $pid;
    select(undef, undef, undef, 0.05);
  }
  kill -9, $pid;
  waitpid($pid, 0);
  exit 142;
};
alarm $timeout;
waitpid($pid, 0);
my $status = $?;
if ($status & 127) { exit(128 + ($status & 127)) }
exit($status >> 8);'

run_rc=0
run_review_attempt() {
  local limit="$1" rc
  shift
  (
    cd "$repo" || exit 127
    exec perl -e "$timeout_perl" "$limit" "$@"
  ) </dev/null > "$out" 2> "$log" &
  child=$!
  wait "$child"
  rc=$?
  child=""
  run_rc="$rc"
}

capture_list() {
  local target="$1"
  shift
  : > "$target"
  (
    cd "$repo" || exit 127
    exec perl -e "$timeout_perl" 15 "$@"
  ) </dev/null > "$target" 2>/dev/null
}

new_review_id() {
  python3 - "$list_before" "$list_after" <<'PY'
import json
import sys

try:
    with open(sys.argv[1], encoding="utf-8") as handle:
        before = json.load(handle)
    with open(sys.argv[2], encoding="utf-8") as handle:
        after = json.load(handle)
    if not isinstance(before, list) or not isinstance(after, list):
        raise ValueError("session list is not an array")
    before_ids = set()
    for item in before:
        if isinstance(item, dict) and isinstance(item.get("id"), str):
            before_ids.add(item["id"])
    for item in after:
        if not isinstance(item, dict):
            continue
        session_id = item.get("id")
        if isinstance(session_id, str) and session_id and session_id not in before_ids:
            print(session_id)
            sys.exit(0)
except Exception:
    pass
sys.exit(1)
PY
}

# 接回剛才那個審查會話要一次輸出；認不出是哪個會話就不接，免得接到別人的
resume_review() { # <模型> <提示>
  local new_id
  capture_list "$list_after" ${list_cmd[@]+"${list_cmd[@]}"} && [ "$list_before_ok" = 1 ] || return 1
  new_id="$(new_review_id)" || return 1
  # 只是交結論：高推理檔會悶想到逾時、一字不出；12-26 拿 3 個這樣逾時的舊會話改用同系列低檔，36–148 秒都交件
  build_review_cmd "${1/%swe-2-1-high/swe-2-1-low}" "$2" "$new_id" || return 1
  : > "$out"; : > "$log"
  run_review_attempt "$wrapup_timeout" ${review_cmd[@]+"${review_cmd[@]}"}
  [ "$run_rc" = 0 ]
}

actual=""
last_rc=0
for m in "${models[@]}"; do
  : > "$out"; : > "$log"
  build_review_cmd "$m" "$prompt" "" list || { echo "REVIEW-ERROR: $(uname -s 2>/dev/null) 沒有可用的審查沙箱"; exit 3; }
  list_cmd=("${review_cmd[@]}")
  build_review_cmd "$m" "$prompt" || { echo "REVIEW-ERROR: $(uname -s 2>/dev/null) 沒有可用的審查沙箱"; exit 3; }
  list_before_ok=0
  capture_list "$list_before" ${list_cmd[@]+"${list_cmd[@]}"} && list_before_ok=1
  run_review_attempt "$review_timeout" ${review_cmd[@]+"${review_cmd[@]}"}
  rc="$run_rc"
  last_rc=$rc
  if [ "$rc" = 0 ]; then actual="$m"; break; fi
  if [ "$rc" = 142 ]; then
    wrap_prompt="Time is up. Do not execute any more tools. Based only on what you have already inspected, immediately output the final JSON in exactly the format originally requested. Write unproven concerns only in notes. If you have not finished reading the complete diff and have not found any provable blocker, do not output JSON; output exactly one line containing only INCOMPLETE. If you have found at least one provable blocker, output the final JSON as usual even if the review is incomplete."
    resume_review "$m" "$wrap_prompt" || { echo "REVIEW-ERROR: devin rc=142（142=逾時）"; exit 3; }
    if grep -qE '^[[:space:]]*INCOMPLETE[[:space:]]*$' "$out"; then
      echo "REVIEW-ERROR: 逾時且審查沒看完"
      exit 3
    fi
    actual="$m"
    break
  fi
  if [ "$pinned" = 0 ] && grep -iqE "$unavailable_pattern" "$out" "$log" 2>/dev/null; then
    continue
  fi
  echo "REVIEW-ERROR: devin rc=${rc}（142=逾時）"
  exit 3
done
[ -n "$actual" ] || { echo "REVIEW-ERROR: 模型都沒額度或不可用（${models[*]}，rc=${last_rc}）"; exit 6; }

judge_cmd=(python3 -B "$review_py" judge --repo "$repo_real" --reply "$out")
# 退件附的檢查是模型寫的指令，只在審查用的唯讀沙箱裡重跑；沒有沙箱的平台不跑
if [ "${O_RUN_REVIEW:-}" = 1 ] && build_review_cmd "$actual" "" "" sandbox && [ "${#review_cmd[@]}" -gt 0 ]; then
  judge_cmd=("${review_cmd[@]}" "${judge_cmd[@]}" --run-checks)
fi
"${judge_cmd[@]}" > "$judged" 2>&1
judge_rc=$?
# 結論已經寫完、只是格式壞掉：請同一個會話重印一次，不是重審
if [ "$judge_rc" = 4 ] && detail="$(sed -n 's/^INVALID: //p' "$judged" | tail -1)" &&
  resume_review "$actual" "Your final JSON was rejected by the parser: ${detail}. Do not execute any tools and do not review again. Output the same findings once more as one valid fenced json block, exactly in the format originally requested, with nothing after it. Do not add, drop or change any finding."; then
  "${judge_cmd[@]}" > "$judged" 2>&1
  judge_rc=$?
fi
if [ "$judge_rc" = 4 ]; then
  detail="$(sed -n 's/^INVALID: //p' "$judged" | tail -1)"
  if [ -n "$detail" ]; then
    echo "REVIEW-ERROR: 審查模型回覆無效（${detail}）"
  else
    echo "REVIEW-ERROR: 審查模型回覆無效"
  fi
  exit 3
fi
if [ "$judge_rc" != 0 ] && [ "$judge_rc" != 5 ]; then
  echo "REVIEW-ERROR: review judge exit ${judge_rc}"
  exit 3
fi
verdict="$(sed -n 's/^VERDICT: //p' "$judged" | tail -1)"
case "$verdict" in
  APPROVE|REJECT) ;;
  *) echo "REVIEW-ERROR: 審查模型回覆沒有有效裁決"; exit 3 ;;
esac
echo "VERDICT: $verdict"
sed -E '/^VERDICT: /d' "$judged"
