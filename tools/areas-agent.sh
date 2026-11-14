#!/bin/sh
# The agent button of settings › Bases (lib/areas_agent.luau) runs this
# through tern.process.run.
#
#   bases-agent.sh check            prints "ok <version> <path>", "old <version> <path> <missing flags>"
#                             or "missing"; then the default model on a line of its own
#   bases-agent.sh run PIDFILE ARGS  writes its pid to PIDFILE and execs omp with ARGS
#                             (so the pid is omp's, and a cancel can kill it)
#
# omp is found on the PATH, else in the usual install folders: the app that
# runs the plugin may have a shorter PATH than a shell.
set -u
find_omp() {
	command -v omp 2>/dev/null && return 0
	for p in /opt/homebrew/bin/omp /usr/local/bin/omp "$HOME/.local/bin/omp" "$HOME/.bun/bin/omp"; do
		[ -x "$p" ] && { echo "$p"; return 0; }
	done
	return 1
}

case ${1:-} in
check)
	omp=$(find_omp) || { echo missing; exit 0; }
	version=$("$omp" --version 2>/dev/null | head -1 | sed 's/^omp\///')
	help=$("$omp" --help 2>/dev/null)
	missing=""
	for flag in --print --mode --append-system-prompt --no-tools --tools --no-extensions --no-skills --no-rules --no-context-files --config --max-time --max-cost --approval-mode --session-dir --resume; do
		printf '%s' "$help" | grep -q -- "$flag" || missing="$missing $flag"
	done
	if [ -n "$missing" ]; then
		echo "old $version $omp$missing"
	else
		echo "ok $version $omp"
	fi
	"$omp" config get modelRoles --json 2>/dev/null | tr -d '\n' | sed -n 's/.*"default": *"\([^"]*\)".*/\1/p'
	echo
	;;
run)
	pidfile=$2
	shift 2
	omp=$(find_omp) || { echo "omp not found" >&2; exit 127; }
	echo $$ >"$pidfile"
	exec "$omp" "$@"
	;;
*)
	echo "usage: bases-agent.sh check | run PIDFILE ARGS" >&2
	exit 2
	;;
esac
