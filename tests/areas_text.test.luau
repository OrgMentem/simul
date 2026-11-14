--!nonstrict
-- Public words through the real renderers, including titles and accessibility text.
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
local Sheets = require("../lib/v_sheets")
local Keys = require("../lib/keys")
local F = require("../lib/focus_controls")
local Matrix = require("../lib/focus_ui")
local B = require("../lib/areas_editor")
local Areas = require("../lib/areas")
local J = require("../lib/ojson")
local Store = require("../lib/areas_file")
local Agent = require("../lib/areas_agent")
local radar = require("../radar")
local Dock = require("../lib/v_dock")
local sample = require("./samples/model")
U.use(Fake.ui)
local function text(node)
 local out = {}
 Fake.walk(node, function(n)
  for _, k in {"text", "title", "placeholder", "aria"} do
   if type(n.p[k]) == "string" then table.insert(out, n.p[k]) end
  end
  for k, v in n.p.attrs or {} do if k == "aria-label" then table.insert(out, v) end end
 end)
 return table.concat(out, "\n")
end
local function changed(node, new, old)
 local s = if type(node) == "string" then node else text(node)
 assert(string.find(s, new, 1, true), "missing public text: " .. new .. "\n" .. s)
 if old then assert(not string.find(s, old, 1, true), "old public text: " .. old) end
 print("ok public text: " .. new)
end
local function label(root, new, old)
 local node = Fake.find(root, function(n) return n.p.text == new end)
 assert(node ~= nil, "missing exact label: " .. new)
 assert(node.p.text ~= old, "old exact label: " .. old)
 print("ok exact public label: " .. new .. " (not " .. old .. ")")
end
local ctx = {list=sample.list,raw_list=sample.list,now=sample.now,settings=radar.settings({domain_focus=true}),ui={view="agents",lane="needs",cursor={},drafts={},sheet={kind="settings",page=1}}}
local general = Sheets.render(ctx)
changed(general, "show areas (experimental)", "Experimental: focus")
changed(general, "find gets a panel with follow Focus, all and choose; the projects view groups its cards by area", "filter agents by the current focus")
changed(general, "Active card", "active card\n")
changed(general, "Areas", "Bases")
assert(B.PAGE=="Areas" and B.PAGE~="Bases","Areas editor page name")
label(Fake.by_key(general,"page-3"),"Areas","Bases")
ctx.settings.domain_focus=false
label(Fake.by_key(Sheets.render(ctx),"page-3"),"Areas","Bases")
ctx.ui.sheet={kind="keys"}
local disabled_help=Sheets.render(ctx)
local checked_page_key=false
for index,row in Keys do
 if row.act=="settings-page-3" then
  label(Fake.by_key(disabled_help,"k-"..index),"Areas","Bases")
  checked_page_key=true
 end
end
assert(checked_page_key,"rendered settings-page-3 key label")
ctx.settings.domain_focus=true
ctx.ui.sheet={kind="keys"}
local help = Sheets.render(ctx)
changed(help, "the keys that work on your active card or open sheet are marked now", "your current focus")
for _, pair in {{"open areas","open focus"},{"change shown areas","change the lens"},{"close areas","close focus"},{"all or follow Focus","all or follow"},{"choose a row","choose a row"},{"activate and stay","activate and stay"},{"activate and close","activate and close"}} do
 if pair[1]==pair[2] then changed(help,pair[1],nil) else label(help,pair[1],pair[2]) end
