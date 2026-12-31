#!/bin/bash
# Runs tools/update.sh on local Git repositories: a bare repository stands in
# for the public one (SIMUL_UPDATE_REMOTE and each clone's origin), a stub
# `tern` records installs, and a temporary omp folder holds the feed link.
# No network. Covers the install kinds (a copy with its release clone, a
# linked release clone, a tern-release folder, a linked checkout of another
# branch, a Git URL install, a copy without its clone), a newer version, the
# same version, no answer, a failed pull and a wrong plugin ID.
# A file:// fixture stands in for the changelog at the public tag.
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
# The caller's omp and Simul folders never reach a run.
unset OMP_PROFILE PI_PROFILE PI_CONFIG_DIR OMP_EXTENSIONS_DIR SIMUL_BIN_DIR SIMUL_RELEASE_DIR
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
cp "$script" tools/spheres-links.sh tools/omp-agent-dir.sh "$src/tools/"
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

# The stub tern: `plugin dir`, `plugin install DIR --force` (recorded; a
# package replaces the installed copy, except for local.txt, which tests
# the fallback restore), `plugin reload` (loads STUB_LINK's version) and `plugin list`, which
# shows the loaded version, failed when it is STUB_BROKEN. An install of
# version STUB_HALF replaces the files, then fails or, with
# STUB_HALF_BY=TERM, sends the update that signal. Spheres is refused with
# STUB_SPHERES_FAIL=1 and listed as failed with STUB_SPHERES_BROKEN=1.
plugins=$tmp/plugins
mkdir -p "$plugins"
cli=$tmp/tern
cat >"$cli" <<EOF
#!/bin/sh
case "\$1 \$2" in
	"plugin dir") [ "\${STUB_NO_DIR:-}" != 1 ] || exit 1; [ -z "\${STUB_BUSY_DIR:-}" ] || : >"\$STUB_BUSY_DIR"; echo "$plugins" ;;
	"plugin install")
		printf '%s %s %s %s\n' "\$4" "\$(sed -n 's/^version = //p' "\$3/plugin.toml")" "\$(test -e "\$3/stray.txt" && echo stray || echo clean)" "\$(test -e "\$3/.git" && echo git || echo nogit)" >>"$tmp/installs"
		[ "\${STUB_FAIL:-}" != 1 ] || { echo "refused: styles too large" >&2; exit 1; }
		v=\$(sed -n 's/^version = "\(.*\)"/\1/p' "\$3/plugin.toml")
		if grep -qx 'id = "spheres"' "\$3/plugin.toml"; then
			[ "\${STUB_SPHERES_FAIL:-}" != 1 ] || { echo "refused: no room" >&2; exit 1; }
			echo "\$v" >"$tmp/loaded-spheres"
			rm -rf "$plugins/spheres" && cp -Rp "\$3" "$plugins/spheres" || exit 1
			if [ "\$v" = "\${STUB_SPHERES_HALF:-}" ]; then
				rm "$plugins/spheres/plugin.toml"
				[ "\${STUB_HALF_BY:-}" != TERM ] || kill -TERM "\$PPID"
			fi
			exit 0
		fi
		echo "\$v" >"$tmp/loaded"
		rm -rf "$plugins/simul" && cp -Rp "\$3" "$plugins/simul" || exit 1
		rm -f "$plugins/simul/local.txt"
		[ "\$v" != "\${STUB_PARTIAL:-}" ] || rm -f "$plugins/simul/omp/simul-feed.ts"
		[ "\$v" = "\${STUB_HALF:-}" ] || exit 0
		if [ "\${STUB_HALF_BY:-}" = KILL ]; then
			rm "$plugins/simul/plugin.toml" || exit 1
			kill -KILL "\$PPID"
			exit 1
		fi
		[ "\${STUB_HALF_BY:-}" != TERM ] || { kill -TERM "\$PPID"; exit 0; }
		echo "stopped halfway" >&2; exit 1 ;;
	"plugin reload") printf '%s\n' "\$3" >>"$tmp/reloads"; [ -z "\${STUB_LINK:-}" ] || sed -n 's/^version = "\(.*\)"/\1/p' "\$STUB_LINK/plugin.toml" >"$tmp/loaded"
		[ "\$(cat "$tmp/loaded")" != "\${STUB_RELOAD_ERROR:-}" ] ;;
	"plugin list") v=\$(cat "$tmp/loaded" 2>/dev/null); case " \${STUB_BROKEN:-} " in *" \$v "*) echo "simul \$v Simul — 1 blocks, 0 lenses, host window  failed: boom" ;; *) echo "simul \$v Simul — 1 blocks, 0 lenses, host window  ready" ;; esac
		[ ! -e "$tmp/loaded-spheres" ] || echo "spheres \$(cat "$tmp/loaded-spheres") Spheres — 2 blocks, 0 lenses, host window  \$([ "\${STUB_SPHERES_BROKEN:-}" = 1 ] && echo "failed: boom" || echo ready)"
		[ "\$v" != "\${STUB_LIST_ERROR:-}" ] ;;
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
mkdir -p "$data/update.lock" && echo $$ >"$data/update.lock/pid"
SIMUL_UPDATE_AUTO=1 sh "$script" run install "$rel" "$data" "$cli" 1.3.0
check "a blocked automatic run exits 3 before claiming the version" test $? -eq 3 -a ! -e "$data/update-auto"
rm "$data/update.lock/pid" && rmdir "$data/update.lock"

out=$(SIMUL_UPDATE_AUTO=1 STUB_FAIL=1 sh "$script" run install "$rel" "$data" "$cli" 1.3.0)
check "the first automatic install fails in the installer" test "$(field "$run" state):$(field "$run" step)" = failed:install
check "the failed attempt still claims its version" test "$(cat "$data/update-auto")" = 1.3.0
check "the run ID is in the file and the process output" has "$out" "id=$(field "$run" id)"
check "the automatic run stores its mode" test "$(field "$run" auto)" = 1
failed_id=$(field "$run" id)
check "the first refused install puts the release clone back" grep -q '^version = "1.2.3"' "$rel/plugin.toml"
check "the first refused install records its validated source" test "$(cat "$data/update-source")" = "$rel"
out=$(sh "$script" check "$copy" "$cli" "$data")
check "retry still sees an install after the first refused install" has "$out" "kind=install"

cp "$run" "$tmp/failed-auto"
out=$(SIMUL_UPDATE_AUTO=1 SIMUL_UPDATE_REMOTE=$tmp/missing.git sh "$script" run install "$rel" "$data" "$cli" 1.3.0 2>&1)
check "a duplicate attempt exits 4 without output" test $? -eq 4 -a -z "$out"
check "a duplicate attempt leaves the failed run intact" cmp -s "$run" "$tmp/failed-auto"
check "a duplicate attempt releases the lock" test ! -e "$data/update.lock"
: >"$tmp/installs"
ok_run() { sh "$script" run "$@" && test "$(field "$run" state)" = done; }
touch "$data/update-busy"
check "the manual install ignores the busy marker" ok_run install "$rel" "$data" "$cli" 1.3.0
rm "$data/update-busy"
check "the release clone moved to 1.3.0" grep -q '^version = "1.3.0"' "$rel/plugin.toml"
check "the release clone sits on the tag's commit" test "$(git -C "$rel" rev-parse HEAD)" = "$(git -C "$src" rev-parse v1.3.0)"
check "a clean export of the checked commit is installed with --force" test "$(cat "$tmp/installs")" = '--force "1.3.0" clean nogit'
check "a changed feed asks for omp restarts" test "$(field "$run" feed)" = 1
check "the lock is gone after the run" test ! -e "$data/update.lock"
done_id=$(field "$run" id)
check "a second run of the same version has a different ID" test "$done_id" != "$failed_id"
check "the manual retry does not report an automatic update" test "$(field "$run" auto)" = 0
# A copy that holds 1.2.3 while the clone holds 1.3.0: Simul updated it from
# that clone before, so it stays an install; without that record it is a
# copy pinned or installed from another folder.
cp "$copy/plugin.toml" "$tmp/copy-plugin.toml"
git -C "$src" show v1.2.3:plugin.toml >"$copy/plugin.toml"
out=$(sh "$script" check "$copy" "$cli" "$data")
check "a copy Simul updated from the clone stays an install" has "$out" "kind=install"
out=$(sh "$script" check "$copy" "$cli" "$tmp/fresh-data")
check "a copy whose version differs from the clone's updates by hand" has "$out" "kind=manual"
mv "$tmp/copy-plugin.toml" "$copy/plugin.toml"

