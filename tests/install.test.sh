#!/bin/bash
# A malformed command must neither remove existing links nor replace them.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME=$tmp XDG_STATE_HOME=$tmp/state OMP_EXTENSIONS_DIR=$tmp/extensions SIMUL_BIN_DIR=$tmp/bin
mkdir "$OMP_EXTENSIONS_DIR" "$SIMUL_BIN_DIR"
feed=$OMP_EXTENSIONS_DIR/simul-feed.ts
policy=$OMP_EXTENSIONS_DIR/simul-spheres.ts
cli=$SIMUL_BIN_DIR/simul
for link in "$feed" "$policy" "$cli"; do ln -s previous "$link"; done

refuse() {
	local code=0
	sh "$@" >"$tmp/output" 2>&1 || code=$?
	[ "$code" = 2 ] || { cat "$tmp/output"; echo "FAIL $*: exit $code"; exit 1; }
	for link in "$feed" "$policy" "$cli"; do
		[ "$(readlink "$link")" = previous ] || { echo "FAIL $* changed $link"; exit 1; }
	done
}
for installer in omp/install.sh spheres/install.sh; do
	refuse "$installer" --remove wrong-folder
	refuse "$installer" ''
done
sh omp/install.sh --remove
[ ! -L "$feed" ] && [ -L "$policy" ] && [ -L "$cli" ] || exit 1
sh spheres/install.sh --remove
[ ! -L "$policy" ] && [ ! -L "$cli" ] || exit 1
echo 'ok   only --remove alone removes the requested links'
