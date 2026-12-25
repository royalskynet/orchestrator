#!/usr/bin/env bash
# o-run 的平台差異：Windows/WSL 啟停、進展偵測與本機憑證沙箱。
# 由 bin/o-run 在決定 root 後 source；不直接執行。
[ ! -e "${HOME:-}/.local/share/o/off/${CLAUDE_CODE_SESSION_ID:-none}" ] || { echo "o-run：使用者已用 /o-off 關閉這個 session 的派工。自己做，或用 Agent 派 Sonnet、Haiku" >&2; exit 2; }
win=0
case "$(uname -s 2>/dev/null)" in
  MINGW*|MSYS*) win=1; PATH="$root/bin/win:$PATH"; export PATH ;;
esac
sandbox=()
worker_cmd=()
xdir=

descendants() { local c; for c in $(pgrep -P "$1" 2>/dev/null); do echo "$c"; descendants "$c"; done; }

wslp() {
  local p d
  p="$(cygpath -am "$1")" || return
  case "$p" in
    [A-Za-z]:*)
      d="$(printf '%s' "${p%%:*}" | tr 'A-Z' 'a-z')"
      printf '/mnt/%s%s\n' "$d" "${p#?:}"
      ;;
    *) printf '%s\n' "$p" ;;
  esac
}

