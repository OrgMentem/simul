#!/bin/bash
# Runs the closed-session index's scripts (lib/archive.luau STAT_SCRIPT and
# READ_SCRIPT) on synthetic omp session files in a temporary directory, then
# reads their output with Archive.apply_stat and Archive.apply_read under the
# plain `luau` CLI: the title slot, a header title, a first prompt past a
# 40 KB memory-recall entry, a session with no title and no message (left
# out), the folder from the header, a changed file read again, a deleted file
# gone, the search over title, prompt and folder, live files left out, and
# the cache file round trip. Exits non-zero when a check fails. Synthetic
# lines only.
set -u
cd "$(dirname "$0")/.." || exit 1

# Inside tests/, so the generated Luau check can require ../../lib/archive.
tmp=$(mktemp -d "$PWD/tests/.archive.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT
stat_script=$(luau tests/helpers/archive_script.luau -a STAT_SCRIPT) || { echo "FAIL cannot print the stat script"; exit 1; }
read_script=$(luau tests/helpers/archive_script.luau -a READ_SCRIPT) || { echo "FAIL cannot print the read script"; exit 1; }
case "$(uname)" in Darwin) os=macos ;; *) os=linux ;; esac

failures=0
s="$tmp/sessions"
mkdir -p "$s/-w-ledger" "$s/-w-scratch"
one="$s/-w-ledger/2026-11-05T02-42-17-496Z_0001.jsonl"
two="$s/-w-scratch/2026-11-04T10-00-00-000Z_0002.jsonl"
empty="$s/-w-scratch/2026-11-03T10-00-00-000Z_0003.jsonl"
{
	printf '%s\n' '{"type":"title","v":1,"title":"LEDGER: Split the import","source":"auto","pad":"    "}'
	printf '%s\n' '{"type":"session","version":3,"id":"0001","cwd":"/w/ledger"}'
	printf '%s\n' '{"type":"message","message":{"role":"user","content":"The nightly cron\nimport takes 40 minutes"}}'
} > "$one"
{
	printf '%s\n' '{"type":"session","version":3,"id":"0002","cwd":"/w/scratch","title":"Try a parser"}'
	printf '{"type":"custom","customType":"memory_recall","data":{"text":"%s"}}\n' "$(head -c 40000 /dev/zero | tr '\0' 'm')"
	printf '%s\n' '{"type":"message","message":{"role":"user","content":[{"type":"image"},{"type":"text","text":"Compare two \"cron\" parsers"}]}}'
} > "$two"
printf '%s\n' '{"type":"session","version":3,"id":"0003","cwd":"/w/scratch"}' > "$empty"
touch -t 202611050242 "$one"
touch -t 202611041000 "$two"
touch -t 202611031000 "$empty"

/bin/sh -c "$stat_script" sh "$s" "$os" > "$tmp/stat1"
printf '%s\n' "$one" "$two" "$empty" | READ_SCOPE="$s/" READ_WORK="$tmp/read-work" /bin/sh -c '. ./tests/helpers/byte-reads.sh
'"$read_script" sh 400 > "$tmp/read1"
printf '%s\n' "$s/gone.jsonl" | /bin/sh -c "$read_script" sh 400 > "$tmp/read3"
mkdir -p "$s/-w-locked" && chmod 000 "$s/-w-locked"
if /bin/sh -c "$stat_script" sh "$s" "$os" > /dev/null 2>&1; then echo "FAIL a listing that fails exits non-zero"; failures=$((failures + 1)); else echo "ok   a listing that fails exits non-zero"; fi
chmod 755 "$s/-w-locked" && rmdir "$s/-w-locked"
{
	printf '%s\n' '{"type":"title","v":1,"title":"LEDGER: Split the import job","source":"auto","pad":"    "}'
	printf '%s\n' '{"type":"session","version":3,"id":"0001","cwd":"/w/ledger"}'
} > "$one"
touch -t 202611060900 "$one"
rm "$two"
/bin/sh -c "$stat_script" sh "$s" "$os" > "$tmp/stat2"
printf '%s\n' "$one" | /bin/sh -c "$read_script" sh 400 > "$tmp/read2"

if [ "$(wc -l < "$tmp/stat1" | tr -d ' ')" = 3 ]; then echo "ok   the stat lists the three sessions"; else echo "FAIL the stat lists the three sessions"; failures=$((failures + 1)); fi
if awk '{ n++; bytes += $1 } END { exit !(n == 3 && bytes <= 3 * 4096) }' "$tmp/read-work"; then
	echo "ok   three headers read within the byte cap"
else
	echo "FAIL three headers read within the byte cap"
	failures=$((failures + 1))
fi

