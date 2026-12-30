--!nonstrict
-- Fixture-only resolution and raw-data boundaries. No Tern or filesystem API.
local Search = require("../lib/search")
local C = require("../lib/contracts")
local sample = require("./samples/model")
local T = require("./helpers/check")
local check = T.check
local function copy(v)
	if type(v) ~= "table" then return v end
	local out = {}; for k, x in v do out[k] = copy(x) end; return out
end
local list = copy(sample.list)
list.focus = {mode="Work", view={"dev"},mapped={"dev"}, how="mode"}
list.focus_home = "/test"
list.focus_spheres_file = '{"version":2,"spheres":[{"name":"dev","projects_folder":"/work"},{"name":"pim","projects_folder":"/personal"},{"name":"oss","projects_folder":"/oss"}]}'
for _, a in list.agents do a.spheres = if a.pane == 101 then {"dev"} else {"pim"} end
list.agents[1].spheres = {}
list.folder_spheres = {["/work/place"]={"dev"}, ["/personal/place"]={"pim"}}
list.places = {{name="work",cwd="/work/place"},{name="personal",cwd="/personal/place"}}
list.facts.others = {{window="other",needs=1,working=0,idle=0,focus_agents={{lane="needs",spheres={"dev"}},{lane="needs",spheres={"pim"}}}}}
local past = {["/work/past"]={{file="dev.jsonl"}},["/personal/past"]={{file="pim.jsonl"}}}
local layers = {repos={{n="work",c="/work/repo"},{n="personal",c="/personal/repo"}}}
local function roster()
	return {list=list, settings={}, ui={drafts={},cursor={},view="agents",search={text="",cursor=0}}}
