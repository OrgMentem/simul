--!nonstrict
-- Run with: luau tests/pastes.test.luau
-- Long pasted texts (lib/pastes.luau): a paste past omp's marker size goes to
-- a file and the field holds a token; the send puts the text in as the tile
-- says (Inline, Wrapped or File), as omp's large-paste menu does.
local Images = require("../lib/images")
local Native = require("../lib/native")
local Pastes = require("../lib/pastes")
local Reply = require("../lib/reply")
local TextEdit = require("../lib/textedit")
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
local sample = require("./samples/model")
U.use(Fake.ui)

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local files = {}
Pastes.use_fs({
	mkdir = function() end,
	exists = function(path) return files[path] ~= nil end,
	write = function(path, text) files[path] = text end,
	read = function(path, max)
		local text = files[path]
		if text == nil or #text > max then error("no such file") end
		return text
	end,
})

local function lines(n: number): string
	local out = {}
	for i = 1, n do
		table.insert(out, "line " .. i)
	end
	return table.concat(out, "\n")
end

-- omp's marker size: more than ten lines or a thousand characters.
check("ten lines stay text", not Pastes.big(lines(10)))
check("eleven lines fold", Pastes.big(lines(11)))
check("a thousand characters stay text", not Pastes.big(string.rep("é", 1000)))
check("a thousand and one fold", Pastes.big(string.rep("é", 1001)))
check("CRLF counts as one break", not Pastes.big(string.rep("a\r\n", 9) .. "a"))
-- Tern's Sanitize and Paste gives each line break as NEL (`ESC E`).
check("NEL counts as a line break", Pastes.big(string.rep("a\27E", 10) .. "a") and Pastes.clean("a\27Eb\u{85}c") == "a\nb\nc")

-- A paste goes to a file in this user's own folder (tools/private-dir.sh), whose
-- path one process names (Pastes.start); until it has, or when the script
-- refused the folder, nothing is saved to a shared or guessed path.
local early = { text = "", cursor = 0 }
check("no private folder yet: a paste is not saved", Pastes.attach(early, "a long text", 0, 1, "g1") == nil and next(files) == nil)
local ran = 0
local function script(result: any): (any, string, any)
	return function(argv: any, opts: any, cb: any)
		ran += 1
		assert(argv[1] == "/bin/sh" and argv[2] == "/p/tools/private-dir.sh" and argv[3] == "simul")
		cb(result, nil)
	end, "/p/tools/private-dir.sh", nil
end
local run, path = script({ status = 1, stdout = "", stderr = "/var/T/simul is not this user's own folder (a folder of uid 501, mode 700)\n" })
Pastes.start(run, path)
check("a refused folder is named and saves nothing", Pastes.dir() == nil and string.find(Pastes.why() or "", "is not this user's own folder", 1, true) ~= nil and Pastes.attach(early, "a long text", 0, 1, "g1") == nil)
run, path = script({ status = 0, stdout = "/var/T/simul\n", stderr = "" })
Pastes.start(run, path)
check("the script's path is the folder, once", Pastes.dir() == "/var/T/simul" and Pastes.why() == nil and ran == 2)
Pastes.start(run, path)
check("a known folder starts no second process", ran == 2)
local private = Pastes.attach(early, "a long text", 0, 1, "g1")
check("a paste is saved in that folder, not in /tmp/simul", private ~= nil and string.match(early.pastes[1].path, "^/var/T/simul/paste%-%d+%-%d+%-g1%x+%-1%.md$") ~= nil, early.pastes and early.pastes[1].path)
-- A saved draft's paste keeps its place, so its token is never sent as text,
-- but only a file in the verified folder is read or named: any other path (the
-- old shared /tmp/simul, another folder, a `..`) fails the send like a gone file.
local function entry_at(path: string): { any }
	return { { path = path, lines = 20, chars = 200, head = "a", mode = "inline" } }
end
local own_path = early.pastes[1].path
files["/tmp/simul/paste-1124-101010-g1ab-1.md"] = "planted"
files["/var/T/other/paste-1124-101010-g1ab-1.md"] = "planted"
for _, foreign in { "/tmp/simul/paste-1124-101010-g1ab-1.md", "/var/T/other/paste-1124-101010-g1ab-1.md", "/var/T/simul/../x/paste-1124-101010-g1ab-1.md", "/var/T/simul/sub/paste-1124-101010-g1ab-1.md" } do
	local kept = Pastes.read(entry_at(foreign))
	local text, missing = Pastes.expand(Pastes.ICON .. "#1 ", kept)
	check("a saved paste of " .. foreign .. " is kept but never read or sent", kept ~= nil and text == nil and missing == 1)
