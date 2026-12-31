#!/bin/bash
# tools/remote-install and the package's install.sh, with a stub `ssh` that
# runs the command in a temporary home and a stub `tern` that keeps its plugins
# there: a first install, an update with and without a new feed, each failure
# with what was there put back, two installs at once, and what it must not touch.
set -u
cd "$(dirname "$0")/.." || exit 1
tmp=$(mktemp -d) || exit 1
tmp=$(cd -P "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
failures=0
check() { # name, then a command that must succeed
	local name=$1
	shift
	if "$@"; then echo "ok   $name"; else echo "FAIL $name"; printf '%s\n' "$out"; failures=$((failures + 1)); fi
}
says() { printf '%s\n' "$out" | grep -qF -- "$1"; }
unset OMP_PROFILE PI_PROFILE PI_CONFIG_DIR PI_CODING_AGENT_DIR OMP_EXTENSIONS_DIR XDG_DATA_HOME

# This tree at two versions, as two releases.
for v in 1.0.0 2.0.0; do
	mkdir -p "$tmp/$v"
	cp -R lib omp tools "$tmp/$v/"
	sed "s/^version = .*/version = \"$v\"/" plugin.toml >"$tmp/$v/plugin.toml"
done

mkdir "$tmp/bin"
cat >"$tmp/bin/ssh" <<'SH'
#!/bin/sh
[ "$1 $2 $3" = "-T -- far" ] || { echo "ssh got: $1 $2 $3" >&2; exit 1; }
export HOME="$FAR"
[ -z "${CUT:-}" ] || { head -c "$CUT" | "${LOGIN:-sh}" -c "$4"; exit; }
exec "${LOGIN:-sh}" -c "$4"
SH
# As Tern 1.0: `list --json` prints a plugin's lenses with their own ids.
cat >"$tmp/bin/tern" <<'SH'
#!/bin/sh
dir=${PLUGINS:-$HOME/tern/plugins}
case "$*" in
	ls) [ -z "${NO_DAEMON:-}" ] ;;
	"plugin dir") echo "$dir" ;;
	"plugin install "*)
		version=$(sed -n 's/^version = "\(.*\)"$/\1/p' "$3/plugin.toml")
		if [ "${PAUSE:-}" = "$version" ]; then
			: >"$FAR/paused"
			while [ ! -e "$FAR/go" ]; do sleep 0.05; done
		fi
		case " ${REFUSE:-} " in *" $version "*) exit 1 ;; esac
		[ ! -e "$dir/simul" ] || [ "${4:-}" = --force ] || exit 1
		rm -rf "$dir/simul"; mkdir -p "$dir"; cp -R "$3" "$dir/simul" || exit 1
		[ "${PARTIAL:-}" != "$version" ] || rm "$dir/simul/omp/turns.ts" ;;
	"plugin remove simul") rm -rf "$dir/simul" ;;
	"plugin list"*)
		printf '{\n  "plugins": [\n    {\n      "id": "other",\n      "version": "9.9.9",\n      "lenses": [\n        {\n          "id": "simul"\n        }\n      ],\n      "status": "ready"\n    }'
		version=${ELSEWHERE:-}
		[ ! -e "$dir/simul" ] || version=$(sed -n 's/^version = "\(.*\)"$/\1/p' "$dir/simul/plugin.toml")
		if [ -n "$version" ]; then
			status='"ready"'
			[ "${BREAK:-}" != "$version" ] || status='{
        "failed": "no"
      }'
			printf ',\n    {\n      "id": "simul",\n      "version": "%s",\n      "status": %s\n    }' "$version" "$status"
		fi
		printf '\n  ]\n}\n'
		[ "${LIST_ERROR:-none}" != "$version" ] ;;
	*) echo "tern got: $*" >&2; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/ssh" "$tmp/bin/tern"
export PATH=$tmp/bin:$PATH FAR

