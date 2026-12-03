--!strict
-- omp's own chords for the new-agent options, so the form's model and
-- thinking keys are the ones the user uses in omp's composer (0.64.0; user,
-- 2026-11-07: "the shortcuts should be same as omp for role/effort").
-- The window reads the active omp profile's keybindings file (`keybindings.yml` or
-- `.json`) and stores the parsed chords in kv `omp_keys`; omp's defaults fill
-- what the file leaves out. Pure: plain `luau` runs tests/omp_keys.test.luau.

local OmpKeys = {}

export type Bindings = { model_next: { string }, model_prev: { string }, thinking: { string } }

-- omp 18.17's defaults (`app.model.cycleForward`, `app.model.cycleBackward`,
-- `app.thinking.cycle`).
OmpKeys.DEFAULTS = {
	model_next = { "ctrl+p" },
	model_prev = { "shift+ctrl+p" },
	thinking = { "shift+tab" },
} :: Bindings

local ACTIONS: { [string]: string } = {
	["app.model.cycleForward"] = "model_next",
	["app.model.cycleBackward"] = "model_prev",
	["app.thinking.cycle"] = "thinking",
}

-- The chords of one value: `ctrl+p`, `"ctrl+p"` or `["ctrl+p", "alt+p"]`.
local function chords(value: string): { string }
	local out: { string } = {}
	for chord in string.gmatch(value, "[%w%+%-]+") do
		if string.find(chord, "%a") ~= nil then
			table.insert(out, string.lower(chord))
		end
	end
	return out
end

-- A value without its YAML comment: a `#` at its start or after a space,
-- outside quotes, and the rest of the line. A quote opens only where a
-- scalar starts (the value's start, after `[` or `,`), so the `'` of
-- `alt+'` opens none.
local function uncommented(value: string): string
	local quote: string? = nil
	local last = "" -- the last character outside quotes that is not a space
	for i = 1, #value do
		local c = string.sub(value, i, i)
		if quote ~= nil then
			if c == quote then quote = nil end
		elseif (c == '"' or c == "'") and (last == "" or last == "[" or last == ",") then
			quote = c
		elseif c == "#" and (i == 1 or string.find(string.sub(value, i - 1, i - 1), "%s") ~= nil) then
			return string.sub(value, 1, i - 1)
		end
		if quote == nil and string.find(c, "%s") == nil then last = c end
	end
	return value
end

-- The bindings of a keybindings file's text (YAML lines `action: chord` or
-- `action: [a, b]`, or the JSON object omp also reads), over omp's defaults.
function OmpKeys.parse(text: string?): Bindings
	local out: Bindings = {
		model_next = OmpKeys.DEFAULTS.model_next,
		model_prev = OmpKeys.DEFAULTS.model_prev,
		thinking = OmpKeys.DEFAULTS.thinking,
	}
	if type(text) ~= "string" then
		return out
	end
	for line in string.gmatch(text, "[^\r\n]+") do
		local action, value = string.match(line, "^%s*\"?([%w%.]+)\"?%s*:%s*(.-)%s*,?%s*$")
		local name = if action ~= nil then ACTIONS[action] else nil
		if name ~= nil and value ~= nil then
			local found = chords(uncommented(value))
			if #found > 0 then
				(out :: any)[name] = found
			end
		end
	end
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
