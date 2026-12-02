--!nonstrict
local H = require("./focus_runtime")
local Fake = require("./fake_ui")
local View = require("../../lib/v_spheres_edit")
local Mode = View.mode
local Store = require("../../lib/spheres_file")
local S = require("../../lib/spheres")
local J = require("../../lib/ojson")
local sample = require("../samples/model")
local Cases = {}

local FILE = "/test/.config/simul/spheres.json"
local FIXTURE = [[{"version":2,"owner":"tools","spheres":[
 {"name":"client","deny":["client data"],"auto_adds":[{"kind":"remote","value":"github.com/client/*"}]},
 {"name":"public","auto_adds":[{"kind":"folder","value":"~/two"}]},
 {"name":"work","projects_folder":"~/work"},
 {"name":"desk"},{"name":"lab"},{"name":"notes"},{"name":"ops"}
 ],"lists":{"client data":{"items":["mcp:notion"]}},
 "placements":{"~/one":"client","~/work/hidden":"client"},"editors":{"simul":{"seeded":1}}}]]

local function check(message, condition)
	assert(condition, message)
	print("ok edit spheres: " .. message)
end

function Cases.run(R)
	H.values.spheres_tour_seen_v1 = 1
	H.files[FILE] = FIXTURE
	H.tern.fs.write = function(path, bytes) H.files[path] = bytes end
	local pending = nil
	local broken_config = false
	H.tern.process.run = function(argv, opts, done)
		if argv[3] == "--folders" or argv[3] == "--markers" then
			done({ status = 0, stdout = opts.stdin })
		elseif string.match(argv[2] or "", "/sphere%-signals%.sh$") then
			local parts = {}
			for path in string.gmatch(opts.stdin, "([^%z]+)%z") do
				table.insert(parts, if broken_config and path == "/test/two" then "?\0\0\0" else "0\0\0\0")
			end
			done({ status = 0, stdout = table.concat(parts) })
		elseif argv[3] == FILE then
			assert(pending == nil)
			pending = function(conflict)
				if not conflict then H.files[FILE] = H.files[argv[5]] end
				H.files[argv[5]], pending = nil, nil
				done({ status = if conflict then 4 else 0 })
			end
		elseif done then done({ status = 0, stdout = "" }) end
	end
	local now = os.time()
	local list = table.clone(sample.list)
	list.at, list.agents, list.facts, list.focus = now, {}, { others = {}, counts = { needs = 0, idle = 0, working = 0 } }, nil
	list.places = { { name = "one", cwd = "/test/one" }, { name = "two", cwd = "/test/two" }, { name = "hidden", cwd = "/test/work/hidden" } }
	list.crews, list.background = nil, nil
	local roster = R.init(H.cx, nil)
	R.adopt(roster, list, now)
	local function draw()
		local ctx = R.ctx(roster)
		return R.render(roster, ctx), ctx
	end
	H.cx.render = function() draw() end
	local function flush_probes()
		for _ = 1, 24 do
			local timer = nil
			for at, item in H.timers do
				if item.ms == 0 then timer = table.remove(H.timers, at); break end
			end
			if timer == nil then return end
			timer.fn()
		end
		error("probe callbacks did not settle")
	end
	local function act(name, value, ev)
		R.perform(roster, name, value, nil, ev)
		return draw()
	end
	local function patch(f)
		local tree = J.decode(H.files[FILE]); f(tree); H.files[FILE] = J.encode(tree); Store.forget()
	end
	local function persist()
		assert(pending ~= nil, "expected a file write")
		pending(false)
	end
	local function read()
		return S.read(H.files[FILE], "/test")
	end
	local function click_path(root, title)
		local head = Fake.find(root, function(node) return node.p.title == title end)
		assert(head ~= nil, title)
		return head
	end
	local function send_click(root, title)
		local node = click_path(root, title)
		local act, value = string.match(Fake.act(node) or "", "^([^=]+)=(.*)$")
		act = act or Fake.act(node)
		assert(act)
		H.block.event(roster, { ev = "action", act = act, value = value }, H.cx)
		return draw()
	end
	local function key(name, text)
		assert(H.block.key(roster, { name = name, text = text }, H.cx))
		return draw()
	end

	roster.ui.view = "projects"
	local before = draw()
	local main = send_click(before, "Edit spheres")
	flush_probes()
	main = draw()
	local st = Mode.get(roster.ui)
	check("entry replaces the foot row and offers empty spheres", Fake.by_class(main, "sph-bar")[1] and Fake.by_key(main, "g-notes"))
	check("native drag source ids match the drawn roster paths", Fake.duplicate_key(main) == nil and next(st.draw.cards) ~= nil)
	main = send_click(main, "Pick one")
	key("/", "/")
	key("z", "z")
	main = draw()
	check("Find hides other cards but keeps the pick", Fake.by_class(main, "sph-card")[1] and #Fake.by_class(main, "sph-card") == 1 and st.picks[1])
	main = key("escape")
	check("Closing Find keeps the pick", #st.picks == 1 and #Fake.by_class(main, "sph-card") == 3)
	main = send_click(main, "Fold client")
	check("Folding drops picks and their drag sources", #st.picks == 0 and not Fake.find(main, function(n) return n.p.title == "Pick one" end))
	main = send_click(main, "Show client")

	-- Saving a deny change evaluates projects even when Focus or Find hides them.
	roster.list.focus = { view = { "public" }, mode = "Work" }
	R.refilter(roster)
	check("Focus hides the denied projects from the board", #Fake.by_class(draw(), "sph-card") == 1)
	key("/", "/")
	key("x", "x")
	act("sph:edit", "client")
	act("sph:list", "off|client data")
	act("sph:save")
	local result = st.sheet.result
	local hit = result and result.lists[1]
	check("a save shows projects hidden by Focus and Find",
		st.sheet.kind == "confirm" and hit and #hit.items[1].keys == 2 and pending == nil)
	act("sph:cancel")
	check("Cancel returns to the exact sheet draft", st.sheet.kind == "edit" and st.sheet.modes["client data"] == "off")
	act("sph:save")
	act("sph:confirm")
	check("Undo waits until the accepted write completes", #st.undo == 0 and pending ~= nil)
	patch(function(tree)
		local list = J.get(J.get(tree, "lists"), "client data")
		table.insert(J.get(list, "items").items, "mcp:calendar")
	end)
	pending(true)
	check("a changed opening on CAS retry renews consent", pending == nil and #st.undo == 0 and st.sheet.kind == "confirm"
		and #st.sheet.result.lists[1].items == 2 and #read().spheres[1].deny == 1)
	act("sph:confirm")
	persist()
	check("the approved write keeps one undo", #st.undo == 1 and #read().spheres[1].deny == 0)
	key("escape")
	key("u", "u")
	persist()
	check("Undo restores the deny", #read().spheres[1].deny == 1 and #st.undo == 0)
	roster.list.focus = nil
	R.refilter(roster)

	-- In a draft, a card can only be dropped on a board group, not a bar target.
	main = send_click(draw(), "Pick two")
	local id = st.picks[1]
	local hit
	for _, h in Mode.card_signals(st, st.snap.by_id[id]) do if h.sphere == "public" then hit = h end end
	act("sph:signal", id .. "|" .. hit.id)
	check("a card rule creates a removal draft without writing", st.draft.remove == "public" and Mode.preview(st).moves[id] == "-")
	key("enter")
	persist()
	check("applying the draft moves the project to Other", #read().spheres[2].auto_adds == 0 and st.snap.by_id[id].group == "-")

	main = draw()
	local source = nil
	for path, card_id in st.draw.cards do if card_id == id then source = path end end
	local target = st.draw.order_id .. ".g-work"
	act("sph:drop", nil, { id = target, item = source .. ".forged" })
	check("a forged path is not a drag source", pending == nil and #st.undo == 1)
	act("sph:drop", nil, { id = target, item = source })
	persist()
	check("drop uses the same hand placement as Move", read().placements["/test/two"] == "work" and #st.undo == 2)
	local same = nil
	for path, card_id in st.draw.cards do if card_id == id then same = path end end
	act("sph:drop", nil, { id = target, item = same })
	check("dropping on the current sphere changes nothing", pending == nil and #st.undo == 2)

	patch(function(tree) J.set(J.get(tree, "placements"), "~/two", J.null) end)
	key("u", "u")
	check("a concurrent placement refuses guarded Undo at its control", pending == nil and st.error.control == "undo" and read().placements["/test/two"] == J.null)

	broken_config = true
	H.clock += 20000
	draw()
	flush_probes()
	act("sph:edit", "client")
	act("sph:list", "off|client data")
	act("sph:save")
	local uncertain = st.sheet.result.unknown[1]
	check("a failed config read does not hide the patterns on an unknown checkout",
		st.sheet.kind == "confirm" and uncertain and uncertain.root == "~/two"
			and table.find(uncertain.lists[1].patterns, "mcp:notion") ~= nil and pending == nil)
	act("sph:cancel")
	act("sph:cancel")
	patch(function(tree) J.set(tree, "owner", "hand") end)
	main = draw()
	check("a hand-owned file keeps the board but removes drag and writes", st.reason and next(st.draw.cards) == nil and #Fake.by_class(main, "sph-card") > 0)
	act("sph:edit", "client")
	local layer = View.layer(st, R.ctx(roster))
	check("the read-only sphere sheet has no Save or Delete", Fake.by_key(layer, "save") == nil and Fake.by_key(layer, "delete") == nil)
	act("sph:delete")
	check("a stale Delete cannot write a hand-owned file", pending == nil and read().spheres[1].name == "client")
end

return Cases