# Clear must not remove the new run even when its version matches the old run.
sh "$script" clear "$data" "$failed_id"
check "clear exits 1 when the ID differs" test $? -eq 1
check "the other run and its feed are still present" test "$(field "$run" id)" = "$done_id" -a -e "$data/update-feed"
mkdir "$data/update.lock" && echo $$ >"$data/update.lock/pid"
sh "$script" clear "$data" "$done_id"
check "clear exits 3 while the lock is held" test $? -eq 3 -a -e "$run" -a -e "$data/update-feed"
rm "$data/update.lock/pid" && rmdir "$data/update.lock"
check "clear accepts the matching ID when the lock is free" sh "$script" clear "$data" "$done_id"
check "clear removes the completed run and its feed" test ! -e "$run" -a ! -e "$data/update-feed" -a ! -e "$data/update.lock"
publish 1.3.1
: >"$tmp/installs"
# A copied command can outlive the version it was meant to replace.
cp "$copy/plugin.toml" "$tmp/old-manifest"
sed 's/^version = .*/version = "2.0.0"/' "$tmp/old-manifest" >"$copy/plugin.toml"
sh "$script" run install "$rel" "$data" "$cli" 1.3.1
check "a stale command cannot replace a newer copy" test $? -eq 1 -a ! -s "$tmp/installs"
check "the newer copy stays in place" grep -qx 'version = "2.0.0"' "$copy/plugin.toml"
mv "$tmp/old-manifest" "$copy/plugin.toml"

# Publish a busy report while the update process downloads the tag.
mkdir "$tmp/bin"
cat >"$tmp/bin/git" <<EOF
#!/bin/sh
case " \$* " in
	*" status "*) [ "\${STUB_GIT_ERROR:-}" != status ] || exit 1 ;;
	*" archive "*) if [ "\${STUB_GIT_ERROR:-}" = archive ]; then
		"$(command -v git)" "\$@" plugin.toml
		exit 1
	fi ;;
esac
"$(command -v git)" "\$@" || exit \$?
for arg do
	[ "\$arg" = --no-write-fetch-head ] || continue
	[ -z "\${STUB_GIT_ERROR:-}" ] || continue
	if [ -n "\${STUB_SWITCH_FETCH:-}" ]; then
		"$(command -v git)" -C "\$STUB_SWITCH_FETCH" checkout -q -b local || exit 1
	else
		: >"\$STUB_BUSY_FETCH"
	fi
done
EOF
chmod +x "$tmp/bin/git"
for stage in status archive; do
	PATH="$tmp/bin:$PATH" STUB_GIT_ERROR=$stage sh "$script" run install "$rel" "$data" "$cli" 1.3.1
	check "a failed git $stage stops before install, even with readable output" test $? -eq 1 -a ! -s "$tmp/installs"
	check "a failed git $stage leaves the old release checked out" grep -qx 'version = "1.3.0"' "$rel/plugin.toml"
done
scratch=$tmp/switch-fetch
q clone --branch release "$remote" "$scratch"
q -C "$scratch" reset --hard v1.3.0
PATH="$tmp/bin:$PATH" STUB_SWITCH_FETCH="$scratch" sh "$script" run install "$scratch" "$tmp/switch-data" "$cli" 1.3.1
check "switching branches during download stops a copy update before install" \
	test $? -eq 1 -a ! -s "$tmp/installs"
check "the branch selected during download stays at its original tip" \
	test "$(git -C "$scratch" symbolic-ref HEAD):$(git -C "$scratch" rev-parse HEAD)" = "refs/heads/local:$(git -C "$src" rev-parse v1.3.0)"
auto_run() { SIMUL_UPDATE_AUTO=1 sh "$script" run "$1" "$rel" "$data" "$cli" 1.3.1; }
clean_pause() {
	[ "$1" -eq 5 ] && [ ! -e "$run" ] && [ ! -e "$data/update.lock" ] &&
		[ "$(cat "$data/update-auto")" = 1.3.0 ] && [ ! -s "$tmp/installs" ] &&
		[ ! -e "$tmp/reloads" ] && [ ! -e "$data/update-feed" ] &&
		[ "$(git -C "$rel" rev-parse HEAD)" = "$(git -C "$src" rev-parse v1.3.0)" ]
}
PATH="$tmp/bin:$PATH" STUB_BUSY_FETCH="$data/update-busy" STUB_LINK="$rel" auto_run pull
check "a linked pull that becomes busy during download defers before moving the clone" clean_pause $?
rm "$data/update-busy"
STUB_BUSY_DIR="$data/update-busy" auto_run install
check "an install that becomes busy after advancing rolls back and defers" clean_pause $?
rm "$data/update-busy"

mkdir "$data/update-busy.d"
printf '1 %s\n' "$(date +%s)" >"$data/update-busy.d/1.2.3"
auto_run install
check "a fresh VM report blocks the update if the marker is absent" clean_pause $?
now=$(date +%s)
printf '1 %s\n' "$((now - 120))" >"$data/update-busy.d/1.2.3"
printf '1 %s\n' "$((now + 120))" >"$data/update-busy.d/1.2.4"
check "the same automatic install can retry after busy reports expire" auto_run install
check "an automatic retry records its version alongside the earlier attempt" \
	test "$(cat "$data/update-auto")" = $'1.3.0\n1.3.1'
out=$(SIMUL_UPDATE_AUTO=1 SIMUL_UPDATE_REMOTE=$tmp/missing.git sh "$script" run install "$rel" "$data" "$cli" 1.3.0 2>&1)
check "a later attempt does not erase the claim for an older version" test $? -eq 4 -a -z "$out"
check "an unchanged feed asks for none" test "$(field "$run" feed)" = 0

# A refused install keeps the new feed's mark for the retry.
publish 1.3.2 "" "feed 3"
STUB_FAIL=1 sh "$script" run install "$rel" "$data" "$cli" 1.3.2
check "a refused install fails" test "$(field "$run" state):$(field "$run" step)" = failed:install
check "with Tern's words" grep -q '^message=The install failed: refused: styles too large$' "$run"
check "the refused install still names the new feed" test "$(field "$run" feed)" = 1
check "clear accepts the failed run ID" sh "$script" clear "$data" "$(field "$run" id)"
check "clearing a failed run leaves its feed for the retry" test ! -e "$run" -a -e "$data/update-feed"
publish 1.3.3
check "the retry ends done" ok_run install "$rel" "$data" "$cli" 1.3.3
check "and still asks for omp restarts" test "$(field "$run" feed)" = 1
rm -f "$data/update-feed"

