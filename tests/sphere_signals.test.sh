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
unreadable="$work/unreadable"
quoted="$work/quoted"
malformed_kata="$work/malformed kata"
malformed_git="$work/malformed git"
mkdir -p "$primary/.git/worktrees/linked" "$linked/.obsidian" "$plain/.git" "$separate" "$work/git-dir" "$oversize/.git" \
  "$broken/.git" "$unreadable" "$quoted" "$malformed_kata" "$malformed_git/.git"
printf 'gitdir: ../primary checkout/.git/worktrees/linked\n' > "$linked/.git"
printf '../..\n' > "$primary/.git/worktrees/linked/commondir"
printf 'gitdir: %s\n' "$work/git-dir" > "$separate/.git"
printf '[remote "upstream"]\n  url = git@host:org/repo.git\n[remote "fork"]\n  url = https://host/other/repo.git\n' > "$primary/.git/config"
printf '[remote "origin"] url = https://github.com/acme/app.git\n' >> "$primary/.git/config"
printf '[include]\n  path = "%s/.git/config"\n' "$primary" > "$plain/.git/config"
printf '[remote "worktree-only"]\n  url = git@host:wrong/worktree.git\n' > "$primary/.git/worktrees/linked/config"
printf '[remote "separate"]\n  url = git@host:separate/repo.git\n' > "$work/separate-config"
ln -s "$work/separate-config" "$work/git-dir/config"
ln -s "$work/absent-config" "$broken/.git/config"
printf 'project.name = "tools"\n' > "$linked/.kata.toml"
printf '["project"]\n"na\\u006de" = "café # tools" # comment\n' > "$primary/.kata.toml"
printf '"project" . '\''name'\'' = '\''quoted'\''\n' > "$quoted/.kata.toml"
printf 'project.name = "tools"\nproject.name = "wrong"\n' > "$malformed_kata/.kata.toml"
printf '[remote "origin"] url = https://github.com/acme/app.git\n[unterminated\n' > "$malformed_git/.git/config"
ln -s "$linked/.obsidian" "$plain/.obsidian"
mkfifo "$unreadable/.kata.toml"
dd if=/dev/zero of="$oversize/.git/config" bs=65536 count=17 2>/dev/null
primary_remotes() {
  printf 'remote.upstream.url\ngit@host:org/repo.git\0remote.fork.url\nhttps://host/other/repo.git\0'
  printf 'remote.origin.url\nhttps://github.com/acme/app.git\0'
}
{
  printf '1\0'; primary_remotes; printf '\0tools\0'
  printf '0\0'; primary_remotes; printf '\0café # tools\0'
  printf '?\0\0\0'
  printf '?\0\0\0'
  printf '0\0\0\0'
  printf '?\0\0\0'
  printf '?\0\0\0'
  printf '?\0\0\0'
  printf '0\0remote.separate.url\ngit@host:separate/repo.git\0\0\0'
  printf '0\0\0quoted\0'
  printf '0\0\0\0'
} > "$work/want"
printf '%s\0' "$linked" "$primary" "$oversize" "$broken" "$plain" "$unreadable" "$malformed_kata" \
  "$malformed_git" "$separate" "$quoted" "$work/missing" | /bin/sh tools/sphere-signals.sh > "$work/got"
cmp "$work/want" "$work/got"
