#!/bin/bash
# Settings fields keep their drafts through esc and a tap outside, on the real roster.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" form_drafts_cases
