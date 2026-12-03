--!strict
-- omp's user agent folder (pi-utils/dirs.ts). An invalid profile has no
-- folder: a new omp would refuse to start with that name.
local OmpAgent = {}

type Env = (string) -> string?

-- ECMAScript String.trim's spaces outside ASCII.
local function trim_unicode(s: string): string
	local first: number? = nil
	local last = #s
	for pos, cp in utf8.codes(s) do
		if cp == 32 or (cp >= 9 and cp <= 13) or cp == 0xA0 or cp == 0x1680
			or (cp >= 0x2000 and cp <= 0x200A) or cp == 0x2028 or cp == 0x2029
			or cp == 0x202F or cp == 0x205F or cp == 0x3000 or cp == 0xFEFF then
			if first ~= nil and last == #s then last = pos - 1 end
		else
			first = first or pos
			last = #s
		end
	end
	return if first == nil then "" else string.sub(s, first, last)
end

-- Empty is the default profile. Nil means the name is not valid.
local function profile_name(raw: string): string?
	local name = string.match(raw, "^%s*(.-)%s*$") :: string
	if string.find(name, "[\128-\255]") then
		local ok, trimmed = pcall(trim_unicode, name)
		if not ok then return nil end
		name = trimmed
	end
	if name == "default" then return "" end
	if name == "" then return name end
	if #name > 64 or not string.match(name, "^[a-z0-9][a-z0-9._-]*$") or string.sub(name, -1) == "." then
		return nil
	end
	local base = string.match(name, "^[^.]+")
	if base == "con" or base == "prn" or base == "aux" or base == "nul"
		or (base ~= nil and (string.match(base, "^com%d$") or string.match(base, "^lpt%d$"))) then
		return nil
	end
	return name
end

-- Like path.join/path.resolve: do not follow a link or expand a literal ~.
local function normalize(path: string): string
	local parts = {}
	for part in string.gmatch(path, "[^/]+") do
		if part == ".." then
			table.remove(parts)
		elseif part ~= "." then
			table.insert(parts, part)
		end
	end
	return "/" .. table.concat(parts, "/")
end

local function absolute(path: string, cwd: string): string
	return normalize(if string.sub(path, 1, 1) == "/" then path else cwd .. "/" .. path)
end

function OmpAgent.dir(getenv: Env, home_override: string?): (string?, string?, string?, boolean?)
	local legacy = getenv("PI_PROFILE")
	local profile = profile_name(getenv("OMP_PROFILE") or legacy or "")
	if profile == nil then return nil, nil, nil, nil end
	local home = home_override or getenv("HOME") or ""
	local config = getenv("PI_CONFIG_DIR")
	config = if config == nil or config == "" then ".omp" else config
	local root = normalize(home .. "/" .. config)
	if root == "/" then root = "" end
	if profile ~= "" then return root .. "/profiles/" .. profile .. "/agent", profile, home, true end
	local default = root .. "/agent"
	local dir = getenv("PI_CODING_AGENT_DIR")
	if dir ~= nil and dir ~= "" then
		-- An explicit default must not inherit a parent's named agent folder.
		local inherited = if legacy ~= nil then profile_name(legacy) else nil
		if inherited == nil or inherited == "" or dir ~= root .. "/profiles/" .. inherited .. "/agent" then
			local resolved = absolute(dir, getenv("PWD") or home)
			return resolved, profile, home, resolved == default
		end
	end
	return default, profile, home, true
end

function OmpAgent.sessions(getenv: Env, exists: ((string) -> boolean)?, home_override: string?): string?
	local dir, profile, home, is_default = OmpAgent.dir(getenv, home_override)
	if dir == nil then return nil end
	local xdg = getenv("XDG_DATA_HOME")
	if is_default and exists ~= nil and xdg ~= nil and xdg ~= "" then
		local root = absolute(xdg .. "/omp", getenv("PWD") or home or "")
		if profile ~= nil and profile ~= "" then root ..= "/profiles/" .. profile end
		local ok, found = pcall(exists, root)
		if ok and found then return root .. "/sessions" end
	end
	return dir .. "/sessions"
end

return OmpAgent
