--!strict
-- The pane's inbox entries and tab mark. Never pass focus through the
-- agent: that can change the selected tab in a different session.
local Alert = {}

function Alert.clear(cx: any, pane: number)
	-- The older phone client lacks clear_alert. Leave its alert alone.
	local session = cx.session
	local clear = session.clear_alert
	if clear == nil then return end
	local ok, err = pcall(clear, session, pane)
	if not ok then
		tern.log.warn("simul: could not clear Tern's alert", string.format("pane %d: %s", pane, tostring(err)))
	end
end

return Alert
