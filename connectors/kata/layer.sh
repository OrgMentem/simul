#!/bin/sh
# kata's ready work as a Simul layer provider (the contract:
# docs/reference/layer-providers.md). Simul writes the project folders on
# stdin; for each folder that a kata project binds (kata's own lookup:
# .kata.toml at or above the folder, else a registered Git remote), this
# answers with separate Ready and Blocked lists, lowest priority number
# first, and an Open total count without lines. The layer's sheet shows a
# fact's lines when you check its Row or Start box. A tap on an issue drafts
# a first message for a new agent in that folder: you review it and start
# the agent; the agent claims the issue. The provider only reads: it never
# writes to kata.
#
# Per folder it runs `kata ready` and `kata list --status open`, both with
# --limit 0 (the list stops at 200 rows without it), --workspace and --json.
# A folder with no binding, an unregistered Git alias or a local path
# that kata cannot use as a remote gets no entry. A failed read or a
# timeout gets a warning instead of counts or drafts. If no project
# answered, fail the run so Simul keeps the last facts. When the lists
# exceed 1 MiB, keep the counts and omit the largest lists first.
#
# The totals count each issue once by its UID, so a project that several
# folders share counts once.
#
# A move plan only reads Git and Kata's live alias inventory. It reports
# bindings that need attention and never edits them.
#
# It does not set PATH: Simul starts it with its own (Tern's environment plus
# /usr/bin, /bin, /opt/homebrew/bin, /usr/local/bin, ~/.local/bin), and a
# test puts a stub kata first. Without jq or kata it exits 1, so Simul shows
# no chip.
#
# Copy it for another ledger: keep the request, the deadline, the failure
# rules and the answer; replace fetch (the two reads and what counts as "no
# binding") and the issue fields in FOLDER_JQ.
#
# Link the provider with these commands. If you installed Simul from another
# folder, use that folder in place of "$HOME/.local/share/simul-release".
#   d="${XDG_CONFIG_HOME:-$HOME/.config}/simul/layers"
#   mkdir -p "$d"
#   ln -s "$HOME/.local/share/simul-release/connectors/kata/layer.sh" "$d/kata"
# Test: echo '{"simul_layer":1,"dirs":["'"$PWD"'"],"forge":[]}' | connectors/kata/layer.sh | jq .
umask 077
command -v jq >/dev/null 2>&1 || { echo "kata layer: jq is not on the PATH" >&2; exit 1; }
need_kata() { command -v kata >/dev/null 2>&1 || fail "kata is not on the PATH"; }

# One deadline for the whole request, below Simul's 30 seconds per call.
DEADLINE_S=${KATA_LAYER_DEADLINE_S:-25}
# kata calls at once.
JOBS=8
MAX_BYTES=1048576

fail() { echo "kata layer: $1" >&2; exit 1; }

tmp=$(mktemp -d "${TMPDIR:-/tmp}/kata-simul.XXXXXX") || exit 1
work_pid='' watch_pid=''
# Stop a background job: its process group (below), else, when the shell
# could not make one, the job itself.
stop() { kill -TERM -- "-$1" 2>/dev/null || kill -TERM "$1" 2>/dev/null; }
stop_jobs() {
	[ -n "$work_pid" ] && stop "$work_pid"
	[ -n "$watch_pid" ] && stop "$watch_pid"
}
# On exit, stop the reads and the deadline, then delete the folder.
cleanup() {
	stop_jobs
	rm -rf "$tmp"
}
trap cleanup 0
trap 'exit 1' HUP INT TERM

cat >"$tmp/req"
jq -e 'type == "object"' "$tmp/req" >/dev/null 2>&1 || fail "the request is not a JSON object"

