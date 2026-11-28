#!/bin/bash
# Synthetic omp objects only; no packages, live omp or network.
set -euo pipefail
cd "$(dirname "$0")/.."
bun tests/feed-start.test.ts
