#!/bin/bash
# The classifier carrier for Simul (lib/reasons.luau builds the request).
#
# Reads one chat-completions body (JSON, `model` set) on stdin and prints
# exactly one JSON line on stdout:
#   { via = "omp", model, answer, usage }   omp's model answered with a JSON
#                                            object (`answer`: that object)
#   { error = "<short reason>", kind }      it did not; kind is `transport`
#                                            (no omp, a status other than 200,
#                                            a timeout, no answer), `model`
#                                            (status 404 or 422: omp cannot
#                                            use the model the setting names;
#                                            no skip marker), `skipped` (omp
#                                            was not asked: an earlier
#                                            transport failure's pause is on;
#                                            the marker is not touched) or
#                                            `output` (omp answered, the text
#                                            is no JSON object)
# An error line also holds `pause_until` (epoch seconds) when omp is paused:
# the skip marker this run wrote, or the one that skipped this call; no
# marker written (no omp, no state folder, a model error), no `pause_until`.
# The line never holds the request text. Exit status is 0 either way.
#
# Simul holds no model key and names no provider: it sends
# `/v1/chat/completions` to `omp auth-gateway stdio`, so the user's omp
# resolves the model (a selector such as anthropic/claude-haiku-5-5, or a role
# such as @smol, the default) and holds its credentials. A cold omp start took 0.54 s, 0.9 s
# of CPU and about 335 MB on the user's Mac (omp 18.18.0, 2026-11-07); 3.5 s on a
# busy Mac (2026-11-05).
#
# The limit mirrors Contracts.TIME.classify_omp_s and stays under
# Contracts.TIME.classify_total_s, the host's limit for this script.
set -u
umask 077

# GLM 5.3: median 1.9 s, p90 4.7 s (2026-11-08), plus omp's start.
OMP_LIMIT_S=14
# A transport failure costs an omp start (up to OMP_LIMIT_S), so it leaves a
# marker and the next calls skip omp until the marker is OMP_SKIP_S old; the
# phrase rules answer meanwhile. An answer that is no JSON (kind `output`) is
# the model's fault, not a reason to stop asking: it leaves no marker.
# The marker's folder is this user's own (tools/private-dir.sh: mode 700, of
# this user, no link), or the tests' SIMUL_CLASSIFY_STATE when it is such a
# folder; without one there is no marker, and no skip.
state_dir() {
	local dir=${SIMUL_CLASSIFY_STATE:-}
	if [ -z "$dir" ]; then
		/bin/sh "$(dirname "$0")/private-dir.sh" simul-classify 2>/dev/null
		return
	fi
	mkdir -p -m 700 "$dir" 2>/dev/null
	[ -n "$(find "$dir" -prune -type d -user "$(id -u)" -perm 700 2>/dev/null)" ] && printf '%s\n' "$dir"
}
STATE_DIR=$(state_dir) || STATE_DIR=
OMP_MARKER=${STATE_DIR:+$STATE_DIR/omp-failed}
OMP_SKIP_S=600
# Every classifier call carries one prompt-cache key, so a provider that
# routes its cache by key (openai-codex through omp's gateway) can read the
# instructions, the same at the head of every prompt, from cache. Without a
# key, codex read nothing from cache even for a repeated 10,757-token body
# (2026-11-18, dev/research/classifier-branch).
CACHE_KEY="simul-classifier"

# The daemon's PATH is short. Append, never prepend, so a stub earlier on PATH
# wins; the last entry is the omp that Tern installs.
PATH="$PATH:${HOME:-}/.local/bin:/opt/homebrew/bin:/usr/local/bin:${HOME:-}/Library/Application Support/Tern/omp/bin"
export PATH

# The end (epoch) of the skip pause this run wrote or found; empty when there is none.
PAUSE_UNTIL=

# fail <kind> <reason>: prints the error line and stops. `pause_until` is there
# when omp is paused (the marker written now, or the one that skipped this call).
fail() {
	jq -c -n --arg kind "$1" --arg why "$2" --arg pause "$PAUSE_UNTIL" \
		'{ error: $why, kind: $kind } + (if $pause != "" then { pause_until: ($pause | tonumber) } else {} end)'
	exit 0
}

if ! command -v jq >/dev/null 2>&1; then
	fail transport "jq not found"
fi

TMP=$(mktemp -d "${TMPDIR:-/tmp}/simul-classify.XXXXXX") || fail transport "no temporary folder"
trap 'rm -rf "$TMP"' EXIT

if ! cat | jq -c --arg key "$CACHE_KEY" 'if type == "object" and (.model | type) == "string" and .model != "" then . + { prompt_cache_key: $key } else error("not a request") end' >"$TMP/body.json" 2>/dev/null; then
	fail transport "bad request"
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

