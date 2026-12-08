--!strict
local Launch = {}

-- The block runs on the machine that owns this projects folder.
function Launch.available(folder: string, exists: (string) -> boolean, fenced: (string) -> boolean): boolean
	return folder:sub(1, 1) == "/" and not folder:find("%c") and exists(folder .. "/.") and not fenced(folder)
end

-- The window can own a different filesystem. Route by the originating pane,
-- not the current host or a host supplied in the URL.
function Launch.open(link: any, cx: any, encoded: string): boolean
	local folder = encoded:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16) :: number) end)
	local pane = cx.session:pane(link.pane)
	if not pane or (pane.block ~= "spheres.page" and pane.block ~= require("./lib/spheres_view_kind"))
		or folder:sub(1, 1) ~= "/" or folder:find("%c") then return false end
	local owner: number? = nil
	for _, host in cx.hosts:list() do
		if table.find(host.panes, link.pane) then
			if owner ~= nil or host.state ~= "connected" then return false end
			owner = host.id
		end
	end
	if owner == nil then return false end
	local opened = pcall(function() cx.hosts:terminal(owner, { cwd = folder, command = "omp" }) end)
	return opened
end

return Launch
