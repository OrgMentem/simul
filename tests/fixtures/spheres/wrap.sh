#!/bin/bash
# Print a Luau module that returns the JSON texts byte for byte.
set -eu
cd "$(dirname "$0")"
echo "-- Written by wrap.sh from the JSON files beside it; do not edit."
echo "return {"
for f in spheres-file membership policy migrate seed focus projects-folder access; do
	printf '\t["%s"] = [==[\n' "$f"
	cat "$f.json"
	printf ']==],\n'
done
echo "}"
