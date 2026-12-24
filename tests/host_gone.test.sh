#!/bin/bash
# The background look records the windows Tern keeps no sessions for, and the
# omp pane maps those windows left stop linking.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/host_harness.sh" host_gone_cases
