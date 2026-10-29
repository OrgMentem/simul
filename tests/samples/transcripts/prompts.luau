-- Synthetic omp session lines for the "[NAME session]" prompt prefix: a prefixed
-- prompt, two messages omp or another agent injected (`synthetic`, and
-- `attribution = "agent"`), a plain prompt, and a prompt with leading spaces
-- and a text block.
return [==[
{"type":"message","id":"p001","timestamp":"2026-10-29T12:30:00.000Z","message":{"role":"user","content":"[PILOT session] please rebase the branch","attribution":"user"}}
{"type":"message","id":"p002","timestamp":"2026-10-29T12:30:10.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Rebased."}],"stopReason":"stop"}}
{"type":"message","id":"p003","timestamp":"2026-10-29T12:31:00.000Z","message":{"role":"user","content":"[CONTINUE session] auto-continue","synthetic":true}}
{"type":"message","id":"p004","timestamp":"2026-10-29T12:31:05.000Z","message":{"role":"user","content":[{"type":"text","text":"[SCOUT session] task result"}],"attribution":"agent"}}
{"type":"message","id":"p005","timestamp":"2026-10-29T12:32:00.000Z","message":{"role":"user","content":"No prefix here, just do it.","attribution":"user"}}
{"type":"message","id":"p006","timestamp":"2026-10-29T12:33:00.000Z","message":{"role":"user","content":[{"type":"text","text":"  [OPS session] leading spaces"}],"attribution":"user"}}
]==]
