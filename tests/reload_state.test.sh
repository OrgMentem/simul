#!/bin/bash
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" reload_state_cases
