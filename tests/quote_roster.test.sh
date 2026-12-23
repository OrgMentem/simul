#!/bin/bash
# A quote into a reply that waits to be sent, through the real roster.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" quote_roster_cases
