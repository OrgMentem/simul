--!nonstrict
local F = require("../lib/focus_controls")
local VM = require("../lib/view_menu")
local FindSpheres = require("../lib/find_spheres")
local TextEdit = require("../lib/textedit")
local Info = require("../lib/info")
local Search = require("../lib/search")
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
local sample = require("./samples/model")
U.use(Fake.ui)
local T = require("./helpers/check")
local check = T.check
local function copy(v) if type(v)~="table" then return v end; local out={}; for k,x in v do out[k]=copy(x) end; return out end
local list=copy(sample.list)
list.focus={mode="Work",view={"dev"},mapped={"dev"},how="mode"}
list.focus_home="/test"
list.focus_spheres_file='{"version":2,"spheres":[{"name":"dev","projects_folder":"/work"},{"name":"pim","projects_folder":"/personal"}]}'
for _,a in list.agents do a.spheres=if a.pane==101 then {"dev"} else {"pim"} end
list.agents[1].spheres={}
local r={list=list,settings={},ui={view="agents",lane="needs",cursor={},drafts={},settings_cols=160,settings_rows=48}}
local function refresh() Search.refresh(r,{},{},sample.now,true); return {settings=r.settings,ui=r.ui,focus_view=r.focus_view,focus_ended=r.focus_ended,focus_counts=r.focus_counts,logos={}} end
local ctx=refresh()
check("empty no-sphere row stays absent",not F.other({other={agents=0,projects={}}}))
local function action(node) return node.p.actions and node.p.actions.click end
local function keep(node,act)
	return Fake.by_key(node,"keep-"..act)~=nil
end
-- A control in the rows' scroller: its click acts, its field only keeps the
-- keyboard, so a hold or a drag that sends only the focus picks nothing.
local function clicks(node,act)
	return node~=nil and action(node)==act and Fake.by_key(node,"keep-stay")~=nil and not keep(node,act)
end
local calls, focuses={},{}
local function run(act,value,n,key)
	table.insert(calls,{act,value,n,key})
	if act=="search" then r.ui.search_open=true
	elseif string.sub(act,1,6)=="focus-" then Search.Focus.change(r,act,value); ctx=refresh() end
