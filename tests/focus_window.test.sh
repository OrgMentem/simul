#!/bin/bash
# Run the production window chunk with an injected host and captured boundaries.
set -euo pipefail
cd "$(dirname "$0")/.."
file=$(mktemp "$PWD/.focus-window-XXXXXX.luau")
trap 'rm -f "$file"' EXIT
cat > "$file" <<'LUA'
local T = require("./tests/focus_window.test")
local native_require = require
local function entry(tern)
local function require(path)
 if path == "./lib/publish" then return {channel=function() return {send=function(_,payload) table.insert(T.writes,payload) end} end,dir=function() return "/tmp/focus-window" end,read=function() return T.writes[#T.writes] end} end
 if path == "./lib/store" then return {get=function(_,key) return T.store[key] end,set=function(_,key,value) T.store[key]=value end} end
 return native_require(path)
end
LUA
cat window.luau >> "$file"
cat >> "$file" <<'LUA'
return {
 ask=real_verbs.ask, steer=real_verbs.steer, follow_up=real_verbs.follow_up, recall=real_verbs.recall,
 interrupt=real_verbs.interrupt, keys=real_verbs.keys, held_prompt=real_verbs.held_prompt,
 start_command=Cross.start_command,
 sleep_loop=sleep_loop,
 refresh_settings=function(now,view)
  local before=versions_bin
  versions_bin="/bin/omp"
  Cross.refresh_model_roles(now,view)
  versions_bin=before
 end,
 setup=function(rows,focus)
  agents=rows; listed=#rows; Cross.Focus=focus
  T.store.settings={sound=true}
  load_shared()
  poll_if_due=function() end
  reveal=function(_,pane) table.insert(T.jumps,pane) end
  recent={1,2,3}; back={pane=1}
  safe_poll=function() end
  dismiss_pane=function(_,agent) T.dismissed=agent.pane; agent.dismissed=true; simul.place(rows,100) end
  show=function() T.shown+=1; return 77 end
  agent_rows=function() return rows end
  pane_infos=function() return {} end
  local_panes=function() return nil end
  make_agent=function(_,item,_,began) local a=table.clone(item); a.since=began; a.state="idle"; a.alert=true; return a end
  home_rosters=function() return {} end
  Cross.publish=function(list) T.published=list; WModel.key(list) end
  Cross.Slice.check=function(_,cx) return cx,false end
  Cross.Widget.update=function(queue,counts) T.widget={queue=queue,counts=counts} end
 end,
 head=jump_head,next=jump_attention,prev=jump_prev,marker=jump_marker,state=jump,recent=jump_recent,back=jump_back,
 back_pane=function() return back and back.pane end,
 announce=announce,export=function(now,focused) return export_step("main",now,focused) end,
 cached=function(cx,now) others=read_others("main",now); publish_rosters(cx) end,
 read=Cross.read,
 wind_down=wind_down,kv=require("./lib/kv"),actions=require("./lib/actions"),owner=function() return OWNER end,
 serving=function(pane,at) if at~=nil then serving[pane]=true; gone_at[pane]=at end return serving[pane]==true end,
 cross_serving=function(pane,at) if at~=nil then Cross.serving[pane]=true; Cross.gone_at[pane]=at end return Cross.serving[pane]==true end,
 act_now=function(...) Cross.listed=true Cross.act_now(...) end,verbs=real_verbs,
 publish=publish_rosters,status=function() return status_segments(lanes) end,
 dismiss=dismiss,restart_outdated=restart_outdated,
 restart_reader=function(named,read,polled) real_verbs.agent=read; return Cross.restart_reader(named,polled) end,
 change_setting=change_setting,
 save_fills=function(cx) Cross.save_fills(cx) end,load_fills=function(cx) Cross.load_fills(cx) end,unread_fills=function() Cross.fills_read=nil end,
 poll=poll,agents=function() return agents end,history=function() return recent end,set_history=function(list) recent=list end,
 finished=T.events.agent_finished,
}
end
T.run(entry(T.tern))
LUA
luau "$file"
