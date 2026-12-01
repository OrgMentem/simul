#!/bin/sh
# omp's Hindsight memory as a Simul layer provider (the contract:
# docs/reference/layer-providers.md). Simul writes the project folders on
# stdin; this answers two things that neither Simul nor Hindsight shows alone:
#
# - Per folder: the memories under the folder's project tag and the last
#   write to that tag. A folder where omp ran in the last 7 days, more than
#   12 hours after the tag's last write, is marked: its sessions are not
#   reaching memory (the August 2026 outage stopped every write for four
#   days without a sign).
# - Orphan tags: project tags that no folder on this Mac maps to any more
#   (the folder was renamed or moved), counted by the memories that carry no
#   other tag, so a session recalls none of them. A tag that differs from a
#   folder's tag only in case (omp lowercases since 2026) shows on that
#   folder as a split tag, with its lines; the others go in the totals.
#
# omp's tag for a folder (hindsight/bank.ts): "project:" and the lower-case
# name of the folder's primary Git root (a linked worktree maps to its main
# checkout), else of the folder itself. The live folders are Simul's
# folders and the session folders of omp's session store that still exist.
#
# It reads omp's settings as omp does: HINDSIGHT_API_URL, HINDSIGHT_API_TOKEN,
# HINDSIGHT_BANK_ID and HINDSIGHT_SCOPING first, then the hindsight block of
# omp's config.yml ($PI_CODING_AGENT_DIR, default ~/.omp/agent). It needs
# per-project-tagged scoping (omp's default); with another scoping the
# describe call fails, so Simul shows no chip. The token goes to curl in a
# file, never on the command line.
#
# Calls per run: the bank's stats and newest document, its project tags
# (1,000 a page), one document read per tag of Simul's folders and one
# exact-tag count per tag that no live folder maps to, JOBS at a time. It
# reads only: it never writes to Hindsight. A failed read, an answer out of
# shape, or a run over DEADLINE_S exits 1 and says why: Simul keeps the
# last facts.
#
# Install (once), from the live release so it follows Simul's updates:
#   ln -s ~/.local/share/tern-plugins/simul/current/layers/hindsight.sh ~/.config/simul/layers/hindsight
# Test: echo '{"simul_layer":1,"dirs":["'"$PWD"'"],"forge":[]}' | layers/hindsight.sh | jq .
umask 077
for c in jq curl git; do
	command -v "$c" >/dev/null 2>&1 || { echo "hindsight layer: $c is not on the PATH" >&2; exit 1; }
done

# One deadline for the whole run, below Simul's 30 seconds per call.
DEADLINE_S=${HINDSIGHT_LAYER_DEADLINE_S:-25}
JOBS=8
# A folder lags when omp ran there in the last RECENT_S seconds, more than
# LAG_S seconds after the last write to its tag.
LAG_S=43200
RECENT_S=604800
MAX_BYTES=1048576
started=$(date +%s)
tab=$(printf '\t')

fail() { echo "hindsight layer: $1" >&2; exit 1; }

