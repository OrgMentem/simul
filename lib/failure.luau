--!strict
-- The words a card shows for a turn that failed (omp's `stopReason` "error";
-- a provider's refusal, which omp keeps as a `provider_refusal` entry, is one
-- too): omp's errorMessage, short and readable. Providers write many shapes
-- (seen in omp sessions, 2026-12-10):
--   * plain words: "Connection error.", "Anthropic stream error
--     (overloaded_error): Overloaded", "Refusal (cyber): Cyber safeguards …";
--   * a status and a JSON body: `429 {"type":"error","error":{"type":
--     "rate_limit_error","message":"This request would exceed …"}}`;
--   * a status and an HTML page: `404 <!DOCTYPE html><html …>`;
--   * a stack trace or source over many lines.
-- The body's `message` (else `detail`) stands for a JSON body, the page's
-- title for an HTML page, and every whitespace run becomes one space. The
-- result is cut at LIMIT.failure code points; nil when nothing is left.

local C = require("./contracts")
local Progress = require("./progress")

local Failure = {}

-- Bytes of omp's text read at most: the words that matter come first.
local SCAN = 8192

local ESCAPES: { [string]: string } = { n = " ", r = " ", t = " ", b = "", f = "" }

-- The JSON string that starts right after the quote at `from`, unescaped
-- (a \u escape of a surrogate half becomes "?"). A string that does not end
-- (the text was cut inside it: the feed's cap, SCAN) gives what it has.
local function json_string(text: string, from: number): string
	local out: { string } = {}
	local at = from
	while true do
		local special = string.find(text, '[\\"]', at)
		if special == nil then
			table.insert(out, string.sub(text, at))
			return table.concat(out)
		end
		table.insert(out, string.sub(text, at, special - 1))
		if string.sub(text, special, special) == '"' then
			return table.concat(out)
		end
		local kind = string.sub(text, special + 1, special + 1)
		if kind == "u" then
			local hex = string.sub(text, special + 2, special + 5)
			local code = if string.match(hex, "^%x%x%x%x$") then tonumber(hex, 16) else nil
			if code == nil then
				return table.concat(out)
			end
			table.insert(out, if code >= 0xD800 and code <= 0xDFFF then "?" else utf8.char(code))
			at = special + 6
		else
			table.insert(out, ESCAPES[kind] or kind)
			at = special + 2
		end
	end
end

-- The first non-empty string value of `key` in `text`.
local function json_field(text: string, key: string): string?
	local at = 1
	while true do
		local _, open = string.find(text, '"' .. key .. '"%s*:%s*"', at)
		if open == nil then
			return nil
		end
		local value = json_string(text, open + 1)
		if value ~= nil and string.find(value, "%S") ~= nil then
			return value
		end
		at = open + 1
	end
end

-- `head` (a status such as "429", or words before the body) and the body's
-- words, as one line.
local function joined(head: string, body: string): string
	head = string.match(head, "^%s*(.-)[%s:]*$") or ""
	return if head == "" then body else head .. ": " .. body
end

function Failure.text(raw: any): string?
	if type(raw) ~= "string" then
		return nil
	end
	-- Cut on a character's first byte, so the cut stays valid UTF-8.
	local cut = math.min(#raw, SCAN)
	while cut < #raw and cut > 0 and string.byte(raw, cut + 1) >= 0x80 and string.byte(raw, cut + 1) < 0xC0 do
		cut -= 1
	end
	local text = string.sub(raw, 1, cut)
	local lower = string.lower(text)
	local page = string.find(lower, "<!doctype html", 1, true) or string.find(lower, "<html", 1, true)
	local brace = string.find(text, "{", 1, true)
	if page ~= nil and (brace == nil or page < brace) then
		local title = string.match(text, "<[Tt][Ii][Tt][Ll][Ee][^>]*>(.-)</[Tt][Ii][Tt][Ll][Ee]>")
		title = if title ~= nil and string.find(title, "%S") ~= nil then title else "an HTML error page"
		text = joined(string.sub(text, 1, page - 1), title :: string)
	elseif brace ~= nil then
		local said = json_field(text, "message") or json_field(text, "detail")
		if said ~= nil then
			text = joined(string.sub(text, 1, brace - 1), said)
		end
	end
	local line = Progress.line(text, C.LIMIT.failure)
	return if line ~= "" then line else nil
end

-- A failed turn whose feed has no words (a writer before Simul 0.375.0,
-- which a running omp keeps until it restarts, or a value over the cap)
-- takes the words a transcript read found for the same turn (`read`;
-- Transcript.feed_needs_detail asks for that read). Both name a turn alike:
-- by its entry id, or a refusal, which has no entry of its own message, by
-- "ts:" and the refused message's time. Changes `held` in place; true when
-- it did.
function Failure.adopt(held: any, read: any): boolean
	if held == nil or read == nil or held.stop ~= "error" or held.error ~= nil or read.stop ~= "error" or read.error == nil
		or type(held.turn) ~= "string" or read.turn ~= held.turn then
		return false
	end
	held.error = read.error
	return true
end

return Failure
