#!/bin/bash
# omp's own word for the session of a pane, before Tern's (host.luau poll_feeds).
set -euo pipefail
exec bash "$(dirname "$0")/helpers/host_harness.sh" host_switch_cases
