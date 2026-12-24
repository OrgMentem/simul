#!/bin/bash
# Run the existing v2, link and hand-owned cases from both package roots.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
python3 tools/spheres-copy --check
for package in "$root" "$root/spheres"; do
	if [ "$package" = "$root" ]; then
		luau tests/spheres.test.luau
		luau tests/spheres_file.test.luau
	else
		scratch=$(mktemp -d /tmp/spheres-copy.XXXXXX)
		trap 'rm -rf "$scratch"' EXIT
		mkdir -p "$scratch/lib" "$scratch/tests/helpers" "$scratch/tests/fixtures/spheres"
		cp "$package"/lib/{ojson,spheres,spheres_file,folder_move,move_paths,move_requests,kv,once,trim}.luau "$scratch/lib/"
		cp tests/spheres.test.luau tests/spheres_file.test.luau "$scratch/tests/"
		cp tests/helpers/check.luau "$scratch/tests/helpers/"
		cp tests/fixtures/spheres/fixtures.luau "$scratch/tests/fixtures/spheres/"
		luau "$scratch/tests/spheres.test.luau"
		luau "$scratch/tests/spheres_file.test.luau"
	fi
	/bin/bash tests/spheres_write.test.sh "$package"
done
