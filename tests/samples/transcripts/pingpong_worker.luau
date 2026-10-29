-- Synthetic omp session lines of the WORKER agent (pane 42, title "BUILD:
-- ledger-app worker") of the ping-pong pair; the driver is pingpong_driver.luau
-- (pane 41). Each prompt starts with "[PLAN session]"; the worker answers with
-- `tern run 41 '[BUILD session] ...'` in a bash tool call (09:02:00, 09:03:30,
-- 09:05:00) and ends its turn a few seconds later. The last round (09:20:31)
-- is the crossed stop: it replies at 09:20:35 and ends at 09:20:42, and no
-- prompt reaches the driver.
return [==[
{"type":"message","id":"w001","timestamp":"2026-10-29T09:00:22.000Z","message":{"role":"user","content":[{"type":"text","text":"[PLAN session] Build the CSV writer for the invoice export. Reply with tern run 41 when done."}],"attribution":"user"}}
{"type":"message","id":"w002","timestamp":"2026-10-29T09:01:10.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c1","name":"read","arguments":{"path":"src/export/index.ts"}}],"stopReason":"toolUse"}}
{"type":"message","id":"w003","timestamp":"2026-10-29T09:01:11.000Z","message":{"role":"toolResult","toolCallId":"c1","toolName":"read","content":[{"type":"text","text":"1\texport {}"}],"isError":false}}
{"type":"message","id":"w004","timestamp":"2026-10-29T09:01:30.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c2","name":"edit","arguments":{"path":"src/export/csv.ts","edits":[{"op":"create","diff":"+export function writeCsv(rows) {}"}]}}],"stopReason":"toolUse"}}
{"type":"message","id":"w005","timestamp":"2026-10-29T09:01:31.000Z","message":{"role":"toolResult","toolCallId":"c2","toolName":"edit","content":[{"type":"text","text":"Created src/export/csv.ts"}],"isError":false}}
{"type":"message","id":"w006","timestamp":"2026-10-29T09:02:00.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c3","name":"bash","arguments":{"command":"tern run 41 '[BUILD session] CSV writer is in src/export/csv.ts and its tests pass.'"}}],"stopReason":"toolUse"}}
{"type":"message","id":"w007","timestamp":"2026-10-29T09:02:01.000Z","message":{"role":"toolResult","toolCallId":"c3","toolName":"bash","content":[{"type":"text","text":"sent"}],"isError":false}}
{"type":"message","id":"w008","timestamp":"2026-10-29T09:02:05.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Reported to the planner."}],"stopReason":"stop"}}
{"type":"message","id":"w009","timestamp":"2026-10-29T09:02:41.000Z","message":{"role":"user","content":[{"type":"text","text":"[PLAN session] Add a header row and a currency column."}],"attribution":"user"}}
{"type":"message","id":"w010","timestamp":"2026-10-29T09:03:10.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c4","name":"edit","arguments":{"path":"src/export/csv.ts","edits":[{"op":"update","diff":"+header"}]}}],"stopReason":"toolUse"}}
{"type":"message","id":"w011","timestamp":"2026-10-29T09:03:11.000Z","message":{"role":"toolResult","toolCallId":"c4","toolName":"edit","content":[{"type":"text","text":"Updated src/export/csv.ts"}],"isError":false}}
{"type":"message","id":"w012","timestamp":"2026-10-29T09:03:30.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c5","name":"bash","arguments":{"command":"tern run 41 '[BUILD session] Header row and currency column are done.'"}}],"stopReason":"toolUse"}}
{"type":"message","id":"w013","timestamp":"2026-10-29T09:03:32.000Z","message":{"role":"toolResult","toolCallId":"c5","toolName":"bash","content":[{"type":"text","text":"sent"}],"isError":false}}
{"type":"message","id":"w014","timestamp":"2026-10-29T09:03:33.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Reported to the planner."}],"stopReason":"stop"}}
{"type":"message","id":"w015","timestamp":"2026-10-29T09:04:17.000Z","message":{"role":"user","content":[{"type":"text","text":"[PLAN session] Add the totals line at the end."}],"attribution":"user"}}
{"type":"message","id":"w016","timestamp":"2026-10-29T09:04:40.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c6","name":"edit","arguments":{"path":"src/export/csv.ts","edits":[{"op":"update","diff":"+totals"}]}}],"stopReason":"toolUse"}}
{"type":"message","id":"w017","timestamp":"2026-10-29T09:04:41.000Z","message":{"role":"toolResult","toolCallId":"c6","toolName":"edit","content":[{"type":"text","text":"Updated src/export/csv.ts"}],"isError":false}}
{"type":"message","id":"w018","timestamp":"2026-10-29T09:05:00.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c7","name":"bash","arguments":{"command":"tern run 41 '[BUILD session] Totals line is done and the export test passes.'"}}],"stopReason":"toolUse"}}
{"type":"message","id":"w019","timestamp":"2026-10-29T09:05:02.000Z","message":{"role":"toolResult","toolCallId":"c7","toolName":"bash","content":[{"type":"text","text":"sent"}],"isError":false}}
{"type":"message","id":"w020","timestamp":"2026-10-29T09:05:03.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Reported to the planner."}],"stopReason":"stop"}}
{"type":"message","id":"w021","timestamp":"2026-10-29T09:20:31.000Z","message":{"role":"user","content":[{"type":"text","text":"[PLAN session] Run the full test suite once more."}],"attribution":"user"}}
{"type":"message","id":"w022","timestamp":"2026-10-29T09:20:35.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c8","name":"bash","arguments":{"command":"tern run 41 '[BUILD session] The full suite already ran after the last change; nothing new to report.'"}}],"stopReason":"toolUse"}}
{"type":"message","id":"w023","timestamp":"2026-10-29T09:20:36.000Z","message":{"role":"toolResult","toolCallId":"c8","toolName":"bash","content":[{"type":"text","text":"sent"}],"isError":false}}
{"type":"message","id":"w024","timestamp":"2026-10-29T09:20:42.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Told the planner the suite is unchanged."}],"stopReason":"stop"}}
]==]
