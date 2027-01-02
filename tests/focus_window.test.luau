--!nonstrict
local F = require("../lib/focus")
local Spheres = require("../lib/spheres")
local W = require("../lib/wmodel")
local R = require("../lib/simul")
local T = { commands = {}, events = {}, store = {}, writes = {}, jumps = {}, notices = 0, sounds = 0 }
local noop = function() end
T.tern = {
 runtime={os="macos"}, plugin={id="simul",dir="/tmp/focus-window"},
 getenv=function() return nil end, now=function() return 10000 end,
 kv={get=function(k) return T.store[k] end,set=function(k,v) T.store[k]=v end},
 json={null=newproxy(),array=function(t) return t or {} end,encode=function() return "{}" end},
 command=function(c) T.commands[c.id]=c.run; if c.id=="attention-head" then T.head_keys=c.keys end end,on=function(k,f) T.events[k]=f end,
 bind=noop,route={link=noop,open=noop},chrome={status=noop,widget=noop,refresh=noop},
 timer=function() return {cancel=noop} end,sleep=function() return {next=noop} end,
 process={run=function() T.sounds+=1 end},log={warn=noop,info=noop},
 fs={exists=function() return false end},
}
local spheres_file='{"version":2,"spheres":[{"name":"work","projects_folder":"/work","modes":["Work"]},{"name":"home","projects_folder":"/home"}]}'
local mode='{"version":1,"mode":"Work"}'
local reads, calls, anchors = 0, 0, 0
local which=Spheres.which
Spheres.which=function(...) calls+=1 return which(...) end
local io={getenv=function(k) return ({HOME="/u",XDG_CONFIG_HOME="/tmp/focus-window/config",XDG_STATE_HOME="/tmp/focus-window/state"})[k] end, now=function() return 100000 end,
 fs={exists=function() return true end,read=function(path) reads+=1 return if string.find(path,"focus.json",1,true) then mode else spheres_file end}}
T.agents={}
for i,cwd in {"/home/a","/work/b","/work/c","/home/d"} do
 T.agents[i]={pane=i,cwd=cwd,name="agent"..i,project="p"..i,program="omp",state="waiting_input",since=i,alert=false,focused=false}
