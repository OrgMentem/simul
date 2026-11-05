#!/bin/bash
# Tests tools/judge.sh with stub `omp`, `security` and `curl` first on PATH.
# Checks the two paths (keychain first, omp as the fallback), the one-line
# output, the time limits and that the stub key never shows in an argument
# list, the environment, stdout or stderr.
# Exits 1 when any check fails.
set -u
cd "$(dirname "$0")/.." || exit 1
JUDGE="$PWD/tools/judge.sh"
export PATH="/opt/homebrew/bin:$PATH"

T=$(mktemp -d "${TMPDIR:-/tmp}/judge-test.XXXXXX")
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/tmp"
# Every case keeps the negative cache in the test's own folder; set_modes clears it.
STATE="$T/state"
export AGENT_RADAR_JUDGE_STATE="$STATE"
KEY="stub-key-9f3a7c1d-do-not-leak"
SECRET_TEXT="SECRET-FINAL-MESSAGE-TEXT"
ACCOUNT_NOW="${USER:-$(id -un)}"

failures=0
check() {
	if [ "$2" = "ok" ]; then
		echo "ok   $1"
	else
		failures=$((failures + 1))
		echo "FAIL $1${3:+: $3}"
	fi
}

# The stubs record their arguments in $T/calls.log and flag a key in their own
# environment in $T/leak. Behaviour comes from the files $T/mode.<name>.
stub() {
	local body
	body=$(cat)
	body=${body//@KEY@/$KEY}
	body=${body//@T@/$T}
	printf '%s\n' "$body" >"$T/bin/$1"
	chmod +x "$T/bin/$1"
}

stub omp <<'EOF'
#!/bin/bash
echo "omp $*" >>@T@/calls.log
if env | grep -qF "@KEY@"; then echo omp >>@T@/leak; fi
cat >@T@/omp.stdin
case "$(cat @T@/mode.omp)" in
answer)
	echo '{"ready":true,"version":"stub"}'
	echo '{"id":1,"status":200,"body":{"model":"jev-1.14.0","answers":{"kind":{"choice":"done","confidence":0.9},"need":{"choice":"none","confidence":0.9},"waits_for":{"choice":"none","confidence":0.9}},"usage":{"input_tokens":5,"output_tokens":2}}}'
	;;
error)
	echo '{"ready":true,"version":"stub"}'
	echo '{"id":1,"status":404,"body":{"error":{"message":"No available model matches"}}}'
	;;
crash) exit 3 ;;
hang)
	echo '{"ready":true,"version":"stub"}'
	sleep 30
	;;
esac
EOF

stub security <<'EOF'
#!/bin/bash
echo "security $*" >>@T@/calls.log
if env | grep -qF "@KEY@"; then echo security >>@T@/leak; fi
if [ "$(cat @T@/mode.security)" = "missing" ]; then exit 44; fi
for a in "$@"; do
	if [ "$a" = "-w" ]; then echo "@KEY@"; fi
done
exit 0
EOF

stub curl <<'EOF'
#!/bin/bash
echo "curl $*" >>@T@/calls.log
if env | grep -qF "@KEY@"; then echo curl >>@T@/leak; fi
out="" data=""
while [ $# -gt 0 ]; do
	case "$1" in
	-o) out=$2; shift ;;
	--data-binary) data=${2#@}; shift ;;
	-H) if [ "$2" = "@-" ]; then cat >@T@/curl.headers; fi; shift ;;
	esac
	shift
done
if grep -qxF "Authorization: Bearer @KEY@" @T@/curl.headers 2>/dev/null; then echo yes >@T@/curl.keyed; fi
jq -r .model "$data" >@T@/curl.model
stat -f %Lp "$data" >@T@/curl.mode
case "$(cat @T@/mode.curl)" in
answer)
	echo '{"model":"jev-1.14.0","answers":{"kind":{"choice":"asks","confidence":0.8},"need":{"choice":"s1","confidence":0.9},"waits_for":{"choice":"none","confidence":0.9}},"usage":{"input_tokens":7,"output_tokens":3}}' >"$out"
	printf 200
	;;
http500)
	echo '{"error":"boom"}' >"$out"
	printf 500
	;;
fail) exit 28 ;;
esac
EOF

