--!strict
require("./lib/inventory_window").install(tern)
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

tern.command({ id = "open", title = "Spheres: Projects", icon = "globe", run = function(cx) open(cx, nil) end })
tern.command({ id = "kit", title = "Spheres: Kit", icon = "box", run = function(cx) open(cx, "kit") end })
tern.command({ id = "edit", title = "Edit spheres", icon = "pen", run = function(cx) open(cx, "edit") end })

tern.route.link(function(link, cx)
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
