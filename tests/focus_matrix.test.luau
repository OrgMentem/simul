--!nonstrict
local F = require("../lib/focus_ui")
local Spheres = require("../lib/spheres")
local J = require("../lib/ojson")
local SpheresEditor = require("../lib/spheres_editor")
local Store = require("../lib/spheres_file")
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
U.use(Fake.ui)
local text = [[{"version":2,"owner":"tools","spheres":[{"name":"dev","projects_folder":"~/dev","modes":["Old","Work"]},{"name":"pim","projects_folder":"~/pim","modes":["Personal","Old"]}],"editors":{"simul":{"seeded":1}}}]]
local focus = {mode="Current",known={"Work","Sleep","Work"},known_present=true,looks={Work={symbol="person.lanyardcard.fill",tint="systemTealColor"}}}
local cols = F.columns(Spheres.read(text),focus)
local names = {}
for _, col in cols do table.insert(names,col.mode.name) end
assert(table.concat(names,",") == "Work,Sleep,Current,Old,Personal", "writer, current, spheres file ordering and deduplication")
assert(cols[4].missing and cols[5].missing and not cols[1].missing and not cols[3].missing)
assert(cols[2].empty and cols[3].empty and not cols[4].empty)
assert(cols[3].current and not cols[1].current)
assert(cols[4].spheres.dev and cols[4].spheres.pim)
print("ok columns, ordering, stale mark, eye, current mode")
assert(not F.columns(Spheres.read(text),{known={},known_present=false})[1].missing)
assert(F.columns(Spheres.read(text),{known={},known_present=true})[1].missing)
assert(not F.columns(Spheres.read(text),{known={}})[1].missing)
assert(not F.columns(Spheres.read(text),nil)[1].missing)
print("ok absent versus empty modes list")
local path = "/tmp/focus-matrix/simul/spheres.json"
local files, runs, callback, argv_saved = {[path]=text}, 0, nil, nil
local io = {
 getenv=function(k) return ({HOME="/Users/fixture",XDG_CONFIG_HOME="/tmp/focus-matrix",SIMUL_FIXTURE="1"})[k] end,
 now=function() return 100 end, plugin_dir="/plugin",
 fs={exists=function(p) return files[p] ~= nil end,read=function(p) assert(p == path,"render reads only spheres file, never focus");return files[p] end,
 write=function(p,t) files[p]=t end,mkdir=function() end,remove=function(p) files[p]=nil end},
 run=function(argv,opts,cb) runs+=1;argv_saved=argv;callback=cb;assert(opts.stdin==files[path]) end,
}
SpheresEditor.use(io)
local ctx={settings={},ui={sheet={kind="settings",page=4}},list={focus=focus}}
local function render() return U.div("test",F.settings_page(ctx),"root") end
local tree = render()
assert(#Fake.by_class(tree,"ar-fmap-col") == 5 and #Fake.by_class(tree,"ar-fmap-name") == 2)
assert(#Fake.all(tree,function(n) return n.k=="icon" and n.p.name=="warn" end)==2,"stale columns show alert marks")
assert(#Fake.by_class(tree,"is-missing") == 4)
local eyes=Fake.all(tree,function(n) return n.k=="icon" and n.p.name=="eye" end)
assert(#eyes==2)
assert(not string.find(Fake.text(tree),"A check",1,true),"prose only behind info")
require("../lib/info").act(ctx.ui,"info","focus-map")
assert(string.find(Fake.text(Fake.by_class(render(),"ar-fmap-corner")[1]),"A check",1,true),"info hangs its prose from the table's corner")
require("../lib/info").act(ctx.ui,"info","focus-map")
assert(Fake.by_key(tree,"source")~=nil and string.find(Fake.text(Fake.by_key(tree,"source")),"No Focus source",1,true),"no source: one quiet line says so")
require("../lib/info").act(ctx.ui,"info","focus-map")
assert(string.find(Fake.text(render()),"simul/focus.json",1,true) and not string.find(Fake.text(render()),"Hammerspoon",1,true),"the script how-to stays behind info, with no Hammerspoon")
focus.blocked="denied"
assert(string.find(Fake.text(Fake.by_key(render(),"source")),"cannot read this Mac's Focus",1,true),"no Full Disk Access: the line says Simul cannot read the Mac")
assert(string.find(Fake.text(render()),"Full Disk Access",1,true),"no Full Disk Access: info says how to give it")
require("../lib/info").act(ctx.ui,"info","focus-map")
focus.source,focus.blocked="mac",nil
assert(Fake.text(Fake.by_key(render(),"source"))=="Follows this Mac's Focus","the Mac's own Focus: the line says so")
focus.source,focus.by="file","my-hook"
assert(Fake.text(Fake.by_key(render(),"source"))=="Follows the focus file from my-hook","a written focus file: the line names its writer")
require("../lib/info").act(ctx.ui,"info","focus-map")
assert(not string.find(Fake.text(render()),"Have a script",1,true) and string.find(Fake.text(render()),"The focus file takes precedence",1,true),"a written focus file: no how-to, and how to go back to the Mac")
require("../lib/info").act(ctx.ui,"info","focus-map")
local cell=Fake.by_class(tree,"ar-fmap-cell")[1]
local action=Fake.act(cell)
assert(action=="focus-map=dev|Work")
local act,value=string.match(action,"^([^=]+)=(.*)$")
assert(F.act(ctx,act,value) and runs==1)
assert(#Fake.by_class(render(),"is-pending")==1)
F.act(ctx,act,value);assert(runs==1,"pending guard")
for _, pending_cell in Fake.by_class(render(),"ar-fmap-cell") do assert(Fake.act(pending_cell)==nil,"pending cells have no action") end
files[path]=files[argv_saved[5]];callback({status=0})
assert(not table.find(Spheres.read(files[path]).spheres[1].modes,"Work"))
assert(#Fake.by_class(render(),"is-pending")==0)
print("ok actual cell action, pending lock, writer completion and feedback")
F.act(ctx,"focus-map","dev|Unlisted");assert(runs==1,"unlisted mode guard")
local original_view = SpheresEditor.view
SpheresEditor.view = function() error("malformed action must not read the spheres file") end
F.act(ctx,"focus-map","garbage");assert(runs==1,"malformed action guard")
SpheresEditor.view = original_view
ctx.ui.sheet.page=3
F.act(ctx,"focus-map","dev|Work");assert(runs==1,"page guard")
ctx.ui.sheet.page=4
files[path]=string.gsub(text,'"tools"','"hand"');Store.forget()
ctx.ui.sheet.focus_target=nil
F.act(ctx,"focus-map","dev|Work");assert(runs==1,"hand writes nothing")
assert(ctx.ui.sheet.focus_target==nil,"readonly action leaves no pending target")
tree=render()
assert(string.find(Fake.text(tree),"Read only",1,true))
assert(Fake.text(Fake.by_key(tree,"readonly-reason"))==U.sentence(SpheresEditor.view(ctx).readonly),"readonly reason shows without info")
for _, c in Fake.by_class(tree,"ar-fmap-cell") do assert(Fake.act(c)==nil) end
require("../lib/info").act(ctx.ui,"info","focus-map")
assert(string.find(Fake.text(render()),'Edit the spheres file directly or set "owner": "tools"',1,true),"readonly how-to stays behind info")
require("../lib/info").act(ctx.ui,"info","focus-map")
files[path]=text;Store.forget();ctx.list.focus=nil
ctx.raw_list={focus=focus}
assert(#Fake.by_class(render(),"ar-fmap-col")==5,"matrix uses the unprojected roster snapshot")
ctx.raw_list=nil
tree=render()
assert(#Fake.by_class(tree,"ar-fmap-col")==3 and #Fake.by_class(tree,"is-missing")==0)
assert(Fake.by_key(tree,"source")==nil,"before the first poll nothing is said about the source")
assert(#Fake.by_class(tree,"ar-ft-neutral")==6,"prepoll fallback columns and badges")
files[path]='{"version":2,"owner":"tools","spheres":[{"name":"dev","projects_folder":"~/dev"}]}';Store.forget()
tree=render();assert(#Fake.by_class(tree,"ar-fmap-name")==1 and #Fake.by_class(tree,"ar-fmap-col")==0)
assert(string.find(Fake.text(tree),"No Focus modes",1,true))
files[path]=nil;Store.forget();ctx.settings.project_root="/Users/fixture/pending"
-- An absent file is first followed once: a plain path, not a dangling link.
local before=runs;render();callback({status=0,stdout=path.."\nfile\n"});runs=before;Store.forget()
tree=render();assert(#Fake.by_class(tree,"ar-fmap-name")==0)
ctx.list.focus=focus
ctx.ui.sheet.focus_target=nil
assert(string.find(Fake.text(tree),"Add a sphere to create the spheres file",1,true))
F.act(ctx,"focus-map","dev|Work");assert(runs==1,"no spheres file write")
assert(ctx.ui.sheet.focus_target==nil,"absent spheres file action leaves no pending target")
assert(not F.act(ctx,"unrelated",nil),"unrelated action belongs to its caller")
files[path]=text;Store.forget()
ctx.ui.sheet=nil
F.act(ctx,"focus-map","dev|Work");assert(runs==1,"closed sheet guard")
ctx.ui.sheet={kind="keys",page=4}
F.act(ctx,"focus-map","dev|Work");assert(runs==1,"wrong sheet guard")
ctx.ui.sheet={kind="settings",page=4}
files[path]=text;Store.forget()
F.act(ctx,"focus-map","dev|Work");assert(runs==2)
callback({status=5,stderr="fixture failure"})
tree=render()
assert(#Fake.by_class(tree,"is-failed")==1 and #Fake.by_class(tree,"ar-fmap-error")==1,"failed write marks its cell and cause")
assert(#Fake.by_class(tree,"is-pending")==0,"failed write clears pending")
assert(table.find(Spheres.read(files[path]).spheres[1].modes,"Work"),"failed write preserves mapping")
print("ok no focus, no modes, no spheres file, readonly, stale actions and the focus source")
