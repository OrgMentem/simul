#!/bin/bash
# Migrate the user's Agent Radar data before the first Simul release.
# After the release, switch the omp extension link. Dry run by default
# in both phases.
set -euo pipefail

usage() {
	printf '%s\n' \
		"Usage: ${0##*/} [--dry-run | --apply] [--force | --after-release]" \
		'Before the release: unlink Agent Radar, then run with --apply.' \
		'After the release: switch the omp extension link with --apply --after-release.'
}

die() { printf 'migrate-to-simul: %s\n' "$*" >&2; exit 1; }

apply=0 force=0 after_release=0
for arg in "$@"; do
	case "$arg" in
		--dry-run) apply=0 ;;
		--apply) apply=1 ;;
		--force) force=1 ;;
		--after-release) after_release=1 ;;
		-h|--help) usage; exit 0 ;;
		*) usage >&2; die "unknown option: $arg" ;;
	esac
done
if (( force && after_release )); then die '--force applies to data copies before release only'; fi

helper=$(dirname "$0")/areas-write.sh
tern_data="$HOME/Library/Application Support/Tern"
areas="$HOME/.config/agent-areas/areas.json"
data="$tern_data/plugin-data"
old_data="$data/agent-radar"
new_data="$data/simul"
backup_data="$data/agent-radar.pre-simul"
old_feed="$HOME/.omp/run/tern-radar"
new_feed="$HOME/.omp/run/simul"
extensions="$HOME/.omp/agent/extensions"
old_link="$extensions/tern-radar-feed.ts"
new_link="$extensions/simul-feed.ts"
release_feed="$HOME/.local/share/tern-plugins/simul/current/omp/simul-feed.ts"
copy_roots=("$data" "$HOME/.local/state" "$HOME/.config"
	"$HOME/.local/share" "$HOME/Library/Caches")

# Even a listed plugin that failed to load can still have a writer. The
# post-release phase needs a ready Simul; the pre-release phase needs both absent.
if (( ! apply )); then
	printf 'Dry run. No files change.\n'
fi

exists() { [[ -e "$1" || -L "$1" ]]; }
is_link_to() { [[ -L "$1" && "$(readlink "$1")" == "$2" ]]; }
feed_alias_ready() {
	is_link_to "$new_feed" tern-radar && [[ -d "$old_feed" && "$new_feed" -ef "$old_feed" ]]
}

# Do not copy anything if a separate Simul feed folder already exists.
if (( after_release )); then
	if exists "$old_feed" && ! feed_alias_ready; then
		die "expected $new_feed -> tern-radar before switching the extension"
	fi
elif exists "$new_feed" && ! is_link_to "$new_feed" tern-radar; then
	die "$new_feed already exists and is not a symlink to tern-radar; nothing changed"
fi

