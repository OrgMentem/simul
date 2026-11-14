#!/bin/bash
# Vendors the agent-domains contract fixtures into this folder and writes
# fixtures.luau, which returns their text (the plain `luau` CLI cannot read
# files). Usage: vendor.sh [COMMIT] (default: the one in CONTRACT_COMMIT),
# from the agent-domains repo at $AGENT_DOMAINS_REPO (~/@dev/agent-domains).
set -eu
cd "$(dirname "$0")"
repo=${AGENT_DOMAINS_REPO:-$HOME/@dev/agent-domains}
commit=${1:-$(cat CONTRACT_COMMIT)}
for f in which areas-file focus focus-modes focus-looks seed projects-folder; do
	git -C "$repo" show "$commit:fixtures/$f.json" >"$f.json"
done
printf '%s\n' "$commit" >CONTRACT_COMMIT
./wrap.sh >fixtures.luau
