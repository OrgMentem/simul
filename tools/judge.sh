#!/bin/bash
# The judge carrier for Agent Radar (lib/reasons.luau builds the request).
#
# Reads one System One request body (JSON, without `model`) on stdin and
# prints exactly one JSON line on stdout:
#   { via = "omp", model, answers, usage }   omp's judge answered
#   { error = "<short reason>" }             it did not
# The line never holds the request text. Exit status is 0 either way.
#
# Agent Radar holds no model key and names no provider: it asks omp's `judge`
# role (`@judge`) through `omp auth-gateway stdio`, so the user's omp picks the
# model and its credentials. The gateway falls back only through a
# `retry.fallbackChains` entry while `modelRoles.judge` is set, never through
# the role's built-in list (checked 2026-11-07 against omp PR #15231). That needs
# an omp whose stdio gateway routes judge models (omp PR #15231): an older one
# answers 404 (no judge model) or 422 (the role resolves to a chat model), and
# the phrase rules decide. A cold omp start took 0.54 s, 0.9 s of CPU and about
# 335 MB on the user's Mac (omp 18.18.0, 2026-11-07); 3.5 s on a busy Mac
# (2026-11-05).
#
# The model mirrors Contracts.JUDGE.omp_model; the limit stays under
# Contracts.TIME.judge_total_s, the host's limit for this script.
set -u
umask 077

OMP_MODEL="@judge"
# A cold start on a busy Mac, a judgment and one fallback hop.
OMP_LIMIT_S=7
# A failed attempt costs an omp start (up to OMP_LIMIT_S), so it leaves a marker
# and the next calls skip omp until the marker is OMP_SKIP_S old; the phrase
# rules answer meanwhile.
STATE_DIR="${AGENT_RADAR_JUDGE_STATE:-${TMPDIR:-/tmp}/agent-radar-judge}"
OMP_MARKER="$STATE_DIR/omp-failed"
OMP_SKIP_S=600

# The daemon's PATH is short. Append, never prepend, so a stub earlier on PATH
# wins; the last entry is the omp that Tern installs.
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

omp_bin=$(command -v omp 2>/dev/null)
if [ -z "$omp_bin" ]; then
	why="omp not found"
elif omp_recently_failed; then
	why="omp skipped after a recent failure"
else
	# Stdin is the request line, so the input ends and omp exits after it answers.
	jq -c --arg model "$OMP_MODEL" '{ id: 1, path: "/v1/systemone", body: (. + { model: $model }) }' "$TMP/body.json" >"$TMP/omp.in"
	"$omp_bin" auth-gateway stdio <"$TMP/omp.in" >"$TMP/omp.out" 2>/dev/null &
	if await $! "$OMP_LIMIT_S"; then
		result=$(jq -c -n --arg model "$OMP_MODEL" \
			'first(inputs | select(.id == 1 and .status == 200 and (.body.answers | type) == "object") | .body
			| { via: "omp", model: (.model // $model), answers: .answers, usage: .usage })' \
			"$TMP/omp.out" 2>/dev/null)
		if [ -n "$result" ]; then
			rm -f "$OMP_MARKER" 2>/dev/null
			printf '%s\n' "$result"
			exit 0
		fi
		# A 404 or a 422 names the model it could not use (no judge model, or a
		# role that resolves to a chat model); other errors give the status only,
		# so no part of the request can reach the log.
		why=$(jq -r -n 'first(inputs | select(.id == 1)) as $r
			| if $r == null then "omp gave no answer"
			elif ($r.status == 404 or $r.status == 422) and ($r.body.error.message | type) == "string"
			then "omp answered status \($r.status): \($r.body.error.message[0:160])"
			else "omp answered status \($r.status)" end' "$TMP/omp.out" 2>/dev/null)
		why=${why:-omp gave no answer}
		omp_failed
	else
		why="omp timed out"
		omp_failed
	fi
fi

jq -c -n --arg why "$why" '{ error: $why }'
exit 0
