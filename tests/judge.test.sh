#!/bin/bash
# Tests tools/judge.sh with a stub `omp` first on PATH (and stub `security` and
# `curl`, which must never run: the carrier holds no key). Checks omp's judge
# role as the one path, the one-line output, the time limit, the skip marker
# and that no request text reaches stdout, stderr or the error line.
# Exits 1 when any check fails.
set -u
cd "$(dirname "$0")/.." || exit 1
JUDGE="$PWD/tools/judge.sh"
export PATH="/opt/homebrew/bin:$PATH"

T=$(mktemp -d "${TMPDIR:-/tmp}/judge-test.XXXXXX")
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/tmp"
# Every case keeps the skip marker in the test's own folder; set_mode clears it.
STATE="$T/state"
export AGENT_RADAR_JUDGE_STATE="$STATE"
SECRET_TEXT="SECRET-FINAL-MESSAGE-TEXT"

failures=0
check() {
	if [ "$2" = "ok" ]; then
		echo "ok   $1"
	else
		failures=$((failures + 1))
		echo "FAIL $1${3:+: $3}"
	fi
}

# The stubs record their arguments in $T/calls.log. omp's behaviour comes from
# the file $T/mode.omp.
stub() {
	local body
	body=$(cat)
	body=${body//@T@/$T}
	body=${body//@SECRET@/$SECRET_TEXT}
	printf '%s\n' "$body" >"$T/bin/$1"
	chmod +x "$T/bin/$1"
}

stub omp <<'EOF'
#!/bin/bash
echo "omp $*" >>@T@/calls.log
cat >@T@/omp.stdin
case "$(cat @T@/mode.omp)" in
answer)
	echo '{"ready":true,"version":"stub"}'
	echo '{"id":1,"status":200,"body":{"model":"openrouter/typesafe/jev-1.14","answers":{"kind":{"choice":"done","confidence":0.9},"need":{"choice":"none","confidence":0.9},"waits_for":{"choice":"none","confidence":0.9}},"usage":{"input_tokens":5,"output_tokens":2}}}'
	;;
chat)
	echo '{"ready":true,"version":"stub"}'
	echo '{"id":1,"status":422,"body":{"error":{"type":"invalid_request_error","message":"Model mistral/mistral-medium-latest does not answer System One judgments"}}}'
	;;
missing)
	echo '{"ready":true,"version":"stub"}'
	echo '{"id":1,"status":404,"body":{"error":{"message":"No available model matches \"@judge\""}}}'
	;;
billing)
	echo '{"ready":true,"version":"stub"}'
	echo '{"id":1,"status":402,"body":{"error":{"message":"API error (402) for @SECRET@"}}}'
	;;
crash) exit 3 ;;
hang)
	echo '{"ready":true,"version":"stub"}'
	sleep 30
	;;
esac
EOF

for tool in security curl; do
	stub "$tool" <<EOF
#!/bin/bash
echo "$tool \$*" >>@T@/calls.log
exit 1
EOF
done

# set_mode <omp>
set_mode() {
	echo "$1" >"$T/mode.omp"
	rm -f "$T/omp.stdin"
	rm -rf "$STATE"
	: >"$T/calls.log"
}

REQUEST="{\"state\":{\"final_message\":\"$SECRET_TEXT\",\"open_todos\":0,\"blocked_reasons\":{}},\"questions\":{\"kind\":{\"type\":\"choice\"}}}"

# run_judge [stdin]: runs the script with the stubs; sets $out, $err, $lines, $secs.
run_judge() {
	local start=$SECONDS
	printf '%s' "${1-$REQUEST}" | PATH="$T/bin:$PATH" TMPDIR="$T/tmp" bash "$JUDGE" >"$T/out" 2>"$T/err"
	secs=$((SECONDS - start))
	out=$(cat "$T/out")
	err=$(cat "$T/err")
	lines=$(wc -l <"$T/out" | tr -d ' ')
}

# invariants <name>: one JSON line, no request text, no key lookup, no leftover temporary files.
invariants() {
	local ok=ok why=""
	[ "$lines" = "1" ] || { ok=bad; why="$lines lines"; }
	printf '%s' "$out" | jq -e 'type == "object"' >/dev/null 2>&1 || { ok=bad; why="$why not a JSON object"; }
	check "$1: one JSON line" "$ok" "$why"
	check "$1: no request text in stdout or stderr" "$(printf '%s' "$out$err" | grep -qF "$SECRET_TEXT" && echo bad || echo ok)"
	check "$1: no keychain or curl call" "$(grep -qE '^(security|curl) ' "$T/calls.log" && echo bad || echo ok)" "$(grep -E '^(security|curl) ' "$T/calls.log")"
	local left
	left=$(find "$T/tmp" -mindepth 1 | wc -l | tr -d ' ')
	check "$1: temporary files are removed" "$([ "$left" = "0" ] && echo ok || echo bad)" "$left left"
}

MARKER="$STATE/omp-failed"
# marker_fresh: the marker holds an epoch from the last 10 s.
marker_fresh() {
	local stamp now
	stamp=$(cat "$MARKER" 2>/dev/null) || return 1
	case "$stamp" in '' | *[!0-9]*) return 1 ;; esac
	now=$(date +%s)
	[ $((now - stamp)) -le 10 ]
}