end
local r, second = roster(), roster()
local function refresh(target) Search.refresh(target or r,past,layers,sample.now,true) end
refresh(); refresh(second)
check("follow resolves before projection",r.focus_view.kind=="follow" and #r.focus_scope.agents==2 and r.focus_scope.agents[1].pane==102 and #r.focus_scope.places==1)
check("follow file identity",r.focus_view.file==list.focus and r.focus_view.spheres==list.focus.mapped)
r.focus_override={all=true}; refresh()
check("All returns raw list itself",r.focus_scope==list and Search.current(r,sample.now)==list)
check("All restores earlier past and layer projections",r.focus_past==past and r.focus_layers==layers)
check("All restores other-window totals separately",r.focus_others[1].needs==2 and list.facts.others[1].needs==1)
check("another roster still follows",second.focus_view.kind=="follow" and #second.focus_scope.agents==2)
r.ui.search.text="Publish"; refresh()
check("All searches raw agents",#r.filtered.list.agents==1)
r.ui.search.text=""; r.focus_override={spheres={"pim"}}; refresh()
check("Choose uses its own spheres, plus the no-sphere agent",r.focus_view.kind=="choose" and #r.focus_scope.agents==9 and #r.focus_scope.places==1 and r.focus_scope.places[1].name=="personal")
check("Choose projects past and layers",r.focus_past["/work/past"]==nil and r.focus_past["/personal/past"]~=nil and #r.focus_layers.repos==1 and r.focus_layers.repos[1].n=="personal")
check("Choose hidden checks",Search.Focus.hidden(r,101) and not Search.Focus.hidden(r,104) and not Search.Focus.hidden(r,102))
check("raw focus untouched",list.focus.mode=="Work" and table.concat(list.focus.view,",")=="dev" and #list.agents==10)
r.focus_override={spheres={}}; refresh()
check("empty Choose hides every sphere agent",#r.focus_scope.agents==1 and r.focus_scope.agents[1].pane==102 and #r.focus_layers.repos==0 and next(r.focus_past)==nil)
r.focus_override={all=true}; list.focus={mode="Personal",view={"pim"},mapped={"pim"},how="mode"}; refresh()
check("mode change ends override",r.focus_override==nil and r.focus_view.kind=="follow")
r.focus_override={all=true}; list.focus={view=nil,how="none"}; refresh()
check("mode to none ends override",r.focus_override==nil)
r.focus_override={all=true}; list.focus={mode="Work",view={"dev"},mapped={"dev"},how="mode"}; refresh()
check("none to mode ends override",r.focus_override==nil)
r.focus_override={spheres={"pim"}}; list.focus={mode="Work",view={"oss"},mapped={"oss"},how="mode",at=22,by="changed",looks={}}; refresh()
check("mapping and metadata changes keep Choose",r.focus_override~=nil and r.focus_view.kind=="choose" and r.focus_view.spheres[1]=="pim")
list.focus={mode="Work",view=nil,how="spheres",direct={"missing"},unknown={"missing"}}; refresh()
check("direct list added ends override",r.focus_override==nil)
check("unknown direct focus retains reason and names",r.focus_scope==list and r.focus_view.how=="spheres" and r.focus_view.unknown[1]=="missing")
r.focus_override={all=true}; list.focus={mode="Work",view=nil,how="spheres",direct={"other"},unknown={"other"}}; refresh()
check("unknown direct list change ends override",r.focus_override==nil)
r.focus_override={all=true}; list.focus={mode="Work",view=nil,how="unmapped"}; refresh()
check("direct list removed ends override",r.focus_override==nil)
check("unmapped mode retains reason",r.focus_scope==list and r.focus_view.how=="unmapped")
r.focus_override={all=true}; r.list=copy(list); r.list.focus=nil; refresh()
check("a list with no focus clears all focus state",r.focus_override==nil and r.focus_view==nil and r.focus_counts==nil and r.focus_folders==nil and r.focus_others==nil and r.focus_scope==nil)
r.list=list; refresh()
check("focus back begins following",r.focus_view.kind=="follow")
local transported=C.read_focus({mode="Work",view=nil,how="spheres",direct={"a","b"},unknown={"a","b"}})
check("transport keeps direct and unknown names",table.concat(transported.direct,",")=="a,b" and table.concat(transported.unknown,",")=="a,b")
local changed=copy(transported); changed.direct={"b","a"}
check("roster key sees direct identity",C.focus_key(transported,true)~=C.focus_key(changed,true))
check("export key ignores direct identity",C.focus_key(transported)==C.focus_key(changed))
local stale=roster(); refresh(stale); stale.focus_view=nil
check("action waits for the first focus snapshot",not Search.Focus.change(stale,"focus-all"))
r.list.focus={mode="Work",view={"dev"},mapped={"dev"},direct={"dev","pim"},how="spheres"}
refresh(); r.focus_override={all=true}
r.list.focus={mode="Work",view={"dev"},mapped={"dev"},direct={"pim","dev"},how="spheres"}; refresh()
check("direct list reorder ends override",r.focus_override==nil)
r.focus_override={all=true}; r.list.focus={mode="Work",view=nil,direct={},how="spheres"}; refresh()
check("empty direct list ends override and follows everything",r.focus_override==nil and r.focus_scope==list)
check("view equality distinguishes All and empty Choose",not Search.Focus.same(nil,{}) and not Search.Focus.same({},nil))
check("view equality compares names and lengths",Search.Focus.same({"dev"},{"dev"}) and not Search.Focus.same({"dev"},{"pim"}) and not Search.Focus.same({"dev"},{"dev","pim"}))

-- The lens passes through All. Its memory is part of the override, so the
-- same lifetime guard removes both; UI never holds a second chosen set.
local function act(name, value)
	check("accepted "..name, Search.Focus.change(r,name,value))
	refresh()
end
r.list.focus={mode="Work",view={"dev"},mapped={"dev"},how="mode"}; refresh()
act("focus-all")
check("All remembers follow set",r.focus_override.before[1]=="dev")
act("focus-all")
check("repeated All retains remembered set",r.focus_override.before[1]=="dev")
act("focus-choose")
check("Choose restores follow through All",table.concat(r.focus_view.spheres,",")=="dev")
act("focus-sphere","pim"); act("focus-all"); act("focus-choose")
check("Choose restores earlier Choose",table.concat(r.focus_view.spheres,",")=="dev,pim")
act("focus-sphere","dev"); act("focus-sphere","pim"); act("focus-all"); act("focus-choose")
check("Choose restores remembered empty set",#r.focus_view.spheres==0)
act("focus-follow"); r.list.focus={how="none"}; refresh(); act("focus-all"); act("focus-choose")
check("plain All initializes every spheres file sphere",table.concat(r.focus_view.spheres,",")=="dev,pim,oss")
check("Choose never includes no sphere",not table.find(r.focus_view.spheres,""))
for _,ending in {"mode","direct","follow","off","reload"} do
	r.list.focus={mode="Work",view={"dev"},mapped={"dev"},how="mode"}; refresh()
	act("focus-all")
	check(ending.." starts with memory",r.focus_override.before[1]=="dev")
	if ending=="mode" then r.list.focus={mode="Personal",view={"pim"},mapped={"pim"},how="mode"}; refresh()
	elseif ending=="direct" then r.list.focus={mode="Work",direct={"pim"},view={"pim"},mapped={"pim"},how="spheres"}; refresh()
	elseif ending=="follow" then act("focus-follow")
	elseif ending=="off" then r.list=copy(list); r.list.focus=nil; refresh(); r.list=list; refresh()
	else r=roster(); refresh() end
	check(ending.." clears remembered override",r.focus_override==nil)
	act("focus-choose")
	check(ending.." Choose starts from current follow",Search.Focus.same(r.focus_view.spheres,r.list.focus.mapped))
end

-- follow_focus off (0.233.0): All by default, no Follow Focus, and the
-- Focus no longer ends All or Choose. The window sends view = nil and
-- keeps the Focus's spheres in `mapped`.
local FC = require("../lib/focus_controls")
r=roster(); r.list.focus={mode="Work",view={"dev"},mapped={"dev"},how="mode"}; refresh()
r.focus_override={spheres={"pim"}}; refresh()
r.settings.follow_focus=false
check("turning following off ends the override",Search.current(r,sample.now)==list and r.focus_override==nil)
check("off starts at All with every agent",r.focus_view.kind=="all" and r.focus_view.spheres==nil and r.focus_scope==list)
check("off still offers Follow Focus (the roster turns following on when it is picked)",table.concat((FC.parts(r.focus_view)),",")=="follow,all,choose")
check("off, the view refuses a follow until the setting is on",not Search.Focus.change(r,"focus-follow"))
r.list.focus={mode="Work",view=nil,mapped={"dev"},how="mode"}; refresh()
check("off ignores the Focus's spheres",r.focus_view.kind=="all" and r.focus_scope==list)
act("focus-sphere","pim")
check("off: a toggle starts Choose",r.focus_view.kind=="choose" and table.concat(r.focus_view.spheres,",")=="dev,oss")
act("focus-toggle-all")
check("off: e goes to All and remembers Choose",r.focus_view.kind=="all" and table.concat(r.focus_override.before,",")=="dev,oss")
act("focus-toggle-all")
check("off: e comes back to that Choose, not to Follow Focus",r.focus_view.kind=="choose" and table.concat(r.focus_view.spheres,",")=="dev,oss")
r.list.focus={mode="Personal",view=nil,mapped={"pim"},how="mode"}; refresh()
check("off: a Focus change keeps Choose",r.focus_view.kind=="choose" and table.concat(r.focus_view.spheres,",")=="dev,oss")
r.list.focus={view=nil,how="none"}; refresh()
check("off: the Focus ending keeps Choose",r.focus_view.kind=="choose")
r.list.focus={mode="Personal",view=nil,mapped={"pim"},how="mode"}; refresh()
r.settings.follow_focus=true; Search.current(r,sample.now)
check("back on ends Choose and follows the mapped spheres before the next poll",r.focus_override==nil and r.focus_view.kind=="follow" and table.concat(r.focus_view.spheres,",")=="pim")
check("on: Follow Focus is a part again",table.concat((FC.parts(r.focus_view)),",")=="follow,all,choose")
local simul = require("../lib/simul")
check("follow_focus is on by default; a stored false and a toggle turn it off",simul.settings(nil).follow_focus==true and simul.settings({}).follow_focus==true
	and simul.settings({follow_focus=false}).follow_focus==false and simul.toggle(simul.settings({}),"follow_focus").follow_focus==false)

-- 0.234.0: a Focus change that ends Choose is kept for "Stop following Focus".
r=roster(); r.list.focus={mode="Work",view={"dev"},mapped={"dev"},how="mode"}; refresh()
act("focus-sphere","pim")
local chosen=table.concat(r.focus_view.spheres,",")
r.list.focus={mode="Personal",view={"pim"},mapped={"pim"},how="mode"}; refresh()
check("a Focus change keeps the Choose it ended",r.focus_view.kind=="follow" and r.focus_ended~=nil and r.focus_ended.mode=="Personal" and table.concat(r.focus_ended.override.spheres,",")==chosen)
check("a tap on a sphere that vanished does not discard the choice to restore",
	not Search.Focus.change(r,"focus-sphere","gone") and r.focus_ended~=nil)
local ended=r.focus_ended
r.settings.follow_focus=false; Search.current(r,sample.now)
check("turning following off drops the record",r.focus_ended==nil and r.focus_view.kind=="all")
Search.Focus.stop(r,ended); Search.current(r,sample.now)
check("stop gives the ended Choose back with following off",r.focus_view.kind=="choose" and table.concat(r.focus_view.spheres,",")==chosen and not r.focus_view.follow)
r.list.focus={mode="Work",view=nil,mapped={"dev"},how="mode"}; refresh()
check("and the next Focus change keeps it",r.focus_view.kind=="choose" and table.concat(r.focus_view.spheres,",")==chosen)
r.settings.follow_focus=true; refresh()
r.list.focus={mode="Personal",view={"pim"},mapped={"pim"},how="mode"}; refresh()
check("a Focus change with nothing picked records nothing",r.focus_ended==nil)

-- A rename from Edit spheres: the chosen sphere stays in view through every list.
do
	local V=Search.Focus
	local function file(name) return '{"version":2,"spheres":[{"name":"dev"},{"name":"'..name..'"}]}' end
	local function named(name)
		local out=copy(list); out.focus={mode="Work",view=nil,how="mode"}
		out.focus_spheres_file=file(name)
		for _,a in out.agents do a.spheres={"dev"} end
		out.agents[1].spheres={name}
		return out
	end
	local function shown(target) return target.focus_scope.agents[1] ~= nil and #target.focus_scope.agents==1 end
	local t={list=named("oss"),settings={},ui={drafts={},cursor={},view="agents",search={text="",cursor=0}}}
	t.focus_override={spheres={"oss"}}; refresh(t)
	t.focus_ended={override={all=true,before={"oss"}}}
	V.rename(t,"oss","home"); refresh(t)
	check("a list from before the rename keeps the chosen sphere in view",shown(t))
	local saved={focus=V.dump(t,function(x) return x end)}
	local reloaded={list=t.list,settings={},ui=t.ui,focus_restored=V.load(saved)}
	refresh(reloaded)
	check("a reload keeps it in view",shown(reloaded))
	reloaded.list=named("home"); refresh(reloaded)
	check("the renamed list shows the sphere under its new name",shown(reloaded)
		and reloaded.focus_override.spheres[1]=="home" and reloaded.focus_renames==nil)
	t.list=named("home"); refresh(t)
	check("the remembered choice follows too",shown(t) and t.focus_ended.override.before[1]=="home")
	-- Two renames before any new list, then a list that skips the middle name.
	V.rename(t,"home","lab"); V.rename(t,"lab","den"); refresh(t)
	check("two pending renames keep the old list's sphere",shown(t))
	t.list=named("den"); refresh(t)
	check("a list that skips a name applies both",shown(t) and t.focus_override.spheres[1]=="den" and t.focus_renames==nil)
	V.rename(t,"den","attic"); V.rename(t,"attic","den"); refresh(t)
	check("a rename taken back leaves nothing pending",shown(t) and t.focus_renames==nil)
	V.rename(t,"den","gone"); t.list=named("other"); refresh(t)
	check("a sphere that goes away ends its record",t.focus_renames==nil)
end

T.done()
