--!strict
-- The layout file (dev/composable-projects-view.md, "Your values and
-- provider options": what a layer's sheet cannot set): `layout.json` in
-- `$XDG_CONFIG_HOME/simul` (else `~/.config/simul`), shared by every window
-- (docs/reference/layout-file.md). Today it holds one setting:
--
--   header_order   the order of the widgets beside a project's name, apart
--                  from the layers' order (which still orders the rows, the
--                  cards by layer and the chips)
--
-- The host reads the file every EVERY_S and hands its decoded JSON here
-- (Layout.take). A file that is not valid keeps the last good one; a file
-- that is gone puts the defaults back. The roster block runs in the host
-- process, so both share this module's one instance, as with lib/layers.luau.
-- Pure: no tern, no I/O.
local Layout = {}

-- Seconds between reads, and the most bytes the host reads.
Layout.EVERY_S = 30
Layout.MAX_BYTES = 64 * 1024
-- The most layer ids an order keeps (lib/layer_views.luau MAX_ORDER).
Layout.MAX_ORDER = 32

export type Settings = { header_order: { string }? }

local current: Settings = {}
local revision = 0

local function same(a: { string }?, b: { string }?): boolean
	if a == nil or b == nil then return a == b end
	if #a ~= #b then return false end
	for i, v in a do
		if b[i] ~= v then return false end
	end
	return true
end

-- An order: a list of layer ids (a-z, 0-9, _ and -, at most 32 characters),
-- each once, at most MAX_ORDER. Nil and why when it is not one.
local function order_of(v: any): ({ string }?, string?)
	if type(v) ~= "table" then
		return nil, "is not a list"
	end
	local out: { string } = {}
	for i, id in v do
		if type(i) ~= "number" then
			return nil, "is not a list"
		end
		if type(id) ~= "string" or #id > 32 or not string.match(id, "^[a-z0-9][a-z0-9_-]*$") then
			return nil, "has an entry that is not a layer id: " .. tostring(id)
		end
		if table.find(out, id) then
			return nil, "names " .. id .. " twice"
		end
		table.insert(out, id)
	end
	if #out > Layout.MAX_ORDER then
		return nil, "names more than " .. tostring(Layout.MAX_ORDER) .. " layers"
	end
	return out, nil
end

-- Checks a decoded file. Unknown fields are left alone (a later Simul may
-- read them). Nil and why when a known field is out of shape: the whole
-- file is refused, so a typo never half-applies.
function Layout.parse(raw: any): (Settings?, string?)
	-- A JSON list comes as a table too: one with entries is no object.
	if type(raw) ~= "table" or raw[1] ~= nil then
		return nil, "the file is not a JSON object"
	end
	local out: Settings = {}
	if raw.header_order ~= nil then
		local order, why = order_of(raw.header_order)
		if order == nil then
			return nil, "header_order " .. (why :: string)
		end
		out.header_order = if #order > 0 then order else nil
	end
	return out, nil
end

-- Takes a read of the file: `present` false when there is no file (the
-- defaults come back), else its decoded JSON (nil: not JSON). Returns nil,
-- or why the file was refused (the last good settings stay).
function Layout.take(present: boolean, raw: any): string?
	local settings: Settings = {}
	if present then
		local parsed, why = Layout.parse(raw)
		if parsed == nil then
			return why
		end
		settings = parsed
	end
	if not same(settings.header_order, current.header_order) then
		current = settings
		revision += 1
	end
	return nil
end

-- The header's order, or nil for the layers' order.
function Layout.header_order(): { string }?
	return current.header_order
end

-- Changes each time the settings do, so a roster knows to render again.
function Layout.rev(): number
	return revision
end

-- Forgets the settings (tests).
function Layout.reset()
	current = {}
	revision = 0
end

return Layout
