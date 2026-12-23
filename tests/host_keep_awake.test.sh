#!/bin/bash
# The host half keeps the agents in Needs you awake (lib/keep_awake.luau).
set -euo pipefail
exec bash "$(dirname "$0")/helpers/host_harness.sh" host_keep_awake_cases