move_phase=''
if jq -e 'has("move")' "$tmp/req" >/dev/null; then
	move_phase=$(jq -er '
		def path: type == "string" and startswith("/") and (test("[[:cntrl:]]") | not);
		select(.simul_layer == 4 and (.move | type == "object")
			and (.move.from | path) and (.move.to | path)) | .move.phase | strings
	' "$tmp/req") || fail "invalid move request"
	case "$move_phase" in
	prepare) printf '%s\n' '{"simul_layer":4,"move":{"held":true}}'; exit 0 ;;
	apply) printf '%s\n' '{"simul_layer":4,"move":{"done":[],"failed":[]}}'; exit 0 ;;
	release) printf '%s\n' '{"simul_layer":4,"move":{"released":true}}'; exit 0 ;;
	plan)
		move_from=$(jq -r '.move.from' "$tmp/req")
		move_to=$(jq -r '.move.to' "$tmp/req")
		;;
	*) fail "unknown move phase" ;;
	esac
fi
need_kata

# Kata 0.24's `daemon locate` only probes the selected endpoint. Ordinary
# project commands could start a daemon if it stopped after the probe.
# Keep the endpoint pinned and make only GET requests to its inventory.
move_get() {
	status=$(curl -q -fsS --globoff --proto '=http,https' --max-time 3 --max-filesize "$MAX_BYTES" \
		-o "$tmp/kata-http" -w '%{http_code}' "$@" 2>/dev/null) && [ "$status" = 200 ]
}

move_inventory() (
	root=$1 out=$2
	command -v curl >/dev/null 2>&1 || fail "curl is not on the PATH"
	KATA_HTTP_TIMEOUT=3s kata daemon locate --workspace "$root" --json >"$tmp/location" 2>/dev/null \
		|| fail "$root: kata daemon locate failed (exit $?)"
	network=$(jq -er 'select(.kata_api_version == 1) | .network | strings' "$tmp/location") \
		|| fail "$root: invalid Kata endpoint"
	case "$network" in
	unix)
		socket=$(jq -er '.address | strings | select(startswith("unix:///")) | ltrimstr("unix://")' "$tmp/location") \
			|| fail "$root: invalid Kata socket"
		base=http://localhost
		set -- --unix-socket "$socket" --noproxy '*'
		;;
	tcp)
		base=$(jq -er '.request_base_url | strings | select(test("^https?://[^/@?#]+/?$"))' "$tmp/location") \
			|| fail "$root: invalid Kata URL"
		set -- --noproxy '*'
		;;
	*) fail "$root: unknown Kata endpoint type" ;;
	esac
	# Use the explicit environment credential only on an authenticated or
	# loopback transport. Never forward it on redirects or in process arguments.
	case "$base" in
	https://* | http://localhost | http://localhost:* | http://127.0.0.1:* | 'http://[::1]:'*)
		token=${KATA_AUTH_TOKEN:-}
		if [ -z "$token" ] && [ -n "${KATA_AUTH_TOKEN_FILE:-}" ]; then
			token=$(cat "$KATA_AUTH_TOKEN_FILE") || fail "$root: cannot read the Kata token"
		fi
		if [ -n "$token" ]; then
			case "$token" in *[![:graph:]]*) fail "$root: invalid Kata token" ;; esac
			printf 'Authorization: Bearer %s\n' "$token" >"$tmp/kata-header"
			set -- "$@" --header "@$tmp/kata-header"
		fi
		;;
	esac

	api=${base%/}/api/v1/projects
	move_get "$@" -- "$api" && jq -r '
		if (.projects | type) == "array" and all(.projects[]; .id | type == "number" and . > 0 and . == floor)
		then .projects[].id else error("invalid projects list") end
	' "$tmp/kata-http" >"$tmp/kata-projects" || fail "$root: cannot read the Kata project list"
	: >"$tmp/kata-aliases"
	while IFS= read -r id; do
		move_get "$@" -- "$api/$id" && jq -c --argjson id "$id" '
			if .project.id == $id and (.project.name | type == "string" and length > 0 and (test("[[:cntrl:]]") | not))
				and has("aliases") and (.aliases == null or (.aliases | type == "array" and all(.[]; (.alias_identity | type == "string") and (.alias_kind | type == "string"))))
			then .project.name as $name | .aliases[]? | select(.alias_kind == "local") | {key: .alias_identity, value: $name}
			else error("invalid project details") end
		' "$tmp/kata-http" >>"$tmp/kata-aliases" || fail "$root: cannot read the Kata alias inventory"
	done <"$tmp/kata-projects"
	jq -cs 'from_entries' "$tmp/kata-aliases" >"$out"
)

