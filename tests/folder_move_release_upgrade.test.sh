#!/bin/sh
# Run the model against real release writers and the current production readers.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/simul-move-upgrade.XXXXXX")
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/tests" "$work/spheres" "$work/releases/0.363.1" "$work/releases/0.364.0"
# These versions have no local tags. Both plugin manifests at these commits
# carry the stated release version.
git -C "$root" archive f4a60865 lib spheres/lib | tar -xf - -C "$work/releases/0.363.1"
git -C "$root" archive ef4bd82a lib spheres/lib | tar -xf - -C "$work/releases/0.364.0"
cp -R "$root/lib" "$work/"
cp -R "$root/spheres/lib" "$work/spheres/"
cp -R "$root/tests/helpers" "$work/tests/"
cp "$root/tests/folder_move_model.test.luau" "$work/tests/"
cd "$work"
luau tests/folder_move_model.test.luau -a "${1:-all}" "${2:-1}" release-upgrade
