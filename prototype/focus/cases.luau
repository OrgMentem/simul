--!strict
-- Focus data fixture (contract 2b9e8c9). The
-- fixture's `focus` scenario: five spheres in a spheres file, agents in every
-- lane spread over them, agents in no sphere, a project in two spheres, an
-- agent in a linked worktree (its second anchor is the main checkout, from
-- simul.repo), and an agent in `personal` that comes to need you 12 s after the
-- scenario starts (a hidden agent that comes to need you).
--
-- Callers: prototype/fixture.luau (`dir`, `sessions`, `specs`, `adjust`),
-- prototype/focus/run (the spheres file).

local simul = require("../../lib/simul")

local Cases = {}

-- The fixture's home folder (fixture.luau FIXTURE_HOME): `~` in the spheres file.
Cases.HOME = "/Users/fixture"

-- prototype/focus/run writes the spheres file. Dev covers ~/Projects; oss
-- also covers cedar-cli there. Research covers ~/Research and field-index in
-- ~/Projects. Personal covers ~/Personal and clients covers ~/@clients.

-- Seconds after the start when calendar's agent comes to need you.
Cases.LATE_S = 12

local DIRS: { [string]: string } = {
	["raven-kit"] = "~/Projects/raven-kit",
	["harbor-ci"] = "~/Projects/harbor-ci",
	["ledger-app"] = "~/Projects/ledger-app",
	["cedar-cli"] = "~/Projects/cedar-cli",
	["field-index"] = "~/Projects/field-index",
	["sample-configs"] = "~/Research/sample-configs",
	mailroom = "~/Personal/mailroom",
	calendar = "~/Personal/calendar",
	notes = "~/Personal/notes",
	["client-essays"] = "~/@clients/client-essays",
	["client-reports"] = "~/@clients/client-reports",
	scratch = "~/scratch",
	dotfiles = "~/dotfiles",
}

function Cases.expand(path: string): string
	if path == "~" then
		return Cases.HOME
	elseif string.sub(path, 1, 2) == "~/" then
		return Cases.HOME .. string.sub(path, 2)
	end
	return path
end

function Cases.dir(project: string): string?
	local dir = DIRS[project]
	return if dir ~= nil then Cases.expand(dir) else nil
end

-- Tern sessions with no agent: one project per kind (personal, clients, none).
function Cases.sessions(): { any }
	return {
		{ id = 4, name = "Default", cwds = { Cases.HOME } },
		{ id = 5, name = "notes", cwds = { Cases.dir("notes") } },
		{ id = 6, name = "client-reports", cwds = { Cases.dir("client-reports") } },
		{ id = 7, name = "dotfiles", cwds = { Cases.dir("dotfiles") } },
	}
end

-- Repo-only projects exercise the cards without an agent or Tern session.
function Cases.layers(now: number): any
	local out: any = { git = {}, forge = {}, repos = {}, providers = {}, have = { forge = false } }
	for _, row in { { "dev-archive", "/Projects/" }, { "personal-archive", "/Personal/" } } do
		local cwd = Cases.HOME .. row[2] .. row[1]
		out.git[cwd] = { b = "main", def = true, d = 0, a = 0, t = now - 3600 }
		table.insert(out.repos, { n = row[1], c = cwd, t = now - 3600 })
	end
	return out
end

function Cases.background(): { any }
	return {
		{ pane = 4294967310, title = "DEV-BG: Index the archive", project = "raven-kit", working = true, age = 420 },
		{ pane = 4294967311, title = "PERSONAL-BG: Sort the inbox", project = "mailroom", working = false, age = 2400, needs = true },
	}
end

-- The agent in a linked worktree: omp's `worktree.onStart` puts it outside
-- ~/Projects, so its cwd is in no sphere; its second anchor is.
local WORKTREE = "~/.omp/wt/raven-kit-focus"
local WORKTREE_GIT = "gitdir: " .. Cases.HOME .. "/Projects/raven-kit/.git/worktrees/raven-kit-focus\n"

local LATE = 9512

