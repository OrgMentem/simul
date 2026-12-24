--!strict
local require = require("./lib/once")(function(path: string): any return (require(path)) end)
require("./lib/inventory_window").install(tern)
require("./lib/folder_move_window").install()
local function open(cx: any, page: string?)
	for _, pane in cx.session:panes() do
		if pane.block == "spheres.page" then
			cx.layout:focus(pane.pane)
			if page then cx.session:event(pane.pane, { ev = "action", act = "sph:page", value = page }) end
			return
		end
	end
	if cx:new_block("spheres.page", if page then { page } else nil, "tab") == nil then
		cx:toast("error", "Spheres could not open")
	end
end

tern.command({
	id = "open",
	title = "Spheres: Projects",
	description = "Browse projects by sphere or return to the open Spheres tab.",
	icon = "globe",
	run = function(cx) open(cx, nil) end,
})
tern.command({
	id = "kit",
	title = "Spheres: Kit",
	description = "Choose which skills, rules and tools new omp sessions can use.",
	icon = "box",
	run = function(cx) open(cx, "kit") end,
})
tern.command({
	id = "edit",
	title = "Edit spheres",
	description = "Create spheres and choose which projects belong to each one.",
	icon = "pen",
	run = function(cx) open(cx, "edit") end,
})

tern.route.link(function(link, cx)
	if link.url:sub(1, #"tern-spheres-move-shell://") == "tern-spheres-move-shell://" then
		return require("./lib/v_move").shell_route(link, cx)
	end
	local id = tonumber(string.match(link.url, "^tern%-spheres%-pane://(%d+)$"))
	if not id then return nil end
	local pane = cx.session:pane(id)
	if pane and pane.exited == nil and (pane.kind == "agent" or pane.kind == "terminal") then
		cx.layout:focus(id)
	else
		cx:toast("error", "This pane is not open in this Tern window")
	end
	return { handled = true }
end)
