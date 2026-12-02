#!/bin/bash
# Run the Edit spheres UI against the production roster and a fake Tern.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" spheres_mode_cases