# set_modes <omp> <security> <curl>
set_modes() {
	echo "$1" >"$T/mode.omp"
	echo "$2" >"$T/mode.security"
	echo "$3" >"$T/mode.curl"
	rm -f "$T/calls.log" "$T/leak" "$T/omp.stdin" "$T/curl.headers" "$T/curl.keyed" "$T/curl.model" "$T/curl.mode"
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

# invariants <name>: one JSON line, no key anywhere, no leftover temporary files.
invariants() {
	local ok=ok why=""
	[ "$lines" = "1" ] || { ok=bad; why="$lines lines"; }
	printf '%s' "$out" | jq -e 'type == "object"' >/dev/null 2>&1 || { ok=bad; why="$why not a JSON object"; }
	check "$1: one JSON line" "$ok" "$why"
	ok=ok why=""
	if grep -qF "$KEY" "$T/out" "$T/err" "$T/calls.log"; then ok=bad; why="key in stdout, stderr or an argument list"; fi
	if [ -e "$T/leak" ]; then ok=bad; why="$why key in the environment of $(cat "$T/leak")"; fi
	check "$1: the key stays out of arguments, environment, stdout and stderr" "$ok" "$why"
	local left
	left=$(find "$T/tmp" -mindepth 1 | wc -l | tr -d ' ')
	check "$1: temporary files are removed" "$([ "$left" = "0" ] && echo ok || echo bad)" "$left left"
}

# 1. the keychain path answers: omp is never started.
set_modes answer ok answer
run_judge
invariants "keychain answers"
check "keychain answers: via keychain with its answers" "$(printf '%s' "$out" | jq -e '.via == "keychain" and .model == "jev-1.14.0" and .answers.kind.choice == "asks" and .usage.output_tokens == 3' >/dev/null 2>&1 && echo ok || echo bad)" "$out"
check "keychain answers: omp is never started" "$(grep -qE '^omp ' "$T/calls.log" && echo bad || echo ok)"
check "keychain answers: the key reached curl through its header input" "$([ "$(cat "$T/curl.keyed" 2>/dev/null)" = "yes" ] && echo ok || echo bad)"
check "keychain answers: curl reads headers from stdin with a time limit" "$(grep -E '^curl ' "$T/calls.log" | grep -qE -- '-H @-' && grep -E '^curl ' "$T/calls.log" | grep -qE -- '--max-time 5' && echo ok || echo bad)" "$(grep -E '^curl ' "$T/calls.log")"
check "keychain answers: the body goes from a mode-600 file with the direct model" "$([ "$(cat "$T/curl.mode")" = "600" ] && [ "$(cat "$T/curl.model")" = "jev-latest" ] && echo ok || echo bad)" "mode $(cat "$T/curl.mode") model $(cat "$T/curl.model")"
check "keychain answers: security reads the default service and the user's account" "$(grep -qxF "security find-generic-password -s typesafe-api-key -a $ACCOUNT_NOW -w" "$T/calls.log" && echo ok || echo bad)" "$(grep '^security' "$T/calls.log")"
check "keychain answers: the target is the TypeSafe API" "$(grep -E '^curl ' "$T/calls.log" | grep -qF 'https://api.typesafe.ai/v1/systemone' && echo ok || echo bad)"

# 2. the keychain path answers with an error status: omp answers.
set_modes answer ok http500
run_judge
invariants "keychain error"
check "keychain error: via omp with its answers" "$(printf '%s' "$out" | jq -e '.via == "omp" and .model == "jev-1.14.0" and .answers.kind.choice == "done" and .usage.input_tokens == 5' >/dev/null 2>&1 && echo ok || echo bad)" "$out"
check "keychain error: the omp line holds the qualified model, the path and no key" "$(jq -e '.id == 1 and .path == "/v1/systemone" and .body.model == "typesafe/jev-latest" and .body.state.final_message == "'"$SECRET_TEXT"'" and .body.questions.kind.type == "choice"' "$T/omp.stdin" >/dev/null 2>&1 && echo ok || echo bad)" "$(cat "$T/omp.stdin" 2>/dev/null)"
check "keychain error: the omp line is one JSON line" "$([ "$(wc -l <"$T/omp.stdin" | tr -d ' ')" = "1" ] && echo ok || echo bad)"
check "keychain error: omp is asked for auth-gateway stdio" "$(grep -qxF 'omp auth-gateway stdio' "$T/calls.log" && echo ok || echo bad)"
check "keychain error: an empty blocked_reasons object goes out as an array" "$(jq -e '.body.state.blocked_reasons == []' "$T/omp.stdin" >/dev/null 2>&1 && echo ok || echo bad)"

# 3. no keychain key: curl is never called and omp answers.
set_modes answer missing answer
run_judge
invariants "no key"
check "no key: via omp and curl is never called" "$(printf '%s' "$out" | jq -e '.via == "omp"' >/dev/null 2>&1 && ! grep -qE '^curl ' "$T/calls.log" && echo ok || echo bad)" "$out"

# 4. the service and the account can be overridden.
set_modes answer ok answer
printf '%s' "$REQUEST" | AGENT_RADAR_TYPESAFE_SERVICE=svc-x AGENT_RADAR_TYPESAFE_ACCOUNT=acct-y PATH="$T/bin:$PATH" TMPDIR="$T/tmp" bash "$JUDGE" >"$T/out" 2>"$T/err"
check "overrides: security gets the given service and account" "$(grep -qxF 'security find-generic-password -s svc-x -a acct-y -w' "$T/calls.log" && echo ok || echo bad)" "$(grep '^security' "$T/calls.log")"

# 5. both paths fail: an error line with no request text and no key.
set_modes error ok http500
run_judge
invariants "both fail"
check "both fail: an error line" "$(printf '%s' "$out" | jq -e 'keys == ["error"] and (.error | type) == "string" and (.error | length) > 0 and (.error | length) < 200' >/dev/null 2>&1 && echo ok || echo bad)" "$out"
check "both fail: the error holds no request text" "$(printf '%s' "$out$err" | grep -qF "$SECRET_TEXT" && echo bad || echo ok)"

set_modes crash ok fail
run_judge
invariants "curl fails"
check "curl fails and omp crashes: an error line" "$(printf '%s' "$out" | jq -e 'keys == ["error"]' >/dev/null 2>&1 && echo ok || echo bad)" "$out"

# 6. curl fails: omp answers.
set_modes answer ok fail
run_judge
invariants "curl fails, omp answers"
check "curl fails: via omp" "$(printf '%s' "$out" | jq -e '.via == "omp"' >/dev/null 2>&1 && echo ok || echo bad)" "$out"

# 7. omp hangs: the watchdog ends it after 7 s, longer than its measured 3.5 s cold start.
set_modes hang missing answer
run_judge
invariants "omp hangs"
check "omp hangs: an error line after about 7 s" "$(printf '%s' "$out" | jq -e 'keys == ["error"]' >/dev/null 2>&1 && [ "$secs" -ge 6 ] && [ "$secs" -le 11 ] && echo ok || echo bad)" "$secs s: $out"

# 9. the negative cache: a failed omp attempt leaves a marker and omp is skipped for 600 s.
MARKER="$STATE/omp-failed"
# marker_fresh: the marker holds an epoch from the last 10 s.
marker_fresh() {
	local stamp now
	stamp=$(cat "$MARKER" 2>/dev/null)
	now=$(date +%s)
	case "$stamp" in '' | *[!0-9]*) return 1 ;; esac
	[ $((now - stamp)) -le 10 ] && [ "$stamp" -le "$now" ]
}
set_modes error ok http500
run_judge
check "cache: an omp error status writes the marker with the current epoch" "$(marker_fresh && echo ok || echo bad)" "$(cat "$MARKER" 2>/dev/null)"
check "cache: the state folder is mode 700" "$([ "$(stat -f %Lp "$STATE")" = "700" ] && echo ok || echo bad)"
: >"$T/calls.log"
echo answer >"$T/mode.omp"
run_judge
invariants "cache skip"
check "cache skip: omp is not started while the marker is fresh" "$(grep -qE '^omp ' "$T/calls.log" && echo bad || echo ok)"
check "cache skip: with the keychain path failing too, an error line" "$(printf '%s' "$out" | jq -e 'keys == ["error"]' >/dev/null 2>&1 && echo ok || echo bad)" "$out"
check "cache skip: the marker stays" "$([ -e "$MARKER" ] && echo ok || echo bad)"
echo answer >"$T/mode.curl"
run_judge
check "cache skip: the keychain path still answers" "$(printf '%s' "$out" | jq -e '.via == "keychain"' >/dev/null 2>&1 && echo ok || echo bad)" "$out"
echo http500 >"$T/mode.curl"

