#!/bin/sh
# Link the policy extension and CLI. Use --remove to remove both links.
set -eu

# Keep the release's current symlink so the links follow later releases.
here=$(CDPATH= cd -L "$(dirname "$0")" && pwd -L)
ext_dir=${OMP_EXTENSIONS_DIR:-${PI_CODING_AGENT_DIR:-$HOME/.omp/agent}/extensions}
bin_dir=${SIMUL_BIN_DIR:-$HOME/.local/bin}
ext_link="$ext_dir/simul-spheres.ts"
bin_link="$bin_dir/simul"
# Links from the v1 installer.
legacy_ext="$ext_dir/agent-areas.ts"
legacy_bin="$bin_dir/agent-areas"

case ${1:-} in
	--remove)
		for link in "$ext_link" "$bin_link"; do
			if [ -L "$link" ]; then
				rm "$link"
				echo "removed $link"
			else
				echo "no link at $link"
			fi
		done
		exit 0 ;;
	'') ;;
	*) echo "usage: $0 [--remove]" >&2; exit 2 ;;
esac

ext_source="$here/extension/simul-spheres.ts"
bin_source="$here/../bin/simul"
for source in "$ext_source" "$bin_source"; do
	[ -f "$source" ] || { echo "missing $source" >&2; exit 1; }
done
for link in "$legacy_ext" "$legacy_bin"; do
	if [ -e "$link" ] && [ ! -L "$link" ]; then
		echo "$link exists and is not a link; not touching it" >&2
		exit 1
	fi
done
for link in "$ext_link" "$bin_link"; do
	if [ -e "$link" ] && [ ! -L "$link" ]; then
		echo "$link exists and is not a link; not touching it" >&2
		exit 1
	fi
	if [ -L "$link" ] && [ -d "$link" ]; then
		echo "$link links to a directory; not touching it" >&2
		exit 1
	fi
done
mkdir -p "$ext_dir" "$bin_dir"
ext_stage=
bin_stage=
cleanup() {
	[ -z "$ext_stage" ] || rm -rf "$ext_stage"
	[ -z "$bin_stage" ] || rm -rf "$bin_stage"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
ext_stage=$(mktemp -d "$ext_dir/.simul-spheres-install.XXXXXX") || exit 1
bin_stage=$(mktemp -d "$bin_dir/.simul-spheres-install.XXXXXX") || exit 1
ln -s "$ext_source" "$ext_stage/link" || exit 1
ln -s "$bin_source" "$bin_stage/link" || exit 1

rename_link() {
	bun -e 'require("node:fs").renameSync(process.argv[1], process.argv[2])' "$1" "$2"
}

# Save the old link itself, including a relative or dangling target.
if [ -L "$ext_link" ]; then
	cp -P "$ext_link" "$ext_stage/old"
fi
rename_link "$ext_stage/link" "$ext_link"
if ! rename_link "$bin_stage/link" "$bin_link"; then
	if [ -L "$ext_stage/old" ]; then
		rename_link "$ext_stage/old" "$ext_link"
	else
		rm "$ext_link"
	fi
	exit 1
fi
for link in "$legacy_ext" "$legacy_bin"; do
	if [ -L "$link" ]; then
		rm "$link"
		echo "removed $link"
	fi
done
echo "linked $ext_link -> $ext_source"
echo "linked $bin_link -> $bin_source"
echo "restart omp sessions to load the extension"
echo "next: simul doctor"
