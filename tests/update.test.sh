#!/bin/bash
# Runs tools/update.sh on local Git repositories: a bare repository stands in
# for the public one (SIMUL_UPDATE_REMOTE and each clone's origin), a stub
# `tern` records installs, and a temporary omp folder holds the feed link.
# No network. Covers the install kinds (a copy with its release clone, a
# linked release clone, a tern-release folder, a linked checkout of another
# branch, a Git URL install, a copy without its clone), a newer version, the
# same version, no answer, a failed pull and a wrong plugin ID.
set -u
cd "$(dirname "$0")/.." || exit 1
script=$PWD/tools/update.sh
tmp=$(mktemp -d) || exit 1
tmp=$(cd -P "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
failures=0
check() { # name, then a command that must succeed
	local name=$1
	shift
	if "$@"; then echo "ok   $name"; else echo "FAIL $name"; failures=$((failures + 1)); fi
}
has() { printf '%s\n' "$1" | grep -qx -- "$2"; }
field() { sed -n "s/^$2=//p" "$1"; }

export GIT_CONFIG_GLOBAL=$tmp/gitconfig GIT_CONFIG_NOSYSTEM=1 HOME=$tmp/home
mkdir -p "$HOME"
git config --global user.name test && git config --global user.email test@example.invalid
git config --global init.defaultBranch main
q() { git "$@" >/dev/null 2>&1; }

remote=$tmp/remote.git
q init --bare "$remote"
src=$tmp/src
q init "$src"
q -C "$src" checkout -b release
mkdir -p "$src/omp" "$src/tools"
publish() { # version [id] [feed text] [block id]
	printf 'schema = 1\nid = "%s"\nname = "Simul"\nversion = "%s"\n' "${2:-simul}" "$1" >"$src/plugin.toml"
	[ -z "${4:-}" ] || printf '\n[[blocks]]\nid = "%s"\n' "$4" >>"$src/plugin.toml"
	[ -z "${3:-}" ] || printf '%s\n' "$3" >"$src/omp/simul-feed.ts"
	q -C "$src" add -A && q -C "$src" commit -m "v$1" && q -C "$src" tag "v$1" &&
		q -C "$src" push -q "$remote" release "v$1"
}
printf 'feed 1\n' >"$src/omp/simul-feed.ts"
publish 1.2.3
q -C "$src" checkout -b main && q -C "$src" push -q "$remote" main && q -C "$src" checkout release

# The stub tern: `plugin dir`, `plugin install DIR --force` (recorded),
# `plugin reload` (loads STUB_LINK's version) and `plugin list`, which shows
# the loaded version, failed when it is STUB_BROKEN.
plugins=$tmp/plugins
mkdir -p "$plugins"
cli=$tmp/tern
cat >"$cli" <<EOF
#!/bin/sh
case "\$1 \$2" in
	"plugin dir") echo "$plugins" ;;
	"plugin install") printf '%s %s %s %s\n' "\$4" "\$(sed -n 's/^version = //p' "\$3/plugin.toml")" "\$(test -e "\$3/stray.txt" && echo stray || echo clean)" "\$(test -e "\$3/.git" && echo git || echo nogit)" >>"$tmp/installs"; [ "\${STUB_FAIL:-}" = 1 ] && { echo "refused: styles too large" >&2; exit 1; }; sed -n 's/^version = "\(.*\)"/\1/p' "\$3/plugin.toml" >"$tmp/loaded"; exit 0 ;;
	"plugin reload") [ -z "\${STUB_LINK:-}" ] || sed -n 's/^version = "\(.*\)"/\1/p' "\$STUB_LINK/plugin.toml" >"$tmp/loaded"; exit 0 ;;
	"plugin list") v=\$(cat "$tmp/loaded" 2>/dev/null); case " \${STUB_BROKEN:-} " in *" \$v "*) echo "simul \$v Simul — 1 blocks, 0 lenses, host window  failed: boom" ;; *) echo "simul \$v Simul — 1 blocks, 0 lenses, host window  ready" ;; esac ;;
	*) exit 2 ;;
esac
EOF
chmod +x "$cli"

