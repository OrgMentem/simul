--!nonstrict
-- luau tests/based_on_oracle.test.luau -a [seed] [count] [all|setup|edit|retry]
local T = require("./helpers/check")
local Fake = require("./helpers/fake_ui")
local UI = require("../lib/ui")
local J = require("../lib/ojson")
local Text = require("../lib/textedit")
local Editor = require("../lib/spheres_editor")
local hosts = {
	{ name = "Simul", setup = require("../lib/project_setup"), spheres = require("../lib/spheres"),
		store = require("../lib/spheres_file"), edits = require("../lib/sphere_edits") },
	{ name = "Spheres", setup = require("../spheres/lib/project_setup"), spheres = require("../spheres/lib/spheres"),
		store = require("../spheres/lib/spheres_file"), edits = require("../spheres/lib/sphere_edits") },
}
UI.use(Fake.ui)

local HOME, FILE = "/oracle", "/oracle/config/simul/spheres.json"
local startArg, countArg, scope = ...
scope = scope or "all"
assert(scope == "all" or scope == "setup" or scope == "edit" or scope == "retry")
local start, count = tonumber(startArg) or 741893, tonumber(countArg) or 8
assert(start >= 0 and start < 4294967296 and start % 1 == 0 and count > 0 and count % 1 == 0)
local definitions = [["lists":{"private":{"restricted":true,"items":["skill:private"]},
	"audit":{"restricted":true,"items":["skill:audit"]},"local-block":{"items":["skill:local"]}}]]
local function doc(spheres, other)
	return '{"version":2,"owner":"tools","spheres":[' .. spheres .. '],' .. definitions .. (other or "") .. '}'
end
local parent = [[{"name":"dev","projects_folder":"/oracle/dev","allow":["private"],"bundles":["/oracle/a","/oracle/b"]}]]
local alternate = [[{"name":"other","projects_folder":"/oracle/other"}]]
local function random(seed)
	local function pick(size)
		seed = (seed * 1664525 + 1013904223) % 4294967296
		return math.floor(seed / 4294967296 * size)
	end
	-- The first number hardly changes from one seed to the next.
	pick(1)
	return pick
end

local function encode(t)
	local node = J.obj()
	for _, key in { "name", "projects_folder", "allow", "deny", "bundles", "discover" } do
		local value = t[key]
		if value ~= nil then J.set(node, key, if type(value) == "table" then J.arr(value) else value) end
	end
	return J.encode(node)
end
local function decode(text)
	local root = assert(J.decode(text))
	local t = {}
	for _, key in root.keys do
		local value = J.get(root, key)
		t[key] = if J.is_arr(value) then value.items else value
	end
	return t
end

