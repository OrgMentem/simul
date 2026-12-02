#!/bin/bash
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" move_roster_cases
