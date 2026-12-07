--!strict
local KIND = "spheres.page"
local OPEN = "tern-simul://spheres-probe/"
local BACK = "tern-spheres://return/"
local AGAIN = "tern-spheres://again/"
local DELAY = "tern-spheres://delay/"
local function install()
	local nonce = 0
	local pending: { [number]: { pane: number, token: string, tab: number? } } = {}
	local function roster(cx: WindowCx, pane: number): boolean
		local info = cx.session:pane(pane)
		return info ~= nil and info.block == "simul.roster"
	end
	local function notice(cx: WindowCx, pane: number, text: string)
		cx.session:event(pane, { ev = "action", act = "spheres-probe-notice", value = text })
	end
	local function finish(cx: WindowCx, token: string, source: number)
		local window, id = token:match("^([^/]*)/(%d+)/%d+$")
		local origin = tonumber(id)
		local request = if origin ~= nil then pending[origin] else nil
		if window ~= cx:window_key() or origin == nil or request == nil or request.token ~= token or request.pane ~= source then
			tern.log.warn("spheres probe stale return", token)
			return
		end
		pending[origin] = nil
		local tab = cx.session:tab_of(source)
		if (roster(cx, origin) or (tab ~= nil and tab == request.tab)) and cx.session:pane(source) ~= nil then
			cx.layout:close(source)
			cx.layout:focus(origin)
		end
	end
	tern.route.link(function(link: LinkRequest, cx: WindowCx): RouteDecision?
		local url: string = link.url
		local source: number = link.pane
		local again = url:sub(1, #AGAIN) == AGAIN
		if again or url:sub(1, #OPEN) == OPEN then
			local mode = if again then "over" else url:sub(#OPEN + 1, -1)
			local origin: number? = source
			if again then
				local token = url:sub(#AGAIN + 1, -1)
				local window, id = token:match("^([^/]*)/(%d+)/%d+$")
				origin = tonumber(id)
				local current = if origin ~= nil then pending[origin] else nil
				if window ~= cx:window_key() or current == nil or current.pane ~= source or current.token ~= token then
					return { handled = true }
				end
			end
			if mode == "other" then
				if cx:window_key() ~= "2" then return { handled = true } end
				origin = cx.session:focused() or origin
			end
			if origin == nil or not roster(cx, origin) then return { handled = true } end
			local ready = false
			for _, info in cx.session:block_types() do
				if info.kind == KIND then ready = true break end
			end
			if not ready then
				notice(cx, origin, "Spheres is not installed on this host.")
				return { handled = true }
			end
			local previous = pending[origin]
			local previous_pane = if previous ~= nil then previous.pane else nil
			if previous_pane ~= nil and cx.session:pane(previous_pane) ~= nil then
				cx.layout:close(previous_pane)
			end
			cx.layout:focus(origin)
			nonce += 1
			local token = cx:window_key() .. "/" .. tostring(origin) .. "/" .. tostring(nonce)
			local origin_tab = cx.session:tab_of(origin)
			if mode == "host" then return { block = KIND, args = { token }, how = "over" } end
			local pane = cx:new_block(if mode == "nil" then "spheres.absent" else KIND, { token }, if mode == "named" then "tab" else "over")
			if pane == nil then
				pending[origin] = nil
				notice(cx, origin, "Spheres could not open on this host.")
			else
				pending[origin] = { pane = pane, token = token, tab = origin_tab }
				if mode == "layout" then
					local swap = cx.layout:move(pane, origin, "swap")
					local float, float_err = cx.layout:float(pane, origin, nil, { size = { 1, 1 } })
					local dock, dock_err = cx.layout:dock(pane, origin)
					local park, park_err = cx.layout:park(origin)
					local split = cx.layout:split(origin, "right", { block = KIND, args = { token } })
					tern.log.warn("spheres probe layout", tern.json.encode({
						swap = swap, float = float, float_err = float_err, dock = dock, dock_err = dock_err,
						park = park, park_err = park_err, split = split,
						origin_tab = origin_tab, pane_tab = cx.session:tab_of(pane),
						split_tab = if split ~= nil then cx.session:tab_of(split) else nil,
					}))
					if split ~= nil then cx.layout:close(split) end
					cx.layout:focus(pane)
				elseif mode == "named" then
					local page_tab = cx.session:tab_of(pane)
					if page_tab ~= nil then cx.layout:name_tab(page_tab, "Arena · Spheres") end
				end
			end
			return { handled = true }
		end
		if url:sub(1, #DELAY) == DELAY then
			local token = url:sub(#DELAY + 1, -1)
			tern.timer(3000, function(later)
				if later ~= nil then finish(later, token, source) end
			end)
		elseif url:sub(1, #BACK) == BACK then
			finish(cx, url:sub(#BACK + 1, -1), source)
		else
			return nil
		end
		return { handled = true }
	end)
end
return install
