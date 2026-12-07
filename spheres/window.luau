--!strict
tern.command({
	id = "open",
	title = "Edit spheres",
	icon = "globe",
	run = function(cx)
		for _, pane in cx.session:panes() do
			if pane.block == "spheres.page" then cx.layout:focus(pane.pane); return end
		end
		if cx:new_block("spheres.page", nil, "tab") == nil then
			cx:toast("error", "Spheres could not open")
		end
	end,
})
