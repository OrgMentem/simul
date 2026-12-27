--!strict
-- omp's own chords for the new-agent options, so the form's model and
-- thinking keys are the ones the user uses in omp's composer (0.64.0; user,
-- 2026-11-07: "the shortcuts should be same as omp for role/effort"), and
-- for the follow-up a card sends (window.luau `real_verbs.follow_up`).
-- The window reads the active omp profile's keybindings file (`keybindings.yml` or
-- `.json`) and stores the parsed chords in kv `omp_keys`; omp's defaults fill
-- what the file leaves out. Pure: plain `luau` runs tests/omp_keys.test.luau.

local OmpKeys = {}

export type Bindings = { model_next: { string }, model_prev: { string }, thinking: { string }, follow_up: { string } }

-- omp 18.17's defaults (`app.model.cycleForward`, `app.model.cycleBackward`,
-- `app.thinking.cycle`; omp 19.8.14's `app.message.followUp`).
OmpKeys.DEFAULTS = {
	model_next = { "ctrl+p" },
	model_prev = { "shift+ctrl+p" },
	thinking = { "shift+tab" },
	follow_up = { "ctrl+q", "ctrl+enter" },
} :: Bindings

local ACTIONS: { [string]: string } = {
	["app.model.cycleForward"] = "model_next",
	["app.model.cycleBackward"] = "model_prev",
	["app.thinking.cycle"] = "thinking",
	["app.message.followUp"] = "follow_up",
}

local function quote_end(value: string, first: number, quote: string): number?
	local i = first + 1
	while i <= #value do
		local c = string.sub(value, i, i)
		if quote == '"' and c == "\\" then
			i += 1
		elseif c == quote then
			if quote ~= "'" or string.sub(value, i + 1, i + 1) ~= "'" then return i end
			i += 1
		end
		i += 1
	end
	return nil
end

-- Find a separator outside quotes. A YAML comment starts at a separated #.
local function separator(value: string, first: number, delimiter: string?): number
	local last = ""
	local i = first
	while i <= #value do
		local c = string.sub(value, i, i)
		if (c == '"' or c == "'") and (last == "" or last == "[" or last == ",") then
			local close = quote_end(value, i, c)
			if close == nil then return #value + 1 end
			i = close
		elseif c == delimiter then
			return i
		elseif c == "#" and (i == first or string.find(string.sub(value, i - 1, i - 1), "%s") ~= nil) then
			return i
		end
		if string.find(c, "%s") == nil then last = c end
		i += 1
	end
	return i
end

local function trim(value: string): string
	return string.match(value, "^%s*(.-)%s*$") or ""
end

local function unquote(value: string): string?
	local first = string.sub(value, 1, 1)
	if first ~= "'" and first ~= '"' then return value end
	if quote_end(value, 1, first) ~= #value then return nil end
	return string.sub(value, 2, -2)
end

local function add_chord(out: { string }, value: string)
	local scalar = trim(value)
	local chord = unquote(scalar)
	if chord == nil or chord == "" or string.find(chord, "[%s%c\"'\\]") ~= nil then return end
	local lower = string.lower(chord)
	if scalar == chord and (string.match(chord, "^[%[{]") ~= nil or lower == "null" or lower == "~"
		or lower == "true" or lower == "false" or tonumber(chord) ~= nil) then return end
	table.insert(out, lower)
end

local function uncommented(value: string): string
	return trim(string.sub(value, 1, separator(value, 1) - 1))
end

local function flow_close(value: string, first: number): number?
	local stop = separator(value, first, "]")
	return if stop <= #value then stop else nil
end

type Add = ({ string }, string) -> ()

local function set_values(out: { [string]: { string } }, name: string, value: string, close: number?, add: Add)
	local found: { string } = {}
	if string.sub(value, 1, 1) == "[" then
		local last = if close ~= nil then close - 1 else #value
		local first = 2
		while first <= last do
			local stop = separator(value, first, ",")
			add(found, string.sub(value, first, math.min(stop - 1, last)))
			first = stop + 1
		end
	else
		add(found, value)
	end
	if #found > 0 then out[name] = found end
end

type Flow = { name: string, parts: { string } }

