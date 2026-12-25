#!/bin/bash
# A closed window whose probe fails (host.luau run_background).
set -euo pipefail
exec bash "$(dirname "$0")/helpers/host_harness.sh" host_closed_probe_cases
