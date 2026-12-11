#!/bin/bash
# The open card follows its agent to a new lane unless your own act moved it
# (roster.luau `repair`), through the real roster.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" open_follow_cases
