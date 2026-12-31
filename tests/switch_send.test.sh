#!/bin/bash
# A message sent while omp still changes to the model you picked waits for it:
# tests/helpers/switch_send_cases.luau.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" switch_send_cases
