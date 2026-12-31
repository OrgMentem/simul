--!nonstrict
-- The real poll's sphere/focus step, with injected files, then its consumers.
local F = require("../lib/focus")
local Spheres = require("../lib/spheres")
local simul = require("../lib/simul")
local W = require("../lib/wmodel")
local Model = require("../lib/model")
local json = { null = newproxy(), array = function(t) return t or {} end }
local home = "/Users/u"
local spheres_file = '{"version":2,"spheres":[{"name":"dev","projects_folder":"~/@dev","modes":["Work"]},{"name":"oss","auto_adds":[{"kind":"folder","value":"~/@dev/rumen"}],"modes":["Work"]}]}'
local reads, calls, clock = 0, 0, 0
local focus_reads = 0
local focus_text = '{"version":1,"mode":"Work","modes":["Work","Personal"],"looks":{"Work":{"symbol":"briefcase.fill"}},"by":"test","at":42}'
local io = {
	getenv = function(k) return ({HOME=home, XDG_CONFIG_HOME="/tmp/focus-test/config", XDG_STATE_HOME="/tmp/focus-test/state", SIMUL_FIXTURE="1"})[k] end,
	fs = { exists = function() return true end, read = function(path)
		if path == "/tmp/focus-test/state/simul/focus.json" then
			focus_reads += 1
			return assert(focus_text, "absent")
		end
		assert(path == "/tmp/focus-test/config/simul/spheres.json", path)
		reads += 1
		return spheres_file
	end },
	now = function() return clock end,
}
local which = Spheres.which
Spheres.which = function(...)
	calls += 1
	return which(...)
end
local agents, locals = {}, {}
for n = 1, 30 do
	agents[n] = {pane=n, cwd=home .. "/@dev/p" .. n, name="Agent " .. n, project="p" .. n, state="waiting_input", since=10, alert=true, focused=false}
	locals[n] = true
end
local wt = home .. "/.omp/wt/rumen-fix"
local project, main = simul.repo(wt, function(dir) return dir == wt end, function(dir)
	return if dir == wt then "gitdir: " .. home .. "/@dev/rumen/.git/worktrees/rumen-fix\n" else nil
end)
assert(project == "rumen" and main == home .. "/@dev/rumen")
agents[1].cwd, agents[1].home = wt, main
local function build(on)
	simul.place(agents, 100)
	local snapshot = if on then F.current else nil
	return W.build({window="main", gen="g", now=100, agents=agents, queue=simul.attention(agents, 100), others={}, spheres=if snapshot ~= nil then snapshot.spheres else nil, focus=if snapshot ~= nil then snapshot.focus else nil})
