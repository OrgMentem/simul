#!/bin/bash
# The Mac's layout over a plugin reload while the iPhone holds the pane.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" desk_size_cases
