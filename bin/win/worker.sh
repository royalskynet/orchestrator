#!/usr/bin/env bash
# o-run 在 Windows 的執行人：在 WSL2 內用 bubblewrap 隔離後跑 devin 或 claude。
# 用法：worker.sh <devin|claude|check> <model> <工作樹> <git 共用目錄> <交換目錄> <Windows 家目錄>（全是 /mnt/<碟>/… 路徑）
# 沙箱只看得到：系統程式、工作樹（可寫）、git 目錄（唯讀）、該執行人自己的登入檔（唯讀）。
# Windows 與 WSL 的家目錄都不掛載；/run/WSL 不掛載，所以叫不動 Windows 程式。
# check：不跑模型，改在同一個沙箱裡跑 <交換目錄>/prompt 的 bash 內容，給測試用。
set -u
[ $# -eq 6 ] || exit 2
name=$1 model=$2 w=$3 common=$4 x=$5 winhome=$6
fail() { echo "Error: $1" >&2; exit 2; }
command -v bwrap >/dev/null || fail "WSL 缺 bubblewrap"
[ -d "$w" ] && [ -f "$w/.git" ] && [ -d "$common/worktrees" ] && [ -s "$x/prompt" ] || fail "工作樹或交換目錄路徑不對"
gd="$common/worktrees/$(basename "$(tr -d '\r\n' < "$w/.git" | tr '\\' /)")"
[ -f "$gd/HEAD" ] || fail "找不到 $gd"
priv="$(mktemp -d)" || exit 2
trap 'rm -rf "$priv"' EXIT
# 工作樹的 .git 記的是 C:/ 路徑，Linux git 讀不懂；沙箱內換成 /mnt 路徑，原檔不動。
echo "gitdir: $gd" > "$priv/dotgit"
crlf="$(tr -d '\r\n' < "$x/autocrlf" 2>/dev/null)"
resolv="$(readlink -f /etc/resolv.conf)"
h=/home/o
args=(--unshare-all --share-net --die-with-parent --new-session --clearenv
  --ro-bind /usr /usr --ro-bind /etc /etc
  --symlink usr/bin /bin --symlink usr/sbin /sbin --symlink usr/lib /lib --symlink usr/lib64 /lib64
  --proc /proc --dev /dev --tmpfs /tmp --tmpfs /home --dir "$h/bin"
  --ro-bind "$resolv" "$resolv"
  --ro-bind "$common" "$common" --bind "$w" "$w" --ro-bind "$priv/dotgit" "$w/.git" --chdir "$w"
  --setenv HOME "$h" --setenv USER o --setenv LANG C.UTF-8 --setenv TERM dumb
  --setenv PATH "$h/bin:/usr/local/bin:/usr/bin:/bin"
  --setenv GIT_OPTIONAL_LOCKS 0 --setenv GIT_CONFIG_COUNT 2
  --setenv GIT_CONFIG_KEY_0 core.autocrlf --setenv GIT_CONFIG_VALUE_0 "${crlf:-false}"
  --setenv GIT_CONFIG_KEY_1 core.filemode --setenv GIT_CONFIG_VALUE_1 false)
prompt="$(cat "$x/prompt")"
case "$name" in
  devin)
    bin="$(readlink -f "$HOME/.local/share/devin/cli/_versions/current")"
    login="$winhome/AppData/Roaming/devin/credentials.toml"
    [ -x "$bin/bin/devin" ] || fail "WSL 缺 devin"
    [ -f "$login" ] || fail "Windows 端的 devin 未登入"
    args+=(--ro-bind "$bin" /opt/devin --symlink /opt/devin/bin/devin "$h/bin/devin"
      --ro-bind "$login" "$h/.local/share/devin/credentials.toml"
      --bind "$x/logs" "$h/.local/share/devin/cli/logs")
    cmd=(devin --process-model in-process --permission-mode dangerous --respect-workspace-trust false --model "$model" -p "$prompt") ;;
  claude)
    bin="$(readlink -f "$HOME/.local/bin/claude")"; login="$winhome/.claude/.credentials.json"
    [ -x "$bin" ] || fail "WSL 缺 claude：在 WSL 跑 curl -fsSL https://claude.ai/install.sh | bash"
    [ -f "$login" ] || fail "Windows 端的 Claude 未登入"
    # 只給短效權杖：沙箱裡若換發 refreshToken，Windows 端會被登出
    mkdir -m 700 "$priv/claude"
    echo "{$(tr -d '\r\n' < "$login" | grep -oE '"claudeAiOauth" *: *\{[^}]*\}' | sed -E 's/"refreshToken" *: *"[^"]*"/"refreshToken":""/')}" > "$priv/claude/.credentials.json"
    args+=(--unshare-user --uid 1000 --gid 1000 --ro-bind "$bin" "$h/bin/claude" --bind "$priv/claude" "$h/.claude")
    cmd=(claude -p "$prompt" --model "$model" --setting-sources "" --strict-mcp-config --no-session-persistence --dangerously-skip-permissions) ;;
  check) cmd=(bash -c "$prompt") ;;
  *) exit 2 ;;
esac
timeout -k 10 1200 bwrap "${args[@]}" -- "${cmd[@]}" < /dev/null &
pid=$!
# Windows 端砍掉 wsl.exe 不會帶走這裡的程序，所以 o-run 用停止檔通知。
while kill -0 "$pid" 2>/dev/null; do
  if [ -e "$x/stop" ] || [ ! -d "$x" ]; then kill -TERM "$pid" 2>/dev/null; fi
  sleep 1
done
wait "$pid"
