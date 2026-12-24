--!nonstrict
local W=require("../lib/wmodel")
local Model=require("../lib/model")
local sample=require("./samples/model")
local list=table.clone(sample.list)
local root=table.clone(sample.list.agents[5])
local member=table.clone(sample.list.agents[1])
root.lane,root.own_lane,root.crew,root.spheres="needs","working",root.pane,{"dev"}
member.crew,member.hidden_in_crew,member.own_lane,member.spheres=root.pane,true,"needs",{"pim"}
list.agents={root,member}
list.facts=table.clone(list.facts)
list.facts.counts={needs=1,working=1,idle=0}
list.focus={view=nil}
local all=W.summary(list)
assert(all.needs==1 and all.working==1,"enabled everything: the crew's card needs you once, its working lead still works")
assert(#all.focus_agents==2 and all.focus_agents[1].lane=="working" and all.focus_agents[2].lane=="needs" and all.focus_agents[2].crew==root.crew,"summary transport carries each agent's own lane and the crew of one that needs you")
list.focus={mode="Work",view={"dev"}}
local work=W.summary(list)
assert(work.needs==0 and work.working==1,"a lead that works does not need you for a member out of view")
list.focus={mode="Personal",view={"pim"}}
local personal=W.summary(list)
assert(personal.needs==1 and personal.working==0,"a member that needs you counts where the view splits it from its lead")
list.focus={mode="Work",view={"dev"}}
list.facts.others={{window="other",needs=all.needs,working=all.working,idle=0,bar=false,focus_agents=all.focus_agents}}
local parsed=assert(Model.read(list))
local other=W.others(parsed.facts.others,list.focus)[1]
assert(other.needs==0 and other.working==1,"read_others and WModel.others keep the card rows under a local view")
list.focus=nil
local off=W.summary(list)
assert(off.needs==1 and off.working==1 and off.focus_agents==nil,"switch off keeps existing summary counts and shape")
-- Two members of one crew in view need you: one card, so one count.
list.focus={view=nil}
list.agents={table.clone(root),member}
list.agents[1].own_lane="needs"
list.facts.others={{window="other",needs=9,working=0,idle=0,bar=false,focus_agents=W.summary(list).focus_agents}}
local both=W.others(assert(Model.read(list)).facts.others,{view={"dev","pim"}})[1]
assert(both.needs==1 and both.working==0,"a crew that needs you twice in one view counts once")
print("ok focus summary: a crew needs you once in a view, by its members in it; working agents count by their own lane")
