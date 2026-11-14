#!/bin/bash
# Prints fixtures.luau: a Luau module that returns the text of each fixture
# file of this folder, byte for byte (tests/domains_fixtures.test.sh checks it).
set -eu
cd "$(dirname "$0")"
echo "-- Written by wrap.sh from the JSON files beside it; do not edit."
echo "-- Contract commit: $(cat CONTRACT_COMMIT)"
echo "return {"
for f in which areas-file focus focus-modes focus-looks seed projects-folder; do
	printf '\t["%s"] = [==[\n' "$f"
	cat "$f.json"
	printf ']==],\n'
done
echo "}"
