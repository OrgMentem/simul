#!/bin/bash
# An omp on another host through the real host half (host.luau): its card facts,
# its whole reply, and nothing read from this machine's disk for it.
set -euo pipefail
bash "$(dirname "$0")/helpers/host_harness.sh" host_remote_cases
exec bash "$(dirname "$0")/helpers/host_harness.sh" host_remote_reload_cases
