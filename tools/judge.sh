#!/bin/bash
# The judge carrier for Agent Radar (lib/reasons.luau builds the request).
#
# Reads one System One request body (JSON, without `model`) on stdin and
# prints exactly one JSON line on stdout:
#   { via = "omp" | "keychain", model, answers, usage }   a path answered
#   { error = "<short reason>" }                           both paths failed
# The line never holds the request text or the key. Exit status is 0 either way.
#
# Path 1 asks the TypeSafe API directly with the key from the macOS keychain:
# one curl. Path 2, only when path 1 gave no answer, asks
# `omp auth-gateway stdio` (omp's own credentials): a cold omp start took
# 3.5 s, 1 s of CPU and 325 MB on the user's Mac (2026-11-05), so it is the
# fallback. The key moves only through the pipe between `security` and curl's
# header input (`-H @-`): never an argument, the environment, a file, stdout,
# stderr or a log.
#
# The models, the URL and the keychain path's 5 s limit mirror Contracts.JUDGE
# and Contracts.TIME.judge_path_s; change them together. Both limits together
# stay under Contracts.TIME.judge_total_s, the host's limit for this script.
set -u
umask 077

OMP_MODEL="typesafe/jev-latest"
DIRECT_MODEL="jev-latest"
DIRECT_URL="https://api.typesafe.ai/v1/systemone"
PATH_LIMIT_S=5
# Twice the measured cold start: a lower limit on a busy Mac killed omp while it
# started and set the skip marker below for ten minutes.
OMP_LIMIT_S=7
SERVICE="${AGENT_RADAR_TYPESAFE_SERVICE:-typesafe-api-key}"
ACCOUNT="${AGENT_RADAR_TYPESAFE_ACCOUNT:-${USER:-$(id -un)}}"
# A failed omp attempt costs a process start (up to OMP_LIMIT_S), so it leaves a
# marker and the next calls skip omp until the marker is OMP_SKIP_S old.
STATE_DIR="${AGENT_RADAR_JUDGE_STATE:-${TMPDIR:-/tmp}/agent-radar-judge}"
OMP_MARKER="$STATE_DIR/omp-failed"
OMP_SKIP_S=600

# The daemon's PATH is short. Append, never prepend, so a stub earlier on PATH wins.
PATH="$PATH:${HOME:-}/.local/bin:/opt/homebrew/bin:/usr/local/bin:${HOME:-}/Library/Application Support/Tern/omp/bin"
export PATH

if ! command -v jq >/dev/null 2>&1; then
	printf '%s\n' '{"error":"jq not found"}'
	exit 0
fi

TMP=$(mktemp -d "${TMPDIR:-/tmp}/agent-radar-judge.XXXXXX") || {
	printf '%s\n' '{"error":"no temporary folder"}'
	exit 0
}
trap 'rm -rf "$TMP"' EXIT

# An empty Lua table may arrive as {} where the API wants [].
if ! cat | jq -c 'if type == "object" then
	(if (.state? | type) == "object" and (.state.blocked_reasons | type) == "object" and (.state.blocked_reasons | length) == 0
	then .state.blocked_reasons = [] else . end)
	else error("not an object") end' >"$TMP/body.json" 2>/dev/null; then
	printf '%s\n' '{"error":"bad request"}'
	exit 0
fi

# Waits for background job $1 for at most $2 seconds; then kills it and its
# children. macOS has no `timeout`. Returns 1 when it had to kill.
await() {
	local pid=$1 ticks=$(($2 * 10))
	while kill -0 "$pid" 2>/dev/null && [ "$ticks" -gt 0 ]; do
		sleep 0.1
		ticks=$((ticks - 1))
	done
	if kill -0 "$pid" 2>/dev/null; then
		pkill -TERM -P "$pid" 2>/dev/null
		kill -TERM "$pid" 2>/dev/null
		sleep 0.2
		pkill -KILL -P "$pid" 2>/dev/null
		kill -KILL "$pid" 2>/dev/null
		{ wait "$pid"; } 2>/dev/null
		return 1
	fi
	{ wait "$pid"; } 2>/dev/null
	return 0
}

