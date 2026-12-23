#!/usr/bin/env bash
# 把 Orchestrator 裝到使用者路徑。無 admin 需求，全部 user-level。
set -euo pipefail

REPO="$(cd "$(dirname "$0")" && pwd)"

mkdir -p ~/.local/bin ~/.claude/skills

ln -sfn "$REPO/bin/o" ~/.local/bin/o
ln -sfn "$REPO/bin/o-run" ~/.local/bin/o-run
ln -sfn "$REPO/bin/zen-gate" ~/.local/bin/zen-gate
# PATH 上的 wo-verify 也由本 repo 提供（手動驗收、其他腳本用）。
ln -sfn "$REPO/bin/wo-verify" ~/.local/bin/wo-verify

# skill 安裝到各 agent 客戶端：~/.claude/skills（Claude Code）、~/.agents/skills、~/.codex/skills（Codex CLI）。
# O_SKILL_HOME 可覆寫（空白分隔）；實體目錄先備份進 repo 再連結；冪等。
SKILL_DIRS="${O_SKILL_HOME:-$HOME/.claude/skills $HOME/.agents/skills $HOME/.codex/skills}"
for _d in $SKILL_DIRS; do
  mkdir -p "$_d"
  if [ -d "$_d/o" ] && [ ! -L "$_d/o" ]; then
    mkdir -p "$REPO/.bak"
    mv "$_d/o" "$REPO/.bak/o-$(basename "$(dirname "$_d")")-$(date +%Y%m%d-%H%M%S)"
  fi
  ln -sfn "$REPO/skills/o" "$_d/o"
done

echo "Installed symlinks:"
_skills=""; for _d in $SKILL_DIRS; do _skills="$_skills $_d/o"; done
for t in ~/.local/bin/o ~/.local/bin/o-run ~/.local/bin/zen-gate ~/.local/bin/wo-verify $_skills; do
  ls -l "$t"
  [ -e "$t" ] || { echo "DANGLING: $t"; exit 1; }
done

echo
# wo-verify／deep-lint 已收進 bin/。
for g in wo-verify deep-lint; do
  [ -x "$REPO/bin/$g" ] || { echo "MISSING: $REPO/bin/$g"; exit 1; }
done
echo "  wo-verify／deep-lint：repo 自帶（bin/）"