# A version the remote has no tag for, and a value that is no version.
sh "$script" run install "$rel" "$data" "$cli" 9.9.9
check "a version with no tag fails at the download" test "$(field "$run" state):$(field "$run" step)" = failed:fetch
sh "$script" run install "$rel" "$data" "$cli" '1.0.0^{tree}'
check "a value that is no version fails at once" test "$(field "$run" state):$(field "$run" step)" = failed:start
SIMUL_UPDATE_AUTO=1 sh "$script" run install "$rel" "$data" "$cli" 1.3
check "an incomplete version fails before an automatic claim" test "$(field "$run" step):$(tail -n 1 "$data/update-auto")" = start:1.3.1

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
eval "$(sed -n '/^started() {/,/^}/p' "$script")"
started $$ >"$data/update.lock/start"
sh "$script" run install "$rel" "$data" "$cli" 1.3.3
check "a lock whose run still lives holds, with its start time" test $? -eq 3
# The PID of a run that is gone, now another process's: it started at another time.
echo "Thu Jan  1 00:00:00 1970" >"$data/update.lock/start"
check "a lock whose PID another process has now is taken over" ok_run install "$rel" "$data" "$cli" 1.3.3
mkdir "$data/update.lock"
sh -c 'exit 0' & dead=$!; wait "$dead"
echo "$dead" >"$data/update.lock/pid"
check "a lock whose run is gone is taken over" ok_run install "$rel" "$data" "$cli" 1.3.3
check "and goes away after the run" test ! -e "$data/update.lock"
# Linux: the start time is field 22 of /proc/PID/stat, after a command name that can hold anything.
mkdir -p "$tmp/proc/7" "$tmp/proc/sys/kernel/random"
echo boot-1 >"$tmp/proc/sys/kernel/random/boot_id"
echo "7 (a) (b c) S 1 7 7 0 -1 4194560 10 0 0 0 1 2 0 0 20 0 1 0 8675309 100 2" >"$tmp/proc/7/stat"
(
	eval "$(sed -n '/^started() {/,/^}/p' "$script" | sed "s|/proc/|$tmp/proc/|g")"
	[ "$(started 7)" = boot-1:8675309 ]
)
check "a Linux start time is the boot and the ticks since it" test $? -eq 0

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

# An installed copy of Spheres gets the release's Spheres after Simul starts;
# a linked one and an absent one are left alone.
mkdir -p "$src/spheres" && printf 'schema = 1\nid = "spheres"\nversion = "0.0.1"\n' >"$src/spheres/plugin.toml"
publish 1.3.5
mkdir -p "$plugins/spheres"
: >"$tmp/installs"
check "an update with an installed Spheres ends done" ok_run install "$rel" "$data" "$cli" 1.3.5
check "Simul goes first, then the release's Spheres" \
	test "$(cat "$tmp/installs")" = $'--force "1.3.5" clean nogit\n--force "0.0.1" clean nogit'
echo 1.3.5 >"$tmp/loaded"
publish 1.3.6
touch "$plugins/spheres.path"
: >"$tmp/installs"
check "an update with a linked Spheres ends done" ok_run install "$rel" "$data" "$cli" 1.3.6
check "a linked Spheres is not installed over" test "$(cat "$tmp/installs")" = '--force "1.3.6" clean nogit'
rm "$plugins/spheres.path"
printf 'schema = 1\nid = "spheres"\nversion = "9.0.0"\n' >"$plugins/spheres/plugin.toml"
publish 1.3.7
: >"$tmp/installs"
check "an update with a newer Spheres ends done" ok_run install "$rel" "$data" "$cli" 1.3.7
check "a newer Spheres is not replaced by the release's older one" test "$(cat "$tmp/installs")" = '--force "1.3.7" clean nogit'
rm -r "$plugins/spheres"
publish 1.3.8
: >"$tmp/installs"
check "an update without Spheres ends done" ok_run install "$rel" "$data" "$cli" 1.3.8
check "an absent Spheres stays absent" test "$(cat "$tmp/installs")" = '--force "1.3.8" clean nogit'

# A Spheres that does not update or start leaves Simul updated, and is the
# message of the finished run.
mkdir "$plugins/spheres"
printf 'schema = 1\nid = "spheres"\nversion = "0.0.0"\n' >"$plugins/spheres/plugin.toml"
echo old >"$plugins/spheres/old.txt"
cp -Rp "$plugins/spheres" "$tmp/old-spheres"
publish 1.3.9
STUB_SPHERES_FAIL=1 sh "$script" run install "$rel" "$data" "$cli" 1.3.9 >/dev/null
check "a refused Spheres still ends done, with Tern's words" \
	test "$(field "$run" state):$(field "$run" message)" = "done:Simul cannot update Spheres: refused: no room"
check "and Simul stays updated" grep -qx 'version = "1.3.9"' "$copy/plugin.toml"
publish 1.3.10
STUB_SPHERES_BROKEN=1 sh "$script" run install "$rel" "$data" "$cli" 1.3.10 >/dev/null
check "a Spheres that does not start still ends done" test "$(field "$run" state)" = done
check "and the message says so" grep -q '^message=Spheres 0.0.1 did not start: spheres 0.0.1 .* failed: boom$' "$run"
check "and Simul stays updated there too" grep -qx 'version = "1.3.10"' "$copy/plugin.toml"
check "Spheres that did not start gives way to its previous files" diff -r "$tmp/old-spheres" "$plugins/spheres"
for by in partial TERM; do
	STUB_SPHERES_HALF=0.0.1 STUB_HALF_BY=$by sh "$script" run install "$rel" "$data" "$cli" 1.3.10 >/dev/null
	check "a partial Spheres update ($by) keeps Simul and reports a warning" \
		test "$(field "$run" state)" = done -a -n "$(field "$run" message)"
	check "a partial Spheres update ($by) restores the previous files" diff -r "$tmp/old-spheres" "$plugins/spheres"
	check "a partial Spheres update ($by) leaves no temporary backup" test -z "$(find "$data" -name 'spheres-backup.*')"
done
rm -r "$plugins/spheres"

# An install that stops after Tern replaced the files, or a version that does
# not start: the exact installed files go back, also one the clone never had.
publish 1.3.11
echo "only in the copy" >"$copy/local.txt"
cp -Rp "$copy" "$tmp/copy-before"
before=$(git -C "$rel" rev-parse HEAD)
backups() { find "$data" -name 'simul-backup.*'; }
for failure in STUB_PARTIAL STUB_LIST_ERROR; do
	env "$failure=1.3.11" SIMUL_UPDATE_WAIT=1 sh "$script" run install "$rel" "$data" "$cli" 1.3.11 >/dev/null
	check "a ready line cannot hide $failure" test $? -eq 1
	check "$failure restores the exact old files" diff -r "$tmp/copy-before" "$copy"
	check "$failure restores the old commit" test "$(git -C "$rel" rev-parse HEAD)" = "$before"
done
# A failed write of the verification step happens after Tern changed the files.
mkdir "$tmp/no-progress"
cat >"$tmp/no-progress/mv" <<EOF
#!/bin/sh
if [ "\${2:-}" = "$run.tmp" ] && grep -qx state=running "$run.tmp" && grep -qx step=verify "$run.tmp"; then exit 1; fi
exec "$(command -v mv)" "\$@"
EOF
chmod +x "$tmp/no-progress/mv"
PATH="$tmp/no-progress:$PATH" sh "$script" run install "$rel" "$data" "$cli" 1.3.11 >/dev/null
check "a verification step that cannot record progress fails" test $? -eq 1 -a "$(field "$run" state)" = failed
check "a failed progress write restores the installed files" diff -r "$tmp/copy-before" "$copy"
check "a failed progress write restores the old commit" test "$(git -C "$rel" rev-parse HEAD)" = "$before"
for by in error TERM; do
	STUB_HALF=1.3.11 STUB_HALF_BY=$by sh "$script" run install "$rel" "$data" "$cli" 1.3.11 >/dev/null 2>&1
	check "an install stopped halfway ($by) exits 1" test $? -eq 1
	check "an install stopped halfway ($by) fails" test "$(field "$run" state):$(field "$run" step)" = failed:install
	check "the installed files are back after it ($by)" diff -r "$tmp/copy-before" "$copy"
	check "so is the release clone ($by)" test "$(git -C "$rel" rev-parse HEAD)" = "$before"
	check "and no backup stays ($by)" test -z "$(backups)"
done
STUB_BROKEN=1.3.11 sh "$script" run install "$rel" "$data" "$cli" 1.3.11 >/dev/null
check "a version that does not start gives way to the old one" grep -q ', so Simul 1.3.10 is back$' "$run"
check "with the installed files, not the clone's" diff -r "$tmp/copy-before" "$copy"

