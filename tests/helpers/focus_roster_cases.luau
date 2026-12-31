--!nonstrict
local H = require("./focus_runtime")
local Fake = require("./fake_ui")
local C = require("../../lib/contracts")
local Model = require("../../lib/model")
local Search = require("../../lib/search")
local Reply = require("../../lib/reply")
local TextEdit = require("../../lib/textedit")
local Top = require("../../lib/v_top")
local Row = require("../../lib/v_row")
local Lanes = require("../../lib/v_lanes")
local Projects = require("../../lib/v_projects")
local New = require("../../lib/new_agent")
local Page = require("../../lib/v_page")
local Route = require("../../lib/route")
local Close = require("../../lib/close_undo")
local Snooze = require("../../lib/snooze")
local sample = require("../samples/model")
local Past = require("../../lib/past")
local Layers = require("../../lib/layers")
local Sessions = require("../../lib/v_sessions")
local Cases = {}
local function check(name,ok,detail)
	assert(ok,name .. (if detail then ": "..detail else "")); print("ok focus roster: "..name)
end
local function copy(value)
	if type(value) ~= "table" then return value end
	local out={}; for k,v in value do out[k]=copy(v) end; return out
end
local function scene(mode)
	local list=copy(sample.list)
	local mapped=if mode=="Work" then {"dev"} elseif mode=="Personal" then {"pim"} else nil
	list.at=os.time(); list.focus={mode=mode,view=mapped,mapped=mapped}
	for _,a in list.agents do a.spheres=if a.project=="ledger-app" then {"dev"} else {"pim"} end
	list.agents[1].spheres={"pim"}
	list.places={{name="empty-dev",cwd="/work/empty-dev"},{name="empty-pim",cwd="/personal/empty-pim"}}
	list.focus_home="/test"
	list.focus_spheres_file='{"version":2,"spheres":[{"name":"dev","projects_folder":"/work","modes":["Work"]},{"name":"pim","projects_folder":"/personal","modes":["Personal"]}]}'
	list.agents[1].dialog=nil; list.agents[1].state="idle"
	list.agents[3].state="waiting_input"
	list.agents[3].dialog={question="choice",options={"a","b"},live={step="question",multi=true,picked={false,true}}}
	list.folder_spheres={["/work/empty-dev"]={"dev"},["/personal/empty-pim"]={"pim"},["/work/bg"]={"dev"},["/personal/bg"]={"pim"}}
	list.background={{pane=901,window="closed",title="hidden background",project="bg-pim",cwd="/personal/bg",spheres={"pim"}}, {pane=902,window="closed",title="shown background",project="bg-dev",cwd="/work/bg",spheres={"dev"}}}
	for _,row in list.background do row.since=os.time()-60; row.working=false; row.needs=false end
	list.facts.others={{window="other",needs=8,working=7,idle=6,bar=false,focus_agents={{spheres={"dev"},lane="needs"},{spheres={"pim"},lane="needs"}}}}
	return list
end
for _, path in {"/tmp/report", "/tmp/new-report", "/tmp/a", "/tmp/b", "/tmp/layer-report"} do H.files[path] = "" end
local function count(list) return #list.agents end
local function contains(list,pane)
	for _,a in list.agents do if a.pane==pane then return true end end
	return false
