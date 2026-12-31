#!/bin/sh
# omp's Hindsight memory as a Simul layer provider (the contract:
# docs/reference/layer-providers.md). Simul writes the project folders on
# stdin; this answers what neither Simul nor Hindsight shows alone:
#
# - Per folder: the memories under the folder's project tag, the last write
#   to it, and the missed sessions: omp sessions in the folder from the
#   last 7 days (idle for over an hour, with a prompt of yours) that never
#   reached memory. A Hindsight document carries its omp session id, so
#   the check is per session, not a guess from times.
# - The context models: the mental models of the folder's tag that omp
#   gives a new agent, with their age, staleness and failed refreshes. They
#   show on the new-agent form.
# - Split tags: a tag that differs from the folder's only in case (omp
#   lowercases since 2026), with a Merge draft.
# - Lost tags (totals): project tags that no folder on this Mac maps to
#   any more (renamed or moved), counted by the memories with no other tag,
#   which no session recalls; the card's header drafts a fix.
# - Bank health (totals): the last write, the failed operations by type in
#   the Failures window (an option: 1h, 24h, 7d or 30d; default 24h), and
#   the queued operations.
# - Brief (each folder's tap): drafts a first message for a new agent from
#   a recall on the folder's tag: the relevant facts, newest first, and the
#   past sessions they came from.
#
# omp's tag for a folder (hindsight/bank.ts): "project:" and the lower-case
# name of the folder's primary Git root (a linked worktree maps to its main
# checkout), else of the folder itself. The live folders are Simul's
# folders and the folders of omp's session store that still exist.
#
# It reads omp's settings as omp does: HINDSIGHT_API_URL, HINDSIGHT_API_TOKEN,
# HINDSIGHT_BANK_ID and HINDSIGHT_SCOPING first, from the environment or else
# from the .env files that omp loads, then the hindsight block of the active
# omp profile's main config. It needs per-project-tagged scoping
# (omp's default); with another scoping the describe call fails, so Simul
# shows no chip. The token, or a user:password@ in the URL, goes to curl in
# a file, never on the command line.
#
# It only reads Hindsight. The drafts ask the new agent to show a plan and
# wait for your yes before it writes. An unavailable tag leaves only its
# own facts unknown. A failed bank read or a complete project outage exits
# 1 so Simul keeps the last facts.
#
# Link the provider with these commands. If you installed Simul from another
# folder, use that folder in place of "$HOME/.local/share/simul-release".
#   d="${XDG_CONFIG_HOME:-$HOME/.config}/simul/layers"
#   mkdir -p "$d"
#   ln -s "$HOME/.local/share/simul-release/connectors/hindsight/layer.sh" "$d/hindsight"
# Test: echo '{"simul_layer":1,"dirs":["'"$PWD"'"],"forge":[]}' | connectors/hindsight/layer.sh | jq .
umask 077
for c in jq curl git perl; do
	command -v "$c" >/dev/null 2>&1 || { echo "hindsight layer: $c is not on the PATH" >&2; exit 1; }
done

# One deadline for the whole run, below Simul's 30 seconds per call.
DEADLINE_S=${HINDSIGHT_LAYER_DEADLINE_S:-25}
JOBS=8
# Missed sessions: those of the last WINDOW_S seconds, idle for IDLE_S.
WINDOW_S=604800
IDLE_S=3600
MAX_BYTES=1048576
started=$(date +%s)
tab=$(printf '\t')

fail() { echo "hindsight layer: $1" >&2; exit 1; }
# jq: epoch, the epoch seconds of an ISO 8601 time with a zone, else null.
epoch_def='def epoch: if type != "string" then null else
	(capture("^(?<d>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(\\.[0-9]+)?(?<z>Z|[+-][0-9]{2}:[0-9]{2})$") // null) as $m
	| if $m == null then null
	  else ($m.d + "Z" | fromdateiso8601) - (if $m.z == "Z" then 0
		else (($m.z[1:3] | tonumber) * 3600 + ($m.z[4:6] | tonumber) * 60) * (if $m.z[0:1] == "-" then -1 else 1 end) end) end end;'

tmp=$(mktemp -d "${TMPDIR:-/tmp}/hindsight-simul.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM

cat >"$tmp/req"
jq -e 'type == "object"' "$tmp/req" >/dev/null 2>&1 || fail "the request is not a JSON object"
jq -r '.dirs[]? | select(type == "string" and startswith("/") and (test("\n") | not))' "$tmp/req" | sort -u >"$tmp/dirs"
act=$(jq -r '.act.key // "" | select(type == "string")' "$tmp/req")
act_dir=$(jq -r '.act.dir // "" | select(type == "string")' "$tmp/req")
act_item=$(jq -r '.act.item // "" | select(type == "string")' "$tmp/req")
# The window of the Failed total: the Failures option Simul sends, else 24h.
case $(jq -r '.options | objects | .window | strings | select(. == "1h" or . == "24h" or . == "7d" or . == "30d")' "$tmp/req") in
1h) window=1h failed_s=3600 ;;
7d) window=7d failed_s=604800 ;;
30d) window=30d failed_s=2592000 ;;
*) window=24h failed_s=86400 ;;
esac

