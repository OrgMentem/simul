--!strict
-- omp's Markdown directives in the dialect Tern's `md` node draws. omp draws
-- `:::name Title` … `:::` blocks (callouts, folds, tabs, columns, cards,
-- steps, stats, trees) and tells its agents to write them; Tern's `md` has
-- no such syntax and showed the colon lines as text. The block parse follows
-- omp's `packages/tui/src/text/markdown/directives.ts` (omp 19.6.1): an
-- opening line indented at most three spaces, a closing line of colons only,
-- nested blocks counted by their colons, fences skipped.

local trim = require("./trim")

local Directives = {}

-- Blocks drawn inside one another. An opener past this depth stays text: each
-- level reads and quotes its whole body again.
local MAX_DEPTH = 8

-- omp's names and aliases. A name omp does not know stays text.
local NAMES: { [string]: string } = {
	note = "note", tip = "tip", important = "important", warning = "warning", caution = "caution",
	insight = "insight", details = "details", tabs = "tabs", tab = "tab", columns = "columns",
	column = "column", steps = "steps", stats = "stats", tree = "tree", cards = "cards", card = "card",
	info = "note", hint = "tip", warn = "warning", danger = "caution", error = "caution",
	fold = "details", timeline = "steps", metrics = "stats", grid = "cards",
}

-- A callout becomes one of Tern's five alert quotes (insight has none: tip's
-- accent), led by omp's label or the block's title in bold, since Tern's
-- alert draws only an icon.
local ALERTS: { [string]: { string } } = {
	note = { "NOTE", "Note" }, tip = { "TIP", "Tip" }, important = { "IMPORTANT", "Important" },
	warning = { "WARNING", "Warning" }, caution = { "CAUTION", "Caution" }, insight = { "TIP", "Insight" },
}

-- The fence a line opens: its character and length.
local function fence_open(line: string): (string?, number)
	local indent, run = string.match(line, "^( *)(```+)")
	if indent ~= nil and run ~= nil and #indent <= 3 then
		if string.find(line, "`", #indent + #run + 1, true) ~= nil then
			return nil, 0
		end
		return "`", #run
	end
	indent, run = string.match(line, "^( *)(~~~+)")
	if indent ~= nil and run ~= nil and #indent <= 3 then
		return "~", #run
	end
	return nil, 0
end

local function fence_closes(line: string, char: string, length: number): boolean
	local indent, run = string.match(line, "^( *)(" .. char .. "+)[ \t]*$")
	return indent ~= nil and run ~= nil and #indent <= 3 and #run >= length
end

-- An opening line's indent, colons, name (as written) and title text.
local function opening(line: string): (string?, number, string, string)
	local indent, colons, name, rest = string.match(line, "^( *)(:::+)[ \t]*(%a[%w%-]*)(.*)$")
	if indent == nil or colons == nil or name == nil or rest == nil or #indent > 3
		or (rest ~= "" and string.find(rest, "^[ \t%[]") == nil) then
		return nil, 0, "", ""
	end
	return indent, #colons, name, rest
end

-- The colons of a closing line.
local function closing(line: string): number?
	local indent, colons = string.match(line, "^( *)(:::+)[ \t]*$")
	return if indent ~= nil and colons ~= nil and #indent <= 3 then #colons else nil
end

-- The open block a closing line of `colons` closes: the innermost one of
-- that many colons, else the innermost one of fewer.
local function closes(stack: { number }, colons: number): number?
	for k = #stack, 1, -1 do
		if stack[k] == colons then
			return k
		end
	end
	for k = #stack, 1, -1 do
		if stack[k] < colons then
			return k
		end
	end
	return nil
end

-- The last body line of a block opened with `colons` whose body starts at
-- `from`, and the line after its closing line. An unclosed block (still
-- streaming) runs to `last`.
local function body_end(lines: { string }, from: number, last: number, colons: number): (number, number)
	local stack = { colons }
	local char: string?, length = nil, 0
	for i = from, last do
		local line = lines[i]
		if char ~= nil then
			if fence_closes(line, char, length) then
				char = nil
			end
		else
			local indent, first = string.match(line, "^( *)(%S)")
			if indent ~= nil and #indent <= 3 then
				if first == ":" then
					local close = closing(line)
					if close ~= nil then
						local k = closes(stack, close)
						if k == 1 then
							return i - 1, i + 1
						elseif k ~= nil then
							for drop = #stack, k, -1 do
								stack[drop] = nil
							end
						end
					else
						local open, nested = opening(line)
						if open ~= nil then
							table.insert(stack, nested)
						end
					end
				elseif first == "`" or first == "~" then
					char, length = fence_open(line)
				end
			end
		end
	end
	return last, last + 1
end

-- A blank line before a block, so it never continues the paragraph above.
local function apart(out: { string })
	if #out > 0 and string.find(out[#out], "%S") ~= nil then
		table.insert(out, "")
	end
end

local convert: (lines: { string }, from: number, last: number, out: { string }, depth: number) -> ()

local function block(name: string, indent: string, title: string, body: { string }, out: { string })
	apart(out)
	local alert = ALERTS[name]
	if alert ~= nil then
		table.insert(out, indent .. "> [!" .. alert[1] .. "]")
		table.insert(out, indent .. "> **" .. (if title ~= "" then title else alert[2]) .. "**")
		for _, line in body do
			local text = if string.sub(line, 1, #indent) == indent then string.sub(line, #indent + 1) else line
			table.insert(out, indent .. (if text == "" then ">" else "> " .. text))
		end
	else
		-- A fold stays open: Tern 0.9.54 draws a `<details>` fold but still
		-- shows the Markdown inside it while it is shut.
		if name == "details" and title == "" then
			title = "Details"
		end
		if title ~= "" then
			table.insert(out, indent .. "**" .. title .. "**")
			table.insert(out, "")
		end
		table.move(body, 1, #body, #out + 1, out)
	end
	-- A quote would take the next line as its own.
	table.insert(out, "")
end

convert = function(lines: { string }, from: number, last: number, out: { string }, depth: number)
	local i = from
	local char: string?, length = nil, 0
	while i <= last do
		local line = lines[i]
		if char ~= nil then
			if fence_closes(line, char, length) then
				char = nil
			end
		else
			local indent, colons, word, rest = opening(line)
			local name = if indent ~= nil then NAMES[string.lower(word)] else nil
			if indent ~= nil and name ~= nil and depth < MAX_DEPTH then
				local stop, after = body_end(lines, i + 1, last, colons)
				local body: { string } = {}
				convert(lines, i + 1, stop, body, depth + 1)
				local title = trim(rest)
				local inner = if string.find(title, "^%[") ~= nil and string.find(title, "%]$") ~= nil then trim(string.sub(title, 2, -2)) else nil
				block(name, indent, inner or title, body, out)
				i = after
				continue
			end
			char, length = fence_open(line)
		end
		table.insert(out, line)
		i += 1
	end
end

-- `text` with each omp directive drawn as Tern's Markdown: a callout as an
-- alert quote, every other block as its bold title and its body. Text with
-- no `:::` is returned as is.
function Directives.tern(text: string): string
	if string.find(text, ":::", 1, true) == nil then
		return text
	end
	local lines: { string } = {}
	for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
		table.insert(lines, line)
	end
	local out: { string } = {}
	convert(lines, 1, #lines, out, 0)
	return table.concat(out, "\n")
end

return Directives