end
check("a saved paste of a file in the folder reads", Pastes.expand(Pastes.ICON .. "#1 ", Pastes.read(entry_at(own_path))) == "a long text")
-- Before the folder is verified no path is read or accepted, however it looks.
Pastes.set_dir(nil)
local early_text, early_missing = Pastes.expand(Pastes.ICON .. "#1 ", Pastes.read(entry_at(own_path)))
check("before the folder is known even a path of its shape is refused, not sent as a bare token", early_text == nil and early_missing == 1)
local file_mode = entry_at(own_path)
file_mode[1].mode = "file"
check("and so is a file-mode paste: its path is not named", Pastes.expand(Pastes.ICON .. "#1 ", Pastes.read(file_mode)) == nil)
Pastes.set_dir("/var/T/simul")
files = {}
Pastes.set_dir("/tmp/simul") -- the tests below name their files here

-- A paste goes to a file; the field holds its token, Inline until picked.
local prompt = "  Review this plan\r\n" .. lines(113)
local buf = { text = "", cursor = 0 }
TextEdit.set(buf, "look at ")
local token = Pastes.attach(buf, prompt, 0, 7, "g1") :: string
TextEdit.insert(buf, token)
local entry = buf.pastes[1]
check("the token and its own space", buf.text == "look at " .. Pastes.ICON .. "#1 ", buf.text)
check("the file holds the clean text", files[entry.path] == string.gsub(prompt, "\r", "") and string.match(entry.path, "^/tmp/simul/paste%-.*%-g1%x*%-7%.md$") ~= nil, entry.path)
check("the tile's facts", entry.lines == 114 and entry.head == "Review this plan" and entry.mode == "inline", entry.head)
local other = { text = "", cursor = 0 }
Pastes.attach(other, "another paste", 0, 7, "g1")
check("a paste in the same second gets a file of its own", other.pastes[1].path ~= entry.path and files[entry.path] == string.gsub(prompt, "\r", ""), other.pastes[1].path)