export SIMUL_UPDATE_REMOTE=$remote SIMUL_UPDATE_WAIT=2
data=$tmp/data
rel=$HOME/.local/share/simul-release
q clone --branch release "$remote" "$rel"
copy=$plugins/simul
mkdir -p "$copy" && cp "$rel/plugin.toml" "$copy/"

# omp's feed link points into the release clone (omp/install.sh).
export PI_CODING_AGENT_DIR=$tmp/omp-agent
mkdir -p "$PI_CODING_AGENT_DIR/extensions"
ln -s "$rel/omp/simul-feed.ts" "$PI_CODING_AGENT_DIR/extensions/simul-feed.ts"

out=$(sh "$script" check "$copy" "$cli" "$data")
check "a copy with its release clone is an install" has "$out" "kind=install"
check "the source is the release clone" has "$out" "source=$rel"
check "the running version" has "$out" "current=1.2.3"
check "the same version: the remote's one tag" has "$out" "tag=v1.2.3"
check "the remote answered" has "$out" "answer=yes"
check "only version tags" bash -c '! printf "%s\n" "$1" | grep -q "^tag=.*\^"' _ "$out"

publish 1.3.0 "" "feed 2"
out=$(sh "$script" check "$copy" "$cli" "$data")
check "a newer version shows" has "$out" "tag=v1.3.0"

echo stray >"$rel/stray.txt"
run=$data/update-run.txt
ok_run() { sh "$script" run "$@" && test "$(field "$run" state)" = done; }
check "the install ends done" ok_run install "$rel" "$data" "$cli" 1.3.0
check "the release clone moved to 1.3.0" grep -q '^version = "1.3.0"' "$rel/plugin.toml"
check "the release clone sits on the tag's commit" test "$(git -C "$rel" rev-parse HEAD)" = "$(git -C "$src" rev-parse v1.3.0)"
check "a clean export of the checked commit is installed with --force" test "$(cat "$tmp/installs")" = '--force "1.3.0" clean nogit'
check "a changed feed asks for omp restarts" test "$(field "$run" feed)" = 1
check "the lock is gone after the run" test ! -e "$data/update.lock"
# The stub installed nothing: the copy holds 1.2.3, the clone 1.3.0. Simul
# updated it from that clone before, so it stays an install; without that
# record it is a copy pinned or installed from another folder.
out=$(sh "$script" check "$copy" "$cli" "$data")
check "a copy Simul updated from the clone stays an install" has "$out" "kind=install"
out=$(sh "$script" check "$copy" "$cli" "$tmp/fresh-data")
check "a copy whose version differs from the clone's updates by hand" has "$out" "kind=manual"

# OK removes the feed mark (lib/update.luau); the next update has no new feed.
rm -f "$data/update-feed"
publish 1.3.1
check "the next install ends done" ok_run install "$rel" "$data" "$cli" 1.3.1
check "an unchanged feed asks for none" test "$(field "$run" feed)" = 0

# A refused install keeps the new feed's mark for the retry.
publish 1.3.2 "" "feed 3"
STUB_FAIL=1 sh "$script" run install "$rel" "$data" "$cli" 1.3.2
check "a refused install fails" test "$(field "$run" state):$(field "$run" step)" = failed:install
check "with Tern's words" grep -q '^message=The install failed: refused: styles too large$' "$run"
check "the refused install still names the new feed" test "$(field "$run" feed)" = 1
publish 1.3.3
check "the retry ends done" ok_run install "$rel" "$data" "$cli" 1.3.3
check "and still asks for omp restarts" test "$(field "$run" feed)" = 1
rm -f "$data/update-feed"

# A version the remote has no tag for, and a value that is no version.
sh "$script" run install "$rel" "$data" "$cli" 9.9.9
check "a version with no tag fails at the download" test "$(field "$run" state):$(field "$run" step)" = failed:fetch
sh "$script" run install "$rel" "$data" "$cli" '1.0.0^{tree}'
check "a value that is no version fails at once" test "$(field "$run" state):$(field "$run" step)" = failed:start

