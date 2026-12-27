#!/bin/bash
# The scripts of messages between hosts (lib/remote_mail.luau): the claims of an outbox and
# of a wake, and the write into an inbox: whole, private, once, and only for a live omp.
set -euo pipefail
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
for part in POST CLAIM NAME DONE WAKE; do
	sed -n "/^Mail.$part = \[==\[\$/,/^\]==\]\$/p" lib/remote_mail.luau | sed '1d;$d' >"$dir/$part.sh"
	[ -s "$dir/$part.sh" ] || { echo "FAIL no script $part found"; exit 1; }
done
root="$dir/a folder/simul"
post() { printf '%s' "$1" | /bin/sh -c "$(cat "$dir/POST.sh")" simul-mail "$root" sess "$2" "${5:-nas}" "$3" "$4"; }
fail() { echo "FAIL $1"; exit 1; }
count() { find "$root/inbox/sess" -type f | wc -l | tr -d ' '; }

post '{"body":"one $HOME `x`"}' 1-0-1-aa.json aa $$ || fail 'a message was refused'
[ "$(cat "$root/inbox/sess/1-0-1-aa.json")" = '{"body":"one $HOME `x`"}' ] || fail 'the message changed'
[ "$(ls -l "$root/inbox/sess/1-0-1-aa.json" | cut -c1-10)" = '-rw-------' ] || fail 'others can read the message'
rm "$root/inbox/sess/1-0-1-aa.json"
code=0; post two 2-0-2-aa.json aa $$ || code=$?
[ "$code" = 7 ] || fail 'a repeat was no success'
[ "$(count)" = 0 ] || fail 'a message that was read came again'
post two 2-0-3-aa.json aa $$ desk || fail "another host's message was refused"
[ "$(count)" = 1 ] || fail 'the ids of two hosts are one'

( : ) & gone=$!
wait "$gone"
code=0; post three 3-0-3-bb.json bb "$gone" || code=$?
[ "$code" = 4 ] && [ "$(count)" = 1 ] || fail 'an omp that ended got a message'
code=0; post three 3-0-3-aa.json aa "$gone" || code=$?
[ "$code" = 7 ] || fail 'a message that came is unknown once its omp ended'

# A refusal stands, whatever comes later.
code=0; post 'its omp has ended' x bb '' || code=$?
[ "$code" = 6 ] && [ "$(cat "$root/remote/seen/nas/sess~bb/no")" = 'its omp has ended' ] || fail 'a refusal is not kept'
code=0; post three 3-0-4-bb.json bb $$ || code=$?
[ "$code" = 6 ] && [ "$(count)" = 1 ] || fail 'a refused message came later'
code=0; post why x aa '' || code=$?
[ "$code" = 7 ] || fail 'a message that came was refused later'

# The same message at one moment, some calls with a refusal: one answer for all.
for i in 1 2 3 4 5 6; do
	for pid in $$ ''; do
		( code=0; post four "4-0-$i-cc.json" cc "$pid" || code=$?; [ "$code" != 7 ] || code=0; echo "$code" >>"$dir/codes" ) &
	done
