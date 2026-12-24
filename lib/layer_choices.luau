--!strict
-- The layer choices for the next Simul pane you open: the layers that are on,
-- each layer's facts, card shape and options (lib/layer_views.luau), the
-- layers' order, the pivot and the sorts.
--
-- A roster saves its own choices with its block (roster.luau `dump`), so a
-- reload keeps them. Tern drops that state when the pane closes. When one of
-- them changes, the roster therefore also writes them all to kv, and a pane
-- with no saved state starts as the pane where you last changed one, never as
-- a mix of two. Panes that are open side by side keep their own choices.
local C = require("./contracts")
local Kv = require("./kv")

local Choices = {}

-- The fields of roster.luau's `dump` that hold the choices, as its `restore`
-- reads them. A new layer choice that a roster saves belongs here too.
local FIELDS = { "layers", "layers_off", "layer_views", "layer_order", "layer_schema", "sort", "line_orders" }

-- What a new roster restores in place of a saved state; nil: no choice yet.
function Choices.last(api: any): any
	local ok, shared = pcall(api.kv.get, C.LAYER_CHOICES_KEY)
	return if ok then shared else nil
end

-- Whether the choices differ from what Simul shows by itself.
local function chosen(now: any): boolean
	if now.pivot == "layer" then return true end
	for _, value in now do
		if type(value) == "table" and next(value) ~= nil then return true end
	end
	return false
end

-- Runs with each save of `roster`; `saved` is its `dump`. Writes the choices
-- when one changed since its last save.
function Choices.share(api: any, roster: any, saved: any)
	local now: any = { pivot = roster.ui.pivot }
	for _, name in FIELDS do now[name] = saved[name] end
	-- As text: `layer_views` is the roster's live table, which a choice changes in place.
	local text = api.json.encode(now)
	if text == roster.layer_choices then return end
	if roster.layer_choices == nil then
		-- Its first save, right after init: the choices as the pane opened. A
		-- reload must not put them over a newer choice of another pane, so
		-- they go out only while kv holds none (choices from before 0.476.3).
		local ok, shared = pcall(api.kv.get, C.LAYER_CHOICES_KEY)
		if not ok or shared ~= nil or not chosen(now) then
			roster.layer_choices = text
			return
		end
	end
	-- A failed write goes again with the next save.
	if pcall(Kv.shared, api, C.LAYER_CHOICES_KEY, now) then roster.layer_choices = text end
end

return Choices
