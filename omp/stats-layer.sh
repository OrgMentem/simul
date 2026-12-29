#!/bin/sh
# omp's usage as a Simul layer provider (the contract:
# docs/reference/layer-providers.md). Simul writes the card folders on stdin;
# this answers, per folder that omp ran in, every value it has as a col, from
# omp's stats index (stats.db, of the active omp profile or XDG data folder,
# else ~/.omp/stats.db; OMP_STATS_DB names another): the cost, sessions, failed requests,
# the change in cost on the window before, tokens, requests, the last
# request, and the spend per hour (24h) or per day (7d, 30d). You pick which
# of them a card shows in the layer's sheet. The window is an option (24h,
# 7d or 30d, default 7d) that the sheet shows as a row of buttons.
#
# Each run first brings the index up to date with `omp stats --summary`
# (incremental: about 0.3 s when little changed; up to minutes after an omp
# update that reindexes every session). The sync gets SYNC_S seconds; a sync
# cut short keeps what it wrote, and the facts are then as old as the index.
# OMP_STATS_NO_SYNC=1 skips it. The read itself is read-only
# (sqlite3 -readonly).
#
# A folder's sessions are the ones omp stored for that exact folder: a
# session started in a subfolder or in a worktree elsewhere counts there.
# Task subagents count with their parent session.
#
# Without sqlite3 or jq it exits 1, so Simul shows no chip.
#
# Link the provider with these commands. If you installed Simul from another
# folder, use that folder in place of "$HOME/.local/share/simul-release".
#   d="${XDG_CONFIG_HOME:-$HOME/.config}/simul/layers"
#   mkdir -p "$d"
#   ln -s "$HOME/.local/share/simul-release/omp/stats-layer.sh" "$d/omp"
# Test: echo '{"simul_layer":1,"dirs":["'"$PWD"'"],"forge":[],"options":{"window":"7d"}}' | omp/stats-layer.sh | jq .
PATH=/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH
export PATH
umask 077
command -v sqlite3 >/dev/null 2>&1 || { echo "sqlite3 is not on the PATH" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "jq is not on the PATH" >&2; exit 1; }

