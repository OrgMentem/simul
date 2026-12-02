--!nonstrict
local H = require("./focus_runtime")
local Fake = require("./fake_ui")
local Move = require("../../lib/v_move")
local Page = require("../../lib/v_page")
local Editor = require("../../lib/spheres_editor")
local Reply = require("../../lib/reply")
local Spheres = require("../../lib/spheres")
local U = require("../../lib/ui")
local sample = require("../samples/model")
local Cases = {}

function Cases.run(R)
	U.use(Fake.ui)
	local from, to = "/work/ledger-app", "/acme/ledger-app"
	Editor.view = function()
		return { reg = {
			home = "/test", placements = { [from] = "acme" }, spheres = { { name = "acme", projects_folder = "/acme" } },
		} }
	end
	local roster = R.init(H.cx, nil)
	R.adopt(roster, sample.list, os.time())
	roster.ui.page = { name = "ledger-app", passing = true }
	local list = {}
	local state = { records = {} }
	Move.run.offer = function(offer) offer.agents, offer.exists = list, H.files[to] ~= nil; return offer end
	Move.run.state = function() return state end
	Move.run.open = function(offer)
		state.sheet = { from = offer.from, to = offer.to, phase = "planned", generation = "preview", agents = list }
	end
	local function page() return Page.render(R.ctx(roster)) end
	local function has(root, words) assert(string.find(Fake.text(root), words, 1, true), words) end
	local function tap(act, value) R.perform(roster, act, value, nil, nil) end
	local function has_button(root, key, act)
		assert(Fake.act(Fake.by_key(root, key)) == act, tostring(act))
	end
	has(page(), "Its folder is outside the projects folder of acme")
	has_button(page(), "f1", "page-mv-open=" .. to)
	H.files[to] = ""
	has(page(), to .. " already exists")
	has_button(page(), "f1", nil)
	H.files[to] = nil
	list = {{ state = "waiting_input", title = "LEAD: Ask me" }}
	has(page(), "Answer its question first: Ask me")
	has_button(page(), "f1", nil)
	list = {{ state = "idle", title = "LEAD: Fix it", cost = { text = "cold", why = "cache expired" } }}
	has(page(), "Its agent stops and resumes there: Fix it")
	tap("page-mv-open", to)
	local function sheet() return Move.sheet(R.ctx(roster), Editor.home) end
	assert(Fake.by_key(sheet(), "go") and not Fake.act(Fake.by_key(sheet(), "go")), "the spinner state must block confirmation")
	local r = state.sheet
	r.digest = "plan"
	r.plan = { changes = {{ id = "link", kind = "link", path = "/tmp/link" }},
		manual = {{ id = "venv", kind = "venv", file = "/tmp/.venv", todo = "Make the Python environment .venv again", why = "Old folder" }},
		found = {{ file = "/tmp/config", lines = 2 }}, searched = { complete = false },
		sync = {{ service = "Syncthing", root = "/work", ["end"] = "out", devices = 1 },
			{ service = "Syncthing", root = "/acme", ["end"] = "into", devices = 2, size = 1.4e9 }},
	}
	local preview = sheet()
	has(preview, "Syncthing syncs /work")
	has(preview, "1.4 GB goes to 2 other devices")
	has(preview, "Fix it")
	has(preview, "cold")
	has(preview, "Simul changes")
	has(preview, "Left for you")
	has(preview, "2 lines")
	has(preview, "Simul could not finish searching all folders.")
	has_button(preview, "go", "move-confirm=preview:plan")
	list[1].state = "working"
	has(page(), "Move folder when it finishes")
	has_button(sheet(), "go", "move-wait=preview:plan")
	state.sheet, r.phase = nil, "waiting"
	state.records = { r }
	has(page(), "Its folder moves to " .. to .. " when its agent finishes")
	has_button(page(), "f1", "move-cancel=preview")
	local cancelled
	Move.run.cancel = function(generation) cancelled = generation end
	tap("move-cancel", "preview")
	assert(cancelled == "preview")
	r.id, r.phase, r.marker = "move", "unknown", "/acme/recovery-marker"
	has(page(), "Simul could not verify the folder move")
	has(page(), from .. " → " .. to .. " · " .. r.marker)
	r.phase, r.disk, r.failed = "finished", { outcome = "success" }, {{ id = "link", why = "It changed" }}
	local after = page()
	has(after, "Simul did not change /tmp/link")
	has(after, "Make the Python environment .venv again")
	has(after, "1 file still names " .. from)
	has(after, "Its folder is in the projects folder of acme")
	has(after, to)
	local retried, marked
	Move.run.retry = function(id, change) retried = id .. ":" .. change end
	Move.run.mark_done = function(id, change) marked = id .. ":" .. change end
	tap("page-mv-fix", "move:failed:link:1")
	tap("page-mv-fix", "move:manual:venv:2")
	assert(retried == "move:link" and marked == "move:venv")
	state.records = {}
	tap("page-mv-agent", to)
	assert(roster.ui.sheet and roster.ui.sheet.kind == "new", "the agent fix must open the form")
	assert(roster.ui.sheet.form.cwd == "/acme")
	assert(string.find(roster.ui.sheet.form.prompt.text, "Show me the list and wait for my go-ahead.", 1, true))

	Move.run.notes = function() return { session = { id = "move", from = from, to = to } } end
	local note = "Note: this project's folder moved from " .. from .. " to " .. to .. "."
	assert(Reply.move_note("session", "send-1") == note)
	assert(Reply.move_note("session", "send-2") == nil)
	Reply.move_ack("send-1", "unconfirmed")
	assert(Reply.move_note("session", "send-2") == nil)
	Reply.move_ack("send-1", "not_delivered")
	assert(Reply.move_note("session", "send-2") == note)
	assert(Reply.move_wire("send-2", "Continue") == note .. "\n\nContinue")
	Reply.move_ack("send-2", "done", "recalled")
	local draft = { pane = 7, state = "idle", buf = { text = "" } }
	local function action(text, answer)
		draft.state = "idle"
		return Reply.action(roster.ui, draft, roster.pane, os.time(), text, answer, nil, nil, "session")
	end
	assert(action("/model").payload.text == "/model")
	assert(action("yes", { question = "continue?", step = "question" }).payload.text == "yes")
	local record = action("Continue")
	assert(record.payload.text == note .. "\n\nContinue" and draft.sent_text == "Continue")
	Reply.move_ack(record.id, "sent")
	assert(action("Again").payload.text == "Again")
	print("ok move roster: offer, blocked, preview, wait, recovery, follow-up, agent form and note reservation")
end
return Cases