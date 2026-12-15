#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
repo=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
expect_rejection() {
	local expected=$1 out
	shift
	if out=$("$@" 2>&1); then fail "expected rejection: $*"; fi
	[[ $out == *"$expected"* ]] || fail "wrong rejection: $out"
}
version() { python3 "$repo/spheres/tools/release-version.py" "$1"; }

# Run against the repository first, including copies exported for public tests.
version "$repo"

fixture=$tmp/checkout
stage=$tmp/staged-spheres
mkdir -p "$fixture/tools" "$fixture/spheres/tools" "$stage/tools"
cp tools/publish-release "$fixture/tools/"
cp spheres/tools/release-version.py "$fixture/spheres/tools/"
cp spheres/tools/release-version.py "$stage/tools/"
printf 'id = "simul"\nversion = "1.9.0"\n' >"$fixture/plugin.toml"
printf 'id = "spheres"\nversion = "1.9.0"\n\n[unrelated]\nversion = "2.0.0"\n' >"$fixture/spheres/plugin.toml"
cp "$fixture/spheres/plugin.toml" "$stage/plugin.toml"
publish=$fixture/tools/publish-release
preview=$(/bin/bash "$publish" --bump 1.10.0 --dry-run)
[[ $preview == $'plugin.toml: 1.9.0 -> 1.10.0\nspheres/plugin.toml: 1.9.0 -> 1.10.0' ]] || fail "incomplete dry run: $preview"
[[ $(version "$fixture") == 1.9.0 ]] || fail 'dry run changed the manifests'
expect_rejection 'the new version must be greater than 1.9.0' /bin/bash "$publish" --bump 1.8.0

fixture_git() { git -C "$fixture" "$@"; }
blob() { fixture_git hash-object -w -- "$1"; }
snapshot() {
	local root spheres
	spheres=$(printf '100644 blob %s\tplugin.toml\n' "$(blob "$fixture/spheres/plugin.toml")" | fixture_git mktree)
	root=$(printf '100644 blob %s\tplugin.toml\n040000 tree %s\tspheres\n' \
		"$(blob "$fixture/plugin.toml")" "$spheres" | fixture_git mktree)
	fixture_git -c user.name=Fixture -c user.email=fixture@example.invalid commit-tree "$root" -m fixture
}
fixture_git init -q --template=
same=$(snapshot)
/bin/bash "$publish" --bump 1.10.0
printf 'id = "simul"\nversion = "1.10.0"\n' | cmp - "$fixture/plugin.toml"
printf 'id = "spheres"\nversion = "1.10.0"\n\n[unrelated]\nversion = "2.0.0"\n' | cmp - "$fixture/spheres/plugin.toml"
[[ $(version "$fixture") == 1.10.0 ]] || fail 'bumped manifests do not share the new version'

# The source checkout moves on. Staged Spheres still checks its own revision.
staged_metadata() {
	python3 -c 'import json,sys; print(json.dumps(dict(repo=sys.argv[1], commit=sys.argv[2])))' \
		"$fixture" "$1" >"$stage/.tern-release.json"
}
staged_metadata "$same"
TERN_RELEASE_DIR=$stage /bin/sh "$repo/spheres/tools/release-gate"

printf 'id = "spheres"\nversion = "1.9.0"\n' >"$fixture/spheres/plugin.toml"
different=$(snapshot)
expect_rejection 'release versions differ: plugin.toml has 1.10.0; spheres/plugin.toml has 1.9.0' version "$fixture"
expect_rejection 'release versions differ' /bin/bash "$publish" --bump 1.11.0
expect_rejection 'release versions differ' /bin/bash "$publish" --preflight "$different"
expect_rejection 'release versions differ' env TERN_RELEASE_DIR="$fixture" /bin/bash "$repo/tools/release-gate"
staged_metadata "$different"
expect_rejection 'release versions differ' env TERN_RELEASE_DIR="$stage" /bin/sh "$repo/spheres/tools/release-gate"
