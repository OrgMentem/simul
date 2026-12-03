#!/bin/bash
# Move folder through a real Simul window and real omp 19.4.1, without a model call.
# Isolates HOME, omp's profile, Simul's XDG config/state and move journals in
# /tmp/simul-move-e2e. Tern uses its own sandbox daemon, config, and window.
# Saves screenshots and evidence to /tmp/step5b-e2e, then stops the sandbox.
# Set SIMUL_E2E_REV to use a specific commit instead of HEAD.
# SIMUL_E2E_CASE may be all, roundtrip, disk, cli-failures, crash, marker,
# or live-probe (open the preview while Simul's own omp probe runs).
# Set SIMUL_E2E_ALLOW_BULB=1 to try the Edit spheres route if the card lacks the check.
set -euo pipefail
umask 077

repo=$(cd "$(dirname "$0")/.." && pwd -P)
owner_home=$HOME
tool=${TERN_SANDBOX:-$HOME/@dev/tern-plugins/tools/tern-sandbox}
opener=$HOME/.local/bin/open
tern=$HOME/.local/bin/tern
omp=$(command -v omp)
bun=$(command -v bun)
user=$(/usr/bin/id -un)
root=/private/tmp/simul-move-e2e
artifacts=/private/tmp/step5b-e2e
plugin=$root/plugin
name=move-e2e-$$
base=/tmp/tern-sandbox/simul/$name
home=$root/home
config=$root/config
state=$root/state
profile=$home/.omp/agent
source=$home/work/kiln
kv=$base/config/plugin-data/simul/kv.json
dest=$home/@alpha/kiln
worktree=$home/wt/kiln-wt
second=$home/work/other
link=$home/links/kiln
spheres=$config/simul/spheres.json
moves=$state/simul/moves
started=0
isolation_proven=0
live_attention=$owner_home/.local/state/simul/attention.json

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
case ${SIMUL_E2E_CASE:-all} in
	all|roundtrip|disk|cli-failures|crash|marker|live-probe) ;;
	*) fail 'SIMUL_E2E_CASE must be all, roundtrip, disk, cli-failures, crash, marker, or live-probe' ;;
esac
[ -x "$tool" ] && [ -x "$opener" ] && [ -x "$tern" ] && [ -x "$omp" ] && [ -x "$bun" ] || fail 'Missing sandbox, open wrapper, Tern, omp, or Bun'
[ -d /Applications/Tern.app ] || fail 'Missing Tern.app'
[ "$(realpath /tmp)" = /private/tmp ] || fail 'Unexpected /tmp path'
[ ! -e "$base" ] && [ ! -L "$base" ] || fail "Sandbox already exists: $base"
[ ! -L "$artifacts" ] || fail "Evidence folder is a symlink: $artifacts"
mkdir -p "$artifacts"
artifacts=$(mktemp -d "$artifacts/run.XXXXXX")
mkdir "$root" || fail "Test world already exists: $root"

snapshot() {
	python3 - "$owner_home" <<'PY'
import hashlib, json, os, pathlib, sys
home = pathlib.Path(sys.argv[1])
files = [home / '.config/simul/spheres.json', home / '.local/state/simul/attention.json']
result = {}
for file in files:
    try:
        with file.open('rb') as f:
            result[str(file)] = {'sha256': hashlib.sha256(f.read()).hexdigest(), 'mtime_ns': os.fstat(f.fileno()).st_mtime_ns}
    except FileNotFoundError:
        result[str(file)] = None
moves = home / '.local/state/simul/moves'
result[str(moves)] = sorted(os.listdir(moves)) if moves.is_dir() else None
print(json.dumps(result, indent=2))
PY
}

clean_env() {
	env -i HOME="$home" USER="$user" LOGNAME="$user" SHELL=/bin/zsh TMPDIR="$root/tmp" \
		PATH="$root/bin:$(dirname "$bun"):$(dirname "$tern"):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
		AGENT=1 XDG_CONFIG_HOME="$config" XDG_STATE_HOME="$state" XDG_CACHE_HOME="$root/cache" XDG_DATA_HOME="$root/data" \
		PI_CODING_AGENT_DIR="$profile" SIMUL_FEED_DIR="$root/feed" SIMUL_ROOTS="$home/work:$home/@alpha" \
		"$@"
}
t() { clean_env "$tool" --plugin "$plugin" "$name" "$@"; }
tclean() { clean_env TERN_CONFIG_DIR="$base/config" TERN_DAEMON_SOCKET="$base/config/daemon.sock" STENCIL_LOG_DIR="$base/logs" "$tern" "$@"; }
cli() { clean_env "$root/bin/bun" "$plugin/bin/simul" move "$@" --json; }

isolated_export() {
	local evidence=$1
	local dir=$state/simul
	jq -e --arg dir "$dir" \
		'{export_dir,lease_dir:.export_lease.dir} | select(.export_dir == $dir and .lease_dir == $dir)' \
		"$kv" >"$evidence" &&
		jq -e '.schema == 3' "$dir/attention.json" >/dev/null
}

