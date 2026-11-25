#!/bin/bash
# A reply that did not go opens its card again, or the dock names the agent.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" send_fail_cases
