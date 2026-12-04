--!nonstrict
-- Synthetic atlas folder move for tools/shots.sh. No disk move takes place.
local V = {}
local state = { records = {} }
local agents = {
	{ pane = 7001, state = "idle", title = "\u{eafe} STALL: Give ideas to overcome atlas stall",
		cost = { text = "+$0.08", why = "Restarting clears its prompt cache" } },
	{ pane = 7002, state = "idle", title = "\u{f0453} MERGE: Document atlas intent", cost = "cold" },
}
local generation = 0
local turn_started = false

local function atlas_plan(r)
	local home = tern.getenv("SIMUL_SPHERES_HOME")
	local timed_out = { home .. "/.config" }
	for i = 1, 36 do timed_out[i + 1] = string.format("%s/work/repo-%02d", home, i) end
	local inside = { count = 557, lines = 801, files = {} }
	for i = 1, 50 do
		inside.files[i] = { file = string.format("%s/notes/log-%02d.md", r.from, i), lines = 1 + i % 3 }
	end
	return {
		sync = {{ service = "Syncthing", root = home .. "/acme", ["end"] = "into", size = 1.4e9,
			devices = 2, generated = 1.2e9, generated_names = { "node_modules", ".venv" } }},
		changes = {
			{ id = "omp", kind = "omp_mv" },
			{ id = "spheres", kind = "spheres_file", file = home .. "/.config/simul/spheres.json" },
			{ id = "link:docs", kind = "link", path = home .. "/work/atlas-docs/app" },
			{ id = "link:bin", kind = "link", path = home .. "/bin/atlas" },
			{ id = "provider:rumen", kind = "provider", provider = "rumen", label = "Rumen", file = home .. "/.config/rumen/config.yaml" },
		},
		providers = {{ id = "rumen", label = "Rumen", holds = true }},
		manual = {{ id = "chezmoi:rumen", kind = "chezmoi", label = "chezmoi",
			file = home .. "/.local/share/chezmoi/dot_config/rumen/config.yaml",
			why = "chezmoi apply would put the old path back" }},
		found = {
			{ file = home .. "/.config/atlas/release.toml", lines = 1 },
			{ file = home .. "/Library/LaunchAgents/com.example.atlas-backup.plist", lines = 2 },
			{ file = home .. "/bin/deploy-atlas", lines = 1 },
			{ file = home .. "/work/atlas-docs/.gitmodules", lines = 3 },
		},
		inside = inside,
		searched = { complete = false, ms = 3000, timed_out = timed_out,
			coverage = {{ root = timed_out[1], complete = false }} },
	}
end

function V.offer(ctx)
	if ctx.project ~= "atlas" then return nil end
	if turn_started then
		local first = table.clone(agents[1])
		first.state = "working"
		ctx.agents = { first, agents[2] }
	else
		ctx.agents = agents
	end
	return ctx
end

function V.state() return state end
function V.set_costs() end
function V.publish_projects() end

function V.open(offer)
	generation += 1
	local r = table.clone(offer)
	r.generation, r.phase = "atlas-" .. generation, "planned"
	r.steps = { links = "wait", search = "wait", providers = { names = { "rumen", "kata" }, state = "wait" } }
	state.sheet = r
	local function later(ms, change)
		tern.timer(ms, function()
			if state.sheet == r then change() end
		end)
	end
	later(800, function() r.steps.links = "done" end)
	later(1600, function() r.steps.providers.state = "done" end)
	later(2600, function() r.steps.search = "done" end)
	later(2900, function() r.plan, r.digest, r.steps = atlas_plan(r), r.generation, nil end)
end

function V.search_longer(generation_id)
	local r = state.sheet
	if not r or r.generation ~= generation_id or not r.plan or r.longer or (r.search_ms or 3000) >= 15000 then return end
	r.search_ms, r.longer = 15000, true
	tern.timer(1800, function()
		if state.sheet ~= r then return end
		r.plan.searched = { complete = true, ms = 4200,
			coverage = {{ root = tern.getenv("SIMUL_SPHERES_HOME") .. "/.config", complete = true }} }
		r.longer = nil
	end)
end

local function finish(r)
	state.sheet, state.active = nil, nil
	r.phase, r.id = "finished", r.generation
	r.disk = { outcome = "success" }
	r.done = { "omp", "spheres", "link:bin", "provider:rumen" }
	r.failed = {{ id = "link:docs", why = "It changed after the plan; the link still names the old folder" }}
	state.records = { r }
end

function V.confirm(digest, generation_id)
	local r = state.sheet
	if r and r.generation == generation_id and r.digest == digest and not r.longer then finish(r) end
end

function V.wait(digest, generation_id)
	local r = state.sheet
	if not r or r.generation ~= generation_id or r.digest ~= digest then return end
	state.sheet, state.active = nil, r
	r.phase = "waiting"
	state.records = { r }
	tern.timer(2400, function()
		if state.active == r then finish(r) end
	end)
end

function V.cancel(generation_id)
	local r = state.sheet or state.active
	if not r or r.generation ~= generation_id then return end
	-- After the first review, the fixture starts a turn so the next plan can wait.
	turn_started = true
	state.sheet, state.active, state.records = nil, nil, {}
end
return V