#!/bin/bash
# A kv read that raises before `tern inspect` starts does not stop the host's looks.
set -euo pipefail
exec bash "$(dirname "$0")/helpers/host_harness.sh" host_inspect_cases
