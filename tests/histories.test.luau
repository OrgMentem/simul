--!nonstrict
-- Run with: luau tests/histories.test.luau
-- A folder's whole history: the past look's newest sessions plus the index's
-- older ones (lib/archive.luau `histories`), and the explorer's pages over it.
local Archive = require("../lib/archive")
local Past = require("../lib/past")
local Sessions = require("../lib/v_sessions")
local Fake = require("./helpers/fake_ui")
local U = require("../lib/ui")
U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

Archive.reset()
Past.reset()
local rows = {}
for i = 1, 120 do
	table.insert(rows, { file = "/s/w/" .. i .. ".jsonl", at = 1000 - i, cwd = "/w", title = "s" .. i })
end
table.insert(rows, { file = "/s/x/1.jsonl", at = 5000, cwd = "/x", title = "elsewhere" })
Archive.set(rows)
Archive.live({ "/s/w/50.jsonl" })
Past.claim("/s/w/60.jsonl", 2000)
-- The look's list: the two newest, one title fresher than the index's.
local past = { ["/w"] = { { file = "/s/w/1.jsonl", title = "renamed", at = 999 }, { file = "/s/w/2.jsonl", title = "s2", at = 998 } } }
local full = Archive.histories(past, 100)["/w"]
check("every older session counts, live and claimed left out", #full == 118)
check("the look's sessions keep their place and title", full[1].title == "renamed" and full[2].file == "/s/w/2.jsonl" and full[3].file == "/s/w/3.jsonl")
check("newest first", full[118].file == "/s/w/120.jsonl")
check("another folder's sessions stay out", Archive.histories(past, 100)["/x"] == nil)
check("a folder the index lacks keeps the look's list", Archive.histories({ ["/y"] = past["/w"] }, 100)["/y"] == past["/w"])
Past.release("/s/w/60.jsonl")
check("a released claim shows again", #Archive.histories(past, 100)["/w"] == 119)
local swapped = { ["/w"] = { past["/w"][2], past["/w"][1] } }
local merged = Archive.histories(swapped, 100)["/w"]
check("a look's list out of order still gives one newest-first list", #merged == 119 and merged[1].title == "renamed" and merged[2].file == "/s/w/2.jsonl" and merged[119].file == "/s/w/120.jsonl")
-- A session resumed outside Simul (no claim) becomes live: the same look's
-- table leaves it out at once; a file no longer live shows again.
Archive.live({ "/s/w/50.jsonl", "/s/w/70.jsonl" })
local resumed = Archive.histories(swapped, 100)["/w"]
local has70 = false
for _, s in resumed do
	if s.file == "/s/w/70.jsonl" then has70 = true end
end
check("a file that turns live leaves the same look's history", #resumed == 118 and not has70)
local rev = Archive.revision()
Archive.live({ "/s/w/70.jsonl", "/s/w/50.jsonl" })
check("the same live set again is no new revision", Archive.revision() == rev)
Archive.live({ "/s/w/50.jsonl" })
check("a file no longer live shows again", #Archive.histories(swapped, 100)["/w"] == 119)

do
	local folder, cwd = "/s/--work-a-b--", "/work/a-b"
	local recent, older = folder .. "/new.jsonl", folder .. "/old.jsonl"
	Archive.set({
		{ file = recent, at = 200, cwd = "/work/a/b", title = "Wrong project" },
		{ file = older, at = 100, cwd = cwd, title = "Older" },
	})
	local alone = Past.assign({ [folder] = { { file = recent, at = 200, title = "Wrong project" } } },
		{ [recent] = "/work/a/b" }, { [folder] = { cwd } }, require("../lib/probe").canon, nil)
	Past.set(Past.read(Past.value(alone, 1, function() return 100 end)))
	local history = Archive.histories(Past.view(10), 10)[cwd]
	check("the index fills the sole requested directory after reload, without the other project's rows",
		history and #history == 1 and history[1].file == older)
	local own = folder .. "/own.jsonl"
	Past.set({ [cwd] = { { file = own, title = "Newest", at = 300 } } })
	Past.claim(own, 100)
	history = Archive.histories(Past.view(20), 20)[cwd]
	check("claiming the only recent row still leaves the older history", #history == 1 and history[1].file == older)
	Past.release(own)
	Archive.live({ own })
	history = Archive.histories(Past.view(30), 30)[cwd]
	check("the previous rows of a failed read cannot offer a live session", #history == 1 and history[1].file == older)
	Archive.live({})
	check("the retained session returns when its pane closes", Archive.histories(Past.view(40), 40)[cwd][1].file == own)
	Archive.set({ { file = older, at = 100, cwd = "/private/tmp/alias", title = "Older" } })
	check("an empty primary history finds the index under the other macOS spelling",
		Archive.histories({ ["/tmp/alias"] = {} }, 40)["/tmp/alias"][1].file == older)
end

local cwd = "/w"
local sheet = Sessions.open({ ui = {}, past = { [cwd] = full } }, cwd)
local ctx = { ui = { view = "projects", cursor = {}, drafts = {}, sheet = sheet }, settings = {}, now = 2000, past = { [cwd] = full } }
local first = Sessions.render(ctx, sheet)
check("a page of rows, then show more", Fake.by_key(first, "row-50") ~= nil and Fake.by_key(first, "row-51") == nil
	and Fake.act(Fake.by_key(first, "more")) == "sessions-more")
check("the summaries asked are the rows near the selection", #Sessions.asked(ctx, sheet) == 21)
Sessions.act(ctx, sheet, "sessions-more", nil)
check("show more adds a page", Fake.by_key(Sessions.render(ctx, sheet), "row-100") ~= nil)
Sessions.move(ctx, sheet, 117)
local last = Sessions.render(ctx, sheet)
check("the cursor past the shown rows shows its page, no more row at the end", Fake.by_key(last, "row-118") ~= nil and Fake.by_key(last, "more") == nil)

T.done()
