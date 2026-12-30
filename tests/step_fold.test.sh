#!/bin/bash
# A compaction or restore before a message folds the card until the message
# goes: tests/helpers/step_fold_cases.luau.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" step_fold_cases