new_host() {
	FAR=$(mktemp -d "$tmp/far 'host.XXXXXX")
	plugins=$FAR/tern/plugins link=$FAR/.omp/agent/extensions/simul-feed.ts
}
install() { out=$("$tmp/$1/tools/remote-install" far 2>&1); code=$?; }
at() { grep -qx "version = \"$1\"" "$plugins/simul/plugin.toml"; }
linked() { [ "$(readlink "$link")" = "$plugins/simul/omp/simul-feed.ts" ] && [ -f "$link" ]; }
clean() { [ "$(ls -A "$FAR/tern")" = plugins ]; } # no lock, no backup
full() { printf 'id = "simul"\nname = "Simul"\nversion = "1.0.0"\n'; }

new_host
install 1.0.0
check "a first install ends well" [ "$code" = 0 ]
check "it is in Tern" at 1.0.0
check "omp loads the feed from Tern's copy" linked
check "it says that Tern loaded it" says "Simul 1.0.0 is ready"
check "it asks for a restart of omp" says "Restart the omp sessions"
check "it leaves no lock and no backup" clean
names_tern() { [ "$(cat "$plugins/simul/tern-cli")" = "$1" ]; }
check "it names the tern on PATH for the service" names_tern "$tmp/bin/tern"

# Another tern comes first on PATH: only an update that holds changes the name.
custom="$tmp/custom bin"
mkdir "$custom"
cp "$tmp/bin/tern" "$custom/tern"
plain=$PATH
PATH=$custom:$PATH
export BREAK=2.0.0
install 2.0.0
unset BREAK
check "a failed update keeps the older version" at 1.0.0
check "a failed update keeps the older version's tern" names_tern "$tmp/bin/tern"
install 1.0.0
check "an install from a custom path ends well" [ "$code" = 0 ]
check "it names the tern of the custom path" names_tern "$custom/tern"
PATH=$plain

install 2.0.0
check "an update ends well" [ "$code" = 0 ]
check "the update is in Tern" at 2.0.0
check "the link stays" linked
check "the same feed needs no restart" says "needs no restart of omp"
check "the update leaves no lock and no backup" clean

echo '// newer' >>"$tmp/1.0.0/omp/turns.ts"
install 1.0.0
check "a changed feed asks for a restart" says "Restart the omp sessions"

for how in REFUSE BREAK PARTIAL LIST_ERROR; do
	export "$how=2.0.0"
	install 2.0.0
	unset "$how"
	check "$how: the update fails" [ "$code" = 1 ]
	check "$how: the older version is back" at 1.0.0
	check "$how: omp still loads it" linked
	check "$how: the rules of the old feed are back" cmp -s "$plugins/simul/omp/turns.ts" "$tmp/1.0.0/omp/turns.ts"
	check "$how: it says so" says "The files of Simul 1.0.0 are back"
	check "$how: it says that Tern loaded them" says "Tern there has loaded them."
	check "$how: it leaves no lock and no backup" clean
done

# The connection is gone: every message fails, and the way back must not.
mkdir "$tmp/new"
"$tmp/2.0.0/tools/remote-package" "$tmp/new/remote-simul" >/dev/null
out=$( (HOME=$FAR BREAK=2.0.0 sh "$tmp/new/remote-simul/install.sh" 2>&1; echo $? >"$tmp/code") | :; cat "$tmp/code")
check "without a connection, the older version is back" at 1.0.0
check "without a connection, it leaves no lock and no backup" clean

# An older version that Tern did not load before either.
export BREAK=1.0.0 REFUSE=2.0.0
install 2.0.0
unset BREAK REFUSE
check "an older version that does not load has its files back" says "The files of Simul 1.0.0 are back"
check "it says that Tern did not load them" says "Tern there has NOT loaded them"