-- The send puts each paste in as its mode says.
local clean = files[entry.path]
check("inline: the text itself, without the token's space", Pastes.expand(buf.text, buf.pastes) == "look at " .. clean)
check("inline: in a word, no spaces come in", Pastes.expand("ab" .. Pastes.ICON .. "#1 cd", buf.pastes) == "ab" .. clean .. "cd")
check("a digit typed after the token stays a digit", Pastes.expand(Pastes.ICON .. "#1 2", buf.pastes) == clean .. "2")
Pastes.set_mode(buf, 1, "wrapped")
check("wrapped: in attachment tags", Pastes.expand(buf.text, buf.pastes) == "look at <attachment>\n" .. clean .. "\n</attachment>")
Pastes.set_mode(buf, 1, "file")
check("file: the file's path", Pastes.expand(buf.text, buf.pastes) == "look at " .. entry.path)
check("an unknown way is refused", not Pastes.set_mode(buf, 1, "zip") and not Pastes.set_mode(buf, 2, "inline"))
check("a token of no paste stays text", Pastes.expand(Pastes.ICON .. "#9", buf.pastes) == Pastes.ICON .. "#9")
check("the token draws in the accent", #(Images.decor(buf.text) or {}) == 1)

-- Tiles: one per token the text still holds, with the three ways.
local tiles = Pastes.tiles(buf, "r5")
check("one tile for the token", #tiles == 1)
check("no tile once the token is gone", #Pastes.tiles({ text = "x", pastes = buf.pastes }, "r5") == 0)
check("the × takes the token out", Pastes.without_token(buf.text, 1) == "look at ")

-- A file that is gone fails the send, and the draft keeps its text.
do
	local ui = { gen = "g1", counter = 1, drafts = {} }
	local agent = sample.list.agents[1]
	local draft = Reply.draft(ui, agent, 100)
	local text = Pastes.attach(draft.buf, lines(40), 0, 8, "g1") :: string
	Reply.insert(draft, text)
	local path = draft.buf.pastes[1].path
	local record = Reply.action(ui, draft, 900, 100, nil, nil, nil, nil)
	check("the send carries the whole text", record ~= nil and record.payload.text == files[path], if record then record.payload.text else "no record")
	draft.state, draft.id = "draft", nil
	files[path] = nil
	check("a gone file sends nothing", Reply.action(ui, draft, 900, 101, nil, nil, nil, nil) == nil)
	check("and says so on the draft", draft.state == "failed" and draft.detail == "Pasted text #1 is gone: paste it again" and draft.buf.text == text, tostring(draft.detail))

	-- A draft keeps its pastes over a reload.
	local back = Reply.restore(Reply.dump(draft))
	check("a saved draft keeps its pastes", back ~= nil and back.buf.pastes ~= nil and back.buf.pastes[1].path == path)
	check("a bad saved paste is dropped", Pastes.read({ { path = path, lines = 1, chars = 1, head = "", mode = "nope" } }) == nil)
	files["/etc/hosts.md"] = "secret"
	check("a saved paste of another file is never sent", Pastes.expand(Pastes.ICON .. "#1", Pastes.read({ { path = "/etc/hosts.md", lines = 1, chars = 1, head = "", mode = "inline" } })) == nil)
	-- The old shared folder's file, restored after an upgrade: the draft keeps its paste, and its send is blocked with a notice, never the bare token.
	Pastes.set_dir("/var/T/simul")
	local old = Reply.draft(ui, agent, 100)
	old.buf.pastes = { { path = "/tmp/simul/paste-1124-101010-g1ab-1.md", lines = 40, chars = 900, head = "x", mode = "inline" } }
	TextEdit.set(old.buf, "see " .. Pastes.ICON .. "#1 ")
	files["/tmp/simul/paste-1124-101010-g1ab-1.md"] = "planted"
	local restored = Reply.restore(Reply.dump(old)) :: any
	check("a restored draft keeps its paste and its token", restored ~= nil and restored.buf.pastes ~= nil and restored.buf.pastes[1].path == "/tmp/simul/paste-1124-101010-g1ab-1.md" and string.find(restored.buf.text, Pastes.ICON .. "#1", 1, true) ~= nil)
	local sent = Reply.action(ui, restored, 900, 102, nil, nil, nil, nil)
	check("its send is blocked with a notice, and sends neither the file nor the bare token", sent == nil and restored.state == "failed" and restored.detail == "Pasted text #1 is gone: paste it again" and restored.buf.text == "see " .. Pastes.ICON .. "#1 ", tostring(restored.detail))
	Pastes.set_dir("/tmp/simul")
end

-- A queued send's pastes come back after the field's own (Reply.take).
do
	local ui = { gen = "g1", counter = 1, drafts = {} }
	local agent = sample.list.agents[1]
	local draft = Reply.draft(ui, agent, 100)
	draft.buf.pastes = { { path = "/tmp/simul/a.md", lines = 20, chars = 200, head = "a", mode = "inline" } }
	TextEdit.set(draft.buf, Pastes.ICON .. "#1 own")
	draft.flights = { { id = "f1", text = Pastes.ICON .. "#1 queued", pastes = { { path = "/tmp/simul/b.md", lines = 30, chars = 300, head = "b", mode = "file" } }, state = "failed", at = 0 } }
	check("take: the flight comes back", Reply.take(draft, "f1"))
	check("take: its token is renumbered after the field's", draft.buf.text == Pastes.ICON .. "#2 queued\n" .. Pastes.ICON .. "#1 own", draft.buf.text)
	check("take: its paste follows the field's", draft.buf.pastes[2].path == "/tmp/simul/b.md" and draft.buf.pastes[2].mode == "file")
end

-- A long text pasted over a selection: Tern's native edit replaces it; the
-- selection goes and the token comes in.
do
	local log = {}
	local agent = sample.list.agents[1]
	local r = { ui = { view = "agents", lane = "needs", cursor = {}, drafts = {}, gen = "g1", counter = 1, editing = agent.pane }, list = sample.list }
	local hooks = {
		find_agent = function(list, pane)
			for _, a in list.agents do
				if a.pane == pane then return a end
			end
			return nil
		end,
		card_path = function(_, a) return "main.lanes.needs.a" .. a.pane end,
		check_editing = function() end,
		refilter = function() end,
		reveal_reply = function() end,
		queue_frame = function() end,
		attach = function() table.insert(log, "image") end,
		paste_token = function(_, b, text)
			table.insert(log, "text")
			return Pastes.attach(b, text, 0, 9, "g1")
		end,
	}
	local draft = Reply.draft(r.ui, agent, sample.now)
	TextEdit.set(draft.buf, "hello world")
	draft.predicted = nil
	local path = Native.path(r, hooks) :: string
	local long = lines(30)
	check("the edit goes in", Native.event(r, { ev = "edit", id = path, from = 6, to = 11, text = long, cursor = 6 + #long, len = 11 }, hooks))
	check("the selection is the token", draft.buf.text == "hello " .. Pastes.ICON .. "#1 " and log[1] == "text", draft.buf.text)
	TextEdit.key(draft.buf, { name = "z", meta = true }, true)
	check("one undo brings the selection back", draft.buf.text == "hello world", draft.buf.text)
	TextEdit.set(draft.buf, "hello world")
	check("a short text over a selection is text", Native.event(r, { ev = "edit", id = path, from = 6, to = 11, text = "there", cursor = 11, len = 11 }, hooks) and draft.buf.text == "hello there" and #log == 1, draft.buf.text)
end

if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
