#!/bin/sh
# Links Agent Radar's omp extension (tern-radar-feed.ts, contract in FEED.md)
# into omp's user extension folder, so every interactive omp started after
# this writes ~/.omp/run/tern-radar/<session-id>.json. Running omps keep
# their old extension set until they restart.
#
#   omp/install.sh            link it (replaces an older link of the same name)
#   omp/install.sh --remove   remove the link
#
# The extension folder is the active agent directory's `extensions/`:
# $PI_CODING_AGENT_DIR when set, else ~/.omp/agent. A named omp profile reads
# ~/.omp/profiles/<name>/agent/extensions instead; pass that folder as
# OMP_EXTENSIONS_DIR to link it there.
set -eu

here=$(cd "$(dirname "$0")" && pwd -P)
source="$here/tern-radar-feed.ts"
dir=${OMP_EXTENSIONS_DIR:-${PI_CODING_AGENT_DIR:-$HOME/.omp/agent}/extensions}
link="$dir/tern-radar-feed.ts"

if [ "${1:-}" = "--remove" ]; then
	if [ -L "$link" ]; then
		rm "$link"
		echo "removed $link"
	else
		echo "no link at $link"
	fi
	exit 0
fi

[ -f "$source" ] || { echo "missing $source" >&2; exit 1; }
if [ -e "$link" ] && [ ! -L "$link" ]; then
	echo "$link exists and is not a link; not touching it" >&2
	exit 1
fi
mkdir -p "$dir"
ln -sfn "$source" "$link"
echo "linked $link -> $source"
echo "restart omp sessions to load it; status files go to \${TERN_RADAR_FEED_DIR:-\$HOME/.omp/run/tern-radar}"
