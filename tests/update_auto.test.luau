--!strict
-- Run with: luau tests/update_auto.test.luau
local Auto = require("../lib/update_auto")
local simul = require("../lib/simul")
local T = require("./helpers/check")
local check = T.check

check("a newer patch compares by number", Auto.is_minor("1.2.10", "1.2.9"))
check("the same patch does not qualify", not Auto.is_minor("1.2.9", "1.2.9"))
check("an older patch does not qualify", not Auto.is_minor("1.2.9", "1.2.10"))
check("a new minor version qualifies", Auto.is_minor("1.3.0", "1.2.9"))
check("an older minor version does not qualify", not Auto.is_minor("1.1.10", "1.2.9"))
check("a new major version does not qualify", not Auto.is_minor("2.2.10", "1.2.9"))
check("a prerelease is not a patch", not Auto.is_minor("1.2.10-rc.1", "1.2.9"))
check("an invalid current version cannot qualify", not Auto.is_minor("1.2.10", "1.2"))
check("a missing current version cannot qualify", not Auto.is_minor("1.2.10", nil))
check("a missing latest version cannot qualify", not Auto.is_minor(nil, "1.2.9"))

do
	local data = "/plugin-data/simul"
	local dir, marker = data .. "/update-busy.d", data .. "/update-busy"
	local other, future = dir .. "/1.2.3", dir .. "/1.2.4"
	local files: { [string]: string } = {}
	local writes: { [string]: number } = {}
	local dirs: { [string]: boolean } = {}
	local before_write: (() -> ())? = nil
	local api = { plugin = { data = data }, fs = {
		exists = function(path: string) return files[path] ~= nil or dirs[path] == true end,
		mkdir = function(path: string) dirs[path] = true end,
		read = function(path: string) return assert(files[path], "no such file") end,
		write = function(path: string, text: string)
			if before_write ~= nil then before_write() end
			files[path] = text
			writes[path] = (writes[path] or 0) + 1
		end,
		remove = function(path: string) files[path] = nil end,
		list = function(path: string)
			assert(dirs[path], "no such directory")
			local names = {}
			for file in files do
				if file:sub(1, #path + 1) == path .. "/" then table.insert(names, file:sub(#path + 2)) end
			end
			return names
		end,
	} }

	check("an idle VM creates its report and leaves no marker", Auto.publish_busy(api, 100, false) and files[marker] == nil)
	local own = assert(next(files))
	check("an idle VM leaves its report alone before five seconds", Auto.publish_busy(api, 104, false) and writes[own] == 1)
	before_write = function()
		files[other] = "1 105\n"
		before_write = nil
	end
	check("an idle heartbeat keeps a busy report arriving during the write",
		not Auto.publish_busy(api, 105, false) and writes[own] == 2 and files[other] == "1 105\n" and files[marker] ~= nil)
	check("a busy report at the age limit still blocks without rewriting the marker",
		not Auto.publish_busy(api, 120, false) and writes[marker] == 1 and files[other] ~= nil)
	check("a fresh busy report from another VM blocks launch after saving", not Auto.shared_idle(api, 120))
	files[future] = "1 135\n"
	check("the launch check ignores past and future reports", Auto.shared_idle(api, 121))
	check("the next tick clears the marker and prunes past and future reports",
		Auto.publish_busy(api, 121, false) and files[marker] == nil and files[other] == nil and files[future] == nil)
	check("a local change to busy writes a marker without waiting for the heartbeat",
		not Auto.publish_busy(api, 122, true) and files[own] == "1 122\n" and files[marker] ~= nil)
	check("a local change to idle clears the marker",
		Auto.publish_busy(api, 123, false) and files[own] == "0 123\n" and files[marker] == nil)
	check("the launch check rejects the local report after the clock goes back", not Auto.shared_idle(api, 122))
	check("the next tick replaces the local report after the clock goes back",
		Auto.publish_busy(api, 122, false) and files[own] == "0 122\n")
	files[own] = nil
	files[other] = "0 122\n"
	check("another VM cannot report for this VM", not Auto.shared_idle(api, 122))
end

local view = { phase = "available", kind = "pull" :: string?, current = "1.2.9", latest = "1.2.10", skipped = nil :: string? }
local opts = { enabled = true, auto = true, busy = false }

check("a linked release clone can install a patch", Auto.due(view, opts))
view.kind = "install"
check("a copy from the release clone can install a patch", Auto.due(view, opts))
for _, kind in { "none", "manual", "url" } do
	view.kind = kind
	check("no automatic install for kind " .. kind, not Auto.due(view, opts))
end
view.kind = nil
check("no automatic install for an unknown kind", not Auto.due(view, opts))
view.kind = "pull"

for _, phase in { "off", "none", "unknown", "checking", "current", "noanswer", "running", "done", "failed" } do
	view.phase = phase
	check("no automatic install in phase " .. phase, not Auto.due(view, opts))
end
view.phase = "available"

opts.auto = false
check("patches do not install without opting in", not Auto.due(view, opts))
opts.auto = true
opts.enabled = false
check("patches do not install while checks are off", not Auto.due(view, opts))
opts.enabled = true
opts.busy = true
check("patches do not install while busy", not Auto.due(view, opts))
opts.busy = false

view.latest = "1.3.0"
check("an available minor release installs by itself", Auto.due(view, opts))
view.latest = "2.0.0"
check("an available major release still needs a manual update", not Auto.due(view, opts))
view.latest = "1.2.10"
view.skipped = "1.2.10"
check("a skipped patch does not install", not Auto.due(view, opts))
view.skipped = "1.2.9"
check("skipping an earlier release does not block a new patch", Auto.due(view, opts))
view.skipped = nil

local defaults = simul.settings({})
check("automatic patch installs are off by default", not defaults.update_auto)
check("a non-boolean setting cannot opt in", not simul.settings({ update_auto = "true" }).update_auto)
do
	local function window(): any
		return { ui = { drafts = {} }, forms = {}, outbox = {} }
	end
	local edit: any = nil
	local function holds(open: any): boolean
		return Auto.holds({ open }, function(draft) return draft end, function() return edit end)
	end
	local open = window()
	check("a window with nothing typed does not hold an update", not holds(open))
	open.ui.sheet = {}
	check("an open sheet holds an update", holds(open))
	open = window()
	local drafts = require("../lib/form_drafts")
	open.mp_api, open.page_hooks = {}, {}
	drafts.put(open.mp_api, "settings:model", "partial-model")
	check("closing Settings with a partial classifier name holds an update", holds(open))
	drafts.take(open.mp_api, "settings:model")
	check("clearing the classifier draft releases the update", not holds(open))
	local ViewState = require("../lib/view_state")
	local action_key = drafts.quick_key({ label = "Review", prompt = "Review this", when = {} })
	local saved: any = nil
	local fail = true
	open.cx = { save = function()
		if fail then error("cannot save block") end
		saved = ViewState.dump(open.ui)
	end }
	drafts.put(open.ui, action_key, { label = "Review", prompt = "Review my changes", when = {} })
	check("a closed quick draft holds the update if the block cannot save", holds(open))
	fail = false
	check("a saved draft for a removed quick action permits the update", not holds(open))
	local restored = window()
	ViewState.restore(saved, restored.ui)
	check("the closed quick draft survives reload", drafts.take(restored.ui, action_key).prompt == "Review my changes")
	drafts.put(open.ui, action_key, { label = "Review", prompt = "Review again", when = {} })
	fail = true
	check("an earlier save does not cover a later edit of the same action", holds(open))
	drafts.put(open.page_hooks, "page:project", { label = "new name" })
	drafts.put(open.ui, action_key, nil)
	check("a project draft still holds the update", holds(open))
	drafts.take(open.page_hooks, "page:project")
	check("clearing the last closed draft releases the update", not holds(open))
	open = window()
	open.ui.drafts[1] = "reply"
	check("a typed reply holds an update", holds(open))
	open = window()
	open.ui.drafts[1] = { resend = {} }
	check("an emptied edit of a sent message holds an update", Auto.holds({ open }, function() return "" end, function() return nil end))
	open = window()
	open.forms[1] = { fields = { { pane = {} } } }
	check("a form store with no answer of the user does not hold an update", not holds(open))
	local FormAnswers = require("../lib/form_answers")
	local spec = require("../lib/form").parse('<form><label><input type="checkbox" name="a" value="x"> X</label><label><input type="checkbox" name="a" value="y"> Y</label></form>')
	local store: any = { spec = { tabs = { { label = "", fields = { 1 }, texts = {} } }, fields = spec.fields }, tab = 1,
		fields = { { pane = { picks = {}, other = false, own = "", text = "", notes = {} }, known = true } } }
	assert(FormAnswers.apply(store, { field = 1, pick = 1 }) == "changed")
	open.forms[1] = store
	check("an answer on a card form holds an update", holds(open))
	open = window()
	edit = { picks = {} }
	check("an untouched Edit spheres does not hold an update", not holds(open))
	for _, change in { { draft = {} }, { sheet = {} }, { picks = { "pk:a" } } } do
		edit = { picks = {} }
		for key, value in change do edit[key] = value end
		check("Edit spheres input holds an update", holds(open))
	end
end

local opted_in = simul.toggle(defaults, "update_auto")
check("the setting keeps the opt-in through a read", simul.settings(opted_in).update_auto)
check("the switch can turn automatic patch installs off again", not simul.toggle(opted_in, "update_auto").update_auto)

T.done()
