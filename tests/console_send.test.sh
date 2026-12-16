#!/bin/bash
# The card's field for an omp console sends only to the console it was typed for.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" console_send_cases
