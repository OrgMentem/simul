#!/bin/bash
# The open card's message after a failed read: retries, then the host's read.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" roster_full_retry_cases
