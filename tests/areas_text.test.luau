--!nonstrict
-- Public words through the real renderers, including titles and accessibility text.
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
local Sheets = require("../lib/v_sheets")
local Keys = require("../lib/keys")
local F = require("../lib/focus_controls")
local Matrix = require("../lib/focus_ui")
local B = require("../lib/bases")
local D = require("../lib/domains")
local J = require("../lib/ojson")
local Store = require("../lib/domains_file")
local Agent = require("../lib/bases_agent")
local radar = require("../radar")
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
local ctx = {list=sample.list,raw_list=sample.list,now=sample.now,settings=radar.settings({domain_focus=true}),ui={view="agents",lane="needs",cursor={},drafts={},sheet={kind="settings",page=1}}}
local general = Sheets.render(ctx)
changed(general, "show areas (experimental)", "Experimental: focus")
changed(general, "find gets a panel with follow Focus, all and choose; the projects view groups its cards by area", "filter agents by the current focus")
changed(general, "Active card", "active card\n")
changed(general, "Areas", "Bases")
ctx.ui.sheet={kind="keys"}
local help = Sheets.render(ctx)
changed(help, "the keys that work on your active card or open sheet are marked now", "your current focus")
for _, pair in {{"open areas","open focus"},{"change shown areas","change the lens"},{"close areas","close focus"},{"all or follow Focus",nil},{"choose a row",nil},{"activate and stay",nil},{"activate and close",nil}} do changed(help,pair[1],pair[2]) end
changed(help,"areas",nil)
-- Scope, panel, empty states, direct-file names and each option.
local counts={hidden=1,need=0,domains={{name="dev",in_view=true,once_need=0,projects={}},{name="oss",in_view=true,once_need=0,projects={}}},no_domain={agents=1,projects={},in_view=false,once_need=0}}
ctx.ui={search_open=true,focus_panel=true,focus_info=true,cursor={},drafts={}}
ctx.focus_counts=counts
ctx.focus_view={kind="follow",how="mode",file={mode="Work",view={"dev","oss"}}}
local panel=F.panel(ctx)
for _,pair in {{"follow Focus",nil},{"all",nil},{"choose",nil},{"about shown areas","about this focus"},{"no area","no domain"},{"edit mapping","Edit mapping"},{"The checks show the areas that this roster shows.","domains in this roster"},{'With "choose" you pick this roster\'s areas by hand.',"Choose sets"},{'when you turn off "show areas (experimental)"',"turn focus off"}} do changed(panel,pair[1],pair[2]) end
changed(F.scrim(ctx),"close areas","close focus")
changed(F.scope(ctx),"areas: Work","focus: Work")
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
ctx.focus_view.kind="choose"; for _,r in counts.domains do r.in_view=false end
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
for _,pair in {{"a new project goes in an area’s projects folder", "a new project goes in a base"},{"the areas are","the bases are"},{"omp: allow private · deny safe","limits safe"},{"remove the area (the folder stays)","remove the domain"},{"＋ add an area: ~/… or /…","add a base folder"},{"known projects in no area (","known projects in no base"},{"The pattern no longer matches this area.","matches this domain"},{"the areas file: "..path,"the registry:"}} do changed(areas,pair[1],pair[2]) end
assert(J.get(J.get(B.view(ctx).reg.tree,"restricted"),"private")~=nil,"restricted definitions survive the read")
local sheet={kind="new",step=1,naming=true,filter={text="app",cursor=3},form={cwd="",prompt={text="",cursor=0}}}
B.begin(ctx.ui)
changed(B.making(ctx,sheet),"the first area","the first base")
B.S.sel="oss";changed(B.making(ctx,sheet),"the area you picked","the base you picked")
J.set(D.editor(tree),"last","oss");content=J.encode(tree);Store.forget();B.begin(ctx.ui)
changed(B.making(ctx,sheet),"the area you used last","the base you used last")
B.S.adding=true;sheet.filter.text="~/new"
changed(B.making(ctx,sheet),"add an area","add a base folder")
changed(B.making(ctx,sheet),"adds an area with this projects folder (settings › Areas keeps it)","adds it as a base")
-- Errors use the actual domain operations and the page's field-error renderer.
B.S.adding=false
local function error_text(why,new,old)
 B.field_begin(ctx,"name-1")
 B.S.field.bad=why
 changed(page(),new,old)
 B.S.field=nil