# The files cannot go back: this mv refuses to touch the installed copy.
mkdir "$tmp/nomv"
cat >"$tmp/nomv/mv" <<EOF
#!/bin/sh
for arg do [ "\$arg" != "$copy" ] || exit 1; done
exec "$(command -v mv)" "\$@"
EOF
chmod +x "$tmp/nomv/mv"
PATH="$tmp/nomv:$PATH" STUB_HALF=1.3.11 sh "$script" run install "$rel" "$data" "$cli" 1.3.11 >/dev/null
kept=$(sed -n 's/^message=.*; the installed Simul did not go back: its backup is in //p' "$run")
check "a failed restore names the backup it keeps" test -n "$kept" -a -d "$kept"
check "which holds the installed files" diff -r "$tmp/copy-before" "$kept"
check "the next update ends done" ok_run install "$rel" "$data" "$cli" 1.3.11
check "and removes the old backup" test -z "$(backups)"

# A saved command can survive a copy that stopped before writing plugin.toml.
retry_copy() { TMPDIR=$tmp sh "$copy/tools/update.sh" run install "$rel" "$data" "$cli" 1.3.11; }
STUB_HALF=1.3.11 STUB_HALF_BY=KILL retry_copy >/dev/null 2>&1
check "a killed installer leaves a partial copy with its updater" \
	test $? -ne 0 -a ! -e "$copy/plugin.toml" -a -f "$copy/tools/update.sh"
: >"$tmp/installs"
sh "$script" run install "$rel" "$data" "$cli" 1.3.11 >/dev/null
check "another updater cannot claim a folder without a manifest" test $? -eq 1 -a ! -s "$tmp/installs"
touch "$plugins/simul.path"
retry_copy >/dev/null
check "a link prevents recovery of a partial copy" test $? -eq 1 -a ! -s "$tmp/installs"
rm "$plugins/simul.path"
printf 'id = "other"\nversion = "1.0.0"\n' >"$copy/plugin.toml"
retry_copy >/dev/null
check "a different plugin id prevents recovery even from the same folder" test $? -eq 1 -a ! -s "$tmp/installs"
rm "$copy/plugin.toml"
check "a saved command repairs its own unlinked copy" retry_copy
check "the retry restores the manifest and finishes" \
	test "$(field "$run" state):$(sed -n 's/^version = //p' "$copy/plugin.toml")" = 'done:"1.3.11"'
check "the completed retry releases the backup" test -z "$(backups)"

# The feed link of a named profile, of OMP_EXTENSIONS_DIR or into the
# installed copy counts, through a relative link and an alias of the folder;
# one into another checkout does not.
default_link=$PI_CODING_AGENT_DIR/extensions/simul-feed.ts
rm "$default_link"
ln -s "$rel" "$HOME/rel-alias"
work_ext=$HOME/.omp/profiles/work/agent/extensions
mkdir -p "$work_ext" "$tmp/picked"
feed_run() { # version feed: a changed turns.ts, and the feed value the run gives
	echo "turns $1" >"$src/omp/turns.ts"
	publish "$1"
	rm -f "$data/update-feed"
	sh "$script" run install "$rel" "$data" "$cli" "$1" >/dev/null
	test "$(field "$run" state):$(field "$run" feed)" = "done:$2"
}
ln -s ../../../../../rel-alias/omp/simul-feed.ts "$work_ext/simul-feed.ts"
check "a feed in a named profile only asks for omp restarts" feed_run 1.3.12 1
ln -sfn "$copy/omp/simul-feed.ts" "$work_ext/simul-feed.ts"
check "so does a feed linked into the installed copy" feed_run 1.3.13 1
ln -sfn "$src/omp/simul-feed.ts" "$work_ext/simul-feed.ts"
check "a feed linked into another checkout does not" feed_run 1.3.14 0
ln -s ../home/rel-alias/omp/simul-feed.ts "$tmp/picked/simul-feed.ts"
OMP_EXTENSIONS_DIR=$tmp/picked
export OMP_EXTENSIONS_DIR
check "a feed in OMP_EXTENSIONS_DIR does" feed_run 1.3.15 1
unset OMP_EXTENSIONS_DIR
rm "$work_ext/simul-feed.ts" "$data/update-feed"
ln -s "$rel/omp/simul-feed.ts" "$default_link"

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
out=$(STUB_NO_DIR=1 sh "$script" check "$linked" "$cli" "$data")
check "a linked release clone is unavailable when the CLI probe fails" has "$out" "kind=none"
check "a linked release clone with a failed CLI probe reports nocli" has "$out" "reason=nocli"
check "a linked release clone with a failed CLI probe does not ask the remote" \
	bash -c '! printf "%s\n" "$1" | grep -q "^answer="' _ "$out"
STUB_LINK=$linked sh "$script" run pull "$linked" "$data" "$cli" 1.6.0
check "the pull ends done" test "$(field "$run" state)" = done
check "the linked clone moved" grep -q '^version = "1.6.0"' "$linked/plugin.toml"
check "a pull installs nothing" test ! -s "$tmp/installs"
publish 1.6.1
STUB_LINK=$linked STUB_RELOAD_ERROR=1.6.1 sh "$script" run pull "$linked" "$data" "$cli" 1.6.1
check "a failed reload cannot succeed on the catalog version alone" test $? -eq 1
check "a failed reload restores the linked clone" grep -qx 'version = "1.6.0"' "$linked/plugin.toml"
STUB_LINK=$linked STUB_BROKEN=1.6.1 sh "$script" run pull "$linked" "$data" "$cli" 1.6.1
check "a pulled version that does not start goes back" grep -q '^message=Simul 1.6.1 did not start (.*), so Simul 1.6.0 is back$' "$run"
check "the linked clone is back on the old commit" grep -q '^version = "1.6.0"' "$linked/plugin.toml"
SIMUL_UPDATE_TEST_CRASH=TERM STUB_LINK=$linked sh "$script" run pull "$linked" "$data" "$cli" 1.6.1 >/dev/null 2>&1
check "a pull that gets a signal goes back too" \
	test "$(field "$run" state):$(sed -n 's/^version = //p' "$linked/plugin.toml")" = 'failed:"1.6.0"'

# Switch at verification, after the updater has moved release. Signal the
# lock owner, not the shell running the plugin-list pipeline.
cat >"$tmp/switch-tern" <<'EOF'
#!/bin/sh
if [ "$1 $2" = "plugin list" ]; then
	if [ "$LOCAL_TIP" = dirty ]; then
		echo '# local edit' >>"$STUB_LINK/plugin.toml" || exit 1
	elif [ "$LOCAL_TIP" = commit ] || [ "$LOCAL_TIP" = local ]; then
		if [ "$LOCAL_TIP" = local ]; then
			git -C "$STUB_LINK" checkout -q -b local || exit 1
		fi
		git -C "$STUB_LINK" commit -q --allow-empty -m local || exit 1
	else
		git -C "$STUB_LINK" checkout -q -b local "$LOCAL_TIP" || exit 1
	fi
	kill -TERM "$(cat "$UPDATE_PID")"
	exit 1
fi
exec "$STUB_CLI" "$@"
EOF
chmod +x "$tmp/switch-tern"
for tip in v1.3.0 HEAD commit; do
	scratch=$tmp/switch-$tip
	q clone --branch release "$remote" "$scratch"
	q -C "$scratch" reset --hard v1.6.0
	STUB_LINK=$scratch STUB_CLI=$cli LOCAL_TIP=$tip UPDATE_PID=$data/update.lock/pid \
		sh "$script" run pull "$scratch" "$data" "$tmp/switch-tern" 1.6.1 >/dev/null 2>&1
	check "TERM after switching to $tip reports an incomplete rollback" \
		grep -q '^message=The update stopped.*release folder did not go back' "$run"
	if [ "$tip" = commit ]; then
		check "TERM preserves a local commit on release" test "$(git -C "$scratch" log -1 --format=%s release)" = local
		continue
	fi
	check "TERM leaves the local branch at $tip checked out" test "$(git -C "$scratch" symbolic-ref HEAD)" = refs/heads/local
	expect=$tip
	[ "$tip" != HEAD ] || expect=v1.6.1
	check "TERM preserves the local tip at $tip" test "$(git -C "$scratch" rev-parse local)" = "$(git -C "$src" rev-parse "$expect")"
	check "TERM on $tip leaves release at the pulled commit" test "$(git -C "$scratch" rev-parse release)" = "$(git -C "$src" rev-parse v1.6.1)"