export BREAK=2.0.0 REFUSE=1.0.0
install 2.0.0
unset BREAK REFUSE
check "a way back that fails says so" says "Simul 1.0.0 is NOT back"
check "it does not claim the opposite" eval '! says "are back"'
check "the new version is still there" at 2.0.0
again=$(printf '%s\n' "$out" | sed -n 's/.*Run there: //p')
(export HOME=$FAR && eval "$again")
check "the command that it gives brings the older version back" at 1.0.0

# The first install waits in Tern while the second one starts.
new_host
install 1.0.0
(PAUSE=2.0.0 "$tmp/2.0.0/tools/remote-install" far >"$FAR/first" 2>&1) &
for _ in $(seq 100); do [ ! -e "$FAR/paused" ] || break; sleep 0.05; done
install 1.0.0
check "a second install at the same time stops" [ "$code" = 1 ]
check "it says why" says "Another install of Simul runs"
mkdir "$FAR/other"
ln -s "$plugins" "$FAR/other/plugins"
export PLUGINS=$FAR/other/plugins
install 1.0.0
unset PLUGINS
check "so does one that has another name for the folder" says "Another install of Simul runs"
: >"$FAR/go"
wait
out=$(cat "$FAR/first")
check "the first one ends well" says "Simul 2.0.0 is ready"
check "its version is in Tern" at 2.0.0
check "both leave no lock and no backup" clean

new_host
export BREAK=1.0.0
install 1.0.0
unset BREAK
check "a failed first install fails" [ "$code" = 1 ]
check "it leaves no plugin" [ ! -e "$plugins/simul" ]
check "it leaves no link" [ ! -L "$link" ]
check "a failed first install leaves no lock and no backup" clean

# A package folder of the way by hand before this command, behind a relative link.
new_host
mkdir -p "$FAR/share/kept" "$(dirname "$link")"
"$tmp/1.0.0/tools/remote-package" "$FAR/share/kept/x" >/dev/null
ln -s kept/x "$FAR/share/remote-simul"
ln -s ../../../share/remote-simul/omp/simul-feed.ts "$link"
export BREAK=2.0.0
install 2.0.0
unset BREAK
check "a failed update leaves the feed link as it was" [ "$(readlink "$link")" = ../../../share/remote-simul/omp/simul-feed.ts ]
check "the feed it names is there" [ -f "$link" ]
install 2.0.0
check "the next one links Tern's copy" linked
check "a feed that differs from the linked one asks for a restart" says "Restart the omp sessions"
check "the older folder stays" [ -f "$FAR/share/remote-simul/plugin.toml" ]

# omp's extensions folder is itself a link: a relative feed link starts at its target.
new_host
mkdir -p "$FAR/dots/omp/extensions" "$FAR/dots/kept" "$FAR/.omp/agent"
"$tmp/2.0.0/tools/remote-package" "$FAR/dots/kept/x" >/dev/null
ln -s "$FAR/dots/omp/extensions" "$FAR/.omp/agent/extensions"
ln -s ../../kept/x/omp/simul-feed.ts "$link"
install 2.0.0
check "a linked extensions folder with a relative link updates" [ "$code" = 0 ]
check "it compares the feed that omp used" says "needs no restart of omp"
check "a linked extensions folder gets the new link" linked

# The previous link can name a different feed beside the current one.
new_host
mkdir -p "$(dirname "$link")"
"$tmp/2.0.0/tools/remote-package" "$FAR/kept" >/dev/null
echo '// earlier feed' >"$FAR/kept/omp/previous.ts"
ln -s "$FAR/kept/omp/previous.ts" "$link"
install 2.0.0
check "a different feed beside the same one asks for a restart" says "Restart the omp sessions"

for place in simul simul-local a-simul; do
	new_host
	mkdir -p "$plugins/$place"
	full >"$plugins/$place/plugin.toml"
	install 2.0.0
	check "a full Simul in $place stops it" [ "$code" = 1 ]
	check "the full Simul in $place stays" grep -qx 'name = "Simul"' "$plugins/$place/plugin.toml"
	check "nothing else came beside $place" [ "$(ls -A "$plugins")" = "$place" ]