end
assert(reads == 0 and calls == 0 and F.current == nil, "no IO before the first poll")
assert(build(false).agents[1].spheres == nil)
F.poll(agents, io, locals)
assert(calls == 30, "first poll: 30 distinct anchors")
for _, a in agents do assert(F.current.spheres[a.pane] ~= nil, "new agents and the snapshot commit as a pair") end
assert(focus_reads == 1 and F.current.focus.mode == "Work" and F.current.focus.source == "file")
assert(F.current.focus.by == "test" and F.current.focus.at == 42 and #F.current.focus.known == 2)
assert(F.current.focus.looks.Work.symbol == "briefcase.fill")
assert(table.concat(F.current.spheres[1], ",") == "oss", "linked worktree uses the display sphere of its main checkout")
local first = build(true)
-- The poll exports before publishing. A file change between those consumers
-- must not trigger a second read or give the roster another value.
local snapshot = F.current
local queue = simul.queue_entries(agents, 100, snapshot.spheres)
local exported = simul.attention_json(simul.attention_file(queue, true, 100, nil, snapshot.focus), json)
local saved_text = focus_text
focus_text = '{"version":1,"mode":"Personal"}'
local same_poll = build(true)
assert(same_poll.focus == snapshot.focus and exported.focus.mode == same_poll.focus.mode)
assert(table.concat(exported.focus.view, ",") == table.concat(same_poll.focus.view, ","))
assert(table.concat(exported.queue[1].spheres, ",") == table.concat(snapshot.spheres[exported.queue[1].pane], ","))
assert(focus_reads == 1)
focus_text = saved_text
assert(simul.file_key(exported) == simul.queue_key(queue, nil, snapshot.focus))
assert(simul.attention_file(queue, false, 100, nil, snapshot.focus).focus == nil)
local key = W.key(first)
local decoded = Model.read(first)
assert(table.concat(decoded.agents[1].spheres, ",") == "oss")
assert(decoded.focus.mode == "Work" and decoded.focus.by == "test" and decoded.focus.looks.Work.symbol == "briefcase.fill")
do
	assert(exported.schema == 3 and exported.queue[1].domains == nil, "export carries spheres, never domains")
	assert(first.agents[1].domains == nil and first.focus_registry == nil and first.folder_domains == nil, "raw list has no old fields")
	local summary = W.summary(first)
	assert(summary.focus_agents[1].spheres ~= nil and summary.focus_agents[1].domains == nil, "summary carries only spheres")
	local raw = table.clone(first)
	raw.agents = {table.clone(first.agents[1])}
	raw.agents[1].domains, raw.agents[1].spheres = {"old"}, nil
	raw.focus_registry, raw.focus_spheres_file = spheres_file, nil
	raw.folder_domains, raw.folder_spheres = {["/old"]={"old"}}, nil
	raw.facts = table.clone(first.facts)
	raw.facts.others = {{window="old",needs=1,working=0,idle=0,focus_agents={{lane="needs",domains={"old"}}}}}
	local refused = Model.read(raw)
	assert(refused.agents[1].spheres == nil and refused.agents[1].domains == nil, "reader refuses old agent field")
	assert(refused.focus_spheres_file == nil and refused.focus_registry == nil, "reader refuses old file field")
	assert(refused.folder_spheres == nil and refused.folder_domains == nil, "reader refuses old folder field")
	assert(#refused.facts.others[1].focus_agents[1].spheres == 0 and refused.facts.others[1].focus_agents[1].domains == nil, "reader refuses old summary field")
	print("ok raw transport and export refuse every old field")
end
clock += 3000
F.poll(agents, io, locals)
assert(calls == 30, "quiet poll: zero which calls")
assert(focus_reads == 2, "exactly one focus read per poll")
assert(W.key(build(true)) == key)
Model.projects(decoded, 100)
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
local Lanes = require("../lib/v_lanes")
U.use(Fake.ui)
local render_settings = simul.settings(nil)
render_settings.actions = require("../lib/contracts").default_actions()
local rendered = Lanes.render({
	list=decoded, now=100, settings=render_settings,
	ui={view="agents", lane="needs", cursor={needs=1}, drafts={}, gen="g", counter=1},
})
assert(rendered ~= nil and focus_reads == 2 and calls == 30, "one real lane render reads no focus and calls no which")
assert(calls == 30, "render model: zero which calls")
locals[2] = nil
F.poll(agents, io, locals)
assert(#F.current.spheres[2] == 0, "remote path cannot match this Mac's spheres file")
do
	local Membership = require("../lib/membership")
	local function remote(names)
		local view = { reg=F.current.reg, text=spheres_file }
		local answer = Membership.of({agents[2]}, io, locals, view, home, function() return names end)
		return answer.spheres[2]
	end
	assert(#remote({"away","oss"}) == 0, "a known secondary sphere cannot replace an unknown remote display sphere")
	assert(table.concat(remote({"oss","away","dev"}), ",") == "oss,dev", "a known remote display sphere stays first")
end
clock += 3000
spheres_file = '{"version":2,"spheres":[]}'
F.poll(agents, io, locals)
assert(calls == 30 and #F.current.spheres[1] == 0, "an empty spheres file clears the old matches without checking folders")
local remote = table.clone(first)
remote.window = "other"
remote.agents = {table.clone(first.agents[1])}
remote.agents[1].pane = 99
local merged = W.merge(build(true), {remote}, 100)
for _, a in merged.agents do
	if a.pane == 99 then assert(table.concat(a.spheres, ",") == "oss") end
end
local off_merged = W.merge(build(false), {remote}, 100)
for _, a in off_merged.agents do assert(a.spheres == nil, "a list built before its first poll drops another window's old sphere data") end
assert(off_merged.focus == nil)
assert(focus_reads == 4)
focus_text = "not JSON"
F.poll(agents, io, locals)
assert(F.current.focus.mode == nil and F.current.focus.view == nil and #F.current.focus.known == 0 and next(F.current.focus.looks) == nil)
assert(F.current.focus.source == nil, "a broken focus file is no source")
focus_text = nil
F.poll(agents, io, locals)
assert(F.current.focus.view == nil and focus_reads == 6)
assert(F.current.focus.source == nil and F.current.focus.blocked == "absent" and Model.read(build(true)).focus.source == nil, "no focus file: no source, in the roster too")
focus_text = '{"version":1,"mode":"Personal"}'
assert(F.path(function(k) return ({HOME="/Users/real", SIMUL_FIXTURE="1"})[k] end) == nil)
spheres_file = '{"version":2,"spheres":[{"name":"dev","projects_folder":"~/@dev","modes":["Work"]},{"name":"oss","auto_adds":[{"kind":"folder","value":"~/@dev/rumen"}],"modes":["Work"]}]}'
clock += 3000
F.poll(agents, io, locals)
local read_before, focus_before, which_before = reads, focus_reads, calls
local began = os.clock()
for _ = 1, 1000 do
	clock += 3000
	F.poll(agents, io, locals)
end
local elapsed = os.clock() - began
assert(reads - read_before == 1000 and focus_reads - focus_before == 1000 and calls == which_before)
print(string.format("ok   unchanged poll cost: 1 spheres file + 1 focus read, 0 which; injected IO 30 agents, 1000 polls %.3f ms total / %.3f us each", elapsed * 1000, elapsed * 1e6 / 1000))
local before_text_change = calls
spheres_file ..= "\n"
clock += 3000
F.poll(agents, io, locals)
assert(calls == before_text_change + 29, "changed spheres file file text clears the cache even when decoded content matches")
clock += 3000
F.poll(agents, io, locals)
assert(calls == before_text_change + 29, "a rebuilt view with unchanged text keeps the cache")
print("ok   spheres file text changes invalidate lookup results; unchanged text retains them")
local function export_on()
	local current = F.current
	local entries = simul.queue_entries(agents, 100, if current ~= nil then current.spheres else nil)
	return simul.attention_json(simul.attention_file(entries, true, 100, nil, if current ~= nil then current.focus else nil), json)
end
for _, case in {
	{ '{"version":1,"modes":[]}', true },
	{ '{"version":1,"modes":["Work"]}', true },
	{ '{"version":1}', false },
	{ '{"version":1,"modes":{}}', false },
	{ '{"version":2,"modes":[]}', true },
	{ '{"version":3,"modes":[]}', false },
	{ 'broken', false },
} do
	focus_text = case[1]
	F.poll(agents, io, locals)
	assert(F.current.focus.known_present == case[2], "poll preserves only a usable modes array")
	assert(Model.read(build(true)).focus.known_present == case[2], "roster preserves array presence")
end
print("ok   known modes presence: empty, populated, absent, malformed and unsupported version")
focus_text = '{"version":2,"mode":"Work","spheres":["missing","dev","missing","other"]}'
F.poll(agents, io, locals)
local direct = Model.read(build(true)).focus
assert(table.concat(direct.direct, ",") == "missing,dev,missing,other")
assert(table.concat(direct.unknown, ",") == "missing,other")
local wire = export_on()
assert(wire.focus.direct == nil and wire.focus.unknown == nil and wire.focus.how == nil)
local fields = 0; for _ in wire.focus do fields += 1 end
assert(fields == 2, "export focus remains exactly mode and view")
print("ok   poll retains direct identity and unknown names only in roster transport")
-- follow_focus off (0.233.0): the Focus is still read, but nothing follows it.
focus_text = '{"version":1,"mode":"Work"}'
F.poll(agents, io, locals)
assert(table.concat(F.current.focus.view, ",") == "dev,oss", "on: the Focus's spheres are the view")
F.poll(agents, io, locals, true)
local off = Model.read(build(true)).focus
assert(off.mode == "Work" and off.view == nil, "off: the mode is read, the view is everything")
assert(table.concat(off.mapped, ",") == "dev,oss", "off: the roster still gets what the Focus maps to")
assert(export_on().focus.view == json.null, "off: the export shows every sphere")
focus_text = '{"version":2,"mode":"Work","spheres":["oss"]}'
F.poll(agents, io, locals)
assert(not F.matches(3) and #F.visible(agents) < 30, "on: an agent in dev alone is out of an oss view")
F.poll(agents, io, locals, true)
assert(F.matches(3) and #F.visible(agents) == 30, "off: jumps and notices see every agent")
F.poll(agents, io, locals)
assert(table.concat(F.current.focus.view, ",") == "oss" and not F.matches(3), "back on: the view returns at the next poll")
print("ok   follow_focus off: mode still read, view nil in roster, export and jumps; mapped kept")
Spheres.which = which
print("ok   sphere poll: first 30, quiet 0, render 0; linked worktree, remote host, spheres file invalidation and merged rows")

do
	-- Sphere links resolve after the first poll, and the file text never changes.
	local Store = require("../lib/spheres_file")
	Store.reset()
	local function policy(child)
		return '{"version":2,"spheres":[{"name":"base","modes":["Work"]},{"name":"child","projects_folder":"/linked/child"' .. child
			.. '}],"editors":{"simul":{"based_on":{"child":{"sphere":"base"}}}}}'
	end
	local files = {
		["/tmp/focus-test/config/simul/spheres.json"] = policy(""),
		["/tmp/focus-test/state/simul/focus.json"] = '{"version":1,"mode":"Work"}',
	}
	local answer = nil
	local linked = { getenv = io.getenv, now = io.now, plugin_dir = "/plugin", fs = {
		exists = function(path) return files[path] ~= nil end,
		read = function(path) return assert(files[path], "absent") end,
	}, run = function(argv, _, done)
		assert(argv[#argv] == "--resolve" and answer == nil)
		answer = done
	end }
	local one = { { pane = 1, cwd = "/linked/child/app" } }
	local function poll()
		F.poll(one, linked)
		F.folders({ { cwd = "/linked/child/spare" } }, {}, function() return nil end)
	end
	local function resolve(child)
		local done = assert(answer, "the resolver runs")
		answer = nil
		done({ status = 0, stdout = policy(child), stderr = "" })
	end
	poll()
	assert(F.current.focus.view == nil and #F.current.spheres[1] == 0, "no policy while the links resolve")
	poll()
	resolve(',"modes":["Work"]')
	poll()
	assert(table.concat(F.current.focus.view or {}, ",") == "base,child", "Focus follows the resolved policy without a file edit")
	assert(F.current.spheres[1][1] == "child" and F.current.folder_spheres["/linked/child/spare"][1] == "child",
		"cached agents and folders leave Other when the policy arrives")
	local focus, hit = F.current.focus, F.current.spheres[1]
	clock += Store.PATH_MS
	poll()
	assert(answer ~= nil and F.current.focus == focus and F.current.spheres[1] == hit, "a repeated link check keeps the resolved policy and the caches")
	resolve(',"modes":["Work"]')
	poll()
	assert(F.current.focus == focus and F.current.spheres[1] == hit, "the same resolved policy keeps the caches")
	clock += Store.PATH_MS
	poll()
	resolve(',"modes":["Personal"]')
	poll()
	assert(table.concat(F.current.focus.view or {}, ",") == "base", "a changed resolved policy updates Focus")
	print("ok   the resolved policy invalidates Focus and membership; a repeated check does not")
end

do
	local Store = require("../lib/spheres_file")
	Store.reset()
	local config = "/tmp/focus-test/config/simul/spheres.json"
	local repo = "/real/one"
	local marker, git = repo .. "/guide", repo .. "/.git"
	local files = { [config] = [[{"version":2,"spheres":[
		{"name":"folder","projects_folder":"/linked-projects"},
		{"name":"placed"},{"name":"marked","auto_adds":[{"kind":"marker","value":"guide"}]},
		{"name":"remote","auto_adds":[{"kind":"remote","value":"example.com/shared/*"}]}
	],"placements":{"/linked-placement":"placed"}}]], [git] = "",
		[git .. "/config"] = '[remote "origin"]\nurl = https://example.com/private/repo\n' }
	local paths = { ["/linked-projects"] = "/real/projects", ["/linked-placement"] = "/elsewhere", ["/session-link"] = "/elsewhere",
		[home .. "/checkouts"] = "/mnt/checkouts" }
	local seen = {}
	local marker_batches, partial = {}, false
	local fake = { getenv = io.getenv, now = io.now, fs = {
		exists = function(path)
			seen[path] = (seen[path] or 0) + 1
			return files[path] ~= nil
		end,
		read = function(path)
			seen["read:" .. path] = (seen["read:" .. path] or 0) + 1
			return assert(files[path])
		end,
	}, plugin_dir = "/plugin", run = function(argv, opts: any, done)
		if argv[3] == "--markers" then
			local batch = {}
			for path in string.gmatch(opts.stdin, "([^%z]+)%z") do table.insert(batch, path) end
			table.insert(marker_batches, batch)
			if partial then
				partial = false
				done({ status = -1, stdout = batch[1] .. "\0/incomplete" })
				return
			end
			done({ status = 0, stdout = opts.stdin })
			return
		end
		assert(argv[3] == "--folders")
		local out = {}
		for path in string.gmatch(opts.stdin, "([^%z]+)%z") do table.insert(out, (paths[path] or path) .. "\0") end
		done({ status = 0, stdout = table.concat(out) })
	end }
	local active = { { pane = 1, cwd = repo .. "/src" }, { pane = 2, cwd = repo .. "/test" },
		{ pane = 3, cwd = "/session-link" }, { pane = 4, cwd = "/real/projects/folder" } }
	local spare = "/spare"
	local function poll()
		F.poll(active)
		F.folders({ { cwd = spare } }, {}, function() return nil end)
	end
	local get_io = Store.io
	Store.io = function() return fake end
	poll()
	Store.io = get_io
	assert(seen[marker] == 1 and seen["read:" .. git] == 1 and seen["read:" .. git .. "/config"] == 1,
		"subfolders share Git and marker facts")
	poll()
	assert(F.current.spheres[4][1] == "folder", "a configured projects folder resolves through a link")
	assert(F.current.spheres[3][1] == "placed", "a placement key and agent folder resolve to the same path")
	assert(F.current.spheres[1][1] == nil, "the project initially has no matching marker or remote")
	files[marker], files[spare .. "/guide"] = "", ""
	partial = true
	poll()
	assert(#marker_batches == 1 and #marker_batches[1] == 2, "the agents and folders share one marker process")
	poll()
	assert(#marker_batches == 2 and #marker_batches[2] == 1 and marker_batches[2][1] == spare .. "/guide",
		"a timeout retains the complete record and retries only the missing record")
	assert(F.current.folder_spheres[spare][1] == nil, "an incomplete result cannot match a folder")
	assert(F.current.spheres[1][1] == "marked" and F.current.spheres[2][1] == "marked",
		"both subfolders see a new marker after its real path resolves")
	files[git .. "/config"] = '[remote "origin"]\nurl = https://example.com/shared/repo\n'
	poll()
	assert(#marker_batches == 2 and F.current.folder_spheres[spare][1] == "marked", "a quiet poll reuses completed marker paths")
	assert(F.current.spheres[1][1] == "remote", "the next poll sees the new Git remote")
	assert(seen[marker] == 5 and seen["read:" .. git .. "/config"] == 5, "each poll refreshes the root facts once")
	print("ok   configured links and per-poll root facts")

	files[config] = [[{"version":2,"spheres":[{"name":"folder","projects_folder":"/linked-projects"}]}]]
	active[5] = { pane = 5, cwd = "/new/projects/folder" }
	clock += Store.CACHE_MS
	poll()
	assert(F.current.spheres[4][1] == "folder" and F.current.spheres[5][1] == nil)
	paths["/linked-projects"] = "/new/projects"
	clock += Store.PATH_MS
	poll()
	poll()
	assert(F.current.spheres[4][1] == nil and F.current.spheres[5][1] == "folder",
		"after its cache expires, a retargeted folder link changes static membership without a file edit")
	print("ok   path aliases expire and invalidate static membership")

	-- A worktree's .git file still spells its main checkout in another letter case.
	files["/wts/feature/.git"] = "gitdir: /Disk/Repo/.git/worktrees/feature\n"
	files[config] = [[{"version":2,"spheres":[{"name":"work","projects_folder":"/disk/repo"}]}]]
	paths["/Disk/Repo"] = "/disk/repo"
	active[5] = { pane = 5, cwd = "/wts/feature" }
	spare = "/wts/feature"
	clock += Store.CACHE_MS
	poll()
	poll()
	assert(F.current.spheres[5][1] == "work" and F.current.folder_spheres[spare][1] == "work",
		"a worktree matches its main checkout's sphere by the name on disk")
	print("ok   a worktree's main checkout resolves like any folder")

	-- An ovnfs checkout, its mount and its source all behind links.
	local state = home .. "/.local/state/ovnfs/state.json"
	local function source(dir)
		files[state] = '{"bases":[{"id":"b","dir":"' .. dir .. '"}],"checkouts":[{"name":"fix","base":"b"}]}'
	end
	files[config] = [[{"version":2,"spheres":[{"name":"work","projects_folder":"/disk/repo"},{"name":"other","projects_folder":"/disk/other"}]}]]
	files["/repo-link"], files["/disk/other"] = "", ""
	paths["/repo-link"] = "/disk/repo"
	paths[home .. "/checkouts/fix"], paths[home .. "/checkouts/fix/src"] = "/mnt/checkouts/fix", "/mnt/checkouts/fix/src"
	source("/repo-link")
	active[5] = { pane = 5, cwd = home .. "/checkouts/fix" }
	active[6], paths["/alias"] = { pane = 6, cwd = "/alias" }, "/mnt/checkouts/fix"
	spare = home .. "/checkouts/fix/src"
	clock += Store.CACHE_MS
	poll()
	poll()
	poll()
	assert(F.current.spheres[5][1] == "work" and F.current.spheres[6][1] == "work" and F.current.folder_spheres[spare][1] == "work",
		"an ovnfs checkout is in its source folder's sphere, through links")
	source("/disk/other")
	poll()
	assert(F.current.spheres[5][1] == "other" and F.current.spheres[6][1] == "other" and F.current.folder_spheres[spare][1] == "other",
		"a checkout name that comes back with another source changes static membership")
	-- The folder cache of past sessions and project cards keeps no old source either.
	local View = require("../lib/focus_view")
	getfenv(View.prepare).tern = { fs = fake.fs, getenv = function() return nil end }
	Store.io = function() return fake end
	local roster = { focus_view = {}, list = { focus_spheres_file = files[config], focus_home = home, agents = {} } }
	local function folder()
		View.prepare(roster, { [spare] = true, ["/alias"] = true }, nil)
		View.prepare(roster, { [spare] = true, ["/alias"] = true }, nil)
		local folders = roster.focus_folders.folders
		return if folders["/alias"][1] == folders[spare][1] then folders[spare][1] else "differ"
	end
	assert(folder() == "other")
	source("/repo-link")
	assert(folder() == "work", "a past folder follows its checkout's new source")
	-- With a remote or marker sphere the facts of a past folder last PATH_MS.
	files["/past/guide"], files["/past/.git"] = "", ""
	files["/past/.git/config"] = '[remote "origin"]\nurl = https://example.com/private/repo\n'
	local kept = { focus_view = {}, list = { focus_spheres_file = [[{"version":2,"spheres":[
		{"name":"marked","auto_adds":[{"kind":"marker","value":"guide"}]},
		{"name":"remote","auto_adds":[{"kind":"remote","value":"example.com/shared/*"}]}]}]], focus_home = home, agents = {} } }
	local function past()
		View.prepare(kept, { ["/past"] = true }, nil)
		return table.concat(kept.focus_folders.folders["/past"], ",")
	end
	past()
	assert(past() == "marked", "a marker answer drops the kept facts")
	local reads_before = seen["read:/past/.git/config"]
	files["/past/.git/config"] = '[remote "origin"]\nurl = https://example.com/shared/repo\n'
	assert(past() == "marked" and seen["read:/past/.git/config"] == reads_before, "a list change reads no kept folder again")
	clock += Store.PATH_MS
	assert(past() == "remote", "a changed remote shows after PATH_MS")
	Store.io = get_io
	print("ok   an ovnfs checkout follows its source folder")

	-- The mount can stand still, so a poll with no agent in a checkout makes no call into it.
	active[5], active[6], spare = nil, nil, "/new/projects/folder"
	local mount, calls = home .. "/checkouts", 0
	local function in_mount(path) return Spheres.under(path, mount) or Spheres.under(path, "/mnt/checkouts") end
	local exists, read, run = fake.fs.exists, fake.fs.read, fake.run
	fake.fs.exists = function(path) if in_mount(path) then calls += 1 end return exists(path) end
	fake.fs.read = function(path, ...) if in_mount(path) then calls += 1 end return read(path, ...) end
	fake.run = function(argv, opts, done)
		for path in string.gmatch(opts and opts.stdin or "", "([^%z]*)%z") do if in_mount(path) then calls += 1 end end
		return run(argv, opts, done)
	end
	for _ = 1, 3 do clock += Store.PATH_MS; poll() end
	fake.fs.exists, fake.fs.read, fake.run = exists, read, run
	assert(calls == 0, "polls with no agent in a checkout stay out of the ovnfs mount: " .. calls)
	print("ok   a poll stays out of the ovnfs mount without an agent there")

	-- With an agent in a checkout, the poll itself still makes no call into the
	-- mount: a child reads it (lib/mount_fs.luau), and its answers outlast a stall.
	local timers, asks, stalled = {}, {}, true
	fake.fs.exists = function(path) assert(not in_mount(path), "a poll asked the mount: " .. path); return exists(path) end
	fake.fs.read = function(path, ...) assert(not in_mount(path), "a poll read in the mount: " .. path); return read(path, ...) end
	local guarded = table.clone(fake)
	guarded.fs = require("../lib/mount_fs").of({ fs = fake.fs, getenv = io.getenv, now = io.now,
		runtime = { os = "macos" }, timer = function(_, fn) table.insert(timers, fn) end,
		process = { run = function(argv, _, done) table.insert(asks, { argv = argv, done = done }) end } })
	local function child()
		local due = timers
		timers = {}
		for _, fn in due do fn() end
		local running = asks
		asks = {}
		for _, ask in running do
			local out = {}
			for i = table.find(ask.argv, "--") + 1, #ask.argv do
				local text = files[string.match(ask.argv[i], "^%d+:(.*)$")]
				table.insert(out, if text then "f " .. #text .. " " .. #text .. "\n" .. text else "- 0 0\n")
			end
			ask.done({ status = if stalled then 211 else 0, stdout = if stalled then "" else table.concat(out) })
		end
	end
	local checkout = home .. "/checkouts/side"
	files[config] = [[{"version":2,"spheres":[{"name":"work","projects_folder":"/disk/repo"},{"name":"hand"}],"placements":{"/disk/repo":"hand"}}]]
	files[checkout .. "/.git"] = "gitdir: " .. home .. "/.local/state/ovnfs/git/side\n"
	files[state] = '{"bases":[{"id":"b","dir":"/disk/repo"}],"checkouts":[{"name":"side","base":"b"}]}'
	files["/disk/repo"] = ""
	active[5], spare = { pane = 5, cwd = checkout .. "/src" }, checkout .. "/lib"
	Store.reset()
	Store.io = function() return guarded end
	clock += Store.PATH_MS
	F.poll(active, guarded)
	F.folders({ { cwd = spare } }, {}, function() return nil end)
	child()
	F.poll(active, guarded)
	assert(F.current.spheres[5][1] == nil, "a checkout that nothing has read yet is in no sphere, so no focus hides its card")
	stalled = false
	for _ = 1, 4 do clock += 6000; child(); F.poll(active, guarded); F.folders({ { cwd = spare } }, {}, function() return nil end) end
	assert(F.current.spheres[5][1] == "hand" and F.current.folder_spheres[spare][1] == "hand",
		"the answer arrives without another change, and no early guess was kept: " .. tostring(F.current.spheres[5][1]))
	stalled = true
	for _ = 1, 6 do clock += 20000; child(); F.poll(active, guarded); F.folders({ { cwd = spare } }, {}, function() return nil end) end
	assert(F.current.spheres[5][1] == "hand" and F.current.folder_spheres[spare][1] == "hand", "the last answers outlast a stall")
	-- The roster's own folder cache: an unread folder has no sphere, is asked again soon, and then keeps its answer.
	local past, reply = checkout .. "/past", nil
	roster = { focus_view = {}, list = { focus_spheres_file = files[config], focus_home = home, agents = {} } }
	View.prepare(roster, { [past] = true }, nil)
	reply = roster.focus_folders
	assert(#reply.folders[past] == 0 and reply.check_at <= clock + 1000, "a past folder that is not read yet has no sphere")
	stalled = false
	for _ = 1, 8 do clock += 20000; child(); View.refresh_folders(roster, clock) end
	assert(roster.focus_folders.folders[past][1] == "hand", "a past folder gets its sphere when the mount answers")
	fake.fs.exists, fake.fs.read, Store.io = exists, read, get_io
	print("ok   a poll with an agent in a stalled checkout makes no call into the mount")
end
