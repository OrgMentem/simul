--!nonstrict
local Search=require("../lib/search")
local W=require("../lib/wmodel")
local sample=require("./samples/model")
local T = require("./helpers/check")
local check = T.check
local function copy(v) if type(v)~="table" then return v end local o={} for k,x in v do o[k]=copy(x) end return o end
local list=copy(sample.list)
list.focus={mode="Work",view={"dev"},mapped={"dev"}}
list.focus_spheres_file='{"version":2,"spheres":[{"name":"dev","projects_folder":"/work"},{"name":"pim","projects_folder":"/personal"},{"name":"oss","projects_folder":"/oss"}]}'
list.focus_home="/test"
list.agents={copy(sample.list.agents[2]),copy(sample.list.agents[3]),copy(sample.list.agents[1])}
list.agents[1].spheres={"dev"}
list.agents[2].spheres={"oss"}; list.agents[2].cwd="/personal/shared"
list.agents[3].spheres={}; list.agents[3].cwd="/loose"
list.places={{name="past-only",cwd="/personal/past"},{name="loose-place",cwd="/loose/place"}}
list.folder_spheres={["/personal/past"]={"pim"},["/loose/place"]={}}
local r={list=list,settings={},ui={cursor={},drafts={}}}
local function refresh() Search.refresh(r,{},nil,sample.now,true); return r.focus_counts end
local function sum(s)
	local n=s.other.once_need
	for _,d in s.spheres do n+=d.once_need end
	return n
end
local s=refresh()
check("hidden and need lists",s.hidden==1 and s.need==1 and #s.hidden_agents==1 and #s.needs_agents==1)
check("a hidden agent counts in its display sphere only",s.spheres[3].once_need==1 and s.spheres[3].hidden_need==1 and s.spheres[2].hidden_need==0)
check("no-sphere need stays in view in its own row",s.other.in_view and s.other.once_need==0 and s.other.hidden==0 and s.other.need==1 and s.other.agents==1)
check("rows add up",sum(s)==s.need)
check("live and past projects each have one tile, in their display sphere",#s.spheres[2].projects==1 and #s.spheres[3].projects==1)
check("no-sphere tiles include loose place",#s.other.projects==2)
r.ui.editing=102; r.ui.search={text="nothing matches",cursor=0}; s=refresh()
check("engagement and search do not erase hidden counts",s.need==1 and sum(s)==1 and #r.filtered.list.agents==0)
r.ui.editing=nil; r.ui.search=nil
r.focus_override={spheres={}}; s=refresh()
check("empty Choose hides every sphere agent",s.hidden==2 and s.need==2 and sum(s)==2 and #r.focus_scope.agents==1)
check("no-sphere agents stay in an empty Choose",s.other.in_view and s.other.hidden==0 and r.focus_scope.agents[1].cwd=="/loose")
r.focus_override={all=true}; s=refresh()
check("All shows the same project tiles without hidden counts",s.hidden==0 and s.need==0 and sum(s)==0 and s.other.in_view and #s.spheres[2].projects==1 and #s.spheres[3].projects==1)
local remote=copy(list); remote.window="remote"
remote.agents={copy(list.agents[2]),copy(list.agents[3])}
remote.agents[2].pane=202
local merged=W.merge(list,{remote},sample.now)
r.list=merged; r.focus_override=nil; s=refresh()
check("all windows deduplicates panes",#merged.agents==4)
check("all windows keeps a remote no-sphere agent in view",s.hidden==1 and s.need==1 and sum(s)==1 and s.other.once_need==0 and s.other.agents==2)
-- A closed window's row a sphere hides: the lanes show those with all windows.
r.list=copy(list); r.list.agents={}; r.list.folder_spheres["/oss/bg"]={"oss"}
r.list.background={{pane=901,window="closed",title="t",project="p",cwd="/oss/bg",needs=true,working=false,since=sample.now}}
r.settings.all_windows=true; s=refresh()
check("a hidden closed window's row counts as hidden",s.hidden==1 and s.need==1 and s.spheres[3].once_need==1 and s.spheres[3].hidden==1 and sum(s)==1)
r.settings.all_windows=false; s=refresh()
check("without all windows the lanes show no such row, so none is hidden",s.hidden==0 and s.need==0)
-- A crew needs you once: by the member that needs you, not by a lead that only shows the crew's lane.
r.list=copy(list); r.list.agents[2].own_lane="working"; r.list.agents[2].crew=r.list.agents[2].pane
local member=copy(list.agents[2]); member.pane=777; member.crew=r.list.agents[2].pane; member.hidden_in_crew=true; member.own_lane="needs"
table.insert(r.list.agents,member); s=refresh()
check("a crew in needs you counts once, by its card",s.hidden==2 and s.need==1 and sum(s)==1)
local builds,which=0,0
local build=Search.Counts.build
local Spheres =require("../lib/spheres"); local original=Spheres.which
Search.Counts.build=function(...) builds+=1; return build(...) end
Spheres.which=function(...) which+=1; return original(...) end
r.list=copy(list); r.list.focus=nil; r.focus_override={all=true}; refresh()
check("a list with no focus does no counting or sphere computation",builds==0 and which==0 and r.focus_counts==nil and r.focus_override==nil)
Search.Counts.build=build; Spheres.which=original

-- A view splits a crew: the eye and another window's note count what is on each side of it.
local Links=require("../lib/links")
local function crew(view, lead_lane, worker_lane)
	local l=copy(list); l.focus={mode="Work",view=view,mapped=view}; l.places={}; l.folder_spheres={}
	local lead,worker=copy(sample.list.agents[2]),copy(sample.list.agents[3])
	lead.spheres,worker.spheres={"dev"},{"pim"}
	lead.lane,worker.lane=lead_lane,worker_lane
	lead.state,worker.state="working","working"
	lead.omp_session,worker.omp_session="lead","worker"
	worker.lineage={parent_session="lead"}; worker.reports_to="parent"
	l.agents={lead,worker}
	Links.project(l,{})
	local roster={list=l,settings={},ui={cursor={},drafts={}}}
	Search.refresh(roster,{},nil,sample.now,true)
	local note=W.others({{window="o",needs=0,working=0,idle=0,bar=false,focus_agents=W.summary(l).focus_agents}},l.focus)[1]
	return roster.focus_counts.need, note.needs
end
for _, case in {
	-- view, lead's own lane, worker's own lane, hidden need, need in view
	{"dev","working","needs",1,0}, {"dev","needs","needs",1,1}, {"dev","needs","working",0,1},
	{"pim","working","needs",0,1}, {"pim","needs","needs",1,1}, {"pim","needs","working",1,0},
} do
	local eye,note=crew({case[1]},case[2],case[3])
	local name=case[1].." lead "..case[2].." worker "..case[3]
	check("split crew eye: "..name, eye==case[4])
	check("split crew note: "..name, note==case[5])
end

T.done()