end
label(help,"areas","focus")
-- Scope, panel, empty states, direct-file names and each option.
local counts={hidden=1,need=0,areas={{name="dev",in_view=true,once_need=0,projects={}},{name="oss",in_view=true,once_need=0,projects={}}},no_area={agents=1,projects={},in_view=false,once_need=0}}
ctx.ui={search_open=true,focus_panel=true,focus_info=true,cursor={},drafts={}}
ctx.focus_counts=counts
ctx.focus_view={kind="follow",how="mode",file={mode="Work",view={"dev","oss"}}}
local panel=F.panel(ctx)
for _,pair in {{"about shown areas","about this focus"},{"no area","no domain"},{"edit mapping","Edit mapping"},{"The checks show the areas that this roster shows.","domains in this roster"},{'With "choose" you pick this roster\'s areas by hand.',"Choose sets"},{'when you turn off "show areas (experimental)"',"turn focus off"},{'"no area" is never part of a choice. Add an area in settings › Areas to get area rows.',"No domain is never part of Choose."}} do changed(panel,pair[1],pair[2]) end
for _,pair in {{"follow","follow Focus","Work"},{"all","all","All"},{"choose","choose","Choose"}} do
 local option=Fake.by_key(panel,pair[1]);label(option,pair[2],pair[3])
 assert(option.p.title==pair[2] and option.p.title~=pair[3] and option.p.attrs["aria-label"]==pair[2],"option title and accessible name follow the label")
