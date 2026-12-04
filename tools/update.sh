#!/bin/sh
# Simul's update check and update (lib/update.luau runs it through /bin/sh).
#
#   update.sh check PLUGIN_DIR CLI DATA_DIR
#   update.sh run KIND SOURCE DATA_DIR CLI VERSION
#
# `check` prints `key=value` lines: `kind` (install, pull, url, manual or
# none), `source` (the release clone to update from), `current` (the running
# version) and, unless the kind is none, one `tag=<ref>` line for each version
# tag of the remote and `answer=yes` or `answer=no`. It sends one anonymous
# `git ls-remote`: no credential helper, prompt, configured header or global
# Git configuration, and no data about the user or the agents. GitHub sees
# the network address and the time, as for any download.
#
# Kinds:
#   none     a tools/tern-release folder, or a link to a folder that is not a
#            clone of the release branch: no check.
#   pull     a link to a clone of the release branch.
#   install  a copy in Tern's plugin folder whose release clone
#            (SIMUL_RELEASE_DIR, default ~/.local/share/simul-release) holds
#            the same version, or that this script updated from that clone
#            before (DATA_DIR/update-source).
#   url      a copy installed from a Git URL (`.tern-origin.json`): unsupported,
#            the notice links to the install guide.
#   manual   any other copy (pinned, or installed from another folder): the
#            notice links to the install guide.
#
# `run` updates SOURCE to VERSION and writes its progress to
# DATA_DIR/update-run.txt (`state`, `step`, `version`, `feed`, `message`,
# `at`): state running, done or failed. It fetches the tag v<VERSION> from
# the remote the check asked (never the clone's own upstream) into a private
# ref, checks the top-level plugin ID and version of that one commit, refuses
# a clone with local changes or commits, fast-forwards to exactly that commit
# and, for a copy, installs a clean export of it. The new version must then
# load (`tern plugin list` shows it ready); else the old commit goes back the
# same way and the run fails at step `verify`. A linked clone never holds
# a tree that is not Simul. `feed=1` while a new omp feed that omp loads from
# SOURCE waits for omp restarts (DATA_DIR/update-feed; OK after a finished
# update removes it). One run at a time (DATA_DIR/update.lock): a second run
# exits 3 and writes nothing. The install reloads the plugin: the process
# runs on, and the new VM reads the file.
#
# SIMUL_UPDATE_REMOTE replaces the remote (tests use a local bare repository).
set -u
# `https::` picks Git's HTTPS helper by name, so no `url.<base>.insteadOf`
# rule (the clone's own included) can turn the address into another one.
remote=${SIMUL_UPDATE_REMOTE:-https::https://github.com/OrgMentem/simul.git}
here=$(CDPATH= cd -P "$(dirname "$0")" && pwd -P)
# Inherited Git overrides (GIT_DIR, GIT_CONFIG_COUNT, …) never reach a call.
for v in $(git rev-parse --local-env-vars 2>/dev/null) GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT; do unset "$v"; done

# Git with no credential helper, no prompt, no configured headers and no
# global or system configuration: the check and the download are anonymous,
# and a private or missing repository fails at once.
# The release folder's own local Git configuration (cookies, url.insteadOf)
# still applies: only the user can set it.
qgit() {
	GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 GIT_ASKPASS=/bin/false SSH_ASKPASS=/bin/false \
		git -c credential.helper= -c http.extraHeader= "$@"
}

phys() { (CDPATH= cd -P "$1" 2>/dev/null && pwd -P); }

# A top-level `key = "value"` of a manifest on stdin: the lines before the
# first table header (indented or not), so a block's `id` never counts.
top_field() {
	sed '/^[[:space:]]*\[/,$d' | sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\"\([^\"]*\)\"[[:space:]]*\(#.*\)\{0,1\}\$/\1/p" | head -n 1
}
version_of() { top_field version <"$1"; }

# A clone of the release branch whose plugin ID is simul.
release_clone() {
	[ -n "$1" ] && [ -f "$1/plugin.toml" ] || return 1
	[ "$(phys "$1")" = "$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)" ] || return 1
	[ "$(git -C "$1" symbolic-ref --short -q HEAD)" = release ] || return 1
	[ "$(top_field id <"$1/plugin.toml")" = simul ]
}

check() {
	dir=$(phys "$1") || { echo "kind=none"; return 0; }
	cli=$2 data=$3
	echo "current=$(version_of "$dir/plugin.toml")"
	if [ -e "$dir/.tern-release.json" ]; then
		echo "kind=none"
		return 0
	fi
	if [ -e "$dir/.tern-origin.json" ]; then
		echo "kind=url"
	elif [ -e "$dir/.git" ]; then
		if release_clone "$dir"; then
			echo "kind=pull"
			echo "source=$dir"
		else
			echo "kind=none"
			return 0
		fi
	else
		# A copy sits in Tern's plugin folder; any other folder is a link.
		plugins=
		[ -n "$cli" ] && plugins=$("$cli" plugin dir 2>/dev/null) && plugins=$(phys "$plugins")
		if [ -z "$plugins" ] || [ "$(phys "$dir/..")" != "$plugins" ] || [ -e "$plugins/simul.path" ]; then
			echo "kind=none"
			return 0
		fi
		src=$(phys "${SIMUL_RELEASE_DIR:-$HOME/.local/share/simul-release}") || src=
		known=$(cat "$data/update-source" 2>/dev/null) || known=
		if [ -n "$src" ] && release_clone "$src" &&
			{ [ "$(version_of "$src/plugin.toml")" = "$(version_of "$dir/plugin.toml")" ] || [ "$known" = "$src" ]; }; then
			echo "kind=install"
			echo "source=$src"
		else
			echo "kind=manual"
		fi
	fi
	if out=$(cd / && qgit ls-remote --tags --refs "$remote" 'v*' 2>/dev/null); then
		printf '%s\n' "$out" | sed -n 's|^[0-9a-f]*[[:space:]]*refs/tags/\(v[0-9][0-9.]*\)$|tag=\1|p'
		echo "answer=yes"
	else
		echo "answer=no"
	fi
}

run() {
	kind=$1 src=$2 data=$3 cli=$4 want=$5
	mkdir -p "$data" || exit 1
	file=$data/update-run.txt
	feedmark=$data/update-feed
	lock=$data/update.lock
	err=$data/update-err.txt
	at=$(date +%s)
	export_dir=
	pending() { if [ -e "$feedmark" ]; then echo 1; else echo 0; fi; }
	status() { # state step message
		printf 'state=%s\nstep=%s\nversion=%s\nfeed=%s\nat=%s\nmessage=%s\n' "$1" "$2" "$want" "$(pending)" "$at" "$3" >"$file.tmp" &&
			mv -f "$file.tmp" "$file"
	}
	fail() { status failed "$1" "$2"; exit 1; }
	# Tern reports VERSION as loaded and ready within SIMUL_UPDATE_WAIT
	# seconds (default 30); else $err holds Tern's line for Simul.
	loaded() {
		n=0
		while :; do
			line=$("$cli" plugin list 2>/dev/null | awk '$1 == "simul"' | head -n 1)
			case $line in "simul $1 "*" ready") return 0 ;; esac
			n=$((n + 1))
			[ "$n" -lt "${SIMUL_UPDATE_WAIT:-30}" ] || break
			sleep 1
		done
		printf '%s\n' "${line:-Tern does not list Simul}" >"$err"
		return 1
	}
	last() { tr '\n' ' ' <"$1" | sed 's/[[:space:]]*$//' | cut -c1-200; }
	# One update at a time: a second run (another VM's tap) leaves the first
	# run's file alone and exits 3. The lock holds its run's process ID; it is
	# left over only when that process is gone (or, with no ID yet, after
	# 10 minutes). One rename claims it, so two late runs cannot both take it.
	if ! mkdir "$lock" 2>/dev/null; then
		holder=$(cat "$lock/pid" 2>/dev/null) || holder=
		if [ -n "$holder" ]; then
			! kill -0 "$holder" 2>/dev/null || exit 3
		else
			[ -n "$(find "$lock" -maxdepth 0 -mmin +10 2>/dev/null)" ] || exit 3
		fi
		mv "$lock" "$lock.stale.$$" 2>/dev/null && rm -rf "$lock.stale.$$" && mkdir "$lock" 2>/dev/null || exit 3
	fi
	echo $$ >"$lock/pid"
	trap 'rm -rf "$lock" 2>/dev/null; [ -z "$export_dir" ] || rm -rf "$export_dir"' EXIT
	status running fetch ""
	case $kind in pull|install) ;; *) fail start "This copy cannot update itself" ;; esac
	case $want in '' | *[!0-9.]*) fail start "Not a version: $want" ;; esac
	release_clone "$src" || fail start "$src is not a clone of Simul's release branch"
	[ -z "$(git -C "$src" status --porcelain --untracked-files=no 2>/dev/null)" ] || fail start "The release folder has local changes: update it by hand"
	old=$(git -C "$src" rev-parse HEAD) || fail start "Cannot read $src"
	# Before any fetch, HEAD must be a published release commit, and the fetch
	# names only it: Git never tells GitHub the IDs of local commits.
	tags=$(qgit ls-remote --tags --refs "$remote" 'v*' 2>"$err") || fail fetch "The download failed: $(last "$err")"
	printf '%s\n' "$tags" | cut -f1 | grep -qx "$old" || fail pull "The release folder has commits of its own: update it by hand"
	# The tag the check saw, from the repository the check asked, into a ref
	# of this run's own (FETCH_HEAD is shared with any other fetch).
	ref=refs/simul-update/$$
	qgit -C "$src" fetch --quiet --no-tags --no-write-fetch-head --negotiation-tip="$old" "$remote" "+refs/tags/v$want:$ref" 2>"$err" ||
		fail fetch "The download failed: $(last "$err")"
	new=$(git -C "$src" rev-parse --verify --quiet "$ref^{commit}")
	git -C "$src" update-ref -d "$ref" 2>/dev/null
	[ -n "$new" ] || fail fetch "The download has no commit"
	toml=$(git -C "$src" show "$new:plugin.toml" 2>/dev/null) || fail check "The new release has no plugin.toml"
	[ "$(printf '%s\n' "$toml" | top_field id)" = simul ] || fail check "The new release is not Simul: its plugin ID differs"
	got=$(printf '%s\n' "$toml" | top_field version)
	[ "$got" = "$want" ] || fail check "The tag v$want holds version $got"
	git -C "$src" merge-base --is-ancestor "$old" "$new" || fail pull "The release folder has commits of its own: update it by hand"
	status running pull ""
	git -C "$src" merge --ff-only --quiet "$new" 2>"$err" || fail pull "The pull failed: $(last "$err")"
	[ "$(git -C "$src" rev-parse HEAD)" = "$new" ] || fail pull "The release folder did not move to $want"
	# A new feed that omp loads from this folder waits for omp restarts; the
	# mark stays through a failed install until a finished update's OK.
	if ! git -C "$src" diff --quiet "$old" "$new" -- omp/ 2>/dev/null; then
		link=
		if . "$here/omp-agent-dir.sh" 2>/dev/null; then
			link=$(omp_agent_dir 2>/dev/null)/extensions/simul-feed.ts
		fi
		target=$(readlink "$link" 2>/dev/null) || target=
		case $target in "$src"/*) : >"$feedmark" ;; esac
	fi
	if [ "$kind" = install ]; then
		status running install ""
		plugins=$("$cli" plugin dir 2>/dev/null) || fail install "Simul cannot ask Tern for its plugin folder"
		[ ! -e "$plugins/simul.path" ] || fail install "Simul is linked now: update the linked folder"
		# Install the checked commit alone, without files the folder holds
		# beside it.
		export_dir=$(mktemp -d "${TMPDIR:-/tmp}/simul-update.XXXXXX") || fail install "Cannot make a temporary folder"
		git -C "$src" archive "$new" | tar -x -C "$export_dir" 2>"$err" || fail install "Cannot export the release: $(last "$err")"
		"$cli" plugin install "$export_dir" --force >/dev/null 2>"$err" || fail install "The install failed: $(last "$err")"
		printf '%s\n' "$src" >"$data/update-source"
	else
		"$cli" plugin reload simul >/dev/null 2>&1
	fi
	# The new version must load. Else the old commit goes back, the same way.
	status running verify ""
	if ! loaded "$want"; then
		why=$(last "$err")
		git -C "$src" reset --quiet --keep "$old" 2>/dev/null
		if [ "$kind" = install ]; then
			rm -rf "$export_dir" && export_dir=$(mktemp -d "${TMPDIR:-/tmp}/simul-update.XXXXXX") &&
				git -C "$src" archive "$old" | tar -x -C "$export_dir" &&
				"$cli" plugin install "$export_dir" --force >/dev/null 2>&1
		else
			"$cli" plugin reload simul >/dev/null 2>&1
		fi
		was=$(git -C "$src" show "$old:plugin.toml" 2>/dev/null | top_field version)
		if loaded "$was"; then
			fail verify "Simul $want did not start ($why), so Simul $was is back"
		fi
		fail verify "Simul $want did not start ($why), and Simul $was did not start again: install it with the install guide's steps"
	fi
	status done done ""
}

case ${1:-} in
	check) [ "$#" -eq 4 ] || exit 2; check "$2" "$3" "$4" ;;
	run) [ "$#" -eq 6 ] || exit 2; run "$2" "$3" "$4" "$5" "$6" ;;
	*) echo "usage: update.sh check PLUGIN_DIR CLI DATA_DIR | run KIND SOURCE DATA_DIR CLI VERSION" >&2; exit 2 ;;
esac