done

cp -Rp "$copy" "$tmp/before-switch"
for scenario in local dirty pinned fresh; do
	scratch=$tmp/install-switch-$scenario
	tip=$scenario
	case $scenario in
		pinned) q clone --branch v1.6.0 "$remote" "$scratch"; tip=commit ;;
		fresh) tip=dirty ;;
		*) q clone --branch release "$remote" "$scratch"
			q -C "$scratch" reset --hard v1.6.0 ;;
	esac
	STUB_LINK=$scratch STUB_CLI=$cli LOCAL_TIP=$tip UPDATE_PID=$data/update.lock/pid \
		sh "$script" run install "$scratch" "$data" "$tmp/switch-tern" 1.6.1 >/dev/null 2>&1
	check "TERM during copy verification ($scenario) exits 1" test $? -eq 1
	check "TERM restores the installed copy ($scenario)" diff -r "$tmp/before-switch" "$copy"
	if [ "$scenario" != fresh ]; then
		check "TERM reports an incomplete clone rollback ($scenario)" \
			grep -q '^message=The update stopped.*release folder did not go back' "$run"
	fi
	case $tip in
		dirty) check "TERM keeps edits in the release folder ($scenario)" grep -qx '# local edit' "$scratch/plugin.toml" ;;
		local|commit)
			branch=release
			[ "$tip" != local ] || branch=local
			check "TERM keeps the current branch and its local commit ($scenario)" \
				test "$(git -C "$scratch" symbolic-ref HEAD):$(git -C "$scratch" log -1 --format=%s)" = "refs/heads/$branch:local" ;;
	esac
done

# No check: a tern-release folder, a linked checkout of another branch.
tr_dir=$tmp/tern-plugins/simul/1.2.3-abcdef0
mkdir -p "$tr_dir" && cp "$copy/plugin.toml" "$tr_dir/" && echo '{}' >"$tr_dir/.tern-release.json"
out=$(sh "$script" check "$tr_dir" "$cli" "$data")
check "a tern-release folder with no source is never checked" has "$out" "kind=none"
printf '{\n  "id": "simul",\n  "source": "%s",\n  "branch": "main"\n}\n' "$src" >"$tr_dir/.tern-release.json"
out=$(sh "$script" check "$tr_dir" "$cli" "$data")
check "a tern-release folder whose source is on this Mac is never checked" has "$out" "kind=none"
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

out=$(sh "$script" check "$copy" "" "$data")
check "a missing CLI leaves the copy unchecked" has "$out" "kind=none"
check "a missing CLI gives nocli, not the linked explanation" has "$out" "reason=nocli"
check "a missing CLI never asks the remote" bash -c '! printf "%s\n" "$1" | grep -q "^answer="' _ "$out"
out=$(sh "$script" check "$copy" "$tmp/missing-tern" "$data")
check "a CLI that cannot run also gives nocli" has "$out" "reason=nocli"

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

# A clone of one version in the release folder: the check calls the copy
# manual, and Update (`run install`) moves it to the release branch.
pin=$tmp/pinned/simul-release
q clone --branch v1.2.3 "$remote" "$pin"
out=$(SIMUL_RELEASE_DIR=$pin sh "$script" check "$copy" "$cli" "$data")
check "a copy with a pinned clone is manual" has "$out" "kind=manual"
pinned_run() { sh "$script" run install "$pin" "$tmp/pin-data" "$cli" 1.6.0 >/dev/null; }
branch_of() { git -C "$pin" symbolic-ref --short -q HEAD || echo none; }
mkdir -p "$tmp/pin-data"
SIMUL_UPDATE_AUTO=1 pinned_run
check "an automatic run leaves a pinned clone" test "$(field "$tmp/pin-data/update-run.txt" state):$(branch_of)" = failed:none
STUB_FAIL=1 pinned_run
check "a failed update leaves the clone pinned" \
	test "$(field "$tmp/pin-data/update-run.txt" state):$(branch_of):$(git -C "$pin" describe --tags):$(git -C "$pin" for-each-ref refs/heads)" = failed:none:v1.2.3:
q -C "$pin" tag -d v1.6.0
SIMUL_UPDATE_TEST_CRASH=TERM pinned_run 2>/dev/null
check "an update stopped after the clone moved leaves it at its version" test "$(branch_of):$(git -C "$pin" describe --tags --exact-match)" = none:v1.2.3
pinned_run
check "an update of a pinned clone installs and follows the release branch" \
	test "$(field "$tmp/pin-data/update-run.txt" state):$(branch_of):$(sed -n 's/^version = //p' "$pin/plugin.toml")" = 'done:release:"1.6.0"'
check "and a pull by hand works there" q -C "$pin" pull --ff-only

# The command that Copy gives, on a clean release folder that is on another
# branch: like Update, it leaves the folder and its unpublished commits.
own="$tmp/another user's/simul-release"
q clone --branch release "$remote" "$own"
echo mine >"$own/mine.txt" && q -C "$own" add mine.txt && q -C "$own" commit -m mine
q -C "$own" checkout -b work v1.3.0
before=$(git -C "$own" for-each-ref refs/heads)
cp -R lib "$tmp/lib"
cat >"$tmp/copy_command.luau" <<'EOF'
local Update = require("./lib/update")
local dir, data, cli, release, config, socket, xdg, runtime = ...
local env = { SIMUL_RELEASE_DIR = release, TERN_CONFIG_DIR = config, TERN_DAEMON_SOCKET = socket,
	XDG_CONFIG_HOME = xdg, XDG_RUNTIME_DIR = runtime }
local store = { cli = { path = cli }, [Update.KEY] = { at = 1, dir = dir, kind = "url", latest = "1.6.1", answer = "yes" } }
local api = {
	plugin = { dir = dir, data = data }, runtime = { os = if xdg then "linux" else "macos" },
	getenv = function(name) return env[name] end,
	kv = { get = function(key) return store[key] end },
	fs = { read = function(path)
		return if path == dir .. "/plugin.toml" then 'schema = 1\nversion = "1.2.3"\n' else error("no such file")
	end },
}
local _, _, command = Update.act(api, "update-copy", 1)
print(command)
EOF
repo=$PWD
command=$(cd "$tmp" && luau copy_command.luau -a "$repo" "$tmp/own-data" "$cli" "$own")
: >"$tmp/installs"
sh -c "$command" >/dev/null 2>&1
check "the copied command refuses a release folder on another branch" \
	grep -qF "message=$own is not a clone of Simul's release branch" "$tmp/own-data/update-run.txt"
check "and keeps its branch and unpublished commits" \
	test "$(git -C "$own" symbolic-ref --short HEAD):$(git -C "$own" for-each-ref refs/heads)" = "work:$before"
check "and installs nothing" test ! -s "$tmp/installs"

# Copy in a second Tern instance, then paste in a terminal using the first.
config="$tmp/second user's config"
socket="$tmp/alias/daemon's socket"
mkdir -p "$config/plugins/simul/tools"
ln -s "$config" "$tmp/alias"
cp "$script" tools/spheres-links.sh tools/omp-agent-dir.sh "$config/plugins/simul/tools/"
git -C "$src" show v1.2.3:plugin.toml >"$config/plugins/simul/plugin.toml"
cat >"$tmp/instance-cli" <<'EOF'
#!/bin/sh
case "$1 $2" in
	"plugin dir") echo "$TERN_CONFIG_DIR/plugins" ;;
	"plugin install") rm -rf "$TERN_CONFIG_DIR/plugins/simul" && cp -Rp "$3" "$TERN_CONFIG_DIR/plugins/simul" ;;
	"plugin list") [ "$TERN_DAEMON_SOCKET" = "$EXPECTED_SOCKET" ] && echo "simul 1.6.1 Simul ready" ;;
