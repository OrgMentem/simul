--!nonstrict
-- The real poll's area/focus step, with injected files, then its consumers.
local F = require("../lib/focus")
local Areas = require("../lib/areas")
local radar = require("../radar")
local W = require("../lib/wmodel")
local Model = require("../lib/model")
local json = { null = newproxy(), array = function(t) return t or {} end }
local home = "/Users/u"
local areas_file = '{"version":1,"areas":[{"name":"dev","paths":["~/@dev"],"modes":["Work"]},{"name":"oss","paths":["~/@dev/rumen"],"projects_folder":false,"modes":["Work"]}]}'
local reads, calls, clock = 0, 0, 0
local focus_reads = 0
local focus_text = '{"version":1,"mode":"Work","modes":["Work","Personal"],"looks":{"Work":{"symbol":"briefcase.fill"}},"by":"test","at":42}'
local io = {
	getenv = function(k) return ({HOME=home, XDG_CONFIG_HOME="/tmp/focus-test/config", XDG_STATE_HOME="/tmp/focus-test/state", AGENT_RADAR_FIXTURE="1"})[k] end,
	fs = { exists = function() return true end, read = function(path)
		if path == "/tmp/focus-test/state/agent-areas/focus.json" then
			focus_reads += 1
			return assert(focus_text, "absent")
		end
		assert(path == "/tmp/focus-test/config/agent-areas/areas.json", path)
		reads += 1
		return areas_file
	end },
	now = function() return clock end,
}
local which = Areas.which
Areas.which = function(...)
	calls += 1
	return which(...)
end
local agents, locals = {}, {}
for n = 1, 30 do
	agents[n] = {pane=n, cwd=home .. "/@dev/p" .. n, name="Agent " .. n, project="p" .. n, state="waiting_input", since=10, alert=true, focused=false}
	locals[n] = true
end
local wt = home .. "/.omp/wt/rumen-fix"
local project, main = radar.repo(wt, function(dir) return dir == wt end, function(dir)
	return if dir == wt then "gitdir: " .. home .. "/@dev/rumen/.git/worktrees/rumen-fix\n" else nil
end)
assert(project == "rumen" and main == home .. "/@dev/rumen")
agents[1].cwd, agents[1].home = wt, main
local function build(on)
	radar.place(agents, 100)
	local snapshot = if on then F.current else nil
	return W.build({window="main", gen="g", now=100, agents=agents, queue=radar.attention(agents, 100), others={}, areas=if snapshot ~= nil then snapshot.areas else nil, focus=if snapshot ~= nil then snapshot.focus else nil})
