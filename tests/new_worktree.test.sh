#!/bin/bash
# The check behind the new-agent form's Worktree pill (lib/new_worktree.luau) on
# real folders: which ones omp can make a worktree from, that it runs no
# program of the repository's config, and that a hung Git ends at a deadline.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d "${TMPDIR:-/tmp}/simul-worktree.XXXXXX")
tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_CEILING_DIRECTORIES="$tmp"
mkdir "$tmp/plugin"
cp -R lib "$tmp/plugin/lib"
echo 'print(require("./lib/new_worktree").SCRIPT)' > "$tmp/plugin/script.luau"
echo 'print(require("./lib/deadline").WRAPPER)' > "$tmp/plugin/wrapper.luau"
luau "$tmp/plugin/script.luau" > "$tmp/script"
luau "$tmp/plugin/wrapper.luau" > "$tmp/wrapper"
ask() { /bin/sh -c "$(cat "$tmp/script")" simul-worktree "$1"; }
is() { # NAME WANT GOT
	[ "$2" = "$3" ] || { printf 'FAIL new worktree: %s: want %s, got %s\n' "$1" "$2" "$3"; exit 1; }
	printf 'ok new worktree: %s\n' "$1"
}
commit() { git -C "$1" -c user.name=t -c user.email=t@t commit -q --allow-empty -m x; }

mkdir "$tmp/plain" "$tmp/unborn" "$tmp/main" "$tmp/bare" "$tmp/main app"
is "no Git" none "$(ask "$tmp/plain")"
is "no such folder" gone "$(ask "$tmp/nowhere")"
git init -q "$tmp/unborn"
is "no commit" empty "$(ask "$tmp/unborn")"
git init -q "$tmp/main" && commit "$tmp/main"
mkdir "$tmp/main/sub"
is "a main checkout" ok "$(ask "$tmp/main")"
is "a folder in it" ok "$(ask "$tmp/main/sub")"
git -C "$tmp/main" worktree add -q "$tmp/linked" -b linked
is "a linked worktree" linked "$(ask "$tmp/linked")"
git init -q --bare "$tmp/bare"
is "a bare repository" none "$(ask "$tmp/bare")"
git init -q "$tmp/main app" && commit "$tmp/main app"
is "a name with a space" ok "$(ask "$tmp/main app")"
is "Git's own environment does not lead it elsewhere" none "$(GIT_DIR="$tmp/main/.git" ask "$tmp/plain")"
printf '[broken' > "$tmp/main app/.git/config"
case $(ask "$tmp/main app") in error\ ?*) is "a repository Git cannot read is no answer" 1 1 ;; *) is "a repository Git cannot read is no answer" error "$(ask "$tmp/main app")" ;; esac

# A command in the repository's config must not run.
printf '#!/bin/sh\ntouch "%s/ran"\n' "$tmp" > "$tmp/hook" && chmod +x "$tmp/hook"
git -C "$tmp/main" config core.fsmonitor "$tmp/hook"
git -C "$tmp/main" config log.showSignature true
git -C "$tmp/main" config gpg.program "$tmp/hook"
rm -f "$tmp/ran"
is "with commands in its config" ok "$(ask "$tmp/main")"
[ ! -e "$tmp/ran" ] || { echo 'FAIL new worktree: a program of the repository ran'; exit 1; }
echo 'ok new worktree: none of them ran'

# A checkout with a name like omp's ovnfs ones is looked up in ovnfs's list.
mkdir "$tmp/bin" "$tmp/wt-0a1b2c3"
git init -q "$tmp/wt-0a1b2c3" && commit "$tmp/wt-0a1b2c3"
printf '#!/bin/sh\necho "{list}"\n' > "$tmp/bin/ovnfs" && chmod +x "$tmp/bin/ovnfs"
is "an ovnfs name brings the list" "ask $tmp/wt-0a1b2c3
{list}" "$(PATH="$tmp/bin:$PATH" ask "$tmp/wt-0a1b2c3")"

# A Git that hangs, under the deadline that the plugin uses.
printf '#!/bin/sh\nsleep 60\n' > "$tmp/bin/git" && chmod +x "$tmp/bin/git"
began=$SECONDS status=0
PATH="$tmp/bin:$PATH" /usr/bin/perl -e "$(cat "$tmp/wrapper")" 1000 /bin/sh -c "$(cat "$tmp/script")" simul-worktree "$tmp/main" >/dev/null 2>&1 || status=$?
is "a hung Git ends at the deadline" 211 "$status"
[ $((SECONDS - began)) -lt 10 ] || { echo 'FAIL new worktree: the deadline did not hold'; exit 1; }
