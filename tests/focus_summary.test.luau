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
assert(#all.focus_agents==2 and all.focus_agents[1].lane=="working" and all.focus_agents[2].lane=="needs","summary transport carries the lead's own lane and the crew's card")
list.focus={mode="Work",view={"dev"}}
local work=W.summary(list)
assert(work.needs==1 and work.working==1,"focused summary counts the crew's card by its lead's spheres")
list.focus={mode="Personal",view={"pim"}}
local personal=W.summary(list)
assert(personal.needs==0 and personal.working==0,"a member hidden in a crew card is no card of its own")
list.focus={mode="Work",view={"dev"}}
list.facts.others={{window="other",needs=all.needs,working=all.working,idle=0,bar=false,focus_agents=all.focus_agents}}
local parsed=assert(Model.read(list))
local other=W.others(parsed.facts.others,list.focus)[1]
assert(other.needs==1 and other.working==1,"read_others and WModel.others keep the card rows under a local view")
list.focus=nil
local off=W.summary(list)
assert(off.needs==1 and off.working==1 and off.focus_agents==nil,"switch off keeps existing summary counts and shape")
print("ok focus summary: a crew card needs you once, by its lead's spheres; working agents count by their own lane")
