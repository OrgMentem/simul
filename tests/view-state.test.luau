--!nonstrict
-- Run with: luau tests/view-state.test.luau
local V = require("../lib/view_state")
local T = require("./helpers/check")
local check = T.check
local function ui()
	return { view = "agents", lane = "needs", cursor = { needs = 7 }, drafts = {} }
end
-- `saved_rows`, `rows`: the settings rows' layout (a count before 0.244.0)
-- when saved and now.
local function restored(value, saved_rows: (number | string)?, rows: (number | string)?)
	local target = ui()
	return V.restore(V.dump(value or target, nil, nil, nil, saved_rows or 20), target, rows or 20), target
end

do
	local source = ui()
	source.open, source.editing, source.choosing = 7, 7, 7
	source.search = { text = "café", cursor = 2, anchor = 1 }
	source.search_open = true
	source.folds = { ["7:call1"] = true }
	source.picks, source.crew_pick = { [7] = "tool" }, { [99] = 103 }
	source.checks = { ["7"] = { question = "Which?", picked = { false, true } } }
	source.answer_input = { pane = 7, question = "Which?", key = "note2" }
	source.cursor_file, source.pivot = "/a/session.jsonl", "layer"
	local saved = V.dump(source)
	check("pane maps serialize by id, not sparse array position", saved.choices.crew_pick["99"] == 103 and saved.choices.picks["7"] == "tool")
	local target = ui()
	local state = V.restore(saved, target)
	check("open card, send menu and editor survive", target.open == 7 and target.editing == 7 and target.choosing == 7)
	check("filter text, caret and selection survive", target.search_open and target.search.text == "café" and target.search.cursor == 2 and target.search.anchor == 1)
	check("crew choice, stream expansion and pill survive", target.crew_pick[99] == 103 and target.folds["7:call1"] and target.picks[7] == "tool")
	check("dialog choices and active note survive", target.checks["7"].picked[2] and target.answer_input.key == "note2")
	check("past session cursor and the projects pivot survive", target.cursor_file == source.cursor_file and target.pivot == "layer")
	target.search.text = "changed"
	target.checks["7"].picked[2] = false
	check("restored state never mutates the save", saved.choices.search.text == "café" and saved.choices.checks["7"].picked[2])
	check("a reload waits for list content", not V.adopt(state, target, nil) and state.restored)
	check("the first real list retains the selection", V.adopt(state, target, { agents = { { pane = 7, lane = "needs" } } }) and target.open == 7)
	check("only the first list consumes restored state", not V.adopt(state, target, { agents = {} }))
end

do
	local state, target = restored()
	check("closed card is not reopened on first list", V.adopt(state, target, { agents = { { pane = 7, lane = "needs" } } }) and target.open == nil)
	local source = ui()
	source.open, source.editing = 7, 7
	state, target = restored(source)
	V.adopt(state, target, { agents = { { pane = 7, lane = "working" } } })
	check("moved open card restores into the actual lane", target.lane == "working" and target.cursor.working == 7)
	state, target = restored(source)
	target.lane = "idle"
	V.adopt(state, target, { agents = { { pane = 7, lane = "needs" } } })
	check("an intentionally empty phone lane stays selected", target.lane == "idle" and target.open == 7)
	state, target = restored(source)
	V.adopt(state, target, { agents = {} })
	check("a vanished agent loses its card and editor", target.open == nil and target.editing == nil)
	source.view, source.open_in_projects = "projects", true
	state, target = restored(source)
	target.view = "projects"
	V.adopt(state, target, { agents = { { pane = 7, lane = "working" } } })
	check("projects card does not change the remembered phone lane", target.lane == "needs" and target.open_in_projects)
end