function Cases.specs(): { any }
	local function idle(pane: number, title: string, project: string, age: number, text: string, extra: { [string]: any }?): any
		local spec: any = { pane = pane, state = "idle", title = title, project = project, age = age, text = text, model = "Sonnet 5.5", session = pane - 9500, version = "0.70.0", context = 0.2 }
		for k, v in extra or {} do
			spec[k] = v
		end
		return spec
	end
	return {
		-- dev
		{
			pane = 9501, state = "working", title = "FOCUS-LEAD: Redesign the roster", project = "raven-kit", age = 720,
			model = "Opus 5.5", session = 1, version = "0.70.0", context = 0.52,
			progress = { phase = "build", phase_i = 2, phase_n = 3, done = 6, total = 9, current = "Edit lanes.css" },
			tool = { name = "edit", target = "lanes.css" },
			hands = { { to = 9503, ago = 600 }, { to = 9510, ago = 600 } },
		},
		{
			pane = 9502, state = "idle", title = "\u{eafe} FOCUS: Pick the focus control", project = "raven-kit", age = 300,
			model = "Opus 5.5", from = "working", alert = true, session = 2, result = "done", context = 0.31, version = "0.70.0",
			text = "Three designs are ready in the worktree. Which control do you want to keep?",
			cache = { age = 300, ttl = 3600 }, wt = WORKTREE,
		},
		idle(9503, "FOCUS-DEV: Fix the sandbox shot", "harbor-ci", 1800, "The shot now waits for the frame. All tests pass.", { prompt_from = "FOCUS-LEAD", turn_age = 599 }),
		{ pane = 9504, state = "parked", title = "Check the invoices", project = "ledger-app", age = 90000, model = "Sonnet 5.5", nolaunch = true, text = "Parked until the new quarter starts." },
		-- oss (and dev): cedar-cli
		{
			pane = 9505, state = "waiting_input", title = "\u{f0453} CEDAR: Publish 0.9", project = "cedar-cli", age = 540,
			model = "Opus 5.5", alert = true, session = 5, text = "Push tag v0.9.0 to origin?", context = 0.41, version = "0.70.0",
			cache = { age = 60, ttl = 3600 },
		},
		idle(9506, "Triage the issues", "cedar-cli", 7200, "Twelve issues are labelled; three need a reply from you."),
		-- research (and dev): field-index; research: sample-configs
		{
			pane = 9507, state = "working", title = "Index the field notes", project = "field-index", age = 900,
			model = "Sonnet 5.5", session = 7, version = "0.70.0", context = 0.33,
			progress = { phase = "index", phase_i = 1, phase_n = 2, done = 140, total = 400, current = "Read batch 4" },
			tool = { name = "read", target = "field-notes/batch-4" },
		},
		idle(9508, "Compare the sample configs", "sample-configs", 14400, "The summary is in sample-configs.md."),
		{
			pane = 9509, state = "idle", title = "\u{eafe} CONFIG: Choose a sample config", project = "sample-configs", age = 420,
			model = "Opus 5.5", from = "working", alert = true, session = 9, result = "done", context = 0.24, version = "0.70.0",
			text = "Both configs pass. Which one should the quick-start guide use?", cache = { age = 420, ttl = 3600 },
		},
		-- personal
		{
			pane = 9510, state = "waiting_input", title = "\u{eafe} MAILROOM: Move the inbox rules", project = "mailroom", age = 600,
			model = "Opus 5.5", alert = true, session = 10, version = "0.70.0", context = 0.41,
			text = "The rules are written. Move them to the live inbox now?", cache = { age = 600, ttl = 3600 },
			prompt_from = "FOCUS-LEAD", turn_age = 599,
		},
		{ pane = 9511, state = "exited", title = "Export the old calendar", project = "calendar", age = 1800, result = "exited", model = "Sonnet 5.5", nolaunch = true, nocache = true, text = "The export is in calendar.ics." },
		{
			pane = LATE, state = "working", title = "Book a rehearsal room", project = "calendar", age = 200,
			model = "Sonnet 5.5", session = 12, version = "0.70.0", context = 0.12,
			progress = { phase = "book", done = 1, total = 3, current = "Find a free slot" },
			late = true,
		},
		-- clients
		{
			pane = 9513, state = "working", title = "Review client samples", project = "client-essays", age = 900,
			model = "Sonnet 5.5", session = 13, version = "0.70.0", context = 0.33,
			progress = { phase = "review", phase_i = 1, phase_n = 2, done = 11, total = 28, current = "Review sample 12" },
			tool = { name = "read", target = "samples/12.md" },
		},
		idle(9514, "Write the review note", "client-essays", 21600, "The note is in review.md."),
		-- no sphere
		{
			pane = 9515, state = "waiting_input", title = "Try the new parser", project = "scratch", age = 360,
			model = "Sonnet 5.5", alert = true, session = 15, version = "0.70.0", context = 0.12,
			text = "The parser reads the sample. Keep the folder?", cache = { age = 360, ttl = 3600 },
		},
		idle(9516, "Scratch session", "", 21600, "Nothing to report.", { nolaunch = true }),
		{ pane = 9517, state = "parked", title = "Clean the dotfiles", project = "scratch", age = 50400, model = "Sonnet 5.5", nolaunch = true, text = "Parked while the review waits." },
	}
end

-- A fixture agent as the window half lists it, made to fit the scenario: the
-- worktree agent's cwd and its second anchor (the real `simul.repo`, over a
-- stub `.git` file), and calendar's agent, which comes to need you
-- Cases.LATE_S after the start.
function Cases.adjust(spec: any, agent: any, t0: number, now: number, late_s: number?)
	if spec.wt ~= nil then
		local cwd = Cases.expand(spec.wt)
		local name, home = simul.repo(cwd, function(dir: string): boolean
			return dir == cwd
		end, function(dir: string): string?
			return if dir == cwd then WORKTREE_GIT else nil
		end)
		agent.cwd, agent.home = cwd, home
		agent.project = name
		if agent.launch ~= nil then
			agent.launch.cwd, agent.launch.shell_cwd = cwd, cwd
		end
	end
	local deadline = t0 + (late_s or Cases.LATE_S)
	if spec.late == true and now >= deadline then
		agent.state = "waiting_input"
		agent.since = deadline
		agent.from = "working"
		agent.alert = true
		agent.last_message = "The rehearsal room is free on Tuesday at 18:00 or Thursday at 19:00. Which slot should I book?"
		agent.turn_started = deadline - 200
		agent.cache = nil
	end
end

return Cases
