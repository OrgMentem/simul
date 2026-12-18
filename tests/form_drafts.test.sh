#!/bin/bash
# Settings fields save on esc and a tap outside, and keep what cannot be saved as a draft, on the real roster.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" form_drafts_cases
