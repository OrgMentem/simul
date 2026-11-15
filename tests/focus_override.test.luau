--!nonstrict
-- Fixture-only resolution and raw-data boundaries. No Tern or filesystem API.
local Search = require("../lib/search")
local C = require("../lib/contracts")
local sample = require("./samples/model")
local function check(name, ok) assert(ok, name); print("ok override: " .. name) end
local function copy(v)
	if type(v) ~= "table" then return v end
	local out = {}; for k, x in v do out[k] = copy(x) end; return out
end
local list = copy(sample.list)
list.focus = {mode="Work", view={"dev"}, how="mode"}
list.focus_home = "/test"
list.focus_areas_file = '{"version":1,"areas":[{"name":"dev","paths":["/work"]},{"name":"pim","paths":["/personal"]},{"name":"oss","paths":["/oss"]}]}'
for _, a in list.agents do a.areas = if a.pane == 101 then {"dev"} else {"pim"} end
list.agents[1].areas = {}
list.folder_areas = {["/work/place"]={"dev"}, ["/personal/place"]={"pim"}}
list.places = {{name="work",cwd="/work/place"},{name="personal",cwd="/personal/place"}}
list.facts.others = {{window="other",needs=1,working=0,idle=0,focus_agents={{lane="needs",areas={"dev"}},{lane="needs",areas={"pim"}}}}}
local past = {["/work/past"]={{file="dev.jsonl"}},["/personal/past"]={{file="pim.jsonl"}}}
local layers = {repos={{n="work",c="/work/repo"},{n="personal",c="/personal/repo"}}}
local function roster()
	return {list=list, settings={domain_focus=true}, ui={drafts={},cursor={},view="agents",search={text="",cursor=0}}}