done
wait
[ "$(sort -u "$dir/codes" | wc -l | tr -d ' ')" = 1 ] || fail "one message got two answers: $(tr '\n' ' ' <"$dir/codes")"
[ "$(cat "$dir/codes" | head -1)" = 6 ] && want=1 || want=2
[ "$(count)" = "$want" ] || fail 'the answer is not what happened'
rm -f "$root"/inbox/sess/*

# A call that stopped before it moved the message: the next one ends it.
stopped() { mkdir -p "$root/remote/seen/nas/sess~$1"; echo '{"held":1}' >"$root/remote/seen/nas/sess~$1/msg"; : >"$root/remote/seen/nas/sess~$1/key"; }
stopped ff; post again 6-0-1-ff.json ff $$ || fail 'a stopped call blocks its message'
[ "$(count)" = 1 ] && grep -q held "$root/inbox/sess/6-0-1-ff.json" || fail 'the message of a stopped call is lost'
stopped gg; code=0; post why x gg '' || code=$?
[ "$code" = 6 ] && [ "$(count)" = 1 ] && [ "$(cat "$root/remote/seen/nas/sess~gg/why")" = why ] || fail 'a stopped call cannot be refused, with its reason'

touch -t 202001010000 "$root/remote/seen/nas/sess~aa"
post five 5-0-5-dd.json dd $$
[ ! -e "$root/remote/seen/nas/sess~aa" ] && [ -e "$root/remote/seen/nas/sess~ff" ] || fail 'old ids stay'
chmod 500 "$root/inbox/sess"
code=0; post six 6-0-6-ee.json ee $$ 2>/dev/null || code=$?
chmod 700 "$root/inbox/sess"
[ "$code" = 3 ] || fail 'a write that failed counts as delivered'
post six 6-0-7-ee.json ee $$ && grep -q six "$root/inbox/sess/6-0-7-ee.json" || fail 'a write that failed cannot be made again'
[ -z "$(find "$root/remote/seen" -name '.*' -type d)" ] || fail 'a stage folder stays'

for i in 1 2 3 4 5 6; do /bin/sh -c "$(cat "$dir/NAME.sh")" simul-mail "$dir/n/remote" "name$i" & done
wait
first=$(cat "$dir/n/remote/id")
/bin/sh -c "$(cat "$dir/NAME.sh")" simul-mail "$dir/n/remote" other || true
[ -n "$first" ] && [ "$(cat "$dir/n/remote/id")" = "$first" ] && [ "$(ls -A "$dir/n/remote")" = id ] || fail 'the name of a host changed'

# Two calls for one wake: the first has read the old claim and stands still, and all that it
# left on disk looks old. The other one must not take its place.
wake() { /bin/sh -c "$(cat "$dir/WAKE.sh")" simul-mail "$dir/w/wake" sess "$1" "$2"; }
mkdir "$dir/minimal"
ln -s /bin/mkdir "$dir/minimal/mkdir"
script=$(cat "$dir/WAKE.sh")
no_lock=0
PATH="$dir/minimal" /bin/sh -c "$script" simul-mail "$dir/w/wake" sess '' old || no_lock=$?
[ "$no_lock" = 4 ] && [ ! -e "$dir/w/wake/sess" ] || fail 'missing lock tools must refuse before claiming a wake'
wake '' old || fail 'the first claim of a wake was refused'
mkdir "$dir/slow"; mkfifo "$dir/at" "$dir/go"
cat >"$dir/slow/cat" <<EOF
#!/bin/sh
out=\$(/bin/cat "\$@")
echo held >"$dir/at"
read -r _ <"$dir/go"
printf %s "\$out"
EOF
chmod +x "$dir/slow/cat"
exec 8<>"$dir/at"
(
	code=0
	PATH="$dir/slow:$PATH" /bin/sh -c "$script" simul-mail "$dir/w/wake" sess old first || code=$?
	echo "$code" >"$dir/first"
	echo ended >&8
) &
read -r state <&8
[ "$state" = held ] || fail 'the first call ended before it read the claim'
find "$dir/w" -mindepth 1 -exec touch -t 202001010000 {} +
second=0; wake old second || second=$?
release=0; wake old '' || release=$?
echo >"$dir/go"
wait
exec 8>&-
[ "$(cat "$dir/first")" = 0 ] && [ "$second" = 1 ] || fail "two calls for one wake ended with $(cat "$dir/first") and $second"
[ "$release" = 1 ] || fail 'a release ignored the wake lock'
[ "$(cat "$dir/w/wake/sess")" = first ] || fail 'the claim is not that of the call that won'
code=0; wake old third || code=$?
[ "$code" = 1 ] || fail 'a claim that another call replaced was taken'
wake first third || fail 'a claim whose time is over blocks the next wake'
code=0; wake first '' || code=$?
[ "$code" = 1 ] && [ "$(cat "$dir/w/wake/sess")" = third ] || fail 'a late release removed another claim'
wake third '' && [ ! -e "$dir/w/wake/sess" ] || fail 'the owner could not release its claim'

mkdir "$dir/out box"; cd "$dir/out box"
echo a >1-1-1-a.json; echo b >2-1-1-b.json
/bin/sh -c "$(cat "$dir/CLAIM.sh")" simul-mail "$dir/out box" 1-1-1-a.json gone.json || fail 'a message that its sender took back stops the others'
[ "$(ls | tr '\n' ' ')" = '1-1-1-a.json.sent 2-1-1-b.json ' ] || fail 'the claim took the wrong files'

answer() { /bin/sh -c "$(cat "$dir/DONE.sh")" simul-mail "$dir/out box" "$@"; }
for i in 1 2 3 4; do answer 1-1-1-a.json "{\"n\":$i}" 3-1-1-c.json '{}' & done
wait
[ "$(ls -A | tr '\n' ' ')" = '1-1-1-a.json.done 2-1-1-b.json ' ] || fail 'an answer is not alone, or one came for no message'
first=$(cat 1-1-1-a.json.done)
echo x >1-1-1-a.json.sent; answer 1-1-1-a.json '{"n":9}'
[ "$(cat 1-1-1-a.json.done)" = "$first" ] && [ ! -e 1-1-1-a.json.sent ] || fail 'a later answer took the place of the first'
echo 'ok the scripts of messages between hosts'
