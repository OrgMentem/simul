#!/bin/bash
# Runs the scripts of lib/keep_awake.luau with a stub Tern CLI: which panes
# each pins, in which window, and that the pins go after an unload only when
# no other host took over.
set -u
cd "$(dirname "$0")/.." || exit 1
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
script=$(luau tests/helpers/keep_awake_script.luau -a SCRIPT) || exit 1
release=$(luau tests/helpers/keep_awake_script.luau -a RELEASE) || exit 1
cat >"$tmp/tern" <<EOF
#!/bin/sh
printf '%s|%s|%s|%s|%s\n' "\$1" "\$2" "\$3" "\$4" "\$5" >>"$tmp/calls"
[ "\$2" != 9 ]
EOF
chmod +x "$tmp/tern"
failures=0
check() {
	if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: $2"; failures=1; fi
}

out=$(/bin/sh -c "$script" sh "$tmp/tern" "" on:1 off:2)
check "one command for each pane, in the first window" "$? $out $(cat "$tmp/calls")" "0 1
2 keep-awake|1|on|--window|
keep-awake|2|off|--window|"
: >"$tmp/calls"
out=$(/bin/sh -c "$script" sh "$tmp/tern" 3 on:9 on:1)
check "a failure is reported and the rest still run" "$? $out $(cat "$tmp/calls")" "1 1 keep-awake|9|on|--window|3
keep-awake|1|on|--window|3"

# Runs the release with the owner file as given ("-": none); prints its calls.
released() {
	rm -f "$tmp/owner" "$tmp/calls"; : >"$tmp/calls"
	[ "$1" = - ] || printf '%s' "$1" >"$tmp/owner"
	/bin/sh -c "$release" sh 0 "$tmp/owner" mine "$tmp/tern" :1 2:7
	for _ in $(seq 50); do [ "$(wc -l <"$tmp/calls")" -ge 2 ] && break; sleep 0.02; done
	cat "$tmp/calls"
}
gone="keep-awake|1|off|--window|
keep-awake|7|off|--window|2"
check "no host took over: the pins go" "$(released mine)" "$gone"
check "Simul's data is gone: the pins go" "$(released -)" "$gone"
check "another host took over: the pins stand" "$(released other)" ""
# A host that takes over while the pins go keeps the rest.
printf '#!/bin/sh\nprintf "%%s\\n" "$2" >>"%s/calls"\nprintf other >"%s/owner"\n' "$tmp" "$tmp" >"$tmp/tern"
check "a host that takes over midway keeps the rest" "$(released mine)" "1"
exit $failures