local templates = {}
local function run(host, seed, trace)
	local pick = random(seed)
	local Setup, Spheres = host.setup, host.spheres
	local function at(step) table.insert(trace, step) end
	local reg = Spheres.read(doc(parent .. "," .. alternate), HOME)
	local request, serial, applied, finished, replacement = nil, 0, 0, nil, nil
	local template = if pick(2) == 0 then "dev" else "other"
	templates[template] = true
	local denied = if pick(2) == 0 then "private" else "local-block"
	local cut = 1 + pick(2)
	local without_template = doc(if template == "dev" then alternate else parent)
	-- The stub is only the host's asynchronous command transport. It publishes
	-- nothing; the Bun oracle separately exercises this protocol on the real CLI.
	local s = Setup.open({ home = HOME, project = "future", standalone = host.name == "Spheres", can_create = true,
		active = function() return true end, render = function() end, focus = function() end, set_name = function() end,
		view = function() return { reg = reg } end, name_for = function() return "child" end,
		finish = function(folder, name) finished = { folder, name } end,
		command = function(cmd, args, input, done)
			if cmd == "project-template" then
				local suggested = if Spheres.find(reg.tree, template) then template else if template == "dev" then "other" else "dev"
				done({ projects = {}, templates = { "dev", "other" }, template = suggested, reason = "matching projects" })
			elseif cmd == "plan" then
				serial += 1
				request = input
				local base = if input.template == "dev" then { allow = { "private" }, bundles = { "/oracle/a", "/oracle/b" } } else {}
				local sphere = table.clone(input.adjusted or base)
				sphere.name, sphere.projects_folder = input.name, input.destination
				done({ id = tostring(serial), effect = "approved-" .. serial, steps = {}, proposal = {
					sphere = sphere, link = if input.template then { sphere = input.template } else nil,
				} })
			elseif cmd == "apply" then
				applied += 1
				assert(table.concat(args, ":") == tostring(serial) .. ":approved-" .. serial .. ":--yes", "Apply sent a different approval")
				if replacement then
					reg = Spheres.read(without_template, HOME)
					done({ phase = "planned", missingTemplate = template }, "The draft changed: review it again. " .. template .. " is no longer a sphere")
				else
					done({ id = args[1], phase = "done" })
				end
			else error("unexpected command " .. cmd) end
		end,
	})
	local function event(action, value)
		Setup.editor_event(s, { ev = "action", act = action, value = value })
	end
	if seed % 4 == 0 then
		at("pick " .. template .. " without Adjust; template disappears during Create")
		Setup.choose_folder(s, "~/child")
		replacement = true
		Setup.submit(s, "child")
		replacement = nil
		assert(applied == 1 and not finished, "Create finished without the new approval")
		assert(s.plan and s.plan.id ~= "1" and request.template ~= template, "Create still uses the deleted template")
		at("approve the new draft")
		Setup.submit(s, "child")
		assert(applied == 2 and finished and finished[1] == HOME .. "/child" and finished[2] == "child")
		return
	end
	if seed % 8 == 3 then
		at("review without Adjust; another window claims the folder")
		Setup.choose_folder(s, "~/child")
		reg = Spheres.read(doc(parent .. "," .. alternate .. [[,{"name":"rival","projects_folder":"/oracle/child"}]]), HOME)
		Setup.submit(s, "child")
		assert(not s.plan and s.error == "Folder belongs to rival" and not s.adjusted and applied == 0)
		at("Adjust the reviewed row; choose an unclaimed folder")
		Setup.adjust(s)
		assert(s.editor and s.error == "Folder belongs to rival")
		Text.set(s.editor.sheet.folder, "~/another")
		event("sph:save")
		assert(serial == 2 and s.plan and request.template == template)
		Setup.submit(s, "child")
		assert(finished and finished[1] == HOME .. "/another")
		return
	end
	at("pick " .. template .. "; Adjust deny " .. denied .. "; Cancel")
	Setup.choose_folder(s, "~/child")
	Setup.adjust(s)
	event("sph:list", "deny|" .. denied)
	event("sph:cancel")
	assert(serial == 1 and applied == 0 and s.plan.id == "1" and not s.editor and not request.adjusted, "Cancel changed the review")

	Setup.adjust(s)
	event("sph:list", "deny|" .. denied)
	if template == "dev" then event("sph:bundle", s.editor.sheet.bundles[cut]) end
	local deletion = seed % 3
	if deletion == 0 then
		reg = Spheres.read(without_template, HOME)
		at("outside deletes " .. template .. " during Adjust")
	end
	at("save Adjust")
	event("sph:save")
	local intended = HOME .. "/child"
	local intended_name = "child"
	if deletion == 1 then
		replacement = seed % 2 == 0
		if replacement then
			at("template disappears while Create runs")
		else
			at("outside deletes " .. template .. " after Adjust; Create")
			reg = Spheres.read(without_template, HOME)
		end
		Setup.submit(s, "child")
		replacement = nil
	end
	if deletion ~= 2 then
		assert(not finished, "Create finished without a fresh approval")
		assert(s.adjusted and table.find(s.adjusted.deny or {}, denied), "The local Deny disappeared")
		local words = Fake.text(Setup.body(s, false))
		assert(words:find("Keep edits", 1, true) and words:find("Discard edits", 1, true), "No choice after the template disappeared")
		assert(not s.plan, "The old approval still applies")
		at("Keep edits")
		Setup.pick(s, "child", "@keep-edits")
		assert(not request.template, "Keep edits reconnected the missing link")
	else
		assert(request.template == template and request.adjustFrom == "1")
		if seed % 2 == 1 then
			at("another window claims folder while the next Adjust is open")
			Setup.adjust(s)
			reg = Spheres.read(doc(parent .. "," .. alternate .. [[,{"name":"rival","projects_folder":"/oracle/child"}]]), HOME)
			event("sph:save")
			assert(not s.plan and s.error == "Folder belongs to rival", "The later folder claim did not stop review")
			assert(s.adjusted and table.find(s.adjusted.deny or {}, denied), "The folder claim removed the local Deny")
			if seed % 4 == 1 then
				intended_name = "renamed-child"
				at("change the proposed name while the folder conflict is open")
				Setup.submit(s, intended_name)
				assert(not finished and not s.plan, "A name change approved the conflicting folder")
			end
			at("reopen Adjust with the local Deny")
			Setup.adjust(s)
			assert(s.editor, "There is no way to change the conflicting folder")
			assert(s.editor.sheet.modes[denied] == "deny", "Reopening Adjust lost the local Deny")
			Text.set(s.editor.sheet.field, intended_name)
			Text.set(s.editor.sheet.folder, "~/another")
			event("sph:save")
			intended = HOME .. "/another"
			at("move the draft to an unclaimed folder")
		end
	end
	assert(table.find(request.adjusted.deny, denied), "The reviewed row lost the Deny")
	if template == "dev" then
		assert(#request.adjusted.bundles == 1 and request.adjusted.bundles[1] == (if cut == 1 then "/oracle/b" else "/oracle/a"))
		if denied == "private" then assert(not request.adjusted.allow, "Deny left the Allow on the same list") end
	end
	at("approve the reviewed row")
	Setup.submit(s, intended_name)
	assert(finished and finished[1] == intended and finished[2] == intended_name)
end

local function edit(host, seed, trace)
	local Spheres, Edits = host.spheres, host.edits
	local cut = 1 + seed % 2
	table.insert(trace, "Edit spheres: change private to Deny, then another window edits " .. (if cut == 1 then "audit" else "private"))
	local editable = assert(J.decode(doc([[{"name":"child","allow":["private"]}]])))
	local changed = assert(Edits.apply(editable, { kind = "list", sphere = "child", list = "private", mode = "deny" }, HOME))
	local edited = Spheres.find(editable, "child")
	assert(J.get(edited, "deny").items[1] == "private" and not J.get(edited, "allow"))
	local competitor = if cut == 1 then { list = "audit", mode = "allow" } else { list = "private", mode = "off" }
	assert(Edits.apply(editable, { kind = "list", sphere = "child", list = competitor.list, mode = competitor.mode }, HOME))
	local competing = J.encode(editable)
	table.insert(trace, "Undo Edit spheres")
	local inverse, why = Edits.apply(editable, changed, HOME)
	if cut == 1 then
		assert(inverse, why)
		local wanted = J.get(Spheres.find(editable, "child"), "allow").items
		assert(#wanted == 2 and table.find(wanted, "private") and table.find(wanted, "audit"), "Undo lost a later Allow")
	else
		assert(not inverse and type(why) == "string" and #why > 0 and J.encode(editable) == competing, "Undo overwrote a later Off")
	end
end

local function retry(host, seed, trace)
	local Store, cut = host.store, 1 + seed % 2
	table.insert(trace, (if cut == 1 then "resolver timeout" else "incomplete resolver result") .. " → Refresh with identical bytes")
	Store.reset()
	local source = doc(parent .. [[,{"name":"child","projects_folder":"/oracle/child"}]],
		[[,"editors":{"simul":{"based_on":{"child":{"sphere":"dev"}}}}]])
	local effective = doc(parent .. [[,{"name":"child","projects_folder":"/oracle/child","deny":["local-block"]}]],
		[[,"editors":{"simul":{"based_on":{"child":{"sphere":"dev"}}}}]])
	local attempts = 0
	local io = { plugin_dir = "/plugin", now = function() return 0 end,
		getenv = function(key) return ({ HOME = HOME, XDG_CONFIG_HOME = HOME .. "/config" })[key] end,
		fs = { exists = function(path) return path == FILE end, read = function(path) assert(path == FILE); return source end },
		run = function(argv, options, reply)
			assert(argv[6] == "--resolve" and options.stdin == source)
			attempts += 1
			if attempts == 1 then
				reply(if cut == 1 then { status = 1, timed_out = true, stdout = "", stderr = "" }
					else { status = 0, stdout = '{"partial"', stderr = "" })
			else reply({ status = 0, stdout = effective, stderr = "" }) end
		end,
	}
	if host.name == "Simul" then
		Editor.use(io)
		local ctx = { ui = {}, settings = { actions = {} }, now = 0 }
		local draft = { filter = { text = "future", cursor = 6 } }
		Editor.begin(ctx.ui)
		Editor.state(ctx.ui).sel = "child"
		assert(Editor.on(ctx) and Editor.finish(ctx, draft) == "nudge" and Editor.resolve(ctx, draft).cwd == nil,
			"A failed resolver let the name step use a fallback folder")
		Store.forget()
		local resumed = Editor.resolve(ctx, draft)
		assert(attempts == 2 and resumed.sphere.name == "child" and resumed.cwd == "~/child/future", "Retry lost the selected folder")
	else
		assert(not Store.view(io, {}, HOME).writable)
		Store.forget()
		local resumed = Store.view(io, {}, HOME)
		assert(attempts == 2 and resumed.writable and resumed.reg.spheres[2].deny[1] == "local-block", "Retry did not supply the effective row")
	end
end

for _, host in hosts do
	local previous = getfenv(host.setup.adjust)
	setfenv(host.setup.adjust, setmetatable({ tern = { json = { encode = encode, decode = decode } } }, { __index = previous }))
	local passed = 0
	for i = 0, count - 1 do
		local seed = (start + i) % 4294967296
		local trace = {}
		local ok, why = pcall(function()
			if scope == "all" or scope == "setup" then run(host, seed, trace) end
			if scope == "all" or scope == "edit" then edit(host, seed, trace) end
			if scope == "all" or scope == "retry" then retry(host, seed, trace) end
		end)
		if ok then passed += 1 else T.check(host.name .. " seed=" .. seed .. " trace=" .. table.concat(trace, " → "), false, tostring(why)) end
	end
	setfenv(host.setup.adjust, previous)
	T.check(host.name .. " based-on oracle " .. passed .. "/" .. count, passed == count)
end
T.check("the seeds choose both templates", count < 8 or scope ~= "all" or (templates.dev and templates.other) == true)
T.done()
