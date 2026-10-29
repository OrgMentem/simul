-- Synthetic omp session lines with damage: a line cut off mid-object, text that
-- is not JSON, JSON that is not an entry, an entry whose `message` is not a
-- table, and a to-do result whose details are not a list of phases. The
-- good lines are a prompt, a read, and a final message.
return [==[
{"type":"message","id":"m1","timestamp":"2026-10-29T11:00:00.000Z","message":{"role":"user","content":"Check the sort order of the ledger report.","attribution":"user"}}
{"type":"message","id":"m2","timestamp":"2026-10-29T11:00:05.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"k1","name":"grep","arguments":{"pattern":"sortBy","path":"src"}}],"stopReason":"toolUse"
this line is not JSON at all
[1,2,3]
"just a string"
{"type":"message","id":"m3","timestamp":"2026-10-29T11:00:06.000Z","message":"oops"}
{"type":"message","id":"m4","timestamp":"2026-10-29T11:00:07.000Z","message":{"role":"toolResult","toolCallId":"k2","toolName":"todo","content":[],"details":{"op":"init","phases":"not a list"}}}
{"type":"message","id":"m5","timestamp":"2026-10-29T11:00:08.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"k3","name":"read","arguments":{"path":"src/report/sort.ts"}}],"stopReason":"toolUse"}}
{"type":"message","id":"m6","timestamp":"2026-10-29T11:00:20.000Z","message":{"role":"assistant","content":[{"type":"text","text":"The report sorts by posting date. Nothing to change."}],"stopReason":"stop"}}
]==]