do
	for _, kind in { "settings", "keys", "restart", "close", "interrupt", "bring", "sessions", "new" } do
		local source = ui()
		source.sheet = { kind = kind, sel = 3, cancel = true, page = 2, field = "prompt", cwd = "/a", detail = true,
			filter = { text = "a", cursor = 1 }, form = { cwd = "/a", prompt = { text = "unsent", cursor = 2 } },
			options = { worktree = true, model = "code", thinking = "high" }, edit = { label = { text = "draft", cursor = 3 } } }
		local _, target = restored(source)
		check(kind .. " sheet retains its row, page, fields and choices", target.sheet.kind == kind and target.sheet.sel == 3 and target.sheet.page == 2 and target.sheet.form.prompt.text == "unsent" and target.sheet.options.worktree)
	end
	local moved = ui()
	moved.sheet = { kind = "settings", sel = 19, page = 2, field = "quick", edit = { label = { text = "draft", cursor = 3 } } }
	local _, after_row = restored(moved, 20, 21)
	local raw = V.dump(moved, nil, nil, nil, 20)
	raw.choices.sheet.rows = nil
	local old_save = ui()
	V.restore(raw, old_save, 20)
	check("a settings sheet saved with other rows, or before rows were kept, is not restored (its row would name another setting or slot)", after_row.sheet == nil and old_save.sheet == nil)
	local sheets = require("../lib/v_sheets")
	local layout = sheets.layout()
	local _, upgraded = restored(moved, 16, layout)
	local _, same = restored(moved, layout, layout)
	check("an older layout opens the saved tab without applying its numbered edit",
		upgraded.sheet.page == sheets.REPLIES and sheets.SETTINGS[upgraded.sheet.sel].page == sheets.REPLIES
		and upgraded.sheet.edit == nil and upgraded.sheet.field == nil)
	check("an unchanged layout keeps the selected row", same.sheet.sel == 19)
	local updates = ui()
	updates.sheet = { kind = "settings", sel = 2, page = 1 }
	local _, after_move = restored(updates, "sound:1,update_check:1", "update_check:3,sound:1")
	check("Updates follows its setting name when a new release moves the row or tab", after_move.sheet.sel == 1 and after_move.sheet.page == 3)
	local slot_edit = ui()
	slot_edit.sheet = { kind = "settings", sel = 19, page = 2, field = "quick", part = "label", edit = { label = { text = "continue", cursor = 3 }, prompt = { text = ".", cursor = 1 } } }
	local _, from_slots = restored(slot_edit, 20, 20)
	local action_edit = ui()
	action_edit.sheet = { kind = "settings", sel = 19, page = 2, field = "quick", part = "label", edit = { label = { text = "no", cursor = 2 }, prompt = { text = "No.", cursor = 3 }, when = { asks = true }, mode = "now" } }
	local _, from_actions = restored(action_edit, 20, 20)
	check("a quick reply's edit from 0.90.0 (no states) is dropped and the sheet stays; a quick action's edit comes back",
		from_slots.sheet ~= nil and from_slots.sheet.edit == nil and from_slots.sheet.field == nil
		and from_actions.sheet ~= nil and from_actions.sheet.field == "quick" and from_actions.sheet.edit.when.asks == true)
	local source = ui()
	source.sheet = { kind = "new", sel = 1, filter = { text = "", cursor = 0 }, form = { cwd = "/a", prompt = { text = "draft", cursor = 5 } }, pending = "start1" }
	local _, target = restored(source)
	check("an in-flight action never replays or leaves its form disabled", target.sheet.pending == nil and target.sheet.error ~= nil and target.sheet.form.prompt.text == "draft")
	source.sheet = { kind = "new", sel = 1, filter = { text = "", cursor = 0 }, form = { cwd = "/a", prompt = { text = "draft", cursor = 5 } }, error = "no such folder", error_at = 1700000000 }
	local _, again = restored(source)
	check("a failed start keeps its cause across a reload but not its shake stamp", again.sheet.error == "no such folder" and again.sheet.error_at == nil)
	local saved = V.dump(ui())
	saved.schema = 0
	local state = V.restore(saved, ui())
	check("an old layout schema cannot restore paths or choices", not state.restored and not state.pending)
	check("old saves keep the existing first-selection behavior", not V.restore(nil, ui()).restored)
end

do
	local source = ui()
	source.drafts["7"] = { buf = { text = "café", cursor = 3, anchor = 1 } }
	local saved = V.dump(source)
	local target = ui()
	target.drafts["7"] = { buf = { text = "café", cursor = 3 } }
	V.restore(saved, target)
	check("reply selection follows the restored draft", target.drafts["7"].buf.anchor == 1)
	target.drafts["7"].buf = { text = "new text", cursor = 8 }
	V.restore(saved, target)
	check("old selection never applies to a changed draft", target.drafts["7"].buf.anchor == nil)
end