echo $(($(date +%s) - 590)) >"$MARKER"
: >"$T/calls.log"
run_judge
check "cache: a marker 590 s old still skips omp" "$(grep -qE '^omp ' "$T/calls.log" && echo bad || echo ok)"

echo $(($(date +%s) - 601)) >"$MARKER"
: >"$T/calls.log"
run_judge
invariants "cache expired"
check "cache expired: a marker older than 600 s lets omp try again" "$(grep -qE '^omp ' "$T/calls.log" && echo ok || echo bad)"
check "cache expired: omp answers via omp" "$(printf '%s' "$out" | jq -e '.via == "omp"' >/dev/null 2>&1 && echo ok || echo bad)" "$out"
check "cache expired: a successful omp answer removes the marker" "$([ -e "$MARKER" ] && echo bad || echo ok)"

echo $(($(date +%s) - 601)) >"$MARKER"
echo hang >"$T/mode.omp"
run_judge
check "cache: an omp timeout writes a fresh marker" "$(marker_fresh && echo ok || echo bad)" "$(cat "$MARKER" 2>/dev/null)"

rm -f "$MARKER"
echo crash >"$T/mode.omp"
run_judge
check "cache: an omp crash writes the marker" "$(marker_fresh && echo ok || echo bad)"

# 8. a request that is not a JSON object.
set_modes answer ok answer
run_judge 'not json'
invariants "bad request"
check "bad request: an error line and no call" "$(printf '%s' "$out" | jq -e 'keys == ["error"]' >/dev/null 2>&1 && ! grep -qE '^(omp|security|curl) ' "$T/calls.log" && echo ok || echo bad)" "$out"

if [ "$failures" -gt 0 ]; then
	echo "$failures checks failed"
	exit 1
fi
echo "all checks passed"