esac
EOF
chmod +x "$tmp/instance-cli"
second=$config/plugins/simul
cp "$copy/plugin.toml" "$tmp/terminal-manifest"
release=$tmp/second-release
progress=$config/plugin-data/simul
TERN_CONFIG_DIR=$tmp sh "$second/tools/update.sh" run install "$release" "$progress" "$tmp/instance-cli" 1.6.1 >/dev/null 2>&1
check "an old command in another instance stops before writing progress or cloning" \
	test "$?" -ne 0 -a ! -e "$progress" -a ! -e "$release"
command=$(cd "$tmp" && luau copy_command.luau -a "$second" "$progress" "$tmp/instance-cli" "$release" "$tmp/alias" "$socket")
TERN_CONFIG_DIR=$tmp TERN_DAEMON_SOCKET=$tmp/other.sock EXPECTED_SOCKET="$socket" sh -c "$command" >/dev/null
check "Copy installs in the originating instance through an alias" grep -qx 'version = "1.6.1"' "$second/plugin.toml"
check "Copy verifies with the originating daemon" test "$(field "$progress/update-run.txt" state)" = done

xdg="$tmp/Linux user's config"
runtime="$tmp/Linux user's runtime"
mkdir -p "$xdg/tern/plugins"
cp -R "$second" "$xdg/tern/plugins/simul"
linux_copy=$xdg/tern/plugins/simul
linux_progress=$xdg/tern/plugin-data/simul
git -C "$src" show v1.2.3:plugin.toml >"$linux_copy/plugin.toml"
command=$(cd "$tmp" && luau copy_command.luau -a "$linux_copy" "$linux_progress" "$tmp/instance-cli" "$release" "" "" "$xdg" "$runtime")
XDG_CONFIG_HOME=$tmp XDG_RUNTIME_DIR=$tmp EXPECTED_SOCKET="$runtime/tern/daemon.sock" sh -c "$command" >/dev/null
check "Linux Copy installs in the original XDG config folder" grep -qx 'version = "1.6.1"' "$linux_copy/plugin.toml"
check "Linux Copy verifies with the original XDG runtime socket" test "$(field "$linux_progress/update-run.txt" state)" = done
check "Copy leaves the terminal's instance alone" cmp -s "$tmp/terminal-manifest" "$copy/plugin.toml"

# A copy of a tern-release folder from another Mac: its source folder is not
# here, and neither is a release clone. Each successful install replaces the
# whole package, so start each first-download case with the original copy.
git -C "$src" archive v1.2.3 | tar -xf - -C "$tr_dir" || exit 1
printf '{\n  "id": "simul",\n  "source": "%s",\n  "branch": "main"\n}\n' "$tmp/other-mac/simul" >"$tr_dir/.tern-release.json"
other_mac_copy() { rm -rf "$copy" && cp -Rp "$tr_dir" "$copy" || exit 1; }
other_mac_copy
fresh_rel=$tmp/fresh/simul-release
out=$(SIMUL_RELEASE_DIR=$fresh_rel sh "$script" check "$copy" "$cli" "$data")
check "a tern-release copy from another Mac is an install" has "$out" "kind=install"
check "its source is the release clone to make" has "$out" "source=$fresh_rel"
check "and it hears of new versions" has "$out" "tag=v1.6.1"
fdata=$tmp/fresh-data
: >"$tmp/installs"
STUB_BROKEN=1.6.1 SIMUL_UPDATE_AUTO=1 sh "$script" run install "$fresh_rel" "$fdata" "$cli" 1.6.1
check "a fresh install that does not start puts the copy back" grep -q '^message=Simul 1.6.1 did not start (.*), so Simul 1.2.3 is back$' "$fdata/update-run.txt"
check "the copy goes back with its tern-release record" test "$(tail -n 1 "$tmp/installs" | cut -d' ' -f2)" = '"1.2.3"'
check "the failed fresh install restores the whole package" diff -r "$tr_dir" "$copy"
check "a failed fresh run leaves no release clone" test ! -e "$fresh_rel"
check "the failed version stays claimed" grep -qx 1.6.1 "$fdata/update-auto"
rm "$fdata/update-auto"
SIMUL_UPDATE_AUTO=1 sh "$script" run install "$fresh_rel" "$fdata" "$cli" 1.6.1
check "a fresh automatic install finishes" test "$(field "$fdata/update-run.txt" state)" = done
check "the new release clone sits on the tag" test "$(git -C "$fresh_rel" rev-parse HEAD)" = "$(git -C "$src" rev-parse v1.6.1)"
check "the new release clone is on the release branch" test "$(git -C "$fresh_rel" symbolic-ref --short HEAD)" = release
check "the new release clone pulls from the remote" test "$(git -C "$fresh_rel" config remote.origin.url)" = "$remote"
check "the installed export is clean" test "$(tail -n 1 "$tmp/installs")" = '--force "1.6.1" clean nogit'
check "the release folder is recorded" test "$(cat "$fdata/update-source")" = "$fresh_rel"
check "the new copy has no stale release record" test ! -e "$copy/.tern-release.json"
out=$(SIMUL_RELEASE_DIR=$fresh_rel sh "$script" check "$copy" "$cli" "$fdata")
check "after it, the copy updates from its new clone" has "$out" "kind=install"

# The first download is killed, so no trap runs: no half-made release folder
# stays, and the next run clears the temporary one and finishes.
other_mac_copy
mkdir -p "$tmp/killer"
# A git that stops at $KILL_AT: it marks the spot and waits, and the test kills
# the process group of the run it started.
cat >"$tmp/killer/git" <<EOF
#!/bin/sh
case " \$* " in *" \$KILL_AT "*)
	[ -z "\${APPEAR:-}" ] || { mkdir -p "\$APPEAR" && echo mine >"\$APPEAR/mine"; exec "$(command -v git)" "\$@"; }
	: >"$tmp/stopped"; exec sleep 30 ;;