end
assert(Fake.by_key(panel,"focus-panel").p.attrs["aria-label"]=="areas" and Fake.by_key(panel,"focus-panel").p.attrs["aria-label"]~="focus","panel accessibility name")
local dock=Dock.render(ctx)
for _,pair in {{"change shown areas","change the lens"},{"close areas","close focus"},{"all or follow Focus","all or follow"}} do label(dock,pair[1],pair[2]) end
ctx.ui.focus_panel=false;label(Dock.render(ctx),"open areas","open focus");ctx.ui.focus_panel=true
changed(F.scrim(ctx),"close areas","close focus")
changed(F.scope(ctx),"areas: Work","focus: Work")
assert(F.scope(ctx).p.attrs["aria-label"]=="areas: Work" and F.scope(ctx).p.attrs["aria-label"]~="focus: Work","scope accessible name")
ctx.focus_view={kind="follow",how="domains",file={view={"dev","oss"},direct={"dev","oss"}}}
local direct=F.scope(ctx)
changed(direct,"dev, oss","Focus")
assert(#Fake.by_class(direct,"ar-ft-neutral")>0,"direct area list has a neutral badge")
assert(ctx.focus_view.file.view[1]=="dev" and #ctx.focus_view.file.view==2,"label never changes the view")
ctx.focus_view={kind="follow",how="unmapped",file={mode="Unknown"}}
changed(F.panel(ctx),"Unknown maps to no area. Every agent shows.","no domain")
ctx.focus_view={kind="follow",how="domains",unknown={"missing"},file={direct={"missing"}}}
changed(F.panel(ctx),"The focus file names no known area. Every agent shows.","The focus names")
ctx.focus_view={kind="follow",how="absent",file={}}
changed(F.panel(ctx),'No Focus is set. "all" shows every agent, including those in no area.',"No mode is set")
ctx.focus_view.kind="choose"; for _,r in counts.areas do r.in_view=false end
changed(F.scope(ctx),"choose","Choose")
ctx.focus_view.kind="all"; changed(F.scope(ctx),"all","All")
-- Real areas-file reader and settings renderers, with injected disk IO only.
local path="/tmp/areas-text/agent-areas/areas.json"
local tree=J.decode([[{"version":1,"owner":"tools","restricted":{"private":["model"]},"deny":{"safe":{}},"areas":[{"name":"dev","paths":["~/dev"],"allow":["private"],"deny":["safe"],"modes":["Work"]},{"name":"oss","paths":["~/oss"],"from":"pattern"}],"editors":{"agent-radar":{"seeded":1,"pattern-kept:oss":true}}}]])
local content=J.encode(tree)
B.use({getenv=function(k) return ({HOME="/u",XDG_CONFIG_HOME="/tmp/areas-text"})[k] end,now=function() return 10000 end,plugin_dir="/plugin",
 fs={exists=function(p) return p==path or p=="/u/dev" or p=="/u/oss" or p=="/u" end,read=function(p) assert(p==path);return content end,list=function(p) return if p=="/u" then {"dev","oss"} else {} end},run=function() error("text rendering must not write") end})
ctx.ui={sheet={kind="settings",page=3},cursor={},drafts={}}
ctx.list={agents={},places={{name="loose",cwd="/loose"}}};ctx.raw_list=ctx.list
local function page() return U.div("",B.settings_page(ctx),"root") end
local areas=page()
local areas_intro=Fake.by_class(areas,"ar-qa-head-t")[1]
label(areas_intro,"a new project goes in an area’s projects folder: the one you used last unless you pick another. The areas file also serves omp and your scripts; the repos layer reads every area with a projects folder",
 "a new project goes in a base: the one you used last unless you pick another. The bases are the domains of a file omp and your scripts read too; the repos layer reads every base")
for _,old in {"goes in a base","The bases are the domains","reads every base"} do assert(not string.find(areas_intro.p.text,old,1,true),"old Areas intro clause: "..old) end
for _,pair in {{"a new project goes in an area’s projects folder", "a new project goes in a base"},{"the areas are","the bases are"},{"omp: allow private · deny safe","limits safe"},{"remove the area (the folder stays)","remove the domain"},{"＋ add an area: ~/… or /…","add a base folder"},{"known projects in no area (","known projects in no base"},{"The pattern no longer matches this area.","matches this domain"},{"the areas file: "..path,"the registry:"}} do changed(areas,pair[1],pair[2]) end
assert(J.get(J.get(B.view(ctx).reg.tree,"restricted"),"private")~=nil,"restricted definitions survive the read")
local sheet={kind="new",step=1,naming=true,filter={text="app",cursor=3},form={cwd="",prompt={text="",cursor=0}}}
B.begin(ctx.ui)
changed(B.making(ctx,sheet),"the first area","the first base")
B.S.sel="oss";changed(B.making(ctx,sheet),"the area you picked","the base you picked")
J.set(Areas.editor(tree),"last","oss");content=J.encode(tree);Store.forget();B.begin(ctx.ui)
changed(B.making(ctx,sheet),"the area you used last","the base you used last")
B.S.adding=true;sheet.filter.text="~/new"
changed(B.making(ctx,sheet),"add an area","add a base folder")
changed(B.making(ctx,sheet),"adds an area with this projects folder (settings › Areas keeps it)","adds it as a base")
changed(B.making(ctx,sheet),"add an area (settings › Areas keeps it)","add a base folder (settings › Bases keeps it)")
-- Errors use the actual domain operations and the page's field-error renderer.
B.S.adding=false
local function error_text(why,new,old)
 B.field_begin(ctx,"name-1")
 B.S.field.bad=why
 changed(page(),new,old)
 B.S.field=nil
end
error_text(Areas.toggle_mode(tree,"missing","Work"),"no area missing","no domain missing")
error_text(Areas.toggle_mode(tree,"dev",""),"a Focus has a name","a mode has a name")
error_text(select(2,Areas.add(tree,"~/dev","/u")),"an area has this projects folder already","a domain has")
error_text(Areas.insert(tree,J.copy(Areas.find(tree,"dev"))),"another area has its name now","another domain")
error_text(Areas.rename(tree,"missing","x"),"no area missing","no domain")
error_text(Areas.rename(tree,"dev","oss"),"another area is called oss","another domain")
error_text(Areas.set_projects_folder(tree,"missing","~/new","/u"),"no area missing","no domain")
error_text(Areas.set_projects_folder(tree,"oss","~/dev","/u"),"area dev has this projects folder","has this folder as its base")
B.field_begin(ctx,"name-1");B.S.field.buf.text="oss";B.field_commit(ctx)
changed(page(),"another area is called oss","another domain is called oss");B.S.field=nil
error_text(Areas.read('{"version":1,"areas":{}}').why,"its areas is not a list","its domains is not a list")
error_text(select(2,Areas.writable('{"version":1,"areas":{}}')),"reads it as no areas file","reads it as no registry")
local original_read=Areas.read
Areas.read=function() return {present=false} end
local _,fallback=Areas.writable("invalid")
Areas.read=original_read
error_text(fallback,"not an areas file","not a registry")
for _,status in {3,4} do
 local why
 Store.reset()
 Store.change({getenv=function(k) return ({HOME="/u",XDG_CONFIG_HOME="/tmp/areas-text"})[k] end,now=function() return 10000 end,plugin_dir="/plugin",
  fs={exists=function() return true end,read=function() return content end,mkdir=function() end,write=function() end,remove=function() end},
  run=function(_,_,done) done({status=status,stdout="123"});return true end},{},"/u",function(t) J.set(t,"test",true) end,function(_,err) why=err end)
 error_text(why,if status==3 then "the areas file is locked by process 123" else "another program keeps changing the areas file",
  if status==3 then "the registry is locked" else "changing the registry")
end
local _,guard=Store.paths(function(k) return ({HOME="/u",AGENT_RADAR_FIXTURE="1"})[k] end)
error_text(guard,"a sandbox uses the areas file only when XDG_CONFIG_HOME is a temp folder","uses the registry")
-- Pattern preview renders the same words for written and not-yet-written areas.
local pattern_walk={folders={{path="/u/dev",depth=1,kids={},repo=false,sessions=0},{path="/u/next",depth=1,kids={},repo=false,sessions=0}},by_path={},cut=false}
for _,f in pattern_walk.folders do pattern_walk.by_path[f.path]=f end
local old_walk=B.walk
B.walk=function() return pattern_walk end
Areas.set_editor(tree,"mode","pattern");Areas.set_editor(tree,"pattern","~/(dev|next)")
content=J.encode(tree);Store.forget();B.begin(ctx.ui)
local preview=page()
for _,pair in {{" · area dev"," · domain dev"},{" · not in the areas file yet","not in the registry yet"},{"in colour: an area already","a base already"},{"of these are not areas yet: write them","not domains yet"},{"also areas, not from the pattern","also bases"},{"written as areas on ⏎","written as bases"}} do changed(preview,pair[1],pair[2]) end
B.S.draft="~/dev";changed(page(),"⏎ writes them as areas","writes them as bases")
local skipped={path="/u/repo",depth=1,kids={},repo=true,sessions=0}
table.insert(pattern_walk.folders,skipped);pattern_walk.by_path[skipped.path]=skipped
B.S.draft="~/repo";changed(page(),"never projects folders","never bases")
B.S.draft="~/(dev|repo)";changed(page(),"cannot be a projects folder","cannot be a base")
B.walk=old_walk;B.S.draft=nil
Areas.set_editor(tree,"mode","list");content=J.encode(tree);Store.forget()
B.S.adding=true;sheet.filter.text="~";changed(B.making(ctx,sheet),"this area","this domain");B.S.adding=false
J.set(Areas.find(tree,"dev"),"projects_folder",false);content=J.encode(tree);Store.forget();B.begin(ctx.ui)
B.S.adding=true;sheet.filter.text="~/dev";B.finish(ctx,sheet)
changed(B.making(ctx,sheet),"this area has no projects folder","this domain has no base")
B.S.adding=false;J.del(Areas.find(tree,"dev"),"projects_folder");content=J.encode(tree);Store.forget()
local view=B.view(ctx);local original_view=B.view
B.view=function() local v=table.clone(view);v.path=nil;v.writable=false;v.readonly=nil;v.off=nil;return v end
changed(page(),"the areas file is off","the registry is off")
changed(page(),'edit the areas file yourself, or give it "owner": "tools"',"edit the registry")
B.view=original_view
local empty=Areas.fresh();content=J.encode(empty);Store.forget();B.begin(ctx.ui);sheet.filter.text="app"
local empty_result=B.resolve(ctx,sheet)
content=J.encode(tree);Store.forget();B.begin(ctx.ui)
-- The normal empty-state guard omits the whole block. Inject its resolver
-- result into the real renderer to pin this otherwise unreachable fallback.
local original_resolve=B.resolve;B.resolve=function() return empty_result end
changed(B.making(ctx,sheet),"no areas","no bases")
B.resolve=original_resolve
-- Both prompt modes retain their reply keys and use the public words.
local walk={folders={},by_path={},cut=false}
for _,m in {"list","pattern"} do
 local prompt=Agent.prompt(m,walk,{},nil)
 changed(prompt,"projects folders for areas","base folders")
 changed(prompt,"set up the user's areas and their projects folders", "user's base folders")
 changed(prompt,"never an area's projects folder; its parent is.","never a base; its parent is.")
 changed(prompt,"The home folder itself is never an area's projects folder.","The home folder itself is never a base.")
 assert(string.find(prompt,'"mode": "'..m..'"',1,true),"reply mode key stays")
 if m=="pattern" then changed(prompt,"a new area","a new domain") end
end
-- Focus matrix status, info, read-only and missing-file text.
ctx.ui.sheet={kind="settings",page=4,focus_info=true};ctx.list.focus={mode="Work",known={"Work"},known_present=true}
local function matrix() return U.div("",Matrix.settings_page(ctx),"root") end
local matrix_note=Fake.by_class(matrix(),"ar-fmap-note")[1]
label(matrix_note,"A check maps a Focus to an area. The active Focus has a tint wash. An eye means that Focus shows everything. A dim badge with an alert names a Focus in the areas file that the focus file no longer lists; it may have been renamed or deleted.",
 "A check maps a mode to a domain. The active mode has a tint wash. An eye means that mode shows everything.")
for _,old in {"maps a mode to a domain","The active mode","An eye means that mode","registry mode"} do assert(not string.find(matrix_note.p.text,old,1,true),"old Focus info clause: "..old) end
changed(matrix(),"names a Focus in the areas file that the focus file no longer lists; it may have been renamed or deleted.","registry mode")
J.set(tree,"owner","hand");content=J.encode(tree);Store.forget()
changed(matrix(),'Edit the areas file yourself, or give it "owner": "tools"',"Edit the registry")
local hand_view=B.view(ctx)
B.view=function() local v=table.clone(hand_view);v.readonly=nil;v.off=nil;return v end
changed(matrix(),"the areas file is read only","the registry is read only")
local refused=B.apply(ctx,{mode="list",list={}})
B.view=original_view
J.set(tree,"owner","tools");content=J.encode(tree);Store.forget()
error_text(refused,"the areas file is read only","the registry is read only")
for _,a in J.get(tree,"areas").items do J.del(a,"modes") end
content=J.encode(tree);Store.forget();ctx.list.focus=nil
changed(matrix(),"no Focus known","no modes")
changed(matrix(),"Neither the focus file nor the areas file names a Focus yet.","registry name no modes")
content=nil;Store.forget()
changed(matrix(),"Add an area in settings › Areas to create the areas file.","Add a base")
-- Fallback names use the same slug and free-name rules.
assert(Areas.name_for("/---","/u")=="area")
local fresh=Areas.fresh();local a=Areas.add(fresh,"/---","/u");local b=Areas.add(fresh,"/___","/u")
assert(a=="area" and b=="area-2")
content=J.encode(fresh);Store.forget();B.begin(ctx.ui)
changed(page(),"area","domain")
sheet.filter.text="app";changed(B.making(ctx,sheet),"area","domain")
ctx.focus_view={kind="all",how="absent",file={}}
ctx.focus_counts={hidden=0,need=0,areas={{name="area",in_view=true,once_need=0,projects={}}},no_area={agents=0,projects={},in_view=false,once_need=0}}
ctx.ui.sheet=nil;ctx.ui.search_open=true;ctx.ui.focus_panel=true
label(F.panel(ctx),"area","domain")
print("ok fallback area name and collision suffix")
