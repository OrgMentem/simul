#!/bin/bash
# A tap that arrives after its card changed does nothing (lib/shown.luau),
# through the real roster.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" late_tap_cases
