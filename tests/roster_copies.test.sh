#!/bin/bash
# Two copies of one roster block (Tern's app and daemon) sharing its outbox.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/roster_harness.sh" roster_copies_cases
