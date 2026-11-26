#!/bin/bash
# What the open cards' subagent tails read is one bounded map, the least recently used out first.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" sub_cache_cases
