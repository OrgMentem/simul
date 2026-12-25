#!/bin/bash
# A pane whose omp is gone forgets what its transcript said, so another
# program in it shows none of it; a link that is missing for one look does not.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/host_harness.sh" host_forget_cases