devin_progress() {
  local n=0 f p c
  if [ "$win" = 1 ]; then
    for f in "$xdir"/logs/*.log; do
      [ -e "$f" ] || continue
      c=$(grep -Eo 'Saved [0-9]+ message nodes|Permission decision for tool|GetChatMessage|toolbox::tools' "$f" 2>/dev/null | wc -l)
      n=$((n + c))
    done
    echo "$n"
    return
  fi
  for p in $(descendants "$1"); do for f in "${HOME:-}"/.local/share/devin/cli/logs/devin_*_"$p".log; do
    [ ! -e "$f" ] || n=$((n + $(grep -Ec 'Saved [0-9]+ message nodes|Permission decision for tool|GetChatMessage|toolbox::tools' "$f" 2>/dev/null)))
  done; done
  echo "$n"
}

prepare_win_worker() {
  xdir="$(mktemp -d "$ticket/.win.XXXXXX")" || return 2
  mkdir "$xdir/logs" || return 2
  printf '%s' "$1" > "$xdir/prompt" || return 2
  git -C "$w" config --get core.autocrlf > "$xdir/autocrlf" 2>/dev/null || :
}

build_win_worker() {
  local common name="$exec_name"; ! is_claude || name=claude
  common="$(git -C "$w" rev-parse --git-common-dir 2>/dev/null)" || return 2
  case "$common" in
    /*|[A-Za-z]:*) ;;
    *) common="$(cd -P "$w/$common" 2>/dev/null && pwd)" || return 2 ;;
  esac
  worker_cmd=(env MSYS_NO_PATHCONV=1 WSL_UTF8=1 wsl.exe -d "${O_WSL_DISTRO:-Debian}" -- bash "$(wslp "$root/bin/win/worker.sh")" "$name" "$devin_model" "$(wslp "$w")" "$(wslp "$common")" "$(wslp "$xdir")" "$(wslp "$HOME")")
}

# worker 專用設定：不匯入給主 session 的規則、skills、hooks（Devin 預設會匯入 ~/.claude），只留保護區 hook。
# 每次另產一份，因為 Devin 會把登入組織寫回 --config 指到的檔。
lean_config() {
  local cfg="${HOME:-}/.config/devin/config.json"
  [ -f "$cfg" ] || { cfg="$work/empty.json"; echo '{}' > "$cfg"; }
  jq '{version: (.version // 1), devin, shell, theme_mode, permission_mode,
    hooks: {PreToolUse: [.hooks.PreToolUse[]? | .hooks |= map(select(.command // "" | contains("protected-zones"))) | select(.hooks != [])]},
    read_config_from: (["claude","cursor","windsurf","copilot","codex","kiro","zed","opencode","cloud"] | map({(.): false}) | add)}
    | with_entries(select(.value != null))' "$cfg" > "$work/devin.json" || { echo "o-run：產生 worker 設定失敗（需要 jq）" | tee -a "$log"; return 2; }
}

# 動工前的驗收若是腳本自己寫壞，派出去只會空轉
verify_broken() {
  grep -aE 'verify\.sh: line [0-9]+: (.*(unbound variable|command not found|syntax error)|cd[^:]*: No such file)' "$vout" | head -1
}

wt_path() {
  git -C "$repo" worktree list --porcelain | awk -v b="refs/heads/$branch" '/^worktree /{p=substr($0,10)} $0=="branch "b{print p; exit}'
}

# 範圍檢查直接比 main，別張工單先合併就會誤判
ticket_lint() {
  grep -nE "diff --name-only [\"']?main[\"']?( |\$|[|;)])" "$1" | head -1
}

# 讓 worker 看得到驗收標準；正式驗收用 $copy，這份改了沒用
verify_hint() {
  echo "動工前的驗收結果："
  tail -n 40 "$vout" 2>/dev/null
  [ "$win" != 1 ] || { echo "驗收腳本內容（正式驗收由外部執行）："; cat "$copy"; return 0; }
  cp "$copy" "$hint/verify.sh"
  echo
  echo "驗收腳本的副本在 $hint/verify.sh（改它沒有用，正式驗收用另一份）。改完在工作區跑 bash $hint/verify.sh。通過就立刻結束，不要再加檢查。沒過就修；若失敗和你的改動無關，寫明是哪一條與原因，然後結束。"
}

# 審查退件附的檢查併進驗收。存在工單目錄，中斷後重跑也不會漏
load_checks() {
  mv "$copy" "$work/spec.sh" && cp "$ticket/review-checks.sh" "$work/checks.sh" && cp "$work/spec.sh" "$work/checks.sh" "$hint/" || return 1
  { printf 'bash %q && ' "$work/spec.sh"; printf '%q ' ${sandbox[@]+"${sandbox[@]}"} bash "$work/checks.sh"; } > "$copy"
  echo "bash $hint/spec.sh && bash $hint/checks.sh" > "$hint/verify.sh"
}

# 每一項都由機器重現過才自動修；有一項不行就交回 planner
adopt_checks() {
  local c
  [ "$(grep -c '^BLOCK ' "$work/review.out")" = "$(grep -c '^CHECK ' "$work/review.out")" ] || return 1
  { while IFS= read -r c; do echo "timeout -k 5 120 bash -c $c || { echo 審查項目沒過：$c; bad=1; }"; done < <(sed -n 's/^CHECK //p' "$work/review.out"); echo 'exit ${bad:-0}'; } > "$ticket/review-checks.sh"
  load_checks || return 1
  if run_verify; then return 1; fi
  { echo "審查找到以下缺陷，每一項都已重現。修根因，不要只讓檢查通過："; grep '^BLOCK ' "$work/review.out"; tail -n 30 "$vout"; } > "$work/m" && mv "$work/m" "$vout"
}

# 使用者定的換手順序：Devin 兩個模型 → 問使用者 → Claude；明說不要 Claude 才用 Luna。
# 同意的範圍是當次 session：用 O_MODELS=sonnet|haiku 跑過一次就記住，之後的工單 Devin 沒額度直接接 Claude。
pick_models() {
  local sid="${CLAUDE_CODE_SESSION_ID:-}" ok; ok="${HOME:-}/.local/share/o/claude-ok/$sid"
  case "$sid:${O_MODELS:-}" in ?*:sonnet|?*:haiku) mkdir -p "${ok%/*}" && echo "$O_MODELS" > "$ok" ;; esac
  models="${O_MODELS:-swe-2-1-high deepseek-v4-flash-high $([ -z "$sid" ] || cat "$ok" 2>/dev/null)}"
  unset O_MODELS; read -r devin_model fallback_models <<< "$models"
}
is_claude() { [[ "$devin_model" =~ ^(sonnet|haiku)$ ]]; }
no_quota() {
  local ask="先問使用者要不要由 Claude 接手。同意，或問不到人得自己決定，都用 O_MODELS=sonnet（小活用 haiku）重跑同一條指令；使用者明說不要 Claude，才用 O_MODELS=gpt-6-luna-high"
  [[ ! "$models" =~ sonnet|haiku ]] || ask="Claude 也沒額度，等恢復後用同一條指令重跑；要改用 O_MODELS=gpt-6-luna-high 得先問使用者"
  die 6 "模型沒額度（${models}），成果保留。$ask $(grep -oE 'resets? (in )?[^.]*' "$log" | tail -1)"
}

build_worker_cmd() {
  local prompt="$1"
  worker_cmd=()
  if [ "$win" = 1 ]; then
    prepare_win_worker "$prompt" || return 2
    build_win_worker
  elif is_claude; then
    [ -z "$resume" ] || prompt="$base"$'\n\n'"$prompt"  # Claude 每次都是新會話
    worker_cmd=(${sandbox[@]+"${sandbox[@]}"} bash "$root/skills/o/scripts/claude-run.sh" "$devin_model" "$prompt")
  else
    lean_config || return 2
    worker_cmd=(${sandbox[@]+"${sandbox[@]}"} devin --config "$work/devin.json" --permission-mode dangerous --respect-workspace-trust false --model "$devin_model" ${resume:+-c} -p "$prompt")
  fi
}

stop_worker() {
  if [ "$win" = 1 ]; then
    [ -z "$xdir" ] || touch "$xdir/stop" 2>/dev/null
  else
    [ -z "${1:-}" ] || kill -TERM "$1" 2>/dev/null
  fi
}

select_sandbox() {
  local h profile d os
  h="${HOME:-}"
  [ -n "$h" ] && [ -d "$h" ] && h="$(cd -P "$h" && pwd)"
  os="$(uname -s 2>/dev/null)"
  case "$os" in
    Darwin)
      profile="(version 1)(allow default)(deny file-read* file-write* (subpath \"$h/.claude/projects\"))(deny file-read* file-write* (subpath \"$h/.creds\"))(deny file-read* file-write* (subpath \"$h/.ssh\"))"
      sandbox=(sandbox-exec -p "$profile")
      ;;
    Linux)
      command -v bwrap >/dev/null 2>&1 || { echo "o-run：找不到 bwrap（bubblewrap），不跑沒有沙箱的 worker" >&2; exit 2; }
      sandbox=(bwrap --dev-bind / /)
      IFS=: read -r -a extra_deny <<< "${O_SANDBOX_DENY:-}"
      for d in "$h/.claude/projects" "$h/.creds" "$h/.ssh" ${extra_deny[@]+"${extra_deny[@]}"}; do
        [ -n "$d" ] && [ -d "$d" ] && sandbox+=(--tmpfs "$d")
      done
      if [ -d /run/WSL ]; then
        sandbox+=(--tmpfs /run/WSL --unsetenv WSL_INTEROP)
        [ -d /proc/sys/fs/binfmt_misc ] && sandbox+=(--tmpfs /proc/sys/fs/binfmt_misc)
      fi
      ;;
    MINGW*|MSYS*) ;;
    *) echo "o-run：$os 沒有可用的憑證沙箱" >&2; exit 2 ;;
  esac
}
