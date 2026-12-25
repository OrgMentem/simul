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
 route={link=noop,open=noop},chrome={status=noop,widget=noop,refresh=noop},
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
  assert(api.recall(host,5,"see @/tmp/a.png \u{A0}\n"))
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
  T.tern.getenv = function(key) return env[key] end
  T.tern.fs = { exists=function(path) return files[path] ~= nil end, read=function(path) return files[path] end }
  T.tern.plugin.data = "/tmp/focus-window"
  local opts = { model="slow", thinking="high" }
  local flags, feed = "omp --model slow --thinking high", "SIMUL_START_MODEL=slow SIMUL_START_THINKING=high omp"
  assert(api.start_command(opts) == flags, "only a link in the active profile can receive the one-time choices")
  files[dir .. "/extensions/simul-feed.ts"] = ""
  assert(api.start_command(opts) == feed, "the named profile wins over PI_CODING_AGENT_DIR")
  env.OMP_PROFILE, env.PI_PROFILE = nil, "work"
  assert(api.start_command(opts) == feed, "PI_PROFILE selects the feed when OMP_PROFILE is absent")
  files[dir .. "/config.yaml"] = "disabledExtensions: [extension-module:simul-feed]"
  assert(api.start_command(opts) == flags, "config.yaml can disable the feed")
  files[dir .. "/config.yml"] = "{}"
  assert(api.start_command(opts) == feed, "config.yml takes precedence over config.yaml")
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
 -- The read just before omp stops: work the review did not name is new.
 local read=function() return {state="idle"} end
 local two=T.agents[2]
 two.stops="Its background job stops: make"
 assert(api.restart_reader({},read)(cx,2).new_work==true,"work that started after the confirm is new")
 assert(api.restart_reader({[2]=two.stops},read)(cx,2).new_work==false,"work the review named may stop")
 two.stops=nil
 assert(api.restart_reader({[2]="Its subagent stops"},read)(cx,2).new_work==false,"work that ended holds nothing")
 assert(api.restart_reader({},function() return nil end)(cx,2)==nil,"a failed read stays unknown")
 local before=two.state
 two.state="idle"
 assert(api.restart_reader({},function() return {state="working"} end,true)(cx,2).state=="idle","the palette's restart reads the corrected state")
 two.state=before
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
  local function submit(id)
   shown,sent,open=form(),{},true
   T.store[C.ack_key(9)]=nil
   T.store[C.out_key(9)]={schema=C.SCHEMA,block=9,gen="b",records={{id=id,gen="b",act="answer",at=os.time(),pane=1,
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
  -- The roster moved to another window: it stays in the registry, and that
  -- window fills the form.
  submit("9.b.3")
  T.store[C.BLOCKS_KEY]={panes={9}}
  api.act_now(fcx,9); api.wind_down(fcx,9)
  assert(#sent==1 and T.store[C.ack_key(9)]==nil,"a moved roster's form is left to its new window, with no ack of this one")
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
 print("focus production window callers passed")
end
return T