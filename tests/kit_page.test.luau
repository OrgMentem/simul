--!nonstrict
local Kit = require("../lib/kit_state")
local Model = require("../lib/kit_model")
local View = require("../lib/kit_view")
-- What covers the list: a sheet, or the open item, which is the pane in the
-- body on every width (lib/kit_view.luau V.body).
local function sheet_or_item(st, cx)
	return View.sheet(st) or (st and st.selected and st.model and View.body(st, nil, cx)) or nil
end
local Keys = require("../lib/kit_keys")
local Git = require("../lib/kit_git")
local Edit = require("../lib/textedit")

local function check(label, ok)
	assert(ok, label)
	print("ok " .. label)
end

local function scan(mtime, status)
	return {
		version = 1, home = "/home", notices = {},
		omp = if status == "missing" then { status = status, reason = "Kit cannot find omp on this host" }
			elseif status == "unusable" then { status = status, reason = "Kit cannot run omp at /bin/omp to read its version" }
			else { status = "ready", version = "19.6.1" },
		bundles = {
			{ kind = "sphere", path = "/home/alpha/.agents", owner = { kind = "git" } },
			{ kind = "sphere", path = "/home/beta/.agents", owner = { kind = "consented" } },
			{ kind = "learned", path = "/learned", owner = { kind = "unmanaged", reason = "omp owns Learned" } },
		},
		items = {
			{ name = "publish-manual", kind = "skill", path = "/home/alpha/.agents/skills/publish-manual/SKILL.md", bundle = "/home/alpha/.agents" },
			{ name = "review", kind = "rule", path = "/home/alpha/.agents/rules/review.md", bundle = "/home/alpha/.agents" },
			{ name = "review", kind = "rule", path = "/home/beta/.agents/rules/review.md", bundle = "/home/beta/.agents" },
			{ name = "annotation", kind = "skill", path = "/learned/annotation/SKILL.md", bundle = "/learned", mtime = mtime },
			{ name = "custom", kind = "extension", path = "/custom.ts", bundle = "/home/alpha/.agents" },
		},
		columns = {
			{ name = "alpha", project = "/home/alpha", checked = status == nil, cells = {
				["1"] = { state = "closed", list = "Publishing", policyClose = { reason = "restricted", member = "skill:publish-*" } },
				["2"] = { state = "closed", list = "Review", reason = "Closed by list Review" },
				["3"] = { state = "closed", list = "Review", reason = "Closed by list Review" },
				["4"] = { state = "open", tokens = 77 },
				["5"] = { state = "unknown", reason = "Executable provider did not run" },
			} },
			{ name = "beta", reason = "Varies by project; choose an existing project folder", cells = {} },
		},
	}
end

-- An open item reads its fields (`fields`) for its details: those reads wait in their own queue, so
-- the checks below count only the scans and writes. `answer_fields` answers the newest one: an older
-- read belongs to an item that closed since.
local requests, kv, inputs, field_reads = {}, {}, {}, {}
local function is_fields(argv)
	local text = if type(argv) == "string" then argv else table.concat(argv, " ")
	return (" " .. text .. " "):find(" fields ", 1, true) ~= nil
end
local api = {
	plugin = { id = "spheres", dir = "/spheres" }, getenv = function() return nil end,
	kv = { get = function(k) return kv[k] end, set = function(k, v) kv[k] = v end },
	json = { decode = function(k) return inputs[k] end, encode = function() return "request" end },
	process = { run = function(argv, _, done)
		table.insert(if is_fields(argv) then field_reads else requests, { argv = argv, done = done })
	end },
}
local function finish(raw)
	inputs.reply = raw
	table.remove(requests, 1).done({ status = 0, stdout = "reply" })
end
local function answer_fields(fields)
	inputs.fields = { version = 1, fields = fields }
	local read = table.remove(field_reads)
	table.clear(field_reads)
	read.done({ status = 0, stdout = "fields" })
end
-- An empty page asks for the light scan's estimates beside its full scan;
-- most checks here answer the full scan alone.
local function scan_kind(entry)
	local argv = type(entry) == "table" and entry.argv
	if type(argv) == "string" then return argv:match(" scan (%-%-%a+)") end
	return argv and argv[6] == "scan" and argv[7]
end
local function open_page(st, sphere, queue)
	queue = queue or requests
	local before = #queue
	Kit.open(st, sphere)
	if scan_kind(queue[before + 1]) == "--refresh" and scan_kind(queue[before + 2]) == "--reach" then table.remove(queue, before + 1) end
end
-- A scan with MCP servers or a possible secret asks for the secret status next.
local function drain_secrets()
	if requests[1] and table.find(requests[1].argv, "secret") then
		finish({ version = 1, key = { present = true }, store = { present = false }, items = {}, findings = {} })
	end
end
local revealed
local state = Kit.init({}, api, nil, {
	render = function() end, focus = function() end, open = function() end, copy = function() end,
	reveal = function(path) revealed = path end,
})
Kit.open(state)
check("an empty page asks for the estimates beside the full scan",
	#requests == 2 and requests[1].argv[7] == "--refresh" and #requests[1].argv == 8 and requests[2].argv[7] == "--reach")
local painting = table.remove(requests, 1)
Kit.leave(state)
Kit.open(state)
check("a second visit waits for the first scan to end", #requests == 1)
finish(scan(1, "missing"))
check("a result from before this visit shows, and a light scan checks it",
	state.model and state.model.omp.status == "missing" and #requests == 1 and requests[1].argv[7] == "--refresh")
inputs.reply = scan(0)
painting.done({ status = 0, stdout = "reply" })
check("late estimates never replace a full scan", state.model.omp.status == "missing")
finish(scan(1))
check("a change since that result asks for a full scan", #requests == 1 and requests[1].argv[7] == "--reach" and state.model.omp.status == "missing")
finish(scan(2))
local model = state.model
local first = model.columns[1]
check("a restricted glob explains the exact glob match", Model.reach(model.items[1], first):find("Only an allow of the same pattern opens it.", 1, true) ~= nil)
check("a deny also names another matching source", Model.reach(model.items[2], first):find("/home/beta/.agents/rules/review.md", 1, true) ~= nil)
check("an unrun provider is unknown and retains its reason", Model.cell(model.items[5], first).label == "Unknown" and Model.reach(model.items[5], first) == "Executable provider did not run")
check("a missing projects folder does not read as a deny", Model.cell(model.items[1], model.columns[2]).label == "Varies by project")
do
	local raw = scan(2)
	raw.items[2].resolvedPath, raw.items[3].resolvedPath = "/store/review.md", "/store/review.md"
	raw.columns[1].cells = {
		["2"] = { state = "open", alias = true },
		["3"] = { state = "open", tokens = 23 },
	}
	local loaded = Model.load(raw)
	local col = loaded.columns[1]
	check("both links stay available but only the bundle omp loaded contributes to the project totals",
		Model.cell(loaded.items[2], col).tone == "open" and Model.cell(loaded.items[3], col).tone == "open"
			and col.count == 1 and col.tokens == 23 and not col.summary[loaded.items[2].group]
			and col.summary[loaded.items[3].group].count == 1 and col.summary[loaded.items[3].group].tokens == 23)
end
do
	local raw = scan(2)
	table.insert(raw.bundles, { kind = "spheres", path = "/rel/spheres/bundle", owner = { kind = "unmanaged", writable = false } })
	table.insert(raw.items, { name = "spheres-kit", kind = "skill", path = "/rel/spheres/bundle/skills/spheres-kit/SKILL.md", bundle = "/rel/spheres/bundle" })
	local loaded = Model.load(raw)
	local last = loaded.bundles[#loaded.bundles]
	check("Spheres' own bundle sorts after Learned and names its skill's group Spheres",
		last.kind == "spheres" and last.label == "Spheres" and loaded.bundles[#loaded.bundles - 1].kind == "learned" and last.rows[1].name == "spheres-kit")
end
local function verify_children(node)
	local n = 0
	for k, child in node.c or {} do
		n += 1
		assert(k == n, "Kit made a sparse node list")
		verify_children(child)
	end
end
local function any_node(node, pred)
	if not node then return false end
	if pred(node.p or {}) then return true end
	for _, child in node.c or {} do if any_node(child, pred) then return true end end
	return false
end
verify_children(View.body(state))
local unchecked = scan(0)
local deadline = "Estimate · Not checked with omp 9.9.9: The isolated omp discovery check timed out"
unchecked.columns[1].checked, unchecked.columns[1].estimated, unchecked.columns[1].reason = false, true, deadline
local estimates = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end })
open_page(estimates)
finish(unchecked)
local function deadline_visible(node)
	if node.p and node.p.title == deadline then return true end
	for _, child in node.c or {} do if deadline_visible(child) then return true end end
	return false
end
check("the Kit page shows the worker deadline with its reach estimate", deadline_visible(View.body(estimates)))
Kit.leave(estimates)
Kit.key(state, { name = "j" }, Keys.command({ name = "j" }))
check("the cursor reveals the selected row", revealed == "main.app.body.kit.matrix.grid.rows.g1.r1.n.reach")
Kit.key(state, { name = "enter" }, Keys.command({ name = "enter" }))
-- An open item is the pane beside the table on every width, never a sheet.
check("an open item is the pane, not a sheet", View.sheet(state) == nil
	and any_node(View.body(state, nil, { cols = 140, rows = 45 }), function(p) return p.key == "kit-item" end))
verify_children(View.body(state, nil, { cols = 140, rows = 45 }))
Kit.act(state, "kit-close")
local folded_key = state.cursor_key
Kit.act(state, "kit-fold-group", "1")
Kit.progress(state)
local function cursor_shown()
	for _, item in state.visible do if item.key == state.cursor_key then return true end end
	return false
end
check("a folded bundle cannot keep the keyboard cursor: it takes the row now in its place",
	state.cursor_key ~= folded_key and (state.cursor_key == nil or cursor_shown()))
Kit.act(state, "kit-find")
Kit.key(state, { name = "p", text = "publish-manual" })
Kit.progress(state)
check("Find reaches items in a folded bundle", state.visible[1] and state.visible[1].name == "publish-manual")
Kit.act(state, "kit-find-clear")
Kit.act(state, "kit-find-close")
Kit.act(state, "kit-fold-group", "1")
Kit.act(state, "kit-review")
local previous_column = state.column
state.only, state.column, model.columns[2].checked = true, 2, true
local review_groups = Model.groups(state)
check("Review shows learned items that the current sphere does not get",
	review_groups[1] and review_groups[1].rows[1] == model.items[4] and review_groups[2] == nil)
state.only, state.column, model.columns[2].checked = false, previous_column, false
local parked, review = model.items[1], state.review
local bundle, off = parked.group, parked.disabled
parked.group, parked.disabled, state.hide_shelf, state.review = { kind = "shelf" }, true, true, "fault"
local _, faults = Model.review(model, state.seen)
local fault_groups = Model.groups(state)
check("a review lists a hidden Shelf's fault, as its count does",
	faults == 1 and fault_groups[1] ~= nil and fault_groups[1].rows[1] == parked)
parked.group, parked.disabled, state.hide_shelf, state.review = bundle, off, false, review
Kit.act(state, "kit-row", state.stamp .. ":4")
Kit.act(state, "kit-seen", state.stamp .. ":4")
check("Dismiss hides the review entry without changing the learned skill", Model.review(model, state.seen) == 0 and Model.cell(model.items[4], first).tone == "open" and #requests == 0)
Kit.act(state, "kit-refresh")
finish(scan(3))
check("an update to the learned source returns it to review", Model.review(state.model, state.seen) == 1)
do
	local from, to = "/home/before", "/home/after"
	local function server(root, name)
		return { kind = "mcp", name = name, path = root .. "/mcp.json", disabled = true, mtime = 5 }
	end
	local function notice(root)
		return { kind = "rule-secret", path = root .. "/rules/review.md", line = 17, action = { label = "Review rule" } }
	end
	local function skill(root) return root .. "/learned/annotation/SKILL.md" end
	for _, os_name in { "macos", "linux" } do
		local mac = os_name == "macos"
		local source, dest = "/private/tmp/before", "/private/tmp/after"
		local short, shown = "/tmp/before", "/tmp/after"
		local old, new = if mac then short else source, Model.seen_key(server(dest, "mail"))
		local shown_key = Model.seen_key(server(shown, "mail"))
		local stored = { kit_reviewed_v1 = { [skill(source)] = 2, [skill(short .. "-other")] = 9 },
			kit_faults_left_v1 = { [Model.notice_key(notice(source))] = 7 } }
		if not mac then stored.kit_reviewed_v1[skill(short)] = 8 end
		local store = table.clone(api)
		store.runtime = { os = os_name }
		store.kv = { get = function(k) return stored[k] end, set = function(k, v) stored[k] = v end }
		local before = scan(2)
		table.insert(before.items, server(old, "mail"))
		local page = Kit.init({}, store, nil, { render = function() end })
		page.model, page.active, page.review = Model.load(before), true, "fault"
		Kit.act(page, "kit-seen", "0:6")
		local move = { from = source, to = dest, plan = { to = dest } }
		local move_keys = require("../lib/move_keys")
		assert(#move_keys.kit(store, move) == 0)
		check(os_name .. " moves only the reviewed folder", stored.kit_faults_left_v1[new] == 5
			and stored.kit_reviewed_v1[skill(dest)] == 2 and stored.kit_reviewed_v1[skill(short .. "-other")] == 9
			and (mac or stored.kit_reviewed_v1[skill(short)] == 8))

		-- A bundle already listed first at /tmp keeps that spelling on the next scan.
		local again = scan(2)
		again.bundles[3].path = shown .. "/learned"
		again.items[4].bundle, again.items[4].path = again.bundles[3].path, skill(shown)
		again.items[2].path, again.items[2].mtime = notice(shown).path, 7
		again.notices = { notice(shown) }
		table.insert(again.items, server(shown, "mail"))
		Kit.act(page, "kit-refresh")
		finish(again)
		drain_secrets()
		Model.review(page.model, page.seen, page.left)
		local item = page.model.items[6]
		check(os_name .. " matches Kit marks across /tmp spellings only on Mac",
			Model.is_fault(page, item) == not mac and Model.is_new(page, page.model.items[4]) == not mac
			and (page.model.row_notices[1].left == true) == mac)
		page.review, item.mtime = "fault", 6
		Kit.act(page, "kit-seen", page.stamp .. ":6")
		local left = stored.kit_faults_left_v1
		check(os_name .. " updates the existing dismissal only for an alias", not Model.is_fault(page, item)
			and left[new] == (if mac then 6 else 5) and left[shown_key] == (if mac then nil else 6))
		Kit.act(page, "kit-undo-local")
		left = stored.kit_faults_left_v1
		check(os_name .. " restores the original dismissal without a duplicate", left[new] == 5
			and left[shown_key] == nil and Model.is_fault(page, item))

		stored = { kit_faults_left_v1 = { [Model.seen_key(server(source, "mail"))] = 4, [shown_key] = 8 } }
		store = { runtime = store.runtime, kv = store.kv }
		local issues = move_keys.kit(store, move)
		check(os_name .. " protects a destination dismissal under the other spelling",
			#issues == (if mac then 1 else 0) and stored.kit_faults_left_v1[shown_key] == 8
			and stored.kit_faults_left_v1[if mac then Model.seen_key(server(source, "mail")) else new] == 4)
	end
	for package, apply in { Simul = require("../lib/move_keys").apply, Spheres = require("../spheres/lib/move_keys").kit } do
		local other = Model.seen_key(server(to, "other"))
		local stack = "stack\talpha\tnext@15"
		local stored = {
			kit_reviewed_v1 = { [skill(from)] = 2, [skill(from .. "-copy")] = 3, [from .. "/taken"] = 4, [to .. "/taken"] = 8 },
			kit_faults_left_v1 = {
				[Model.seen_key(server(from, "alerts"))] = 5, [Model.seen_key(server(from, "other"))] = 5, [other] = 9,
				[Model.notice_key(notice(from))] = 7, [stack] = 1,
			},
		}
		local store = { kv = { get = function(key) return stored[key] end, set = function(key, value) stored[key] = value end } }
		local move = { from = from, to = to }
		apply(store, move)
		apply(store, move)
		local seen, left = stored.kit_reviewed_v1, stored.kit_faults_left_v1
		local raw = scan(2)
		raw.bundles[3].path = to .. "/learned"
		raw.items[4].bundle, raw.items[4].path = raw.bundles[3].path, skill(to)
		raw.items[2].path, raw.items[2].mtime = notice(to).path, 7
		raw.notices = { notice(to) }
		table.insert(raw.items, server(to, "alerts"))
		table.insert(raw.items, server(to, "other"))
		local moved = Model.load(raw)
		local new, faults = Model.review(moved, seen, left)
		check(package .. " keeps the reviewed skill and the dismissals for the server and rule after a folder move",
			new == 0 and faults == 1 and Model.is_fault({ left = left }, moved.items[7]) and moved.row_notices[1].left)
		check(package .. " leaves a newer destination choice and a sibling folder alone",
			seen[to .. "/taken"] == 8 and left[other] == 9 and seen[skill(from .. "-copy")] == 3 and left[stack] == 1)
		check(package .. " removes the old review keys only for choices that moved",
			seen[skill(from)] == nil and left[Model.seen_key(server(from, "alerts"))] == nil
				and left[Model.notice_key(notice(from))] == nil and seen[from .. "/taken"] == 4)
		moved.items[4].mtime, moved.items[6].mtime, moved.items[2].mtime = 8, 8, 8
		new, faults = Model.review(moved, seen, left)
		check(package .. " shows the skill and both faults again if their files change", new == 1 and faults == 3)

		local Page = if package == "Simul" then Kit else require("../spheres/lib/kit_state")
		local mail, chat = Model.seen_key(server(to, "mail")), Model.seen_key(server(to, "chat"))
		stored = { kit_faults_left_v1 = { [chat] = 5 } }
		store = { kv = store.kv }
		local page = Page.init({}, store, nil, { render = function() end })
		local before = scan(2)
		table.insert(before.items, server(from, "mail"))
		table.insert(before.items, server(from, "chat"))
		page.model, page.active, page.review = Model.load(before), true, "fault"
		Page.act(page, "kit-chip-pick", "0:6")
		Page.act(page, "kit-chip-pick", "0:7")
		Page.act(page, "kit-seen-picks", "0:6,7")
		apply(store, move)
		stored.folder_moves_v1 = { records = { { from = from, to = to, phase = "finished", disk = { outcome = "success" } } } }
		check(package .. " carries the dismissal to the new folder", stored.kit_faults_left_v1[mail] == 5)
		local after_move, saved_page = table.clone(stored), Page.save(page)
		page = Page.init({}, store, saved_page, { render = function() end })
		page.active = true
		Page.act(page, "kit-undo-local")
		check(package .. " Undo restores the moved fault but keeps an equal destination dismissal",
			Model.is_fault(page, server(to, "mail")) and not Model.is_fault(page, server(to, "chat"))
				and stored.kit_faults_left_v1[mail] == nil
				and stored.kit_faults_left_v1[Model.seen_key(server(from, "chat"))] == nil)
		-- From the same first move, a second page dismisses an equally old
		-- fault at the reused path. Chat stayed there after the conflict.
		stored, store = after_move, { kv = store.kv }
		local reused = Page.init({}, store, nil, { render = function() end })
		reused.model, reused.active, reused.review = Model.load(before), true, "fault"
		Page.act(reused, "kit-seen", "0:6")
		local later = { from = from, to = "/home/later", phase = "finished", disk = { outcome = "success" } }
		apply(store, later)
		table.insert(stored.folder_moves_v1.records, 1, later)
		page = Page.init({}, store, saved_page, { render = function() end })
		page.active = true
		Page.act(page, "kit-undo-local")
		check(package .. " Undo follows each dismissal through the move that carried it",
			stored.kit_faults_left_v1[mail] == nil and stored.kit_faults_left_v1[chat] == 5
				and stored.kit_faults_left_v1[Model.seen_key(server(later.to, "mail"))] == 5
				and stored.kit_faults_left_v1[Model.seen_key(server(later.to, "chat"))] == nil)

		stored, store = {}, { kv = store.kv }
		page = Page.init({}, store, nil, { render = function() end })
		page.model, page.active, page.review = Model.load(before), true, "fault"
		Page.act(page, "kit-seen", "0:6")
		local original = Model.seen_key(server(from, "mail"))
		local set = store.kv.set
		store.kv.set = function(key, value)
			if key == "kit_faults_left_v1" then error("disk full") end
			set(key, value)
		end
		page.model.items[6].mtime = 6
		local dismissed = pcall(Page.act, page, "kit-seen", "0:6")
		local relocated = pcall(apply, store, move)
		store.kv.set = set
		check(package .. " keeps the first dismissal after a failed replacement and move",
			not dismissed and not relocated and stored.kit_faults_left_v1[original] == 5 and stored.kit_faults_left_v1[mail] == nil)
		apply(store, move)
		Page.act(page, "kit-undo-local")
		check(package .. " can still Undo the first dismissal after retrying the move",
			stored.kit_faults_left_v1[mail] == nil and stored.kit_faults_left_v1[original] == nil)
	end
end
Kit.act(state, "kit-row", "1:4")
check("an action from an old scan cannot open a new row", state.selected == nil)
Kit.act(state, "kit-refresh")
finish(scan(3, "missing"))
local missing = View.body(state)
verify_children(missing)
check("without omp the page names the cause and offers no download",
	any_node(missing, function(p) return p.text == "omp not found" end)
	and not any_node(missing, function(p) return p.text == "Check with omp…" or p.label == "Check with omp…" end)
	and #requests == 0)
Kit.act(state, "kit-refresh")
finish(scan(4, "unusable"))
local unusable = View.body(state)
check("an omp that Kit cannot run is named apart from a missing omp, with its reason",
	any_node(unusable, function(p) return p.text == "omp cannot run" end)
	and any_node(unusable, function(p) return (p.title or ""):find("/bin/omp to read its version", 1, true) ~= nil end))

Kit.leave(state)
table.clear(requests)
-- Taps the Move sheet's row for a folder, as drawn now.
local function move_to(st, path)
	for _, row in require("../lib/kit_write").choices(st, st.write.form) do
		local value = row.act and row.act:match("^kit%-w%-target=(.*)$")
		if value and value:match("\31(.*)$") == path then Kit.act(st, "kit-w-target", value) end
	end
end
local pane, timers = {}, {}
api.timer = function(delay, callback)
	table.insert(timers, { delay = delay, callback = callback })
end
api.json.encode = function(value)
	inputs.request = value
	return "request"
end
do
	local pick = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end })
	open_page(pick)
	local shelves = scan(7)
	table.insert(shelves.bundles, { kind = "shelf", path = "/home/clone/shelf" })
	table.insert(shelves.bundles, { kind = "shelf", path = "/home/config/shelf", localShelf = true })
	finish(shelves)
	Kit.act(pick, "kit-w-row-move", pick.stamp .. ":1")
	move_to(pick, "/home/config/shelf")
	check("Move to Local Shelf sends that Shelf, not the clone", inputs.request.op == "remove" and inputs.request.destination == "/home/config/shelf")
	finish({ version = 1, id = "local", effect = "picked", phase = "planned" })
	Kit.leave(pick)
	table.remove(timers, 1).callback()
end

local saved
local writer = Kit.init(pane, api, nil, { render = function() end, focus = function() end, reveal = function() end,
	save = function() saved = Kit.save(Kit.get(pane)); return true end })
local firstScan = scan(7)
firstScan.fingerprint = "before"
open_page(writer)
finish(firstScan)
do
	local col = writer.model.columns[writer.column]
	col.basedOn = { state = "missing", sphere = "beta" }
	Kit.act(writer, "kit-w-relink", col.name .. ":gone")
	check("a stale reconnect control cannot choose another template", #requests == 0)
	Kit.act(writer, "kit-w-relink", col.name .. ":beta")
	check("Use template asks for the child and parent effects without applying",
		#requests == 1 and requests[1].argv[6] == "plan" and inputs.request.op == "relink"
		and inputs.request.name == col.name and inputs.request.template == "beta")
	finish({ id = "reconnect", effect = "reviewed", phase = "planned" })
	Kit.act(writer, "kit-w-clear")
	check("canceling reconnection leaves the detached child alone", requests[1] == nil and writer.write.request == nil)
	col.basedOn = nil
end
Kit.act(writer, "kit-w-pick", writer.stamp .. ":1")
Kit.act(writer, "kit-w-row-move", writer.stamp .. ":1")
move_to(writer, "/home/beta/.agents")
check("Move plans the selected source and destination before it can apply",
	requests[1].argv[6] == "plan" and inputs.request.path == firstScan.items[1].path and inputs.request.destination == "/home/beta/.agents")
Kit.act(writer, "kit-w-apply")
check("Apply cannot run before the plan returns", #requests == 1)
finish({ version = 1, id = "move-plan", effect = "approved", phase = "planned" })
Kit.key(writer, { name = "enter" }, { act = "kit-cursor-open" })
Kit.act(writer, "kit-w-apply", "stale-plan")
check("Return and a delayed click do not approve the displayed draft", #requests == 0)
table.remove(timers, 1).callback()
check("the open page timer runs only the lightweight scan", requests[1].argv[6] == "scan" and requests[1].argv[7] == "--refresh")
Kit.act(writer, "kit-w-apply", "move-plan:wrong")
check("Apply ignores an incorrect effect hash", #requests == 1)
Kit.act(writer, "kit-w-apply", "move-plan:approved")
check("Apply saves the exact journal ID and sends the approved hash",
	requests[2].argv[#requests[2].argv - 2] == "move-plan" and requests[2].argv[#requests[2].argv - 1] == "approved"
		and saved.recover_id == "move-plan")
local stale = scan(8)
stale.fingerprint = "stale"
finish(stale)
check("a timer result from before Apply cannot replace the matrix", writer.fingerprint == "before")
finish({ version = 1, id = "move-plan", op = "move", phase = "done" })
check("Apply exposes Undo and schedules a fresh scan", writer.undo.id == "move-plan"
	and requests[1].argv[6] == "scan" and requests[1].argv[7] == "--reach")
check("the process callback saves Undo without another click", saved.undo.id == "move-plan" and not saved.recover_id)
finish(scan(9))
writer.recover_id, writer.recover_op = "new-sphere", "apply"
writer.recovery = { id = "new-sphere", phase = "pending" }
Kit.act(writer, "kit-w-recover-choice", "put-back")
finish({ version = 1, id = "blocked-inverse", refused = "A new reference uses the sphere" })
check("A blocked Put back keeps the creation journal on disk", writer.recover_id == "new-sphere" and saved.recover_id == "new-sphere")
finish(scan(9))
Kit.act(writer, "kit-w-recover")
finish({ version = 1, id = "new-sphere", phase = "pending", actions = { "finish Undo", "put-back", "keep" } })
Kit.act(writer, "kit-w-recover-choice", "keep")
check("Keep addresses the creation and its rollback together", table.find(requests[1].argv, "new-sphere") ~= nil)
finish({ version = 1, id = "new-sphere", phase = "kept", keptFolders = { "/home/.kit-held" } })
check("Keep shows where Undo moved the original folder", saved.write.error == "Kept folder: /home/.kit-held"
	and saved.undo.id == "move-plan" and not saved.recover_id)
finish(scan(9))
writer.recover_id, writer.recover_op = "replace", "apply"
writer.recovery = { id = "replace", phase = "pending" }
Kit.act(writer, "kit-w-recover-choice", "keep")
local trashed = "Kit put the replaced MCP server one in the Trash: /home/.Trash/mcp.json"
finish({ version = 1, id = "replace", phase = "kept", kept = { "/home/.Trash/mcp.json" },
	retained = { { path = "/home/.Trash/mcp.json", message = trashed } } })
check("Keep says what Kit did with a replaced server", saved.write.error == trashed)
finish(scan(9))
writer.recover_id, writer.recover_op = "newer-batch", "apply"
writer.recovery = { id = "newer-batch", phase = "pending" }
Kit.act(writer, "kit-w-recover-choice", "put-back")
finish({ version = 1, id = "inverse-of-batch", parent = "newer-batch", phase = "done" })
check("putting back a newer batch keeps the earlier Undo", writer.undo.id == "move-plan")
finish(scan(9))
writer.recover_id, writer.recover_op = "inverse-of-setup", "undo"
writer.recovery = { id = "inverse-of-setup", phase = "pending", actions = { "finish" } }
Kit.act(writer, "kit-w-recover-choice", "finish")
finish({ version = 1, id = "inverse-of-setup", parent = "setup", phase = "done", keptFolders = { "/home/.kit-held" } })
check("Kit shows the retained path after it finishes the receipt", saved.write.error == "Kept folder: /home/.kit-held"
	and not saved.recover_id and writer.undo.id == "move-plan")
finish(scan(9))
Kit.act(writer, "kit-w-undo", "move-plan")
check("Undo uses the applied plan's ID", requests[1].argv[6] == "undo"
	and requests[1].argv[#requests[1].argv - 1] == "move-plan")
Kit.leave(writer)
finish({ version = 1, id = "inverse", op = "move", phase = "done" })
table.remove(timers, 1).callback()
check("leaving Kit stops ten-second scans", #requests == 0 and #timers == 0)

local clone = Kit.init({}, api, { recover_id = "cloned", recover_op = "apply" }, { render = function() end, focus = function() end, reveal = function() end })
open_page(clone)
Kit.leave(clone)
finish({ version = 1, id = "cloned", op = "init-existing", phase = "done",
	kitFolder = { path = "/home/cloned", consent = true, missing = { "/home/extra/.agents" } } })
local linked_clone = Kit.save(clone)
clone = Kit.init({}, api, linked_clone, { render = function() end, focus = function() end, reveal = function() end })
open_page(clone)
finish(scan(7))
check("reopening after linking a clone offers consent and names missing bundles",
	clone.undo.id == "cloned" and clone.write.form.kind == "consent" and clone.write.form.target == "/home/cloned"
		and clone.write.form.missing[1] == "/home/extra/.agents")
Kit.leave(clone)
table.remove(timers, 1).callback()

local reloadedPane = {}
local reloaded = Kit.init(reloadedPane, api, { recover_id = "saved-plan", recover_op = "apply" },
	{ render = function() end, focus = function() end, reveal = function() end })
open_page(reloaded)
reloaded.wide = true
check("reopening asks the journal about an in-flight Apply", requests[1].argv[6] == "recover")
Kit.leave(reloaded)
finish({ version = 1, id = "saved-plan", op = "move", phase = "done" })
check("reopening after a completed Apply restores its Undo", reloaded.undo.id == "saved-plan" and not reloaded.recover_id)
do
	local gone = Kit.init({}, api, { recover_id = "gone", recover_op = "apply" }, { render = function() end, focus = function() end, reveal = function() end })
	open_page(gone)
	check("reopening asks the journal about the saved change", requests[1].argv[6] == "recover")
	Kit.leave(gone)
	finish({ version = 1, id = "gone", refused = "No Kit operation with ID gone exists on this host", missing = true })
	local saved_gone = Kit.save(gone)
	check("a missing journal releases the saved recovery", not gone.recover_id and not saved_gone.recover_id
		and gone.write.error == "No Kit operation with ID gone exists on this host")
end
local before = scan(10)
before.fingerprint, before.policyFile = "new", "/home/spheres.json"
before.items[5].discovered = true
-- alpha does not get the beta rule: an empty cell the light scan below must keep.
before.columns[1].cells["3"] = nil
local ledger = Kit.save(reloaded)
check("a hidden Kit restores the journal result without another action", ledger.undo.id == "saved-plan" and not ledger.recover_id)
open_page(reloaded)
finish(before)
Kit.leave(reloaded)
check("leaving Kit keeps the Undo of the last change, with no journal call", reloaded.undo.id == "saved-plan" and #requests == 0)
open_page(reloaded)
check("returning to Kit keeps a fresh check and asks the light scan only",
	#requests == 1 and requests[1].argv[7] == "--refresh" and requests[1].argv[9] == "new")
finish({ version = 1, unchanged = true })
Kit.act(reloaded, "kit-w-cell-row", reloaded.stamp .. ":1:1")
Kit.act(reloaded, "kit-w-lift")
check("a restricted glob does not plan an exact lift", reloaded.write.form.limits ~= nil and #requests == 0)
Kit.act(reloaded, "kit-w-close")
for i, timer in timers do
	if timer.delay == 10000 then table.remove(timers, i).callback(); break end
end
local light = scan(11)
light.omp, light.fingerprint = nil, "changed"
light.items[5] = nil
light.columns[1].cells["5"] = nil
light.columns[1].cells["1"] = { state = "open" }
light.columns[1].estimated = true
finish(light)
check("the timer preserves measured reach and discovery-only rows",
	reloaded.model.columns[1].stale and not reloaded.model.columns[1].estimated and #reloaded.model.items == 5
	and Model.cell(reloaded.model.items[1], reloaded.model.columns[1]).tone == "restricted")
check("until the check ends only the changed item reads Unknown; an unchanged item keeps its empty cell",
	Model.cell(reloaded.model.items[4], reloaded.model.columns[1]).tone == "unknown"
	and Model.cell(reloaded.model.items[3], reloaded.model.columns[1]).tone == "absent")
check("a change the timer finds starts the omp check without a button",
	#requests == 1 and requests[1].argv[7] == "--reach" and reloaded.pending == "full"
	and not any_node(View.body(reloaded), function(p) return p.text == "May have changed" or p.label == "Check with omp" end))
do
	local function noticed(notices)
		local data = scan(14)
		data.items[5] = { name = "custom", kind = "skill", path = "/custom/SKILL.md", bundle = "/home/alpha/.agents", discovered = true }
		data.notices = notices
		return data
	end
	local full = Model.load(noticed({ { kind = "broken-skill", path = "/custom/SKILL.md", message = "Bad frontmatter", action = { label = "Open" } } }))
	check("a broken skill notice marks the discovered row", full.items[5].proactive and full.items[5].proactive_fault)
	local carried = noticed({})
	carried.items[5] = table.clone(full.items[5])
	local light_model = Model.load(carried)
	check("a light refresh drops notice marks the carried discovered row no longer has",
		light_model.items[5].proactive == nil and not light_model.items[5].proactive_fault)
end

local shelfScan = scan(12)
table.insert(shelfScan.bundles, { kind = "shelf", path = "/shelf" })
table.insert(shelfScan.items, { kind = "skill", name = "one", path = "/shelf/skills/one/SKILL.md", bundle = "/shelf" })
table.insert(shelfScan.items, { kind = "skill", name = "two", path = "/shelf/skills/two/SKILL.md", bundle = "/shelf" })
table.remove(requests, 1).done({ status = 1, stderr = "omp failed" })
for i, timer in timers do
	if timer.delay == 10000 then table.remove(timers, i).callback(); break end
end
check("after a failed check the timer compares with the change it already found",
	reloaded.error and #requests == 1 and requests[1].argv[7] == "--refresh" and requests[1].argv[9] == "changed")
finish({ version = 1, unchanged = true })
check("a failed check does not run again until the next change", #requests == 0)
Kit.act(reloaded, "kit-refresh")
finish(shelfScan)
Kit.act(reloaded, "kit-row", reloaded.stamp .. ":6")
Kit.act(reloaded, "kit-w-pick", reloaded.stamp .. ":7")
Kit.act(reloaded, "kit-w-row-delete", (reloaded.stamp - 1) .. ":7")
check("a stale Delete cannot plan for the open item", #requests == 0)
Kit.act(reloaded, "kit-w-row-delete", reloaded.stamp .. ":7")
check("Delete plans for the stamped Shelf item, not the open item", inputs.request.path == shelfScan.items[7].path)
finish({ version = 1, id = "delete-shelf", phase = "planned" })
Kit.act(reloaded, "kit-w-clear")
local function pattern_scan()
	local data = scan(13)
	data.policyFile = "/home/spheres.json"
	data.columns[1].cells["1"] = { state = "closed", list = "Publishing", policyClose = { reason = "deny", member = "skill:publish-*" } }
	return data
end
local policy_editor
reloaded.callbacks.open = function(file) policy_editor = file end
Kit.act(reloaded, "kit-refresh")
finish(pattern_scan())
Kit.act(reloaded, "kit-w-cell-row", reloaded.stamp .. ":1:1")
Kit.act(reloaded, "kit-w-lift")
Kit.act(reloaded, "kit-w-edit-limits")
check("a deny glob opens the policy file instead of planning an exact lift",
	policy_editor == "/home/spheres.json" and #requests == 0 and reloaded.write.form.limits:find("every skill that matches", 1, true))
Kit.act(reloaded, "kit-w-new-list")
reloaded.write.form.buffers.name.text = "Publish later"
Kit.act(reloaded, "kit-w-restricted")
Kit.leave(Kit.get(reloadedPane))
open_page(reloaded)
finish({ version = 1, unchanged = true })
Kit.act(reloaded, "kit-w-review")
check("New list keeps its name, restriction, and target on return",
	inputs.request.op == "new-list" and inputs.request.list == "Publish later" and inputs.request.restricted
		and inputs.request.spheres[1] == "alpha" and inputs.request.name == "publish-manual")
finish({ version = 1, id = "new-list", phase = "planned" })
Kit.act(reloaded, "kit-w-clear")
Kit.act(reloaded, "kit-w-close")
Kit.act(reloaded, "kit-w-discard")
Kit.act(reloaded, "kit-w-new-bundle")
reloaded.write.form.buffers.name.text = "Demos"
reloaded.write.form.buffers.path.text = "~/demos"
Kit.act(reloaded, "kit-w-sphere", "alpha")
Kit.leave(reloaded)
open_page(reloaded)
finish({ version = 1, unchanged = true })
check("New bundle keeps its name, path, and sphere on return",
	reloaded.write.form.buffers.name.text == "Demos" and reloaded.write.form.buffers.path.text == "~/demos"
		and reloaded.write.form.spheres.alpha)
Kit.act(reloaded, "kit-w-review")
check("New bundle plans the typed path and sphere",
	inputs.request.op == "new-bundle" and inputs.request.destination == "/home/demos" and inputs.request.spheres[1] == "alpha")
finish({ version = 1, refused = "No local consent to change rule", consentTarget = "/home/alpha/.agents" })
Kit.act(reloaded, "kit-w-consent", "/home/alpha/.agents")
local record = Kit.save(reloaded)
Kit.leave(reloaded)
-- The pane table keys Kit's weak state list: hold it, or a collection drops the page from the ten-second timer.
local returned_pane = {}
local returned = Kit.init(returned_pane, api, record, { render = function() end, focus = function() end, reveal = function() end })
open_page(returned)
local prior = pattern_scan()
prior.fingerprint = "remote-old"
prior.columns[1].checked, prior.columns[1].estimated, prior.columns[1].remoteDependent = false, true, true
prior.columns[1].bundles = { "/home/beta/.agents" }
finish(prior)
Kit.act(returned, "kit-w-close")
check("declining consent after reload restores the pending form",
	returned.write.form.kind == "new-bundle" and returned.write.form.buffers.name.text == "Demos")
Kit.act(returned, "kit-w-close")
check("Cancel keeps the text without keeping an approved plan", returned.write.parked.buffers.name.text == "Demos" and not returned.write.plan)
check("Needs you offers Resume and Discard on a parked draft", any_node(View.body(returned, nil, { cols = 46, rows = 40 }), function(p)
	return p.key == "ny-parked" and p.actions.click == "kit-w-resume" and p.actions.hold[1].id == "kit-w-resume"
		and p.actions.hold[2].id == "kit-w-discard" and p.actions.hold[2].danger
end))
Kit.act(returned, "kit-w-resume")
Kit.act(returned, "kit-w-review")
local approval = { version = 1, id = "old", effect = "old-hash", phase = "planned" }
finish(approval)
for i, timer in timers do
	if timer.delay == 10000 then table.remove(timers, i).callback(); break end
end
local refreshing = pattern_scan()
refreshing.omp, refreshing.fingerprint = nil, "remote-new"
refreshing.columns[1].checked, refreshing.columns[1].estimated, refreshing.columns[1].remoteDependent = false, false, true
refreshing.columns[1].cells, refreshing.columns[1].bundles = {}, {}
finish(refreshing)
check("the timer keeps known remote reach and the approved effect",
	returned.model.columns[1].estimated and returned.model.columns[1].stale
		and returned.model.columns[1].bundles[1] == "/home/beta/.agents"
		and returned.write.plan == approval and returned.write.stale)
check("the timer's change starts the omp check", requests[1].argv[7] == "--reach")
finish(pattern_scan())
Kit.act(returned, "kit-w-apply", "old:old-hash")
finish({ version = 1, refused = "The draft changed: review it again", actions = { "Review draft" },
	draft = { version = 1, id = "new", effect = "new-hash", phase = "planned" } })
finish(pattern_scan())
Kit.act(returned, "kit-w-apply", "old:old-hash")
check("Apply shows but does not approve the CLI replacement draft",
	returned.write.plan.id == "new" and #requests == 0 and not returned.recover_id)

local callbacks = { render = function() end, focus = function() end, reveal = function() end }
local consent = Kit.init({}, api, { write = { form = { kind = "consent", target = "/home/alpha/.agents" } } }, callbacks)
open_page(consent)
finish(pattern_scan())
Kit.act(consent, "kit-w-grant", "/home/alpha/.agents")
local receipt = "00000000-0000-0000-0000-000000000001"
finish({ version = 1, operation = receipt })
check("Grant saves the operation before sending the exact request",
	Kit.save(consent).consent_pending.operation == receipt and inputs.request.operation == receipt)
local interrupted_grant = Kit.save(consent)
Kit.leave(consent)
table.clear(requests)
local after_grant = Kit.init({}, api, interrupted_grant, callbacks)
open_page(after_grant)
check("a reload sends the original Grant operation", #requests == 1 and inputs.request.operation == receipt)
local busy = { version = 1, refused = "Another Kit command is writing on this host; try again", retryable = true }
finish(busy)
finish(pattern_scan())
check("a busy journal keeps the Grant operation after reload", Kit.save(after_grant).consent_pending.operation == receipt)
Kit.act(after_grant, "kit-w-close")
check("closing the recovery sheet keeps the Grant operation",
	Kit.save(after_grant).consent_pending.operation == receipt and after_grant.write.form == nil)
Kit.act(after_grant, "kit-w-recover-consent")
check("Recover consent resends the saved Grant operation", inputs.request.operation == receipt)
finish({ version = 1, receipt = receipt })
finish(pattern_scan())
check("a recovered Grant keeps the original Undo receipt", Kit.save(after_grant).undo.receipt == receipt)
Kit.act(after_grant, "kit-w-undo", receipt)
local interrupted_undo = Kit.save(after_grant)
check("Undo saves the receipt before calling the CLI", interrupted_undo.consent_pending.receipt == receipt)
Kit.leave(after_grant)
table.clear(requests)
local after_undo = Kit.init({}, api, interrupted_undo, callbacks)
open_page(after_undo)
finish(busy)
finish(pattern_scan())
check("a busy journal keeps the Undo receipt after reload", Kit.save(after_undo).consent_pending.receipt == receipt)
Kit.act(after_undo, "kit-w-recover-consent")
finish({ version = 1, undone = true })
finish(pattern_scan())
check("a recovered consent Undo clears the old receipt", Kit.save(after_undo).undo == nil and Kit.save(after_undo).consent_pending == nil)

-- Kit takes no write action while the Grant runs, so the sheet offers none:
-- a live-looking Close that did nothing left the phone user stuck.
table.clear(requests)
local slow_grant = Kit.init({}, api, { write = { form = { kind = "consent", target = "/home/alpha/.agents" } } }, callbacks)
open_page(slow_grant)
finish(pattern_scan())
Kit.act(slow_grant, "kit-w-grant", "/home/alpha/.agents")
finish({ version = 1, operation = receipt })
local function close_actions(node, found)
	found = found or {}
	if type(node) ~= "table" then return found end
	local p = node.p
	if p and p.title == "Close" then table.insert(found, if p.actions then p.actions.click or false else false) end
	if p and p.actions and p.actions.outside ~= nil then table.insert(found, p.actions.outside) end
	for _, child in node.c or {} do close_actions(child, found) end
	return found
end
local function live_close(sheet)
	for _, act in close_actions(sheet) do if act then return true end end
	return false
end
local busy_sheet = sheet_or_item(slow_grant, { cols = 40, rows = 60 })
check("the consent sheet cannot close while the Grant runs",
	slow_grant.write_busy and slow_grant.write.form.kind == "consent" and not live_close(busy_sheet))
finish({ version = 1, refused = "Another Kit command is writing on this host; try again", retryable = true })
check("Close is live again once the Grant call ends", live_close(sheet_or_item(slow_grant, { cols = 40, rows = 60 })))
Kit.leave(slow_grant)

-- A Move to Kit closes only after omp checks a project: once another change takes its Undo, Kit closes it in the
-- background. No line asks for Keep.
table.clear(requests)
do
	local older = Kit.init({}, api, { undo = { id = "old-adopt", op = "adopt-bundle" } }, callbacks)
	open_page(older)
	finish(pattern_scan())
	local foot = View.footer(older)[1]
	local function says(node, part)
		if type(node) ~= "table" then return false end
		local p = node.p
		if p and type(p.text) == "string" and p.text:find(part, 1, true) then return true end
		for _, child in node.c or {} do
			if says(child, part) then return true end
		end
		return false
	end
	check("a Move to Kit's Undo line offers no Keep", says(foot, "Undo") and not says(foot, "Keep") and not says(foot, "Continue checks"))
	older.write.plan = { id = "next", effect = "hash", op = "deny", phase = "planned", warnings = {}, steps = {},
		before = { projects = {} }, after = { projects = {} } }
	Kit.act(older, "kit-w-apply", "next:hash")
	while table.find(requests[1].argv, "--version") do finish({ version = 1 }) end
	finish({ version = 1, id = "next", op = "deny", phase = "done" })
	check("the next change takes the Undo, and the Move to Kit waits to close", older.undo.id == "next"
		and Kit.save(older).closing[1] == "old-adopt" and #requests == 1 and requests[1].argv[6] == "scan")
	finish(pattern_scan())
	local function done_call()
		local argv = requests[1] and requests[1].argv
		return argv ~= nil and argv[6] == "done" and table.find(argv, "old-adopt") ~= nil
	end
	check("after the check Kit asks omp to close it", #requests == 1 and done_call())
	finish({ version = 1, phase = "done", id = "old-adopt", closed = false, remaining = 3, refused = "3 projects left to check" })
	check("Kit goes on while projects are left", #requests == 1 and done_call())
	finish({ version = 1, phase = "done", id = "old-adopt", closed = false, remaining = 3, refused = "3 projects left to check" })
	check("a check that goes no further stops until the next visit", #requests == 0 and older.closing[1] == "old-adopt")
	Kit.leave(older)
	open_page(older)
	finish({ version = 1, unchanged = true })
	Kit.act(older, "kit-refresh")
	finish(pattern_scan())
	check("the next visit tries again", #requests == 1 and done_call())
	finish({ version = 1, phase = "done", id = "old-adopt", closed = true, kept = { "/kept-original" } })
	check("a closed move leaves the queue and names what it kept", older.closing == nil and older.undo.id == "next"
		and older.model.notices[#older.model.notices].path == "/kept-original")
	Kit.leave(older)
end

-- A consent grant takes the Undo of a Move to Kit: it closes in the background too.
table.clear(requests)
do
	local granting = Kit.init({}, api, { undo = { id = "old-adopt", op = "adopt-bundle" },
		consent_pending = { action = "grant", operation = "grant-1", target = "/home/alpha/.agents" } }, callbacks)
	open_page(granting)
	finish({ version = 1, receipt = "receipt-1" })
	check("consent takes the Undo, and the Move to Kit waits to close", granting.undo.op == "consent" and granting.closing[1] == "old-adopt")
	Kit.leave(granting)
	table.clear(requests)
end

-- Undo stays until the next change, and a gesture that turns the last change back runs its Undo.
table.clear(requests)
do
	-- Item 4 (the learned skill) and item 3 (beta's rule) are open in alpha.
	local function open_scan(denied4, denied3)
		local data = pattern_scan()
		data.columns[1].cells["4"] = if denied4 then { state = "closed", list = "Off in alpha",
			policyClose = { reason = "deny", member = "skill:annotation" } } else { state = "open", tokens = 77 }
		data.columns[1].cells["3"] = if denied3 then { state = "closed", list = "Off in alpha",
			policyClose = { reason = "deny", member = "rule:review" } } else { state = "open" }
		return data
	end
	local function deny_reply(id, item)
		return { version = 1, id = id, op = "deny", effect = id .. "-hash", phase = "planned", surprises = {},
			reach = { list = "Off in alpha", item = item, copies = {}, policyChanges = {},
				spheres = { { sphere = "alpha", before = { open = true }, after = { open = false } } } },
			before = { projects = {} }, after = { projects = {} }, warnings = {}, steps = {} }
	end
	local function done_reply(id, op, parent)
		return { version = 1, id = id, op = op or "deny", phase = "done", parent = parent }
	end
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end,
		save = function() return true end })
	page.wide = true
	open_page(page)
	finish(open_scan(false, false))
	local function cell(index) Kit.act(page, "kit-w-cell-row", page.stamp .. ":" .. index .. ":1") end
	local function sent(verb)
		local argv = requests[1] and requests[1].argv
		return argv ~= nil and argv[6] == verb
	end
	local function deny(id)
		cell(4)
		finish(deny_reply(id, "skill:annotation"))
		finish(done_reply(id))
		finish(open_scan(true, false))
	end
	local function foot_undo()
		local function walk(node)
			if type(node) ~= "table" then return nil end
			local click = node.p and node.p.actions and node.p.actions.click
			if click and click:match("^kit%-w%-undo=") then return click end
			for _, child in node.c or {} do
				local found = walk(child)
				if found then return found end
			end
			return nil
		end
		return walk(View.footer(page)[1])
	end

	deny("d1")
	Kit.act(page, "kit-row", page.stamp .. ":4")
	check("the open item keeps the foot's Undo", foot_undo() == "kit-w-undo=d1")
	Kit.key(page, { name = "escape" })
	check("esc closes the item and never undoes", page.selected == nil and foot_undo() == "kit-w-undo=d1")
	Kit.act(page, "kit-row", page.stamp .. ":4")
	Kit.act(page, "kit-row", page.stamp .. ":3")
	check("opening another item keeps it", foot_undo() == "kit-w-undo=d1")
	Kit.act(page, "kit-close")
	Kit.key(page, { name = "escape" })
	check("another esc keeps it", foot_undo() == "kit-w-undo=d1")
	Kit.leave(page)
	check("leaving Kit calls no journal and keeps it", #requests == 0 and page.undo.id == "d1")
	open_page(page)
	finish({ version = 1, unchanged = true })
	check("the next visit shows it", foot_undo() == "kit-w-undo=d1")

	local reloaded = Kit.init({}, api, Kit.save(page), { render = function() end, focus = function() end, reveal = function() end })
	open_page(reloaded)
	finish(open_scan(true, false))
	Kit.act(reloaded, "kit-w-undo", "d1")
	check("a reload keeps it, and Undo runs it", sent("undo") and table.find(requests[1].argv, "d1")
		and not table.find(requests[1].argv, "--if-exact"))
	finish(done_reply("u-reload", "undo-deny", "d1"))
	finish(open_scan(false, false))
	check("and ends it", reloaded.undo == nil)
	Kit.leave(reloaded)

	cell(4)
	check("the inverse gesture runs the last change's Undo, only if the disk still matches", sent("undo")
		and table.find(requests[1].argv, "d1") and table.find(requests[1].argv, "--if-exact"))
	check("the cell shows the result at once", require("../lib/kit_write").pending_cell(page, page.model.items[4], page.model.columns[1]) == "open")
	finish(done_reply("u1", "undo-deny", "d1"))
	check("its Undo is gone with it, and Kit checks again", page.undo == nil and sent("scan"))
	finish(open_scan(false, false))

	deny("d2")
	cell(4)
	finish({ version = 1, id = "d2", phase = "done", refused = "Changed on disk: /x", code = "undo-refused" })
	check("a changed disk plans the gesture instead, with no word of it", sent("plan") and inputs.request.op == "allow"
		and page.write.error == nil and page.recover_id ~= "d2" and table.find(requests[1].argv, "--direct=" .. tostring(page.recover_id)) ~= nil
		and page.undo.id == "d2")
	finish({ version = 1, refused = "stop" })
	check("Kit scans the disk that changed once the plan ends", #requests == 1 and sent("scan"))
	finish(open_scan(true, false))
	Kit.act(page, "kit-w-close")

	-- A change that runs: a click on the last change's cell waits, then plans as a new change against the newer one.
	cell(3)
	finish(deny_reply("d3", "rule:review"))
	check("the other deny applies", sent("apply"))
	cell(4)
	check("a click during Apply waits", #requests == 1 and page.cell_queue[1].column == "alpha" and page.cell_queue[1].key == page.model.items[4].key)
	finish(done_reply("d3"))
	finish(open_scan(true, true))
	check("then plans its own target, not the older change's Undo", sent("plan") and inputs.request.op == "allow"
		and inputs.request.path == page.model.items[4].path and page.undo.id == "d3")
	finish({ version = 1, refused = "stop" })
	Kit.act(page, "kit-w-close")

	cell(3)
	check("the inverse of the newer change runs its Undo", sent("undo") and table.find(requests[1].argv, "d3"))
	cell(4)
	check("a click while that Undo runs waits", #requests == 1 and page.cell_queue ~= nil)
	finish(done_reply("u3", "undo-deny", "d3"))
	finish(open_scan(true, false))
	check("and then acts on its own cell", sent("plan") and inputs.request.path == page.model.items[4].path)
	finish({ version = 1, refused = "stop" })
	Kit.act(page, "kit-w-close")

	local function reopen()
		while requests[1] do finish(open_scan(false, false)) end
		Kit.act(page, "kit-refresh")
		finish(open_scan(false, false))
	end
	-- Another window undid the change: the gesture plans, and the stale Undo goes.
	reopen()
	deny("d5")
	cell(4)
	finish({ version = 1, id = "d5", phase = "undone", refused = "Operation d5 is not ready for Undo", code = "undo-refused" })
	check("an Undo already run elsewhere leaves no Undo and plans the gesture", page.undo == nil and sent("plan") and inputs.request.op == "allow")
	finish({ version = 1, refused = "stop" })
	Kit.act(page, "kit-w-close")

	-- A set-aside's Undo stays while the inverse gesture it replaces fails.
	reopen()
	deny("d6")
	require("../lib/kit_write").local_change(page, "Dismiss annotation", {})
	cell(4)
	finish({ version = 1, id = "d6", refused = "Another command holds the journal", retryable = true })
	check("a failed inverse keeps the set-aside's Undo", page.local_undo and page.local_undo.what == "Dismiss annotation")
	page.local_undo = nil

	-- "Lift for every sphere using L" is not the last deny turned back: it drafts.
	reopen()
	deny("d6")
	page.write.form = { kind = "cell", item = page.model.items[4].key, column = "alpha", tone = "deny", list = "Off in alpha",
		spheres = {}, buffers = {}, errors = {}, order = {}, original = {}, values = {}, presence = {}, conditions = {},
		original_conditions = {}, lists = {} }
	Kit.act(page, "kit-w-lift")
	check("the lift for every sphere after a deny plans that lift and runs no Undo", sent("plan")
		and inputs.request.op == "lift" and inputs.request.list == "Off in alpha")
	finish({ version = 1, refused = "stop" })
	Kit.act(page, "kit-w-close")

	-- A list named in New list or Other list is no cell to turn back.
	reopen()
	deny("d7")
	page.write.form = { kind = "cell", item = page.model.items[4].key, column = "alpha", spheres = {}, buffers = {}, errors = {},
		order = {}, original = {}, values = {}, presence = {}, conditions = {}, original_conditions = {}, lists = {} }
	Kit.act(page, "kit-w-other-list", "Night shift")
	check("Other list after a cell change plans its list", sent("plan") and inputs.request.op == "other-list" and page.undo.id == "d7")
	finish({ version = 1, refused = "stop" })
	Kit.act(page, "kit-w-close")

	Kit.act(page, "kit-display")
	Kit.act(page, "kit-w-history")
	check("Recent changes opens from Kit display", sent("history") and page.history ~= nil)
	finish({ version = 1, entries = {} })
	Kit.act(page, "kit-w-history-close")

	-- Recent changes: the journal's list, each with Undo or why not.
	reopen()
	deny("d4")
	Kit.act(page, "kit-w-history")
	check("History asks the journal", sent("history"))
	local function entry(id, op, name, more)
		local row = { id = id, op = op, request = { op = op }, draft = { op = op, selection = { { name = name } } } }
		for key, value in more or {} do row[key] = value end
		return row
	end
	local denied = entry("d4", "deny", "annotation")
	denied.draft.reach = { item = "skill:annotation", spheres = { { sphere = "alpha", before = { open = true }, after = { open = false } } } }
	finish({ version = 1, entries = { denied, entry("old", "edit", "review", { blocked = "later", by = denied }),
		entry("on", "edit", "review", { request = { op = "edit", verb = "Turn on" }, blocked = "access" }) } })
	local sheet = View.sheet(page)
	local function find(node, ok)
		if type(node) ~= "table" then return nil end
		if node.p and ok(node.p) then return node end
		for _, child in node.c or {} do
			local found = find(child, ok)
			if found then return found end
		end
		return nil
	end
	check("each row words its change as its foot line did, and a blocked one why",
		find(sheet, function(p) return p.text == "Changed again by Deny annotation in alpha" end)
		and find(sheet, function(p) return p.text == "Turn on review" end) and find(sheet, function(p) return p.text == "No write access" end)
		and find(sheet, function(p) return p.actions and p.actions.click == "kit-w-history-undo=d4" end)
		and not find(sheet, function(p) return p.actions and p.actions.click == "kit-w-history-undo=old" end))
	Kit.key(page, { name = "escape" })
	check("esc closes the list and undoes nothing", page.history == nil and #requests == 0 and page.undo.id == "d4")
	Kit.act(page, "kit-w-history")
	finish({ version = 1, entries = { entry("half", "edit", "x", { recover = "undo" }),
		entry("away", "edit", "review", { recover = "apply", blocked = "managed", host = "elsewhere" }) } })
	sheet = View.sheet(page)
	check("a stopped Undo says so, and a managed row gives one reason",
		find(sheet, function(p) return p.text == "Undo stopped before it finished" end)
		and find(sheet, function(p) return p.text == "Managed on elsewhere" end)
		and not find(sheet, function(p) return p.text == "Stopped before it finished" end))
	page.write.picked = { x = true }
	Kit.act(page, "kit-w-history-recover", "half")
	check("Recover waits for the open draft", #requests == 0
		and page.history.error == "Finish or discard the draft and clear the picks before you recover that change")
	page.write.picked = {}
	Kit.key(page, { name = "escape" })
	Kit.act(page, "kit-w-history")
	finish({ version = 1, entries = { entry("new", "edit", "x"), denied } })
	Kit.act(page, "kit-w-history-undo", "d4")
	check("an older row undoes its own change", sent("undo") and table.find(requests[1].argv, "d4") and not table.find(requests[1].argv, "--if-exact"))
	finish({ version = 1, id = "d4", phase = "done", refused = "Changed again by edit · x", code = "undo-refused" })
	check("a refusal before any write leaves nothing to recover and reads the list again", page.recover_id == nil
		and page.history.error == "Changed again by edit · x" and sent("history"))
	finish({ version = 1, entries = {} })
	finish(open_scan(true, false))

	-- A sheet drawn during a write takes the page: the click that waited behind the write goes.
	for _, sheet in { "Recent changes", "the keys sheet" } do
		reopen()
		cell(3)
		finish(deny_reply("q", "rule:review"))
		cell(4)
		check("a click waits while the write runs", page.cell_queue ~= nil)
		page.fields = { item = page.model.items[4].key, unsaved = { "description" }, always_queued = true }
		if sheet == "the keys sheet" then page.keys = true else Kit.act(page, "kit-w-history") end
		View.sheet(page)
		check(sheet .. " drops it, and the field saves that wait",
			page.cell_queue == nil and page.fields.unsaved == nil and page.fields.always_queued == nil)
		page.fields = nil
		finish(done_reply("q"))
		if sheet == "Recent changes" then finish({ version = 1, entries = {} }) end
		finish(open_scan(true, true))
		check("and no write runs behind " .. sheet, not sent("plan") and not sent("undo"))
		page.keys, page.history = nil, nil
	end
	Kit.leave(page)
end

-- ⏎ in the folder field checks the folder it names.
local function check_folder(page)
	page.project_focus = true
	Kit.key(page, { name = "enter" })
end
Kit.act(after_undo, "kit-row", after_undo.stamp .. ":2")
after_undo.project.text = "/home/alpha/nested"
check_folder(after_undo)
finish({ version = 1, status = "checked", project = "/home/alpha/nested", cells = {} })
Kit.act(after_undo, "kit-w-cell-row", after_undo.stamp .. ":2:1")
Kit.act(after_undo, "kit-w-deny")
check("the approval sends the checked project with the selected item",
	inputs.request.projects[1] == "/home/alpha/nested" and Kit.save(after_undo).write.request.projects[1] == "/home/alpha/nested")
after_undo.wide = true
finish({ version = 1, phase = "planned", id = "checked", effect = "checked-hash" })
Kit.act(after_undo, "kit-w-apply", "checked:checked-hash")
finish({ version = 1, phase = "done", id = "checked", op = "deny" })
finish(pattern_scan())
check("Apply clears the wide project result but keeps the checked path",
	after_undo.project_result == nil and after_undo.project.text == "/home/alpha/nested")
check_folder(after_undo)
finish({ version = 1, status = "checked", project = "/home/alpha/nested", cells = {} })
Kit.act(after_undo, "kit-w-undo", "checked")
check_folder(after_undo)
check("a project check can still be waiting when Undo completes", after_undo.project_pending ~= nil)
finish({ version = 1, phase = "done", id = "checked", op = "deny" })
finish({ version = 1, status = "checked", project = "/home/alpha/nested", cells = {} })
finish(pattern_scan())
check("Undo clears the old result and checks the requested path again against the new rows",
	after_undo.project_result == nil and after_undo.project_pending ~= nil and after_undo.project.text == "/home/alpha/nested"
		and #requests == 1 and requests[1].argv[6] == "discover" and table.find(requests[1].argv, "/home/alpha/nested"))
finish({ version = 1, status = "checked", project = "/home/alpha/nested", cells = {} })
check("the new check completes after Undo", after_undo.project_pending == nil and after_undo.project_result.checked)

local function visible(node, text)
	if not node then return false end
	if node.p.title == text or node.p.text == text or node.p.head == text then return true end
	for _, child in node.c or {} do if visible(child, text) then return true end end
	return false
end

local function by_key(node, key)
	if not node then return nil end
	if node.p and node.p.key == key then return node end
	for _, child in node.c or {} do
		local found = by_key(child, key)
		if found then return found end
	end
	return nil
end

-- A project check offers Deny where omp loads the item, and Allow where the project's own Off list denies it.
local phone = { cols = 48, rows = 45 }
after_undo.wide = false
-- Project controls belong to the spheres that get the item.
local function getting_scan()
	local data = pattern_scan()
	data.columns[1].cells["2"] = { state = "open" }
	return data
end
-- A project check on a different item outlives the write, whichever reply arrives first.
for _, order in { "write", "scan", "check", "failed scan", "manual retry" } do
	local focused
	local page = Kit.init({}, api, nil, { render = function() end, focus = function(id) focused = id end,
		reveal = function() end, save = function() return true end })
	open_page(page)
	local raw = getting_scan()
	raw.columns[1].folders = { "/home/alpha/web", "/home/alpha/other" }
	finish(raw)
	Kit.act(page, "kit-w-cell-row", page.stamp .. ":4:1")
	Kit.act(page, "kit-row", page.stamp .. ":2")
	Kit.act(page, "kit-projects")
	Kit.act(page, "kit-project-pick", "/home/alpha/web")
	check("the reader checks review while Kit changes annotation",
		#requests == 2 and requests[1].argv[6] == "plan" and requests[2].argv[6] == "discover")
	local field = "main.app.body.kit.kit-item.body.ib.cols.rest.projects-box.project-field.project"
	Kit.event(page, { ev = "focus", id = field })
	local refreshed = getting_scan()
	refreshed.columns[2].project = "/home/alpha/web"
	local old = { version = 1, status = "checked", cells = {} }
	local function second(response)
		local first = table.remove(requests, 1)
		finish(response)
		table.insert(requests, 1, first)
	end
	if order == "check" then second(old) end
	finish({ version = 1, id = "other", op = "deny", phase = "done" })
	if order == "scan" then second(refreshed) end
	if order ~= "check" then finish(old) end
	if order == "failed scan" then
		table.remove(requests, 1).done({ status = 1, stderr = "omp failed" })
		check("a failed scan does not check the project against its old sphere",
			#requests == 0 and page.project_result == nil and page.error == "omp failed")
		Kit.act(page, "kit-refresh")
		finish({ version = 1 })
		check("an incomplete scan still leaves the project check waiting", #requests == 0 and page.project_result == nil)
		Kit.act(page, "kit-refresh")
	elseif order == "manual retry" then
		table.remove(requests, 1).done({ status = 1, stderr = "omp failed" })
		Kit.key(page, { name = "enter" })
		check("Enter retries the scan instead of checking the old sphere",
			#requests == 1 and requests[1].argv[6] == "scan" and table.find(requests[1].argv, "--reach"))
		Kit.act(page, "kit-project-pick", "/home/alpha/other")
		check("another folder waits for the same scan", #requests == 1 and page.project.text == "~/alpha/other")
		finish({ version = 1 })
		Kit.event(page, { ev = "action", act = "kit-project-pick=/home/alpha/web" })
		check("a folder click after an incomplete scan retries with the last pick",
			#requests == 1 and requests[1].argv[6] == "scan" and page.project.text == "~/alpha/web")
		table.remove(refreshed.columns, 1)
		refreshed.columns[1].cells["2"] = { state = "open" }
	end
	if order ~= "scan" then finish(refreshed) end
	check("the check follows the folder's new sphere without taking the caret or showing the old answer",
		#requests == 1 and requests[1].argv[6] == "discover" and table.find(requests[1].argv, "beta")
			and table.find(requests[1].argv, "/home/alpha/web") and page.project_result == nil and page.project_focus and focused == field)
	finish({ version = 1, status = "checked", cells = {
		{ kind = "rule", name = "review", path = "/home/alpha/.agents/rules/review.md", state = "open" },
	} })
	check("review shows the fresh check without another press", visible(View.body(page, nil, phone), "Loads in web")
		and page.project_pending == nil and #requests == 0)
	Kit.leave(page)
end
Kit.act(after_undo, "kit-refresh")
finish(getting_scan())
Kit.act(after_undo, "kit-row", after_undo.stamp .. ":2")
Kit.act(after_undo, "kit-projects")
local review = { kind = "rule", name = "review", path = "/home/alpha/.agents/rules/review.md" }
-- A project control carries the scan stamp, the open item and the folder or list it names.
local function project_value(target)
	local W = require("../lib/kit_write")
	return W.project_value(after_undo, W.item(after_undo, after_undo.selected), target)
end
local function project_check(cell, own)
	check_folder(after_undo)
	finish({ version = 1, status = "checked", project = "/home/alpha/nested", cells = { cell }, projectLists = own })
end
project_check({ kind = review.kind, name = review.name, path = review.path, state = "open" })
check("an open project check offers Deny, named for the folder", visible(sheet_or_item(after_undo, phone), "Deny in nested")
	and visible(sheet_or_item(after_undo, phone), "Deny review in ~/alpha/nested"))
after_undo.project.text = "/home/alpha/other"
Kit.act(after_undo, "kit-w-project-off", project_value("/home/alpha/nested"))
check("the change follows the folder field, with no check first",
	not visible(sheet_or_item(after_undo, phone), "Deny in nested") and visible(sheet_or_item(after_undo, phone), "Deny in other")
		and #requests == 0)
api.fs = { exists = function(path) return path == "/home/alpha/nested/." end }
check("a field that names no folder on this host offers no change", not visible(sheet_or_item(after_undo, phone), "Deny in other"))
api.fs = nil
Kit.act(after_undo, "kit-w-project-off", project_value("/home/alpha/other"))
check("Deny for an unchecked folder plans the deny and checks that folder as it plans",
	#requests == 1 and inputs.request.op == "deny" and inputs.request.inProjects[1] == "/home/alpha/other"
		and inputs.request.projects[1] == "/home/alpha/other")
finish({ version = 1, id = "nothing", op = "deny", effect = "n", phase = "planned", surprises = {}, changes = {},
	before = { projects = {} }, after = { projects = {} }, warnings = {}, steps = {} })
check("when omp shows no change there, Kit says so at the control and applies nothing",
	#requests == 0 and after_undo.write.request == nil
		and visible(sheet_or_item(after_undo, phone), "omp shows no change for review in ~/alpha/other"))
after_undo.project.text = "/home/alpha/./x/../other/"
-- Beside the matrix a draft keeps the item open.
after_undo.wide = true
Kit.act(after_undo, "kit-w-project-off", project_value("/home/alpha/other"))
check("a folder typed with . and .. plans the folder the planner names", #requests == 1 and inputs.request.inProjects[1] == "/home/alpha/other")
local turned_row = { kind = review.kind, name = review.name, path = review.path, before = "on", after = "Closed by list Off in ~/alpha/other" }
finish({ version = 1, id = "dotted", op = "deny", effect = "d", phase = "planned", surprises = { "Other projects: review" },
	changes = { { project = "/home/alpha/other", items = { turned_row } } },
	before = { projects = {} }, after = { projects = {} }, warnings = {}, steps = {} })
check("omp's change at that folder keeps the plan", after_undo.project_error == nil and after_undo.write.plan and after_undo.write.plan.id == "dotted")
Kit.act(after_undo, "kit-w-clear")
Kit.act(after_undo, "kit-w-project-off", project_value("/home/alpha/other"))
turned_row.before, turned_row.after = "Closed by list Off in ~/alpha/other", "on"
finish({ version = 1, id = "wrong-way", op = "deny", effect = "w", phase = "planned", surprises = {},
	changes = { { project = "/home/alpha/other", items = { turned_row } } },
	before = { projects = {} }, after = { projects = {} }, warnings = {}, steps = {} })
check("an item that turned the other way is no change for Deny", #requests == 0 and after_undo.write.plan == nil
	and after_undo.project_error ~= nil)
after_undo.project_error, after_undo.wide = nil, false
after_undo.project.text = "/home/alpha/nested"
Kit.act(after_undo, "kit-w-project-off", project_value("/home/alpha/other"))
check("a Deny for another folder than the check does nothing", #requests == 0)
Kit.act(after_undo, "kit-w-project-off", project_value("/home/alpha/nested"))
check("Deny denies the item in the checked folder only",
	inputs.request.op == "deny" and inputs.request.inProjects[1] == "/home/alpha/nested" and inputs.request.spheres == nil
		and inputs.request.list == nil and inputs.request.projects[1] == "/home/alpha/nested")
check("while Kit plans it, the pressed control breathes and takes no tap",
	string.find(by_key(by_key(sheet_or_item(after_undo, phone), "project-change"), "project").p.class or "", "is-flying", 1, true) ~= nil)
finish({ version = 1, refused = "stop" })
Kit.act(after_undo, "kit-w-clear")
project_check({ kind = review.kind, name = review.name, path = review.path, state = "closed", list = "Off in ~/alpha/nested", reason = "Closed by list Off in ~/alpha/nested" },
	{ "Off in ~/alpha/nested" })
local own_sheet = sheet_or_item(after_undo, phone)
check("a project's own Off list offers Allow and says where the deny holds", visible(own_sheet, "Allow in nested")
	and visible(own_sheet, "Off in ~/alpha/nested and its subfolders. The project's entry in the spheres file sets this."))
Kit.act(after_undo, "kit-w-project-on", project_value("/home/alpha/nested"))
check("Allow lifts the project's own list",
	inputs.request.op == "lift" and inputs.request.inProjects[1] == "/home/alpha/nested" and inputs.request.list == "Off in ~/alpha/nested")
finish({ version = 1, refused = "stop" })
Kit.act(after_undo, "kit-w-clear")
project_check({ kind = review.kind, name = review.name, path = review.path, state = "closed", list = "Off in ~/alpha", reason = "Closed by list Off in ~/alpha" })
local sheet = sheet_or_item(after_undo, phone)
check("a deny from a list the project does not own alone offers no project change",
	not visible(sheet, "Allow in nested") and not visible(sheet, "Deny in nested")
	and visible(sheet, "~/alpha/nested: List Off in ~/alpha denies every attached item of this kind with the name review."))

-- The scan names each project entry that denies the item (Who gets it) and the folders to check.
local entries = getting_scan()
entries.projectEntries = { { project = "/home/alpha/nested", list = "Off in ~/alpha/nested" }, { project = "/home/alpha/shared", list = "Team" } }
entries.items[2].projectDeny, entries.items[2].projectLift, entries.items[2].projectDenyMore = { 1, 2 }, { 1 }, 3
local Write = require("../lib/kit_write")
entries.columns[1].folders = { "/home/alpha/nested", "/home/alpha/other", "/home/alpha/web" }
Kit.act(after_undo, "kit-refresh")
finish(entries)
local who = sheet_or_item(after_undo, phone)
check("Who gets it lists each project entry, and offers Allow only for the entry's own list",
	visible(who, "Off in ~/alpha/nested") and visible(who, "Allow review in ~/alpha/nested")
	and visible(who, "Off in ~/alpha/shared · list Team") and not visible(who, "Allow review in ~/alpha/shared"))
check("a check at the folder of an entry the scan found offers Allow once, in Who gets it", not visible(who, "Allow in nested"))
check("Who gets it counts the entries past those the scan names", visible(who, "Off in 3 more projects"))
Kit.act(after_undo, "kit-w-project-lift", project_value(Write.project_lift_value(entries.projectEntries[1])))
check("Allow in Who gets it lifts that entry's list without a check",
	inputs.request.op == "lift" and inputs.request.inProjects[1] == "/home/alpha/nested" and inputs.request.list == "Off in ~/alpha/nested")
finish({ version = 1, refused = "stop" })
Kit.act(after_undo, "kit-w-clear")
Kit.act(after_undo, "kit-w-project-lift", project_value(Write.project_lift_value(entries.projectEntries[2])))
check("an entry Kit cannot lift for one project gets no lift", #requests == 0)
-- The same list at the checked folder: the check's Allow stays, as Who gets it shows its own.
project_check({ kind = review.kind, name = review.name, path = review.path, state = "closed", list = "Off in ~/alpha/nested 2", reason = "Closed" },
	{ "Off in ~/alpha/nested 2" })
check("a check whose own list differs from the scan's keeps its Allow", visible(sheet_or_item(after_undo, phone), "Allow in nested"))
check("the folder field offers the folders in the projects folder, the named one pressed",
	visible(who, "Check ~/alpha/web") and by_key(who, "p1").p.attrs["aria-pressed"] == "true"
		and by_key(who, "p2").p.attrs["aria-pressed"] == "false")
after_undo.project.text = "~/alpha/WE"
check("a name typed after the last / narrows the folders", visible(sheet_or_item(after_undo, phone), "Check ~/alpha/web")
	and not visible(sheet_or_item(after_undo, phone), "Check ~/alpha/other"))
Kit.act(after_undo, "kit-project-pick", "/home/alpha/missing")
check("a folder the scan does not offer is not picked", after_undo.project_pending == nil and after_undo.project.text == "~/alpha/WE")
Kit.act(after_undo, "kit-project-pick", "/home/alpha/web")
check("picking a folder names it in the field and checks it with omp",
	after_undo.project.text == "~/alpha/web" and after_undo.project_pending ~= nil)
finish({ version = 1, status = "checked", project = "/home/alpha/web", cells = { { kind = review.kind, name = review.name, path = review.path, state = "open" } } })
check("the picked folder's check offers Deny there", visible(sheet_or_item(after_undo, phone), "Deny in web"))
Kit.act(after_undo, "kit-close")

local adopted = Kit.init({}, api, { undo = { id = "adopted", op = "adopt-bundle" } }, { render = function() end, focus = function() end, reveal = function() end })
open_page(adopted)
local adoption_scan = scan(10)
adoption_scan.closedAdoptions = { "adopted" }
finish(adoption_scan)
check("Done on another page closes the matching adoption's Undo", Kit.save(adopted).undo == nil)
Kit.leave(adopted)

local tick, opened
local owner_api, owner_pane = table.clone(api), {}
owner_api.timer = function(_, callback) tick = callback end
local owner_page = Kit.init(owner_pane, owner_api, nil, {
	render = function() end, focus = function() end, open = function(file) opened = file end, reveal = function() end,
})
local template = "/home/dotfiles/alpha/dot_agents/rules/review.md.tmpl"
local package_a, package_b = "/home/stow/A/review.md", "/home/stow/B/review.md"
local function owner_scan(fingerprint, stamp, owner, light)
	local data = scan(20)
	data.fingerprint, data.ownerSources = fingerprint, { [template] = stamp }
	data.items[2].owner = owner
	data.items[3].owner, data.items[3].resolvedPath = { kind = "stow", source = package_a }, package_a
	data.ownerSources[package_a] = "package A"
	if light then data.omp = nil end
	return data
end
local checked = { kind = "chezmoi", source = template, reason = "chezmoi template", writable = false }
local unchecked = { kind = "git", writable = true }
local cx = { cols = 48, rows = 45 }
open_page(owner_page)
finish(owner_scan("initial", "original", checked))
Kit.act(owner_page, "kit-row", owner_page.stamp .. ":2")
tick()
check("the timer sends the last checked source stamps to the light scan",
	requests[1].argv[7] == "--refresh" and requests[1].argv[#requests[1].argv] == "--owner-sources" and inputs.request[template] == "original")
local unrelated = owner_scan("unrelated", "original", unchecked, true)
unrelated.items[4].mtime = 21
finish(unrelated)
local sheet = sheet_or_item(owner_page, cx)
Kit.act(owner_page, "kit-source", owner_page.stamp .. ":2")
check("an unrelated edit keeps the template warning and Open source",
	visible(sheet, "chezmoi template") and visible(sheet, "Open source") and opened == template and owner_page.model.items[4].mtime == 21)
check("the timer's change starts the omp check", requests[1].argv[7] == "--reach")
finish(owner_scan("unrelated", "original", checked))
tick()
finish(owner_scan("unrelated", "new source", unchecked, true))
sheet = sheet_or_item(owner_page, cx)
opened = nil
Kit.act(owner_page, "kit-source", owner_page.stamp .. ":2")
check("a source-only change marks the old owner stale and closes its source action",
	visible(sheet, "chezmoi template") and visible(sheet, "Source changed") and visible(sheet, "Check source")
		and not visible(sheet, "Open source") and not opened)
check("a changed owner source starts the omp check", requests[1].argv[7] == "--reach")
local failed = owner_scan("unrelated", "new source", unchecked)
failed.ownerSources[template] = nil
failed.notices = { { ownerCheckFailed = true, message = "Cannot check owners." } }
finish(failed)
sheet = sheet_or_item(owner_page, cx)
check("a failed owner check keeps the warning and Check source action",
	visible(sheet, "chezmoi template") and visible(sheet, "Check source") and not visible(sheet, "Open in editor"))
Kit.act(owner_page, "kit-refresh")
check("Check source runs a full scan from the compact item sheet", requests[1].argv[7] == "--reach")
finish(owner_scan("unrelated", "new source", checked))
sheet = sheet_or_item(owner_page, cx)
check("a full check refreshes the owner and restores Open source", visible(sheet, "Open source") and not visible(sheet, "Source changed"))
Kit.act(owner_page, "kit-close")
Kit.act(owner_page, "kit-row", owner_page.stamp .. ":3")
local retargeted = owner_scan("retargeted", "new source", unchecked, true)
retargeted.items[3].owner, retargeted.items[3].resolvedPath = { kind = "stow", source = package_b }, package_b
retargeted.ownerSources[package_b] = "package B"
tick()
finish(retargeted)
Kit.act(owner_page, "kit-source", owner_page.stamp .. ":3")
check("Open source follows a retargeted Stow link", opened == package_b)
local retargeted_check = owner_scan("retargeted", "new source", checked)
retargeted_check.items[3].owner, retargeted_check.items[3].resolvedPath = { kind = "stow", source = package_b }, package_b
retargeted_check.ownerSources[package_b], retargeted_check.ownerSources[package_a] = "package B", nil
finish(retargeted_check)
tick()
check("the timer keeps only current source paths", inputs.request[package_b] == "package B" and inputs.request[package_a] == nil)
finish({ unchanged = true })
Kit.act(owner_page, "kit-close")
Kit.act(owner_page, "kit-row", owner_page.stamp .. ":2")
Kit.act(owner_page, "kit-refresh")
finish(failed)
sheet = sheet_or_item(owner_page, cx)
check("a failed full check marks an owner stale before the timer runs",
	visible(sheet, "chezmoi template") and visible(sheet, "Check source") and not visible(sheet, "Open source"))
Kit.act(owner_page, "kit-close")
Kit.act(owner_page, "kit-row", owner_page.stamp .. ":1")
local permissions = owner_scan("unmanaged", "new source", checked)
permissions.items[1].owner = { kind = "unmanaged", writable = false }
Kit.act(owner_page, "kit-refresh")
finish(permissions)
check("an unmanaged source says that the first change asks", visible(sheet_or_item(owner_page, cx), "Kit asks before its first change here"))
local granted = owner_scan("consented", "new source", unchecked, true)
granted.items[1].owner = { kind = "consented", writable = true }
tick()
finish(granted)
check("the timer uses current consent instead of the first-change note",
	not visible(sheet_or_item(owner_page, cx), "Kit asks before its first change here"))
local granted_check = owner_scan("consented", "new source", checked)
granted_check.items[1].owner = { kind = "consented", writable = true }
finish(granted_check)
Kit.act(owner_page, "kit-close")
Kit.act(owner_page, "kit-row", owner_page.stamp .. ":2")
local managed_consent = owner_scan("managed-consent", "new source", { kind = "consented", writable = true }, true)
tick()
finish(managed_consent)
sheet = sheet_or_item(owner_page, cx)
check("a new grant hides the first-change note without hiding the checked template warning",
	visible(sheet, "chezmoi template") and visible(sheet, "Open source") and not visible(sheet, "Kit asks before its first change here"))
finish(owner_scan("managed-consent", "new source", checked))
local reached = owner_scan("context-1", "new source", checked)
reached.reach = "same"
Kit.act(owner_page, "kit-refresh")
finish(reached)
tick()
local context_only = owner_scan("context-2", "new source", checked, true)
context_only.reach = "same"
finish(context_only)
check("a change of the start context alone starts no check", #requests == 0 and not owner_page.model.columns[1].stale)
tick()
owner_page.write_busy = true
local moved = owner_scan("context-3", "new source", checked, true)
moved.reach = "other"
finish(moved)
check("a write in flight holds the check back", #requests == 0 and owner_page.held_check)
owner_page.write_cli("plan", {}, nil, function() owner_page.write_busy = nil end)
finish({ version = 1 })
check("the held check starts when the write ends", #requests == 1 and requests[1].argv[7] == "--reach")
local held_end = owner_scan("context-3", "new source", checked)
held_end.reach = "other"
finish(held_end)
tick()
local again = owner_scan("context-4", "new source", checked, true)
again.reach = "changed-again"
finish(again)
table.remove(requests, 1).done({ status = 1, stderr = "omp failed" })
tick()
local context_after_failure = owner_scan("context-5", "new source", checked, true)
context_after_failure.reach = "changed-again"
finish(context_after_failure)
check("after a failed check a context change keeps the error and the unknown change, and starts no check",
	#requests == 0 and owner_page.error and owner_page.model.columns[1].stale
	and owner_page.fingerprint == "context-5")
Kit.leave(Kit.get(owner_pane))

-- The review is two lists, a cell is a control, and a sheet of choices takes keys.
do
	table.clear(requests)
	table.clear(timers)
	local opened, choice_path
	local function page_with(data, saved_state)
		local st = Kit.init({}, api, saved_state, { render = function() end, focus = function() end,
			reveal = function(path) choice_path = path end, open = function(path) opened = path end })
		open_page(st)
		finish(data)
		drain_secrets()
		Kit.progress(st)
		return st
	end
	local data = scan(4242)
	data.columns[1].cells["4"] = { state = "open", tokens = 77 }
	table.insert(data.items, { name = "sentry", kind = "mcp", path = "/home/alpha/.agents/mcp.json", bundle = "/home/alpha/.agents", disabled = true, mtime = 5 })
	table.insert(data.items, { name = "datadog", kind = "mcp", path = "/home/alpha/.agents/mcp.json", bundle = "/home/alpha/.agents", disabled = true, mtime = 5 })
	data.notices = { { path = "/home/alpha/.agents/skills/broken/SKILL.md", message = "Cannot read frontmatter" } }
	table.insert(data.bundles, { kind = "sphere", path = "/home/gamma/.agents", exists = false })
	table.insert(data.bundles, { kind = "sphere", path = "/home/delta/.agents", exists = true })
	do
		-- One Unknown for every sphere, for one reason, is one line with the reason; a Shelf row's cells have no words.
		local function unknown_page(reason)
			local raw = scan(4243)
			raw.columns[2] = { name = "beta", project = "/home/beta", checked = true, cells = { ["5"] = { state = "unknown", reason = reason } } }
			table.insert(raw.bundles, { kind = "shelf", path = "/shelf" })
			table.insert(raw.items, { name = "parked", kind = "skill", path = "/shelf/skills/parked/SKILL.md", bundle = "/shelf" })
			return View.body(page_with(raw), nil, { cols = 160, rows = 45 })
		end
		local body = unknown_page("Executable provider did not run")
		local cells = by_key(by_key(body, "r5"), "cells")
		check("a row that every sphere leaves Unknown for one reason says it once, with the reason",
			by_key(cells, "span") and visible(cells, "Unknown · Executable provider did not run") and not visible(cells, "Unknown"))
		local shelf = by_key(by_key(body, "r6"), "cells")
		check("a Shelf row leaves the words to its heading", shelf and #shelf.c > 0 and not visible(shelf, "On the Shelf"))
		cells = by_key(by_key(unknown_page("Another reason"), "r5"), "cells")
		check("Unknown for different reasons keeps a word in each cell", not by_key(cells, "span") and visible(cells, "Unknown"))
	end
	local page = page_with(data)
	local labels = {}
	for _, group in page.groups do labels[group.source.label] = true end
	check("a bundle with no folder has no group, and a new empty bundle has one", labels.delta and not labels.gamma)
	check("each fault is one row of its list: two servers off in their file and one scan notice",
		page.new == 1 and page.faults == 3 and #page.model.orphans == 1)
	do
		-- A sheet that must be chosen from does not name esc, which it ignores.
		local Keys, Write = require("../lib/kit_keys"), require("../lib/kit_write")
		local words = function(focus) local out = {}; for _, h in Keys.hints(focus) do table.insert(out, h.p.key or "") end; return table.concat(out, " ") end
		check("a sheet names esc, one that must be chosen from does not", string.find(words("sheet"), "Close", 1, true) ~= nil and string.find(words("choose"), "Close", 1, true) == nil)
		check("a recovery must be chosen, an error need not", Write.must_choose({ recovery = {} }) and not Write.must_choose({}))
	end
	Kit.act(page, "kit-review", "fault")
	Kit.progress(page)
	check("the faults list holds only faults", #page.visible == 2 and page.visible[1].name == "sentry")
	local wide, phone = { cols = 160, rows = 45 }, { cols = 48, rows = 45 }
	verify_children(View.body(page, nil, wide))
	check("the faults list names the file Kit cannot read", visible(View.body(page, nil, wide), "Cannot read frontmatter"))
	verify_children(View.body(page, nil, phone))
	Kit.act(page, "kit-notice-open", (page.stamp - 1) .. ":1")
	check("a notice line from an old scan opens nothing", opened == nil)
	Kit.act(page, "kit-notice-open", page.stamp .. ":1")
	check("that file opens from its line", opened == "/home/alpha/.agents/skills/broken/SKILL.md")
	Kit.act(page, "kit-find")
	Kit.key(page, { name = "b", text = "broken" })
	check("Find keeps a notice whose path matches", visible(View.body(page, nil, wide), "Cannot read frontmatter"))
	Kit.progress(page)
	check("the phone's review head counts a matching scan notice",
		visible(by_key(View.body(page, nil, phone), "review-head"), "Faults · 1 of 3"))
	Kit.key(page, { name = "z", text = "zzz" })
	check("Find hides a notice that does not match", not visible(View.body(page, nil, wide), "Cannot read frontmatter"))
	Kit.act(page, "kit-find-clear")
	Kit.act(page, "kit-find-close")
	Kit.progress(page)
	Kit.act(page, "kit-seen", page.stamp .. ":6")
	Kit.progress(page)
	check("Dismiss clears one server and keeps the other server of the same file",
		page.faults == 2 and #page.visible == 1 and page.visible[1].name == "datadog")
	Kit.act(page, "kit-review", "new")
	Kit.progress(page)
	check("the learned list holds only new or changed learned skills",
		page.review == "new" and #page.visible == 1 and page.visible[1].name == "annotation")
	local review_body = View.body(page, nil, wide)
	verify_children(review_body)
	local verbs = by_key(by_key(review_body, "review-4"), "acts").c
	check("Delete follows Keep in Learned in the review", verbs[#verbs - 1].p.title == "Keep in Learned"
		and verbs[#verbs].p.actions.click == "kit-w-row-delete=" .. page.stamp .. ":4")
	Kit.act(page, "kit-w-pick", page.stamp .. ":4")
	local pick_bar = View.footer(page)[1]
	check("a learned pick offers Move without repeating the row or offering a second move",
		visible(pick_bar, "Move to…") and not visible(pick_bar, "1 picked · annotation")
			and not visible(View.body(page, nil, phone), "Move to…"))
	Kit.act(page, "kit-find")
	Kit.key(page, { name = "x", text = "missing" })
	Kit.progress(page)
	check("Find warns when a pick is no longer visible", visible(View.footer(page)[1], "1 not shown"))
	Kit.act(page, "kit-find-clear")
	Kit.act(page, "kit-find-close")
	Kit.progress(page)
	check("the warning goes away when the pick is visible", not visible(View.footer(page)[1], "1 not shown"))
	Kit.act(page, "kit-w-clear")
	Kit.key(page, { name = "escape" })
	check("Escape leaves the review", page.review == nil)
	do
		local raw = scan(4343)
		for i, name in { "second", "third" } do
			table.insert(raw.items, { name = name, kind = "skill", path = "/learned/" .. name .. "/SKILL.md", bundle = "/learned", mtime = 50 + i })
		end
		raw.notices = { { kind = "learned-skill", path = "/learned/third/SKILL.md", sphere = "alpha", skill = "third",
			message = "Learned in projects in alpha", action = { label = "Review move" } } }
		local many = page_with(raw)
		local at, last = {}, #many.model.items
		for i, item in many.model.items do at[item.name] = many.stamp .. ":" .. i end
		Kit.act(many, "kit-review", "new")
		Kit.progress(many)
		local function row_of(name) return by_key(View.body(many, nil, phone), "r" .. at[name]:match("%d+$")) end
		local function controls(name)
			local out = {}
			for _, node in by_key(row_of(name), "verbs").c do table.insert(out, node.c[1].p.text .. " " .. (node.p.actions and node.p.actions.click or "off")) end
			return table.concat(out, ", ")
		end
		local function foot(act) return any_node({ c = View.footer(many) }, function(p) return p.actions and p.actions.click == act end) end
		local count = many.new
		check("a phone's row of a new skill holds Move and Keep",
			controls("second") == "Move… kit-w-row-move=" .. at.second .. ", Keep kit-seen=" .. at.second)
		check("a suggestion takes the place of Move in the row",
			controls("third") == "To alpha kit-proactive=" .. many.stamp .. ":1, Keep kit-seen=" .. at.third)
		local hold = by_key(row_of("third"), "n").p.actions.hold
		check("the row's hold menu keeps Move to…, Select and Delete", hold[#hold - 2].label == "Move to…"
			and hold[#hold - 1].id == "kit-chip-select=" .. at.third and hold[#hold].label == "Delete")
		check("Select starts from the sphere's row", foot("kit-chip-select"))
		Kit.act(many, "kit-chip-select")
		local cover = by_key(row_of("second"), "cover")
		check("Select makes each row a pick and takes its verbs away", cover and cover.p.actions.click == "kit-chip-pick=" .. at.second
			and not by_key(row_of("second"), "verbs") and by_key(row_of("second"), "n").p.actions.hold == nil)
		check("Keep is off before the first pick", not any_node({ c = View.footer(many) }, function(p)
			return p.actions and (p.actions.click or ""):find("kit-seen-picks", 1, true) ~= nil end))
		Kit.act(many, "kit-chip-pick", at.second)
		Kit.act(many, "kit-chip-pick", at.third)
		local token = many.stamp .. ":" .. (last - 1) .. "," .. last
		check("the bar has Move, Keep and Delete for the picks", foot("kit-w-picks-move")
			and foot("kit-seen-picks=" .. token) and foot("kit-w-picks-delete=" .. token))
		Kit.act(many, "kit-seen-picks", (many.stamp - 1) .. ":" .. (last - 1) .. "," .. last)
		Kit.progress(many)
		check("Keep from an old scan keeps nothing", many.new == count and #many.write.picked == 2)
		Kit.act(many, "kit-seen-picks", token)
		Kit.progress(many)
		check("Keep takes every pick out of the review and ends Select", many.new == count - 2 and not many.write.picked and not many.selecting
			and many.local_undo.what == "Keep 2 skills in Learned")
		Kit.act(many, "kit-undo-local")
		Kit.progress(many)
		check("one Undo brings every kept skill back", many.new == count and #many.visible == count)
		many.model.managed_on = "other-host"
		check("a host that does not manage the Kit still offers Keep in the row", controls("second") == "Keep kit-seen=" .. at.second)
		check("its foot has no bar before a set-aside", by_key({ c = View.footer(many) }, "kbar") == nil)
		Kit.act(many, "kit-seen", at.second)
		Kit.progress(many)
		many.undo_folded = true
		check("Keep on that host shows its Undo, and no Recent changes, which that host cannot open", many.new == count - 1
			and foot("kit-undo-local") and not foot("kit-w-history") and visible(by_key({ c = View.footer(many) }, "kbar"), "Keep second in Learned"))
		Kit.key(many, { name = "u" })
		Kit.progress(many)
		check("u takes that Keep back", many.new == count and not foot("kit-undo-local"))
		many.model.managed_on = nil
	end
	do
		local raw = scan(4344)
		local dir = "/home/alpha/.agents"
		local base = #raw.items
		for _, item in {
			{ name = "off-one", kind = "skill", disabled = true, mtime = 5 }, { name = "off-two", kind = "skill", disabled = true, mtime = 6 },
			{ name = "lost-one", kind = "skill", mtime = 7 }, { name = "deploy", kind = "rule", mtime = 8 },
			{ name = "fixed", kind = "skill", disabled = true, mtime = 9, owner = { kind = "package" } },
		} do
			item.path, item.bundle = dir .. "/" .. item.name .. "/SKILL.md", dir
			table.insert(raw.items, item)
		end
		raw.columns[1].cells[tostring(base + 3)] = { state = "closed", reason = "Shadowed by /review/skills/lost-one/SKILL.md" }
		raw.columns[1].cells[tostring(base + 4)] = { state = "open" }
		raw.notices = { { kind = "rule-secret", path = dir .. "/deploy/SKILL.md", line = 17, action = { label = "Review rule" } } }
		local many = page_with(raw)
		local at = {}
		for i, item in many.model.items do at[item.name] = many.stamp .. ":" .. i end
		Kit.act(many, "kit-review", "fault")
		Kit.progress(many)
		local function row_of(name) return by_key(View.body(many, nil, phone), "r" .. at[name]:match("%d+$")) end
		local function says(name)
			local line = by_key(row_of(name), "reason").c
			local out = { line[1].p.text .. " · " .. line[2].p.text }
			for _, node in by_key(row_of(name), "verbs").c do table.insert(out, node.c[1].p.text .. " " .. (node.p.actions and node.p.actions.click or "off")) end
			return table.concat(out, ", ")
		end
		local function foot(act) return any_node({ c = View.footer(many) }, function(p) return p.actions and p.actions.click == act end) end
		local label = many.model.items[base + 1].group.label
		local count = many.faults
		check("a phone's row of an item off in its file says so, with Turn on and Dismiss",
			says("off-one") == "Off in its file · " .. label .. ", Turn on kit-w-row-on=" .. at["off-one"] .. ", Dismiss kit-seen=" .. at["off-one"])
		check("a Lost row names what took the name, with Rename", says("lost-one"):find("^Name taken by /review/skills/lost%-one/SKILL%.md · ") ~= nil
			and says("lost-one"):find("Rename kit-w-row-rename=" .. at["lost-one"] .. ", Dismiss", 1, true) ~= nil)
		do
			local loser = { kind = "skill", name = "x", path = "/a/x" }
			local winner = { kind = "skill", name = "x", path = "/b/x", group = { label = "review" } }
			local model = { home = "/home/u", by_name = { ["skill\0x"] = { loser, winner } } }
			check("a Lost reason names the winner's bundle, or a file that Kit does not list",
				Model.lost_to(model, loser, "Shadowed by /b/x") == "Name taken by review"
				and Model.lost_to(model, loser, "Shadowed by /home/u/c/x") == "Name taken by ~/c/x"
				and Model.lost_to(model, loser, "Another cause") == "Another cause")
		end
		check("a possible secret's row opens its line and has no Dismiss",
			says("deploy") == "Possible secret · Line 17 · " .. label .. ", Open line kit-proactive-line=" .. many.stamp .. ":1")
		local hold = by_key(row_of("deploy"), "n").p.actions.hold
		check("the secret's hold menu starts with Not a secret and ends with Delete", hold[1].label == "Not a secret" and hold[#hold].label == "Delete")
		check("the phone leaves out the line of the notice that its row has",
			(by_key(View.body(many, nil, phone), "proactive-1").p.class or ""):find("kit-ch-dk", 1, true) ~= nil)
		Kit.act(many, "kit-chip-select")
		for _, name in { "off-one", "off-two", "deploy", "fixed" } do Kit.act(many, by_key(row_of(name), "cover").p.actions.click:match("^[^=]+"), at[name]) end
		check("an item that cannot move shows its pick", (by_key(row_of("fixed"), "pick").p.class or ""):find("is-on", 1, true) ~= nil)
		local token = many.stamp .. ":" .. (base + 1) .. "," .. (base + 2) .. "," .. (base + 5)
		check("Dismiss takes the picks that Kit can dismiss, also one that cannot move", foot("kit-seen-picks=" .. token) and foot("kit-w-picks-move"))
		Kit.act(many, "kit-seen-picks", token)
		Kit.progress(many)
		check("Dismiss clears them together and keeps the secret", many.faults == count - 3 and by_key(View.body(many, nil, phone), "r" .. (base + 4)) ~= nil
			and not many.selecting and many.local_undo.what == "Dismiss 3 faults")
		Kit.act(many, "kit-undo-local")
		Kit.progress(many)
		check("one Undo brings every dismissed fault back", many.faults == count)

		-- A batch is one write: a write that fails leaves no part of it, and no Undo is lost.
		local LEFT = "kit_faults_left_v1"
		local set, writes, fails = api.kv.set, 0, nil
		api.kv.set = function(key, value)
			if key == LEFT then
				writes += 1
				if fails and fails(writes) then error("disk full") end
			end
			set(key, value)
		end
		local function copy(value) local out = {}; for k, v in value or {} do out[k] = v end; return out end
		local function choices(records)
			local out = copy(records)
			out["~ids"] = nil
			return out
		end
		local function same(a, b)
			for k, v in a do if b[k] ~= v then return false end end
			for k in b do if a[k] == nil then return false end end
			return true
		end
		local function pick(names)
			Kit.act(many, "kit-chip-clear")
			for _, name in names do Kit.act(many, "kit-chip-pick", at[name]) end
			Kit.progress(many)
		end
		local function dismiss() return pcall(Kit.act, many, "kit-seen-picks", token) end
		pick({ "off-one", "off-two", "fixed" })
		writes, fails = 0, function(n) return n == 2 end
		check("Dismiss of three faults is one write", dismiss() and writes == 1)
		fails = nil
		Kit.act(many, "kit-undo-local")
		Kit.progress(many)
		pick({ "off-one", "off-two", "fixed" })
		local before = copy(kv[LEFT])
		fails = function() return true end
		check("a Dismiss whose write fails dismisses nothing and keeps the picks", not dismiss() and same(copy(kv[LEFT]), before)
			and #many.write.picked == 2 and #many.chip_extra == 1 and many.local_undo == nil)
		fails = nil
		dismiss()
		fails = function() return true end
		local undone = pcall(Kit.act, many, "kit-undo-local")
		check("an Undo whose write fails stays", not undone and many.local_undo ~= nil)
		fails = nil
		Kit.act(many, "kit-undo-local")
		Kit.progress(many)
		check("the next press of that Undo brings all of them back", many.faults == count and many.local_undo == nil and same(choices(kv[LEFT]), choices(before)))

		-- The files are older than every record, and the batch passes the limit by one.
		local full = {}
		for i = 1, 511 do full["old\t" .. i] = 100 + i end
		kv[LEFT], kv[LEFT .. "~w"] = copy(full), { w = "other", n = 2 }
		pick({ "off-one", "off-two" })
		Kit.act(many, "kit-seen-picks", many.stamp .. ":" .. (base + 1) .. "," .. (base + 2))
		local size = 0
		for _ in choices(kv[LEFT]) do size += 1 end
		check("a batch at the limit evicts an older record, never its own", size == 512 and kv[LEFT]["old\t1"] == nil
			and kv[LEFT][Model.seen_key(many.model.items[base + 1])] == 5 and kv[LEFT][Model.seen_key(many.model.items[base + 2])] == 6)
		Kit.act(many, "kit-undo-local")
		check("its Undo puts the evicted record back", same(choices(kv[LEFT]), full))
		kv[LEFT] = nil

		-- An Undo that an earlier version saved, one record inside the other: its second dismissal evicted its first.
		kv[LEFT], kv[LEFT .. "~w"] = { b = 6, old = 200 }, { w = "other", n = 3 }
		many.local_undo = { what = "Dismiss 2 faults", record = { fault = true, key = "b", back = "a", back_stamp = 5,
			before = { fault = true, key = "a", back = "gone", back_stamp = 100 } } }
		Kit.act(many, "kit-undo-local")
		check("an Undo saved by an earlier version still works", same(choices(kv[LEFT]), { gone = 100, old = 200 }))
		kv[LEFT] = nil

		-- Another process's write puts back what the faults' record held before a
		-- Dismiss: the next Dismiss restores that one first. A failed read writes nothing.
		local stamp = LEFT .. "~w"
		kv[LEFT], kv[stamp] = {}, { w = "other", n = 1 }
		local function dismiss_one(name, n)
			pick({ name })
			Kit.act(many, "kit-seen-picks", many.stamp .. ":" .. (base + n))
			Kit.progress(many)
		end
		local old, old_stamp = kv[LEFT], kv[stamp]
		dismiss_one("off-one", 1)
		local first = copy(kv[LEFT])
		kv[LEFT], kv[stamp] = old, old_stamp
		dismiss_one("off-two", 2)
		local both = next(choices(first)) ~= nil
		for k, v in choices(first) do
			both = both and kv[LEFT][k] == v and first["~ids"][k] ~= nil and kv[LEFT]["~ids"][k] == first["~ids"][k]
		end
		check("a Dismiss after a lost write keeps the one before it", both)
		Kit.act(many, "kit-undo-local")
		Kit.progress(many)
		local get, held = api.kv.get, kv[LEFT]
		pick({ "off-two" })
		api.kv.get = function(k) if k == LEFT then error("Too many open files") end return get(k) end
		check("a Dismiss whose read fails writes nothing", not pcall(Kit.act, many, "kit-seen-picks", many.stamp .. ":" .. (base + 2)) and kv[LEFT] == held)
		api.kv.get = get
		Kit.act(many, "kit-chip-clear")
		-- Take these dismissals back for the checks below.
		local dismissed = {}
		for key in choices(kv[LEFT]) do table.insert(dismissed, { key = key }) end
		many.local_undo = { what = "Dismiss", record = { fault = true, records = dismissed } }
		Kit.act(many, "kit-undo-local")
		Kit.progress(many)
		kv[LEFT], kv[stamp] = nil, { w = "other", n = 9 }

		-- Keys act on the selection, never on the item under the cursor beside it.
		local function sends(name)
			local act, sent = Write.act, nil
			Write.act = function(_, verb, _, item) sent = verb .. (if item then " " .. item.name else ""); return true end
			Kit.key(many, { name = name })
			Write.act = act
			return sent
		end
		local function runs(name)
			local act, sent = Write.act, nil
			Write.act = function(_, verb, _, item) sent = verb .. (if item then " " .. item.name else ""); return true end
			-- x needs a cell that takes a click: the rule loads in alpha.
			local cursor = many.cursor_key
			if name == "x" then many.cursor_key = many.model.items[base + 4].key end
			Kit.act(many, "kit-" .. name)
			Write.act, many.cursor_key = act, cursor
			return sent
		end
		local function done()
			local bar = by_key({ c = View.footer(many) }, "kbar")
			return bar ~= nil and any_node(bar, function(p) return p.actions and p.actions.click == "kit-chip-clear" end)
		end
		pick({ "fixed" })
		many.cursor_key = many.model.items[base + 1].key
		check("with only a pick that cannot move, Backspace, Delete and m leave the item under the cursor",
			not sends("backspace") and not sends("delete") and not sends("m") and many.chip_extra ~= nil)
		many.only = true
		check("nor do x and o", not runs("x") and not runs("o"))
		check("a Mac pane's bar ends that selection", done())
		many.selected = many.cursor_key
		check("nor do they take an open item that is not picked", not sends("backspace") and not sends("m") and done())
		many.selected = nil
		Kit.act(many, "kit-chip-clear")
		Kit.act(many, "kit-chip-select")
		check("Select with no pick yet does the same", not sends("backspace") and not sends("m") and done())
		check("x and o stay off then too", not runs("x") and not runs("o"))
		many.selected = many.cursor_key
		check("an open item keeps its keys while nothing is picked", sends("backspace") == "kit-w-delete off-one"
			and runs("o") == "kit-w-cell-choices off-one")
		many.selected = nil
		Kit.act(many, "kit-chip-pick", at["off-two"])
		check("a pick that can move has the keys", sends("backspace") == "kit-w-picks-delete" and sends("m") == "kit-w-picks-move")
		check("x and o leave the row beside that pick", not runs("x") and not runs("o"))
		local function hint(label) return visible(View.hints(many), label) end
		check("the hints leave out x beside a selection", not hint("Deny/allow") and hint("Pick") and hint("Move"))
		Kit.act(many, "kit-chip-clear")
		check("with no selection the keys take the item under the cursor", sends("backspace") == "kit-w-delete off-one"
			and sends("m") == "kit-w-move off-one" and not done())
		check("and x and o have the marked cell again", runs("o") == "kit-w-cell-choices off-one"
			and runs("x") == "kit-w-cell-quick deploy" and hint("Deny/allow"))
		many.only = nil

		-- An item's owner, or its name, changes under a pick.
		pick({ "off-one", "off-two" })
		local renamed = many.model.items[base + 2]
		local new_path = dir .. "/off-new/SKILL.md"
		Write.moved(many, renamed.key, Model.key({ kind = "skill", name = "off-new", path = new_path }), "off-new", "skill", new_path)
		check("a rename keeps its pick", #many.write.picked == 2 and many.model.items[base + 2].name == "off-new")
		check("a renamed fault leaves a batch Dismiss until a scan reads its new file", #Write.seen_picks(many) == 1)
		local picks = many.write.picked
		many.write.picked, many.selecting = nil, nil
		local body = View.body(many, nil, phone)
		local function offers(i)
			return any_node(body, function(p) return p.actions and p.actions.click == "kit-seen=" .. many.stamp .. ":" .. i end)
				and any_node(by_key(body, "r" .. i), function(p) return p.actions and p.actions.click == "kit-seen=" .. many.stamp .. ":" .. i end)
		end
		check("nor has its row Dismiss, on the phone or the Mac", offers(base + 1) and not any_node(body, function(p)
			return p.actions and p.actions.click == "kit-seen=" .. at["off-two"] end))
		many.write.picked, many.selecting = picks, true
		before = copy(kv[LEFT])
		Kit.act(many, "kit-seen", at["off-two"])
		check("nor does an old press of it record the old file", same(copy(kv[LEFT]), before))
		raw.items[base + 1].owner = { kind = "package" }
		raw.items[base + 2] = { name = "off-new", kind = "skill", path = new_path, bundle = dir, disabled = true, mtime = 60 }
		Kit.act(many, "kit-refresh")
		finish(raw)
		drain_secrets()
		Kit.progress(many)
		at["off-one"] = many.stamp .. ":" .. (base + 1)
		check("a pick that a scan finds with another owner stays one pick, and the renamed fault has Dismiss again", #Write.seen_picks(many) == 2
			and table.find(many.chip_extra or {}, many.model.items[base + 1].key) ~= nil)
		Kit.act(many, "kit-chip-pick", many.stamp .. ":" .. (base + 2))
		many.cursor_key = many.model.items[base + 2].key
		check("once a scan leaves no pick that can move, the keys take nothing beside it", many.write.picked == nil and #many.chip_extra == 1
			and not sends("backspace") and not sends("delete") and not sends("m"))
		many.selected = many.cursor_key
		check("nor the open item beside it", not sends("backspace") and not sends("m"))
		many.selected = nil
		Kit.act(many, "kit-chip-pick", many.stamp .. ":" .. (base + 2))
		Kit.act(many, "kit-chip-pick", at["off-one"])
		check("one tap unpicks it", #Write.seen_picks(many) == 1 and (by_key(row_of("off-one"), "pick").p.class or ""):find("is-on", 1, true) == nil)
		Kit.leave(many)
		api.kv.set = set
	end
	do
		-- Items that cannot move have no limit of 24 picks.
		local raw = scan(4345)
		for i = 1, 513 do
			table.insert(raw.items, { name = "plug" .. i, kind = "skill", path = "/home/alpha/.agents/plug" .. i .. "/SKILL.md", bundle = "/home/alpha/.agents",
				disabled = true, mtime = i, owner = { kind = "package" } })
		end
		local many = page_with(raw)
		Kit.act(many, "kit-review", "fault")
		Kit.progress(many)
		local function dismiss(n)
			local keys = {}
			for _, item in many.model.items do if #keys < n and item.name:match("^plug%d") then table.insert(keys, item.key) end end
			many.selecting, many.chip_extra = true, keys
			Kit.act(many, "kit-seen-picks", Write.pick_token(many, Write.seen_picks(many)))
			Kit.progress(many)
		end
		local count = many.faults
		dismiss(130)
		local function depth(value)
			local most = 0
			if type(value) == "table" then for _, v in value do most = math.max(most, depth(v)) end; most += 1 end
			return most
		end
		check("the saved Undo of a large batch stays flat", many.faults == count - 130 and depth(Kit.save(many)) < 10)
		local reloaded = page_with(raw, Kit.save(many))
		Kit.progress(reloaded)
		Kit.act(reloaded, "kit-undo-local")
		Kit.progress(reloaded)
		check("that Undo works after a reload", reloaded.faults == count)
		Kit.leave(reloaded)
		many.local_undo = nil
		many.left = kv.kit_faults_left_v1
		local before = table.clone(many.left)
		dismiss(513)
		check("a batch over the limit is refused and changes nothing", many.write.error == "Pick no more than 512 items"
			and require("../lib/kv").equal(before, kv.kit_faults_left_v1) and many.local_undo == nil and #many.chip_extra == 513)
		Kit.key(many, { name = "escape" })
		check("closing that message keeps the picks", many.write.error == nil and many.selecting and #many.chip_extra == 513)

		-- The owner lets 25 of the picked items go: more than one change takes.
		local keys = {}
		for _, item in many.model.items do if #keys < 25 and item.name:match("^plug%d") then table.insert(keys, item.key) end end
		many.chip_extra = keys
		local free = table.clone(raw)
		free.items = {}
		for i, item in raw.items do
			free.items[i] = table.clone(item)
			if table.find(keys, item.key) then free.items[i].owner = nil end
		end
		Kit.act(many, "kit-refresh")
		finish(free)
		drain_secrets()
		Kit.progress(many)
		local function verbs(act)
			return any_node({ c = View.footer(many) }, function(p) return p.actions and (p.actions.click or ""):find(act, 1, true) == 1 end)
		end
		local foot = View.footer(many)[1]
		check("25 picks that can move turn Move and Delete off and say why, and Dismiss stays", #many.write.picked == 25
			and not verbs("kit-w-picks-") and verbs("kit-seen-picks=")
			and visible(foot, "24 at most") and visible(foot, "25 picked · move or delete 24 at most"))
		table.clear(requests)
		Kit.key(many, { name = "backspace" })
		check("the key says so too, and asks Kit nothing", many.write.error == "Pick no more than 24 items to move or delete" and #requests == 0)
		Kit.key(many, { name = "escape" })
		check("closing it keeps the 25 picks", many.write.error == nil and #many.write.picked == 25)
		local extra_item = Write.item(many, many.write.picked[25])
		Kit.act(many, "kit-chip-pick", many.stamp .. ":" .. extra_item.index)
		check("with one fewer the verbs are back", #many.write.picked == 24 and verbs("kit-w-picks-move") and verbs("kit-w-picks-delete="))
		local last = {}
		for _, item in many.model.items do if item.name:match("^plug%d") and Write.can_move(item) and not table.find(many.write.picked, item.key) then table.insert(last, item) end end
		Kit.act(many, "kit-w-pick", many.stamp .. ":" .. last[1].index)
		check("a 25th pick is refused", many.write.error == "Pick no more than 24 items")
		Kit.act(many, "kit-w-clear")
		check("and closing that keeps the 24", many.write.error == nil and #many.write.picked == 24)
		table.insert(many.write.picked, "gone")
		Kit.act(many, "kit-w-picks-move")
		check("a pick that Kit no longer has goes with its message, and the others stay", many.write.error == "A picked item is no longer in Kit"
			and #many.write.picked == 24 and not table.find(many.write.picked, "gone"))
		Kit.act(many, "kit-w-clear")
		Kit.act(many, "kit-w-clear")
		check("with no message left, Clear picks clears them", many.write.picked == nil)
		Kit.leave(many)
		kv.kit_faults_left_v1 = nil
	end
	verify_children(View.body(page, nil, wide))
	verify_children(View.body(page, nil, phone))
	for _, node in View.footer(page) do verify_children(node) end
	-- The pane's size comes from the client that used it last, so the tree
	-- must not depend on it: the Mac's cells and the phone's nodes are both in it.
	local function shape(node)
		if not node then return "" end
		local out = if node.p then (node.p.key or "") .. "/" .. (node.p.class or "") else ""
		for _, child in node.c or {} do out ..= "(" .. shape(child) .. ")" end
		return out
	end
	local narrow = { cols = 100, rows = 45 }
	local phone_body = View.body(page, nil, phone)
	check("Kit draws one tree at a phone's size and a Mac's", shape(phone_body) == shape(View.body(page, nil, narrow))
		and any_node(phone_body, function(p) return string.find(p.class or "", "kit-only-ph", 1, true) ~= nil end)
		and any_node(phone_body, function(p) return p.class == "kit-cells" end))

	Kit.act(page, "kit-w-cell-row", page.stamp .. ":4:1")
	check("a click on an open cell plans the deny with no sheet between",
		page.write.form == nil and #requests == 1 and requests[1].argv[6] == "plan"
			and inputs.request.op == "deny" and inputs.request.spheres[1] == "alpha")
	finish({ version = 1, id = "deny", op = "deny", effect = "hash", phase = "planned" })
	Kit.act(page, "kit-w-cell-row", page.stamp .. ":4:1")
	check("a second click on that cell takes the draft back", page.write.request == nil and page.write.plan == nil and #requests == 0)
	Kit.act(page, "kit-w-cell-pick", page.stamp .. ":4:1")
	check("a tap on the phone's cell opens the choices instead", page.write.form.kind == "cell" and #requests == 0)
	Kit.act(page, "kit-w-close")

	-- A chip in the item's sheet names its result: a plan with no surprise applies at once,
	-- the sheet stays open, and the foot offers Undo. A plan with a surprise waits for Apply.
	local cursor_before = page.cursor_key
	Kit.act(page, "kit-row", page.stamp .. ":4")
	local open_item = page.selected
	check("Who gets it offers Other list… as a link", visible(View.body(page, nil, phone), "Other list…"))
	check("a sphere chip carries the scan's stamp, the item and the column", any_node(View.body(page, nil, phone), function(p)
		return p.actions and p.actions.click == "kit-w-cell-row=" .. page.stamp .. ":4:1" and p.class and p.class:find("sph-kit-chip", 1, true) ~= nil end))
	Kit.act(page, "kit-w-cell-pick", page.stamp .. ":4:1")
	check("Other list… opens the choices for the sphere in view", page.write.form.kind == "cell" and page.write.form.column == "alpha")
	Kit.act(page, "kit-w-close")
	Kit.act(page, "kit-w-cell-row", (page.stamp - 1) .. ":4:1")
	check("a chip tap from an older scan does nothing", #requests == 0 and page.write.form == nil)
	Kit.act(page, "kit-w-cell-row", page.stamp .. ":4:1")
	check("a chip tap plans the deny with no drawer", page.write.form == nil and #requests == 1
		and requests[1].argv[6] == "plan" and inputs.request.op == "deny" and inputs.request.spheres[1] == "alpha")
	local clean = { version = 1, id = "chip", op = "deny", effect = "chip-hash", phase = "planned", surprises = {},
		reach = { list = "Off in alpha", item = "skill:annotation", attachments = { "alpha" }, copies = { "/learned/annotation/SKILL.md" },
			spheres = { { sphere = "alpha", before = { open = true }, after = { open = false } } }, policyChanges = {} },
		before = { projects = {} }, after = { projects = {} }, warnings = { "Other projects are unchecked", "alpha: denies skill:annotation" }, steps = {} }
	finish(clean)
	check("a plan with no surprise applies without Apply", #requests == 1 and requests[1].argv[6] == "apply"
		and table.find(requests[1].argv, "chip") and table.find(requests[1].argv, "chip-hash")
		and page.selected == open_item and not visible(View.footer(page)[1], "Apply"))
	finish({ version = 1, id = "chip", op = "deny", phase = "done" })
	local done_bar = View.footer(page)[1]
	check("the applied chip leaves Undo with its one line and no Keep", page.undo.id == "chip" and page.selected == open_item
		and visible(done_bar, "Undo") and visible(done_bar, "Deny annotation in alpha") and not visible(done_bar, "Keep"))
	finish({ version = 1, unchanged = true })
	Kit.act(page, "kit-w-cell-row", page.stamp .. ":4:1")
	check("the next change plans first, with the last one's Undo still open",
		page.undo.id == "chip" and #requests == 1 and requests[1].argv[6] == "plan")
	local surprised = table.clone(clean)
	surprised.id, surprised.surprises = "chip2", { "List Off in alpha matches skill:annotation in 2 files" }
	surprised.warnings = { "Other projects are unchecked", "List Off in alpha matches skill:annotation in 2 files" }
	finish(surprised)
	local bar = View.sheet(page)
	check("a plan with a surprise shows its headline and the surprise, the rest under Details",
		#requests == 0 and visible(bar, "Deny annotation in alpha") and visible(bar, "List Off in alpha matches skill:annotation in 2 files")
			and visible(bar, "Apply") and visible(bar, "Details") and not visible(bar, "Attach list Off in alpha to alpha")
			and not visible(bar, "Other projects are unchecked") and not visible(bar, "/learned/annotation/SKILL.md"))
	Kit.act(page, "kit-w-details")
	check("Details shows the held lines", visible(View.sheet(page), "Attach list Off in alpha to alpha"))
	Kit.act(page, "kit-w-clear")
	check("a draft that waits leaves the last change's Undo open", page.undo.id == "chip" and #requests == 0)
	Kit.act(page, "kit-row", page.stamp .. ":4")
	Kit.act(page, "kit-close")
	check("closing the item keeps the change's Undo, with no journal call", page.undo.id == "chip" and #requests == 0)
	page.cursor_key = cursor_before

	Kit.act(page, "kit-w-row-delete", page.stamp .. ":1")
	finish({ version = 1, refused = "No local consent to change /home/alpha/.agents", consentTarget = "/home/alpha/.agents" })
	check("a refused first change asks at once and keeps the draft for the answer",
		page.write.form ~= nil and page.write.form.kind == "consent" and page.write.form.target == "/home/alpha/.agents"
			and page.write.form.retry.op == "delete" and page.write.error == nil)
	verify_children(sheet_or_item(page, wide))
	Kit.act(page, "kit-w-close")
	check("Cancel on that question drops the draft", page.write.request == nil and page.write.form == nil)

	-- A move into a sphere's first own bundle needs its source folder and that new one: one question, one Allow.
	Kit.act(page, "kit-w-row-delete", page.stamp .. ":1")
	finish({ version = 1, refused = "No local consent to change /home/alpha/.agents/skills/x", consentTarget = "/home/alpha/.agents",
		consentTargets = { "/home/alpha/.agents", "/home/notes/.agents" } })
	check("a refusal that names two folders asks about both in one question",
		page.write.form and page.write.form.kind == "consent" and visible(sheet_or_item(page, wide), "~/alpha/.agents")
			and visible(sheet_or_item(page, wide), "~/notes/.agents"))
	Kit.act(page, "kit-w-grant", "/home/alpha/.agents")
	finish({ version = 1, operation = "both" })
	check("one Allow grants both folders under one operation",
		#requests == 1 and table.find(requests[1].argv, "grant") and inputs.request.target == "/home/alpha/.agents"
			and inputs.request.with and inputs.request.with[1] == "/home/notes/.agents" and inputs.request.operation == "both")
	finish({ version = 1, receipt = "both" })
	finish(scan(4243))
	check("the answer plans the same draft again", #requests == 1 and table.find(requests[1].argv, "plan") and inputs.request.op == "delete")
	finish({ version = 1, id = "delete", op = "delete", effect = "hash", phase = "planned",
		before = { projects = {} }, after = { projects = {} }, steps = {}, warnings = {} })
	check("a scan that came during that call runs again, and the draft stays",
		#requests == 1 and table.find(requests[1].argv, "scan") and page.write.plan ~= nil)
	finish(scan(4243))
	Kit.act(page, "kit-w-apply", "delete:hash")
	finish({ version = 1, id = "delete", phase = "planned", refused = "No local consent to change /home/alpha/.agents/skills/x",
		consentTarget = "/home/alpha/.agents" })
	check("an Apply that consent refuses asks again, for the same draft",
		page.write.form and page.write.form.kind == "consent" and page.write.form.target == "/home/alpha/.agents"
			and page.write.form.retry and page.write.form.retry.op == "delete" and page.recover_id == nil)
	Kit.act(page, "kit-w-close")
	Kit.act(page, "kit-w-clear")
	finish(scan(4244))
	Kit.act(page, "kit-w-undo", "both")
	check("Undo takes the one Allow back", #requests == 1 and table.find(requests[1].argv, "undo") and table.find(requests[1].argv, "both"))
	finish({ version = 1, target = "/home/alpha/.agents", undone = true })
	finish(scan(4245))
	check("and leaves no Undo", page.undo == nil and #requests == 0)

	Kit.key(page, { name = "j" }, Keys.command({ name = "j" }))
	Kit.key(page, { name = "m" }, Keys.command({ name = "m" }))
	check("m opens the Move sheet for the item under the cursor", page.write.form.kind == "move")
	Kit.key(page, { name = "enter" })
	check("Return chooses nothing before a row has the cursor", #requests == 0 and page.write.form.kind == "move")
	Kit.key(page, { name = "up" })
	local Fake = require("./helpers/fake_ui")
	local layer = View.sheet(page)
	local new_bundle = Fake.by_class(layer, "is-cur")[1]
	check("wrapping to New bundle reveals the selected row", new_bundle and new_bundle.p.actions.click == "kit-w-new-bundle"
		and choice_path == Fake.event_id(layer, new_bundle, "layer"))
	Kit.key(page, { name = "down" })
	layer = View.sheet(page)
	verify_children(layer)
	local destination = Fake.by_class(layer, "is-cur")[1]
	check("wrapping past the current bundle reveals the destination Return will use",
		destination and destination.p.actions.click:match("^kit%-w%-target=.-\31/home/beta/%.agents$")
			and choice_path == Fake.event_id(layer, destination, "layer"))
	Kit.key(page, { name = "enter" })
	check("the arrows skip the current bundle and Return moves the item to the next",
		#requests == 1 and inputs.request.op == "move" and inputs.request.destination == "/home/beta/.agents")
	finish({ version = 1, id = "move", op = "move", effect = "hash", phase = "planned", destination = "/home/beta/.agents",
		selection = { { name = "publish-manual" } }, before = { projects = {} }, after = { projects = {} }, warnings = {}, steps = {} })
	check("a draft starts with what it does, to what, and where", visible(View.sheet(page), "Move publish-manual → beta"))
	Kit.act(page, "kit-w-clear")

	Kit.act(page, "kit-w-pick", page.stamp .. ":1")
	Kit.act(page, "kit-w-pick", page.stamp .. ":2")
	Kit.act(page, "kit-w-cell-row", page.stamp .. ":4:1")
	finish({ version = 1, id = "deny", op = "deny", effect = "hash", phase = "planned" })
	Kit.act(page, "kit-w-cell-row", page.stamp .. ":4:1")
	check("taking a cell's draft back keeps the picked items", page.write.request == nil and #page.write.picked == 2)
	Kit.key(page, { name = "escape" })
	Kit.act(page, "kit-w-row-delete", page.stamp .. ":1")
	finish({ version = 1, id = "delete", op = "delete", effect = "hash", phase = "planned" })
	Kit.act(page, "kit-w-cell-row", page.stamp .. ":4:1")
	check("a cell click does not replace another draft: it offers the choices",
		#requests == 0 and page.write.plan.id == "delete" and page.write.form.kind == "cell")
	Kit.act(page, "kit-w-close")
	Kit.act(page, "kit-w-clear")
	Kit.act(page, "kit-w-cell-row", page.stamp .. ":4:1")
	finish({ version = 1, refused = "Off in alpha is a restricted list. Select Other list." })
	check("a deny that its default list refuses opens the choices under the reason",
		page.write.request == nil and page.write.form.kind == "cell" and page.write.form.column == "alpha"
			and visible(sheet_or_item(page, wide), "Off in alpha is a restricted list. Select Other list."))
	Kit.act(page, "kit-w-close")

	page.recover_id = "journal"
	Kit.act(page, "kit-w-recover")
	finish({ version = 1, id = "journal", phase = "planned" })
	-- The check that this answer starts.
	table.remove(requests, 1)
	page.pending, page.recover_id = nil, nil
	Kit.act(page, "kit-w-row-delete", page.stamp .. ":1")
	page.recover_id = "journal"
	finish({ version = 1, refused = "No local consent to change /home/alpha/.agents", consentTarget = "/home/alpha/.agents" })
	check("a question never covers a recovery: the bar keeps the refusal and its button",
		page.write.form == nil and page.write.error ~= nil and visible(View.sheet(page), "Allow changes…"))
	page.recover_id = nil
	Kit.act(page, "kit-w-clear")
	do
		local target = data.items[1].path
		local local_source = "/home/dotfiles/dot_agents/publish-manual/SKILL.md.tmpl"
		local blocked = "Kit could not check this path with chezmoi. chezmoi took too long to answer."
		local lasting = "Kit could not check this path with chezmoi. chezmoi must start another program to answer, such as a password manager or age."
		local managed = "chezmoi manages this path. Edit its source instead."
		local function refusal(status, source, journal, cause)
			local reply = journal or {}
			reply.version, reply.refused = 1, "Ownership check refused"
			reply.chezmoiOwner = { status = status, path = target, source = source,
				cause = cause or (if status == "unknown" then "timeout" else nil) }
			inputs.reply = reply
			table.remove(requests, 1).done({ status = 1, stdout = "reply" })
		end
		local function has_action(node, action)
			if not node then return false end
			if node.p.actions and node.p.actions.click == action then return true end
			for _, child in node.c or {} do if has_action(child, action) then return true end end
			return false
		end
		local folder, item = "/home/alpha/.agents", page.stamp .. ":1"
		local function refresh()
			local fresh = scan(4242)
			fresh.columns[1].cells["4"] = { state = "open", tokens = 77 }
			finish(fresh)
			drain_secrets()
		end
		opened = nil
		Kit.act(page, "kit-w-row-delete", item)
		refusal("managed", local_source)
		local bar = View.sheet(page)
		check("the refusal identifies the managed file and offers its verified source",
			visible(bar, managed) and visible(bar, "~/alpha/.agents/skills/publish-manual/SKILL.md")
				and has_action(bar, "kit-owner-open=" .. local_source) and not visible(bar, "Apply"))
		Kit.act(page, "kit-owner-open", "/home/dotfiles/other.tmpl")
		check("a stale source action does not open a different file", not opened)
		Kit.act(page, "kit-owner-open", local_source)
		check("opening the verified source does not run a command", opened == local_source and #requests == 0)
		Kit.leave(page)
		open_page(page)
		refresh()
		opened = nil
		Kit.act(page, "kit-owner-open", local_source)
		check("reopening Kit keeps the refusal but does not reuse the old source handoff",
			visible(View.sheet(page), managed) and not visible(View.sheet(page), "Open source") and not opened)

		for _, unsafe in { "file://" .. local_source, "//host/source.md", local_source .. ":1", "/home/dotfiles/run.sh" } do
			Kit.act(page, "kit-w-owner-retry")
			refusal("managed", unsafe)
			opened = nil
			Kit.act(page, "kit-owner-open", unsafe)
			check("Kit does not open an unsafe source or offer its button",
				not opened and not visible(View.sheet(page), "Open source"))
		end
		Kit.act(page, "kit-w-owner-retry")
		refusal("unknown", local_source, nil, "needs-program")
		bar = View.sheet(page)
		check("an unknown owner names a lasting cause and offers no recheck",
			visible(bar, lasting) and visible(bar, "~/alpha/.agents/skills/publish-manual/SKILL.md")
				and not has_action(bar, "kit-w-owner-retry") and not visible(bar, "Apply") and not visible(bar, "Open source"))
		Kit.act(page, "kit-w-owner-retry")
		check("a recheck cannot repeat a lasting unknown answer", #requests == 0)
		Kit.act(page, "kit-w-clear")
		Kit.act(page, "kit-w-row-delete", page.stamp .. ":1")
		refusal("unknown", local_source)
		bar = View.sheet(page)
		check("an unknown owner that can pass offers only a recheck, not Apply, permission or a source",
			visible(bar, blocked) and has_action(bar, "kit-w-owner-retry") and not visible(bar, "Apply")
				and not visible(bar, "Allow changes…") and not visible(bar, "Open source"))
		Kit.act(page, "kit-w-owner-retry")
		Kit.act(page, "kit-w-owner-retry")
		check("rechecking uses the same Delete draft and plans it once",
			#requests == 1 and requests[1].argv[6] == "plan" and inputs.request.op == "delete" and inputs.request.path == target)
		finish({ version = 1, refused = "The folder needs permission", consentTarget = folder })
		Kit.act(page, "kit-w-grant", folder)
		finish({ version = 1, operation = "grant-1" })
		refusal("unknown")
		check("ownership can block a grant without dropping the draft or creating Undo",
			not page.write.form and not page.undo and has_action(View.sheet(page), "kit-w-owner-retry"))
		refresh()
		Kit.act(page, "kit-w-owner-retry")
		finish({ version = 1, refused = "The folder needs permission", consentTarget = folder })
		Kit.act(page, "kit-w-grant", folder)
		finish({ version = 1, operation = "grant-2" })
		finish({ version = 1, receipt = "permission" })
		refresh()
		finish({ version = 1, id = "delete", op = "delete", effect = "hash", phase = "planned",
			before = { projects = {} }, after = { projects = {} }, steps = {}, warnings = {} })
		check("a successful recheck still asks for permission and later previews the change without applying it",
			has_action(View.sheet(page), "kit-w-apply=delete:hash") and #requests == 0 and page.undo.receipt == "permission")
		Kit.act(page, "kit-w-clear")

		Kit.act(page, "kit-w-cell-row", page.stamp .. ":4:1")
		refusal("unknown")
		Kit.act(page, "kit-w-owner-retry")
		finish({ version = 1, refused = "Off in alpha is a restricted list. Select Other list." })
		check("rechecking a cell still offers the list choices if the default list refuses it",
			page.write.form and page.write.form.kind == "cell" and visible(sheet_or_item(page, wide), "Off in alpha is a restricted list. Select Other list."))
		Kit.act(page, "kit-w-close")

		local extra_project = "/home/alpha/nested"
		Kit.act(page, "kit-row", page.stamp .. ":1")
		page.project.text = extra_project
		check_folder(page)
		finish({ version = 1, status = "checked", project = extra_project, cells = {} })
		answer_fields({ { key = "name", value = "publish-manual", present = true }, { key = "description", value = "Before", present = true } })
		local description = "main.app.body.kit.kit-item.body.ib.cols.rest.kit-fields.field-description.editor"
		local function save_field(text)
			Kit.event(page, { ev = "focus", id = description })
			Edit.set(page.fields.buffers.description, text)
			Kit.key(page, { name = "enter" })
		end
		save_field("First edit")
		check("⏎ in a field plans its edit, with the explicitly checked project",
			requests[1].argv[6] == "plan" and inputs.request.op == "edit" and inputs.request.fields.description == "First edit"
				and inputs.request.projects and inputs.request.projects[1] == extra_project)
		finish({ version = 1, id = "edit", op = "edit", effect = "old", phase = "planned" })
		Kit.act(page, "kit-w-apply", "edit:old")
		refusal("unknown", nil, { id = "edit", phase = "planned" }, "needs-program")
		check("Apply that the owner check refuses before any write keeps the typed text, without a recheck for a lasting cause",
			page.fields.buffers.description.text == "First edit" and not page.recover_id and not page.project_result
				and visible(View.sheet(page), lasting) and not visible(View.sheet(page), "Check again"))
		refresh()
		Kit.act(page, "kit-w-apply", "edit:old")
		check("a delayed Apply cannot use the refused preview", #requests == 0)
		Kit.key(page, { name = "escape" })
		-- A draft on a narrow page closes the item, as a chip's draft does: open it again.
		Kit.act(page, "kit-row", page.stamp .. ":1")
		answer_fields({ { key = "name", value = "publish-manual", present = true }, { key = "description", value = "Before", present = true } })
		save_field("Current edit")
		check("saving the field again plans the current text against the value Kit read",
			requests[1].argv[6] == "plan" and inputs.request.fields.description == "Current edit" and inputs.request.expected.description == "Before")
		finish({ version = 1, id = "edit-again", op = "edit", effect = "new", phase = "planned" })
		Kit.act(page, "kit-w-apply", "edit:old")
		check("the refreshed preview requires its own Apply action", #requests == 0)
		Kit.act(page, "kit-w-clear")
		Kit.act(page, "kit-close")

		page.undo = { id = "previous", op = "delete" }
		Kit.act(page, "kit-w-undo", "previous")
		refusal("managed", nil, { id = "previous", phase = "done" })
		bar = View.sheet(page)
		check("a refusal before an inverse starts keeps Undo and does not offer a draft or an unverified source",
			visible(bar, managed) and has_action(bar, "kit-w-undo=previous") and not visible(bar, "Check again")
				and not visible(bar, "Open source") and not page.recover_id)
		refresh()
		Kit.act(page, "kit-w-undo", "previous")
		refusal("unknown", nil, { id = "inverse", phase = "done" })
		bar = View.sheet(page)
		check("a refusal for an existing inverse keeps recovery on that inverse",
			page.recover_id == "inverse" and visible(bar, blocked) and has_action(bar, "kit-w-recover")
				and not has_action(bar, "kit-w-undo=previous") and not visible(bar, "Check again"))
		refresh()
		Kit.act(page, "kit-w-recover")
		finish({ version = 1, id = "inverse", phase = "pending", actions = { "finish", "keep" } })
		Kit.act(page, "kit-w-recover-choice", "keep")
		finish({ version = 1, id = "inverse", parent = "previous", phase = "kept" })
		refresh()

		Kit.act(page, "kit-w-row-delete", page.stamp .. ":1")
		finish({ version = 1, id = "partial", op = "delete", effect = "hash", phase = "planned",
			before = { projects = {} }, after = { projects = {} }, steps = {}, warnings = {} })
		Kit.act(page, "kit-w-apply", "partial:hash")
		refusal("unknown", nil, { id = "partial", phase = "pending" })
		bar = View.sheet(page)
		Kit.act(page, "kit-w-owner-retry")
		check("a partially applied draft stays in recovery instead of starting another plan",
			page.recover_id == "partial" and visible(bar, blocked) and has_action(bar, "kit-w-recover")
				and not visible(bar, "Check again") and not visible(bar, "Apply") and #requests == 1 and requests[1].argv[6] == "scan")
		refresh()
		Kit.act(page, "kit-w-recover")
		finish({ version = 1, id = "partial", phase = "pending", actions = { "finish", "keep" } })
		Kit.act(page, "kit-w-recover-choice", "finish")
		finish({ version = 1, id = "partial", op = "delete", phase = "done" })
		check("finishing the recovered change restores its own Undo", page.undo.id == "partial" and not page.recover_id)
		refresh()

		local ready
		page.callbacks.check_write = function(done) ready = done end
		Kit.act(page, "kit-w-row-delete", page.stamp .. ":1")
		check("a direct gesture asks the host before its one call", #requests == 0)
		ready("ready")
		finish({ version = 1 }) -- the CLI's version
		finish({ version = 1, id = "left", effect = "hash", phase = "planned" })
		Kit.act(page, "kit-w-apply", "left:hash")
		check("Apply waits for the host with no journal call, and the last Undo stays", #requests == 0 and page.undo.id == "partial")
		Kit.leave(page)
		open_page(page)
		ready("ready")
		check("a host readiness result from a prior Kit visit only refreshes, never applies",
			#requests == 1 and requests[1].argv[6] == "scan" and not page.recover_id)
		refresh()
		page.callbacks.check_write = nil
		Kit.act(page, "kit-w-clear")
	end

	View.body(page, nil, { cols = 160, rows = 45 })
	Kit.act(page, "kit-row", page.stamp .. ":1")
	Kit.key(page, { name = "j" }, Keys.command({ name = "j" }))
	check("beside the matrix the open item follows the cursor",
		page.selected == page.cursor_key and page.selected ~= page.model.items[1].key)
	Kit.leave(page)

	-- After a change and its scan, the next key acts where the cursor was.
	do
		local function rescan(st, data)
			Kit.act(st, "kit-refresh")
			finish(data)
			drain_secrets()
			Kit.progress(st)
		end
		local moving = page_with(scan(4250))
		moving.cursor_key = moving.model.items[1].key
		local moved = scan(4250)
		moved.items[1].path, moved.items[1].bundle = "/home/beta/.agents/skills/publish-manual/SKILL.md", "/home/beta/.agents"
		rescan(moving, moved)
		local item = moving.model.items[moving.model.by_key[moving.cursor_key] or 0]
		check("after a Move the cursor stays on the item in its new place", item ~= nil and item.bundle == "/home/beta/.agents")
		local at
		for i, row in moving.visible do if row.key == moving.cursor_key then at = i end end
		local next_key = moving.visible[at + 1].key
		local deleted = scan(4250)
		table.remove(deleted.items, 1)
		deleted.columns[1].cells = {}
		rescan(moving, deleted)
		check("after a Delete the cursor keeps its place, on the row now there", moving.cursor_key == next_key)
		-- A narrow pane, where the open item covers the table: the controls around it still work.
		moving.wide = false
		Kit.act(moving, "kit-row", moving.stamp .. ":1")
		Kit.act(moving, "kit-display")
		check("Kit display opens over an item that covers the table", moving.display and moving.selected ~= nil)
		Kit.key(moving, { name = "escape" })
		check("esc closes Kit display first and keeps the item", not moving.display and moving.selected ~= nil)
		Kit.act(moving, "kit-cost")
		check("Spheres opens over an item that covers the table", moving.proactive_panel == "cost" and moving.selected ~= nil)
		Kit.act(moving, "kit-proactive-close")
		Kit.leave(moving)
	end

	-- A learned skill that also has a fault: one list never answers for the other.
	local spaced = scan(4246)
	spaced.columns[1].cells["4"] = { state = "open", loadedAs = "omp-plugins/annotation" }
	local named = page_with(spaced)
	check("a skill that loads under a namespace is not a fault", named.new == 1 and named.faults == 0)
	local function chip_actions(page, index)
		local actions
		any_node(View.body(page, nil, { cols = 46, rows = 40 }), function(p)
			if p.key == "c" .. index and (p.class or ""):find("kit-chip-i", 1, true) then actions = p.actions; return true end
			return false
		end)
		return actions
	end
	do
		local raw = scan(4246)
		local folder = "/home/.agents"
		table.insert(raw.bundles, { kind = "external", path = folder })
		local function add(name, owner)
			local i = #raw.items + 1
			raw.items[i] = { name = name, kind = "skill", bundle = folder, path = folder .. "/skills/" .. name .. "/SKILL.md", owner = owner }
			raw.columns[1].cells[tostring(i)] = { state = "open" }
			return i
		end
		local local_skill = add("herdr", { kind = "unmanaged", writable = false, reason = "No consent on this host" })
		local cli = add("travel", { kind = "skills-cli", writable = false, reason = "Installed by npx skills" })
		local link = add("linker", { kind = "unknown", link = folder .. "/skills/linker", source = "/home/linker/SKILL.md", reason = "Link to the linker repo" })
		local chez = add("managed", { kind = "chezmoi", source = "/home/dotfiles/SKILL.md.tmpl", reason = "chezmoi template" })
		local owner_page = page_with(raw)
		local function hold(index, label, reason, delete_reason)
			local rows = chip_actions(owner_page, index).hold
			check("the owner keeps every hold row for " .. raw.items[index].name,
				#rows == 4 and rows[1].label == "Deny in alpha" and rows[2].label == "Move to…" and rows[2].detail == reason
					and rows[3].label == "Select" and rows[4].label == label and rows[4].detail == (delete_reason or reason))
			Kit.act(owner_page, "kit-chip-hold", rows[4].id:match("^kit%-chip%-hold=(.*)$"))
			assert(not owner_page.write.form and #requests == 0 and timers[#timers].delay == 250)
			table.remove(timers).callback()
		end
		hold(local_skill, "Delete", nil)
		check("Delete plans the plain home skill", inputs.request.op == "delete" and inputs.request.path == raw.items[local_skill].path)
		finish({ version = 1, refused = "No local consent", consentTarget = folder })
		check("the first Delete opens consent for the shared folder", owner_page.write.form.target == folder and owner_page.write.form.retry.op == "delete")
		Kit.act(owner_page, "kit-w-close")
		hold(cli, "Delete", "Installed by npx skills")
		local copied
		owner_page.callbacks.copy = function(text) copied = text end
		local sheet = View.sheet(owner_page)
		Kit.act(owner_page, "kit-w-owner-copy", tostring(owner_page.stamp))
		check("the lock offers the displayed removal command without running it",
			visible(sheet, "npx skills remove --global travel") and visible(sheet, "Copy") and copied == "npx skills remove --global travel" and #requests == 0)
		Kit.act(owner_page, "kit-w-close")
		hold(link, "Remove link", "Link to the linker repo", "linker repo")
		check("Remove link plans the alias, not its source", inputs.request.op == "remove-link" and inputs.request.path == raw.items[link].path)
		finish({ version = 1, id = "link", op = "remove-link", effect = "hash", phase = "planned", selection = { inputs.request },
			before = { projects = {} }, after = { projects = {} }, warnings = {}, surprises = {},
			steps = { { type = "link", paths = { folder .. "/skills/linker" }, target = "../../linker" } } })
		check("removing a link waits for approval", visible(View.sheet(owner_page), "Remove link linker · the repository stays")
			and visible(View.sheet(owner_page), "Remove link linker") and #requests == 0)
		Kit.act(owner_page, "kit-w-clear")
		hold(chez, "Delete", "chezmoi template")
		check("chezmoi offers its command and source", visible(View.sheet(owner_page), "chezmoi edit -- '/home/.agents/skills/managed/SKILL.md'")
			and visible(View.sheet(owner_page), "Open source") and #requests == 0)
		Kit.act(owner_page, "kit-w-close")
		owner_page.cursor_key = owner_page.model.items[cli].key
		Kit.key(owner_page, { name = "backspace" })
		check("the Mac hands off Delete to the installer", visible(View.sheet(owner_page), "npx skills remove --global travel") and #requests == 0)
		Kit.act(owner_page, "kit-w-close")
		Kit.act(owner_page, "kit-w-row-move", owner_page.stamp .. ":" .. cli)
		check("Move also hands off to the installer", visible(View.sheet(owner_page), "Installed by npx skills") and #requests == 0)
		Kit.leave(owner_page)
	end
	local actions = chip_actions(named, 4)
	check("tap opens a learned skill and hold offers choices before Move, Select and Delete",
		actions.click == "kit-row=" .. named.stamp .. ":4" and actions.hold[1].label == "Change in alpha…"
		and actions.hold[1].id == "kit-chip-hold=kit-chip-cell=" .. named.stamp .. ":4:1"
		and actions.hold[2].label == "Move to…" and actions.hold[3].label == "Select"
		and actions.hold[4].danger and actions.hold[4].label == "Delete")
	local allow = chip_actions(named, 2).hold[1]
	check("a denied chip names the list that Allow changes", allow.label == "Allow in alpha" and allow.detail == "Review")
	Kit.act(named, "kit-chip-hold", actions.hold[1].id:match("^kit%-chip%-hold=(.*)$"))
	check("the press that opens Change cannot dismiss its sheet", not named.write.form and timers[#timers].delay == 250)
	table.remove(timers).callback()
	check("its Change… opens the choices", named.write.form ~= nil and named.write.form.kind == "cell" and #requests == 0)
	Kit.act(named, "kit-w-close")
	named.model.managed_on = "other-host"
	local managed = chip_actions(named, 4)
	check("a managed chip opens without a hold menu", managed.click == "kit-row=" .. named.stamp .. ":4" and not managed.hold)
	named.cursor_key = named.model.items[4].key
	Kit.key(named, { name = "backspace" })
	check("a managed Kit ignores Delete", #requests == 0)
	named.model.managed_on = nil
	Kit.key(named, { name = "backspace" })
	check("Delete targets the learned skill under the cursor", inputs.request.op == "delete" and inputs.request.name == "annotation")
	finish({ version = 1, id = "learned-delete", phase = "planned", effect = "review", op = "delete",
		selection = { inputs.request }, before = { projects = {} }, after = { projects = {} }, warnings = {}, steps = {} })
	Kit.key(named, { name = "backspace" })
	check("Delete cannot start another write behind a draft", #requests == 0 and visible(View.sheet(named), "Delete annotation"))
	Kit.key(named, { name = "escape" })
	check("Escape closes the draft", not named.write.request and View.sheet(named) == nil)
	Kit.leave(named)

	-- A long bundle folds only its plain items; the phone lists what the sphere does not get
	-- under "Not loaded"; a chip tap shows one item, and Pick starts picking several.
	do
		local raw = scan(4247)
		raw.items, raw.columns[1].cells = {}, {}
		for i = 1, 25 do
			table.insert(raw.items, { name = string.format("s%02d", i), kind = "skill", bundle = "/home/alpha/.agents",
				path = "/home/alpha/.agents/skills/s" .. i .. "/SKILL.md" })
			raw.columns[1].cells[tostring(i)] = { state = "open" }
		end
		raw.columns[1].cells["24"] = { state = "closed", list = "Work", reason = "Closed by list Work" }
		table.insert(raw.items, { name = "far", kind = "rule", path = "/home/beta/.agents/rules/far.md", bundle = "/home/beta/.agents" })
		local long = page_with(raw)
		local function row_of(name)
			for _, row in long.rows do if row.item and row.item.name == name then return row end end
			return nil
		end
		local more
		for _, row in long.rows do if row.more then more = row end end
		check("the fold keeps a denied item in view and hides only plain ones",
			row_of("s24") ~= nil and row_of("s12") ~= nil and row_of("s13") == nil and more and more.more == 12)
		local phone = { cols = 46, rows = 40 }
		local body = View.body(long, nil, phone)
		-- The phone groups by kind by default: its loadout, with the plain chips folded and the closed one last.
		local lo = by_key(body, "loadout")
		local skills = by_key(lo, "chp-skill")
		local last = skills and skills.c[#skills.c - 1]
		check("the phone's loadout lists a kind's chips across bundles, closed last, plain ones folded",
			lo ~= nil and visible(skills, "+ 12 more") and last ~= nil and visible(last, "s24"))
		Kit.act(long, "kit-group-phone")
		check("the phone can group by bundle again", long.phone_bundles == true and not long.by_kind
			and by_key(View.body(long, nil, phone), "loadout") == nil)
		Kit.act(long, "kit-group-phone")
		check("and back to its loadout", long.phone_bundles == nil and by_key(View.body(long, nil, phone), "loadout") ~= nil)
		local beta = any_node(body, function(p) return p.key == "g2" and (p.class or ""):find("kit-ch-dk", 1, true) ~= nil end)
		local section = by_key(body, "not-loaded")
		check("a bundle the sphere does not use leaves the phone's list for Not loaded",
			beta and section ~= nil and visible(section, "Not loaded in alpha") and not visible(section, "far"))
		Kit.act(long, "kit-not-loaded")
		check("Not loaded opens to its chips", visible(by_key(View.body(long, nil, phone), "not-loaded"), "far"))
		local function foot_has(text)
			for _, node in View.footer(long) do if visible(node, text) then return true end end
			return false
		end
		check("an open chip offers Deny in its sphere", chip_actions(long, 1).hold[1].label == "Deny in alpha")
		check("an absent chip offers to give the item to its sphere", chip_actions(long, 26).hold[1].label == "Give to alpha…"
			and chip_actions(long, 26).hold[1].icon == "plus")
		long.write.parked = { kind = "new-bundle" }
		local parked_chip = chip_actions(long, 1)
		Kit.act(long, "kit-chip-select", long.stamp .. ":1")
		check("a parked draft blocks Select in the foot and hold menu but a tap opens the item",
			not foot_has("Select") and not parked_chip.hold and parked_chip.click == "kit-row=" .. long.stamp .. ":1"
			and not long.selecting and not long.write.picked)
		local columns = long.model.columns
		long.model.columns = {}
		local function phone_control(act)
			local foot = View.footer(long)[1]
			local bar = by_key(foot, "kbar")
			return bar and not bar.p.class:find("kit-only-dk", 1, true) and any_node(bar, function(p)
				return p.actions and p.actions.click == act and not (p.class or ""):find("kit-only-dk", 1, true)
			end)
		end
		check("without a sphere the phone keeps both parked draft controls", phone_control("kit-w-resume") and phone_control("kit-w-discard"))
		long.write.parked = nil
		long.model.columns = columns
		check("Select starts beside the sphere", foot_has("Select") and foot_has("alpha"))
		Kit.act(long, "kit-chip-select")
		check("Select hides the sphere and changes taps to picks", foot_has("Done") and not foot_has("alpha")
			and chip_actions(long, 1).click == "kit-chip-pick=" .. long.stamp .. ":1")
		Kit.act(long, "kit-chip-pick", long.stamp .. ":1")
		Kit.act(long, "kit-chip-pick", long.stamp .. ":2")
		check("the selection offers Move and Delete", foot_has("2 selected") and foot_has("Move to…") and foot_has("Delete"))
		-- A pick that cannot move keeps the verbs for the others and says which one stays.
		long.model.items[3].owner = { kind = "package" }
		Kit.act(long, "kit-chip-pick", long.stamp .. ":3")
		local mixed_delete = any_node({ c = View.footer(long) }, function(p)
			return p.actions and p.actions.click == "kit-w-picks-delete=" .. long.stamp .. ":1,2"
		end)
		local locked = any_node(View.body(long, nil, phone), function(p)
			return p.key == "c3" and (p.class or ""):find("is-blocked", 1, true) ~= nil and (p.title or ""):find("Cannot move: Installed by omp", 1, true) ~= nil
		end)
		check("one pick that cannot move leaves Move and Delete for the others and marks that chip",
			foot_has("3 selected") and foot_has("1 cannot move") and foot_has("Move to…") and mixed_delete and locked)
		Kit.act(long, "kit-chip-pick", long.stamp .. ":3")
		long.model.items[3].owner = nil
		-- Closing the Move sheet (esc, the phone's pull) closes the sheet alone: Select and its picks stay.
		Kit.act(long, "kit-w-picks-move")
		Kit.key(long, { name = "escape" })
		check("closing the Move sheet keeps Select and its picks", long.write.form == nil and long.selecting
			and #long.write.picked == 2 and foot_has("2 selected"))
		Kit.act(long, "kit-chip-clear")
		check("Done clears the picks", long.write.picked == nil and foot_has("Select"))
		Kit.act(long, "kit-chip-select", long.stamp .. ":3")
		check("hold Select picks that chip", foot_has("1 selected"))
		Kit.key(long, { name = "escape" })
		check("Escape ends selection", foot_has("Select") and long.write.picked == nil)
		Kit.act(long, "kit-not-loaded")
		Kit.act(long, "kit-find")
		Kit.key(long, { name = "f", text = "far" })
		Kit.progress(long)
		check("Find opens Not loaded to show its match", visible(by_key(View.body(long, nil, phone), "not-loaded"), "far"))
		Kit.act(long, "kit-find-clear")
		Kit.act(long, "kit-find-close")
		Kit.act(long, "kit-column", "1")
		Kit.act(long, "kit-not-loaded")
		Kit.progress(long)
		local only = View.body(long, nil, phone)
		check("with one sphere chosen, its 'does not get' group feeds Not loaded", long.only == true
			and visible(by_key(only, "not-loaded"), "far") and visible(by_key(only, "not-loaded"), "beta"))
		Kit.leave(long)

		-- The Shelf's items are off everywhere: that alone keeps no item out of its fold.
		local shelf = scan(4248)
		shelf.items, shelf.columns[1].cells = {}, {}
		table.insert(shelf.bundles, { kind = "shelf", path = "/shelf", owner = { kind = "unmanaged" } })
		for i = 1, 21 do
			table.insert(shelf.items, { name = string.format("x%02d", i), kind = "skill", bundle = "/shelf", path = "/shelf/skills/x" .. i .. "/SKILL.md" })
		end
		local shelved = page_with(shelf)
		local folded
		for _, row in shelved.rows do if row.more then folded = row.more end end
		check("a long Shelf keeps its fold", folded == 9)
		Kit.leave(shelved)
	end
	local both = scan(4245)
	both.columns[1].cells["4"] = { state = "closed", reason = "Shadowed by ~/.omp/agent/skills/annotation" }
	local twin = page_with(both)
	check("a lost learned skill is in both lists", twin.new == 1 and twin.faults == 1)
	local twin_phone = { cols = 46, rows = 40 }
	local notices = by_key(View.body(twin, nil, twin_phone), "notice-list")
	check("the phone's Needs you shows a lone fault as its entry, and the new skills' review",
		notices ~= nil and visible(notices, "Needs you") and visible(notices, "annotation")
		and not visible(notices, "1 fault") and visible(notices, "1 new learned skill"))
	check("the lone fault's hold menu opens the review that holds Dismiss", any_node(notices, function(p)
		for _, row in (p.key ~= "ny-new" and p.actions and p.actions.hold) or {} do if row.id == "kit-review=fault" then return true end end
		return false
	end))
	local function badge(phone_too)
		for _, node in View.footer(twin) do
			if any_node(node, function(p) return p.key == "review-new" and (p.class or ""):find("kit-rc", 1, true) ~= nil
				and ((p.class or ""):find("kit-ch-dk", 1, true) == nil) == phone_too end) then return true end
		end
		return false
	end
	check("the sphere row keeps its review marks for a narrow Mac pane only", badge(false) and not badge(true))
	Kit.act(twin, "kit-group-phone")
	local bundles = by_key(View.body(twin, nil, twin_phone), "notice-list")
	local lines = 0
	local function count_lines(node)
		if node.p and (node.p.class or ""):find("is-line", 1, true) and visible(node, "annotation") then lines += 1 end
		for _, child in node.c or {} do count_lines(child) end
	end
	count_lines(View.body(twin, nil, twin_phone))
	check("grouped by bundle, the fault still shows once", bundles ~= nil and visible(bundles, "annotation") and lines == 1)
	Kit.act(twin, "kit-review", "fault")
	local review = View.body(twin, nil, twin_phone)
	local head = by_key(review, "review-head")
	local close = by_key(head, "close")
	check("an open review has a head with its name and ×, and no Needs you",
		head ~= nil and visible(head, "Faults · 1") and close ~= nil and close.p.actions.click == "kit-review=fault"
		and by_key(review, "notice-list") == nil)
	Kit.act(twin, "kit-find")
	Kit.key(twin, { name = "z", text = "zzz-no-item" })
	Kit.progress(twin)
	check("during Find the review's head counts the matches", visible(by_key(View.body(twin, nil, twin_phone), "review-head"), "Faults · 0 of 1"))
	Kit.act(twin, "kit-find-clear")
	Kit.act(twin, "kit-find-close")
	Kit.progress(twin)
	Kit.act(twin, "kit-review", "fault")
	check("its × goes back to the bundles", twin.review == nil and by_key(View.body(twin, nil, twin_phone), "notice-list") ~= nil)
	Kit.act(twin, "kit-group-phone")
	Kit.act(twin, "kit-review", "new")
	Kit.act(twin, "kit-seen", twin.stamp .. ":4")
	Kit.progress(twin)
	check("leaving it as a learned skill keeps its fault", twin.new == 0 and twin.faults == 1)
	Kit.act(twin, "kit-review", "fault")
	Kit.act(twin, "kit-seen", twin.stamp .. ":4")
	Kit.progress(twin)
	check("leaving the fault clears it", twin.faults == 0)
	Kit.leave(twin)

	local old = page_with(scan(4243), { review = true })
	check("a review saved before the split opens the learned list", old.review == "new")
	Kit.leave(old)
	table.clear(requests)
	table.clear(timers)
end

do
	local terrain = {}
	local tour_api = { kv = {
		get = function(k) return terrain[k] end,
		set = function(k, v) terrain[k] = v end,
	} }
	local wide, phone = { cols = 150, rows = 45 }, { cols = 45, rows = 45 }
	local function visit(saved)
		local page = Kit.init({}, tour_api, saved, { reveal = function() end })
		Kit.enter(page)
		return page
	end
	local function click(page, act)
		return Kit.event(page, { ev = "action", act = act })
	end
	local recovering = visit({ recover_id = "pending" })
	local drafting = visit({ write = { request = { op = "move" }, plan = { id = "move", phase = "planned" } } })
	check("the first visit leaves unfinished work in front of the tour",
		not sheet_or_item(recovering, phone) and not sheet_or_item(drafting, wide))
	drafting.model = { columns = {} }
	drafting.write.form = { kind = "edit", item = "old" }
	check("a stored model cannot open an old editor before Kit becomes active", not sheet_or_item(drafting, wide))

	local page = visit()
	local function sphere() return { index = 1, name = "alpha", checked = true, count = 2, tokens = 100, mcp = 0 } end
	check("the first visit's tour waits for the scan", not sheet_or_item(page, phone))
	page.model = { columns = {} }
	check("and for the first sphere", not sheet_or_item(page, phone))
	page.model = { columns = { sphere() }, managed_on = "studio" }
	check("and stays off in a Kit that this host only reads", not sheet_or_item(page, phone))
	page.model = { columns = { sphere() } }
	page.callbacks.read_only = function() return true end
	check("and while the spheres file is edited by hand", not sheet_or_item(page, phone))
	page.callbacks.read_only = nil
	check("the first visit with a sphere shows the tour", visible(sheet_or_item(page, phone), "What Kit shows"))
	check("Next explains the learned review",
		click(page, "kit-tour-next") and visible(sheet_or_item(page, wide), "New learned skills"))
	Kit.key(page, { name = "right" })
	check("Right explains moving skills", visible(sheet_or_item(page, phone), "Move to…"))
	Kit.key(page, { name = "left" })
	check("Left returns to the preceding step", visible(sheet_or_item(page, phone), "New learned skills"))
	Kit.key(page, { name = "escape" })
	check("Escape returns to Kit and another visit does not show the tour",
		not sheet_or_item(page, phone) and not sheet_or_item(visit(), wide))

	page.model = nil
	click(page, "kit-display")
	check("Kit display has the Kit hint during load", visible(View.floating(page), "Kit hint"))
	click(page, "kit-info")
	check("the Kit hint has the legend during load", visible(sheet_or_item(page, phone), "Gets the item"))
	page.model = { columns = { { index = 1, name = "alpha", checked = true, count = 2, tokens = 100, mcp = 0 } } }
	check("the Kit hint explains the marks and shows no sphere counts", visible(sheet_or_item(page, phone), "Gets the item")
		and not visible(sheet_or_item(page, phone), "2 items") and not visible(sheet_or_item(page, phone), "Sphere counts"))
	click(page, "kit-tour-show")
	check("the Kit hint restarts the tour", visible(sheet_or_item(page, wide), "What Kit shows"))
	click(page, "kit-tour-next")
	click(page, "kit-tour-next")
	click(page, "kit-tour-next")
	check("Done returns to Kit without reopening the hint", not sheet_or_item(page, wide))
end

do
	local raw = scan(1)
	local secret = "fixture-value-no-page-should-have"
	local opened
	local budget = "32000"
	local function notice(kind, index, fields)
		fields.kind, fields.path = kind, raw.items[index].path
		table.insert(raw.notices, fields)
	end
	notice("broken-skill", 1, { category = "blank-description", action = { label = "Open skill" } })
	raw.columns[1].cells["1"] = nil
	notice("rule-secret", 2, { line = 17, category = "credential-token", value = secret, action = { label = "Review rule" } })
	-- Not a secret keeps the file's mtime: the notice returns once the file changes.
	raw.items[2].mtime = 7
	notice("learned-skill", 4, { sphere = "alpha", skill = "annotation", message = "Learned in projects in alpha", action = { label = "Review move" } })
	table.insert(raw.items, { name = "preview-tools", kind = "mcp", path = "/home/alpha/.agents/mcp.json", bundle = "/home/alpha/.agents" })
	raw.columns[1].cells["6"] = { state = "open" }
	notice("mcp-start-failure", 6, { name = "preview-tools", message = secret, action = { label = "View error" } })
	raw.startBudget = 32000
	raw.contextCosts = { { sphere = "alpha", skills = 4, descriptionTokens = 896, startTokens = 32800, estimateOnly = true } }
	table.insert(raw.notices, { kind = "high-context-cost", sphere = "alpha", startTokens = 32800, startBudget = 32000, estimateOnly = true,
		action = { label = "View in Kit" } })
	local page = Kit.init({}, api, nil, {
		render = function() end, focus = function() end, reveal = function() end,
		budget = function() return budget end, set_budget = function(value) budget = value end,
		open = function(path) opened = path end, save = function() return true end,
	})
	open_page(page)
	local budget_arg = table.find(requests[1].argv, "--start-budget")
	check("the first Kit scan passes the selected start budget", budget_arg and requests[1].argv[budget_arg + 1] == "32000")
	finish(raw)
	drain_secrets()
	local cx = { cols = 145, rows = 45 }
	local function has(node, text, seen)
		if type(node) == "string" then return node:find(text, 1, true) ~= nil end
		if type(node) ~= "table" then return false end
		seen = seen or {}
		if seen[node] then return false end
		seen[node] = true
		for k, value in node do if has(k, text, seen) or has(value, text, seen) then return true end end
		return false
	end
	local body = View.body(page, nil, cx)
	-- A blank description is fixed in Kit: the row's verb opens the item with the caret in Description.
	check("a blank description's row leads with Fix, not Open skill", has(body, "kit-w-row-fix=" .. page.stamp .. ":1") and not has(body, "Open skill"))
	check("a possible secret's row opens its file at its line, and offers Not a secret",
		has(body, "Open line 17") and has(body, "kit-proactive-line=" .. page.stamp .. ":2") and has(body, "Not a secret"))
	-- Not a secret sets the notice aside at once; Undo in the foot brings it back, with no CLI call.
	local calls = #requests
	Kit.act(page, "kit-secret-no", page.stamp .. ":2:2")
	check("Not a secret hides the notice and names itself beside Undo",
		not has(View.body(page, nil, cx), "Open line 17") and has(View.footer(page), "Mark " .. raw.items[2].name .. " as not a secret"))
	Kit.act(page, "kit-undo-local")
	check("Undo of Not a secret brings the notice back without a write", has(View.body(page, nil, cx), "Open line 17")
		and not has(View.footer(page), "as not a secret") and #requests == calls)
	-- A full record (512) evicts its oldest entry for a new set-aside; Undo puts that entry back too.
	local full = {}
	for i = 1, 512 do full["old\t" .. i] = 100 + i end
	kv.kit_faults_left_v1, kv["kit_faults_left_v1~w"] = full, { w = "other", n = 4 }
	Kit.act(page, "kit-secret-no", page.stamp .. ":2:2")
	local function size(t) local n = 0; for key in t do if key ~= "~ids" then n += 1 end end; return n end
	local stored = kv.kit_faults_left_v1
	check("a set-aside on a full record evicts the oldest entry", size(stored) == 512 and stored["old\t1"] == nil
		and stored[Model.notice_key(page.model.row_notices[2])] == 7)
	Kit.act(page, "kit-undo-local")
	stored = kv.kit_faults_left_v1
	check("Undo of that set-aside restores the evicted entry and drops the new one", size(stored) == 512 and stored["old\t1"] == 101
		and stored[Model.notice_key(page.model.row_notices[2])] == nil)
	kv.kit_faults_left_v1 = nil
	Kit.act(page, "kit-proactive-line", page.stamp .. ":2")
	check("Open line opens the rule at its line", opened == raw.items[2].path .. ":17")
	Kit.act(page, "kit-proactive", page.stamp .. ":1")
	check("Open skill opens the manifest represented by the row", opened == raw.items[1].path)
	Kit.act(page, "kit-proactive", page.stamp .. ":2")
	local panel = sheet_or_item(page, cx)
	check("rule review shows the line and category, not the match", has(panel, "17") and has(panel, "Credential token") and not has(panel, secret))
	check("neither the live Kit state nor its saved page-state payload holds the match", not has(page, secret) and not has(Kit.save(page), secret))
	Kit.key(page, { name = "escape" })
	check("an MCP failure has a row action", has(body, "View error"))
	Kit.act(page, "kit-proactive", page.stamp .. ":4")
	local mcp = sheet_or_item(page, cx)
	check("MCP review shows the server and file, not the error payload",
		has(mcp, "preview-tools") and has(mcp, "~/alpha/.agents/mcp.json") and not has(mcp, secret))
	Kit.key(page, { name = "escape" })
	check("the Spheres panel compares estimated start tokens with the budget",
		has(body, "4 skills · ≈32.8k / 32k") and has(body, "4 skills · ≈896 description tokens · ≈32.8k / 32k budget")
		and has(body, "Items only, no probe") and not has(body, "View in Kit"))
	local function marked(node, pred)
		if not node then return false end
		if pred(node) then
			return string.find(node.p.attrs["aria-label"], "High context cost, ≈32.8k / 32k budget", 1, true) ~= nil
				and any_node(node, function(p) return p.name == "warn" end)
		end
		for _, child in node.c or {} do if marked(child, pred) then return true end end
		return false
	end
	check("a sphere over its budget is marked on its table heading and on the list's sphere name, with its numbers",
		marked(View.body(page, nil, cx), function(n) return n.p.actions ~= nil and n.p.actions.click == "kit-column=1" end)
			and marked({ p = {}, c = View.footer(page) }, function(n) return n.p.actions ~= nil and n.p.actions.click == "kit-cost=pick" end))
	Kit.act(page, "kit-cost")
	local sheet = sheet_or_item(page, cx)
	check("the Spheres sheet gives the costly sphere one row and no separate warning line",
		has(sheet, "4 skills · ≈32.8k / 32k") and not has(sheet, "View in Kit"))
	Kit.act(page, "kit-proactive-close")
	Kit.act(page, "kit-cost")
	Kit.act(page, "kit-sphere", "alpha")
	check("a costly sphere's row shows that sphere", page.column_name == "alpha" and page.proactive_panel == nil)
	Kit.act(page, "kit-column", "1")
	check("a sphere's heading shows its breakdown", page.only and page.column_name == "alpha")
	check("a broken item stays beside its attached bundle even when omp does not load it",
		has(View.body(page, nil, cx), "kit-w-row-fix=" .. page.stamp .. ":1"))
	Kit.act(page, "kit-proactive", page.stamp .. ":3")
	check("Review move asks Kit for the suggested destination", table.find(requests[1].argv, "plan")
		and inputs.request.op == "file-in" and inputs.request.learnedSphere == "alpha")
	finish({ version = 1, phase = "planned", id = "learned-draft", effect = "preview", op = "move", selection = { raw.items[4] },
		destination = "/home/alpha/.agents", lostReach = { "beta", "Other" }, shadowing = { "/home/alpha/other/annotation/SKILL.md" } })
	local move = sheet_or_item(page, cx)
	check("move review names the spheres that lose the skill and the paths that shadow it",
		has(move, "No longer loads in") and has(move, "beta, Other") and has(move, "~/alpha/other/annotation/SKILL.md"))
	Kit.act(page, "kit-w-apply", "learned-draft:preview")
	check("Apply uses the reviewed journal effect", page.recover_id == "learned-draft" and table.find(requests[1].argv, "preview"))
	finish({ version = 1, phase = "done", id = "learned-draft", op = "move" })
	finish(scan(1))
	Kit.act(page, "kit-w-undo", "learned-draft")
	check("Undo uses the move journal", table.find(requests[1].argv, "undo") and table.find(requests[1].argv, "learned-draft"))
	finish({ version = 1, phase = "done", id = "undo-draft", parent = "learned-draft", op = "move" })
	finish(scan(1))
	Kit.act(page, "kit-display")
	local settings = View.floating(page)
	check("Kit display shows the standalone budget options", has(settings, "Start budget: 16k") and has(settings, "Start budget: Off"))
	Kit.act(page, "kit-start-budget", "off")
	budget_arg = table.find(requests[1].argv, "--start-budget")
	check("turning the budget off updates a fresh scan", budget_arg and requests[1].argv[budget_arg + 1] == "off")
	local off_scan = scan(1)
	off_scan.contextCosts = raw.contextCosts
	finish(off_scan)
	local no_budget = View.body(page, nil, cx)
	check("Off keeps the description estimate without a comparison or warning",
		has(no_budget, "description tokens") and not has(no_budget, "/ 32k budget") and not has(no_budget, "High context cost"))
end

do
	local Arena = require("../lib/kit_arena")
	local probes, argv
	local reg = [[{"version":2,"owner":"tools","spheres":[{"name":"alpha","projects_folder":"/tmp/a"},{"name":"beta","projects_folder":"/tmp/b"},{"name":"delta","projects_folder":"/tmp/d"},{"name":"epsilon","projects_folder":"/tmp/e"}]}]]
	local entries = {
		["/tmp/a/one"] = { at = 2, ok = true, total = 33000, baseline = 15000 },
		["/private/tmp/a/one"] = { at = 1, ok = true, total = 55000, baseline = 14000 },
		["/tmp/a/two"] = { at = 1, ok = true, total = 39000, baseline = 13000 },
		["/private/tmp/a/two"] = { at = 3, ok = false, total = 21000, baseline = 13000 },
		["/tmp/a/busy"] = { at = 3, ok = true, total = 70000, busy = true },
		["/tmp/b/one"] = { at = 1, ok = true, total = 36000, baseline = 42000 },
		["/tmp/c/one"] = { at = 1, ok = true, total = 44000 },
		["/tmp/d/old"] = { at = 1, ok = true, total = 33700, baseline = 29500, omp = "19.4.9" },
		["/tmp/d/none"] = { at = 9, ok = true, total = 50000 },
		["/tmp/d/small"] = { at = 2, ok = true, total = 23000, baseline = 21700, omp = "19.10.0" },
		["/tmp/d/large"] = { at = 2, ok = true, total = 26500, baseline = 21700, omp = "19.10.0" },
		["/tmp/e/old"] = { at = 1, ok = true, total = 34000, baseline = 29500, omp = "19.4.9" },
	}
	getfenv(Arena.init).tern = {
		plugin = { id = "simul", dir = "/simul" },
		getenv = function() return nil end,
		kv = { get = function(k) return if k == "probes_v1" then { schema = 1, projects = entries } else nil end },
		json = { encode = function(input) probes = input; return "{}" end },
		process = { run = function(args) argv = args end },
	}
	local st = Arena.init({ ui = {}, settings = { start_budget = "24000" },
		list = { focus_home = "/home", focus_spheres_file = reg } }, nil)
	open_page(st)
	local i = table.find(argv, "--start-budget")
	check("the Arena scan forwards Simul's start budget", i and argv[i + 1] == "24000")
	check("the Arena sends the largest current project start per sphere without copying probe contents",
		table.find(argv, "--start-probes") and probes.alpha.startTokens == 39000 and probes.alpha.baseTokens == 13000
			and probes.beta.startTokens == 36000 and probes.beta.baseTokens == nil
			and probes.Other == nil)
	check("a start from an older omp does not count beside a newer one, however large",
		probes.delta.startTokens == 26500 and probes.delta.baseTokens == 21700)
	check("a sphere measured only with an older omp keeps that start", probes.epsilon.startTokens == 34000)
end

do
	local Waiting = require("../lib/new_kit_waiting")
	local Form = require("../lib/v_new")
	local Json = require("./helpers/json")
	local cwd = "/fixture/ap"
	local ui = { view = "agents", lane = "needs", cursor = {}, drafts = {},
		sheet = { kind = "new", step = 2, form = { cwd = cwd, prompt = { text = "Check this project", cursor = 0 } } } }
	local ctx = { ui = ui, settings = {}, now = os.time() }
	local finish_waiting, source_verb
	local source_id = "11111111-1111-1111-1111-111111111111"
	local api = {
		plugin = { id = "simul", dir = "/simul" },
		getenv = function() return nil end,
		timer = function() end,
		json = { decode = Json.decode, encode = function(input)
			assert(input.id == source_id)
			return '{"id":"' .. input.id .. '"}'
		end },
		process = { run = function(args, _, done)
			if table.find(args, "source") then source_verb = args[#args - 2]; return end
			assert(table.find(args, "waiting-updates") and table.find(args, cwd))
			finish_waiting = done
		end },
	}
	local env = getfenv(Waiting.sync)
	env.tern = api
	local roster = { ui = ui, cx = { render = function() end } }
	local function text(node, expected)
		if node.p and node.p.text == expected then return true end
		for _, child in node.c or {} do if text(child, expected) then return true end end
		return false
	end
	Waiting.sync(roster)
	-- Output from bin/simul kit waiting-updates for one pending attachment, with the fixture root shortened.
	local reply = [[{"count":1,"notices":[{"kind":"update","bundle":"/fixture/a","sphere":null,"urgency":"review","message":"Update available","action":{"verb":"review","label":"Review update","request":{"id":"11111111-1111-1111-1111-111111111111"}}}]}]]
	finish_waiting({ status = 0, stdout = reply })
	local form = Form.form(ctx)
	check("the new-agent form shows waiting updates from the engine reply",
		text(form, "1 update waiting") and text(form, "Review") and text(form, "Start anyway"))

	local st = Kit.init(ui, api, nil, { focus = function() end, reveal = function() end, render = function() end })
	st.active, st.model, st.sources.by_id[source_id] = true, {}, {}
	local cx, frame = { cols = 140, rows = 45 }, function() end
	local renamed = reply:gsub('"kind":"update"', '"kind":"renamed"'):gsub('"verb":"review"', '"verb":"follow"')
		:gsub('"label":"Review update"', '"label":"Follow rename"')
	Waiting.event(roster, { ev = "action", act = "new-kit-review" }, frame)
	finish_waiting({ status = 0, stdout = renamed })
	local function follow(node)
		if node.p and node.p.title == "Follow rename" then return node.p.actions.click end
		for _, child in node.c or {} do
			local action = follow(child)
			if action then return action end
		end
	end
	-- While these sheets are up, nothing behind them takes a key or shows a hint.
	local modal = require("../lib/modal")
	check("the Kit updates sheet is modal", Waiting.shown(ui) and modal(roster))
	local Setup = require("../lib/spheres_editor")
	local setup = Setup.setup
	Setup.setup = function() return { editor = { sheet = {} } } end
	check("the Spheres setup sheet is modal", modal({ ui = { view = "agents", cursor = {} } }))
	Setup.setup = setup
	local action = follow(Waiting.layer(ui))
	check("the launch review uses the candidate's Follow rename label", action ~= nil)
	Waiting.event(roster, { ev = "action", act = action }, frame)
	finish_waiting({ status = 0, stdout = renamed })
	Waiting.sync(roster)
	check("Follow rename stages the rename rather than a normal update", source_verb == "follow")
	env.tern = nil
end

do
	local next_url = "https://github.com/vercel/next.js.git"
	local hint = { tag = "v16.5.1", prefix = ".agents/skills" }
	local function stack(sphere, dep, source, project)
		return { kind = "stack-skills", sphere = sphere, bundle = "/home/" .. sphere .. "/.agents",
			project = project, dependency = dep, packageVersion = "16.5.1", message = dep .. " 16.5.1",
			skills = { { name = "router", path = project .. "/node_modules/router/skills/router/SKILL.md" } },
			action = { label = "Review skills", request = if source then { input = source, sourceHint = hint } else nil } }
	end
	local raw = scan(1)
	raw.sourceSupport = true
	table.insert(raw.bundles, { kind = "sphere", path = "/home/gamma/.agents", exists = false })
	table.insert(raw.columns, { name = "gamma", project = "/home/gamma", checked = true, cells = {} })
	raw.columns[1].cells["1"] = { state = "open" }
	raw.notices = {
		stack("alpha", "next", next_url, "/home/alpha/site"), stack("beta", "next", next_url, "/home/beta/store"),
		stack("gamma", "next", next_url, "/home/gamma/docs"), stack("beta", "@tanstack/router", nil, "/home/beta/store"),
		{ kind = "unused-skill", sphere = "alpha", path = raw.items[1].path, skill = raw.items[1].name,
			message = "Not read in 30 days", action = { label = "Deny in that sphere" } },
	}
	local installed_bundle, installed_id = "/home/kit/bundles/router", "11111111-1111-4111-8111-111111111111"
	raw.notices[6] = stack("gamma", "@tanstack/router", nil, "/home/gamma/docs")
	raw.notices[6].existingBundle, raw.notices[6].existingSource = installed_bundle, installed_id
	raw.notices[7] = stack("gamma", "next", next_url, "/home/gamma/other")
	raw.notices[7].action.request.sourceHint = { tag = "v16.6.0", prefix = hint.prefix }
	raw.notices[7].message = "next 16.6.0"
	local opened
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end,
		open = function(path) opened = path end, save = function() return true end })
	local cx = { cols = 145, rows = 45 }
	local function node(root, check_props)
		if not root then return nil end
		if root.p and check_props(root.p) then return root.p end
		for _, child in root.c or {} do
			local found = node(child, check_props)
			if found then return found end
		end
	end
	local function text(root, value)
		return node(root, function(p) return p.text == value end)
	end
	local function click(act)
		Kit.event(page, { ev = "action", act = act })
	end
	local function notice(i)
		click("kit-proactive=" .. page.stamp .. ":" .. i)
	end
	open_page(page)
	finish(raw)
	finish({ version = 1, sources = {}, notices = {}, imports = {}, spheres = { "alpha", "beta", "gamma" } })
	local body = View.body(page, nil, cx)
	check("Kit shows a stack suggestion and its version without treating it or an unread skill as a fault",
		text(body, "Next.js skills for 3 spheres") and text(body, "next 16.5.1") and text(body, "Not read in 30 days") and page.faults == 0)
	check("a different version stays distinct and the deny names its sphere",
		text(body, "next 16.6.0") and node(body, function(p) return p.title == "Deny in alpha" end))

	notice(1)
	local paste = sheet_or_item(page, cx)
	check("Review skills fills Add source without fetching anything",
		node(paste, function(p) return p.head == "Add source" end) and text(paste, next_url) and #requests == 0)
	click("kit-s-resolve")
	check("Find skills supplies the version and folder for the exact suggested URL",
		inputs.request.input == next_url and inputs.request.sourceHint.tag == hint.tag and inputs.request.sourceHint.prefix == hint.prefix)
	Kit.event(page, { ev = "edit", id = "main.layer.scrim.kit-source.body.remote.editor",
		from = 0, to = 0, text = "x", cursor = 1, len = #next_url })
	check("a native edit cannot change the address while Find skills checks it", page.sources.form.input.text == next_url)
	finish({ version = 1, refused = "The source folder is not at this revision" })
	click("kit-s-local-skills")
	check("a refused source keeps the local skill files available", text(sheet_or_item(page, cx), "router") and #requests == 0)
	click("kit-proactive-close")
	notice(1)
	Kit.key(page, { name = "x", text = "x" })
	click("kit-s-resolve")
	check("editing the suggested URL discards the version and folder hint", inputs.request.input ~= next_url and inputs.request.sourceHint == nil)
	finish({ version = 1, refused = "No source at this address" })
	click("kit-s-close")
	notice(1)
	click("kit-s-resolve")
	finish({ version = 1, candidate = "candidate", name = "Next.js", commit = "d98b4c1", selected = "skills/next", fellBack = true,
		skills = { { name = "next", path = "skills/next", files = {} } },
		suggestedSpheres = {
			{ sphere = "alpha", projects = { "/home/alpha/site", "/home/alpha/blog" }, stacks = { "nextjs" } },
			{ sphere = "beta", projects = { "/home/beta/store" }, stacks = { "nextjs" } },
			{ sphere = "gamma", projects = { "/home/gamma/docs" }, stacks = { "nextjs" } },
			{ sphere = "missing", projects = { "/home/old/past" }, stacks = { "nextjs" } },
		} })
	local scopes = sheet_or_item(page, cx)
	check("the skill list tells the reader when the source uses its default branch",
		text(scopes, "Kit could not find the requested version. These skills come from the default branch."))
	check("one screen holds the named skill and the matched spheres, ticked beside their matching projects",
		node(scopes, function(p) return p.title == "next" and p.attrs["aria-checked"] == "true" end)
			and node(scopes, function(p) return p.title == "alpha" and p.attrs["aria-checked"] == "true" end)
			and text(scopes, "Next.js: site, blog") and node(scopes, function(p) return p.title == "Add" end))
	click("kit-s-sphere=beta")
	click("kit-s-next")
	check("Add sends only the current choices",
		#requests == 1 and table.find(requests[1].argv, "add")
			and table.concat(inputs.request.spheres, ",") == "alpha,gamma")
	local function add_draft(id, surprises)
		return { version = 1, draft = { id = id, op = "source-add", phase = "planned", effect = id .. "-effect", warnings = {},
			surprises = surprises, source = { id = "next-source", name = "Next.js", commit = "d98b4c1", bundle = "/home/kit/bundles/next",
				spheres = { "alpha", "gamma" }, skills = { { name = "next", path = "skills/next", files = {} } } } } }
	end
	finish(add_draft("add-surprise", { "next has a script: run.sh" }))
	local review = sheet_or_item(page, cx)
	check("a surprise keeps the draft: it names the surprise first and waits for Apply",
		node(review, function(p) return p.head == "Add source draft" end) and text(review, "next has a script: run.sh")
			and node(review, function(p) return p.title == "Apply" end) and #requests == 0)
	click("kit-s-back")
	check("Back closes the draft", #requests == 1 and table.find(requests[1].argv, "close"))
	finish({ version = 1, closed = true })
	click("kit-s-close")

	-- Add source keeps a typed Source closed without Find skills, for its own target.
	local function source_text()
		return node(sheet_or_item(page, cx), function(p) return p.role == "kit-in-m" end).text
	end
	local typed = "acme/release-skills"
	click("kit-s-new")
	Kit.key(page, { name = "a", text = typed })
	Kit.key(page, { name = "escape" })
	check("esc closes Add source with typed text", page.sources.form == nil)
	page.write.picked = { "a" }
	Kit.act(page, "kit-s-detail", "any")
	check("a source's button beside picks says to clear them", page.sources.form == nil and page.write.error == "Clear the picks first")
	page.write.error, page.write.parked = nil, { kind = "new-bundle" }
	Kit.act(page, "kit-s-detail", "any")
	check("beside a draft set aside it adds no error that cannot close", page.write.error == nil)
	page.write.error = "Undo refused"
	Kit.act(page, "kit-w-clear")
	check("a refused Undo's sheet closes beside a draft set aside, which stays", page.write.error == nil
		and page.write.parked ~= nil and page.write.picked ~= nil)
	Kit.act(page, "kit-w-clear")
	check("with no error the draft set aside still holds the picks", page.write.picked ~= nil)
	page.write.picked, page.write.parked = nil, nil
	click("kit-s-new")
	check("Add source reopens with the typed Source and the caret at its end",
		source_text() == typed and page.sources.form.input.cursor == #typed)
	click("kit-s-close")
	notice(1)
	check("a stack suggestion opens with its own Source, not the Add source draft", source_text() == next_url)
	click("kit-s-close")
	click("kit-s-new")
	click("kit-s-resolve")
	finish({ version = 1, refused = "No source at this address" })
	click("kit-s-close")
	click("kit-s-new")
	check("a refused Find skills keeps the draft", source_text() == typed)
	click("kit-s-resolve")
	finish({ version = 1, candidate = "acme", name = "Release skills", commit = "a1b2c3d",
		skills = { { name = "release", path = "skills/release", files = {} } } })
	click("kit-s-close")
	click("kit-s-new")
	check("Find skills that resolves clears the draft", source_text() == "")
	click("kit-s-close")

	click("kit-column=3")
	check("the suggestion has a row even when the selected sphere has no bundle folder",
		text(View.body(page, nil, cx), "Next.js skills for 3 spheres"))
	click("kit-column=2")
	notice(4)
	local local_review = sheet_or_item(page, cx)
	check("the local package route opens a review without fetching or adopting anything",
		text(local_review, "router") and text(local_review, "@tanstack/router 16.5.1") and #requests == 0)
	click("kit-proactive-skill=1")
	check("local review opens only the selected skill file", opened == raw.notices[4].skills[1].path)
	click("kit-proactive-close")
	notice(5)
	check("a delayed unused action from another sphere cannot start a draft",
		not text(View.body(page, nil, cx), "Not read in 30 days") and #requests == 0)
	click("kit-column=1")
	notice(5)
	check("Deny plans the deny of the exact skill and sphere",
		#requests == 1 and table.find(requests[1].argv, "plan") and inputs.request.op == "deny"
			and inputs.request.path == raw.items[1].path and table.concat(inputs.request.spheres, ",") == "alpha")
	finish({ version = 1, id = "deny", op = "deny", phase = "planned", effect = "checked", surprises = {},
		before = { projects = {} }, after = { projects = {} }, selection = { raw.items[1] }, steps = {}, warnings = {},
		reach = { item = "skill:publish-manual", spheres = { { sphere = "alpha", before = { open = true }, after = { open = false } } }, copies = {} } })
	check("with no surprise the suggested deny applies at once, as its cell does",
		#requests == 1 and table.find(requests[1].argv, "apply") and table.find(requests[1].argv, "deny"))
	finish({ version = 1, id = "deny", op = "deny", phase = "done" })
	while requests[1] do finish(raw) end
	click("kit-column=3")
	-- The Mac's button (the phone's loadout line names the verb on a span; its whole line is the control).
	local use = node(View.body(page, nil, cx), function(p) return p.title == "Use in gamma" and p.actions ~= nil end)
	check("an installed source offers Use in the suggested sphere", use and use.actions.click)
	local function attach_draft(id, surprises)
		return { version = 1, draft = { id = id, op = "source-attach", phase = "planned", effect = id .. "-effect", warnings = {},
			surprises = surprises, source = { id = installed_id, name = "Router skills", bundle = installed_bundle, spheres = { "beta", "gamma" },
				attachSpheres = { "gamma" }, skills = { { name = "router", path = "skills/router", files = {} } } } } }
	end
	click(use.actions.click)
	check("Use in requests an attach draft for the existing source and one sphere, with no sheet",
		#requests == 1 and table.find(requests[1].argv, "attach") and inputs.request.id == installed_id
			and table.concat(inputs.request.spheres, ",") == "gamma" and View.sheet(page) == nil)
	finish(attach_draft("attach-surprise", { "gamma: router also loads from store" }))
	local attach = sheet_or_item(page, cx)
	check("a surprise opens the attach draft: the surprise, what the sphere will get, and Apply, without applying",
		text(attach, "gamma: router also loads from store") and text(attach, "Add to Also use") and text(attach, "Router skills")
			and text(attach, "router") and node(attach, function(p) return p.title == "Apply" end) and #requests == 0)
	click("kit-s-close")
	finish({ version = 1, closed = true })
	click(use.actions.click)
	-- The quiet Use in draws nothing, so it takes no tap or key that is not its own.
	click("kit-find")
	local find_open = page.find == true
	Kit.key(page, { name = "escape" })
	check("while a quiet Use in plans, a tap and a key still reach Kit", find_open and page.find == nil
		and page.sources.form and page.sources.form.quiet and #requests == 1)
	-- A pick made while it plans would be lost to the apply, so the draft opens instead.
	click("kit-w-pick=" .. page.stamp .. ":1")
	local held = page.write.picked and table.clone(page.write.picked)
	finish(attach_draft("attach-held", {}))
	click("kit-s-apply")
	local held_sheet = View.sheet(page)
	check("a pick made while Use in plans holds the apply: the draft opens, Apply says why it waits, and the pick stays",
		held and #requests == 0 and held_sheet and text(held_sheet, "Kit has picks or a change open. Close this, finish them, then tap Use in again")
			and page.write.picked and table.concat(page.write.picked, ",") == table.concat(held, ","))
	click("kit-s-close")
	check("that draft still closes", #requests == 1 and table.find(requests[1].argv, "close"))
	finish({ version = 1, closed = true })
	click("kit-w-pick=" .. page.stamp .. ":1")
	click(use.actions.click)
	finish(attach_draft("attach-draft", {}))
	check("Use in with no surprise applies at once, with the drafted effect and no sheet",
		#requests == 1 and table.find(requests[1].argv, "apply") and table.find(requests[1].argv, "attach-draft")
			and table.find(requests[1].argv, "attach-draft-effect") and View.sheet(page) == nil)
	finish({ version = 1, id = "attach-draft", op = "source-attach", phase = "done" })
	finish({ version = 1, sources = {}, notices = {}, imports = {}, spheres = { "alpha", "beta", "gamma" } })
	finish(scan(1))
	local undo = node({ c = View.footer(page) }, function(p) return p.title == "Undo" end)
	check("the attached source has an Undo control, and its line names what agents get",
		undo and undo.actions.click and text({ c = View.footer(page) }, "Also use Router skills in gamma · router"))
	click(undo.actions.click)
	check("Undo targets the attachment journal", #requests == 1 and table.find(requests[1].argv, "undo")
		and table.find(requests[1].argv, "attach-draft"))
	finish({ version = 1, id = "undo-attach", parent = "attach-draft", op = "undo-source-attach", phase = "done" })
	finish(scan(1))

	-- Add source with one skill and one suggested sphere: both start ticked, so Add is the only tap.
	click("kit-s-new")
	Kit.key(page, { name = "a", text = "vercel/next.js" })
	click("kit-s-resolve")
	finish({ version = 1, candidate = "candidate", name = "Next.js", commit = "d98b4c1",
		skills = { { name = "next", path = "skills/next", files = {} } },
		suggestedSpheres = { { sphere = "alpha", projects = { "/home/alpha/site" }, stacks = { "nextjs" } } } })
	check("one skill and one suggested sphere start ticked",
		page.sources.form.skills["skills/next"] and page.sources.form.spheres.alpha and not page.sources.form.spheres.gamma)
	click("kit-s-next")
	check("Add asks for the ticked skill and sphere", table.concat(inputs.request.spheres, ",") == "alpha"
		and table.concat(inputs.request.skills, ",") == "skills/next")
	finish(add_draft("add-direct", {}))
	check("an Add with no surprise applies at once, with the effect Kit drafted",
		#requests == 1 and table.find(requests[1].argv, "apply") and table.find(requests[1].argv, "add-direct")
			and table.find(requests[1].argv, "add-direct-effect"))
	finish({ version = 1, id = "add-direct", op = "source-add", phase = "done" })
	finish({ version = 1, sources = {}, notices = {}, imports = {}, spheres = { "alpha", "beta", "gamma" } })
	finish(scan(1))
	check("the sheet closes and the Undo line names the source, its spheres and its skill",
		page.sources.form == nil and text({ c = View.footer(page) }, "Add source Next.js in alpha, gamma · next")
			and node({ c = View.footer(page) }, function(p) return p.title == "Undo" end))
	click("kit-w-undo=add-direct")
	check("Undo takes the added source back", #requests == 1 and table.find(requests[1].argv, "undo")
		and table.find(requests[1].argv, "add-direct"))
	finish({ version = 1, id = "undo-add", parent = "add-direct", op = "undo-source-add", phase = "done" })
	finish(scan(1))

	-- Track a ref: a choice applies on its tap; the ref field applies on ⏎ or when the sheet closes.
	local pinned_id = "22222222-2222-4222-8222-222222222222"
	local function listing(ref)
		return { version = 1, notices = {}, imports = {}, spheres = { "alpha" }, sources = { { id = pinned_id, bundle = "/home/kit/bundles/docs",
			name = "Docs skills", remote = "https://example.org/docs.git", ref = ref, commit = "abcdef1234", skills = {}, spheres = { "alpha" },
			setting = "text" } } }
	end
	click("kit-s-import")
	finish(listing({ kind = "branch", name = "main" }))
	click("kit-s-close")
	local function import_field()
		return node(sheet_or_item(page, cx), function(p) return p.text == "Enter an absolute project folder path" end)
	end
	click("kit-s-import")
	finish(listing({ kind = "branch", name = "main" }))
	Kit.key(page, { name = "a", text = "projects/site" })
	check("a relative project folder says so at the field as it is typed, and Read lock waits", import_field() ~= nil
		and node(sheet_or_item(page, cx), function(p) return p.title == "Read lock" and (p.actions == nil or p.actions.click == nil) end) ~= nil)
	Kit.key(page, { name = "enter" })
	check("⏎ on a relative folder reads nothing", #requests == 0)
	click("kit-s-close")
	click("kit-s-detail=" .. pinned_id)
	click("kit-s-pin")
	local track = View.sheet(page)
	check("Track a ref opens on what the source tracks, with no Save", page.sources.form.tracking == "ref"
		and page.sources.form.input.text == "main" and node(track, function(p) return p.title == "Save" end) == nil)
	click("kit-s-track=commit")
	check("Pin commit applies on its tap", #requests == 1 and table.find(requests[1].argv, "pin") and inputs.request.ref == nil
		and inputs.request.id == pinned_id)
	finish({ version = 1, source = {} })
	finish(listing({ kind = "commit", name = "abcdef1234" }))
	check("the sheet returns to the source", page.sources.form.screen == "detail")
	click("kit-s-pin")
	Kit.event(page, { ev = "focus", id = "main.layer.scrim.kit-source.body.tracking-ref.editor" })
	Kit.key(page, { name = "v", text = "v9" })
	Kit.key(page, { name = "enter" })
	check("⏎ in the ref field applies the typed ref", #requests == 1 and inputs.request.ref == "v9")
	finish({ version = 1, refused = "No such ref: v9" })
	check("a refused ref shows its cause at the field and keeps the sheet",
		page.sources.form.screen == "pin" and page.sources.form.error_at == "ref"
			and node(View.sheet(page), function(p) return p.text == "No such ref: v9" end) ~= nil)
	Kit.key(page, { name = "backspace" })
	Kit.key(page, { name = "2", text = "2" })
	click("kit-s-close")
	check("closing the sheet applies a ref typed since", #requests == 1 and inputs.request.ref == "v2")
	finish({ version = 1, source = {} })
	finish(listing({ kind = "tag", name = "v2" }))
	check("the applied ref closes the sheet", page.sources.form == nil)

	Kit.leave(page)
end
do
	local caps = {}
	for _, hint in Keys.hints() do caps[hint.p.key] = hint.c[1].p.keys end
	check("the footer names the keys that Pick and Move use", caps.Pick[1] == "space" and #caps.Pick == 1
		and caps.Move[1] == "m" and #caps.Move == 1)
end
do
	local Presence = require("../lib/spheres_presence")
	local runs, got = {}, {}
	local host = {
		kv = { get = function() return "tern" end }, getenv = function() return nil end,
		json = { decode = function() return { plugins = {} } end },
		process = { run = function(_, _, done) table.insert(runs, done) end },
	}
	Presence.check(host, function(status) got.write = status end)
	Presence.check(host, function(status) got.arena = status end)
	for _, done in runs do done({ status = 0, stdout = "{}" }) end
	check("a second Spheres check still answers the Kit write that waits on the first",
		got.write == "Install Spheres" and got.arena == "Install Spheres")
end
do
	local Presence = require("../lib/spheres_presence")
	local function install(linked, status)
		local runs, reply = {}, nil
		Presence.install({
			kv = { get = function() return "tern" end }, getenv = function() return nil end,
			plugin = { dir = "/p/simul" },
			fs = { exists = function(path)
				return path == "/p/simul/spheres/plugin.toml" or (linked and path == "/plugins/spheres.path")
			end },
			process = { run = function(argv, _, done)
				table.insert(runs, table.concat(argv, " "))
				if argv[3] == "dir" then done({ status = 0, stdout = "/plugins\n" })
				else done({ status = status, stdout = "", stderr = "warning\nerror: copy failed\n" }) end
			end },
		}, function(err) reply = err end)
		return reply, runs
	end
	local err, runs = install(false, 0)
	check("Update Spheres installs the Spheres folder of this Simul over the old copy",
		err == nil and runs[2] == "tern plugin install /p/simul/spheres --force")
	err, runs = install(true, 0)
	check("a linked Spheres is left alone and says why", err == "Spheres is linked: update its folder" and #runs == 1)
	err = install(false, 1)
	check("a failed install keeps Tern's last error line for the control", err == "error: copy failed")
end
do
	local Presence = require("../lib/spheres_presence")
	local block = string.sub(require("../lib/spheres_view_kind"), #"spheres." + 1)
	-- `installed`: nil for no Spheres, else its version; `fresh`: whether it has this build's block.
	local function ensure(installed, fresh, files, opts)
		opts = opts or {}
		local runs, reply = {}, nil
		local function list()
			if installed == nil then return { plugins = {} } end
			return { plugins = { { id = "spheres", version = installed, status = "ready", host = true,
				blocks = { { id = "page" }, { id = if fresh then block else "page-c0" } } } } }
		end
		Presence.ensure({
			kv = { get = function() return "tern" end }, getenv = function() return nil end,
			plugin = { dir = "/p/simul", data = "/d" },
			json = { decode = function(text) return text end },
			fs = {
				exists = function(path)
					return path == "/p/simul/spheres/plugin.toml" or (opts.linked == true and path == "/plugins/spheres.path")
				end,
				read = function(path)
					if path == "/p/simul/spheres/plugin.toml" then return 'schema = 1\nid = "spheres"\nversion = "1.2.0"\n' end
					if files[path] then return files[path] end
					error("no file")
				end,
				write = function(path, text) files[path] = text end,
			},
			process = { run = function(argv, _, done)
				local verb = argv[3]
				table.insert(runs, verb)
				if verb == "list" then done({ status = 0, stdout = list() })
				elseif verb == "dir" then done({ status = 0, stdout = "/plugins\n" })
				else installed, fresh = "1.2.0", true; done({ status = 0, stdout = "", stderr = "" }) end
			end },
		}, function(status) reply = status end, { live = opts.live })
		return reply, table.concat(runs, " ")
	end
	local files = {}
	local status, runs = ensure(nil, false, files)
	check("Kit installs an absent Spheres from Simul's folder and opens", status == "ready" and runs == "list dir install list")
	status, runs = ensure("1.1.0", false, files)
	check("a second repair for the same Simul version stays a button, not a reload loop",
		status == "Update Spheres" and runs == "list")
	status, runs = ensure("1.1.0", false, {})
	check("an older installed Spheres without the block is updated without asking", status == "ready" and runs == "list dir install list")
	status, runs = ensure("1.3.0", false, {})
	check("a newer Spheres is left alone and asks for a newer Simul, not an older Spheres",
		status == "Update Simul" and runs == "list")
	status, runs = ensure("1.1.0", true, {})
	check("an older Spheres with this contract opens Kit as it is", status == "ready" and runs == "list")
	files = {}
	status, runs = ensure("1.1.0", false, files, { linked = true })
	check("a linked Spheres is not replaced and leaves no repair mark", status == "Update Spheres"
		and runs == "list dir" and files["/d/spheres-repair"] == nil)
	status, runs = ensure("1.1.0", false, files)
	check("so once the link is gone, the repair still runs", status == "ready" and runs == "list dir install list")
	files = {}
	status, runs = ensure(nil, false, files, { live = function() return false end })
	check("a request that went stale before the install starts none and leaves no mark",
		status == "Install Spheres" and runs == "list dir" and files["/d/spheres-repair"] == nil)
end
do
	local Write = require("../lib/kit_write")
	local parked = { kind = "edit", buffers = { description = { text = "Typed text" } } }
	local calls = 0
	local page = { write = { parked = parked, picked = { "a" } }, undo = { id = "source-change", op = "source-add" },
		callbacks = {}, write_cli = function() calls += 1 end }
	Write.act(page, "kit-w-undo", "source-change")
	check("a source Undo keeps a parked draft and picks instead of replacing them",
		page.write.parked == parked and page.write.picked[1] == "a" and calls == 0 and page.write.error ~= nil and page.undo ~= nil)
end
do
	local Waiting = require("../lib/new_kit_waiting")
	local timers, answer, response = {}, nil, nil
	local api = {
		plugin = { id = "simul", dir = "/simul" }, getenv = function() return nil end,
		kv = { get = function() return nil end, set = function() end },
		timer = function(_, callback) table.insert(timers, callback) end,
		json = { decode = function() return response end },
		process = { run = function(_, _, done) answer = done end },
	}
	local env = getfenv(Waiting.sync)
	local saved_tern = env.tern
	env.tern = api
	local ui = { view = "agents", sheet = { kind = "new", step = 2, form = { cwd = "/fixture/closed" } } }
	local roster = { ui = ui, cx = { render = function() end } }
	Waiting.sync(roster)
	check("an open New agent form arms the waiting check", #timers == 1)
	local function press(act)
		Waiting.event(roster, { ev = "action", act = act }, function() end)
	end
	response = { count = 1, notices = { { action = { request = { id = "source" } } } } }
	answer({ status = 0, stdout = "notices" })
	press("new-kit-review")
	answer({ status = 0, stdout = "notices" })
	press("new-kit-update=2:1")
	press("new-kit-close")
	press("new-kit-review")
	response = { count = 0, notices = {} }
	answer({ status = 0, stdout = "empty" })
	check("reopening the list refreshes it without a refusal from the cancelled update",
		by_key(Waiting.layer(ui), "empty") ~= nil)
	Waiting.close(ui)
	table.remove(timers, 1)()
	check("a closed roster's waiting check does not arm again", #timers == 0)
	env.tern = saved_tern
end
-- Another host owns the Kit: the header names it and the page offers no change.
do
	table.clear(requests)
	local data = scan(30)
	data.managedOn = "studio"
	data.kitFolder = "/home/.config/simul/kit"
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end, open = function() end })
	open_page(page)
	finish(data)
	Kit.progress(page)
	local wide, phone = { cols = 160, rows = 45 }, { cols = 48, rows = 45 }
	local body = View.body(page, nil, wide)
	verify_children(body)
	check("the Kit header says which host manages this Kit",
		visible(body, "This Kit is managed on studio · Manage here") and visible(View.body(page, nil, phone), "This Kit is managed on studio"))
	View.body(page, nil, wide)
	check("another host's Kit has no draft bar, no source toolbar and no Pick or Move hints",
		not any_node({ c = View.footer(page) }, function(p) return string.find(p.class or "", "sph-kit-bar", 1, true) ~= nil end)
			and not visible(View.hints(page), "Add source") and not visible(View.hints(page), "Move"))
	local before = #requests
	Kit.act(page, "kit-row", page.stamp .. ":1")
	Kit.key(page, { name = "space" })
	Kit.key(page, { name = "m", text = "m" })
	Kit.act(page, "kit-w-new-bundle")
	Kit.act(page, "kit-s-new")
	check("write verbs and keys start no draft on another host's Kit",
		#requests == before and not page.write.form and not page.write.picked and not page.sources.form)
	page.sources.by_id.docs = { id = "docs", log = { unread = true } }
	Kit.act(page, "kit-s-detail", "docs")
	check("reading another host's update log never marks it read", page.sources.form and page.sources.form.screen == "detail"
		and #requests == before and page.sources.by_id.docs.log.unread)
	Kit.act(page, "kit-s-close")
	page.sources.by_id.docs = nil
	local asked_git = false
	for _, r in requests do if table.find(r.argv, "git") then asked_git = true end end
	Kit.act(page, "kit-g-setup")
	check("another host's Kit reads no Git state and opens no Git sheet", not asked_git and not page.git.form
		and not visible(View.body(page, nil, wide), "Not a Git folder"))
	Kit.act(page, "kit-w-secret-setup")
	local last = requests[#requests]
	check("another host's Kit still sets up this host's secret key", #requests == before + 1 and table.find(last.argv, "init-key") ~= nil)
	-- Use existing Kit folder only links this host to the copy: it stays open, and its draft can be reviewed.
	page.write, page.write_busy = { source_only = page.write.source_only }, nil
	Kit.act(page, "kit-w-init-existing")
	check("another host's Kit still offers Use existing Kit folder", page.write.form ~= nil and page.write.form.kind == "init-existing")
	page.write.form.buffers.folder.text = "/home/kit-copy"
	local asked = #requests
	Kit.act(page, "kit-w-review")
	local plan_req = requests[#requests]
	check("Use existing Kit folder drafts a plan on another host's Kit", #requests == asked + 1 and table.find(plan_req.argv, "plan") ~= nil)
	-- Manage this Kit on this host: one header chip with its action, then a confirm sheet, then kit owner claim.
	local function count(node, text)
		if type(node) ~= "table" or not node.p then return 0 end
		local n = if node.p.text == text or node.p.head == text then 1 else 0
		for _, child in node.c or {} do n += count(child, text) end
		return n
	end
	check("the wide header joins the managing host and Manage here in one chip",
		visible(View.body(page, nil, wide), "This Kit is managed on studio · Manage here"))
	asked = #requests
	Kit.act(page, "kit-owner-claim")
	local sheet = sheet_or_item(page, wide)
	check("Manage here asks first, in a sheet", #requests == asked and count(sheet, "Manage this Kit here?") == 1
		and count(sheet, "Manage here") == 1 and count(sheet, "Cancel") == 0)
	local phone_body, phone_sheet = View.body(page, nil, phone), sheet_or_item(page, phone)
	check("on the phone the confirm has one question and one button",
		count(phone_body, "Cancel") == 0 and count(phone_body, "Manage this Kit here? · Manage here") == 0
		and count(phone_sheet, "Manage this Kit here?") == 1 and count(phone_sheet, "Manage here") == 1 and count(phone_sheet, "Cancel") == 0)
	Kit.act(page, "kit-owner-claim-no")
	check("closing the confirm keeps the Kit managed elsewhere", page.owner_claim == nil and #requests == asked and count(sheet_or_item(page, wide), "Manage this Kit here?") == 0)
	Kit.act(page, "kit-owner-claim")
	-- On the phone a pull on the sheet sends esc: it must close the confirm, not leave Kit.
	check("esc closes the confirm", Kit.key(page, { name = "escape" }) == true
		and page.owner_claim == nil and #requests == asked and page.active)
	Kit.act(page, "kit-owner-claim")
	Kit.act(page, "kit-owner-claim-yes")
	local claim = requests[#requests]
	check("Manage here runs kit owner claim --yes", #requests == asked + 1 and table.find(claim.argv, "owner") ~= nil
		and table.find(claim.argv, "claim") ~= nil and table.find(claim.argv, "--yes") ~= nil)
	-- A copy omp-devbox-sync delivers has no such action.
	page.owner_claim, page.model.delivered = nil, true
	Kit.act(page, "kit-owner-claim")
	check("a delivered copy offers no takeover", page.owner_claim == nil
		and not visible(View.body(page, nil, wide), "This Kit is managed on studio · Manage here")
		and visible(View.body(page, nil, wide), "This Kit is managed on studio"))
	Kit.leave(page)
end
-- Another host manages the Kit: a suggestion to move a learned skill shows no verb and drafts
-- nothing, and a change asked for under that owner does not run once this host manages it.
do
	table.clear(requests)
	local data = scan(31)
	data.managedOn = "studio"
	data.notices = { { kind = "learned-skill", path = data.items[4].path, sphere = "alpha", skill = "annotation",
		message = "Learned in projects in alpha", action = { label = "Review move" } } }
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end,
		open = function() end, save = function() return true end })
	open_page(page)
	finish(data)
	Kit.progress(page)
	local wide, phone = { cols = 160, rows = 45 }, { cols = 48, rows = 45 }
	check("a managed Kit shows no Move for a learned skill, on the Mac or the phone",
		not visible(View.body(page, nil, wide), "Move to alpha") and not visible(View.body(page, nil, phone), "Move to alpha"))
	Kit.act(page, "kit-proactive", page.stamp .. ":1")
	check("a learned skill's Move drafts nothing on a managed Kit", #requests == 0 and page.write.request == nil)
	page.cell_queue = { { key = page.model.items[2].key, column = "alpha", after = "deny" } }
	page.write = { request = { op = "move-learned", name = "annotation", sphere = "alpha" }, error = "This Kit is managed on studio" }
	Kit.act(page, "kit-owner-claim")
	Kit.act(page, "kit-owner-claim-yes")
	finish({ version = 1 })
	local claimed = scan(32)
	claimed.notices = data.notices
	while requests[1] do finish(claimed) end
	check("Manage here drops the refusal and the cells queued under the other host",
		not page.model.managed_on and page.write.request == nil and page.write.error == nil and page.cell_queue == nil and #requests == 0)
	check("this host's Kit offers the Move again", visible(View.body(page, nil, wide), "Move to alpha"))
	Kit.leave(page)
end
-- A plan that was running when Kit reloaded never answered: no empty "Planning the change"
-- sheet comes back, an edit's typed text stays as its field's draft, and a form comes back.
do
	local key = "skill:/home/alpha/.agents/skills/publish-manual/SKILL.md:publish-manual"
	local edit = Kit.init({}, api, { item = key, field_drafts = { [key] = { description = { text = "Mine", value = "Before", present = true } } },
		write = { request = { op = "edit", name = "publish-manual", fields = { description = "Mine" } } } }, { render = function() end })
	check("a reload drops a plan that never answered and keeps the typed text",
		edit.write.request == nil and edit.field_drafts[key].description.text == "Mine")
	local form = { kind = "new-bundle", order = {}, buffers = {}, original = {}, spheres = {} }
	local typed = Kit.init({}, api, { write = { request = { op = "new-bundle" }, pending = form } }, { render = function() end })
	check("a reload during a form's plan brings the form back", typed.write.request == nil and typed.write.form == form)
	local refused = Kit.init({}, api, { write = { request = { op = "deny" }, error = "Refused" } }, { render = function() end })
	check("a refused draft stays after a reload", refused.write.request ~= nil and refused.write.error == "Refused")
end
-- A server only in the devbox record: read-only detail with the reason, no fault.
do
	table.clear(requests)
	local data = scan(30)
	table.insert(data.items, { name = "vault", kind = "mcp", path = "/home/alpha/.agents/mcp.json", bundle = "/home/alpha/.agents",
		unavailable = "secret-not-readable-on-devbox" })
	data.columns[1].cells[tostring(#data.items)] = { state = "closed", reason = "Not in the file omp loads" }
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end, open = function() end })
	open_page(page)
	finish(data)
	Kit.progress(page)
	local wide = { cols = 160, rows = 45 }
	local function has(node, text, seen)
		if type(node) == "string" then return node:find(text, 1, true) ~= nil end
		if type(node) ~= "table" then return false end
		seen = seen or {}
		if seen[node] then return false end
		seen[node] = true
		for k, v in node do if has(k, text, seen) or has(v, text, seen) then return true end end
		return false
	end
	local before = has(View.body(page, nil, wide), "fault")
	Kit.act(page, "kit-row", page.stamp .. ":" .. #data.items)
	local body = View.body(page, nil, wide)
	check("a server left out on the devbox shows why", has(body, "Not on this host"))
	check("a server left out on the devbox offers no write action", not has(body, "Store as secret") and not has(body, "Add a host")
		and not has(body, "kit-w-move") and not has(body, "kit-w-delete") and not has(body, "kit-w-edit") and not has(body, "Set up secrets"))
	check("a server left out on the devbox is not a fault", not before and not has(View.body(page, nil, wide), "fault"))
	Kit.leave(page)
end

do
	-- Slice 8: secret states, Move to secrets, Use Keychain entry, Store as
	-- secret, and the host key. A value never reaches page state or argv.
	local calls, decoded = {}, {}
	local secret_api = {
		plugin = { id = "spheres", dir = "/spheres" }, getenv = function() return nil end,
		kv = { get = function() return nil end, set = function() end },
		json = { decode = function(k) return decoded[k] end, encode = function(value) decoded.sent = value; return "stdin-request" end },
		process = { run = function(argv, opts, done) if not is_fields(argv) then table.insert(calls, { argv = argv, stdin = opts.stdin, done = done }) end end },
	}
	local function reply(raw)
		decoded.reply = raw
		return table.remove(calls, 1).done({ status = 0, stdout = "reply" })
	end
	local function verb()
		local argv = calls[1] and calls[1].argv
		local at = argv and table.find(argv, "secret")
		return at and argv[at + 1]
	end
	local function has(node, text, seen)
		if type(node) == "string" then return node:find(text, 1, true) ~= nil end
		if type(node) ~= "table" then return false end
		seen = seen or {}
		if seen[node] then return false end
		seen[node] = true
		for k, value in node do if has(k, text, seen) or has(value, text, seen) then return true end end
		return false
	end
	local mcp = "/home/alpha/.agents/mcp.json"
	local function servers()
		local data = scan(11)
		for _, name in { "github", "linear", "sentry", "plain" } do
			table.insert(data.items, { name = name, kind = "mcp", path = mcp, bundle = "/home/alpha/.agents" })
		end
		return data
	end
	local raw = servers()
	local function status(present, problem)
		return { version = 1, problem = problem, key = { path = "/state/simul/kit-age.txt", present = present, recipient = if present then "age1pq1fixturehost" else nil },
			tools = { sops = true, age = true }, store = { present = true, config = true, recipients = {}, names = { "github_token" } },
			items = {
				{ path = mcp, server = "github", ["in"] = "env", key = "GITHUB_TOKEN", state = "set", name = "github_token" },
				{ path = mcp, server = "linear", ["in"] = "env", key = "LINEAR_KEY", state = "keychain", keychain = { service = "linear", account = "me" } },
				{ path = mcp, server = "sentry", ["in"] = "headers", key = "Authorization", state = "not-readable", reason = "not-recipient" },
			},
			findings = { { path = mcp, line = 14, category = "credential-token", server = "plain", ["in"] = "env", key = "PLAIN_TOKEN" } } }
	end
	local saved_state, page
	page = Kit.init({}, secret_api, nil, { render = function() end, focus = function() end, reveal = function() end,
		open = function() end, save = function() saved_state = Kit.save(page); return true end })
	page.wide = true
	open_page(page, nil, calls)
	reply(raw)
	check("a scan with MCP servers asks for the secret status", verb() == "status")
	reply(status(false))
	Kit.progress(page)
	local wide = { cols = 160, rows = 45 }
	local body = View.body(page, nil, wide)
	check("an MCP server whose reference this host can read shows Secret · set", has(body, "Secret · set"))
	check("an MCP server with an existing Keychain entry shows Secret · Keychain", has(body, "Secret · Keychain"))
	check("an MCP server this host cannot decrypt shows Secret not readable on this host", has(body, "Secret not readable on this host"))
	check("a plaintext value in an MCP file shows a Possible secret notice with its line", has(body, "Possible secret") and has(body, "Line 14"))

	Kit.act(page, "kit-w-secret-review", mcp .. ":14")
	local panel = sheet_or_item(page, wide)
	check("without a Kit key the notice offers Set up secrets on this host first",
		has(panel, "Set up secrets on this host") and not has(panel, "Move to secrets"))
	Kit.act(page, "kit-w-secret-setup")
	check("Set up secrets on this host runs init-key", verb() == "init-key")
	reply({ version = 1, key = { path = "/state/simul/kit-age.txt", present = true, recipient = "age1pq1fixturehost" }, created = true })
	check("a new key asks for the status again", verb() == "status")
	reply(status(true))
	panel = sheet_or_item(page, wide)
	check("with a key the notice offers Move to secrets and Use Keychain entry",
		has(panel, "Move to secrets") and has(panel, "Use Keychain entry"))

	-- Compact JSON: two servers with one field name on one line. Each notice acts on its own server.
	local findings = page.secrets.status.findings
	for _, name in { "first", "io.github.user/second:x" } do
		table.insert(findings, { path = mcp, line = 30, category = "credential-token", server = name, ["in"] = "env", key = "TOKEN" })
	end
	local second = Write.secret_value(findings[#findings])
	Kit.act(page, "kit-w-secret-review", second)
	check("its panel names the server", has(sheet_or_item(page, wide), "io.github.user/second:x · TOKEN"))
	Kit.act(page, "kit-w-secret-move", second)
	check("Move to secrets acts on the server of the notice", verb() == "move" and decoded.sent.item.server == "io.github.user/second:x")
	reply({ version = 1, refused = "Fixture stop", code = "changed" })
	Kit.act(page, "kit-w-clear")
	table.remove(findings)
	table.remove(findings)
	Kit.act(page, "kit-w-secret-review", mcp .. ":14")

	Kit.act(page, "kit-w-secret-move", mcp .. ":14")
	check("Move to secrets sends the item reference and no value",
		verb() == "move" and decoded.sent.item.server == "plain" and decoded.sent.item.key == "PLAIN_TOKEN" and decoded.sent.value == nil)
	local move_draft = { version = 1, draft = { version = 1, id = "secret-move-1", op = "secret-move", effect = "fx", phase = "planned", steps = {},
		secret = { verb = "move", name = "plain_token", item = { path = mcp, server = "plain", ["in"] = "env", key = "PLAIN_TOKEN" } } } }
	reply(move_draft)
	local review = sheet_or_item(page, wide)
	check("the Move draft shows the file and line, the field and Apply",
		has(review, "~/alpha/.agents/mcp.json · Line 14") and has(review, "PLAIN_TOKEN") and has(review, "Apply"))
	Kit.act(page, "kit-w-apply", "secret-move-1:fx")
	local argv = calls[1].argv
	check("Apply of a secret draft uses the normal apply command", table.find(argv, "apply") and table.find(argv, "secret-move-1"))
	reply({ version = 1, id = "secret-move-1", op = "secret-move", phase = "done" })
	local refetched = false
	while calls[1] do
		if verb() == "status" then refetched = true; reply(status(true, "Fixture: this key is classic")) else reply(servers()) end
	end
	Kit.progress(page)
	check("an applied secret draft offers Undo and the status is read again", page.undo and page.undo.id == "secret-move-1"
		and has(View.footer(page), "kit-w-undo=secret-move-1") and refetched)

	Kit.act(page, "kit-w-secret-keychain", mcp .. ":14")
	check("Use Keychain entry opens a form with the file and line", has(sheet_or_item(page, wide), "Line 14") and has(sheet_or_item(page, wide), "Service"))
	local function type_in(name, text)
		local id = "main.app.layer.scrim.body.kit-secret.field-" .. name .. ".editor"
		Kit.event(page, { ev = "focus", id = id })
		Kit.event(page, { ev = "edit", id = id, from = 0, to = 0, text = text, cursor = #text, len = 0 })
	end
	type_in("service", "fixture-service")
	type_in("account", "fixture-account")
	Kit.act(page, "kit-w-secret-ok")
	check("Use Keychain entry sends the entry and the item", verb() == "keychain" and decoded.sent.service == "fixture-service"
		and decoded.sent.item.key == "PLAIN_TOKEN")
	reply({ version = 1, draft = { version = 1, id = "secret-kc-1", op = "secret-keychain", effect = "fx", phase = "planned", steps = {},
		secret = { verb = "keychain", item = decoded.sent.item, keychain = { service = "fixture-service", account = "fixture-account" } } } })
	check("the Keychain draft names the entry", has(sheet_or_item(page, wide), "fixture-service · fixture-account"))
	Kit.act(page, "kit-w-clear")

	local value = "fixture-secret-value-kit-must-not-keep"
	Kit.act(page, "kit-row", page.stamp .. ":" .. #raw.items)
	check("an MCP item offers Store as secret and Add a host",
		has(sheet_or_item(page, wide) or View.body(page, nil, wide), "Store as secret") and has(View.body(page, nil, wide), "Add a host"))
	check("an MCP item says why this host cannot write a secret", has(View.body(page, nil, wide), "Fixture: this key is classic"))
	Kit.act(page, "kit-w-secret-store")
	check("an empty secret form cannot go and says what it needs", has(sheet_or_item(page, wide), "Fill in Secret name")
		and not has(sheet_or_item(page, wide), "kit-w-secret-ok"))
	type_in("name", "plain_token")
	type_in("key", "PLAIN_TOKEN")
	type_in("value", value)
	local form = sheet_or_item(page, wide)
	check("the value field shows dots, never the value", not has(form, value) and has(form, string.rep("•", #value)))
	check("neither the live page state nor its saved payload holds the typed value",
		not has(page.write, value) and not has(Kit.save(page), value) and not (saved_state and has(saved_state, value)))
	Kit.act(page, "kit-w-secret-ok")
	local store = calls[1]
	check("Store as secret sends the value on stdin only", verb() == "store" and decoded.sent.value == value
		and store.stdin == "stdin-request" and not has(store.argv, value))
	reply({ version = 1, draft = { version = 1, id = "secret-store-1", op = "secret-store", effect = "fx", phase = "planned", steps = {},
		secret = { verb = "store", name = "plain_token", item = { path = mcp, server = "plain", ["in"] = "env", key = "PLAIN_TOKEN" } } } })
	check("after the draft no page state holds the value", not has(page, value) and not has(Kit.save(page), value)
		and not has(sheet_or_item(page, wide), value))
	Kit.act(page, "kit-w-clear")

	Kit.act(page, "kit-w-secret-host")
	check("Add a host asks for the other host's recipient", has(sheet_or_item(page, wide), "Recipient of the other host"))
	type_in("recipient", "age1pq1otherhost")
	Kit.act(page, "kit-w-secret-ok")
	check("Add a host plans add-recipient", verb() == "add-recipient" and decoded.sent.recipient == "age1pq1otherhost")
	reply({ version = 1, draft = { version = 1, id = "secret-host-1", op = "secret-add-recipient", effect = "fx", phase = "planned", steps = {},
		secret = { verb = "add-recipient", recipient = "age1pq1otherhost" } } })
	check("the Add a host draft shows the recipient and Apply", has(sheet_or_item(page, wide), "age1pq1otherhost") and has(sheet_or_item(page, wide), "Apply"))
	Kit.act(page, "kit-w-clear")

	Kit.act(page, "kit-w-row-delete", page.stamp .. ":" .. #raw.items)
	check("an ordinary item change plans with kit plan", calls[1] and table.find(calls[1].argv, "plan"))
	reply({ version = 1, refused = "This file holds a plaintext secret", code = "plaintext-secret",
		finding = { path = mcp, line = 14, category = "credential-token" }, actions = { "Move to secrets", "Store as secret", "Open in editor" } })
	local bar = { View.sheet(page) }
	check("a plaintext-secret refusal shows file and line with Move to secrets, Store as secret and Open in editor",
		has(bar, "~/alpha/.agents/mcp.json · Line 14") and has(bar, "kit-w-secret-move=" .. mcp .. ":14")
			and has(bar, "kit-w-secret-store") and has(bar, "kit-w-secret-open=" .. mcp))
	Kit.act(page, "kit-w-secret-move", mcp .. ":14")
	check("Move to secrets from the refusal runs kit secret move", verb() == "move" and decoded.sent.item.key == "PLAIN_TOKEN")
	reply({ version = 1, refused = "Fixture stop", code = "changed" })
	page.secrets.status.findings = {}
	Kit.act(page, "kit-w-clear")
	Kit.act(page, "kit-w-row-delete", page.stamp .. ":" .. #raw.items)
	reply({ version = 1, refused = "This file holds a plaintext secret", code = "plaintext-secret", actions = { "Move to secrets" },
		finding = { path = mcp, line = 21, category = "credential-token", server = "plain", ["in"] = "headers", key = "Authorization" } })
	check("a refusal that names the server field enables Move to secrets without a status row",
		has({ View.sheet(page) }, "kit-w-secret-move=" .. mcp .. ":21"))
	Kit.act(page, "kit-w-secret-move", mcp .. ":21")
	check("that Move sends the refusal's field", verb() == "move" and decoded.sent.item["in"] == "headers" and decoded.sent.item.key == "Authorization")
	reply({ version = 1, refused = "Fixture stop", code = "changed" })
	Kit.act(page, "kit-w-clear")
	Kit.act(page, "kit-w-row-delete", page.stamp .. ":" .. #raw.items)
	reply({ version = 1, refused = "The edited value is a plaintext secret", code = "plaintext-secret",
		finding = { path = mcp, line = 22, category = "credential-token" } })
	check("a typed value without a server field keeps Move to secrets disabled",
		has({ View.sheet(page) }, "Move to secrets") and not has({ View.sheet(page) }, "kit-w-secret-move="))
	table.clear(calls)
	Kit.leave(page)
	check("leaving Kit drops the secret status and any open form", page.secrets == nil)

	open_page(page, nil, calls)
	while calls[1] and verb() ~= "status" do reply(servers()) end
	reply({ version = 1, refused = "Fixture: the key file is not private", code = "no-key" })
	Kit.progress(page)
	Kit.act(page, "kit-row", page.stamp .. ":" .. #raw.items)
	check("a refused secret status shows its reason on an MCP item", has(View.body(page, nil, wide), "Fixture: the key file is not private"))
end

do
	-- Slice 9: Git in the Kit folder.
	local queue, replies = {}, {}
	local git_api = {
		plugin = { id = "spheres", dir = "/spheres" }, getenv = function() return nil end,
		kv = { get = function() return 1 end, set = function() end },
		json = { decode = function(k) return replies[k] end, encode = function() return "{}" end },
		process = { run = function(argv, _, done) table.insert(queue, { argv = table.concat(argv, " "), done = done }) end },
		timer = function() end,
	}
	local function reply(raw)
		replies.reply = raw
		table.remove(queue, 1).done({ status = 0, stdout = "reply" })
	end
	local opened, moved, copied
	local page = Kit.init({}, git_api, nil, { render = function() end, focus = function() end, reveal = function() end, open = function(p) opened = p end,
		copy = function(t) copied = t end })
	local mac, phone = { cols = 145, rows = 45 }, { cols = 48, rows = 45 }
	local function has_act(root, act)
		if not root then return false end
		if root.p and root.p.actions and root.p.actions.click == act then return true end
		for _, child in root.c or {} do if has_act(child, act) then return true end end
		return false
	end
	local function find(root, value)
		if not root then return nil end
		if root.p and (root.p.text == value or root.p.head == value or root.p.title == value) then return root.p end
		for _, child in root.c or {} do
			local found = find(child, value)
			if found then return found end
		end
	end
	local function chip(text)
		return find(View.body(page, nil, mac), text)
	end
	local function status(fields)
		local raw = { version = 1, repo = true, root = "/home/kit", remote = nil,
			suggested = "https://git.example.com/me/kit.git", pending = {}, outside = 0 }
		for k, v in fields do raw[k] = v end
		return raw
	end
	local function refresh(raw)
		Git.refresh(page)
		check("Kit asks git status", queue[1].argv:find("git status --json", 1, true) ~= nil)
		reply(raw)
	end
	local function click(act) Kit.event(page, { ev = "action", act = act }) end
	-- Decision 30.2: a Git sheet's foot holds only verbs; esc, the phone's pull and a tap outside close it.
	local function outside_closes(root)
		if not root then return false end
		if root.p and root.p.actions and root.p.actions.outside == "kit-g-close" then return true end
		for _, child in root.c or {} do if outside_closes(child) then return true end end
		return false
	end
	local function only_verbs(root)
		if not root then return true end
		local p = root.p
		if p and p.actions and p.actions.click == "kit-g-close" then return false end
		for _, word in { "Close", "Not now", "Cancel" } do
			if p and (p.title == word or p.text == word) then return false end
		end
		for _, child in root.c or {} do if not only_verbs(child) then return false end end
		return true
	end
	local raw = scan(1)
	raw.kitFolder = "/home/kit"
	raw.policyFile = "/home/.config/simul/spheres.json"
	open_page(page, nil, queue)
	reply(raw)
	check("a scan with a Kit folder reads its Git state", queue[1].argv:find("git status", 1, true) ~= nil)
	reply(status({ repo = false }))
	check("a Kit folder without Git offers Set up Git", chip("Not a Git folder · Set up Git") ~= nil)
	local rows = View.body(page, nil, phone)
	check("the phone shows the state as a row with its own button",
		find(rows, "Not a Git folder") ~= nil and find(rows, "Set up Git") ~= nil)

	click("kit-g-setup")
	local sheet = sheet_or_item(page, mac)
	check("Set up Git opens with the suggested remote prefilled", find(sheet, "Set up Git") ~= nil and page.git.form.remote.text == "https://git.example.com/me/kit.git")
	check("Set up Git has no Not now; a tap outside closes it", only_verbs(sheet) and outside_closes(sheet)
		and only_verbs(sheet_or_item(page, phone)) and outside_closes(sheet_or_item(page, phone)))
	click("kit-g-close")
	check("a tap outside closes Set up Git and runs nothing", page.git.form == nil and #queue == 0)
	click("kit-g-setup")
	sheet = sheet_or_item(page, mac)
	check("the phone shows Set up Git as a bottom sheet", find(sheet_or_item(page, phone), "Set up Git") ~= nil)
	check("Git sheets show the Kit folder from home, like every Kit sheet", find(sheet, "~/kit") ~= nil and not find(sheet, "/home/kit"))
	local function type_remote(url)
		Edit.set(page.git.form.remote, "")
		Kit.key(page, { name = "a", text = url })
	end
	type_remote("https://kit:hunter2@example.org/me/kit.git")
	sheet = sheet_or_item(page, mac)
	check("a remote URL with a password shows its cause at the field as it is typed, and Set up Git waits",
		page.git.form.problem ~= nil and not page.git.form.problem:find("hunter2", 1, true) and find(sheet, page.git.form.problem) ~= nil)
	click("kit-g-init")
	check("a remote URL with a password is refused before Git runs", #queue == 0)
	check("SSH and plain HTTPS URLs pass the credential check", not Git.credential_url("ssh://git@example.org/me/kit.git")
		and not Git.credential_url("https://example.org/me/kit.git") and not Git.credential_url("git@example.org:me/kit.git")
		and Git.credential_url("https://tok@example.org/me/kit.git"))
	type_remote("ssh://git@example.org/me/kit.git")
	click("kit-g-init")
	check("Set up Git runs init with --yes", queue[1].argv:find("git init --json --yes", 1, true) ~= nil)
	reply({ version = 1, repo = true, root = "/home/kit", ignored = {}, committed = true, commit = "abc1234def", warnings = {} })
	check("any remote URL is accepted and sent as typed",
		queue[1].argv:find("git remote set ssh://git@example.org/me/kit.git --json --yes", 1, true) ~= nil)
	reply({ version = 1, remote = { name = "origin", url = "ssh://git@example.org/me/kit.git" } })
	check("the result names the first commit", find(sheet_or_item(page, mac), "Git is set up. Kit committed .gitignore · abc1234") ~= nil)
	while #queue > 0 do reply(status({ head = "abc1234def", branch = "main" })) end
	click("kit-g-close")

	refresh(status({ head = "abc1234def", branch = "main", remote = { name = "origin", url = "u" }, ahead = 0 }))
	check("a clean Kit folder shows branch and commit", chip("main · abc1234 · Git") ~= nil)

	-- The Git sheet's remote field has no Save: ⏎ saves it, and so does leaving the sheet.
	click("kit-g-open")
	check("the Git sheet has no Save remote button", find(sheet_or_item(page, mac), "Save remote") == nil)
	type_remote("ssh://git@example.org/me/other.git")
	Kit.key(page, { name = "enter" })
	check("⏎ in the remote field saves it", queue[1].argv:find("git remote set ssh://git@example.org/me/other.git --json --yes", 1, true) ~= nil)
	local submitted = page.git.form.remote.text
	Kit.event(page, { ev = "edit", id = "main.layer.scrim.kit-git.body.remote.editor",
		from = 0, to = 0, text = "x", cursor = 1, len = #submitted })
	check("a native edit cannot replace the URL that the pending save will confirm", page.git.form.remote.text == submitted)
	reply({ version = 1, remote = { name = "origin", url = "ssh://git@example.org/me/other.git" } })
	while #queue > 0 do reply(status({ head = "abc1234def", branch = "main", remote = { name = "origin", url = "ssh://git@example.org/me/other.git" }, ahead = 0 })) end
	check("a saved remote pops a check at its label, with no saved words", page.git.form.saved_n == 1
		and find(sheet_or_item(page, mac), "Remote saved: ssh://git@example.org/me/other.git") == nil)
	type_remote("https://example.org/me/kit.git")
	click("kit-g-close")
	check("closing the sheet saves a remote typed since", page.git.form ~= nil
		and queue[1].argv:find("git remote set https://example.org/me/kit.git --json --yes", 1, true) ~= nil)
	reply({ version = 1, refused = "Git refused the URL" })
	check("a refused remote keeps the sheet open with the cause at the field", page.git.form ~= nil
		and find(sheet_or_item(page, mac), "Git refused the URL") ~= nil)
	while #queue > 0 do reply(status({ head = "abc1234def", branch = "main", remote = { name = "origin", url = "ssh://git@example.org/me/other.git" }, ahead = 0 })) end
	click("kit-g-close")
	check("a second close after a refusal closes without trying again", page.git.form == nil and #queue == 0)
	click("kit-g-open")
	type_remote("https://tok@example.org/me/kit.git")
	click("kit-g-close")
	check("a remote with a user part is never sent: the close closes", page.git.form == nil and #queue == 0)

	refresh(status({ head = "abc1234def", branch = "main", remote = { name = "origin", url = "u" }, ahead = 2 }))
	check("unpushed commits offer Push", chip("2 commits not pushed · Push") ~= nil)
	click("kit-g-push")
	check("Push runs with --yes", queue[1].argv:find("git push --json --yes", 1, true) ~= nil)
	reply({ version = 1, pushed = true, remote = { name = "origin", url = "u" }, branch = "main", commit = "abc1234def" })
	check("a push that succeeds closes its sheet", page.git.form == nil and sheet_or_item(page, mac) == nil)
	while #queue > 0 do reply(status({ head = "abc1234def", branch = "main", remote = { name = "origin", url = "u" }, ahead = 0 })) end
	check("and the chip names it", chip("Pushed main · abc1234 · Git") ~= nil)
	refresh(status({ head = "abc1234def", branch = "main", remote = { name = "origin", url = "u" }, ahead = 2 }))
	click("kit-g-push")
	reply({ version = 1, refused = "Push rejected", push = { reason = "non-fast-forward", detail = "Updates were rejected" } })
	sheet = sheet_or_item(page, mac)
	check("a rejected push leads to the remote and the history", has_act(sheet, "kit-g-open"))
	while #queue > 0 do reply(status({ head = "abc1234def", branch = "main", remote = { name = "origin", url = "u" }, ahead = 2 })) end
	click("kit-g-open")
	check("and the link opens the Git sheet with the remote", page.git.form.screen == "repo" and page.git.form.remote.text == "u")
	click("kit-g-close")
	while #queue > 0 do reply(status({ head = "abc1234def", branch = "main", remote = { name = "origin", url = "u" }, ahead = 2 })) end
	click("kit-g-push")
	reply({ version = 1, refused = "Push rejected", push = { reason = "non-fast-forward", detail = "Updates were rejected" } })
	sheet = sheet_or_item(page, mac)
	check("a rejected push shows the reason and Git's words",
		find(sheet, "Push rejected: non-fast-forward") ~= nil and find(sheet, "Updates were rejected") ~= nil)
	while #queue > 0 do reply(status({ head = "abc1234def", branch = "main", remote = { name = "origin", url = "u" }, ahead = 2 })) end
	click("kit-g-push")
	reply({ version = 1, refused = "A plaintext secret blocks the push", secrets = { { path = "mcp/gh.json", line = 4, category = "github-token", commit = "abc1234" } } })
	sheet = sheet_or_item(page, mac)
	check("a secret that blocks a push shows its file and line", find(sheet, "mcp/gh.json · line 4 · abc1234") ~= nil)
	check("a secret in a past commit offers no Move to secrets", find(sheet, "Move to secrets") == nil)
	check("a secret in a past commit says editing the file cannot remove it",
		find(sheet, "The value is in commit abc1234. Editing the file now does not remove it from the history.") ~= nil)
	while #queue > 0 do reply(status({})) end
	click("kit-g-file=mcp/gh.json")
	check("Open in editor opens the file in the Kit folder", opened == "/home/kit/mcp/gh.json")
	click("kit-g-close")

	refresh(status({ head = "abc1234def", branch = "main",
		pending = { { id = "plan-7", op = "move", reason = "A plaintext secret", secrets = { { path = "rules/a.md", line = 12, category = "api-key" } } } } }))
	check("an uncommitted Apply offers Retry", chip("Applied, not committed · Retry") ~= nil)
	click("kit-g-retry=plan-7")
	sheet = sheet_or_item(page, mac)
	check("Retry shows the blocking secret with file and line", find(sheet, "rules/a.md · line 12") ~= nil and find(sheet, "A plaintext secret") ~= nil)
	check("a secret in a rule file offers no Move to secrets", find(sheet, "Move to secrets") == nil)
	click("kit-g-do-retry")
	check("Retry commits the recorded plan", queue[1].argv:find("git retry plan-7 --json --yes", 1, true) ~= nil)
	reply({ version = 1, git = { state = "committed", commit = "fedcba987" } })
	check("a retry that commits closes its sheet", page.git.form == nil)

	-- A record that only a review can settle offers that review, not a Retry that always fails.
	local function stopped(review)
		refresh(status({ head = "abc1234def", branch = "main", outside = 1,
			pending = { { id = "plan-8", op = "move", reason = "use Commit outside changes", review = review } } }))
	end
	stopped(true)
	check("it offers Commit", chip("Applied, not committed · Commit") ~= nil)
	stopped(nil)
	check("with none of its files to review, Retry settles it", chip("Applied, not committed · Retry") ~= nil)
	while #queue > 0 do reply(status({ head = "abc1234def", branch = "main" })) end
	check("and the chip names the commit", chip("Committed · fedcba9 · Git") ~= nil)

	-- Spheres file history: its state, Keep and Stop, the sweep, and Restore.
	local function policy(fields)
		local p = { enabled = true, pending = 0, gap = false, secret = false, owner = "tools" }
		for k, v in fields do p[k] = v end
		return p
	end
	local function acts(root, act)
		if not root then return false end
		if root.p and root.p.actions and root.p.actions.click == act then return true end
		for _, child in root.c or {} do if acts(child, act) then return true end end
		return false
	end
	local main = { head = "abc1234def", branch = "main" }
	local function with(p, extra)
		local f = table.clone(main)
		f.policy = p
		for k, v in extra or {} do f[k] = v end
		return status(f)
	end
	refresh(with(policy({ pending = 2 })))
	check("recorded spheres file changes offer Commit", chip("Spheres file: 2 changes not committed · Commit") ~= nil)
	click("kit-g-sweep")
	check("Commit runs the spheres file sweep with --yes", queue[1].argv:find("git policy --json --yes", 1, true) ~= nil)
	reply({ version = 1, commits = { "c1", "c2" }, policy = policy({}) })
	check("the sweep closes its sheet", page.git.form == nil)
	while #queue > 0 do reply(with(policy({}))) end
	check("and the chip names its commits", chip("Committed 2 changes · Git") ~= nil)

	refresh(with(policy({ pending = 1 })))
	click("kit-g-sweep")
	reply({ version = 1, commits = { "c3" }, policy = policy({ secret = true, gap = true }) })
	while #queue > 0 do reply(with(policy({ secret = true, gap = true }))) end
	check("a sweep that finds a secret keeps its sheet with Review changes", page.git.form and page.git.form.screen == "policy"
		and find(sheet_or_item(page, mac), "Review changes") ~= nil)
	click("kit-g-close")
	while #queue > 0 do reply({ version = 1, commits = {} }) end

	refresh(with(policy({ secret = true }), { outside = 1 }))
	check("a plaintext secret in the spheres file comes first", chip("Spheres file: plaintext secret · Review") ~= nil)

	refresh(with(policy({ enabled = false, owner = "chezmoi" })))
	click("kit-g-open")
	sheet = sheet_or_item(page, mac)
	check("the Git sheet shows spheres file history off with its link", find(sheet, "History off") ~= nil and acts(sheet, "kit-g-history"))
	click("kit-g-history")
	check("the history sheet reads the past spheres file commits", queue[1].argv:find("git policy log --json", 1, true) ~= nil
		and not queue[1].argv:find("--yes", 1, true))
	reply({ version = 1, commits = {} })
	while #queue > 0 do reply(with(policy({ enabled = false, owner = "chezmoi" }))) end
	sheet = sheet_or_item(page, mac)
	check("no past commits says so", find(sheet, "No spheres file commits yet.") ~= nil)
	check("a chezmoi-owned file offers Keep spheres file history", find(sheet, "Keep spheres file history") ~= nil
		and find(sheet, "chezmoi writes it") ~= nil and find(sheet, "~/.config/simul/spheres.json") ~= nil)
	check("history off has no Not now; a tap outside closes it", only_verbs(sheet) and only_verbs(sheet_or_item(page, phone))
		and outside_closes(sheet) and outside_closes(sheet_or_item(page, phone)))
	click("kit-g-keep")
	check("Keep runs policy start with --yes", queue[1].argv:find("git policy start --json --yes", 1, true) ~= nil)
	reply({ version = 1, policy = policy({ owner = "chezmoi" }), commit = "abc1234def" })
	sheet = sheet_or_item(page, mac)
	check("Keep names its first commit without repeating the state", find(sheet, "First snapshot committed · abc1234") ~= nil
		and find(sheet, "History on · abc1234") == nil)
	while #queue > 0 do reply(with(policy({ owner = "hand", gap = true }), { outside = 1 })) end
	sheet = sheet_or_item(page, mac)
	check("a gap shows as changed outside Kit with its review", find(sheet, "History on · changed outside Kit") ~= nil
		and acts(sheet, "kit-g-outside"))
	check("history on offers Stop history and no Close; a tap outside or a pull closes it",
		find(sheet, "Stop history") ~= nil and only_verbs(sheet) and only_verbs(sheet_or_item(page, phone))
		and outside_closes(sheet) and outside_closes(sheet_or_item(page, phone)))
	Kit.key(page, { name = "escape" })
	check("esc closes Spheres file history and stops nothing", page.git.form == nil and #queue == 0)
	click("kit-g-history")
	while #queue > 0 do reply(if queue[1].argv:find("policy log", 1, true) then { version = 1, commits = {} }
		else with(policy({ owner = "hand", gap = true }), { outside = 1 })) end
	sheet = sheet_or_item(page, mac)
	click("kit-g-stop")
	check("Stop runs policy stop with --yes", queue[1].argv:find("git policy stop --json --yes", 1, true) ~= nil)
	reply({ version = 1, policy = policy({ enabled = false, owner = "hand" }) })
	check("Stop says the past commits stay", find(sheet_or_item(page, mac), "History off. Past commits stay in Git.") ~= nil)
	while #queue > 0 do reply(with(policy({ owner = "hand" }))) end
	click("kit-g-close")

	click("kit-g-history")
	reply({ version = 1, commits = {
		{ commit = "fff0000aaa", short = "fff0000", when = "2026-12-15T10:20:30Z", subject = "Kit: spheres file: outside edit", outside = true },
		{ commit = "abc1234def", short = "abc1234", when = "2026-12-14T09:00:00Z", subject = "Kit: spheres file: Deny skill:x", outside = false },
		{ commit = "0123456abc", short = "0123456", when = "2026-12-13T09:00:00Z", subject = "Kit: spheres file: Edit spheres (Studio: allow, deny; Lab: bundles)", outside = false } },
		more = true, next = "0123456abc" })
	while #queue > 0 do reply(with(policy({ owner = "hand" }))) end
	sheet = sheet_or_item(page, mac)
	local full = "0123456 · Kit: spheres file: Edit spheres (Studio: allow, deny; Lab: bundles)"
	local clipped = "0123456 · Kit: spheres file: Edit spheres (Studio: allow, deny;…"
	check("a long commit subject ends in an ellipsis and keeps its whole text as the title",
		Git.clip(full, 64) == clipped and find(sheet, clipped) ~= nil and find(sheet, full) ~= nil and find(sheet, full).title == full)
	check("the history lists past commits newest first with when, subject and the Outside mark",
		find(sheet, "2026-12-15 10:20 · Outside") ~= nil and find(sheet, "fff0000 · Kit: spheres file: outside edit") ~= nil
		and find(sheet, "2026-12-14 09:00") ~= nil and acts(sheet, "kit-g-restore=abc1234def"))
	check("a list with more commits ends in Show older", acts(sheet, "kit-g-older"))
	click("kit-g-older")
	check("Show older reads the page before the last commit shown", #queue > 0
		and queue[1].argv:find("git policy log --before 0123456abc --json", 1, true) ~= nil and not queue[1].argv:find("--yes", 1, true))
	reply({ version = 1, commits = { { commit = "9999999fff", short = "9999999", when = "2026-12-01T08:00:00Z", subject = "Kit: keep spheres file history", outside = false } },
		more = false })
	while #queue > 0 do reply(with(policy({ owner = "hand" }))) end
	sheet = sheet_or_item(page, mac)
	check("the older page joins the list below the newer one, and the last page has no Show older",
		find(sheet, "fff0000 · Kit: spheres file: outside edit") ~= nil and find(sheet, "9999999 · Kit: keep spheres file history") ~= nil
		and acts(sheet, "kit-g-restore=9999999fff") and not acts(sheet, "kit-g-older") and #page.git.form.log == 4)
	click("kit-g-restore=0000000")
	check("Restore takes only a commit from the list", page.git.form ~= nil and #queue == 0)
	click("kit-g-restore=abc1234def")
	check("Restore drafts the commit's snapshot as a normal plan", page.git.form == nil
		and queue[1].argv:find("plan -", 1, true) ~= nil)
	reply({ version = 1, id = "restore-1", op = "restore-policy", effect = "hash", phase = "planned",
		restore = { commit = "abc1234def", spheres = {
			{ name = "alpha", before = { bundles = {}, allow = {}, deny = { "skill:x" } }, after = { bundles = {}, allow = {}, deny = {} } },
			{ name = "beta", after = { bundles = { "~/beta/.agents" }, allow = {}, deny = {} } } } },
		before = { projects = { { path = "/home/alpha/app", count = 3, tokens = 3400 } } },
		after = { projects = { { path = "/home/alpha/app", count = 1, tokens = 630 } } }, warnings = {}, steps = {} })
	local bar = View.sheet(page)
	check("the Restore draft names its commit", find(bar, "Restore spheres file from abc1234") ~= nil)
	check("the Restore draft shows the reach of each sphere before and after",
		find(bar, "alpha: Denies skill:x → Nothing") ~= nil and find(bar, "beta: No sphere → Uses ~/beta/.agents") ~= nil)
	check("a project count takes the after count's noun and the short token form",
		find(bar, "~/alpha/app: 3 → 1 item · ≈3.4k → ≈630 tokens") ~= nil)
	local function line_class(root, text)
		if not root then return nil end
		if root.p and root.p.text == text then return root.p.class end
		for _, child in root.c or {} do
			local found = line_class(child, text)
			if found then return found end
		end
		return nil
	end
	check("a phone's line names only what changes, one line for each sphere",
		(line_class(bar, "alpha: Stops denying skill:x") or ""):find("kit-only-ph", 1, true) ~= nil
		and (line_class(bar, "beta: New sphere · Uses ~/beta/.agents") or ""):find("kit-only-ph", 1, true) ~= nil
		and (line_class(bar, "alpha: Denies skill:x → Nothing") or ""):find("kit-only-dk", 1, true) ~= nil)
	check("the Restore draft offers Apply", acts(bar, "kit-w-apply=restore-1:hash"))
	while #queue > 0 and not queue[1].argv:find("apply", 1, true) do reply(with(policy({}))) end
	click("kit-w-apply=restore-1:hash")
	check("Apply applies the restore", queue[1].argv:find(" apply ", 1, true) ~= nil and queue[1].argv:find("restore-1 hash --yes", 1, true) ~= nil)
	reply({ version = 1, id = "restore-1", op = "restore-policy", phase = "done" })
	check("an applied restore offers Undo", page.undo and page.undo.id == "restore-1")
	while #queue > 0 do reply(raw) end
	click("kit-w-undo=restore-1")
	check("Undo undoes the restore", #queue > 0 and queue[1].argv:find(" undo ", 1, true) ~= nil and queue[1].argv:find("restore-1 --yes", 1, true) ~= nil)
	reply({ version = 1, id = "restore-1", op = "restore-policy", phase = "undone" })
	check("an undone restore closes its Undo", page.undo == nil)
	while #queue > 0 do reply(raw) end

	refresh(with(policy({ owner = "hand" })))
	click("kit-g-history")
	reply({ version = 1, commits = { { commit = "abc1234def", short = "abc1234", when = "2026-12-14T09:00:00Z", subject = "s", outside = false } } })
	while #queue > 0 do reply(with(policy({ owner = "hand" }))) end
	click("kit-g-restore=abc1234def")
	reply({ version = 1, refused = "You edit the spheres file by hand", actions = { "Copy edit", "Open in editor" },
		manualEdit = { target = "/home/.config/simul/spheres.json", text = "{\"version\":1}" } })
	bar = View.sheet(page)
	check("a hand-owned restore offers Copy edit and Open in editor only",
		acts(bar, "kit-w-copy-edit") and acts(bar, "kit-w-open-edit") and not acts(bar, "kit-w-apply=restore-1:hash"))
	click("kit-w-copy-edit")
	check("Copy edit copies the whole restored text", copied == "{\"version\":1}")
	click("kit-w-open-edit")
	check("Open in editor opens the spheres file", opened == "/home/.config/simul/spheres.json")
	click("kit-w-clear")
	while #queue > 0 do reply(raw) end

	-- A copy-only handoff names no file: Copy edit, and no Open in editor.
	refresh(with(policy({ owner = "chezmoi" })))
	click("kit-g-history")
	reply({ version = 1, commits = { { commit = "abc1234def", short = "abc1234", when = "2026-12-14T09:00:00Z", subject = "s", outside = false } } })
	while #queue > 0 do reply(with(policy({ owner = "chezmoi" }))) end
	click("kit-g-restore=abc1234def")
	reply({ version = 1, refused = "Edit the template source", actions = { "Copy edit" }, manualEdit = { text = "{\"version\":2}" } })
	bar = View.sheet(page)
	check("a copy-only restore offers Copy edit without Open in editor", acts(bar, "kit-w-copy-edit") and not acts(bar, "kit-w-open-edit"))
	opened = nil
	click("kit-w-open-edit")
	click("kit-w-copy-edit")
	check("a copy-only restore copies the text and opens nothing", copied == "{\"version\":2}" and opened == nil)
	click("kit-w-clear")
	while #queue > 0 do reply(raw) end

	refresh(with(policy({ gap = true }), { outside = 1 }))
	click("kit-g-outside")
	reply({ version = 1, head = "abc", token = "tok-p", files = { { path = "policy/spheres.json", change = "changed", policy = true,
		intent = "Deny skill:x in alpha", diff = "@@ -1 +1 @@\n {\n-  \"a\": 1\n+  \"b\": 2\n",
		discard = "2 interrupted writes will be discarded",
		interrupted = { { seq = 4, after = "h4", intent = "Edit spheres (Lab)" }, { seq = 5, after = "h5", intent = "simul import" } } } } })
	sheet = sheet_or_item(page, mac)
	check("the outside row says which interrupted writes Commit discards, on wide and phone",
		find(sheet, "Commit: 2 interrupted writes will be discarded (Edit spheres (Lab); simul import)") ~= nil
		and find(sheet_or_item(page, phone), "Commit: 2 interrupted writes will be discarded (Edit spheres (Lab); simul import)") ~= nil)
	check("the spheres file shows as one outside row with its diff",
		find(sheet, "Spheres file: changed outside Kit (includes Deny skill:x in alpha)") ~= nil and find(sheet, "@@ -1 +1 @@") ~= nil)
	-- Each diff row is a mark column and a text column, so a wrapped line hangs after its mark.
	local function diff_rows(root, out)
		out = out or {}
		if root and root.p and root.p.class == "kit-diff-l" then
			table.insert(out, { root.c[1].p.text, root.c[2].p.text })
		end
		for _, child in (root and root.c) or {} do diff_rows(child, out) end
		return out
	end
	local rows = diff_rows(sheet)
	check("the diff keeps one row per line, its mark in its own column and its indentation", #rows == 4
		and rows[1][1] == "\u{a0}" and rows[1][2] == "@@ -1 +1 @@" and rows[2][1] == "\u{a0}" and rows[2][2] == "{"
		and rows[3][1] == "-" and rows[3][2] == "\u{a0}\u{a0}\"a\": 1" and rows[4][1] == "+" and rows[4][2] == "\u{a0}\u{a0}\"b\": 2")
	check("the outside row opens the live spheres file", acts(sheet, "kit-g-live"))
	check("Commit outside changes has no Not now; a tap outside closes it", only_verbs(sheet) and only_verbs(sheet_or_item(page, phone))
		and outside_closes(sheet) and outside_closes(sheet_or_item(page, phone)))
	while #queue > 0 do reply(with(policy({ gap = true }), { outside = 1 })) end
	Kit.key(page, { name = "escape" })
	check("esc closes Commit outside changes and commits nothing", page.git.form == nil and #queue == 0)
	check("the spheres file row stays an outside change after esc", chip("Outside changes: 1 file · Commit") ~= nil)
	click("kit-g-outside")
	reply({ version = 1, head = "abc", token = "tok-q", files = { { path = "policy/spheres.json", change = "changed", policy = true,
		intent = "Deny skill:x in alpha", diff = "@@ -1 +1 @@\n {\n-  \"a\": 1\n+  \"b\": 2\n" } } })
	while #queue > 0 do reply(with(policy({ gap = true }), { outside = 1 })) end
	click("kit-g-commit")
	check("Commit approves the spheres file row with the list token", queue[1].argv:find("git outside tok-q --json --yes", 1, true) ~= nil)
	reply({ version = 1, commit = "fed4321abc", files = {}, settled = {} })
	while #queue > 0 do reply(with(policy({ secret = true }), { outside = 1 })) end
	click("kit-g-close")
	click("kit-g-outside")
	reply({ version = 1, head = "abc", token = "tok-s", files = { { path = "policy/spheres.json", change = "changed", policy = true, secret = true } } })
	sheet = sheet_or_item(page, mac)
	check("a secret in the spheres file blocks the commit and shows no diff",
		not acts(sheet, "kit-g-commit") and acts(sheet, "kit-g-review") and find(sheet, "@@ -1 +1 @@") == nil)
	while #queue > 0 do reply(with(policy({ secret = true }), { outside = 1 })) end
	click("kit-g-close")

	click("kit-g-outside")
	reply({ version = 1, head = "abc", token = "tok-e", files = {} })
	sheet = sheet_or_item(page, mac)
	check("an empty outside list has no Commit button", find(sheet, "Nothing changed outside Kit.") ~= nil
		and find(sheet, "Commit") == nil and only_verbs(sheet))
	while #queue > 0 do reply(with(policy({ secret = true }), { outside = 1 })) end
	click("kit-g-close")

	refresh(status({ head = "abc1234def", branch = "main", outside = 3 }))
	check("outside changes offer Commit", chip("Outside changes: 3 files · Commit") ~= nil)
	click("kit-g-outside")
	check("Commit lists the outside changes first", queue[1].argv:find("git outside --json", 1, true) ~= nil)
	reply({ version = 1, head = "abc", token = "tok-1", files = { { path = "a.md", change = "added" }, { path = "b.md", change = "changed" }, { path = "c.md", change = "removed" } } })
	sheet = sheet_or_item(page, mac)
	check("the list shows each file", find(sheet, "a.md") ~= nil and find(sheet, "c.md") ~= nil)
	-- Status reads go to the read CLI, so the refresh after the list does not wait behind a write.
	while #queue > 0 do reply(status({ outside = 3 })) end
	click("kit-g-commit")
	check("Commit sends the list's token", queue[1].argv:find("git outside tok-1 --json --yes", 1, true) ~= nil)
	reply({ version = 1, refused = "The list changed" })
	check("a changed list offers Review again", find(sheet_or_item(page, mac), "Review again") ~= nil)
	while #queue > 0 do reply(status({ outside = 3 })) end
	click("kit-w-secret-move=/home/kit/rules/a.md:12")
	check("the Git sheet is modal for another sheet's Move to secrets", page.git.form ~= nil and #queue == 0)
	page.secrets = page.secrets or {}
	-- Two MCP fields on one line: only the one the hit names may move.
	page.secrets.status = { findings = {
		{ path = "/home/kit/mcp/gh.json", line = 4, category = "github-token", server = "gh", ["in"] = "env", key = "OTHER" },
		{ path = "/home/kit/mcp/gh.json", line = 4, category = "github-token", server = "gh", ["in"] = "env", key = "GH_TOKEN" },
	} }
	page.git.form.secrets = { { path = "mcp/gh.json", line = 4, category = "github-token" } }
	check("a hit without a field offers no Move to secrets", find(sheet_or_item(page, mac), "Move to secrets") == nil)
	click("kit-g-move=1")
	check("Move to secrets without a field keeps the Git sheet", page.git.form ~= nil and #queue == 0)
	page.git.form.secrets = { { path = "mcp/gh.json", line = 4, category = "github-token", server = "gh", ["in"] = "env", key = "GONE" } }
	check("a field that is no longer in the secret status offers no Move to secrets", find(sheet_or_item(page, mac), "Move to secrets") == nil)
	page.git.form.secrets = { { path = "mcp/gh.json", line = 4, category = "github-token", server = "gh", ["in"] = "env", key = "GH_TOKEN" } }
	check("a current MCP field offers Move to secrets", find(sheet_or_item(page, mac), "Move to secrets") ~= nil)
	click("kit-g-move=1")
	moved = page.git.form == nil
	check("Move to secrets drafts a move of exactly that field", #queue == 1 and queue[1].argv:find("secret move", 1, true) ~= nil)
	check("Move to secrets leaves the Git sheet for the secrets flow", moved)
end
do
	-- An item's details edit its fields in place: each field saves when the reader leaves it, through
	-- the direct path. No surprise applies at once with Undo; a surprise keeps the draft.
	local focused
	local page = Kit.init({}, api, nil, { render = function() end, focus = function(id) focused = id end, reveal = function() end,
		save = function() return true end })
	table.clear(requests)
	table.clear(field_reads)
	open_page(page)
	finish(pattern_scan())
	local path = "main.app.body.kit.kit-item.body.ib.cols.rest.kit-fields.field-%s.editor"
	local function fields(description)
		answer_fields({ { key = "name", value = "publish-manual", present = true }, { key = "description", value = description, present = true },
			{ key = "args", value = { "--one", "--two" }, present = true } })
	end
	local function type_in(name, text)
		local id = string.format(path, name)
		Kit.event(page, { ev = "focus", id = id })
		local old = page.fields.buffers[name].text
		Kit.event(page, { ev = "edit", id = id, from = 0, to = utf8.len(old), text = text, cursor = utf8.len(text), len = utf8.len(old) })
	end
	local function edit_reply(id, surprises)
		return { version = 1, id = id, op = "edit", effect = id .. "-hash", phase = "planned", surprises = surprises,
			selection = { { kind = "skill", name = "publish-manual", path = "/home/alpha/.agents/skills/publish-manual/SKILL.md" } },
			before = { projects = {} }, after = { projects = {} }, warnings = {}, steps = {} }
	end
	Kit.act(page, "kit-row", page.stamp .. ":1")
	check("opening an editable item reads its fields", #field_reads == 1 and #requests == 0)
	fields("Before")
	local details = View.body(page, nil, { cols = 140, rows = 45 })
	check("the details show the fields in place and no Edit fields verb",
		by_key(details, "kit-fields") ~= nil and by_key(by_key(details, "field-description"), "editor").p.text == "Before"
			and by_key(by_key(details, "field-args"), "editor").p.text == "--one\n--two"
			and not visible(details, "Edit fields") and not visible(details, "Review change"))

	type_in("description", "Edited in place")
	check("typing alone saves nothing", #requests == 0)
	Kit.act(page, "kit-w-field-leave")
	check("leaving the field plans its edit against the value Kit read",
		#requests == 1 and requests[1].argv[6] == "plan" and inputs.request.op == "edit"
			and inputs.request.fields.description == "Edited in place" and inputs.request.expected.description == "Before"
			and inputs.request.expectedPresent.description == true and inputs.request.fields.name == nil)
	finish(edit_reply("desc", {}))
	check("an edit with no surprise applies with no Apply", #requests == 1 and requests[1].argv[6] == "apply"
		and table.find(requests[1].argv, "desc") and table.find(requests[1].argv, "desc-hash"))
	finish({ version = 1, id = "desc", op = "edit", phase = "done" })
	local bar = View.footer(page)[1]
	check("the edit leaves Undo in the foot, no Keep, and the item open",
		page.undo.id == "desc" and visible(bar, "Undo") and not visible(bar, "Keep")
			and page.selected ~= nil and page.fields.original.description == "Edited in place")
	finish(pattern_scan())
	check("after the write Kit reads the fields again", #field_reads == 1)
	fields("Edited in place")
	Kit.act(page, "kit-w-undo", "desc")
	check("Undo takes the edit back", requests[1].argv[6] == "undo" and table.find(requests[1].argv, "desc"))
	finish({ version = 1, id = "undo-desc", parent = "desc", op = "undo-edit", phase = "done" })
	finish(pattern_scan())
	fields("Before")
	check("after Undo the field shows the file's value again", page.undo == nil and page.fields.buffers.description.text == "Before")

	-- The list field: one entry per line, saved as a list. The page is narrow here (a phone, a split).
	page.wide = false
	type_in("args", "--one\n\n --three ")
	Kit.key(page, { name = "enter", meta = true })
	check("⌘⏎ saves a list field as a list of its lines", inputs.request.fields.args[1] == "--one" and inputs.request.fields.args[2] == "--three"
		and #inputs.request.fields.args == 2 and inputs.request.expected.args[2] == "--two")
	finish(edit_reply("args", { "Another skill named publish-manual: /home/beta/.agents/skills/publish-manual/SKILL.md" }))
	bar = View.sheet(page)
	check("a surprise keeps the draft with Apply", #requests == 0 and visible(bar, "Apply")
		and visible(bar, "Another skill named publish-manual: ~/beta/.agents/skills/publish-manual/SKILL.md"))
	check("on a narrow page the draft opens over the item, which stays open", not page.wide and page.selected ~= nil)
	Kit.key(page, { name = "escape" })
	check("closing the draft (esc, the phone's pull) keeps the item open", page.write.request == nil and page.selected ~= nil)

	-- Errors sit at their field.
	type_in("name", "")
	check("an empty name says so at the field as the reader types", require("../lib/kit_write").field_problem(page.fields, "name") == "Enter a name")
	Kit.key(page, { name = "enter" })
	check("an empty name does not plan", #requests == 0 and page.fields.errors.name == "Enter a name")
	type_in("name", "review")
	Kit.key(page, { name = "enter" })
	inputs.reply = { version = 1, refused = "An item with the new name is already in /home/alpha/.agents", field = "name" }
	table.remove(requests, 1).done({ status = 1, stdout = "reply" })
	details = View.body(page, nil, { cols = 140, rows = 45 })
	check("a taken name is an error at the name field, not in the foot",
		page.fields.errors.name == "An item with the new name is already in /home/alpha/.agents" and page.write.error == nil
			and visible(details, "An item with the new name is already in /home/alpha/.agents") and not visible(View.footer(page)[1], "An item with the new name is already in /home/alpha/.agents"))
	type_in("name", "publish-manual")
	type_in("description", "Mine")
	Kit.act(page, "kit-w-field-leave")
	inputs.reply = { version = 1, refused = "The field description changed in /x", field = "description", fieldChanged = true }
	table.remove(requests, 1).done({ status = 1, stdout = "reply" })
	check("a field that changed on disk reads the file again", #field_reads == 1)
	fields("Changed on disk")
	check("the field shows the new value and says so, with the reader's text one tap away",
		page.fields.buffers.description.text == "Changed on disk" and page.fields.errors.description ~= nil
			and page.fields.mine.text == "Mine" and visible(View.body(page, nil, { cols = 140, rows = 45 }), "Use my text"))
	Kit.act(page, "kit-w-field-mine")
	check("Use my text puts it back in the field", page.fields.buffers.description.text == "Mine" and page.fields.focus == "description"
		and focused == string.format(path, "description"))
	Kit.key(page, { name = "escape" })
	check("esc leaves the field, and leaving saves it against the value Kit read again",
		inputs.request.fields.description == "Mine" and inputs.request.expected.description == "Changed on disk")
	finish(edit_reply("mine", {}))
	finish({ version = 1, id = "mine", op = "edit", phase = "done" })
	finish(pattern_scan())
	Kit.act(page, "kit-close")
	check("closing the item keeps the change's Undo, with no journal call", page.undo.id == "mine" and #requests == 0)

	-- The first change to a plain folder asks; Allow retries the edit, and its refusal still sits at the field.
	Kit.act(page, "kit-row", page.stamp .. ":1")
	fields("Before")
	type_in("name", "review")
	Kit.key(page, { name = "enter" })
	inputs.reply = { version = 1, refused = "No local consent to change /home/alpha/.agents", consentTarget = "/home/alpha/.agents" }
	table.remove(requests, 1).done({ status = 1, stdout = "reply" })
	check("a first change asks for consent and keeps the edit for the answer",
		page.write.form and page.write.form.kind == "consent" and page.write.form.retry.fields.name == "review")
	Kit.act(page, "kit-w-grant", "/home/alpha/.agents")
	finish({ version = 1, operation = "grant-edit" })
	finish({ version = 1, receipt = "edit-permission" })
	local plan_at
	for i, entry in requests do if entry.argv[6] == "plan" then plan_at = i end end
	check("Allow plans the same edit again", plan_at ~= nil and inputs.request.op == "edit" and inputs.request.fields.name == "review")
	while requests[1] and requests[1].argv[6] ~= "plan" do finish(pattern_scan()) end
	inputs.reply = { version = 1, refused = "An item with the new name is already in /home/alpha/.agents", field = "name" }
	table.remove(requests, 1).done({ status = 1, stdout = "reply" })
	check("the retried edit's refusal sits at its field, not in the foot",
		page.fields.errors.name == "An item with the new name is already in /home/alpha/.agents" and page.write.error == nil
			and page.write.request == nil and not visible(View.footer(page)[1], "An item with the new name is already in /home/alpha/.agents"))
	while requests[1] do finish(pattern_scan()) end
	-- The consent was a write, so Kit reads the fields again; the refused text stays.
	fields("Before")
	check("the fields read after the consent keep the refused text", page.fields.reload == nil and page.fields.buffers.name.text == "review")

	-- After a source change (Add source, Move to Kit, Update) Kit holds only its result until the next
	-- write. An edit left in a field is such a write: its consent sheet must survive Allow, which
	-- once closed it and saved nothing.
	page.write = { source_only = true }
	type_in("name", "renamed")
	Kit.key(page, { name = "enter" })
	inputs.reply = { version = 1, refused = "No local consent to change /home/alpha/.agents", consentTarget = "/home/alpha/.agents" }
	table.remove(requests, 1).done({ status = 1, stdout = "reply" })
	check("an edit after a source change asks for consent in a sheet Kit keeps",
		page.write.form and page.write.form.kind == "consent" and Kit.save(page).write.form.kind == "consent")
	Kit.act(page, "kit-w-grant", "/home/alpha/.agents")
	check("Allow after a source change asks the CLI to prepare the grant",
		requests[1] ~= nil and table.find(requests[1].argv, "consent") ~= nil and table.find(requests[1].argv, "prepare") ~= nil)
	finish({ version = 1 })
	check("a prepare reply without its operation says so in the sheet",
		page.write.form.kind == "consent" and page.write.error ~= nil and visible(View.sheet(page), page.write.error))
	Kit.act(page, "kit-w-grant", "/home/alpha/.agents")
	finish({ version = 1, operation = "grant-again" })
	finish({ version = 1, refused = "Kit cannot change this folder: it is a link" })
	check("a refused grant stays in the sheet beside Allow",
		page.write.form.kind == "consent" and page.write.error == "Kit cannot change this folder: it is a link"
			and visible(View.sheet(page), "Kit cannot change this folder: it is a link") and visible(View.sheet(page), "Allow"))
	Kit.act(page, "kit-w-close")
	while requests[1] do finish(pattern_scan()) end
	Kit.leave(page)
end
do
	-- A review row's Fix opens the item with the caret in the field its notice names.
	local focused
	local page = Kit.init({}, api, nil, { render = function() end, focus = function(id) focused = id end, reveal = function() end,
		save = function() return true end })
	table.clear(requests)
	table.clear(field_reads)
	open_page(page)
	local data = pattern_scan()
	data.notices = { { path = data.items[1].path, message = "Blank skill description" } }
	finish(data)
	Kit.act(page, "kit-review", "fault")
	local row = View.body(page)
	check("a review row with a notice offers Fix", any_node(row, function(p) return p.actions and p.actions.click == "kit-w-row-fix=" .. page.stamp .. ":1" end))
	Kit.act(page, "kit-w-row-fix", page.stamp .. ":1")
	answer_fields({ { key = "name", value = "publish-manual", present = true }, { key = "description", value = "", present = true } })
	check("Fix opens the item and puts the caret in its description",
		page.selected == page.model.items[1].key and page.fields.focus == "description"
			and focused == "main.app.body.kit.kit-item.body.ib.cols.rest.kit-fields.field-description.editor")
	Kit.leave(page)
end
local FIELD_PATH = "main.app.body.kit.kit-item.body.ib.cols.rest.kit-fields.field-%s.editor"
local function type_field(st, name, text)
	local id = string.format(FIELD_PATH, name)
	Kit.event(st, { ev = "focus", id = id })
	local old = st.fields.buffers[name].text
	Kit.event(st, { ev = "edit", id = id, from = 0, to = utf8.len(old), text = text, cursor = utf8.len(text), len = utf8.len(old) })
end
local function skill_fields(description, args)
	answer_fields({ { key = "name", value = "publish-manual", present = true }, { key = "description", value = description, present = true },
		{ key = "args", value = args or { "--one" }, present = true } })
end
local function field_edit_reply(id, surprises)
	return { version = 1, id = id, op = "edit", effect = id .. "-hash", phase = "planned", surprises = surprises,
		selection = { { kind = "skill", name = "publish-manual", path = "/home/alpha/.agents/skills/publish-manual/SKILL.md" } },
		before = { projects = {} }, after = { projects = {} }, warnings = {}, steps = {} }
end
local function refuse_with(raw)
	inputs.reply = raw
	table.remove(requests, 1).done({ status = 1, stdout = "reply" })
end
do
	-- Text in a field that did not save outlives Kit and a reload, with the value it began from: it comes
	-- back in its field, is not saved on the way, and its save expects that value.
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end,
		save = function() return true end })
	table.clear(requests)
	table.clear(field_reads)
	open_page(page)
	finish(pattern_scan())
	Kit.act(page, "kit-row", page.stamp .. ":1")
	skill_fields("Before")
	type_field(page, "description", "Typed before leaving")
	Kit.leave(page)
	check("leaving Kit with text in a field plans nothing", #requests == 0)
	open_page(page)
	finish({ version = 1, unchanged = true })
	Kit.act(page, "kit-row", page.stamp .. ":1")
	skill_fields("Before")
	check("back in Kit the field holds the text, marked as not saved",
		page.fields.buffers.description.text == "Typed before leaving" and #requests == 0
			and visible(View.body(page, nil, { cols = 140, rows = 45 }), "Not saved yet"))
	local key = page.fields.item
	local record = Kit.save(page)
	Kit.leave(page)
	check("Kit.save keeps the text with the value it began from",
		record.field_drafts[key].description.text == "Typed before leaving" and record.field_drafts[key].description.value == "Before")
	local again = Kit.init({}, api, record, { render = function() end, focus = function() end, reveal = function() end,
		save = function() return true end })
	open_page(again)
	finish(pattern_scan())
	Kit.act(again, "kit-row", again.stamp .. ":1")
	skill_fields("Changed in another window")
	check("after a reload the field holds the text and still expects the value it began from",
		again.fields.buffers.description.text == "Typed before leaving" and again.fields.values.description == "Before" and #requests == 0)
	Kit.event(again, { ev = "focus", id = string.format(FIELD_PATH, "description") })
	Kit.act(again, "kit-w-field-leave")
	check("its save expects that value, so another window's change cannot be overwritten",
		#requests == 1 and inputs.request.fields.description == "Typed before leaving" and inputs.request.expected.description == "Before")
	refuse_with({ version = 1, refused = "The field description changed in /x", field = "description", fieldChanged = true })
	skill_fields("Changed in another window")
	check("the conflict shows the file's value and keeps the text one tap away",
		again.fields.buffers.description.text == "Changed in another window" and again.fields.mine.text == "Typed before leaving")
	Kit.leave(again)
end
do
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end,
		save = function() return true end })
	table.clear(requests)
	table.clear(field_reads)
	open_page(page)
	finish(pattern_scan())
	Kit.act(page, "kit-row", page.stamp .. ":1")
	skill_fields("Before")
	local key = page.selected
	type_field(page, "description", "First")
	Kit.act(page, "kit-w-field-leave")
	finish(field_edit_reply("typed-back", {}))
	type_field(page, "description", "Before")
	finish({ version = 1, id = "typed-back", op = "edit", phase = "done" })
	Kit.leave(page)
	local draft = Kit.save(page).field_drafts[key].description
	check("typing the old value back during Apply survives leaving and expects the saved text",
		draft.text == "Before" and draft.value == "First")
end
do
	-- The fields read again after a save stay shown and in use: keys typed in the next field go there,
	-- never to Kit's shortcuts, and the field keeps its text and caret when the new values come.
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end,
		save = function() return true end })
	table.clear(requests)
	table.clear(field_reads)
	open_page(page)
	finish(pattern_scan())
	Kit.act(page, "kit-row", page.stamp .. ":1")
	skill_fields("Before")
	type_field(page, "description", "Saved on the way")
	local args = string.format(FIELD_PATH, "args")
	Kit.event(page, { ev = "focus", id = args })
	check("moving to the next field saves the one left", #requests == 1 and inputs.request.fields.description == "Saved on the way")
	finish(field_edit_reply("next-field", {}))
	finish({ version = 1, id = "next-field", op = "edit", phase = "done" })
	finish(pattern_scan())
	check("after the save Kit reads the fields again", #field_reads == 1 and page.undo and page.undo.id == "next-field")
	local details = View.body(page, nil, { cols = 140, rows = 45 })
	check("while Kit reads them, the fields stay shown", by_key(by_key(details, "field-args"), "editor") ~= nil)
	Kit.key(page, { name = "u", text = "u" })
	Kit.key(page, { name = "x", text = "x" })
	Kit.event(page, { ev = "edit", id = args, from = 7, to = 7, text = "!", cursor = 8, len = 7 })
	check("keys and edits typed meanwhile go into the field, not to Undo or Delete",
		#requests == 0 and page.undo.id == "next-field" and page.fields.buffers.args.text == "--oneux!")
	skill_fields("Saved on the way")
	check("the new values keep the field in use, its typed text and its caret",
		page.fields.focus == "args" and page.fields.buffers.args.text == "--oneux!" and page.fields.buffers.args.cursor == 8
			and page.fields.original.description == "Saved on the way" and #requests == 0)
	Kit.act(page, "kit-w-field-leave")
	check("leaving it saves against the values read", #requests == 1 and requests[1].argv[6] == "plan"
		and inputs.request.fields.args[1] == "--oneux!" and inputs.request.expected.args[1] == "--one")
	finish(field_edit_reply("args-saved", {}))
	while requests[1] and not (requests[1].argv[6] == "apply") do finish({ version = 1, id = "next-field", op = "edit", phase = "done", closed = true }) end
	finish({ version = 1, id = "args-saved", op = "edit", phase = "done" })
	finish(pattern_scan())
	check("that save reads the fields again too", #field_reads == 1)
	type_field(page, "description", "Left while Kit reads")
	Kit.act(page, "kit-w-field-leave")
	check("a field left while Kit reads waits for the new values", #requests == 0)
	skill_fields("Saved on the way", { "--oneux!" })
	check("then it saves against them", #requests == 1 and requests[1].argv[6] == "plan"
		and inputs.request.fields.description == "Left while Kit reads" and inputs.request.expected.description == "Saved on the way")
	refuse_with({ version = 1, refused = "stop" })
	Kit.act(page, "kit-w-clear")
	while requests[1] do finish(pattern_scan()) end
	Kit.leave(page)
end
do
	-- A save and the reader's next keys, an item switch while a write runs, a rule's conflict, a list
	-- whose entries a line cannot hold, and the last change's Undo through the next plan.
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end,
		save = function() return true end })
	table.clear(requests)
	table.clear(field_reads)
	page.wide = true
	open_page(page)
	finish(pattern_scan())
	Kit.act(page, "kit-row", page.stamp .. ":1")
	skill_fields("Before")
	type_field(page, "description", "First")
	Kit.act(page, "kit-w-field-leave")
	type_field(page, "description", "First and more")
	finish(field_edit_reply("first", {}))
	finish({ version = 1, id = "first", op = "edit", phase = "done" })
	check("a save marks only the text it sent as saved",
		page.fields.original.description == "First" and page.fields.buffers.description.text == "First and more")
	finish(pattern_scan())
	skill_fields("First")
	check("the fields read again keep the newer text, expecting what the save wrote",
		page.fields.buffers.description.text == "First and more" and page.fields.values.description == "First")

	-- The next change plans with the last change's Undo open: a refusal leaves it, and the next Apply replaces it.
	Kit.act(page, "kit-w-field-leave")
	check("the next change plans with the last one still open", #requests == 1 and requests[1].argv[6] == "plan"
		and inputs.request.expected.description == "First" and page.undo.id == "first")
	refuse_with({ version = 1, refused = "stop" })
	check("a refused plan keeps the last change's Undo", page.undo.id == "first" and #requests == 0)
	Kit.act(page, "kit-w-clear")

	-- Leave a field to start a write, type in another while it runs, then open another item.
	type_field(page, "name", "publish-later")
	Kit.act(page, "kit-w-field-leave")
	type_field(page, "description", "Typed during the write")
	Kit.act(page, "kit-row", page.stamp .. ":2")
	refuse_with({ version = 1, refused = "stop" })
	Kit.act(page, "kit-w-clear")
	answer_fields({ { key = "condition", value = { "foo", "bar" }, present = true } })
	Kit.act(page, "kit-row", page.stamp .. ":1")
	skill_fields("First")
	check("text typed in a field while a write ran is back after the item switch, not saved, with no journal call",
		page.fields.buffers.description.text == "Typed during the write" and #requests == 0 and page.undo.id == "first")

	-- A rule whose condition changed in another window keeps the reader's rows one tap away.
	Kit.act(page, "kit-row", page.stamp .. ":2")
	answer_fields({ { key = "condition", value = { "foo", "bar" }, present = true } })
	type_field(page, page.fields.conditions[1], "mine")
	Kit.act(page, "kit-w-field-leave")
	check("leaving the rule plans its rows against the ones Kit read",
		inputs.request.fields.condition[1] == "mine" and inputs.request.fields.condition[2] == "bar" and inputs.request.expected.condition[1] == "foo")
	refuse_with({ version = 1, refused = "The field condition changed in /x", field = "condition", fieldChanged = true })
	answer_fields({ { key = "condition", value = { "theirs" }, present = true } })
	local rows = page.fields.conditions
	check("the rule shows the file's rows, says so, and offers Use my text",
		#rows == 1 and page.fields.buffers[rows[1]].text == "theirs" and page.fields.errors[rows[1]] ~= nil
			and visible(View.body(page, nil, { cols = 140, rows = 45 }), "Use my text"))
	Kit.act(page, "kit-w-field-mine")
	rows = page.fields.conditions
	check("Use my text puts the reader's rows back", #rows == 2 and page.fields.buffers[rows[1]].text == "mine"
		and page.fields.buffers[rows[2]].text == "bar" and page.fields.mine == nil)
	Kit.act(page, "kit-w-field-leave")
	check("and they save against the rows the file holds now",
		inputs.request.fields.condition[2] == "bar" and inputs.request.expected.condition[1] == "theirs")
	refuse_with({ version = 1, refused = "stop" })
	Kit.act(page, "kit-w-clear")

	-- Always pressed while another change applies (its journal entry runs): the press waits and shows, then saves.
	Kit.act(page, "kit-row", page.stamp .. ":2")
	if page.fields.loading then answer_fields({ { key = "condition", value = { "foo" }, present = true } }) end
	page.fields.values.alwaysApply, page.fields.presence.alwaysApply = true, true
	page.recover_id = "applying"
	local before_always = #requests
	Kit.act(page, "kit-w-always", "off")
	check("Always pressed during Apply waits, shows its new state and sends nothing", page.fields.always_queued == false
		and Write.always(page.fields) == false and #requests == before_always)
	page.recover_id = nil
	Write.sync_fields(page)
	check("once Kit can write, the waiting Always saves", #requests == before_always + 1 and inputs.request.op == "edit"
		and inputs.request.fields.alwaysApply == api.json.null and inputs.request.expected.alwaysApply == true
		and inputs.request.expectedPresent.alwaysApply == true and page.fields.always_queued == nil)
	refuse_with({ version = 1, refused = "stop" })
	Kit.act(page, "kit-w-clear")
	-- Turn on and the other write verbs are off while Kit cannot take a write: no press is lost.
	page.write_busy = true
	local Writes = require("../lib/kit_write_view")
	local off_label, off_act = Writes.fix(page, { disabled = true, kind = "skill", name = "x", index = 1, path = "/home/alpha/.agents/skills/x/SKILL.md",
		group = page.model.items[1].group })
	check("Turn on is off while a write runs", off_label == "Turn on" and off_act == nil)
	page.write_busy = nil

	-- A list with an empty entry or one with an edge space shows as its JSON list, and saves as it is.
	Kit.act(page, "kit-row", page.stamp .. ":1")
	skill_fields("First", { "--a", "", " b " })
	check("a list that a line per entry cannot hold shows as its JSON list", page.fields.buffers.args.text == '["--a", "", " b "]')
	local typed = '["--c", "", " b "]'
	inputs[typed] = { "--c", "", " b " }
	type_field(page, "args", typed)
	Kit.key(page, { name = "enter", meta = true })
	local sent = inputs.request.fields.args
	check("editing one entry keeps the empty entry and the spaces", #sent == 3 and sent[1] == "--c" and sent[2] == "" and sent[3] == " b ")
	refuse_with({ version = 1, refused = "stop" })
	Kit.act(page, "kit-w-clear")
	type_field(page, "args", "[oops")
	Kit.key(page, { name = "enter", meta = true })
	check("a JSON list that does not read is an error at the field", #requests == 0
		and page.fields.errors.args == "Enter one entry a line, or a JSON list of text")
	Kit.leave(page)
	while requests[1] do finish({ version = 1, id = "first", op = "edit", phase = "done", closed = true }) end
end
do
	-- New bundle and New list name their result: ⏎ in the name makes it, with no Review round.
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end,
		save = function() return true end })
	table.clear(requests)
	table.clear(field_reads)
	open_page(page)
	finish(pattern_scan())
	Kit.act(page, "kit-w-new-bundle")
	page.write_focus = "name"
	Kit.key(page, { name = "B", text = "Bad name" })
	local sheet = View.sheet(page)
	check("a bundle name Kit cannot use says so at the field and turns the verb off with the reason",
		visible(sheet, "Use lowercase letters, numbers, dashes or underscores") and by_key(sheet, "review").p.actions == nil)
	Kit.key(page, { name = "enter" })
	check("⏎ with a problem plans nothing", #requests == 0)
	Edit.set(page.write.form.buffers.name, "demos")
	Kit.key(page, { name = "enter" })
	check("⏎ in the name creates the bundle", #requests == 1 and inputs.request.op == "new-bundle" and inputs.request.name == "demos")
	finish({ version = 1, id = "bundle", op = "new-bundle", effect = "b", phase = "planned", surprises = {},
		before = { projects = {} }, after = { projects = {} }, warnings = {}, steps = {} })
	check("a new bundle with no surprise applies at once", #requests == 1 and requests[1].argv[6] == "apply")
	finish({ version = 1, id = "bundle", op = "new-bundle", phase = "done" })
	check("the new bundle leaves Undo without Keep", page.undo.id == "bundle"
		and not visible(View.footer(page)[1], "Keep") and page.write.form == nil)
	finish(pattern_scan())

	-- Other list… names its list: a choice with no surprise applies.
	Kit.act(page, "kit-w-cell-pick", page.stamp .. ":1:1")
	Kit.act(page, "kit-w-other-list", "Review")
	check("Other list… plans the list for the sphere in view", #requests == 1 and requests[1].argv[6] == "plan"
		and inputs.request.op == "other-list" and inputs.request.list == "Review" and inputs.request.action == "add"
		and page.undo.id == "bundle")
	finish({ version = 1, id = "list", op = "other-list", effect = "l", phase = "planned", surprises = {},
		before = { projects = {} }, after = { projects = {} }, warnings = {}, steps = {} })
	check("Other list… with no surprise applies at once, with no journal call for the last change", #requests == 1 and requests[1].argv[6] == "apply")
	finish({ version = 1, id = "list", op = "other-list", phase = "done" })
	finish(pattern_scan())
	Kit.act(page, "kit-w-cell-pick", page.stamp .. ":1:1")
	Kit.act(page, "kit-w-other-list", "Review")
	finish({ version = 1, id = "list2", op = "other-list", effect = "l2", phase = "planned", surprises = { "beta: also uses list Review" },
		before = { projects = {} }, after = { projects = {} }, warnings = { "beta: also uses list Review" }, steps = {} })
	check("a list that another sphere uses keeps its draft", #requests == 0 and visible(View.sheet(page), "Apply")
		and visible(View.sheet(page), "beta: also uses list Review") and page.undo.id == "list")
	Kit.act(page, "kit-w-clear")

	-- Set up Kit folder: a folder path or nothing, and the verb says what it does.
	page.model.default_kit_folder = "/home/.config/simul/kit"
	Kit.act(page, "kit-w-setup-folder")
	Edit.set(page.write.form.buffers.folder, "kit")
	local setup = View.sheet(page)
	check("Set up names a folder path it cannot use and stays off with the reason",
		visible(setup, "Enter an absolute folder path") and by_key(setup, "review").p.title == "Enter an absolute folder path"
			and by_key(setup, "review").p.actions == nil and visible(setup, "Set up"))
	Edit.set(page.write.form.buffers.folder, "~/kit")
	page.write_focus = "folder"
	Kit.key(page, { name = "enter" })
	check("⏎ sets up the folder through the direct path", inputs.request.op == "setup-folder" and inputs.request.destination == "/home/kit")
	finish({ version = 1, id = "setup", op = "setup-folder", effect = "s", phase = "planned", surprises = {}, kitFolder = { path = "/home/kit" },
		before = { projects = {} }, after = { projects = {} }, warnings = {}, steps = {} })
	check("a Kit folder with no Shelf to move applies at once", #requests == 1 and requests[1].argv[6] == "apply")
	finish({ version = 1, id = "setup", op = "setup-folder", phase = "done" })
	check("a folder set up at once leaves Undo with no Keep", page.undo.id == "setup" and not visible(View.footer(page)[1], "Keep"))
	Kit.leave(page)
end
do
	-- Allow in one sphere: a cell that a shared list denies opens there only, a restricted one gets the
	-- sphere's own allow, and a closed cell offers no lists to deny it in.
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end,
		save = function() return true end })
	table.clear(requests)
	table.clear(field_reads)
	open_page(page)
	-- Each reply is a new table: the page keeps parts of the one it reads.
	local function shared_scan()
		local data = scan(4300)
		data.policyFile = "/home/spheres.json"
		data.lists = { "Review", "Off in alpha", "Off in beta", "Team" }
		data.columns[2] = { name = "beta", project = "/home/beta", checked = true, cells = {
			["2"] = { state = "closed", list = "Review", reason = "Closed by list Review" },
			["4"] = { state = "open" },
		} }
		return data
	end
	finish(shared_scan())
	local Write = require("../lib/kit_write")
	local function choices()
		local out = {}
		for _, row in Write.choices(page, page.write.form) do table.insert(out, row.text) end
		return table.concat(out, " | ")
	end
	local function stop()
		finish({ version = 1, refused = "stop" })
		Kit.act(page, "kit-w-close")
	end
	Kit.act(page, "kit-w-cell-row", page.stamp .. ":2:1")
	check("a click on a cell a shared list denies allows it in that sphere only", #requests == 1
		and inputs.request.op == "allow" and inputs.request.list == "Review" and inputs.request.spheres[1] == "alpha"
		and #inputs.request.spheres == 1)
	check("the cell shows the allow at once", Write.pending_cell(page, page.model.items[2], page.model.columns[1]) == "open")
	finish({ version = 1, id = "allow", op = "allow", effect = "a", phase = "planned", surprises = {},
		selection = { { name = "review", kind = "rule", path = page.model.items[2].path } },
		reach = { list = "Review", item = "rule:review", allowIn = "alpha", kept = { "beta", "/home/gamma/one" }, copies = {},
			spheres = { { sphere = "alpha", before = { open = false }, after = { open = true } } }, policyChanges = {} },
		before = { projects = {} }, after = { projects = {} }, warnings = {}, steps = {} })
	check("an allow with no surprise applies at once", #requests == 1 and requests[1].argv[6] == "apply")
	finish({ version = 1, id = "allow", op = "allow", phase = "done" })
	check("its Undo line names the holders that keep the deny",
		page.undo.id == "allow" and page.undo.what == "Allow review in alpha · beta, ~/gamma/one keep the deny")
	finish(shared_scan())

	Kit.act(page, "kit-w-cell-pick", page.stamp .. ":2:1")
	local shared = choices()
	check("a shared deny offers Allow here and the lift for every sphere, and no list to deny it in",
		shared == "Allow in alpha | Lift for every sphere using Review")
	Kit.act(page, "kit-w-lift")
	check("the lift for every sphere keeps the old lift", inputs.request.op == "lift" and inputs.request.list == "Review")
	stop()

	Kit.act(page, "kit-w-cell-pick", page.stamp .. ":1:1")
	check("a restricted cell offers Allow here before the file", choices() == "Allow in alpha | Edit restriction in spheres…")
	Kit.act(page, "kit-w-allow")
	check("Allow on a restricted cell plans the sphere's own allow", #requests == 1 and inputs.request.op == "allow"
		and inputs.request.list == "Publishing" and inputs.request.spheres[1] == "alpha")
	finish({ version = 1, id = "glob", op = "allow", effect = "g", phase = "planned",
		surprises = { "alpha: skill:publish-* also allows publish-other" },
		reach = { list = "Allow in alpha", item = "skill:publish-manual", allowIn = "alpha", opens = { "skill:publish-*" }, copies = {},
			spheres = {}, policyChanges = {} },
		before = { projects = {} }, after = { projects = {} }, warnings = { "alpha: skill:publish-* also allows publish-other" }, steps = {} })
	check("a pattern that opens another skill waits as a draft that names it", #requests == 0
		and visible(View.sheet(page), "alpha: skill:publish-* also allows publish-other")
		and visible(View.sheet(page), "Allow publish-manual in alpha · by pattern skill:publish-*"))
	Kit.act(page, "kit-w-clear")

	local hold
	any_node(View.body(page, nil, phone), function(p)
		if p.key == "c1" and (p.class or ""):find("kit-chip-i", 1, true) then hold = p.actions.hold; return true end
		return false
	end)
	check("the phone draws the restricted chip", hold ~= nil)
	do
		check("the hold menu allows a restricted chip in the sphere", hold[1].label == "Allow in alpha" and hold[1].detail == "Publishing"
			and hold[1].id == "kit-chip-allow=" .. page.stamp .. ":1:1")
		Kit.act(page, "kit-chip-allow", page.stamp .. ":1:1")
		check("its Allow plans at once", #requests == 1 and inputs.request.op == "allow" and inputs.request.list == "Publishing")
		finish({ version = 1, refused = "List Allow in alpha also applies in beta. Edit it in spheres." })
		check("a refused allow opens the choices with the reason", page.write.form and page.write.form.kind == "cell"
			and visible(View.sheet(page), "List Allow in alpha also applies in beta. Edit it in spheres."))
		Kit.act(page, "kit-w-close")
	end

	Kit.act(page, "kit-w-cell-pick", page.stamp .. ":4:1")
	check("an open cell offers Deny and the lists, not another sphere's own Off list",
		choices() == "Deny | Review | Off in alpha | Team | New list…")
	Kit.leave(page)
end

-- Simul's Settings › Projects › Kit asks for Set up Kit folder before Kit has
-- scanned, on a first visit whose tour is still due: the form opens once the
-- scan lands, and Simul's Kit display no longer offers the folder rows.
do
	while requests[1] do table.remove(requests, 1) end
	kv.kit_tour_seen_v1 = nil
	local queued = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end, folder_settings = true })
	Kit.enter(queued)
	open_page(queued)
	Kit.queue(queued, "kit-w-setup-folder")
	check("a queued Kit form waits for the scan", queued.write.form == nil and queued.queued == "kit-w-setup-folder")
	-- Installing Spheres reloads the plugin before the scan: the saved view keeps the ask.
	local saved = Kit.save(queued)
	Kit.leave(queued)
	while requests[1] do table.remove(requests, 1) end
	queued = Kit.init({}, api, saved, { render = function() end, focus = function() end, reveal = function() end, folder_settings = true })
	Kit.enter(queued)
	open_page(queued)
	local raw = scan(2)
	raw.defaultKitFolder = "/home/.config/simul/kit"
	finish(raw)
	drain_secrets()
	local form = queued.write.form
	check("the queued Set up Kit folder opens after the scan, ahead of the tour",
		form ~= nil and form.kind == "setup-folder" and queued.queued == nil and Kit.tour_step(queued) == nil
		and form.buffers.folder.text == "~/.config/simul/kit")
	Kit.act(queued, "kit-w-close")
	queued.display = true
	local popup = View.find(queued)
	check("with folder settings elsewhere, Kit display has no Kit folder rows",
		not any_node(popup, function(p) return p.title == "Set up Kit folder" or p.title == "Use existing Kit folder" end)
		and any_node(popup, function(p) return p.title == "New bundle…" end))
	Kit.leave(queued)
end

-- Kit can open before Settings asks for a form; a write that still runs would
-- refuse it, so the form waits for that write's scan.
do
	while requests[1] do table.remove(requests, 1) end
	kv.kit_tour_seen_v1 = true
	local busy = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end, folder_settings = true })
	open_page(busy)
	local raw = scan(2)
	raw.defaultKitFolder = "/home/.config/simul/kit"
	finish(raw)
	drain_secrets()
	while requests[1] do table.remove(requests, 1) end
	busy.recover_id = "running"
	Kit.queue(busy, "kit-w-setup-folder")
	check("a form asked for during a write waits for it", busy.write.form == nil and busy.queued == "kit-w-setup-folder")
	busy.recover_id = nil
	busy.write_scan()
	finish(raw)
	drain_secrets()
	check("the write's scan opens the form", busy.write.form ~= nil and busy.write.form.kind == "setup-folder" and busy.queued == nil)
	Kit.act(busy, "kit-w-close")
	Kit.leave(busy)
end

-- A form asked for from Settings belongs to that visit: leaving Kit before
-- the scan drops it, so a later visit opens no form.
do
	while requests[1] do table.remove(requests, 1) end
	local left = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end, folder_settings = true })
	open_page(left)
	Kit.queue(left, "kit-w-init-existing")
	Kit.leave(left)
	open_page(left)
	local raw = scan(2)
	raw.defaultKitFolder = "/home/.config/simul/kit"
	-- The first visit's scan ends after the second visit began, so Kit scans again.
	finish(raw)
	finish(raw)
	drain_secrets()
	check("leaving Kit drops a form asked for from Settings", left.write.form == nil and left.queued == nil)
	Kit.leave(left)
end

do
	-- After a reload, the last full reply on disk shows at once; a dropped
	-- ten-second tick starts again from the next scan reply.
	local files, queue, replies, ticks = {}, {}, {}, {}
	local home, clock = "/home/cache", 0
	local disk_api = {
		plugin = { id = "spheres", dir = "/spheres", data = "/data" },
		getenv = function(name) return if name == "HOME" then home else nil end,
		kv = { get = function() return nil end, set = function() end },
		now = function() return clock end,
		timer = function(delay, fn) table.insert(ticks, { delay = delay, fn = fn }) end,
		fs = {
			read = function(path) return files[path] or error("no file " .. path) end,
			write = function(path, text) files[path] = text end,
		},
		json = {
			encode = function(value)
				local token = "encoded" .. tostring(value)
				replies[token] = value
				return token
			end,
			decode = function(text) return replies[text] end,
		},
		process = { run = function(argv, _, done) table.insert(queue, { argv = argv, done = done }) end },
	}
	local function answer(raw)
		local token = "reply" .. #files .. "-" .. #queue .. "-" .. tostring(raw)
		replies[token] = raw
		table.remove(queue, 1).done({ status = 0, stdout = token })
	end
	local function kinds()
		local out = {}
		for _, entry in queue do table.insert(out, scan_kind(entry) or "?") end
		return table.concat(out, " ")
	end
	local function chip(st, text)
		return any_node(View.body(st), function(p) return p.text == text end)
	end
	-- The running check: the Mac's spinner beside the reviews.
	local function checking(st)
		return any_node(View.body(st), function(p) return p.class == "kit-tag kit-est is-busy" end)
	end
	-- Kit keeps its states by the page's ui, weakly: hold each ui here.
	local uis = {}
	local function page()
		local ui = {}
		table.insert(uis, ui)
		return Kit.init(ui, disk_api, nil, { render = function() end, focus = function() end, reveal = function() end })
	end
	local first = page()
	Kit.open(first)
	check("an empty page with nothing on disk asks for estimates and the full scan", kinds() == "--refresh --reach")
	local estimates = scan(1)
	estimates.omp, estimates.columns[1].checked, estimates.columns[1].estimated = nil, false, true
	answer(estimates)
	check("the estimates show at once and say the check is running",
		first.model and first.model.omp.status == "checking" and checking(first) and not chip(first, "omp not found"))
	check("the chip calls them estimates, not the last check",
		any_node(View.body(first), function(p) return p.title == "These rows are estimates. Kit is checking with omp." end))
	local full = scan(2)
	table.insert(full.notices, { kind = "mcp-start-failure", path = "/home/alpha/.agents/mcp.json", name = "tools",
		message = "token ghp_cached", action = { label = "View error" } })
	answer(full)
	local stored = replies[files["/data/kit-last-scan.json"]]
	check("the full scan replaces the estimates and goes to disk",
		first.model.omp.status == "ready" and not first.provisional and not checking(first) and stored and stored.reply.items[1])
	check("the file on disk never holds an MCP server's start error", stored.reply.notices[#stored.reply.notices].message == nil
		and full.notices[#full.notices].kind == "mcp-start-failure")
	Kit.leave(first)

	local reloaded = page()
	Kit.open(reloaded)
	check("after a reload the last check shows before any scan replies",
		reloaded.model and reloaded.model.omp.status == "ready" and reloaded.provisional == "cache" and kinds() == "--reach" and checking(reloaded)
		and any_node(View.body(reloaded), function(p) return p.title == "These rows are from the last check. Kit is checking with omp again." end))
	Kit.leave(reloaded)
	answer(scan(3))
	Kit.open(reloaded)
	check("a scan that ended while Kit was hidden shows on return, and a light scan checks it",
		not reloaded.provisional and reloaded.model.items[4].mtime == 3 and kinds() == "--refresh")
	answer(nil)
	check("a light scan that fails asks for the full scan", kinds() == "--reach")
	answer(scan(4))

	-- Tern dropped the due tick: no chain runs until a reply starts one.
	table.clear(ticks)
	clock = 31000
	Kit.act(reloaded, "kit-refresh")
	answer(scan(5))
	check("a scan reply starts the ten-second scan again after a dropped tick", #ticks == 1 and ticks[1].delay == 10000)
	table.remove(ticks, 1).fn()
	check("the new chain asks for the light scan", kinds() == "--refresh")
	answer({ version = 1, unchanged = true })
	Kit.leave(reloaded)

	Kit.open(reloaded)
	check("a quick return asks the light scan only", kinds() == "--refresh")
	Kit.leave(reloaded)
	reloaded.write_scan()
	Kit.open(reloaded)
	check("a return during a scan waits for it", kinds() == "--refresh")
	answer({ version = 1, unchanged = true })
	check("a change that ended while Kit was hidden gets its full scan when the old scan ends", kinds() == "--reach")
	answer(scan(6))
	Kit.leave(reloaded)
	reloaded.model.columns[1].remoteDependent = true
	Kit.open(reloaded)
	check("a sphere that a Git remote decides is checked with omp on every return", kinds() == "--reach")
	local unverified = scan(7)
	unverified.sourcesUnverified = true
	answer(unverified)
	Kit.leave(reloaded)
	Kit.open(reloaded)
	check("a scan that could not stamp every project source is checked with omp on every return", kinds() == "--reach")
	answer(scan(8))
	Kit.leave(reloaded)

	home = "/home/other"
	local other = page()
	Kit.open(other)
	check("another home does not read this home's last check", other.model == nil and kinds() == "--refresh --reach")
	local estimate = table.remove(queue, 1)
	answer(nil)
	replies.late = scan(1)
	estimate.done({ status = 0, stdout = "late" })
	check("estimates that come after a failed check keep its error", other.model == nil and other.error ~= nil)
	Kit.leave(other)

	home = "/home/saved"
	local wanted = scan(1).items[4]
	local saved_ui = {}
	local saved_item = Kit.init(saved_ui, disk_api, { item = Model.key(wanted), cursor = Model.key(wanted) },
		{ render = function() end, focus = function() end, reveal = function() end })
	Kit.open(saved_item)
	local partial = scan(1)
	partial.omp = nil
	table.remove(partial.items, 4)
	answer(partial)
	Kit.progress(saved_item)
	check("estimates without the saved item keep it and the cursor for the full scan",
		saved_item.model and saved_item.selected == nil and saved_item.cursor_key == Model.key(wanted))
	answer(scan(1))
	Kit.progress(saved_item)
	check("the full scan opens the saved item under the cursor",
		saved_item.selected == Model.key(wanted) and saved_item.cursor_key == Model.key(wanted))
	Kit.leave(saved_item)

	home = "/home/retry"
	local retry = page()
	Kit.open(retry)
	Kit.leave(retry)
	Kit.open(retry)
	local first_estimate = table.remove(queue, 1)
	answer(nil)
	check("a first scan that fails after a return is tried again", retry.error == nil and kinds() == "--reach")
	replies.stale_estimate = scan(1)
	first_estimate.done({ status = 0, stdout = "stale_estimate" })
	check("estimates from the earlier visit do not show", retry.model == nil)
	answer(scan(2))
	check("the second try shows the rows", retry.model and retry.model.omp.status == "ready")
	Kit.leave(retry)
end

do
	-- Move to Kit: the draft says what moves where, what stays and whether agents keep their items; no counts.
	local queue, replies = {}, {}
	local api = {
		plugin = { id = "spheres", dir = "/spheres" }, getenv = function() return nil end,
		kv = { get = function() return 1 end, set = function() end },
		json = { decode = function(k) return replies[k] end, encode = function() return "{}" end },
		process = { run = function(argv, _, done) table.insert(queue, { argv = table.concat(argv, " "), done = done }) end },
		timer = function() end,
	}
	local function reply(raw)
		replies.reply = raw
		table.remove(queue, 1).done({ status = 0, stdout = "reply" })
	end
	local function text(root, out)
		out = out or {}
		if root and root.p then
			for _, key in { "text", "head", "title" } do
				if type(root.p[key]) == "string" then table.insert(out, root.p[key]) end
			end
		end
		for _, child in (root and root.c) or {} do text(child, out) end
		return out
	end
	local function has(root, value)
		for _, line in text(root) do if line:find(value, 1, true) then return true end end
		return false
	end
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end })
	local mac = { cols = 145, rows = 45 }
	local raw = scan(1)
	raw.kitFolder = "/home/kit"
	table.insert(raw.bundles, { kind = "sphere", path = "/home/work/shared", owner = { kind = "git" }, adoptable = true, exists = true })
	open_page(page, nil, queue)
	while #queue > 0 do reply(raw) end
	Kit.event(page, { ev = "action", act = "kit-w-adopt-folder" })
	check("the bundle picker says what the move does", has(sheet_or_item(page, mac), "leaves links at the old paths"))
	Kit.event(page, { ev = "action", act = "kit-w-folder-pick", value = "/home/work/shared" })
	check("a folder name that works skips the name form and plans at once",
		page.write.form == nil and #queue > 0 and queue[1].argv:find("plan", 1, true) ~= nil)
	reply({ version = 1, id = "adopt-1", op = "adopt-bundle", effect = "hash", phase = "planned",
		selection = { { kind = "bundle", path = "/home/work/shared", name = "shared" } },
		kitFolder = { path = "/home/kit/bundles/shared", source = "/home/work/shared", moves = { "rules", "skills" },
			stays = { { path = "/home/work/shared/guard.ts", why = "imports package zod" } }, unchecked = { "providers" } },
		before = { projects = {
			{ path = "/home/alpha/app", count = 3, tokens = 3400, checked = true, bundles = { "/home/work/shared" } },
			{ path = "/home/beta/app", count = 2, tokens = 900, unchecked = "omp timed out" } } },
		after = { projects = {
			{ path = "/home/alpha/app", count = 3, tokens = 3400, checked = true, bundles = { "/home/kit/bundles/shared" } },
			{ path = "/home/beta/app", count = 2, tokens = 900, unchecked = "omp timed out" } } },
		-- Tern's decoded tables have a protected metatable.
		changes = {}, warnings = setmetatable({ "Other projects are unchecked", "gamma: no projects folder to check what loads" },
			{ __metatable = "protected" }), surprises = { "Delete · old can no longer be undone" }, steps = {} })
	local sheet = sheet_or_item(page, mac)
	check("the draft says what Undo it takes away", has(sheet, "Delete · old can no longer be undone"))
	check("the draft names the move, the folders and what moves",
		has(sheet, "Move shared to Kit") and has(sheet, "~/work/shared") and has(sheet, "~/kit/bundles/shared") and has(sheet, "rules · skills"))
	check("the draft says what stays and why", has(sheet, "guard.ts: imports package zod"))
	check("the draft gives one verdict and groups what Kit could not check",
		has(sheet, "Same items in the checked projects") and has(sheet, "Not checked · ~/beta/app: omp timed out")
		and has(sheet, "Not checked · gamma: no projects folder") and has(sheet, "They move unchanged"))
	local counted = false
	for _, line in text(sheet) do counted = counted or line:match("%d+ items?") ~= nil or line:find("tokens", 1, true) ~= nil end
	check("the draft shows no counts, no token sizes and no planner boilerplate",
		not counted and not has(sheet, "Other projects are unchecked"))
	check("the attachment order waits under Details", has(sheet, "Details") and not has(sheet, "~/work/shared → ~/kit/bundles/shared"))
	Kit.event(page, { ev = "action", act = "kit-w-details" })
	check("Details shows the attachment order", has(sheet_or_item(page, mac), "~/alpha/app: ~/work/shared → ~/kit/bundles/shared"))
	local function button(root, act)
		if not root then return nil end
		local p = root.p
		if p and p.actions and p.actions.click == act then return root end
		for _, child in root.c or {} do
			local found = button(child, act)
			if found then return found end
		end
		return nil
	end
	local apply = button(sheet_or_item(page, mac), "kit-w-apply=adopt-1:hash")
	check("the primary button says Move", apply ~= nil and table.find(text(apply), "Move") ~= nil)
	Kit.event(page, { ev = "action", act = "kit-w-clear" })
	check("Cancel on a draft named after its folder closes it, with no name form behind it",
		page.write.form == nil and page.write.plan == nil and sheet_or_item(page, mac) == nil)
	while #queue > 0 do reply(raw) end
	Kit.event(page, { ev = "action", act = "kit-w-adopt-folder" })
	Kit.event(page, { ev = "action", act = "kit-w-folder-pick", value = "/home/work/shared" })
	reply({ version = 1, refused = "The bundle name or path is already in use: /home/kit/bundles/shared" })
	check("a refused folder name opens the name form with the reason",
		page.write.form ~= nil and page.write.form.kind == "adopt-bundle" and page.write.form.target == "/home/work/shared"
		and has(sheet_or_item(page, mac), "already in use"))
	Kit.event(page, { ev = "action", act = "kit-w-close" })
	while #queue > 0 do reply(raw) end
	-- Also use: a draft whose Also use Kit proved is drafted again with Also use; a refusal keeps the paths draft.
	local function paths_plan(id)
		return { version = 1, id = id, op = "adopt-bundle", effect = "hash", phase = "planned",
			selection = { { kind = "bundle", path = "/home/work/shared", name = "shared" } },
			kitFolder = { path = "/home/kit/bundles/shared", source = "/home/work/shared", convert = true, moves = { "skills" } },
			before = { projects = {} }, after = { projects = {} }, changes = {}, warnings = {}, steps = {} }
	end
	Kit.event(page, { ev = "action", act = "kit-w-adopt-folder" })
	Kit.event(page, { ev = "action", act = "kit-w-folder-pick", value = "/home/work/shared" })
	reply(paths_plan("paths-1"))
	check("a proved Also use is drafted at once with a command of its own",
		#queue == 1 and queue[1].argv:find(" plan ", 1, true) ~= nil and page.write.request.alsoUse == true)
	reply({ version = 1, refused = "Kit cannot confirm that Also use keeps the same items and attachment order" })
	check("a refused Also use keeps the paths draft without an error",
		page.write.plan ~= nil and page.write.plan.id == "paths-1" and page.write.request.alsoUse == nil and page.write.error == nil)
	Kit.event(page, { ev = "action", act = "kit-w-clear" })
	while #queue > 0 do reply(raw) end
	Kit.event(page, { ev = "action", act = "kit-w-adopt-folder" })
	Kit.event(page, { ev = "action", act = "kit-w-folder-pick", value = "/home/work/shared" })
	reply(paths_plan("paths-2"))
	local also = paths_plan("also-2")
	also.kitFolder.alsoUse = true
	reply(also)
	check("an Also use draft replaces the paths draft and says so under Details", page.write.plan.id == "also-2"
		and not has(sheet_or_item(page, mac), "get it through Also use"))
	Kit.event(page, { ev = "action", act = "kit-w-details" })
	check("Details names Also use", has(sheet_or_item(page, mac), "Spheres that list this folder get it through Also use."))
	Kit.event(page, { ev = "action", act = "kit-w-clear" })
	while #queue > 0 do reply(raw) end
	Kit.event(page, { ev = "action", act = "kit-w-adopt-folder" })
	Kit.event(page, { ev = "action", act = "kit-w-folder-pick", value = "/home/work/shared" })
	reply(paths_plan("paths-3"))
	reply({ version = 1, refused = "Allow changes to /home/Studio/.agents first", consentTarget = "/home/Studio/.agents" })
	check("a consent refusal of the Also use draft asks for consent instead of keeping the paths draft",
		page.write.plan == nil and page.write.form ~= nil and page.write.form.kind == "consent")
	Kit.leave(page)
	local reloaded = Kit.init({}, api, { write = { request = { op = "adopt-bundle", path = "/home/work/shared", alsoUse = true },
		paths_plan = { plan = paths_plan("paths-4"), request = { op = "adopt-bundle", path = "/home/work/shared" } } } },
		{ render = function() end, focus = function() end, reveal = function() end })
	check("a reload during the Also use draft keeps the paths draft", reloaded.write.plan ~= nil and reloaded.write.plan.id == "paths-4"
		and reloaded.write.request.alsoUse == nil and reloaded.write.paths_plan == nil)

	-- A bundle with nothing to move says why in the picker; a refusal stays in the picker, with its button.
	local opened
	local picker_page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end, open = function(path) opened = path end })
	local braw = scan(1)
	braw.kitFolder = "/home/kit"
	table.insert(braw.bundles, { kind = "sphere", path = "/home/play/.agents", owner = { kind = "plain" }, adoptable = true, exists = true, ownSphere = "play" })
	table.insert(braw.bundles, { kind = "sphere", path = "/home/life/.agents", owner = { kind = "plain" }, adoptable = true, exists = true, ownSphere = "life",
		adoptBlock = { why = "links", target = "/home/.local/share/chezmoi/life" } })
	table.insert(braw.bundles, { kind = "sphere", path = "/home/bare/.agents", owner = { kind = "plain" }, adoptable = true, exists = true, ownSphere = "bare",
		adoptBlock = { why = "empty" } })
	open_page(picker_page, nil, queue)
	while #queue > 0 do reply(braw) end
	Kit.event(picker_page, { ev = "action", act = "kit-w-adopt-folder" })
	local picker = sheet_or_item(picker_page, mac)
	check("the picker says why a bundle of links cannot move, and offers no move for it",
		has(picker, "Its items are links into ~/.local/share/chezmoi/life. Edit them there.") and has(picker, "It has no Kit items.")
		and button(picker, "kit-w-folder-pick=/home/life/.agents") == nil and button(picker, "kit-w-folder-pick=/home/play/.agents") ~= nil)
	Kit.event(picker_page, { ev = "action", act = "kit-w-folder-pick", value = "/home/life/.agents" })
	check("a pick of a bundle of links plans nothing", #queue == 0)
	Kit.event(picker_page, { ev = "action", act = "kit-w-adopt-open", value = "/home/.local/share/chezmoi/life" })
	check("Open shows where the linked items live", opened == "/home/.local/share/chezmoi/life")
	Kit.event(picker_page, { ev = "action", act = "kit-w-folder-pick", value = "/home/play/.agents" })
	reply({ version = 1, refused = "/home/play/.agents/skills/x is a link to /home/dots/x. Kit changes only plain files and folders.",
		actions = { "Open source" }, target = "/home/dots/x" })
	picker = sheet_or_item(picker_page, mac)
	check("a refused pick stays in the picker with the refusal, its paths under ~", picker_page.write.form ~= nil
		and picker_page.write.form.kind == "adopt-bundle" and picker_page.write.request == nil
		and has(picker, "~/play/.agents/skills/x is a link to ~/dots/x."))
	check("the refusal's own action is a button", button(picker, "kit-w-refusal-open") ~= nil)
	Kit.event(picker_page, { ev = "action", act = "kit-w-refusal-open" })
	check("the refusal's button opens the place it names", opened == "/home/dots/x")
	Kit.event(picker_page, { ev = "action", act = "kit-w-close" })
	check("Cancel closes the picker and its refusal", picker_page.write.form == nil and picker_page.write.error == nil)
	Kit.leave(picker_page)
end

-- Needs you, shown fields and Projects: one line for each group, a field that stays once shown, and a check
-- that runs for the folder picked last.
do
	local function two_spheres()
		local raw = scan(1)
		raw.columns = {
			{ name = "alpha", project = "/home/alpha", folders = { "/home/alpha/web" }, checked = true,
				cells = { ["1"] = { state = "open" }, ["2"] = { state = "open" } } },
			{ name = "beta", project = "/home/beta", folders = { "/home/beta/app" }, checked = true,
				cells = { ["2"] = { state = "open" } } },
		}
		return raw
	end
	local function new_page(raw)
		table.clear(requests)
		local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end })
		open_page(page)
		while #requests > 0 do finish(raw) end
		page.wide = false
		return page
	end
	local phone = { cols = 48, rows = 45 }

	local lost = two_spheres()
	lost.columns[1].cells["1"] = { state = "closed", reason = "Shadowed by /home/elsewhere/SKILL.md" }
	lost.notices = { { kind = "unreadable", path = "/home/x/SKILL.md", message = "Cannot read frontmatter" } }
	local page = new_page(lost)
	local needs = by_key(View.body(page, nil, phone), "notice-list")
	check("a fault here and a scan notice of no item share one line that opens the review",
		visible(needs, "Faults") and visible(needs, "1 here, 1 scan notice")
		and any_node(needs, function(p) return p.actions and p.actions.click == "kit-review=fault" end))
	Kit.leave(page)

	page = new_page(two_spheres())
	Kit.act(page, "kit-row", page.stamp .. ":2")
	local rule_fields = { { key = "name", value = "review", present = true }, { key = "description", value = "Review", present = true },
		{ key = "alwaysApply", value = false, present = false }, { key = "condition", present = false },
		{ key = "question", present = false }, { key = "globs", value = { "*.md" }, present = true } }
	answer_fields(rule_fields)
	local function shown(name) return by_key(View.body(page, nil, phone), "field-" .. name) ~= nil end
	check("a rule shows its set fields and offers the rest", shown("description") and shown("globs")
		and not shown("question") and not shown("try") and visible(View.body(page, nil, phone), "Add field"))
	Kit.act(page, "kit-w-add-field", "question")
	check("a picked field opens with the caret", shown("question") and page.fields.focus == "question")
	local seen
	page.callbacks.reveal = function(path) seen = path end
	Kit.resized(page)
	check("a keyboard that rises after Add field keeps the new field in view",
		seen ~= nil and seen:match("%.field%-question%.editor$") ~= nil)
	local item = require("../lib/kit_write").item(page, page.selected)
	require("../lib/kit_write").load_fields(page, item)
	rule_fields[6] = { key = "globs", present = false }
	answer_fields(rule_fields)
	check("a cleared field and a picked one stay while the item is open", shown("globs") and shown("question"))
	Kit.act(page, "kit-close")
	Kit.act(page, "kit-row", page.stamp .. ":2")
	answer_fields(rule_fields)
	check("opening the item again shows only the set fields", not shown("globs") and not shown("question"))

	do
		local raw = two_spheres()
		raw.columns[1].cells["1"] = { state = "closed", reason = "Off in its source file" }
		local alone = new_page(raw)
		Kit.act(alone, "kit-row", alone.stamp .. ":1")
		Kit.act(alone, "kit-projects")
		check("an item that no sphere's folder loads can still be checked in a typed project folder",
			by_key(View.body(alone, nil, phone), "project-field") ~= nil)
		Kit.leave(alone)
		raw = two_spheres()
		raw.columns = {}
		local bare = new_page(raw)
		Kit.act(bare, "kit-row", bare.stamp .. ":1")
		Kit.act(bare, "kit-projects")
		check("without spheres an item can still be checked in one project", by_key(View.body(bare, nil, phone), "project-field") ~= nil)
		table.clear(requests)
		bare.project_focus, bare.project.text = true, "/home/other"
		Kit.key(bare, { name = "enter" })
		check("the check names only the project when there is no sphere", #requests == 1
			and table.find(requests[1].argv, "--sphere") == nil and table.find(requests[1].argv, "/home/other") ~= nil)
		finish({ version = 1, status = "checked", cells = {} })
		Kit.leave(bare)
		raw = two_spheres()
		raw.projectEntries = { { project = "/home/alpha/web", list = "One" }, { project = "/home/alpha/web", list = "Two" }, { project = "/home/alpha/web", list = "Three" } }
		raw.items[1].projectDeny = { 1, 2, 3 }
		raw.columns = {}
		raw.items[2].projectDenyMore = 1
		local lists = new_page(raw)
		Kit.act(lists, "kit-row", lists.stamp .. ":1")
		check("three lists of one project count as one project", visible(View.body(lists, nil, phone), "off in web"))
		Kit.act(lists, "kit-row", lists.stamp .. ":2")
		if not lists.projects_open then Kit.act(lists, "kit-projects") end
		check("an entry that is only counted can be checked by folder without a sphere",
			visible(View.body(lists, nil, phone), "Off in 1 more project") and by_key(View.body(lists, nil, phone), "project-field") ~= nil)
		Kit.leave(lists)
	end

	Kit.act(page, "kit-projects")
	table.clear(requests)
	Kit.act(page, "kit-project-pick", "/home/beta/app")
	Kit.act(page, "kit-project-pick", "/home/alpha/web")
	check("a pick while a check runs waits: one omp runs, as the sphere of the folder",
		#requests == 1 and table.find(requests[1].argv, "beta") ~= nil)
	local cell = { kind = "rule", name = "review", path = "/home/alpha/.agents/rules/review.md", state = "open" }
	finish({ version = 1, status = "checked", cells = { cell } })
	check("then the last pick runs, and the earlier answer is dropped", page.project_result == nil
		and page.project_pending ~= nil and #requests == 1 and table.find(requests[1].argv, "alpha") ~= nil)
	finish({ version = 1, status = "checked", cells = { cell } })
	check("the last pick offers its deny", visible(View.body(page, nil, phone), "Deny in web"))
	page.project.text = "/home/alpha"
	check("a sphere's projects folder offers no project verb",
		by_key(View.body(page, nil, phone), "project-change") == nil)
	table.clear(requests)
	Kit.act(page, "kit-project-pick", "/home/beta/app")
	check("a folder chip takes a second pick while a check runs", any_node(View.body(page, nil, phone), function(p)
		return p.actions ~= nil and p.actions.click == "kit-project-pick=/home/alpha/web"
	end))
	finish({ version = 1, status = "checked", cells = { cell } })
	table.clear(requests)
	page.project_focus, page.project.text = true, "/home/alpha/../beta/app"
	Kit.key(page, { name = "enter" })
	check("a typed path is checked as the sphere of the folder it names",
		table.find(requests[1].argv, "beta") ~= nil and table.find(requests[1].argv, "/home/beta/app") ~= nil)
	finish({ version = 1, status = "checked", cells = { cell } })
	table.clear(requests)
	page.project_focus, page.project.text = true, "/home/alpha"
	Kit.key(page, { name = "enter" })
	finish({ version = 1, status = "checked", projectLists = { "Off in ~/alpha" }, cells = {
		{ kind = "rule", name = "review", path = cell.path, state = "closed", list = "Off in ~/alpha" } } })
	check("a deny on a sphere's own folder keeps its Allow", visible(View.body(page, nil, phone), "Allow in alpha"))
	Kit.leave(page)

	page = new_page(scan(1))
	Kit.act(page, "kit-row", page.stamp .. ":5")
	local function why() return visible(View.body(page, nil, phone), "beta has no projects folder, so it varies by project") end
	check("a sphere without a projects folder adds no standing line", not why())
	Kit.act(page, "kit-why", page.stamp .. ":5")
	check("a tap on a ? chip with no sheet says why", why() and any_node(View.body(page, nil, phone), function(p)
		return p.actions ~= nil and p.actions.click == "kit-why=" .. page.stamp .. ":5"
	end))
	Kit.act(page, "kit-close")
	Kit.act(page, "kit-row", page.stamp .. ":2")
	Kit.act(page, "kit-w-cell-row", page.stamp .. ":2:2")
	check("a ? chip with a sheet says why in it", visible(View.sheet(page), "beta has no projects folder, so it varies by project"))
	Kit.leave(page)

	local served = two_spheres()
	table.insert(served.items, { name = "notion", kind = "mcp", path = "/home/alpha/.agents/mcp.json", bundle = "/home/alpha/.agents" })
	served.columns[1].cells["6"] = { state = "open" }
	page = new_page(served)
	Kit.act(page, "kit-row", page.stamp .. ":6")
	answer_fields({ { key = "name", value = "notion", present = true }, { key = "command", value = "npx", present = true },
		{ key = "args", present = false }, { key = "url", present = false }, { key = "type", present = false },
		{ key = "timeout", present = false } })
	Kit.act(page, "kit-w-add-field")
	local offered = View.body(page, nil, phone)
	check("Add field offers the other endpoint of a stdio server", visible(offered, "URL") and visible(offered, "Type"))
	Kit.act(page, "kit-w-add-field", "url")
	check("its pick opens the field beside the command", by_key(View.body(page, nil, phone), "field-url") ~= nil
		and by_key(View.body(page, nil, phone), "field-command") ~= nil)
	Kit.leave(page)

	local unused = two_spheres()
	table.insert(unused.items, { name = "second", kind = "skill", path = "/home/alpha/.agents/skills/second/SKILL.md", bundle = "/home/alpha/.agents" })
	unused.columns[1].cells["6"] = { state = "open" }
	for _, n in { 1, 6 } do
		table.insert(unused.notices, { kind = "unused-skill", path = unused.items[n].path, sphere = "alpha",
			message = "Not read in 30 days", action = { label = "Deny" } })
	end
	page = new_page(unused)
	needs = by_key(View.body(page, nil, phone), "notice-list")
	check("two suggestions share one line", visible(needs, "2 skill suggestions") and not visible(needs, "second"))
	Kit.act(page, "kit-suggest")
	local list = View.sheet(page)
	check("and its sheet lists each with its verb", visible(list, "publish-manual") and visible(list, "second")
		and any_node(list, function(p) return p.actions and p.actions.click == "kit-proactive=" .. page.stamp .. ":2" end))
	table.clear(requests)
	Kit.act(page, "kit-proactive", page.stamp .. ":2")
	check("a verb in the suggestions sheet closes it and plans its change", page.proactive_panel == nil and #requests == 1)
	Kit.leave(page)

	-- Two heavy items: the picker has the numbers only, and the phone's Review opens the sphere's own sheet.
	local over = two_spheres()
	table.insert(over.items, { name = "second", kind = "skill", path = "/home/alpha/.agents/skills/second/SKILL.md", bundle = "/home/alpha/.agents" })
	over.columns[1].cells["6"] = { state = "open" }
	over.startBudget = 32000
	over.contextCosts = { { sphere = "alpha", skills = 2, descriptionTokens = 400, startTokens = 33000 } }
	local heavy = {}
	for _, n in { 1, 6 } do
		table.insert(heavy, { kind = "skill", name = over.items[n].name, path = over.items[n].path, tokens = 200 })
	end
	table.insert(over.notices, { kind = "high-context-cost", sphere = "alpha", startTokens = 33000, startBudget = 32000, heavy = heavy,
		action = { label = "View in Kit" } })
	page = new_page(over)
	local function has_heavy(tree)
		return any_node(tree, function(p) return p.actions and type(p.actions.click) == "string" and p.actions.click:find("kit-heavy=", 1, true) ~= nil end)
	end
	Kit.act(page, "kit-cost")
	local picker = View.sheet(page)
	check("the sphere picker shows a costly sphere's numbers and no items or verbs",
		visible(picker, "2 skills · ≈33k / 32k") and not visible(picker, "second") and not has_heavy(picker))
	Kit.act(page, "kit-proactive-close")
	check("two items over budget share one line that opens the sphere's own sheet",
		any_node(by_key(View.body(page, nil, phone), "notice-list"), function(p) return p.actions and p.actions.click == "kit-budget" end))
	Kit.act(page, "kit-budget")
	local own = View.sheet(page)
	check("that sheet names each item with its verbs", visible(own, "second") and visible(own, over.items[1].name)
		and visible(own, "Deny in alpha") and has_heavy(own))
	local function shelves()
		local n = 0
		any_node(View.sheet(page), function(p)
			if p.actions and tostring(p.actions.click):find("kit-heavy=shelf", 1, true) then n += 1 end
			return false
		end)
		return n
	end
	local before, group = shelves(), page.model.items[6].group
	local was = group.kind
	group.kind = "learned"
	local after = shelves()
	group.kind = was
	check("a heavy learned skill offers no Shelf, which the planner refuses", before == 2 and after < before)
	check("a narrow Mac pane, with no Needs you, has its own way to that sheet",
		any_node({ c = View.footer(page) }, function(p) return p.key == "budget" and p.actions and p.actions.click == "kit-budget"
			and (p.class or ""):find("kit-ch-dk", 1, true) ~= nil end))
	local function again(raw)
		table.clear(requests)
		Kit.act(page, "kit-proactive-close")
		Kit.act(page, "kit-refresh")
		Kit.act(page, "kit-budget")
		while #requests > 0 do finish(raw) end
	end
	again(over)
	check("a scan keeps the budget sheet on its sphere", View.sheet(page) and visible(View.sheet(page), "alpha · Start budget"))
	local gone = table.clone(over)
	gone.columns, gone.notices, gone.contextCosts = { over.columns[2] }, {}, {}
	again(gone)
	check("the budget sheet closes when its sphere is gone, and never shows another's items",
		page.proactive_panel == nil and page.model.columns[page.column].name == "beta")
	page.column_name = "alpha"
	again(over)
	Kit.act(page, "kit-budget")
	Kit.act(page, "kit-heavy", "open:" .. page.stamp .. ":6")
	check("an item in it closes the sheet and opens the item", page.proactive_panel == nil and page.selected ~= nil)
	Kit.leave(page)

	-- The timer's light scan, whose reach is the same: only the start figures change.
	local tick
	local timed = table.clone(api)
	timed.timer = function(_, callback) tick = callback end
	over.reach, over.fingerprint = "same", "budget-1"
	page = Kit.init({}, timed, nil, { render = function() end, focus = function() end, reveal = function() end })
	open_page(page)
	while #requests > 0 do finish(over) end
	Kit.act(page, "kit-budget")
	local under = table.clone(over)
	under.notices, under.fingerprint = {}, "budget-2"
	under.contextCosts = { { sphere = "alpha", skills = 2, descriptionTokens = 400, startTokens = 20000 } }
	local stamp = page.stamp
	tick()
	finish(under)
	check("the budget sheet closes when a light scan brings its sphere under budget",
		page.stamp == stamp and page.model.cost_by_sphere.alpha.startTokens == 20000 and page.proactive_panel == nil)
	Kit.leave(page)

	-- A heavy item under a path that Kit lists by another link: the button has no number, and its sheet has the figures.
	over.notices[#over.notices].heavy = { { kind = "rule", name = "linked", path = "/home/beta/.agents/rules/linked.md", tokens = 200 } }
	page = new_page(over)
	local badge = by_key({ p = {}, c = View.footer(page) }, "budget")
	check("the budget button stays without a number when its sheet lists no item",
		badge ~= nil and by_key(badge, "n") == nil and badge.p.title == "alpha is over its start budget")
	Kit.act(page, "kit-budget")
	check("and its sheet shows the cost and the budget",
		visible(View.sheet(page), "≈33k / 32k budget") and not has_heavy(View.sheet(page)))
	Kit.leave(page)
end

-- Who gets it: spheres with the same cause share one line, and a state the chip's mark says alone has none.
do
	local raw = scan(1)
	raw.columns = {
		{ name = "alpha", project = "/home/alpha", checked = true, cells = {
			["1"] = { state = "closed", reason = "omp does not load it" },
			["2"] = { state = "closed", reason = "omp does not load it" },
			["3"] = { state = "closed", reason = "omp skips this file because Git ignores it", cause = "git-ignored" },
		} },
		{ name = "beta", project = "/home/beta", checked = true, cells = {
			["1"] = { state = "closed", reason = "omp does not load it" },
			["2"] = { state = "open" },
		} },
		{ name = "gamma", project = "/home/gamma", checked = true, cells = {
			["1"] = { state = "closed", reason = "omp does not load it" },
			["2"] = { state = "closed", reason = "omp does not load it" },
		} },
	}
	table.clear(requests)
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end })
	open_page(page)
	while #requests > 0 do finish(raw) end
	page.wide = false
	Kit.act(page, "kit-row", page.stamp .. ":1")
	local nowhere = sheet_or_item(page, phone)
	check("an item that no sphere gets says so once, and each chip names its state", visible(nowhere, "Who gets it · No sphere")
		and any_node(nowhere, function(p) return p.attrs and p.attrs["aria-label"] ~= nil and p.attrs["aria-label"]:find(" in beta: does not load", 1, true) ~= nil end)
		and not any_node(nowhere, function(p) return p.class == "kit-reason" end))
	Kit.act(page, "kit-close")
	Kit.act(page, "kit-row", page.stamp .. ":3")
	local ignored = sheet_or_item(page, phone)
	check("a cause shows once, under the chips, and names the spheres it covers",
		visible(ignored, "omp skips this file because Git ignores it in alpha"))
	local skipped = Model.cell(page.model.items[3], page.model.columns[1])
	check("a file that omp skips for its own cause is a fault that keeps the cause", skipped.label == "Not loaded" and skipped.fault
		and skipped.reason == "omp skips this file because Git ignores it" and page.model.items[3].fault == skipped.reason)
	Kit.leave(page)
end

do
	-- The Git sheet never saves an incomplete remote or an explicit transport form: the text and its cause
	-- stay at the field, and the next close drops it. A credential behind a transport prefix is caught as typed.
	local queue, replies = {}, {}
	local git_api = {
		plugin = { id = "spheres", dir = "/spheres" }, getenv = function() return nil end,
		kv = { get = function() return 1 end, set = function() end },
		json = { decode = function(k) return replies[k] end, encode = function() return "{}" end },
		process = { run = function(argv, _, done) table.insert(queue, { argv = table.concat(argv, " "), done = done }) end },
		timer = function() end,
	}
	local function reply(raw)
		replies.reply = raw
		table.remove(queue, 1).done({ status = 0, stdout = "reply" })
	end
	local page = Kit.init({}, git_api, nil, { render = function() end, focus = function() end, reveal = function() end, open = function() end })
	local function status(fields)
		local raw = { version = 1, repo = true, root = "/home/kit", pending = {}, outside = 0, head = "abc1234def", branch = "main" }
		for k, v in fields do raw[k] = v end
		return raw
	end
	local function click(act) Kit.event(page, { ev = "action", act = act }) end
	local function type_remote(url)
		Edit.set(page.git.form.remote, "")
		Kit.key(page, { name = "a", text = url })
	end
	local function shows(root, text)
		if not root then return false end
		if root.p and root.p.text == text then return true end
		for _, child in root.c or {} do if shows(child, text) then return true end end
		return false
	end
	local raw = scan(1)
	raw.kitFolder = "/home/kit"
	open_page(page, nil, queue)
	reply(raw)
	local origin = { name = "origin", url = "ssh://git@example.org/me/kit.git" }
	reply(status({ remote = origin, ahead = 0 }))
	while #queue > 0 do reply(status({ remote = origin, ahead = 0 })) end

	click("kit-g-open")
	type_remote("https://")
	click("kit-g-close")
	check("closing with an incomplete remote sends nothing and keeps the text and its cause at the field",
		#queue == 0 and page.git.form ~= nil and page.git.form.remote.text == "https://" and page.git.form.problem ~= nil
		and shows(sheet_or_item(page, { cols = 145, rows = 45 }), page.git.form.problem))
	click("kit-g-close")
	check("a second close drops the incomplete remote", page.git.form == nil and #queue == 0)

	click("kit-g-open")
	type_remote("ext::sh -c touch% /tmp/x")
	click("kit-g-push")
	Kit.key(page, { name = "enter" })
	check("Push and ⏎ never send an explicit transport form", #queue == 0 and page.git.form.problem ~= nil
		and page.git.form.screen == "repo")
	type_remote("https::https://kit:hunter2@example.org/me/kit.git")
	check("a credential behind a transport prefix shows its cause as it is typed",
		page.git.form.problem ~= nil and not page.git.form.problem:find("hunter2", 1, true))
	click("kit-g-close")
	check("and closing never sends it", page.git.form == nil and #queue == 0)
	check("complete remotes pass; incomplete ones and transport forms do not",
		Git.complete_remote("git@example.org:me/kit.git") and Git.complete_remote("file:///srv/kit.git")
		and Git.complete_remote("/srv/kit.git") and Git.complete_remote("../kit.git") and Git.complete_remote("https://example.org:8443/me/kit.git")
		and not Git.complete_remote("https://") and not Git.complete_remote("https://example.org") and not Git.complete_remote("https://example.org/")
		and not Git.complete_remote("file://") and not Git.complete_remote("example.org:") and not Git.complete_remote("kit")
		and not Git.complete_remote("https::https://example.org/me/kit.git"))
	Kit.leave(page)
end
do
	-- Give: a tap on a sphere that does not get the item names what it does there, never a deny.
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end,
		save = function() return true end })
	table.clear(requests)
	table.clear(field_reads)
	local function give_scan()
		return {
			version = 1, home = "/home", notices = {}, omp = { status = "ready", version = "19.6.1" },
			bundles = {
				{ kind = "sphere", path = "/home/alpha/.agents", owner = { kind = "consented" }, ownSphere = "alpha" },
				{ kind = "sphere", path = "/home/beta/.agents", owner = { kind = "consented" }, ownSphere = "beta", exists = false },
				{ kind = "sphere", path = "/home/shared", owner = { kind = "consented" } },
				{ kind = "shelf", path = "/home/shelf", owner = { kind = "consented" } },
			},
			items = {
				{ name = "lint", kind = "skill", path = "/home/shared/skills/lint/SKILL.md", bundle = "/home/shared" },
				{ name = "notes", kind = "skill", path = "/home/shared/skills/notes/SKILL.md", bundle = "/home/shared" },
				{ name = "parked", kind = "skill", path = "/home/shelf/skills/parked/SKILL.md", bundle = "/home/shelf" },
			},
			columns = {
				{ name = "alpha", project = "/home/alpha", checked = true, bundles = { "/home/shared" },
					cells = { ["1"] = { state = "open" }, ["2"] = { state = "open" } } },
				{ name = "beta", project = "/home/beta", checked = true, bundles = {}, cells = {} },
			},
		}
	end
	local function drain_lists()
		for i = #requests, 1, -1 do
			if table.find(requests[i].argv, "source") then
				inputs.reply = { version = 1, sources = {}, notices = {}, imports = {}, spheres = { "alpha", "beta" } }
				table.remove(requests, i).done({ status = 0, stdout = "reply" })
			end
		end
	end
	open_page(page)
	finish(give_scan())
	drain_lists()
	local lint, beta = page.model.items[1], page.model.columns[2]
	local wide = { cols = 145, rows = 45 }
	check("a cell of a sphere that does not get the item takes a click that gives it",
		any_node(View.body(page, nil, wide), function(p) return p.actions and p.actions.click == "kit-w-cell-row=" .. page.stamp .. ":1:2"
			and p.title == "Give to beta" end))
	Kit.act(page, "kit-w-cell-row", page.stamp .. ":1:2")
	local sheet = View.sheet(page)
	check("two ways open one sheet that names each effect and offers no deny or list", #requests == 0 and page.write.form.kind == "give"
		and visible(sheet, "Also use shared in beta") and visible(sheet, "+2 items") and visible(sheet, "Move to beta's bundle")
		and visible(sheet, "alpha loses it") and not visible(sheet, "Deny") and not visible(sheet, "New list…"))
	Kit.act(page, "kit-w-give-use")
	check("Also use plans the bundle for that sphere and shows the sphere getting the item at once",
		#requests == 1 and inputs.request.op == "attach-bundle" and inputs.request.destination == "/home/shared"
		and inputs.request.spheres[1] == "beta" and Write.pending_cell(page, lint, beta) == "open" and page.write.form == nil)
	Kit.act(page, "kit-w-cell-row", page.stamp .. ":2:2")
	check("another Give that needs a choice does not wait behind the write", #requests == 1
		and not page.cell_queue and not page.write.form and not Write.pending_cell(page, page.model.items[2], beta))
	finish({ version = 1, id = "use", op = "attach-bundle", effect = "u", phase = "planned", surprises = {}, destination = "/home/shared",
		selection = { { kind = "bundle", path = "/home/shared", name = "shared" } }, before = { projects = {} }, after = { projects = {} },
		warnings = {}, steps = {} })
	check("Also use with no surprise applies at once", #requests == 1 and requests[1].argv[6] == "apply")
	Kit.act(page, "kit-w-cell-row", page.stamp .. ":3:2")
	check("a Give with one way waits while the change applies", page.cell_queue and #page.cell_queue == 1
		and page.cell_queue[1].column == "beta" and Write.pending_cell(page, page.model.items[3], beta) == "open")
	Kit.act(page, "kit-w-cell-row", page.stamp .. ":3:2")
	check("and a second click on it takes it back out", page.cell_queue == nil and not Write.pending_cell(page, page.model.items[3], beta))
	finish({ version = 1, id = "use", op = "attach-bundle", phase = "done" })
	check("the Undo line names the effect", page.undo.id == "use" and page.undo.what == "Also use shared in beta · +2 items")
	finish(give_scan())
	drain_lists()
	check("the scan opens no Give sheet over the reader's work", not page.write.form and not page.cell_queue and not page.write_busy)
	-- A Shelf item has one way: the tap moves it at once, with no sheet.
	Kit.act(page, "kit-row", page.stamp .. ":3")
	check("a Shelf item's chips give it, with a plus", any_node(View.body(page, nil, wide), function(p)
		return p.actions and p.actions.click == "kit-w-cell-row=" .. page.stamp .. ":3:2" and p.title == "Give to beta" end))
	Kit.act(page, "kit-w-cell-pick", page.stamp .. ":3:2")
	check("one way applies at once: the Shelf item moves to the sphere's own bundle", page.write.form == nil
		and inputs.request.op == "move" and inputs.request.destination == "/home/beta/.agents" and inputs.request.name == "parked")
	finish({ version = 1, id = "shelf", op = "move", effect = "m", phase = "planned", surprises = {}, destination = "/home/beta/.agents",
		selection = { { kind = "skill", path = "/home/shelf/skills/parked/SKILL.md", name = "parked" } }, before = { projects = {} },
		after = { projects = {} }, warnings = {}, steps = {} })
	while requests[1] and requests[1].argv[6] ~= "apply" do finish({ version = 1, id = "use", op = "attach-bundle", phase = "done", closed = true }) end
	finish({ version = 1, id = "shelf", op = "move", phase = "done" })
	check("its Undo line names the move", page.undo.what == "Move parked → beta")
	Kit.leave(page)
end
do
	-- A source's details: each sphere is a chip that uses the source there or stops it, at once with Undo.
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end,
		save = function() return true end })
	table.clear(requests)
	table.clear(field_reads)
	local cx = { cols = 145, rows = 45 }
	local id, bundle = "22222222-2222-4222-8222-222222222222", "/home/kit/bundles/router"
	local function node(root, check_props)
		if not root then return nil end
		if root.p and check_props(root.p) then return root.p end
		for _, child in root.c or {} do
			local found = node(child, check_props)
			if found then return found end
		end
		return nil
	end
	local function titled(value) return node(View.body(page, nil, cx), function(p) return p.title == value end) end
	local function click(act) Kit.event(page, { ev = "action", act = act }) end
	-- The drawn control for `verb` (and a sphere's chip): its action names the source state that drew it.
	local function drawn(verb, sphere)
		local function match(p)
			local act = p.actions and p.actions.click
			local value = act and act:match("^" .. verb:gsub("%-", "%%-") .. "=(.*)$")
			return value ~= nil and (sphere == nil or value:match("^%d+/(.*)$") == sphere)
		end
		local found = node(require("../lib/kit_source_view").sheet(page), match) or node(View.body(page, nil, cx), match)
		return found and found.actions.click
	end
	local function tap(verb, sphere)
		local act = drawn(verb, sphere)
		if act then click(act) end
	end
	local function listing(spheres, attached)
		return { version = 1, notices = {}, imports = {}, spheres = { "alpha", "beta", "gamma" }, sources = { {
			id = id, bundle = bundle, generation = bundle .. "/generations/old", name = "Router",
			remote = "https://example.org/router.git", ref = { kind = "branch", name = "main" },
			commit = "a1b2c3d4", skills = { { name = "router", path = "skills/router", files = {} } }, spheres = spheres, attached = attached,
			setting = "text", login = false } } }
	end
	local function draft(op, did, surprises, extra)
		local source = { id = id, name = "Router", bundle = bundle, spheres = { "alpha", "beta" },
			skills = { { name = "router", path = "skills/router", files = {} } } }
		for k, v in extra do source[k] = v end
		return { version = 1, draft = { id = did, op = op, phase = "planned", effect = did .. "-effect", warnings = {}, surprises = surprises,
			source = source } }
	end
	local function raw_scan()
		local raw = scan(1)
		raw.sourceSupport = true
		table.insert(raw.columns, { name = "gamma", project = "/home/gamma", checked = true, cells = {} })
		return raw
	end
	open_page(page)
	finish(raw_scan())
	do
		local old = table.remove(requests, 1)
		Kit.leave(page)
		open_page(page)
		if scan_kind(requests[1]) == "--refresh" then finish({ version = 1, unchanged = true, sourceSupport = true })
		else finish(raw_scan()) end
		inputs.reply = listing({ "alpha", "beta" }, { "alpha", "beta" })
		old.done({ status = 0, stdout = "reply" })
		check("a late list from the last visit never supplies this visit's actions",
			not page.sources.by_id[id] and #requests == 1 and table.find(requests[1].argv, "list"))
	end
	finish(listing({ "alpha", "gamma" }, { "alpha" }))
	click("kit-s-detail=" .. id)
	local use = titled("Use in beta")
	check("a sphere that does not use the source is a chip that uses it there",
		use and use.actions.click:match("^kit%-s%-use=%d+/beta$") ~= nil and titled("Stop using in alpha") ~= nil)
	local linked = titled("gamma gets it through another sphere")
	check("a sphere that gets it through another sphere takes no tap", linked and linked.actions == nil)
	do
		local key = "router/SKILL.md"
		local function update(did, count)
			return draft("source-update", did, {}, { before = "a1b2c3d4", commit = "b1c2d3e4", unresolved = count,
				files = { { key = key, skill = "router", path = "SKILL.md", conflict = true, status = "changed" } } })
		end
		click("kit-s-update=" .. id)
		finish(update("first", 1))
		tap("kit-s-mine")
		click("kit-s-resolve-conflicts")
		check("a choice reviews the draft it came from", inputs.request.draft == "first" and inputs.request.choices[key] == "mine")
		finish(update("second", 0))
		local stale, skip = drawn("kit-s-apply"), drawn("kit-s-skip")
		tap("kit-s-theirs")
		click(stale)
		check("a changed choice blocks even a captured Apply and offers review again", #requests == 0 and not drawn("kit-s-apply")
			and node(require("../lib/kit_source_view").sheet(page), function(p) return p.title == "Review choices" and p.actions end))
		tap("kit-s-mine")
		check("going back to the reviewed choice restores its Apply", drawn("kit-s-apply") == stale)
		tap("kit-s-theirs")
		click("kit-s-resolve-conflicts")
		check("the replacement uses the new choice", inputs.request.draft == "second" and inputs.request.choices[key] == "theirs")
		finish(update("third", 0))
		click(skip)
		check("an old Skip cannot discard the replacement", #requests == 0 and drawn("kit-s-apply") ~= stale)
		click("kit-s-back")
		finish({ version = 1, closed = true })
	end
	do
		local Sources = require("../lib/kit_sources")
		Sources.refresh(page)
		click("kit-s-check")
		local old = table.remove(requests, 1)
		finish({ version = 1, skipped = { id } })
		inputs.reply = listing({ "alpha", "beta" }, { "alpha", "beta" })
		old.done({ status = 0, stdout = "reply" })
		check("a list from before Check cannot change the active chips", titled("Use in beta") ~= nil and #requests == 1)
		finish(listing({ "alpha", "gamma" }, { "alpha" }))
		check("Check now says when an open draft prevents the check", page.sources.form.error
			and page.sources.form.error:find("skipped", 1, true))
	end
	tap("kit-s-use", "beta")
	check("the chip asks for Use in that one sphere and shows it on at once",
		#requests == 1 and table.find(requests[1].argv, "attach") and inputs.request.id == id
			and inputs.request.generation == bundle .. "/generations/old" and table.concat(inputs.request.spheres, ",") == "beta"
			and (titled("Stop using in beta").class or ""):find("is-pending", 1, true) ~= nil)
	finish(draft("source-attach", "use-beta", {}, { attachSpheres = { "beta" } }))
	check("Use in with no surprise applies at once", #requests == 1 and table.find(requests[1].argv, "apply"))
	finish({ version = 1, id = "use-beta", op = "source-attach", phase = "done" })
	check("the details stay open, and the Undo line names the sphere", page.sources.form and page.sources.form.screen == "detail"
		and node({ c = View.footer(page) }, function(p) return p.text == "Also use Router in beta · router" end))
	check("until the list shows the change, the chip shows it and takes no tap", titled("Stop using in beta").actions == nil)
	tap("kit-s-use", "beta")
	local sent = false
	for _, r in requests do if table.find(r.argv, "attach") or table.find(r.argv, "detach") then sent = true end end
	check("a tap on it meanwhile sends nothing", not sent)
	check("the details hold their own Undo for a sheet that covers Kit's foot", node(View.body(page, nil, cx), function(p)
		return p.actions and p.actions.click == "kit-w-undo=use-beta" and (p.class or ""):find("kit-only-ph", 1, true) ~= nil end) ~= nil)
	while requests[1] do
		if table.find(requests[1].argv, "source") then finish(listing({ "alpha", "beta", "gamma" }, { "alpha", "beta" }))
		else finish(raw_scan()) end
	end
	check("the list shows the new state and the chip stops breathing", page.sources.form.flip == nil
		and (titled("Stop using in beta").class or ""):find("is-pending", 1, true) == nil)
	click("kit-w-undo=use-beta")
	check("Undo in Kit's foot works while the details stay open", #requests == 1 and table.find(requests[1].argv, "undo")
		and table.find(requests[1].argv, "use-beta") and page.sources.form.screen == "detail")
	finish({ version = 1, id = "undo-use", parent = "use-beta", op = "undo-source-attach", phase = "done" })
	while requests[1] do
		if table.find(requests[1].argv, "source") then finish(listing({ "alpha", "gamma" }, { "alpha" }))
		else finish(raw_scan()) end
	end
	check("and its chips show the source out of that sphere again", titled("Use in beta") ~= nil)
	-- Undo before the list shows the change: every chip takes a tap again once Undo ends.
	tap("kit-s-use", "beta")
	finish(draft("source-attach", "use-beta-2", {}, { attachSpheres = { "beta" } }))
	finish({ version = 1, id = "use-beta-2", op = "source-attach", phase = "done" })
	while requests[1] do
		if table.find(requests[1].argv, "source") then finish(listing({ "alpha", "gamma" }, { "alpha" }))
		else finish(raw_scan()) end
	end
	check("a list from before the change keeps the chip's mark", page.sources.form.flip ~= nil and titled("Stop using in beta").actions == nil)
	click("kit-w-undo=use-beta-2")
	finish({ version = 1, id = "undo-use-2", parent = "use-beta-2", op = "undo-source-attach", phase = "done" })
	while requests[1] do
		if table.find(requests[1].argv, "source") then finish(listing({ "alpha", "gamma" }, { "alpha" }))
		else finish(raw_scan()) end
	end
	check("an Undo before the list caught up leaves every chip tappable", page.sources.form.flip == nil
		and titled("Use in beta").actions ~= nil and titled("Stop using in alpha").actions ~= nil)
	local function settle_lists(spheres, attached)
		while requests[1] do
			if table.find(requests[1].argv, "source") then finish(listing(spheres, attached))
			else finish(raw_scan()) end
		end
	end
	local old_chip, old_remove = drawn("kit-s-use", "beta"), drawn("kit-s-remove")
	tap("kit-s-use", "beta")
	finish(draft("source-attach", "use-beta-3", {}, { attachSpheres = { "beta" } }))
	finish({ version = 1, id = "use-beta-3", op = "source-attach", phase = "done", source = { id = id, attachSpheres = { "beta" } } })
	settle_lists({ "alpha", "beta", "gamma" }, { "alpha", "beta" })
	click(old_remove)
	click(old_chip)
	check("Remove and a chip captured before the source's spheres changed do nothing", #requests == 0)
	tap("kit-s-use", "beta")
	check("a chip tap that turns back the last source change runs its Undo, only if exact", #requests == 1
		and table.find(requests[1].argv, "undo") and table.find(requests[1].argv, "use-beta-3") and table.find(requests[1].argv, "--if-exact"))
	finish({ version = 1, id = "use-beta-3", phase = "done", refused = "Changed on disk: /x", code = "undo-refused" })
	local planned = false
	for _, r in requests do planned = planned or table.find(r.argv, "detach") ~= nil end
	check("an Undo Kit cannot run exactly plans the tap instead, with no word", planned and page.write.error == nil
		and page.sources.form.use_error == nil and page.recover_id == nil)
	while requests[1] and not table.find(requests[1].argv, "detach") do finish(raw_scan()) end
	finish(draft("source-detach", "stop-beta", {}, { detachSpheres = { "beta" } }))
	while requests[1] and not table.find(requests[1].argv, "apply") do finish(raw_scan()) end
	finish({ version = 1, id = "stop-beta", op = "source-detach", phase = "done", source = { id = id, detachSpheres = { "beta" } } })
	settle_lists({ "alpha", "gamma" }, { "alpha" })
	-- The rest of this block taps chips as new changes.
	page.undo = nil
	tap("kit-s-use", "alpha")
	check("a chip of a sphere that uses it stops it there", #requests == 1 and table.find(requests[1].argv, "detach")
		and table.concat(inputs.request.spheres, ",") == "alpha")
	finish(draft("source-detach", "stop-alpha", { "gamma loses this source too" }, { detachSpheres = { "alpha" } }))
	local sheet = View.sheet(page)
	check("a surprise shows the draft with Apply instead", #requests == 0 and node(sheet, function(p) return p.head == "Stop using in alpha" end)
		and node(sheet, function(p) return p.text == "gamma loses this source too" end) and node(sheet, function(p) return p.title == "Apply" end))
	click("kit-s-close")
	finish({ version = 1, closed = true })
	check("closing that draft goes back to the details", page.sources.form and page.sources.form.screen == "detail" and #requests == 0)
	tap("kit-s-use", "beta")
	finish({ version = 1, refused = "beta gets this source through another sphere" })
	check("a refusal shows under the chips, and the chip shows its state again", page.sources.form.use_error == "beta gets this source through another sphere"
		and page.sources.form.flip == nil and titled("Use in beta") ~= nil)
	check("the refusal also reads the current source details", #requests == 1 and table.find(requests[1].argv, "list"))
	finish(listing({ "alpha", "gamma" }, { "alpha" }))
	-- Remove after a chip, in the same details: a refused Apply keeps the Remove source draft.
	tap("kit-s-remove")
	check("Remove names the generation and spheres its details show", inputs.request.generation == bundle .. "/generations/old"
		and table.concat(inputs.request.spheres, ",") == "alpha,gamma")
	finish(draft("source-remove", "remove-router", {}, {}))
	check("Remove source with no surprise applies from the details", #requests == 1 and table.find(requests[1].argv, "apply")
		and page.sources.form.screen == "detail")
	finish({ version = 1, refused = "The source changed; make a new draft", id = "remove-router", op = "source-remove", phase = "planned" })
	check("a refused Remove stays on Remove source, not on a chip's screen", page.sources.form.screen == "remove"
		and node(require("../lib/kit_source_view").sheet(page), function(p) return p.head == "Remove source" end) ~= nil)
	click("kit-s-back")
	while requests[1] do finish({ version = 1, closed = true }) end
	tap("kit-s-remove")
	finish(draft("source-remove", "remove-2", { "Local changes in router/SKILL.md" }, {}))
	sheet = require("../lib/kit_source_view").sheet(page)
	check("a surprise shows Remove source with its reason and waits", #requests == 0 and node(sheet, function(p) return p.head == "Remove source" end)
		and node(sheet, function(p) return p.text == "Local changes in router/SKILL.md" end))
	-- A newer draft took this one's place: the Apply captured from it does nothing, the drawn one applies.
	local stale = drawn("kit-s-apply")
	page.sources.form.draft.effect = "rebuilt"
	click(stale)
	check("an Apply captured before the draft changed does nothing", #requests == 0 and drawn("kit-s-apply") ~= stale)
	click("kit-s-back")
	while requests[1] do finish({ version = 1, closed = true }) end
	tap("kit-s-remove")
	local removal = draft("source-remove", "remove-3", {}, {})
	removal.draft.loses = { { sphere = "alpha", items = 1 }, { sphere = "beta", items = 1 }, { sphere = "gamma", items = 1 }, { sphere = "delta", items = 1 } }
	finish(removal)
	finish({ version = 1, id = "remove-3", op = "source-remove", phase = "done" })
	local every = "Remove Router · alpha, beta, gamma, delta lose 1 skill"
	check("the Undo line counts more than three losing spheres, and its title names each", node({ c = View.footer(page) }, function(p)
		return p.text == "Remove Router · 4 spheres lose 1 skill" and p.title == every and p.attrs["aria-label"] == every end) ~= nil)
	while requests[1] do
		if table.find(requests[1].argv, "source") then finish(listing({ "alpha", "gamma" }, { "alpha" }))
		else finish(raw_scan()) end
	end
	click("kit-s-close")
	-- Add source with a remote that Kit has: its details, with a chip for each sphere, not a refusal.
	click("kit-s-new")
	Kit.key(page, { name = "a", text = "https://example.org/router.git" })
	click("kit-s-resolve")
	finish({ version = 1, candidate = "candidate", name = "Router", commit = "a1b2c3d4", existing = id,
		skills = { { name = "router", path = "skills/router", files = {} } } })
	check("a known remote opens its details with Use in for each sphere", page.sources.form.screen == "detail" and page.sources.form.id == id
		and node(View.body(page, nil, cx), function(p) return p.text == "Kit has this source. Tap a sphere to use it there." end) ~= nil)
	-- The exact Undo of a source change keeps a set-aside made while it runs, and takes an older one.
	for i, older in { false, true } do
		local Write = require("../lib/kit_write")
		local id_ = "use-again-" .. i
		tap("kit-s-use", "beta")
		finish(draft("source-attach", id_, {}, { attachSpheres = { "beta" } }))
		finish({ version = 1, id = id_, op = "source-attach", phase = "done", source = { id = id, attachSpheres = { "beta" } } })
		settle_lists({ "alpha", "beta", "gamma" }, { "alpha", "beta" })
		if older then Write.local_change(page, "Keep x in Learned", {}) end
		tap("kit-s-use", "beta")
		assert(table.find(requests[1].argv, "undo") and table.find(requests[1].argv, id_), "the tap runs that change's Undo")
		if not older then Write.local_change(page, "Keep x in Learned", {}) end
		finish({ version = 1, id = "undo-" .. id_, parent = id_, op = "undo-source-attach", phase = "done" })
		check(if older then "a source Undo takes an older set-aside's Undo" else "a set-aside made during a source Undo keeps its Undo",
			(page.local_undo == nil) == older)
		settle_lists({ "alpha", "gamma" }, { "alpha" })
		page.local_undo = nil
	end
	tap("kit-s-use", "beta")
	finish(draft("source-attach", "before-leave", {}, { attachSpheres = { "beta" } }))
	finish({ version = 1, id = "before-leave", op = "source-attach", phase = "done", source = { id = id, attachSpheres = { "beta" } } })
	settle_lists({ "alpha", "beta", "gamma" }, { "alpha", "beta" })
	tap("kit-s-use", "beta")
	assert(table.find(requests[1].argv, "undo"), "no exact Undo before leaving")
	Kit.leave(page)
	finish({ version = 1, id = "before-leave", phase = "done", refused = "Changed on disk", code = "undo-refused" })
	check("a refused Undo after leaving never starts a replacement source change", #requests == 0 and not page.sources.busy)
end
do
	-- Give for a Git source's item while picks wait: Use in cannot start, so the row says why instead of doing nothing.
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end,
		save = function() return true end })
	table.clear(requests)
	table.clear(field_reads)
	local source_bundle = "/home/kit/bundles/router"
	local function source_scan()
		return {
			version = 1, home = "/home", notices = {}, omp = { status = "ready", version = "19.6.1" }, sourceSupport = true,
			bundles = {
				{ kind = "sphere", path = "/home/alpha/.agents", owner = { kind = "consented" }, ownSphere = "alpha" },
				{ kind = "sphere", path = "/home/beta/.agents", owner = { kind = "consented" }, ownSphere = "beta", exists = false },
				{ kind = "sphere", path = source_bundle, owner = { kind = "consented" }, managedSource = true },
			},
			items = {
				{ name = "notes", kind = "skill", path = "/home/alpha/.agents/skills/notes/SKILL.md", bundle = "/home/alpha/.agents" },
				{ name = "router", kind = "skill", path = source_bundle .. "/generations/g/skills/router/SKILL.md", bundle = source_bundle },
			},
			columns = {
				{ name = "alpha", project = "/home/alpha", checked = true, bundles = { source_bundle },
					cells = { ["1"] = { state = "open" }, ["2"] = { state = "open" } } },
				{ name = "beta", project = "/home/beta", checked = true, bundles = {}, cells = {} },
			},
		}
	end
	open_page(page)
	finish(source_scan())
	while requests[1] do
		inputs.reply = { version = 1, notices = {}, imports = {}, spheres = { "alpha", "beta" }, sources = { {
			id = "33333333-3333-4333-8333-333333333333", bundle = source_bundle, generation = source_bundle .. "/generations/g",
			name = "Router source", remote = "https://example.org/r.git",
			ref = { kind = "branch", name = "main" }, commit = "abc1234", skills = {}, spheres = { "alpha" }, attached = { "alpha" },
			setting = "text", login = false } } }
		table.remove(requests, 1).done({ status = 0, stdout = "reply" })
	end
	Kit.event(page, { ev = "action", act = "kit-w-pick=" .. page.stamp .. ":1" })
	check("a pick waits", page.write.picked and #page.write.picked == 1)
	Kit.act(page, "kit-w-cell-row", page.stamp .. ":2:2")
	local rows = page.write.form and page.write.form.kind == "give" and require("../lib/kit_write").choices(page, page.write.form)
	check("Give opens its sheet: Also use says why it waits and takes no tap, and no source call starts",
		rows and #rows == 1 and rows[1].act == nil and rows[1].hint == "Clear the picks first" and #requests == 0
		and page.write.picked and #page.write.picked == 1)
	Kit.act(page, "kit-w-close")
	Kit.event(page, { ev = "action", act = "kit-w-pick=" .. page.stamp .. ":1" })
	Kit.act(page, "kit-w-cell-row", page.stamp .. ":2:2")
	check("Give starts Also use for the shown source", #requests == 1 and table.find(requests[1].argv, "attach")
		and inputs.request.generation == source_bundle .. "/generations/g")
	local why = "Kit cannot find the selected source"
	finish({ version = 1, refused = why })
	finish({ version = 1, notices = {}, imports = {}, spheres = { "alpha", "beta" }, sources = {} })
	local sheet = View.sheet(page)
	check("Give still names the source and explains the refusal after the source disappears",
		visible(sheet, "Use in beta") and visible(sheet, "Router source") and visible(sheet, why) and not visible(sheet, "Apply"))
	Kit.key(page, { name = "escape" })
	check("the refusal closes without another source request", not page.sources.form and #requests == 0)
	Kit.leave(page)
end

-- The foot row and the pane (the layout itself is checked in a sandbox).
do
	local reveals = {}
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, open = function() end,
		reveal = function(path) table.insert(reveals, path) end, save = function() return true end })
	table.clear(requests)
	open_page(page)
	finish(scan(61))
	drain_secrets()
	Kit.progress(page)
	local function acts(node, act)
		return any_node(node, function(p) return p.actions ~= nil and p.actions.click == act end)
	end
	local function foot() return { p = {}, c = View.footer(page) } end

	check("the + menu is closed at first", not acts(View.hints(page), "kit-s-new"))
	Kit.act(page, "kit-add")
	check("the + menu holds both ways to add", acts(View.hints(page), "kit-s-new") and acts(View.hints(page), "kit-s-import"))
	Kit.key(page, { name = "escape" })
	check("esc closes the + menu", not acts(View.hints(page), "kit-s-new"))
	Kit.act(page, "kit-add")
	Kit.act(page, "kit-s-new")
	check("a choice in the + menu opens its form and closes the menu",
		page.sources.form ~= nil and not acts(View.hints(page), "kit-s-new"))
	Kit.key(page, { name = "escape" })

	local narrow = { cols = 100, rows = 45 }
	View.body(page, nil, narrow)
	Kit.act(page, "kit-row", page.stamp .. ":1")
	Kit.act(page, "kit-row", page.stamp .. ":2")
	check("with an item open in a narrow pane, a row beside it opens that item",
		page.selected == page.model.items[2].key)
	Edit.set(page.project, "/home/alpha/typed")
	Kit.act(page, "kit-row", page.stamp .. ":2")
	check("a tap on the open item's row keeps the typed folder", page.project.text == "/home/alpha/typed")

	local field = "main.app.body.kit.kit-item.body.ib.cols.rest.projects-box.project-field.project"
	Kit.event(page, { ev = "focus", id = field })
	View.body(page, nil, narrow)
	table.clear(reveals)
	Kit.resized(page)
	check("a keyboard that shortens the pane brings the field with the caret back into view",
		table.find(reveals, field) ~= nil)

	Kit.act(page, "kit-close")
	Kit.act(page, "kit-chip-select")
	local verbs = {}
	any_node(foot(), function(p)
		if p.key == "move" or p.key == "delete" then verbs[p.key] = p.actions and p.actions.click or "off" end
		return false
	end)
	check("with no pick the chips' verbs are there and take no tap, so a pick moves nothing",
		verbs.move == "off" and verbs.delete == "off")
	local order = {}
	any_node(foot(), function(p)
		if p.key == "name" or p.key == "move" or p.key == "delete" or p.key == "done" or p.key == "sphere" then table.insert(order, p.key) end
		return false
	end)
	check("picking gives the foot one bar: the count, the verbs, then Done, and no sphere row",
		table.concat(order, " ") == "name move delete done")

	local searched = true
	for _, i in { 1, 2 } do
		local act
		any_node(foot(), function(p)
			if p.key == "find" and p.actions then act = p.actions.click end
			return false
		end)
		if act then Kit.act(page, act) else searched = false end
		Kit.key(page, { name = "x", text = page.model.items[i].name })
		Kit.progress(page)
		Kit.act(page, "kit-chip-pick", page.stamp .. ":" .. i)
		Kit.act(page, "kit-find-clear")
		Kit.act(page, "kit-find-close")
		Kit.progress(page)
	end
	local move
	any_node(foot(), function(p)
		if p.key == "move" and p.actions then move = p.actions.click end
		return false
	end)
	Kit.act(page, move or "")
	check("the Select bar opens Find, picks outlast two searches, and Move to gets them all",
		searched and page.write.form ~= nil and #page.write.form.items == 2)
	Kit.act(page, "kit-w-discard")
	page.write.form = nil
	Kit.act(page, "kit-chip-clear")

	Kit.act(page, "kit-chip-select")
	local typer = any_node(foot(), function(p) return p.key == "editor" end)
	Kit.event(page, { ev = "focus", id = "main.app.kit-controls.chipbar.find.field.editor" })
	check("the Select bar's Find is a typing target that opens Find on its first focus", typer and page.find == true)
	Kit.act(page, "kit-find-close")
	Kit.act(page, "kit-chip-clear")

	local shown = page.visible[1]
	Kit.act(page, "kit-row", page.stamp .. ":" .. shown.index)
	page.active = true
	local drawn_move
	any_node(View.body(page), function(p) drawn_move = drawn_move or (p.key == "move" and p.actions and p.actions.click); return false end)
	Kit.key(page, { name = "j", text = "j" }, { act = "kit-cursor-down" })
	Kit.progress(page)
	local stepped = page.selected
	Kit.act(page, drawn_move:match("^[^=]+"), drawn_move:match("=(.*)$"))
	check("a press on Move that lands after a cursor step still takes the item it was drawn for",
		stepped ~= shown.key and page.write.form ~= nil and page.write.form.item == shown.key)
	Kit.act(page, "kit-w-discard")
	page.write.form = nil
	Kit.act(page, "kit-row", page.stamp .. ":" .. shown.index)
	page.project_focus = true
	check("a tap on the item's heading leaves the field in use, as one on its text does",
		any_node(View.body(page), function(p) return p.key == "head" and p.actions ~= nil and p.actions.click == "kit-w-field-leave" end))
	page.project_focus = nil
	Kit.key(page, { name = "l", text = "l" }, { act = "kit-column-next" })
	Kit.progress(page)
	Kit.key(page, { name = "m", text = "m" })
	check("after a sphere step, a verb key still takes the open item",
		page.selected == shown.key and page.cursor_key == shown.key and page.write.form ~= nil and page.write.form.item == shown.key)
	Kit.act(page, "kit-w-discard")
	page.write.form = nil

	View.body(page, nil, { cols = 160, rows = 45 })
	Kit.key(page, { name = "space", text = " " })
	Kit.key(page, { name = "m", text = "m" })
	check("beside the table, m takes the picks that the bar names",
		page.selected == shown.key and page.write.form ~= nil and page.write.form.items ~= nil)
	Kit.act(page, "kit-w-discard")
	page.write.form = nil
	Kit.key(page, { name = "space", text = " " })

	View.body(page, nil, { cols = 48, rows = 40 })
	Kit.key(page, { name = "j", text = "j" }, { act = "kit-cursor-down" })
	local followed = page.selected == page.cursor_key and page.selected ~= shown.key
	Kit.key(page, { name = "space", text = " " })
	check("on any pane size the open item follows the cursor, and space picks it",
		followed and page.write.picked ~= nil and page.write.picked[1] == page.selected)
	local bars = {}
	for _, node in View.footer(page)[1].c do
		if (node.p.class or ""):find("sph-kit-bar", 1, true) then table.insert(bars, node.p.class) end
	end
	check("under an open item a phone draws no picks bar", #bars == 1 and bars[1]:find("kit-ch-dk", 1, true) ~= nil)
	Kit.act(page, "kit-w-clear")
	shown = page.visible[1]
	Kit.act(page, "kit-row", page.stamp .. ":" .. shown.index)

	Kit.event(page, { ev = "focus", id = "main.app.kit-item.project-field.project" })
	local typed = page.project.text
	Kit.act(page, "kit-find")
	Kit.key(page, { name = "p", text = "pi" })
	local took = page.query.text == "pi" and page.project.text == typed
	Kit.key(page, { name = "escape" })
	check("Find takes the typing from the Projects path and closes before the item",
		took and page.find == nil and page.selected == shown.key)
	Kit.act(page, "kit-close")
	Kit.act(page, "kit-find-clear")

	Kit.act(page, "kit-review", "new")
	Kit.act(page, "kit-seen", page.stamp .. ":4")
	Kit.act(page, "kit-review", "new")
	check("a change shows its line, which a press elsewhere folds",
		any_node(foot(), function(p) return p.actions ~= nil and p.actions.outside == "kit-undo-fold" end)
			and not acts(foot(), "kit-w-history"))
	Kit.act(page, "kit-row", page.stamp .. ":1")
	local open_item = View.body(page, nil, narrow)
	check("an open item's bar holds the way back and the change's Undo",
		acts(open_item, "kit-close") and acts(open_item, "kit-undo-local"))
	Kit.act(page, "kit-close")
	Kit.act(page, "kit-undo-fold")
	check("the folded line is the history button in the sphere row", acts(foot(), "kit-w-history"))
	table.clear(requests)
	Kit.act(page, "kit-w-history")
	finish({ version = 1, entries = { { id = "d1", request = {}, draft = { op = "delete", selection = { { name = "review" } },
		loses = { { sphere = "a", items = 1 }, { sphere = "b", items = 1 }, { sphere = "c", items = 1 }, { sphere = "d", items = 1 } } } } } })
	local sheet = View.sheet(page)
	local lines = {}
	any_node(sheet, function(p)
		if p.text then table.insert(lines, p.text) end
		return false
	end)
	local first, second = table.find(lines, "Keep annotation in Learned"), table.find(lines, "Delete review · a, b, c, d lose it")
	check("Recent changes lists the folded change first, then names every sphere that loses the item",
		first ~= nil and second ~= nil and first < second and acts(sheet, "kit-undo-local"))
	Kit.act(page, "kit-undo-local")
	check("its Undo works from the sheet", page.local_undo == nil)
	Kit.leave(page)
end

-- A press that waits behind a write follows its item to another bundle, never to one of two namesakes.
for _, twins in { false, true } do
	local Write = require("../lib/kit_write")
	table.clear(requests)
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end,
		save = function() return true end })
	open_page(page)
	finish(scan(1))
	drain_secrets()
	local item = page.model.items[4]
	Write.act(page, "kit-w-cell-quick", "1", item)
	Write.act(page, "kit-w-delete", nil, item)
	finish({ version = 1, id = page.recover_id, op = "deny", phase = "done", selection = { inputs.request },
		warnings = {}, steps = {}, before = { projects = {} }, after = { projects = {} } })
	local moved = scan(1)
	moved.items[4] = { name = "annotation", kind = "skill", path = "/home/alpha/.agents/skills/annotation/SKILL.md",
		bundle = "/home/alpha/.agents" }
	if twins then
		table.insert(moved.items, { name = "annotation", kind = "skill", path = "/home/beta/.agents/skills/annotation/SKILL.md",
			bundle = "/home/beta/.agents" })
	end
	table.clear(inputs)
	finish(moved)
	if twins then
		check("a waiting Delete goes to neither of two namesakes", page.cell_queue == nil and inputs.request == nil)
	else
		check("a waiting Delete follows its moved item",
			inputs.request and inputs.request.op == "delete" and inputs.request.path == moved.items[4].path)
	end
	Kit.leave(page)
end

-- An unchanged reply clears a failed timer check, and only that.
do
	local ticks = {}
	local mine = table.clone(api)
	mine.timer = function(delay, callback) if delay == 10000 then table.insert(ticks, callback) end end
	table.clear(requests)
	local page = Kit.init({}, mine, nil, { render = function() end, focus = function() end, reveal = function() end })
	open_page(page)
	finish(scan(1))
	drain_secrets()
	local function tick() table.remove(ticks, 1)() end
	local function fail() table.remove(requests, 1).done({ status = 1, stderr = "too long" }) end
	local function unchanged() finish({ version = 1, unchanged = true }) end
	tick()
	fail()
	check("a failed timer check says so", page.error ~= nil)
	tick()
	unchanged()
	check("a later unchanged check clears it", page.error == nil)

	Kit.act(page, "kit-refresh")
	fail()
	tick()
	unchanged()
	check("an unchanged check keeps a failed full check", page.error ~= nil)
	tick()
	fail()
	tick()
	unchanged()
	check("also after a later timer check failed over it", page.error ~= nil)
	Kit.leave(page)
end

-- Start the scan before typing: a press on Refresh after typing would deliberately leave the field.
for _, change in { "gone", "picked", "project", "managed", "source" } do
	table.clear(requests)
	table.clear(field_reads)
	local focused
	local page = Kit.init({}, api, nil, { render = function() end, focus = function(id) focused = id end,
		reveal = function() end, save = function() return true end })
	open_page(page)
	finish(pattern_scan())
	Kit.progress(page)
	local key, neighbour = page.model.items[1].key, page.model.items[2].key
	if change == "picked" then Kit.act(page, "kit-w-pick", page.stamp .. ":2") end
	Kit.act(page, "kit-row", page.stamp .. ":1")
	skill_fields("Before")
	if change == "project" then Kit.act(page, "kit-projects") end
	Kit.act(page, "kit-refresh")
	if change == "project" then
		Kit.event(page, { ev = "focus", id = "main.app.body.kit.kit-item.body.ib.cols.rest.projects-box.project-field.project" })
	else type_field(page, "description", "Mine") end
	local raw = pattern_scan()
	if change == "managed" then raw.managedOn = "studio"
	elseif change == "source" then raw.bundles[1].managedSource = true
	else
		table.remove(raw.items, 1)
		raw.columns[1].cells = {}
	end
	finish(raw)
	Kit.progress(page)
	local before = #requests
	Kit.key(page, { name = "backspace" })
	check(change .. ": losing the editor ends input without saving or deleting another item",
		page.fields == nil and not page.project_focus and focused == "main.app" and page.model.by_key[neighbour] ~= nil
			and (change == "project" or page.field_drafts[key].description.text == "Mine") and #requests == before and not page.write.request)
	if change == "gone" or change == "picked" or change == "project" then
		check("no row inherits the editor's keys", page.selected == nil and page.cursor_key == nil)
		Kit.key(page, { name = "j", text = "j" }, Keys.command({ name = "j" }))
		check("a navigation key chooses a row again", page.cursor_key == page.visible[1].key)
	else
		check("a listed item without an editor offers its draft for review", page.model.by_key[key] ~= nil
			and visible(View.body(page), "Unsaved text: publish-manual"))
		Kit.act(page, "kit-drafts-review")
		check("Review still shows the typed description", visible(View.sheet(page), "publish-manual · description: Mine"))
	end
	Kit.leave(page)
end

-- A check that no longer lists an item keeps the text typed for it.
do
	table.clear(requests)
	table.clear(field_reads)
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end })
	local function full(data)
		Kit.act(page, "kit-refresh")
		finish(data)
		drain_secrets()
		table.clear(requests)
	end
	open_page(page)
	finish(scan(1))
	drain_secrets()
	table.clear(requests)
	local path = "/home/alpha/.agents/skills/publish-manual/SKILL.md"
	local key = Model.key({ kind = "skill", name = "publish-manual", path = path })
	local function draft() return { description = { text = "A long description I typed", value = "Before", present = true } } end
	local function phone_body() return View.body(page, nil, { cols = 46, rows = 40 }) end
	page.field_drafts[key], page.project_drafts[key] = draft(), "/home/alpha/typed"
	local gone = scan(1)
	table.remove(gone.items, 1)
	gone.columns[1].cells = {}
	full(gone)
	check("an item that is not listed keeps its field text; its project folder goes",
		page.field_drafts[key] ~= nil and page.project_drafts[key] == nil)
	check("and one notice names it, on the phone too", visible(View.body(page), "Unsaved text: publish-manual")
		and visible(phone_body(), "Unsaved text: publish-manual"))
	Kit.act(page, "kit-drafts-review")
	check("the first press only shows the text", page.field_drafts[key] ~= nil
		and visible(View.sheet(page), "publish-manual · description: A long description I typed"))
	local sheet = View.sheet(page)
	Kit.key(page, { name = "enter", meta = true })
	check("no key discards the text, and the button shows none", page.field_drafts[key] ~= nil and page.drafts_ask == true
		and not visible(sheet, "⌘"))
	check("the sheet keeps its entries apart", any_node(sheet, function(p) return p.class == "kit-sheet-body kit-draft-lines" end))
	local old_stamp = page.stamp
	full(gone)
	Kit.act(page, "kit-drafts-discard", tostring(old_stamp))
	check("a press on a sheet from before a scan drops nothing", page.field_drafts[key] ~= nil)
	-- Esc goes to what shows above the sheet.
	Write.open_history(page)
	View.sheet(page)
	Kit.key(page, { name = "escape" })
	check("Esc closes Recent changes above the sheet, not the sheet under it", page.history == nil and page.drafts_ask == true)
	table.clear(requests)
	View.sheet(page)
	Kit.key(page, { name = "escape" })
	check("and Esc on the sheet closes it", page.drafts_ask == nil)
	Kit.act(page, "kit-drafts-review")
	full(scan(1))
	full(gone)
	check("a sheet with nothing left to show does not open again by itself", View.sheet(page) == nil)
	check("leaving a Kit that was never made does nothing", pcall(Kit.leave, nil))
	Kit.act(page, "kit-drafts-discard", tostring(page.stamp))
	check("and a closed sheet drops nothing", page.field_drafts[key] ~= nil and View.sheet(page) == nil)
	full(scan(1))
	check("the text is under the item again, and the notice goes", page.field_drafts[key].description.text == "A long description I typed"
		and not visible(View.body(page), "Unsaved text:"))

	local renamed = scan(1)
	renamed.items[1].name = "publish-guide"
	full(renamed)
	local now = Model.key({ kind = "skill", name = "publish-guide", path = path })
	check("a rename in the file takes the typed text along", page.field_drafts[key] == nil
		and page.field_drafts[now].description.text == "A long description I typed")

	local two = scan(1)
	table.insert(two.items, { name = "publish-other", kind = "skill", path = path, bundle = "/home/alpha/.agents" })
	full(two)
	page.field_drafts = { [key] = draft() }
	local other = scan(1)
	other.items[1] = { name = "publish-other", kind = "skill", path = path, bundle = "/home/alpha/.agents" }
	full(other)
	check("an item that was listed beside it at that path does not take the text", page.field_drafts[key] ~= nil
		and next(page.field_drafts, next(page.field_drafts)) == nil)
	Kit.act(page, "kit-drafts-review")
	Kit.act(page, "kit-drafts-discard", tostring(page.stamp))
	check("the second press drops the text", next(page.field_drafts) == nil and not visible(View.body(page), "Unsaved text:"))

	-- A field that the file does not offer for a while keeps its text, and the notice names it.
	full(scan(1))
	page.field_drafts[key] = draft()
	Kit.act(page, "kit-row", page.stamp .. ":1")
	answer_fields({ { key = "name", value = "publish-manual", present = true } })
	check("a read without the field keeps its draft and names it", page.field_drafts[key] and page.field_drafts[key].description ~= nil
		and visible(View.body(page), "Unsaved text: publish-manual"))

	page.field_drafts = {}
	for _, name in { "weekly-storefront-release-notes", "second", "third" } do
		page.field_drafts[Model.key({ kind = "skill", name = name, path = "/gone/" .. name })] = draft()
		if name == "weekly-storefront-release-notes" then
			check("one long name is cut", visible(phone_body(), "Unsaved text: weekly-storefront-…"))
		end
	end
	check("several items are counted, so the verb keeps its place", visible(phone_body(), "Unsaved text: 3 items")
		and visible(View.body(page), "Unsaved text: 3 items"))
	Kit.leave(page)
end
do
	-- Use my Git login: the sheet shows the helpers, and its confirm sends the mark of that list.
	local page = Kit.init({}, api, nil, { render = function() end, focus = function() end, reveal = function() end,
		save = function() return true end })
	table.clear(requests)
	table.clear(field_reads)
	local id = "33333333-3333-4333-8333-333333333333"
	local function node(root, check_props)
		if not root then return nil end
		if root.p and check_props(root.p) then return root.p end
		for _, child in root.c or {} do
			local found = node(child, check_props)
			if found then return found end
		end
		return nil
	end
	local function sheet() return require("../lib/kit_source_view").sheet(page) end
	local function shown(value) return node(sheet(), function(p) return p.text == value end) ~= nil end
	local function control(title) return node(sheet(), function(p) return p.title == title end) end
	local function press(title)
		local found = control(title)
		if found and found.actions then Kit.event(page, { ev = "action", act = found.actions.click }) end
	end
	local function listing(login, health)
		return { version = 1, notices = {}, imports = {}, spheres = {}, sources = { {
			id = id, bundle = "/home/kit/bundles/private", name = "Private", remote = "https://example.org/private.git",
			ref = { kind = "branch", name = "main" }, commit = "a1b2c3d4", skills = {}, spheres = {}, attached = {},
			setting = "text", login = login, health = health } } }
	end
	local changed = { kind = "login-changed", message = "Your Git credential helpers changed." }
	local function details(login, health)
		table.clear(requests)
		-- The configure of the case before is left without its reply.
		page.sources.form, page.sources.busy = nil, nil
		Kit.event(page, { ev = "action", act = "kit-s-detail=" .. id })
		page.sources.by_id[id].login, page.sources.by_id[id].health = login, health
	end
	local function sent(verb) return requests[#requests] ~= nil and table.find(requests[#requests].argv, verb) ~= nil end
	local function tap_switch()
		local found = node(sheet(), function(p) return p.title == "Use my Git login" end)
		Kit.event(page, { ev = "action", act = found.actions.click })
	end
	open_page(page)
	finish(scan(1))
	page.sources.by_id = {}
	table.clear(requests)
	require("../lib/kit_sources").refresh(page)
	finish(listing(false))

	details(false)
	tap_switch()
	check("the switch opens the sheet and reads the helpers", sent("helpers") and page.sources.form.screen == "login")
	check("before the list came, approve takes no tap and there is nothing to turn off",
		control("Use my Git login").actions == nil and control("Turn off") == nil)
	finish({ version = 1, helpers = { "osxkeychain", "!gh auth git-credential" }, approve = "mark-1" })
	check("the sheet shows each helper and what it can read", shown("osxkeychain") and shown("!gh auth git-credential")
		and shown("These credential helpers run with your home folder and can read the files in it."))
	press("Use my Git login")
	check("approve sends the mark of the shown list", sent("configure") and inputs.request.login == true
		and inputs.request.helpers == "mark-1" and inputs.request.id == id)
	finish({ version = 1, source = {} })
	while requests[1] do
		if table.find(requests[1].argv, "source") then finish(listing(true, changed)) else finish(scan(1)) end
	end

	-- Tern fails the whole view on two siblings with one key.
	local function unique_foot()
		local tree, seen = sheet(), {}
		local foot = node(tree, function(p) return p.key == "foot" end)
		local function walk(root)
			if root.p == foot then
				for _, child in root.c do
					local key = child.p and child.p.key
					if key and seen[key] then return false end
					if key then seen[key] = true end
				end
				return next(seen) ~= nil
			end
			for _, child in root.c or {} do
				local found = walk(child)
				if found ~= nil then return found end
			end
			return nil
		end
		return walk(tree)
	end
	details(true, changed)
	tap_switch()
	check("the sheet has one node of each key while the list loads", unique_foot())
	local reading = table.remove(requests, 1)
	press("Turn off")
	check("Turn off works while the list loads", sent("configure") and inputs.request.login == false and inputs.request.helpers == nil)
	check("and while it turns off", unique_foot())
	inputs.reply = { version = 1, refused = "Kit cannot read the system Git config" }
	reading.done({ status = 0, stdout = "reply" })
	finish({ version = 1, source = {} })
	check("a list that fails after Turn off sets no error", page.sources.form.screen == "detail" and page.sources.form.error == nil)

	details(true, changed)
	tap_switch()
	finish({ version = 1, helpers = {}, approve = "mark-empty" })
	check("an empty list leaves approve off", shown("Your Git config has no credential helper for this address.")
		and control("Use my Git login").actions == nil)
	press("Turn off")
	check("and Turn off still turns login off", sent("configure") and inputs.request.login == false)

	details(true, changed)
	tap_switch()
	finish({ version = 1, helpers = { "store" }, approve = "mark-2" })
	press("Turn off")
	check("a changed list can be turned off without approval", sent("configure") and inputs.request.login == false
		and inputs.request.helpers == nil)

	details(true, changed)
	tap_switch()
	finish({ version = 1, refused = "Kit cannot read the system Git config" })
	check("a failed list shows why and leaves approve off", shown("Kit cannot read the system Git config")
		and control("Use my Git login").actions == nil)
	press("Turn off")
	check("Turn off works after a failed list", sent("configure") and inputs.request.login == false)

	details(true, changed)
	tap_switch()
	local late = table.remove(requests, 1)
	press("Back")
	inputs.reply = { version = 1, helpers = { "store" }, approve = "mark-3" }
	late.done({ status = 0, stdout = "reply" })
	check("a list that comes after Back changes nothing", page.sources.form.screen == "detail" and page.sources.form.consent == nil)
	Kit.leave(page)
end
