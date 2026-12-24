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
	T.done()
end

return Cases