-- The two omp files share top-level YAML block and flow sequences. Only
-- keybindings accept a single chord and salvage chords from unfinished lists.
local function read_values(text: string, names: { [string]: string }, out: { [string]: { string } }, add: Add, lists_only: boolean)
	local function set_flow(flow: Flow)
		set_values(out, flow.name, table.concat(flow.parts, " "), nil, add)
	end
	local root_indent: number? = nil
	local json = string.find(text, "^%s*{") ~= nil
	local block: { name: string, list: { string }, item_indent: number? }? = nil
	local flow: Flow? = nil
	for line in string.gmatch(text, "[^\r\n]+") do
		-- Stop at the first colon before trimming. Otherwise a long run of
		-- spaces in an unrelated config value can make the match quadratic.
		local indent, key, value = string.match(line, "^( *)([^%s:#][^:]*):(.*)$")
		if key ~= nil then key = string.match(key, "^.*%S") end
		local action = if key ~= nil then unquote(key) else nil
		-- An unclosed array must not borrow the closing bracket of the next
		-- action. For YAML, require separation after the mapping colon.
		if flow ~= nil and indent ~= nil and #indent == root_indent and key ~= nil and action ~= nil and value ~= nil
			and (action ~= key or string.find(key, "%s#") == nil)
			and (json or value == "" or string.match(value, "^%s") ~= nil) then
			if not lists_only then set_flow(flow) end
			flow = nil
		end
		if flow ~= nil then
			local part = uncommented(line)
			local close = flow_close(part, 1)
			if close ~= nil then
				if close > 1 then table.insert(flow.parts, string.sub(part, 1, close - 1)) end
				set_flow(flow)
				flow = nil
			elseif part ~= "" then
				table.insert(flow.parts, part)
			end
			continue
		end
		if block ~= nil then
			if string.match(line, "^%s*$") ~= nil or string.match(line, "^%s*#") ~= nil then continue end
			local item_spaces, item = string.match(line, "^( *)%-%s+(.*)$")
			if item_spaces ~= nil and #item_spaces >= (root_indent :: number) and (block.item_indent == nil or #item_spaces == block.item_indent) then
				block.item_indent = #item_spaces
				add(block.list, uncommented(item :: string))
				if #block.list > 0 then out[block.name] = block.list end
				continue
			end
			block = nil
		end
		if indent == nil or key == nil or value == nil then continue end
		if root_indent == nil then root_indent = #indent end
		if #indent ~= root_indent then continue end
		local name = if action ~= nil then names[action] else nil
		if name ~= nil then
			value = uncommented(value)
			if json and string.sub(value, -1) == "," then value = trim(string.sub(value, 1, -2)) end
			if value == "" then
				block = { name = name, list = {} }
			elseif string.sub(value, 1, 1) == "[" then
				local close = flow_close(value, 2)
				if close ~= nil then
					set_values(out, name, value, close, add)
				else
					local parts: { string } = { value }
					flow = { name = name, parts = parts }
				end
			elseif not lists_only then
				set_values(out, name, value, nil, add)
			end
		end
	end
	if flow ~= nil and not lists_only then set_flow(flow) end
end

-- Unlike chords, extension names are case-sensitive.
function OmpKeys.list_has(text: string, name: string, wanted: string): boolean
	local found = false
	read_values(text, { [name] = name }, {}, function(_, item)
		if unquote(trim(item)) == wanted then found = true end
	end, true)
	return found
end

-- The file's chords override omp's defaults.
function OmpKeys.parse(text: string?): Bindings
	local out: Bindings = {
		model_next = OmpKeys.DEFAULTS.model_next,
		model_prev = OmpKeys.DEFAULTS.model_prev,
		thinking = OmpKeys.DEFAULTS.thinking,
		follow_up = OmpKeys.DEFAULTS.follow_up,
	}
	if type(text) == "string" then read_values(text, ACTIONS, out :: any, add_chord, false) end
	return out
end

-- Kv's stored record, or omp's defaults when it holds nothing usable.
function OmpKeys.read(record: any): Bindings
	if type(record) ~= "table" then
		return OmpKeys.DEFAULTS
	end
	local out: any = {}
	for name, default in OmpKeys.DEFAULTS :: any do
		local list = record[name]
		local ok = type(list) == "table" and #list > 0
		if ok then
			for _, chord in list do
				if type(chord) ~= "string" then ok = false end
			end
		end
		out[name] = if ok then list else default
	end
	return out
end