# A second run while one holds the lock writes nothing.
mkdir "$data/update.lock"
cp "$run" "$tmp/run-before"
sh "$script" run install "$rel" "$data" "$cli" 1.3.3
check "a second run exits 3" test $? -eq 3
check "and leaves the first run's file" cmp -s "$run" "$tmp/run-before"
rmdir "$data/update.lock"
mkdir "$data/update.lock" && echo $$ >"$data/update.lock/pid"
sh "$script" run install "$rel" "$data" "$cli" 1.3.3
check "a lock whose run still lives holds" test $? -eq 3
sh -c 'exit 0' & dead=$!; wait "$dead"
echo "$dead" >"$data/update.lock/pid"
check "a lock whose run is gone is taken over" ok_run install "$rel" "$data" "$cli" 1.3.3
check "and goes away after the run" test ! -e "$data/update.lock"

# A version that does not start: the old one goes back.
publish 1.3.4
: >"$tmp/installs"
STUB_BROKEN=1.3.4 sh "$script" run install "$rel" "$data" "$cli" 1.3.4
check "a version that does not start fails at the start" test "$(field "$run" state):$(field "$run" step)" = failed:verify
check "and says the old version is back, with Tern's words" grep -q '^message=Simul 1.3.4 did not start (simul 1.3.4 Simul .* failed: boom), so Simul 1.3.3 is back$' "$run"
check "the old version is installed again" test "$(cut -d' ' -f2 "$tmp/installs" | tr '\n' ' ')" = '"1.3.4" "1.3.3" '
check "the release clone is back on the old commit" test "$(git -C "$rel" rev-parse HEAD)" = "$(git -C "$src" rev-parse v1.3.3)"
STUB_BROKEN="1.3.4 1.3.3" sh "$script" run install "$rel" "$data" "$cli" 1.3.4
check "when the old one does not start either, it says what to do" grep -q "and Simul 1.3.3 did not start again: install it with the install guide's steps\$" "$run"

# No answer.
out=$(SIMUL_UPDATE_REMOTE=$tmp/missing.git sh "$script" check "$copy" "$cli" "$data")
check "no answer" has "$out" "answer=no"
check "no answer lists no tags" bash -c '! printf "%s\n" "$1" | grep -q "^tag="' _ "$out"

# A clone with local changes, then with a commit of its own.
publish 1.4.0
: >"$tmp/installs"
echo edited >>"$rel/plugin.toml"
sh "$script" run install "$rel" "$data" "$cli" 1.4.0
check "a clone with local changes fails" test "$(field "$run" state):$(field "$run" step)" = failed:start
q -C "$rel" checkout -- plugin.toml
echo local >"$rel/local.txt" && q -C "$rel" add local.txt && q -C "$rel" commit -m local
before=$(git -C "$rel" rev-parse HEAD)
sh "$script" run install "$rel" "$data" "$cli" 1.4.0
check "a failed pull fails at the pull" test "$(field "$run" state):$(field "$run" step)" = failed:pull
check "and says so" grep -q '^message=The release folder has commits of its own: update it by hand$' "$run"
check "a clone with a commit of its own fails before any fetch" bash -c '! git -C "$1" cat-file -e "$2" 2>/dev/null' _ "$rel" "$(git -C "$src" rev-parse v1.4.0)"
check "a failed pull leaves the clone" test "$(git -C "$rel" rev-parse HEAD)" = "$before"
check "a failed pull installs nothing" test ! -s "$tmp/installs"

# A wrong plugin ID, also behind a block named simul.
rel2=$tmp/rel2
q clone --branch release "$remote" "$rel2"
before=$(git -C "$rel2" rev-parse HEAD)
publish 1.5.0 other
sh "$script" run install "$rel2" "$data" "$cli" 1.5.0
check "a wrong plugin ID fails" test "$(field "$run" state):$(field "$run" step)" = failed:check
check "and says so" grep -q '^message=The new release is not Simul: its plugin ID differs$' "$run"
publish 1.5.1 other "" simul
sh "$script" run install "$rel2" "$data" "$cli" 1.5.1
check "a block named simul does not pass for the plugin ID" test "$(field "$run" state):$(field "$run" step)" = failed:check
check "a wrong plugin ID leaves the clone" test "$(git -C "$rel2" rev-parse HEAD)" = "$before"
check "a wrong plugin ID installs nothing" test ! -s "$tmp/installs"

