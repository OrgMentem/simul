--!strict
-- Tern's own alert for an agent: the "Finished" or "Needs you" entry in Tern's
-- inbox and the mark on its tab. Tern keeps it through later turns until you
-- look at the pane, so an agent you answered from the roster stays in Tern's
-- inbox. Tern 0.9.57 clears one pane's alert without moving the focus
-- (`cx.session:clear_alert`, from Tern issue 23); `clear` uses it. Older Tern
-- (the 0.9.50 iPhone app) has no such call (`clear_inbox` clears every
-- entry), so there `clear` passes the focus through the pane and back in one
-- callback, which Tern draws as no change. That cleared the alert on Tern
-- 0.9.12 (sandbox with a real omp, 2026-11-05), but NOT on 0.9.44: there the
-- pane must keep the focus about 60 ms, which shows its tab (probe plugin,
-- 2026-12-08: 0 to 50 ms left the alert, 60 ms cleared it). So from 0.9.44 to
-- 0.9.56 this is a no-op.
--
-- Window half only; `cx` is the callback's WindowCx.

local Alert = {}

-- The pane each Tern session of this window showed when you were last in it,
-- by session id (`note_focus`). A session you have not been in since this
-- half loaded is not in it.
local shown_in: { [number]: number } = {}

-- The session that holds `tab`, nil when no session of this window does.
local function session_of_tab(cx: any, tab: number): number?
	for _, session in cx.session:sessions() do
		for _, id in session.tabs do
			if id == tab then
				return session.id
			end
		end
	end
	return nil
end

local function session_of_pane(cx: any, pane: number): number?
	local info = cx.session:pane(pane)
	if info == nil or info.tab == nil then
		return nil
	end
	return session_of_tab(cx, info.tab)
end

-- Remembers the pane focused now as the one its session shows. Call it from
-- the `focus` event: Tern sends that event after the callback that moved the
-- focus returns, so the pane focused now is the one to keep, not the event's.
function Alert.note_focus(cx: any)
	local focused = cx.session:focused()
	if focused == nil then
		return
	end
	local session = session_of_pane(cx, focused)
	if session ~= nil then
		shown_in[session] = focused
	end
end

-- Clears Tern's alert for `pane` when it has one. On Tern 0.9.57 and later
-- `clear_alert` does it and the focus stays. Older Tern lacks that call (it
-- raises), and the focus passes instead (a no-op from Tern 0.9.44, see above):
-- the focus goes to the pane; then the agent's tab gets back the pane it had
-- focused, the agent's session the pane it showed (when `note_focus` saw you
-- there; else that session now shows the agent's tab), and you the pane you
-- were on. A pane in no tab (parked) is left alone. Never raises; a failure
-- is logged.
function Alert.clear(cx: any, pane: number)
	if pcall(function()
		cx.session:clear_alert(pane)
	end) then
		return
	end
	local ok, err = pcall(function()
		local info = cx.session:pane(pane)
		if info == nil or info.alert ~= true or info.tab == nil then
			return
		end
		local user = cx.session:focused()
		if user == nil then
			return
		end
		local tab_pane: number? = nil
		for _, tab in cx.session:tabs() do
			if tab.id == info.tab then
				tab_pane = tab.pane
			end
		end
		local session = session_of_tab(cx, info.tab)
		local shown: number? = nil
		if session ~= nil and session ~= session_of_pane(cx, user) then
			local was = shown_in[session]
			if was ~= nil and session_of_pane(cx, was) == session then
				shown = was
			end
		end
		cx.layout:focus(pane)
		if tab_pane ~= nil and tab_pane ~= pane then
			cx.layout:focus(tab_pane)
		end
		if shown ~= nil and shown ~= tab_pane then
			cx.layout:focus(shown)
		end
		cx.layout:focus(user)
	end)
	if not ok then
		tern.log.warn("simul: could not clear Tern's alert", string.format("pane %d: %s", pane, tostring(err)))
	end
end

return Alert
