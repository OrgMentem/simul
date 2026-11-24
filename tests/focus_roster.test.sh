#!/bin/bash
# Execute the real roster and its real modules with an isolated in-memory Tern.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" focus_roster_cases
