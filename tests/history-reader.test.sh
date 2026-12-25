#!/bin/bash
# omp runs TypeScript in Bun; no packages or network are needed.
set -euo pipefail
cd "$(dirname "$0")/.."
bun tests/history-reader.test.ts
