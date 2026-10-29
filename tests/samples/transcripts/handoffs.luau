-- Synthetic omp session lines of a driver agent that hands work to other
-- agents with `tern run <pane>` and `tern send <pane>` in bash tool calls.
-- First turn: two handoffs (one command holds two). Second turn (new prompt at
-- 12:10:00): a command that only looks like one ("intern run 5"), then a real
-- handoff through the Tern CLI's full path.
return [==[
{"type":"message","id":"h001","timestamp":"2026-10-29T12:00:00.000Z","message":{"role":"user","content":[{"type":"text","text":"Ask the review agent and the build agent for their status."}],"attribution":"user"}}
{"type":"message","id":"h002","timestamp":"2026-10-29T12:00:10.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c1","name":"bash","arguments":{"command":"git status --short"}}],"stopReason":"toolUse"}}
{"type":"message","id":"h003","timestamp":"2026-10-29T12:00:11.000Z","message":{"role":"toolResult","toolCallId":"c1","toolName":"bash","content":[{"type":"text","text":""}],"isError":false}}
{"type":"message","id":"h004","timestamp":"2026-10-29T12:00:20.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c2","name":"bash","arguments":{"command":"tern run 42 '[LEDGER session] Report your status in one line.'"}}],"stopReason":"toolUse"}}
{"type":"message","id":"h005","timestamp":"2026-10-29T12:00:21.000Z","message":{"role":"toolResult","toolCallId":"c2","toolName":"bash","content":[{"type":"text","text":"ok"}],"isError":false}}
{"type":"message","id":"h006","timestamp":"2026-10-29T12:00:30.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c3","name":"bash","arguments":{"command":"tern send 43 \"status please\" && tern run 44 '[LEDGER session] and yours'"}}],"stopReason":"toolUse"}}
{"type":"message","id":"h007","timestamp":"2026-10-29T12:00:31.000Z","message":{"role":"toolResult","toolCallId":"c3","toolName":"bash","content":[{"type":"text","text":"ok"}],"isError":false}}
{"type":"message","id":"h008","timestamp":"2026-10-29T12:00:40.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Asked both agents."}],"stopReason":"stop"}}
{"type":"message","id":"h009","timestamp":"2026-10-29T12:10:00.000Z","message":{"role":"user","content":[{"type":"text","text":"[BUILD session] All green on my side."}],"attribution":"user"}}
{"type":"message","id":"h010","timestamp":"2026-10-29T12:10:10.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c4","name":"bash","arguments":{"command":"echo intern run 5"}}],"stopReason":"toolUse"}}
{"type":"message","id":"h011","timestamp":"2026-10-29T12:10:11.000Z","message":{"role":"toolResult","toolCallId":"c4","toolName":"bash","content":[{"type":"text","text":"intern run 5"}],"isError":false}}
{"type":"message","id":"h012","timestamp":"2026-10-29T12:10:20.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c5","name":"bash","arguments":{"command":"/Applications/Tern.app/Contents/MacOS/tern run 45 '[LEDGER session] ship it'"}}],"stopReason":"toolUse"}}
{"type":"message","id":"h013","timestamp":"2026-10-29T12:10:21.000Z","message":{"role":"toolResult","toolCallId":"c5","toolName":"bash","content":[{"type":"text","text":"ok"}],"isError":false}}
{"type":"message","id":"h014","timestamp":"2026-10-29T12:10:30.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Handed the release to the build agent."}],"stopReason":"stop"}}
]==]
