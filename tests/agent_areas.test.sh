#!/bin/bash
# Run the agent-areas library, policy extension and CLI tests. Requires Bun.
set -eu
cd "$(dirname "$0")/../agent-areas"
exec bun test
