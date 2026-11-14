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
	list.at=os.time(); list.focus={mode=mode,view=if mode=="Work" then {"dev"} elseif mode=="Personal" then {"pim"} else nil}
	for _,a in list.agents do a.domains=if a.project=="ledger-app" then {"dev"} else {"pim"} end
	list.agents[1].domains={"pim"}
	list.places={{name="empty-dev",cwd="/work/empty-dev"},{name="empty-pim",cwd="/personal/empty-pim"}}
	list.focus_home="/test"
	list.focus_registry='{"version":1,"domains":[{"name":"dev","paths":["/work"],"modes":["Work"]},{"name":"pim","paths":["/personal"],"modes":["Personal"]}]}'
	list.agents[1].dialog=nil; list.agents[1].state="idle"
	list.agents[3].state="waiting_input"
	list.agents[3].dialog={question="choice",options={"a","b"},live={step="question",multi=true,picked={false,true}}}
	list.folder_domains={["/work/empty-dev"]={"dev"},["/personal/empty-pim"]={"pim"},["/work/bg"]={"dev"},["/personal/bg"]={"pim"}}
	list.background={{pane=901,window="closed",title="hidden background",project="bg-pim",cwd="/personal/bg",domains={"pim"}}, {pane=902,window="closed",title="shown background",project="bg-dev",cwd="/work/bg",domains={"dev"}}}
	for _,row in list.background do row.since=os.time()-60; row.working=false end
	list.facts.others={{window="other",needs=8,working=7,idle=6,bar=false,focus_agents={{domains={"dev"},lane="needs"},{domains={"pim"},lane="needs"}}}}
	return list
end
local function count(list) return #list.agents end
local function contains(list,pane)
	for _,a in list.agents do if a.pane==pane then return true end end
	return false
end
function Cases.run(R)
	local roster=R.init(H.cx,nil)
	local list=scene("Work")
	R.adopt(roster,list,os.time())
	local ctx=R.ctx(roster)
	check("real ctx applies focus before search",count(ctx.list)==2 and #ctx.list.background==1 and ctx.list.background[1].pane==902)
	check("raw list retained",roster.list==list and ctx.raw_list==list and #list.agents==11)
	check("lane navigation excludes hidden agents",#roster.order.needs==2 and roster.order.needs[1]==101)
	check("lane counts",Top.counts(ctx.list).needs==2 and Top.counts(ctx.list).fleet==1)
	check("other window counts use local view",ctx.list.facts.others[1].needs==1)
	check("block title counts view",H.block.title(roster)=="Agent Radar (2)")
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
	-- A native field keeps its original key route while the mode changes.
	ui.editing=102
	R.adopt(roster,scene("Work"),os.time()); ctx=R.ctx(roster)
	check("engaged editor stays drawn",contains(ctx.list,102) and ui.editing==102)
	R.flush(roster)
	for _,key in {"y","e","s","j"} do H.block.key(roster,{name=key,text=key},H.cx) end
	local safe=true
	for _,record in roster.outbox do if record.act~="text" or record.pane~=102 then safe=false end end
	check("engaged typing sends no reply or roster shortcut",safe and ui.open==102 and ui.editing==102 and string.find(draft.buf.text,"yesj",1,true)~=nil, H.tern.json.encode(roster.outbox))
	H.block.key(roster,{name="escape"},H.cx)
	ctx=R.ctx(roster)
	check("escape releases editor then focus hides it",ui.editing==nil and not contains(ctx.list,102))
	-- An explicit agent sheet keeps its original target.
	ui.sheet={kind="close",pane=102,sel=1,extra={title="held target"}}
	check("open sheet retains target",contains(R.ctx(roster).list,102) and ui.sheet.pane==102)
	R.perform(roster,"sheet-cancel",nil,nil,nil)
	check("leaving sheet hides target",not contains(R.ctx(roster).list,102))
	-- The close deadline and a hidden snooze use raw state, not the projection.
	R.adopt(roster,scene(nil),os.time()); ui.view="agents"
	local sent={}
	local hooks={api=H.tern,confirm=function(_,sheet,holding) if not holding then table.insert(sent,sheet.pane) end end,refresh=R.refilter}
	local sheet={kind="close",pane=102,extra={title="close later"}}
	check("close holds",Close.hold(roster,sheet,102,hooks))
	local held=roster.close_undo.held[102]
	R.adopt(roster,scene("Work"),os.time())
	check("hidden close retains undo",roster.close_undo.held[102]==held)
	local timer=H.timers[#H.timers]; H.clock+=7000; timer.fn()
	check("hidden close delivers on own timer",#sent==1 and sent[1]==102)
	local raw=roster.list; local hidden=raw.agents[1]
	hidden.lane="idle"; hidden.dismissed=true; hidden.snoozed=true; hidden.snooze_until=os.time()-1
	check("raw hidden snooze expires",table.find(Snooze.to_wake({list=raw,settings=roster.settings,now=os.time()},{}),102)~=nil)
	-- Removing focus is an identity path: the old list and UI contract remain.
	local off=scene("Work"); off.focus=nil
	R.adopt(roster,off,os.time()); ctx=R.ctx(roster)
	check("switch off keeps raw identity",ctx.list==off and ctx.raw_list==off and #ctx.list.agents==11)
end
return Cases