DB=${OMP_STATS_DB:-}
if [ -z "$DB" ]; then
	# The layer entry is usually a symlink from ~/.config/simul/layers.
	# A copy without Simul's tools beside it reads the default index.
	self=$(realpath "$0") || exit 1
	helper=${self%/*}/../tools/omp-agent-dir.sh data=$HOME/.omp
	if [ -f "$helper" ]; then
		. "$helper"
		data=$(omp_agent_dir --data) || exit 1
	fi
	DB=$data/stats.db
fi
SYNC_S=20

fail() { echo "$1" >&2; exit 1; }

tmp=$(mktemp -d /tmp/omp-simul.XXXXXX) || exit 1
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM

cat >"$tmp/req"
jq -e 'type == "object"' "$tmp/req" >/dev/null 2>&1 || fail "the request is not a JSON object"
jq -r '.dirs[]?' "$tmp/req" | sort -u >"$tmp/dirs"

# The window: the option Simul sends, else 7d. Points: the spend chart's
# buckets (hours for 24h, days else).
window=$(jq -r '.options.window // "7d"' "$tmp/req")
case "$window" in
24h) WINDOW_S=86400 POINT_S=3600 words="24 hours" ;;
30d) WINDOW_S=$((30 * 86400)) POINT_S=86400 words="30 days" ;;
*) window=7d WINDOW_S=$((7 * 86400)) POINT_S=86400 words="7 days" ;;
esac
per=$(if [ "$POINT_S" = 3600 ]; then echo "hour"; else echo "day"; fi)

# The chip names the window, so the facts need not repeat it. Every value is
# a col; the row shows cost and sessions until you pick others.
chip=$(jq -n -c --arg w "$window" --arg words "$words" --arg per "$per" '{
	simul_layer: 1, label: "omp \($w)", icon: "gauge", title: "omp usage in the last \($words)", every: 300,
	options: { window: { label: "Window", values: ["24h", "7d", "30d"], default: "7d" } },
	cols: [
		{ id: "cost", label: "Cost", kind: "money" },
		{ id: "sessions", label: "Sessions", unit: "sessions", unit_one: "session" },
		{ id: "failed", label: "Failed", kind: "percent" },
		{ id: "change", label: "Change", kind: "delta" },
		{ id: "tokens", label: "Tokens", kind: "tokens", unit: "tokens" },
		{ id: "requests", label: "Requests", unit: "requests", unit_one: "request" },
		{ id: "last", label: "Last request", kind: "age" },
		{ id: "spend", label: "Spend per \($per)", kind: "trend" }
	],
	view: { shape: "bars", bar: "cost", facts: ["cost", "sessions"] }
}')

# The describe call (no folders) asks only for the chip: no sync, no read.
if [ ! -s "$tmp/dirs" ]; then
	printf '%s\n' "$chip"
	exit 0
fi

# Bring the index up to date. A failed or slow sync is not fatal: the read
# below shows what the index holds, and the tooltip says how old it is.
if [ "${OMP_STATS_NO_SYNC:-0}" = 1 ]; then
	:
elif command -v omp >/dev/null 2>&1 && command -v timeout >/dev/null 2>&1; then
	timeout "$SYNC_S" omp stats --summary >/dev/null 2>&1 || echo "omp stats sync did not finish" >&2
else
	echo "omp or timeout is not on the PATH: no sync" >&2
fi
[ -f "$DB" ] || fail "no omp stats index at $DB"

# omp's name for a folder's sessions, as the stats index stores it
# (session-paths.ts getDefaultSessionDirName, then stats parser.ts
# extractFolderFromPath): the real path; under the temp folder "-tmp" plus the
# rest, under home "-" plus the rest, else "--" + path + "--", with /, : and \
# as "-"; then a leading "--" and every later "--" become "/". omp picks the
# temp folder from TMPDIR, which differs between shells, so a folder in a temp
# folder gets every name it can have had; the names never overlap.
canon() { (cd "$1" 2>/dev/null && pwd -P); }
enc() { printf '%s' "$1" | tr '/:\\' '---'; }
stats_name() { printf '%s\n' "$1" | sed -e 's#^--#/#' -e 's#--#/#g'; }
home=$(canon "$HOME")
tmp_roots=$( { canon "${TMPDIR:-/tmp}"; canon /tmp; } | sort -u)
names_of() {
	c=$1
	case "$c" in
	"$home") stats_name "-" ;;
	"$home"/*) stats_name "-$(enc "${c#"$home"/}")" ;;
	*)
		stats_name "--$(enc "${c#/}")--"
		printf '%s\n' "$tmp_roots" | while IFS= read -r t; do
			[ -n "$t" ] || continue
			case "$c" in
			"$t") stats_name "-tmp" ;;
			"$t"/*) stats_name "-tmp-$(enc "${c#"$t"/}")" ;;
			esac
		done
		;;
	esac
}
while IFS= read -r d; do
	c=$(canon "$d") || continue
	[ -n "$c" ] || continue
	names_of "$c" | while IFS= read -r n; do printf '%s\t%s\n' "$d" "$n"; done
done <"$tmp/dirs" >"$tmp/pairs"

# One VALUES row per (card folder, stats name); quotes doubled for SQL.
values=$(jq -R -r -s '
	split("\n") | map(select(length > 0) | split("\t")
		| "(\u0027" + (.[0] | gsub("\u0027"; "\u0027\u0027")) + "\u0027, \u0027" + (.[1] | gsub("\u0027"; "\u0027\u0027")) + "\u0027)")
	| join(", ")' "$tmp/pairs")
now_ms=$(($(date +%s) * 1000))
since_ms=$((now_ms - WINDOW_S * 1000))
before_ms=$((since_ms - WINDOW_S * 1000))
point_ms=$((POINT_S * 1000))

# Per folder: the window's sums, the window before's cost (for the change),
# and the cost per point (for the chart); first the totals over the stats
# folders, each once (two card folders can be one folder to omp: /tmp and
# /private/tmp). One read transaction, so both see the same index. The
# totals always give a row; the folders may give none (sqlite3 then prints
# no array for them).
if [ -n "$values" ]; then
	# A full request can exceed the OS argument limit. Keep SQL on stdin.
	sqlite3 -init /dev/null -readonly -bail -json "$DB" >"$tmp/out" 2>"$tmp/err" <<SQL || fail "reading $DB failed: $(head -c 300 "$tmp/err")"
		BEGIN;
		WITH want(dir, folder) AS (VALUES $values)
		SELECT coalesce(sum(cost_total), 0) AS cost,
			count(DISTINCT CASE WHEN agent_type = 'main' THEN session_file END) AS sessions,
			coalesce(sum(total_tokens), 0) AS tokens
		FROM messages WHERE folder IN (SELECT DISTINCT folder FROM want) AND timestamp >= $since_ms;
		WITH want(dir, folder) AS (VALUES $values),
		m AS (SELECT w.dir AS dir, m.* FROM want w JOIN messages m ON m.folder = w.folder AND m.timestamp >= $before_ms)
		SELECT dir,
			count(DISTINCT CASE WHEN agent_type = 'main' AND timestamp >= $since_ms THEN session_file END) AS sessions,
			sum(timestamp >= $since_ms) AS requests,
			count(CASE WHEN timestamp >= $since_ms AND stop_reason = 'error' THEN 1 END) AS failed,
			coalesce(sum(CASE WHEN timestamp >= $since_ms THEN cost_total END), 0) AS cost,
			coalesce(sum(CASE WHEN timestamp < $since_ms THEN cost_total END), 0) AS before,
			coalesce(sum(CASE WHEN timestamp >= $since_ms THEN total_tokens END), 0) AS tokens,
			max(timestamp) AS last,
			json_group_array(CASE WHEN timestamp >= $since_ms THEN json_array((timestamp - $since_ms) / $point_ms, cost_total) END) AS points
		FROM m GROUP BY dir;
		COMMIT;
SQL
	jq -s '.[0]' "$tmp/out" >"$tmp/totals" || fail "the totals did not read"
	jq -s '.[1] // []' "$tmp/out" >"$tmp/rows" || fail "the folders did not read"
fi
[ -s "$tmp/rows" ] || echo '[]' >"$tmp/rows"
[ -s "$tmp/totals" ] || echo '[{"cost":0,"sessions":0,"tokens":0}]' >"$tmp/totals"
newest=$(sqlite3 -init /dev/null -readonly "$DB" "SELECT coalesce(max(timestamp), 0) FROM messages" 2>/dev/null) || fail "reading $DB failed"

n_points=$((WINDOW_S / POINT_S))
jq -c --argjson chip "$chip" --argjson now "$now_ms" --argjson newest "${newest:-0}" --argjson n "$n_points" --arg words "$words" --slurpfile totals "$tmp/totals" '
	def ago($ms): (($now - $ms) / 1000) as $s
		| if $s < 60 then "now" elif $s < 3600 then "\($s / 60 | floor)m ago"
		  elif $s < 86400 then "\($s / 3600 | floor)h ago" else "\($s / 86400 | floor)d ago" end;
	def money: if . >= 1000 then "$\(. / 1000 | . * 10 | round / 10)k"
		elif . >= 100 then "$\(round)" else "$\(. * 100 | round / 100)" end;
	def big: if . >= 1e9 then "\(. / 1e8 | round / 10)B" elif . >= 1e6 then "\(. / 1e5 | round / 10)M"
		elif . >= 1e3 then "\(. / 1e2 | round / 10)k" else "\(.)" end;
	def plural($k; $one; $many): "\($k) \(if $k == 1 then $one else $many end)";
	# A folder with spend in the window before only stays: its change is -100%.
	map(select(.requests > 0 or .before > 0) | . + {
		pts: (.points | fromjson | map(select(. != null)) | reduce .[] as $p ([range(0; $n)] | map(0); .[$p[0] | floor | if . >= $n then $n - 1 else . end] += $p[1]) | map(. * 100 | round / 100)),
		pct: (if .requests > 0 then .failed * 100 / .requests else null end),
		chg: (if .before > 0 then (.cost / .before - 1) * 100 else null end)
	}) as $rows
	| $totals[0][0] as $t
	| $chip + {
		totals: [
			{ label: "Cost", value: ($t.cost | money) },
			{ label: "Sessions", value: ($t.sessions | tostring) },
			{ label: "Tokens", value: ($t.tokens | big) }
		],
		dirs: ($rows | map({ key: .dir, value: {
			vals: ({ cost: .cost, sessions: .sessions, failed: .pct, tokens: .tokens, requests: .requests, last: (.last / 1000 | floor), spend: .pts }
				+ (if .chg != null then { change: .chg } else {} end)),
			tones: ({ cost: "strong" }
				+ (if .pct >= 5 then { failed: "warn" } else {} end)
				+ (if (.chg // 0) >= 50 then { change: "warn" } else {} end)),
			title: ("omp, last \($words): \(.cost | money) · " + plural(.sessions; "session"; "sessions") + " · "
				+ plural(.requests; "request"; "requests") + " · \(.tokens | big) tokens · "
				+ plural(.failed; "failed request"; "failed requests") + " · last \(ago(.last)) · index \(ago($newest))")
		}}) | from_entries)
	}' "$tmp/rows"