end
error_text(D.toggle_mode(tree,"missing","Work"),"no area missing","no domain missing")
error_text(D.toggle_mode(tree,"dev",""),"a Focus has a name","a mode has a name")
error_text(select(2,D.add(tree,"~/dev","/u")),"an area has this projects folder already","a domain has")
error_text(D.insert(tree,J.copy(D.find(tree,"dev"))),"another area has its name now","another domain")
error_text(D.rename(tree,"missing","x"),"no area missing","no domain")
error_text(D.rename(tree,"dev","oss"),"another area is called oss","another domain")
error_text(D.set_base(tree,"missing","~/new","/u"),"no area missing","no domain")
error_text(D.set_base(tree,"oss","~/dev","/u"),"area dev has this projects folder","has this folder as its base")
local _,guard=Store.paths(function(k) return ({HOME="/u",AGENT_RADAR_FIXTURE="1"})[k] end)
error_text(guard,"a sandbox uses the areas file only when XDG_CONFIG_HOME is a temp folder","uses the registry")
-- Pattern preview renders the same words for written and not-yet-written areas.
local pattern_walk={folders={{path="/u/dev",depth=1,kids={},repo=false,sessions=0},{path="/u/next",depth=1,kids={},repo=false,sessions=0}},by_path={},cut=false}
for _,f in pattern_walk.folders do pattern_walk.by_path[f.path]=f end
local old_walk=B.walk
B.walk=function() return pattern_walk end
D.set_editor(tree,"mode","pattern");D.set_editor(tree,"pattern","~/(dev|next)")
content=J.encode(tree);Store.forget();B.begin(ctx.ui)
local preview=page()
for _,pair in {{" · area dev"," · domain dev"},{" · not in the areas file yet","not in the registry yet"},{"in colour: an area already","a base already"},{"of these are not areas yet: write them","not domains yet"},{"also areas, not from the pattern","also bases"},{"written as areas on ⏎","written as bases"}} do changed(preview,pair[1],pair[2]) end
B.S.draft="~/dev";changed(page(),"⏎ writes them as areas","writes them as bases")
B.walk=old_walk;B.S.draft=nil
D.set_editor(tree,"mode","list");content=J.encode(tree);Store.forget()
local _,bad=B.valid_path("~");changed(bad,"this area","this domain")
-- Both prompt modes retain their reply keys and use the public words.
local walk={folders={},by_path={},cut=false}
for _,m in {"list","pattern"} do
 local prompt=Agent.prompt(m,walk,{},nil)
 changed(prompt,"projects folders for areas","base folders")
 changed(prompt,"set up the user's areas and their projects folders", "user's base folders")
 assert(string.find(prompt,'"mode": "'..m..'"',1,true),"reply mode key stays")
 if m=="pattern" then changed(prompt,"a new area","a new domain") end
end
-- Focus matrix status, info, read-only and missing-file text.
ctx.ui.sheet={kind="settings",page=4,focus_info=true};ctx.list.focus={mode="Work",known={"Work"},known_present=true}
local function matrix() return U.div("",Matrix.settings_page(ctx),"root") end
changed(matrix(),"A check maps a Focus to an area.","maps a mode to a domain")
changed(matrix(),"names a Focus in the areas file that the focus file no longer lists; it may have been renamed or deleted.","registry mode")
J.set(tree,"owner","hand");content=J.encode(tree);Store.forget()
changed(matrix(),'Edit the areas file yourself, or give it "owner": "tools"',"Edit the registry")
J.set(tree,"owner","tools");for _,a in J.get(tree,"areas").items do J.del(a,"modes") end
content=J.encode(tree);Store.forget();ctx.list.focus=nil
changed(matrix(),"no Focus known","no modes")
changed(matrix(),"Neither the focus file nor the areas file names a Focus yet.","registry name no modes")
content=nil;Store.forget()
changed(matrix(),"Add an area in settings › Areas to create the areas file.","Add a base")
-- Fallback names use the same slug and free-name rules.
assert(D.name_for("/---","/u")=="area")
local fresh=D.fresh();local a=D.add(fresh,"/---","/u");local b=D.add(fresh,"/___","/u")
assert(a=="area" and b=="area-2")
print("ok fallback area name and collision suffix")
