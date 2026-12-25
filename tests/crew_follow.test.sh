#!/bin/bash
# The open card and its agent as crews form and end, on the real roster.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" crew_follow_cases