plugin_state=$(unset TERN_CONFIG_DIR TERN_DAEMON_SOCKET; tern plugin list --json | jq -ser '
	if length != 1 or (.[0].plugins | type != "array") then error("no plugin list") end |
	.[0].plugins |
	[any(.[]; .id == "agent-radar"), any(.[]; .id == "simul"), any(.[]; .id == "simul" and .status == "ready")] |
	@tsv') || die 'cannot check tern plugin list; nothing changed'
IFS=$'\t' read -r radar_listed simul_listed simul_ready <<<"$plugin_state"
if (( after_release )); then
	[[ "$simul_ready" == true ]] || die 'Simul is not ready in Tern. Release it before running --after-release.'
	[[ -f "$release_feed" ]] || die "release file does not exist: $release_feed"
	printf 'Tern lists simul as ready.\n'
elif [[ "$radar_listed" == true || "$simul_listed" == true ]]; then
	listed=
	if [[ "$radar_listed" == true ]]; then listed=agent-radar; fi
	if [[ "$simul_listed" == true ]]; then listed="${listed:+$listed and }simul"; fi
	if (( apply )); then die "Tern still lists $listed. The pre-release phase needs both plugins unlinked."; fi
	printf 'Before applying: Tern still lists %s. The pre-release phase needs both plugins unlinked.\n' "$listed"
else
	printf 'Tern lists neither agent-radar nor simul.\n'
fi

# Once the data link is in place, all copies have finished. If interrupted
# between the rename and the link, finish the link without copying again.
check_data_link() {
	copies_done=0
	if is_link_to "$old_data" simul || { ! exists "$old_data" && exists "$backup_data"; }; then
		[[ -d "$backup_data" && ! -L "$backup_data" && -d "$new_data" && ! -L "$new_data" ]] ||
			die "expected real directories at $backup_data and $new_data"
		copies_done=1
	elif exists "$backup_data"; then
		die "backup already exists: $backup_data"
	fi
}

copy_data() {
	local root src dst diff
	local sources=() targets=()
	if (( copies_done )); then
		printf 'Already done: the five data copy steps.\n'
		return
	fi
	# Check every target before copying anything. An interrupted run may
	# already have copied a folder. Do not require --force to leave it alone.
	for root in "${copy_roots[@]}"; do
		src="$root/agent-radar" dst="$root/simul"
		if ! exists "$src"; then
			printf 'Skip copy: %s does not exist.\n' "$src"
			continue
		fi
		[[ -d "$src" && ! -L "$src" ]] || die "source is not a directory: $src"
		if exists "$dst"; then
			[[ -d "$dst" && ! -L "$dst" ]] || die "target is not a directory: $dst"
			diff=$(rsync -acni "$src/" "$dst/")
			if [[ -z "$diff" ]]; then
				printf 'Already done: copy %s -> %s\n' "$src" "$dst"
				continue
			fi
			if (( apply && ! force )); then die "target exists: $dst (use --force to copy into it)"; fi
		fi
		if (( ! apply )); then
			printf 'Would copy: %s -> %s' "$src" "$dst"
			if exists "$dst" && (( ! force )); then printf ' (target exists; requires --force)'; fi
			printf '\n'
		else
			sources+=("$src")
			targets+=("$dst")
		fi
	done
	# A Bash 3.2 array with no members is unset under set -u.
	local i
	for i in "${!sources[@]}"; do
		rsync -ac "${sources[i]}/" "${targets[i]}/"
		printf 'Copied: %s -> %s\n' "${sources[i]}" "${targets[i]}"
	done
}

link_plugin_data() {
	if is_link_to "$old_data" simul; then
		printf 'Already done: %s -> simul\n' "$old_data"
		return
	fi
	if [[ -d "$old_data" ]]; then
		if (( apply )); then
			mv "$old_data" "$backup_data"
			printf 'Saved: %s -> %s\n' "$old_data" "$backup_data"
		else
			printf 'Would save: %s -> %s\n' "$old_data" "$backup_data"
		fi
	elif [[ ! -d "$backup_data" ]]; then
		printf 'Skip data link: %s does not exist.\n' "$old_data"
		return
	fi
	if (( apply )); then
		ln -s simul "$old_data"
		printf 'Linked: %s -> simul\n' "$old_data"
	else
		printf 'Would link: %s -> simul\n' "$old_data"
	fi
}

link_feed() {
	if [[ ! -d "$old_feed" ]]; then
		printf 'Skip feed link: %s is not a directory.\n' "$old_feed"
	elif feed_alias_ready; then
		printf 'Already done: %s -> tern-radar\n' "$new_feed"
	elif (( apply )); then
		ln -sh tern-radar "$new_feed"
		feed_alias_ready || die "$new_feed does not resolve to $old_feed"
		printf 'Linked: %s -> tern-radar\n' "$new_feed"
	else
		printf 'Would link: %s -> tern-radar\n' "$new_feed"
	fi
}

# The filter produces no output when the old key is absent. Compare
# the exact input under the areas lock before replacing the file.
update_areas() (
	local file=$areas label='rename editors.agent-radar to editors.simul' snapshot='' tmp='' result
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
	jq -s '
		if length != 1 or (.[0] | type != "object") then error("expected one JSON object") else .[0] end |
		select((.editors | type) == "object" and (.editors | has("agent-radar"))) |
		if .version != 1 or .owner != "tools" or (.areas | type != "array") then
			error("the areas file is not open for tool edits")
		elif (.editors | has("simul")) then error("editors.simul already exists")
		else .editors |= with_entries(if .key == "agent-radar" then .key = "simul" else . end) end' \
		"$snapshot" >"$tmp" || die "cannot prepare the update to $file"
	if [[ ! -s "$tmp" ]]; then
		printf 'Already done: %s (no old value in %s).\n' "$label" "$file"
		return
	fi
	if result=$(/bin/sh "$helper" "$file" "$file.lock" "$tmp" present <"$snapshot"); then
		:
	else
		case "$?" in
			3) die "$file is locked (pid ${result:-?}); try again when the writer is done" ;;
			4) die "$file changed during migration; inspect it before trying again" ;;
			*) die "could not write $file${result:+: $result}" ;;
		esac
	fi
	printf 'Updated: %s (%s)\n' "$file" "$label"
)

change_link() (
	if exists "$old_link" && [[ ! -L "$old_link" ]]; then die "not a link: $old_link"; fi
	if exists "$new_link"; then
		is_link_to "$new_link" "$release_feed" || die "extension path already exists: $new_link"
		if ! exists "$old_link"; then
			printf 'Already done: %s -> %s\n' "$new_link" "$release_feed"
		elif (( apply )); then
			rm "$old_link"
			printf 'Removed old extension link: %s\n' "$old_link"
		else
			printf 'Would remove old extension link: %s\n' "$old_link"
		fi
		return
	fi
	if (( ! apply )); then
		printf 'Would retarget: %s -> %s\n' "$old_link" "$release_feed"
		printf 'Would rename: %s -> %s\n' "$old_link" "$new_link"
		return
	fi
	if ! is_link_to "$old_link" "$release_feed"; then
		# The staged link has no .ts suffix, so omp does not load it.
		mkdir -p "$extensions"
		staging=$(mktemp -d "$extensions/.simul-feed.XXXXXX")
		trap 'rm -f "$staging/link"; rmdir "$staging"' EXIT
		ln -s "$release_feed" "$staging/link"
		mv -f "$staging/link" "$old_link"
		printf 'Retargeted: %s -> %s\n' "$old_link" "$release_feed"
	fi
	mv "$old_link" "$new_link"
	printf 'Renamed: %s -> %s\n' "$old_link" "$new_link"
)

if (( after_release )); then
	change_link
else
	check_data_link
	copy_data
	link_plugin_data
	link_feed
	update_areas
fi

printf '%s\n' 'Follow-up steps this script does not do:' \
	'  Unlink Agent Radar before phase A. Release Simul from the merged checkout after phase A.' \
	'  Apply the Hammerspoon, SketchyBar and kanata dotfiles through chezmoi.' \
	'  Reload Hammerspoon and SketchyBar. Run --apply --after-release once Simul is live.' \
	'  Close old roster tabs and open the new roster with plugin.simul.open.' \
	'  Existing omp sessions keep the old extension until they restart. Leave the old feed folder in place.' \
	'  Keep the old data. Rename the checkout only after all sessions leave it.' \
	'Rollback of the phase A links (unlink Simul first):' \
	"  Remove $new_feed only if it is the link to tern-radar." \
	"  Remove $old_data only if it is the link to simul." \
	"  Rename $backup_data back to $old_data if the backup exists and the old path is clear."
