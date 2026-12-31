#!/bin/sh
# Installs the package it lies in (tools/remote-package) on this host: Tern's
# plugin `simul`, and the link that omp loads the feed from. The link points
# into Tern's own copy, so the package's folder can go afterwards. When a step
# fails, it puts back what was there.
#
#   sh remote-simul/install.sh
set -eu
[ $# -eq 0 ] || { echo "usage: $0" >&2; exit 2; }
unset CDPATH
here=$(cd "$(dirname "$0")" && pwd)
host=$(uname -n)
# When the ssh connection ends half-way, a message fails and must not stop the
# way back.
trap '' PIPE
say() { echo "$1" >&2 || :; }
fail() { say "$1"; exit 1; }
# $1 as one word of a command to copy.
quoted() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

# A command over ssh gets a short PATH.
PATH=$PATH:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/Applications/Tern.app/Contents/MacOS
tern=$(command -v tern) || fail "Tern is not installed on $host."
case $tern in /*) ;; *) tern=$(cd "$(dirname "$tern")" && pwd)/tern ;; esac

ours() { grep -qx 'name = "Simul for a remote host"' "$1/plugin.toml" 2>/dev/null; }
version_of() { sed -n '/^version = "/{s/^version = "\(.*\)"$/\1/p;q;}' "$1/plugin.toml"; }
# Whether the package in folder $1 has Simul's id, whatever the folder's name.
is_simul() {
	[ -f "$1/plugin.toml" ] && awk '
		/^[ \t]*\[/ { exit }
		/^[ \t]*id[ \t]*=[ \t]*["\047]simul["\047]/ { found = 1 }
		END { exit !found }' "$1/plugin.toml"
}
# What Tern says of its plugin `simul`: "VERSION STATUS". Six spaces: a
# plugin's own fields, not those of its blocks and lenses.
state() {
	catalog=$(tern plugin list --json) || return 1
	printf '%s\n' "$catalog" | awk '
		/^      "id": / { mine = $0 ~ /"simul"/ }
		mine && /^      "version": / { split($0, v, "\""); version = v[4] }
		mine && /^      "status": / { split($0, s, "\""); print version, s[4] }'
}

version=$(version_of "$here")
ours "$here" && is_simul "$here" && printf '%s\n' "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' ||
	fail "The remote Simul package has an invalid manifest."
# tools/remote-package records the files in this script, in C sort order.
complete() (
	cd "$here" || exit 1
	export LC_ALL=C
	expected=$(sed -n 's/^# payload: //p' install.sh) &&
		actual=$(cksum plugin.toml host.luau lib/* omp/* tools/*) &&
		[ "$actual" = "$expected" ]
)
complete || fail "The remote Simul package is incomplete. Copy the whole folder again."

plugins=$(tern plugin dir)
mkdir -p "$plugins"
# Two names of one folder have one lock.
plugins=$(cd -P "$plugins" && pwd -P)
lock=$(dirname "$plugins")/.simul-install.lock
mkdir "$lock" 2>/dev/null || fail "Another install of Simul runs on $host. If none does, delete the folder $lock there and try again."
old= old_link= changed= finished=
end() {
	code=$?
	trap - EXIT
	trap '' HUP INT TERM
	set +e
	if [ -n "$changed" ] && [ -z "$finished" ]; then
		if [ -d "$old/simul" ]; then
			tern plugin install "$old/simul" --force >/dev/null 2>&1
			if diff -r "$old/simul" "$plugins/simul" >/dev/null 2>&1; then
				before=$(version_of "$old/simul")
				say "The files of Simul $before are back on $host."
				if ! tern ls >/dev/null 2>&1; then
					say "Tern does not run there now, and loads them when it starts."
				elif restored=$(state) && [ "$restored" = "$before ready" ]; then
					say "Tern there has loaded them."
				else
					say "Tern there has NOT loaded them: see tern plugin list."
				fi
			else
				say "Simul $(version_of "$old/simul") is NOT back on $host. Run there: tern plugin install $(quoted "$old/simul") --force"
				old=
			fi
		else
			tern plugin remove simul >/dev/null 2>&1
			[ ! -e "$plugins/simul" ] || say "The new Simul is still on $host. Run there: tern plugin remove simul"
		fi
		if [ "$(readlink "$link")" != "$old_link" ]; then
			if [ -n "$old_link" ]; then ln -sfn "$old_link" "$link"; else rm -f "$link"; fi
			[ "$(readlink "$link")" = "$old_link" ] || say "omp's feed link is NOT back on $host: $link pointed to '$old_link'."
		fi
	fi
	[ -z "$old" ] || rm -rf "$old"
	rmdir "$lock"
	exit "$code"
}
trap end EXIT
trap 'exit 1' HUP INT TERM

# `tern plugin install --force` replaces the package with this id wherever it
# lies in the plugins folder, so only this package at its own place may be there.
for found in "$plugins"/*; do
	case $found in
		"$plugins/simul") continue ;;
		*.path) is_simul "$(cat "$found")" || [ "$found" = "$plugins/simul.path" ] || continue ;;
		*) is_simul "$found" || continue ;;
	esac
	fail "Tern on $host has another Simul: $found. Update or remove that one instead."
done
[ ! -L "$plugins/simul" ] || fail "$plugins/simul on $host is a symbolic link. Update the folder it names instead."
if [ -e "$plugins/simul" ]; then
	ours "$plugins/simul" || fail "The full Simul is installed on $host. Update that instead: it needs only the omp feed."
else
	current=$(state) || fail "Cannot check Tern's plugins on $host."
	[ -z "$current" ] || fail "Tern on $host has a Simul that is not in $plugins. Remove that one first."
fi

. "$here/tools/omp-agent-dir.sh"
link=${OMP_EXTENSIONS_DIR:-$(omp_agent_dir)/extensions}/simul-feed.ts
[ ! -e "$link" ] || [ -L "$link" ] || fail "$link on $host is not a link. Move it away first."
old_link=$(readlink "$link") || old_link=
# omp loads these three when it starts.
same=
if [ -e "$link" ]; then
	feed=$(cd -P "$(dirname "$link")" && cd -P "$(dirname "$old_link")" && pwd -P)
	if cmp -s "$link" "$here/omp/simul-feed.ts" && cmp -s "$feed/turns.ts" "$here/omp/turns.ts" &&
		cmp -s "$feed/questions.ts" "$here/omp/questions.ts"; then same=1; fi
fi

old=$(mktemp -d "$(dirname "$plugins")/.simul-old.XXXXXX")
[ ! -e "$plugins/simul" ] || cp -R "$plugins/simul" "$old/simul"
# Tern's daemon has a PATH of its own, so its copy names the tern that this
# found (lib/inspect.luau). The package's folder stays as it came.
mkdir "$old/new"
cp -R "$here/." "$old/new"
printf %s "$tern" >"$old/new/tern-cli"
changed=1
tern plugin install "$old/new" --force >/dev/null || fail "Tern on $host did not install Simul $version."
diff -r "$old/new" "$plugins/simul" >/dev/null 2>&1 || fail "Tern on $host did not install all files of Simul $version."
current=$(state) && [ "$current" = "$version ready" ] || { tern plugin list >&2 || :; fail "Tern on $host did not load Simul $version."; }
sh "$plugins/simul/omp/install.sh" >/dev/null
[ "$link" -ef "$plugins/simul/omp/simul-feed.ts" ] || fail "The omp feed on $host does not point to Simul $version."
finished=1

if tern ls >/dev/null 2>&1; then
	echo "Simul $version is ready on $host."
else
	echo "Simul $version is installed on $host. Tern does not run there now, and loads it when it starts."
fi
if [ -n "$same" ]; then
	echo "This did not change the omp feed, so it needs no restart of omp."
else
	echo "Restart the omp sessions that run there: they load the feed when they start."
fi