# True while the marker holds an epoch less than OMP_SKIP_S seconds old; then
# PAUSE_UNTIL is when that pause ends.
omp_recently_failed() {
	local stamp now
	[ -n "$OMP_MARKER" ] || return 1
	stamp=$(cat "$OMP_MARKER" 2>/dev/null) || return 1
	case "$stamp" in '' | *[!0-9]*) return 1 ;; esac
	now=$(date +%s)
	[ "$stamp" -le "$now" ] && [ $((now - stamp)) -lt "$OMP_SKIP_S" ] || return 1
	PAUSE_UNTIL=$((stamp + OMP_SKIP_S))
}

# Records the failure in a new file renamed over the marker, never through
# the marker's path; a state folder that cannot be written only costs the skip.
# PAUSE_UNTIL is set only when the marker is there as a regular file at its
# exact path holding this stamp: no marker, no pause. A marker path that is a
# folder (`mv` would put the file inside it) or a link to one is left alone.
omp_failed() {
	local tmp stamp
	[ -n "$OMP_MARKER" ] || return 0
	[ ! -d "$OMP_MARKER" ] || return 0
	tmp=$(mktemp "$STATE_DIR/.omp-failed.XXXXXX" 2>/dev/null) || return 0
	stamp=$(date +%s)
	if printf '%s\n' "$stamp" >"$tmp" 2>/dev/null && mv -f "$tmp" "$OMP_MARKER" 2>/dev/null; then
		if [ -f "$OMP_MARKER" ] && [ ! -L "$OMP_MARKER" ] && [ "$(cat "$OMP_MARKER" 2>/dev/null)" = "$stamp" ]; then
			PAUSE_UNTIL=$((stamp + OMP_SKIP_S))
		fi
	else
		rm -f "$tmp"
	fi
	return 0
}

omp_bin=$(command -v omp 2>/dev/null)
[ -n "$omp_bin" ] || fail transport "omp not found"
if omp_recently_failed; then
	fail skipped "omp skipped after a recent failure"
fi

# Stdin is the request line, so the input ends and omp exits after it answers.
jq -c '{ id: 1, path: "/v1/chat/completions", body: . }' "$TMP/body.json" >"$TMP/omp.in"
"$omp_bin" auth-gateway stdio <"$TMP/omp.in" >"$TMP/omp.out" 2>/dev/null &
if ! await $! "$OMP_LIMIT_S"; then
	omp_failed
	fail transport "omp timed out"
fi

# The answer: the first choice's text as a JSON object. A code fence around
# it goes; so does prose around the outermost braces when that parses.
result=$(jq -c -n '
	def object_of($text):
		($text | sub("^\\s+"; "") | sub("\\s+$"; "") | sub("^```[A-Za-z]*\\s*"; "") | sub("\\s*```$"; "")) as $t
		| ((try ($t | fromjson) catch null) // (try ($t | capture("(?<j>\\{.*\\})"; "s").j | fromjson) catch null))
		| if type == "object" then . else null end;
	first(inputs | select(.id == 1 and .status == 200 and ((.body.choices[0].message.content? // null) | type) == "string")) as $r
	| object_of($r.body.choices[0].message.content) as $answer
	| if $answer == null then empty
	  else { via: "omp", model: ($r.body.model // null), answer: $answer, usage: ($r.body.usage // null) } end' \
	"$TMP/omp.out" 2>/dev/null)
if [ -n "$result" ]; then
	rm -f "$OMP_MARKER" 2>/dev/null
	printf '%s\n' "$result"
	exit 0
fi

# No usable answer. A 200 whose text is no JSON object is the model's output
# (omp works: no marker); a 404 or a 422 means omp could not use the model the
# setting names (kind `model`: it stays wrong until the setting changes, an
# omp start fails fast, and a marker would keep the phrase rules going for 10
# minutes after the setting is mended, so no marker); anything else is
# transport. A 404 or a 422 names the model it could not use; other statuses
# give the number only, so no part of the request can reach the log.
status=$(jq -r -n 'first(inputs | select(.id == 1)) | .status // empty' "$TMP/omp.out" 2>/dev/null)
if [ "$status" = "200" ]; then
	rm -f "$OMP_MARKER" 2>/dev/null
	fail output "the answer is not a JSON object"
fi
why=$(jq -r -n 'first(inputs | select(.id == 1)) as $r
	| if $r == null then "omp gave no answer"
	elif ($r.status == 404 or $r.status == 422) and ($r.body.error.message | type) == "string"
	then "omp answered status \($r.status): \($r.body.error.message[0:160])"
	else "omp answered status \($r.status)" end' "$TMP/omp.out" 2>/dev/null)
case $status in
404 | 422) fail model "${why:-omp answered status $status}" ;;
esac
omp_failed
fail transport "${why:-omp gave no answer}"
