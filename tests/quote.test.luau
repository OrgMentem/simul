
--!nonstrict
-- Run with: luau tests/quote.test.luau
local Quote = require("../lib/quote")
local Notes = require("../lib/notes")
local T = require("./helpers/check")
local check = T.check
check("quote adds > per line and a closing blank line", Quote.markdown("one\ntwo") == "> one\n> two\n\n")
check("a blank selection gives no quoted text", Quote.markdown("") == nil and Quote.markdown(" \t\r\n") == nil)
local handlers, commands = {}, {}
Notes.clicked = function(ev) return ev.act == "click" and ev.id == "simul-wait" and ev.pane == 11 end
local agents = { { pane = 11, program = "omp" } }
local timers = {}
local api = { runtime = { os = "macos" },
  command = function(c) table.insert(commands, c) end,
  route = { link = function(fn) handlers.link = fn end },
  on = function(name, fn) if name == "annotation" then handlers.annotation = fn end end,
  timer = function(ms, fn) table.insert(timers, { ms = ms, fn = fn }) end,
  json = { encode = function(value) return value.pane .. ":" .. value.text end },
}
local open = Quote.register(api, function(): any return agents end, function(): number? return 7 end)
check("the quote command registers once", #commands == 1 and commands[1].id == Quote.ACT)
check("the quote command uses the selection icon", commands[1].icon == "selection")
local events, toasts, up = {}, {}, true
local cx = {
  session = {
    event = function(_session, _root, ev) table.insert(events, ev) end,
    selection = function() return nil end,
    surface = function() return if up then {} else nil end,
  },
  toast = function(_cx, _level, text) table.insert(toasts, text) end,
} :: any
handlers.annotation({ pane = 11, id = "simul-wait", act = "click" }, cx)
check("a click sends quote-open, not a quote", #events == 1 and events[1].act == "quote-open" and events[1].value == "11")

local reads, shown, picking = 0, 0, true
local chat = { session = {
  event = function() end,
  selection = function() reads += 1; return { pane = 11, text = "chosen", source = { chat = true } } end,
  surface = function() return {} end,
} } :: any
local reviewing = {}
Quote.register({ runtime = { os = "macos" },
  command = function(c) table.insert(reviewing, c) end,
  route = { link = function() end },
  on = function() end,
  json = api.json,
}, function(): any return agents end, function(): number? shown += 1; return 7 end, function() return picking end)
reviewing[1].run(chat)
check("a review's picked lines win over a chat selection", reads == 0 and shown == 0)
picking = false
reviewing[1].run(chat)
check("without picked lines the chat selection is quoted", reads == 1 and shown == 1)
commands[1].run(chat)
check("without a review source the command reads the selection", reads == 2)

-- A roster that Simul has just opened: the quote waits until it has drawn.
local function fire(): number
  local timer = table.remove(timers, 1)
  timer.fn(cx)
  return timer.ms
end
events = {}
open(cx, 11, "now")
check("a roster that is up gets the quote at once", #events == 1 and #timers == 0 and events[1].value == "11:> now\n\n")
events, up = {}, false
open(cx, 11, "later")
fire()
check("a roster that has not drawn gets nothing yet", #events == 0 and #timers == 1)
up = true
fire()
check("then it gets the quote, once", #events == 1 and events[1].act == "quote-insert" and events[1].value == "11:> later\n\n" and #timers == 0)
events, up = {}, false
open(cx, 11, "never")
local waited = 0
while #timers > 0 do waited += fire() end
check("the wait ends after 10 s and says so", waited == 10000 and #events == 0 and #toasts == 1)
open(cx, 11, "old")
open(cx, 11, "new")
up = true
while #timers > 0 do fire() end
check("only the newest quote arrives", #events == 1 and events[1].value == "11:> new\n\n")

-- The roster's half: a quote waits for the list that holds its agent.
local inserted, replies, notices, renders, clock, stayed, held, covered = {}, {}, {}, 0, 100, false, false, false
local roster: any = {}
Quote.wire({
  rosters = { [7] = roster },
  insert = function(_, agent, text, stay)
    if held then return false end
    table.insert(inserted, agent.pane .. ":" .. text)
    stayed = stay
    return true
  end,
  reply = function(_, pane) table.insert(replies, pane) end,
  card = function() return not covered end,
  notice = function(_, text) table.insert(notices, text) end,
  show = function() renders += 1 end,
  now = function() return clock end,
})
local function listed(state: string)
  return { agents = { { pane = 11, state = state, title = "ALPHA: first task" } } }
end
Quote.take(roster, 11, "first")
Quote.take(roster, 11, "second")
Quote.consume()
check("a quote waits for the list", #inserted == 0 and #notices == 0)
roster.list = listed("idle")
clock += Quote.STALE_S
Quote.consume()
Quote.consume()
check("the newest one happens, once", #inserted == 1 and inserted[1] == "11:second" and renders == 1 and not stayed)
Quote.take(roster, 11, nil)
check("a quote-open only opens the field", #replies == 1 and replies[1] == 11 and #inserted == 1)
roster.list = nil
Quote.take(roster, 11, "late")
clock += Quote.STALE_S + 1
Quote.consume()
roster.list = listed("idle")
Quote.consume()
check("a quote goes stale and says what it did before", #inserted == 1 and #notices == 1 and notices[1] == "Select text in an omp chat first")
roster.list = listed("waiting_input")
Quote.take(roster, 11, "asked")
roster.list = listed("exited")
Quote.take(roster, 11, "gone")
check("an agent that cannot take a reply is named for what it is",
  #inserted == 1 and notices[2] == "Answer its question first" and notices[3] == "This agent cannot take a reply now")

-- You did something else while a quote waited.
roster.list, roster.input_rev = nil, 1
Quote.take(roster, 11, "meanwhile")
roster.input_rev, roster.list = 2, listed("idle")
Quote.consume()
check("a quote that waited through your input goes into the draft and leaves you there",
  inserted[2] == "11:meanwhile" and stayed == true and notices[4] == "Quoted into ALPHA’s reply")
roster.list = nil
Quote.take(roster, 11, nil)
roster.input_rev, roster.list = 3, listed("idle")
Quote.consume()
check("a field that waited through your input does not open", #replies == 1 and #notices == 4)
held = true
Quote.take(roster, 11, "held")
check("a reply that waits to be sent takes no quote and says so",
  #inserted == 2 and notices[5] == "Not quoted: the text in this reply is waiting to be sent")
held, covered = false, true
Quote.take(roster, 11, "behind a sheet")
Quote.take(roster, 11, nil)
check("a quote under a sheet goes into the draft and says so; no field opens",
  inserted[3] == "11:behind a sheet" and stayed == true and notices[6] == "Quoted into ALPHA’s reply" and #replies == 1)
T.done()
