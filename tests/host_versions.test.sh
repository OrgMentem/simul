#!/bin/bash
# The host drops the stored omp version of a pane that runs another program now.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/host_harness.sh" host_versions_cases
