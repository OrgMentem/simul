--!nonstrict
local Signals = require("../lib/sphere_signals")

local now, notifications = 0, 0
local timers, requests = {}, {}
local api = {
	now = function() return now end,
	getenv = function() return "/home/user" end,
	plugin = { dir = "/plugin" },
	timer = function(_, callback) table.insert(timers, callback) end,
	process = { run = function(_, opts, done) table.insert(requests, { stdin = opts.stdin, done = done }) end },
}
local signal = Signals.new(api)
local function changed() notifications += 1 end
local function dispatch()
	assert(#timers == 1, "expected one timer for the next batch")
	table.remove(timers, 1)()
	return requests[#requests]
end
local function record(obsidian, remotes, kata)
	return (if obsidian then "1" else "0") .. "\0" .. (remotes or "") .. "\0" .. (kata or "") .. "\0"
end
local function project(root)
	return { id = root, root = root, key = root }
end

local origin = "remote.origin.url\ngit@GH.Example:Org/Repo.git\0"
local upstream = "remote.upstream.url\nhttps://alice@GL.Example:443/team/sub/project.git/\0"
local duplicates = "remote.mirror.url\nssh://git@gh.example/Org/Repo.git\0remote.mirror.url\n/tmp/local.git\0"
local inline = "remote.inline.url\nhttps://github.com/acme/app.git\0"
local kata = "tools"
local root, note = project("~/linked worktree"), project("/note\nproject")
local second = 0
signal.want({ root, note, root }, changed)
signal.want({ root }, function() second += 1 end)
assert(signal.of(root.root) == nil and #requests == 0, "want does not start the helper inline")
local first = dispatch()
assert(first.stdin == "/home/user/linked worktree\0" .. note.root .. "\0", "queue deduplicates roots and preserves path bytes")
first.done({ status = -1, timed_out = true, stdout = record(true, origin .. upstream .. duplicates .. inline, kata) .. "1\0unfinished" })
local sig = assert(signal.of(root.root))
assert(sig.root == root.root and table.concat(sig.remotes, ",") ==
	"/tmp/local.git,git@GH.Example:Org/Repo.git,https://alice@GL.Example:443/team/sub/project.git/,https://github.com/acme/app.git,ssh://git@gh.example/Org/Repo.git")
assert(table.concat(sig.orgs, ",") == "gh.example/Org/*,github.com/acme/*,gl.example/team/*")
assert(table.concat(sig.markers, ",") == ".obsidian,kata:tools" and sig.kata == "tools")
assert(signal.complete(root.root) and not signal.complete(note.root))
assert(signal.of(note.root) == nil and notifications == 1 and second == 1, "only complete roots from a timed-out batch change")
print("ok complete timeout records keep raw remotes, normalized orgs, and markers")

signal.want({ root, note }, changed)
local retry = dispatch()
assert(retry.stdin == note.root .. "\0", "the unfinished root alone needs a retry")
retry.done({ status = 0, stdout = record(false) })
assert(signal.of(note.root).kata == nil and #signal.of(note.root).markers == 0 and notifications == 2)
signal.want({ root, note }, changed)
assert(#timers == 0, "known empty results also have a TTL")
print("ok incomplete roots retry while known empty roots remain cached")

now = 15000
assert(not signal.complete(root.root) and signal.available(root.root), "expiry removes the remote and kata facts from decisions")
signal.want({ root, note }, changed)
assert(not signal.complete(root.root) and signal.of(root.root) == sig, "pending refresh allows display, not consent")
dispatch().done({ status = -1, stdout = record(true, upstream .. origin .. inline .. duplicates, kata) })
assert(signal.of(root.root) == sig and signal.complete(root.root), "remote order does not invalidate unchanged signals")
assert(not signal.complete(note.root) and notifications == 3, "a failed refresh marks its cached signals incomplete")
signal.want({ root, note }, changed)
retry = dispatch()
assert(retry.stdin == note.root .. "\0" and signal.of(note.root) ~= nil, "a timed-out refresh keeps the old value")
local old_note = signal.of(note.root)
retry.done({ status = 0, stdout = record(false) })
assert(signal.of(note.root) == old_note and signal.complete(note.root) and notifications == 4, "recovery notifies even if values stay the same")
print("ok refresh retains stale values and notifies on completeness changes")

local unavailable, readable = project("/oversize"), project("/other")
signal.want({ unavailable, readable }, changed)
dispatch().done({ status = 0, stdout = "?\0\0\0" .. record(true) })
assert(signal.of(unavailable.root) == nil and not signal.complete(unavailable.root))
assert(signal.of(readable.root).markers[1] == ".obsidian" and signal.complete(readable.root) and notifications == 5)
print("ok an unreadable root does not hide later records")

local many = {}
for i = 1, 21 do many[i] = project("/project/" .. i) end
signal.want(many, changed)
local batches = 0
while #timers > 0 do
	local job = dispatch()
	local _, count = string.gsub(job.stdin, "\0", "")
	assert(count <= 8)
	job.done({ status = 0, stdout = string.rep(record(false), count) })
	batches += 1
end
assert(batches > 1 and signal.complete(many[21].root) and notifications == 5 + batches)
print("ok bounded batches drain the queue and notify once per batch")

local host = project("/remote-with-space")
local settled = false
signal.want({ host, host }, nil, function() assert(not settled); settled = true end)
dispatch().done({ status = 0, stdout = record(false, "remote.origin.url\nhttps://git.example/a b/app.git\0", "fresh") })
assert(settled and signal.complete(host.root))
sig = assert(signal.of(host.root))
assert(#sig.remotes == 1 and #sig.orgs == 0, "a raw remote never offers a pattern the editor rejects")
print("ok suggestions and edits use the same remote pattern validation")