end
local function folder_refresh(R)
	local Store = require("../../lib/spheres_file")
	local old_view, old_want, old_run, old_clock = Past.view, Layers.want, H.tern.process.run, H.clock
	local list = scene(nil)
	local cwd = "/archive/marker-only"
	local marker = cwd .. "/guide"
	list.focus_spheres_file = [[{"version":2,"spheres":[{"name":"marked","auto_adds":[{"kind":"marker","value":"guide"}]}]}]]
	table.insert(list.places, { name = "archived", cwd = cwd })
	Past.view = function() return { [cwd] = { { at = os.time(), title = "older", file = "older.jsonl" } } } end
	H.files[marker] = ""
	local pending, folder_reads = nil, 0
	H.tern.process.run = function(argv, opts, done)
		if argv[3] == "--markers" then
			assert(opts.stdin == marker .. "\0")
			pending = done
		elseif argv[3] == "--folders" then
			folder_reads += 1
			done({ status = 0, stdout = opts.stdin })
		else
			old_run(argv, opts, done)
		end
	end
	local r = R.init(H.cx, nil)
	local provider_sphere, provider_calls = nil, 0
	Layers.want = function(owner, _, _, _, _, _, spheres)
		if owner == r.pane then
			provider_calls += 1
			provider_sphere = spheres and spheres[cwd]
		end
	end
	R.adopt(r, list, os.time())
	r.ui.view, r.ui.lane, r.ui.open = "agents", "needs", 102
	R.look(r)
	local base_calls, base_reads = provider_calls, folder_reads
	table.clear(r.frame.reveals)
	H.clock += Store.PATH_MS
	R.look(r)
	check("an expired cache probes folders without revealing the open card or updating providers",
		folder_reads > base_reads and #r.frame.reveals == 0 and provider_calls == base_calls)
	pending({ status = 0, stdout = marker .. "\0" })
	R.look(r)
	check("a resolved marker updates provider context on the same look", provider_sphere == "marked"
		and provider_calls == base_calls + 1 and r.focus_folders.folders[cwd][1] == "marked")
	table.clear(r.frame.reveals)
	H.clock += Store.PATH_MS
	R.look(r)
	pending({ status = 0, stdout = cwd .. "/other-guide\0" })
	R.look(r)
	check("a new in-root marker target leaves the open card and provider context alone",
		#r.frame.reveals == 0 and provider_calls == base_calls + 1 and r.focus_folders.folders[cwd][1] == "marked")
	Past.view, Layers.want, H.tern.process.run, H.clock = old_view, old_want, old_run, old_clock
	H.files[marker] = nil
end

function Cases.run(R)
	folder_refresh(R)
	do
		local out, home, away = C.out_key(H.cx.pane), C.ack_key(H.cx.pane), C.window_ack_key(H.cx.pane, "other")
		local old_out, old_home, old_away = H.values[out], H.values[home], H.values[away]
		for _, scenario in { "missing", "queued", "confirming", "reload empty", "reload edited" } do
			local reload = scenario == "reload empty" or scenario == "reload edited"
			local state = if reload then "confirming" else scenario
			local queued, command = state == "queued", state == "confirming"
			local edited = command and scenario ~= "reload empty"
			local text = if command then "/compact" else "check the totals"
			H.values[out], H.values[home], H.values[away] = nil, nil, nil
			local now, pane = os.time(), 101
			local r = R.init(H.cx, nil)
			local list = scene(nil)
			local agent = Model.by_pane(list.agents, pane)
			agent.window, agent.cache = "other", nil
			if queued then agent.state, agent.lane = "working", "working" end
			r.settings.all_windows = true
			R.adopt(r, list, now)
			r.ui.view, r.ui.lane, r.ui.open = "agents", agent.lane, pane
			local draft = Reply.draft(r.ui, agent, now)
			TextEdit.set(draft.buf, text)
			local record = assert(Reply.action(r.ui, draft, r.pane, now, nil, nil, if queued then "steer" else nil))
			record.window = "other"
			r.outbox = { record }
			R.flush(r)
			if queued or command then
				H.values[away] = { schema = C.SCHEMA, acks = { [record.id] = {
					status = state, gen = "g", at = now, dispatch = { draft = record.id,
						command = if command then { name = "compact", text = text, at = now } else nil },
				} } }
			end
			R.acks(r, now + C.TIME.list_stale_s)
			check("a remote send has the full admission window", #r.outbox == 1)
			if queued or command then
				R.acks(r, now + C.TIME.list_stale_s + 1)
				check("an accepted remote send still waits", #r.outbox == 1 and (if queued then draft.flights[1].state else draft.state) == state)
				if command then check("a confirming remote command frees the field", draft.buf.text == "") end
				if edited then Reply.insert(draft, "new draft") end
				H.values[away] = nil
				if reload then
					r = R.init(H.cx, H.block.save(r))
					R.adopt_outbox(r)
					r.settings.all_windows = true
					R.adopt(r, list, now)
					draft = assert(r.ui.drafts[tostring(pane)])
				end
			end
			R.acks(r, now + C.TIME.list_stale_s + 2)
			local kept = if queued or edited then draft.flights[1] else draft
			check(scenario .. ": a missing remote ack keeps the warning and text", #r.outbox == 0 and #H.values[out].records == 0
				and kept.state == "unconfirmed" and kept.detail == "Delivery not confirmed"
				and (if queued or edited then kept.text else draft.buf.text) == text)
			if edited then
				check("an uncertain command keeps the next draft", draft.buf.text == "new draft")
			elseif not queued then
				R.send(r, pane)
				check("retrying an unanswered remote send needs confirmation", #r.outbox == 0 and draft.armed ~= nil)
			end
		end
		H.values[out], H.values[home], H.values[away] = old_out, old_home, old_away
	end
	do
		local out = C.out_key(H.cx.pane)
		local home = C.ack_key(H.cx.pane)
		local away = C.window_ack_key(H.cx.pane, "other")
		local old_out, old_home, old_away = H.values[out], H.values[home], H.values[away]
		for _, act in { "restart", "close" } do
			H.values[out], H.values[home], H.values[away] = nil, nil, nil
			local r = R.init(H.cx, nil)
			R.adopt(r, scene(nil), os.time())
			local now, id = os.time(), "900.remote.1"
			r.arrived_at[101] = nil
			local pane = if act == "close" then 101 else nil
			r.outbox = { { id = id, gen = r.ui.gen, act = act, window = "other", pane = pane, at = now - 15 } }
			local result
			if pane then
				r.closing[id] = { pane = pane, after = function(status) result = status end }
				local draft = Reply.draft(r.ui, Model.by_pane(r.list.agents, pane), now)
				TextEdit.set(draft.buf, "keep this")
			end
			R.flush(r)
			local opened = #H.opened
			H.values[away] = { schema = C.SCHEMA, acks = { [id] = { status = "making", gen = "g", at = now, detail = "late" } } }
			R.acks(r, now)
			R.acks(r, now + C.TIME.remote_making_s - 1)
			check(act .. ": the remote process has time to answer", #r.outbox == 1 and result == nil)
			R.acks(r, now + C.TIME.remote_making_s + 1)
			check(act .. ": a stalled remote process releases its slot without retry", #r.outbox == 0 and #H.values[out].records == 0
				and #H.opened == opened and r.ui.notice ~= nil and string.find(r.ui.notice.text, "cannot confirm", 1, true) ~= nil)
			if pane then
				check("an uncertain close keeps the draft and stops the crew close", result == "unconfirmed" and r.closing[id] == nil
					and r.ui.drafts[tostring(pane)].buf.text == "keep this")
			end
			local notice = r.ui.notice
			H.values[away].acks[id] = { status = "done", gen = "g", at = now + C.TIME.remote_making_s + 2, panes = { 101 } }
			R.acks(r, now + C.TIME.remote_making_s + 2)
			check(act .. ": a late answer cannot claim success", r.ui.notice == notice and r.arrived_at[101] == nil
				and (not pane or result == "unconfirmed"))
		end
		H.values[out], H.values[home], H.values[away] = old_out, old_home, old_away
	end
	do
		local r = R.init(H.cx, nil)
		local list = copy(sample.list)
		list.background = {{pane=901,window="closed",title="t",project="p",cwd="/p",file="/s/old_bg.jsonl",needs=true,working=false,since=os.time()}}
		R.adopt(r, list, os.time())
		r.settings.all_windows = true
		r.ui.view = "agents"
		local needs = Top.counts(R.ctx(r).list, list.background).needs
		R.perform(r, "sheet-close", 101, nil, nil)
		R.perform(r, "bg-close", 901, nil, nil)
		check("a close that waits for its undo leaves the title's count with its card",
			H.block.title(r) == (if needs == 2 then "Simul" else "Simul (" .. (needs - 2) .. ")"), H.block.title(r))
		r.settings.all_windows = false
		H.timers = {}
	end
	do
		local r = R.init(H.cx, nil)
		local list = copy(sample.list)
		Model.by_pane(list.agents, 101).text = "Copy this message"
		R.adopt(r, list, os.time())
		r.ui.view, r.ui.open = "agents", nil
		local opened, copied = #H.opened, nil
		H.cx.copy = function(_, text) copied = text end
		local function click(act)
			H.block.event(r, {ev="action", act=act, value="101"}, H.cx)
		end
		click("head")
		click("copy-text")
		H.cx.copy = nil
		check("copy immediately after opening copies the message", copied == "Copy this message")
		click("card")
		click("card")
		click("head")
		click("head")
		check("body and double header clicks stay in Simul", #H.opened == opened and r.ui.open == nil)
		click("head")
		H.block.key(r, {name="enter"}, H.cx)
		check("Enter jumps to the open card's pane", #H.opened == opened + 1)
	end
	do
		local FocusUi=require("../../lib/focus_ui")
		local action=FocusUi.act
		local calls=0
		local r=R.init(H.cx,nil)
		R.adopt(r,scene("Work"),os.time())
		r.ui.sheet=Route.sheet("settings")
		Route.extra(r.ui.sheet).page=4
		FocusUi.act=function(input,act,value)
			calls+=1
			check("focus dispatch carries raw roster",input.raw_list==r.list and input.raw_list.focus.mode=="Work")
			check("focus dispatch carries action",act=="focus-map" and value=="dev|Work")
			return true
		end
		R.perform(r,"focus-map","dev|Work",nil,nil)
		check("roster dispatches matrix tap",calls==1)
		FocusUi.act=action
	end
	do
		local VM=require("../../lib/view_menu")
		local r=R.init(H.cx,nil)
		R.adopt(r,scene("Work"),os.time())
		r.ui.view="projects"
		local function tap(act,value) R.perform(r,act,value,nil,nil) end
		tap("layers","menu")
		local panel=VM.panel(R.ctx(r))
		check("the layers' button opens the layers alone: the pivot and the layer rows",
			Fake.by_key(panel,"pivot")~=nil and Fake.by_key(panel,"spheres")==nil and Fake.by_key(panel,"r1")==nil
			and Fake.by_key(panel,"tabs")==nil and Fake.by_key(panel,"sort0")==nil)
		tap("layers","menu")
		check("a second tap closes it",VM.panel(R.ctx(r))==nil and not r.ui.layers_open)
		tap("layers","menu")
		tap("layers","grid-sort")
		check("a tap on the sort chip behind the menu switches to the sort list",not r.ui.layers_open and r.ui.vm_sort_open)
		r.ui.vm_sort_open=nil
		r.ui.search_open=true
		TextEdit.set(Search.buffer(r.ui),"ledger")
		tap("layers","grid-sort")
		check("opening the grid sort closes Find but keeps its query",
			r.ui.vm_sort_open and not r.ui.search_open and Search.buffer(r.ui).text=="ledger" and VM.panel(R.ctx(r))==nil)
		tap("layers","stay")
		tap("info","sort")
		check("the popover's empty room and About control keep it open",r.ui.vm_sort_open and r.ui.info=="sort")
		-- The tap reaches the block as an event: lib/pop.luau takes it before any act.
		check("a tap on a project past the popover only dismisses it",require("../../lib/pop").outside(r.ui,{ev="action",act="page-open",value="ledger-app",id="main.app.body.projects.inner.c1.p-ledger-app"})
			and not r.ui.vm_sort_open and not r.ui.info and not r.ui.page)
		tap("layers","grid-sort"); tap("layers","grid-sort")
		check("a second tap on the chip dismisses it",not r.ui.vm_sort_open and not r.ui.layers_open)
	end
	local roster=R.init(H.cx,nil)
	local list=scene("Work")
	R.adopt(roster,list,os.time())
	local ctx=R.ctx(roster)
	check("real ctx applies focus before search",count(ctx.list)==2 and #ctx.list.background==1 and ctx.list.background[1].pane==902)
	check("raw list retained",roster.list==list and ctx.raw_list==list and #list.agents==10)
	check("lane navigation excludes hidden agents",#roster.order.needs==2 and roster.order.needs[1]==101)
	check("lane counts",Top.counts(ctx.list).needs==2 and Top.counts(ctx.list).idle==0)
	check("other window counts use local view",ctx.list.facts.others[1].needs==1)
	local title=H.block.title(roster)
	check("block title counts view",title=="Simul (2)")
	check("block title omits the former name",not string.find(title,"Radar",1,true))
	local lanes=Lanes.render(ctx)
	check("lanes hide titles",not string.find(Fake.text(lanes),"Publish the release",1,true) and string.find(Fake.text(lanes),"Pick a migration path",1,true)~=nil)
	local projects=Model.projects(ctx.list,ctx.now)
	local names={}; for _,p in projects do names[p.name]=true end
	check("projects include empty in-view place",names["ledger-app"] and names["empty-dev"] and not names["empty-pim"] and not names.papyrus)
	roster.ui.view="projects"
	check("project grid excludes hidden",not string.find(Fake.text(Projects.render(ctx)),"papyrus",1,true))
	roster.ui.open=nil
	roster.ui.recent={102,101}
	check("held history rows filter without deleting history",#Row.left(ctx)==1 and roster.ui.recent[1]==102)
	roster.ui.page={name="papyrus"}
	check("hidden project page does not draw",Page.render(ctx)==nil and roster.ui.page.name=="papyrus")
	roster.ui.page=nil
	local picks=New.projects(ctx); for _,p in picks do check("new agent project "..p.name,p.name~="papyrus" and p.name~="empty-pim") end
	-- Search is applied after focus, including its keyboard order.
	roster.ui.view="agents"; TextEdit.set(Search.buffer(roster.ui),"Publish")
	R.refilter(roster)
	check("search cannot reveal hidden agent",#roster.filtered.list.agents==0 and #roster.order.needs==0)
	TextEdit.set(Search.buffer(roster.ui),""); R.refilter(roster)
	do
		local saved=H.values.settings
		local r=R.init(H.cx,nil)
		H.values.settings={display_names={["ledger-app"]="Ledger Studio"}}
		R.sync(r,os.time()); R.adopt(r,scene(nil),os.time())
		r.ui.view="agents"; r.ui.lane="needs"
		TextEdit.set(Search.buffer(r.ui),"Ledger Studio"); R.refilter(r)
		check("alias search selects a visible agent",r.ui.cursor.needs~=nil and #r.order.needs>0)
		H.values.settings={}; R.sync(r,os.time())
		check("resetting an alias in another roster clears its search selection",r.ui.cursor.needs==nil and #r.order.needs==0)
		H.values.settings=saved
	end
	-- Six states: selection, drafts, form choices, close undo, open card, first tap.
	local all=scene(nil); R.adopt(roster,all,os.time())
	local ui=roster.ui
	ui.lane="needs"; ui.cursor.needs=102; ui.open=102
	local draft=Reply.draft(ui,all.agents[1],os.time()); TextEdit.set(draft.buf,"draft stays")
	ui.checks={["104"]={question="choice",picked={[2]=true}}}; ui.answers={["104"]={question="choice",step="question",done=false,at=os.time()}}
	ui.folded={papyrus=true}; roster.tap={pane=102,at=H.clock,field=true}
	local tap=roster.tap
	R.adopt(roster,scene("Work"),os.time()); ctx=R.ctx(roster)
	check("selection survives focus hide",ui.cursor.needs==102 and ui.open==102 and not contains(ctx.list,102))
	check("draft survives focus hide",ui.drafts["102"]==draft and draft.buf.text=="draft stays")
	check("form choices survive focus hide",ui.checks["104"].picked[2] and ui.answers["104"].question=="choice")
	check("open card and folded project survive",ui.open==102 and ui.folded.papyrus==true)
	check("first tap survives",roster.tap==tap)
	R.adopt(roster,scene(nil),os.time()); ctx=R.ctx(roster)
	check("same selection and draft return",contains(ctx.list,102) and ui.open==102 and ui.drafts["102"]==draft)
	check("form choices return unchanged",ui.checks["104"].picked[2] and ui.answers["104"].question=="choice")
	check("open and folded state return unchanged",ui.open==102 and ui.folded.papyrus==true)
	check("first tap returns unchanged",roster.tap==tap)
	-- A native field keeps its original key route while the mode changes.
	ui.editing=102
	R.adopt(roster,scene("Work"),os.time()); ctx=R.ctx(roster)
	check("engaged editor stays drawn",contains(ctx.list,102) and ui.editing==102)
	check("engaged order excludes unrelated hidden agents",#roster.order.needs==3)
	R.flush(roster)
	for _,key in {"y","e","s","j"} do H.block.key(roster,{name=key,text=key},H.cx) end
	local safe=true
	for _,record in roster.outbox do if record.act~="text" or record.pane~=102 then safe=false end end
	check("engaged typing sends no reply or roster shortcut",safe and ui.open==102 and ui.editing==102 and string.find(draft.buf.text,"yesj",1,true)~=nil, H.tern.json.encode(roster.outbox))
	H.block.key(roster,{name="escape"},H.cx)
	ctx=R.ctx(roster)
	check("escape releases editor then focus hides it",ui.editing==nil and not contains(ctx.list,102))
	-- An explicit agent sheet keeps its original target.
	ui.sheet={kind="close",pane=102,sel=1,title="held target"}
	check("open sheet retains target",contains(R.ctx(roster).list,102) and ui.sheet.pane==102)
	R.perform(roster,"sheet-cancel",nil,nil,nil)
	check("leaving sheet hides target",not contains(R.ctx(roster).list,102))
	-- The close deadline and a hidden snooze use raw state, not the projection.
	R.adopt(roster,scene(nil),os.time()); ui.view="agents"
	local sent={}
	local hooks={api=H.tern,confirm=function(_,sheet,holding) if not holding then table.insert(sent,sheet.pane) end end,refresh=R.refilter}
	local sheet={kind="close",pane=102,title="close later"}
	check("close holds",Close.hold(roster,sheet,102,hooks))
	local held=roster.close_undo.held[102]
	R.adopt(roster,scene("Work"),os.time())
	check("hidden close retains undo",roster.close_undo.held[102]==held)
	local timer=H.timers[#H.timers]
	R.adopt(roster,scene(nil),os.time())
	check("return restores same close undo",roster.close_undo.held[102]==held and #sent==0)
	R.adopt(roster,scene("Work"),os.time())
	H.clock+=7000; timer.fn()
	check("hidden close delivers on own timer",#sent==1 and sent[1]==102)
	local raw=roster.list; local hidden=raw.agents[1]
	hidden.lane="idle"; hidden.dismissed=true; hidden.snoozed=true; hidden.snooze_until=os.time()-1
	check("raw hidden snooze expires",table.find(Snooze.to_wake({list=raw,settings=roster.settings,now=os.time()},{}),102)~=nil)
	-- Removing focus is an identity path: the old list and UI contract remain.
	local off=scene("Work"); off.focus=nil
	R.adopt(roster,off,os.time()); ctx=R.ctx(roster)
	check("switch off keeps raw identity",ctx.list==off and ctx.raw_list==off and #ctx.list.agents==10)
	Cases.appearance_confirmation(R)
	Cases.boundaries(R)
	Cases.layer_taps(R)
	Cases.layer_review(R)
end

function Cases.layer_taps(R)
	local cwd = "/work/ledger-app"
	local id = "12-checks"
	local folder = { bits = {{text = "One check"}}, tap = {kind = "draft", label = "Review check", prompt = "Review the fixture"},
		items = {{key = "report", text = "Report", tap = {kind = "open", path = "/tmp/report"}}, {text = "Details"}} }
	local r = H.block.init(H.cx, {}, nil)
	local answer = {simul_layer = 2, label = "Checks", cols = {{id = "count", label = "Count"}}, dirs = {[cwd] = folder}}
	Layers.provider_take(id, answer, true)
	R.adopt(r, scene(nil), os.time())
	r.ui.view, r.ui.layers = "projects", {[id] = true}
	r.ui.layer_views = {[id] = {head = {"-own"}, row = {"-own"}}}
	local function click(node)
		local act, value = string.match(Fake.act(node), "^([^=]+)=(.*)$")
		H.block.event(r, {ev="action", act=act, value=value}, H.cx)
	end
	local function draft()
		local form = Route.extra(r.ui.sheet).form
		check("line opens New agent with its prompt and folder", r.ui.sheet.kind == "new" and form.cwd == cwd and form.prompt.text == folder.tap.prompt)
		R.perform(r, "sheet-cancel")
	end
	local project = Projects.render(R.ctx(r))
	local row = Fake.by_key(Fake.by_key(project, "lr-" .. id), "row")
	local widget = Fake.by_key(project, "preview-" .. id)
	check("the line and widget use the tap label only as a tooltip", row.p.title == "Review check" and widget.p.title == row.p.title
		and not string.find(Fake.text(row), "Review check", 1, true) and Fake.act(widget) == Fake.act(row))
	r.tap = {pane = 12, at = H.clock}
	click(row); draft()
	check("a numeric layer id cannot complete a double tap on an agent", r.tap == nil)
	for _, pivot in {"sphere", "layer"} do
		r.ui.pivot = if pivot == "layer" then "layer" else nil
		local root = Projects.render(R.ctx(r))
		local item = Fake.by_key(root, "i-report")
		click(item)
		check(pivot .. ": item tap opens its file where the tap was", table.remove(H.opened) == "file:///tmp/report" and #r.outbox == 0)
		local details = Fake.by_key(Fake.by_key(root, "i-Details"), "b")
		check(pivot .. ": item without tap does not inherit folder tap", Fake.act(details) == nil)
		r.ui.cursor_file = "layer:" .. id .. ":" .. cwd
		R.perform(r, "stop-go")
		draft()
	end
	local stale_item = Fake.by_key(project, "i-report")
	local revision = Layers.rev()
	Layers.provider_take(id, answer, true)
	click(stale_item)
	check("an identical answer keeps the old unkeyed tap usable without a redraw",
		Layers.rev() == revision and table.remove(H.opened) == "file:///tmp/report")
	folder.items[1].tap.path = "/tmp/new-report"
	local opens = #H.opened
	Layers.provider_take(id, answer, true)
	click(stale_item)
	check("a changed path rejects the old unkeyed open tap", #H.opened == opens)
	folder.items[1].tap = {kind = "draft", prompt = "Wrong draft"}
	Layers.provider_take(id, answer, true)
	click(stale_item)
	check("a stale unkeyed item does not run a new kind of action", r.ui.sheet == nil)

	folder.items, folder.tap = nil, {kind = "open", key = "old", path = "/tmp/report"}
	Layers.provider_take(id, answer, true)
	r.ui.layer_views[id].row = {"count"} -- the folder lacks that value
	r.ui.pivot = nil
	check("a tap alone keeps the project row", Fake.by_key(Projects.render(R.ctx(r)), "lr-" .. id) ~= nil)
	r.ui.pivot = "layer"
	local list_card = Fake.by_key(Projects.render(R.ctx(r)), "l-" .. id)
	check("a tap alone keeps the folder out of the quiet line", #Fake.by_class(list_card, "ar-lline") == 1)

	local old_table = H.tern.ui.table
	H.tern.ui.table = function(_, rows, options) return {k="table", p={rows=rows, selected=options.selected}} end
	r.ui.layer_views[id].shape = "table"
	local function table_row()
		local root = Projects.render(R.ctx(r))
		local table_node = Fake.find(root, function(n) return n.k == "table" end)
		return {ev="select", id=Fake.event_id(root, table_node, "projects"), item=table_node.p.rows[1].id}, table_node.p.selected
	end
	local old = table_row()
	folder.tap = {kind = "refresh", key = "new"}
	Layers.provider_take(id, answer, true)
	r.ui.cursor_file = nil
	local outbox, files = #r.outbox, #H.opened
	H.block.event(r, old, H.cx)
	check("an old native table row cannot refresh or open its former file", not Layers.kicked(id) and #r.outbox == outbox and #H.opened == files and r.ui.cursor_file == nil)
	local current = table_row()
	H.block.event(r, current, H.cx)
	local _, selected = table_row()
	check("a current native table row refreshes; a tap draws no selection", Layers.kicked(id) and selected == nil)
	r.ui.cursor_keys = true
	_, selected = table_row()
	check("the tapped row is the cursor a key then shows", selected == current.item)
	H.block.event(r, {ev = "action", id = current.id, act = "Open the project page", item = current.item}, H.cx)
	check("the native row menu still opens its project", r.ui.page ~= nil and r.ui.page.name == "ledger-app")
	H.tern.ui.table = old_table
	Layers.provider_drop(id)
end

function Cases.layer_review(R)
	local review = require("./check")
	local id = "review-nav"
	local cwd = "/work/ledger-app"
	local function setup(list, registered)
		local r = if registered then H.block.init(H.cx, {}, nil) else R.init(H.cx, nil)
		if list ~= nil then R.adopt(r, list, os.time()) end
		r.ui.view, r.ui.pivot, r.ui.layers = "projects", "layer", {[id] = true}
		r.ui.layers_off = { agents = true, history = true, run = true }
		r.ui.layer_views = { [id] = { row = {"-own"}, shape = "list" } }
		return r
	end
	local function draw(r)
		return R.render(r, R.ctx(r))
	end
	local function step(r)
		H.block.key(r, {name = "j", text = "j"}, H.cx)
	end
	local function answer(dirs)
		Layers.provider_take(id, {simul_layer = 2, label = "Review", cols = {{id = "n", label = "Count"}}, dirs = dirs}, true)
	end
	do
		local list = scene(nil)
		list.agents, list.places = {}, {
			{name = "a", cwd = "/work/a"}, {name = "b", cwd = "/work/b"}, {name = "c", cwd = "/work/c"},
		}
		local dirs = {}
		for _, place in list.places do dirs[place.cwd] = {bits = {{text = place.name}}, vals = {n = 1}} end
		answer(dirs)
		local r = setup(list)
		draw(r)
		local order = Projects.order(R.ctx(r))
		check("layer review fixture draws three stops", #order == 3)
		local cold = setup(copy(list))
		step(cold)
		draw(cold)
		review.check("layer navigation: a step before the first draw selects the first line", cold.ui.cursor_file == order[1].file)
		r.ui.cursor_file = order[1].file
		r.ui.cursor_keys = true
		dirs[string.match(order[2].file, "^layer:[^:]+:(.*)$")] = nil
		answer(dirs)
		step(r)
		local root = draw(r)
		local selected = Fake.by_class(root, "is-cursor")
		review.check("layer navigation: a step skips a removed row and marks the next line on the same draw",
			r.ui.cursor_file == order[3].file and #selected == 1
			and Fake.text(Fake.by_key(selected[1], "name")) == string.match(order[3].file, "([^/]+)$"),
			tostring(r.ui.cursor_file))
	end
	do
		local list = scene(nil)
		list.agents, list.places = {}, {{name = "a", cwd = "/work/a"}, {name = "b", cwd = "/work/b"}}
		answer({
			["/work/a"] = {bits = {{text = "A"}}, tap = {kind = "open", path = "/tmp/a"}},
			["/work/b"] = {bits = {{text = "B"}}, tap = {kind = "open", path = "/tmp/b"}},
		})
		local r = setup(list, true)
		draw(r)
		local order = Projects.order(R.ctx(r))
		R.perform(r, "pivot", "project")
		R.perform(r, "pivot", "layer")
		check("layer review fixture holds the old pivot body", r.pivot_hold ~= nil)
		r.ui.cursor_file, r.ui.cursor_keys = order[1].file, true
		step(r)
		H.block.key(r, {name = "enter"}, H.cx)
		local second = string.match(order[2].file, "([^/]+)$")
		review.check("layer navigation: j then Enter opens the next file during the pivot hold",
			table.remove(H.opened) == "file:///tmp/" .. second)

		local cold = setup(nil)
		for _ = 1, 9 do step(cold) end
		R.adopt(cold, copy(list), os.time())
		draw(cold)
		review.check("layer navigation: steps while the list loads do not select a later row", cold.ui.cursor_file == nil)

		local switching = setup(copy(list))
		switching.ui.layer_views[id].row = {"-none"} -- The project pivot has no stops.
		draw(switching)
		R.perform(switching, "pivot", "project")
		R.perform(switching, "pivot", "layer")
		step(switching)
		R.perform(switching, "pivot", "project")
		R.perform(switching, "pivot", "layer")
		H.timers[#H.timers].fn()
		draw(switching)
		review.check("layer navigation: a step cannot survive a round trip through the project pivot",
			switching.ui.cursor_file == nil)
	end
	do
		local function restored(saved, on, pivot)
			local kept = {view_state = {schema = 1, choices = {pivot = pivot or "layer", cursor_file = saved}}}
			-- Only a block's own roster has the tick.
			local r = if pivot ~= nil then H.block.init(H.cx, {}, kept) else R.init(H.cx, kept)
			r.ui.view, r.ui.layers = "projects", on
			r.ui.layers_off = {agents = true, run = not on.run or nil}
			r.ui.layer_views = {[id] = {row = {"-own"}, shape = "list"}}
			R.adopt(r, scene(nil), os.time())
			draw(r)
			return r
		end
		local function finish_history(r)
			Past.cover({cwd})
			R.refilter(r)
			draw(r)
		end

		Past.reset()
		answer({[cwd] = {bits = {{text = "Report"}}}})
		local vanished = "review-removed-before-reload"
		local saved = "layer:" .. vanished .. ":" .. cwd
		local r = restored(saved, {[id] = true, [vanished] = true})
		review.check("layer navigation: a restored cursor waits on the base history guard", r.ui.cursor_file == saved)
		finish_history(r)
		review.check("layer navigation: a provider removed before reload repairs after history loads",
			r.ui.cursor_file == "layer:" .. id .. ":" .. cwd, tostring(r.ui.cursor_file))

		saved = "layer:health:/work/folder-that-was-deleted"
		r = restored(saved, {health = true})
		local remaining = Projects.order(R.ctx(r))
		review.check("layer navigation: a deleted Health folder selects a remaining row",
			remaining[1] ~= nil and remaining[1].file ~= saved and r.ui.cursor_file == remaining[1].file)

		Past.reset()
		saved = "layer:forge:" .. cwd
		r = restored(saved, {forge = true})
		Layers.set_have({forge = true})
		Layers.merge({forge = {}}, {forge = true, dirs = {cwd}})
		R.refilter(r)
		draw(r)
		review.check("layer navigation: an empty Forge reply does not bypass the history guard", r.ui.cursor_file == saved)
		local fallback = "review-forge-fallback"
		Layers.provider_take(fallback, {simul_layer = 1, label = "Forge fallback", forge = {[cwd] = {pr = 1, is = 0}}}, true, {cwd})
		finish_history(r)
		review.check("layer navigation: a restored Forge cursor can land on a fallback provider row",
			r.ui.cursor_file == saved and Projects.order(R.ctx(r))[1].file == saved)
		Layers.provider_drop(fallback)

		Past.reset()
		local runs = require("../../lib/run_layer")
		runs.set({}, {}, {})
		saved = "layer:run:" .. cwd
		r = restored(saved, {run = true})
		review.check("layer navigation: the history guard keeps a saved Run cursor before the first snapshot", r.ui.cursor_file == saved)
		runs.set({{window = r.list.window, cwd = cwd, key = "test", label = "Test", cmd = "test",
			id = "saved-test", pane = 7, started = os.time(), status = "running"}}, {}, {})
		finish_history(r)
		review.check("layer navigation: the arriving Run row keeps the saved cursor",
			r.ui.cursor_file == saved and Projects.order(R.ctx(r))[1].file == saved)
		-- The folder's own commands: their first read can end after the history.
		for _, answers in { true, false } do
			runs.set({}, {}, {})
			Past.reset()
			r = restored(saved, {run = true}, "project")
			finish_history(r)
			review.check("layer navigation: a Run cursor waits for its folder's first read", r.ui.cursor_file == saved)
			local text = '{"scripts":{"test":"x"}}'
			local old_run, old_decode = H.tern.process.run, H.tern.json.decode
			H.tern.json.decode = function() return {scripts = {test = "x"}} end
			H.tern.process.run = function(argv, opts, done)
				local from = table.find(argv, runs.READER)
				if from == nil then return old_run(argv, opts, done) end
				local out = ""
				for i = from + 2, #argv do
					out ..= if argv[i] == cwd then "f " .. #text .. " package.json\n" .. text .. "e\n" else "e\n"
				end
				done({status = 0, stdout = if answers then out else ""}, H.cx)
			end
			-- The tick reads, one folder that fails at a time, and ends the wait.
			for _ = 1, 48 do R.tick() end
			H.tern.process.run, H.tern.json.decode = old_run, old_decode
			review.check("layer navigation: " .. (if answers then "the Run row that comes keeps the cursor" else "a folder that cannot be read lets it go"),
				(r.ui.cursor_file == saved) == answers)
		end
		runs.set({}, {}, {})

		Past.reset()
		Layers.merge({git = {[cwd] = {b = "topic", def = false, d = 1, a = 0, t = os.time()}}}, {git = true})
		Layers.reset()
		saved = "layer:git:" .. cwd
		r = restored(saved, {git = true})
		review.check("layer navigation: after a layer reset the history guard still keeps the saved Git cursor",
			r.ui.cursor_file == saved and #Projects.order(R.ctx(r)) == 0)
		Layers.merge({git = {[cwd] = {b = "topic", def = false, d = 1, a = 0, t = os.time()}}}, {git = true})
		finish_history(r)
		review.check("layer navigation: the arriving Git row keeps the saved cursor",
			r.ui.cursor_file == saved and Projects.order(R.ctx(r))[1].file == saved)
		Past.reset()
	end
	do
		local list = scene(nil)
		list.agents, list.places = {}, {{name = "a", cwd = "/work/a"}, {name = "b", cwd = "/work/b"}}
		answer({
			["/work/a"] = {bits = {{text = "A"}}, vals = {n = 1}},
			["/work/b"] = {bits = {{text = "B"}}, vals = {n = 2}},
		})
		local r = setup(list, true)
		r.ui.layer_views[id].shape = "table"
		local old_table = H.tern.ui.table
		H.tern.ui.table = function(_, rows, opts) return {k = "table", p = {rows = rows, selected = opts.selected}} end
		draw(r)
		local order = Projects.order(R.ctx(r))
		r.ui.cursor_file, r.ui.cursor_keys = order[1].file, true
		step(r)
		H.block.key(r, {name = "m", text = "m"}, H.cx)
		local view = H.block.view(r, H.cx)
		local native = Fake.find(view.main, function(n) return n.k == "table" and n.p.selected ~= nil end)
		local menu = Fake.by_key(view.layer, "menu")
		local second = string.match(order[2].file, "^layer:[^:]+:(.*)$")
		check("j selects the second native row and m offers its project page",
			native ~= nil and native.p.selected == native.p.rows[2].id and menu ~= nil and menu.p.active == "page-at=top:" .. second)
		H.block.key(r, {name = "enter"}, H.cx)
		check("Return opens the second row's project, not the first", r.ui.page ~= nil and r.ui.page.name == string.match(second, "([^/]+)$"))
		H.tern.ui.table = old_table
	end
	do
		answer({[cwd] = {bits = {{text = "Report"}}, vals = {n = 1}, tap = {kind = "open", path = "/tmp/layer-report"}}})
		local r = setup(scene("Work"), true)
		r.ui.page = {name = "papyrus"}
		r.ui.layer_views[id].shape = "table"
		local old_table = H.tern.ui.table
		H.tern.ui.table = function(_, rows) return {k = "table", p = {rows = rows}} end
		local root = draw(r)
		local node = Fake.find(root, function(n) return n.k == "table" end)
		check("layer review fixture draws the table while retaining the hidden page", node ~= nil and r.ui.page.name == "papyrus")
		local event = {ev = "select", id = Fake.event_id(root, node, "main"), item = node.p.rows[1].id}
		H.block.event(r, event, H.cx)
		review.check("layer table: a retained hidden page does not block a visible row",
			table.remove(H.opened) == "file:///tmp/layer-report")
		local opens = #H.opened
		r.ui.page = {name = "ledger-app"}
		check("layer review fixture draws the visible page instead of the table", Fake.by_key(draw(r), "pg") ~= nil)
		H.block.event(r, event, H.cx)
		review.check("layer table: a page replacing the table rejects its old row event", #H.opened == opens)
		H.tern.ui.table = old_table
	end
	do
		local r = setup(scene("Work"))
		draw(r)
		r.ui.cursor_file = Projects.order(R.ctx(r))[1].file
		local visits = 0
		r.focus_raw_past = {[cwd] = setmetatable({}, {__iter = function()
			local i = 0
			return function()
				i += 1
				if i > 500 then return nil end
				visits += 1
				return i, {file = "session-" .. i}
			end
		end})}
		r.focus_past = {}
		for _ = 1, 5 do draw(r) end
		review.check("layer navigation: unchanged Focus draws do not scan session records", visits == 0, tostring(visits))
	end
	do
		local alternate = "review-alternate"
		Layers.provider_take(alternate, {simul_layer = 2, label = "Alternate",
			dirs = {[cwd] = {bits = {{text = "Other report"}}}}}, true)
		local r = setup(scene("Work"))
		r.ui.layers[alternate] = true
		draw(r)
		r.ui.cursor_file = "layer:" .. id .. ":" .. cwd
		Layers.provider_drop(id)
		R.refilter(r)
		draw(r)
		review.check("layer navigation: a removed provider repairs to the remaining row",
			r.ui.cursor_file == "layer:" .. alternate .. ":" .. cwd)
		Layers.provider_drop(alternate)
	end
	do
		local HealthLayers = require("../../lib/health_layers")
		local Registry = require("../../lib/registry")
		local old_pane = H.tern.pane
		local live = {}
		H.tern.pane = {list = function() return live end}
		for i, exit in {"registry close", "pane replacement"} do
			local cx = table.clone(H.cx)
			cx.pane = 920 + i
			live = {{pane = H.cx.pane}, {pane = cx.pane}}
			local old = H.block.init(cx, {}, nil)
			R.adopt(old, scene("Work"), os.time())
			old.ui.view, old.ui.pivot, old.ui.layers = "projects", "project", {health = true}
			old.ui.cursor_file = "layer:health:" .. cwd
			draw(old)
			R.perform(old, "pivot", "layer")
			local delayed = H.timers[#H.timers]
			check("closing fixture has a delayed pivot", old.pivot_hold ~= nil and delayed.ms == 40)

			if exit == "registry close" then
				check("closing fixture reports the pane", Registry.report(H.tern, "", cx.pane, old.opened_at + 1))
				local another = table.clone(H.cx)
				another.pane = 930
				live = {{pane = H.cx.pane}, {pane = another.pane}}
				H.block.init(another, {}, nil) -- Publish the registry without reopening the closed pane.
				local blocks = H.values[C.BLOCKS_KEY]
				check("closing fixture removes the pane from the registry",
					blocks ~= nil and not table.find(blocks.panes, cx.pane) and not table.find(blocks.excess, cx.pane))
			else
				H.block.init(cx, {}, nil)
			end

			local answer_health = HealthLayers.HEALTH.answer
			local reads = 0
			HealthLayers.HEALTH.answer = function(input)
				if input.ui == old.ui then reads += 1 end
				return answer_health(input)
			end
			delayed.fn()
			HealthLayers.HEALTH.answer = answer_health
			review.check("layer lifetime: a delayed pivot cannot restart Health after " .. exit, reads == 0, tostring(reads))
		end
		H.tern.pane = old_pane
	end
	Layers.provider_drop(id)
	review.done()
end
function Cases.appearance_confirmation(R)
	local saved,get=H.values.settings,H.tern.kv.get
	local r,now=R.init(H.cx,nil),os.time()
	local project="ledger-app"
	R.adopt(r,scene(nil),now)
	local function queue(patch)
		patch.project=project
		assert(R.commit_map(r,"appearance",patch))
		return r.outbox[#r.outbox].id
	end
	local function no_read(fn)
		H.tern.kv.get=function(k) if k=="settings" then error("settings unavailable") end; return get(k) end
		fn()
		H.tern.kv.get=get
	end
	local function act(roster,name,value) R.perform(roster,name,value,nil,nil) end
	local function save_title(roster,text)
		act(roster,"page-title")
		local draft=roster.ui.page.edit
		TextEdit.set(draft.title,text)
		act(roster,"page-field-done")
		return draft,roster.outbox[#roster.outbox].id
	end
	H.values.settings={colors={[project]=2}}
	R.sync(r,now)
	r.ui.page={name=project}

	-- Two real roster pages open before either gets a new shared read.
	local cx=table.clone(H.cx); cx.pane+=100
	local other=R.init(cx,nil)
	R.adopt(other,scene(nil),now); R.sync(other,now); other.ui.page={name=project}
	act(other,"page-appearance")
	local title,first=save_title(r,"First")
	act(other,"page-kind","icon"); act(other,"page-icon","star")
	local a=r.outbox[#r.outbox].payload.value
	local b=other.outbox[#other.outbox-1].payload.value
	local c=other.outbox[#other.outbox].payload.value
	check("independent pages send only the field each tap names",a.project==b.project and a.label=="First" and a.kind==nil and a.color==nil
		and b.label==nil and b.color==nil and b.kind=="icon" and b.icon==nil and c.icon=="star" and c.kind==nil and #other.outbox==2)
	check("a queued save keeps the menu open and its field left",r.ui.page.edit==title and title.field==nil)

	-- Closing the menu does not touch the queued action. A second, disjoint
	-- patch from this roster must not hide the earlier title.
	act(r,"page-edit-close")
	check("closing the menu writes nothing more",not r.ui.page.edit and #r.outbox==1)
	act(r,"page-appearance")
	local second=queue({kind="icon",icon="star"})
	R.sync(r,now)
	check("queued disjoint patches both stay visible on a stale read",r.settings.display_names[project]=="First" and r.settings.mark_icons[project]=="star")
	R.absorb(r,second,{status="done"})
	check("a done patch leaves the open menu alone",r.ui.page.edit~=nil)
	act(r,"page-appearance")
	no_read(function() R.sync(r,now) end)
	check("a failed read cannot confirm either patch",#r.pending_appearance==2)
	H.values.settings={colors={[project]=2},mark_icons={[project]="star"},mark_kinds={[project]="icon"}}
	for _,rec in table.clone(other.outbox) do R.absorb(other,rec.id,{status="done"}) end
	R.sync(other,now)
	check("the other roster confirms its own mark and keeps its menu",other.ui.page.edit~=nil and #other.pending_appearance==0)
	R.sync(r,now)
	check("a matching sparse read confirms only its own patch",#r.pending_appearance==1 and r.pending_appearance[1].id==first
		and r.settings.display_names[project]=="First")
	R.absorb(r,first,{status="failed"})
	check("the older failure rolls back only its fields",#r.pending_appearance==0 and r.settings.display_names[project]==nil
		and r.settings.mark_kinds[project]=="icon")

	local denied,id=save_title(r,"Keep this draft")
	local cursor=denied.title.cursor
	no_read(function() R.absorb(r,id,{status="refused",detail="name limit reached"}) end)
	check("a refusal rolls back immediately and keeps the typed name",r.ui.page.edit==denied
		and denied.title.text=="Keep this draft" and denied.title.cursor==cursor and r.settings.display_names[project]==nil)
	act(r,"page-field-done")
	local retry=r.outbox[#r.outbox].id
	R.absorb(r,id,{status="done"})
	check("⏎ sends a refused name again and late success leaves the menu",retry~=id and r.ui.page.edit==denied
		and r.outbox[#r.outbox].payload.value.label=="Keep this draft")
	H.values.settings.display_names={[project]="Keep this draft"}
	R.sync(r,now)
	check("a matching read before done cannot confirm the retry",#r.pending_appearance==1)
	R.absorb(r,retry,{status="done"}); R.sync(r,now)
	check("the matching done and read finish the retry",#r.pending_appearance==0)
	act(r,"page-appearance")

	local older=queue({label="Old",color=3})
	local newer=queue({label="New"})
	R.absorb(r,newer,{status="done"})
	H.values.settings.display_names={[project]="New"}
	R.sync(r,now)
	check("a newer confirmation cannot revive an older overlapping field",r.settings.display_names[project]=="New" and r.settings.colors[project]==3
		and #r.pending_appearance==1 and r.outbox[1].payload.value.label=="Old")
	R.absorb(r,older,{status="failed"})
	check("an older rejection retains the newer name",r.settings.display_names[project]=="New" and r.settings.colors[project]==2)

	local timed,late=save_title(r,"Late")
	local expiry=r.pending_appearance[1].expires
	no_read(function() R.sync(r,expiry) end)
	check("a timeout with no settings read keeps the typed name",r.ui.page.edit==timed and timed.title.text=="Late"
		and #r.pending_appearance==0 and #r.outbox==0 and r.settings.display_names[project]=="New")
	act(r,"page-field-done")
	local final=r.outbox[#r.outbox].id
	check("the timed-out name can retry",final and final~=late)
	local elsewhere={name="other",edit={title={text="untouched"}}}
	r.ui.page=elsewhere; r.frame.focus="other-field"
	R.absorb(r,final,{status="done"})
	check("a late result cannot steal a different page or its focus",r.ui.page==elsewhere and elsewhere.edit.title.text=="untouched" and r.frame.focus=="other-field")
	R.sync(r,r.pending_appearance[1].expires)
	check("a done patch without a matching read also expires",#r.pending_appearance==0 and r.settings.display_names[project]=="New")
	-- Done releases the outbox entry before a settings read confirms it. That
	-- gap must not allow an unbounded number of optimistic patches.
	for i=1,C.LIMIT.out_records do
		assert(R.commit_map(r,"appearance",{project="bounded-"..i,label="Visible"}))
		R.absorb(r,r.outbox[#r.outbox].id,{status="done"})
	end
	check("unconfirmed patches stay within the outbox limit",#r.outbox==0 and #r.pending_appearance==C.LIMIT.out_records
		and not R.commit_map(r,"appearance",{project="overflow",label="Over"}))
	H.values.settings=saved
end
function Cases.boundaries(R)
	local function fresh(list)
		local r=R.init(H.cx,nil)
		R.adopt(r,list or scene("Work"),os.time())
		r.ui.open=nil; r.ui.sheet=nil; r.ui.editing=nil
		return r,r.ui
	end
	local function act(r,name,value) R.perform(r,name,value,nil,nil) end
	Past.set({["/work/empty-dev"]={{file="visible.jsonl",title="visible history",at=1}},
		["/personal/empty-pim"]={{file="hidden.jsonl",title="hidden history",at=1}}})
	Layers.set({git={},forge={},providers={},have={forge=false},repos={
		{n="visible-repo",c="/work/repo",t=0},{n="left-out",c="/work/out",t=os.time()},
		{n="hidden-repo",c="/personal/repo",t=os.time()}}})
	local r,u=fresh()
	u.editing=102; R.ctx(r)
	check("engagement refresh rebuilds scoped keyboard order",#r.order.needs==3)
	u.editing=nil
	local ctx=R.ctx(r)
	check("ctx past hides excluded folder",ctx.past["/personal/empty-pim"]==nil and ctx.past["/work/empty-dev"]~=nil)
	local SpheresEditor=require("../../lib/spheres_editor")
	local file=r.list.focus_spheres_file
	local editor_io={getenv=H.tern.getenv,now=H.tern.now,fs={exists=function() return true end,read=function() return file end},plugin_dir="."}
	SpheresEditor.use(editor_io)
	-- Deletes and Undo from the real list, through the merge the window uses.
	for _,way in {"delete","clear"} do
		local before=H.values.settings
		local rows={}
		for id=1,3 do rows[id]={label="Twin",prompt="same",when={"turn"},extra={id=id}} end
		H.values.settings={actions=rows}
		local q=H.block.init(H.cx,{},nil)
		R.adopt(q,scene("Work"),os.time())
		local ui=q.ui
		act(q,"sheet-settings"); act(q,"settings-page","2")
		local function remove()
			if way=="delete" then act(q,"qa-del","1"); return end
			act(q,"qa-edit","1")
			local edit=Route.extra(ui.sheet).edit
			TextEdit.set(edit.label,""); TextEdit.set(edit.prompt,"")
			act(q,"sheet-change")
		end
		local function land()
			for _,record in table.clone(q.outbox) do
				if record.act~="settings" then continue end
				local sent,stored=copy(record.payload),copy(H.values.settings)
				C.apply_list(stored,"actions",sent.value,sent.base,sent.change)
				H.values.settings=stored
				R.absorb(q,record.id,{status="done",gen=record.gen,at=os.time()})
				R.sync(q,os.time())
			end
			return H.values.settings.actions
		end
		-- The second goes before the window answers the first.
		remove(); remove()
		local left=land()
		check(way.." keeps the metadata of the action that stays",#left==1 and left[1].extra.id==3)
		act(q,"qa-undo")
		local back=land()
		check("Undo of a "..way.." restores that action's metadata",#back==2 and back[1].extra.id==2 and back[2].extra.id==3)
		H.values.settings=before
	end
	do
		local before=H.values.settings
		local rows={{label="Twin",prompt="same",extra=1},{label="Twin",prompt="same",extra=2}}
		H.values.settings={actions=rows}
		local function settings()
			local q=H.block.init(H.cx,{},nil)
			R.adopt(q,scene("Work"),os.time())
			act(q,"sheet-settings"); act(q,"settings-page","2")
			return q
		end
		local function apply(q)
			local record=q.outbox[#q.outbox]
			local sent=copy(record.payload)
			C.apply_list(H.values.settings,"actions",sent.value,sent.base,sent.change)
			R.absorb(q,record.id,{status="done",gen=record.gen,at=os.time()})
			R.sync(q,os.time())
		end
		local a,b=settings(),settings()
		act(a,"qa-del","1"); act(b,"qa-del","2")
		apply(a)
		local ok,why=pcall(apply,b)
		check("a stale deletion of the other twin fails",not ok and why=="the list changed in another window"
			and #H.values.settings.actions==1 and H.values.settings.actions[1].extra==2)
		for i=3,C.LIMIT.actions+1 do rows[i]={label="Go",prompt="go",extra=i} end
		table.insert(rows,2,{future=true})
		H.values.settings={actions=rows}
		local q=settings()
		act(q,"qa-defaults"); apply(q)
		check("defaults replace even the rows past the limit",require("../../lib/kv").equal(H.values.settings.actions,C.ACTIONS))
		act(q,"qa-undo"); apply(q)
		check("Undo restores skipped rows, overflow and extensions in order",require("../../lib/kv").equal(H.values.settings.actions,rows))
		H.values.settings.actions[1].extra=string.rep("x",C.LIMIT.actions_bytes)
		q=settings()
		local pending=#q.outbox
		act(q,"qa-defaults")
		check("a reset too large to undo keeps the list",not q.ui.sheet.reset and q.settings.actions[1].label=="Twin" and #q.outbox==pending)
		H.values.settings=before
	end
	local saved=H.values.settings
	H.values.settings={}
	u.view="projects"; u.layers={repos=true,git=true}
	R.look(r)
	check("the old Repos chip alone does not request discovery",not Layers.wanted().repos and not R.ctx(r).repo_projects)
	u.sheet=Route.sheet("settings"); Route.extra(u.sheet).page=4
	R.look(r)
	check("Settings › Projects does not turn Discovery on", not Layers.wanted().repos and not R.ctx(r).repo_projects)
	local actions=#r.outbox
	act(r,"bx-start")
	local setup=Route.extra(u.sheet).form
	check("Start opens a draft in home without sending it",u.sheet.kind=="new" and setup.cwd=="/test"
		and string.find(setup.prompt.text,"spheres.json",1,true)~=nil and #r.outbox==actions)
	u.sheet=nil
	R.look(r)
	check("Discovery stays off after leaving Settings",not Layers.wanted().repos)
	file=string.sub(file,1,-2)..',"editors":{"simul":{"repo-in:/work/repo":true,"repo-out:/work/out":true}}}'
	H.values.settings={discovery="30"}
	H.clock+=2000
	R.look(r)
	ctx=R.ctx(r)
	local on,dirs=Layers.wanted()
	check("chosen repositories get facts; excluded ones do not",on.repos and table.find(dirs,"/work/repo") and not table.find(dirs,"/work/out"))
	check("the context contains the chosen repository in focus",#ctx.repo_projects==1 and ctx.repo_projects[1].n=="visible-repo")
	local text=Fake.text(Projects.render(ctx))
	check("repo projects respect focus and the folder switches",string.find(text,"visible-repo",1,true)~=nil and not string.find(text,"hidden-repo",1,true) and not string.find(text,"left-out",1,true))
	check("the repo project page opens",Page.project(ctx,"visible-repo").cwd=="/work/repo")
	do
		local linked = [[{"version":2,"spheres":[{"name":"base","discover":"none"},{"name":"dev","projects_folder":"/work"}],
			"editors":{"simul":{"based_on":{"dev":{"sphere":"base"}}}}}]]
		local resolve
		SpheresEditor.use({getenv=H.tern.getenv,now=H.tern.now,plugin_dir=".",
			fs={exists=function() return true end,read=function() return linked end},
			run=function(argv,_,done) assert(argv[#argv]=="--resolve"); resolve=done end})
		R.look(r)
		check("the repository is in view before its sphere inherits Discovery",Page.project(R.ctx(r),"left-out")~=nil)
		local policy = string.gsub(linked, '"/work"', '"/work","discover":"none"')
		resolve({status=0,stdout=policy,stderr=""})
		R.look(r)
		check("resolving a link applies Discovery without a file edit or a new repository list",Page.project(R.ctx(r),"left-out")==nil)
		SpheresEditor.use(editor_io)
		R.look(r)
	end
	act(r,"choice","discovery:off")
	check("explicit Off immediately stops discovery",not Layers.wanted().repos and not R.ctx(r).repo_projects)
	H.values.settings=saved
	SpheresEditor.use(nil)
	u.sheet=Sessions.open({ui=u,past=Past.view(os.time())},"/personal/empty-pim")
	check("sessions consumer keeps engaged folder",#Sessions.list(R.ctx(r),u.sheet)==1)
	u.sheet=nil
	check("sessions consumer hides folder after close",R.ctx(r).past["/personal/empty-pim"]==nil)
	u.cursor.projects=102; u.open=102; u.open_in_projects=true
	R.refilter(r)
	check("project cursor survives hidden agent",u.cursor.projects==102)
	u.cursor.projects=nil; u.cursor_file="hidden.jsonl"
	R.refilter(r)
	check("project cursor survives hidden session",u.cursor_file=="hidden.jsonl")

	r,u=fresh(); u.open=102; u.cursor.needs=102
	TextEdit.set(Search.buffer(u),"Pick")
	R.refilter(r)
	check("refilter retains focus-hidden open card during search",u.open==102)
	R.adopt(r,scene("Work"),os.time())
	check("adopt retains focus-hidden open card during search",u.open==102)
	r,u=fresh(); u.open=101; u.cursor.needs=101
	TextEdit.set(Search.buffer(u),"Pick"); R.refilter(r)
	u.resumes={["resumed.jsonl"]={pane=102,at=os.time()}}
	R.resumes(r,os.time())
	check("hidden resume does not select target",u.open==101 and u.resumes["resumed.jsonl"]==nil)
	check("hidden resume keeps search",Search.buffer(u).text=="Pick")
	r,u=fresh(); u.open=102; u.view="agents"; r.frame.reveals={}
	R.frame(r,{C.path_card("needs",102)},nil,"nearest")
	check("hidden reveal keeps requested alignment",r.frame.reveals[1].align=="nearest")
	r,u=fresh(); u.open=102; u.cursor.needs=102
	act(r,"view-projects")
	u.cursor.projects=101
	act(r,"view-agents")
	check("back from Projects reveals the visible cursor when Focus hides the open card",
		u.open==102 and u.cursor.needs==101 and #r.frame.reveals==1 and r.frame.reveals[1].path==C.path_card("needs",101))
	r,u=fresh(); u.open=101
	local opened=#H.opened
	act(r,"jump","102")
	local jumped=false
	for i=opened+1,#H.opened do if C.parse_jump(H.opened[i])~=nil then jumped=true end end
	check("hidden jump sends no jump URL",not jumped)
	do
		-- A tap in the Mac's window goes by the link, one on the phone by Tern's `focus`.
		local clients=require("../../lib/return_key").clients
		local was,run,cli=clients.kinds,H.tern.process.run,H.values.tern
		local runs,answer={},{status=0,stdout="",stderr=""}
		H.tern.process.run=function(argv,_,done) table.insert(runs,table.concat(argv," ")); done(answer,H.cx) end
		H.values.tern="/opt/tern"; clients.kinds={[1]="window",[7]="remote"}
		r=H.block.init(H.cx,{},nil)
		local function jumps() -- the panes of the jump links; an action opens a link of its own
			local out={}
			for _,url in H.opened do local to=C.parse_jump(url); if to~=nil then table.insert(out,to) end end
			return table.concat(out," ")
		end
		local function tap(client,value)
			R.adopt(r,scene("Work"),os.time())
			table.clear(runs); H.opened={}
			H.block.event(r,{ev="action",id="main.app",act="jump",value=value,client=client},H.cx)
			return #runs,jumps()
		end
		local ran,links=tap(1,"101")
		check("a jump from the Mac's window opens the link alone",ran==0 and links=="101",links)
		ran,links=tap(7,"101")
		check("a jump from the phone focuses the pane, without a link",ran==2 and links=="" and runs[1]=="/opt/tern focus 101 --window ",tostring(runs[1]))
		check("the pane opened on the phone has a way back",r.way_back~=nil and r.way_back.pane==101)
		H.block.event(r,{ev="action",id="main.app",act="nothing",client=7},H.cx)
		check("your next tap in Simul ends it",r.way_back==nil)
		ran,links=tap(7,"102")
		check("a hidden agent's jump from the phone does nothing",ran==0 and links=="")
		answer={status=1,stdout="",stderr="block 101 is in no tab\n"}
		tap(7,"101")
		check("the roster says why the pane did not open",r.ui.notice~=nil and string.find(r.ui.notice.text,"block 101 is in no tab",1,true)~=nil)
		check("a pane that did not open has no way back",r.way_back==nil)
		r.ui.notice=nil; answer={status=0,stdout="",stderr=""}
		table.clear(runs); H.opened={}
		require("../../lib/queue_open").consume(r,{pane=102,at=2^50,time=os.time()})
		check("Hyper+A on the Mac goes by the link also after a tap on the phone",#runs==0 and jumps()=="102",jumps())
		-- An agent of another window: that window's key.
		R.adopt(r,scene("Work"),os.time())
		Model.by_pane(r.list.agents,101).window="2"
		table.clear(runs); H.opened={}
		H.block.event(r,{ev="action",id="main.app",act="jump",value="101",client=7},H.cx)
		check("another window's agent is focused in its window",runs[1]=="/opt/tern focus 101 --window 2",tostring(runs[1]))
		-- ⏎ on the open card: Tern names no client on a key.
		local cols,rows=H.cx.cols,H.cx.rows
		local function enter(client)
			R.adopt(r,scene("Work"),os.time())
			H.block.event(r,{ev="action",id="main.app",act="nothing",client=client},H.cx)
			r.ui.view,r.ui.open,r.ui.cursor.needs,r.ui.editing="agents",101,101,nil
			table.clear(runs); H.opened={}
			H.block.key(r,{name="enter"},H.cx)
			return #runs,jumps()
		end
		H.cx.cols,H.cx.rows=45,42
		local phone=clients.phone; clients.phone=true
		ran,links=enter(1)
		check("⏎ in a narrow Mac pane opens the link, with a phone attached",ran==0 and links=="101",ran.." "..links)
		ran,links=enter(7)
		check("⏎ after a tap on the phone focuses the pane",ran==2 and runs[1]=="/opt/tern focus 101 --window " and links=="",ran.." "..links)
		H.cx.cols,H.cx.rows,clients.phone=cols,rows,phone
		clients.kinds,H.tern.process.run,H.values.tern=was,run,cli
	end
	r,u=fresh(); u.open=101
	u.view="projects"
	act(r,"row-open","102")
	check("hidden row-open leaves selected card and view",u.open==101 and u.view=="projects")

	do
		-- A new agent whose card the shown spheres hide: a notice is its only sign.
		for _,late in {false,true} do for _,pane in {101,102} do
			r,u=fresh(); u.notice=nil
			local list=scene("Work")
			if late then
				local without=scene("Work")
				for i=#without.agents,1,-1 do if without.agents[i].pane==pane then table.remove(without.agents,i) end end
				R.adopt(r,without,os.time())
			else R.adopt(r,list,os.time()) end
			table.insert(r.outbox,{id="st",gen=u.gen,act="start",at=os.time(),payload={cwd="/work",prompt="go"}})
			R.absorb(r,"st",{status="done",gen="window",at=os.time(),detail=tostring(pane)})
			if late then check("no word before the agent shows",u.notice==nil); R.adopt(r,list,os.time()) end
			check("a start of "..pane.." says when its card is hidden, and only then",(u.notice~=nil and string.find(u.notice.text,"hide its card",1,true)~=nil)==(pane==102),tostring(u.notice and u.notice.text))
		end end
	end
	do
		-- A close in the projects view hands the cursor to the next line, not to
		-- the view's first, also when no list came since the view or a fold changed.
		for _,how in {"view","unfold"} do
			r,u=fresh(); u.view="agents"; u.layer_views={agents={row={"-lines"}}}; R.adopt(r,scene(nil),os.time())
			if how=="unfold" then u.folded={} for _,p in Model.projects(R.ctx(r).list,os.time()) do u.folded[p.name]=true end end
			act(r,"view-projects")
			if how=="unfold" then for name in table.clone(u.folded) do act(r,"fold","p:"..name) end end
			local before=Projects.order(R.ctx(r))
			local at=0
			for i,line in before do if line.pane~=nil then at=i end end
			local last,near=before[at],before[at+1] or before[at-1]
			check(how..": the projects view has lines to leave",at>1 and near~=before[1],tostring(at))
			u.cursor.projects,u.cursor_file=last.pane,nil
			act(r,"sheet-close",tostring(last.pane))
			local after=Projects.order(R.ctx(r))
			check(how..": a close in projects selects the nearest line",#after==#before-1 and u.cursor.projects==near.pane and u.cursor_file==near.file,tostring(u.cursor.projects or u.cursor_file))
		end
	end
	r,u=fresh(); act(r,"sheet-restart")
	check("restart review excludes hidden outdated agent",#Route.extra(u.sheet).targets==0)
	r,u=fresh(); act(r,"fold","p:papyrus")
	check("fold cannot target excluded project",not u.folded or not u.folded.papyrus)
	do
		r,u=fresh()
		u.view="projects"; u.layer_views={agents={head={"new"},row={"-lines","session"}}}
		local target={n="target",c="/work/target.v2 %",t=0}
		local earlier={n="aaa",c="/work/earlier",t=0}
		local function publish(mode,repos)
			local list=scene(mode)
			list.folder_spheres[target.c],list.folder_spheres[earlier.c]={"dev"},{"dev"}
			r.raw_repo_projects=repos
			R.adopt(r,list,os.time())
		end
		local function plus_event()
			local root=Projects.render(R.ctx(r))
			for _,card in Fake.by_class(root,"ar-pbox") do
				local plus=Fake.by_key(card,"plus")
				if plus and Fake.act(plus)=="new-here="..target.c then
					local overlay=Fake.by_class(card,"ar-pnew")[1]
					return Fake.event_id(root,Fake.by_key(overlay,"editor"),"main.app.body.projects")
				end
			end
			return nil
		end
		publish("Work",{target})
		local event=assert(plus_event())
		publish("Work",{earlier,target})
		local moved=assert(plus_event())
		check("discovery moves the tapped card to a different index",string.match(event,"%.p(%d+)%.")~=string.match(moved,"%.p(%d+)%."))
		R.focus(r,event)
		check("delayed focus opens the tapped folder after reorder",u.sheet and Route.extra(u.sheet).form.cwd==target.c)
		u.sheet=nil
		publish("Work",{earlier})
		R.focus(r,event)
		check("delayed focus ignores a removed repository",not u.sheet)
		publish("Personal",{earlier,target})
		R.focus(r,event)
		check("delayed focus ignores a repository outside the visible sphere",not u.sheet)
		publish("Work",{earlier,target})
		u.search_open=true
		TextEdit.set(Search.buffer(u),"ledger-app")
		R.refilter(r)
		R.focus(r,event)
		check("delayed focus leaves search open when it hides the target",not u.sheet and u.search_open)
	end

	do
		local r, u = fresh(scene(nil))
		r.settings.display_names = { ["ledger-app"] = "empty-dev desk" }
		act(r,"sheet-new")
		local extra = Route.extra(u.sheet)
		TextEdit.set(extra.filter,"empty-dev")
		local form = require("../../lib/v_new").form(R.ctx(r))
		local picked = assert(Fake.find(form,function(n) return n.p.title == "New agent in /work/ledger-app" end))
		local field = Fake.by_class(picked,"ar-naf-tap")[1]
		local event = Fake.event_id(form, Fake.by_key(field, "editor"), "main.app.new")
		r.settings.display_names = {}
		R.focus(r,event)
		check("a tap on a removed search result does not open the folder now in its place",extra.step==1)
		r.settings.display_names = { ["ledger-app"] = "empty-dev again" }
		R.focus(r,event)
		check("the same tap opens its own folder while it still matches",extra.step==2 and extra.form.cwd=="/work/ledger-app")
	end

	local mixed=scene("Work")
	mixed.agents[1].project="ledger-app"
	r,u=fresh(mixed)
	do
		local before=#H.timers
		act(r,"dismiss-all","p:101,102:ledger-app")
		check("project dismiss leaves hidden member",r.leaving_at[102]==nil and r.leaving_at[101]~=nil)
		for i=before+1,#H.timers do
			if H.timers[i].ms==270 then H.timers[i].fn() end
		end
		local targets={}
		for _,record in r.outbox do
			if record.act=="dismiss" then table.insert(targets,record.pane) end
		end
		check("project dismiss sends only the visible target",#targets==1 and targets[1]==101)
	end
	do
		r,u=fresh(scene(nil))
		R.select(r,101)
		local before=#H.timers
		act(r,"dismiss","102")
		R.adopt(r,scene("Work"),os.time())
		H.block.view(r,H.cx)
		check("Focus hides the card during its slide",not contains(R.ctx(r).list,102))
		for i=before+1,#H.timers do
			if H.timers[i].ms==270 then H.timers[i].fn() end
		end
		local sent=false
		for _,record in r.outbox do
			if record.act=="dismiss" and record.pane==102 then sent=true end
		end
		check("a change of Focus does not cancel a dismissal",sent)
	end
	r,u=fresh()
	u.lane="idle"; u.cursor.idle=nil; u.open=nil
	act(r,"tier-next")
	check("idle tier navigation cannot select hidden card",u.open==nil)
	local idle=scene("Work"); idle.agents[8].snoozed=true; idle.agents[9].spheres={"dev"}
	r,u=fresh(idle); u.lane="idle"; u.cursor.idle=nil; u.open=nil
	act(r,"tier-next")
	check("idle navigation skips hidden earlier tier",u.open==109)

	r,u=fresh(scene(nil)); u.open=101
	local hooks={api=H.tern,confirm=function() end,refresh=R.refilter}
	check("undo fixture holds hidden target",Close.hold(r,{kind="close",pane=102,title="held"},102,hooks))
	R.adopt(r,scene("Work"),os.time()); u.open=101
	act(r,"close-undo","102")
	check("undo retains hidden target without selecting it",u.open==101 and not Close.held(r,102))

	-- A closing worker still sets its crew's place on screen: K goes there.
	do
		local now=os.time()
		local crewed=scene(nil)
		local function set(pane,values)
			local a=Model.by_pane(crewed.agents,pane)
			for _,key in {"cache","snoozed","dismissed","dismissed_at","reports_to","own_lane"} do a[key]=nil end
			a.lane,a.state="idle","idle"
			for key,value in values do a[key]=value end
		end
		local lineage={parent_session="lead-108",parent_pane=108,reports_to="parent",spawn_id="w",at=now-6000}
		set(106,{since=now-4000,crew=108,hidden_in_crew=true,reports_to="parent",lineage=lineage})
		set(107,{since=now-10,crew=108,hidden_in_crew=true,reports_to="parent",lineage=lineage})
		set(108,{since=now-5000,crew=108,omp_session="lead-108",cache={deadline=now+1800,ttl=3600}})
		set(110,{since=now-100,cache={deadline=now+1800,ttl=3600}})
		set(109,{since=now-9000})
		crewed.crews={{root=108,members={108,106,107},lane="idle",needs={},
			edges={{from=108,to=106,at=now-6000,awaits=true},{from=108,to=107,at=now-6000,awaits=true}}}}
		r,u=fresh(crewed); u.lane="idle"; u.open=109; u.cursor.idle=109
		check("a worker's close waits for its undo time",Close.hold(r,{kind="close",pane=107,title="worker"},107,hooks))
		local drawn=Model.lane(R.ctx(r).list,"idle")
		check("the crew keeps its place while its worker closes",drawn[1].pane==108 and drawn[2].pane==110)
		act(r,"tier-prev")
		check("K opens the first card drawn, not another order's",u.open==108,tostring(u.open))
		set(110,{since=now-1,cache={deadline=now+1800,ttl=3600}})
		r,u=fresh(crewed); u.lane="idle"; u.open=109; u.cursor.idle=109
		check("the first card's close waits for its undo time",Close.hold(r,{kind="close",pane=110,title="first"},110,hooks))
		u.open=109; u.cursor.idle=109
		act(r,"tier-prev")
		check("K skips a card that closes",u.open==108,tostring(u.open))
	end

	local before=scene("Work")
	before.agents[1].lane="working"
	r,u=fresh(before); r.arrived_at={}
	R.adopt(r,scene("Work"),os.time())
	check("hidden arrival creates no animation",r.arrived_at[102]==nil)
	-- Both refresh sides use the current view, including its projected counts.
	before=scene("Work"); before.agents[1].spheres={"pim"}
	r,u=fresh(before); r.bumped_at={}
	local after=scene("Work"); after.agents[1].spheres={"dev"}
	R.adopt(r,after,os.time())
	check("newly visible need increments count animation",r.bumped_at.needs~=nil)
	Past.set({}); Layers.reset()
	local failures={}
	for _,run in {Cases.crew_regression,Cases.new_regression,Cases.form_states,Cases.override_actions,Cases.override_surfaces,Cases.controls_native,Cases.find_spheres,Cases.side_question,Cases.palette,Cases.held_sends} do
		local ok,err=pcall(run,R)
		if not ok then table.insert(failures,tostring(err)); print("REGRESSION "..tostring(err)) end
	end
	assert(#failures==0,table.concat(failures,"\n"))
end

function Cases.side_question(R)
	local function card(program, state)
		local list = scene(nil)
		local a = list.agents[2]
		a.program, a.state = program, state
		if state == "working" then a.lane = "working" end
		a.cache = { tone = "cold" }
		a.omp_session, a.session_file = "session", "/work/session.jsonl"
		a.compaction = { id = "c1", method = "remote", reason = "idle", at = os.time()-600,
			before = 60000, after = 9000, goals = {}, user_since = 0, undo = "ok" }
		if state == "waiting_input" then
			a.dialog = { question = "Choice?", options = {}, live = { step = "custom", multi = false, other = true } }
		end
		-- The block reads the window's stored list before any card can submit.
		list = assert(Model.read(list))
		a = assert(Model.by_pane(list.agents,a.pane))
		check("the card receives its program from the window",a.program == program)
		local r = R.init(H.cx,nil)
		R.adopt(r,list,os.time())
		return r, a, (require("../../lib/field").of(r.ui,a,os.time()))
	end
	local function submitted(r,d)
		for _,record in r.outbox do
			if record.id == d.id then return record end
		end
		return nil
	end
	local question = " \t?  why now?  "
	for _,state in {"idle","working","waiting_input"} do
		local r,a,d = card("omp",state)
		TextEdit.set(d.buf,question)
		R.perform(r,"send",tostring(a.pane),nil,nil)
		local record = submitted(r,d)
		local mode = if state == "working" then "steer" else nil
		check(state.." card sends without a cold hold or queue choice",record ~= nil and record.pane == a.pane
			and record.act == (if state == "waiting_input" then "answer" else "send")
			and record.payload.mode == mode and not r.ui.choosing and not d.after_turn)
		check(state.." draft and submitted text stay literal",d.buf.text == question and record.payload.text == question)
	end
	local r,a,d = card("claude","working")
	TextEdit.set(d.buf,question)
	R.perform(r,"send",tostring(a.pane),nil,nil)
	check("a non-omp card asks how to send its literal question",r.ui.choosing == a.pane and d.state == "draft")
	r,a,d = card("omp","working")
	TextEdit.set(d.buf,"keep my draft")
	r.settings.actions = {{label="ask",prompt=question,when={"working"},mode="after"}}
	R.select(r,a.pane)
	R.perform(r,"quick",require("../../lib/v_quick").tap(a,1,r.settings.actions[1]),nil,nil)
	-- perform also requests the open card's transcript. Use the send's own record.
	local quick = submitted(r,d)
	check("the quick question sends its own prompt",quick ~= nil and quick.act == "send"
		and quick.pane == a.pane and quick.payload.text == question,H.tern.json.encode(r.outbox))
	check("the quick question overrides after-turn delivery",quick.payload.mode == "steer",tostring(quick.payload.mode))
	check("the quick question keeps the draft and button",d.quick == 1 and d.buf.text == "keep my draft",H.tern.json.encode(d))
	r,a,d = card("omp","idle")
	a.reason = { kind="asks", source="classifier", requests={{ quote="Which token?", kind="decide", answer="choice", options={"?help", "quit"} }} }
	local Asks = require("../../lib/asks")
	local key = Asks.pick_key(Asks.items(a)[1],1)
	local Cold = require("../../lib/v_cold")
	local hold, delayed = Cold.hold, nil
	Cold.hold = function(_,_,_,send) delayed=send; return true end
	TextEdit.set(d.buf,"keep this text")
	R.perform(r,"quick-opt",a.pane..":1:"..key,nil,nil)
	Cold.hold = function() return false end
	if delayed then delayed("?help") end
	Cold.hold = hold
	local option = submitted(r,d)
	check("a proposed option stays literal after a cold hold",
		delayed ~= nil and option ~= nil and option.payload.literal == true and option.payload.text == "?help" and d.buf.text == "keep this text")
end

function Cases.crew_regression(R)
	local list=scene("Work")
	local root,hidden=list.agents[2],list.agents[1]
	root.crew=101; root.own_lane=root.lane
	hidden.crew=101; hidden.hidden_in_crew=true
	list.crews={{root=101,members={101,102},needs={102},lane="needs",edges={{from=101,to=102}}}}
	local r=R.init(H.cx,nil); R.adopt(r,list,os.time())
	local u=r.ui; u.view="agents"; u.open=101; u.crew_pick={[101]=102}
	R.ctx(r)
	local active=u.crew_active
	R.focus(r,C.path_card("needs",101)..".reply.editor")
	check("crew field routes to drawn root",u.editing==101 and active~=102,"editing="..tostring(u.editing)..", active="..tostring(active))
	u.editing=nil; u.crew_pick={[101]=101}
	R.perform(r,"crew-step","101:101",1,nil)
	check("crew navigation never picks hidden member",u.crew_pick[101]~=102 and u.crew_active~=102)
	u.editing=nil; u.crew_pick={[101]=102}; u.open=101
	R.adopt(r,copy(list),os.time())
	check("adopt keeps hidden crew member inactive",u.crew_active~=102)
	u.editing=nil; u.crew_pick={[101]=102}; u.open=101
	R.select(r,102,"start")
	check("scoped selection refuses hidden crew member",u.crew_active~=102 and u.open==101)
	u.crew_pick={[101]=102}
	R.send(r,101,"fixture message",nil)
	check("visible reply preserves hidden crew pick",u.crew_pick[101]==102)
	check("reply consumer sends visible identity",r.outbox[#r.outbox].pane==101)
	u.crew_pick={[101]=102}
	R.perform(r,"dismiss","101",nil,nil)
	check("visible dismissal preserves hidden crew pick",u.crew_pick[101]==102)
	-- A visible member whose root is hidden becomes its own card.
	list=copy(list); list.agents[2].spheres={"pim"}; list.agents[1].spheres={"dev"}
	r=R.init(H.cx,nil); R.adopt(r,list,os.time())
	check("member field path uses projected card",R.card(r,list.agents[1])==C.path_card("needs",102))
	do
		local raw = scene("Work")
		local lead, worker = raw.agents[1], raw.agents[2]
		lead.omp_session, worker.omp_session = "lead", "worker"
		worker.reports_to, worker.lineage = "parent", {parent_session="lead"}
		require("../../lib/links").project(raw,{})
		local solo = R.init(H.cx,nil)
		solo.ui.view = "agents"
		R.adopt(solo,raw,os.time())
		R.select(solo,worker.pane,"start")
		local path = C.path_card("needs",worker.pane)
		R.focus(solo,path..".reply.editor")
		local shown = R.ctx(solo).list
		check("typing on a worker's own card does not bring back its hidden lead",
			solo.ui.editing==worker.pane and not contains(shown,lead.pane) and R.card(solo,worker)==path)
		local together = R.init(H.cx,nil)
		together.ui.view = "agents"
		R.adopt(together,raw,os.time())
		R.perform(together,"focus-all",nil,nil,nil)
		R.perform(together,"crew-pick","102:101",nil,nil)
		R.focus(together,C.path_card("needs",lead.pane)..".reply.editor")
		R.perform(together,"focus-follow",nil,nil,nil)
		check("an editor on the crew card keeps that lead until the edit ends",
			together.ui.editing==worker.pane and contains(R.ctx(together).list,lead.pane) and R.card(together,worker)==C.path_card("needs",lead.pane))
	end
	list=scene("Work")
	list.agents[1].reason={source="classifier",kind="asks",requests={{kind="decide",quote="Proceed?",answer="yes_no"}}}
	r=R.init(H.cx,nil); R.adopt(r,list,os.time())
	R.perform(r,"ask-fold","102",nil,nil)
	check("hidden ask control changes no draft or marks",r.ui.drafts["102"]==nil and (r.ui.asks==nil or r.ui.asks["102"]==nil))
end

function Cases.new_regression(R)
	do
		local saved = H.values.settings
		H.values.settings = {}
		local list, roster = scene("Work"), R.init(H.cx, nil)
		local root, shown, primary = "/work/ledger-app", "/work/papyrus/client", "/work/ledger-app/tools"
		-- Two hidden agents keep the raw papyrus card at the root.
		list.agents[2].project, list.agents[2].cwd = "papyrus", shown
		table.insert(list.places, { name = "ledger-app", cwd = primary })
		list.folder_spheres[shown], list.folder_spheres[primary] = { "dev" }, { "dev" }
		roster.ui.layers = { git = true }
		R.adopt(roster, list, os.time())
		local wanted = Past.wanted()
		check("Focus requests the shown representative as well as the raw folder",
			Page.project(R.ctx(roster), "papyrus").cwd == shown and table.find(wanted, shown)
			and table.find(wanted, "/work/papyrus") and table.find(wanted, root))
		local _, dirs = Layers.wanted()
		check("the shown representative does not expand the layer request",
			table.find(dirs, "/work/papyrus") and not table.find(dirs, shown) and not table.find(dirs, primary))
		local want, calls = Layers.want, 0
		Layers.want = function(...)
			calls += 1
			return want(...)
		end
		assert(R.commit_map(roster, "primary", { ["ledger-app"] = primary }))
		check("making a folder primary requests its history and keeps the representative",
			New.project(R.ctx(roster), primary).name == "ledger-app" and table.find(Past.wanted(), primary)
			and table.find(Past.wanted(), root))
		H.values.settings = { primary = { ["ledger-app"] = primary } }
		R.sync(roster, os.time())
		H.values.settings = { primary = { ["ledger-app"] = "/work/gone" } }
		R.sync(roster, os.time())
		wanted = Past.wanted()
		Layers.want = want
		check("local and shared primary changes make no extra layer requests", calls == 0)
		check("a shared primary change drops the old folder and ignores a stale setting",
			not table.find(wanted, primary) and not table.find(wanted, "/work/gone") and table.find(wanted, root))
		H.values.settings = saved
	end
	for _,on in {false,true} do
		local list=scene("Work")
		if not on then list.focus=nil end
		Past.set({
			["/work/empty-dev"]={{file="recent.jsonl",title="recent unrelated history",at=os.time()+100}},
			["/personal/empty-pim"]={{file="personal.jsonl",title="hidden personal history",at=os.time()+200}},
		})
		local r=R.init(H.cx,nil); R.adopt(r,list,os.time())
		local u=r.ui; u.open=101; u.cursor.needs=101; u.lane="needs"
		TextEdit.set(Search.buffer(u),"Pick"); R.refilter(r)
		local create=New.create
		local input_past
		New.create=function(input,...)
			input_past=input.past
			return create(input,...)
		end
		local ok,err=pcall(R.perform,r,"sheet-new",nil,nil,nil)
		New.create=create
		assert(ok,err)
		check("new form receives visible history independent of search "..tostring(on),
			input_past~=nil and input_past["/work/empty-dev"]~=nil
			and input_past["/work/empty-dev"][1].file=="recent.jsonl")
		check("new form history input obeys focus "..tostring(on),
			(input_past["/personal/empty-pim"]==nil)==on)
		-- The agents view's selection does not seed the form (0.223.0): the
		-- cursor starts on the first card, and a Focus keeps its hidden
		-- projects (with their history) out of the list.
		local rows=New.rows(R.ctx(r),"")
		local hidden=false
		for _,row in rows do hidden=hidden or row.cwd=="/personal/empty-pim" end
		check("new form from the agents view starts on the first card, in the focus "..tostring(on),
			u.sheet.sel==1 and rows[1]~=nil and hidden==not on,
			"selected="..tostring(u.sheet.sel)..", first="..tostring(rows[1] and rows[1].cwd))
	end
	Past.set({})
end

function Cases.form_states(R)
	local F=require("../../lib/form_answers")
	local Ask=require("../../lib/ask")
	local json=require("./json")
	local samples=require("../samples/cards")
	local spec=require("../../lib/form").parse('<form><p>Context line before the questions.</p><fieldset><legend>Pick one channel</legend><label><input type="radio" name="channel" checked> Stable</label><label><input type="radio" name="channel"> Beta</label></fieldset><fieldset><legend>Checks to run</legend><label><input type="checkbox" name="checks"> Lint</label><label><input type="checkbox" name="checks"> Tests</label></fieldset><fieldset><legend>Text</legend><label>Comment <input name="comment"></label><label>Tier <select name="tier"><option>Free</option><option>Pro</option></select></label></fieldset></form>')
	local truth=Ask.dialog(assert(Ask.read(json.decode(samples.start))))
	local state=assert(F.start(spec,truth,truth.live),"form state starts")
	F.apply(state,{field=1,pick=2})
	local source=F.source; F.source=function() return spec end
	local r=R.init(H.cx,nil)
	local function form_scene(mode)
		local list=scene(mode); list.agents[3].dialog=copy(truth)
		return list
	end
	R.adopt(r,form_scene(nil),os.time()); r.forms[104]=state
	R.adopt(r,form_scene("Work"),os.time())
	check("actual form store keeps hidden pick",r.forms[104]==state and F.dialog(state).live.fields[1].picked[2]==true)
	R.adopt(r,form_scene(nil),os.time())
	check("actual form store restores same pick",r.forms[104]==state and F.dialog(state).live.fields[1].picked[2]==true)
	check("focus transitions send no form answer",#r.outbox==0)
	local list=form_scene("Work")
	list.agents[2].crew=101; list.agents[3].crew=101
	list.crews={{root=101,members={101,104},needs={104},lane="needs",edges={{from=101,to=104}}}}
	R.adopt(r,list,os.time()); r.ui.crew_pick={[101]=104}
	R.submit(r,list.agents[3],state)
	check("accepted form submit preserves hidden crew pick",r.ui.crew_pick[101]==104 and r.outbox[#r.outbox].pane==104)
	r=R.init(H.cx,nil); R.adopt(r,list,os.time()); r.ui.crew_pick={[101]=104}
	local agent=list.agents[3]
	R.answer(r,agent,agent.dialog,agent.dialog.live,{pick=1},1,nil)
	check("accepted dialog answer preserves hidden crew pick",r.ui.crew_pick[101]==104 and r.outbox[#r.outbox].pane==104)

	-- A field can open on the card while omp still shows only its folded
	-- summary. Leaving that seeded editor must not claim the pane's value.
	local folded=Ask.dialog(assert(Ask.read(json.decode(samples.start))))
	folded.live.fields[3].value="line one line two"
	local function folded_editor()
		local rr=R.init(H.cx,nil)
		local ll=scene(nil); ll.agents[3].dialog=copy(folded)
		R.adopt(rr,ll,os.time())
		local aa=Model.by_pane(rr.list.agents,104)
		local store=assert(F.start(spec,aa.dialog,aa.dialog.live))
		rr.forms[104]=store
		F.show(store,aa)
		rr.ui.editing=104
		rr.ui.answer_input={pane=104,question=aa.dialog.question,key="f3"}
		local draft=require("../../lib/field").of(rr.ui,aa,os.time())
		TextEdit.set(draft.buf,aa.dialog.live.fields[3].value)
		draft.seed=draft.buf.text
		return rr,store,draft
	end
	r,state=folded_editor()
	R.perform(r,"drawer-hide","104")
	check("leaving an untouched folded field closes it without staging or sending its summary",
		r.ui.answer_input==nil and #F.target(state).changes==0 and #r.outbox==0)
	r,state=folded_editor()
	R.send(r,104)
	local target=F.target(state)
	check("saving the same folded text explicitly stages the full replacement",
		r.ui.answer_input==nil and #target.changes==1 and target.changes[1].text=="line one line two" and #r.outbox==0)
	local draft
	r,state,draft=folded_editor()
	TextEdit.insert(draft.buf," edited")
	R.perform(r,"drawer-hide","104")
	target=F.target(state)
	check("leaving an edited folded field stages only the typed replacement",
		r.ui.answer_input==nil and #target.changes==1 and target.changes[1].text=="line one line two edited" and #r.outbox==0)
	F.source=source
end

function Cases.override_actions(R)
	local r, second = R.init(H.cx,nil), R.init(H.cx,nil)
	local list = scene("Work")
	R.adopt(r,list,os.time()); R.adopt(second,list,os.time())
	local writes, reads = 0, 0
	local fs = H.tern.fs
	H.tern.fs = {
		read=function() reads+=1; error("no file reads in roster focus actions") end,
		exists=function() reads+=1; return false end,
		write=function() writes+=1 end, rename=function() writes+=1 end,
		remove=function() writes+=1 end, mkdir=function() writes+=1 end,
	}
	local function act(name,value) R.perform(r,name,value,nil,nil); return R.ctx(r) end
	local ctx=act("focus-all")
	check("roster All action restores exact raw list",ctx.list==list and r.focus_view.kind=="all")
	check("second roster remains follow",R.ctx(second).list~=list and second.focus_override==nil)
	ctx=act("focus-sphere","dev")
	check("sphere toggle from All starts all spheres file spheres",r.focus_view.kind=="choose" and table.concat(r.focus_view.spheres,",")=="pim")
	ctx=act("focus-sphere","pim")
	check("last sphere off keeps empty Choose",#ctx.list.agents==0 and r.focus_view.kind=="choose")
	ctx=act("focus-sphere","dev")
	check("sphere on enters Choose",#ctx.list.agents==2 and r.focus_view.spheres[1]=="dev")
	local kept=r.focus_override
	act("focus-sphere",""); act("focus-sphere","missing")
	check("no sphere and unknown names never join Choose",r.focus_override==kept)
	act("focus-toggle-all")
	check("toggle All from Choose",r.focus_view.kind=="all")
	act("focus-toggle-all")
	check("toggle All returns to follow",r.focus_override==nil and r.focus_view.kind=="follow")
	act("focus-all"); act("focus-follow")
	check("follow ends override",r.focus_override==nil and #R.ctx(r).list.agents==2)
	act("focus-sphere","pim")
	local release=Lanes.release; local releases=0
	Lanes.release=function(...) releases+=1; return release(...) end
	local mapped=copy(list); mapped.focus.view={"pim"}; mapped.focus.mapped=mapped.focus.view
	R.adopt(r,mapped,os.time())
	check("mapping edit keeps Choose and its lane hold",r.focus_view.kind=="choose" and releases==0)
	act("focus-follow")
	check("following changed mapping releases lane hold",releases>0 and r.focus_override==nil)
	Lanes.release=release
	R.adopt(r,list,os.time())
	-- Real event dispatch must retain the editor, not only direct perform().
	act("focus-all")
	r.ui.open=102; r.ui.cursor.needs=102; r.ui.editing=102
	local draft=Reply.draft(r.ui,list.agents[1],os.time()); TextEdit.set(draft.buf,"held")
	H.block.event(r,{ev="action",act="focus-follow"},H.cx)
	ctx=R.ctx(r)
	check("override change while editor open retains target",r.ui.editing==102 and contains(ctx.list,102) and r.focus_override==nil)
	act("focus-sphere","dev")
	check("empty Choose retains editor",contains(R.ctx(r).list,102) and #R.ctx(r).list.agents==1)
	act("focus-all")
	check("All retains editor and draft",r.ui.editing==102 and r.ui.drafts["102"]==draft and draft.buf.text=="held")
	act("focus-follow")
	r.ui.focus_panel = false
	for _, key in {"f", "j"} do H.block.key(r,{name=key,text=key},H.cx) end
	check("closed focus panel leaves engaged editor its keys",r.ui.editing==102 and contains(R.ctx(r).list,102)
		and r.focus_override==nil and draft.buf.text=="heldfj")
	H.block.key(r,{name="escape"},H.cx)
	check("escape after override releases target",not contains(R.ctx(r).list,102) and r.ui.editing==nil)
	check("counting file fake sees zero reads and writes for every override action",reads==0 and writes==0)
	H.tern.fs=fs
	-- The block state keeps All and Choose with the Focus they were picked under.
	do
		local function reload(from,list)
			local again=R.init(H.cx,H.block.save(from))
			if list~=nil then R.adopt(again,list,os.time()) end
			return again
		end
		local p=R.init(H.cx,nil); R.adopt(p,scene("Work"),os.time())
		R.perform(p,"focus-all",nil,nil,nil)
		local kept=reload(p,scene("Work"))
		check("reload keeps All under the same Focus",kept.focus_view.kind=="all" and kept.focus_override.all==true)
		R.perform(p,"focus-sphere","dev",nil,nil)
		kept=reload(p,scene("Work"))
		check("reload keeps Choose under the same Focus",kept.focus_view.kind=="choose"
			and #kept.focus_view.spheres==1 and kept.focus_view.spheres[1]=="pim")
		kept=reload(reload(p,nil),scene("Work"))
		check("a reload before the first list keeps Choose for the next one",kept.focus_view.kind=="choose" and kept.focus_view.spheres[1]=="pim")
		do
			local Archive = require("../../lib/archive")
			local before = Archive.list()
			Archive.set({{file="report.jsonl",cwd="/personal/empty-pim",title="Publish the invoice receipt",at=os.time()}})
			local function query(r,text)
				TextEdit.set(Search.buffer(r.ui),text)
				R.refilter(r)
				return r.filtered.closed
			end
			local first = query(kept,"invoice")
			check("a closed-only query adds the matches by itself",first.auto and #first.all==1)
			R.perform(kept,"closed-toggle",nil,nil,nil)
			local back = reload(kept,nil)
			Search.refresh(back,{},nil,os.time(),true)
			R.adopt(back,scene("Work"),os.time())
			check("a reload before the first list keeps the refusal inside Choose",
				not back.filtered.closed.on and #back.filtered.closed.all==1 and not query(back,"receipt").on)
			R.perform(back,"search-clear",nil,nil,nil)
			check("clearing the restored query ends the refusal",query(back,"invoice").auto)
			query(back,"publish")
			R.perform(back,"closed-toggle",nil,nil,nil)
			back = reload(back,scene("Work"))
			check("an explicit choice of closed sessions survives a reload beside live matches",
				back.filtered.closed.on and not back.filtered.closed.auto and #back.filtered.list.agents>0)
			R.perform(back,"search-clear",nil,nil,nil)
			check("a later query keeps the explicit choice",query(back,"release").on)
			Archive.set(before)
		end
		local changed=reload(p,scene("Personal"))
		check("a Focus that changed meanwhile ends Choose and offers it back",changed.focus_override==nil
			and changed.focus_view.kind=="follow" and changed.focus_ended~=nil
			and changed.focus_ended.override.spheres[1]=="pim" and changed.focus_ended.mode=="Personal")
		local bare=scene("Work"); bare.focus=nil
		local dropped=reload(p,bare)
		check("a list with no Focus drops the kept Choose",dropped.focus_restored==nil and dropped.focus_override==nil)
		R.perform(p,"focus-follow",nil,nil,nil)
		check("Follow Focus saves no override",H.block.save(p).focus==nil)
		local before_settings=H.values.settings
		H.values.settings={follow_focus=false}
		local off=R.init(H.cx,nil); R.adopt(off,scene("Work"),os.time())
		R.perform(off,"focus-sphere","dev",nil,nil)
		kept=reload(off,scene("Personal"))
		check("with Follow Focus off a reload keeps Choose across a Focus change",kept.focus_view.kind=="choose"
			and kept.focus_view.spheres[1]=="pim" and kept.focus_ended==nil)
		-- 0.244.0: Settings has no Follow Focus switch; the Spheres menu's Follow
		-- Focus turns following on again.
		R.perform(off,"focus-follow",nil,nil,nil)
		check("Follow Focus with following off turns it on and follows",off.settings.follow_focus==true
			and off.focus_view~=nil and off.focus_view.kind=="follow" and off.focus_override==nil)
		-- 0.244.0: Stop following Focus over a Choose picked while following
		-- keeps that Choose, with following off.
		H.values.settings={}
		local keep=R.init(H.cx,nil); R.adopt(keep,scene("Work"),os.time())
		R.perform(keep,"focus-sphere","dev",nil,nil)
		local chosen=table.concat(keep.focus_view.spheres,",")
		R.perform(keep,"focus-stop",nil,nil,nil)
		check("Stop following Focus keeps the Choose picked while following",keep.settings.follow_focus==false
			and keep.focus_view~=nil and keep.focus_view.kind=="choose" and table.concat(keep.focus_view.spheres,",")==chosen)
		H.values.settings=before_settings
	end
	local settings=H.values.settings
	H.values.settings={}; R.sync(r,os.time())
	do
		local shared, personal = "/test/shared", "/test/personal"
		local roster, projects = R.init(H.cx,nil), scene("Work")
		projects.places = { { name = "shared", cwd = shared }, { name = "personal", cwd = personal } }
		projects.folder_spheres[shared], projects.folder_spheres[personal] = { "dev" }, { "pim" }
		Layers.provider_take("focusctx", { simul_layer = 2, label = "Focus", wants = { "carded", "spheres" } }, false)
		roster.ui.layers = { focusctx = true }
		R.adopt(roster, projects, os.time())
		local function request()
			local _, dirs = Layers.wanted()
			return Layers.context("focusctx", dirs, function() return {} end)
		end
		local work, old_key = request()
		check("provider sees both display spheres but only the card in view",
			work.spheres[shared] == "dev" and work.spheres[personal] == "pim" and work.carded[shared] == true and work.carded[personal] == false)
		R.perform(roster, "focus-all", nil, nil, nil)
		R.perform(roster, "focus-sphere", "dev", nil, nil)
		local home, new_key = request()
		check("changing focus updates which cards show without changing the provider's display spheres",
			home.spheres[shared] == "dev" and home.spheres[personal] == "pim" and home.carded[shared] == false and home.carded[personal] == true and old_key ~= new_key)
		Layers.provider_drop("focusctx")
	end
	H.values.settings=settings
end

function Cases.override_surfaces(R)
	local SpheresEditor=require("../../lib/spheres_editor")
	local Store=require("../../lib/spheres_file")
	local list=scene("Work")
	local spheres_file=list.focus_spheres_file
	SpheresEditor.use({
		getenv=function(k) return ({HOME="/test",XDG_CONFIG_HOME="/tmp/focus-override"})[k] end,
		fs={exists=function() return true end,read=function() return spheres_file end},
		now=function() return 0 end,run=function() error("no spheres file writes") end,plugin_dir=".",
	})
	Store.reset()
	Past.set({["/work/empty-dev"]={{file="dev.jsonl",title="dev history",at=os.time()}},
		["/personal/empty-pim"]={{file="pim.jsonl",title="pim history",at=os.time()}}})
	Layers.set({git={},forge={},providers={},have={forge=false},repos={
		{n="repo-dev",c="/work/repo",t=os.time()},{n="repo-pim",c="/personal/repo",t=os.time()}}})
	for _,kind in {"follow","all","choose"} do
		local r=R.init(H.cx,nil); R.adopt(r,copy(list),os.time())
		if kind=="all" then R.perform(r,"focus-all",nil,nil,nil)
		elseif kind=="choose" then
			R.perform(r,"focus-all",nil,nil,nil); R.perform(r,"focus-sphere","dev",nil,nil)
		end
		local ctx=R.ctx(r)
		local n=if kind=="follow" then 2 elseif kind=="all" then 10 else 8
		local needs=if kind=="all" then 4 else 2
		local title=H.block.title(r)
		check(kind.." list and title",#ctx.list.agents==n and title=="Simul ("..needs..")")
		check(kind.." title omits the former name",not string.find(title,"Radar",1,true))
		check(kind.." lane counts",Top.counts(ctx.list).needs==needs)
		check(kind.." other-window note",string.find(Fake.text(Top.note(ctx)),if kind=="all" then "2 need" else "1 need",1,true)~=nil)
		check(kind.." other-window hold row",string.find(Row.view_rows(ctx)[1].label,if kind=="all" then "2 need" else "1 need",1,true)~=nil)
		check(kind.." past sessions", (ctx.past["/work/empty-dev"]~=nil)==(kind~="choose") and (ctx.past["/personal/empty-pim"]~=nil)==(kind~="follow"))
		check(kind.." layers",#ctx.layers.repos==(if kind=="all" then 2 else 1) and (kind=="all" or ctx.layers.repos[1].n==(if kind=="follow" then "repo-dev" else "repo-pim")))
		check(kind.." background",#ctx.list.background==(if kind=="all" then 2 else 1))
		local lane_text=Fake.text(Lanes.render(ctx))
		check(kind.." drawn lists",(string.find(lane_text,"Publish the release",1,true)~=nil)==(kind~="follow"))
		r.ui.view="projects"; r.ui.layers={repos=true}; ctx=R.ctx(r)
		local U=require("../../lib/ui")
		local tree=U.div("ar-app",{U.div("ar-app",{U.div("ar-body",{Projects.render(ctx)},"body")},"app")},"main")
		local text=Fake.text(tree)
		check(kind.." groups",(string.find(text,"pim",1,true)~=nil)==(kind~="follow") and (string.find(text,"dev",1,true)~=nil)==(kind~="choose"))
		r.ui.layers={agents=true}; r.ui.layer_views={agents={row={"needs","working","idle"}}}; ctx=R.ctx(r)
		tree=U.div("ar-app",{U.div("ar-app",{U.div("ar-body",{Projects.render(ctx)},"body")},"app")},"main")
		local stops=Projects.order(ctx)
		check(kind.." project navigation has agents to stop at",#stops>0 and stops[1].pane~=nil)
		for _,entry in stops do
			check(kind.." project navigation reveals a drawn path",Fake.path(tree,entry.path)~=nil)
			if entry.pane then check(kind.." project order uses resolved view",not Search.Focus.hidden(r,entry.pane)) end
		end
		r.ui.page={name="papyrus"}; ctx=R.ctx(r)
		check(kind.." project page",(Page.render(ctx)~=nil)==(kind~="follow")); r.ui.page=nil
		SpheresEditor.begin(r.ui,ctx)
		check(kind.." new-project default",SpheresEditor.state(r.ui).sel==(if kind=="choose" then "pim" else "dev"))
		local names={}; for _,p in SpheresEditor.projects(ctx) do names[p.name]=true end
		check(kind.." Spheres editor retains raw projects",names.papyrus and names["empty-dev"] and names["empty-pim"])
		r.ui.view="agents"
		TextEdit.set(Search.buffer(r.ui),"Publish"); R.refilter(r)
		check(kind.." search",#r.filtered.list.agents==(if kind=="follow" then 0 else 1))
		TextEdit.set(Search.buffer(r.ui),""); R.refilter(r)
		local override=r.focus_override
		for _,lane in {"needs","working","idle"} do
			R.perform(r,"lane",lane,nil,nil)
			for _=1,12 do
				H.block.key(r,{name="j",text="j"},H.cx)
				local pane=r.ui.cursor[lane]
				if pane then check(kind.." card-to-card move stays in roster view",not Search.Focus.hidden(r,pane)) end
			end
		end
		R.perform(r,"lane","idle",nil,nil)
		for _,act in {"tier-next","tier-prev"} do
			R.perform(r,act,nil,nil,nil)
			local pane=r.ui.cursor.idle
			if pane then check(kind.." tier uses roster view",not Search.Focus.hidden(r,pane)) end
		end
		H.opened={}
		R.perform(r,"jump","102",nil,nil)
		check(kind.." roster jump uses roster view",#H.opened==(if kind=="follow" then 0 else 1))
		check(kind.." jumps never change override",r.focus_override==override)
		local quiet=copy(list)
		for _,a in quiet.agents do a.lane="idle"; a.own_lane=nil end
		quiet.facts.counts={needs=0,working=0,idle=10}
		R.adopt(r,quiet,os.time()); r.ui.view="agents"; ctx=R.ctx(r)
		check(kind.." all-clear follows roster counts",Fake.find(Lanes.render(ctx),function(node) return node.p.title=="All clear" end)~=nil)
		R.perform(r,"focus-follow",nil,nil,nil); R.perform(r,"focus-sphere","dev",nil,nil)
		r.ui.open=nil; r.ui.cursor={}; r.ui.lane="needs"
		ctx=R.ctx(r)
		check(kind.." empty Choose all-clear counts",Top.counts(ctx.list).needs==0 and #ctx.list.agents==0)
		check(kind.." empty Choose drawing",Fake.find(Lanes.render(ctx),function(node) return node.p.title=="No agents in the shown spheres" end)~=nil)
		r.ui.view="projects"
		R.perform(r,"show-tour",nil,nil,nil)
		check(kind.." Show the tour goes to the lanes it points at",r.ui.view=="agents")
		R.perform(r,"sheet-keys",nil,nil,nil)
		R.perform(r,"view-kit",nil,nil,nil)
		check(kind.." Kit in the foot row closes the Keys sheet and opens Kit",r.ui.sheet==nil and r.ui.arena_kit==true)
		R.perform(r,"view-agents",nil,nil,nil)
	end
	Past.set({}); Layers.reset()
end

-- 0.316.0: the spheres over find through the real roster (lib/find_spheres.luau):
-- find's eye and the sphere rows are keep-typing fields, so find and its
-- keyboard stay; render_main folds the spheres as text comes and draws once
-- more after the fold.
function Cases.find_spheres(R)
	local VM=require("../../lib/view_menu")
	local FindSpheres=require("../../lib/find_spheres")
	local r=R.init(H.cx,nil)
	R.adopt(r,scene("Work"),os.time())
	local u=r.ui
	local function draw() R.render(r,R.ctx(r)) end
	local function spheres() return Fake.by_key(VM.panel(R.ctx(r)),"spheres") end
	local function tap(path) r.frame.focus=nil; R.focus(r,path) end
	local EYE="main.app.row.find.scope.keep-"
	check("find's closed eye is a keep-typing field",Fake.path(Row.render(R.ctx(r)),"row.find.scope.keep-fc-ffo.editor")~=nil)
	tap(EYE.."fc-ffo.editor"); draw()
	check("the closed eye opens find with the spheres over it and the keyboard up",u.search_open and r.frame.focus==Search.ROW and spheres()~=nil)
	check("the open eye is the fold's field",Fake.path(Row.render(R.ctx(r)),"row.find.scope.keep-fc-ff.editor")~=nil)
	-- The phone sends the row field's focus alone for a touch and hold or a
	-- drag that scrolls nothing: the keyboard stays and no sphere is picked.
	-- A tap also sends the row's click, which picks it.
	local was=r.focus_view.kind
	tap("main.app.row.find.vm.spheres.list.inner.r1.keep-stay.editor"); draw()
	check("a hold on a sphere row keeps find, its keyboard and the spheres, and picks nothing",u.search_open and r.frame.focus==Search.ROW and spheres()~=nil and r.focus_view.kind==was and was~="choose")
	H.block.event(r,{ev="action",act="focus-sphere",value="dev",id="main.app.row.find.vm.spheres.list.inner.r1"},H.cx); draw()
	check("a tap on a sphere row keeps find, its keyboard and the spheres",u.search_open and r.frame.focus==Search.ROW and spheres()~=nil and r.focus_view.kind=="choose")
	local timers=#H.timers
	TextEdit.set(Search.buffer(u),"ledger"); draw()
	local later=false
	for i=timers+1,#H.timers do if H.timers[i].ms==FindSpheres.FOLD_MS+20 then later=true end end
	local folding=VM.panel(R.ctx(r))
	check("typing folds them, with one render after the fold",folding~=nil and Fake.has_class(folding,"is-folding") and later)
	H.clock+=FindSpheres.FOLD_MS+20; draw()
	check("the render after the fold drops them, find open",spheres()==nil and u.search_open)
	tap(EYE.."fc-ff.editor"); draw()
	check("the eye's tap unfolds them over the text, keyboard up",spheres()~=nil and u.search_open and r.frame.focus==Search.ROW)
	R.perform(r,"search-keep",nil,nil,nil); draw()
	check("keeping the filter closes find and its spheres",not u.search_open and u.find_spheres==nil and spheres()==nil)
	R.perform(r,"search",nil,nil,nil); draw()
	check("find opens over a kept filter with them folded",u.search_open and spheres()==nil and Search.buffer(u).text=="ledger")
	R.perform(r,"search-keep",nil,nil,nil); draw()
	tap(EYE.."fc-ffo.editor"); draw()
	check("the closed eye shows them over a kept filter",u.search_open and spheres()~=nil and Search.buffer(u).text=="ledger")
end

function Cases.palette(R)
	local r=R.init(H.cx,nil)
	R.adopt(r,scene("Work"),os.time())
	local commands=require("../../lib/roster_commands")
	local dock={p={}}
	commands.decorate(r,{dock=dock})
	local function run(name)
		H.block.event(r,{ev="action",id="dock",act="roster-command",value=name},H.cx)
	end
	run("search")
	check("the palette opens Find in the roster",r.ui.search_open)
	TextEdit.set(Search.buffer(r.ui),"ledger")
	run("view-projects")
	check("a queued palette command leaves the active search alone",r.ui.view=="agents"
		and r.ui.search_open and Search.buffer(r.ui).text=="ledger")
	R.perform(r,"search-keep",nil,nil,nil)
	commands.decorate(r,{dock=dock,layer={}})
	run("sheet-new")
	check("a palette command cannot open another form over a layer",not r.ui.sheet)

	local kit=require("../../lib/kit_state").init(r.ui,H.tern,nil,{})
	local palette={}
	commands.register({command=function(def) palette[def.id]=def end})
	local cx={session={
		pane=function() return {pane=1,block="simul.roster"} end,
		surface=function() return {main=dock} end,
		event=function(_,_,ev) H.block.event(r,ev,H.cx) end,
	}}
	for _,name in {"view-projects","view-agents"} do
		r.ui.view,r.ui.arena_kit="projects",true
		kit.active=false
		commands.decorate(r,{dock=dock})
		check("Kit needs Spheres: only Find is unavailable for "..name,
			palette[name].available(cx) and not palette.search.available(cx)
				and commands.action(r,"search")==nil)
		palette[name].run(cx)
		-- Agents remembers the last Arena tab for the return trip.
		check("the palette can leave Kit via "..name,not require("../../lib/kit_arena").active(r.ui)
			and r.ui.view==(if name=="view-projects" then "projects" else "agents"))
	end
	r.ui.view,r.ui.arena_kit="projects",true
	kit.active=true
	commands.decorate(r,{dock=dock})
	check("Find becomes available when Kit loads",palette.search.available(cx) and commands.action(r,"search")=="kit-find")
	kit.project_focus=true
	commands.decorate(r,{dock=dock})
	check("Kit's project editor blocks both navigation and Find",not palette["view-agents"].available(cx)
		and not palette.search.available(cx))
end

function Cases.controls_native(R)
	local r=R.init(H.cx,nil)
	R.adopt(r,scene("Work"),os.time())
	local function open()
		-- ⇥'s cursor ends before find opens again (a key in it goes to find).
		r.ui.focus_panel=nil
		R.perform(r,"search",nil,nil,nil)
		TextEdit.set(Search.buffer(r.ui),"dev")
		r.ui.focus_panel=true; r.ui.focus_cursor=1
	end
	local function edit(text,id)
		H.block.event(r,{ev="edit",id=id or Search.ROW,from=0,to=3,text=text,cursor=#text,len=3},H.cx)
	end
	open(); edit("replaced")
	check("panel native replacement closes before editing find",r.ui.focus_panel==nil and Search.buffer(r.ui).text=="replaced")
	open(); local before=r.focus_view.kind; edit(" ")
	check("panel native space activates row without editing find",r.ui.focus_panel and r.focus_view.kind=="choose"
		and before=="follow" and Search.buffer(r.ui).text=="dev")
	open(); edit("f")
	check("panel native f toggles All without editing find",r.ui.focus_panel and r.focus_view.kind=="all" and Search.buffer(r.ui).text=="dev")
	edit("bad","main.app.body.lanes.a.needs.body.a102.reply.editor")
	check("panel ignores native edits from another field",r.ui.focus_panel and Search.buffer(r.ui).text=="dev")
	H.block.event(r,{ev="edit",id=Search.ROW,from=0,to=0,text="",cursor=2,len=3},H.cx)
	check("panel owns native caret movement",r.ui.focus_panel and Search.buffer(r.ui).cursor==3 and Search.buffer(r.ui).text=="dev")
end

-- A hold (for the turn's end, or for "interrupt and send") and the quick
-- action beside a typed draft.
function Cases.held_sends(R)
	local Model = require("../../lib/model")
	local pane = 101
	-- The real order: the idle state and the new session file come in one
	-- list, the feed's id (`omp_session`) only later.
	local function relist(r, list, state, session)
		local l = copy(list)
		l.at = os.time()
		for _, a in l.agents do
			if a.pane == pane then a.state, a.exact_session, a.since = state, session, a.since + 1 end
		end
		R.adopt(r, l, os.time())
		R.stopped(r)
		H.clock += 1000
		R.stopped(r)
		R.stopped(r)
	end
	local function setup(text, file)
		local r = R.init(H.cx, nil)
		local list = copy(sample.list)
		list.at = os.time()
		for _, a in list.agents do
			if a.pane == pane then a.state, a.omp_session, a.exact_session, a.program, a.dialog, a.lane = "working", "a", file or "a", "omp", nil, "working" end
		end
		R.adopt(r, list, os.time())
		r.ui.view, r.ui.lane, r.ui.open = "agents", "working", pane
		local d = Reply.draft(r.ui, Model.by_pane(r.list.agents, pane), os.time())
		TextEdit.set(d.buf, text)
		return r, list, d
	end
	local function sent(r)
		local out = {}
		for _, record in r.outbox do
			if record.act == "send" then table.insert(out, record.payload.text) end
		end
		return table.concat(out, ",")
	end
	for _, way in { "after the turn", "interrupt" } do
		local r, list, d = setup(if way == "interrupt" then "Stop and do this." else "/compact")
		R.send(r, pane, nil, if way == "interrupt" then "interrupt" else nil)
		relist(r, list, "idle", "b")
		check(way .. ": a held text stays out of another omp session", sent(r) == "" and d.buf.text ~= ""
			and d.state == "failed" and d.detail == "Not sent: its session changed" and not d.after_turn and not d.stopping, sent(r))
		r, list, d = setup(if way == "interrupt" then "Stop and do this." else "/compact")
		R.send(r, pane, nil, if way == "interrupt" then "interrupt" else nil)
		relist(r, list, "idle", "a")
		check(way .. ": a held text goes to its own session", sent(r) == d.sent_text and sent(r) ~= "", sent(r))
	end
	-- The feed can name a new session first too. The command and the
	-- interrupt both belong to the session shown, not the old file.
	for _, way in { "after the turn", "interrupt" } do
		local mode = if way == "interrupt" then "interrupt" else nil
		local text = if way == "interrupt" then "Stop and do this." else "/compact"
		local function ahead()
			local r, list, d = setup(text, "old")
			R.send(r, pane, nil, mode)
			return r, list, d
		end
		for _, file in { "old", "a" } do
			local r, list, d = ahead()
			if mode == "interrupt" then
				local saved = Reply.restore(Reply.dump(d))
				check("a saved interrupt remembers both the card and Tern's lag", saved.held_session == "a" and saved.held_before == "old")
			end
			relist(r, list, "idle", file)
			local target
			for _, record in r.outbox do
				if record.act == "send" then target = record.payload.omp_session end
			end
			check(way .. ": Tern names " .. file .. ", the held send still targets a", sent(r) == text
				and target == "a" and d.held_before == nil, sent(r))
		end
		local r, list, d = ahead()
		relist(r, list, "working", "a")
		relist(r, list, "idle", "old")
		check(way .. ": switching back after Tern caught up stops the send", sent(r) == "" and d.buf.text == text
			and d.detail == "Not sent: its session changed", sent(r))
	end
	-- Tern lists omp idle a little before it names a new session's file.
	local function idle(r, list, state, session)
		local l = copy(list)
		l.at = os.time()
		for _, a in l.agents do
			if a.pane == pane then a.state, a.exact_session, a.since = state, session, a.since + 1 end
		end
		R.adopt(r, l, os.time())
		R.stopped(r) -- as `look` does for each list it takes in
		return l
	end
	for _, way in { "after the turn", "interrupt" } do
		local mode = if way == "interrupt" then "interrupt" else nil
		local text = if way == "interrupt" then "Stop and do this." else "/compact"
		local r, list, d = setup(text)
		R.send(r, pane, nil, mode)
		local first = idle(r, list, "idle", "a")
		check(way .. ": a held text waits at the first list that shows omp idle", sent(r) == "", sent(r))
		H.clock += 1000
		idle(r, first, "idle", "b")
		check(way .. ": then stays out of the new session named after it", sent(r) == "" and d.buf.text == text
			and d.detail == "Not sent: its session changed", sent(r))
		r, list, d = setup(text)
		R.send(r, pane, nil, mode)
		first = idle(r, list, "idle", "a")
		H.clock += 1000
		idle(r, first, "idle", "a")
		R.stopped(r)
		check(way .. ": a held text goes once when the next list shows it idle", sent(r) == text, sent(r))
		r, list, d = setup(text)
		R.send(r, pane, nil, mode)
		idle(r, list, "idle", "a")
		H.clock += 999
		R.look(r)
		check(way .. ": no new list, not yet", sent(r) == "", sent(r))
		H.clock += 1
		R.look(r)
		R.look(r)
		check(way .. ": no new list after idle, it still goes", sent(r) == text, sent(r))
		r, list, d = setup(text)
		R.send(r, pane, nil, mode)
		first = idle(r, list, "idle", "a")
		H.clock += 500
		local again = idle(r, first, "working", "a")
		H.clock += 1000
		idle(r, again, "idle", "a")
		check(way .. ": a new turn starts the wait again", sent(r) == "", sent(r))
	end
	-- omp's feed says whether the turn ended.
	local path, docs = "/test/.omp/run/simul/a.json", {}
	local decode = H.tern.json.decode
	H.tern.json.decode = function(raw) return docs[raw] end
	local function feed(state, age)
		if state == nil then H.files[path] = nil; return end
		docs[state] = { schema = 1, writer = "tern-radar-feed", session_id = "a", pane = pane, state = state, updated_at = os.time() - (age or 0) }
		H.files[path] = state
	end
	for _, way in { "after the turn", "interrupt" } do
		local mode = if way == "interrupt" then "interrupt" else nil
		local text = if way == "interrupt" then "Stop and do this." else "/compact"
		local function held(file)
			feed("working")
			local r, list, d = setup(text, file)
			R.send(r, pane, nil, mode)
			return r, list, d
		end
		local r, list, d = held("old")
		feed("idle")
		idle(r, list, "idle", "old")
		check(way .. ": the shown session's feed ends the wait before Tern catches up", sent(r) == text, sent(r))
		-- /loop: the next turn starts 800 ms after one ends.
		r, list, d = held()
		feed("idle")
		idle(r, list, "idle", "a")
		check(way .. ": a turn omp ended sends at once", sent(r) == text, sent(r))
		r, list, d = held()
		local first = idle(r, list, "idle", "a")
		H.clock += 5000
		R.look(r)
		check(way .. ": a feed still working keeps the hold", sent(r) == "" and d.buf.text == text, sent(r))
		idle(r, first, "idle", "b")
		check(way .. ": and the new session refuses it", sent(r) == "" and d.detail == "Not sent: its session changed", sent(r))
		r, list, d = held()
		idle(r, list, "idle", "a")
		feed(nil)
		H.clock += 5000
		R.look(r)
		check(way .. ": a working feed that is gone keeps the hold", sent(r) == "" and (d.stopping or d.after_turn) == true, sent(r))
		d.stop_at -= C.TIME.stop_wait_s
		H.clock += 200
		R.look(r)
		check(way .. ": and fails in time with its text", sent(r) == "" and d.buf.text == text and d.state == "failed"
			and d.detail == "The turn did not stop" and not d.after_turn and not d.stopping, tostring(d.detail))
		for _, none in { "no feed", "a stale feed" } do
			feed(if none == "no feed" then nil else "working", 600)
			r, list, d = setup(text)
			R.send(r, pane, nil, mode)
			idle(r, list, "idle", "a")
			check(way .. ": " .. none .. " waits", sent(r) == "", sent(r))
			H.clock += 1000
			R.look(r)
			check(way .. ": " .. none .. " sends after the wait", sent(r) == text, sent(r))
		end
	end
	H.tern.json.decode = decode
	feed(nil)

	local r, list, d = setup("Stop and do this.")
	R.send(r, pane, nil, "interrupt")
	check("a saved stop keeps the session it was for", Reply.restore(Reply.dump(d)).held_session == "a")
	r, list, d = setup("Stop and do this.")
	R.send(r, pane, nil, "interrupt")
	relist(r, list, "idle", nil)
	check("a stop with the session file gone still sends", sent(r) == "Stop and do this.", sent(r))
	r, list, d = setup("/compact")
	R.send(r, pane)
	Reply.replace(d, "!make deploy")
	R.send(r, pane)
	R.send(r, pane)
	R.send(r, pane, nil, "interrupt")
	relist(r, list, "idle", "a")
	check("confirmed code runs after its interrupt", sent(r) == "!make deploy", sent(r))
	for _, press in { false, true } do
		r, list, d = setup("/compact")
		R.send(r, pane)
		Reply.replace(d, "!make deploy")
		if press then R.send(r, pane) end
		relist(r, list, "idle", "a")
		check("a held field edited into code waits for your send", sent(r) == "" and not d.after_turn and d.armed ~= nil, sent(r))
		R.send(r, pane)
		check("which runs it", sent(r) == "!make deploy", sent(r))
	end
	r, list, d = setup("half a note")
	r.settings.actions = { { label = "compact", prompt = "/compact", when = { "working" } } }
	r.ui.notice = nil
	R.perform(r, "quick", require("../../lib/v_quick").tap(Model.by_pane(r.list.agents, pane), 1, r.settings.actions[1]))
	check("a held quick action beside a draft says why it does nothing", sent(r) == "" and d.buf.text == "half a note"
		and not d.after_turn and r.ui.notice ~= nil and r.ui.notice.text == "omp refuses this while it works: choose it again when the turn ends")
	do
		-- The idle lane's closed sessions follow the view, as the lanes do.
		local V = require("../../lib/v_recent_closed")
		local RecentClosed = require("../../lib/recent_closed")
		local at = os.time()
		local function closed(id, file, cwd) return { id = id, file = file, title = file, cwd = cwd, at = at - 100 + id } end
		H.values[C.RECENT_CLOSED_KEY] = { schema = C.SCHEMA, rev = 1, seq = 4, live = {}, rows = {
			-- "/personal/gone" and "/work/gone" are in no list: the roster looks them up.
			closed(4, "/s/pim-gone", "/personal/gone"), closed(3, "/s/dev-gone", "/work/gone"),
			closed(2, "/s/pim", "/personal/empty-pim"), closed(1, "/s/dev", "/work/empty-dev") } }
		H.values[C.RECENT_CLOSED_SEEN_KEY], H.values[C.RECENT_CLOSED_CLEARED_KEY] = 3, nil
		local function shown(r)
			local rc = R.ctx(r).recent_closed
			local out = {}
			for _, row in rc.rows do table.insert(out, row.file) end
			return table.concat(out, ","), rc
		end
		local function roster(mode)
			local r = R.init(H.cx, nil)
			R.adopt(r, scene(mode), os.time())
			r.ui.view, r.ui.lane = "agents", "idle"
			return r
		end
		local function act(r, name)
			local nodes = V.nodes(R.ctx(r), "idle")
			local function find(node)
				if type(node) ~= "table" then return nil end
				local click = node.actions and node.actions.click
				if click and string.match(click, "^" .. name) then return click end
				for _, child in node do
					local found = find(child)
					if found then return found end
				end
				return nil
			end
			local click = assert(find(nodes), name)
			local a, value = string.match(click, "^([^=]+)=?(.*)$")
			H.block.event(r, { ev = "action", act = a, value = if value ~= "" then value else nil, id = "x" }, H.cx)
		end
		local work = roster("Work")
		local files, rc = shown(work)
		check("closed line lists the shown spheres only", files == "/s/dev-gone,/s/dev", files)
		check("closed line is not new for a hidden sphere's close", not rc.new)
		act(work, "rc%-fold")
		R.look(work)
		act(work, "rc%-clear")
		check("Clear empties the line it cleared", shown(work) == "", (shown(work)))
		local personal = roster("Personal")
		files, rc = shown(personal)
		check("Clear keeps a hidden sphere's closes", files == "/s/pim-gone,/s/pim", files)
		check("a close that no fold drew stays new", rc.new)
		act(personal, "rc%-fold")
		V.nodes(R.ctx(personal), "idle") -- the frame with the fold open
		R.look(personal)
		check("an open fold marks its own closes seen", not select(2, shown(personal)).new)
		check("a window with no focus shows what was not cleared", shown(roster(nil)) == "/s/pim-gone,/s/pim", (shown(roster(nil))))
		check("the host drops the cleared rows and keeps the rest", (function()
			RecentClosed.restore(H.values[C.RECENT_CLOSED_KEY], at)
			RecentClosed.note({}, RecentClosed.read_marks(H.tern), at, true, { gen = 1, answered = {}, inspected = {} })
			local ids = {}
			for _, row in RecentClosed.value().rows do table.insert(ids, row.id) end
			RecentClosed.unload()
			return table.concat(ids, ",") == "4,2"
		end)())
		H.values[C.RECENT_CLOSED_KEY], H.values[C.RECENT_CLOSED_SEEN_KEY], H.values[C.RECENT_CLOSED_CLEARED_KEY] = nil, nil, nil
		H.values.recent_closed_seen_ids_v1, H.values.recent_closed_cleared_ids_v1 = nil, nil
		-- A close of this window that Clear took before the host had its row
		-- stays cleared once the host has it, in every window.
		local own = roster(nil)
		RecentClosed.land(own.rc_landing, nil, 7, { session_file = "/s/a", title = "a", cwd = "/work/empty-dev" }, "closed", os.time())
		act(own, "rc%-fold")
		act(own, "rc%-clear")
		H.values[C.RECENT_CLOSED_KEY] = { schema = C.SCHEMA, rev = 2, seq = 5, live = {},
			rows = { closed(5, "/s/a", "/work/empty-dev") } }
		R.look(own)
		check("a cleared close stays out when the host has it", shown(own) == "")
		H.values[C.RECENT_CLOSED_KEY] = { schema = C.SCHEMA, rev = 3, seq = 6, live = {},
			rows = { closed(6, "/s/b", "/work/empty-dev"), closed(5, "/s/a", "/work/empty-dev") } }
		R.look(own)
		act(own, "rc%-fold")
		act(own, "rc%-clear")
		check("and another window does not show it", shown(roster(nil)) == "", (shown(roster(nil))))
		H.values[C.RECENT_CLOSED_KEY], H.values[C.RECENT_CLOSED_SEEN_KEY], H.values[C.RECENT_CLOSED_CLEARED_KEY] = nil, nil, nil
		H.values.recent_closed_seen_ids_v1, H.values.recent_closed_cleared_ids_v1 = nil, nil

		-- j goes on from the last idle card to the line of closed sessions, and
		-- `m` opens the menu of the card or line with the cursor.
		H.values[C.RECENT_CLOSED_KEY] = { schema = C.SCHEMA, rev = 4, seq = 7, live = {}, rows = { closed(7, "/s/c", "/work/empty-dev") } }
		local KeyMenu = require("../../lib/key_menu")
		local r = roster(nil)
		R.look(r)
		local idle = r.order.idle
		assert(#idle > 0, "the scene has idle agents")
		local function press(name)
			H.clock += 1000
			return H.block.key(r, { name = name, text = if #name == 1 then name else nil }, H.cx)
		end
		local function frame() return H.block.view(r, H.cx).main end
		local function menu_of() return Fake.by_key(H.block.view(r, H.cx).layer or {}, "kmenu") end
		local function line_on() return Fake.has_class(Fake.by_key(frame(), "rc-fold"), "is-cursor") end
		R.select(r, idle[#idle])
		check("the line has no cursor while a card has it", not line_on())
		press("j")
		check("j goes from the last idle card to the closed line, and no card is open or selected", line_on() and r.ui.open == nil
			and Route.selected(R.ctx(r)) == nil and #Fake.by_class(frame(), "ar-card is-cursor") == 0)
		press("j")
		check("which is the last stop", line_on())
		local sent = #r.outbox
		press("x")
		press("d")
		check("no card's key acts there", #r.outbox == sent and r.ui.sheet == nil and require("../../lib/close_undo").view(r) == nil)
		press("enter")
		check("⏎ opens the line", r.ui.closed_fold == true)
		press("m")
		local menu = menu_of()
		check("m opens its menu", menu ~= nil and string.find(menu.p.anchor.node, "rc-fold", 1, true) ~= nil and string.find(Fake.by_key(menu, "menu").p.active, "rc-fold", 1, true) ~= nil)
		press("h")
		press("enter")
		check("and its row folds the line again", r.ui.closed_fold == nil and not KeyMenu.is_open(r.ui))
		press("k")
		check("k goes back to the last card", r.ui.open == idle[#idle] and not line_on())
		press("escape")
		check("esc folds that card and does not go back to the line", r.ui.open == nil and not line_on())
		press("m")
		check("m opens the card's menu", menu_of() ~= nil and string.find(menu_of().p.anchor.node, "a" .. idle[#idle], 1, true) ~= nil)
		local open = r.ui.open
		press("down")
		check("↓ moves in the menu, not to a card", KeyMenu.is_open(r.ui) and r.ui.open == open)
		press("n")
		press("enter")
		check("a letter and ⏎ do what the row says", r.ui.sheet ~= nil and r.ui.sheet.kind == "new" and not KeyMenu.is_open(r.ui))
		press("escape")
		-- A held Return opens the restart sheet and does not confirm it.
		local list = table.clone(r.list)
		list.agents = table.clone(list.agents)
		for i, agent in list.agents do
			if agent.pane ~= idle[#idle] then continue end
			agent = table.clone(agent)
			agent.omp = { version = "19.8.14", latest = "19.8.14", outdated = false, restartable = true, bare = true }
			list.agents[i] = agent
		end
		list.rev += 1
		R.adopt(r, list, os.time())
		frame()
		R.select(r, idle[#idle])
		press("escape")
		press("m")
		frame()
		press("r")
		local before = #r.outbox
		press("enter")
		check("the restart of an omp whose work is unknown asks", r.ui.sheet ~= nil and r.ui.sheet.kind == "restart" and #r.outbox == before)
		local function restarts()
			local n = 0
			for _, rec in r.outbox do if rec.act == "restart" then n += 1 end end
			return n
		end
		local shift = nil
		local function held(after)
			H.clock += after
			H.block.key(r, { name = "enter", shift = shift }, H.cx)
		end
		check("and starts on Cancel", r.ui.sheet.cancel == true)
		held(1800)
		for _ = 1, 20 do held(90) end
		check("the repeats of the Return that opened it do nothing, whatever their delay", #r.outbox == before and r.ui.sheet ~= nil)
		held(2100)
		check("a Return after a rest answers it, with Cancel", r.ui.sheet == nil and #r.outbox == before)
		R.select(r, idle[#idle])
		press("escape")
		press("m")
		frame()
		press("r")
		press("enter")
		press("right")
		press("left")
		held(200)
		check("a chosen Cancel closes it", r.ui.sheet == nil and #r.outbox == before)
		local opened = #H.opened
		held(500)
		for _ = 1, 20 do held(90) end
		check("and its repeats do nothing to the card behind it", #H.opened == opened and #r.outbox == before and r.ui.sheet == nil and r.ui.open == nil)
		R.select(r, idle[#idle])
		press("escape")
		press("m")
		frame()
		press("r")
		press("enter")
		press("right")
		held(200)
		check("the chosen Restart does, also at once", r.ui.sheet == nil and restarts() == 1)
		R.select(r, idle[#idle])
		press("escape")
		press("m")
		frame()
		press("c")
		held(300)
		frame()
		check("Return opens a submenu", KeyMenu.is_open(r.ui))
		local sent_by_hold = #r.outbox
		held(1800)
		for _ = 1, 20 do held(90) end
		check("and its repeats run no row", KeyMenu.is_open(r.ui) and #r.outbox == sent_by_hold)
		press("down")
		held(100)
		check("a marked row runs at once", not KeyMenu.is_open(r.ui))
		press("m")
		local renders, render = 0, H.cx.render
		H.cx.render = function(...) renders += 1; return render(...) end
		H.block.key(r, { name = "f9", meta = true }, H.cx)
		H.cx.render = render
		check("a chord that goes to Tern takes the menu off the screen", not KeyMenu.is_open(r.ui) and renders > 0)
		-- New agent here with a kept first message: a held Return starts nothing.
		local function new_here()
			R.select(r, idle[#idle])
			press("escape")
			press("m")
			frame()
			press("n")
			press("enter")
			return if r.ui.sheet ~= nil then Route.extra(r.ui.sheet).form else nil
		end
		local function starts()
			local n = 0
			for _, rec in r.outbox do if rec.act == "start" then n += 1 end end
			return n
		end
		local form = new_here()
		require("../../lib/textedit").set(form.prompt, "kept words")
		press("escape")
		if r.ui.sheet ~= nil then press("escape") end
		form = new_here()
		check("the menu brings the kept first message back", form ~= nil and form.prompt.text == "kept words")
		held(1800)
		for _ = 1, 20 do held(90) end
		check("the repeats of that Return start no agent", starts() == 0 and r.ui.sheet ~= nil)
		-- Tern sends a paste as an edit, not as a key: the next ⏎ is your own.
		local store = table.clone(H.values)
		local path = require("../../lib/native").path(r, { check_editing = function() end })
		H.clock += 100
		H.block.event(r, { ev = "edit", id = path, from = 0, to = #"kept words", len = #"kept words", text = "pasted", cursor = #"pasted" }, H.cx)
		check("a paste goes in", form.prompt.text == "pasted", tostring(path))
		held(100)
		check("and ⏎ right after it starts the agent", starts() == 1)
		r.ui.sheet = nil
		table.clear(r.outbox)
		H.block.view(r, H.cx)
		for name in H.values do H.values[name] = store[name] end
		-- ⇧⏎ takes a row too, so its repeats stop as well.
		R.select(r, idle[#idle])
		press("escape")
		press("m")
		frame()
		press("r")
		shift = true
		held(1000)
		check("⇧⏎ opens the question", r.ui.sheet ~= nil and r.ui.sheet.kind == "restart")
		opened = #H.opened
		held(500)
		for _ = 1, 20 do held(90) end
		check("and its repeats answer nothing and jump nowhere", r.ui.sheet ~= nil and #r.outbox == 0 and #H.opened == opened)
		shift = nil
		press("escape")
		-- A click into a field, as Tern sends it.
		press("m")
		frame()
		press("r")
		press("enter")
		H.block.event(r, { ev = "focus", id = "main.elsewhere" }, H.cx)
		held(100)
		check("⏎ right after a click into a field is your own", r.ui.sheet == nil)
		-- A field that takes the keys by itself, as a queued message that comes back.
		R.select(r, idle[#idle])
		press("escape")
		press("m")
		check("the menu is open", KeyMenu.is_open(r.ui))
		R.perform(r, "reply", tostring(idle[#idle]))
		check("a field that takes the keys closes the menu", r.ui.editing ~= nil and not KeyMenu.is_open(r.ui))
		press("escape")
		press("escape")
		press("j")
		check("the cursor is on the line", line_on())
		press("K")
		check("K goes from the line up to a card", r.ui.open ~= nil and not line_on())
		R.select(r, idle[#idle])
		press("j")
		r.filtered = { list = r.list, closed = { on = true, items = {} }, projects = nil }
		R.ctx(r)
		check("a filter that hides the line takes its cursor", r.ui.closed_cursor == nil)
		r.filtered = nil
		R.select(r, idle[#idle])
		press("j")
		H.values[C.RECENT_CLOSED_KEY] = nil
		R.look(r)
		frame()
		check("a line that goes gives the cursor back to the lane", Route.selected(R.ctx(r)) ~= nil)
	end
end

return Cases
