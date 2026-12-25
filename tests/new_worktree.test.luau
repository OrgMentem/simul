--!nonstrict
-- The Worktree pill's check (lib/new_worktree.luau): what the script's output
-- means, and the pill's state while the answer is out, late or changed. The
-- script itself runs on real folders in tests/new_worktree.test.sh.
local W = require("../lib/new_worktree")
local T = require("./helpers/check")
local check = T.check

local listed = nil
local json = { decode = function(_text) return listed end }
local function read(out, status, timed_out) return W.read(json, status or 0, timed_out == true, out) end

for _, word in { "ok", "none", "empty", "linked", "gone" } do
	check("read: " .. word, read(word .. "\n") == word)
end
local code, why = read("error fatal: detected dubious ownership\n")
check("read: Git's own error is the reason", code == "error" and why == "fatal: detected dubious ownership", why)
code, why = read("", 0, true)
check("read: a hung Git is no answer", code == "error" and why == "Git did not answer in time", why)
check("read: nothing at all is no answer", (read("", 127)) == "error")
listed = { checkouts = { { name = "wt-1234567", id = "I", path = "/co/wt-1234567", source = "/work/a", touched = "t" } } }
check("read: an ovnfs checkout that omp made is a worktree", read("ask /co/wt-1234567\n{}") == "linked")
check("read: a folder with a name like one is not", read("ask /work/app-1234567\n{}") == "ok")
listed = nil
check("read: no ovnfs list is no answer", (read("ask /work/app-1234567\n")) == "error")

check("refusal: only a known main checkout and a folder that is gone go on", W.refusal("ok") == nil and W.refusal("gone") == nil)
for _, bad in { "none", "empty", "linked", "error" } do
	check("refusal: " .. bad .. " stops the start and names the way on", string.find(W.refusal(bad, "x") or "", "Worktree off", 1, true) ~= nil)
end

-- The pill.
local calls, renders, said = {}, 0, {}
local api = {
	json = json, getenv = function() return "/home/me" end, timer = function(_, fn) fn() end,
	runtime = { os = "macos" }, fs = { exists = function() return false end },
	process = { run = function(argv, _opts, done) table.insert(calls, { dir = argv[#argv], done = done }) end },
}
local function answer(n, out) calls[n].done({ status = 0, timed_out = false, stdout = out, stderr = "" }) end
local function say(text) table.insert(said, text) end
local function form(cwd) return { kind = "new", step = 2, form = { cwd = cwd }, options = { worktree = false } } end
local ui = { sheet = form("~/a") }
local roster = { ui = ui, cx = { render = function() renders += 1 end } }
W.sync(roster, api, say)
W.sync(roster, api, say)
check("pill: a chosen folder is asked about once, its ~ spelled out", #calls == 1 and calls[1].dir == "/home/me/a", tostring(#calls))
check("pill: no cause, and a usual tap, while the answer is out", W.cause(ui) == nil and not W.tap(roster))
answer(1, "empty\n")
check("pill: the answer draws the cause", W.cause(ui) == "No commit yet" and renders == 1)
check("pill: a tap on it asks again", W.tap(roster) and #calls == 2)
check("pill: it is on while Git is asked, so a send now asks for a worktree", ui.sheet.options.worktree == true)
answer(2, "empty\n")
check("pill: still impossible: it says why and stays as you set it, so no send starts in the folder itself", ui.sheet.options.worktree == true and #said == 1 and said[1] == "omp makes no worktree here: no commit yet", said[1])
check("pill: a second tap takes the wish back as usual", not W.tap(roster) and #calls == 2)
ui.sheet.options.worktree = false
W.tap(roster)
answer(3, "ok\n")
check("pill: possible now: the tap turns it on", ui.sheet.options.worktree == true and W.cause(ui) == nil)
-- Worktree on, then a project that can have none: the pill does not go off by itself.
ui.sheet.form.cwd = "/b"
W.sync(roster, api, say)
check("pill: another folder has no old cause", W.cause(ui) == nil and #calls == 4)
answer(4, "none\n")
check("pill: a wish for a worktree stays until you take it back", W.cause(ui) == "No Git repository" and ui.sheet.options.worktree == true and not W.tap(roster))
-- A late answer for a folder you left.
ui.sheet.form.cwd = "/c"
W.sync(roster, api, say)
ui.sheet.form.cwd = "/d"
W.sync(roster, api, say)
answer(5, "linked\n")
check("pill: a late answer for another folder changes nothing", W.cause(ui) == nil)
answer(6, "linked\n")
check("pill: its own does", W.cause(ui) == "Already a worktree")
W.forget(ui)
W.sync(roster, api, say)
check("pill: after a failed start it asks again", #calls == 7)
ui.sheet = nil
W.sync(roster, api, say)
answer(7, "none\n")
check("pill: a closed form takes no answer", W.cause(ui) == nil)
ui.sheet = form("/tmp/x")
ui.sheet.form.fresh = { kind = "project" }
W.sync(roster, api, say)
check("pill: a folder that the start makes is not asked about", #calls == 7)

T.done()
