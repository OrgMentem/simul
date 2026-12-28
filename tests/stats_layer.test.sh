#!/bin/bash
# The omp usage layer provider (omp/stats-layer.sh) against a fixture stats
# index: a sqlite DB with omp's `messages` table, its rows timed from now, in
# a temporary home. The sync is off (OMP_STATS_NO_SYNC=1): the provider's PATH
# puts /opt/homebrew/bin first, so no stub omp could stand in for the real one.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d /tmp/simul-stats-test.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
provider=$PWD/omp/stats-layer.sh
[ -x /usr/bin/jq ] || { echo "FAIL the test needs /usr/bin/jq"; exit 1; }
command -v sqlite3 >/dev/null || { echo "FAIL the test needs sqlite3"; exit 1; }

fail() { echo "FAIL $*"; exit 1; }
ok() { echo "ok   $*"; }

home=$tmp/home
tdir=$tmp/tdir
mkdir -p "$home/w/O'Brien" "$home/w/edge" "$home/w/fail5" "$home/w/fail4" "$home/w/up50" "$home/w/up49" "$home/w/gone" "$tdir/proj"
# alias is a second name for tdir, and the provider's TMPDIR: the provider
# must resolve it to the physical path, as it does /tmp (/private/tmp on macOS).
ln -s "$tdir" "$tmp/alias"
tdir_c=$(cd "$tdir" && pwd -P)
tmp_root=$(cd /tmp && pwd -P)
db=$tmp/stats.db
# The fixture's sqlite3 reads no ~/.sqliterc: no init file, and the temp home.
sql() { HOME="$home" sqlite3 -init /dev/null "$db" "$1" >/dev/null; }

now=$(date +%s)
DAY=86400
# A time N seconds from now, in ms.
at() { echo $(((now + $1) * 1000)); }
sql "CREATE TABLE messages (folder TEXT, session_file TEXT, agent_type TEXT, timestamp INTEGER,
	stop_reason TEXT, cost_total REAL, total_tokens INTEGER);"