end
local r, second = roster(), roster()
local function refresh(target) Search.refresh(target or r,past,layers,sample.now,true) end
refresh(); refresh(second)
check("follow resolves before projection",r.focus_view.kind=="follow" and #r.focus_scope.agents==2 and r.focus_scope.agents[1].pane==102 and #r.focus_scope.places==1)
check("follow file identity",r.focus_view.file==list.focus and r.focus_view.areas==list.focus.view)
r.focus_override={all=true}; refresh()
check("All returns raw list itself",r.focus_scope==list and Search.current(r,sample.now)==list)
check("All restores earlier past and layer projections",r.focus_past==past and r.focus_layers==layers)
check("All restores other-window totals separately",r.focus_others[1].needs==2 and list.facts.others[1].needs==1)
check("another roster still follows",second.focus_view.kind=="follow" and #second.focus_scope.agents==2)
r.ui.search.text="Publish"; refresh()
check("All searches raw agents",#r.filtered.list.agents==1)
r.ui.search.text=""; r.focus_override={areas={"pim"}}; refresh()
check("Choose uses its own areas, plus the no-area agent",r.focus_view.kind=="choose" and #r.focus_scope.agents==10 and #r.focus_scope.places==1 and r.focus_scope.places[1].name=="personal")
check("Choose projects past and layers",r.focus_past["/work/past"]==nil and r.focus_past["/personal/past"]~=nil and #r.focus_layers.repos==1 and r.focus_layers.repos[1].n=="personal")
check("Choose hidden checks",Search.Focus.hidden(r,101) and not Search.Focus.hidden(r,104) and not Search.Focus.hidden(r,102))
check("raw focus untouched",list.focus.mode=="Work" and table.concat(list.focus.view,",")=="dev" and #list.agents==11)
r.focus_override={areas={}}; refresh()
check("empty Choose hides every area agent",#r.focus_scope.agents==1 and r.focus_scope.agents[1].pane==102 and #r.focus_layers.repos==0 and next(r.focus_past)==nil)
r.focus_override={all=true}; list.focus={mode="Personal",view={"pim"},how="mode"}; refresh()
check("mode change ends override",r.focus_override==nil and r.focus_view.kind=="follow")
r.focus_override={all=true}; list.focus={view=nil,how="none"}; refresh()
check("mode to none ends override",r.focus_override==nil)
r.focus_override={all=true}; list.focus={mode="Work",view={"dev"},how="mode"}; refresh()
check("none to mode ends override",r.focus_override==nil)
r.focus_override={areas={"pim"}}; list.focus={mode="Work",view={"oss"},how="mode",at=22,by="changed",looks={}}; refresh()
check("mapping and metadata changes keep Choose",r.focus_override~=nil and r.focus_view.kind=="choose" and r.focus_view.areas[1]=="pim")
list.focus={mode="Work",view=nil,how="domains",direct={"missing"},unknown={"missing"}}; refresh()
check("direct list added ends override",r.focus_override==nil)
check("unknown direct focus retains reason and names",r.focus_scope==list and r.focus_view.how=="domains" and r.focus_view.unknown[1]=="missing")
r.focus_override={all=true}; list.focus={mode="Work",view=nil,how="domains",direct={"other"},unknown={"other"}}; refresh()
check("unknown direct list change ends override",r.focus_override==nil)
r.focus_override={all=true}; list.focus={mode="Work",view=nil,how="unmapped"}; refresh()
check("direct list removed ends override",r.focus_override==nil)
check("unmapped mode retains reason",r.focus_scope==list and r.focus_view.how=="unmapped")
r.focus_override={all=true}; r.settings.domain_focus=false; refresh()
check("off clears all focus state",r.focus_override==nil and r.focus_view==nil and r.focus_counts==nil and r.focus_folders==nil and r.focus_others==nil and r.focus_scope==nil)
r.settings.domain_focus=true; refresh()
check("on begins following",r.focus_view.kind=="follow")
local transported=C.read_focus({mode="Work",view=nil,how="domains",direct={"a","b"},unknown={"a","b"}})
check("transport keeps direct and unknown names",table.concat(transported.direct,",")=="a,b" and table.concat(transported.unknown,",")=="a,b")
local changed=copy(transported); changed.direct={"b","a"}
check("roster key sees direct identity",C.focus_key(transported,true)~=C.focus_key(changed,true))
check("export key ignores direct identity",C.focus_key(transported)==C.focus_key(changed))
local stale=roster(); refresh(stale); stale.settings.domain_focus=false
check("action rejects an off roster with stale focus",not Search.Focus.change(stale,"focus-all") and stale.focus_override==nil)
stale.settings.domain_focus=true; stale.focus_view=nil
check("action waits for the first focus snapshot",not Search.Focus.change(stale,"focus-all"))
r.list.focus={mode="Work",view={"dev"},direct={"dev","pim"},how="domains"}
refresh(); r.focus_override={all=true}
r.list.focus={mode="Work",view={"dev"},direct={"pim","dev"},how="domains"}; refresh()
check("direct list reorder ends override",r.focus_override==nil)
r.focus_override={all=true}; r.list.focus={mode="Work",view=nil,direct={},how="domains"}; refresh()
check("empty direct list ends override and follows everything",r.focus_override==nil and r.focus_scope==list)
check("view equality distinguishes All and empty Choose",not Search.Focus.same(nil,{}) and not Search.Focus.same({},nil))
check("view equality compares names and lengths",Search.Focus.same({"dev"},{"dev"}) and not Search.Focus.same({"dev"},{"pim"}) and not Search.Focus.same({"dev"},{"dev","pim"}))

-- The lens passes through All. Its memory is part of the override, so the
-- same lifetime guard removes both; UI never holds a second chosen set.
local function act(name, value)
	check("accepted "..name, Search.Focus.change(r,name,value))
	refresh()
end
r.list.focus={mode="Work",view={"dev"},how="mode"}; refresh()
act("focus-all")
check("All remembers follow set",r.focus_override.before[1]=="dev")
act("focus-all")
check("repeated All retains remembered set",r.focus_override.before[1]=="dev")
act("focus-choose")
check("Choose restores follow through All",table.concat(r.focus_view.areas,",")=="dev")
act("focus-area","pim"); act("focus-all"); act("focus-choose")
check("Choose restores earlier Choose",table.concat(r.focus_view.areas,",")=="dev,pim")
act("focus-area","dev"); act("focus-area","pim"); act("focus-all"); act("focus-choose")
check("Choose restores remembered empty set",#r.focus_view.areas==0)
act("focus-follow"); r.list.focus={how="none"}; refresh(); act("focus-all"); act("focus-choose")
check("plain All initializes every areas file area",table.concat(r.focus_view.areas,",")=="dev,pim,oss")
check("Choose never includes no area",not table.find(r.focus_view.areas,""))
for _,ending in {"mode","direct","follow","off","reload"} do
	r.list.focus={mode="Work",view={"dev"},how="mode"}; refresh()
	act("focus-all")
	check(ending.." starts with memory",r.focus_override.before[1]=="dev")
	if ending=="mode" then r.list.focus={mode="Personal",view={"pim"},how="mode"}; refresh()
	elseif ending=="direct" then r.list.focus={mode="Work",direct={"pim"},view={"pim"},how="domains"}; refresh()
	elseif ending=="follow" then act("focus-follow")
	elseif ending=="off" then r.settings.domain_focus=false; refresh(); r.settings.domain_focus=true; refresh()
	else r=roster(); refresh() end
	check(ending.." clears remembered override",r.focus_override==nil)
	act("focus-choose")
	check(ending.." Choose starts from current follow",Search.Focus.same(r.focus_view.areas,r.list.focus.view))
end
