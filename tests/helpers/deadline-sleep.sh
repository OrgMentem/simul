#!/bin/sh
# Advance only the selected deadline, once its fixture command is running.
[ "$1" = "${TEST_DEADLINE_S:-}" ] || exec /bin/sleep "$@"
for n in $(seq 1 3000); do
	[ ! -s "$DEADLINE_READY" ] || exit 0
	/bin/sleep 0.02
done
exit 1
