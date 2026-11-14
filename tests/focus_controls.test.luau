--!nonstrict
local F = require("../lib/focus_controls")
local Search = require("../lib/search")
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
local sample = require("./samples/model")
U.use(Fake.ui)
local function check(name, ok) assert(ok,name); print("ok controls: "..name) end
local function copy(v) if type(v)~="table" then return v end; local out={}; for k,x in v do out[k]=copy(x) end; return out end
local list=copy(sample.list)
list.focus={mode="Work",view={"dev"},how="mode"}
list.focus_home="/test"
list.focus_registry='{"version":1,"domains":[{"name":"dev","paths":["/work"]},{"name":"pim","paths":["/personal"]}]}'
for _,a in list.agents do a.domains=if a.pane==101 then {"dev"} else {"pim"} end
list.agents[1].domains={}
local r={list=list,settings={domain_focus=true},ui={view="agents",lane="needs",cursor={},drafts={}}}
local function refresh() Search.refresh(r,{},{},sample.now,true); return {settings=r.settings,ui=r.ui,focus_view=r.focus_view,focus_counts=r.focus_counts,logos={}} end
local ctx=refresh()
check("empty no-domain row stays absent",not F.no_domain({no_domain={agents=0,projects={}}}))
local function action(node) return node.p.actions and node.p.actions.click end
local function keep(node,act)
	return Fake.by_key(node,"keep-"..act)~=nil
end
local scope=F.scope(ctx)
check("scope at rest while hidden",scope~=nil and r.focus_counts.hidden>0)
check("scope opens through keyboard-persisting field",keep(scope,"fc-open") and action(scope)==nil)
check("scope shows raw unique hidden need",#Fake.by_class(scope,"ar-fc-need")==1 and string.find(Fake.text(scope),tostring(r.focus_counts.need),1,true)~=nil)
Search.Focus.change(r,"focus-all"); ctx=refresh()
check("scope absent at rest with no hidden agent",F.scope(ctx)==nil)
r.ui.search_open=true; ctx=refresh()
check("scope always present in open field",F.scope(ctx)~=nil)
local calls, focuses={},{}
local function run(act,value,n,key)
	table.insert(calls,{act,value,n,key})
	if act=="search" then r.ui.search_open=true
	elseif string.sub(act,1,6)=="focus-" then Search.Focus.change(r,act,value); ctx=refresh() end
end
local function focus(path) table.insert(focuses,path or "field") end
local function act(name,value,n,key) return F.act(ctx,name,value,n,key,run,focus) end
act("fc-open")
check("open selects lens without a second view",F.open(ctx) and r.ui.focus_cursor==0 and r.ui.focus_override==nil)
local tree=F.panel(ctx)
for _,name in {"focus-follow","focus-all","focus-choose","fc-info","fc-map"} do check("field control "..name,keep(tree,name)) end
for i,row in r.focus_counts.domains do
	local drawn=Fake.by_key(tree,"r"..i)
	check("row from counts "..row.name,drawn~=nil and keep(drawn,"focus-domain="..row.name))
	check("row count "..row.name,Fake.text(Fake.by_key(drawn,"count"))==(if row.once_need>0 then tostring(row.once_need) else ""))
	check("project stack from counts "..row.name,#Fake.by_class(drawn,"ar-fc-tile")==math.min(3,#row.projects))
end
check("no domain toggles All, never joins Choose",keep(tree,"focus-toggle-all"))
check("scrim keeps keyboard",keep(F.scrim(ctx),"fc-close"))
check("list gaps keep keyboard",keep(tree,"stay"))
check("no prose before info",#Fake.by_class(tree,"ar-fc-note")==0)
act("fc-info"); tree=F.panel(ctx)
check("one info reveals prose",#Fake.by_class(tree,"ar-fc-note")==1)
act("fc-info")
act("fc-lens",nil,-1); check("lens arrow calls follow",calls[#calls][1]=="focus-follow")
act("fc-lens","1"); check("dock lens direction calls All",calls[#calls][1]=="focus-all")
act("fc-lens","1"); check("lens arrow calls Choose",calls[#calls][1]=="focus-choose")
act("fc-move","1"); check("down moves into first domain",r.ui.focus_cursor==1 and string.find(focuses[#focuses],".r1",1,true)~=nil)
act("fc-activate"); check("space calls domain and stays",calls[#calls][1]=="focus-domain" and calls[#calls][2]=="dev" and F.open(ctx))
act("fc-activate","close"); check("enter calls domain and closes",calls[#calls][1]=="focus-domain" and not F.open(ctx) and focuses[#focuses]=="field")
act("fc-open"); act("fc-close"); check("close returns field",not F.open(ctx) and r.ui.search_open and focuses[#focuses]=="field")
act("fc-open"); check("second open resets lens cursor",F.open(ctx) and r.ui.focus_cursor==0)
act("fc-move",nil,-1); check("up wraps to footer",r.ui.focus_cursor==#r.focus_counts.domains+2)
act("fc-move",nil,-1); act("fc-activate")
check("no domain keyboard toggles All",calls[#calls][1]=="focus-toggle-all")
act("fc-type",nil,nil,{name="x",text="x"})
check("other key returns to search only",not F.open(ctx) and calls[#calls][1]=="search-edit")
act("fc-open"); act("fc-map")
check("mapping footer opens Focus settings",calls[#calls-1][1]=="sheet-settings" and calls[#calls][1]=="settings-page" and calls[#calls][2]=="4" and not F.open(ctx))
for _,bad in {"unmapped","domains"} do
	r.focus_override=nil; list.focus={mode=if bad=="unmapped" then "Work" else nil,view=nil,how=bad,direct=if bad=="domains" then {"missing"} else nil,unknown=if bad=="domains" then {"missing"} else nil}
	ctx=refresh(); r.ui.search_open=false
	check(bad.." scope absent at rest",F.scope(ctx)==nil)
	r.ui.search_open=true; r.ui.focus_panel=true
	check(bad.." scope warns without count",#Fake.by_class(F.scope(ctx),"ar-fc-warning")==1 and #Fake.by_class(F.scope(ctx),"ar-fc-need")==0)
	check(bad.." lens warns",#Fake.by_class(F.panel(ctx),"ar-fc-warning")==1)
	for _,row in r.focus_counts.domains do check(bad.." row in view",row.in_view) end
end
list=copy(list); list.focus={mode=nil,view=nil,how="absent"}; list.focus_registry=nil; r.list=list; ctx=refresh(); r.ui.focus_panel=true
check("no registry has no domain rows",#r.focus_counts.domains==0)
check("no mode lens has All and Choose",#Fake.by_class(F.panel(ctx),"ar-fc-seg")==2)
for _,block in {"sheet","page","closed","off"} do
	r.ui.sheet=nil; r.ui.page=nil; r.ui.search_open=true; r.ui.focus_panel=true; r.settings.domain_focus=true
	if block=="sheet" then r.ui.sheet={kind="keys"} elseif block=="page" then r.ui.page={} elseif block=="closed" then r.ui.search_open=false else r.settings.domain_focus=false end
	check(block.." suppresses panel and scrim",F.panel(ctx)==nil and F.scrim(ctx)==nil)
end
r.settings.domain_focus=false; ctx=refresh()
check("off removes all controls and clears panel state",F.scope(ctx)==nil and F.panel(ctx)==nil and F.scrim(ctx)==nil and r.ui.focus_panel==nil and r.ui.focus_cursor==nil)
local before=#calls; act("fc-open"); check("off control has no action",#calls==before)
