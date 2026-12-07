--!strict
local function button(label: string, mode: string): Node
	return tern.ui.button(label, { key = mode, title = "Probe: " .. label, actions = { click = "spheres-probe=" .. mode } })
end

local M = {}
function M.dock(roster: any, dock: Node?): Node
	local children = { tern.ui.row({
		button("Spheres", "over"), button("Layout", "layout"), button("Host", "host"),
		button("Window 2", "other"), button("Nil", "nil"), button("Named", "named"),
	}) }
	if roster.spheres_probe_notice then table.insert(children, tern.ui.text(roster.spheres_probe_notice)) end
	if dock then table.insert(children, dock) end
	return tern.ui.col(children)
end

function M.event(roster: any, ev: UiEvent, cx: BlockCx): boolean
	if ev.ev ~= "action" then return false end
	if ev.act == "spheres-probe" then
		local mode = tostring(ev.value)
		roster.spheres_probe_notice = nil
		cx:open("tern-simul://spheres-probe/" .. mode, { window = if mode == "other" then "2" else ev.window })
		return true
	elseif ev.act == "spheres-probe-notice" then
		roster.spheres_probe_notice = ev.value
		cx:render()
		return true
	end
	return false
end
return M
