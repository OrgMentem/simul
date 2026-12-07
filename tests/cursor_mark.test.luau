--!nonstrict
-- Run with: luau tests/cursor_mark.test.luau
local Mark = require("../lib/cursor_mark")

local T = require("./helpers/check")
local check = T.check

local function ui(extra: { [string]: any }?): any
	local u: any = { view = "projects", cursor = {}, cursor_file = "layer:health:/w/a" }
	for k, v in extra or {} do u[k] = v end
	return u
end

-- A hidden cursor line: the first key that would act on it only shows it.
local hidden = ui()
check("j on a hidden cursor only shows the line", Mark.key(hidden, "step-card") == true and hidden.cursor_keys == true)
check("the next j moves it", Mark.key(hidden, "step-card") == false)
local enter = ui()
check("⏎ never resumes or jumps to a line you cannot see", Mark.key(enter, "resume") == true and Mark.key(ui(), "jump") == true)
check("x never closes the agent of a hidden line", Mark.key(ui(), "sheet-close") == true)
check("keys that act on no line pass", Mark.key(ui(), "view-agents") == false and Mark.key(ui(), "search") == false)
check("the agents view keeps its cursor", Mark.key(ui({ view = "agents" }), "step-card") == false)
local open = ui({ open = 7, open_in_projects = true })
check("a card open in place is the mark: keys act at once", Mark.key(open, "step-card") == false and open.cursor_keys == true)
check("a sheet or a page takes its own keys", Mark.key(ui({ sheet = {} }), "jump") == false and Mark.key(ui({ page = {} }), "jump") == false)
Mark.hide(hidden)
check("a tap hides the line again", hidden.cursor_keys == nil and Mark.key(hidden, "step-card") == true)
check("n is never held back by a hidden line", Mark.key(ui(), "new-here") == false)
check("the line is out of sight until a key shows it or a card open in place stands for it",
	Mark.hidden(ui()) and not Mark.hidden(ui({ cursor_keys = true })) and not Mark.hidden(ui({ open = 7, open_in_projects = true })))

T.done()
