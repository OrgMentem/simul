--!nonstrict
local C=require("../lib/contracts")
local Spheres =require("../lib/spheres")
local V=require("../lib/focus_view")
local Search=require("../lib/search")
local Model=require("../lib/model")
local sample=require("./samples/model")
local Sessions=require("../lib/v_sessions")
local T = require("./helpers/check")
local check = T.check
local function copy(v) if type(v)~="table" then return v end local t={} for k,x in v do t[k]=copy(x) end return t end
check("nil matches unknown",C.in_view(nil,nil))
check("no spheres match an empty focus",C.in_view(nil,{}) and C.in_view({},{}))
check("no spheres match every focus",C.in_view({},{"dev"}) and C.in_view(nil,{"pim"}))
check("only the display sphere matches", C.in_view({"oss","dev"},{"oss"}) and not C.in_view({"oss","dev"},{"dev"}))
check("disjoint spheres hide",not C.in_view({"pim"},{"dev"}))
local list=copy(sample.list)
list.focus={mode="Work",view={"dev"},mapped={"dev"}}
list.focus_spheres_file='{"version":2,"spheres":[{"name":"dev","projects_folder":"/work","modes":["Work"]},{"name":"pim","projects_folder":"/personal"}]}'
list.focus_home="/test"
for _,a in list.agents do a.spheres=if a.pane==101 or a.pane==105 then {"dev"} else {"pim"} end
list.agents[4].spheres={}
list.places={{name="empty-dev",cwd="/work/empty"},{name="empty-pim",cwd="/personal/empty"}}
list.folder_spheres={["/work/empty"]={"dev"},["/personal/empty"]={"pim"}}
local ui={drafts={},cursor={},folded={},view="agents",search={text="",cursor=0}}
local visible=V.list(list,{"dev"},ui)
check("agent list matches",#visible.agents==3)
local loose=list.agents[4].pane
local function shown(pane) for _,a in visible.agents do if a.pane==pane then return true end end return false end
check("an agent with no spheres (remote) stays",shown(loose) and not shown(102))
check("place list matches",#visible.places==1 and visible.places[1].name=="empty-dev")
check("nil focus is exact identity",V.list(list,nil,ui)==list)
check("raw rows remain unchanged",#list.agents==10 and #list.places==2)
local past={["/work/old"]={{file="dev.jsonl",title="dev",at=1}},["/personal/old"]={{file="pim.jsonl",title="pim",at=1}}}
local layers={repos={{n="empty-pim",c="/work/empty-pim",t=1},{n="repo-pim",c="/personal/repo",t=1}}}
local roster={list=list,ui=ui,raw_repo_projects=layers.repos}
local which=Spheres.which; local calls=0
Spheres.which=function(...) calls+=1; return which(...) end
Search.refresh(roster,past,layers,1,true)
check("four unique new folder lookups",calls==4)
check("past sessions match",roster.focus_past["/work/old"]~=nil and roster.focus_past["/personal/old"]==nil)
check("repository folders match",#roster.focus_layers.repos==1 and roster.focus_layers.repos[1].c=="/work/empty-pim")
check("a repo keeps its distinct project name when focus hides the conflicting place",
	#roster.repo_projects==1 and roster.repo_projects[1].n=="empty-pim (work)")
Search.refresh(roster,past,layers,1,true)
check("unchanged folders do not recompute",calls==4)
for _=1,20 do Search.current(roster,1); Model.projects(roster.focus_scope,1) end
check("renders do not call Spheres.which",calls==4)
ui.sheet=Sessions.open({ui=ui,past=past},"/personal/old")
Search.current(roster,1)
check("engaged sessions sheet keeps its folder",roster.focus_past["/personal/old"]~=nil)
check("real sessions sheet retains its rows",#Sessions.list({past=roster.focus_past},ui.sheet)==1)
ui.sheet=nil; Search.current(roster,1)
check("leaving sessions hides folder",roster.focus_past["/personal/old"]==nil)
past["/work/new"]={}
Search.refresh(roster,past,layers,1,true)
check("one new folder costs one lookup",calls==5)
list.focus_spheres_file=string.gsub(list.focus_spheres_file,"/work","/elsewhere")
Search.refresh(roster,past,layers,1,true)
check("spheres file change recomputes five folders",calls==10)
check("a repo that the changed spheres file leaves in no sphere stays",#roster.focus_layers.repos==1 and roster.focus_layers.repos[1].c=="/work/empty-pim")
Spheres.which=which
do
	local Archive = require("../lib/archive")
	local shared, local_only = "/personal/shared", "/work/local"
	local host = copy(list)
	host.focus_spheres_file = '{"version":2,"spheres":[{"name":"dev","projects_folder":"/work"},{"name":"pim","projects_folder":"/personal"}]}'
	local local_agent, remote, away = host.agents[1], host.agents[2], host.agents[3]
	local_agent.cwd, local_agent.sphere_local, local_agent.spheres = local_only, true, {"dev"}
	remote.cwd, remote.spheres, remote.remote = shared, {}, {host="server",state="ready"}
	away.cwd, away.spheres, away.remote = local_only, {"pim"}, remote.remote
	host.agents = {local_agent, remote, away}
	local r = {list=host,ui={cursor={},drafts={},search={text="receipt",cursor=7}}}
	local history = {[shared]={{file="away",title="receipt",at=1}},[local_only]={{file="local",title="receipt",at=2}}}
	Archive.set({{file="away",title="receipt",at=1,cwd=shared},{file="local",title="receipt",at=2,cwd=local_only}})
	Search.refresh(r,history,nil,3,true)
	check("a remote pane in Other stays visible without exposing local history at its path",
		Model.by_pane(r.focus_scope.agents,remote.pane) ~= nil and r.focus_past[shared] == nil)
	check("a hidden remote pane cannot hide a local pane's folder or its closed sessions",
		r.focus_past[local_only] == history[local_only] and #r.filtered.closed.all == 1 and r.filtered.closed.all[1].file == "local")
	Archive.reset()
end
-- Crew reconstruction must not retain a hidden member or its inherited lane.
list.crews={{root=101,members={101,102},edges={{from=101,to=102}},lane="needs",needs={102}}}
list.agents[2].crew=101; list.agents[2].own_lane="working"; list.agents[2].lane="needs"
list.agents[1].crew=101; list.agents[1].hidden_in_crew=true
visible=V.list(list,{"dev"},ui)
check("crew drops hidden member",#visible.crews==0 and visible.agents[1].lane=="working")
check("crew projection leaves raw placement intact",list.agents[2].crew==101 and list.agents[2].lane=="needs")
do
	local raw = copy(sample.list)
	local top, middle, worker = raw.agents[1], raw.agents[2], raw.agents[3]
	raw.agents = {top, middle, worker}
	raw.focus, raw.focus_home, raw.focus_spheres_file = list.focus, list.focus_home, list.focus_spheres_file
	top.omp_session, middle.omp_session, worker.omp_session = "top", "middle", "worker"
	middle.reports_to, middle.lineage = "parent", {parent_session="top"}
	worker.reports_to, worker.lineage = "parent", {parent_session="middle"}
	top.spheres, middle.spheres, worker.spheres = {"pim"}, {"pim"}, {"dev"}
	require("../lib/links").project(raw,{})
	local state = {view="agents",open=middle.pane,editing=worker.pane,cursor={},drafts={}}
	local r = {list=raw,ui=state}
	Search.refresh(r,{},nil,sample.now,true)
	local shown = Search.current(r,sample.now)
	check("a worker's editor keeps its projected lead, not the hidden lead above it",
		#shown.agents==2 and #shown.crews==1 and shown.crews[1].root==middle.pane)
	state.open = top.pane
	shown = Search.current(r,sample.now)
	check("the same editor on the outer card keeps the link through the middle lead",
		#shown.crews==1 and shown.crews[1].root==top.pane and table.find(shown.crews[1].members,worker.pane)~=nil)
	state.view = "projects"
	shown = Search.current(r,sample.now)
	check("the same editor on a project card keeps no hidden leads",#shown.agents==1 and shown.agents[1].pane==worker.pane)
end
-- Search's public argument is the future override seam, not a second matcher.
ui.search.text="Publish"
local result=Search.derive(list,past,ui,1,{"dev"})
check("derive accepts explicit view",result~=nil and #result.list.agents==0)
ui.search.text=""
list.focus=nil
Search.refresh(roster,past,layers,1,true)
check("off clears projections",roster.focus_scope==nil and Search.current(roster,1)==list)
local restored
for _,repo in roster.repo_projects do if repo.c=="/work/empty-pim" then restored=repo.n end end
check("returning to all spheres keeps the same repository name",restored=="empty-pim (work)")
print("ok Spheres.which counts: first=4 repeated=0 render=0 new-folder=1 spheres file-change=5")

T.done()
