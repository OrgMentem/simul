#!/bin/bash
# The run layer's reader (lib/run_layer.luau READER) on real folders: names,
# byte counts, lock files without content, a folder that is gone, and one that
# hangs under the time limit (lib/deadline.luau).
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL $1"; exit 1; }

reader=$(luau tests/helpers/print_reader.luau -a reader)
wrapper=$(luau tests/helpers/print_reader.luau -a wrapper)

mkdir -p "$tmp/a b/docs" "$tmp/slow"
printf '{"name":"é"}' > "$tmp/a b/package.json"
printf 'lock' > "$tmp/a b/yarn.lock"
printf 'zensical\n\n' > "$tmp/a b/docs/requirements.txt"
printf 'x' > "$tmp/slow/justfile"

want=$'f 10 docs/requirements.txt\nzensical\n\nf 13 package.json\n{"name":"é"}f 0 yarn.lock\ne\ne'
got=$(/bin/sh -c "$reader" sh "$tmp/a b" "$tmp/gone")
[ "$got" = "$want" ] || fail "the reader's output: $got"
echo "ok   the reader gives each file with its bytes, and an end for each folder"

# `head` can fail after a partial read or hang in one folder.
mkdir "$tmp/bin" "$tmp/broken"
printf 'docs' > "$tmp/broken/mkdocs.yml"
printf '{}' > "$tmp/broken/package.json"
cat > "$tmp/bin/head" <<'SH'
#!/bin/sh
case "$3" in
	*/broken/package.json) printf '{'; exit 1 ;;
	*/slow/justfile) exec sleep 300 ;;
esac
exec /usr/bin/head "$@"
SH
chmod +x "$tmp/bin/head"
got=$(PATH="$tmp/bin:$PATH" /bin/sh -c "$reader" sh "$tmp/broken" "$tmp/a b" "$tmp/gone")
[ "$got" = $'f 4 mkdocs.yml\ndocsx\n'"$want" ] || fail "the reader after a failed file: $got"
echo "ok   a failed file marks only its folder and the reader continues"

status=0
start=$SECONDS
got=$(PATH="$tmp/bin:$PATH" /usr/bin/perl -e "$wrapper" 6000 /bin/sh -c "$reader" sh "$tmp/a b" "$tmp/slow" "$tmp/gone") || status=$?
[ "$status" = 211 ] || fail "the limit's status: $status"
[ $((SECONDS - start)) -lt 120 ] || fail "the limit held: $((SECONDS - start)) s"
[ "$got" = "${want%$'\ne'}" ] || fail "what was read before the hang: $got"
echo "ok   a folder that hangs costs the limit, and the folders before it are read"