-- The bytes a terminal sends for `chord`, typed into omp's pane: `ctrl+` a
-- letter is its control byte, `alt+` a key is ESC and the key (or the
-- control byte), `shift+tab` the back-tab sequence (CSI Z: omp's thinking
-- chord, probed with omp 19.2.1 on 2026-11-27). Nil for a chord a plain
-- terminal cannot type (shift with ctrl, cmd, another named key). Probed in
-- a sandbox with omp 18.22.0: `\x10` cycled the role as Ctrl+P does
-- (2026-11-17).
function OmpKeys.bytes(chord: string): string?
	if chord == "shift+tab" then
		return "\27[Z"
	elseif chord == "tab" then
		return "\t"
	end
	local ctrl, alt, base = false, false, nil
	for part in string.gmatch(chord, "[^%+]+") do
		if part == "ctrl" then
			ctrl = true
		elseif part == "alt" or part == "option" then
			alt = true
		elseif base == nil and #part == 1 then
			base = part
		else
			return nil
		end
	end
	if base == nil or (not ctrl and not alt) then
		return nil
	end
	local key = base :: string
	if ctrl then
		if string.match(key, "^%a$") == nil then return nil end
		key = string.char(string.byte(string.lower(key)) - 96)
	end
	return if alt then "\27" .. key else key
end

-- The first of `chords` a terminal can type, and its bytes.
function OmpKeys.typeable(chords: { string }): (string?, string?)
	for _, chord in chords do
		local bytes = OmpKeys.bytes(chord)
		if bytes ~= nil then return chord, bytes end
	end
	return nil, nil
end

-- What macOS types for Option and a letter on the US layout: Tern hands such
-- a key to a plugin as that character without the Option flag (Tern 0.9.12),
-- so `alt+p` must also match `π`.
local OPTION_TEXT: { [string]: string } = {
	a = "å", b = "∫", c = "ç", d = "∂", f = "ƒ", g = "©", h = "˙", j = "∆", k = "˚", l = "¬", m = "µ",
	o = "ø", p = "π", q = "œ", r = "®", s = "ß", t = "†", v = "√", w = "∑", x = "≈", z = "Ω",
}

-- Whether a Tern key event is `chord` (`shift+ctrl+p`, `alt+p`, `shift+tab`).
function OmpKeys.matches(chord: string, key: any): boolean
	if type(key) ~= "table" then
		return false
	end
	local want = { ctrl = false, alt = false, shift = false, meta = false }
	local base: string? = nil
	for part in string.gmatch(chord, "[^%+]+") do
		if part == "ctrl" or part == "alt" or part == "shift" or part == "meta" then
			(want :: any)[part] = true
		elseif part == "cmd" or part == "super" then
			want.meta = true
		elseif part == "option" then
			want.alt = true
		else
			base = part
		end
	end
	if base == nil then
		return false
	end
	local name = if type(key.name) == "string" then string.lower(key.name) else ""
	local text = if type(key.text) == "string" then key.text else ""
	local same = (key.ctrl == true) == want.ctrl and (key.meta == true) == want.meta
	if same and (key.alt == true) == want.alt and (key.shift == true) == want.shift and (name == base or string.lower(text) == base) then
		return true
	end
	-- Option and a letter, delivered as the letter's Option character.
	return want.alt and not want.ctrl and not want.meta and key.ctrl ~= true and key.meta ~= true
		and OPTION_TEXT[base] ~= nil and (text == OPTION_TEXT[base] or name == OPTION_TEXT[base])
end

function OmpKeys.any(list: { string }, key: any): boolean
	for _, chord in list do
		if OmpKeys.matches(chord, key) then
			return true
		end
	end
	return false
end

-- The key caps of a chord in the plugin's style: `shift+ctrl+p` is `⌃ P`
-- (a shift+letter shows one uppercase cap), `shift+tab` is `⇧ ⇥`.
function OmpKeys.caps(chord: string): ({ string }, boolean)
	local mods: { [string]: boolean } = {}
	local base = ""
	for part in string.gmatch(chord, "[^%+]+") do
		if part == "ctrl" or part == "alt" or part == "shift" or part == "meta" or part == "cmd" or part == "option" or part == "super" then
			mods[part] = true
		else
			base = part
		end
	end
	local letter = #base == 1 and string.find(base, "%a") ~= nil
	local out: { string } = {}
	if mods.shift and not letter then table.insert(out, "⇧") end
	if mods.ctrl then table.insert(out, "⌃") end
	if mods.alt or mods.option then table.insert(out, "⌥") end
	if mods.meta or mods.cmd or mods.super then table.insert(out, "⌘") end
	local names: { [string]: string } = { tab = "⇥", enter = "⏎", space = "space", backspace = "⌫", escape = "esc" }
	local cap = names[base] or base
	if letter and mods.shift then
		cap = string.upper(cap)
	end
	table.insert(out, cap)
	return out, letter and mods.shift == true
end

return OmpKeys
