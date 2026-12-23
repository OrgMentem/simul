#!/bin/bash
# The order the host half reads transcripts in (host.luau next_extract).
set -euo pipefail
exec bash "$(dirname "$0")/helpers/host_harness.sh" host_read_order_cases
