#!/bin/bash
# A crew card keeps its lane while its rewind is open, through the real
# roster's look and adopt (tests/helpers/rewind_lane_cases.luau).
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" rewind_lane_cases
