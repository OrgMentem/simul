#!/bin/bash
# The logos that projects show on their own, with the production roster and a fake Tern.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" auto_logos_cases
