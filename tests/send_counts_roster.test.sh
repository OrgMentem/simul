#!/bin/bash
# The send counts from the real roster: each way a reply leaves a card counts
# as its source, a held send counts when it goes, a menu command not at all,
# and Settings shows the counts.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" send_count_cases
