--!nonstrict
local F = require("../lib/focus_controls")
local VM = require("../lib/view_menu")
local Info = require("../lib/info")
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
list.focus_areas_file='{"version":1,"areas":[{"name":"dev","paths":["/work"]},{"name":"pim","paths":["/personal"]}]}'
for _,a in list.agents do a.areas=if a.pane==101 then {"dev"} else {"pim"} end
list.agents[1].areas={}
local r={list=list,settings={},ui={view="agents",lane="needs",cursor={},drafts={},settings_cols=160,settings_rows=48}}
local function refresh() Search.refresh(r,{},{},sample.now,true); return {settings=r.settings,ui=r.ui,focus_view=r.focus_view,focus_ended=r.focus_ended,focus_counts=r.focus_counts,logos={}} end
local ctx=refresh()
check("empty no-area row stays absent",not F.no_area({no_area={agents=0,projects={}}}))
local function action(node) return node.p.actions and node.p.actions.click end
local function keep(node,act)
	return Fake.by_key(node,"keep-"..act)~=nil
end
-- Find's eye: a plain button (no keyboard) that opens the view menu, with
-- the count of hidden agents that need you.
local eye=VM.eye(ctx,false,false)
check("eye in Agents while areas are on",eye~=nil and r.focus_counts.hidden>0)
check("eye opens the view menu with its own tap",action(eye)=="layers=menu" and not keep(eye,"fc-open"))
check("eye shows raw unique hidden need",#Fake.by_class(eye,"ar-fc-need")==1 and string.find(Fake.text(eye),tostring(r.focus_counts.need),1,true)~=nil)
-- The menu opened from the eye: plain buttons.
r.ui.layers_open=true
local plain=VM.panel(ctx)
check("eye's menu shows the areas alone in Agents",plain~=nil and Fake.by_key(plain,"areas")~=nil and Fake.by_key(plain,"tabs")==nil)
check("eye's menu rows are plain buttons",action(Fake.by_key(plain,"r1"))=="focus-area=dev" and not keep(plain,"focus-area=dev"))
Search.Focus.change(r,"focus-all"); ctx=refresh()
r.ui.layers_open=nil
r.ui.search_open=true; ctx=refresh()
local calls, focuses={},{}
local function run(act,value,n,key)
	table.insert(calls,{act,value,n,key})
	if act=="search" then r.ui.search_open=true
	elseif string.sub(act,1,6)=="focus-" then Search.Focus.change(r,act,value); ctx=refresh() end
end
local function focus(path) table.insert(focuses,path or "field") end
local function act(name,value,n,key) return F.act(ctx,name,value,n,key,run,focus) end
-- ⇥ from find: the menu at Areas, its controls keep the keyboard.
act("fc-open")
check("tab opens the menu's areas with the lens cursor",F.open(ctx) and r.ui.layers_open==true and r.ui.vm_tab=="areas" and r.ui.focus_cursor==0 and r.ui.focus_override==nil)
local tree=VM.panel(ctx)
for _,name in {"focus-follow","focus-all","focus-choose","info=areas","fc-map"} do check("field control "..name,keep(tree,name)) end
for i,row in r.focus_counts.areas do
	local drawn=Fake.by_key(tree,"r"..i)
	check("row from counts "..row.name,drawn~=nil and keep(drawn,"focus-area="..row.name))
	check("row count "..row.name,Fake.text(Fake.by_key(drawn,"count"))==(if row.once_need>0 then tostring(row.once_need) else ""))
	check("project stack from counts "..row.name,#Fake.by_class(drawn,"ar-fc-tile")==math.min(3,#row.projects))
end
check("no area toggles All, never joins Choose",keep(tree,"focus-toggle-all"))
check("no prose before info",#Fake.by_class(tree,"ar-info-pop")==0)
Info.act(ctx.ui,"info","areas"); tree=VM.panel(ctx)
check("info hangs its prose from the lens row, over the list",#Fake.by_class(Fake.by_key(tree,"top"),"ar-info-pop")==1 and #Fake.by_class(Fake.by_key(tree,"list"),"ar-info-pop")==0)
check("its callout keeps the keyboard and closes it",keep(Fake.by_class(tree,"ar-info-pop")[1],"info=areas"))
Info.act(ctx.ui,"fc-lens",nil); check("any other act closes info",#Fake.by_class(VM.panel(ctx),"ar-info-pop")==0)
act("fc-lens",nil,-1); check("lens arrow calls follow",calls[#calls][1]=="focus-follow")
act("fc-lens","1"); check("dock lens direction calls All",calls[#calls][1]=="focus-all")
act("fc-lens","1"); check("lens arrow calls Choose",calls[#calls][1]=="focus-choose")
act("fc-move","1"); check("down moves into the menu's first area",r.ui.focus_cursor==1 and focuses[#focuses]=="main.app.row.find.vm.areas.list.inner.r1")
act("fc-activate"); check("space calls area and stays",calls[#calls][1]=="focus-area" and calls[#calls][2]=="dev" and F.open(ctx))
act("fc-activate","close"); check("enter calls area and closes the menu",calls[#calls][1]=="focus-area" and not F.open(ctx) and r.ui.layers_open==nil and focuses[#focuses]=="field")
act("fc-open"); act("fc-close"); check("close returns field",not F.open(ctx) and r.ui.layers_open==nil and r.ui.search_open and focuses[#focuses]=="field")
act("fc-open"); check("second open resets lens cursor",F.open(ctx) and r.ui.focus_cursor==0)
act("fc-move",nil,-1); check("up wraps to Edit mapping",r.ui.focus_cursor==#r.focus_counts.areas+2)
check("the cursor marks Edit mapping",string.find(Fake.by_key(VM.panel(ctx),"map").p.class or "","is-cur",1,true)~=nil)
act("fc-move",nil,-1); act("fc-activate")
check("no area keyboard toggles All",calls[#calls][1]=="focus-toggle-all")
act("fc-type",nil,nil,{name="x",text="x"})
check("other key returns to search only",not F.open(ctx) and r.ui.layers_open==nil and calls[#calls][1]=="search-edit")
act("fc-open"); act("fc-open"); check("tab again closes the menu",not F.open(ctx) and r.ui.layers_open==nil)
act("fc-open"); act("fc-map")
check("Edit mapping opens the Focus table in Settings › Projects",calls[#calls][1]=="sheet-settings" and calls[#calls][2]=="projects.focus" and not F.open(ctx))
for _,bad in {"unmapped","domains"} do
	r.focus_override=nil; list.focus={mode=if bad=="unmapped" then "Work" else nil,view=nil,how=bad,direct=if bad=="domains" then {"missing"} else nil,unknown=if bad=="domains" then {"missing"} else nil}
	ctx=refresh(); r.ui.search_open=true; r.ui.focus_panel=true; r.ui.layers_open=true
	check(bad.." eye has no warning",#Fake.by_class(VM.eye(ctx,true,false),"ar-fc-warning")==0 and #Fake.by_class(VM.eye(ctx,true,false),"ar-fc-need")==0)
	check(bad.." lens has no warning",#Fake.by_class(VM.panel(ctx),"ar-fc-warning")==0 and #Fake.by_class(VM.panel(ctx),"ar-fc-seg")==3)
	local note=#Fake.by_class(VM.panel(ctx),"ar-fc-note")
	if bad=="unmapped" then check("unmapped Focus is by design: no note",note==0)
	else check(bad.." list says why",note==1 and string.find(Fake.text(VM.panel(ctx)),"showing all areas",1,true)~=nil) end
	for _,row in r.focus_counts.areas do check(bad.." row in view",row.in_view) end
end
list=copy(list); list.focus={mode=nil,view=nil,how="absent"}; list.focus_areas_file=nil; r.list=list; ctx=refresh(); r.ui.focus_panel=true; r.ui.layers_open=true
check("no areas file has no area rows",#r.focus_counts.areas==0)
local segs=Fake.by_class(VM.panel(ctx),"ar-fc-seg")
check("no Focus on: Follow Focus stays, dimmed, beside All and Choose",#segs==3 and Fake.has_class(segs[1],"is-dim") and not Fake.has_class(segs[2],"is-dim"))
check("no Focus on: Follow Focus is the lit choice until you pick All",r.focus_view.kind=="follow" and Fake.has_class(segs[1],"is-on") and not Fake.has_class(segs[2],"is-on"))
local hint=Fake.by_class(VM.panel(ctx),"ar-fc-hint")
check("dimmed Follow Focus: its reason stands in place of the area rows",#hint==1 and string.find(Fake.text(hint[1]),"No program reports your Focus yet",1,true)~=nil and #Fake.by_class(VM.panel(ctx),"ar-fc-row")==0)
check("dimmed Follow Focus offers to stop following",string.find(Fake.text(VM.panel(ctx)),"Stop following Focus",1,true)~=nil)
for _,block in {"sheet","page","closed"} do
	r.ui.sheet=nil; r.ui.page=nil; r.ui.search_open=true; r.ui.focus_panel=true; r.ui.layers_open=true
	if block=="sheet" then r.ui.sheet={kind="keys"} elseif block=="page" then r.ui.page={} else r.ui.search_open=false end
	check(block.." gives the keys back",not F.open(ctx))
end
r.ui.sheet=nil; r.ui.page=nil; r.ui.layers_open=nil

-- 0.234.0: a Focus change that ends All says so and offers to stop following.
list=copy(sample.list); for _,a in list.agents do a.areas={"dev"} end
list.focus_home="/test"; list.focus_areas_file='{"version":1,"areas":[{"name":"dev","paths":["/work"]},{"name":"pim","paths":["/personal"]}]}'
list.focus={mode="Work",view={"dev"},how="mode"}; r.list=list; r.settings={}; ctx=refresh()
r.ui.search_open=nil; r.ui.focus_panel=nil; r.ui.layers_open=true
check("no note while nothing ended",#Fake.by_class(VM.panel(ctx),"ar-fc-ended")==0)
Search.Focus.change(r,"focus-all"); ctx=refresh()
-- 0.244.0: a pick while following lasts until the Focus changes, and the
-- menu offers to keep it at once.
local keep=Fake.by_class(VM.panel(ctx),"ar-fc-ended")
check("All while following says it lasts until the Focus changes, and its button stops following",#keep==1
	and string.find(Fake.text(keep[1]),"until your Focus changes",1,true)~=nil and action(Fake.by_key(keep[1],"stop"))=="focus-stop")
list.focus={mode="Personal",view={"pim"},how="mode"}; ctx=refresh()
local ended=Fake.by_class(VM.panel(ctx),"ar-fc-ended")
check("the note names the Focus that came on",#ended==1 and string.find(Fake.text(ended[1]),"Personal came on",1,true)~=nil)
check("its button stops following",Fake.by_key(ended[1],"stop")~=nil and action(Fake.by_key(ended[1],"stop"))=="focus-stop")
Search.Focus.change(r,"focus-follow"); ctx=refresh()
check("any pick drops the note",#Fake.by_class(VM.panel(ctx),"ar-fc-ended")==0)
