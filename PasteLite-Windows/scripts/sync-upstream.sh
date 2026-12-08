#!/usr/bin/env bash
# 把本仓库的工作树同步到 monorepo（priset2/pastelite）里的 PasteLite-Windows/ 并推送。
#
#   scripts/sync-upstream.sh "feat(windows): ..." [--dry-run]
#
# 本仓库是 PasteLite-Windows 的独立开发仓库（历史与 monorepo 无关）；
# 远端 main 是唯一真源，所以每次发版/推送都走这个脚本：
# 用 git archive 导出跟踪文件 → 覆盖到 monorepo 克隆的 PasteLite-Windows/ → 提交 → push。
set -euo pipefail

msg="${1:-chore(windows): sync PasteLite-Windows}"
dry=""
[[ "${2:-}" == "--dry-run" ]] && dry=1

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
clone="${PASTELITE_MONOREPO_CLONE:-/tmp/pastelite-monorepo}"
remote="${PASTELITE_MONOREPO_REMOTE:-git@github.com:priset2/pastelite.git}"
export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o ConnectTimeout=15}"

if [[ ! -d "$clone/.git" ]]; then
  echo "== 克隆 monorepo 到 $clone"
  git clone --depth 20 "$remote" "$clone"
else
  git -C "$clone" fetch origin main
  git -C "$clone" checkout -q main
  git -C "$clone" reset -q --hard origin/main
fi

echo "== 导出本仓库跟踪文件"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
git -C "$here" archive --format=tar HEAD | tar -x -C "$tmp"

mkdir -p "$clone/PasteLite-Windows"
rsync -a --delete \
  --exclude '.github/' \
  "$tmp/" "$clone/PasteLite-Windows/"

cd "$clone"
git add -A
if git diff --cached --quiet; then
  echo "== 没有差异，跳过提交"
  exit 0
fi

git diff --cached --stat | tail -3
if [[ -n "$dry" ]]; then
  echo "== dry-run：不提交"
  exit 0
fi

git -c user.name="${GIT_AUTHOR_NAME:-PasteLite}" \
    -c user.email="${GIT_AUTHOR_EMAIL:-dev@pastelite.local}" \
    commit -q -m "$msg"
git push origin main
echo "== 已推送：$(git log --oneline -1)"
