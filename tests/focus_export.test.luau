--!nonstrict
local radar = require("../radar")
local C = require("../lib/contracts")
local json = {null=newproxy(), array=function(t) return t or {} end}
local function equal(a,b)
	if type(a) ~= "table" or type(b) ~= "table" then return a == b end
	for k,v in a do if not equal(v,b[k]) then return false end end
	for k in b do if a[k] == nil then return false end end
	return true
end
local queue = {{pane=1,project="p",title="Fix",state="unknown",since=10,seen=false}}
local old = {schema=2,live=true,at=100,active=json.null,queue={{pane=1,project="p",title="Fix",state="unknown",deadline=json.null,ttl=json.null,since=10,seen=false}}}
local function wire(focus, live)
	return radar.attention_json(radar.attention_file(queue, live ~= false, 100, nil, focus), json)
end
assert(equal(wire(nil), old), "switch off: complete schema 2 wire shape is unchanged")
local off_key = radar.queue_key(queue)
queue[1].domains = {"oss","dev"}
assert(radar.queue_key(queue) == off_key and equal(wire(nil), old), "off ignores cached domains")
local all = {how="none",known={},looks={}}
local work = {mode="Work",view={"dev"},by="writer",at=42,known={"Work"},looks={Work={symbol="briefcase.fill"}}}
local on = wire(all)
assert(on.focus.mode == json.null and on.focus.view == json.null)
assert(table.concat(on.queue[1].domains, ",") == "oss,dev")
assert(radar.file_key(on) == radar.queue_key(queue,nil,all))
local key = radar.queue_key(queue,nil,work)
assert(key ~= radar.queue_key(queue,nil,all), "mode/view change writes")
assert(radar.file_key(wire(work)) == key)
local meta = table.clone(work)
meta.at, meta.by, meta.known, meta.looks = 43, "other", {"Work","Personal"}, {Work={symbol="moon.fill"}}
assert(radar.queue_key(queue,nil,meta) == key, "export writes only its own data changes")
assert(C.focus_key(meta,true) ~= C.focus_key(work,true), "roster key includes the metadata it carries")
queue[1].domains = {}
assert(radar.queue_key(queue,nil,work) ~= key, "domain-only change writes")
assert(#wire(work).queue[1].domains == 0)
assert(wire(work,false).focus == nil and wire(work,false).queue == json.null, "live false has no focus")
assert(radar.attention_file(queue,false,100,nil,work).focus == nil, "host stale writer has no focus")
assert(radar.queue_key({},nil,work) ~= radar.queue_key({},nil,all), "empty queue still writes focus changes")
print("ok   schema 2 wire shape off, nulls/arrays on, stale file, domain/focus keys and unchanged metadata")
