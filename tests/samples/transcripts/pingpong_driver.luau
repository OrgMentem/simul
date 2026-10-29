-- Synthetic omp session lines of the DRIVER agent (pane 41, title "PLAN: ledger-app
-- planner") of a ping-pong pair; the worker is pingpong_worker.luau (pane 42).
-- The driver sends prompts with `tern run 42 '[PLAN session] ...'` in bash tool
-- calls and gets replies as prompts that start with "[BUILD session]".
--   09:00:00 the user starts the planner.
--   Three rounds: the planner hands work to the worker (09:00:20, 09:02:40,
--   09:04:10) and ends its turn; the worker's reply opens its next turn
--   (09:02:02, 09:03:31, 09:05:01). In round 3 the planner's turn ends three
--   seconds before the worker's prompt arrives.
--   09:05:40 the planner's turn ends WITHOUT a handoff (it asks the user a question).
--   09:20:00 the user answers; the planner hands work to the worker again (09:20:30)
--   while the worker hands work back to it (pingpong_worker.luau, 09:20:35): both
--   turns end with no prompt arriving, a crossed stop.
return [==[
{"type":"message","id":"d001","timestamp":"2026-10-29T09:00:00.000Z","message":{"role":"user","content":[{"type":"text","text":"Plan the invoice export with the build agent."}],"attribution":"user"}}
{"type":"message","id":"d002","timestamp":"2026-10-29T09:00:20.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c1","name":"bash","arguments":{"command":"tern run 42 '[PLAN session] Build the CSV writer for the invoice export. Reply with tern run 41 when done.'"}}],"stopReason":"toolUse"}}
{"type":"message","id":"d003","timestamp":"2026-10-29T09:00:21.000Z","message":{"role":"toolResult","toolCallId":"c1","toolName":"bash","content":[{"type":"text","text":"sent"}],"isError":false}}
{"type":"message","id":"d004","timestamp":"2026-10-29T09:00:25.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Handed the CSV writer to the build agent."}],"stopReason":"stop"}}
{"type":"message","id":"d005","timestamp":"2026-10-29T09:02:02.000Z","message":{"role":"user","content":[{"type":"text","text":"[BUILD session] CSV writer is in src/export/csv.ts and its tests pass."}],"attribution":"user"}}
{"type":"message","id":"d006","timestamp":"2026-10-29T09:02:40.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c2","name":"bash","arguments":{"command":"tern run 42 '[PLAN session] Add a header row and a currency column.'"}}],"stopReason":"toolUse"}}
{"type":"message","id":"d007","timestamp":"2026-10-29T09:02:41.000Z","message":{"role":"toolResult","toolCallId":"c2","toolName":"bash","content":[{"type":"text","text":"sent"}],"isError":false}}
{"type":"message","id":"d008","timestamp":"2026-10-29T09:02:44.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Asked the build agent for the header row."}],"stopReason":"stop"}}
{"type":"message","id":"d009","timestamp":"2026-10-29T09:03:31.000Z","message":{"role":"user","content":[{"type":"text","text":"[BUILD session] Header row and currency column are done."}],"attribution":"user"}}
{"type":"message","id":"d010","timestamp":"2026-10-29T09:04:10.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c3","name":"bash","arguments":{"command":"tern run 42 '[PLAN session] Add the totals line at the end.'"}}],"stopReason":"toolUse"}}
{"type":"message","id":"d011","timestamp":"2026-10-29T09:04:11.000Z","message":{"role":"toolResult","toolCallId":"c3","toolName":"bash","content":[{"type":"text","text":"sent"}],"isError":false}}
{"type":"message","id":"d012","timestamp":"2026-10-29T09:04:14.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Asked the build agent for the totals line."}],"stopReason":"stop"}}
{"type":"message","id":"d013","timestamp":"2026-10-29T09:05:01.000Z","message":{"role":"user","content":[{"type":"text","text":"[BUILD session] Totals line is done and the export test passes."}],"attribution":"user"}}
{"type":"message","id":"d014","timestamp":"2026-10-29T09:05:20.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c4","name":"read","arguments":{"path":"src/export/csv.ts"}}],"stopReason":"toolUse"}}
{"type":"message","id":"d015","timestamp":"2026-10-29T09:05:21.000Z","message":{"role":"toolResult","toolCallId":"c4","toolName":"read","content":[{"type":"text","text":"1\texport function writeCsv(rows) {"}],"isError":false}}
{"type":"message","id":"d016","timestamp":"2026-10-29T09:05:40.000Z","message":{"role":"assistant","content":[{"type":"text","text":"The invoice export is ready for your review. Do you want me to open a pull request?"}],"stopReason":"stop"}}
{"type":"message","id":"d017","timestamp":"2026-10-29T09:20:00.000Z","message":{"role":"user","content":[{"type":"text","text":"Open the pull request after one more check with the build agent."}],"attribution":"user"}}
{"type":"message","id":"d018","timestamp":"2026-10-29T09:20:30.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c5","name":"bash","arguments":{"command":"tern run 42 '[PLAN session] Run the full test suite once more.'"}}],"stopReason":"toolUse"}}
{"type":"message","id":"d019","timestamp":"2026-10-29T09:20:31.000Z","message":{"role":"toolResult","toolCallId":"c5","toolName":"bash","content":[{"type":"text","text":"sent"}],"isError":false}}
{"type":"message","id":"d020","timestamp":"2026-10-29T09:20:45.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Asked the build agent to run the full suite."}],"stopReason":"stop"}}
]==]
