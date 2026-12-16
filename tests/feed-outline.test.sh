#!/bin/bash
# omp runs TypeScript extensions in Bun; no packages or network are needed.
set -euo pipefail
cd "$(dirname "$0")/.."
bun tests/feed-outline.test.ts
