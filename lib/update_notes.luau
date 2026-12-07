--!strict
local Notes = {}

local function version(text: string): { number }?
	local a, b, c = text:match("^(%d+)%.(%d+)%.(%d+)$")
	if a == nil then return nil end
	return { tonumber(a) :: number, tonumber(b) :: number, tonumber(c) :: number }
end

local function newer(a: { number }, b: { number }): boolean
	for i = 1, 3 do
		if a[i] ~= b[i] then return a[i] > b[i] end
	end
	return false
end

local function headline(bullet: string): string
	local bold = bullet:match("^%*%*(.-)%*%*")
	if bold and bold ~= "" then return bold end
	local sentence = bullet:match("^(.-[.!?])%s") or bullet
	if #sentence > 90 then
		local cutoff = if utf8.len(sentence) then utf8.offset(sentence, 91) else 91
		if cutoff then sentence = sentence:sub(1, cutoff - 1) end
	end
	return (sentence:gsub("%s+$", ""))
end

function Notes.summary(text: string, current: string, latest: string, max: number?): { string }
	local out: { string } = {}
	local oldest, newest = version(current), version(latest)
	local limit = math.floor(max or 3)
	if not oldest or not newest or not newer(newest, oldest) or not (limit >= 1) then return out end

	local versions: { { number } } = {}
	local active: { number }? = nil
	for line in text:gmatch("[^\r\n]+") do
		if line:match("^##?%s") then
			local tag = line:match("^## Changes in (%S+)%s*$")
			local release = if tag then version(tag) else nil
			active = if release and newer(release, oldest) and not newer(release, newest) then release else nil
		elseif active and (#out < limit or newer(active, versions[#out])) then
			local bullet = line:match("^%-[ \t]+(%S.*)$")
			if bullet then
				-- Keep only the newest bullets, in changelog order within a version.
				local i = #out + 1
				while i > 1 and newer(active, versions[i - 1]) do i -= 1 end
				if #out == limit then
					table.remove(out)
					table.remove(versions)
				end
				table.insert(out, i, headline(bullet))
				table.insert(versions, i, active)
			end
		end
	end
	return out
end

return Notes