# 1. omp's judge role answers.
set_mode answer
run_judge
invariants "judge answers"
check "judge answers: via omp, with the model that answered" "$(printf '%s' "$out" | jq -e '.via == "omp" and .model == "openrouter/typesafe/jev-1.14" and .answers.kind.choice == "done" and .usage.input_tokens == 5' >/dev/null 2>&1 && echo ok || echo bad)" "$out"
check "judge answers: omp is asked for auth-gateway stdio" "$(grep -qxF 'omp auth-gateway stdio' "$T/calls.log" && echo ok || echo bad)"
check "judge answers: the omp line asks the judge role on /v1/systemone with the request" "$(jq -e '.id == 1 and .path == "/v1/systemone" and .body.model == "@judge" and .body.state.final_message == "'"$SECRET_TEXT"'" and .body.questions.kind.type == "choice"' "$T/omp.stdin" >/dev/null 2>&1 && echo ok || echo bad)" "$(cat "$T/omp.stdin" 2>/dev/null)"
check "judge answers: the omp line is one JSON line" "$([ "$(wc -l <"$T/omp.stdin" | tr -d ' ')" = "1" ] && echo ok || echo bad)"
check "judge answers: an empty blocked_reasons object goes out as an array" "$(jq -e '.body.state.blocked_reasons == []' "$T/omp.stdin" >/dev/null 2>&1 && echo ok || echo bad)"
check "judge answers: no marker" "$([ -e "$MARKER" ] && echo bad || echo ok)"

# 2. the judge role resolves to a chat model (an omp before PR #15231, or no judge set): the reason names it.
set_mode chat
run_judge
invariants "chat model"
check "chat model: an error line with the status and omp's reason" "$(printf '%s' "$out" | jq -e 'keys == ["error"] and (.error | startswith("omp answered status 422: Model mistral/mistral-medium-latest does not answer"))' >/dev/null 2>&1 && echo ok || echo bad)" "$out"
check "chat model: the marker is written" "$(marker_fresh && echo ok || echo bad)" "$(cat "$MARKER" 2>/dev/null)"
check "chat model: the state folder is mode 700" "$([ "$(stat -f %Lp "$STATE")" = "700" ] && echo ok || echo bad)"

# 3. no judge model omp can route.
set_mode missing
run_judge
invariants "no judge model"
check "no judge model: an error line with the status and omp's reason" "$(printf '%s' "$out" | jq -e '.error == "omp answered status 404: No available model matches \"@judge\""' >/dev/null 2>&1 && echo ok || echo bad)" "$out"

# 4. any other error status: the status only, never the provider's message.
set_mode billing
run_judge
invariants "provider error"
check "provider error: the status only" "$(printf '%s' "$out" | jq -e '.error == "omp answered status 402"' >/dev/null 2>&1 && echo ok || echo bad)" "$out"

# 5. omp crashes.
set_mode crash
run_judge
invariants "omp crashes"
check "omp crashes: an error line and the marker" "$(printf '%s' "$out" | jq -e '.error == "omp gave no answer"' >/dev/null 2>&1 && marker_fresh && echo ok || echo bad)" "$out"

# 6. omp hangs: the watchdog ends it after 7 s.
set_mode hang
run_judge
invariants "omp hangs"
check "omp hangs: an error line after about 7 s" "$(printf '%s' "$out" | jq -e '.error == "omp timed out"' >/dev/null 2>&1 && [ "$secs" -ge 6 ] && [ "$secs" -le 11 ] && echo ok || echo bad)" "$secs s: $out"
check "omp hangs: the marker is written" "$(marker_fresh && echo ok || echo bad)"

# 7. the skip marker: after a failure omp is skipped for 600 s.
: >"$T/calls.log"
echo answer >"$T/mode.omp"
run_judge
invariants "skip"
check "skip: omp is not started while the marker is fresh" "$(grep -qE '^omp ' "$T/calls.log" && echo bad || echo ok)"
check "skip: an error line says so" "$(printf '%s' "$out" | jq -e '.error == "omp skipped after a recent failure"' >/dev/null 2>&1 && echo ok || echo bad)" "$out"

echo $(($(date +%s) - 590)) >"$MARKER"
: >"$T/calls.log"
run_judge
check "skip: a marker 590 s old still skips omp" "$(grep -qE '^omp ' "$T/calls.log" && echo bad || echo ok)"

echo $(($(date +%s) - 601)) >"$MARKER"
: >"$T/calls.log"
run_judge
invariants "skip expired"
check "skip expired: a marker older than 600 s lets omp try again" "$(grep -qE '^omp ' "$T/calls.log" && printf '%s' "$out" | jq -e '.via == "omp"' >/dev/null 2>&1 && echo ok || echo bad)" "$out"
check "skip expired: an answer removes the marker" "$([ -e "$MARKER" ] && echo bad || echo ok)"

# 8. a request that is not a JSON object.
set_mode answer
run_judge 'not json'
invariants "bad request"
check "bad request: an error line and no call" "$(printf '%s' "$out" | jq -e '.error == "bad request"' >/dev/null 2>&1 && ! grep -qE '^omp ' "$T/calls.log" && echo ok || echo bad)" "$out"

if [ "$failures" -gt 0 ]; then
	echo "$failures check(s) failed"
	exit 1
fi
echo "all checks passed"
