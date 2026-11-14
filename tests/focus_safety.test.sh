#!/bin/bash
# All focus fixtures use injected IO or temporary XDG folders.
# Never inspect the user's config or state, even to check absence.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d /tmp/ar-focus-safety.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
export XDG_CONFIG_HOME=$tmp/config XDG_STATE_HOME=$tmp/state
luau tests/focus_poll.test.luau
luau tests/focus_fixture.test.luau
if grep -nE '"/agent-domains(/|")|"/domains\.json"' lib/domains_file.luau lib/focus.luau; then
  echo 'FAIL an old config or state folder remains'
  exit 1
fi
echo 'ok fixtures use temporary XDG folders; readers name only the new folders'
