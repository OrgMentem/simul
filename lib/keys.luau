--!strict
-- The one key table (frozen in wave 0). The dock, the keys sheet and the docs'
-- keys table (docs/reference/keys.md) all come from it.
--
-- Input order in the block: the open sheet, then the focused editor, then the
-- ⌃digit chords (quick replies, a dialog's options) and ⌥⏎, then the current
-- view; a modifier chord nobody owns goes back to Tern. The digit chords use ⌃
-- because Tern binds ⌥1..⌥9 and ⌘1..⌘9 to its tabs.
--
-- `keys` are shown one cap each (Tern's kbd node); `upper` marks a
-- shift+letter key, shown as one capital cap (C9). `act` is the block's action
-- name for a click or a tap (never a name Tern uses for its own events: open,
-- toggle, zoom, undo, action, select, activate, change, focus, edit). `when`
-- says where the dock shows the hint:
--   always · reply (the editor is an agent's reply field, not a new agent's
--   first message nor an answer of your own to a dialog) · card (a card is
--   selected) · open (a card is open) · needs (a needs-you card) · can-send
--   (the selected agent takes a reply: idle or working, not waiting_input,
--   not exited) · can-quick (it takes a quick action's key: can-send and not
--   working) · draft (the draft has text) · guess (the reply field is empty
--   and offers omp's guess, lib/reply.luau `ghost`) · guessing (it holds one
--   of omp's guesses unedited, and omp has more) · choosing (a working agent's send
--   waits for how omp takes it) · choosing-omp (and the agent has omp's
--   composer) · working · parked · outdated (an
--   agent runs an older omp, and the selected one is not undrawn) · undrawn
--   (Tern no longer draws the selected agent) · past (the projects cursor is
--   on a past session's line) · on-closed (the cursor is on the idle lane's
--   line of closed sessions) · menu (the selected card or line has a menu) ·
--   older (the cursor's project card has older
--   sessions) ·
--   dialog (the selected card shows the options of its agent's dialog) ·
--   dialog-go (its button sends: a multi-select question, the review) ·
--   dialog-hidden (the question is hidden in its pane) · dialog-other (omp's
--   field is open for an answer of your own) · dialog-keys (⇥ gives the
--   dialog the keys, lib/ask_keys.luau) · asking (it has them; scope
--   `answer`) · sheet:<kind> · sheet:settings-field (a
--   quick action of the settings sheet is being edited) · sheet:settings-model
--   (the classifier model row's list has the typing) · sheet:settings-row (the
--   cursor is on a setting) · sheet:settings-quick (it is on a quick action)
--   · search (the search editor) · not-search (any other editor)
--   · page (a project's page is open) · page-edit (one of its fields owns the keys)

export type Key = {
	scope: string,
	keys: { string },
	label: string,
	act: string?,
	when: string?,
	upper: boolean?,
	chord: string?,
	newline_keys: { string }?,
	-- An omp action whose chord the form takes from omp's keybindings
	-- (lib/omp_keys.luau): `keys` is omp's default, shown until kv has the file's.
	omp: string?,
}

local KEYS: { Key } = {
	-- Global chords: Tern keybindings and the Hammerspoon hotkey (unchanged from 0.13).
	{ scope = "global", keys = { "⌥", "⌘", "j" }, label = "Next agent that needs you", act = "next-attention" },
	{ scope = "global", keys = { "⌃", "⌥", "⌘", "i" }, label = "Simul at the agent that needs you most", act = "queue-head" },
	{ scope = "global", keys = { "⌃", "⌥", "⌘", "j" }, label = "Agent that needs you most", act = "attention-head" },
	{ scope = "global", keys = { "⌃", "⌥", "⌘", "u" }, label = "Previous agent in the queue", act = "prev-attention" },
	{ scope = "global", keys = { "⌃", "⌥", "⌘", "h" }, label = "Recently focused agent", act = "previous-agent" },
	{ scope = "global", keys = { "⌃", "⌥", "⌘", "s" }, label = "Show Simul", act = "open-roster" },
	{ scope = "global", keys = { "⌃", "⌥", "⌘", "q" }, label = "Quote into reply", act = "quote-selection", chord = "ctrl+cmd+alt+q", when = "always" },
	{ scope = "global", keys = { "⌃", "⌥", "⌘", "1–5" }, label = "Jump to marker 1 to 5" },
	{ scope = "global", keys = { "⌃", "⌥", "⌘", "n" }, label = "Dismiss the focused agent or open card", act = "dismiss-focused" },
	{ scope = "global", keys = { "⌥", "⌘", "J" }, label = "Back to the pane before the jump", act = "back", upper = true },

	-- Both views.
	{ scope = "views", keys = { "1" }, label = "Agents", act = "view-agents", when = "always" },
	{ scope = "views", keys = { "2" }, label = "Arena: Projects", act = "view-projects", when = "always" },
	{ scope = "views", keys = { "3" }, label = "Arena: Kit", act = "view-kit", when = "always" },
	{ scope = "views", keys = { "/" }, label = "Find", act = "search", when = "always" },
	{ scope = "views", keys = { "," }, label = "Settings", act = "sheet-settings", when = "always" },
	{ scope = "views", keys = { "?" }, label = "Keys", act = "sheet-keys", when = "always" },

	-- Shown spheres and Focus (Settings › Projects holds the spheres and the Focus table).
	{ scope = "focus", keys = { "⇥" }, label = "Open spheres", act = "fc-open", when = "focus-open" },
	{ scope = "focus", keys = { "↑", "↓" }, label = "Choose a row", when = "focus-panel" },
	{ scope = "focus", keys = { "←", "→" }, label = "Change shown spheres", when = "focus-panel" },
	{ scope = "focus", keys = { "space" }, label = "Activate and stay", act = "fc-activate", when = "focus-panel" },
	{ scope = "focus", keys = { "⏎" }, label = "Activate and close", act = "fc-activate=close", when = "focus-panel" },
	{ scope = "focus", keys = { "⇥", "esc" }, label = "Close spheres", act = "fc-close", when = "focus-panel" },
	{ scope = "focus", keys = { "f" }, label = "All or follow Focus", act = "focus-toggle-all", when = "focus-toggle" },

	-- Edit spheres, whose board and fields own the input before Projects.
	{ scope = "Edit spheres", keys = { "esc" }, label = "Cancel draft, clear picks, or leave", act = "sph:escape" },
	{ scope = "Edit spheres", keys = { "⏎" }, label = "Apply draft", act = "sph:enter" },
	{ scope = "Edit spheres", keys = { "u" }, label = "Undo", act = "sph:undo" },
	{ scope = "Edit spheres", keys = { "/" }, label = "Find projects", act = "sph:find" },
	{ scope = "Edit spheres", keys = { "?" }, label = "Keys", act = "sph:keys" },

	-- Agents view.
	{ scope = "agents", keys = { "h", "l" }, label = "Lane (also ← →)", when = "always" },
	{ scope = "agents", keys = { "j", "k" }, label = "Card (also ↑ ↓)", when = "always" },
	{ scope = "agents", keys = { ";", "'" }, label = "Previous or next in the crew", act = "crew-step", when = "crew" },
	{ scope = "agents", keys = { "⏎" }, label = "Jump to the agent", act = "jump", when = "jump" },
	{ scope = "agents", keys = { "⏎" }, label = "Show or hide the closed sessions", act = "rc-fold", when = "on-closed" },
	{ scope = "agents", keys = { "n" }, label = "New agent", act = "sheet-new", when = "always" },

	-- Projects view. A line opens its card in place; the plus adds a new agent's
	-- line, whose send starts the agent; a past session's line resumes it.
	{ scope = "projects", keys = { "j", "k" }, label = "Line (also ↑ ↓)", when = "always" },
	{ scope = "projects", keys = { "⏎" }, label = "Jump to the agent", act = "jump", when = "jump" },
	{ scope = "projects", keys = { "⏎" }, label = "Resume the session", act = "resume", when = "past" },
	{ scope = "projects", keys = { "⏎" }, label = "Open the line's project or git block", act = "stop-go", when = "stop" },
	{ scope = "projects", keys = { "n" }, label = "New agent in this project", act = "new-here", when = "always" },
	{ scope = "projects", keys = { "o" }, label = "Explore the past sessions of this project", act = "older", when = "older" },
	{ scope = "projects", keys = { "e" }, label = "Edit spheres", act = "sph:open", when = "always" },

	-- A project's page (lib/v_page.luau) takes the view's place; `n`, `?` and `,`
	-- keep their meaning there and the header has their buttons.
	{ scope = "page", keys = { "esc" }, label = "Back to the projects", act = "page-close", when = "page" },
	{ scope = "page", keys = { "e" }, label = "Edit project appearance", act = "page-title", when = "page" },
	{ scope = "page", keys = { "⏎" }, label = "Save the name or image path", act = "page-field-done", when = "page-edit" },
	{ scope = "page", keys = { "esc" }, label = "Close the appearance menu", act = "page-edit-close", when = "page-edit" },

	-- The open card, in either view.
	{ scope = "cards", keys = { "⌥", "↑", "↓" }, label = "Scroll card (⌃y/e line · ⌃u/d six lines · ⌃b/f page)", when = "open" },
	{ scope = "cards", keys = { "⇧", "⌥", "↑", "↓" }, label = "Your turn before or after (esc goes back)", when = "open" },
	{ scope = "cards", keys = { "⇥" }, label = "Reply", act = "reply", when = "can-send" },
	{ scope = "cards", keys = { "⌃", "1–4" }, label = "Send a quick action", when = "can-quick" },
	{ scope = "cards", keys = { "x" }, label = "Close the agent (a working one asks first)", act = "sheet-close", when = "card" },
	{ scope = "cards", keys = { "m" }, label = "Menu (↑ ↓ or a letter, then ⏎)", act = "card-menu", when = "menu" },
	{ scope = "cards", keys = { "u" }, label = "Undo the close", act = "close-undo", when = "held" },
	{ scope = "cards", keys = { "d" }, label = "Dismiss", act = "dismiss", when = "needs" },
	{ scope = "cards", keys = { "s" }, label = "Snooze", act = "snooze", when = "snoozable" },
	{ scope = "cards", keys = { "S" }, label = "Wake: back to needs you", act = "wake", when = "snoozed", upper = true },
	{ scope = "cards", keys = { "b" }, label = "Bring back", act = "unpark", when = "parked" },
	{ scope = "cards", keys = { "J" }, label = "Next tier of the idle lane", act = "tier-next", when = "idle-lane", upper = true },
	{ scope = "cards", keys = { "K" }, label = "This tier's first card, or the tier before", act = "tier-prev", when = "idle-lane", upper = true },
	{ scope = "cards", keys = { "i" }, label = "Interrupt (stops the turn)", act = "interrupt", when = "working" },
	{ scope = "cards", keys = { "g" }, label = "Its folder in the git block", act = "git-agent", when = "card" },
	{ scope = "cards", keys = { "w" }, label = "Rewind to the turn in view", act = "rwp-open", when = "rewindable" },
	{ scope = "cards", keys = { "r" }, label = "Restart it on the newest omp", act = "restart", when = "restartable" },
	{ scope = "cards", keys = { "r" }, label = "Restart older omp", act = "sheet-restart", when = "outdated" },
	{ scope = "cards", keys = { "r" }, label = "Restart it (Tern stopped drawing it)", act = "restart", when = "undrawn" },
	{ scope = "cards", keys = { "esc" }, label = "Close the card", act = "close-card", when = "open" },
	-- A dialog read from the agent's pane: the card answers it (lib/ask.luau).
	{ scope = "cards", keys = { "⌃", "1–8" }, label = "Answer with that option", when = "dialog" },
	{ scope = "cards", keys = { "⌥", "⏎" }, label = "Send the answers", act = "answer-go", when = "dialog-go" },
	{ scope = "cards", keys = { "⌥", "⏎" }, label = "Show the question", act = "answer-go", when = "dialog-hidden" },
	{ scope = "cards", keys = { "⏎" }, label = "Show the question", act = "answer-go", when = "folded" },
	{ scope = "cards", keys = { "⇥" }, label = "Your own answer", act = "answer-other", when = "dialog-other" },
	{ scope = "cards", keys = { "⇥" }, label = "Your note", act = "answer-other", when = "dialog-note" },
	{ scope = "cards", keys = { "⇥" }, label = "Answer with the keys", act = "dialog-focus", when = "dialog-keys" },
	-- The dialog's keys (lib/ask_keys.luau), as omp's own dialog takes them.
	{ scope = "answer", keys = { "j", "k" }, label = "Option (also ↑ ↓)", when = "asking-cursor" },
	{ scope = "answer", keys = { "h", "l" }, label = "Previous or next question (also ← → ⇧⇥ ⇥)", when = "asking-tabs" },
	{ scope = "answer", keys = { "space" }, label = "Pick or check the option", act = "dialog-pick", when = "asking-cursor" },
	{ scope = "answer", keys = { "space" }, label = "Press the button", act = "dialog-pick", when = "asking-button" },
	{ scope = "answer", keys = { "n" }, label = "A note on the option", act = "dialog-note", when = "asking-cursor" },
	-- omp's swipe deck (lib/ask.luau `read_deck`), as omp's own deck takes it.
	{ scope = "answer", keys = { "←", "↑", "→" }, label = "No, skip or yes on the deck's card", when = "deck-card" },
	{ scope = "answer", keys = { "⌫" }, label = "Undo the last card", when = "deck" },
	{ scope = "answer", keys = { "⇧", "⌫" }, label = "Start the deck over", when = "deck" },
	{ scope = "answer", keys = { "⏎" }, newline_keys = { "⌘", "⏎" }, label = "Send the answer", act = "dialog-send", when = "asking-send" },
	{ scope = "answer", keys = { "esc" }, label = "Leave the options", act = "dialog-leave", when = "asking" },

	-- LLM editors: keys resolve from the Return key setting and pane size.
	{ scope = "editor", keys = { "⏎" }, newline_keys = { "⌘", "⏎" }, label = "Send", act = "send", when = "draft" },
	{ scope = "editor", keys = { "⇥" }, label = "omp's guess back in the field", when = "guess" },
	{ scope = "editor", keys = { "⇥" }, label = "omp's next guess (⇧⇥ the one before)", when = "guessing" },
	{ scope = "editor", keys = { "⇧", "⏎" }, newline_keys = { "⏎" }, label = "New line", when = "not-search" },
	{ scope = "editor", keys = { "⌃", "1–4" }, label = "Send a quick action; the draft stays", when = "reply" },
	-- A working agent's send asks how omp takes it (lib/contracts.luau Mode):
	-- omp's words, in the dock's sentence case (tests/case.test.luau).
	{ scope = "editor", keys = { "⌃", "1" }, label = "Steer (also ⏎ when it sends)", when = "choosing-omp" },
	{ scope = "editor", keys = { "⌃", "2" }, label = "After the turn", when = "choosing-omp" },
	{ scope = "editor", keys = { "⌃", "3" }, label = "Interrupt and send", when = "choosing" },
	{ scope = "editor", keys = { "esc" }, label = "Close the choice; the text stays", act = "unchoose", when = "choosing" },
	{ scope = "editor", keys = { "esc" }, label = "Cancel the edit and restore your text", act = "resend-cancel", when = "resend" },
	{ scope = "editor", keys = { "esc" }, label = "Leave the editor; the draft stays", act = "leave-editor", when = "field-leave" },
	{ scope = "editor", keys = { "esc" }, label = "Close the field, back to the options", act = "answer-back", when = "field-back" },
	{ scope = "editor", keys = { "⏎" }, label = "Keep the text in Find", act = "search-keep", when = "search" },
	{ scope = "editor", keys = { "esc" }, label = "Clear and close Find", act = "search-clear", when = "search" },

	-- Sheets.
	{ scope = "settings sheet", keys = { "↑", "↓" }, label = "Select row (also j/k)", when = "sheet:settings" },
	{ scope = "settings sheet", keys = { "1" }, label = "Alerts", act = "settings-page-1", when = "sheet:settings-pages" },
	{ scope = "settings sheet", keys = { "2" }, label = "Replies", act = "settings-page-2", when = "sheet:settings-pages" },
	{ scope = "settings sheet", keys = { "3" }, label = "Display", act = "settings-page-3", when = "sheet:settings-pages" },
	{ scope = "settings sheet", keys = { "4" }, label = "Projects", act = "settings-page-4", when = "sheet:settings-pages" },
	{ scope = "settings sheet", keys = { "⇥" }, label = "Next tab (⇧⇥ previous)", act = "settings-page", when = "sheet:settings-pages" },
	{ scope = "settings sheet", keys = { "←", "→" }, label = "Change choice or toggle classifier (also h/l)", when = "sheet:settings-choice" },
	{ scope = "settings sheet", keys = { "⌫" }, label = "Restore default", act = "settings-reset", when = "sheet:settings-row" },
	{ scope = "settings sheet", keys = { "⌥", "↑↓" }, label = "Move selected quick action", when = "sheet:settings-quick" },
	{ scope = "settings sheet", keys = { "⏎" }, label = "Change setting (also space)", act = "sheet-change", when = "sheet:settings" },
	{ scope = "settings sheet", keys = { "esc" }, label = "Close (also ,)", act = "sheet-cancel", when = "sheet:settings" },
	{ scope = "settings sheet", keys = { "⇥" }, label = "Switch quick action fields", when = "sheet:settings-field" },
	{ scope = "settings sheet", keys = { "↑", "↓" }, label = "Choose classifier role or model", when = "sheet:settings-model" },
	{ scope = "keys sheet", keys = { "esc" }, label = "Close (also ?)", act = "sheet-cancel", when = "sheet:keys" },
	{ scope = "confirm sheets", keys = { "⇥", "←", "→" }, label = "Cancel or confirm (starts on confirm)", when = "sheet:confirm" },
	{ scope = "confirm sheets", keys = { "⏎" }, label = "Do the chosen button", act = "sheet-confirm", when = "sheet:confirm" },
	{ scope = "confirm sheets", keys = { "esc" }, label = "Cancel", act = "sheet-cancel", when = "sheet:confirm" },
	{ scope = "new agent sheet", keys = { "↑", "↓", "←", "→" }, label = "Choose", when = "sheet:new-list" },
	{ scope = "new agent sheet", keys = { "⏎" }, label = "Next", act = "new-next", when = "sheet:new1" },
	{ scope = "new agent sheet", keys = { "⌃", "⌥", "n" }, label = "New project", act = "new-project", when = "sheet:new-list" },
	{ scope = "new agent sheet", keys = { "⌃", "⌥", "t" }, label = "Temp, no project", act = "new-temp", when = "sheet:new-list" },
	{ scope = "new agent sheet", keys = { "⏎" }, newline_keys = { "⌘", "⏎" }, label = "Open the new agent", act = "sheet-confirm", when = "sheet:new2" },
	{ scope = "new agent sheet", keys = { "⇧", "⏎" }, newline_keys = { "⏎" }, label = "New line", when = "sheet:new2" },
	{ scope = "new agent sheet", keys = { "⌫" }, label = "Back", act = "new-back", when = "sheet:new2-empty" },
	{ scope = "new agent sheet", keys = { "⌃", "p" }, label = "Next model role", act = "new-option=model", when = "sheet:new2", omp = "model_next" },
	{ scope = "new agent sheet", keys = { "⌃", "P" }, label = "Previous model role", act = "new-model-prev", when = "sheet:new2", upper = true, omp = "model_prev" },
	{ scope = "new agent sheet", keys = { "⇧", "⇥" }, label = "Thinking", act = "new-option=thinking", when = "sheet:new2", omp = "thinking" },
	{ scope = "new agent sheet", keys = { "⌃", "⌥", "w" }, label = "Worktree", act = "new-option=worktree", when = "sheet:new-worktree" },
	{ scope = "new agent sheet", keys = { "⌃", "⌥", "g" }, label = "git init", act = "new-option=git", when = "sheet:new-made" },
	{ scope = "new agent sheet", keys = { "⌃", "⌥", "k" }, label = "Use bundle", act = "new-bundles", when = "sheet:new-kit" },
	{ scope = "new agent sheet", keys = { "↑", "↓" }, label = "Choose bundle", when = "sheet:new-kit-list" },
	{ scope = "new agent sheet", keys = { "space" }, label = "Use or stop using it (also ⏎)", when = "sheet:new-kit-list" },
	{ scope = "new agent sheet", keys = { "esc" }, label = "Back to the message", when = "sheet:new-kit-list" },
	{ scope = "new agent sheet", keys = { "esc" }, label = "Back to the projects", act = "new-name-off", when = "sheet:new-naming" },
	{ scope = "new agent sheet", keys = { "esc" }, label = "Cancel", act = "sheet-cancel", when = "sheet:new-close" },
	{ scope = "session explorer", keys = { "j", "k" }, label = "Session (also ↑ ↓)", when = "sheet:sessions" },
	{ scope = "session explorer", keys = { "⏎" }, label = "Resume it", act = "sheet-change", when = "sheet:sessions" },
	{ scope = "session explorer", keys = { "esc" }, label = "Close", act = "sheet-cancel", when = "sheet:sessions" },
	{ scope = "rewind page", keys = { "j", "k" }, label = "Move the pick (also ↑ ↓)", when = "sheet:rewind" },
	{ scope = "rewind page", keys = { "⏎" }, label = "Rewind here", act = "rwp-go", when = "sheet:rewind" },
	{ scope = "rewind page", keys = { "p" }, label = "Every step", act = "rwp-mode", when = "sheet:rewind-card" },
	{ scope = "rewind page", keys = { "p" }, label = "Prompts, or every step", act = "rwp-mode", when = "sheet:rewind-page" },
	{ scope = "rewind page", keys = { "esc" }, label = "Cancel", act = "rwp-cancel", when = "sheet:rewind" },
}

for _, row in require("./kit_keys").rows do table.insert(KEYS, row) end

return KEYS