{
	printf 'local Archive = require("../../lib/archive")\nlocal json = require("../helpers/json")\n'
	printf 'local stat1, read1 = [==[\n%s\n]==], [==[\n%s\n]==]\n' "$(cat "$tmp/stat1")" "$(cat "$tmp/read1")"
	printf 'local stat2, read2 = [==[\n%s\n]==], [==[\n%s\n]==]\n' "$(cat "$tmp/stat2")" "$(cat "$tmp/read2")"
	cat <<EOF
local function say(name, ok) print((if ok then "ok   " else "FAIL ") .. name) end
local one, two, empty = "$one", "$two", "$empty"
Archive.reset()
Archive.apply_stat(stat1, 1000)
local batch = Archive.batch()
say("every new file waits to be read, newest first", batch ~= nil and #batch == 3 and batch[1] == one and batch[3] == empty)
Archive.apply_read(read1, batch :: any, json.decode)
local a, b = Archive.lookup(one), Archive.lookup(two)
say("the title slot names a session", a ~= nil and a.title == "LEDGER: Split the import" and a.cwd == "/w/ledger")
say("the first prompt, one line", a ~= nil and a.prompt == "The nightly cron import takes 40 minutes")
say("a header title, and a prompt past a 40 KB entry", b ~= nil and b.title == "Try a parser" and b.prompt == 'Compare two "cron" parsers' and b.cwd == "/w/scratch")
say("a session with no title and no message is left out", Archive.lookup(empty) == nil and not Archive.reading())
local words = { "cron" }
local hits = Archive.matches(words, 1000)
say("the search matches title, prompt and folder, newest first", #hits == 2 and hits[1].file == one and hits[2].file == two)
say("every word must match", #Archive.matches({ "cron", "parsers" }, 1000) == 1 and #Archive.matches({ "scratch" }, 1000) == 1)
say("a folder out of view is left out", #Archive.matches(words, 1000, function(cwd) return cwd ~= "/w/scratch" end) == 1)
Archive.live({ "/elsewhere/" .. string.match(one, "([^/]+)$") })
say("a file a pane writes is not closed", #Archive.matches(words, 1000) == 1)
Archive.live({})
local function encode(v: any): string
	if type(v) == "string" then return json.quote(v) end
	if type(v) ~= "table" then return tostring(v) end
	local parts = {}
	if #v > 0 then
		for _, x in v do table.insert(parts, encode(x)) end
		return "[" .. table.concat(parts, ",") .. "]"
	end
	for k, x in v do table.insert(parts, json.quote(k) .. ":" .. encode(x)) end
	return "{" .. table.concat(parts, ",") .. "}"
end
local cache = Archive.encode(encode)
say("a stat soon after is not due; one after STAT_S is", not Archive.stat_due(1001) and Archive.stat_due(1000 + Archive.STAT_S))
Archive.want()
say("an open find asks for a stat after WANT_S", not Archive.stat_due(1001) and Archive.stat_due(1000 + Archive.WANT_S))
Archive.apply_stat(stat2, 2000)
say("a deleted file leaves at once", Archive.lookup(two) == nil)
batch = Archive.batch()
say("only the changed file is read again", batch ~= nil and #batch == 1 and batch[1] == one)
Archive.apply_read(read2, batch :: any, json.decode)
a = Archive.lookup(one)
say("its new title, no prompt", a ~= nil and a.title == "LEDGER: Split the import job" and a.prompt == nil)
Archive.reset()
Archive.decode(cache, json.decode)
say("the cache file gives the index back", Archive.lookup(one) ~= nil and Archive.lookup(two) ~= nil and Archive.lookup(two).prompt == 'Compare two "cron" parsers')
Archive.apply_stat(stat1, 3000)
say("after a reload only what changed is read", Archive.batch() == nil)
Archive.decode("not json", json.decode)
say("a bad cache file changes nothing", Archive.lookup(one) ~= nil)
local gone = "$s/gone.jsonl"
Archive.apply_stat("5 " .. gone, 4000)
Archive.apply_read([==[
$(cat "$tmp/read3")
]==], { gone }, json.decode)
say("a file that could not be read is not cached as empty", Archive.lookup(gone) == nil and Archive.batch() == nil)
Archive.apply_stat("5 " .. gone, 5000)
local again = Archive.batch()
say("the next stat asks for it again", again ~= nil and again[1] == gone)
EOF
} > "$tmp/check.luau"
while IFS= read -r line; do
	echo "$line"
	case $line in FAIL* | *rror* | stacktrace*) failures=$((failures + 1)) ;; esac
done < <(luau "$tmp/check.luau" 2>&1)

if [ "$failures" -gt 0 ]; then
	echo "$failures failed"
	exit 1
fi
echo "all passed"
