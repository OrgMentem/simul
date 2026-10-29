-- Synthetic omp session lines: the same question as ask_open.luau, answered
-- (the tool result arrives), then the agent finishes.
return [==[
{"type":"message","id":"r001","timestamp":"2026-10-29T13:10:00.000Z","message":{"role":"user","content":[{"type":"text","text":"Pick a database for the export cache."}],"attribution":"user"}}
{"type":"message","id":"r002","timestamp":"2026-10-29T13:10:10.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"ask2","name":"ask","arguments":{"questions":[{"id":"db","question":"Which database should the export cache use?","options":[{"label":"SQLite"},{"label":"Postgres"}]}]}}],"stopReason":"toolUse"}}
{"type":"message","id":"r003","timestamp":"2026-10-29T13:11:00.000Z","message":{"role":"toolResult","toolCallId":"ask2","toolName":"ask","content":[{"type":"text","text":"User selected: SQLite"}],"details":{"results":[{"id":"db","selectedOptions":["SQLite"]}]},"isError":false}}
{"type":"message","id":"r004","timestamp":"2026-10-29T13:11:10.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Using SQLite for the export cache."}],"stopReason":"stop"}}
]==]