tmp=$(mktemp -d "${TMPDIR:-/tmp}/hindsight-simul.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM

cat >"$tmp/req"
jq -e 'type == "object"' "$tmp/req" >/dev/null 2>&1 || fail "the request is not a JSON object"
jq -r '.dirs[]? | select(type == "string" and startswith("/") and (test("\n") | not))' "$tmp/req" | sort -u >"$tmp/dirs"

# omp's hindsight.KEY in config.yml: a two-space key in the top-level
# hindsight block, without quotes or a trailing comment.
agent_dir=${PI_CODING_AGENT_DIR:-$HOME/.omp/agent}
setting() {
	[ -f "$agent_dir/config.yml" ] || return 0
	awk -v key="$1" '
		/^[^[:space:]#]/ { block = ($0 ~ /^hindsight:[[:space:]]*$/); next }
		block && index($0, "  " key ":") == 1 {
			sub("^  " key ":[[:space:]]*", ""); sub(/[[:space:]]+#.*$/, "")
			gsub(/^["\047]|["\047]$/, ""); print; exit
		}' "$agent_dir/config.yml"
}
url=${HINDSIGHT_API_URL:-$(setting apiUrl)}
url=${url:-http://localhost:8888}
url=${url%/}
token=${HINDSIGHT_API_TOKEN:-$(setting apiToken)}
bank=${HINDSIGHT_BANK_ID:-$(setting bankId)}
bank=${bank:-omp}
prefix=$(setting bankIdPrefix)
[ -z "$prefix" ] || bank="$prefix-$bank"
scoping=${HINDSIGHT_SCOPING:-$(setting scoping)}
scoping=${scoping:-per-project-tagged}
[ "$scoping" = per-project-tagged ] || fail "omp's Hindsight scoping is $scoping; project tags need per-project-tagged"

# The chip, the cols, the view and the header's refresh. A run replaces the
# cols, the view and the header actions, so every answer carries them.
chip='{
	"simul_layer": 3, "label": "Hindsight", "icon": "brain",
	"title": "omp memory in Hindsight: memories and last write per project tag, and tags no folder uses", "every": 600,
	"wants": ["past"],
	"cols": [
		{ "id": "units", "label": "Memories", "kind": "num", "unit": "memories", "unit_one": "memory" },
		{ "id": "last", "label": "Last write", "kind": "age" },
		{ "id": "split", "label": "Split tags", "kind": "num", "unit": "split tags", "unit_one": "split tag", "lines": true }
	],
	"view": { "shape": "table", "head": ["split"], "facts": ["units", "last"] },
	"actions": [{ "kind": "refresh" }]
}'

# The describe call (no folders) asks only for the chip: no Hindsight call.
if [ ! -s "$tmp/dirs" ]; then
	printf '%s\n' "$chip" | jq -c .
	exit 0
fi

# GET PATH OUT: the bank's PATH into OUT, within the deadline (at most 10 s a
# call); the reason of a failure goes to OUT.why.
printf 'Accept: application/json\n' >"$tmp/headers"
[ -z "$token" ] || printf 'Authorization: Bearer %s\n' "$token" >>"$tmp/headers"
api="$url/v1/default/banks/$(printf '%s' "$bank" | jq -s -R -r @uri)"
get() {
	left=$((DEADLINE_S - ($(date +%s) - started)))
	[ "$left" -gt 0 ] || { echo "the run took over $DEADLINE_S seconds" >"$2.why"; return 1; }
	[ "$left" -le 10 ] || left=10
	curl -sS -f --connect-timeout 3 --max-time "$left" -H "@$tmp/headers" -o "$2" -- "$api$1" </dev/null 2>"$2.why"
}
why() { head -n 1 "$1.why" 2>/dev/null; }

get /stats "$tmp/stats" || fail "reading the bank $bank at $url failed: $(why "$tmp/stats")"
jq -e 'type == "object" and (.total_nodes | type == "number")' "$tmp/stats" >/dev/null 2>&1 \
	|| fail "the stats of the bank $bank are out of shape"
# The bank's last write: its newest document (the stats' own time is cached).
get "/documents?limit=1" "$tmp/newest" || fail "reading the newest document failed: $(why "$tmp/newest")"
jq -e '.items | type == "array"' "$tmp/newest" >/dev/null 2>&1 || fail "the documents answer is out of shape"

# Every project tag with its memory count, 1,000 a page.
off=0 page=0
: >"$tmp/tags"
while :; do
	get "/tags?q=project%3A%2A&limit=1000&offset=$off" "$tmp/page" || fail "reading the tags failed: $(why "$tmp/page")"
	jq -e '(.items | type == "array") and all(.items[]; (.tag | type == "string") and (.count | type == "number"))' "$tmp/page" >/dev/null 2>&1 \
		|| fail "the tags answer is out of shape"
	n=$(jq '.items | length' "$tmp/page")
	jq -c '.items[] | select(.tag | startswith("project:")) | { tag, count }' "$tmp/page" >>"$tmp/tags"
	off=$((off + n)) page=$((page + 1))
	[ "$n" -eq 1000 ] && [ "$off" -lt "$(jq '.total // 0' "$tmp/page")" ] || break
	[ "$page" -lt 20 ] || fail "the bank has over 20,000 project tags"
done

# omp's tag of each folder that exists, as "folder<TAB>tag".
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
	name=$(basename "$root" | tr '[:upper:]' '[:lower:]')
	printf '%s\t%s\t%s\n' "$1" "project:${name:-unknown}" "$root"
}
# The folders omp ran in: the cwd in each session file's header (one of
# its first three lines; a session folder can hold sessions of several
# folders). Whole files are never read.
find "$agent_dir/sessions" -maxdepth 2 -type f -name '*.jsonl' -print0 2>/dev/null \
	| xargs -0 awk 'FNR > 3 { nextfile } /"type":"session"/ { print; nextfile }' 2>/dev/null \
	| jq -R -r 'fromjson? | select(.cwd | type == "string" and startswith("/") and (test("\n") | not)) | .cwd' \
	| sort -u >"$tmp/session_dirs"
# omp's tag of each folder that exists, as "folder<TAB>tag<TAB>root":
# Simul's folders, then the other session folders.
while IFS= read -r d; do
	[ -d "$d" ] && tag_of "$d"
done <"$tmp/dirs" >"$tmp/req_tags"
comm -13 "$tmp/dirs" "$tmp/session_dirs" | while IFS= read -r d; do
	[ -d "$d" ] && tag_of "$d"
done >"$tmp/other_tags"

# fetch KIND <LIST: GETs the path of each "tag<TAB>path" line of LIST into
# $tmp/KIND/<n>, JOBS at a time, and lists "n<TAB>tag" in $tmp/KIND.index.
# Fails with the first tag whose read failed.
fetch() {
	mkdir "$tmp/$1"
	: >"$tmp/$1.index"
	i=0
	while IFS="$tab" read -r tag path; do
		i=$((i + 1))
		printf '%s\t%s\n' "$i" "$tag" >>"$tmp/$1.index"
		get "$path" "$tmp/$1/$i" &
		[ $((i % JOBS)) -ne 0 ] || wait
	done
	wait
	while IFS="$tab" read -r n tag; do
		[ ! -s "$tmp/$1/$n.why" ] && [ -s "$tmp/$1/$n" ] || fail "reading $tag failed: $(why "$tmp/$1/$n")"
	done <"$tmp/$1.index"
}
# collect KIND JQ: one object {tag: value} from each answer of fetch KIND,
# through JQ; JQ fails on an answer out of shape.
collect() {
	while IFS="$tab" read -r n tag; do
		jq -c --arg tag "$tag" "$2"' | { ($tag): . }' "$tmp/$1/$n" 2>/dev/null || { echo "$tag" >"$tmp/$1.bad"; break; }
	done <"$tmp/$1.index" >"$tmp/$1.each"
	[ ! -s "$tmp/$1.bad" ] || fail "the answer for $(cat "$tmp/$1.bad") is out of shape"
	jq -s 'add // {}' "$tmp/$1.each" >"$tmp/$1.json"
}

# The last write of each tag of Simul's folders that has memories: its
# newest document (Hindsight orders them by updated_at, the last write).
cut -f2 "$tmp/req_tags" | sort -u | jq -R -r --slurpfile tags "$tmp/tags" '
	. as $t | select(any($tags[]; .tag == $t and .count > 0)) | "\(.)\t/documents?tags=\(@uri)&limit=1"' >"$tmp/last.list"
fetch last <"$tmp/last.list"
collect last 'if (.items | type) == "array" then (.items[0].updated_at // null) else error("no items") end'

# The orphan candidates, tags that no live folder maps to: the memories
# with that tag and no other one, which no session recalls.
cut -f2 "$tmp/req_tags" "$tmp/other_tags" | sort -u | jq -R . | jq -s . >"$tmp/live.json"
jq -r -s --slurpfile live "$tmp/live.json" '
	($live[0] | map({ key: ., value: true }) | from_entries) as $is
	| .[] | select(.count > 0 and ($is[.tag] | not)) | "\(.tag)\t/memories/list?tags=\(.tag | @uri)&tags_match=exact&limit=1"' \
	"$tmp/tags" >"$tmp/exact.list"
fetch exact <"$tmp/exact.list"
collect exact 'if (.total | type) == "number" then .total else error("no total") end'

jq -R 'split("\t") | select(length == 3)' "$tmp/req_tags" | jq -s . >"$tmp/req_tags.json"
jq -s . "$tmp/tags" >"$tmp/tags.json"
jq -c -n --argjson chip "$chip" --argjson now "$(date +%s)" --argjson lag "$LAG_S" --argjson recent "$RECENT_S" \
	--slurpfile req "$tmp/req" --slurpfile stats "$tmp/stats" --slurpfile newest "$tmp/newest" --slurpfile tags "$tmp/tags.json" \
	--slurpfile dirtags "$tmp/req_tags.json" --slurpfile live "$tmp/live.json" \
	--slurpfile last "$tmp/last.json" --slurpfile exact "$tmp/exact.json" '
	# Epoch seconds of an ISO 8601 time with a zone, else null.
	def epoch: if type != "string" then null else
		(capture("^(?<d>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(\\.[0-9]+)?(?<z>Z|[+-][0-9]{2}:[0-9]{2})$") // null) as $m
		| if $m == null then null
		  else ($m.d + "Z" | fromdateiso8601) - (if $m.z == "Z" then 0
			else (($m.z[1:3] | tonumber) * 3600 + ($m.z[4:6] | tonumber) * 60) * (if $m.z[0:1] == "-" then -1 else 1 end) end) end end;
	def ago($s): ($now - $s) as $d
		| if $d < 60 then "now" elif $d < 3600 then "\($d / 60 | floor)m ago"
		  elif $d < 86400 then "\($d / 3600 | floor)h ago" else "\($d / 86400 | floor)d ago" end;
	def big: if . >= 1e6 then "\(. / 1e5 | round / 10)M" elif . >= 1e3 then "\(. / 1e2 | round / 10)k" else "\(.)" end;
	def plural($k; $one; $many): "\($k) \(if $k == 1 then $one else $many end)";
	def lags($ran; $wrote): $ran != null and $ran > $now - $recent and ($wrote == null or $ran - $wrote > $lag);
	($tags[0] | map({ key: .tag, value: .count }) | from_entries) as $count
	| ($live[0] | map({ key: ., value: true }) | from_entries) as $is_live
	| ($exact[0]) as $exact
	| ([$tags[0][] | select($is_live[.tag] | not) | { tag, alone: ($exact[.tag] // 0) } | select(.alone > 0)]
		| sort_by(-.alone, .tag)) as $orphans
	| ($req[0].context.past // {} | if type == "object" then . else {} end) as $past
	| def ran($dir): $past[$dir].last_at | if type == "number" then . else null end;
	($dirtags[0]) as $dirtags
	| ($newest[0].items[0].updated_at | epoch) as $bank_last
	| ([$dirtags[] | ran(.[0]) | values] | max) as $ran_last
	| $chip + {
		totals: [
			{ label: "Memories", value: ($stats[0].total_nodes | big) },
			({ label: "Last write", value: (if $bank_last != null then ago($bank_last) else "never" end) }
				+ (if lags($ran_last; $bank_last) then { tone: "bad", sub: "omp ran \(ago($ran_last)), after it" } else {} end)),
			({ label: "Orphan tags", value: ($orphans | length | tostring) }
				+ (if ($orphans | length) > 0 then { tone: "warn",
					sub: ($orphans[0:4] | map("\(.tag | ltrimstr("project:")) \(.alone | big)") | join(" · ")) } else {} end))
		],
		dirs: ([$dirtags[] | .[0] as $dir | .[1] as $tag | .[2] as $root
			| ($count[$tag] // 0) as $units
			| ($last[0][$tag] | epoch) as $wrote
			| ran($dir) as $ran
			| lags($ran; $wrote) as $lagging
			| ($orphans | map(select(.tag != $tag and (.tag | ascii_downcase) == $tag))) as $split
			| select($units > 0 or ($split | length) > 0 or $lagging)
			| ([$dirtags[] | select(.[1] == $tag and .[2] != $root)] | length) as $shared
			| { key: $dir, value: ({
				vals: ({ units: $units }
					+ (if $wrote != null then { last: $wrote } else {} end)
					+ (if ($split | length) > 0 then { split: ($split | length) } else {} end)),
				tones: ((if $lagging then { last: "bad" } else {} end) + (if ($split | length) > 0 then { split: "warn" } else {} end)),
				weight: (if $lagging then 3 elif ($split | length) > 0 then 2 else 0 end),
				title: ([$tag, plural($units; "memory"; "memories"), (if $wrote != null then "last write \(ago($wrote))" else "no write" end)]
					+ (if $lagging then ["omp ran here \(ago($ran)), after the last write"] else [] end)
					+ (if ($split | length) > 0 then ["\($split | map(.alone) | add) memories only under \(plural($split | length; "split tag"; "split tags"))"] else [] end)
					+ (if $shared > 0 then ["shares its tag with \(plural($shared; "other folder"; "other folders"))"] else [] end)
					| join(" · "))
			} + (if ($split | length) > 0 then { lines: { split: ($split | map({ key: .tag, text: .tag, tone: "warn",
					sub: "\(plural(.alone; "memory"; "memories")) only under this tag; recall here skips them" })) } } else {} end)
			  + (if $lagging or ($split | length) > 0 then {} else { quiet: true } end)) }]
			| from_entries)
	}' >"$tmp/answer" || fail "building the answer failed"
size=$(wc -c <"$tmp/answer")
[ "$size" -le "$MAX_BYTES" ] || fail "the answer is $size bytes, over the 1 MiB that Simul takes"
cat "$tmp/answer"
