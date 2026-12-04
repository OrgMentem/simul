#!/bin/bash
# Live check of the message inbox (omp/FEED.md §9) with a real omp: a
# message that reaches an omp while its `ask` form is open must not enter the
# form, and omp must take it once the form closes, as another agent's message
# (attribution "agent", no steer flag, a <simul-message> element naming the sender).
#
#   tools/inbox-check.sh [MODEL]     (default: haiku; one short model turn)
#
# Run it from a Tern pane. It opens a tab with an omp that loads only this
# working copy's extension and writes its feed to a temporary folder, so
# Simul and the live feeds see nothing. The omp opens a form; the check sends
# a message with the working copy's `simul_message` tool, reads the pane, types an
# answer as the user would and submits it, then reads the session. The tab
# closes at the end. Prints "ok …" lines; exits 1 at the first failure.
set -u
cd "$(dirname "$0")/.."
model=${1:-haiku}
[ -n "${TERN_PANE:-}" ] || { echo "FAIL run this in a Tern pane" >&2; exit 1; }
tmp=$(mktemp -d "${TMPDIR:-/tmp}/simul-inbox-check.XXXXXX")
mkdir -m 700 "$tmp/feed" "$tmp/work"
pane=
session=
pid=
# The check's own omp session folder goes too: omp names it after the
# temporary work folder, so nothing else is in it. omp writes to it until it
# exits, so the folder goes after the process.
cleanup() {
	[ -n "$pane" ] && tern close "$pane" >/dev/null 2>&1
	if [ -n "$pid" ]; then
		for _ in $(seq 50); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
	fi
	case "$session" in */*simul-inbox-check.*/*.jsonl) rm -rf "$(dirname "$session")" ;; esac
	rm -rf "$tmp"
}
# fail and the last line call cleanup too: omp's embedded shell skips EXIT traps.
trap cleanup EXIT
fail() { echo "FAIL $*" >&2; cleanup; trap - EXIT; exit 1; }
feed() { cat "$tmp"/feed/*.json 2>/dev/null; }
screen() { tern capture "$pane" --surfaces 2>/dev/null; }

prompt='Call the ask tool once with this html: <form><label>Notes <textarea name="notes"></textarea></label></form> . After it returns, reply with one word: DONE. When any later message arrives, reply with one word: GOT.'
pane=$(tern new tab --json --cwd "$tmp/work" -- env "SIMUL_FEED_DIR=$tmp/feed" \
	omp --no-extensions -e "$PWD/omp/simul-feed.ts" --model "$model" "$prompt" | jq -r .block) || fail "tern new"
[ -n "$pane" ] && [ "$pane" != null ] || fail "tern printed no pane"

for _ in $(seq 120); do
	feed | jq -e '.wait.kind == "ask"' >/dev/null 2>&1 && break
	sleep 0.5
done
pid=$(feed | jq -r '.pid // empty')
session=$(feed | jq -r '.session_file // empty')
feed | jq -e '.inbox == 2 and .wait.kind == "ask"' >/dev/null || fail "the omp did not open its form, or its feed has no inbox"
echo "ok   the receiver's feed announces its inbox, and its ask form is open"

cat >"$tmp/send.ts" <<'EOF'
// One message through the working copy's simul_message tool, with real Tern calls.
const [extension, to, text] = process.argv.slice(2);
const { default: install } = await import(extension);
const schema: any = { optional: () => schema, default: () => schema };
let tool: any;
install({
	on() {},
	zod: { object: (shape: unknown) => shape, string: () => schema, boolean: () => schema, enum: () => schema },
	registerTool(t: any) { if (t.name === "simul_message") tool = t; },
	async exec(command: string, args: string[]) {
		const run = Bun.spawnSync([command, ...args]);
		return { code: run.exitCode ?? 1, stdout: run.stdout.toString(), stderr: run.stderr.toString() };
	},
});
console.log(JSON.stringify(await tool.execute("check", { to, text, expects_reply: false })));
EOF
text="Inbox check $$: this text must not enter the form."
receipt=$(SIMUL_FEED_DIR="$tmp/feed" bun "$tmp/send.ts" "$PWD/omp/simul-feed.ts" "$pane" "$text") || fail "simul_message: $receipt"
id=$(printf '%s' "$receipt" | jq -r .details.id)
printf '%s' "$receipt" | jq -e '.details.delivered == false and (.content[0].text | test("took it and reads it when it is free"))' >/dev/null \
	|| fail "the receipt is not 'queued': $receipt"
echo "ok   the message is queued while the form is open: $(printf '%s' "$receipt" | jq -r '.content[0].text')"

# One capture for both looks; a capture taken mid-redraw can miss the form, so it is taken again.
shot=
for _ in $(seq 10); do shot=$(screen); printf '%s\n' "$shot" | grep -qx 'Notes' && break; sleep 0.5; done
printf '%s\n' "$shot" | grep -qx 'Notes' || fail "the form is not on the screen"
printf '%s\n' "$shot" | grep -qF "$text" && fail "the message text is on the screen while the form is open"
echo "ok   the form stays empty"

# The user answers: the text goes to the form's field, Tab moves to Submit.
tern send "$pane" text "typed by the user" && tern send "$pane" keys tab && tern send "$pane" keys enter || fail "tern send"
for _ in $(seq 120); do
	feed | jq -e --arg id "$id" '.turn.prompt_env.id == $id or any(.turn.steers[]?; .id == $id)' >/dev/null 2>&1 && break
	sleep 0.5
done
feed | jq -e --arg id "$id" '.turn.prompt_env.id == $id or any(.turn.steers[]?; .id == $id)' >/dev/null || fail "omp did not take the message after the form closed"
echo "ok   omp takes the message after the form closes"

[ -n "$session" ] || fail "the feed names no session file"
jq -e -s --arg text "$text" '
	[.[] | select(.type == "message") | .message] as $m
	| ([$m[] | select(.role == "toolResult" and .toolName == "ask")] | length == 1)
	and ([$m[] | select(.role == "toolResult" and .toolName == "ask") | .content | tostring] | all(contains("typed by the user") and (contains($text) | not)))
	and ([$m[] | select(.role == "user" and (.content | tostring | contains($text)))] | length == 1)' "$session" >/dev/null \
	|| fail "the session does not show the user's answer in the form and the message as its own message ($session)"
echo "ok   the form's answer is the user's text; the message is its own message"
jq -e -s --arg text "$text" '
	[.[] | select(.type == "message") | .message | select(.role == "user" and (.content | tostring | contains($text)))][0]
	| .attribution == "agent" and (.steering != true)
		and (.content | tostring | contains("<simul-message from-pane=") and contains("not from the user"))' "$session" >/dev/null \
	|| fail "omp did not record the message as an agent's message without a steer flag ($session)"
echo "ok   omp records the message as another agent's message, not a steer from the user"
cleanup
trap - EXIT