row() { # folder session timestamp stop cost tokens
	local f=${1//\'/\'\'}
	sql "INSERT INTO messages VALUES ('$f', '$2', 'main', $3, '$4', $5, $6);"
}
# O'Brien: one request; its quote must survive the SQL.
row "-w-O'Brien" s1 "$(at -3600)" stop 1.5 100
# edge: one request just in the window (first point), one an hour in the
# future (past the last point: it clamps into the last).
row -w-edge s2 "$(at $((-7 * DAY + 600)))" stop 1 10
row -w-edge s2 "$(at 3600)" stop 2 10
# fail5: 1 failed of 20 is 5% (warn); fail4: 1 of 21 is under 5%.
for i in $(seq 1 19); do row -w-fail5 s3 "$(at -60)" stop 0.01 1; done
row -w-fail5 s3 "$(at -60)" error 0.01 1
for i in $(seq 1 20); do row -w-fail4 s4 "$(at -60)" stop 0.01 1; done
row -w-fail4 s4 "$(at -60)" error 0.01 1
# up50: $3 now against $2 the window before (+50%, warn); up49: $2.99 (+49.5%).
row -w-up50 s5 "$(at -60)" stop 3 1
row -w-up50 s5 "$(at $((-7 * DAY - 3600)))" stop 2 1
row -w-up49 s6 "$(at -60)" stop 2.99 1
row -w-up49 s6 "$(at $((-7 * DAY - 3600)))" stop 2 1
# gone: spend only in the window before (-100%).
row -w-gone s7 "$(at $((-7 * DAY - 3600)))" stop 4 1
# proj, under TMPDIR: omp named it from TMPDIR once ("-tmp-proj") and from
# /tmp once ("-tmp-" plus its physical path under /tmp's physical path).
case "$tdir_c" in "$tmp_root"/*) ;; *) fail "the temp folder $tdir_c is not under $tmp_root" ;; esac
rel=${tdir_c#"$tmp_root"/}
row -tmp-proj s8 "$(at -60)" stop 1 1
row "-tmp-$(printf '%s' "$rel" | tr '/' '-')-proj" s9 "$(at -60)" stop 2 1

# run NAME DB WINDOW DIR...: the provider's answer in $tmp/NAME.out.
run() {
	local name=$1 dbf=$2 window=$3
	shift 3
	jq -n -c --arg w "$window" '{ simul_layer: 1, dirs: $ARGS.positional, forge: [], options: { window: $w } }' --args "$@" \
		| env -i HOME="$home" TMPDIR="$tmp/alias" OMP_STATS_DB="$dbf" OMP_STATS_NO_SYNC=1 PATH=/usr/bin:/bin "$provider" >"$tmp/$name.out" 2>"$tmp/$name.err" \
		|| fail "$name: exit $?: $(cat "$tmp/$name.err")"
}
q() { jq -r "$2" "$tmp/$1.out"; }

# The describe call: the chip alone, without reading the index (none exists).
run describe "$tmp/none.db" 7d
[ "$(q describe '[.label, (.dirs == null), (.cols | length)] | join(" ")')" = "omp 7d true 8" ] || fail "describe: $(cat "$tmp/describe.out")"
ok "the describe call answers the chip alone, with no index to read"

# The window: 24h is hours, 30d days, anything else 7d.
for w in 24h:24:hour 30d:30:day bogus:7:day; do
	IFS=: read -r win n per <<<"$w"
	run "win-$win" "$db" "$win" "$home/w/O'Brien"
	want=$([ "$win" = bogus ] && echo 7d || echo "$win")
	got=$(q "win-$win" '[.label, (.dirs[] | .vals.spend | length), (.cols[] | select(.id == "spend") | .label)] | join(" ")')
	[ "$got" = "omp $want $n Spend per $per" ] || fail "window $win: $got"
done
ok "the window: 24h has 24 hourly points, 30d 30 daily ones, an unknown value falls back to 7d"

run main "$db" 7d "$home/w/O'Brien" "$home/w/edge" "$home/w/fail5" "$home/w/fail4" "$home/w/up50" "$home/w/up49" "$home/w/gone"
d() { q main ".dirs[\"$home/w/$1\"]$2"; }

[ "$(d "O'Brien" .vals.cost)" = 1.5 ] && [ "$(d "O'Brien" .vals.tokens)" = 100 ] || fail "O'Brien: $(cat "$tmp/main.out")"
ok "a folder with a single quote in its name gets its rows"

[ "$(d fail5 .tones.failed)" = warn ] || fail "fail5: $(d fail5 .tones)"
[ "$(d fail4 .tones.failed)" = null ] || fail "fail4: $(d fail4 .tones)"
ok "5% failed requests is warn; just under is not"

[ "$(d up50 .vals.change)" = 50 ] && [ "$(d up50 .tones.change)" = warn ] || fail "up50: $(d up50 '')"
[ "$(d up49 .tones.change)" = null ] || fail "up49: $(d up49 '')"
ok "a +50% change is warn; just under is not"

[ "$(d edge '.vals.spend | tostring')" = "[1,0,0,0,0,0,2]" ] || fail "edge: $(d edge .vals.spend)"
ok "points: the window's start is the first point; a time past its end counts in the last"

[ "$(d gone ' | [.vals.change, .vals.requests, .vals.cost] | tostring')" = "[-100,0,0]" ] || fail "gone: $(d gone '')"
ok "spend in the window before only stays, at -100%"

# The same folder by its TMPDIR alias and its physical path: each gets both
# names' rows, and the totals count them once.
run tmp "$db" 7d "$tmp/alias/proj" "$tdir_c/proj"
got=$(q tmp '([.dirs[] | .vals.cost] == [3, 3]) and .totals[0].value == "$3"')
[ "$got" = true ] || fail "tmp: $got: $(cat "$tmp/tmp.out")"
ok "a folder under TMPDIR gets the rows of its TMPDIR and /tmp names; the totals count them once"

# Only main agents' sessions are counted, and the totals are the window's.
mkdir -p "$home/w/sub"
row -w-sub s10 "$(at -60)" stop 1 1
sql "INSERT INTO messages VALUES ('-w-sub', 's11', 'task', $(at -60), 'stop', 1, 1);"
row -w-sub s12 "$(at $((-30 * DAY)))" stop 4 1
run sub "$db" 7d "$home/w/sub"
got=$(q sub '[.dirs[].vals.sessions, .totals[0].value, .totals[1].value] | map(tostring) | join(" ")')
[ "$got" = '1 $2 1' ] || fail "subagent sessions or old totals: $got"
ok "a subagent's session is not counted, and the totals leave out older rows"

mkdir "$home/w/unknown"
sql "INSERT INTO messages VALUES ('-w-unknown', 's13', 'main', $(at -60), NULL, 1, 1);"
printf '.headers on\n.mode column\n' >"$home/.sqliterc"
run unknown "$db" 7d "$home/w/unknown"
rm "$home/.sqliterc"
jq -e '.dirs[] | .vals.failed == 0 and (.title | contains("0 failed requests"))' "$tmp/unknown.out" >/dev/null ||
	fail "a missing stop reason or interactive SQLite settings broke the failure count"
ok "requests without a stop reason have no recorded failures, regardless of SQLite display settings"

# Without OMP_STATS_DB the index is where omp puts it: the profile's, or the
# XDG data folder's. The provider runs through a link, as from the layers folder.
mkdir -p "$home/.omp/profiles/work" "$tmp/xdg/omp/profiles/work" "$tmp/layers"
ln -s "$provider" "$tmp/layers/omp"
index() { # FILE COST
	HOME="$home" sqlite3 -init /dev/null "$1" "CREATE TABLE messages (folder TEXT, session_file TEXT, agent_type TEXT, timestamp INTEGER,
		stop_reason TEXT, cost_total REAL, total_tokens INTEGER);
		INSERT INTO messages VALUES ('-w-edge', 's', 'main', $(at -60), 'stop', $2, 1);" >/dev/null
}
index "$home/.omp/stats.db" 1
index "$home/.omp/profiles/work/stats.db" 9
index "$tmp/xdg/omp/profiles/work/stats.db" 7
cost() { # ENV...: the total cost the linked provider reads.
	printf '{"simul_layer":1,"dirs":["%s"]}' "$home/w/edge" \
		| env -i HOME="$home" OMP_STATS_NO_SYNC=1 PATH=/usr/bin:/bin "$@" "$tmp/layers/omp" | jq -r '.totals[0].value'
}
got="$(cost) $(cost OMP_PROFILE=work) $(cost OMP_PROFILE=work XDG_DATA_HOME="$tmp/xdg") $(cost OMP_PROFILE=work OMP_STATS_DB="$home/.omp/stats.db")"
[ "$got" = '$1 $9 $7 $1' ] || fail "index place: $got"
ok "the index of the omp profile and of the XDG data folder; OMP_STATS_DB comes first"
rm "$tmp/layers/omp" && cp "$provider" "$tmp/layers/omp"
got=$(cost)
[ "$got" = '$1' ] || fail "a copied provider: $got"
ok "a copy without Simul's tools reads the default index"

echo "all checks passed"