do
	local editor = { k = "editor", p = { key = "reply" } }
	local lane = { p = { key = "working" }, c = { editor } }
	local view = { main = { c = { { p = { key = "app" }, c = { lane } } } } }
	local path = "main.app.working.reply"
	local queue, sent = {}, {}
	local function schedule(fn) table.insert(queue, fn) end
	local function send(path) table.insert(sent, path) end
	local state = restored()
	V.rendered(state, view, false, "working", path, schedule, send)
	check("no focus before the first list renders", #queue == 0 and #sent == 0)
	V.rendered(state, { main = { c = {} } }, true, "working", path, schedule, send)
	check("no focus while the field is absent", #queue == 0)
	V.rendered(state, view, true, "working", "main.app.needs.reply", schedule, send)
	check("a different lane cannot satisfy a saved field path", #queue == 0)
	V.rendered(state, view, true, "working", path, schedule, send)
	check("focus waits until after the content frame", #queue == 1 and #sent == 0)
	V.rendered(state, view, true, "working", path, schedule, send)
	check("repeated renders schedule one restore", #queue == 1)
	queue[1]()
	check("restore targets the exact rendered field", #sent == 1 and sent[1] == path and not state.pending)
	state = restored()
	V.rendered(state, view, true, "wide", path, schedule, send)
	V.rendered(state, view, true, "phone", path, schedule, send)
	queue[2]()
	check("a stale layout callback sends nothing", #sent == 1)
	queue[3]()
	check("the current layout callback restores once", #sent == 2)
	state = restored()
	V.rendered(state, view, true, "wide", path, schedule, send)
	V.cancel(state)
	queue[4]()
	check("new input cancels an older focus restore", #sent == 2)
	state = restored()
	V.rendered(state, view, true, "wide", path, schedule, send)
	V.rendered(state, { main = { c = {} } }, true, "wide", path, schedule, send)
	queue[5]()
	check("a field removed before the callback cannot receive focus", #sent == 2 and state.pending)
	V.rendered(state, view, true, "wide", path, schedule, send)
	queue[6]()
	check("a field that returns can complete the restore", #sent == 3)
	state = restored()
	V.rendered(state, view, true, "wide", path, schedule, send)
	lane.p.key = "idle"
	V.rendered(state, view, true, "wide", "main.app.idle.reply", schedule, send)
	queue[7]()
	check("a changed field path invalidates an older frame in the same layout", #sent == 3)
	queue[8]()
	check("the new field path receives focus", sent[4] == "main.app.idle.reply")
end

do
	local source = ui()
	local state = restored()
	state.prompt_shown = "7:needs:123:agents"
	local target = V.restore(V.dump(source, {}, state), ui())
	check("a reload remembers the prompt anchor already shown", target.prompt_shown == state.prompt_shown)
end

do
	local source = ui()
	source.cursor_file = "/session/b"
	source.sheet = { kind = "sessions", cwd = "/project", sel = 2 }
	local past = { ["/project"] = { { file = "/session/a" }, { file = "/session/b" } } }
	local saved = V.dump(source, past, nil, past["/project"])
	local target = ui()
	local state = V.restore(saved, target)
	-- The store leaves out a directory with no sessions: only the coverage of a
	-- finished look (Past.covered) tells "none" from "not looked at yet".
	local function none(_dir) return false end
	local function only(dir) return function(d) return d == dir end end
	check("historical cursor records its project", saved.cursor_cwd == "/project")
	check("historical cursor waits through an empty store", V.wait_past(state, target, {}, none))
	check("another project's load cannot erase the historical cursor",
		V.wait_past(state, target, { ["/other"] = { { file = "/session/x" } } }, only("/other")))
	check("another save while loading retains the cursor's project", V.dump(target, {}, state).cursor_cwd == "/project")
	check("session explorer does not clamp its row against unloaded data", not V.sessions(target.sheet, {}) and target.sheet.sel == 2)
	check("session explorer retains its selected file while loading", target.sheet.restore_file == "/session/b")
	local reordered = { ["/project"] = { { file = "/session/b" }, { file = "/session/a" } } }
	check("session explorer follows its file after the list changes", V.sessions(target.sheet, reordered) and target.sheet.sel == 1)
	check("loaded session selection consumes the restore marker", target.sheet.restore_file == nil)
	check("the historical cursor repairs only after its directory loads", not V.wait_past(state, target, reordered, none))
	state = V.restore(saved, target)
	check("a look that covered the directory and found no sessions ends the wait",
		not V.wait_past(state, target, {}, only("/project")) and state.cursor_file == nil)
	state = V.restore(saved, target)
	target.cursor_file = "/session/new"
	check("a new historical choice cancels the old wait", not V.wait_past(state, target, {}, none))
end

do
	-- A search filters the explorer: row 1 shows /session/b, not the first of all.
	local source = ui()
	source.sheet = { kind = "sessions", cwd = "/project", sel = 1 }
	local past = { ["/project"] = { { file = "/session/a" }, { file = "/session/b" } } }
	local saved = V.dump(source, past, nil, { { file = "/session/b" } })
	check("a filtered explorer saves the file its selected row shows", saved.choices.sheet.restore_file == "/session/b")
	check("an explorer that shows nothing saves no file", V.dump(source, past, nil, {}).choices.sheet.restore_file == nil)
end

do
	local view = { main = { c = { { p = { key = "editor" } } } } }
	local state = restored()
	local frame = { reveals = { "card", "prompt" } }
	local function schedule(fn) frame.restore = fn end
	local function send(path) frame.focus = path end
	V.rendered(state, view, true, "phone", "main.editor", schedule, send)
	table.remove(frame.reveals, 1)
	check("the first reveal cannot consume restored focus", V.frame_focus(frame) == nil and state.pending)
	table.remove(frame.reveals, 1)
	check("the final reveal carries restored focus", V.frame_focus(frame) == "main.editor" and not state.pending)
	check("the final reveal consumes focus only once", V.frame_focus(frame) == nil)
	state = restored()
	V.rendered(state, view, true, "phone", "main.editor", schedule, send)
	V.cancel(state)
	frame.focus = "main.user-choice"
	check("new input wins even after the restore enters the frame queue", V.frame_focus(frame) == "main.user-choice")
end

T.done()
