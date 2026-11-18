#!/bin/bash
# Copy the user's Agent Radar data to Simul and update the shared files once.
# Dry run by default. Unlink Agent Radar before --apply. After the first
# Simul release, use --apply --link-only if the extension link had to wait.
set -euo pipefail

usage() {
	printf 'Usage: %s [--dry-run | --apply] [--force] [--link-only]\n' "${0##*/}"
}

die() { printf 'migrate-to-simul: %s\n' "$*" >&2; exit 1; }

apply=0 force=0 link_only=0
for arg in "$@"; do
	case "$arg" in
		--dry-run) apply=0 ;;
		--apply) apply=1 ;;
		--force) force=1 ;;
		--link-only) link_only=1 ;;
		-h|--help) usage; exit 0 ;;
		*) usage >&2; die "unknown option: $arg" ;;
	esac
done

helper=$(dirname "$0")/areas-write.sh
tern_data="$HOME/Library/Application Support/Tern"
areas="$HOME/.config/agent-areas/areas.json"
focus="$HOME/.local/state/agent-areas/focus.json"
settings="$tern_data/settings.json"
extensions="$HOME/.omp/agent/extensions"
old_link="$extensions/tern-radar-feed.ts"
new_link="$extensions/simul-feed.ts"
release_feed="$HOME/.local/share/tern-plugins/simul/current/omp/simul-feed.ts"
copy_roots=("$tern_data/plugin-data" "$HOME/.local/state" "$HOME/.config"
	"$HOME/.local/share" "$HOME/Library/Caches")

# A listed plugin may still write. Require the old id to be absent, and
# stop if the CLI cannot tell us. A dry run only reports the result.
if (( ! apply )); then
	printf 'Dry run. No files change.\n'
fi
if listed=$(tern plugin list --json | jq -r '
	.plugins | if type != "array" then error("no plugin list") else
		any(.[]; .id == "agent-radar") end'); then
	if [[ "$listed" == true ]]; then
		if (( apply )); then die 'agent-radar is still listed. Unlink it before applying.'; fi
		printf 'Before applying: unlink agent-radar. Tern still lists it.\n'
	else
		printf 'Tern does not list agent-radar.\n'
	fi
elif (( apply )); then
	die 'cannot check tern plugin list; nothing changed'
else
	printf 'Before applying: check that Tern does not list agent-radar.\n'
fi

exists() { [[ -e "$1" || -L "$1" ]]; }

check_copy() {
	local src=$1 dst=$2
	if [[ ! -d "$src" || -L "$src" ]]; then
		die "source is not a directory: $src"
	fi
	if exists "$dst"; then
		(( force )) || die "target exists: $dst (use --force to copy into it)"
		[[ -d "$dst" && ! -L "$dst" ]] || die "target is not a directory: $dst"
	fi
}

copy_data() {
	local root src dst
	# Check every target before copying anything.
	if (( apply )); then
		for root in "${copy_roots[@]}"; do
			src="$root/agent-radar"
			if exists "$src"; then check_copy "$src" "$root/simul"; fi
		done
	fi
	for root in "${copy_roots[@]}"; do
		src="$root/agent-radar" dst="$root/simul"
		if ! exists "$src"; then
			printf 'Skip copy: %s does not exist.\n' "$src"
		elif (( ! apply )); then
			printf 'Would copy: %s -> %s' "$src" "$dst"
			if exists "$dst" && (( ! force )); then printf ' (target exists; requires --force)'; fi
			printf '\n'
		else
			# The trailing slash copies the contents into the named folder.
			rsync -a "$src/" "$dst/"
			printf 'Copied: %s -> %s\n' "$src" "$dst"
		fi
	done
}

# Each filter produces no output when there is no old value. Keep an exact
# snapshot to compare under the areas lock and to back up Tern settings.
update_json() (
	local file=$1 label=$2 filter=$3 kind=$4 snapshot='' tmp='' backup result
	if ! exists "$file"; then
		printf 'Skip %s: %s does not exist.\n' "$label" "$file"
		return
	fi
	if (( ! apply )); then
		printf 'Would %s (if the old value exists): %s\n' "$label" "$file"
		return
	fi
	[[ -f "$file" && ! -L "$file" ]] || die "not a regular file: $file"
	trap 'if [[ -n "$snapshot" ]]; then rm -f "$snapshot"; fi; if [[ -n "$tmp" ]]; then rm -f "$tmp"; fi' EXIT
	snapshot=$(mktemp "$file.simul-read.XXXXXX")
	tmp=$(mktemp "$file.simul-write.XXXXXX")
	cp -p "$file" "$snapshot"
	cp -p "$snapshot" "$tmp"
	jq -s 'if length != 1 or (.[0] | type != "object") then error("expected one JSON object") else .[0] end | '"$filter" \
		"$snapshot" >"$tmp" || die "cannot prepare the update to $file"
	if [[ ! -s "$tmp" ]]; then
		printf 'Skip %s: no old value in %s.\n' "$label" "$file"
		return
	fi
	if [[ "$kind" == areas ]]; then
		if result=$(/bin/sh "$helper" "$file" "$file.lock" "$tmp" present <"$snapshot"); then
			:
		else
			case "$?" in
				3) die "$file is locked (pid ${result:-?}); try again when the writer is done" ;;
				4) die "$file changed during migration; inspect it before trying again" ;;
				*) die "could not write $file${result:+: $result}" ;;
			esac
		fi
	else
		cmp -s "$snapshot" "$file" || die "$file changed during migration; inspect it before trying again"
		if [[ "$kind" == settings ]]; then
			backup="$file.bak-$(date +%Y%m%d-%H%M%S)"
			ln "$snapshot" "$backup" || die "cannot make the settings backup at $backup"
			printf 'Backed up: %s\n' "$backup"
		fi
		mv -f "$tmp" "$file"
	fi
	printf 'Updated: %s (%s)\n' "$file" "$label"
)