end
local function focus(path) table.insert(focuses,path or "field") end
local function act(name,value,n,key) return F.act(ctx,name,value,n,key,run,focus) end
-- One render's look at find (roster.luau `render_main`).
local function sync(now) return FindSpheres.sync(r.ui,r.ui.search_open==true,Search.buffer(r.ui).text,now or 0) end
-- Find's eye with find closed: focus, and the count of hidden agents that
-- need you in quiet ink (a phone draws it as the badge on Find's outline).
-- Its tap opens find with the spheres over the field: a keep-typing field,
-- so the keyboard comes up, and no click.
local eye=VM.eye(ctx,false)
check("eye in Agents while spheres are on",eye~=nil and r.focus_counts.hidden>0 and r.focus_counts.need>0)
check("closed eye's tap opens find, keeping the keyboard",keep(eye,"fc-ffo") and action(eye)==nil)
check("eye counts the hidden need quietly",Fake.text(Fake.by_class(eye,"ar-fc-n")[1])==tostring(r.focus_counts.need) and #Fake.by_class(eye,"ar-fc-warning")==0)
check("eye carries the phone's badge with the same count",string.find(Fake.text(Fake.by_class(eye,"ar-fc-hid")[1]),tostring(r.focus_counts.need),1,true)~=nil)
act("fc-ffo"); sync()
check("find opens with the spheres over its field",r.ui.search_open and calls[#calls][1]=="search" and FindSpheres.shown(r.ui))
local up=VM.panel(ctx)
local sec=Fake.by_key(up,"spheres")
check("the spheres: the note, the rows, then the focus line nearest the field",sec~=nil and #sec.c==4
	and sec.c[2].p.key=="note" and sec.c[3].p.key=="list" and sec.c[4].p.key=="top")
-- Every gap keeps the keyboard: the section is a keep-typing scroller's
-- inner with its field first (the focus line's buttons draw over it), and
-- the menu's own field takes its padding.
check("the spheres take no click, and a field lies behind their gaps",action(up)==nil and Fake.has_class(up,"ar-keep-active")
	and Fake.has_class(sec,"ar-keep-inner") and sec.c[1].p.key=="keep-stay" and Fake.by_key(up,"keep-stay")~=nil)
check("their rows act on a click, and their fields only keep the keyboard",clicks(Fake.by_key(up,"r1"),"focus-sphere=dev"))
local open_eye=VM.eye(ctx,true)
check("open eye folds them, keeping the keyboard",keep(open_eye,"fc-ff") and Fake.has_class(open_eye,"is-on"))
act("fc-ff")
check("its tap folds them: drawn folding once, then gone",sync(0)==true and Fake.has_class(VM.panel(ctx),"is-folding")
	and sync(FindSpheres.FOLD_MS)==false and VM.panel(ctx)==nil and not Fake.has_class(VM.eye(ctx,true),"is-on"))
act("fc-ff"); sync()
check("a second tap unfolds them",FindSpheres.shown(r.ui) and VM.panel(ctx)~=nil and not Fake.has_class(VM.panel(ctx),"is-folding"))
Search.Focus.change(r,"focus-all"); ctx=refresh()
-- ⇥ from find: the keys' cursor in the spheres, over text that folded them.
TextEdit.set(Search.buffer(r.ui),"zz"); sync(0); sync(FindSpheres.FOLD_MS)
check("text folds the spheres",VM.panel(ctx)==nil)
act("fc-open")
check("tab puts the lens cursor in the spheres",F.open(ctx) and r.ui.focus_cursor==0 and r.ui.focus_override==nil and r.ui.layers_open==nil
	and VM.panel(ctx)~=nil and Fake.has_class(VM.eye(ctx,true),"is-on"))
act("fc-ff"); sync(0)
check("the eye's tap ends the cursor and folds the spheres it held up",not F.open(ctx) and VM.panel(ctx)==nil and not FindSpheres.shown(r.ui))
act("fc-open")
TextEdit.set(Search.buffer(r.ui),""); sync()
local tree=VM.panel(ctx)
for _,name in {"focus-follow","focus-all","focus-choose","info=spheres","fc-map"} do check("field control "..name,keep(tree,name)) end
for i,row in r.focus_counts.spheres do
	local drawn=Fake.by_key(tree,"r"..i)
	check("row from counts "..row.name,clicks(drawn,"focus-sphere="..row.name))
	check("row count "..row.name,Fake.text(Fake.by_key(drawn,"count"))==(if row.once_need>0 then tostring(row.once_need) else ""))
	check("project stack from counts "..row.name,#Fake.by_class(drawn,"ar-fc-tile")==math.min(3,#row.projects))
end
check("no sphere toggles All, never joins Choose",clicks(Fake.by_class(tree,"is-none")[1],"focus-toggle-all"))
check("no prose before info",#Fake.by_class(tree,"ar-info-pop")==0)
Info.act(ctx.ui,"info","spheres"); tree=VM.panel(ctx)
check("info hangs its prose from the lens row, over the list",#Fake.by_class(Fake.by_key(tree,"top"),"ar-info-pop")==1 and #Fake.by_class(Fake.by_key(tree,"list"),"ar-info-pop")==0)
check("its callout keeps the keyboard and closes it",keep(Fake.by_class(tree,"ar-info-pop")[1],"info=spheres"))
Info.act(ctx.ui,"fc-lens",nil); check("any other act closes info",#Fake.by_class(VM.panel(ctx),"ar-info-pop")==0)
act("fc-lens",nil,-1); check("lens arrow calls follow",calls[#calls][1]=="focus-follow")
act("fc-lens","1"); check("dock lens direction calls All",calls[#calls][1]=="focus-all")
act("fc-lens","1"); check("lens arrow calls Choose",calls[#calls][1]=="focus-choose")
act("fc-move","1"); check("down moves into the menu's first sphere",r.ui.focus_cursor==1 and focuses[#focuses]=="main.app.row.find.vm.spheres.list.inner.r1")
act("fc-activate"); check("space calls sphere and stays",calls[#calls][1]=="focus-sphere" and calls[#calls][2]=="dev" and F.open(ctx))
act("fc-activate","close"); check("enter calls sphere and ends the cursor",calls[#calls][1]=="focus-sphere" and not F.open(ctx) and focuses[#focuses]=="field")
act("fc-open"); act("fc-close"); check("close returns field",not F.open(ctx) and r.ui.search_open and focuses[#focuses]=="field")
act("fc-open"); check("second open resets lens cursor",F.open(ctx) and r.ui.focus_cursor==0)
act("fc-move",nil,-1); check("up wraps to Edit mapping",r.ui.focus_cursor==#r.focus_counts.spheres+2)
check("the cursor marks Edit mapping",string.find(Fake.by_key(VM.panel(ctx),"map").p.class or "","is-cur",1,true)~=nil)
act("fc-move",nil,-1); act("fc-activate")
check("no sphere keyboard toggles All",calls[#calls][1]=="focus-toggle-all")
act("fc-type",nil,nil,{name="x",text="x"})
check("other key returns to search only",not F.open(ctx) and calls[#calls][1]=="search-edit")
act("fc-open"); act("fc-open"); check("tab again ends the cursor",not F.open(ctx))
act("fc-open"); act("fc-map")
check("Edit mapping opens the Focus table in Settings › Projects",calls[#calls][1]=="sheet-settings" and calls[#calls][2]=="projects.focus" and not F.open(ctx))
for _,bad in {"unmapped","spheres"} do
	r.focus_override=nil; list.focus={mode=if bad=="unmapped" then "Work" else nil,view=nil,how=bad,direct=if bad=="spheres" then {"missing"} else nil,unknown=if bad=="spheres" then {"missing"} else nil}
	ctx=refresh(); r.ui.search_open=true; r.ui.focus_panel=true
	check(bad.." eye has no warning",#Fake.by_class(VM.eye(ctx,true),"ar-fc-warning")==0)
	check(bad.." lens has no warning",#Fake.by_class(VM.panel(ctx),"ar-fc-warning")==0 and #Fake.by_class(VM.panel(ctx),"ar-fc-seg")==3)
	local note=#Fake.by_class(VM.panel(ctx),"ar-fc-note")
	if bad=="unmapped" then check("unmapped Focus is by design: no note",note==0)
	else check(bad.." list says why",note==1 and string.find(Fake.text(VM.panel(ctx)),"showing all spheres",1,true)~=nil) end
	for _,row in r.focus_counts.spheres do check(bad.." row in view",row.in_view) end
	if bad=="spheres" then
		local segs=Fake.by_class(VM.panel(ctx),"ar-fc-seg")
		check("direct Focus keeps Follow Focus lit, not dimmed",not Fake.has_class(segs[1],"is-dim") and Fake.has_class(segs[1],"is-on"))
		check("direct Focus shows sphere rows, not the no-Focus hint",#Fake.by_class(VM.panel(ctx),"ar-fc-hint")==0 and #Fake.by_class(VM.panel(ctx),"ar-fc-row")>0)
		run("focus-sphere","pim")
		local chosen=Fake.text(VM.panel(ctx))
		check("Choose reports hidden agents instead of claiming all spheres show",r.focus_counts.hidden>0
			and string.find(chosen,"agents hidden",1,true)~=nil and string.find(chosen,"showing all spheres",1,true)==nil)
		run("focus-follow")
	end
end
list=copy(list); list.focus={mode=nil,view=nil,how="absent"}; list.focus_spheres_file=nil; r.list=list; ctx=refresh(); r.ui.focus_panel=true
check("no spheres file has no sphere rows",#r.focus_counts.spheres==0)
local segs=Fake.by_class(VM.panel(ctx),"ar-fc-seg")
check("no Focus on: Follow Focus stays, dimmed, beside All and Choose",#segs==3 and Fake.has_class(segs[1],"is-dim") and not Fake.has_class(segs[2],"is-dim"))
check("no Focus on: Follow Focus is the lit choice until you pick All",r.focus_view.kind=="follow" and Fake.has_class(segs[1],"is-on") and not Fake.has_class(segs[2],"is-on"))
local hint=Fake.by_class(VM.panel(ctx),"ar-fc-hint")
check("dimmed Follow Focus: its reason stands in place of the sphere rows",#hint==1 and string.find(Fake.text(hint[1]),"No program reports your Focus yet",1,true)~=nil and #Fake.by_class(VM.panel(ctx),"ar-fc-row")==0)
check("dimmed Follow Focus offers to stop following",string.find(Fake.text(VM.panel(ctx)),"Stop following Focus",1,true)~=nil)
for _,block in {"sheet","page","closed"} do
	r.ui.sheet=nil; r.ui.page=nil; r.ui.search_open=true; r.ui.focus_panel=true
	if block=="sheet" then r.ui.sheet={kind="keys"} elseif block=="page" then r.ui.page={} else r.ui.search_open=false end
	check(block.." gives the keys back",not F.open(ctx))
end
r.ui.sheet=nil; r.ui.page=nil

-- 0.234.0: a Focus change that ends All says so and offers to stop following.
list=copy(sample.list); for _,a in list.agents do a.spheres={"dev"} end
list.focus_home="/test"; list.focus_spheres_file='{"version":2,"spheres":[{"name":"dev","projects_folder":"/work"},{"name":"pim","projects_folder":"/personal"}]}'
list.focus={mode="Work",view={"dev"},mapped={"dev"},how="mode"}; r.list=list; r.settings={}; ctx=refresh()
r.ui.search_open=true; r.ui.focus_panel=nil; r.ui.find_spheres=nil; sync()
check("no note while nothing ended",#Fake.by_class(VM.panel(ctx),"ar-fc-ended")==0)
Search.Focus.change(r,"focus-all"); ctx=refresh()
-- 0.244.0: a pick while following lasts until the Focus changes, and the
-- spheres offer to keep it at once, as a keep-typing field like the rest.
local kept=Fake.by_class(VM.panel(ctx),"ar-fc-ended")
check("All while following says it lasts until the Focus changes, and its button stops following",#kept==1
	and string.find(Fake.text(kept[1]),"until your Focus changes",1,true)~=nil and clicks(Fake.by_key(kept[1],"stop"),"focus-stop"))
list.focus={mode="Personal",view={"pim"},mapped={"pim"},how="mode"}; ctx=refresh()
local ended=Fake.by_class(VM.panel(ctx),"ar-fc-ended")
check("the note names the Focus that came on",#ended==1 and string.find(Fake.text(ended[1]),"Personal came on",1,true)~=nil)
check("its button stops following",clicks(Fake.by_key(ended[1],"stop"),"focus-stop"))
list.focus={mode="Work",view={"dev"},mapped={"dev"},how="mode"}; ctx=refresh()
check("a second Focus change names the current Focus and retains the choice",r.focus_ended.override.all
	and string.find(Fake.text(VM.panel(ctx)),"Work came on",1,true)~=nil)
Search.Focus.change(r,"focus-follow"); ctx=refresh()
check("any pick drops the note",#Fake.by_class(VM.panel(ctx),"ar-fc-ended")==0)

T.done()
