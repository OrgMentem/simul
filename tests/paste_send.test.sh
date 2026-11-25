#!/bin/bash
# A long pasted prompt goes into a reply as a token and out past the outbox's limit.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" paste_send_cases
