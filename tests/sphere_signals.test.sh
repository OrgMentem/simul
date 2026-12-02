#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
primary="$work/primary checkout"
linked="$work/linked checkout"
plain="$work/plain"
separate="$work/separate"
oversize="$work/oversize"
broken="$work/broken"
mkdir -p "$primary/.git/worktrees/linked" "$linked/.obsidian" "$plain" "$separate" "$work/git-dir" "$oversize/.git" "$broken/.git"
printf 'gitdir: ../primary checkout/.git/worktrees/linked\n' > "$linked/.git"
printf '../..\n' > "$primary/.git/worktrees/linked/commondir"
printf 'gitdir: %s\n' "$work/git-dir" > "$separate/.git"
printf '[remote "origin"]\n  url = git@host:org/repo.git\n[remote "fork"]\n  url = https://host/other/repo.git\n' > "$primary/.git/config"
printf '[remote "worktree-only"]\n  url = git@host:wrong/worktree.git\n' > "$primary/.git/worktrees/linked/config"
printf '[remote "separate"]\n  url = git@host:separate/repo.git\n' > "$work/separate-config"
ln -s "$work/separate-config" "$work/git-dir/config"
ln -s "$work/absent-config" "$broken/.git/config"
printf '[project]\nname = "notes"\n' > "$linked/.kata.toml"
ln -s "$linked/.obsidian" "$plain/.obsidian"
mkfifo "$plain/.kata.toml"
dd if=/dev/zero of="$oversize/.git/config" bs=65536 count=17 2>/dev/null
{
  printf '1\0'; cat "$primary/.git/config"; printf '\0'; cat "$linked/.kata.toml"; printf '\0'
  printf '0\0'; cat "$primary/.git/config"; printf '\0\0'
  printf '?\0\0\0'
  printf '?\0\0\0'
  printf '0\0\0\0'
  printf '0\0'; cat "$work/git-dir/config"; printf '\0\0'
  printf '0\0\0\0'
} > "$work/want"
printf '%s\0' "$linked" "$primary" "$oversize" "$broken" "$plain" "$separate" "$work/missing" | /bin/sh tools/sphere-signals.sh > "$work/got"
cmp "$work/want" "$work/got"
