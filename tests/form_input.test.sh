#!/bin/bash
# Typed form text survives Submit, menus, other fields and refusals, on the real roster.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" form_input_cases
