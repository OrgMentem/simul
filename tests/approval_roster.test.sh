#!/bin/bash
# A card's answer to omp's approval goes only to the call the card showed.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" approval_roster_cases
