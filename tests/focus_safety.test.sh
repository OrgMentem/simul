#!/bin/bash
# All focus fixtures use injected IO or temporary XDG folders. The real
# agent-domains folders must remain absent on this workstation.
set -euo pipefail
cd "$(dirname "$0")/.."
for path in "$HOME/.config/agent-domains" "$HOME/.local/state/agent-domains"; do
  test ! -e "$path" || { echo "FAIL real path exists before fixture: $path"; exit 1; }
done
luau tests/focus_poll.test.luau
luau tests/focus_fixture.test.luau
for path in "$HOME/.config/agent-domains" "$HOME/.local/state/agent-domains"; do
  test ! -e "$path" || { echo "FAIL fixture touched real path: $path"; exit 1; }
done
echo 'ok   real config and state agent-domains folders remain absent'
