#!/bin/bash
# tools/shots.sh reads its argument before it stops, starts or shoots anything:
# --help prints the modes and where each writes, an unknown mode or a second
# argument is an error, and none of them touches the sandbox or docs/. A real
# mode still reaches the sandbox (its first call is `stop`). The script runs
# from a copy in a fake checkout, with a stub tern-sandbox under a fake $HOME
# that logs its calls and fails `start`, so nothing real runs. Exits non-zero
# when a check fails.
set -u
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d "${TMPDIR:-/tmp}/shots-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT

failures=0
check() {
	if [ "$2" = ok ]; then
		echo "ok   $1"
	else
		echo "FAIL $1${3:+: $3}"
		failures=$((failures + 1))
	fi
}

# code and native copy prototype/files into a scratch folder before they start.
mkdir -p "$T/co/tools" "$T/co/prototype/files" "$T/home/@dev/tern-plugins/tools"
cp tools/shots.sh "$T/co/tools/shots.sh"
cat >"$T/home/@dev/tern-plugins/tools/tern-sandbox" <<EOF
#!/bin/bash
echo "\$*" >>"$T/calls"
for a in "\$@"; do [ "\$a" = start ] && exit 1; done
exit 0
EOF
chmod +x "$T/home/@dev/tern-plugins/tools/tern-sandbox"

# shots ARG…: the script's exit status; its output in $T/out and $T/err.
shots() {
	rm -f "$T/calls"
	HOME="$T/home" /bin/bash "$T/co/tools/shots.sh" "$@" >"$T/out" 2>"$T/err"
}
untouched() { [ ! -e "$T/calls" ] && [ ! -e "$T/co/docs" ] && echo ok || echo bad; }

for flag in --help -h; do
	shots "$flag"
	rc=$?
	check "$flag prints the modes and exits 0" \
		"$([ "$rc" -eq 0 ] && grep -q '^usage: tools/shots.sh' "$T/out" && grep -q 'split-beside-shell.png' "$T/out" && grep -q 'widget.png' "$T/out" && echo ok || echo bad)" "$rc"
	check "$flag stops and starts no sandbox and writes nothing" "$(untouched)" "$(cat "$T/calls" 2>/dev/null)"
done

# An empty argument is not the default capture: it is refused like any other.
for bad in nativ --halp help ""; do
	shots "$bad"
	rc=$?
	check "an unknown mode '$bad' is an error with the usage" \
		"$([ "$rc" -eq 2 ] && grep -q "unknown mode '$bad'" "$T/err" && grep -q '^usage: tools/shots.sh' "$T/err" && echo ok || echo bad)" "$rc"
	check "an unknown mode '$bad' stops and starts no sandbox and writes nothing" "$(untouched)" "$(cat "$T/calls" 2>/dev/null)"
done

shots rail native
rc=$?
check "a second argument is an error" "$([ "$rc" -eq 2 ] && grep -q 'at most one mode' "$T/err" && echo ok || echo bad)" "$rc"
check "a second argument stops and starts no sandbox and writes nothing" "$(untouched)" "$(cat "$T/calls" 2>/dev/null)"

for mode in "" asks dialog rail active idle cold crews new-agent settings stream native widget case code layers; do
	shots ${mode:+"$mode"}
	check "${mode:-no mode} reaches the sandbox: its first call is stop" \
		"$([ "$(head -n 1 "$T/calls" 2>/dev/null | awk '{print $NF}')" = stop ] && echo ok || echo bad)" "$(head -n 1 "$T/calls" 2>/dev/null)"
done

[ "$failures" -eq 0 ]
