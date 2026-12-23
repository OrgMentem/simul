--!strict
-- What you open from Simul gets a tab of its own (window half). Until 0.461.0
-- the roster was a `fullscreen` block and Tern saw to it; now Tern's default
-- would split the roster's tab. Only opens from Simul itself: a pane that you
-- or a program put beside the roster stays there.

local OwnTab = {}

local BESIDE = { default = true, beside = true, below = true, split = true }

-- Opens web address `url` as Tern's settings say (a browser or GitHub block,
-- or the system's browser). Tern puts a new block beside the focused pane
-- whatever `how` says (1.0.2), so one that lands beside a roster moves out.
function OwnTab.url(cx: any, url: string)
	local from = cx.session:pane(cx.session:focused())
	local tab = if from ~= nil and from.block == "simul.roster" then from.tab else nil
	local before: { [number]: boolean } = {}
	for _, info in cx.session:panes() do before[info.pane] = true end
	cx:open(url)
	for _, info in cx.session:panes() do
		if tab ~= nil and info.tab == tab and not before[info.pane] and info.floating ~= true then
			cx.layout:move_to_new_tab(info.pane)
		end
	end
end

-- The block half: opens a file or a web address where the tap was. While the
-- block handles an event, Tern gives the open to the client that sent it
-- alone, so a tap on the phone opens it on the phone; the window half would
-- open it on the Mac, behind the phone's back.
function OwnTab.here(api: any, roster: any, target: string)
	local is_path = string.sub(target, 1, 1) == "/"
	if is_path and not api.fs.exists(target) then
		roster.ui.notice = { text = "No such file: " .. target, expires = os.time() + 6 }
		return
	end
	-- A path goes as a URL: Tern reads a `#` in a plain one as a link's anchor.
	local url = if is_path
		then "file://" .. string.gsub(target, "[^%w/._~-]", function(ch: string): string return string.format("%%%02X", string.byte(ch)) end)
		else target
	local ok, err = pcall(function() roster.cx:open(url) end)
	if not ok then
		roster.ui.notice = { text = "Cannot open " .. target .. ": " .. tostring(err), expires = os.time() + 6 }
	end
end

local function is_roster(cx: any, pane: number?): boolean
	local info = if pane ~= nil then cx.session:pane(pane) else nil
	return info ~= nil and info.block == "simul.roster"
end

-- `tern.route.link`: a click on a web link in a roster that has the focus.
-- ⌥ (the other browser) and ⇧ are Tern's own.
function OwnTab.link(link: any, cx: any): any?
	local mods = link.mods or {}
	if string.match(link.url, "^https?://") == nil or mods.alt or mods.shift then return nil end
	if link.pane ~= cx.session:focused() or not is_roster(cx, link.pane) then return nil end
	OwnTab.url(cx, link.url)
	return { handled = true }
end

-- `tern.route.open`: a file you open while a roster has the focus. One that
-- is open already comes forward, as Tern does it; `tern open` of a program
-- keeps to its own pane.
function OwnTab.file(req: any, cx: any): any?
	if req.origin == "cli" or not BESIDE[req.how] or not is_roster(cx, cx.session:focused()) then return nil end
	for _, info in if req.how == "default" then cx.session:panes() else {} do
		if info.kind == "file" and info.path == req.path then return nil end
	end
	return { path = req.path, how = "tab" }
end

return OwnTab