end
R.place(T.agents,100)
assert(F.visible(T.agents)==T.agents and F.matches(1) and reads==0 and calls==0,"before the first poll every agent shows and nothing is read")
-- A fifth agent in no sphere (a remote one, or a folder no sphere lists) stays in
-- the Work view; the four-agent roster below keeps its two-agent view.
local loose={pane=5,cwd="/none",name="agent5",project="p5",program="omp",state="waiting_input",since=5,alert=false,focused=false}
local five={T.agents[1],T.agents[2],T.agents[3],T.agents[4],loose}
R.place(five,100)
F.poll(five,io)
assert(#F.visible(five)==3 and F.matches(5) and not F.matches(1) and not F.matches(4),"no sphere shows; another sphere hides")
F.poll(T.agents,io)
assert(#F.visible(T.agents)==2 and F.visible(T.agents)==F.visible(T.agents))
local function folder_anchor(cwd) anchors+=1 return if cwd=="/wt" then "/work/repo" else nil end
F.folders({{cwd="/work/b"}},{{cwd="/wt"}},folder_anchor)
assert(F.current.folder_spheres["/wt"][1]=="work")
local n=calls
F.poll(T.agents,io)
F.folders({{cwd="/work/b"}},{{cwd="/wt"}},folder_anchor)
assert(calls==n and anchors==2,"quiet folder poll does no sphere or anchor work")
local snapshot=F.current
local other={window="other",needs=99,working=99,idle=99,focus_agents={{spheres={"home"},lane="needs"},{spheres={"work"},lane="idle"}}}
local list=W.build({window="main",gen="g",now=100,agents=T.agents,queue=R.attention(T.agents,100),others={other},focus=snapshot.focus,spheres=snapshot.spheres,focus_spheres_file=snapshot.spheres_file,focus_home=snapshot.home,folder_spheres=snapshot.folder_spheres})
assert(#list.agents==4 and list.facts.counts.needs==4,"transport stays raw")
assert(list.facts.others[1].needs==0 and list.facts.others[1].idle==1,"local view, not remote totals")
local summary=W.summary(list)
assert(summary.needs==2 and #summary.focus_agents==4)
assert(list.focus==snapshot.focus and list.focus_spheres_file==spheres_file)
local queue=R.queue_entries(F.visible(T.agents),100,snapshot.spheres)
local wire=R.attention_json(R.attention_file(queue,true,100,nil,snapshot.focus,2),T.tern.json)
assert(wire.elsewhere==2 and #wire.queue==2)
assert(R.file_key(wire)==R.queue_key(queue,nil,snapshot.focus,2))
assert(R.queue_key(queue,nil,snapshot.focus,1)~=R.queue_key(queue,nil,snapshot.focus,2))
assert(R.attention_json(R.attention_file(queue,false,100,nil,snapshot.focus,2),T.tern.json).elsewhere==nil)
assert(R.lease_step(nil,"g",100,0,4)=="take","listed stays raw")
assert(R.lease_step(nil,"g",100,0,0)=="yield")
local held={owner="other",at=100,dir="/tmp",n=0,rev=1,merged_at=100,merged_until=120}
assert(R.lease_step(held,"g",101,2,4)=="take","visible queue wins independently of merged freshness")
assert(R.lease_merged_fresh(held,101) and not R.lease_merged_fresh(held,121),"merged read freshness fence stays intact")
Spheres.which=which
-- Writes `key` as another window does, with a stamp of its own: lib/kv.luau
-- would put this window's last write back over a bare change.
local writes_of_others = 0
local function other_wrote(key, value)
 writes_of_others += 1
 T.store[key], T.store[key .. "~w"] = value, { w = "other", n = writes_of_others }
end
function T.run(api)
 api.setup(T.agents,F)
 do
  -- Tern says whether it typed a prompt or only holds it (`try_ask`, Tern
  -- 1.0.2); a Tern without it has `ask` alone.
  local answer, typed = nil, {}
  local agents={ask=function(_,_,text) table.insert(typed,"ask "..text) end,
   try_ask=function(_,_,text) table.insert(typed,"try "..text) if answer=="raise" then error("omp needs updating") end return {status=answer} end}
  local host={session={surface=function() return nil end, event=function() end},agents=agents}
  local function ask(status) answer=status return api.ask(host,5,"hello",true) end
  local ok,why,held=ask("accepted")
  assert(ok and why==nil and not held,"a prompt Tern typed is no held one")
  ok,why,held=ask("queued")
  assert(ok and held==true,"a prompt Tern holds is reported as held: "..tostring(held))
  ok,why=ask("busy")
  assert(not ok and why=="another message is pending",tostring(why))
  ok,why=ask("exited")
  assert(not ok and why=="the agent has exited",tostring(why))
  ok,why=ask("raise")
  assert(not ok and string.find(why,"omp needs updating",1,true),tostring(why))
  assert(#typed==5 and typed[1]=="try hello","each send asks Tern once: "..#typed)
  agents.try_ask=nil
  table.clear(typed)
  ok,why,held=api.ask(host,5,"hello",true)
  assert(ok and not held and #typed==1 and typed[1]=="ask hello","a Tern without try_ask takes it by ask")
  -- What the listing says of a held prompt.
  local rows
  host.agents={list=function() if rows==nil then error("no list") end return rows end}
  for _,case in {
   {{{pane=5,state="working"}},"pending"},
   -- Work the agent itself reports: Tern typed the prompt. A question
   -- before the turn also pauses it, so that tells nothing.
   {{{pane=5,state="working",progress={state="indeterminate",percent=0}}},"typed"},
   {{{pane=5,state="working",progress={state="set",percent=40}}},"typed"},
   {{{pane=5,state="working",progress={state="paused",percent=0}}},"pending"},
   {{{pane=5,state="waiting_input"}},"pending"},
   {{{pane=5,state="idle"}},"typed"},
   {{{pane=5,state="exited"}},"gone"},
   {{{pane=5,state="exited",exited=1,error="program ended"}},"gone"},
   -- The window lost its session daemon: the agent runs on.
   {{{pane=5,state="exited",error="session daemon went away"}},"lost"},
   {{{pane=6,state="idle"}},"gone"},
   {{{pane=5,state="waiting_input",delivery_error="update omp"}},"failed","update omp"},
  } do
   rows=case[1]
   local what,said=api.held_prompt(host,5)
   assert(what==case[2] and said==case[3],"held prompt: "..case[2].." "..tostring(what).." "..tostring(said))
  end
  rows=nil
  assert(api.held_prompt(host,5)==nil,"an unread listing tells nothing")
  -- A window that lost its session daemon lists no panes at all.
  rows={}
  T.store.daemon_panes_v1={panes={5,6}}
  assert(api.held_prompt(host,5)=="lost","a pane the daemon still holds has not closed")
  assert(api.held_prompt(host,7)=="gone","a pane the daemon does not hold has closed")
  rows={{pane=6,state="idle"}}
  assert(api.held_prompt(host,5)==nil,"in an attached window the next daemon list tells")
  rows={{pane=6,state="exited",error="session daemon went away"}}
  assert(api.held_prompt(host,5)=="lost","panes that all went away are no attached window")
  rows={}
  local get=T.tern.kv.get
  T.tern.kv.get=function(key) if key=="daemon_panes_v1" then error("kv") end return get(key) end
  assert(api.held_prompt(host,7)==nil,"an unread daemon list tells nothing")
  T.tern.kv.get=get
  T.store.daemon_panes_v1=nil
 end
 do
  local actions, prompts = {}, {}
  local editor={id="input",k="editor",p={text="existing pane draft"}}
  local line={k="row",p={role="omp.composer.line"},c={editor}}
  local dock={main={k="col",c={{k="col",p={role="omp.editor"},c={line}}}}}
  local host={session={surface=function(_,_,opts) return if opts.root=="dock" then dock else nil end,
   event=function(_,_,ev) table.insert(actions,ev) end},
   agents={ask=function(_,_,text) table.insert(prompts,text) end}}
  assert(api.steer(host,5,"/btw scope"))
  assert(#actions==3 and actions[1].text=="/btw scope" and actions[2].act=="submit" and actions[3].text=="existing pane draft" and #prompts==0,
   "side questions submit in the actual composer and restore its draft")
  assert(api.ask(host,5,"?help",true))
  assert(#actions==3 and #prompts==1 and prompts[1]=="?help","a literal option reaches the main prompt even with a composer draft")
  -- omp trimmed the queued message, so its Edit puts back the shorter text.
  local row={k="row",p={role="omp.queue.item",title="Steering"},c={{k="text",p={text="see @/tmp/a.png"}},{id="edit",k="row",p={role="omp.queue.edit"}}}}
  table.insert(dock.main.c,1,row)
  table.clear(actions)
  local older={k="row",p={role="omp.queue.item",title="Steering"},c={{k="text",p={text="see @/tmp/a.png"}},{id="other",k="row",p={role="omp.queue.edit"}}}}
  table.insert(dock.main.c,1,older)
  assert(not api.recall(host,5,"see @/tmp/a.png") and #actions==0,
   "two identical steers give no proof that queue.edit will take back the requested one")
  table.remove(dock.main.c,2)
  editor.p.text="see @/tmp/a.png\n\nexisting pane draft"
  assert(not api.recall(host,5,"see @/tmp/a.png") and #actions==0,
   "Alt+Up returned the newer steer: the older equal row stays queued")
  editor.p.text="existing pane draft"
  table.insert(dock.main.c,2,row)
  older.c[1].p.text="another steer"
  assert(api.recall(host,5,"see @/tmp/a.png \u{A0}\n"))
  table.remove(dock.main.c,1)
  local now="see @/tmp/a.png\n\nexisting pane draft"
  assert(#actions==2 and actions[2].len==#now and actions[2].to==#now and actions[2].text=="existing pane draft",
   "a recalled text that ends in white space leaves the pane's draft")
  -- omp gives a follow-up back into an empty field as `=> text`. An edit
  -- applies only with the field's own length.
  row.p.title="After yield"
  local back
  local follow={session={surface=host.session.surface,event=function(_,_,ev)
   if ev.act=="queue.edit" then editor.p.text=back
   elseif ev.len==#editor.p.text then editor.p.text=ev.text end
  end}}
  for _, case in { {"", "=> see @/tmp/a.png"}, {"", "see @/tmp/a.png"}, {"draft", "see @/tmp/a.png\n\ndraft"} } do
   editor.p.text, back = case[1], case[2]
   assert(api.recall(follow,5,"see @/tmp/a.png\n"))
   assert(editor.p.text==case[1], "the message leaves omp's field: "..editor.p.text)
  end
  editor.p.text="-> one"
  assert(not api.recall(follow,5,"see @/tmp/a.png") and editor.p.text=="-> one")
  editor.p.text="existing pane draft"
 end
 do
  -- omp's composer in the dock, as omp 19.8.14 answers: an edit applies only
  -- with the field's own length, a submit empties it, ⌃Q sends a follow-up.
  local field, events, sent, timers, held = {id="input",k="editor",p={text=""}}, {}, {}, {}, ""
  local col = {k="col",p={role="omp.editor"},c={{k="row",p={role="omp.composer.line"},c={field}}}}
  local queue = {k="row",p={role="omp.queue.item",title="After yield"},c={{k="text",p={text="also the docs"}},{k="button",id="e",p={role="omp.queue.edit"}}}}
  local dock = {main={k="col",c={queue,col}}}
  local host={session={surface=function(_,_,opts) return if opts.root=="dock" then dock else nil end,
    event=function(_,_,ev)
     table.insert(events,ev)
     if ev.ev=="edit" and ev.len==#field.p.text then field.p.text=ev.text end
     if ev.act=="submit" then table.insert(sent,field.p.text); field.p.text="" end
     if ev.act=="queue.edit" then field.p.text=held end
    end},
   agents={ask=function(_,_,text) table.insert(sent,text) end},
   run=function(_,_,bytes) table.insert(events,{ev="keys",bytes=bytes}) end}
  -- A subagent's view, a focused note or tangent and an address take the
  -- composer elsewhere: nothing goes, and Stop says so.
  -- What each view takes elsewhere: a subagent's everything; an address all
  -- but Stop; a note or tangent a plain submit and Stop; dictation a submit.
  for _, case in {
   {{k="row",p={role="omp.composer.focus"}}, "main", "ask steer command follow interrupt keys"},
   {{k="row",p={role="omp.composer.to"}}, "address", "ask steer command follow"},
   {{k="row",p={role="omp.composer.mode",actions={click="interrupt"}}}, "tangent", "ask steer interrupt"},
   {{k="row",p={role="omp.composer.dictation",tone="error"}}, "dictation", "ask steer command"},
  } do
   table.insert(col.c, 1, case[1])
   for name, run in {
    ask=function() return api.ask(host,5,"hello") end, steer=function() return api.steer(host,5,"hello") end,
    command=function() return api.steer(host,5,"/compact") end, follow=function() return api.follow_up(host,5,"hello") end,
    interrupt=function() return api.interrupt(host,5) end, keys=function() return api.keys(host,5,"\16") end,
   } do
    events, sent = {}, {}
    local ok, why = run()
    if string.find(case[3], name, 1, true) then
     assert(not ok and string.find(why, case[2], 1, true) and #events==0 and #sent==0, case[2].." refuses "..name..": "..tostring(why))
    else
     assert(ok, case[2].." lets "..name.." pass: "..tostring(why))
    end
   end
   table.remove(col.c, 1)
  end
  assert(api.steer(host,5,"!ls"), "a shell mode row without a click is no other view")
  events, sent = {}, {}
  field.p.text=""
  assert(api.steer(host,5,"-> next, fix it") and sent[1]=="-> next, fix it", "omp's own queue mark goes as typed")
  api.actions.sha256=function() return "abc123" end
  -- omp clears its field again as it runs the command: the draft comes back.
  local timer = T.tern.timer
  T.tern.timer=function(_,run) table.insert(timers,run) return {cancel=function() end} end
  field.p.text="pane draft"
  assert(api.steer(host,5,"/compact"))
  assert(field.p.text=="pane draft")
  table.remove(timers,1)(host) -- omp has not cleared yet
  field.p.text=""
  table.remove(timers,1)(host)
  assert(field.p.text=="pane draft" and #timers==0, "the draft returns after omp's clear")
  assert(api.steer(host,5,"/compact"))
  field.p.text="typed since"
  table.remove(timers,1)(host)
  assert(field.p.text=="typed since" and #timers==0, "newer text stays")
  -- A command omp takes out of its field first brings no later clear.
  field.p.text="pane draft"
  assert(api.steer(host,5,"/btw why") and #timers==0)
  -- A draft you sent or a session that changed: nothing comes back.
  local fs, decode, row = T.tern.fs, T.tern.json.decode, T.agents[2]
  local feed = {schema=1,writer="tern-radar-feed",session_id="s2",pane=2,sends={}}
  T.tern.fs={exists=fs.exists,read=function() feed.updated_at=os.time() return "x" end}
  T.tern.json.decode=function() return feed end
  row.omp_session, row.omp_session_file = "s2", "/s2.jsonl"
  local fp=api.actions.fingerprint("also the docs")
  feed.sends={{fp=fp,at=os.time()-2,state="held"},{fp=fp,at=os.time()-1,state="held"}}
  events={}
  assert(not api.recall(host,2,"also the docs") and #events==0,
   "editing the returned draft does not identify the remaining equal row")
  feed.sends[1].state="taken"
  held="also the docs\n\npane draft"
  assert(api.recall(host,2,"also the docs") and events[1].act=="queue.edit" and field.p.text=="pane draft",
   "one delivered copy leaves a unique queued follow-up")
  feed.sends={}
  assert(api.steer(host,2,"/compact"))
  field.p.text=""
  feed.sends={{fp=api.actions.fingerprint("pane draft"),at=os.time(),state="held"}}
  table.remove(timers,1)(host)
  assert(field.p.text=="" and #timers==0, "the draft you sent stays sent")
  field.p.text="pane draft"; feed.sends={}
  assert(api.steer(host,2,"/new"))
  field.p.text=""
  host.agents.list=function() return {{pane=2,omp_session_file="/other.jsonl"}} end
  table.remove(timers,1)(host)
  assert(field.p.text=="" and #timers==0, "another session's field stays empty")
  -- The follow-up chord is that of the pane's own omp, not the last writer's.
  T.store.omp_keys={follow_up={"alt+f"}}
  feed.keys={follow_up={"ctrl+q"}}
  events={}
  assert(api.follow_up(host,2,"later") and events[2].bytes=="\17")
  T.store.omp_keys=nil
  T.tern.fs, T.tern.json.decode, row.omp_session, row.omp_session_file = fs, decode, nil, nil
  T.tern.timer=timer
  -- omp gives a follow-up back as `=> text`.
  for _, case in { {"", "=> also the docs"}, {"", "also the docs"}, {"draft", "also the docs\n\ndraft"} } do
   field.p.text, held = case[1], case[2]
   assert(api.recall(host,5,"also the docs\u{A0}"))
   assert(field.p.text==case[1], "the message leaves omp's field: "..field.p.text)
  end
  field.p.text="-> one"
  assert(not api.recall(host,5,"also the docs") and field.p.text=="-> one")
  -- The follow-up is omp's own chord.
  field.p.text=""; events={}
  assert(api.follow_up(host,5,"later") and events[2].bytes=="\17")
  T.store.omp_keys={follow_up={"alt+f"}}; field.p.text="mine"; events={}
  assert(api.follow_up(host,5,"later") and events[2].bytes=="\27f")
  T.store.omp_keys={follow_up={"ctrl+enter"}}; field.p.text="mine"; events={}
  local typed, refused = api.follow_up(host,5,"later")
  assert(not typed and refused~=nil and #events==0 and field.p.text=="mine", "a chord no terminal types leaves the draft alone")
  T.store.omp_keys=nil
  print("ok production: omp's composer elsewhere, its clears and its follow-up chord")
 end
 do
  local getenv, fs, data = T.tern.getenv, T.tern.fs, T.tern.plugin.data
  local dir = "/u/.omp/profiles/work/agent"
  local env = { HOME="/u", OMP_PROFILE="work", PI_PROFILE="other", PI_CODING_AGENT_DIR="/override" }
  local files = { ["/override/extensions/simul-feed.ts"]="" }
  local STALL = {} -- a file on storage that does not answer
  local now, timer, run = T.tern.now, T.tern.timer, T.tern.process.run
  local ms, timers, jobs, sync = now(), {}, {}, 0
  T.tern.now = function() return ms end
  T.tern.timer = function(_,fn) table.insert(timers,fn); return {cancel=noop} end
  T.tern.getenv = function(key) return env[key] end
  local function direct(path)
   if path:find("config.y",1,true) or path:find("/extensions/",1,true) or path:find("/keybindings.",1,true) then sync+=1 end
   return path=="/work/."
  end
  T.tern.fs = { exists=direct, read=direct }
  T.tern.plugin.data = "/tmp/focus-window"
  T.tern.process.run = function(argv,options,done)
   table.insert(jobs,{argv=argv,options=options,done=done})
  end
  local function dispatch()
   while #timers>0 do table.remove(timers,1)() end
  end
  local opened={}
  local lcx={window_key=function() return "main" end,toast=noop,
   layout={new_tab=function(_,options) table.insert(opened,options.command) return nil end},
   session={pane=function() return {} end,panes=function() return {} end,focused=noop,surface=noop,event=noop}}
  local function answer()
   dispatch()
   assert(#jobs==1,"one profile reader at a time")
   while #jobs>0 do
    assert(#jobs==1,"one profile reader at a time")
    local job=table.remove(jobs,1)
    assert(job.options.timeout_ms>0 and job.options.timeout_ms<=5000,"a slow profile cannot keep the reader")
    local out,stalled="",false
    for _,arg in job.argv do
     local limit,path=arg:match("^(%d+):(/.*)$")
     if path then
      local body=files[path]
      if body==STALL then stalled=true break end
      if body==nil then out..="- 0 0\n"
      else
       local text=if #body<=tonumber(limit) then body else ""
       out..="f "..#body.." "..#text.."\n"..text
      end
     end
    end
    job.done({status=if stalled then -1 else 0,timed_out=stalled,stdout=out},lcx)
    dispatch()
   end
  end
  local Bare=require("../lib/bare_omp")
  local look, row = Bare.look, T.agents[1]
  local launch=row.launch
  row.launch={pid=123,argv={"omp"},file=dir.."/sessions/project/one.jsonl",cwd=row.cwd}
  Bare.look=function(agent) return agent.pane==row.pane end
  local function published()
   T.published=nil
   api.publish({window_key=function() return "main" end,session={focused=function() return 99 end}})
   for _,agent in T.published.agents do
    if agent.pane==row.pane then return assert(agent.omp) end
   end
   error("the bare pane did not publish")
  end
  local opts = { model="slow", thinking="high" }
  local flags, feed = "omp --model slow --thinking high", "SIMUL_START_MODEL=slow SIMUL_START_THINKING=high omp"
  assert(published().bare)
  dispatch()
  assert(#jobs==1 and published().no_extension==nil,"the roster publishes before the profile answers")
  answer()
  -- The command of a start with its own look at the profile.
  local function start()
   local loads
   assert(api.verbs.loads_feed(lcx,"/work",function(ok) loads=ok end))
   answer()
   assert(loads~=nil,"each start gets an answer")
   return (api.start_command(opts,loads))
  end
  -- What the card says after the next look.
  local function look_again()
   ms+=10001
   published()
   answer()
   return published().no_extension
  end
  assert(published().no_extension and start()==flags,"only a link in the active profile can receive the one-time choices")
  local link=dir .. "/extensions/simul-feed.ts"
  files[link] = ""
  assert(start()==feed, "the named profile wins over PI_CODING_AGENT_DIR")
  env.OMP_PROFILE, env.PI_PROFILE = nil, "work"
  assert(start() == feed, "PI_PROFILE selects the feed when OMP_PROFILE is absent")
  assert(look_again()==false)
  local yaml=dir .. "/config.yaml"
  files[yaml] = STALL
  assert(look_again()==false,"a timeout keeps the card's last answer")
  assert(start()==flags,"a start without an answer keeps the choices")
  files[yaml] = "disabledExtensions: [extension-module:simul-feed]"
  assert(start()==flags and look_again()==true, "config.yaml can disable the feed")
  local yml=dir .. "/config.yml"
  files[yml] = "{}"
  assert(start()==feed, "config.yml takes precedence over config.yaml")
  files[yaml] = STALL
  assert(start()==feed and look_again()==false, "a config.yaml that omp does not use cannot hold the answer")
  for _,config in {
   "# disabledExtensions: [extension-module:simul-feed]",
   "disabledExtensions: [extension-module:simul-feed-dev] # extension-module:simul-feed",
   "other:\n  disabledExtensions: [extension-module:simul-feed]",
   "disabledExtensions: extension-module:simul-feed",
   "disabledExtensions:\n  - extension-module:other\nextensions:\n  - extension-module:simul-feed",
  } do
   files[yml]=config
   assert(start()==feed,"not a disabledExtensions entry: "..config)
  end
  for _,config in {
   "disabledExtensions: # user settings\n  - 'extension-module:simul-feed' # disabled",
   'disabledExtensions: [other, # keep going\n  "extension-module:simul-feed"]',
  } do
   files[yml]=config
   assert(start()==flags,"a real disable: "..config)
  end
  row.launch.file="/u/.omp/profiles/other/agent/sessions/project/two.jsonl"
  files["/u/.omp/profiles/other/agent/extensions/simul-feed.ts"]=""
  assert(published().no_extension==nil,"no answer crosses profiles")
  answer()
  assert(published().no_extension==false and start()==flags,"a different pane profile does not change starts")
  do
   local Fs = require("../lib/mount_fs")
   ms+=Fs.FRESH_MS
   published()
   dispatch()
   local delayed=table.remove(jobs,1)
   ms+=Fs.FRESH_MS
   assert(published().no_extension==false,"keep the last answer while the callback waits")
   dispatch()
   assert(#jobs==0,"a poll does not duplicate a pending read")
   delayed.done({status=0,stdout="- 0 0\n- 0 0\n"},lcx)
   dispatch()
   assert(published().no_extension==true and #jobs==0,"one held answer serves all the polls")
   ms+=Fs.FRESH_MS
   published()
   dispatch()
   local lost=table.remove(jobs,1)
   ms+=Fs.LOST_MS
   published()
   answer()
   assert(published().no_extension==false,"a lost read does not block a later answer")
   lost.done({status=0,stdout="f 0 0\n- 0 0\n"},lcx)
   dispatch()
   assert(#jobs==0 and published().no_extension==false,"a superseded read cannot start a late config.yaml lookup")
   ms+=Fs.KEEP_MS+1
   assert(published().no_extension==nil,"a long unused profile no longer vouches for a restart")
   answer()
   ms+=Fs.FRESH_MS
   T.events.budget({hook="process",state="paused",paused_ms=300000},lcx)
   published()
   dispatch()
   assert(#jobs==0,"a held process hook cannot collect duplicate probes")
   T.events.budget({hook="process",state="resumed"},lcx)
   assert(published().no_extension==false,"a pause keeps the known answer")
   answer()
   files[yml]="{}"
   local loads
   api.verbs.loads_feed(lcx,"/work",function(ok) loads=ok end)
   env.OMP_PROFILE="changed"
   answer()
   assert(loads==false,"a start cannot rely on the previous profile's extension")
   env.OMP_PROFILE=nil
  end
  -- The whole start: its tab waits for its own look, not an earlier answer.
  -- Tern opens no tab here, so each start ends at its command.
  do
   local C=require("../lib/contracts")
   local out,key=C.out_key(92),C.ack_key(92)
   local function launch(n,options)
    T.store[out]={schema=C.SCHEMA,block=92,gen="b",records={{id="92.b."..n,gen="b",act="start",at=os.time(),payload={cwd="/work",prompt="go",options=options}}}}
    api.act_now(lcx,92)
    return T.store[key].acks["92.b."..n].status
   end
   files[yml]="{}"
   assert(launch(1,opts)=="making" and #opened==0,"no tab opens before the profile answers")
   answer()
   assert(#opened==1 and opened[1]==feed,"the start's own answer picks the command: "..tostring(opened[1]))
   files[yml]="disabledExtensions: [extension-module:simul-feed]"
   assert(launch(2,opts)=="making")
   answer()
   assert(#opened==2 and opened[2]==flags,"a feed disabled after the last start does not lose the choices: "..tostring(opened[2]))
   files[link]=STALL
   launch(3,opts)
   answer()
   assert(#opened==3 and opened[3]==flags,"a profile that does not answer still starts the agent")
   launch(4,{model="default",thinking="auto"})
   dispatch()
   assert(#opened==4 and opened[4]=="omp" and #jobs==0,"a start on omp's own model waits for nothing")
   T.store[out],T.store[key]=nil,nil
   api.actions.reset()
   api.unread_fills()
  end
  do
   local Fs = require("../lib/mount_fs")
   local keyfile=dir.."/keybindings.yml"
   local feed={updated_at=100,bound_at=99,roles={slow="slow-model"},cycle={"slow"}}
   local function settings() api.refresh_settings(100,{panes={p={feed=feed}}}) end
   files[keyfile]=STALL
   api.refresh_settings(100,{panes={}})
   assert(#jobs==0,"the poll defers startup reads")
   settings() -- the feed supplies the roles and cycle before the timers run
   answer()
   assert(T.store.model_roles.slow=="slow-model" and T.store.model_cycle[1]=="slow","the current feed wins without another config read")
   settings()
   dispatch()
   assert(#jobs==0,"a slow key file does not spawn a reader each poll")
   ms+=Fs.LOST_MS
   files[keyfile]="app.message.followUp: alt+f"
   settings()
   ms+=Fs.LOST_MS-1
   dispatch()
   ms+=1
   settings()
   dispatch()
   assert(#jobs==1,"a later poll can retry the startup read, but a late timer gets the full read time")
   local delayed=table.remove(jobs,1)
   ms+=Fs.LOST_MS
   settings()
   dispatch()
   assert(#jobs==1,"a lost key file callback gets one replacement")
   other_wrote("omp_keys",{follow_up={"alt+h"}})
   answer()
   assert(T.store.omp_keys.follow_up[1]=="alt+h","the file result cannot overwrite another window's newer feed")
   feed.keys={follow_up={"alt+g"}}
   settings()
   table.insert(jobs,delayed)
   answer()
   assert(T.store.omp_keys.follow_up[1]=="alt+g","a delayed key file cannot replace the feed's newer chords")
   T.store.omp_keys,T.store.model_cycle,T.store.model_roles=nil,nil,nil
  end
  assert(sync==0,"no link, config or keybinding lookup on the hook")
  row.launch, Bare.look = launch, look
  T.tern.now, T.tern.timer, T.tern.process.run = now, timer, run
  T.tern.getenv, T.tern.fs, T.tern.plugin.data = getenv, fs, data
  print("ok production: the active profile and main config decide whether the feed loads")
 end
 local focus = F.current.focus
 local cx={session={focused=function() return 99 end},toast=function() T.notices+=1 end,window_key=function() return "main" end}
 local Search=require("../lib/search")
 local roster={list=list,settings={},ui={cursor={},drafts={}}}
 Search.refresh(roster,{},nil,100,true)
 assert(Search.Focus.change(roster,"focus-all"))
 Search.refresh(roster,{},nil,100,true)
 local override=roster.focus_override
 assert(roster.focus_scope==list and #roster.focus_scope.agents==4)
 assert(F.current.focus==focus and #F.visible(T.agents)==2,"roster All never reaches the window snapshot")
 assert(W.summary(list).needs==summary.needs,"roster All never reaches WModel.summary")
 api.publish(cx)
 -- Fresh 0.117.1 records can survive the reload in the unchanged kv keys.
 local C = require("../lib/contracts")
 local legacy = W.build({window="2",gen="legacy",now=100,agents=T.agents,queue={},others={},focus=focus,spheres=snapshot.spheres,focus_spheres_file=spheres_file,folder_spheres=snapshot.folder_spheres})
 for _, row in legacy.agents do row.domains=row.spheres; row.spheres=nil end
 legacy.focus_registry=legacy.focus_spheres_file; legacy.focus_spheres_file=nil
 legacy.folder_domains=legacy.folder_spheres; legacy.folder_spheres=nil
 legacy.facts.others={{window="3",needs=1,working=0,idle=0,bar=false,focus_agents={{domains={"work"},lane="needs"}}}}
 local legacy_summary={schema=C.SCHEMA,gen="legacy",at=100,needs=1,working=0,idle=0,focus_agents={{domains={"work"},lane="needs"}}}
 T.store[C.win_key("2")]=legacy_summary
 T.store[C.win_list_key("2")]=legacy
 api.cached(cx,100)
 local rows=T.published.facts.others[1].focus_agents
 assert(#rows==1 and #rows[1].spheres==0 and rows[1].domains==nil,"old summary publishes without aliasing domains")
 local cached=api.read("main",100)
 assert(#cached==1 and cached[1].agents[1].spheres==nil,"old list has no agent spheres")
 assert(cached[1].focus_spheres_file==nil and cached[1].folder_spheres==nil,"old list has no renamed caches")
 assert(#cached[1].facts.others[1].focus_agents[1].spheres==0,"old nested summary has no spheres")
 assert(type(W.key(cached[1]))=="string" and type(W.key(W.merge(T.published,cached,100,nil)))=="string","old cached list reaches publication")
 assert(legacy.agents[1].domains~=nil and legacy_summary.focus_agents[1].spheres==nil,"read boundaries do not mutate old records")
 -- A closed window's last list stays fresh for a while; its agents are in the
 -- closed-window rows by then.
 T.store.background={closed={"2"},at=100}
 assert(#api.read("main",100)==0,"the list of a closed window is not merged")
 -- One open again stores a list newer than the look that found it closed.
 T.store.background.at=99
 assert(#api.read("main",100)==1,"a reopened window's list is merged before the next look")
 T.store.background=nil
 T.store[C.win_key("2")]=nil;T.store[C.win_list_key("2")]=nil
 api.cached(cx,100)
 print("ok cached 0.117.1 summary and list publish without old-field aliases")
 assert(#T.widget.queue==2 and T.widget.queue[1].pane==2 and T.widget.counts.needs==2,"widget queue and counts take the view")
 assert(string.find(api.status()[1].text,"2",1,true),"chrome status counts take the view")
 T.jumps={}; T.commands["attention-head"](cx)
 assert(T.head_keys[1]=="ctrl+cmd+alt+j" and #T.jumps==1 and T.jumps[1]==2,"Work head chord reaches visible head")
 assert(roster.focus_override==override,"outside head chord does not change roster override")
 for _,run in {api.head,api.next,api.prev,function(c) api.marker(c,1) end,function(c) api.state(c,"waiting_input","none") end,api.recent} do
  T.jumps={}; run(cx); assert(#T.jumps==1 and (T.jumps[1]==2 or T.jumps[1]==3),"production jump selects visible agent")
  assert(roster.focus_override==override,"window jump does not change roster override")
 end
 do
  local Alert=require("../lib/alert")
  local selected, alerts=2,{[2]=true,[3]=true}
  local session=setmetatable({focus=function(_,pane) selected=pane end}, {
   __index=function(_,name) error("unknown session method: "..name) end,
  })
  Alert.clear({session=session},3)
  assert(selected==2 and alerts[3],"older clients leave the alert and the selected pane alone")
  session.clear_alert=function(_,pane) alerts[pane]=nil end
  Alert.clear({session=session},3)
  assert(selected==2 and alerts[2] and not alerts[3],"clear only the requested alert without changing the selected pane")
 end
 -- Hyper+A: Simul with the visible head's card open (lib/queue_open.luau);
 -- no pane jump.
 local Q=require("../lib/queue_open")
 local sent={}
 local function qcx(focused)
  return {session={focused=function() return focused end,pane=function() return nil end,
   event=function(_,pane,ev) table.insert(sent,{pane=pane,act=ev.act}) end},toast=cx.toast,window_key=function() return "main" end}
 end
 T.jumps={}; T.shown=0
 T.commands["queue-head"](qcx(99))
 local req=T.store[Q.KEY]["77"]
 assert(T.shown==1 and req.pane==2 and #T.jumps==0,"Hyper+A shows the roster and asks it for the visible head's card")
 assert(#sent==1 and sent[1].pane==77 and sent[1].act==Q.ACT,"the roster looks at the request at once")
 -- In Simul, ⌃⌥⌘n asks the focused roster to dismiss its own open card.
 T.store.roster_blocks={panes={77}}
 T.shown=0
 local stored=T.store[Q.KEY]
 api.dismiss(qcx(77))
 assert(#sent==2 and sent[2].pane==77 and sent[2].act==Q.DISMISS_ACT and T.store[Q.KEY]==stored and T.dismissed==nil and T.shown==0,
  "in Simul the roster dismisses its open card, with no stored request")
 T.store.roster_blocks=nil
 -- From an agent's pane: dismiss it, then Simul at the next visible card.
 api.dismiss(qcx(2))
 req=T.store[Q.KEY]["77"]
 assert(T.dismissed==2 and T.shown==1 and req.pane==3 and #T.jumps==0,"dismiss opens Simul at the next visible card")
 local notices=T.notices
 api.dismiss(qcx(3))
 assert(T.dismissed==3 and T.shown==1 and T.notices==notices+1,"the last dismissal leaves you in the pane with a toast")
 for _,i in {2,3} do T.agents[i].dismissed=false end
 R.place(T.agents,100)
 local plan=R.restart_plan
 R.restart_plan=function(rows)
  assert(#rows==2 and rows[1].pane==2 and rows[2].pane==3,"bulk restart receives visible agents")
  return {},{},{}
 end
 api.restart_outdated(cx)
 R.restart_plan=plan
 do
  -- The poll has not committed: the plan sees an idle agent. The script
  -- asks again only after taking the lock. Nothing here starts a process.
  local Feed=require("../lib/feed")
  local two=T.agents[2]
  local before,process,cli,fs,decode=two.state,T.tern.process,T.store.cli,T.tern.fs,T.tern.json.decode
  local file="/sessions/test_s2.jsonl"
  two.state,two.omp_session_file,two.latest="idle",file,"19.8.1"
  two.launch={pid=98,file=file,version="19.8.0",argv={"omp"},cwd=two.cwd}
  local live={pane=2,cwd=two.cwd,state="idle",pid=98,omp_session_file=file}
  local host={session={focused=function() return 2 end,tab_of=noop,pane=function() return {} end},
   agents={get=noop,list=function() return {live} end},toast=noop}
  local reply,hook
  T.store.cli={path="/stub/tern"}
  T.tern.fs={read=noop,list=function() return {} end}
  T.tern.process={spawn=function(_,callbacks)
   hook=callbacks
   return {write=function(_,s) reply=s end,close_stdin=noop}
  end}
  local function check_lock(command,change,want)
   reply,hook=nil,nil
   command(host)
   assert(hook and not reply,"the restart waits for the script's check")
   change()
   hook.stdout("check-idle",host)
   assert(reply==want.."\n","expected "..want..", got "..tostring(reply))
   hook.exit({status=13,stderr="refused"},host)
  end
  check_lock(api.restart_outdated,function() live.state="working" end,"busy")
  live.state="idle"
  check_lock(api.restart_outdated,function() live.omp_session_file="/sessions/test_new.jsonl" end,"changed")
  live.omp_session_file=file
  check_lock(T.commands["restart-agent"],function() live.pid=99 end,"changed")
  live.pid=98
  -- Tern's row has the process of the pane's own program: now the shell.
  two.launch.shell,live.pid=97,97
  local feed={schema=1,writer="tern-radar-feed",session_id="s2",session_file=file,pid=98,pane=2,state="idle",
   state_since=os.time()-100,turn={working=false,started_at=50},run={started_at=50,ended_at=60,will_continue=false}}
  two.turn_started=50
  T.tern.fs={read=function() return "feed" end}
  T.tern.json.decode=function() feed.updated_at=os.time(); return feed end
  check_lock(api.restart_outdated,function() feed.jobs={{status="running",label="make"}} end,"work")
  local read=api.verbs.agent
  local function verdict(named)
   return api.restart_reader(named or {},read)(host,2,two)
  end
  assert(verdict({[2]="Its background job stops: make"})=="idle","work the review named may stop")
  feed.jobs=nil
  assert(verdict({[2]="Its subagent stops"})=="idle","work that ended holds nothing")
  feed.subagents={{state="working",name="Review"}}
  assert(verdict()=="work","a new subagent holds the restart")
  feed.subagents=nil
  feed.state="working"
  assert(verdict()=="busy","the feed can see a new turn before Tern")
  feed.state="idle"
  feed.run.will_continue=true
  assert(verdict()=="busy","an agent_end with a continuation is not the end")
  feed.run.will_continue=false
  feed.turn.working=true
  assert(verdict()=="busy","the prompt has no completed turn yet")
  feed.turn.working=false
  feed.compactions={{state="waiting"}}
  assert(verdict()=="busy","a pending compaction survives the lock wait")
  feed.compactions=nil
  feed.sends={{state="held"}}
  assert(verdict()=="busy","a follow-up is pending")
  feed.sends=nil
  local old=table.clone(feed)
  old.pid,old.state,old.updated_at=99,"working",os.time()
  local files={"s2.json"}
  T.tern.fs={list=function() return files end,read=function(path)
   return if string.find(path,"other.json",1,true) then '{"pane":2,"pid":98}' else '{"pane":2,"pid":99}'
  end}
  T.tern.json.decode=function(raw) return if string.find(raw,"99",1,true) then old else feed end
  assert(verdict()=="idle","a fresh file left by the previous process cannot block an idle restart")
  feed.session_id,feed.session_file,feed.updated_at="other","/sessions/test_other.jsonl",old.updated_at-1
  table.insert(files,"other.json")
  assert(verdict()=="changed","the old process cannot mask a /resume by the current process")
  feed.session_id,feed.session_file="s2",file
  T.tern.json.decode=function() feed.updated_at=os.time(); return feed end
  T.tern.fs={read=function() return "feed" end}
  live.state="working"
  assert(verdict()=="busy","a stale idle feed does not excuse a new working spell")
  Feed.refused(2,os.time())
  Feed.settle(2,feed,"working",os.time())
  assert(verdict()=="idle","a prompt omp refused never started a turn")
  live.progress={state="indeterminate"}
  assert(verdict()=="busy","real progress overrides the refused prompt")
  live.progress=nil
  feed.turn.started_at=70
  assert(verdict()=="changed","a later completed turn is not the refused prompt")
  Feed.settle(2,nil,"idle",os.time())
  assert(api.restart_reader({},function() return nil end)(host,2,two)=="unknown","a failed read stays unknown")
  api.verbs.agent=read
  two.state,two.launch,two.latest,two.omp_session_file,two.turn_started=before,nil,nil,nil,nil
  T.tern.process,T.store.cli,T.tern.fs,T.tern.json.decode=process,cli,fs,decode
 end
 T.jumps={}
 api.back(cx); assert(api.back_pane()==1 and #T.jumps==0,"hidden back target remains stored without a jump")
 local notices,sounds=T.notices,T.sounds
 api.announce("waiting",{T.agents[1]})
 assert(T.notices==notices and T.sounds==sounds and next(T.store.claims)~=nil,"hidden transition claims without notice or sound")
 F.current.focus={view=nil}
 api.announce("waiting",{T.agents[1]})
 assert(T.notices==notices and T.sounds==sounds,"Q5: reveal does not repeat claimed notice or sound")
 api.announce("waiting",{T.agents[2]})
 assert(T.notices==notices and T.sounds==sounds+1,"visible transition sounds and shows no toast")
 F.current.focus=focus
 api.export(100,nil)
 assert(T.writes[#T.writes].elsewhere==2 and #T.writes[#T.writes].queue==2)
 assert(T.writes[#T.writes].window=="main","the export names the window that wrote it")
 assert(T.store.export_lease.n==2,"lease counts the visible queue")
 assert(roster.focus_override==override and list.focus==focus,"export and lease never change roster override or raw focus")
 local written=#T.writes
 api.export(101,nil)
 assert(#T.writes==written,"quiet export does not write")
 T.agents[4].dismissed=true; T.agents[4].placed_lane="idle"
 api.export(102,nil)
 assert(#T.writes==written+1 and T.writes[#T.writes].elsewhere==1,"hidden count changes export key")
 api.export(163,nil)
 assert(#T.writes==written+2,"raw liveness still heartbeats")
 local before,before_sound=T.notices,T.sounds
 api.finished({pane=1,result="done"},cx)
 assert(T.notices==before and T.sounds==before_sound,"hidden finished event stays quiet with sound enabled")
 T.agents[4].dismissed=false; T.agents[4].placed_lane="needs"
 api.announce("waiting",{T.agents[4]})
 api.export(164,nil)
 assert(T.notices==before and T.sounds==before_sound and T.writes[#T.writes].elsewhere==2,"new hidden need grows elsewhere without notice or sound")
 -- One crew: its card stands for the member in view, and a hidden member still needs you.
 T.agents[4].crew_up=2
 api.export(165,nil)
 assert(T.writes[#T.writes].elsewhere==2,"a hidden member of a crew whose card is in view counts elsewhere")
 T.agents[4].crew_up=nil
 -- Two rosters prepared these edits before either saw the other one's settings.
 local first={project="first",label=" One ",kind="file",icon="star",path=" ~/marks/one ",color=3}
 local second={project="second",label="Deux",kind="icon",icon="globe",path="/two.png",color=8}
 T.store.settings=table.freeze({sound=true,logos=table.freeze({legacy="/legacy.png"}),unknown="preserve",
  quiet=true,active_card="spot",active_card_phone="ring"})
 local writes=0
 local set=T.tern.kv.set
 T.tern.kv.set=function(k,v) if k=="settings" then writes+=1 end; set(k,v) end
 api.change_setting(cx,"appearance",first)
 api.change_setting(cx,"appearance",second)
 assert(writes==2,"each appearance issues exactly one settings write")
 assert(T.store.settings.other_lanes=="compact" and T.store.settings.quiet==true and T.store.settings.active_card=="spot"
  and T.store.settings.active_card_phone=="ring","an unrelated edit migrates the choice without losing preferences on rollback")
 api.change_setting(cx,"pins",{second=true})
 local saved=T.store.settings
 assert(saved.mark_kinds.first=="file" and saved.mark_icons.first=="star" and saved.logos.first=="~/marks/one"
  and saved.display_names.first=="One" and saved.colors.first==3,"the complete first edit survives both later writes")
 assert(saved.mark_kinds.second=="icon" and saved.mark_icons.second=="globe" and saved.logos.second=="/two.png"
  and saved.display_names.second=="Deux" and saved.colors.second==8,"switching to an icon retains its inactive path")
 assert(saved.logos.legacy=="/legacy.png" and saved.mark_kinds.legacy==nil and saved.sound and saved.unknown=="preserve",
  "a legacy path, global setting and unknown key survive")
 local reset={project="first",label="",kind="initial",icon="star",path="",color=5}
 local get=T.tern.kv.get
 T.tern.kv.get=function(k) if k=="settings" then error("settings unavailable") end; return get(k) end
 for _,edit in {{name="appearance",value=reset},{name="pins",value={}}} do
  local ok,err=pcall(api.change_setting,cx,edit.name,edit.value)
  assert(not ok and err=="could not read the saved settings","a failed settings read refuses "..edit.name)
  assert(T.store.settings==saved and writes==3,"a failed read cannot replace saved settings")
 end
 T.tern.kv.get=get
 -- A bad field cannot commit even the valid parts of the same edit.
 local bad=table.clone(reset); bad.color=2.5
 assert(not pcall(api.change_setting,cx,"appearance",bad) and writes==3 and T.store.settings==saved)
 for _,name in {"display_names","logos","colors","mark_kinds","mark_icons"} do
  assert(not pcall(api.change_setting,cx,name,{}) and writes==3,"refuse stale whole-map write: "..name)
 end
 -- A whole list built on another one than the stored is refused; its own two
 -- saves in a row, and a block that names no base, are not.
 do
  local C=require("../lib/contracts")
  local before=writes
  local base=C.built_on("actions",C.read_actions(T.store.settings))
  local mine={{label="Mac",prompt="from the Mac",when={"turn"}}}
  api.change_setting(cx,"actions",mine,base)
  local ok,err=pcall(api.change_setting,cx,"actions",{{label="Phone",prompt="from the phone",when={"turn"}}},base)
  assert(not ok and err=="the list changed in another window" and T.store.settings.actions[1].label=="Mac","a save on an old list is refused")
  api.change_setting(cx,"actions",{mine[1],{label="Next",prompt="next",when={"turn"},mode="after"}},C.built_on("actions",C.read_actions({actions=mine})))
  assert(T.store.settings.actions[2].label=="Next","the next save on the new list goes")
  assert(pcall(api.change_setting,cx,"actions",T.store.settings.actions,base),"a save whose result is stored already is not refused")
  local pins=C.built_on("pins",C.read_pins(T.store.settings.pins))
  api.change_setting(cx,"pins",{first=true,second=true},pins)
  assert(not pcall(api.change_setting,cx,"pins",{third=true},pins) and T.store.settings.pins.first,"old pins are refused")
  api.change_setting(cx,"pins",{second=true})
  api.change_setting(cx,"actions",{})
  writes=before
 end
 api.change_setting(cx,"appearance",reset)
 saved=T.store.settings
 assert(saved.display_names.first==nil and saved.logos.first==nil and saved.mark_kinds.first=="initial"
  and saved.mark_icons.first=="star" and saved.colors.first==5,"one save resets the path and name together")
 assert(saved.display_names.second=="Deux" and saved.logos.second=="/two.png" and saved.pins.second and saved.logos.legacy=="/legacy.png",
  "resetting one project preserves all others")
 -- There was one slot left when both pages opened. Only the first save gets it.
 local paths={}
 for i=1,C.LIMIT.logos-1 do paths["old"..i]="/old.png" end
 other_wrote("settings",{logos=paths})
 api.change_setting(cx,"appearance",first)
 saved=T.store.settings
 assert(not pcall(api.change_setting,cx,"appearance",second) and writes==5 and T.store.settings==saved
  and saved.logos.old1=="/old.png" and saved.display_names.second==nil,"a full legacy map refuses the whole second save")
 api.change_setting(cx,"appearance",reset)
 api.change_setting(cx,"appearance",second)
 assert(writes==7 and T.store.settings.logos.second=="/two.png","clearing a path frees a slot")
 -- Roster A edits the name. Roster B selects an icon for the same project
 -- from its older page. Neither page claims the other's fields.
 other_wrote("settings",{logos=table.freeze({same="~/saved.png"}),unknown="untouched"})
 local a={project="same",label="Name from A"}
 local b={project="same",kind="icon",icon="terminal"}
 api.change_setting(cx,"appearance",a)
 saved=T.store.settings
 assert(saved.mark_kinds==nil and saved.colors==nil and saved.mark_icons==nil,"a rename allocates no mark, colour or icon defaults")
 api.change_setting(cx,"appearance",b)
 saved=T.store.settings
 assert(saved.display_names.same=="Name from A" and saved.mark_icons.same=="terminal" and saved.mark_kinds.same=="icon"
  and saved.colors==nil and saved.logos.same=="~/saved.png" and saved.unknown=="untouched","disjoint edits merge on the same project")
 -- A's still-open page can save another name without undoing B's mark.
 api.change_setting(cx,"appearance",{project="same",label="Renamed"})
 assert(T.store.settings.mark_icons.same=="terminal" and T.store.settings.mark_kinds.same=="icon")
 api.change_setting(cx,"appearance",{project="same",kind="file",path="~/saved.png"})
 saved=T.store.settings
 assert(saved.mark_kinds.same=="file" and saved.logos.same=="~/saved.png","File selects the path checked by the editor")
 assert(not pcall(api.change_setting,cx,"appearance",{project="same",path="",label="invalid"})
  and T.store.settings==saved,"cannot clear the path from under another roster's active File")
 api.change_setting(cx,"appearance",{project="same",kind="initial",path=""})
 saved=T.store.settings
 assert(not pcall(api.change_setting,cx,"appearance",{project="same",kind="file"})
  and T.store.settings==saved,"a stale request for File cannot reuse a path the other roster cleared")
 assert(saved.mark_icons.same=="terminal" and saved.display_names.same=="Renamed" and saved.colors==nil,
  "changing just the kind and path keeps inactive icon and title")
 do
  -- This window knows only a subset of the settings another version wrote.
  other_wrote("settings",table.freeze({
   palette="future",other_lanes="outline",quiet=true,arrival_banner=false,
   mark_kinds=table.freeze({next="monogram"}),display_names={next="  Keep spacing  "},
   pins={next={rank=2},old=true},primary={next={path="/work"},old="/old"},
  }))
  api.change_setting(cx,"sound",true)
  local raw=T.store.settings
  assert(raw.sound and raw.palette=="future" and raw.other_lanes=="outline" and raw.arrival_banner==false
   and raw.classify_model==nil,"a sound change neither normalizes other choices nor writes absent defaults")
  api.change_setting(cx,"appearance",{project="here",kind="initial",label="Here"})
  api.change_setting(cx,"pins",{here=true},C.built_on("pins",{old=true}))
  api.change_setting(cx,"primary",{here="/here"},C.built_on("primary",{old="/old"}))
  raw=T.store.settings
  assert(raw.mark_kinds.here=="initial" and raw.mark_kinds.next=="monogram" and raw.display_names.next=="  Keep spacing  ",
   "editing one project preserves other raw entries in the same maps")
  assert(raw.pins.here and not raw.pins.old and raw.pins.next.rank==2 and raw.primary.here=="/here"
   and raw.primary.old==nil and raw.primary.next.path=="/work","only visible pins and folders can be removed")
  api.change_setting(cx,"other_lanes","dim")
  assert(T.store.settings.other_lanes=="dim" and T.store.settings.palette=="future","an explicit change replaces the unknown choice")
  other_wrote("settings",{actions={
   {label="A",prompt="one",when={"turn","future"},mode="later",extra={id=1}},
   {kind="future row"},
   {label="B",prompt="two",when={"done"},extra={id=2}},
  }})
  local list=C.read_actions(T.store.settings)
  local base=C.built_on("actions",list)
  list[1].prompt="changed"
  api.change_setting(cx,"actions",list,base)
  raw=T.store.settings.actions
  assert(raw[1].prompt=="changed" and raw[1].mode=="later" and raw[1].when[2]=="future"
   and raw[1].extra.id==1 and raw[2].kind=="future row" and raw[3].extra.id==2,"editing a prompt preserves unread action data")
  local count=writes
  api.change_setting(cx,"actions",list,base)
  assert(writes==count,"the visible result already matches even with extra stored fields")
  api.change_setting(cx,"actions",{list[2],list[1]},C.built_on("actions",list))
  raw=T.store.settings.actions
  assert(raw[1].label=="B" and raw[1].extra.id==2 and raw[3].label=="A" and raw[3].extra.id==1 and raw[3].mode=="later",
   "metadata follows the action when the list moves")
  list=C.read_actions(T.store.settings)
  list[2].when={"asks"}
  api.change_setting(cx,"actions",list)
  raw=T.store.settings.actions
  assert(raw[3].when[1]=="asks" and raw[3].when[2]=="future" and raw[3].mode=="later",
   "an older block can change known states without removing a newer state")
  list=C.read_actions(T.store.settings)
  api.change_setting(cx,"actions",{list[2],list[2]},C.built_on("actions",list))
  raw=T.store.settings.actions
  assert(raw[1].extra.id==2 and raw[3].extra.id==1 and raw[3].mode=="later",
   "editing an action to match another does not swap their metadata")
  -- Two actions look the same; only the unread data tells them apart.
  local first={label="Twin",prompt="same",when={"turn"},extra={id=1}}
  local second={label="Twin",prompt="same",when={"turn"},extra={id=2}}
  other_wrote("settings",{actions={first,{kind="future row"},second}})
  list=C.read_actions(T.store.settings)
  api.change_setting(cx,"actions",{list[2]},C.built_on("actions",list),{remove=1})
  raw=T.store.settings.actions
  assert(#raw==2 and raw[1].kind=="future row" and raw[2].extra.id==2,"the action that survives a deletion keeps its own metadata")
  list=C.read_actions(T.store.settings)
  api.change_setting(cx,"actions",{list[1],list[1]},C.built_on("actions",list),{insert=1,row=first})
  raw=T.store.settings.actions
  assert(#raw==3 and raw[2].extra.id==1 and raw[3].extra.id==2,"Undo restores the removed row beside its twin")
  list=C.read_actions(T.store.settings)
  api.change_setting(cx,"actions",{list[1],list[2],{label="New",prompt="new",when={"turn"}}},C.built_on("actions",list),{insert=3,row=first})
  raw=T.store.settings.actions
  assert(#raw==4 and raw[4].label=="New" and raw[4].extra==nil,"a row that is not the restored action is not stored")
 end
 T.tern.kv.set=set
 print("ok production: widget, chrome, head chord, all jump routes, raw claims, hidden sound, Q5, export and lease")
 do
  -- wind_down: a roster this window served left it. Its list tells moved
  -- from closed: the home window writes it with its own gen. The block writes
  -- its outbox with Kv.set (one writer), so a roster whose list another
  -- window wrote keeps its outbox, unstamped: a stamp would make this
  -- window's Kv.check delete the block's next write again.
  local C=require("../lib/contracts")
  local Kv=api.kv
  local clock=T.tern.now
  local ms=200000
  T.tern.now=function() return ms end
  local forgot={}
  local forget=api.actions.forget
  api.actions.forget=function(pane) table.insert(forgot,pane); forget(pane) end
  local wcx={window_key=function() return "main" end,session={pane=function() return nil end}}
  local out,ack,list=C.out_key(9),C.ack_key(9),C.list_key(9)
  local function outbox() return {schema=C.SCHEMA,block=9,gen="b",records={{id="9.b.1",gen="b",act="send",at=1,pane=5}}} end
  local acks={schema=C.SCHEMA,window="2",gen="other",acks={}}
  local here=C.window_name("main")
  local function served(gen,at,window)
   T.store[out],T.store[ack],T.store[list]=outbox(),acks,{gen=gen,rev=3,window=window or here}
   T.store[C.closed_key("main")]=nil
   api.serving(9,at)
  end
  T.store[C.BLOCKS_KEY]={panes={9}}
  served("other-window",ms-31000,"other")
  api.wind_down(wcx,9)
  assert(T.store[out]~=nil and T.store[Kv.stamp_key(out)]==nil and T.store[ack]==acks and T.store[list].gen=="other-window",
   "an open roster that another window serves keeps its outbox, acks and list, unstamped")
  assert(not api.serving(9) and #forgot==0,"and this window stops serving it, its records kept for that window's acks")
  assert(T.store[C.closed_key("main")]~=nil,"and it is reported closed (the host keeps a listed pane)")
  T.store[out]=outbox()
  Kv.check(T.tern,os.time())
  assert(T.store[out]~=nil,"the block's next outbox write stays through this window's kv check")
  -- Fewer than list_stale_s: nothing yet, whoever wrote the list.
  served(api.owner(),ms-29000)
  api.wind_down(wcx,9)
  assert(api.serving(9) and T.store[out]~=nil and T.store[ack]==acks and T.store[list]~=nil and #forgot==0,
   "a roster missed for less than list_stale_s keeps its keys and its service")
  -- Closed without pane_closed (tern close PANE): still in the registry and
  -- its list is this window's, so at list_stale_s its keys go, as before.
  served(api.owner(),ms-31000)
  api.wind_down(wcx,9)
  assert(T.store[out]==nil and T.store[ack]==nil and T.store[list]==nil and T.store[Kv.stamp_key(out)]==nil,
   "a closed roster whose list is this window's loses its outbox, acks and list at list_stale_s")
  assert(not api.serving(9) and forgot[1]==9 and T.store[C.closed_key("main")]~=nil,
   "and it is reported closed, let go and forgotten")
  -- A reload before the first list write: the list holds this window's
  -- earlier generation, which is this window's own, so the roster closed.
  served("earlier-generation",ms-31000)
  api.wind_down(wcx,9)
  assert(T.store[out]==nil and T.store[ack]==nil and T.store[list]==nil and forgot[2]==9,
   "a list of this window's earlier generation counts as this window's: the closed roster's keys go")
  -- Closed with no list (the registry dropped it too): its keys go.
  T.store[C.BLOCKS_KEY]={panes={}}
  served(nil,ms-31000)
  T.store[list]=nil
  api.wind_down(wcx,9)
  assert(T.store[out]==nil and T.store[ack]==nil and not api.serving(9) and forgot[3]==9,"a closed roster with no list loses its outbox and acks")
  -- Served for this window's agents too (all_windows): the end of that
  -- service drops only this window's acks, never its records.
  api.cross_serving(9,ms-31000)
  api.wind_down(wcx,9,true)
  assert(not api.cross_serving(9) and #forgot==3,"a remote service that ends keeps the records")
  -- A roster reload drops the send record, but the remote key still
  -- holds its timed-out claim. Only another roster runs after teardown.
  local remote=C.window_ack_key(9,here)
  local fp=api.actions.fingerprint("same message")
  local receipt={fp=fp,at=99,state="taken",via="message"}
  local function send(id,state)
   return {status=state,at=100,gen="w",dispatch={draft=id,pane=5,text_fp=fp,state=state,
    gen="w",prompt=true,omp_session="s5",floor=98,deadline=100+C.TIME.receipt_timeout_s}}
  end
  local timeout=send("9.b.1","unconfirmed")
  timeout.dispatch.receipt,timeout.dispatch.watch_until=receipt.at,100+2*C.TIME.receipt_timeout_s
  T.store[remote]={schema=C.SCHEMA,window=here,gen="w",acks={["9.b.1"]=timeout}}
  local ctx={window=here,gen="w",now=101,roster_pane=9,agents={{pane=5,omp_session="s5"}},
   verbs={delivery_error=function() return nil end,receipts=function() return {receipt} end}}
  api.actions.handle(nil,{schema=C.SCHEMA,block=9,gen="reloaded",records={}},T.store[remote],ctx)
  api.cross_serving(9,ms-31000)
  api.wind_down(wcx,9,true)
  assert(T.store[remote]==nil,"the remote ack key goes when its roster closes")
  ctx.roster_pane=10
  local other={schema=C.SCHEMA,window=here,gen="w",acks={["10.b.1"]=send("10.b.1","confirming")}}
  local function check_receipt(now)
   ctx.now=now
   other=api.actions.handle(nil,nil,other,ctx)
   other=api.actions.tick(nil,other,ctx)
   return other.acks["10.b.1"].status
  end
  assert(check_receipt(101)=="confirming","another roster cannot reuse the closed roster's receipt during replay")
  assert(check_receipt(101+C.TIME.action_expiry_s)=="sent","another roster releases the expired claim without a pass for the closed roster")
  api.actions.reset()
  -- If the roster comes back with its old send still in the outbox,
  -- the claim is live again even before a new key has an answer.
  T.store[remote]={schema=C.SCHEMA,window=here,gen="w",acks={["9.b.1"]=timeout}}
  api.cross_serving(9,ms-31000)
  api.wind_down(wcx,9,true)
  ctx.roster_pane=9
  local recovered=outbox()
  recovered.gen="reloaded"
  api.actions.handle(nil,recovered,nil,ctx)
  ctx.roster_pane=10
  other.acks["10.b.1"]=send("10.b.1","confirming")
  other.acks["10.b.1"].dispatch.deadline=ctx.now+C.TIME.receipt_timeout_s
  assert(check_receipt(ctx.now+1)=="confirming","a recovering roster still owns its receipt after one reload")
  api.actions.reset()
  api.actions.forget=forget
  T.store[C.BLOCKS_KEY],T.store[out],T.store[ack],T.store[list],T.store[C.closed_key("main")]=nil,nil,nil,nil,nil
  T.tern.now=clock
  print("ok production: wind_down keeps a moved roster's outbox and clears a closed one's at list_stale_s")
 end
 do
  -- Simul closes right after a form's Submit, between two of its steps.
  local C=require("../lib/contracts")
  local Ask=require("../lib/ask")
  local json=require("./helpers/json")
  local cards=require("./samples/cards")
  local agent,dialog,event=api.verbs.agent,api.verbs.dialog,api.verbs.event
  local asker=T.agents[1]
  local state,cwd=asker.state,asker.cwd
  asker.state="waiting_input"
  local function form() return assert(Ask.read(json.decode(cards.start))) end
  local shown,sent
  api.verbs.agent=function() return {state="waiting_input",cwd=asker.cwd} end
  api.verbs.dialog=function() return shown end
  api.verbs.event=function(_,_,ev)
   table.insert(sent,ev.item or ev.act)
   if ev.act=="submit" then shown=nil elseif ev.item~=nil then
    shown=form(); shown.fields[1].items[1].picked,shown.fields[1].items[2].picked=false,true
   end
   return true
  end
  local open=true
  local here=C.window_name("main")
  local fcx={window_key=function() return "main" end,session={pane=function(_,pane) if pane==9 and not open then return nil end return {} end,
   panes=function() return {} end,focused=function() return nil end,surface=function() return nil end,event=function() end}}
  local function submit(id,window)
   shown,sent,open=form(),{},true
   T.store[C.ack_key(9)]=nil
   T.store[C.out_key(9)]={schema=C.SCHEMA,block=9,gen="b",records={{id=id,gen="b",act="answer",at=os.time(),pane=1,window=window,
    identity={pane=1,cwd=asker.cwd,state="waiting_input",since=asker.since},
    payload={question="q",step="question",form={ask="v",tabs={""},changes={
     {t=1,j=1,f=0,kind="one",multi=false,picks={2},off={},notes={},labels={"Stable","Beta"}}}}}}}}
   api.serving(9,T.tern.now())
   api.act_now(fcx,9)
   assert(#sent==1 and sent[1]~="submit","the form's first step went: "..table.concat(sent," ")..json.encode(T.store[C.ack_key(9)] or {}))
   open=false
  end
  submit("9.b.1")
  api.act_now(fcx,9)
  api.act_now(fcx,9)
  assert(sent[2]=="submit","a closed Simul's form is still filled and submitted: "..table.concat(sent," "))
  assert(#sent==2 and T.store[C.ack_key(9)].acks["9.b.1"].status=="done","once, and its answer is done")
  -- The window's own loop does it too, for a chase that was dropped.
  submit("9.b.2")
  api.wind_down(fcx,9); api.wind_down(fcx,9); api.wind_down(fcx,9)
  assert(#sent==2 and sent[2]=="submit","the action loop goes on with it")
  -- Only the roster moves. The chase sees it leave before its next list,
  -- and the fallback loop sees the new home before it confirms Submit.
  local returned=C.window_ack_key(9,here)
  T.store[C.BLOCKS_KEY]={panes={9}}
  T.store[C.list_key(9)]={gen=api.owner(),rev=1,window=here}
  submit("9.b.4",here)
  local records=T.store[C.out_key(9)].records
  local other=table.clone(records[1])
  other.id,other.window="9.b.5",nil
  table.insert(records,other)
  api.act_now(fcx,9)
  assert(#sent==2 and sent[2]=="submit" and T.store[returned]==nil,"the agent's window submits while the roster moves")
  local home={schema=C.SCHEMA,window="other",gen="theirs",acks={}}
  T.store[C.ack_key(9)]=home
  T.store[C.list_key(9)]={gen="theirs",rev=2,window="other"}
  api.wind_down(fcx,9)
  api.act_now(fcx,9)
  api.wind_down(fcx,9)
  local final=T.store[returned].acks
  assert(#sent==2 and final["9.b.4"].status=="done" and final["9.b.5"]==nil and T.store[C.ack_key(9)]==home,
   "the original window answers once on its own key and leaves the new home's records alone")
  assert(api.cross_serving(9),"the return key has a cleanup owner with All windows off")
  api.cross_serving(9,T.tern.now()-C.TIME.list_stale_s*1000)
  api.wind_down(fcx,9,true)
  assert(T.store[returned]==nil and T.store[C.ack_key(9)]==home,"the return key expires without deleting the new home's ack")
  do
   -- The first write of the final ack fails after the move: the next step
   -- writes it, with no second Submit.
   submit("9.b.7",here)
   T.store[C.ack_key(9)]=home
   api.act_now(fcx,9)
   local set=T.tern.kv.set
   T.tern.kv.set=function(k,v) if k==returned then error("disk full") end set(k,v) end
   local wrote=pcall(api.wind_down,fcx,9)
   T.tern.kv.set=set
   assert(not wrote and T.store[returned]==nil and #sent==2,"the final ack's write failed after Submit")
   api.wind_down(fcx,9)
   assert(T.store[returned].acks["9.b.7"].status=="done" and T.store[C.ack_key(9)]==home,"the moved roster still gets the final ack")
   api.wind_down(fcx,9)
   assert(#sent==2 and sent[2]=="submit","omp gets Submit once")
   api.cross_serving(9,T.tern.now()-C.TIME.list_stale_s*1000)
   api.wind_down(fcx,9,true)
   assert(T.store[returned]==nil,"a stored final ack does not hold the return key")
  end
  -- A roster can return between Submit and its receipt. A second delivery
  -- of the same outbox, even with its ack lost, cannot submit again.
  submit("9.b.6",here)
  api.wind_down(fcx,9)
  open=true
  api.act_now(fcx,9)
  assert(T.store[C.ack_key(9)].acks["9.b.6"].status=="done","the home route takes the receipt when the roster returns")
  T.store[C.ack_key(9)]=nil
  shown=form()
  api.act_now(fcx,9)
  assert(#sent==2 and sent[2]=="submit" and T.store[C.ack_key(9)].acks["9.b.6"].status=="done","a lost ack does not replay the form")
  api.act_now(fcx,9)
  api.cross_serving(9,T.tern.now()-C.TIME.list_stale_s*1000)
  api.wind_down(fcx,9,true)
  -- An older block without a window on its record only reads home acks.
  submit("9.b.3")
  api.act_now(fcx,9); api.wind_down(fcx,9)
  assert(#sent==1 and T.store[C.ack_key(9)]==nil,"the old window does not write another home's ack")
  -- It closed with no `pane_closed`: reported after 4 s, unless its list names
  -- another window.
  T.store[C.closed_key("main")]=nil
  T.store[C.list_key(9)]={gen="theirs",rev=1,window="other"}
  api.serving(9,T.tern.now()-5000); api.wind_down(fcx,9)
  assert(T.store[C.closed_key("main")]==nil,"a roster that another window lists is not reported closed")
  T.store[C.list_key(9)]={gen=api.owner(),rev=1,window=here}
  api.wind_down(fcx,9)
  assert(T.store[C.closed_key("main")]~=nil and #sent==1,"a form's closed roster is reported early")
  T.store[C.BLOCKS_KEY]={panes={}}
  api.wind_down(fcx,9); api.wind_down(fcx,9)
  assert(sent[2]=="submit","and its form goes on")
  T.store[C.BLOCKS_KEY],T.store[C.list_key(9)],T.store[C.closed_key("main")]=nil,nil,nil
  api.actions.reset()
  api.verbs.agent,api.verbs.dialog,api.verbs.event=agent,dialog,event
  asker.state,asker.cwd=state,cwd
  T.store[C.out_key(9)],T.store[C.ack_key(9)]=nil,nil
  print("ok production: a form's answers all reach omp when Simul closes after Submit")
 end
 do
  local focus_poll=F.poll
  F.poll=function() end
  -- A failed read of `since` is not an empty map (lib/kv.luau): the times,
  -- dismissals and snoozes of every agent stay as they are.
  local get,set=T.tern.kv.get,T.tern.kv.set
  local broken,writes=false,0
  T.tern.kv.get=function(k) if broken and k=="since" then error("Too many open files") end return get(k) end
  T.tern.kv.set=function(k,v) if k=="since" then writes+=1 end set(k,v) end
  local pcx={window_key=function() return "main" end,session={focused=function() return nil end,pane=function() return nil end,
   panes=function() return {} end,surface=function() return nil end}}
  local now=os.time()
  other_wrote("since",{["1"]={state="waiting_input",at=now-50,seen=now,dismissed=true,dismissed_at=now-40},
   ["2"]={state="waiting_input",at=now-90,seen=now,dismissed=true,dismissed_at=now-80,snoozed=true}})
  local stored=T.store.since
  broken=true
  api.poll(pcx)
  assert(writes==0 and T.store.since==stored,"a first poll with a failed read writes no times")
  broken=false
  api.poll(pcx)
  local function agent(pane) for _,a in api.agents() do if a.pane==pane then return a end end return nil end
  assert(agent(1).dismissed==true and agent(2).snoozed==true)
  stored,writes=T.store.since,0
  broken=true
  api.poll(pcx)
  assert(writes==0 and T.store.since==stored,"a failed read writes no times")
  assert(agent(1).dismissed==true and agent(2).snoozed==true,"and the poll keeps the last good dismissals and snoozes")
  api.finished({pane=1,result="done"},pcx)
  assert(writes==0 and T.store.since==stored,"nor does a finished turn")
  broken=false
  -- Another process's write puts back what a key held before this window's
  -- write: the next change restores the write first, then builds on it.
  local Kv=api.kv
  local function lose(key,value)
   local old,old_stamp=T.store[key],T.store[key.."~w"]
   Kv.shared(T.tern,key,value)
   T.store[key],T.store[key.."~w"]=old,old_stamp
  end
  local snoozed=table.clone(T.store.since)
  snoozed["9"]={state="idle",at=now-5,seen=now,dismissed=true,snoozed=true}
  lose("since",snoozed)
  api.finished({pane=1,result="done"},pcx)
  assert(T.store.since["9"].snoozed==true and T.store.since["1"].result=="done","a finished turn keeps a lost snooze")
  local moved=table.clone(T.store.settings)
  moved.logos={ledger="/q/ledger/logo.png"}
  lose("settings",moved)
  api.change_setting(cx,"pins",{ledger=true})
  assert(T.store.settings.logos.ledger=="/q/ledger/logo.png" and T.store.settings.pins.ledger,"a setting change keeps a lost rekey")
  -- A relaunch: the poll before Tern joins its daemon lists no agent.
  local rows=T.agents
  api.set_history({2,3})
  for i=#rows,1,-1 do rows[i]=nil end
  T.store.parked={panes={["77"]={title="p",cwd="/work/b",since=1,seen=2}}}
  api.poll(pcx)
  assert(#api.history()==2,"a poll that lists no agent keeps the history of focused agents, a parked one or not")
  T.store.parked=nil
  T.tern.kv.get,T.tern.kv.set=get,set
  F.poll=focus_poll
  print("ok production: a failed read of since writes nothing, and an empty poll keeps the history")
 end
 do
  -- The form's explicit off beats a configured create. A caller without the
  -- choice inherits it. Concurrent tabs must keep different overlays.
  local fs,data=T.tern.fs,T.tern.plugin.data
  local files,fail={},true
  T.tern.plugin.data="/config-test"
  T.tern.fs={exists=function(path) return files[path]~=nil end,read=function(path) return files[path] end,mkdir=noop,
   write=function(path,text) if fail then error("disk full") end files[path]=text end}
  local command,why=api.start_command({worktree=false})
  assert(command==nil and string.find(why,"disk full",1,true),"a failed overlay must not fall back to create")
  fail=false
  local off=assert(api.start_command({worktree=false}))
  local on=assert(api.start_command({worktree=true}))
  local function setting(cmd)
   local path=string.match(cmd,"^omp %-%-config (.+)$")
   if not path then assert(cmd=="omp"); return "create" end -- the inherited setting
   return string.match(assert(files[path]),'^worktree:\n  onStart: "?([%a]+)"?\n$')
  end
  assert(setting(off)=="off" and setting(on)=="create" and setting(api.start_command({worktree=false}))=="off")
  assert(setting(api.start_command({}))=="create" and api.start_command(nil)=="omp")
  T.tern.fs,T.tern.plugin.data=fs,data
 end
 do
  local C=require("../lib/contracts")
  local J=require("./helpers/json")
  local fs,json,data,move=T.tern.fs,T.tern.json,T.tern.plugin.data,api.verbs.to_project
  local path="/resume-data/"..C.fills_file("main")
  local hash=api.actions.sha256
  api.actions.sha256=require("./helpers/fake_sha256")
  local files={["/work/."]=true,["/past.jsonl"]="session"}
  local ready,fail,copied,notice=false,false,nil,nil
  local opened,edits={},{}
  T.tern.plugin.data="/resume-data"
  T.tern.json={encode=J.encode,decode=J.decode,null=json.null,array=json.array}
  T.tern.fs={exists=function(p) return files[p]~=nil end,read=function(p) return files[p] end,mkdir=noop,
   remove=function(p) files[p]=nil end,
   write=function(p,text)
    if fail and p==path..".new" then error("disk full") end
    files[p]=text
   end}
  api.verbs.to_project=noop
  local field={id="input",k="editor",p={text="existing"}}
  local line={k="row",p={role="omp.composer.line"},c={field}}
  local dock={main={k="col",c={{k="col",p={role="omp.editor"},c={line}}}}}
  local fcx={window_key=function() return "main" end,copy=function(_,text) copied=text end,toast=function(_,_,_,why) notice=why end,
   layout={new_tab=function(_,opts) table.insert(opened,opts) return 7000+#opened end},
   session={pane=function() return {} end,panes=function() return {} end,focused=noop,
    surface=function(_,_,opts) return if ready and opts.root=="dock" then dock else nil end,
    event=function(_,pane,ev)
     if pane~=91 then
      assert(ev.ev=="edit","a resume never submits the message")
      table.insert(edits,{pane=pane,text=ev.text})
      field.p.text=ev.text
     end
    end}}
  local out,key=C.out_key(91),C.ack_key(91)
  local function reload() api.actions.reset(); api.unread_fills() end
  local function step()
   api.act_now(fcx,91)
   return T.store[key].acks[T.store[out].records[1].id]
  end
  local function resume(n,payload)
   T.store[out]={schema=C.SCHEMA,block=91,gen="b",records={{id="91.b."..n,gen="b",act="resume",at=os.time(),payload=payload}}}
   return step()
  end
  reload()
  local missing=resume(1,{cwd="/work",file="/missing.jsonl",text="keep this"})
  assert(#opened==0 and missing.status=="failed" and string.find(missing.detail,"/missing.jsonl",1,true))
  assert(copied=="keep this" and string.find(notice,"/missing.jsonl",1,true),"a missing file returns the draft and the reason")
  for i,text in {"keep through reload","kept in a spill file"} do
   local payload={cwd="/work",file="/past.jsonl",text=text}
   if i==2 then
    local spill="/resume-data/outbox/send-1-test-91.b.3.txt"
    payload.text,payload.spill=nil,{field="text",path=spill,bytes=#text}
    files[spill]=text
   end
   field.p.text,ready,fail="existing",false,true
   local ack=resume(i+1,payload)
   assert(#opened==i and opened[i].command=="omp --resume /past.jsonl" and #edits==i-1)
   assert(ack.status=="confirming" and files[path]==nil and not string.find(J.encode(ack),text,1,true),
    "a failed save keeps the outbox, without a second copy of the text in the ack")
   reload()
   if i==1 then
    fail=false
    ack=step()
    assert(#opened==1 and J.decode(files[path])["7001"].text==text,"a window reload recovers the message without a second launch")
    assert(ack.status=="done" and ack.detail=="7001","the roster can drop the draft once it is durable")
    T.store[out].records={}
    reload()
    ready=true
    api.act_now(fcx,91)
   else
    T.store[out].gen="new" -- the roster adopted the old record too
    assert(step().status=="confirming","the old record still owns its spill while the store is down")
    ready=true
    ack=step()
    assert(ack.status=="done" and ack.detail=="7002","delivery also releases the record without waiting for the store")
    reload()
    step()
   end
   assert(#opened==i and #edits==i and edits[i].pane==7000+i and edits[i].text=="existing\n\n"..text)
   assert(not api.actions.watching() and files[path]==nil and files[path..".new"]==nil,"no saved message remains after delivery")
  end
  -- The composer has the message, but no store hears of it before a reload.
  for n,change in {"unchanged","replaced","prefix"} do
   local edited=change~="unchanged"
   local text,tabs,before="put in once "..n,#opened,#edits
   field.p.text,ready,fail="existing",false,true
   local id=3+n
   assert(resume(id,{cwd="/work",file="/past.jsonl",text=text}).status=="confirming")
   ready,copied,notice=true,nil,nil
   local set=T.tern.kv.set
   T.tern.kv.set=function(k,v)
    if k==key and v~=nil and v.acks["91.b."..id].status=="done" then error("kv is down") end
    set(k,v)
   end
   local stored=pcall(step)
   T.tern.kv.set=set
   assert(not stored and #edits==before+1,"the message went in and its last ack was lost")
   if edited then field.p.text=if change=="prefix" then "different\n\n"..text else "my own words" end
   local held=field.p.text
   reload()
   local ack=step()
   assert(#opened==tabs+1 and #edits==before+1 and field.p.text==held,"a reload neither resumes nor puts the message in again")
   assert(ack.status=="done" and not api.actions.watching(),"the launch still ends")
   assert(copied==(if edited then text else nil) and (notice~=nil)==edited,"a message the composer no longer shows is on the clipboard")
  end
  do
   -- The kept copy could not be removed after the message went in.
   local before,remove=#edits,T.tern.fs.remove
   field.p.text,ready,fail,copied="existing",false,false,nil
   assert(resume(7,{cwd="/work",file="/past.jsonl",text="kept, then put in"}).status=="done")
   T.tern.fs.remove=function() error("read-only") end
   ready=true
   step()
   assert(#edits==before+1 and files[path]~=nil)
   T.tern.fs.remove=remove
   reload()
   step()
   assert(#edits==before+1 and copied==nil and files[path]==nil,"a kept copy left behind does not go in again")
  end
  do
   -- A claim is not an edit. The original field already contains the draft.
   local event,before=fcx.session.event,#edits
   field.p.text,ready,fail,copied="wishlist",true,true,nil
   fcx.session.event=function(self,pane,ev)
    if ev.ev=="edit" then error("editor closed") end
    event(self,pane,ev)
   end
   assert(resume(8,{cwd="/work",file="/past.jsonl",text="list"}).status=="confirming")
   fcx.session.event=event
   reload()
   local set=T.tern.kv.set
   T.tern.kv.set=function(k,v)
    if k==key then error("cannot save the rescue claim") end
    set(k,v)
   end
   local ok,ack=pcall(step)
   T.tern.kv.set=set
   assert(ok and ack.status=="confirming" and copied==nil and api.actions.watching(),"a failed rescue claim retains the draft")
   assert(step().status=="done" and copied=="list" and field.p.text=="wishlist" and #edits==before,
    "a substring in the unchanged field cannot confirm an edit")
  end
  do
   -- The file owns the message, but the outbox never got its final ack.
   local set,before,tabs=T.tern.kv.set,#edits,#opened
   ready,fail,copied=false,false,nil
   T.tern.kv.set=function(k,v)
    if k==key and v.acks["91.b.11"].status=="done" then error("lost final ack") end
    set(k,v)
   end
   local stored=pcall(resume,11,{cwd="/work",file="/past.jsonl",text="still waiting"})
   T.tern.kv.set=set
   assert(not stored and T.store[key].acks["91.b.11"].status=="confirming")
   local saved=J.decode(files[path])
   saved[tostring(7000+#opened)].at=os.time()-api.actions.START_WATCH_S-1
   files[path]=J.encode(saved)
   reload()
   T.tern.kv.set=function(k,v)
    if k==key then error("cannot mark the outbox") end
    set(k,v)
   end
   local ok=pcall(step)
   T.tern.kv.set=set
   assert(not ok and copied==nil and files[path]~=nil,"the file survives the failed claim")
   reload()
   ready,field.p.text=true,"new draft"
   local copy=fcx.copy
   fcx.copy=function() error("clipboard unavailable") end
   ok=pcall(step)
   fcx.copy=copy
   assert(not ok and copied==nil and files[path]~=nil,"a failed copy keeps the saved message")
   reload()
   local remove=T.tern.fs.remove
   T.tern.fs.remove=function() error("read-only") end
   assert(step().status=="done" and copied=="still waiting" and files[path]~=nil)
   T.tern.fs.remove=remove
   copied="later clipboard"
   reload()
   assert(step().status=="done" and copied=="later clipboard" and not api.actions.watching() and files[path]==nil)
   assert(#opened==tabs+1 and #edits==before and field.p.text=="new draft","only the clipboard fallback retries")
  end
  for n,available in {false,true} do
   local before=#edits
   ready,fail,copied=false,true,nil
   local ack=resume(8+n,{cwd="/work",file="/past.jsonl",text="recover once"})
   assert(ack.status=="confirming")
   ack.at=os.time()-api.actions.START_WATCH_S-1
   reload()
   local set=T.tern.kv.set
   T.tern.kv.set=function(k,v)
    if k==key and v.acks["91.b."..(8+n)].status=="done" then error("lost the last ack") end
    set(k,v)
   end
   local stored=pcall(step)
   T.tern.kv.set=set
   assert(not stored and copied=="recover once","the timeout returned the draft before the final ack failed")
   field.p.text,ready,copied="recover once",available,"new clipboard"
   reload()
   assert(step().status=="done" and not api.actions.watching() and #edits==before and copied=="new clipboard",
    "a reload after timeout neither edits the field nor replaces the clipboard")
  end
  api.actions.sha256=hash
  T.store[out],T.store[key]=nil,nil
  T.tern.fs,T.tern.json,T.tern.plugin.data,api.verbs.to_project=fs,json,data,move
  reload()
 end
 do
  -- The waiting messages of resumed sessions are written whole or not at all.
  local files,fail_at={},nil
  local fs,json,data=T.tern.fs,T.tern.json,T.tern.plugin.data
  local J=require("./helpers/json")
  T.tern.plugin.data="/data"
  T.tern.json={encode=J.encode,decode=J.decode,null=json.null,array=json.array}
  T.tern.fs={exists=function(p) return files[p]~=nil end,read=function(p) return files[p] end,mkdir=function() end,remove=function(p) files[p]=nil end,
   write=function(p,text) if fail_at and fail_at(p) then files[p]=string.sub(text,1,5) error("disk full") end files[p]=text end}
  local Actions=api.actions
  local saved,kept,restore=Actions.fills_saved,Actions.fills_kept,Actions.restore_fills
  local waiting,restored={["7"]={text="first",at=1}},nil
  Actions.fills_saved=function() return waiting end
  Actions.fills_kept=function() end
  Actions.restore_fills=function(v) restored=v end
  local fcx={window_key=function() return "main" end}
  local path="/data/"..require("../lib/contracts").fills_file("main")
  api.unread_fills(); api.load_fills(fcx); api.save_fills(fcx)
  for _,target in {path..".new",path} do
   waiting={["7"]={text="first",at=1}}; api.save_fills(fcx)
   waiting={["7"]={text="second",at=2}}
   fail_at=function(p) return p==target end
   api.save_fills(fcx)
   fail_at=nil; restored=nil
   api.unread_fills(); api.load_fills(fcx)
   local text=restored and restored["7"] and restored["7"].text
   assert(text=="first" or text=="second","a write of "..target.." that stops half way keeps a whole message")
  end
  files={[path]="{half"}; restored=nil
  api.unread_fills(); api.load_fills(fcx)
  waiting={["8"]={text="later",at=3}}; api.save_fills(fcx)
  assert(files[path..".broken"]=="{half","a file that does not decode is set aside, not overwritten")
  waiting={}; api.save_fills(fcx)
  assert(files[path]==nil and files[path..".new"]==nil,"no waiting message leaves no file")
  Actions.fills_saved,Actions.fills_kept,Actions.restore_fills=saved,kept,restore
  T.tern.fs,T.tern.json,T.tern.plugin.data=fs,json,data
  api.unread_fills()
  print("ok production: waiting messages are written whole or set aside")
 end
 do
  local Model=require("../lib/model")
  local key=C.pause_key("main")
  local function budget(hook,ms)
   T.events.budget({hook=hook,state=if ms then "paused" else "resumed",paused_ms=ms},cx)
   return Model.revive_hold(Model.read_pause(T.store[key]))
  end
  local hold=budget("load",5000)
  assert(hold>0 and budget("timer",300000)==hold,"the later timer cannot shorten the load hold")
  assert(budget("load")==hold and budget("timer")==hold,"resumes keep the reload hold")
 end
 do
  local now,run=T.tern.now,T.tern.process.run
  local ms,attempts,child=now(),0,nil
  T.tern.now=function() return ms end
  T.tern.process.run=function(argv,_,done)
   assert(argv[1]=="/bin/sleep")
   attempts+=1
   if attempts==1 then error("temporarily unavailable") end
   child=done
  end
  local function beat(elapsed) ms+=elapsed; api.sleep_loop(nil,nil,nil) end
  beat(0); beat(1000)
  assert(attempts==1,"the sleep loop does not spin after a failed watch spawn")
  beat(59000); beat(60000)
  assert(attempts==2 and child,"the next watch beat repairs a failed spawn without duplicating a live child")
  child({status=1,stderr="failed"},nil)
  beat(1000)
  assert(attempts==2,"an early child failure does not spin either")
  beat(59000)
  assert(attempts==3,"the watch recovers at its normal pace")
  T.tern.now,T.tern.process.run=now,run
 end
 print("focus production window callers passed")
end
return T