--!strict
-- Questions of omp's record (`questions/<pid>.json`), written by hand to the
-- shapes of omp 19.9.1's own form parse (its tools/html-form/parse.ts), each as
-- the JSON of one question. `record` puts questions into a whole record.
--
-- `form`: an intro, a fieldset of two fields (radios with a default under a
-- list, a checkbox group under a table), and loose fields: a number under a code
-- block, a textarea under a picture, and context after it.
-- `deck`: three cards; the second has words of its own and code, the third no text.
-- `approval`: a bash call with a session and a folder grant.
-- `approval_rest`: a call that omp's prompt cuts, with what it leaves out.
local samples = {}

function samples.record(questions: string, ended: string?, refused: string?): string
	return '{"v":1,"pid":4711,"pane":101,"session":"/sessions/2026-12-31_0123abcd.jsonl","seam":["showFormDialog"],"listening":true,'
		.. '"note":"The person answers these.","questions":[' .. questions .. '],"ended":[' .. (ended or "") .. '],"refused":[' .. (refused or "") .. "]}"
end

samples.form = [==[{"id":"00000000000000a1","at":1793260000.5,"kind":"form","title":"Cache","declinable":true,
"sections":[
 {"title":[],"blocks":[
  {"kind":"text","heading":true,"spans":[{"text":"Release plan"}]},
  {"kind":"text","heading":false,"spans":[{"text":"Pick what goes "},{"text":"out","style":"strong"},{"text":" today."}]}]},
 {"title":[{"text":"Storage"}],"blocks":[
  {"kind":"list","ordered":false,"items":[[{"text":"Memory is lost on restart"}],[{"text":"Disk","style":"code"},{"text":" stays"}]]},
  {"kind":"field","field":0},
  {"kind":"table","headerRows":1,"rows":[[[{"text":"Region"}],[{"text":"Delay"}]],[[{"text":"North"}],[{"text":"20 ms"}]]]},
  {"kind":"field","field":1}]},
 {"title":[],"blocks":[
  {"kind":"pre","text":"retries = 3"},
  {"kind":"field","field":2},
  {"kind":"image","src":"chart.png","alt":"Load by hour"},
  {"kind":"field","field":3},
  {"kind":"text","heading":false,"spans":[{"text":"Thank you."}]}]}],
"fields":[
 {"kind":"choice","name":"cache","multi":false,"select":false,"other":true,"required":true,"label":[{"text":"Cache"}],"question":"Cache",
  "options":[{"value":"mem","label":[{"text":"Memory"}],"checked":false,"disabled":false},{"value":"disk","label":[{"text":"Disk"}],"checked":true,"disabled":false}]},
 {"kind":"choice","name":"regions","multi":true,"select":false,"other":false,"required":false,"label":[],"question":"Storage",
  "options":[{"value":"n","label":[{"text":"North"}],"checked":true,"disabled":false},{"value":"s","label":[{"text":"South"}],"checked":false,"disabled":true},{"value":"o","label":[{"text":"Other region"}],"checked":true,"disabled":false}]},
 {"kind":"text","name":"retries","type":"number","multiline":false,"label":[{"text":"Retries"}],"question":"Retries","value":"3","placeholder":"0 to 9","required":true,"min":0,"max":9,"rows":1},
 {"kind":"text","name":"notes","type":"textarea","multiline":true,"label":[{"text":"Notes"}],"question":"Notes","value":"one\ntwo","placeholder":"","required":false,"maxLength":500,"rows":4}],
"cards":[]}]==]

samples.deck = [==[{"id":"00000000000000b2","at":1793260001,"kind":"form","title":"Slow list","declinable":false,
"sections":[{"title":[{"text":"Findings"}],"blocks":[{"kind":"text","heading":false,"spans":[{"text":"Which should I fix?"}]}]}],
"fields":[],
"cards":[
 {"name":"slow","yes":"Fix","no":"Ignore","question":"Slow list","blocks":[{"kind":"text","heading":false,"spans":[{"text":"Slow list"}]},{"kind":"list","ordered":true,"items":[[{"text":"200 queries"}]]}]},
 {"name":"badge","yes":"Clear","no":"Keep","question":"Old badge","blocks":[{"kind":"text","heading":true,"spans":[{"text":"Old badge"}]},{"kind":"pre","text":"badge.reset()"}]},
 {"name":"login","yes":"Fix","no":"Ignore","question":"login","blocks":[{"kind":"table","headerRows":1,"rows":[[[{"text":"Step"}]],[[{"text":"Token"}]]]}]}]}]==]

samples.approval = [==[{"id":"00000000000000c3","at":1793260002,"kind":"approval","title":"bash","tool":"bash",
"text":"Allow tool: bash\n$ ls","session":"Allow bash for this session",
"grants":[{"scope":"folder","label":"Allow in this folder","alwaysLabel":"Always allow in this folder"}]}]==]

samples.approval_rest = [==[{"id":"00000000000000c4","at":1793260003,"kind":"approval","title":"edit","tool":"edit",
"text":"Allow tool: edit\nPath: a.txt","rest":"edits[0].new:\nb\n  c\nforce: true","masked":true}]==]

samples.password = [==[{"id":"00000000000000d5","at":1793260004,"kind":"form","title":"Token","pane_only":"password"}]==]
samples.unknown = [==[{"id":"00000000000000e6","at":1793260005,"kind":"slider","title":"How much?","steps":[1,2]}]==]

samples.ended = [==[{"id":"00000000000000f7","by":"card","how":"answered","msg":"r1.a-1","replaced":["Cache"],"at":1793260006}]==]
samples.refused = [==[{"msg":"r1.a-2","id":"00000000000000a1","why":"check","fields":{"0":"Required","2":"Enter a number"},"at":1793260007},{"why":"unreadable","at":1793260008}]==]

return samples
