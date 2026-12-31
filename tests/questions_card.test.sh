#!/bin/bash
# A question from omp's record is drawn on its card and answered with one
# message to omp, through the real roster and the real reader.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" questions_card_cases
