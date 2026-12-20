--!strict
-- The pane's inbox entries and tab mark. Never pass focus through the
-- agent: that can change the selected tab in a different session.
local Alert = {}

function Alert.clear(cx: any, pane: number)
	-- On older clients even looking up an unknown userdata method can
	-- raise. Leave the alert alone without changing the selected pane.
	local session = cx.session
	local found, clear = pcall(function() return session.clear_alert end)
	if not found or clear == nil then return end
	local ok, err = pcall(clear, session, pane)
	if not ok then
		tern.log.warn("simul: could not clear Tern's alert", string.format("pane %d: %s", pane, tostring(err)))
	end
end

return Alert