change_link() {
	if [[ ! -f "$release_feed" ]]; then
		if (( apply && link_only )); then die "release file does not exist: $release_feed"; fi
		printf 'Skip extension link: release file does not exist: %s\n' "$release_feed"
		printf 'After the first Simul release, run %s --apply --link-only.\n' "$0"
		return
	fi
	if (( ! apply )); then
		printf 'Would replace extension link: %s\n' "$old_link"
		printf 'Would link: %s -> %s\n' "$new_link" "$release_feed"
		return
	fi
	if exists "$old_link" && [[ ! -L "$old_link" ]]; then die "not a link: $old_link"; fi
	if exists "$new_link"; then
		[[ -L "$new_link" && "$(readlink "$new_link")" == "$release_feed" ]] || die "extension path already exists: $new_link"
	else
		mkdir -p "$extensions"
		ln -s "$release_feed" "$new_link"
	fi
	if [[ -L "$old_link" ]]; then
		rm "$old_link"
		printf 'Removed old extension link: %s\n' "$old_link"
	fi
	printf 'Linked: %s -> %s\n' "$new_link" "$release_feed"
}

if (( ! link_only )); then
	copy_data
	update_json "$areas" 'rename editors.agent-radar to editors.simul' '
		select((.editors | type) == "object" and (.editors | has("agent-radar"))) |
		if .version != 1 or .owner != "tools" or (.areas | type != "array") then
			error("the areas file is not open for tool edits")
		elif (.editors | has("simul")) then error("editors.simul already exists")
		else .editors |= with_entries(if .key == "agent-radar" then .key = "simul" else . end) end' areas
	update_json "$focus" 'set the focus writer to simul-hammerspoon' '
		select(.by == "agent-radar-hammerspoon") | .by = "simul-hammerspoon"' focus
	update_json "$settings" 'rename widget agent-radar/queue to simul/queue' '
		select(any(.widgets[]?; .id == "agent-radar/queue")) |
		(.widgets[] | select(.id == "agent-radar/queue") | .id) = "simul/queue"' settings
fi
change_link

printf '%s\n' 'Follow-up steps this script does not do:' \
	'  Unlink Agent Radar before applying. Release Simul from the merged checkout if it is not live.' \
	'  Close old roster tabs and open the new roster with plugin.simul.open.' \
	'  Apply the Hammerspoon, SketchyBar and kanata dotfiles through chezmoi. Reload Hammerspoon and SketchyBar.' \
	'  Existing omp sessions keep the old extension until they restart. Leave the old feed folder in place.' \
	'  Keep the old data. Rename the checkout only after all sessions leave it.'
