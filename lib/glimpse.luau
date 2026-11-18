--!strict
-- File previews cross from the host block to its window through a link.
local Glimpse = {}

function Glimpse.url(path: string): string
	return "tern-simul://glimpse/" .. (string.gsub(path, "[^%w%-_%.~]", function(c)
		return string.format("%%%02X", string.byte(c))
	end))
end

function Glimpse.open(link: any, cx: any): boolean
	local path = string.match(link.url, "^tern%-simul://glimpse/(.+)$")
	if path == nil then return false end
	path = string.gsub(path, "%%(%x%x)", function(hex) return string.char(tonumber(hex, 16) :: number) end)
	local ok, err = pcall(function() cx:open(path, "glimpse") end)
	if not ok then cx:toast("error", "Simul cannot preview file", tostring(err)) end
	return true
end

return Glimpse
