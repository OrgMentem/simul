--!nonstrict
local Search=require("../lib/search")
local W=require("../lib/wmodel")
local sample=require("./samples/model")
local function check(name,ok) assert(ok,name); print("ok counts: "..name) end
local function copy(v) if type(v)~="table" then return v end local o={} for k,x in v do o[k]=copy(x) end return o end
local list=copy(sample.list)
list.focus={mode="Work",view={"dev"}}
list.focus_areas_file='{"version":1,"areas":[{"name":"dev","paths":["/work"]},{"name":"pim","paths":["/personal"]},{"name":"oss","paths":["/oss"]}]}'
list.focus_home="/test"
list.agents={copy(sample.list.agents[2]),copy(sample.list.agents[3]),copy(sample.list.agents[1])}
list.agents[1].areas={"dev"}
list.agents[2].areas={"oss","pim"}; list.agents[2].cwd="/personal/shared"
list.agents[3].areas={}; list.agents[3].cwd="/loose"
list.places={{name="past-only",cwd="/personal/past"},{name="loose-place",cwd="/loose/place"}}
list.folder_areas={["/personal/past"]={"pim"},["/loose/place"]={}}
local r={list=list,settings={},ui={cursor={},drafts={}}}
local function refresh() Search.refresh(r,{},nil,sample.now,true); return r.focus_counts end
local function sum(s)
	local n=s.no_area.once_need
	for _,d in s.areas do n+=d.once_need end
	return n
end
local s=refresh()
check("hidden and need lists",s.hidden==1 and s.need==1 and #s.hidden_agents==1 and #s.needs_agents==1)
check("two hidden areas count once in areas file order",s.areas[2].once_need==1 and s.areas[3].once_need==0 and s.areas[2].hidden_need==1 and s.areas[3].hidden_need==1)
check("no-area need stays in view in its own row",s.no_area.in_view and s.no_area.once_need==0 and s.no_area.hidden==0 and s.no_area.need==1 and s.no_area.agents==1)
check("rows add up",sum(s)==s.need)
check("area tiles include shared and past-only projects",#s.areas[2].projects==2 and #s.areas[3].projects==1)
check("no-area tiles include loose place",#s.no_area.projects==2)
r.ui.editing=102; r.ui.search={text="nothing matches",cursor=0}; s=refresh()
check("engagement and search do not erase hidden counts",s.need==1 and sum(s)==1 and #r.filtered.list.agents==0)
r.ui.editing=nil; r.ui.search=nil
r.focus_override={areas={}}; s=refresh()
check("empty Choose hides every area agent",s.hidden==2 and s.need==2 and sum(s)==2 and #r.focus_scope.agents==1)
check("no-area agents stay in an empty Choose",s.no_area.in_view and s.no_area.hidden==0 and r.focus_scope.agents[1].cwd=="/loose")
r.focus_override={all=true}; s=refresh()
check("All hides none but keeps row and tile data",s.hidden==0 and s.need==0 and sum(s)==0 and s.no_area.in_view and #s.areas[2].projects==2)
local remote=copy(list); remote.window="remote"
remote.agents={copy(list.agents[2]),copy(list.agents[3])}
remote.agents[2].pane=202
local merged=W.merge(list,{remote},sample.now)
r.list=merged; r.focus_override=nil; s=refresh()
check("all windows deduplicates panes",#merged.agents==4)
check("all windows keeps a remote no-area agent in view",s.hidden==1 and s.need==1 and sum(s)==1 and s.no_area.once_need==0 and s.no_area.agents==2)
-- A crew needs you once, by its card: its lead counts (whatever its own lane), a member hidden in the card does not.
r.list=copy(list); r.list.agents[2].own_lane="working"; r.list.agents[2].crew=r.list.agents[2].pane
local member=copy(list.agents[2]); member.pane=777; member.crew=r.list.agents[2].pane; member.hidden_in_crew=true; member.own_lane="needs"
table.insert(r.list.agents,member); s=refresh()
check("a crew in needs you counts once, by its card",s.hidden==2 and s.need==1 and sum(s)==1)
local builds,which=0,0
local build=Search.Counts.build
local Areas=require("../lib/areas"); local original=Areas.which
Search.Counts.build=function(...) builds+=1; return build(...) end
Areas.which=function(...) which+=1; return original(...) end
r.list=copy(list); r.list.focus=nil; r.focus_override={all=true}; refresh()
check("a list with no focus does no counting or area computation",builds==0 and which==0 and r.focus_counts==nil and r.focus_override==nil)
Search.Counts.build=build; Areas.which=original
