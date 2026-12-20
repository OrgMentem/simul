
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
Quote.register({ runtime = { os = "macos" },
  command = function(c) table.insert(commands, c) end,
  route = { link = function(fn) handlers.link = fn end },
  on = function(name, fn) if name == "annotation" then handlers.annotation = fn end end,
}, function(): any return agents end, function(): number? return 7 end)
check("the quote command registers once", #commands == 1 and commands[1].id == Quote.ACT)
check("the quote command uses the selection icon", commands[1].icon == "selection")
local events = {}
local cx = { session = { event = function(_session, _root, ev) table.insert(events, ev) end, selection = function() return nil end } } :: any
handlers.annotation({ pane = 11, id = "simul-wait", act = "click" }, cx)
check("a click sends quote-open, not a quote", #events == 1 and events[1].act == "quote-open" and events[1].value == "11")
T.done()
