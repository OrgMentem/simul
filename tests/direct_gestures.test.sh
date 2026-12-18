#!/bin/bash
# A stop, one idle agent's restart and an idle background agent's bring apply
# at once; a stop right after a send does nothing; the reviews stay for
# several agents and for a turn that stops. On the real roster.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" direct_gestures_cases
