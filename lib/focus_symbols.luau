--!strict
-- The Mac's own Focus symbols as image blobs. Apple's outlines may not be
-- redistributed, so the public package has none: a white SVG per symbol,
-- NAME.svg, can lie in focus-symbols/ of the plugin's data folder. A package
-- that brings its own in assets/focus-symbols/ is the second source. The
-- roster turns the ones the focus file's looks name into blob ids
-- (BlockCx:blob), once each, and F.badge (lib/focus_ui.luau) draws them over
-- the tint; a symbol without an image shows a compass. Tern's CSS has no
-- mask-image, and inline SVGs would not fit the style budget, so blobs it is.
local C = require("./contracts")
local Sym = {}

Sym.DATA_DIR = "/focus-symbols/" -- in tern.plugin.data
Sym.PACKAGE_DIR = "/assets/focus-symbols/" -- in tern.plugin.dir
Sym.MIME = "image/svg+xml"
Sym.MAX_BYTES = 16384
-- A focus file names a handful of modes; this bounds what a broken one costs.
Sym.MAX = 64

local function read(symbol: string): string?
	for _, dir in { tern.plugin.data .. Sym.DATA_DIR, tern.plugin.dir .. Sym.PACKAGE_DIR } do
		local ok, bytes = pcall(tern.fs.read, dir .. symbol .. ".svg", Sym.MAX_BYTES)
		if ok and type(bytes) == "string" and string.sub(bytes, 1, 4) == "<svg" then return bytes end
	end
	return nil
end

-- `cache`: symbol -> blob id, or false when it has no file or did not read.
function Sym.ids(cache: { [string]: string | false }, cx: BlockCx, focus: C.Focus?): { [string]: string }
	local out: { [string]: string } = {}
	if focus == nil or focus.looks == nil then return out end
	for _, look in focus.looks do
		local symbol = look.symbol
		if symbol == nil or #symbol > 64 or not string.match(symbol, "^[%w%._]+$") then continue end
		local id = cache[symbol]
		if id == nil then
			local n = 0
			for _ in cache do n += 1 end
			if n >= Sym.MAX then continue end
			id = false
			local bytes = read(symbol)
			if bytes then
				local made, blob = pcall(function() return cx:blob(bytes, Sym.MIME) end)
				if made and type(blob) == "string" then id = blob end
			end
			cache[symbol] = id
		end
		if type(id) == "string" then out[symbol] = id end
	end
	return out
end

return Sym
