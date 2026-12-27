--!nonstrict
local W=require("../lib/wmodel")
local Model=require("../lib/model")
local sample=require("./samples/model")
local list=table.clone(sample.list)
local root=table.clone(sample.list.agents[5])
local member=table.clone(sample.list.agents[1])
root.lane,root.own_lane,root.crew,root.spheres="needs","working",root.pane,{"dev"}
member.crew,member.hidden_in_crew,member.own_lane,member.spheres=root.pane,true,"needs",{"pim"}
root.omp_session,root.reports_to,root.lineage,root.state="lead",nil,nil,"working"
member.reports_to,member.state="parent","idle"
member.lineage={parent_session="lead",parent_pane=root.pane,reports_to="parent",spawn_id="sp",at=1}
list.agents={root,member}
list.facts=table.clone(list.facts)
list.facts.counts={needs=1,working=1,idle=0}
list.focus={view=nil}
local all=W.summary(list)
assert(all.needs==1 and all.working==1,"enabled everything: the crew's card needs you once, its working lead still works")
assert(#all.focus_agents==2 and all.focus_agents[1].lane=="working" and all.focus_agents[2].lane=="needs" and all.focus_agents[2].up==root.pane,"summary transport carries each agent's own lane and the lead it reports to")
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
-- The host's parked list is shared. Only its owner can advertise a pane
-- to other windows, and the local widget still counts every visible card.
do
	local function parked(pane,unlisted,sphere)
		local a=table.clone(sample.list.agents[1])
		a.pane,a.parked,a.unlisted,a.spheres=pane,true,unlisted,{sphere}
		a.state,a.parked_state,a.lane="parked","idle","needs"
		a.crew,a.hidden_in_crew,a.own_lane=nil,nil,nil
		return a
	end
	local local_list=table.clone(list)
	local_list.agents={parked(41,true,"dev"),parked(42,true,"pim")}
	local_list.facts=table.clone(list.facts)
	local_list.facts.counts={needs=2,working=0,idle=0}
	local note,lanes=W.summary(local_list)
	assert(note.needs==0 and lanes.needs==2,"cached parked cards count in local lanes, not the other windows' notes")
	local owner=table.clone(local_list)
	owner.agents={parked(41,nil,"dev"),parked(43,nil,"dev")}
	local advertised=W.summary(owner)
	assert(advertised.needs==2,"a listed parked pane counts for its owner")
	local plain=W.others({advertised},nil,local_list.agents)[1]
	assert(plain.needs==1,"the other window's note excludes a parked pane already here")
	local_list.focus={view={"dev"}}
	local filtered,visible=W.summary(local_list)
	assert(filtered.needs==0 and #filtered.focus_agents==0 and visible.needs==1,"Focus keeps the local count but exports no cache copies")
	owner.focus=local_list.focus
	local from_owner=W.summary(owner)
	local focused=W.others({from_owner},local_list.focus,local_list.agents)[1]
	assert(focused.needs==1 and #focused.focus_agents==1 and focused.focus_agents[1].pane==43,"a view change cannot count the same parked pane twice")
end
-- Two members of one crew in view need you: one card, so one count.
list.focus={view=nil}
list.agents={table.clone(root),member}
list.agents[1].own_lane="needs"
list.facts.others={{window="other",needs=9,working=0,idle=0,bar=false,focus_agents=W.summary(list).focus_agents}}
local both=W.others(assert(Model.read(list)).facts.others,{view={"dev","pim"}})[1]
assert(both.needs==1 and both.working==0,"a crew that needs you twice in one view counts once")
print("ok focus summary: a crew needs you once in a view, by its members in it; working agents count by their own lane")

-- A view that leaves the lead out draws its workers as cards of their own, and
-- every count of that view says as many: lanes, summary, other windows' note,
-- the bar and widget, and the Spheres menu.
do
	local C=require("../lib/contracts")
	local View=require("../lib/focus_view")
	local simul=require("../lib/simul")
	local Links=require("../lib/links")
	local function row(pane,sphere,lane,lead)
		local a=table.clone(sample.list.agents[1])
		a.pane,a.spheres,a.lane,a.state,a.omp_session=pane,{sphere},lane,"idle","s"..pane
		a.crew,a.hidden_in_crew,a.own_lane=nil,nil,nil
		a.reports_to,a.lineage=nil,nil
		if lead then a.reports_to,a.lineage="parent",{parent_session="s"..lead,parent_pane=lead,reports_to="parent",spawn_id="w"..pane,at=1} end
		return a
	end
	local whole=table.clone(sample.list)
	whole.agents={row(1,"a","idle"),row(2,"b","needs",1),row(3,"b","needs",1)}
	whole.facts=table.clone(whole.facts)
	Links.project(whole,{})
	whole.focus={view={"b"}}
	local lanes=View.list(whole,{"b"},nil).facts.counts.needs
	local summary=W.summary(whole)
	whole.facts.others={{window="o",needs=0,working=0,idle=0,bar=false,focus_agents=summary.focus_agents}}
	local note=W.others(assert(Model.read(whole)).facts.others,{view={"b"}})[1].needs
	assert(lanes==2 and summary.needs==2 and note==2,"lanes, summary and note: "..lanes..","..summary.needs..","..note)
	local queue={{pane=2,crew_up=1},{pane=3,crew_up=1}}
	local lead={pane=1}
	assert(#simul.cards(queue,queue)==2,"bar and widget count a hidden lead's workers apiece")
	assert(#simul.cards(queue,{lead,queue[1],queue[2]})==1,"one card with the lead in view")
	print("ok focus summary: a view that hides a lead counts the same everywhere")
end
