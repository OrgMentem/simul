#!/bin/bash
# The new-agent form goes back where it opened from, on the real roster.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" new_origin_cases
