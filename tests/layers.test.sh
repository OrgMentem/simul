#!/bin/bash
# Discovery reads one or two levels, stops at .git, and counts session files by name.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d /tmp/simul-layers-test.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"
root="$HOME/projects"
direct="$root/direct"
nested="$root/plugin set/project"
outside="$tmp/outside root/absolute project"
git init -q "$direct"
git -C "$direct" -c user.email=test@example.invalid -c user.name=Test commit -q --allow-empty -m fixture
git -C "$direct" worktree add -q --detach "$nested"
git -C "$direct" worktree add -q --detach "$outside"
mkdir -p "$direct/sub/.git" "$root/.hidden/skip/.git" "$root/bundle/.skip/.git" "$root/deep/container/skip/.git"
sessions="$tmp/custom sessions"
relative="$sessions/-projects-plugin set-project"
absolute="$sessions/--private-tmp-${tmp##*/}-home-projects-plugin set-project--"
external="$sessions/--private-tmp-${tmp##*/}-outside root-absolute project--"
default="$HOME/.omp/agent/sessions/-projects-direct"
mkdir -p "$relative/sub.jsonl" "$absolute" "$external" "$default"
touch "$relative/2026-11-21T01-00Z_a.jsonl" "$relative/2026-09-30T04-00Z_b.jsonl" \
	"$relative/undated.jsonl" "$relative/.hidden.jsonl" "$relative/2027-01-01T01-00Z_c.jsonl.lock" "$relative/sub.jsonl/ignored.jsonl" \
	"$absolute/2026-11-21T01-00Z_a.jsonl" "$absolute/2026-11-22T01-00Z_d.jsonl" \
	"$external/2026-10-30T01-00Z_e.jsonl" "$default/2026-12-01T01-00Z_ignore.jsonl"

# Duplicate roots must not duplicate repos or calls to git log. One discovered
# repo is also a card, so its discovery row reuses the card's commit time.
GIT_TRACE="$tmp/trace" sh tools/layers.sh 1 0 1 "$root:$root:${outside%/*}" "$sessions" "$direct" >"$tmp/out"
jq -e --arg direct "$direct" --arg nested "$nested" --arg outside "$outside" '
	(.repos | length) == 3 and (.git | keys) == [$direct] and
	(.git[$direct].t > 0) and (.git[$direct].t as $t |
		(.repos | sort_by(.c)) == [
			{n:"direct", c:$direct, t:$t, s:0},
			{n:"project", c:$nested, t:$t, s:4, l:"2026-11-22"},
			{n:"absolute project", c:$outside, t:$t, s:1, l:"2026-10-30"}])
' "$tmp/out" >/dev/null || { echo "FAIL unexpected discovery result: $(cat "$tmp/out")"; exit 1; }
logs=$(grep -c 'built-in: git log ' "$tmp/trace" || :)
[ "$logs" = 3 ] || { echo "FAIL expected one git log per repo, saw $logs calls"; exit 1; }
echo 'ok   repo discovery: depth, stop at .git, hidden paths, sessions and one log per repo'

# Drive the host's real scheduler with a clock and a recorder in place of processes.
cat >"$tmp/host.luau" <<'LUA'
local on, dirs = { git = true, forge = true }, { "/card one" }
local roots, configured = "/roots one", "/custom sessions"
local context_wanted, last = false, nil
local HOME = "/home/fixture"
local fixture = { enabled = false }
local tern = { kv = { get = function(key) assert(key == "sessions_dir"); return configured end } }
local Layers = {
	wanted = function() return on, dirs end,
	wants_git = function() return context_wanted end,
}
local Providers = { step = function() end, push_step = function() end }
local function layer_roots() return roots end
local function spawn_layers(args)
	assert(last == nil, "unexpected second layers call")
	last = args
end
LUA
sed -n -e '/^local function sessions_dir(/,/^end$/p' \
	-e '/^local LAYERS_S =/,/^local context_git =/p' \
	-e '/^local function layer_due(/,/^end$/p' \
	-e '/^local function run_layers(/,/^end$/p' host.luau >>"$tmp/host.luau"
cat >>"$tmp/host.luau" <<'LUA'
local function tick(now, expected)
	last = nil
	run_layers(now)
	local flags = if not last then nil elseif last[1] == "have" then "have" else table.concat(last, "", 1, 3)
	assert(flags == expected, `at {now}: expected {expected}, got {flags}`)
	if last and flags ~= "have" then
		assert(last[4] == (if on.repos then roots else ""))
		assert(last[5] == (if on.repos then configured or HOME .. "/.omp/agent/sessions" else ""))
		assert(#last == 5 + #dirs and last[6] == dirs[1])
	end
end
tick(0, "have")
tick(1, "110")
on.repos = true; tick(2, "101")
roots = "/roots two"; tick(3, "101")
configured = nil; tick(4, "101")
on.repos = nil; tick(5, "100")
tick(34); tick(35, "100")
on.repos = true; tick(36, "101")
tick(65); tick(66, "101")
on.git = nil; tick(67, "001")
on.repos = nil; tick(68)
tick(300); tick(301, "010")
dirs = { "/other card" }; tick(302, "010")
on.forge = nil; tick(303)
on.forge = true; tick(304, "010")
on.forge = nil; context_wanted = true; tick(305, "100")
LUA
luau "$tmp/host.luau"
echo 'ok   host passes the session directory and keeps the forge poll separate from git and repos'