cleanup() {
	local status=$?
	trap - EXIT
	set +e
	if [ -f "$root/held-probe-pid" ]; then : >"$root/release-probe"; fi
	if [ "$started" = 1 ]; then
		t text >"$artifacts/final.txt" 2>&1
		t ctl state >"$artifacts/final-window.json" 2>&1
		tclean inspect --json >"$artifacts/final-inspect.json" 2>&1
		t log >"$artifacts/final-plugin.log" 2>&1
		t shot "$artifacts/final.png" >/dev/null 2>&1
		if [ "$isolation_proven" = 1 ] && ! isolated_export "$artifacts/final-export-route.json"; then
			echo 'Sandbox export did not stay in the test state folder' >&2
			status=1
		fi
		for f in "$base/logs/tern.log" "$base/logs/tern-daemon.log" "$kv"; do
			[ ! -f "$f" ] || cp "$f" "$artifacts/"
		done
		if ! t stop >"$artifacts/stop.log" 2>&1; then
			t stop >>"$artifacts/stop.log" 2>&1 || { echo "Sandbox did not stop; keeping $root" >&2; status=1; }
		fi
	fi
	[ ! -f "$root/invocations" ] || cp "$root/invocations" "$artifacts/"
	[ ! -f "$state/simul/attention.json" ] || cp "$state/simul/attention.json" "$artifacts/isolated-attention.json"
	[ ! -d "$moves" ] || cp -R "$moves" "$artifacts/moves"
	snapshot >"$artifacts/real-after.json"
	# The live Simul refreshes attention.json during long runs. Keep its
	# snapshots for evidence, but check the sandbox's export route instead.
	if ! diff -u \
		<(jq --arg f "$live_attention" 'del(.[$f])' "$artifacts/real-before.json") \
		<(jq --arg f "$live_attention" 'del(.[$f])' "$artifacts/real-after.json") >"$artifacts/real.diff"; then
		echo "Real store snapshots differ: $artifacts/real.diff" >&2
		status=1
	fi
	if [ ! -e "$base" ]; then rm -rf "$root"; fi
	echo "Evidence: ${artifacts/#\/private/}"
	exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
snapshot >"$artifacts/real-before.json"
revision=$(/usr/bin/git -C "$repo" rev-parse --verify "${SIMUL_E2E_REV:-HEAD}^{commit}")
printf '%s\n' "$revision" >"$artifacts/revision.txt"
mkdir "$plugin"
env -i PATH=/usr/bin:/bin HOME="$home" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
	/usr/bin/git -C "$repo" archive "$revision" | /usr/bin/tar -x -C "$plugin"

mkdir -p "$source/docs" "$home/@alpha" "$(dirname "$worktree")" "$(dirname "$link")" "$second" \
	"$config/simul" "$moves" "$profile/sessions" "$home/.local/bin" "$home/.bun/bin" "$root/bin" "$root/tmp" "$root/feed"

# Tern panes start from the login environment, not the daemon environment.
# This sandbox-only plugin supplies the isolated paths to new and resumed panes.
mkdir "$root/guard"
cat >"$root/guard/plugin.toml" <<'EOF'
schema = 1
id = "move-e2e-guard"
name = "Move E2E isolation"
version = "0.0.0"
host = "host.luau"
EOF
cat >"$root/guard/host.luau" <<EOF
assert(tern.getenv("HOME") == "$home")
assert(tern.getenv("PI_CODING_AGENT_DIR") == "$profile")
assert(tern.getenv("XDG_CONFIG_HOME") == "$config")
assert(tern.getenv("XDG_STATE_HOME") == "$state")
assert(tern.getenv("SIMUL_FIXTURE") == nil and tern.getenv("OMP_PROFILE") == nil)
tern.on("spawn", function(spec)
    local env = table.clone(spec.env)
    env.HOME = "$home"
    env.ZDOTDIR = "$home"
    env.TMPDIR = "$root/tmp"
    env.PI_CODING_AGENT_DIR = "$profile"
    env.OMP_PROFILE = ""
    env.OMP_SKIP_SETUP = "1"
    env.XDG_CONFIG_HOME = "$config"
    env.XDG_STATE_HOME = "$state"
    env.XDG_CACHE_HOME = "$root/cache"
    env.XDG_DATA_HOME = "$root/data"
    env.SIMUL_FEED_DIR = "$root/feed"
    env.GIT_CONFIG_GLOBAL = "/dev/null"
    env.GIT_CONFIG_NOSYSTEM = "1"
    env.PATH = "$root/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    local args = { "-f", "$root/omp.sb", spec.program }
    for _, arg in spec.args do table.insert(args, arg) end
    return { program = "/usr/bin/sandbox-exec", args = args, cwd = spec.cwd, env = env }
end)
EOF

# tern-sandbox excludes HOME from its forwarding list. Give its documented
# clean open wrapper an explicit HOME, and pass every other store explicitly.
{
	echo '#!/bin/bash'
	echo 'set -euo pipefail'
	printf 'root=%q\nkv=%q\ntern=%q\n' "$root" "$kv" "$tern"
	cat <<'EOF'
mkdir -p "$(dirname "$kv")"
if [ ! -f "$kv" ]; then
    jq -n --arg sessions "$PI_CODING_AGENT_DIR/sessions" --arg out "$XDG_STATE_HOME/simul" --arg omp "$root/bin/omp" \
        '{sessions_dir:$sessions,export_dir:$out,omp_bin:$omp,sketchybar:"/usr/bin/true"}' >"$kv"
fi
"$tern" plugin link "$root/guard" >/dev/null
EOF
	printf 'exec env AGENT=1 %q --env %q --env %q --env %q "$@"\n' "$opener" "HOME=$home" "XDG_CACHE_HOME=$root/cache" "XDG_DATA_HOME=$root/data"
} >"$home/.local/bin/open"
chmod 700 "$home/.local/bin/open"

# Fail closed at the actual CLI boundary, not just in the calling shell.
# The real omp can write only in the test world. It cannot call a model.
cat >"$root/omp.sb" <<EOF
(version 1)
(allow default)
(deny network*)
(deny file-write*)
(allow file-write* (subpath "$root") (literal "/dev/null") (regex #"^/dev/ttys[0-9]+$"))
EOF
for command in bun omp; do
	{
		echo '#!/bin/bash'
		echo 'set -eu'
		printf 'root=%q\nhome=%q\nprofile=%q\nconfig=%q\nstate=%q\n' "$root" "$home" "$profile" "$config" "$state"
		cat <<'EOF'
[ "${HOME:-}" = "$home" ] && [ "${XDG_CONFIG_HOME:-}" = "$config" ] && [ "${XDG_STATE_HOME:-}" = "$state" ] &&
[ "${PI_CODING_AGENT_DIR:-}" = "$profile" ] && [ -z "${OMP_PROFILE:-}${SIMUL_FIXTURE:-}" ] || {
    printf 'bad env\t%s\tHOME=%s\tXDG_CONFIG_HOME=%s\tXDG_STATE_HOME=%s\tPI_CODING_AGENT_DIR=%s\tOMP_PROFILE=%s\tSIMUL_FIXTURE=%s\n' \
        "$0" "${HOME:-}" "${XDG_CONFIG_HOME:-}" "${XDG_STATE_HOME:-}" "${PI_CODING_AGENT_DIR:-}" "${OMP_PROFILE:+set}" "${SIMUL_FIXTURE:+set}" >>"$root/invocations"
    echo 'Move E2E: a real process did not receive the isolated stores' >&2
    exit 73
}
export TMPDIR=$root/tmp XDG_CACHE_HOME=$root/cache XDG_DATA_HOME=$root/data
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export SIMUL_MOVES_DIR=$state/simul/moves
EOF
		if [ "$command" = bun ]; then
			cat <<'EOF'
if [ "${2:-}" = move ]; then
    printf 'bun\t%s\t%s\t%s\t%s\t%s\n' "${3:-}" "$HOME" "$XDG_CONFIG_HOME" "$SIMUL_MOVES_DIR" "$PI_CODING_AGENT_DIR" >>"$root/invocations"
    # Include the standalone link and the independent repo in the search.
    export SIMUL_MOVE_SEARCH_ROOTS="$home/links:$home/work/other"
    export SIMUL_OMP_BIN=$root/bin/omp
    if [ "${3:-}" = apply ] && [ -f "$root/crash" ]; then
        SIMUL_MOVE_TEST_CRASH=$(cat "$root/crash")
        rm "$root/crash"
        export SIMUL_MOVE_TEST_CRASH
    fi
fi
EOF
			printf 'exec %q "$@"\n' "$bun"
		else
			printf 'printf "omp\\t%%s\\t%%s\\n" "${1:-}" "$PWD" >>"$root/invocations"\n'
			printf 'omp=%q\n' "$omp"
			cat <<'EOF'
# Pause only the genuine RPC child of this isolated test wrapper. Its
# registered probe ancestry remains intact during the Move scan.
if [ "${1:-}" = --mode ] && [ "${2:-}" = rpc ] && [ -f "$root/hold-probe" ]; then
    rm "$root/hold-probe"
    /usr/bin/sandbox-exec -f "$root/omp.sb" "$omp" "$@" <&0 &
    child=$!
    while kill -0 "$child" 2>/dev/null && [ "$SECONDS" -lt 4 ]; do
        case $(ps -ww -p "$child" -o command= 2>/dev/null) in
            "$omp "'--mode rpc --no-session'*)
                kill -STOP "$child"
                trap 'kill -CONT "$child" 2>/dev/null || true' EXIT
                printf '%s\n' "$child" >"$root/held-probe-pid"
                until [ -e "$root/release-probe" ] || [ ! -d "$root" ] || [ "$SECONDS" -ge 22 ]; do sleep 0.2; done
                kill -CONT "$child"
                trap - EXIT
                break
                ;;
        esac
        sleep 0.02
    done
    wait "$child"
    exit
fi
exec /usr/bin/sandbox-exec -f "$root/omp.sb" "$omp" "$@"
EOF
		fi
	} >"$root/bin/$command"
	chmod 700 "$root/bin/$command"
done
ln -s "$root/bin/bun" "$home/.bun/bin/bun"
[ "$(clean_env "$root/bin/omp" --version)" = omp/19.4.1 ] || fail 'This test needs omp 19.4.1'

g() { clean_env GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 /usr/bin/git "$@"; }
printf 'kiln transcript fixture\n' >"$source/docs/README.md"
g -C "$source" init -q
g -C "$source" add docs/README.md
g -C "$source" -c user.name='Move E2E' -c user.email=move-e2e@example.invalid commit -qm 'Create kiln'
g -C "$source" worktree add -qb kiln-test "$worktree"
g -C "$second" init -q
g -C "$second" -c user.name='Move E2E' -c user.email=move-e2e@example.invalid commit -qm 'Create other' --allow-empty
g -C "$second" remote add origin "$source"
ln -s ../work/kiln "$link"
printf 'export KILN_E2E=1\n' >"$source/.envrc"
# Duplicate roots make the hand placement non-redundant in both directions.
jq -n --arg src "$source" --arg to "$home/@alpha" --arg back "$home/work" --arg second "$second" \
	'{version:2, owner:"tools", spheres:[{name:"alpha-tie",projects_folder:$to},{name:"alpha",projects_folder:$to},{name:"work-tie",projects_folder:$back},{name:"work",projects_folder:$back}], placements:{($src):"alpha",($second):"work"}, editors:{simul:{seeded:1,"repos:work":true,("repo-in:" + $second):true}}}' >"$spheres"

until_for() {
	local end=$((SECONDS + $1))
	shift
	until "$@"; do
		[ "$SECONDS" -lt "$end" ] || return 1
		sleep 0.35
	done
}
wait_for() {
	local description=$1 timeout=$2
	shift 2
	until_for "$timeout" "$@" || fail "Timed out after ${timeout}s: $description"
}
visible() { t ctl tree "$1" 2>/dev/null | jq -e '.count > 0' >/dev/null; }
contains() { t text | grep -F "$1" >/dev/null; }
shot() { t text >"$artifacts/$1.txt"; t shot "$artifacts/$1.png" >/dev/null; }
dark() { t ctl state | jq -e '.theme == "dark" and .viewport == [1280,860]' >/dev/null; }
welcome() { t ctl state | jq -e '.account.phase == "welcome"' >/dev/null; }
not_welcome() { t ctl state | jq -e '.account.phase != "welcome"' >/dev/null; }
boot() {
	started=1
	t start
	tclean plugin list >"$artifacts/plugins.txt"
	grep -E '^move-e2e-guard .* ready$' "$artifacts/plugins.txt" >/dev/null || fail 'The sandbox isolation guard did not load'
	t size 1280 860
	t theme dark
	wait_for 'wide dark window' 8 dark
	if welcome; then
		t key escape
		if welcome; then t ctl click 807 85 >/dev/null; fi
		wait_for 'Stencil welcome closed without sign-in' 5 not_welcome
	fi
	if visible '.ar-tour-top .ar-btn'; then t click '.ar-tour-top .ar-btn'; fi
	roster=$(t ctl state | jq -er '.focused.id')
}

boot
shot 01-startup
printf '%s\n' 'Sandbox is ready.'

start_agent() {
	local dir=$1
	shift
	tclean new tab --cwd "$dir" --keep-open -- "$root/bin/omp" --no-tools --no-skills --no-rules --no-context-files --offline --no-title "$@"
}
pane_ready() {
	t ctl state | jq -e --argjson id "$1" '.focused.id == $id and .focused.prompt and (.focused.exited == null)' >/dev/null
}
session_link() {
	tclean inspect --json | jq -er --argjson pane "$agent" --arg root "$profile/sessions/" \
		'.panes[]|select(.pane == $pane and .exited == null)|.omp_session_file|select(type == "string" and startswith($root))' >"$root/session-path" &&
		test -s "$(cat "$root/session-path")"
}
# An untouched omp defers writing its session until the first assistant turn.
# Seed one session with a transcript line, then let the real agent reopen and
# rename it. This provides a durable transcript without sending any prompt.
sid=$(uuidgen | tr '[:upper:]' '[:lower:]')
stamp=$(date -u +%Y-%m-%dT%H:%M:%S.000Z)
seed_dir=$profile/sessions/-work-kiln-docs
mkdir "$seed_dir"
seed=$seed_dir/${stamp//:/-}_$sid.jsonl
jq -cn --arg id "$sid" --arg cwd "$source/docs" --arg ts "$stamp" '
    {type:"session",version:3,id:$id,cwd:$cwd,timestamp:$ts},
    {type:"message",id:"e2e00001",parentId:null,timestamp:$ts,message:{role:"user",content:[{type:"text",text:"Kiln transcript fixture"}],timestamp:1}}
' >"$seed"
agent=$(start_agent "$source/docs" --resume "$seed")
echo "$agent" >"$artifacts/agent-pane.txt"
wait_for 'omp launch in the isolated profile' 6 grep -F $'omp\t--no-tools\t'"$source/docs" "$root/invocations"
tclean inspect --json >"$artifacts/02-agent.json"
tclean focus "$agent"
wait_for 'omp composer' 10 pane_ready "$agent"
wait_for 'omp setup skipped' 12 contains 'no-model'
tclean capture "$agent" --surfaces >"$artifacts/02-agent-capture.txt"
tclean send "$agent" paste '/rename Kiln move E2E'
tclean send "$agent" keys enter
wait_for 'omp records /rename' 8 contains 'Kiln move E2E'
wait_for 'omp links the seeded transcript' 5 session_link
session=$(cat "$root/session-path")
[ "$session" = "$seed" ] || fail "omp forked the original session: $session"
cp "$session" "$artifacts/02-transcript.jsonl"
tclean inspect --json >"$artifacts/02-agent-named.json"
tclean capture "$agent" --surfaces >"$artifacts/02-agent-named.txt"
find "$profile" -type f | sort >"$artifacts/02-profile-files.txt"
tclean focus "$roster"
shot 02-agent
wait_for 'Simul export and lease under isolated XDG_STATE_HOME' 8 isolated_export "$artifacts/02-export-route.json"
isolation_proven=1
cp "$state/simul/attention.json" "$artifacts/02-isolated-attention.json"
tclean process "$agent" --json >"$artifacts/02-agent-process.json"

open_page() {
	tclean focus "$roster"
	if visible '.ar-pg'; then t key escape; fi
	t key 2
	wait_for 'project cards' 10 visible '.ar-pbox .ar-pname'
	t ctl tree '.ar-pbox .ar-pname' >"$artifacts/project-cards.json"
	local x y
	read -r x y < <(jq -r '.nodes[] | select(.text == "kiln") | .rect | "\(.[0] + .[2] / 2 | floor) \(.[1] + .[3] / 2 | floor)"' "$artifacts/project-cards.json") || fail 'Could not locate the kiln project card'
	t ctl click "$x" "$y" >/dev/null
	wait_for 'kiln project page' 8 visible '.ar-pg'
}

primary='.is-move-folder .ar-sheet-f .is-primary:not(.is-off)'
probes_idle() {
	jq -e '(.probe_requests // {} | length) == 0 and
		([.probes_v1.projects[]?.busy] | all(. != true))' "$kv" >/dev/null 2>&1
}

active_omp_probe() {
	local pid command
	[ -s "$root/held-probe-pid" ] || return 1
	pid=$(cat "$root/held-probe-pid")
	command=$(ps -ww -p "$pid" -o command= 2>/dev/null) || return 1
	case $command in
		"$omp "'--mode rpc --no-session'*) printf '%s %s\n' "$pid" "$command" ;;
		*) return 1 ;;
	esac
}

start_probe_for_preview() {
	local x y
	read -r x y < <(t ctl tree '.ar-pg-main .ar-btn' |
		jq -er '.nodes[] | select(.text == "Probe") | .rect | "\(.[0] + .[2] / 2 | floor) \(.[1] + .[3] / 2 | floor)"') ||
		fail 'Could not locate the Probe button'
	: >"$root/hold-probe"
	t ctl click "$x" "$y" >/dev/null
	wait_for 'real omp project probe is active' 6 active_omp_probe
}

show_preview() {
	local label=$1 sphere=$2
	if ! until_for 4 contains "Its folder is outside the projects folder of $sphere"; then
		shot "$label-no-direct-check"
		[ "${SIMUL_E2E_ALLOW_BULB:-0}" = 1 ] || fail "The project's card does not offer Move folder for $sphere"
		t key escape
		wait_for 'Edit spheres button' 6 visible '.sph-toggle'
		t click '.sph-toggle'
		wait_for 'Edit spheres board' 6 visible '.sph-board'
		if visible '.sph-tour-card .ar-tour-top button'; then t click '.sph-tour-card .ar-tour-top button'; fi
		wait_for 'Move folder bulb on the placed repository' 8 visible '.ar-mv-bulb'
		shot "$label-bulb"
		t ctl tree '.ar-mv-bulb' >"$artifacts/$label-bulbs.json"
		local x y
		while read -r x y; do
			t ctl click "$x" "$y" >/dev/null
			for _ in 1 2 3; do
				visible '.ar-pg' && break
				sleep 0.3
			done
			visible '.ar-pg' && break
		done < <(jq -r '.nodes[].rect | "\(.[0] + .[2] / 2 | floor) \(.[1] + .[3] / 2 | floor)"' "$artifacts/$label-bulbs.json")
	fi
	wait_for "$sphere move check" 10 contains "Its folder is outside the projects folder of $sphere"
	# The page and the last move can start omp probes at the root and docs.
	# Do not include those short-lived processes in the preview's pane scan.
	wait_for 'the project probe queue is idle' 32 probes_idle
	shot "$label-check"
	local prior
	prior=$(jq -r '.folder_move_request_v1.token // ""' "$kv")
	local point x y
	move_button() {
		t ctl tree '.ar-mv-check .ar-btn' >"$artifacts/$label-buttons.json" &&
			point=$(jq -er '.nodes[] | select((.text // "") | startswith("Move folder to ")) | .rect | "\(.[0] + .[2] / 2 | floor) \(.[1] + .[3] / 2 | floor)"' "$artifacts/$label-buttons.json")
	}
	wait_for 'enabled Move folder button' 8 move_button
	read -r x y <<<"$point"
	if [ "${SIMUL_E2E_CASE:-all}" = live-probe ]; then
		start_probe_for_preview >"$artifacts/$label-active-probe.txt"
	fi
	t ctl click "$x" "$y" >"$artifacts/$label-click.json"
	move_requested() {
		jq -e --arg prior "$prior" \
			'.folder_move_request_v1 | .op == "open" and .token != $prior' "$kv" >/dev/null 2>&1
	}
	wait_for 'Move folder published a new open request after one click' 8 move_requested
	wait_for 'move sheet' 8 visible '.ar-mv-body'
	if [ "${SIMUL_E2E_CASE:-all}" = live-probe ]; then
		probe_gates_preview() {
			jq -e '.folder_moves_v1.sheet | .probe_deadline > 0 and .error == null and .plan == null' \
				"$kv" >/dev/null 2>&1
		}
		wait_for 'the sheet waits for the registered probe' 9 probe_gates_preview
		active_omp_probe >"$artifacts/$label-probe-during-preview.txt" || fail 'The probe exited before Simul checked it'
		shot "$label-waiting-for-probe"
		: >"$root/release-probe"
	fi
	wait_for 'confirmable plan with one idle agent' 15 visible "$primary"
	grep -Fx "$(printf 'bun\tplan\t%s\t%s\t%s\t%s' "$home" "$config" "$moves" "$profile")" "$root/invocations" >/dev/null ||
		fail 'The UI planner did not use the isolated move helper'
	shot "$label-preview"
	for text in 'Stop 1 agent and move folder?' 'Simul changes' 'omp sessions and history' 'spheres.json' 'worktree' 'git remote' 'links/kiln' 'Left for you'; do
		grep -F "$text" "$artifacts/$label-preview.txt" >/dev/null || fail "Move preview does not show: $text"
	done
}

agent_here() {
	local cwd=$1
	tclean inspect --json | jq -er --arg cwd "$cwd" --arg sid "$sid" '
	    [.panes[] | select(.exited == null and .working == false and
	      ((.cwd // "")|sub("^/tmp/";"/private/tmp/")) == $cwd and
	      ((.omp_session_file // "")|endswith("_" + $sid + ".jsonl")))]
	    | select(length == 1) | .[0]
	' >"$root/current-agent.json"
}

journal() {
	local from=$1 to=$2 outcome=$3 f
	for f in "$moves"/*.json; do
		[ -f "$f" ] || continue
		if jq -e --arg from "$from" --arg to "$to" --arg outcome "$outcome" \
			'.from == $from and .to == $to and .outcome == $outcome and
			 ($outcome != "success" or ((.done|length) + (.failed|length) == (.steps|length) + 1))' "$f" >/dev/null; then
			printf '%s\n' "$f"
			return
		fi
	done
	return 1
}

verify_disk() {
	local label=$1 from=$2 to=$3 sphere=$4 journal_file=$5 next
	[ -d "$to/docs" ] && [ ! -e "$from" ] && [ ! -L "$from" ] || fail 'The folder did not move'
	next=$(find "$profile/sessions" -name "*_$sid.jsonl")
	[ -f "$next" ] && [ "$next" != "$session" ] && [ ! -e "$session" ] || fail 'The session file did not move'
	jq -es --arg sid "$sid" --arg cwd "$to/docs" --slurpfile before "$artifacts/02-transcript.jsonl" '
	    any(.[]; .type == "session" and .id == $sid and .cwd == $cwd) and
	    ([.[] | select(.type == "message")] == [$before[] | select(.type == "message")])
	' "$next" >/dev/null || fail 'The moved header or transcript differs'
	printf '%s\n' "$next" >"$artifacts/$label-session-path.txt"
	cp "$next" "$artifacts/$label-transcript.jsonl"
	session=$next
	g -C "$to" worktree list --porcelain >"$artifacts/$label-worktrees.txt"
	g -C "$worktree" worktree list --porcelain >"$artifacts/$label-linked-worktrees.txt"
	cmp "$artifacts/$label-worktrees.txt" "$artifacts/$label-linked-worktrees.txt" || fail 'Git worktree lists differ'
	grep -Fx "worktree $to" "$artifacts/$label-worktrees.txt" >/dev/null || fail 'Git does not list the moved checkout'
	grep -Fx "worktree $worktree" "$artifacts/$label-worktrees.txt" >/dev/null || fail 'Git does not list the linked checkout'
	grep -Fx "gitdir: $to/.git/worktrees/kiln-wt" "$worktree/.git" >"$artifacts/$label-worktree-gitfile.txt" || fail 'Git worktree pointer differs'
	local raw=..${to#"$home"}
	[ "$(readlink "$link")" = "$raw" ] && [ "$(realpath "$link")" = "$to" ] || fail 'The relative symlink differs'
	readlink "$link" >"$artifacts/$label-link.txt"
	g -C "$second" remote get-url origin >"$artifacts/$label-remote.txt"
	[ "$(cat "$artifacts/$label-remote.txt")" = "$to" ] || fail 'The other repo remote differs'
	jq -e --arg from "$from" --arg to "$to" --arg sphere "$sphere" \
		'.placements[$to] == $sphere and (.placements|has($from)|not)' "$spheres" >/dev/null || fail 'The moved hand placement differs'
	cp "$spheres" "$artifacts/$label-spheres.json"
	jq -e --arg to "$to" --arg wt "$worktree" --arg repo "$second" --arg link "$link" '
	  .outcome == "success" and .moved and .to == $to and (.failed | length) == 0 and
	  (.done - ["omp","spheres",("wt:" + $wt),("link:" + $link),("remote:" + $repo + ":origin:fetch")] | length) == 0 and
	  (.done|length) == 5
	' "$journal_file" >/dev/null || fail 'The move journal did not record every change'
	cp "$journal_file" "$artifacts/$label-journal.json"
	printf '%s: move %s; session %s; folder %s\n' "$label" "$(jq -r .exec_id "$journal_file")" "$sid" "$to"
}

verify_pane() {
	local label=$1 cwd=$2
	wait_for "original omp session idle at $cwd" 12 agent_here "$cwd"
	cp "$root/current-agent.json" "$artifacts/$label-agent.json"
	agent=$(jq -er .pane "$root/current-agent.json")
	[ "$(jq -er .omp_session_file "$root/current-agent.json")" = "$session" ] || fail 'The resumed pane linked a different transcript'
	tclean process "$agent" --json >"$artifacts/$label-process.json"
	jq -e --arg cwd "$cwd" '((.foreground.cwd // "")|sub("^/tmp/";"/private/tmp/")) == $cwd' "$artifacts/$label-process.json" >/dev/null ||
		fail 'The foreground process did not resume in the correct subfolder'
}

passing_folder_check() {
	t text | grep -E '(^Show [0-9]+ passing$|^Its folder is in the projects folder of )' >/dev/null
}

check_after() {
	local label=$1 to=$2
	wait_for 'project checks after the move' 10 contains 'Allow .envrc again: direnv allow'
	wait_for 'the resolved path shows a passing folder check' 10 passing_folder_check
	t ctl tree '.ar-pg-side .ar-pg-sn' >"$artifacts/$label-folders.json"
	jq -e --arg to "$to" 'any(.. | objects; ((.text? // "")|sub("^/tmp/";"/private/tmp/")) as $path | $path == $to or $path == ($to + "/docs"))' "$artifacts/$label-folders.json" >/dev/null ||
		fail 'The Folders card does not name the new path'
	shot "$label-after"
	if grep -E 'did not change|Simul could not restore|could not verify the folder move' "$artifacts/$label-after.txt"; then
		fail 'The page reports a failed change'
	fi
}

move_ui() {
	local label=$1 from=$2 to=$3 sphere=$4 j
	show_preview "$label" "$sphere"
	t click "$primary"
	wait_for 'confirmed move journal' 28 journal "$from" "$to" success >/dev/null
	j=$(journal "$from" "$to" success)
	verify_disk "$label" "$from" "$to" "$sphere" "$j"
	verify_pane "$label" "$to/docs"
	check_after "$label" "$to"
}

place() {
	jq --arg at "$1" --arg sphere "$2" '.placements[$at]=$sphere' "$spheres" >"$root/placement"
	mv "$root/placement" "$spheres"
}

plan_cli() {
	local from=$1 to=$2 sphere=$3 file=$4
	jq -n --arg second "$second" '[$second]' >"$root/known-projects.json"
	cli plan --from "$from" --to "$to" --sphere "$sphere" --projects-folder "${to%/*}" --projects "$root/known-projects.json" >"$file"
	jq -e --arg profile "$profile" --arg spheres "$spheres" '
	    .omp_profile == $profile and .refuse == null and
	    any(.changes[]; .kind == "spheres_file" and .file == $spheres)
	' "$file" >/dev/null || fail 'The isolated CLI plan differs'
}

# Optional independent checks keep the disk and crash evidence available
# when a UI regression stops the default end-to-end sequence.
if [ "${SIMUL_E2E_CASE:-all}" = disk ]; then
	tclean close "$agent"
	for direction in outbound return; do
		case $direction in
			outbound) from=$source; to=$dest; sphere=alpha ;;
			return) from=$dest; to=$source; sphere=work; place "$from" "$sphere" ;;
		esac
		execution=$(uuidgen | tr '[:upper:]' '[:lower:]')
		plan_cli "$from" "$to" "$sphere" "$artifacts/cli-$direction-plan.json"
		cli apply --exec-id "$execution" --plan "$artifacts/cli-$direction-plan.json" --sphere "$sphere" \
			--projects-folder "${to%/*}" >"$artifacts/cli-$direction-apply.json"
		verify_disk "cli-$direction" "$from" "$to" "$sphere" "$moves/$execution.json"
		agent=$(start_agent "$to/docs" --resume "$session")
		verify_pane "cli-$direction" "$to/docs"
		tclean focus "$agent"
		shot "cli-$direction-resumed"
		tclean close "$agent"
	done
	exit 0
fi

if [ "${SIMUL_E2E_CASE:-all}" = live-probe ]; then
	open_page
	move_ui 07-live-probe "$source" "$dest" alpha
	exit 0
fi

if [ "${SIMUL_E2E_CASE:-all}" = all ] || [ "${SIMUL_E2E_CASE:-all}" = roundtrip ]; then
	open_page
	move_ui 03-outbound "$source" "$dest" alpha
	place "$dest" work
	open_page
	move_ui 04-return "$dest" "$source" work
	[ "$(jq -er .exec_id "$artifacts/03-outbound-journal.json")" != "$(jq -er .exec_id "$artifacts/04-return-journal.json")" ] ||
		fail 'The return reused the outbound execution ID'
	if [ "${SIMUL_E2E_CASE:-all}" = roundtrip ]; then exit 0; fi
fi

place "$source" alpha
plan_cli "$source" "$dest" alpha "$artifacts/failure-plan.json"
marker=$profile/sessions/.project-move-incomplete.json

if [ "${SIMUL_E2E_CASE:-all}" = cli-failures ]; then
	tclean close "$agent"
	execution=$(uuidgen | tr '[:upper:]' '[:lower:]')
	printf '%s\n' after:enroll >"$root/crash"
	set +e
	cli apply --exec-id "$execution" --plan "$artifacts/failure-plan.json" --sphere alpha \
		--projects-folder "$home/@alpha" >"$artifacts/cli-crashed-apply.json"
	code=$?
	set -e
	[ "$code" = 137 ] || fail "The worker did not die after enrollment: $code"
	cli status --exec-id "$execution" >"$artifacts/cli-crashed-status.json"
	jq -e '.live == false and .journal == null and .launch.pid > 0' "$artifacts/cli-crashed-status.json" >/dev/null
	cli seal --exec-id "$execution" >"$artifacts/cli-crashed-seal.json"
	jq -e '.journal.outcome == "refused" and .journal.refused == "never_launched"' "$artifacts/cli-crashed-seal.json" >/dev/null
	printf '{}\n' >"$marker"
	execution=$(uuidgen | tr '[:upper:]' '[:lower:]')
	cli apply --exec-id "$execution" --plan "$artifacts/failure-plan.json" --sphere alpha \
		--projects-folder "$home/@alpha" >"$artifacts/cli-marker.json"
	[ -d "$source" ] && [ ! -e "$dest" ] && [ -f "$marker" ] || fail 'The incomplete marker changed the test world'
	jq -e --arg marker "$marker" '.outcome == "unknown" and .marker == $marker and (.done|length) == 0' \
		"$artifacts/cli-marker.json" >/dev/null || fail 'The CLI did not treat the omp sessions marker as unknown'
	exit 0
fi

# Stop the old host before copying Tern state. Otherwise it can finish recovery
# after the copy, leaving new journals beside a workspace without its resumed pane.
# The sandbox tool deletes the instance on stop, so save the state separately.
restart_sandbox() {
	local execution=$1 restart=$root/restart
	local daemon="tern daemon --socket $base/config/daemon.sock"
	local window="tern --control $base/control.sock"
	# These are the same instance-scoped process matches as tern-sandbox stop.
	/usr/bin/pkill -TERM -f "$daemon" || true
	tclean ctl --control "$base/control.sock" quit >/dev/null 2>&1 || true
	old_instance_stopped() {
		local pattern pending=0
		for pattern in "$window" "$daemon"; do
			if /usr/bin/pgrep -f "$pattern" >/dev/null; then
				/usr/bin/pkill -TERM -f "$pattern" || true
				pending=1
			fi
		done
		[ "$pending" = 0 ]
	}
	wait_for 'old sandbox window and daemon stopped' 12 old_instance_stopped
	[ ! -e "$moves/$execution.json" ] || fail 'The old host sealed the worker before the restart'
	mkdir "$restart"
	cp "$kv" "$artifacts/05-before-restart-kv.json"
	for f in "$base/logs/tern.log" "$base/logs/tern-daemon.log"; do
		[ ! -f "$f" ] || cp "$f" "$artifacts/05-before-restart-${f##*/}"
	done
	rsync -a --exclude '*.sock' --exclude logs --exclude shots --exclude awake --exclude window.log "$base/" "$restart/"
	t stop
	started=0
	mkdir -p "$base/logs" "$base/shots"
	rsync -a "$restart/" "$base/"
	started=1
	clean_env TERN_CONFIG_DIR="$base/config" TERN_DAEMON_SOCKET="$base/config/daemon.sock" STENCIL_LOG_DIR="$base/logs" \
		"$home/.local/bin/open" -g -n -a /Applications/Tern.app --stdout "$base/window.log" --stderr "$base/window.log" \
		--env "TERN_CONFIG_DIR=$base/config" --env "TERN_DAEMON_SOCKET=$base/config/daemon.sock" --env "STENCIL_LOG_DIR=$base/logs" \
		--env "PATH=$root/bin:$(dirname "$bun"):/opt/homebrew/bin:/usr/bin:/bin" --env "PI_CODING_AGENT_DIR=$profile" \
		--env "SIMUL_FEED_DIR=$root/feed" --env "XDG_CONFIG_HOME=$config" --env "XDG_STATE_HOME=$state" \
		--args --control "$base/control.sock" --out "$base/shots" --dir "$base"
	sandbox_ready() { t ctl state >/dev/null 2>&1; }
	wait_for 'restored sandbox window' 12 sandbox_ready
	boot
}

enrolled() {
	local id
	id=$(jq -er '.folder_moves_v1.active | select(.phase == "moving") | .id' "$kv") || return 1
	[ -s "$moves/$id.launch" ] || return 1
	printf '%s\n' "$id" >"$root/crashed-execution"
}

mv_count() { awk -F '\t' '$1 == "omp" && $2 == "mv" { n++ } END { print n+0 }' "$root/invocations"; }
move_idle() { jq -e '.folder_moves_v1.active == null' "$kv" >/dev/null 2>&1; }
sheet_closed() { jq -e '.folder_moves_v1.sheet == null' "$kv" >/dev/null 2>&1; }

if [ "${SIMUL_E2E_CASE:-all}" != marker ]; then
	open_page
	show_preview 05-crash alpha
	before=$(mv_count)
	inode=$(stat -f '%d:%i' "$source")
	printf '%s\n' after:enroll >"$root/crash"
	t click "$primary"
	wait_for 'CLI worker enrolled before omp mv' 20 enrolled
	execution=$(cat "$root/crashed-execution")
	[ ! -e "$moves/$execution.json" ] || fail 'The worker passed the enrollment crash point'
	[ -d "$source" ] && [ ! -e "$dest" ] || fail 'The enrollment crash changed the folders'
	cp "$moves/$execution.launch" "$artifacts/05-crashed-launch.json"
	if [ -s "$moves/$execution.panes" ]; then
		cp "$moves/$execution.panes" "$artifacts/05-before-restart.panes"
	fi
	restart_sandbox "$execution"
	sealed() { jq -e '.outcome == "refused" and .refused == "never_launched"' "$moves/$execution.json" >/dev/null 2>&1; }
	# A cold daemon waits for the old primary lease (30 s), election (4 s),
	# a discovery retry (12 s), and the absent worker's seal grace (5 s).
	wait_for 'Simul seals the dead worker' 55 sealed
	wait_for 'Simul finishes reconciling the dead worker' 18 move_idle
	[ "$(mv_count)" = "$before" ] && [ "$(stat -f '%d:%i' "$source")" = "$inode" ] && [ ! -e "$dest" ] ||
		fail 'Recovery called omp mv or changed the folders'
	cp "$moves/$execution.json" "$artifacts/05-sealed-journal.json"
	jq -e '.host_primary_v1' "$kv" >"$artifacts/05-recovered-host.json"
	verify_pane 05-crash "$source/docs"
	shot 05-recovered
	# A refused move opens a fresh sheet. Dismiss it before testing the marker.
	if ! sheet_closed; then
		wait_for 'fresh sheet after the abort' 10 visible '.is-move-folder'
		shot 05-abort-sheet
		t key escape
		wait_for 'abort sheet dismissed' 10 sheet_closed
	fi
	printf '05-recovery: sealed %s and recovered session %s at the source\n' "$execution" "$sid"
	if [ "${SIMUL_E2E_CASE:-all}" = crash ]; then exit 0; fi
fi

open_page
show_preview 06-marker alpha
printf '{}\n' >"$marker"
before=$(mv_count)
shasum -a 256 "$worktree/.git" "$second/.git/config" "$spheres" >"$artifacts/06-repairs-before.txt"
readlink "$link" >"$artifacts/06-link-before.txt"
t click "$primary"
wait_for 'unknown-outcome journal' 22 journal "$source" "$dest" unknown >/dev/null
wait_for 'unknown-outcome check' 8 contains 'Simul could not verify the folder move'
shot 06-unknown
grep -F '~/work/kiln → ~/@alpha/kiln' "$artifacts/06-unknown.txt" >/dev/null &&
	grep -F 'sessions/.project-move-incomplete.json' "$artifacts/06-unknown.txt" >/dev/null ||
	fail 'The unknown check does not show both paths and the omp marker'
j=$(journal "$source" "$dest" unknown)
jq -e --arg marker "$marker" '.marker == $marker and (.done|length) == 0 and .moved == false' "$j" >/dev/null ||
	fail 'The unknown journal does not name the real marker'
cp "$j" "$artifacts/06-marker-journal.json"
[ "$(mv_count)" = "$before" ] && [ -d "$source" ] && [ ! -e "$dest" ] && [ -f "$marker" ] ||
	fail 'Simul acted on a move after detecting an incomplete omp marker'
shasum -a 256 "$worktree/.git" "$second/.git/config" "$spheres" >"$artifacts/06-repairs-after.txt"
readlink "$link" >"$artifacts/06-link-after.txt"
cmp "$artifacts/06-repairs-before.txt" "$artifacts/06-repairs-after.txt" &&
	cmp "$artifacts/06-link-before.txt" "$artifacts/06-link-after.txt" || fail 'The unknown outcome changed a repair target'
if agent_here "$source/docs"; then fail 'Simul resumed omp after an unknown move outcome'; fi
printf '06-marker: move %s reports an unknown outcome and leaves the folder at the source\n' "$(jq -er .exec_id "$j")"