end
F.poll(false, agents, io, locals)
assert(reads == 0 and calls == 0 and F.current == nil)
assert(build(false).agents[1].areas == nil)
F.poll(true, agents, io, locals)
assert(calls == 30, "first poll: 30 distinct anchors")
for _, a in agents do assert(F.current.areas[a.pane] ~= nil, "new agents and the snapshot commit as a pair") end
assert(focus_reads == 1 and F.current.focus.mode == "Work")
assert(F.current.focus.by == "test" and F.current.focus.at == 42 and #F.current.focus.known == 2)
assert(F.current.focus.looks.Work.symbol == "briefcase.fill")
assert(table.concat(F.current.areas[1], ",") == "oss,dev", "linked worktree uses its main checkout")
local first = build(true)
-- The poll exports before publishing. A file change between those consumers
-- must not trigger a second read or give the roster another value.
local snapshot = F.current
local queue = radar.queue_entries(agents, 100, snapshot.areas)
local exported = radar.attention_json(radar.attention_file(queue, true, 100, nil, snapshot.focus), json)
local saved_text = focus_text
focus_text = '{"version":1,"mode":"Personal"}'
local same_poll = build(true)
assert(same_poll.focus == snapshot.focus and exported.focus.mode == same_poll.focus.mode)
assert(table.concat(exported.focus.view, ",") == table.concat(same_poll.focus.view, ","))
assert(table.concat(exported.queue[1].areas, ",") == table.concat(snapshot.areas[exported.queue[1].pane], ","))
assert(focus_reads == 1)
focus_text = saved_text
assert(radar.file_key(exported) == radar.queue_key(queue, nil, snapshot.focus))
assert(radar.attention_file(queue, false, 100, nil, snapshot.focus).focus == nil)
local key = W.key(first)
local decoded = Model.read(first)
assert(table.concat(decoded.agents[1].areas, ",") == "oss,dev")
assert(decoded.focus.mode == "Work" and decoded.focus.by == "test" and decoded.focus.looks.Work.symbol == "briefcase.fill")
do
	assert(exported.schema == 2 and exported.queue[1].domains == nil, "export carries areas, never domains")
	assert(first.agents[1].domains == nil and first.focus_registry == nil and first.folder_domains == nil, "raw list has no old fields")
	local summary = W.summary(first)
	assert(summary.focus_agents[1].areas ~= nil and summary.focus_agents[1].domains == nil, "summary carries only areas")
	local raw = table.clone(first)
	raw.agents = {table.clone(first.agents[1])}
	raw.agents[1].domains, raw.agents[1].areas = {"old"}, nil
	raw.focus_registry, raw.focus_areas_file = areas_file, nil
	raw.folder_domains, raw.folder_areas = {["/old"]={"old"}}, nil
	raw.facts = table.clone(first.facts)
	raw.facts.others = {{window="old",needs=1,working=0,idle=0,focus_agents={{lane="needs",domains={"old"}}}}}
	local refused = Model.read(raw)
	assert(refused.agents[1].areas == nil and refused.agents[1].domains == nil, "reader refuses old agent field")
	assert(refused.focus_areas_file == nil and refused.focus_registry == nil, "reader refuses old file field")
	assert(refused.folder_areas == nil and refused.folder_domains == nil, "reader refuses old folder field")
	assert(#refused.facts.others[1].focus_agents[1].areas == 0 and refused.facts.others[1].focus_agents[1].domains == nil, "reader refuses old summary field")
	print("ok raw transport and export refuse every old field")
end
clock += 3000
F.poll(true, agents, io, locals)
assert(calls == 30, "quiet poll: zero which calls")
assert(focus_reads == 2, "exactly one focus read per enabled poll")
assert(W.key(build(true)) == key)
Model.projects(decoded, 100)
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
local Lanes = require("../lib/v_lanes")
U.use(Fake.ui)
local render_settings = radar.settings({domain_focus=true})
render_settings.actions = require("../lib/contracts").default_actions()
local rendered = Lanes.render({
	list=decoded, now=100, settings=render_settings,
	ui={view="agents", lane="needs", cursor={needs=1}, drafts={}, gen="g", counter=1},
})
assert(rendered ~= nil and focus_reads == 2 and calls == 30, "one real lane render reads no focus and calls no which")
assert(calls == 30, "render model: zero which calls")
locals[2] = nil
F.poll(true, agents, io, locals)
assert(#F.current.areas[2] == 0, "remote path cannot match this Mac's areas file")
clock += 3000
areas_file = '{"version":1,"areas":[]}'
F.poll(true, agents, io, locals)
assert(calls == 59 and #F.current.areas[1] == 0, "areas file change clears all local anchor results")
local remote = table.clone(first)
remote.window = "other"
remote.agents = {table.clone(first.agents[1])}
remote.agents[1].pane = 99
local merged = W.merge(build(true), {remote}, 100)
for _, a in merged.agents do
	if a.pane == 99 then assert(table.concat(a.areas, ",") == "oss,dev") end
end
local off_merged = W.merge(build(false), {remote}, 100)
for _, a in off_merged.agents do assert(a.areas == nil, "off drops another window's old area data") end
assert(off_merged.focus == nil)
assert(focus_reads == 4)
focus_text = "not JSON"
F.poll(true, agents, io, locals)
assert(F.current.focus.mode == nil and F.current.focus.view == nil and #F.current.focus.known == 0 and next(F.current.focus.looks) == nil)
focus_text = nil
F.poll(true, agents, io, locals)
assert(F.current.focus.view == nil and focus_reads == 6)
local last_reads, last_calls = reads, calls
local off_key = radar.queue_key(radar.queue_entries(agents, 100))
focus_text = '{"version":1,"mode":"Personal"}'
F.poll(false, agents, io, locals)
assert(reads == last_reads and calls == last_calls and focus_reads == 6)
assert(radar.queue_key(radar.queue_entries(agents, 100)) == off_key, "off: changing the focus file does not request a write")
assert(F.path(function(k) return ({HOME="/Users/real", AGENT_RADAR_FIXTURE="1"})[k] end) == nil)
areas_file = '{"version":1,"areas":[{"name":"dev","paths":["~/@dev"],"modes":["Work"]},{"name":"oss","paths":["~/@dev/rumen"],"projects_folder":false,"modes":["Work"]}]}'
clock += 3000
F.poll(true, agents, io, locals)
local read_before, focus_before, which_before = reads, focus_reads, calls
local began = os.clock()
for _ = 1, 1000 do
	clock += 3000
	F.poll(true, agents, io, locals)
end
local elapsed = os.clock() - began
assert(reads - read_before == 1000 and focus_reads - focus_before == 1000 and calls == which_before)
print(string.format("ok   unchanged poll cost: 1 areas file + 1 focus read, 0 which; injected IO 30 agents, 1000 polls %.3f ms total / %.3f us each", elapsed * 1000, elapsed * 1e6 / 1000))
local before_text_change = calls
areas_file ..= "\n"
clock += 3000
F.poll(true, agents, io, locals)
assert(calls == before_text_change + 29, "changed areas file file text clears the cache even when decoded content matches")
clock += 3000
F.poll(true, agents, io, locals)
assert(calls == before_text_change + 29, "a rebuilt view with unchanged text keeps the cache")
print("ok   areas file text changes invalidate lookup results; unchanged text retains them")
-- Switching back on before a poll must not pair new agents with the old snapshot.
assert(F.current.focus.mode == "Personal")
local next_agents = table.clone(agents)
next_agents[1] = table.clone(agents[1])
next_agents[1].cwd, next_agents[1].home = "/outside", nil
focus_text = '{"version":1,"mode":"Work"}'
local before_off_reads, before_off_calls = focus_reads, calls
F.poll(false, next_agents, io, locals)
agents = next_agents
assert(F.current == nil and focus_reads == before_off_reads and calls == before_off_calls)
local function export_on()
	local current = F.current
	local entries = radar.queue_entries(agents, 100, if current ~= nil then current.areas else nil)
	return radar.attention_json(radar.attention_file(entries, true, 100, nil, if current ~= nil then current.focus else nil), json)
end
local pending_list, pending_export = build(true), export_on()
assert(pending_list.focus == nil and pending_export.focus == nil, "on without a poll: no focus keys")
for _, row in pending_list.agents do assert(row.areas == nil) end
for _, row in pending_export.queue do assert(row.areas == nil) end
F.poll(true, agents, io, locals)
local resumed_list, resumed_export = build(true), export_on()
assert(resumed_list.focus.mode == "Work" and resumed_export.focus.mode == "Work")
assert(#resumed_list.agents[1].areas == 0 and #F.current.areas[1] == 0, "next enabled poll uses the new agents")
assert(focus_reads == before_off_reads + 1)
print("ok   on/off/on: no stale snapshot before the next enabled poll")
for _, case in {
	{ '{"version":1,"modes":[]}', true },
	{ '{"version":1,"modes":["Work"]}', true },
	{ '{"version":1}', false },
	{ '{"version":1,"modes":{}}', false },
	{ '{"version":2,"modes":[]}', false },
	{ 'broken', false },
} do
	focus_text = case[1]
	F.poll(true, agents, io, locals)
	assert(F.current.focus.known_present == case[2], "poll preserves only a usable modes array")
	assert(Model.read(build(true)).focus.known_present == case[2], "roster preserves array presence")
end
print("ok   known modes presence: empty, populated, absent, malformed and unsupported version")
focus_text = '{"version":1,"mode":"Work","areas":["missing","dev","missing","other"]}'
F.poll(true, agents, io, locals)
local direct = Model.read(build(true)).focus
assert(table.concat(direct.direct, ",") == "missing,dev,missing,other")
assert(table.concat(direct.unknown, ",") == "missing,other")
local wire = export_on()
assert(wire.focus.direct == nil and wire.focus.unknown == nil and wire.focus.how == nil)
local fields = 0; for _ in wire.focus do fields += 1 end
assert(fields == 2, "export focus remains exactly mode and view")
print("ok   poll retains direct identity and unknown names only in roster transport")
Areas.which = which
print("ok   area poll: first 30, quiet 0, render 0; linked worktree, remote host, areas file invalidation and merged rows")
