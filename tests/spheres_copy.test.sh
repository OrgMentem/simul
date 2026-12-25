#!/bin/bash
# The Spheres package reads the shared cases with its own copies of the modules
# alone. tests/run.sh runs the same cases on Simul's, and the script that
# writes the spheres file is the same file in both (tools/spheres-copy --check).
set -euo pipefail
cd "$(dirname "$0")/.."
python3 tools/spheres-copy --check
scratch=$(mktemp -d /tmp/spheres-copy.XXXXXX)
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/lib" "$scratch/tests/helpers" "$scratch/tests/fixtures/spheres"
cp spheres/lib/{ojson,spheres,spheres_file,folder_move,move_paths,move_requests,kv,once,trim}.luau "$scratch/lib/"
cp tests/spheres.test.luau tests/spheres_file.test.luau "$scratch/tests/"
cp tests/helpers/check.luau "$scratch/tests/helpers/"
cp tests/fixtures/spheres/fixtures.luau "$scratch/tests/fixtures/spheres/"
luau "$scratch/tests/spheres.test.luau"
luau "$scratch/tests/spheres_file.test.luau"