# omp's hindsight.KEY in its main config: a two-space key in the top-level
# hindsight block, without quotes or a trailing comment.
# The layer entry is usually a symlink from ~/.config/simul/layers.
self=$(realpath "$0") || exit 1
. "${self%/*}/../../tools/omp-agent-dir.sh"
agent_dir=$(omp_agent_dir) || exit 1
sessions_dir=$(omp_agent_dir --sessions) || exit 1
config=$(omp_config_file "$agent_dir")
if [ -e "$config" ] && { [ ! -f "$config" ] || [ ! -r "$config" ]; }; then fail "cannot read $config"; fi
setting() {
	[ -f "$config" ] || return 0
	awk -v key="$1" '
		/^[^[:space:]#]/ { block = ($0 ~ /^hindsight:[[:space:]]*$/); next }
		block && index($0, "  " key ":") == 1 {
			sub("^  " key ":[[:space:]]*", ""); sub(/[[:space:]]+#.*$/, "")
			gsub(/^["\047]|["\047]$/, ""); print; exit
		}' "$config"
}
# env_setting NAME: sets value to the variable NAME as omp sees it, and
# value_at to its place: the environment, else the first .env file that sets
# it, by omp's rules (the last assignment in a file wins, a quoted value can
# span lines, an empty value counts as unset, an unreadable file is skipped).
# A project's own .env does not count: this is one answer for every folder.
config_root=$(omp_agent_dir --root) || exit 1
env_setting() {
	eval "value=\${$1:-}"
	value_at="$1 in your shell's environment"
	for file in "$agent_dir/.env" "$config_root/.env" "$HOME/.env"; do
		[ -z "$value" ] || break
		[ -f "$file" ] && [ -r "$file" ] || continue
		value_at="$1 in $file"
		value=$(LC_ALL=C awk -v key="$1" '
			# The place of the first quote in s without a backslash before it, else 0.
			function closing(s, quote,    at, n) {
				at = 0
				while (n = index(substr(s, at + 1), quote)) {
					at += n
					if (at == 1 || substr(s, at - 1, 1) != "\\") return at
				}
				return 0
			}
			NR == 1 { sub(/^\357\273\277/, "") }
			{ sub(/\r$/, ""); line[NR] = $0 }
			END {
				for (i = 1; i <= NR; i++) {
					rest = line[i]
					sub(/^[ \t]+/, "", rest); sub(/^export[ \t]+/, "", rest)
					if (!match(rest, /^[A-Za-z0-9_.-]+([ \t]*=|[ \t]*:[ \t])/)) continue
					name = substr(rest, 1, RLENGTH); sub(/[ \t]*[=:][ \t]*$/, "", name)
					rest = substr(rest, RLENGTH + 1); sub(/^[ \t]+/, "", rest)
					quote = substr(rest, 1, 1); end = 0
					if (quote ~ /["\047`]/) {
						body = substr(rest, 2); last = i
						while (!(end = closing(body, quote)) && last < NR) body = body "\n" line[++last]
					}
					if (end) { rest = substr(body, 1, end - 1); i = last }
					else { sub(/#.*$/, "", rest); sub(/[ \t]+$/, "", rest) }
					if (name == key) value = rest
				}
				print value
			}' "$file")
	done
}
env_setting HINDSIGHT_API_URL
url=$value url_at=$value_at
[ -n "$url" ] || { url=$(setting apiUrl); url_at="hindsight.apiUrl in $config"; }
url=${url:-http://localhost:8888}
url=${url%/}
# token_at: where the agent that takes a draft finds the token. A .env file
# is named itself: omp takes a name that a project's .env also sets out of
# the environment of the agent's shell.
env_setting HINDSIGHT_API_TOKEN
token=$value token_at=$value_at
[ -n "$token" ] || { token=$(setting apiToken); token_at="hindsight.apiToken in $config"; }
auth="The token is $token_at (Authorization: Bearer); never print it."
# A user:password@ in the URL must not reach a command line, a message or a
# draft: take it out, and send it as Basic auth from the header file. A set
# token wins over it, as in omp's client.
basic=
case $url in
*://*) scheme=${url%%://*}:// rest=${url#*://} ;;
*) scheme='' rest=$url ;;
esac
authority=${rest%%[/?#]*}
# An unencoded /, ? or # in a password cuts the authority short: an @ follows
# what is then no host[:port]. A path may hold an @ after a host.
case ${rest#"$authority"} in
*@*)
	case $authority in
	*@*) ;;
	*)
		case ${authority##*]} in
		*:*[!0-9]*) fail "the Hindsight URL has an @ after its host; percent-encode /, ? and # in its password" ;;
		esac
		;;
	esac
	;;
esac
case $authority in
*@*)
	userinfo=${authority%@*}
	url=$scheme${authority##*@}${rest#"$authority"}
	if [ -z "$token" ]; then
		case $userinfo in *:*) ;; *) userinfo=$userinfo: ;; esac
		# Percent-decoded, through pipes only.
		basic=$(printf '%s' "$userinfo" | LC_ALL=C awk '
			function hex(c) { return index("0123456789abcdef", tolower(c)) - 1 }
			{
				out = ""
				while (match($0, /%[0-9A-Fa-f][0-9A-Fa-f]/)) {
					out = out substr($0, 1, RSTART - 1) sprintf("%c", hex(substr($0, RSTART + 1, 1)) * 16 + hex(substr($0, RSTART + 2, 1)))
					$0 = substr($0, RSTART + 3)
				}
				printf "%s%s", out, $0
			}' | base64 | tr -d '\n')
		auth="The server wants Basic auth, with the user and password from the URL in $url_at; never print them."
	fi
	;;
esac
env_setting HINDSIGHT_BANK_ID
bank=${value:-$(setting bankId)}
bank=${bank:-omp}
prefix=$(setting bankIdPrefix)
[ -z "$prefix" ] || bank="$prefix-$bank"
env_setting HINDSIGHT_SCOPING
scoping=${value:-$(setting scoping)}
scoping=${scoping:-per-project-tagged}
[ "$scoping" = per-project-tagged ] || fail "omp's Hindsight scoping is $scoping; project tags need per-project-tagged"

# The chip, the cols, the view, the Failures option and the header's
# refresh. A run replaces the cols, the view and the header actions, so
# every answer carries them (a run adds the lost-tag fix to the header when
# there are lost tags).
chip='{
	"simul_layer": 3, "label": "Hindsight", "icon": "brain",
	"title": "omp memory in Hindsight: memories, missed sessions and context models per project tag, and tags no folder uses", "every": 600,
	"cols": [
		{ "id": "units", "label": "Memories", "kind": "num", "unit": "memories", "unit_one": "memory" },
		{ "id": "last", "label": "Last write", "kind": "age" },
		{ "id": "missed", "label": "Missed", "kind": "num", "unit": "missed", "lines": true },
		{ "id": "models", "label": "Context models", "kind": "num", "unit": "models", "unit_one": "model", "lines": true },
		{ "id": "split", "label": "Split tags", "kind": "num", "unit": "split tags", "unit_one": "split tag", "lines": true }
	],
	"view": { "shape": "table", "head": ["missed", "split"], "facts": ["units", "last", "missed"], "start": ["models"] },
	"options": { "window": { "label": "Failures", "values": ["1h", "24h", "7d", "30d"], "default": "24h" } },
	"actions": [{ "kind": "refresh" }]
}'

# The describe call (no folders, no draft) asks only for the chip.
if [ ! -s "$tmp/dirs" ] && [ -z "$act" ]; then
	printf '%s\n' "$chip" | jq -c .
	exit 0
fi

# GET PATH OUT [MAX] / post PATH BODY OUT: the bank's PATH into OUT, within
# the deadline (at most MAX s a call, default 10); the reason of a failure
# goes to OUT.why.
printf 'Accept: application/json\nContent-Type: application/json\n' >"$tmp/headers"
[ -z "$token" ] || printf 'Authorization: Bearer %s\n' "$token" >>"$tmp/headers"
[ -z "$basic" ] || printf 'Authorization: Basic %s\n' "$basic" >>"$tmp/headers"
api="$url/v1/default/banks/$(printf '%s' "$bank" | jq -s -R -r @uri)"
left() {
	left=$((DEADLINE_S - ($(date +%s) - started)))
	[ "$left" -gt 0 ] || { echo "the run took over $DEADLINE_S seconds" >"$1.why"; return 1; }
	[ "$left" -le "${2:-10}" ] || left=${2:-10}
}
get() {
	left "$2" "${3:-10}" || return 1
	curl -sS -f --connect-timeout 3 --max-time "$left" -H "@$tmp/headers" -o "$2" -- "$api$1" </dev/null 2>"$2.why"
}
post() {
	left "$3" || return 1
	curl -sS -f --connect-timeout 3 --max-time "$left" -H "@$tmp/headers" -X POST --data-binary "@$2" -o "$3" -- "$api$1" </dev/null 2>"$3.why"
}
why() { head -n 1 "$1.why" 2>/dev/null; }

# Each line lower-cased as omp does it (JavaScript toLowerCase: every letter,
# a word's last Σ as ς), in any locale; tr is ASCII or byte only here. A line
# that is not UTF-8 changes its ASCII letters only. No Unicode normalisation,
# as in omp.
omp_lower() {
	perl -pe '$u = utf8::decode($_);
		s/(\p{Cased}\p{Case_Ignorable}*)\x{3a3}(?!\p{Case_Ignorable}*\p{Cased})/$1\x{3c2}/g;
		$_ = lc; utf8::encode($_) if $u'
}

# omp's tag of a folder that exists: "folder<TAB>tag<TAB>root".
tag_of() {
	if out=$(git -C "$1" rev-parse --path-format=absolute --git-common-dir --show-toplevel 2>/dev/null); then
		common=$(printf '%s\n' "$out" | sed -n 1p)
		case $common in
		*/.git) root=${common%/.git} ;;
		*) root=$(printf '%s\n' "$out" | sed -n 2p) ;;
		esac
	else
		root=$1
	fi
	name=$(basename "$root" | omp_lower)
	printf '%s\t%s\t%s\n' "$1" "project:${name:-unknown}" "$root"
}

# Every omp session: "id<TAB>cwd<TAB>file<TAB>title" from each session
# file's first lines (its title, then its header). Whole files are never
# read. A session folder can hold sessions of several folders.
find "$sessions_dir" -maxdepth 2 -type f -name '*.jsonl' -print0 2>/dev/null \
	| xargs -0 awk '
		FNR == 1 { title = "{}" }
		FNR > 3 { nextfile }
		/"type":"title"/ { title = $0 }
		/"type":"session"/ { print FILENAME "\t" title "\t" $0; nextfile }' 2>/dev/null \
	| jq -R -r 'split("\t") | select(length == 3) | (.[1] | fromjson? // {}) as $t | (.[2] | fromjson? // {}) as $s
		| select(($s.id | type == "string") and ($s.cwd | type == "string") and ($s.cwd | startswith("/")) and ([$s.id, $s.cwd, .[0]] | all(test("[\t\n]") | not)))
		| [$s.id, $s.cwd, .[0],
			# The start of the session in epoch seconds (0 when unknown): a retain comes after it.
			($s.timestamp | if type == "string" then (sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601? // 0) else 0 end | floor | tostring),
			($t.title // "" | tostring | gsub("[[:cntrl:]]"; " "))] | join("\t")' >"$tmp/sessions"

# --- Brief: a recall on the folder's tag, as a first message.
if [ "$act" = brief ]; then
	[ -d "$act_dir" ] || fail "no folder $act_dir for a brief"
	tag=$(tag_of "$act_dir" | cut -f2)
	jq -n -c --arg tag "$tag" '{ query: "What is the current state of this project: recent work, decisions, open problems, and the conventions to follow?",
		tags: [$tag], tags_match: "any_strict", budget: "low", max_tokens: 4000 }' >"$tmp/recall.body"
	post /memories/recall "$tmp/recall.body" "$tmp/recall" || fail "the recall for $tag failed: $(why "$tmp/recall")"
	jq -e '.results | type == "array"' "$tmp/recall" >/dev/null 2>&1 || fail "the recall answer is out of shape"
	jq -n -c --rawfile sessions "$tmp/sessions" --slurpfile r "$tmp/recall" --arg tag "$tag" --arg dir "$act_dir" '
		($sessions | split("\n") | map(split("\t") | select(length == 5) | { key: .[0], value: { title: .[4], cwd: .[1] } }) | from_entries) as $s
		| def clip($n): if length > $n then .[0:$n - 1] + "…" else . end;
		def day: if type == "string" then .[0:10] else "" end;
		($r[0].results | map(select(.text | type == "string"))
			| sort_by(.mentioned_at // .occurred_start // "") | reverse | .[0:15]) as $facts
		| ($facts | map(.metadata.session_id // empty | select(type == "string"))
			| group_by(.) | map({ id: .[0], n: length }) | sort_by(-.n) | .[0:5]) as $from
		| ($facts | map("- \((.mentioned_at // .occurred_start) | day | if . != "" then . + ": " else "" end)\(.text | gsub("[[:cntrl:]]"; " ") | clip(400))") | join("\n")) as $lines
		| ($from | map("- \($s[.id].title // "" | if . == "" then "(untitled)" else clip(80) end) · session \(.id) · \(.n) of the facts above (omp --resume \(.id))") | join("\n")) as $past
		| { simul_layer: 3, cwd: $dir, prompt: (
			"Briefing from omp memory (Hindsight, \($tag)). It is background: check anything before you act on it.\n\n"
			+ (if $lines == "" then "Memory has nothing on this project yet.\n" else "What memory holds, newest first:\n\($lines)\n" end)
			+ (if $past == "" then "" else "\nPast sessions that know this work:\n\($past)\n" end)
			+ "\nTask: " | clip(7900)) }' || fail "building the brief failed"
	exit 0
fi

# --- A run.
get /stats "$tmp/stats" || fail "reading the bank $bank at $url failed: $(why "$tmp/stats")"
jq -se 'length == 1 and (.[0].total_nodes | type == "number" and . >= 0 and floor == .)' "$tmp/stats" >/dev/null 2>&1 \
	|| fail "the stats of the bank $bank are out of shape"
# After the bank accepts the request, overlap the independent first pages.
# Reap every curl before reporting an error or removing the header file.
# A bank can serialize these requests. Let left() cap their combined
# queue and service time at the remaining deadline.
bank_time=$DEADLINE_S
get "/documents?limit=1" "$tmp/newest" "$bank_time" & newest_pid=$!
get "/tags?q=project%3A%2A&limit=1000&offset=0" "$tmp/page" "$bank_time" & tags_pid=$!
get "/mental-models?detail=metadata&limit=100&offset=0" "$tmp/model_page" "$bank_time" & models_pid=$!
get "/operations?status=failed&limit=100&offset=0" "$tmp/page0" "$bank_time" & failed_pid=$!
get "/operations?status=pending&limit=1" "$tmp/pending" "$bank_time" & pending_pid=$!

# While the bank reads are in flight, resolve the requested folders and
# find sessions that are recent, idle and have a user prompt.
while IFS= read -r d; do
	[ -d "$d" ] && tag_of "$d"
done <"$tmp/dirs" >"$tmp/req_tags"
now=$(date +%s)
bank_error=
awk -F "$tab" 'FILENAME == ARGV[1] { dir[$0] = 1; next } $2 in dir' "$tmp/dirs" "$tmp/sessions" \
	| perl -e '
		my ($now, $window, $idle) = @ARGV;
		while (<STDIN>) {
			chomp;
			my ($id, $cwd, $file, $start, $title) = split /\t/, $_, 5;
			my $at = (stat $file)[9];
			next unless defined $at && $now - $at <= $window && $now - $at >= $idle;
			open my $session, "<", $file or next;
			while (<$session>) {
				next unless /"role":"user"/;
				print join("\t", $cwd, $id, $at, $start, $title), "\n";
				last;
			}
		}
	' "$now" "$WINDOW_S" "$IDLE_S" >"$tmp/due" || bank_error="cannot check recent sessions"
await_page() {
	if ! wait "$1"; then bank_error="reading $2 failed: $(why "$tmp/$3")"; fi
}
await_page "$newest_pid" "the newest document" newest
await_page "$tags_pid" "the tags" page
await_page "$models_pid" "the mental models" model_page
await_page "$failed_pid" "the failed operations" page0
await_page "$pending_pid" "the queued operations" pending
[ -z "$bank_error" ] || fail "$bank_error"

# The bank's last write: its newest document (the stats' own time is cached).
jq -se 'length == 1 and (.[0].items | type == "array")' "$tmp/newest" >/dev/null 2>&1 || fail "the documents answer is out of shape"

# Every project tag with its memory count, 1,000 a page.
# A server can cap a page below the requested limit. Stop at its total,
# not at the first short page. Never publish a stalled page as the end.
page_shape='def count: type == "number" and . >= 0 and floor == .;
	def page: (.items | length) as $n | (.items | type == "array") and
		(.total == null or ((.total | count) and $off + $n <= .total and ($n > 0 or $off == .total)));
	select(length == 1) | .[0] | '
off=0 page=0
: >"$tmp/tags"
while :; do
	[ "$off" -eq 0 ] || get "/tags?q=project%3A%2A&limit=1000&offset=$off" "$tmp/page" || fail "reading the tags failed: $(why "$tmp/page")"
	jq -se --argjson off "$off" "$page_shape"'page and all(.items[]; (.tag | type == "string") and (.count | count))' "$tmp/page" >/dev/null 2>&1 \
		|| fail "the tags answer is out of shape"
	n=$(jq '.items | length' "$tmp/page")
	jq -c '.items[] | select(.tag | startswith("project:")) | { tag, count }' "$tmp/page" >>"$tmp/tags"
	off=$((off + n)) page=$((page + 1))
	[ "$off" -lt "$(jq '.total // 0' "$tmp/page")" ] || break
	[ "$page" -lt 20 ] || fail "the bank has over 20 pages of project tags"
done

# The mental models (omp's context models), 100 a page, without content.
off=0 page=0
: >"$tmp/models"
while :; do
	[ "$off" -eq 0 ] || get "/mental-models?detail=metadata&limit=100&offset=$off" "$tmp/model_page" || fail "reading the mental models failed: $(why "$tmp/model_page")"
	jq -se --argjson off "$off" "$page_shape"'page and all(.items[];
		(.id | type == "string") and (.name | type == "string")
		and (.is_stale == null or (.is_stale | type == "boolean"))
		and (.tags == null or ((.tags | type == "array") and all(.tags[]; type == "string"))))' \
		"$tmp/model_page" >/dev/null 2>&1 || fail "the mental models answer is out of shape"
	n=$(jq '.items | length' "$tmp/model_page")
	jq -c '.items[] | { id, name, tags: (.tags // []), last_refreshed_at, last_refresh_failed_at, is_stale }' "$tmp/model_page" >>"$tmp/models"
	off=$((off + n)) page=$((page + 1))
	[ "$off" -lt "$(jq '.total // 0' "$tmp/model_page")" ] || break
	[ "$page" -lt 20 ] || fail "the bank has over 20 pages of mental models"
done

# The newest 100 failed operations (more are read at the end, while time
# remains) and the queue.
failed_page_def="$epoch_def"'
	def failed_page: (.operations | type == "array") and all(.operations[];
		(.created_at | epoch | type == "number") and ((.operation_type // .task_type // "other") | type == "string"));'
jq -se "$failed_page_def"' .[0] | failed_page' "$tmp/page0" >/dev/null 2>&1 \
	|| fail "the operations answer is out of shape"
jq -se 'length == 1 and (.[0].total | type == "number" and . >= 0 and floor == .)' "$tmp/pending" >/dev/null 2>&1 || fail "the operations answer is out of shape"


# Keep three seconds for the answer after optional reads.
docs_budget() {
	budget=$((DEADLINE_S - ($(date +%s) - started) - 3))
	[ "$budget" -ge 1 ]
}

# fetch KIND FILTER [more_docs]: keep complete, validated answers by tag.
# A missing key means unknown, unlike a successful null (no last write).
# Queue extra pages behind exact checks in the same pool. A fast tag
# frees its slot immediately, even when another tag is still waiting.
fetch() {
	i=0
	for kind in "$1" ${3:+"$3"}; do
		mkdir "$tmp/$kind" || fail "cannot prepare $kind reads"
	done
	mkfifo "$tmp/$1/slots" || fail "cannot prepare $1 queue"
	exec 3<>"$tmp/$1/slots"
	for kind in "$1" ${3:+"$3"}; do
		while IFS="$tab" read -r tag path; do
			i=$((i + 1))
			if [ "$i" -gt "$JOBS" ]; then read -r slot <&3 || exit 1; fi
			if [ "$kind" = more_docs ]; then
				docs_budget || break
			elif [ "$(date +%s)" -ge $((started + DEADLINE_S)) ]; then
				break 2
			fi
			(
				file=$tmp/$kind/$i
				filter=$2
				if [ "$kind" = more_docs ]; then
					filter=.
					read_more_docs "$path" "$file" "$tag"
				else
					get "$path" "$file"
				fi && jq -cse --arg tag "$tag" "$epoch_def"'
					select(length == 1) | .[0] | ('"$filter"') | { ($tag): . }
				' "$file" >"$file.part" 2>/dev/null && mv "$file.part" "$file.row"
				echo done >&3
			) </dev/null &
		done <"$tmp/$kind.list"
	done
	wait
	exec 3>&-
	for kind in "$1" ${3:+"$3"}; do
		dir=$tmp/$kind
		find "$dir" -name '*.row' -exec cat {} + >"$dir.each" || fail "cannot read $kind results"
		jq -s 'add // {}' "$dir.each" >"$dir.json" || fail "cannot collect $kind results"
	done
}

# The documents of each tag of Simul's folders since the start of its
# oldest due session (a session written to in the window can have reached
# memory before it), at least the window: their session ids and the newest
# write; a tag with none there gets its newest document. A tag needs it
# when it has memories or a due session.
oldest=$(cut -f4 "$tmp/due" | awk -v d=$((now - WINDOW_S)) '$1 > 0 && $1 < d { d = $1 } END { print d }')
since=$(jq -n -r --argjson s $((oldest - 86400)) '$s | todate')
cut -f1 "$tmp/due" | sort -u >"$tmp/due_dirs"
jq -r 'select(.count > 0) | .tag' "$tmp/tags" >"$tmp/has_tags"
awk -F "$tab" 'FILENAME == ARGV[1] { due[$0] = 1; next } FILENAME == ARGV[2] { has[$0] = 1; next }
	($1 in due) || ($2 in has) { print $2 }' "$tmp/due_dirs" "$tmp/has_tags" "$tmp/req_tags" \
	| sort -u | jq -R -r --arg since "$since" '
	"\(.)\t/documents?tags=\(@uri)&start_date=\($since | @uri)&limit=1000"' >"$tmp/win.list"
# Keep only the fields needed to check the session ids and the page boundary.
doc_page='if (.items | type) == "array" and
	(.total == null or (.total | type == "number" and . >= 0 and floor == .))
	then { sessions: [.items[] | (.document_metadata.session_id // .retain_params.metadata.session_id // .id) | strings // null],
		newest: (.items[0].updated_at // null), ids: [.items[].id], count: (.items | length), total }
	else error("bad documents page") end
	| .valid = (.ids | all(type == "string") and (unique | length) == length)'
# A bad date does not invalidate the session ids.
fetch win "$doc_page"' | .newest |= (try epoch catch null)'
jq -r --slurpfile tags "$tmp/tags" 'to_entries[] | select(.value.newest == null) | .key as $t
	| select(any($tags[]; .tag == $t and .count > 0)) | "\($t)\t/documents?tags=\($t | @uri)&limit=1"' "$tmp/win.json" >"$tmp/last.list"
fetch last 'if (.items | type) != "array" then error("no items")
	elif .items == [] then null else (.items[0].updated_at | epoch // error("bad write time")) end'

# Try up to 19 more pages per tag after the needed reads. Overlap by one
# document to detect a moved boundary. Never count a repeated document or
# trust a missed count after the total changes or a later read fails.
read_more_docs() {
	out=$2
	jq -c --arg tag "$3" '.[$tag] | .sessions = []' "$tmp/win.json" >"$out.seen"
	if [ -s "$out.seen" ]; then
		off=$(jq '.count' "$out.seen") page=1
		while [ "$page" -lt 20 ]; do
			docs_budget || break
			overlap=$((off > 0))
			get "$1&offset=$((off - overlap))" "$out.page" $((budget < 5 ? budget : 5)) \
				&& jq -c -e -s --argjson off "$off" --argjson overlap "$overlap" --slurpfile seen "$out.seen" \
					"if length == 1 then .[0] | $doc_page else error(\"bad documents page\") end"'
					| select(.valid and .total == $seen[0].total
						and ($overlap == 0 or .ids[0] == $seen[-1].ids[-1]))
					| (.count - $overlap) as $n
					| select(if .total == null then true else $n > 0 and $off + $n <= .total end)
					| .ids |= .[$overlap:]
					| .sessions |= .[$overlap:]
					| ($seen | map(.ids[] | {key: ., value: true}) | from_entries) as $ids
					| select(all(.ids[]; $ids[.] | not))
					| { ids, sessions, count: ($off + $n),
						complete: (if .total == null then $n == 0 else $off + $n == .total end) }' \
					"$out.page" >"$out.parsed" 2>/dev/null || break
			cat "$out.parsed" >>"$out.seen"
			if jq -e '.complete' "$out.parsed" >/dev/null; then
				jq -c -s '{ complete: true, sessions: [.[].sessions[]] }' "$out.seen" >"$out"
				return
			fi
			off=$(jq '.count' "$out.parsed") page=$((page + 1))
		done
	fi
	printf '%s\n' '{"complete":false,"sessions":[]}' >"$out"
}

# A reported total can require another read even after a capped page.
# Only tags with a due session need more than the first page.
# Without a total, another read must confirm the end, even after a short page.
case $act in
lost|merge) : >"$tmp/more_docs.list" ;;
*)
	jq -r --arg since "$since" --rawfile dirs "$tmp/due_dirs" --rawfile dirtags "$tmp/req_tags" '
		($dirs | split("\n") | map({key: ., value: true}) | from_entries) as $due
		| ($dirtags | split("\n") | map(split("\t") | select(length == 3) | select($due[.[0]])
			| {key: .[1], value: true}) | from_entries) as $tags
		| to_entries[] | .key as $tag | .value
		| select($tags[$tag] and .valid and (.total == null or (.count > 0 and .total > .count)))
		| "\($tag)\t/documents?tags=\($tag | @uri)&start_date=\($since | @uri)&limit=1000"' "$tmp/win.json" >"$tmp/more_docs.list"
	;;
esac

# Do not classify tags as lost from a partial folder inventory. An empty
# exact result leaves every candidate unchecked and disables the fix.
: >"$tmp/gone_tags"
cut -f2 "$tmp/sessions" | sort -u >"$tmp/session_dirs"
comm -13 "$tmp/dirs" "$tmp/session_dirs" >"$tmp/others" || fail "cannot compare session folders"
scanned=0
while IFS= read -r d; do
	# The inventory feeds exact checks, not optional document paging.
	if [ $((scanned % JOBS)) -eq 0 ] && [ "$(date +%s)" -ge $((started + DEADLINE_S)) ]; then
		: >"$tmp/incomplete"
		break
	fi
	scanned=$((scanned + 1))
	if [ -d "$d" ]; then
		tag_of "$d"
	elif [ "$act" = lost ]; then
		# Only the fix draft names the old folders.
		printf '%s\t%s\n' "$d" "project:$(basename "$d" | omp_lower)" >>"$tmp/gone_tags"
	fi
done <"$tmp/others" >"$tmp/other_tags"

# The lost-tag candidates, tags that no live folder maps to: the memories
# with that tag and no other one, which no session recalls.
cut -f2 "$tmp/req_tags" "$tmp/other_tags" | sort -u | jq -R . | jq -s . >"$tmp/live.json"
if [ -e "$tmp/incomplete" ]; then
	: >"$tmp/exact.list"
else
	jq -r -s --slurpfile live "$tmp/live.json" '
		($live[0] | map({ key: ., value: true }) | from_entries) as $is
		| .[] | select(.count > 0 and ($is[.tag] | not)) | "\(.tag)\t/memories/list?tags=\(.tag | @uri)&tags_match=exact&limit=1"' \
		"$tmp/tags" >"$tmp/exact.list"
fi
fetch exact '.total | select(type == "number" and . >= 0 and floor == .)' more_docs

jq -R 'split("\t") | select(length == 3)' "$tmp/req_tags" | jq -s . >"$tmp/req_tags.json"
jq -R 'split("\t") | select(length == 5) | { dir: .[0], id: .[1], at: (.[2] | tonumber), title: .[4] }' "$tmp/due" | jq -s . >"$tmp/due.json"
jq -R 'split("\t") | select(length == 2) | { dir: .[0], tag: .[1] }' "$tmp/gone_tags" | jq -s . >"$tmp/gone.json"
jq -s 'if length == (unique_by(.tag) | length) then . else error("repeated tag") end' "$tmp/tags" >"$tmp/tags.json" \
	|| fail "the tags answer has repeated tags"
jq -s 'if length == (unique_by(.id) | length) then . else error("repeated model") end' "$tmp/models" >"$tmp/models.json" \
	|| fail "the mental models answer has repeated models"

# More failed operations when the window reaches past the first page, as
# late as possible so they never hold up a needed read: pages of 100 that
# overlap by one, never for a draft, each while 3 s of the deadline remain
# (5 s at most), up to 10 pages, until a page ends before the window or is
# short (the list's end; Hindsight's total can be older than its rows). A
# later page counts only when it is one JSON object whose first row is the
# last row of the page before, whose other rows each have an id not counted
# yet (rows with one created_at can come in another order on each read),
# and whose rows all parse; else the paging stops there. Hindsight gives no
# snapshot, and its list can change between two reads, so a count over more
# than one page is never exact ("+"). Like the base, the first page counts
# its first JSON value only, and alone it gives an exact count.
cut=$((now - failed_s))
more=false
jq -c -s '.[0].operations[]' "$tmp/page0" >"$tmp/failed"
cp "$tmp/page0" "$tmp/page"
off=0
while [ -z "$act" ] && jq -s -e --argjson cut "$cut" "$epoch_def"'
	.[0] | (.operations | length) == 100 and ((.operations[-1].created_at | epoch) // 0) >= $cut' "$tmp/page" >/dev/null 2>&1; do
	more=true
	prev=$(jq -s -r '.[0].operations[-1] | .operation_id // .id // empty | strings' "$tmp/page")
	off=$((off + 99))
	budget=$((DEADLINE_S - ($(date +%s) - started) - 3))
	if [ -z "$prev" ] || [ "$off" -ge 990 ] || [ "$budget" -lt 1 ] \
		|| ! get "/operations?status=failed&limit=100&offset=$off" "$tmp/page" $((budget < 5 ? budget : 5)) \
		|| ! jq -s -e --arg prev "$prev" --slurpfile seen "$tmp/failed" "$failed_page_def"'
			($seen | map(.operation_id // .id | strings | { key: ., value: true }) | from_entries) as $counted
			| length == 1 and (.[0] | failed_page and (.operations[0] | .operation_id // .id) == $prev
			and (.operations[1:] | map(.operation_id // .id) | all(type == "string") and (unique | length) == length and all($counted[.] | not)))' "$tmp/page" >/dev/null 2>&1; then
		break
	fi
	jq -c '.operations[1:][]' "$tmp/page" >>"$tmp/failed"
done

# Each bank tag's lower case (a JSON line each), to find split tags.
jq -c '.[].tag' "$tmp/tags.json" >"$tmp/tag_names"
omp_lower <"$tmp/tag_names" >"$tmp/tag_lower"
jq -n --slurpfile tag "$tmp/tag_names" --slurpfile low "$tmp/tag_lower" \
	'[range($tag | length) | { key: $tag[.], value: $low[.] }] | from_entries' >"$tmp/lower.json"

# The whole picture as one object; the answer and the drafts read it.
jq -n --argjson now "$now" --argjson cut "$cut" --argjson more "$more" \
	--slurpfile stats "$tmp/stats" --slurpfile newest "$tmp/newest" --slurpfile tags "$tmp/tags.json" \
	--slurpfile dirtags "$tmp/req_tags.json" --slurpfile live "$tmp/live.json" --slurpfile win "$tmp/win.json" \
	--slurpfile more_docs "$tmp/more_docs.json" \
	--slurpfile last "$tmp/last.json" --slurpfile exact "$tmp/exact.json" --slurpfile due "$tmp/due.json" \
	--slurpfile gone "$tmp/gone.json" --slurpfile models "$tmp/models.json" \
	--slurpfile failed "$tmp/failed" --slurpfile pending "$tmp/pending" --slurpfile lower "$tmp/lower.json" "$epoch_def"'
	($tags[0] | map({ key: .tag, value: .count }) | from_entries) as $count
	| ($live[0] | map({ key: ., value: true }) | from_entries) as $is_live
	| ($gone[0] | group_by(.tag) | map({ key: .[0].tag, value: map(.dir) }) | from_entries) as $was
	| {
		now: $now,
		total: $stats[0].total_nodes,
		lower: $lower[0],
		bank_last: (try ($newest[0].items[0].updated_at | epoch) catch null),
		bank_empty: ($newest[0].items == []),
		unchecked: [$tags[0][] | select(.count > 0 and ($is_live[.tag] | not) and $exact[0][.tag] == null) | .tag],
		lost: ([$tags[0][] | select($is_live[.tag] | not) | { tag, count, alone: $exact[0][.tag], was: ($was[.tag] // []) }
			| select(.alone > 0)] | sort_by(-.alone, .tag)),
		failed: [$failed[] | select((.created_at | epoch) >= $cut) | .operation_type // .task_type // "other"],
		failed_full: $more,
		pending: $pending[0].total,
		dirs: [$dirtags[0][] | .[0] as $dir | .[1] as $tag | .[2] as $root
			| $win[0][$tag] as $w
			| ($more_docs[0][$tag] // { sessions: [], complete: ($w.valid and $w.total == $w.count) }) as $rest
			| [$due[0][] | select(.dir == $dir)] as $eligible
			| ($count[$tag] // 0) as $units
			| { dir: $dir, tag: $tag, root: $root, units: $units,
				unavailable: (if $w == null then $units > 0 or ($eligible | length) > 0
					else $units > 0 and $w.newest == null and ($last[0] | has($tag) | not) end),
				wrote: ($w.newest // $last[0][$tag]),
				missed: (if ($eligible | length) == 0 then []
					elif $rest.complete then ($w.sessions + $rest.sessions) as $ids
					| [$eligible[] | select(.id as $id | $ids | index($id) | not)] | sort_by(-.at)
					else null end),
				models: [$models[0][] | select(.tags | index($tag)) | { id, name, refreshed: (.last_refreshed_at | epoch),
					failed: (.last_refresh_failed_at | epoch),
					stale: (.is_stale == true and (((.last_refreshed_at | epoch) // 0) < $now - 86400)) }] }]
	}' >"$tmp/picture.json" || fail "building the picture failed"

# --- Drafts that need the picture: the lost-tag fix and a split-tag merge.
if [ "$act" = lost ] || [ "$act" = merge ]; then
	if [ "$act" = lost ]; then
		jq -e '.unchecked == []' "$tmp/picture.json" >/dev/null || fail "the lost-tag check is incomplete"
	else
		jq -e --arg item "$act_item" --arg dir "$act_dir" '
			.lower[$item] as $tag | any(.lost[]; .tag == $item) and any(.dirs[]; .dir == $dir and .tag == $tag)
		' "$tmp/picture.json" >/dev/null \
			|| fail "cannot confirm the split tag"
	fi
	jq -c --arg act "$act" --arg dir "$act_dir" --arg item "$act_item" --arg api "$api" --arg home "$HOME" \
		--arg auth "$auth" --arg sessions "$sessions_dir" '
		def plural($k; $one; $many): "\($k) \(if $k == 1 then $one else $many end)";
		def steps: "For each tag:\n"
			+ "1. Show me the plan first (old tag → new tag, the number of documents) and wait for my yes before any write.\n"
			+ "2. List the documents with the old tag: GET \($api)/documents?tags=<old>&limit=1000 (page with offset).\n"
			+ "3. Add the new tag to each, keeping the old one: PATCH \($api)/documents/<id> with {\"add_tags\": [\"<new>\"]}.\n"
			+ "4. Count the memories left only under the old tag before and after: GET \($api)/memories/list?tags=<old>&tags_match=exact&limit=1. Observations rebuild after a tag change; if the count does not drop, tell me. Delete nothing.\n"
			+ $auth;
		if $act == "lost" then
			("Some of omp'"'"'s Hindsight memories sit under project tags that no folder on this Mac uses any more, so no session recalls them. omp tags a folder project: + the lower-case name of its main Git checkout.\n\n"
				+ "Lost tags (memories only under the tag / all under it):\n") as $head
			| ("\nFind where each folder went (moved or renamed checkouts, Git remotes, omp'"'"'s session store in \($sessions)). A tag with no clear new folder stays as it is: say so.\n\n" + steps) as $tail
			# Keep whole rows and reserve room for the confirmation step.
			| (8000 - ($head | length) - ($tail | length) - 60) as $limit
			| (.lost | length) as $total
			| (reduce .lost[] as $row ({text: "", n: 0};
				("- \($row.tag): \($row.alone) / \($row.count)" + (if ($row.was | length) > 0 then "; omp ran in \($row.was[0:3] | join(", "))" else "" end) + "\n") as $line
				| if (.text | length) + ($line | length) <= $limit then .text += $line | .n += 1 else . end))
			| if .n == 0 then error("no lost tag fits the draft")
			  else { simul_layer: 3, cwd: $home, prompt: ($head + .text
				+ (if .n < $total then "\($total - .n) more tags omitted. Check only the tags above.\n" else "" end) + $tail) } end
		else
			(.dirs[] | select(.dir == $dir)) as $d
			| ($d.tag) as $new
			| { simul_layer: 3, cwd: $dir, prompt: (
				"The Hindsight tag \($item) differs from this folder'"'"'s tag \($new) only in case. omp lowercases tags now, so a session here does not recall the memories only under \($item). Merge it: the old tag is \($item), the new tag is \($new).\n\n" + steps) }
		end' "$tmp/picture.json" || fail "building the draft failed"
	exit 0
fi

# --- The answer. No project could refresh: preserve the last snapshot.
if [ -s "$tmp/win.list" ] && [ ! -s "$tmp/win.each" ]; then
	for reason in "$tmp"/win/*.why; do
		[ -s "$reason" ] || continue
		fail "no project answered the document checks: $(head -n 1 "$reason")"
	done
	fail "no project answered the document checks"
fi
jq -c --argjson chip "$chip" --arg window "$window" '
	.now as $now
	| def ago($s): ($now - $s) as $d
		| if $d < 60 then "now" elif $d < 3600 then "\($d / 60 | floor)m ago"
		  elif $d < 86400 then "\($d / 3600 | floor)h ago" else "\($d / 86400 | floor)d ago" end;
	def big: if . >= 1e6 then "\(. / 1e5 | round / 10)M" elif . >= 1e3 then "\(. / 1e2 | round / 10)k" else "\(.)" end;
	def plural($k; $one; $many): "\($k) \(if $k == 1 then $one else $many end)";
	def clip($n): if length > $n then .[0:$n - 1] + "…" else . end;
	.lost as $lost
	| .lower as $lower
	| .unchecked as $unchecked
	| (.dirs | map(. as $d | .split_unknown = any($unchecked[]; $lower[.] == $d.tag) | .warnings = [
		(if .unavailable then "Last write unavailable" else empty end),
		(if .missed == null then "Missed sessions unknown" else empty end),
		(if .split_unknown then "Split tag check incomplete" else empty end)
	])) as $all
	| ($all | map(select(.warnings != []))) as $partial
	| ([.failed[] | select(test("retain"))] | length) as $failed_retains
	| $chip + {
		actions: ($chip.actions + (if ($lost | length) > 0 and $unchecked == [] then
			[{ kind: "draft", prompt_from: "run", key: "lost", label: "Fix lost tags", icon: "wrench",
				title: "Draft a first message for an agent that moves the lost tags to their folders" }] else [] end)),
		totals: [
			{ label: "Memories", value: (.total | big) },
			{ label: "Last write", value: (if .bank_last != null then ago(.bank_last) elif .bank_empty then "never" else "unknown" end) },
			({ label: "Failed, \($window)", value: "\(.failed | length)\(if .failed_full then "+" else "" end)" }
				+ (if (.failed | length) > 0 then { tone: (if $failed_retains > 0 then "bad" else "warn" end),
					sub: (.failed | group_by(.) | map("\(length) \(.[0] | gsub("_"; " "))") | join(" · ")) } else {} end)),
			({ label: "Queued", value: (.pending | tostring) } + (if .pending >= 50 then { tone: "warn" } else {} end)),
			(if $unchecked != [] then { label: "Lost tags", value: "\($lost | length)+", tone: "warn",
				sub: "Partial · \($unchecked | length) unchecked" }
			else { label: "Lost tags", value: ($lost | length | tostring) }
				+ (if ($lost | length) > 0 then { tone: "warn",
					sub: ($lost[0:4] | map("\(.tag | ltrimstr("project:")) \(.alone | big)") | join(" · ")) } else {} end) end),
			(if $partial != [] then {label: "Partial folders", value: ($partial | length | tostring), tone: "warn",
				sub: ($partial | map(.tag | ltrimstr("project:")) | unique | .[:4] | join(" · "))} else empty end)
		],
		dirs: ([$all[] | . as $d
			| ($lost | map(select(.tag != $d.tag and $lower[.tag] == $d.tag))) as $split
			| ([$d.models[] | select(.failed != null and (.refreshed == null or .failed > .refreshed))] | length) as $broken
			| ([$d.models[] | select(.stale)] | length) as $stale
			| select($d.units > 0 or ($split | length) > 0 or $d.warnings != [] or ($d.missed | length) > 0)
			| ([$all[] | select(.tag == $d.tag and .root != $d.root)] | length) as $shared
			| (($d.missed | length) > 0) as $missing
			| { key: $d.dir, value: ({
				vals: ({ units: $d.units, models: ($d.models | length) }
					+ (if $d.wrote != null then { last: $d.wrote } else {} end)
					+ (if $missing then { missed: ($d.missed | length) } else {} end)
					+ (if ($split | length) > 0 then { split: ($split | length) } else {} end)),
				tones: ((if $missing then { missed: "bad" } else {} end)
					+ (if ($split | length) > 0 then { split: "warn" } else {} end)
					+ (if $broken > 0 then { models: "bad" } elif $stale > 0 then { models: "warn" } else {} end)),
				weight: (if $missing then 3 elif $d.warnings != [] or ($split | length) > 0 or $broken > 0 then 2 elif $stale > 0 then 1 else 0 end),
				title: ([$d.tag, plural($d.units; "memory"; "memories"), (if $d.unavailable then "last write unknown" elif $d.wrote != null then "last write \(ago($d.wrote))" else "no write" end)]
					+ (if $d.missed == null then ["missed sessions unknown"] elif $missing then ["\(plural($d.missed | length; "session"; "sessions")) of the last 7 days not in memory"] else [] end)
					+ (if ($split | length) > 0 then ["\($split | map(.alone) | add) memories only under \(plural($split | length; "split tag"; "split tags"))"] else [] end)
					+ (if $d.split_unknown then ["split tag check incomplete"] else [] end)
					+ (if $broken > 0 then ["\(plural($broken; "context model"; "context models")) failed to refresh"]
						elif $stale > 0 then ["\(plural($stale; "context model"; "context models")) stale"] else [] end)
					+ (if $shared > 0 then ["shares its tag with \(plural($shared; "other folder"; "other folders"))"] else [] end)
					| join(" · ")),
				tap: { kind: "draft", prompt_from: "run", key: "brief", label: "Brief a new agent from memory" },
				actions: [{ kind: "draft", prompt_from: "run", key: "brief", label: "Brief", icon: "brain",
					title: "Draft a first message from what memory holds on this project" }],
				lines: ({
					models: ($d.models | sort_by(.name) | map({ key: .id, text: .name,
						sub: ((if .refreshed != null then "refreshed \(ago(.refreshed))" else "never refreshed" end)
							+ (if .failed != null and (.refreshed == null or .failed > .refreshed) then " · refresh failed \(ago(.failed))"
							   elif .stale then " · stale: newer memories for over a day" else "" end)) }
						+ (if .failed != null and (.refreshed == null or .failed > .refreshed) then { tone: "bad" } elif .stale then { tone: "warn" } else {} end)))
				} + (if $missing then { missed: ($d.missed | .[0:64] | map({ key: .id,
						text: (if .title == "" then "Untitled session" else .title | clip(120) end),
						sub: "ran \(ago(.at)) · not in memory · session \(.id)", tone: "bad" })) } else {} end)
				  + (if ($split | length) > 0 then { split: ($split | map({ key: .tag, text: .tag, tone: "warn",
						sub: "\(plural(.alone; "memory"; "memories")) only under this tag; recall here skips them",
						actions: [{ kind: "draft", prompt_from: "run", key: "merge", label: "Merge", icon: "merge",
							title: "Draft a first message for an agent that merges this tag into the folder tag" }] })) } else {} end))
			} + (if $d.warnings != [] then {items: [{key: "partial", text: ($d.warnings | join(" · ")), tone: "warn"}]}
				elif $missing or ($split | length) > 0 or $broken > 0 or $stale > 0 then {} else { quiet: true } end)) }]
			| from_entries)
	}' "$tmp/picture.json" >"$tmp/answer" || fail "building the answer failed"
size=$(wc -c <"$tmp/answer")
if [ "$size" -gt "$MAX_BYTES" ]; then
	# As in the Kata layer, keep counts and omit the largest lists first.
	# Keep any read warning on a folder whose lists no longer fit.
	jq -c --argjson limit "$MAX_BYTES" --argjson size "$size" '
		(.dirs | to_entries | map({dir: .key, bytes: (.value.lines | tojson | utf8bytelength)})
			| sort_by(-.bytes, .dir)) as $lists
		| reduce $lists[] as $list ({answer: ., bytes: $size};
			if .bytes <= $limit then . else
				.answer.dirs[$list.dir] as $old
				| ($old | del(.lines) | .items += [{key: "size", text: "Lists too large to show", tone: "warn"}]) as $new
				| (($old | tojson | utf8bytelength) - ($new | tojson | utf8bytelength)) as $saved
				| if $saved > 0 then .answer.dirs[$list.dir] = $new | .bytes -= $saved else . end
			end)
		| .answer' "$tmp/answer" >"$tmp/small" || fail "cannot shorten the lists"
	mv "$tmp/small" "$tmp/answer" || fail "cannot save the shortened answer"
	size=$(wc -c <"$tmp/answer")
fi
[ "$size" -le "$MAX_BYTES" ] || fail "the answer is $size bytes, over the 1 MiB that Simul takes"
cat "$tmp/answer"
