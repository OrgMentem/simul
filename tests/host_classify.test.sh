#!/bin/bash
# An omp message that opens a live run has its own classifier input.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/host_harness.sh" host_classify_cases
