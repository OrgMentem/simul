--!strict
-- A capped Tern editor can scroll back to an unchanged caret on a layout
-- pass. Follow edits and cursor moves, then leave the scroll to the reader.
-- Only the field taking the keys participates. The roster drops its state
-- on the first render without that field, so reopening follows again.
local Scroll = {}

export type State = {
	buf: any, text: string?, cursor: number?, path: string?, rows: number?,
	until_ms: number?, seen: boolean?,
}

-- A reply moving lanes gets a new scroller. Only New agent caps its field
-- by the window's height: when the keyboard takes rows, show the caret once.
function Scroll.follow(ctx: any, buf: any, path: string?, rows: number?): boolean
	local scroll: State? = ctx.composer_scroll
	if scroll == nil then return true end -- a view outside the roster render
	scroll.seen = true
	local now = ctx.now_ms or 0
	local shrank = rows ~= nil and scroll.rows ~= nil and rows < scroll.rows
	scroll.rows = rows
	if shrank or path ~= scroll.path or buf ~= scroll.buf or buf.text ~= scroll.text or buf.cursor ~= scroll.cursor then
		scroll.buf, scroll.text, scroll.cursor, scroll.path = buf, buf.text, buf.cursor, path
		-- Keep follow on through closely spaced frames the phone can coalesce.
		scroll.until_ms = if buf.text ~= "" then now + 100 else nil
	elseif scroll.until_ms ~= nil and now >= scroll.until_ms then
		scroll.until_ms = nil
	end
	return scroll.until_ms ~= nil
end

return Scroll
