--!nonstrict
-- Run with: luau tests/own_tab.test.luau
-- What you open from Simul gets its own tab (lib/own_tab.luau): Tern puts a
-- browser beside the focused pane whatever it is asked, and a file by default.

local OwnTab = require("../lib/own_tab")
local T = require("./helpers/check")
local check = T.check

local ROSTER, SHELL = 7, 8

-- `opens`: the pane Tern adds for a web address, or nil (the system browser).
local function window(opens, focus)
	local w = { opened = {}, moved = {} }
	local panes = { { pane = ROSTER, kind = "plugin", block = "simul.roster", tab = 1 }, { pane = SHELL, kind = "terminal", tab = 2 },
		{ pane = 9, kind = "browser" }, { pane = 10, kind = "file", path = "/p/open.md" } }
	local cx = { session = {}, layout = {} }
	function cx.session:panes() return table.clone(panes) end
	function cx.session:pane(id)
		for _, p in panes do if p.pane == id then return p end end
		return nil
	end
	function cx.session:focused() return focus or ROSTER end
	function cx:open(url)
		table.insert(w.opened, url)
		if opens ~= nil then table.insert(panes, opens) end
	end
	function cx.layout:move_to_new_tab(id) table.insert(w.moved, id) end
	w.cx = cx
	return w
end
local function link(url, pane, mods) return { url = url, pane = pane, mods = mods or {} } end

local w = window({ pane = 20, kind = "browser", tab = 1 })
local got = OwnTab.link(link("https://a.test/", ROSTER), w.cx)
check("link: the new browser block moves to a tab, no other one does", got ~= nil and got.handled == true and w.opened[1] == "https://a.test/" and #w.moved == 1 and w.moved[1] == 20)
w = window(nil)
OwnTab.link(link("https://a.test/", ROSTER), w.cx)
check("link: the system's browser moves nothing", #w.opened == 1 and #w.moved == 0)
w = window({ pane = 20, kind = "browser" })
check("link: another pane's link, an ⌥-click and other schemes are Tern's",
	OwnTab.link(link("https://a.test/", SHELL), w.cx) == nil
	and OwnTab.link(link("https://a.test/", ROSTER, { alt = true }), w.cx) == nil
	and OwnTab.link(link("simul:jump?pane=1", ROSTER), w.cx) == nil and #w.opened == 0)

w = window({ pane = 20, kind = "github", tab = 1 })
OwnTab.link(link("https://github.com/a/b/pull/1", ROSTER, { cmd = true }), w.cx)
check("link: a ⌘-click and a GitHub block too", w.moved[1] == 20)
w = window({ pane = 20, kind = "browser", tab = 2 }, SHELL)
check("link: you are in another tab by now: Tern opens it", OwnTab.link(link("https://a.test/", ROSTER), w.cx) == nil and #w.opened == 0)
OwnTab.url(w.cx, "https://a.test/")
check("url: a block beside another pane stays there", #w.opened == 1 and #w.moved == 0)

local function file(how, path, focus, origin)
	return OwnTab.file({ path = path or "/p/new.md", how = how, origin = origin or "link" }, window(nil, focus).cx)
end
local tab = file("default")
check("file: from Simul, in a tab", tab ~= nil and tab.path == "/p/new.md" and tab.how == "tab")
check("file: one that is open comes forward", file("default", "/p/open.md") == nil)
local again = file("beside", "/p/open.md")
check("file: ⌥-click on an open one still gets a tab", again ~= nil and again.how == "tab")
check("file: a glimpse stays a glimpse", file("glimpse") == nil)
check("file: from another pane, or a program's `tern open`, as Tern does it", file("beside", nil, SHELL) == nil and file("beside", nil, nil, "cli") == nil)

T.done()
