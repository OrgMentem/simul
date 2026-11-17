#!/bin/bash
# Registry and scope fixtures only; no packages, live omp or network.
set -euo pipefail
cd "$(dirname "$0")/.."
bun tests/feed-settings.test.ts
