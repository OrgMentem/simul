--!nonstrict
-- Run with: luau tests/remote_spheres.test.luau
-- The spheres of an agent on another host (omp/FEED.md §10.2): what that host
-- answers, what the window keeps, and what Focus makes of the names.
local json = require("./helpers/json")
local T = require("./helpers/check")
local check = T.check
local HOME, FILE = "/home/dev", "/home/dev/.config/simul/spheres.json"
local files = {}
local links = {}
local held = nil
local function under(path) for name in files do if string.sub(name, 1, #path + 1) == path .. "/" then return true end end return false end
-- The other host's Tern: a read refuses a link, as Tern's bounded read does.
local there = {
	getenv = function(name) return if name == "HOME" then HOME else nil end,
	now = function() return 0 end,
	plugin = { dir = "/plugin" },
	json = { array = function(v) return v end, encode = json.encode, decode = json.decode },
	fs = { exists = function(path) return files[path] ~= nil or under(path) end, read = function(path)
		if files[path] == nil then error("no file") end
		return files[path]
	end },
	process = { run = function(argv, opts, done)
		if argv[3] == "--resolve" then
			local real = links[argv[4]]
			return done({ status = 0, stdout = (real or argv[4]) .. "\n" .. (if real then "link" else "file") .. "\n" })
		end
		-- Every path names itself, at once or when the test lets it.
		local function finish() done({ status = 0, stdout = opts.stdin }) end
		if held ~= nil then table.insert(held, finish) else finish() end
	end },
}
local Remote = require("../lib/remote_spheres")
for _, fn in { Remote.answer, require("../lib/spheres_file").io } do
	setfenv(fn, setmetatable({ tern = there }, { __index = getfenv(fn) }))
end

local text = '{"version":2,"spheres":[{"name":"house","projects_folder":"~/house"},{"name":"work","projects_folder":"~/work","auto_adds":[{"kind":"remote","value":"github.com/acme/*"}]}]}'
files[FILE] = text
files[HOME .. "/other/tool/.git/config"] = '[remote "origin"]\n\turl = git@github.com:acme/tool.git\n'
local asked = { HOME .. "/house/plan", HOME .. "/other/tool", HOME .. "/elsewhere", "no/path" }
local function answer(folders) Remote.answer(folders); return Remote.answer(folders) end
local got = answer(asked)
check("a folder under a sphere's projects folder has that sphere", got.spheres[1][1] == "house", got.spheres[1][1])
check("a Git remote that only that host can read counts", got.spheres[2][1] == "work", got.spheres[2][1])
check("a folder in no sphere has none", #got.spheres[3] == 0)
check("a path that is not absolute keeps its place, with none", #got.spheres == 4 and #got.spheres[4] == 0)
check("a request that names no folders gets an answer", #Remote.answer("x").spheres == 0 and #Remote.answer(nil).spheres == 0)
held = {}
local early = { Remote.answer({ HOME .. "/slow/a" }), Remote.answer({ HOME .. "/slow/a" }) }
check("a second request during a look at a link is not final either", early[1].pending and early[2].pending)
for _, finish in held do finish() end
held = nil
check("the answer after it is", Remote.answer({ HOME .. "/slow/a" }).pending == false)
check("a checkout whose files have not arrived is not a final non-match", answer({ HOME .. "/checkouts/app" }).pending == true)
do
	local Store = require("../lib/spheres_file")
	files[FILE] = nil
	Store.forget()
	local missing = answer(asked)
	check("without a spheres file the host answers for every folder, with no names",
		not missing.pending and #missing.spheres == #asked and #missing.spheres[1] == 0 and #missing.spheres[2] == 0)
	files[FILE] = text
	Store.forget()
	check("creating the file restores the remote spheres", answer(asked).spheres[1][1] == "house")
end

-- The window's side.
local NAS, MAC = 900000001, 7
local agents = { { pane = NAS, cwd = asked[1] }, { pane = MAC, cwd = asked[1] } }
local clock, state, id, sent, reply, fails = 0, "connected", 1, {}, nil, nil
local panes = { NAS }
local cx = { hosts = {} }
function cx.hosts:list()
	return { { id = 0, name = "mac", kind = "local", state = "connected", panes = { MAC } },
		{ id = id, name = "nas", kind = "remote", address = "dev@nas", state = state, panes = panes } }
end
function cx.hosts:send(to, data)
	table.insert(sent, data)
	return { next = function(_, fn) reply = function(value) fn(value, fails) end end }
end
local api = { now = function() return clock end }
local function step(ms, value)
	clock += ms
	reply = nil
	Remote.step(api, cx, agents)
	if reply ~= nil then reply(value or Remote.answer(sent[#sent].folders)) end
	return reply ~= nil
end
check("nothing is known before the first answer", Remote.names(NAS, asked[1]) == nil)
step(1000)
check("the window asks for the remote agent's folder alone", #sent[1].folders == 1 and sent[1].folders[1] == asked[1])
check("the remote agent has its host's sphere", (Remote.names(NAS, asked[1]) or {})[1] == "house")
check("a local agent in the same path has none from there", Remote.names(MAC, asked[1]) == nil)
check("a quiet window does not ask again within seconds", not step(1000) and not step(5000))
table.insert(agents, { pane = NAS + 1, cwd = asked[2] })
table.insert(panes, NAS + 1)
check("a new folder is asked for at once", step(1000) and Remote.names(NAS + 1, asked[2])[1] == "work")
files[FILE] = '{"version":2,"spheres":[]}'
step(16000, { v = 1, pending = true, spheres = { {}, { "house" } } })
check("an unfinished answer takes no sphere away", Remote.names(NAS, asked[1])[1] == "house"
	and table.concat(Remote.names(NAS + 1, asked[2]), ",") == "house,work")
check("and the window asks again soon", step(2000, { v = 1, spheres = { {}, { "work" } } }))
check("a finished answer does take it away", #Remote.names(NAS, asked[1]) == 0)
state = "reconnecting"
check("a host that is away is not asked and keeps its spheres", not step(20000) and Remote.names(NAS + 1, asked[2])[1] == "work")
state, id = "connected", 2
check("it is asked as soon as it is back", step(1000, { v = 1, spheres = { { "house" }, { "work" } } }) and Remote.names(NAS, asked[1])[1] == "house")
clock += 16000
Remote.step(api, cx, agents)
local late = reply
state = "reconnecting"
step(1000)
state = "connected"
step(1000, { v = 1, spheres = { { "house" }, { "work" } } })
late({ v = 1, spheres = { { "work" }, {} } })
check("an old reply cannot replace a new answer on a reused host slot", Remote.names(NAS, asked[1])[1] == "house"
	and Remote.names(NAS + 1, asked[2])[1] == "work")
fails = "plugin simul isn't running on this host"
step(16000)
check("a host without the service is left alone for a minute", not step(30000) and Remote.names(NAS, asked[1])[1] == "house")
fails = nil
step(31000, { v = 1, spheres = { { 7, string.rep("x", 300), "house" }, "bad" } })
check("only names count in an answer", #Remote.names(NAS, asked[1]) == 1 and #Remote.names(NAS + 1, asked[2]) == 0)
table.insert(panes, MAC)
step(16000)
check("a pane number of two hosts names no agent there", Remote.names(MAC, asked[1]) == nil)

-- Only the checkout has an outstanding mount read. The other folder's
-- confirmed loss of its sphere must still reach Focus.
do
	local checkout = HOME .. "/checkouts/app"
	agents, panes = { { pane = NAS, cwd = checkout }, { pane = NAS + 1, cwd = asked[1] } }, { NAS, NAS + 1 }
	step(16000, { v = 1, spheres = { { "work" }, { "house" } } })
	local Store = require("../lib/spheres_file")
	files[FILE] = '{"version":2,"spheres":[{"name":"work","projects_folder":"~/work"}]}'
	Store.forget()
	local mixed = answer({ checkout, asked[1] })
	step(16000, mixed)
	check("a mount read keeps only its own previous sphere", mixed.pending and Remote.names(NAS, checkout)[1] == "work")
	check("a healthy folder loses its sphere while a checkout is still pending", #Remote.names(NAS + 1, asked[1]) == 0)
	files[FILE] = text
	Store.forget()
end

-- More folders than one request holds, a folder that changes, a send that fails.
do
	agents, panes, id = {}, {}, 3
	for i = 1, Remote.FOLDERS + 40 do
		agents[i], panes[i] = { pane = NAS + 100 + i, cwd = string.format("/many/%03d", i) }, NAS + 100 + i
	end
	local function all(name)
		return function() local out = {}; for i in sent[#sent].folders do out[i] = { name } end; return { v = 1, spheres = out } end
	end
	local function run(ms, name)
		clock += ms
		reply = nil
		Remote.step(api, cx, agents)
		if reply ~= nil then reply(all(name)()) end
	end
	clock += 16000
	Remote.step(api, cx, agents)
	reply({ v = 1, spheres = {}, pending = true })
	check("an unfinished first batch leaves the answer unknown", Remote.names(agents[1].pane, agents[1].cwd) == nil)
	run(2000, "a")
	local last = agents[#agents]
	check("unresolved folders do not starve the next batch", (Remote.names(last.pane, last.cwd) or {})[1] == "a")
	run(16000, "a"); run(2000, "a")
	local missing = 0
	for _, a in agents do if Remote.names(a.pane, a.cwd) == nil then missing += 1 end end
	check("folders past one request come with the next", missing == 0, tostring(missing))
	for _ = 1, 3 do run(16000, "b") end
	local stale = 0
	for _, a in agents do if (Remote.names(a.pane, a.cwd) or {})[1] ~= "b" then stale += 1 end end
	check("and a later round renews them all", stale == 0, tostring(stale))
	-- Rotate one folder every poll, with a full request's worth of known
	-- folders. Neither end of the refresh list can wait for churn to stop.
	for i = #agents, Remote.FOLDERS + 2, -1 do agents[i], panes[i] = nil, nil end
	local rotating = agents[#agents]
	for i = 1, 3 do
		rotating.cwd = "/new/" .. i
		run(1000, "changed")
		check("a new path still fits alongside known paths", #sent[#sent].folders <= Remote.FOLDERS
			and (Remote.names(rotating.pane, rotating.cwd) or {})[1] == "changed")
	end
	local first, tail = agents[1], agents[Remote.FOLDERS]
	check("new paths do not starve either end of the refresh list", Remote.names(first.pane, first.cwd)[1] == "changed"
		and Remote.names(tail.pane, tail.cwd)[1] == "changed")
	for i = 2, #agents do agents[i].cwd = string.format("/next/%03d", i) end
	run(1000, "again")
	check("a whole batch of new paths still leaves room for an existing folder", Remote.names(first.pane, first.cwd)[1] == "again"
		and Remote.names(agents[2].pane, agents[2].cwd)[1] == "again" and #sent[#sent].folders == Remote.FOLDERS)
	agents, panes = { { pane = NAS, cwd = "/one" } }, { NAS }
	run(16000, "a")
	agents = { { pane = NAS, cwd = "/two" } }
	run(1000, "b")
	check("the only agent's new folder is asked for at once", (Remote.names(NAS, "/two") or {})[1] == "b")
	local send = cx.hosts.send
	function cx.hosts:send() error("no such host") end
	clock += 16000
	check("a send that fails stops nothing", (pcall(Remote.step, api, cx, agents)) and Remote.names(NAS, "/two")[1] == "b")
	cx.hosts.send = send
end

-- What Focus makes of the names: this machine's spheres file decides.
local Membership = require("../lib/membership")
local reg = require("../lib/spheres").read('{"version":2,"spheres":[{"name":"house","projects_folder":"~/h"}]}', "/Users/me")
local function spheres(names)
	local io = { getenv = function() return "/Users/me" end, fs = { exists = function() return false end, read = function() error("none") end }, now = function() return 0 end }
	local rows = { { pane = NAS, cwd = asked[1] }, { pane = MAC, cwd = "/Users/me/h/a" } }
	local got_ = Membership.of(rows, io, { [MAC] = true }, { reg = reg, text = "x" .. #names }, "/Users/me", function(agent)
		assert(agent.pane == NAS, "a local agent asks no other host")
		return names
	end)
	return got_.spheres[NAS], got_.spheres[MAC]
end
local theirs, ours = spheres({ "house" })
check("a sphere of the same name here holds the remote agent", theirs[1] == "house" and ours[1] == "house")
check("one that is not in this file counts as none", #spheres({ "garden" }) == 0)

-- Same name and path, separate hosts. A local policy edit can make one
-- name unavailable, but must not match a remote folder against a local path.
do
	local list = {
		{ id = 1, name = "build", address = "a@build", kind = "remote", state = "connected", panes = { NAS } },
		{ id = 2, name = "build", address = "b@build", kind = "remote", state = "connected", panes = { NAS + 1 } },
	}
	local pair = { { pane = NAS, cwd = asked[1] }, { pane = NAS + 1, cwd = asked[1] } }
	local peer = { hosts = { list = function() return list end, send = function(_, to)
		return { next = function(_, fn) fn({ v = 1, spheres = { { if to == 1 then "house" else "work" } } }) end }
	end } }
	Remote.step(api, peer, pair)
	for _, agent in pair do agent.spheres = Remote.names(agent.pane, agent.cwd) end
	local roster = { list = { agents = pair, focus_spheres_file = text, focus_home = HOME } }
	local Projects = require("../lib/v_projects")
	local function groups(policy)
		require("../lib/project_spheres").refresh(roster, { text = policy }, clock)
		local function group(agent) return Projects.sphere_for(roster, { cwd = agent.cwd, agents = { agent } }) end
		return group(pair[1]), group(pair[2])
	end
	local first, second = groups('{"version":2,"spheres":[{"name":"house"},{"name":"work"}]}')
	check("two hosts with the same name and folder keep separate display spheres", first == "house" and second == "work")
	first, second = groups('{"version":2,"spheres":[{"name":"renamed","projects_folder":"~/house"},{"name":"work"}]}')
	check("a renamed sphere leaves only its remote project in Other", first == nil and second == "work")
	first, second = groups('{"version":2,"spheres":[]}')
	check("removing the remaining sphere leaves both projects in Other", first == nil and second == nil)
end
T.done()
