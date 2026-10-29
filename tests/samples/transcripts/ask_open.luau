-- Synthetic omp session lines: the agent called the `ask` tool and the question
-- is still open (no tool result yet).
return [==[
{"type":"message","id":"q001","timestamp":"2026-10-29T13:00:00.000Z","message":{"role":"user","content":[{"type":"text","text":"Pick a database for the export cache."}],"attribution":"user"}}
{"type":"message","id":"q002","timestamp":"2026-10-29T13:00:10.000Z","message":{"role":"assistant","content":[{"type":"text","text":"I need one decision."},{"type":"toolCall","id":"ask1","name":"ask","arguments":{"questions":[{"id":"db","question":"Which database should the export cache use?","options":[{"label":"SQLite"},{"label":"Postgres","description":"shared server"},{"label":"In memory"}],"recommended":0}]}}],"stopReason":"toolUse"}}
]==]
