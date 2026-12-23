#!/usr/bin/env bash
# reviewer 子代理的審查執行器：把審查交給 opencode（唯讀 plan agent），只印裁決，不登記。
# 登記由 reviewer 子代理自己跑 review-verdict.js（review-commit-gate 只認 agent_type=reviewer）。
# 用法：reviewer.sh <repo> [--spec <工單檔>]... [--diff "<看改動的指令>"]
# 輸出：第一行 `VERDICT: APPROVE|REJECT` 後接理由；失敗印 `REVIEW-ERROR: <原因>` 並 exit 3（不得當成批准）。
# 環境：DS_REVIEWER_MODEL 指定模型（有設就只用它）；DS_REVIEWER_TIMEOUT 秒數（預設 900）。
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
command -v opencode >/dev/null || { echo "REVIEW-ERROR: 找不到 opencode"; exit 3; }
command -v python3 >/dev/null || { echo "REVIEW-ERROR: 找不到 python3"; exit 3; }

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
prompt="$(python3 -B "$review_py" prompt --repo "$repo" --spec "$spec_list")" || { echo "REVIEW-ERROR: 無法產生審查提示詞"; exit 3; }
if [ -n "$diffcmd" ]; then
  prompt="$prompt
Command to inspect the changes: $diffcmd"
else
  prompt="$prompt
Command to inspect the changes: git diff \"\$(cat task/base)\" -- . ':(exclude)task', then inspect untracked files listed by git status --short."
fi

out="$(mktemp -t reviewer.XXXXXX)"
log="$(mktemp -t reviewer-log.XXXXXX)"
judged="$(mktemp -t reviewer-judge.XXXXXX)"
trap 'rm -f "$out" "$log" "$judged"' EXIT

limit_kind='usage limit|quota|rate[ -]limit'
limit_error="($limit_kind)( (has been|was|is))? (exceeded|exhausted|reached)|(exceeded|exhausted|reached|hit) ((your|the) (current )?)?($limit_kind)|insufficient_quota|quota_exceeded|rate_limit_(exceeded|error)|too many requests"
http_429='(HTTP(/[0-9.]+)?([[:blank:]]+error)?|status([ _-]?code)?"?|error)([[:blank:]]*[:=][[:blank:]]*|[[:blank:]]+)429'
unavailable_pattern="model not found|ProviderModelNotFound|Model access is disabled|unauthorized|(^|[^[:alnum:]_])($limit_error|$http_429)([^[:alnum:]_]|$)"

if [ -n "${DS_REVIEWER_MODEL:-}" ]; then
  models=("$DS_REVIEWER_MODEL")
  pinned=1
else
  models=("opencode-go/deepseek-v4.1-flash" "opencode/deepseek-v4.1-flash-free")
  pinned=0
fi

# opencode 2.x 移除 --pure，--log-level 只收小寫；1.x 只收大寫。
oc_flags=(--log-level ERROR --pure)
opencode --version 2>/dev/null </dev/null | grep -qE '(^|[^0-9.])([2-9]|[1-9][0-9]+)\.[0-9]+\.' && oc_flags=(--log-level error)

actual=""
last_rc=0
for m in "${models[@]}"; do
  : > "$out"; : > "$log"
  (
    cd "$repo" || exit 127
    perl -e 'my $t = shift; alarm $t; exec @ARGV or exit 127' "${DS_REVIEWER_TIMEOUT:-900}" \
      opencode run --print-logs "${oc_flags[@]}" --agent plan -m "$m" "$prompt"
  ) </dev/null > "$out" 2> "$log"
  rc=$?
  last_rc=$rc
  if [ "$rc" = 0 ]; then actual="$m"; break; fi
  if [ "$pinned" = 0 ]; then
    unavailable="$(grep -iEm1 "$unavailable_pattern" "$log" 2>/dev/null | cut -c1-80 || true)"
    [ -n "$unavailable" ] && continue
  fi
  echo "REVIEW-ERROR: opencode rc=${rc}（142=逾時）"
  exit 3
done
[ -n "$actual" ] || { echo "REVIEW-ERROR: opencode rc=${last_rc}（142=逾時）"; exit 3; }

python3 -B "$review_py" judge --repo "$repo" --reply "$out" > "$judged" 2>&1
judge_rc=$?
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
