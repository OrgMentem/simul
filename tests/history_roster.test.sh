#!/bin/bash
# The open card's conversation on the real roster (tests/helpers/history_cases.luau).
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" history_cases
