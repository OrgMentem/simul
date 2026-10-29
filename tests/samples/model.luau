--!strict
-- A sample roster list (schema 2) that follows lib/contracts.luau: 11 synthetic
-- agents across the four lanes, every reason the cards draw, a loop pair, an
-- outdated omp, high context, parked and exited agents, and another window.
-- View and model tests load it with require; `now` is the clock it assumes.

local C = require("../../lib/contracts")

local now = 1793260000

local list: C.List = {
	schema = 2,
	window = "main",
	gen = "6ae2c000.0.1a2b3c",
	rev = 42,
	at = now,
	agents = {
		{
			pane = 102, lane = "needs", state = "waiting_input", since = now - 540,
			title = "Publish the release", icon = nil, tag = "ship", project = "papyrus", cwd = "/work/papyrus",
			session = 7, model = "Opus 5.5", text = "Push tag v2.4.0 to origin?",
			reason = { kind = "dialog", source = "signal" },
			dialog = { question = "Push tag v2.4.0 to origin?", options = { "yes", "no" } },
			cache = { tone = "expiring", left_s = 60, deadline = now + 60, ttl = 300, seen = false },
			context = 0.41, queue = 1, seen = false, dismissed = false, alert = true,
		},
		{
			pane = 101, lane = "needs", state = "idle", since = now - 180,
			title = "Pick a migration path", icon = nil, tag = "ledger", project = "ledger-app", cwd = "/work/ledger-app",
			session = 3, model = "Opus 5.5",
			text = "The ledger has 412 rows in the old schema. I can migrate them now (about 2 min), or keep both readers for a week and migrate later. Which do you want: migrate now, or keep both readers for a week?",
			reason = { kind = "asks", source = "judge", need = "Which do you want: migrate now, or keep both readers for a week?", confidence = 0.97 },
			cache = { tone = "warm", left_s = 240, deadline = now + 240, ttl = 300, seen = true },
			context = 0.24, queue = 2, seen = true, dismissed = false, alert = false,
		},
		{
			pane = 104, lane = "needs", state = "idle", since = now - 1500,
			title = "Test the phone layout", icon = nil, tag = "phone", project = "radar-kit", cwd = "/work/radar-kit",
			session = 5, model = "Sonnet 5.5",
			text = "The store review is still pending, so I cannot test the phone layout yet. Everything else is done.",
			reason = { kind = "blocked", source = "judge", need = "The store review is still pending, so I cannot test the phone layout yet.", confidence = 0.88, open_todos = 2 },
			cache = { tone = "unknown", seen = false },
			context = 0.33, queue = 3, seen = false, dismissed = false, alert = true,
		},
		{
			pane = 103, lane = "needs", state = "idle", since = now - 3600,
			title = "Rebuild the search index", icon = nil, tag = nil, project = "ledger-app", cwd = "/work/ledger-app",
			session = 3, model = "Sonnet 5.5", text = "The index build failed: the disk is full.",
			reason = { kind = "failed", source = "signal" },
			cache = { tone = "cold", left_s = 0, deadline = now - 600, ttl = 300, seen = false },
			context = 0.52, queue = 4, seen = false, dismissed = false, alert = true,
		},
		{
			pane = 105, lane = "working", state = "working", since = now - 720,
			title = "Redesign the roster", icon = nil, tag = "src", project = "radar-kit", cwd = "/work/radar-kit",
			session = 5, model = "Opus 5.5",
			progress = { phase = "build", phase_i = 2, phase_n = 2, done = 6, total = 9, current = "Edit lanes.css" },
			tool = { name = "edit", target = "lanes.css" },
			context = 0.27, seen = false, dismissed = false, alert = false,
		},
		{
			pane = 106, lane = "working", state = "working", since = now - 1500,
			title = "Parse the export files", icon = nil, tag = "vault", project = "browser-kit", cwd = "/work/browser-kit",
			session = 9, model = "Opus 5.5",
			progress = { phase = "tests", phase_i = 1, phase_n = 1, done = 3, total = 5, current = "Run the test suite" },
			tool = { name = "bash", target = "pytest tests/test_export.py" },
			loop = { partner = 107, partner_title = "Review the handoffs", holds = true, handoffs_hour = 6 },
			context = 0.72, seen = false, dismissed = false, alert = false,
		},
		{
			pane = 107, lane = "working", state = "idle", since = now - 90,
			title = "Review the handoffs", icon = nil, tag = "pilot", project = "browser-kit", cwd = "/work/browser-kit",
			session = 9, model = "Opus 5.5", text = "The second pass is ready for your review.",
			loop = { partner = 106, partner_title = "Parse the export files", holds = false, handoffs_hour = 6 },
			context = 0.31, seen = false, dismissed = false, alert = false,
		},
		{
			pane = 108, lane = "idle", state = "idle", since = now - 2400,
			title = "Plan the backup check", icon = nil, tag = nil, project = "homebase", cwd = "/work/homebase",
			session = 11, model = "Sonnet 5.5", text = "Backups verified on both servers.",
			omp = { version = "0.69.0", latest = "0.70.0", outdated = true },
			context = 0.12, seen = true, dismissed = false, alert = false,
		},
		{
			pane = 109, lane = "idle", state = "idle", since = now - 172800,
			title = "Prune the logs", icon = nil, tag = nil, project = "homebase", cwd = "/work/homebase",
			session = 11, model = "Opus 5.5", text = "Done. 3 files changed.",
			context = 0.88, seen = true, dismissed = false, alert = false,
		},
		{
			pane = 110, lane = "fleet", state = "parked", since = now - 7200,
			title = "Sort the old branches", icon = nil, tag = nil, project = "papyrus", cwd = "/work/papyrus",
			session = 7, model = "Opus 5.5", seen = true, dismissed = false, alert = false,
		},
		{
			pane = 111, lane = "fleet", state = "exited", since = now - 300,
			title = "omp", icon = nil, tag = nil, project = "", cwd = "",
			session = nil, model = nil, seen = true, dismissed = false, alert = false,
		},
	},
	facts = {
		counts = { needs = 4, working = 3, idle = 2, fleet = 2 },
		next_cold_s = 60,
		context_warm = 1,
		context_hot = 1,
		oldest_idle_s = 172800,
		outdated = 1,
		restartable = 1,
		latest = "0.70.0",
		parked = 1,
		exited = 1,
		projects = 6,
		others = { { window = "2", needs = 1, working = 0, idle = 0, bar = false } },
		synced = now,
		error = nil,
	},
}

return { now = now, list = list }
