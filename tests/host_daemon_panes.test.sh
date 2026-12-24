#!/bin/bash
# Which host half stores the daemon's panes (host.luau step, lib/daemon_panes.luau).
set -euo pipefail
cd "$(dirname "$0")"
bash helpers/host_harness.sh host_daemon_panes_cases
bash helpers/host_harness.sh host_window_panes_cases
