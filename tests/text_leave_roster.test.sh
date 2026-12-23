#!/bin/bash
# A tap on the open card's text leaves the reply field for good: no focus is
# left, the header then folds the card, and a Mac's keys still reach the field.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" text_leave_cases
