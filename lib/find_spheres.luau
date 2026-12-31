--!strict
-- The spheres over find (0.316.0; user, 2026-12-02, prototype/find-focus,
-- six rounds: "putting the focus options above the find menu. focus tab
-- line below the spheres, above the find field. on tap on find in navbar,
-- keyboard pops with find active and focus above. on typing, focus folds
-- to give full view of search results"; then "the folded state should not
-- take a row. rather, use the existing eye in the find field").
--
-- While find is open the spheres stand over its field (lib/view_menu.luau)
-- unless they are folded into find's eye. The text decides by default:
-- some text folds them, none shows them, so find opens with them and a
-- filter kept from before opens folded. The eye's tap (FindSpheres.toggle)
-- decides instead until the text changes again; the eye with find closed
-- opens find with them shown (FindSpheres.reveal), over a kept filter too.
--
-- State, `ui.find_spheres` (never saved: lib/view_state.luau keeps a list of
-- fields): the text the last render or tap saw, whether the spheres showed, the
-- eye's pick (nil: the text decides), when they began to fold
-- (tern.now() ms) and whether this render draws that fold. Nil while find
-- is closed; `{ pick = true }` alone is a reveal that find's opening takes.
local FindSpheres = {}

export type State = { text: string?, shown: boolean?, pick: boolean?, fold_at: number?, folding: boolean? }

-- How long the fold plays before the render without the spheres
-- (view-menu.css plays it a little longer, so the node goes first).
FindSpheres.FOLD_MS = 170

local function active(text: string): boolean
	return string.find(text, "%S") ~= nil
end

-- One render's look at find: whether it is open, its text, the time.
-- Calling it again with the same inputs changes nothing. True when the
-- spheres began to fold just now: the caller draws again after FOLD_MS.
function FindSpheres.sync(ui: any, open: boolean, text: string, now: number): boolean
	local st: State? = ui.find_spheres
	if not open then
		ui.find_spheres = nil
		return false
	end
	if st == nil or st.text == nil then
		local pick = if st ~= nil then st.pick else nil
		ui.find_spheres = { text = text, shown = if pick ~= nil then pick else not active(text), pick = pick }
		return false
	end
	local s = st :: State
	if text ~= s.text then
		s.text, s.pick = text, nil
	end
	local want = if s.pick ~= nil then s.pick else not active(text)
	local started = s.shown == true and not want
	if started then
		s.fold_at = now
	elseif want or (s.fold_at ~= nil and now - (s.fold_at :: number) >= FindSpheres.FOLD_MS) then
		s.fold_at = nil
	end
	s.shown = want
	s.folding = s.fold_at ~= nil
	return started
end

-- Whether the spheres stand over find in this render.
function FindSpheres.shown(ui: any): boolean
	local st: State? = ui.find_spheres
	return st ~= nil and st.shown == true
end

-- Whether this render draws them folding away.
function FindSpheres.folding(ui: any): boolean
	local st: State? = ui.find_spheres
	return st ~= nil and st.shown ~= true and st.folding == true
end

-- The eye's tap with find open: fold the spheres, or unfold them. `keys`:
-- ⇥'s cursor held them up, so they show whatever the text says, and the
-- tap folds them.
function FindSpheres.toggle(ui: any, text: string, keys: boolean?)
	-- Taps and edits can share a render. The tap applies to the text it
	-- saw, and a second tap reverses the first even before the next sync.
	local s: State = ui.find_spheres or {}
	local shown = if s.pick ~= nil then s.pick elseif s.shown ~= nil then s.shown else not active(text)
	s.text, s.pick = text, not keys and not shown
	ui.find_spheres = s
end

-- The eye's tap with find closed: find opens with the spheres shown.
function FindSpheres.reveal(ui: any)
	ui.find_spheres = { pick = true }
end

return FindSpheres
