--!nonstrict
local H = require("./focus_runtime")
local Fake = require("./fake_ui")
local Move = require("../../lib/v_move")
local Page = require("../../lib/v_page")
local Editor = require("../../lib/spheres_editor")
local Reply = require("../../lib/reply")
local Notes = require("../../lib/move_notes")
local Search = require("../../lib/move_search")
local U = require("../../lib/ui")
local sample = require("../samples/model")
local Cases = {}

function Cases.run(R)
	U.use(Fake.ui)
	local from, to = "/work/ledger-app", "/acme/ledger-app"
	local alternate = "/other/ledger-mirror"
	Editor.view = function()
		return { reg = {
			home = "/test", placements = { [from] = "acme", [alternate] = "acme" }, spheres = { { name = "acme", projects_folder = "/acme" } },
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
		state.sheet = { from = offer.from, to = offer.to, owner = offer.owner, project = offer.project,
			phase = "planned", generation = "preview", agents = list }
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
	local function sheet() return Move.sheet(R.ctx(roster), Editor.home, Move.owner(roster)) end
	assert(Move.sheet(R.ctx(roster), Editor.home, "other-roster") == nil, "U6: only the owner sees the sheet")
	local confirmed
	Move.run.confirm = function(digest, generation) confirmed = digest .. ":" .. generation end
	Move.act(R.ctx(roster), "move-confirm", "preview:plan", "other-roster")
	assert(not confirmed, "U6: a different roster cannot confirm")
	assert(Fake.by_key(sheet(), "go") and not Fake.act(Fake.by_key(sheet(), "go")), "the spinner state must block confirmation")
	local r = state.sheet
	r.digest = "plan"
	r.runs = {{ id = "serve", label = "Dev server", cwd = from .. "/api" }}
	r.plan = { changes = {{ id = "link", kind = "link", path = "/tmp/link" },
		{ id = "wt", kind = "worktree", path = "/work/ledger-test" }},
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
	has(preview, "Dev server")
	has(preview, "Simul stops it and starts it again in " .. to .. "/api")
	has_button(preview, "go", "move-confirm=preview:plan")
	list[1].state = "working"
	has(page(), "Move folder when it finishes")
	has_button(sheet(), "go", "move-wait=preview:plan")
	state.sheet, state.active, r.phase = nil, r, "waiting"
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
	r.phase = "finished"
	r.failed = {{ id = "run-stop:serve", kind = "recovery", file = "Stop Dev server yourself", why = "Simul cannot verify that the run stopped" }}
	has(page(), "Stop Dev server yourself")
	assert(not string.find(Fake.text(page()), "could not restore Stop", 1, true), "U7: the run that did not stop gives the next step")
	r.phase, r.failed = "unknown", nil
	local undos = 0
	local function on_move() undos += 1 end
	Move.poll(roster, on_move)
	r.phase, r.disk = "resuming", { outcome = "success" }
	Move.poll(roster, on_move)
	assert(undos == 0 and Move.page_path(roster.ui.page, from) == from, "U12: disk commit is not the finish transition")
	r.phase, state.active = "finished", nil
	r.failed = {{ id = "link", why = "It changed" }, { id = "wt", why = "The worktree changed" }}
	r.check = Search.merge(r, { found = {}, manual = r.plan.manual, searched = { complete = false,
		coverage = {{ root = "/tmp", complete = false }, { root = "/work", complete = true }} } })
	Move.poll(roster, on_move)
	assert(undos == 1 and Move.page_path(roster.ui.page, from) == to)
	Move.poll(roster, on_move)
	assert(undos == 1, "U12: Undo clears once")
	local after = page()
	has(after, "Simul did not change /tmp/link")
	has(after, "git worktree repair did not change /work/ledger-test")
	has(after, "Simul could not finish searching all folders.")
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
	tap("page-mv-fix", "move:failed:wt:2")
	assert(string.find(roster.ui.sheet.form.prompt.text, "git worktree repair did not change /work/ledger-test", 1, true))
	roster.ui.sheet = nil
	roster.ui.page = { name = "ledger-app", passing = true }
	has(page(), "Its folder is outside the projects folder of acme")
	assert(Move.page_path(roster.ui.page, from) == from, "U5: a new page at the former path must stay there")
	state.records = {}
	tap("page-mv-agent", to)
	assert(roster.ui.sheet and roster.ui.sheet.kind == "new", "the agent fix must open the form")
	assert(roster.ui.sheet.form.cwd == "/acme")
	assert(string.find(roster.ui.sheet.form.prompt.text, "Show me the list and wait for my go-ahead.", 1, true))
	roster.ui.sheet = nil
	list = {}
	local ls = table.clone(sample.list)
	ls.places = table.clone(ls.places or {})
	table.insert(ls.places, { name = "ledger-app", cwd = alternate })
	R.adopt(roster, ls, os.time())
	tap("page-move-at", #"ledger-app" .. ":ledger-app" .. alternate)
	assert(Move.target(roster.ui.page) == alternate, "U9: the bulb selects its folder, not the project's primary folder")
	has(page(), alternate .. " · placed by hand")
	tap("page-mv-open", to)
	assert(state.sheet == nil, "U9: an act naming a different folder must not open a sheet")
	tap("page-mv-open", "/acme/ledger-mirror")
	assert(state.sheet and state.sheet.from == alternate)

	-- A recheck can retain a newer hit that did not come from the original plan.
	local check = Search.merge({ from = from, to = to, check = {
		found = {{ file = "/tmp/newer", lines = 1 }, { file = "/work/clear", lines = 1 }},
	} }, { found = {}, searched = { complete = false,
		coverage = {{ root = "/tmp", complete = false }, { root = "/work", complete = true }} } })
	assert(#check.found == 1 and check.found[1].file == "/tmp/newer", "U10: carry hits in the incomplete root only")

	-- The two roster calls share a spool but cannot grant their own notes.
	local fs, json = H.tern.fs, H.tern.json
	local write, mkdir, exists, list_files, decode, encode = fs.write, fs.mkdir, fs.exists, fs.list, json.decode, json.encode
	local dirs, encoded = {}, {}
	local root = H.tern.plugin.data .. "/move-notes-v1"
	local function in_spool(path) return string.sub(path, 1, #root) == root end
	fs.mkdir = function(path) if in_spool(path) then dirs[path] = true else mkdir(path) end end
	fs.exists = function(path) return dirs[path] == true or exists(path) end
	fs.list = function(path)
		local ids = list_files(path)
		table.sort(ids)
		return ids
	end
	fs.write = function(path, text) if in_spool(path) then H.files[path] = text else write(path, text) end end
	json.encode = function(row)
		local raw = encode(row)
		if type(row) == "table" and row.session and row.move then encoded[raw] = table.clone(row) end
		return raw
	end
	json.decode = function(raw) return encoded[raw] or decode(raw) end
	H.values.folder_move_notes_v1 = { session = { id = "move", from = from, to = to } }
	local note = "Note: this project's folder moved from " .. from .. " to " .. to .. "."
	local function action(text, answer)
		local draft = { pane = 7, state = "idle", buf = { text = text, cursor = #text } }
		local record, session = Reply.action(roster.ui, draft, roster.pane, os.time(), nil, answer, nil, nil, "session")
		return record, session, draft
	end
	for _, cmd in { "/btw aside", " ?aside", "!pwd", "$ 1+1", "/model", " . ", "c" } do
		local record, eligible = action(cmd)
		assert(record.payload.text == cmd and eligible == nil, "U4: do not reserve on " .. cmd)
	end
	local _, answer_session = action("yes", { question = "continue?", step = "question" })
	assert(answer_session == nil, "U4: answers do not reserve")
	roster.ui.counter = 20
	local first, eligible, draft = action("Continue")
	local other, other_eligible = action("Elsewhere")
	local a, b, dispatches = {}, {}, 0
	local function dispatch() dispatches += 1 end
	assert(Reply.hold_move(a, first, eligible, dispatch))
	assert(Reply.hold_move(b, other, other_eligible, dispatch))
	assert(not Reply.poll_moves(a) and not Reply.poll_moves(b) and dispatches == 0, "U2: wait for the host")
	Notes.identify("PPID=17\n17 /Applications/Tern.app/Contents/MacOS/tern\n")
	Notes.tick(H.tern)
	assert(Notes.decision(H.tern, first.id) == nil, "U2: the app host cannot grant a note")
	local daemon = "PPID=18\n18 /Applications/Tern.app/Contents/MacOS/tern daemon\n"
	Notes.identify(daemon)
	Notes.tick(H.tern)
	H.files[root .. "/decisions/" .. first.id] = ""
	assert(not Reply.poll_moves(a), "U2: a partial decision cannot dispatch")
	Notes.tick(H.tern)
	assert(Reply.poll_moves(a) and not Reply.poll_moves(b) and dispatches == 1)
	assert(first.payload.text == note .. "\n\nContinue" and draft.sent_text == "Continue")
	Reply.move_ack(first.id, "unconfirmed")
	Notes.tick(H.tern)
	assert(Reply.move_wire(first.id, "Continue") == note .. "\n\nContinue")
	-- Reload detects the missing send record and gives its draft back.
	local restored = R.init(H.cx, nil)
	restored.ui.drafts[tostring(draft.pane)] = draft
	R.adopt_outbox(restored)
	Notes.tick(H.tern)
	assert(draft.state == "failed", "U3: the draft comes back")
	assert(Reply.poll_moves(b), "U3: definite loss releases the reservation")
	assert(other.payload.text == note .. "\n\nElsewhere")
	Reply.move_ack(other.id, "sent")
	Notes.tick(H.tern)
	local last, last_session = action("Done")
	assert(not Reply.hold_move(b, last, last_session, dispatch) and last.payload.text == "Done",
		"U2: delivery consumes the note; later prompts do not wait")
	H.values.folder_move_notes_v1.session.id = "next-move"
	local late, late_session = action("Do not wait")
	assert(Reply.hold_move(a, late, late_session, dispatch))
	H.clock += 1001
	assert(Reply.poll_moves(a) and late.payload.text == "Do not wait", "U2: a late grant cannot hold back work")
	Reply.move_ack(late.id, "sent")
	Notes.tick(H.tern)
	local next_note, next_session = action("Next prompt")
	assert(Reply.hold_move(a, next_note, next_session, dispatch))
	Notes.tick(H.tern)
	assert(Reply.poll_moves(a) and next_note.payload.text == note .. "\n\nNext prompt", "U2: a prompt without the note does not consume it")
	print("ok move roster: offer, owned preview, wait, recovery, follow-up, folder identity, Undo and note reservations")
end
return Cases