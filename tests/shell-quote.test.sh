#!/bin/bash
# simul.shell_quote: every hostile word (a backslash, a quote, `;open -a ...`,
# a dollar, an empty word) reads back as itself in POSIX shells, by fish's rules
# (a backslash inside single quotes is an escape there) and in fish when it is
# installed. Exits non-zero when a check fails.
set -u
cd "$(dirname "$0")/.." || exit 1

failures=0
check() {
	if [ "$2" = ok ]; then
		echo "ok   $1"
	else
		echo "FAIL $1${3:+: $3}"
		failures=$((failures + 1))
	fi
}

shells=(/bin/sh /bin/bash)
[ -x /bin/zsh ] && shells+=("/bin/zsh -f")
command -v fish >/dev/null && shells+=("fish --no-config")
quoted=$(luau tests/helpers/quote_words.luau) || { echo "FAIL cannot run the quote helper"; exit 1; }
for sh_cmd in "${shells[@]}"; do
	bad=0
	while read -r fmt q; do
		# shellcheck disable=SC2059
		want=$(printf "$fmt")
		got="w$($sh_cmd -c "printf '%s' $q")"
		[ "$got" = "$want" ] || { bad=1; echo "  $sh_cmd: $q gave [$got], not [$want]"; }
	done <<< "$quoted"
	check "shell_quote: every hostile word is one word in ${sh_cmd%% *}" "$([ "$bad" = 0 ] && echo ok || echo bad)"
done

# fish is not always installed: read each quoted word by fish's rules instead.
# Outside quotes a backslash makes the next character plain; inside single
# quotes only \' and \\ are escapes.
fish_reads() {
	Q=$1 awk 'BEGIN {
		q = ENVIRON["Q"]
		n = length(q); out = ""; inq = 0
		for (i = 1; i <= n; i++) {
			c = substr(q, i, 1)
			if (inq) {
				if (c == "\\" && (substr(q, i + 1, 1) == "\\" || substr(q, i + 1, 1) == "\047")) { out = out substr(q, i + 1, 1); i++ }
				else if (c == "\047") inq = 0
				else out = out c
			} else if (c == "\047") inq = 1
			else if (c == "\\") { out = out substr(q, i + 1, 1); i++ }
			else out = out c
		}
		printf "%s", out
	}'
}
bad=0
while read -r fmt q; do
	# shellcheck disable=SC2059
	want=$(printf "$fmt")
	got="w$(fish_reads "$q")"
	[ "$got" = "$want" ] || { bad=1; echo "  fish rules: $q gave [$got], not [$want]"; }
done <<< "$quoted"
check "shell_quote: every hostile word is one word by fish's rules" "$([ "$bad" = 0 ] && echo ok || echo bad)"

if [ "$failures" -gt 0 ]; then
	echo "$failures failed"
	exit 1
fi
echo "all passed"
