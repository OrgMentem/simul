#!/bin/bash
# Tests tools/classify.sh with a stub `omp` first on PATH (and stub `security`
# and `curl`, which must never run: the carrier holds no key). Checks the
# chat-completions request line, the answer's JSON object (plain, in a code
# fence, in prose), the two error kinds (`output`: omp answered with no JSON
# object, no marker; `transport`: a status other than 200, a crash, a timeout,
# with the marker), the one-line output, the time limit, the skip marker and
# that no request text reaches stdout, stderr or the error line.
# Exits 1 when any check fails.
set -u
cd "$(dirname "$0")/.." || exit 1
CLASSIFY="$PWD/tools/classify.sh"
export PATH="/opt/homebrew/bin:$PATH"

T=$(mktemp -d "${TMPDIR:-/tmp}/classify-test.XXXXXX")
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/tmp"
# Every case keeps the skip marker in the test's own folder; set_mode clears it.
STATE="$T/state"
export SIMUL_CLASSIFY_STATE="$STATE"
SECRET_TEXT="SECRET-AGENT-TEXT"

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

stub omp <<'EOF2'
#!/bin/bash
echo "omp $*" >>@T@/calls.log
cat >@T@/omp.stdin
reply() {
	# reply <content-as-JSON-string>
	echo '{"ready":true,"version":"stub"}'
	echo '{"id":1,"status":200,"body":{"model":"mistral/zai-glm-5-3-flash","choices":[{"index":0,"message":{"role":"assistant","content":'"$1"'},"finish_reason":"stop"}],"usage":{"prompt_tokens":5,"completion_tokens":2}}}'
}
case "$(cat @T@/mode.omp)" in
answer) reply '"{\"requests\":[{\"quote\":\"Which one?\",\"category\":1}],\"waits\":[]}"' ;;
fenced) reply '"```json\n{\"requests\":[],\"waits\":[]}\n```"' ;;
prose) reply '"Here is the result:\n{\"requests\":[],\"waits\":[]}\nDone."' ;;
badjson) reply '"{\"requests\": [{\"quote\": \"Which one?\", \"category\": 1,"' ;;
array) reply '"[1, 2]"' ;;
nocontent)
	echo '{"ready":true,"version":"stub"}'
	echo '{"id":1,"status":200,"body":{"model":"x","choices":[]}}'
	;;
unauthorized)
	echo '{"ready":true,"version":"stub"}'
	echo '{"id":1,"status":401,"body":{"error":{"message":"invalid key for @SECRET@"}}}'
	;;
missing)
	echo '{"ready":true,"version":"stub"}'
	echo '{"id":1,"status":404,"body":{"error":{"message":"No available model matches \"@smol\""}}}'
	;;
invalid)
	echo '{"ready":true,"version":"stub"}'
	echo '{"id":1,"status":422,"body":{"error":{"message":"model not found: mistral/zai-glm-9"}}}'
	;;
billing)
	echo '{"ready":true,"version":"stub"}'
	echo '{"id":1,"status":402,"body":{"error":{"message":"API error (402) for @SECRET@"}}}'
	;;
crash) exit 3 ;;
hang)
	echo '{"ready":true,"version":"stub"}'
	sleep 40
	;;
esac
EOF2

for tool in security curl; do
	stub "$tool" <<EOF2
#!/bin/bash
echo "$tool \$*" >>@T@/calls.log
exit 1
EOF2
done

# set_mode <omp>
set_mode() {
	echo "$1" >"$T/mode.omp"
	rm -f "$T/omp.stdin"
	rm -rf "$STATE"
	: >"$T/calls.log"
}

REQUEST="{\"model\":\"mistral/zai-glm-5-3-flash\",\"messages\":[{\"role\":\"user\",\"content\":\"$SECRET_TEXT\"}],\"max_tokens\":4000,\"reasoning_effort\":\"low\"}"

