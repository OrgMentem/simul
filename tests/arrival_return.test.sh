#!/bin/bash
# A card that the window's lists leave out for a moment comes back with no
# banner (lib/arrival.luau `returned`), through the real roster.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" arrival_return_cases
