--!strict
-- Apple's own Focus symbols as image blobs (user, 2026-11-25: "i want to
-- use Apple icons ... sleep should be the apple bed icon, not a power
-- button"). tools/focus-symbols/build writes one white SVG per symbol a
-- Focus can wear into assets/focus-symbols/; the roster turns the ones the
-- focus file's looks name into blob ids (BlockCx:blob), once each, and
-- F.badge (lib/focus_ui.luau) draws them over the tint. Tern's CSS has no
-- mask-image, and inline SVGs would not fit the style budget, so blobs it is.
local C = require("./contracts")
local Sym = {}

Sym.DIR = "assets/focus-symbols/"
Sym.MIME = "image/svg+xml"
Sym.MAX_BYTES = 16384
-- A focus file names a handful of modes; this bounds what a broken one costs.
Sym.MAX = 64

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
			local ok, bytes = pcall(tern.fs.read, tern.plugin.dir .. "/" .. Sym.DIR .. symbol .. ".svg", Sym.MAX_BYTES)
			if ok and type(bytes) == "string" and string.sub(bytes, 1, 4) == "<svg" then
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
