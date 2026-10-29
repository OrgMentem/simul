-- Synthetic omp session lines: a to-do list with a blocked task (omp's
-- `blocked` status, with its `blocker` text) and a final message.
return [==[
{"type":"message","id":"b001","timestamp":"2026-10-29T15:00:00.000Z","message":{"role":"user","content":[{"type":"text","text":"Deploy the staging build."}],"attribution":"user"}}
{"type":"message","id":"b002","timestamp":"2026-10-29T15:00:10.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c1","name":"todo","arguments":{"ops":[{"op":"block","task":"Push to staging"}]}}],"stopReason":"toolUse"}}
{"type":"message","id":"b003","timestamp":"2026-10-29T15:00:11.000Z","message":{"role":"toolResult","toolCallId":"c1","toolName":"todo","content":[{"type":"text","text":"Overall: 1/3 done, 2 open, 1 blocked."}],"details":{"op":"block","phases":[{"name":"Deploy","tasks":[{"content":"Build the image","status":"completed"},{"content":"Push to staging","status":"blocked","blocker":"Waiting for the registry login to be renewed"},{"content":"Smoke test","status":"pending"}]}],"storage":"session"},"isError":false}}
{"type":"message","id":"b004","timestamp":"2026-10-29T15:00:20.000Z","message":{"role":"assistant","content":[{"type":"text","text":"I could not push the image to staging."}],"stopReason":"stop"}}
]==]
