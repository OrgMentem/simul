--!strict
-- Fenced Markdown shared by ask marks and the native code heads.
local Fence = {}

function Fence.quote_end(line: string, at: number): number?
	local _, stop = string.find(line, "^[ \t]*>[ \t]?", at)
	return stop
end

-- A container is a quote (0) or the width of a list marker and its padding.
-- Return the delimiter and the position just after it (the language, if any).
function Fence.open(line: string): (string?, { number }?, number?)
	if not string.find(line, "```", 1, true) and not string.find(line, "~~~", 1, true) then
		return nil, nil, nil
	end
	local at, containers = 1, nil :: { number }?
	while true do
		local stop = Fence.quote_end(line, at)
		local lead = if stop then nil else string.match(line, "^([ \t]*[%-%*+][ \t]+)", at)
			or string.match(line, "^([ \t]*%d+[%.%)][ \t]+)", at)
		if not stop and not lead then break end
		containers = containers or {}
		local width = if lead then #lead else 0
		table.insert(containers, width)
		at = if stop then stop + 1 else at + width
	end
	local _, last, run = string.find(line, "^[ \t]*(```+)", at)
	if last then
		if string.find(line, "`", last + 1, true) then return nil, nil, nil end
	else
		_, last, run = string.find(line, "^[ \t]*(~~~+)", at)
	end
	-- An indented code sample can contain literal fences. Track it for
	-- grouping, but do not offer to relabel its contents.
	local info = if last and string.find(line, "^ ? ? ?[`~]", at) then last + 1 else nil
	return run, containers, info
end

-- Content starts after the opening line's quote/list markers. A line that
-- leaves a container ends an unclosed fence and may itself start a block.
function Fence.body(line: string, containers: { number }?): number?
	local at = 1
	if containers then
		for _, width in containers do
			if width == 0 then
				local stop = Fence.quote_end(line, at)
				if not stop then return nil end
				at = stop + 1
			else
				local content = string.match(line, "^[ \t]*()", at) :: number
				if content <= #line and content - at < width then return nil end
				at = math.min(at + width, content)
			end
		end
	end
	return at
end

function Fence.closes(line: string, at: number, run: string, loose_indent: boolean?): boolean
	if not string.find(line, run, at, true) then return false end
	local indent = if loose_indent then "^[ \t]*" else "^ ? ? ?"
	return string.find(line, indent .. run .. string.sub(run, 1, 1) .. "*[ \t\r]*$", at) ~= nil
end

return Fence
