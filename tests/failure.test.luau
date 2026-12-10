-- Run with: luau tests/failure.test.luau
-- lib/failure.luau: omp's errorMessage shapes as a failed card says them,
-- and the words a transcript read gives a feed's failure.
local C = require("../lib/contracts")
local Failure = require("../lib/failure")

local T = require("./helpers/check")
local check = T.check

local function said(raw: any): string?
	return Failure.text(raw)
end

-- Shapes seen in omp sessions (2026-12-10).
local REFUSAL = "Refusal (cyber): Cyber safeguards flagged this message. If this is legitimate security work, you can apply for the Cyber Verification Program: https://support.claude.com/en/articles/14604842-cyber-verification-program."
check("plain words stay as they are", said(REFUSAL) == REFUSAL, said(REFUSAL))
check("a short error stays", said("Connection error.") == "Connection error.")
local quota = '429 {"type":"error","error":{"type":"rate_limit_error","message":"You\'ve reached your 5-hour usage limit. Your limit resets at 2026-12-03T11:14:10.012Z."},"request_id":"req_1"}'
check("a status and JSON body give the status and the body's message", said(quota) == "429: You've reached your 5-hour usage limit. Your limit resets at 2026-12-03T11:14:10.012Z.", said(quota))
local escaped = '400 {"error":{"message":"Bad \\"model\\" name\\nand caf\\u00e9 \\ud83d\\ude00"}}'
check("JSON escapes are read; a surrogate half becomes ?", said(escaped) == '400: Bad "model" name and café ??', said(escaped))
local detail = '{"detail":"Not authenticated"}'
check("a body with only `detail` gives it", said(detail) == "Not authenticated", said(detail))
local empty = '502 {"message":"","detail":"Bad gateway"}'
check("an empty message gives way to detail", said(empty) == "502: Bad gateway", said(empty))
local html = '404 <!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Page not found · Provider</title></head><body>{"x":1}</body></html>'
check("an HTML page gives its title", said(html) == "404: Page not found · Provider", said(html))
local bare = "503 <html><body><h1>Service Unavailable</h1></body></html>"
check("an HTML page with no title says it is one", said(bare) == "503: an HTML error page", said(bare))
local trace = "TypeError: x is undefined\n    at foo (a.js:1:2)\n\n    at bar (b.js:3:4)"
check("lines and indents become single spaces", said(trace) == "TypeError: x is undefined at foo (a.js:1:2) at bar (b.js:3:4)", said(trace))
local code = "}function bt(e){return e.map(yt)}"
check("braces with no message keep the text", said(code) == code, said(code))
local long = string.rep("é", C.LIMIT.failure + 50)
local cut = said(long)
check("a long reason is cut at LIMIT.failure characters, ending in …", cut ~= nil and utf8.len(cut) == C.LIMIT.failure and string.sub(cut, -3) == "…", if cut then tostring(utf8.len(cut)) else nil)
local huge = string.rep("a", 8191) .. "é" .. "tail"
check("a text past the scan is cut on a character, never into ?", said(huge) ~= nil and string.find(said(huge) :: string, "?", 1, true) == nil)
check("blank words give nil", said("  \n ") == nil)
check("a missing reason gives nil", said(nil) == nil and said(42) == nil)

local clipped = '429 {"type":"error","error":{"message":"You have used the quota for this mo…'
check("a JSON message cut before its end gives what it has", said(clipped) == "429: You have used the quota for this mo…", said(clipped))
-- Failure.adopt: the transcript's words for the feed's failure.
do
	local held = { stop = "error", turn = "ts:1796875403126", turn_at = 1796875409.782 }
	local read = { stop = "error", turn = "ts:1796875403126", turn_at = 1796875409.782, error = "Refusal (cyber): …" }
	check("a refusal takes the read's words by the id both give it", Failure.adopt(held, read) and held.error == "Refusal (cyber): …")
	local same_id = { stop = "error", turn = "e1", turn_at = 100 }
	check("the same turn id takes them too", Failure.adopt(same_id, { stop = "error", turn = "e1", turn_at = 300, error = "Overloaded" }) and same_id.error == "Overloaded")
	local other = { stop = "error", turn = "e2", turn_at = 100 }
	check("another failure keeps none", not Failure.adopt(other, { stop = "error", turn = "e3", turn_at = 110, error = "Old" }) and other.error == nil)
	local close = { stop = "error", turn = "e7", turn_at = 100 }
	check("a failure with its own entry never takes another's words, even a moment apart", not Failure.adopt(close, { stop = "error", turn = "e8", turn_at = 100.3, error = "Other" }) and close.error == nil)
	local later = { stop = "error", turn = "ts:2000", turn_at = 100 }
	check("a refusal never takes another refusal's words, even a moment apart", not Failure.adopt(later, { stop = "error", turn = "ts:1900", turn_at = 100, error = "Earlier" }) and later.error == nil)
	local pending = { stop = "error", turn_at = 100 }
	check("a failure the feed has not named yet takes none", not Failure.adopt(pending, { stop = "error", turn = "ts:1", turn_at = 100, error = "x" }) and pending.error == nil)
	local own = { stop = "error", turn = "e4", turn_at = 100, error = "Mine" }
	check("words the feed gave stay", not Failure.adopt(own, { stop = "error", turn = "e4", turn_at = 100, error = "Read" }) and own.error == "Mine")
	local done = { stop = nil, turn = "e5", turn_at = 100 }
	check("a turn that did not fail takes none", not Failure.adopt(done, { stop = "error", turn = "e5", turn_at = 100, error = "x" }) and done.error == nil)
	check("no read changes nothing", not Failure.adopt({ stop = "error", turn = "e6" }, nil))
end

T.done()
