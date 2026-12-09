--!nonstrict
local H = require("./focus_runtime")
local Fake = require("./fake_ui")
local J = require("../../lib/ojson")
local Cases = {}

local function plain(node)
	if J.is_obj(node) then
		local out = {}
		for _, key in node.keys do out[key] = plain(J.get(node, key)) end
		return out
	elseif J.is_arr(node) then
		local out = {}
		for i, value in node.items do out[i] = plain(value) end
		return out
	elseif J.is_num(node) then return J.number(node)
	elseif node == J.NULL then return nil end
	return node
end

local function ordered(value)
	if type(value) == "number" then return J.num(value) end
	if type(value) ~= "table" then return value end
	if #value > 0 then
		local out = {}
		for i, item in value do out[i] = ordered(item) end
		return J.arr(out)
	end
	local out, keys = J.obj(), {}
	for key in value do table.insert(keys, key) end
	table.sort(keys)
	for _, key in keys do J.set(out, key, ordered(value[key])) end
	return out
end

local function encode(value) return J.encode(ordered(value)) end
local function decode(text) return plain(assert(J.decode(text))) end

function Cases.run(flavor, input)
	input = decode(input)
	local api = H.tern
	api.plugin.id = flavor
	api.getenv = function(key)
		return ({ HOME = input.home, XDG_CONFIG_HOME = input.home .. "/config" })[key]
	end
	api.json.encode, api.json.decode = encode, decode
	H.time = function() return math.floor(H.clock / 1000) end
	H.files[input.policy] = input.before
	H.values.spheres_tour_seen_v1 = 1
	local awaiting, index, outside = nil, 0, false
	api.process.run = function(argv, opts, done)
		if not done then return end
		local kind = argv[2]
		if kind == "plugin" then
			done({ status = 0, stdout = encode({ plugins = { { id = "spheres", status = "ready", host = true,
				blocks = { { id = string.sub(require("../../lib/spheres_view_kind"), #"spheres." + 1) } } } } }) })
			return
		elseif argv[3] == "--folders" or argv[3] == "--markers" then
			done({ status = 0, stdout = opts.stdin or "" }); return
		end
		for at, arg in argv do
			if arg:match("/bin/simul$") and argv[at + 1] == "kit" or arg:match("/src/kit/read%-cli%.ts$") then
				local from = at + (if argv[at + 1] == "kit" then 2 else 1)
				local ask = { args = table.move(argv, from, #argv, 1, {}), stdin = opts.stdin, outside = outside }
				index += 1
				local reply = input.replies[index]
				if reply then
					assert(encode(reply.ask) == encode(ask), "Host replay sent a different command")
					done(reply.result)
				else
					assert(not awaiting, "More than one Kit command is pending")
					awaiting = ask
				end
				return
			end
		end
		-- The test isolates the setup commands. Supply a host identity and an
		-- idle move controller; no project setup response comes from this fixture.
		if argv[3] and argv[3]:find("PPID", 1, true) then done({ status = 0, stdout = "PPID=100\buildbox tern daemon" })
		else done({ status = 0, stdout = "{}", stderr = "" }) end
	end
	local function wait_for_cli()
		if not awaiting then return false end
		print(encode({ request = awaiting }))
		return true
	end
	local function inventory(_, _, _, _)
		return {}, {}, { gaps = {}, history = {}, host = "test" }
	end
	local box, open, choose, next_step, setup, layer, dispatch
	if flavor == "simul" then
		require("../../lib/inventory_host").read = inventory
		local R = require("../../roster")
		local Route = require("../../lib/route")
		local Text = require("../../lib/textedit")
		local Editor = require("../../lib/spheres_editor")
		box = R.init(H.cx, nil)
		local list = table.clone(require("../samples/model").list)
		list.agents, list.places, list.focus = {}, {}, nil
		R.adopt(box, list, H.time())
		H.cx.render = function() end
		local function act(name, value)
			H.block.event(box, { ev = "action", act = name, value = value }, H.cx)
		end
		dispatch = function(ev) H.block.event(box, ev, H.cx) end
		open = function()
			act("sheet-new")
			act("new-project")
			Text.set(Route.extra(box.ui.sheet).filter, "future")
			act("bx-add")
		end
		choose = function() act("bx-folder", input.folder) end
		next_step = function() act("new-next") end
		setup = function() return Editor.setup(box.ui) end
		layer = function() return H.block.view(box, H.cx).main end
	else
		require("../../spheres/lib/inventory_host").read = inventory
		require("../../spheres/host")
		for _, ms in { 100, 200 } do
			for i, timer in H.timers do
				if timer.ms == ms then table.remove(H.timers, i); timer.fn(); break end
			end
			H.clock += 5000
		end
		box = H.block.init(H.cx, { "projects" }, nil)
		dispatch = function(ev) H.block.event(box, ev, H.cx) end
		open = function() H.block.event(box, { ev = "action", act = "sph:setup" }, H.cx) end
		choose = function()
			H.block.event(box, { ev = "edit", id = "layer.scrim.sheet.body.field", from = 0, to = 0,
				text = input.folder, cursor = #input.folder }, H.cx)
			H.block.event(box, { ev = "action", act = "bx-next" }, H.cx)
		end
		next_step = function() assert(H.block.key(box, { name = "enter" }, H.cx)) end
		setup = function() return box.setup end
		layer = function() return H.block.view(box, H.cx).layer end
	end
	open()
	assert(setup(), flavor .. " did not open project setup")
	choose()
	if wait_for_cli() then return end
	local reviewed = setup().plan
	assert(reviewed and reviewed.proposal.link.sphere == "a", "The live CLI did not propose a linked draft: " .. tostring(setup().error))
	assert(not setup().adjusted)
	outside = true
	-- A different-name claim first reaches Kit. The same-name race also
	-- refreshes the other window's registry before the user opens Adjust.
	if input.outsideEdit ~= "claim" then H.files[input.policy] = input.after end
	H.clock += 5000
	next_step()
	if wait_for_cli() then return end
	local s = assert(setup(), "The host completed without a new approval")
	if input.outsideEdit ~= "delete" then
		local owner = if input.outsideEdit == "same" then reviewed.proposal.sphere.name else "rival"
		assert(not s.plan and s.folder_conflict and s.error == "Folder belongs to " .. owner, "The claimed folder did not block Create: " .. tostring(s.error))
		dispatch({ ev = "action", act = "bx-adjust" })
		assert(s.editor, "Adjust did not open after another window claimed the folder and name")
		if input.outsideEdit == "same" then
			assert(s.editor.sheet.name ~= owner, "Adjust took the other window's sphere name")
		else
			assert(s.editor.sheet.name == reviewed.proposal.sphere.name, "Adjust did not open the reviewed row")
		end
		assert(s.folder_conflict, "Adjust hid the conflict before the folder changed")
		H.files[input.policy] = input.after
		local prior_bundle
		if input.outsideEdit == "same" then
			local bundles = s.editor.sheet.bundles
			prior_bundle = assert(bundles[#bundles], "The free draft lost the template's bundles")
			dispatch({ ev = "action", act = "sph:bundle", value = tostring(#bundles) })
		end
		local moved = "~/unclaimed"
		dispatch({ ev = "edit", id = "layer.scrim.sheet.body.inner.folder", from = 0,
			to = #s.editor.sheet.folder.text, text = moved, cursor = #moved })
		dispatch({ ev = "action", act = "sph:save" })
		if wait_for_cli() then return end
		assert(not s.folder_conflict and s.plan and s.plan.id ~= reviewed.id, "Moving the draft did not offer a fresh review")
		assert(s.plan.proposal.link.sphere == "a", "Moving the draft lost the chosen template")
		if input.outsideEdit == "same" then
			assert(s.plan.proposal.sphere.name ~= owner, "The fresh review would replace the other window's sphere")
			assert(not table.find(s.plan.proposal.sphere.bundles or {}, prior_bundle), "The moved draft lost its bundle exception")
		end
		print(encode({ done = true }))
		return
	end
	local text = Fake.text(layer())
	if s.plan and s.plan.id == reviewed.id then
		-- Prove what the still-visible Create action does, not just its label.
		next_step()
		if wait_for_cli() then return end
		error("The host retried the obsolete approved ID after the template deletion: " .. tostring(s.error))
	end
	assert(not (s.plan and s.plan.proposal.link and s.plan.proposal.link.sphere == "a"), "The new review still uses the missing template")
	assert(not text:find("Like a:", 1, true), "The template choice still names the deleted template")
	print(encode({ done = true }))
end

return Cases