done
for name in simul other; do
	new_host
	mkdir -p "$plugins" "$FAR/dev"
	full >"$FAR/dev/plugin.toml"
	echo "$FAR/dev" >"$plugins/$name.path"
	install 2.0.0
	check "a Simul linked as $name.path stops it" says "has another Simul"
	check "nothing came beside $name.path" [ "$(ls -A "$plugins")" = "$name.path" ]
done
new_host
export ELSEWHERE=1.0.0
install 2.0.0
unset ELSEWHERE
check "a Simul that only Tern knows stops it" says "is not in $plugins"

new_host
mkdir -p "$(dirname "$link")"
echo mine >"$link"
install 2.0.0
check "a feed file that is no link stops it" says "is not a link"
check "that file stays" [ "$(cat "$link")" = mine ]
check "nothing is installed" [ ! -e "$plugins/simul" ]

new_host
export NO_DAEMON=1
install 2.0.0
unset NO_DAEMON
check "without a Tern that runs, it does not say ready" eval '! says "is ready"'
check "it says when Tern loads it" says "loads it when it starts"

new_host
export CUT=51200
install 2.0.0
unset CUT
check "a cut package stops it" says "did not arrive whole"
check "a cut package installs nothing" [ ! -e "$plugins" ]
for shell in csh fish zsh; do
	command -v "$shell" >/dev/null || { echo "skipped: no $shell"; continue; }
	new_host
	export LOGIN=$shell
	install 2.0.0
	unset LOGIN
	check "it works from the login shell $shell" at 2.0.0
done

new_host
mkdir "$FAR/quoted \"temp\""
TMPDIR="$FAR/quoted \"temp\"" install 2.0.0
check "a quoted temporary path does not prevent the install" at 2.0.0
check "both sides remove their temporary folders" test -z "$(ls -A "$FAR/quoted \"temp\"")"

# A failed package build leaves room for the next try at the same path.
mv "$tmp/2.0.0/omp/turns.ts" "$tmp/turns.ts"
out=$("$tmp/2.0.0/tools/remote-package" "$tmp/retry" 2>&1)
check "a missing feed dependency fails without leaving a package" test $? -ne 0 -a ! -e "$tmp/retry"
mv "$tmp/turns.ts" "$tmp/2.0.0/omp/"
check "a second attempt can use the same folder" "$tmp/2.0.0/tools/remote-package" "$tmp/retry"
new_host
install 1.0.0
cp "$tmp/1.0.0/omp/turns.ts" "$tmp/retry/omp/turns.ts"
out=$(HOME=$FAR sh "$tmp/retry/install.sh" 2>&1)
check "a mixed package fails before replacing the installed package" test $? -ne 0
check "a mixed package leaves the old version" at 1.0.0
cp "$tmp/2.0.0/omp/turns.ts" "$tmp/retry/omp/turns.ts"
rm "$tmp/retry/lib/remote_mail.luau"
out=$(HOME=$FAR sh "$tmp/retry/install.sh" 2>&1)
check "a partial hand copy fails before replacing the installed package" test $? -ne 0
check "a partial hand copy leaves the old version" at 1.0.0
check "a partial hand copy leaves the old feed" linked
check "a partial hand copy leaves no lock and no backup" clean

# By hand: the folder is copied, its own install.sh runs, and the folder goes.
new_host
out=$(HOME=$FAR sh "$tmp/new/remote-simul/install.sh" 2>&1)
check "by hand, the folder stays as it came" [ ! -e "$tmp/new/remote-simul/tern-cli" ]
rm -rf "$tmp/new"
check "by hand, it is in Tern" at 2.0.0
check "by hand, omp loads the feed without the folder" linked

out=$("$tmp/2.0.0/tools/remote-install" -oProxyCommand=x 2>&1)
check "an option is no host" says "usage"
[ "$failures" = 0 ]