# run_classify [stdin]: runs the script with the stubs; sets $out, $err, $lines, $secs.
run_classify() {
	local start=$SECONDS
	printf '%s' "${1-$REQUEST}" | PATH="$T/bin:$PATH" TMPDIR="$T/tmp" bash "$CLASSIFY" >"$T/out" 2>"$T/err"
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
# error_is <kind> <jq test on .error>: the line is exactly { error, kind }, and
# `pause_until` when omp is paused.
error_is() {
	printf '%s' "$out" | jq -e --arg kind "$1" '(keys - ["pause_until"]) == ["error", "kind"] and .kind == $kind and ('"$2"')' >/dev/null 2>&1
}

# 1. valid content.
set_mode answer
run_classify
invariants "answer"
check "answer: via omp, the model that answered, the object and the usage" "$(printf '%s' "$out" | jq -e '.via == "omp" and .model == "mistral/zai-glm-5-3-flash" and .answer.requests[0].quote == "Which one?" and .answer.requests[0].category == 1 and .usage.prompt_tokens == 5' >/dev/null 2>&1 && echo ok || echo bad)" "$out"
check "answer: omp is asked for auth-gateway stdio" "$(grep -qxF 'omp auth-gateway stdio' "$T/calls.log" && echo ok || echo bad)"
check "answer: the omp line posts the chat body to /v1/chat/completions" "$(jq -e '.id == 1 and .path == "/v1/chat/completions" and .body.model == "mistral/zai-glm-5-3-flash" and .body.messages[0].role == "user" and .body.messages[0].content == "'"$SECRET_TEXT"'" and .body.max_tokens == 4000 and .body.reasoning_effort == "low" and .body.prompt_cache_key == "simul-classifier"' "$T/omp.stdin" >/dev/null 2>&1 && echo ok || echo bad)" "$(cat "$T/omp.stdin" 2>/dev/null)"
check "answer: the omp line is one JSON line" "$([ "$(wc -l <"$T/omp.stdin" | tr -d ' ')" = "1" ] && echo ok || echo bad)"
check "answer: no marker" "$([ -e "$MARKER" ] && echo bad || echo ok)"

# 2. a code fence around the JSON.
set_mode fenced
run_classify
invariants "fenced"
check "fenced: the object inside the fence" "$(printf '%s' "$out" | jq -e '.via == "omp" and .answer == { requests: [], waits: [] }' >/dev/null 2>&1 && echo ok || echo bad)" "$out"

# 3. prose around the object.
set_mode prose
run_classify
invariants "prose"
check "prose: the object between the outer braces" "$(printf '%s' "$out" | jq -e '.via == "omp" and .answer == { requests: [], waits: [] }' >/dev/null 2>&1 && echo ok || echo bad)" "$out"

# 4. bad JSON: an `output` error, no marker, omp is asked again at once.
set_mode badjson
run_classify
invariants "bad JSON"
check "bad JSON: an output error" "$(error_is output '.error == "the answer is not a JSON object"' && echo ok || echo bad)" "$out"
check "bad JSON: no marker" "$([ -e "$MARKER" ] && echo bad || echo ok)"
: >"$T/calls.log"
run_classify
check "bad JSON: the next call still asks omp" "$(grep -qE '^omp ' "$T/calls.log" && echo ok || echo bad)"

# 5. JSON that is not an object, and a 200 with no choice.
set_mode array
run_classify
invariants "array"
check "array: an output error, no marker" "$(error_is output 'true' && [ ! -e "$MARKER" ] && echo ok || echo bad)" "$out"
set_mode nocontent
run_classify
invariants "no choice"
check "no choice: an output error, no marker" "$(error_is output 'true' && [ ! -e "$MARKER" ] && echo ok || echo bad)" "$out"

# 6. authentication fails: transport, the marker, never the provider's message.
set_mode unauthorized
run_classify
invariants "401"
check "401: a transport error with the status only" "$(error_is transport '.error == "omp answered status 401"' && echo ok || echo bad)" "$out"
check "401: the marker is written" "$(marker_fresh && echo ok || echo bad)" "$(cat "$MARKER" 2>/dev/null)"
check "401: the line says when the pause ends, 600 s after the marker it wrote" "$(printf '%s' "$out" | jq -e --argjson m "$(cat "$MARKER")" '.pause_until == ($m + 600)' >/dev/null 2>&1 && echo ok || echo bad)" "$out"
check "401: the state folder is mode 700" "$([ "$(stat -f %Lp "$STATE")" = "700" ] && echo ok || echo bad)"

# 6b. the marker never goes through a link, nor into a folder others may write;
# without a test folder it is in this user's own (tools/private-dir.sh).
set_mode unauthorized
mkdir -p "$STATE" && chmod 700 "$STATE"
printf 'keep\n' >"$T/victim"
ln -s "$T/victim" "$MARKER"
run_classify
check "401: a marker that is a link is replaced, its target untouched" "$([ ! -L "$MARKER" ] && marker_fresh && [ "$(cat "$T/victim")" = keep ] && echo ok || echo bad)"
set_mode unauthorized
mkdir -p "$STATE" && chmod 755 "$STATE"
run_classify
check "401: a state folder open to others gets no marker" "$([ ! -e "$MARKER" ] && echo ok || echo bad)"
check "401: with no marker written there is no pause_until, so no pause is claimed" "$(printf '%s' "$out" | jq -e 'has("pause_until") | not' >/dev/null 2>&1 && echo ok || echo bad)" "$out"
# A marker path that is a folder: `mv` would put the file inside it and the next
# call could not read a marker, so no marker is written and no pause is claimed.
set_mode unauthorized
mkdir -p "$STATE" && chmod 700 "$STATE"
rm -rf "$MARKER" && mkdir "$MARKER"
run_classify
check "401: a marker path that is a folder gets no file inside it, and no pause_until" "$([ -d "$MARKER" ] && [ -z "$(ls -A "$MARKER")" ] && [ -z "$(ls -A "$STATE" | grep -v '^omp-failed$')" ] && printf '%s' "$out" | jq -e 'has("pause_until") | not' >/dev/null 2>&1 && echo ok || echo bad)" "$out $(ls -A "$MARKER" "$STATE")"
run_classify
check "401: a call after that still reaches omp (no pause was set)" "$(error_is transport '.error == "omp answered status 401"' && echo ok || echo bad)" "$out"
rmdir "$MARKER"
chmod 755 "$STATE"
set_mode unauthorized
mkdir -m 700 "$T/own"
printf '%s' "$REQUEST" | SIMUL_CLASSIFY_STATE= PATH="$T/bin:$PATH" TMPDIR="$T/own" bash "$CLASSIFY" >/dev/null 2>&1
check "401 without a test folder: the marker is in this user's own folder, mode 700" "$([ -s "$T/own/simul-classify/omp-failed" ] && [ "$(stat -f %Lp "$T/own/simul-classify")" = 700 ] && echo ok || echo bad)" "$(ls -la "$T/own" 2>&1)"

# 7. a model omp cannot route: the reason names it.
set_mode missing
run_classify
invariants "no model"
check "no model: a model error with omp's reason" "$(error_is model '.error == "omp answered status 404: No available model matches \"@smol\""' && echo ok || echo bad)" "$out"
check "no model: no marker, a wrong setting is not a transport failure, and no pause_until" "$([ ! -e "$MARKER" ] && printf '%s' "$out" | jq -e 'has("pause_until") | not' >/dev/null 2>&1 && echo ok || echo bad)" "$out"
echo answer >"$T/mode.omp"
: >"$T/calls.log"
run_classify
check "no model: the next call reaches omp at once and gets its answer" "$(grep -qE '^omp ' "$T/calls.log" && printf '%s' "$out" | jq -e '.via == "omp"' >/dev/null 2>&1 && echo ok || echo bad)" "$out"
set_mode invalid
run_classify
invariants "invalid model"
check "invalid model: a 422 is a model error with the model named, no marker" "$(error_is model '.error == "omp answered status 422: model not found: mistral/zai-glm-9"' && [ ! -e "$MARKER" ] && echo ok || echo bad)" "$out"
echo answer >"$T/mode.omp"
: >"$T/calls.log"
run_classify
check "invalid model: the next call reaches omp at once" "$(grep -qE '^omp ' "$T/calls.log" && echo ok || echo bad)"

# 8. any other status: the status only, never the provider's message.
set_mode billing
run_classify
invariants "provider error"
check "provider error: the status only" "$(error_is transport '.error == "omp answered status 402"' && echo ok || echo bad)" "$out"

# 9. omp crashes.
set_mode crash
run_classify
invariants "omp crashes"
check "omp crashes: a transport error and the marker" "$(error_is transport '.error == "omp gave no answer"' && marker_fresh && echo ok || echo bad)" "$out"

# 10. omp hangs: the watchdog ends it after 14 s (Contracts.TIME.classify_omp_s).
set_mode hang
run_classify
invariants "omp hangs"
check "omp hangs: a transport error after about 14 s" "$(error_is transport '.error == "omp timed out"' && [ "$secs" -ge 13 ] && [ "$secs" -le 18 ] && echo ok || echo bad)" "$secs s: $out"
check "omp hangs: the marker is written" "$(marker_fresh && echo ok || echo bad)"

# 11. the skip marker: after a transport failure omp is skipped for 600 s.
skip_stamp=$(cat "$MARKER")
: >"$T/calls.log"
echo answer >"$T/mode.omp"
run_classify
invariants "skip"
check "skip: omp is not started while the marker is fresh" "$(grep -qE '^omp ' "$T/calls.log" && echo bad || echo ok)"
check "skip: a skipped error says so, not a transport failure (the host records nothing for it)" "$(error_is skipped '.error == "omp skipped after a recent failure"' && echo ok || echo bad)" "$out"
check "skip: the marker is not rewritten, so the pause does not restart" "$([ "$(cat "$MARKER")" = "$skip_stamp" ] && echo ok || echo bad)" "$(cat "$MARKER")"
check "skip: the line gives the running pause's end, 600 s after its marker" "$(printf '%s' "$out" | jq -e --argjson m "$skip_stamp" '.pause_until == ($m + 600)' >/dev/null 2>&1 && echo ok || echo bad)" "$out"

echo $(($(date +%s) - 590)) >"$MARKER"
: >"$T/calls.log"
run_classify
check "skip: a marker 590 s old still skips omp" "$(grep -qE '^omp ' "$T/calls.log" && echo bad || echo ok)"

echo $(($(date +%s) - 601)) >"$MARKER"
: >"$T/calls.log"
run_classify
invariants "skip expired"
check "skip expired: a marker older than 600 s lets omp try again" "$(grep -qE '^omp ' "$T/calls.log" && printf '%s' "$out" | jq -e '.via == "omp"' >/dev/null 2>&1 && echo ok || echo bad)" "$out"
check "skip expired: an answer removes the marker" "$([ -e "$MARKER" ] && echo bad || echo ok)"

# A failure after a pause ended starts a new one: a new marker and a later pause_until
# (the host stores it, so the settings row never shows the old, ended pause).
set_mode unauthorized
mkdir -p "$STATE" && chmod 700 "$STATE"
old=$(($(date +%s) - 601))
echo "$old" >"$MARKER"
run_classify
check "a failure after the pause ended starts a new pause: a new marker, pause_until 600 s after it" "$(marker_fresh && printf '%s' "$out" | jq -e --argjson m "$(cat "$MARKER")" --argjson old "$old" '.pause_until == ($m + 600) and .pause_until > ($old + 600)' >/dev/null 2>&1 && echo ok || echo bad)" "$out"

# 12. a request that is not a JSON object, or has no model.
set_mode answer
run_classify 'not json'
invariants "bad request"
check "bad request: a transport error and no call" "$(error_is transport '.error == "bad request"' && ! grep -qE '^omp ' "$T/calls.log" && echo ok || echo bad)" "$out"
run_classify '{"messages":[]}'
check "no model in the request: a transport error and no call" "$(error_is transport '.error == "bad request"' && ! grep -qE '^omp ' "$T/calls.log" && echo ok || echo bad)" "$out"

if [ "$failures" -gt 0 ]; then
	echo "$failures check(s) failed"
	exit 1
fi
echo "all checks passed"
