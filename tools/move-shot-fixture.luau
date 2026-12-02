-- Fixture backend for tools/shots.sh moves. It never dispatches a real move.
local V = {}
local state = { records = {} }
local agent = { pane = 8, state = "working", title = "LEAD: Finish the release",
	cost = { text = "+$0.24", why = "Its next turn reads 61k tokens without the cache" } }
function V.offer(ctx) ctx.agents = { agent }; return ctx end
function V.state() return state end
function V.set_costs() end
function V.publish_projects() end
function V.open(offer)
	local from, to = offer.from, offer.to
	local r = { from = from, to = to, project = offer.project, owner = offer.owner,
		agents = {agent}, generation = "preview", digest = "fixture", phase = "planned" }
	r.plan = {
		sync = {{ service = "Syncthing", root = to:match("^(.*)/"), ["end"] = "into", size = 1.4e9,
			devices = 2, generated = 1.2e9, generated_names = {"node_modules", ".venv"} }},
		changes = {{ id = "omp", kind = "omp_mv" },
			{ id = "sphere", kind = "spheres_file", file = "~/.config/simul/spheres.json" },
			{ id = "link", kind = "link", path = "~/work/ledger-docs/app" }},
		manual = {{ id = "venv", kind = "venv", tool = "Python", file = from .. "/.venv",
			todo = "Make the Python environment .venv again", why = "Its scripts name the old path, so its commands fail until you make it again" }},
		found = {{ file = "~/Library/LaunchAgents/com.user.ledger-backup.plist", lines = 2 }},
		searched = { complete = true },
	}
	state.sheet = r
end
function V.wait()
	local r = state.sheet
	state.sheet = nil
	r.phase = "waiting"
	state.records = { r }
	state.active = r
end
function V.cancel()
	local r = state.records[1]
	if r and r.phase == "waiting" then
		-- A fixture transition for the next capture; no disk move occurs.
		state.active = nil
		r.phase, r.id = "finished", "fixture"
		r.disk = { outcome = "success" }
		r.done = { "omp", "sphere" }
		r.failed = {{ id = "link", why = "It changed after the plan; the link still names the old folder" }}
	else state.sheet = nil end
end
return V