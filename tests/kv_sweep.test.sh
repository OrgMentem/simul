#!/bin/bash
# simul-4fe06fbba5c32d99: tools/kv-sweep.sh --stale-lists names both shapes of
# a closed roster's list, the legacy roster_v2:<pane> and the store pointer
# store_v1:roster_v2:<pane>, keeps an open pane's (roster_blocks panes or
# excess), and with --apply removes a removed pointer's slot files, except one
# a key left in kv.json still points at. A fixture kv.json in a temporary
# folder; synthetic keys only. Exits non-zero when a check fails.
set -u
cd "$(dirname "$0")/.." || exit 1

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT

failures=0
# check NAME CONDITION: the condition is shell text, evaluated here.
check() {
	if eval "$2"; then
		echo "ok   $1"
	else
		echo "FAIL $1"
		failures=$((failures + 1))
	fi
}

kv="$tmp/kv.json"
cat >"$kv" <<'EOF'
{
  "roster_blocks": { "panes": [1], "excess": [5] },
  "roster_v2:1": { "agents": [] },
  "roster_v2:2": { "agents": [] },
  "store_v1:roster_v2:1": { "file": "store-roster_v2%3a1-A.json", "rev": 4 },
  "store_v1:roster_v2:3": { "file": "store-roster_v2%3a3-B.json", "rev": 9 },
  "store_v1:roster_v2:5": { "file": "store-roster_v2%3a5-A.json", "rev": 2 },
  "store_v1:roster_winlist_v2:main": { "file": "store-roster_winlist_v2%3amain-A.json", "rev": 3 },
  "elsewhere": { "file": "store-roster_v2%3a3-A.json" }
}
EOF
for name in store-roster_v2%3a1-A.json store-roster_v2%3a3-A.json store-roster_v2%3a3-B.json \
	store-roster_v2%3a5-A.json store-roster_v2%3a6-A.json store-roster_winlist_v2%3amain-A.json; do
	echo '{}' >"$tmp/$name"
done

dry=$(bash tools/kv-sweep.sh --file "$kv" --stale-lists 2>&1)
check "dry run names the legacy key" 'printf "%s\n" "$dry" | grep -q "^roster_v2:2	"'
check "dry run names the store pointer" 'printf "%s\n" "$dry" | grep -q "^store_v1:roster_v2:3	"'
check "dry run lists the pointer's slot files" 'printf "%s\n" "$dry" | grep -q "^store-roster_v2%3a3-A.json	" && printf "%s\n" "$dry" | grep -q "^store-roster_v2%3a3-B.json	"'
check "dry run keeps the open and excess panes" '! printf "%s\n" "$dry" | grep -Eq "^(store_v1:)?roster_v2:[15]	|%3a[15]-"'
check "dry run leaves other keys" '! printf "%s\n" "$dry" | grep -Eq "^(store_v1:roster_winlist|elsewhere)"'
check "dry run changes nothing" '[ -f "$tmp/store-roster_v2%3a3-B.json" ] && jq -e "has(\"store_v1:roster_v2:3\")" "$kv" >/dev/null'

bash tools/kv-sweep.sh --file "$kv" --stale-lists --apply >"$tmp/out" 2>&1
rc=$?
check "apply exits 0" '[ "$rc" -eq 0 ]'
check "apply removes both stale keys" 'jq -e "(has(\"roster_v2:2\") or has(\"store_v1:roster_v2:3\")) | not" "$kv" >/dev/null'
check "apply keeps the open keys" 'jq -e "has(\"roster_v2:1\") and has(\"store_v1:roster_v2:1\") and has(\"store_v1:roster_v2:5\") and has(\"elsewhere\")" "$kv" >/dev/null'
check "apply removes the stale pointer's slot file" '[ ! -e "$tmp/store-roster_v2%3a3-B.json" ]'
check "apply keeps a slot file another key points at" '[ -f "$tmp/store-roster_v2%3a3-A.json" ] && grep -q "kept store-roster_v2%3a3-A.json" "$tmp/out"'
check "apply keeps the open panes' files and unnamed files" '[ -f "$tmp/store-roster_v2%3a1-A.json" ] && [ -f "$tmp/store-roster_v2%3a5-A.json" ] && [ -f "$tmp/store-roster_v2%3a6-A.json" ] && [ -f "$tmp/store-roster_winlist_v2%3amain-A.json" ]'

[ "$failures" -eq 0 ]
