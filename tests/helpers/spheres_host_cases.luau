--!nonstrict
local H = require("./focus_runtime")
local T = require("./check")
local Cases = {}

function Cases.run()
	H.files["/test/.config/simul/spheres.json"] = '{"version":2,"owner":"tools","spheres":[{"name":"a"},{"name":"b"}],"lists":{}}'
	H.values.spheres_tour_seen_v1 = 1
	require("../../spheres/host")
	local Mode = require("../../spheres/lib/spheres_mode")
	local function open(scope)
		local box = H.block.init(H.cx, { "projects" }, { scope = scope })
		H.block.view(box, H.cx)
		return box
	end
	local first, second = open({ a = true }), open({ a = true, b = true })
	Mode.get(first.ui).renamed("a", "work")
	local one, two = H.block.save(first).scope, H.block.save(second).scope
	T.check("A renamed sphere stays chosen in every page", one.work and not one.a and two.work and two.b and not two.a)

	T.check("A saved empty choice shows all spheres", H.block.save(open({})).scope == nil)

	local box = open(nil)
	local function choose()
		H.block.event(box, { ev = "action", act = "sph:scope-choice", value = "b" }, H.cx)
	end
	choose()
	T.check("A sphere can be chosen", H.block.save(box).scope.b)
	choose()
	T.check("Turning off the last chosen sphere shows all of them", H.block.save(box).scope == nil)
	do
		local editor = H.block.init(H.cx, { "edit" }, {})
		local st = Mode.get(editor.ui)
		H.block.view(editor, H.cx)
		H.block.event(editor, { ev = "action", act = "sph:edit", value = "a" }, H.cx)
		local id = "layer.scrim.sheet.body.inner.field"
		H.block.event(editor, { ev = "focus", id = id }, H.cx)
		H.block.event(editor, { ev = "edit", id = id, from = 0, to = 1, text = "new", cursor = 3 }, H.cx)
		-- Tern routes the chord to either a native undo event or the key handler.
		local function undo()
			if table.find(H.block.features, "undo") then
				H.block.event(editor, { ev = "undo", id = id }, H.cx)
			else H.block.key(editor, { name = "z", meta = true }, H.cx) end
		end
		T.check("The name field holds the replacement", st.sheet.field.text == "new")
		undo()
		T.check("Command-Z restores the name without renaming the sphere", st.sheet.field.text == "a" and not st.busy and #st.undo == 0)
		H.block.key(editor, { name = "z", meta = true, shift = true }, H.cx)
		T.check("Shift-Command-Z restores the replacement", st.sheet.field.text == "new")
		undo()
		H.block.key(editor, { name = "escape" }, H.cx)
		T.check("Command-Z on the board remains unhandled", not st.sheet and not H.block.key(editor, { name = "z", meta = true }, H.cx))
		H.block.unmount(editor, H.cx)
	end
	do
		local scans, run = 0, H.tern.process.run
		H.tern.process.run = function(argv, opts, cb)
			if table.find(argv, "scan") then scans += 1 end
			return run(argv, opts, cb)
		end
		local function fire()
			local due = H.timers
			H.timers = {}
			for _, timer in due do timer.fn() end
		end
		local kit = H.block.init(H.cx, { "kit" }, {})
		H.block.view(kit, H.cx)
		scans = 0
		fire()
		T.check("An open Kit page scans on its timer", scans > 0)
		require("../../spheres/lib/kit_state").get(kit.ui).selected = "open-item"
		H.block.unmount(kit, H.cx)
		T.check("A save after the page closed keeps the open item", H.block.save(kit).kit.item == "open-item")
		fire()
		scans = 0
		fire()
		fire()
		T.check("A closed Kit page stops scanning", scans == 0)
		H.tern.process.run = run
	end
	do
		local Suggest = require("../../spheres/lib/sphere_suggest")
		local list = Suggest.list
		Suggest.list = function(_, _, _, dismissed)
			return if dismissed.one then {} else { { id = "one", add = { kind = "remote", value = "host/org/*" }, keys = {} } }
		end
		local other = H.block.init(H.cx, { "edit" }, {})
		local function offered()
			H.block.view(other, H.cx)
			return #Mode.get(other.ui).snap.suggestions
		end
		T.check("Edit spheres offers a suggestion", offered() == 1)
		Suggest.dismiss("one", true)
		T.check("A suggestion dismissed in another page goes", offered() == 0)
		Suggest.dismiss("one", false)
		T.check("A suggestion restored in another page returns", offered() == 1)
		Suggest.list = list
	end
	T.done()
end

return Cases
