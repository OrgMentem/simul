-- Synthetic omp session lines: three turns that end in "stop", in a tool call
-- followed by an abort, and a prompt in between. The last assistant message has
-- stopReason "aborted" and no text.
return [==[
{"type":"message","id":"t001","timestamp":"2026-10-29T14:00:00.000Z","message":{"role":"user","content":[{"type":"text","text":"Run the nightly checks."}],"attribution":"user"}}
{"type":"message","id":"t002","timestamp":"2026-10-29T14:00:30.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c1","name":"bash","arguments":{"command":"make check"}}],"stopReason":"toolUse"}}
{"type":"message","id":"t003","timestamp":"2026-10-29T14:00:50.000Z","message":{"role":"toolResult","toolCallId":"c1","toolName":"bash","content":[{"type":"text","text":"all checks passed"}],"isError":false}}
{"type":"message","id":"t004","timestamp":"2026-10-29T14:01:00.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Checks passed."}],"stopReason":"stop"}}
{"type":"message","id":"t005","timestamp":"2026-10-29T14:05:00.000Z","message":{"role":"user","content":[{"type":"text","text":"Run them again."}],"attribution":"user"}}
{"type":"message","id":"t006","timestamp":"2026-10-29T14:05:20.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c2","name":"bash","arguments":{"command":"make check"}}],"stopReason":"toolUse"}}
{"type":"message","id":"t007","timestamp":"2026-10-29T14:06:00.000Z","message":{"role":"assistant","content":[],"stopReason":"aborted"}}
]==]
