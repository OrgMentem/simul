#!/bin/bash
# Vendors the agent-areas contract fixtures into this folder and writes
# fixtures.luau, which returns their text (the plain `luau` CLI cannot read
# files). Usage: vendor.sh [COMMIT] (default: the one in CONTRACT_COMMIT),
# from the agent-areas repo at $AGENT_AREAS_REPO (~/@dev/agent-areas).
set -eu
cd "$(dirname "$0")"
repo=${AGENT_AREAS_REPO:-$HOME/@dev/agent-areas}
commit=${1:-$(cat CONTRACT_COMMIT)}
for f in which areas-file focus focus-modes focus-looks seed projects-folder; do
	git -C "$repo" show "$commit:fixtures/$f.json" >"$f.json"
done
printf '%s\n' "$commit" >CONTRACT_COMMIT
./wrap.sh >fixtures.luau