move_override() (
	# A nearer local config or workspace boundary inside the move prevents
	# a parent override from applying. Let Kata decide whether the parent
	# file is trusted and selects a daemon; do not parse its TOML in sh.
	[ -z "${KATA_SERVER:-}" ] || exit 0
	dir=$move_from
	while :; do
		file=${dir%/}/.kata.local.toml
		if [ -e "$file" ]; then
			[ "$dir" != "$move_from" ] || exit 0
			KATA_HTTP_TIMEOUT=3s kata daemon diagnose --workspace "$move_from" --json >"$tmp/diagnosis" 2>/dev/null \
				|| fail "$move_from: kata daemon diagnose failed (exit $?)"
			jq -c --arg file "$file" '
				if .kata_api_version != 1 or (.source | type) != "string" or (.state | type) != "string" or .state == "selection_error"
				then error("cannot read the Kata daemon selection")
				elif .source != ".kata.local.toml" then empty
				elif .state != "ready" then error("the selected Kata daemon is not ready")
				else {file: $file, todo: "Set the same Kata daemon for the new folder.",
					why: "This daemon override stays above the old folder and no longer applies after the move."} end
			' "$tmp/diagnosis"
			exit $?
		fi
		[ "$dir" != / ] && [ ! -e "$dir/.git" ] && [ ! -e "$dir/.kata.toml" ] || exit 0
		dir=${dir%/*}
		dir=${dir:-/}
	done
)

move_rows() {
	jq -c --rawfile roots "$1" --arg from "${move_from%/}" --arg to "${move_to%/}" '
		def quote: "\"" + gsub("(?<c>[\"\\\\$`])"; "\\" + .c) + "\"";
		def clip: if length > 200 then .[:199] + "…" else . end;
		. as $aliases | ($roots | split("\n")[] | select(length > 0)) as $root
		| $aliases["local://\($root)"] | select(. != null) as $name
		| ($to + ($root | ltrimstr($from))) as $next
		| ($name | if test("^[A-Za-z0-9_.-]+$") then . else quote end) as $arg
		| "Run kata init --workspace \($next | quote) --project \($arg)" as $cmd
		| {file: "\($next)/.kata.toml",
			todo: (if ($cmd | length) <= 200 then $cmd else "Bind this folder to the existing Kata project \($name)." | clip end),
			why: ("Kata knows this folder only by its old path, so kata commands there will not find \($name)" | clip)}
	' "$2"
}

move_plan() {
	move_override >"$tmp/override" || fail "$move_from: cannot check the Kata daemon override"
	: >"$tmp/manual"
	: >"$tmp/default-roots"
	default_root=''
	find "$move_from" -name .git -prune -print0 >"$tmp/git-markers" || fail "$move_from: cannot scan for Git roots"
	jq -Rsr 'split("\u0000") | map(select(length > 0)) |
		if any(.[]; test("[[:cntrl:]]")) then error("a Git path contains a control character") else sort[] end
	' "$tmp/git-markers" >"$tmp/git-roots" || fail "$move_from: invalid Git path"
	while IFS= read -r marker; do
		[ -d "$marker" ] || [ -f "$marker" ] || continue
		root=${marker%/.git}
		root=${root:-/}
		[ ! -f "$root/.kata.toml" ] || continue
		remotes=$(GIT_OPTIONAL_LOCKS=0 git -C "$root" remote) || fail "$root: cannot read Git remotes"
		[ -z "$remotes" ] || continue

		# At a Git root only a local config at that root can override the
		# default daemon. Share one inventory for roots without an override.
		if [ -z "${KATA_SERVER:-}" ] && [ -e "$root/.kata.local.toml" ]; then
			move_inventory "$root" "$tmp/workspace-aliases" || exit 1
			printf '%s\n' "$root" >"$tmp/workspace-root"
			move_rows "$tmp/workspace-root" "$tmp/workspace-aliases" >>"$tmp/manual" \
				|| fail "$root: cannot build the Kata binding row"
		else
			[ -n "$default_root" ] || default_root=$root
			printf '%s\n' "$root" >>"$tmp/default-roots"
		fi
	done <"$tmp/git-roots"
	if [ -n "$default_root" ]; then
		move_inventory "$default_root" "$tmp/default-aliases" || exit 1
		move_rows "$tmp/default-roots" "$tmp/default-aliases" >>"$tmp/manual" \
			|| fail "$move_from: cannot build the Kata binding rows"
	fi
	jq -cs --slurpfile override "$tmp/override" '
		($override + sort_by(.file))[:64]
		| if all(.[]; .file | utf8bytelength <= 1024) then
			{simul_layer: 4, move: {changes: [], manual: ., holds: false, refuse: null}}
			else error("a Kata move path exceeds 1,024 bytes") end
	' "$tmp/manual" >"$tmp/answer"
}

if [ -z "$move_phase" ]; then
	mkdir "$tmp/f" || exit 1
fi
jq -r '.dirs[]? | select(type == "string" and startswith("/") and (test("\n") | not))' "$tmp/req" | sort -u >"$tmp/dirs"

# The chip, the cols, the view and the header's refresh. A run replaces the
# cols, the view and the header actions, so every answer carries them. By
# default the header, row and start page show Ready; check Blocked's Row
# or Start box for blocked issues too.
chip='{
	"simul_layer": 3, "label": "kata", "icon": "list-checks", "moves": true,
	"title": "Ready work in the kata project of each folder", "every": 120,
	"cols": [
		{ "id": "ready", "label": "Ready", "kind": "num", "unit": "ready", "lines": true },
		{ "id": "blocked", "label": "Blocked", "kind": "num", "unit": "blocked", "lines": true },
		{ "id": "open", "label": "Open total", "kind": "num", "unit": "open" }
	],
	"view": { "shape": "list", "head": ["ready"], "facts": ["ready"], "start": ["ready"] },
	"actions": [{ "kind": "refresh" }]
}'

# The describe call (no folders) asks only for the chip: no kata call.
if [ -z "$move_phase" ] && [ ! -s "$tmp/dirs" ]; then
	jq -c . <<EOF
$chip
EOF
	exit 0
fi

# One folder's two reads, as a record for the answer ($f.json).
# The issues are checked, and each list sorted, clipped to 64 and
# given its drafts here; the counts come before the clip.
FOLDER_JQ='
	def issues($what):
		if length != 1 or (.[0] | type) != "object" then error("\($what): the answer is not one JSON object") else .[0] end
		| if .kata_api_version != 1 then error("\($what): unsupported kata_api_version \(.kata_api_version | tojson)")
		elif (.issues | type) != "array" then error("\($what): the answer has no issues list")
		elif (has("truncated") and .truncated != false) or (has("complete") and .complete != true)
			then error("\($what): the list is incomplete")
		else .issues end
		| if all(.[]; type == "object"
			and (.uid | type == "string" and length > 0 and length <= 200 and (test("[[:cntrl:]]") | not))
			and (.title | type == "string")
			and (.qualified_id | type == "string" and length > 0)
			and .status == "open"
			and (.priority == null or (.priority | type == "number" and . >= 0 and . <= 4 and . == floor))
			and (.owner == null or (.owner | type == "string")))
		then . else error("\($what): an issue is out of shape") end;
	def rank: if .priority == null then 5 else .priority end;
	def clip($n): if length > $n then .[0:$n - 1] + "…" else . end;
	def prompt: (.qualified_id) as $q | (.title | gsub("[[:cntrl:]]"; " ") | clip(200)) as $t
		| "Work on kata issue \($q): \($t)\n\n"
		+ "First run `kata show \($q) --agent` and read the issue. If it is open and nobody owns it, claim it with `kata claim \($q) --agent` before you change anything. If another actor owns it, or it is closed, stop and tell me.\n"
		+ "When the work is verified, close it with evidence (`kata close \($q) --done -m \"<what changed and how you verified it>\"` with `--test`, `--commit` or `--pr`). If you stop early, leave it open and comment what remains.";
	def item($dir): { kind: "draft", label: "Start", cwd: $dir, prompt: prompt } as $draft
		| { key: .uid,
			text: (if .title | test("\\S") then .title else .qualified_id end),
			sub: ([.qualified_id] + (if .priority != null then ["P\(.priority)"] else [] end)
				+ (if (.owner // "") != "" then [.owner] else [] end) | join(" · ")) }
		+ (if .priority == 0 then { tone: "bad" } elif .priority == 1 then { tone: "warn" } else {} end)
		+ { tap: $draft, actions: [$draft] };
	def list($dir): to_entries | sort_by([(.value | rank), .key]) | map(.value) | .[0:64] | map(item($dir));
	($r | issues("kata ready") | map(.uid)) as $ready_uids
	| ($o | issues("kata list")) as $open
	| ($open | map(.uid)) as $open_uids
	# Keep Ready order, but use the newer list for the title, priority,
	# owner and draft. An issue can change or close between the reads.
	| (reduce $open[] as $issue ({};
			if has($issue.uid) then error("kata list: duplicate issue UID") else .[$issue.uid] = $issue end)) as $by_uid
	| (reduce $ready_uids[] as $uid ({};
			if $by_uid[$uid] == null then error("kata ready: an issue is missing from the open list")
			elif has($uid) then error("kata ready: duplicate issue UID")
			else .[$uid] = true end)) as $ready_set
	| ($ready_uids | map($by_uid[.])) as $ready
	| ($open | map(select($ready_set[.uid] | not))) as $blocked
	| ($ready | map(.priority) | if any(. == 0) then 3 elif any(. == 1) then 2 elif length > 0 then 1 else 0 end) as $weight
	| (($ready[0].qualified_id // $open[0].qualified_id // "") | split("#")[0] // "") as $project
	| { dir: $dir,
		ready_uids: $ready_uids,
		blocked_uids: ($blocked | map(.uid)),
		open_uids: $open_uids,
		facts: ({
			vals: { ready: ($ready | length), blocked: ($blocked | length), open: ($open | length) },
			weight: $weight,
			title: ("kata\(if $project != "" then " project \($project)" else "" end): \($ready | length) ready · \($blocked | length) blocked · \($open | length) open"),
			lines: { ready: ($ready | list($dir)), blocked: ($blocked | list($dir)) }
		} + (if ($ready | length) == 0 then { quiet: true } else {} end)) }'

# The message of a failed kata call: its JSON error, else its first line.
why() {
	m=$(jq -r -s 'map(.error.message? // empty | strings) | first // empty' "$1" 2>/dev/null)
	[ -n "$m" ] || m=$(head -n 1 "$1" | cut -c 1-300)
	printf '%s' "$m"
}

# Keep the CLI diagnostic for the log, not the card: stderr can contain
# private endpoint details.
failed_read() {
	jq -nc --arg dir "$d" --arg error "$1" --arg detail "${2:-$1}" \
		'{dir: $dir, error: $error, detail: $detail}' >"$f.json"
}

fetch() {
	: >"$f.json" || return 1
	kata ready --limit 0 --workspace "$d" --json </dev/null >"$f.ready" 2>"$f.ready.err"
	rc=$?
	# Kata 0.28 suggests a project name for an unregistered alias. Only
	# a project without an alias names a missing configured project.
	if [ "$rc" = 4 ] && jq -es '
		length == 1 and (.[0].error | .code == "project_not_initialized" and
			(.data.project == null or (.data.alias | type == "string" and length > 0)))
	' "$f.ready.err" >/dev/null 2>&1; then
		return 0
	fi
	# A local Git remote can fail before alias lookup. Kata gives that
	# validation error no code, so match only its local-path diagnostic.
	if [ "$rc" = 3 ] && jq -es '
		length == 1 and (.[0].error | .kind == "validation" and .code == null and
			(.message | startswith("parse remote url \"/") and endswith("\": not a recognized form")))
	' "$f.ready.err" >/dev/null 2>&1; then
		return 0
	fi
	# A folder that is gone has no binding (kata refuses it with exit 3).
	if [ "$rc" != 0 ] && [ ! -e "$d" ]; then
		return 0
	fi
	if [ "$rc" != 0 ]; then
		failed_read "Could not read ready issues (exit $rc)" "kata ready exited $rc: $(why "$f.ready.err")"
		return $?
	fi
	kata list --status open --limit 0 --workspace "$d" --json </dev/null >"$f.open" 2>"$f.open.err"
	rc=$?
	if [ "$rc" != 0 ]; then
		failed_read "Could not read open issues (exit $rc)" "kata list exited $rc: $(why "$f.open.err")"
		return $?
	fi
	if ! jq -n -c --arg dir "$d" --slurpfile r "$f.ready" --slurpfile o "$f.open" "$FOLDER_JQ" >"$f.json" 2>"$f.jq.err"; then
		m=$(sed -n -e 's/^jq: error (at [^)]*): //p' "$f.jq.err" | head -n 1 | cut -c 1-300)
		failed_read "Kata returned an invalid issue list" "${m:-kata answered something that is not JSON}"
		return $?
	fi
	return 0
}

# Give the read and its timer separate process groups. Stop the whole
# group, including a kata call or a sleep that the shell is waiting for.
# When time is up, the command in $3 creates the $2 file; if it cannot, the
# read goes on.
timed() {
	seconds=$1 late=$2 expire=$3
	shift 3
	set -m
	( set +m; "$@" ) &
	work_pid=$!
	(
		set +m
		sleep "$seconds"
		"$expire" "$late" && stop "$work_pid"
	) &
	watch_pid=$!
	wait "$work_pid" 2>/dev/null
	rc=$?
	work_pid=''
	stop "$watch_pid"
	wait "$watch_pid" 2>/dev/null
	watch_pid=''
	set +m
	return "$rc"
}

# Take one waiting folder's ticket as the file $1. The rename lets only one
# read take each ticket. No ticket: every folder has a slot or gets one.
take_ticket() {
	for ticket in "$tmp"/queue/*; do
		[ -f "$ticket" ] || continue
		mv -f "$ticket" "$1" 2>/dev/null && return 0
	done
	return 1
}

read_folder() {
	if [ -z "$folder_s" ]; then fetch; return $?; fi
	# The request deadline reaches this supervisor, not its child groups.
	trap 'stop_jobs; exit 1' HUP INT TERM
	timed "$folder_s" "$f.late" take_ticket fetch && return 0
	[ -e "$f.late" ] || return 1
	failed_read "kata did not answer within $folder_s seconds"
}

# Each completion frees one slot. A slow read must not hold up the next
# batch. Only the rename publishes a complete record (empty if unbound).
work() {
	# If folders queue, share the deadline across as many rounds as we
	# need. Keep at least a second for a normal read even in a large queue.
	# A read past its share stops only to give its slot to a waiting folder.
	folder_s=$(awk -v jobs="$JOBS" -v seconds="$DEADLINE_S" 'END {
		if (NR > jobs) {
			share = seconds / int((NR + jobs - 1) / jobs)
			print (share < 1 && seconds > 1 ? 1 : share)
		}
	}' "$tmp/dirs") || exit 1
	mkfifo "$tmp/slots" || exit 1
	exec 3<>"$tmp/slots"
	mkdir "$tmp/queue" || exit 1
	n=0
	while IFS= read -r d; do
		n=$((n + 1))
		[ "$n" -le "$JOBS" ] || : >"$tmp/queue/$n"
	done <"$tmp/dirs"
	n=0
	while IFS= read -r d; do
		n=$((n + 1))
		if [ "$n" -gt "$JOBS" ]; then
			read -r slot <&3 || exit 1
		fi
		(
			f=$tmp/f/$n
			read_folder </dev/null 3>&- && mv "$f.json" "$f.done"
			# Reserve the next folder before waking the scheduler. Otherwise
			# another timer can take its ticket while the slot is already free.
			if [ -e "$f.late" ] || { [ -n "$folder_s" ] && take_ticket "$f.ticket"; }; then
				echo done >&3
			fi
		) &
	done <"$tmp/dirs"
	wait
}

# Assemble outside the deadline's process group. An interrupted JSON
# write never enters the answer, and a missing record is never a zero.
answer() {
	n=0
	while IFS= read -r d; do
		n=$((n + 1))
		[ ! -f "$tmp/f/$n.done" ] || continue
		[ -e "$tmp/late" ] || fail "$d: could not save the Kata result"
		printf '%s\n' "$d"
	done <"$tmp/dirs" >"$tmp/unfinished"
	find "$tmp/f" -name '*.done' -exec cat {} + >"$tmp/records" || fail "cannot read the Kata results"
	jq -sc --argjson chip "$chip" --rawfile unfinished "$tmp/unfinished" --arg seconds "$DEADLINE_S" '
		. + ($unfinished | split("\n") | map(select(length > 0) |
			{dir: ., error: "kata did not answer within \($seconds) seconds"}))
		| map(select(.error)) as $failed
		| if ($failed | length) > 0 and length == ($failed | length) then
			error($failed[:3] | map("\(.dir): \(.detail // .error)") | join("; "))
		  else . end
		| $chip + {
			totals: ([
				{ label: "Ready", value: (map(.ready_uids[]?) | unique | length | tostring) },
				{ label: "Blocked", value: (map(.blocked_uids[]?) | unique | length | tostring) },
				{ label: "Open total", value: (map(.open_uids[]?) | unique | length | tostring) }
			] | if ($failed | length) > 0 then
				map(. + {sub: "Partial", tone: "warn"}) +
				[{label: "Unavailable folders", value: ($failed | length | tostring), tone: "warn"}]
			else . end),
			dirs: (map({ key: .dir, value: (.facts // {
				bits: [{text: "Unavailable", tone: "warn"}], title: .error,
				items: [{key: "error", text: .error, tone: "warn"}]
			}) }) | from_entries)
		}' "$tmp/records" >"$tmp/answer" || fail "the answer did not build"
}

# Neither group holds Simul's pipes: a call that outlives a shell stopped
# without its group (stop, above) cannot keep Simul waiting.
job=work
if [ "$move_phase" = plan ]; then job=move_plan; fi
timed "$DEADLINE_S" "$tmp/late" touch "$job" </dev/null >/dev/null 2>"$tmp/why"
rc=$?
if [ "$rc" != 0 ]; then
	if [ ! -e "$tmp/late" ]; then cat "$tmp/why" >&2; exit 1; fi
	[ -z "$move_phase" ] || fail "kata did not answer within $DEADLINE_S seconds"
fi
if [ -z "$move_phase" ]; then answer; fi
size=$(wc -c <"$tmp/answer")
if [ -z "$move_phase" ] && [ "$size" -gt "$MAX_BYTES" ]; then
	# Count the bytes saved by each replacement, including JSON escaping.
	jq -c --argjson limit "$MAX_BYTES" --argjson size "$size" '
		[{key: "size", text: "Issue lists too large to show", tone: "warn"}] as $note
		| (({items: $note} | tojson | utf8bytelength) - 2) as $cost
		| (.dirs | to_entries | map(select(.value.lines) |
			{dir: .key, saved: (({lines: .value.lines} | tojson | utf8bytelength) - 2 - $cost)})
			| sort_by(-.saved, .dir)) as $lists
		| reduce $lists[] as $list ({answer: ., bytes: $size};
			if .bytes > $limit and $list.saved > 0 then
				.answer.dirs[$list.dir] |= (del(.lines) + {items: $note})
				| .bytes -= $list.saved
			else . end)
		| .answer' "$tmp/answer" >"$tmp/small" || fail "cannot shorten the issue lists"
	mv "$tmp/small" "$tmp/answer" || fail "cannot save the shortened answer"
	size=$(wc -c <"$tmp/answer")
fi
[ "$size" -le "$MAX_BYTES" ] || fail "the answer is $size bytes, over the 1 MiB that Simul takes"
cat "$tmp/answer"