# True while the marker holds an epoch less than OMP_SKIP_S seconds old.
omp_recently_failed() {
	local stamp now
	stamp=$(cat "$OMP_MARKER" 2>/dev/null) || return 1
	case "$stamp" in '' | *[!0-9]*) return 1 ;; esac
	now=$(date +%s)
	[ "$stamp" -le "$now" ] && [ $((now - stamp)) -lt "$OMP_SKIP_S" ]
}

# Records the failure; a state folder that cannot be written only costs the skip.
omp_failed() {
	mkdir -p "$STATE_DIR" 2>/dev/null && chmod 700 "$STATE_DIR" 2>/dev/null
	date +%s >"$OMP_MARKER" 2>/dev/null
	return 0
}

# Both paths report one jq filter's result: the answer line, or nothing.
ANSWER='{ via: $via, model: (.model // $model), answers: .answers, usage: .usage }'

# Path 1: the keychain key. The existence check prints nothing and reads no secret.
key_why=""
if ! security find-generic-password -s "$SERVICE" -a "$ACCOUNT" >/dev/null 2>&1; then
	key_why="no keychain key"
else
	jq -c --arg model "$DIRECT_MODEL" '. + { model: $model }' "$TMP/body.json" >"$TMP/direct.json"
	(
		security find-generic-password -s "$SERVICE" -a "$ACCOUNT" -w 2>/dev/null |
			{ printf 'Authorization: Bearer '; cat; } |
			curl -sS --max-time "$PATH_LIMIT_S" -X POST \
				-H 'Content-Type: application/json' -H @- \
				--data-binary @"$TMP/direct.json" \
				-o "$TMP/direct.out" -w '%{http_code}' "$DIRECT_URL" >"$TMP/direct.code" 2>/dev/null
		echo "$?" >"$TMP/direct.rc"
	) >/dev/null 2>&1 &
	if await $! "$PATH_LIMIT_S"; then
		code=$(cat "$TMP/direct.code" 2>/dev/null)
		rc=$(cat "$TMP/direct.rc" 2>/dev/null)
		result=""
		if [ "$code" = "200" ]; then
			result=$(jq -c --arg via keychain --arg model "$DIRECT_MODEL" \
				"select((.answers | type) == \"object\") | $ANSWER" "$TMP/direct.out" 2>/dev/null)
		fi
		if [ -n "$result" ]; then
			printf '%s\n' "$result"
			exit 0
		fi
		if [ "${rc:-1}" != "0" ]; then
			key_why="keychain curl exit ${rc:-unknown}"
		else
			key_why="keychain answered status ${code:-none}"
		fi
	else
		key_why="keychain timed out"
	fi
fi

# Path 2: omp. Stdin is the request line, so the input ends and omp exits after it answers.
omp_why="omp not found"
omp_bin=$(command -v omp 2>/dev/null)
if [ -n "$omp_bin" ] && omp_recently_failed; then
	omp_why="omp skipped after a recent failure"
elif [ -n "$omp_bin" ]; then
	jq -c --arg model "$OMP_MODEL" '{ id: 1, path: "/v1/systemone", body: (. + { model: $model }) }' "$TMP/body.json" >"$TMP/omp.in"
	"$omp_bin" auth-gateway stdio <"$TMP/omp.in" >"$TMP/omp.out" 2>/dev/null &
	if await $! "$OMP_LIMIT_S"; then
		result=$(jq -c -n --arg via omp --arg model "$OMP_MODEL" \
			"first(inputs | select(.id == 1 and .status == 200 and (.body.answers | type) == \"object\") | .body | $ANSWER)" \
			"$TMP/omp.out" 2>/dev/null)
		if [ -n "$result" ]; then
			rm -f "$OMP_MARKER" 2>/dev/null
			printf '%s\n' "$result"
			exit 0
		fi
		status=$(jq -r -n 'first(inputs | select(.id == 1) | .status) // "none"' "$TMP/omp.out" 2>/dev/null)
		omp_why="omp answered status ${status:-none}"
		omp_failed
	else
		omp_why="omp timed out"
		omp_failed
	fi
fi

jq -c -n --arg why "$key_why; $omp_why" '{ error: $why }'
exit 0
