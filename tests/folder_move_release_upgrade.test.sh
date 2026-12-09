#!/bin/sh
# Replay the records from real releases against the current production readers.
set -eu
cd "$(dirname -- "$0")/.."
if [ ! -s tests/fixtures/folder_move_upgrade.luau ]; then
	echo 'Missing tests/fixtures/folder_move_upgrade.luau. Generate it with tools/generate-folder-move-upgrade-fixtures in the release repository.' >&2
	exit 1
fi
exec luau tests/folder_move_model.test.luau -a "${1:-all}" "${2:-1}" release-upgrade
