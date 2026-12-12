--!strict
-- The screen canary's probe (tools/omp-canary-screen/run): every 200 ms it
-- reads the TSP surfaces of each pane that is not a plugin block and writes
-- one JSON file per changed snapshot, `<pane>-<seq>.json`, to the folder that
-- "OMP_CANARY_SCREEN_OUT" names. It draws nothing, opens no block and sends
-- no events.
--
-- A snapshot: { seq, ms, pane, title, dock, layer, rows }. `dock` and `layer`
-- are the region roots, `rows` the newest 8 children of `main`, each read
-- whole. A read with `root` puts the node under `.main`.

local OUT = tern.getenv("OMP_CANARY_SCREEN_OUT")
local TICK_MS = 200
local ROWS = 8

local last: { [number]: string } = {}
local seq = 0

local function read(cx: any, pane: number, opts: any): any
	local ok, tree = pcall(function()
		return cx.session:surface(pane, opts)
	end)
	if ok and type(tree) == "table" then
		return tree
	end
	return nil
end

local function region(cx: any, pane: number, root: string, depth: number, nodes: number): any
	local tree = read(cx, pane, { as = "table", root = root, depth = depth, nodes = nodes })
	return if tree ~= nil then tree.main else nil
end

local function snapshot(cx: any, pane: number): { [string]: any }?
	local top = read(cx, pane, { as = "table", root = "main", depth = 1, nodes = 400 })
	local dock = region(cx, pane, "dock", 16, 800)
	if top == nil and dock == nil then
		return nil
	end
	local rows = {}
	local kids = if top ~= nil and type(top.main) == "table" and type(top.main.c) == "table" then top.main.c else {}
	local first = math.max(1, #kids - ROWS + 1)
	for i = first, #kids do
		local kid = kids[i]
		if type(kid) == "table" and type(kid.id) == "string" then
			local whole = region(cx, pane, kid.id, 16, 800)
			table.insert(rows, if whole ~= nil then whole else kid)
		end
	end
	return {
		surface = if top ~= nil then top.surface else nil,
		dock = dock,
		layer = region(cx, pane, "layer", 16, 800),
		rows = rows,
	}
end

local function tick(cx: any)
	if OUT == nil or OUT == "" then
		return
	end
	for _, info in cx.session:panes() do
		if info.kind ~= "plugin" then
			local snap = snapshot(cx, info.pane)
			if snap ~= nil then
				local body = tern.json.encode(snap)
				if body ~= last[info.pane] then
					last[info.pane] = body
					seq += 1
					local head = string.format('{"seq":%d,"ms":%.0f,"pane":%.0f,', seq, tern.now(), info.pane)
					local ok, why = pcall(function()
						tern.fs.write(string.format("%s/%.0f-%06d.json", OUT, info.pane, seq), head .. string.sub(body, 2))
					end)
					if not ok then
						tern.log.warn("omp-canary-screen write failed: " .. tostring(why))
					end
				end
			end
		end
	end
end

local function loop(cx: any)
	local ok, why = pcall(tick, cx)
	if not ok then
		tern.log.warn("omp-canary-screen tick failed: " .. tostring(why))
	end
	tern.timer(TICK_MS, function(next: any)
		loop(next)
	end)
end

tern.on("window_start", function(cx: any)
	tern.log.warn("omp-canary-screen recording to " .. tostring(OUT))
	loop(cx)
end)
