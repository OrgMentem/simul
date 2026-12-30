#!/bin/sh
# Links Simul's omp extension (simul-feed.ts, contract in FEED.md)
# into omp's user extension folder, so every interactive omp started after
# this writes ~/.omp/run/simul/<session-id>.json. Running omps keep
# their old extension set until they restart.
#
#   omp/install.sh            link it (replaces an older link of the same name)
#   omp/install.sh --remove   remove the link
#
# The extension folder is the active omp agent folder's `extensions/`.
# Set OMP_EXTENSIONS_DIR to use a different folder.
set -eu

if [ "$#" -ne 0 ] && { [ "$#" -ne 1 ] || [ "$1" != --remove ]; }; then
	echo "usage: $0 [--remove]" >&2
	exit 2
fi

# Keep the release's `current` symlink so the link follows later releases.
here=$(CDPATH= cd -L "$(dirname "$0")" && pwd -L)
source="$here/simul-feed.ts"
. "$here/../tools/omp-agent-dir.sh"
dir=${OMP_EXTENSIONS_DIR:-$(omp_agent_dir)/extensions}
link="$dir/simul-feed.ts"

if [ "$#" -eq 1 ]; then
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
echo "restart omp sessions to load it; status files go to \${SIMUL_FEED_DIR:-\$HOME/.omp/run/simul}"
