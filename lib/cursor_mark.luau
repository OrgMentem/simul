--!strict
-- The projects view's cursor line (0.221.1; user, 2026-11-23, of the
-- selection wash on a line he had not chosen, on the iPhone: "appearing on
-- the health line of tern-plugins whenever i go to that view now"; he chose
-- "hidden until j/k or arrow keys move it; never shown on the phone").
--
-- The cursor itself stays where the roster keeps it (`ui.cursor.projects`,
-- `ui.cursor_file`); only its mark waits for the keyboard (`ui.cursor_keys`).
-- While the mark is hidden and no agent card is open in the view, the first
-- key that moves the cursor or acts on its line shows the line and does
-- nothing else, so no key acts on a line you cannot see. A tap or a view
-- change hides the mark again. A card open in place is its own mark.

local Mark = {}

-- The acts of the projects view's keys that move the cursor or act on its
-- line (lib/route.luau).
local ACTS: { [string]: boolean } = {
	["step-card"] = true,
	jump = true,
	resume = true,
	["stop-go"] = true,
	["new-here"] = true,
	older = true,
	["sheet-close"] = true,
	dismiss = true,
	snooze = true,
	wake = true,
	unpark = true,
	["sheet-interrupt"] = true,
	["git-agent"] = true,
	["sheet-restart"] = true,
}

-- Before a key's act: true when the key only shows the cursor line (the
-- caller renders and stops). A key that moves the cursor keeps the mark.
function Mark.key(ui: any, act: string): boolean
	if ui.view ~= "projects" or ui.page ~= nil or ui.sheet ~= nil or not ACTS[act] then return false end
	if ui.cursor_keys == true then return false end
	ui.cursor_keys = true
	-- A card open in place already shows where the cursor is.
	return not (ui.open ~= nil and ui.open_in_projects == true)
end

-- A tap or click, or a view change: the mark hides until the next key.
function Mark.hide(ui: any)
	ui.cursor_keys = nil
end

return Mark
