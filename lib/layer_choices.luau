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
--
-- A write that failed goes again with the next save of any roster, but not
-- over a newer choice: one of this VM takes its place in `owed`, and one of
-- Tern's other copy of the blocks (roster.luau `sync_acks`) shows by its stamp
-- in kv. One that the other copy makes while this VM cannot read kv, after a
-- choice here, stays unseen.
local C = require("./contracts")
local Kv = require("./kv")

local Choices = {}

-- The fields of roster.luau's `dump` that hold the choices, as its `restore`
-- reads them. A new layer choice that a roster saves belongs here too.
local FIELDS = { "layers", "layers_off", "layer_views", "layer_order", "layer_schema", "sort", "line_orders" }

-- The choices still to write, the newest of this VM. `opening`: those a pane
-- opened with, which go out only while kv holds none. `tried`: a write of
-- them began; kv held the stamp `before` until then.
type Owed = { value: any, opening: boolean, tried: boolean, before: any }
local owed: Owed? = nil

local function send(api: any, write: Owed)
	-- No read, no write: kv.set reads the same file first.
	local ok, now = pcall(api.kv.get, if write.opening then C.LAYER_CHOICES_KEY else Kv.stamp_key(C.LAYER_CHOICES_KEY))
	if not ok then return end
	local stale = false
	if write.opening then
		stale = now ~= nil
	elseif write.tried then
		-- This VM's own stamp: the failed write's, or an older write that
		-- Kv.check put back. None: another process put back a file from
		-- before the first choice.
		stale = now ~= nil and not Kv.own(now) and not Kv.equal(now, write.before)
	else
		write.tried, write.before = true, now
	end
	if stale or pcall(Kv.shared, api, C.LAYER_CHOICES_KEY, write.value) then owed = nil end
end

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
-- when one changed since its last save, else those still owed.
function Choices.share(api: any, roster: any, saved: any)
	local now: any = { pivot = roster.ui.pivot }
	for _, name in FIELDS do now[name] = saved[name] end
	-- As text: `layer_views` is the roster's live table, which a choice changes in place.
	local text = api.json.encode(now)
	local before = roster.layer_choices
	roster.layer_choices = text
	if before == nil then
		-- Its first save, right after init: the choices as the pane opened. A
		-- reload must not put them over a newer choice of another pane, so
		-- they go out only while kv holds none (choices from before 0.476.3).
		if owed == nil and chosen(now) then owed = { value = now, opening = true, tried = false, before = nil } end
	elseif text ~= before then
		owed = { value = now, opening = false, tried = false, before = nil }
	end
	if owed ~= nil then send(api, owed) end
end

return Choices