esac
exec "$(command -v git)" "\$@"
EOF
chmod +x "$tmp/killer/git"
killed_run() {
	local pid n=0
	rm -f "$tmp/stopped"
	set -m
	PATH=$tmp/killer:$PATH /bin/sh "$script" run install "$1" "$2" "$cli" 1.6.1 >/dev/null 2>&1 &
	pid=$!
	set +m
	while [ ! -e "$tmp/stopped" ] && kill -0 "$pid" 2>/dev/null && [ "$n" -lt 600 ]; do sleep 0.1; n=$((n + 1)); done
	[ ! -e "$tmp/stopped" ] || kill -9 -- "-$pid"
	wait "$pid" 2>/dev/null
}
krel=$tmp/killed/simul-release
kdata=$tmp/killed-data
mkdir -p "$krel.simul-new.keep"
KILL_AT=fetch killed_run "$krel" "$kdata"
check "a killed first download leaves no release folder" test ! -e "$krel"
out=$(SIMUL_RELEASE_DIR=$krel sh "$script" check "$copy" "$cli" "$kdata")
check "and the copy still checks as an install" has "$out" "kind=install"
killed_run "$krel" "$kdata"
check "the next run finishes" test "$(field "$kdata/update-run.txt" state)" = done
check "and clears the killed run's temporary folder only" test "$(cd "$tmp/killed" && echo *)" = "simul-release simul-release.simul-new.keep"
# Killed after the clone is in place: the next run finishes from it.
git -C "$src" show v1.2.3:plugin.toml >"$copy/plugin.toml"
rm -rf "$krel" "$kdata"
KILL_AT=ls-remote killed_run "$krel" "$kdata"
out=$(SIMUL_RELEASE_DIR=$krel sh "$script" check "$copy" "$cli" "$kdata")
check "a run killed after the clone is in place still checks as an install" has "$out" "kind=install"
# A folder that appears meanwhile is left alone, with nothing moved into it.
arel=$tmp/appear/simul-release
APPEAR=$arel KILL_AT=checkout killed_run "$arel" "$tmp/appear-data"
check "a release folder that appeared meanwhile stops the run" test "$(field "$tmp/appear-data/update-run.txt" state):$(field "$tmp/appear-data/update-run.txt" step)" = failed:start
check "and stays as it was, with no temporary folder" test "$(ls -A "$arel"):$(ls "$tmp/appear")" = "mine:simul-release"
# The half-made folder an earlier version left on the other Mac's copy.
other_mac_copy
hrel=$tmp/half/simul-release
q init "$hrel"
# age: nothing in the folder changed lately. kind: what check says of it.
age() { find "$hrel" -exec touch -h -t 202001010000 {} +; }
kind() { SIMUL_RELEASE_DIR=$hrel sh "$script" check "$copy" "$cli" "$tmp/half-data" | sed -n 's/^kind=//p'; }
check "a folder a download may still write to stays manual" test "$(kind)" = manual
age
out=$(SIMUL_RELEASE_DIR=$hrel sh "$script" check "$copy" "$cli" "$tmp/half-data")
check "a half-made release folder checks as an install" has "$out" "kind=install"
q -C "$hrel" remote add origin "$remote"
age
check "with a remote, as a clone has, it stays manual" test "$(kind)" = manual
q -C "$hrel" remote remove origin
echo staged >"$hrel/staged" && q -C "$hrel" add staged && rm "$hrel/staged"
age
check "with an index it stays manual" test "$(kind)" = manual
sh "$script" run install "$hrel" "$tmp/half-data" "$cli" 1.6.1 >/dev/null
check "and a run keeps what was staged" test "$(git -C "$hrel" ls-files)" = staged
rm "$hrel/.git/index"
echo mine >"$hrel/mine"
age
check "with a file beside .git it stays manual" test "$(kind)" = manual
sh "$script" run install "$hrel" "$tmp/half-data" "$cli" 1.6.1 >/dev/null
check "and a run leaves it" test "$(field "$tmp/half-data/update-run.txt" step):$(cat "$hrel/mine")" = start:mine
rm "$hrel/mine"
q -C "$hrel" fetch --no-tags "$remote" "+refs/tags/v1.6.1:refs/keep/one"
age
check "with a ref it stays manual" test "$(kind)" = manual
q -C "$hrel" update-ref -d refs/keep/one
age
sh "$script" run install "$hrel" "$tmp/half-data" "$cli" 1.6.1 >/dev/null
check "a run replaces the half-made folder" test "$(field "$tmp/half-data/update-run.txt" state):$(git -C "$hrel" symbolic-ref --short HEAD)" = done:release
check "the recovered release installs over the other Mac's copy" grep -qx 'version = "1.6.1"' "$copy/plugin.toml"
check "the recovered install drops the old release record" test ! -e "$copy/.tern-release.json"

# Spheres links into another Mac's tern-release folder never move with an
# update: a finished install points them at the installed copy.
store=$HOME/.local/share/tern-plugins/simul/current
ext_link=$PI_CODING_AGENT_DIR/extensions/simul-spheres.ts
bin_link=$HOME/.local/bin/simul
mkdir -p "$HOME/.local/bin" "$src/spheres/extension" "$src/bin"
touch "$src/spheres/extension/simul-spheres.ts" "$src/bin/simul"
ln -s "$store/spheres/extension/simul-spheres.ts" "$ext_link"
ln -s "$store/spheres/../bin/simul" "$bin_link"
publish 1.6.2
links_run() { sh "$script" run install "$fresh_rel" "$fdata" "$cli" "$1" >/dev/null; }
STUB_BROKEN=1.6.2 links_run 1.6.2
check "a failed update leaves the Spheres link" test "$(readlink "$ext_link")" = "$store/spheres/extension/simul-spheres.ts"
links_run 1.6.2
check "the update with old Spheres links finishes without a message" \
	test "$(field "$fdata/update-run.txt" state):$(field "$fdata/update-run.txt" message)" = done:
check "the Spheres extension follows the installed copy" test "$(readlink "$ext_link")" = "$copy/spheres/extension/simul-spheres.ts"
check "the simul command follows the installed copy" test "$(readlink "$bin_link")" = "$copy/bin/simul"
publish 1.6.3
STUB_BROKEN=1.6.3 links_run 1.6.3
check "an update that rolls back fails at the verify" test "$(field "$fdata/update-run.txt" state):$(field "$fdata/update-run.txt" step)" = failed:verify
check "and leaves the link on the installed copy, which is back" \
	test "$(readlink "$ext_link"):$(sed -n 's/^version = //p' "$copy/plugin.toml")" = "$copy/spheres/extension/simul-spheres.ts:\"1.6.2\""
ln -sfn "$store/spheres/extension/simul-spheres.ts" "$ext_link"
ln -sfn "$store/spheres/../bin/simul" "$bin_link"
chmod a-w "$HOME/.local/bin"
links_run 1.6.3
chmod u+w "$HOME/.local/bin"
check "an update that cannot move a link still ends done, with the reason" \
	test "$(field "$fdata/update-run.txt" state):$(field "$fdata/update-run.txt" message)" = "done:Simul cannot move the link ~/.local/bin/simul to its installed copy"
check "and moves the other link" test "$(readlink "$ext_link")" = "$copy/spheres/extension/simul-spheres.ts"
rm "$ext_link" "$bin_link"

# tools/spheres-links.sh alone, in a HOME with a space.
links=$PWD/tools/spheres-links.sh
lhome="$tmp/links home"
lstore="$lhome/.local/share/tern-plugins/simul"
# Tern's plugin folder is a symlink here: the links keep the path as given.
lcopy="$tmp/tern plugins/simul"
mkdir -p "$tmp/real plugins" && ln -s "real plugins" "$tmp/tern plugins"
for d in "$lcopy" "$lstore/releases/a1"; do
	mkdir -p "$d/bin" "$d/spheres/extension"
	touch "$d/bin/simul" "$d/spheres/extension/simul-spheres.ts"
done
ln -s releases/a1 "$lstore/current"
ext=spheres/extension/simul-spheres.ts
def="$lhome/.omp/agent/extensions/simul-spheres.ts"
prof="$lhome/.omp/profiles/work/agent/extensions/simul-spheres.ts"
picked="$lhome/my extensions/simul-spheres.ts"
lbin="$lhome/.local/bin/simul"
mkdir -p "$(dirname "$def")" "$(dirname "$prof")" "$(dirname "$picked")" "$(dirname "$lbin")"
old_links() {
	ln -sfn "$lstore/current/$ext" "$def"
	ln -sfn "../../../../../.local/share/tern-plugins/simul/current/$ext" "$prof"
	ln -sfn "$lstore/releases/gone/$ext" "$picked"
	ln -sfn "$lstore/current/spheres/../bin/simul" "$lbin"
}
relink() { # [SIMUL_DIR]
	HOME=$lhome PI_CODING_AGENT_DIR= OMP_EXTENSIONS_DIR="$lhome/my extensions" sh "$links" "${1:-$lcopy}" 2>"$tmp/links-err"
}
leads() { test "$(readlink "$1")" = "$2"; }

old_links
relink "$lstore/current"
check "a release folder as the installed copy moves nothing" leads "$picked" "$lstore/releases/gone/$ext"
touch "$tmp/tern plugins/simul.path"
relink
check "a linked Simul moves nothing" leads "$def" "$lstore/current/$ext"
rm "$tmp/tern plugins/simul.path"
check "the links move" relink
check "in omp's agent folder" leads "$def" "$lcopy/$ext"
check "in a named profile, from a relative link" leads "$prof" "$lcopy/$ext"
check "in OMP_EXTENSIONS_DIR, from a dangling release link" leads "$picked" "$lcopy/$ext"
check "and the simul command, from the installer's spheres/.. form" leads "$lbin" "$lcopy/bin/simul"
out=$(relink 2>&1; echo "$?"; cat "$tmp/links-err")
check "a second run does nothing" test "$out" = 0
check "and the links stay" leads "$lbin" "$lcopy/bin/simul"
check "no temporary link is left" test -z "$(find "$lhome" -name '*.new.*')"

own="$lstore/../../../../own checkout/bin/simul"
ln -sfn "$own" "$lbin"
rm "$def" && echo mine >"$def"
relink
check "a link that leaves the release folder through .. stays" leads "$lbin" "$own"
check "a regular file stays" test ! -L "$def" -a "$(cat "$def")" = mine
rm "$def"

