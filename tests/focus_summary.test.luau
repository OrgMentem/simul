--!nonstrict
local W=require("../lib/wmodel")
local Model=require("../lib/model")
local sample=require("./samples/model")
local list=table.clone(sample.list)
local root=table.clone(sample.list.agents[5])
local member=table.clone(sample.list.agents[1])
root.lane,root.own_lane,root.crew,root.domains="needs","working",root.pane,{"dev"}
member.crew,member.hidden_in_crew,member.domains=root.pane,true,{"pim"}
list.agents={root,member}
list.facts=table.clone(list.facts)
list.facts.counts={needs=1,working=1,idle=0,fleet=0}
list.focus={view=nil}
local all=W.summary(list)
assert(all.needs==1 and all.working==1,"enabled everything: summary counts each crew member's own lane")
assert(all.focus_agents[1].lane=="working" and all.focus_agents[2].lane=="needs","summary transport carries own lanes")
list.focus={mode="Work",view={"dev"}}
local work=W.summary(list)
assert(work.needs==0 and work.working==1,"focused summary excludes hidden needs without changing root's own lane")
list.facts.others={{window="other",needs=all.needs,working=all.working,idle=0,bar=false,focus_agents=all.focus_agents}}
local parsed=assert(Model.read(list))
local other=W.others(parsed.facts.others,list.focus)[1]
assert(other.needs==0 and other.working==1,"read_others and WModel.others preserve own lanes under local view")
list.focus=nil
local off=W.summary(list)
assert(off.needs==1 and off.working==1 and off.focus_agents==nil,"switch off keeps existing summary counts and shape")
print("ok focus summary: raw crew placement never changes own-lane totals or transported rows")
