#!/bin/bash
# The earlier request a reminder shows is one of the same conversation.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/host_harness.sh" host_earlier_cases
