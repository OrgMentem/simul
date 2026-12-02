#!/bin/bash
# Run the spheres library, policy extension and CLI tests. Requires Bun.
set -eu
cd "$(dirname "$0")/../spheres"
exec bun test
