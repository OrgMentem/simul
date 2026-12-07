--!strict
local function button(label: string, act: string): Node
	return tern.ui.button(label, { key = act, title = "Probe: " .. label, actions = { click = act } })
end

type State = { token: string, fixture: string }
local function back(state: State, cx: BlockCx, window: string?)
	if state.token ~= "" then cx:open("tern-spheres://return/" .. state.token, { window = window }) end
end

tern.block.define("page", {
	init = function(_cx: BlockCx, args: { string }, _saved: any): State
		return { token = args[1] or "", fixture = tern.fs.read(tern.plugin.dir .. "/spheres.txt", 1024) }
	end,
	view = function(state: State): BlockView
		return { main = tern.ui.col({
			tern.ui.text("Spheres route probe"), tern.ui.text(state.fixture), tern.ui.text(state.token),
			button("Back", "back"), button("1 Agents", "agents"), button("Open again", "again"), button("Delay Back", "delay"),
		}) }
	end,
	event = function(state: State, ev: UiEvent, cx: BlockCx)
		if ev.ev ~= "action" then return end
		if ev.act == "again" then
			cx:open("tern-spheres://again/" .. state.token, { window = ev.window })
		elseif ev.act == "delay" then
			cx:open("tern-spheres://delay/" .. state.token, { window = ev.window })
		elseif ev.act == "back" or ev.act == "agents" then
			back(state, cx, ev.window)
		end
	end,
	key = function(state: State, key: Key, cx: BlockCx): boolean
		if key.name ~= "1" then return false end
		back(state, cx, nil)
		return true
	end,
})