# The download comes from the remote the check asked, not the clone's own
# upstream: this fork has no 1.6.0.
fork=$tmp/fork.git
q clone --bare "$remote" "$fork"
rel3=$tmp/rel3
q clone --branch release "$fork" "$rel3"
q -C "$rel3" reset --hard v1.3.0
publish 1.6.0
check "an update fetches the checked remote's tag" env STUB_LINK="$rel3" sh "$script" run pull "$rel3" "$data" "$cli" 1.6.0
check "and ends done" test "$(field "$run" state)" = done
check "the clone holds that remote's commit" test "$(git -C "$rel3" rev-parse HEAD)" = "$(git --git-dir="$remote" rev-parse 'v1.6.0^{commit}')"

# A linked clone of the release branch: pull only.
linked=$tmp/linked
q clone --branch release "$remote" "$linked"
q -C "$linked" reset --hard v1.3.0
out=$(sh "$script" check "$linked" "$cli" "$data")
check "a linked release clone pulls" has "$out" "kind=pull"
check "from itself" has "$out" "source=$linked"
STUB_LINK=$linked sh "$script" run pull "$linked" "$data" "$cli" 1.6.0
check "the pull ends done" test "$(field "$run" state)" = done
check "the linked clone moved" grep -q '^version = "1.6.0"' "$linked/plugin.toml"
check "a pull installs nothing" test ! -s "$tmp/installs"
publish 1.6.1
STUB_LINK=$linked STUB_BROKEN=1.6.1 sh "$script" run pull "$linked" "$data" "$cli" 1.6.1
check "a pulled version that does not start goes back" grep -q '^message=Simul 1.6.1 did not start (.*), so Simul 1.6.0 is back$' "$run"
check "the linked clone is back on the old commit" grep -q '^version = "1.6.0"' "$linked/plugin.toml"

# No check: a tern-release folder, a linked checkout of another branch.
tr_dir=$tmp/tern-plugins/simul/1.2.3-abcdef0
mkdir -p "$tr_dir" && cp "$copy/plugin.toml" "$tr_dir/" && echo '{}' >"$tr_dir/.tern-release.json"
out=$(sh "$script" check "$tr_dir" "$cli" "$data")
check "a tern-release folder is never checked" has "$out" "kind=none"
check "and asks no remote" bash -c '! printf "%s\n" "$1" | grep -q "^answer="' _ "$out"
main=$tmp/main
q clone --branch main "$remote" "$main"
out=$(sh "$script" check "$main" "$cli" "$data")
check "a linked checkout of main is never checked" has "$out" "kind=none"
plain=$tmp/plain
mkdir -p "$plain" && cp "$copy/plugin.toml" "$plain/"
out=$(sh "$script" check "$plain" "$cli" "$data")
check "a link to a plain folder is never checked" has "$out" "kind=none"
touch "$plugins/simul.path"
out=$(sh "$script" check "$copy" "$cli" "$data")
check "a copy beside a link is never checked" has "$out" "kind=none"
rm "$plugins/simul.path"

# A copy from a Git URL, and a copy without its release clone.
echo '{"url":"https://example.invalid/simul.git"}' >"$copy/.tern-origin.json"
out=$(sh "$script" check "$copy" "$cli" "$data")
check "a Git URL install is unsupported" has "$out" "kind=url"
check "and still hears of new versions" has "$out" "tag=v1.6.0"
rm "$copy/.tern-origin.json"
out=$(SIMUL_RELEASE_DIR=$tmp/nowhere sh "$script" check "$copy" "$cli" "$data")
check "a copy without its release clone is manual" has "$out" "kind=manual"
sh "$script" run manual "$tmp/nowhere" "$data" "$cli" 1.6.0
check "a manual copy never runs" test "$(field "$run" state)" = failed

[ "$failures" -eq 0 ] || { echo "$failures check(s) failed"; exit 1; }
echo "all checks passed"