old_links
chmod a-w "$(dirname "$lbin")"
relink
status=$?
chmod u+w "$(dirname "$lbin")"
check "a link that cannot move exits 1" test "$status" -eq 1
check "with one line for the user" test "$(cat "$tmp/links-err")" = "Simul cannot move the link ~/.local/bin/simul to its installed copy"
check "and the other links still move" leads "$def" "$lcopy/$ext"
check "and the stuck link stays" leads "$lbin" "$lstore/current/spheres/../bin/simul"

# A run stopped after the clone moved, before the install, must leave a copy
# that still checks as an install, so a second run finishes the update. The
# retry's clone is already ahead: when the new version does not start, the
# installed copy goes back, not the clone's commit. omp runs the installed
# copy's feed, so the retry asks for omp restarts only when the new
# release's feed differs from that copy's.
for pass in KILL TERM KILL-feed KILL-history; do
	sig=${pass%-*}
	crel=$tmp/crash-$pass
	cdata=$tmp/crash-data-$pass
	q clone --branch release "$remote" "$crel"
	ln -sf "$crel/omp/simul-feed.ts" "$PI_CODING_AGENT_DIR/extensions/simul-feed.ts"
	cp "$crel/plugin.toml" "$copy/" && rm -rf "$copy/omp" && cp -R "$crel/omp" "$copy/"
	was=$(sed -n 's/^version = "\(.*\)"/\1/p' "$copy/plugin.toml")
	case $pass in
		KILL) v=1.7.0 feed=0; publish "$v" ;;
		TERM) v=1.7.1 feed=0; publish "$v" ;;
		KILL-history) v=1.7.3 feed=0; echo "history $v" >"$src/omp/history.ts"; publish "$v" ;;
		*) v=1.7.2 feed=1; publish "$v" "" "feed $v" ;;
	esac
	SIMUL_UPDATE_TEST_CRASH=$sig sh "$script" run install "$crel" "$cdata" "$cli" "$v" >/dev/null 2>&1
	check "SIG$sig after the pull leaves the clone ahead" grep -q "^version = \"$v\"" "$crel/plugin.toml"
	out=$(SIMUL_RELEASE_DIR=$crel sh "$script" check "$copy" "$cli" "$cdata")
	check "SIG$sig after the pull still checks as an install" has "$out" "kind=install"
	STUB_BROKEN=$v sh "$script" run install "$crel" "$cdata" "$cli" "$v" >/dev/null
	check "a retry after SIG$sig that does not start fails at the verify" test "$(field "$cdata/update-run.txt" state):$(field "$cdata/update-run.txt" step)" = failed:verify
	check "and puts back Simul $was, the installed copy" grep -q "^message=Simul $v did not start (.*), so Simul $was is back\$" "$cdata/update-run.txt"
	check "Simul $was is installed again after SIG$sig" grep -qx "version = \"$was\"" "$copy/plugin.toml"
	check "the retry after $pass asks for omp restarts only for a changed feed" test "$(field "$cdata/update-run.txt" feed)" = "$feed"
	out=$(SIMUL_RELEASE_DIR=$crel sh "$script" check "$copy" "$cli" "$cdata")
	check "after that rollback, SIG$sig's copy still checks as an install" has "$out" "kind=install"
	sh "$script" run install "$crel" "$cdata" "$cli" "$v" >/dev/null
	check "a second run after SIG$sig finishes" test "$(field "$cdata/update-run.txt" state)" = done
	check "the second run after SIG$sig installs $v" test "$(tail -n 1 "$tmp/installs")" = "--force \"$v\" clean nogit"
	rm -f "$cdata/update-feed"
done

# Only what omp loads asks for a restart, not the history reader beside it.
hrel=$tmp/rules-clone
hdata=$tmp/rules-data
q clone --branch release "$remote" "$hrel"
ln -sf "$hrel/omp/simul-feed.ts" "$PI_CODING_AGENT_DIR/extensions/simul-feed.ts"
cp "$hrel/plugin.toml" "$copy/" && rm -rf "$copy/omp" && cp -R "$hrel/omp" "$copy/"
echo 'history 1.8.0' >"$src/omp/history.ts"
publish 1.8.0
sh "$script" run install "$hrel" "$hdata" "$cli" 1.8.0 >/dev/null
check "a release that changes only the history reader installs" test "$(field "$hdata/update-run.txt" state)" = done
check "and asks for no omp restart" test "$(field "$hdata/update-run.txt" feed)" = 0
echo 'turns 1.8.1' >"$src/omp/turns.ts"
publish 1.8.1
sh "$script" run install "$hrel" "$hdata" "$cli" 1.8.1 >/dev/null
check "a release that changes the feed's rules installs" test "$(field "$hdata/update-run.txt" state)" = done
check "and asks for omp restarts" test "$(field "$hdata/update-run.txt" feed)" = 1
# Without its mark, or the run before would answer for this one.
rm -f "$hdata/update-feed"
echo 'questions 1.8.2' >"$src/omp/questions.ts"
publish 1.8.2
sh "$script" run install "$hrel" "$hdata" "$cli" 1.8.2 >/dev/null
check "a release that changes only the question hub installs" test "$(field "$hdata/update-run.txt" state)" = done
check "and asks for omp restarts too" test "$(field "$hdata/update-run.txt" feed)" = 1

# An invalid companion must never become the source of a forced Simul install.
cp -Rp "$tmp/old-spheres" "$plugins/spheres"
printf 'schema = 1\nid = "simul"\nversion = "1.8.1"\n' >"$src/spheres/plugin.toml"
publish 1.8.3
: >"$tmp/installs"
sh "$script" run install "$hrel" "$hdata" "$cli" 1.8.3 >/dev/null
check "the wrong companion id leaves only the Simul install" test "$(cat "$tmp/installs")" = '--force "1.8.3" clean nogit'
check "the wrong companion id gives a warning" grep -q '^message=.*invalid Spheres manifest' "$hdata/update-run.txt"
check "the previous Spheres stays in place" diff -r "$tmp/old-spheres" "$plugins/spheres"

notes_file=$tmp/CHANGELOG.md
printf '## Changes in 1.6.1\n\n- **A change.** More detail.\n' >"$notes_file"
export SIMUL_UPDATE_NOTES_URL="file://$notes_file"
get_notes() { sh "$script" notes "$@" >"$tmp/notes-out" 2>"$tmp/notes-err"; }
check "the notes download succeeds" get_notes 1.6.1 1.3.0
check "the notes download prints the changelog unchanged" cmp -s "$notes_file" "$tmp/notes-out"

printf '%65536s' '' >"$tmp/notes-prefix"
{ cat "$tmp/notes-prefix"; printf 'X'; } >"$notes_file"
check "long notes download succeeds" get_notes 1.6.1 1.3.0
check "the notes output stops at 64 KiB" cmp -s "$tmp/notes-prefix" "$tmp/notes-out"

# The cap holds also when the server sends more than the asked range.
mkdir "$tmp/norange"
printf '#!/bin/sh\nwhile [ "$1" != --output ]; do shift; done\nprintf "%%70000s" "" >"$2"\n' >"$tmp/norange/curl"
chmod +x "$tmp/norange/curl"
PATH="$tmp/norange:$PATH" get_notes 1.6.1 1.3.0
check "a longer answer is cut at 64 KiB" cmp -s "$tmp/notes-prefix" "$tmp/notes-out"

get_notes '1.6.1/other' 1.3.0
check "a malformed notes version fails" test $? -eq 1
check "a malformed notes version prints nothing" test ! -s "$tmp/notes-out" -a ! -s "$tmp/notes-err"

SIMUL_UPDATE_NOTES_URL="file://$tmp/missing.md" get_notes 1.6.1 1.3.0
check "missing notes exit 1" test $? -eq 1
check "missing notes print nothing" test ! -s "$tmp/notes-out" -a ! -s "$tmp/notes-err"

[ "$failures" -eq 0 ] || { echo "$failures check(s) failed"; exit 1; }
echo "all checks passed"
