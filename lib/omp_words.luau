--!strict
-- omp's own words that Simul matches to decide a state, in one place.
-- omp's extension API (omp 19.5.1) gives no event or `ctx` method for these
-- facts, so Simul still reads omp's words: in its session file (an error
-- text, a tool result) or on its screen (the composer, the queue, the ask
-- card). Each entry says what omp shows, the omp version and the date it was
-- checked ("not dated" when no record gives it), the Simul functions that
-- use it, and the structured source, if one exists.
--
-- A new omp release can change any of them without notice.
-- Two canaries check them against a real omp (dev/notes/omp-canary.md):
-- tools/omp-canary.ts reads USER_INTERRUPT at run time and checks omp's
-- session file, and that omp/simul-feed.ts keeps the same copies;
-- tools/omp-canary-screen/run records omp's screen in a Tern sandbox and
-- runs every other entry, and ASK_CANCELLED, against it.
-- Screen roles, node ids, styles and action names are no words: they stay
-- with their readers (dev/notes/omp-screen-audit.md, A2).
--
-- Pure: no state and no requires.

local OmpWords = {}

local function trim(text: string): string
	return string.match(text, "^%s*(.-)%s*$") or text
end

-- Session file ---------------------------------------------------------------

-- omp's resume notice: when omp resumes a session whose process exited, it
-- writes an empty `aborted` assistant message with this `errorMessage` (a
-- constant in omp), and Tern shows it as the agent's last message and in its
-- chat. It is omp's own words, never the agent's answer: the window's full
-- text skips it and a card never shows it as the agent's text (user,
-- 2026-10-31: an open card "keeps switching between response msg and process
-- error message").
-- Checked: omp version not dated, 2026-10-30.
-- Used by: lib/actions.luau `last_assistant` (Tern's chat), lib/wmodel.luau
-- `derive` (Tern's last message).
-- Structured source: the feed's `turn.last.text` (omp/FEED.md §4.3) never
-- holds it, and `derive` takes that text first within the spell; Tern's chat
-- and last message carry no stop reason. lib/transcript.luau skips the
-- message by its shape (empty and `aborted`), not by these words.
OmpWords.RESUME_NOTICE = "Previous OMP process exited before completing the turn."

-- omp's `errorMessage` on a turn the user stopped (Esc, a stop from the UI;
-- USER_INTERRUPT_LABEL in omp). Other aborts (the resume notice above, a
-- failed streaming edit preview) are omp's own, never your interruption.
-- Checked: omp version not dated, 2026-12-09; tools/omp-canary.ts check 6.
-- Used by: lib/transcript.luau `Transcript.parse` (`TurnFacts.stop`).
-- Structured source: the feed's `turn.last.by_user` (omp/FEED.md §4.3),
-- which omp/simul-feed.ts takes from the same words: omp gives no cause
-- field.
OmpWords.USER_INTERRUPT = "Interrupted by user"

-- omp's `ask` tool result when you cancelled the question. An omp that exits
-- ends the call with "Ask input was cancelled" instead, which is no cancel of
-- yours (its restore asks again); nothing matches that text.
-- Checked: omp 19.5.1, 2026-12-12 (tools/omp-canary-screen/run: the card's Cancel; tools/omp-canary.ts check 9b keeps the TS copy equal).
-- Used by: lib/transcript.luau `Transcript.parse` (an ask's answers `{}`).
-- Structured source: the feed's `turn.answers_cancelled` (omp/FEED.md §4.3),
-- which omp/simul-feed.ts takes from the same words: omp gives no cause
-- field.
OmpWords.ASK_CANCELLED = "Ask tool was cancelled by the user"

-- Composer -------------------------------------------------------------------

-- Whether a text holds omp's `[Image #1…]`, `[Video #1…]` or `[Paste #1…]`
-- marker. In a stored message only these mark an attachment: the chip words
-- below are how the composer draws one.
function OmpWords.has_marker(text: string): boolean
	return string.find(text, "%[Image #[1-9]") ~= nil or string.find(text, "%[Video #[1-9]") ~= nil or string.find(text, "%[Paste #[1-9]") ~= nil
end

-- Whether a composer text holds an attachment: an image, a video or a folded
-- paste, as omp shows it there: its `[Image #1…]`, `[Video #1…]` or
-- `[Paste #1…]` marker, or the chip of its icon presets (`chip.image`,
-- `chip.video`, `chip.paste` in pi-tui's `symbols.json`: 📷 🎬 📄 (older
-- omp: 🖼 🎞), the nerd font's
-- U+F03E U+F008 U+F15C, the ASCII preset's `img`, `vid`, `txt`) and ` #1`. A
-- send through the composer replaces the text and puts back the words only,
-- and omp drops at its submit every attachment whose marker the submitted
-- text lacks (`#compactDraftImages`), so such a draft would lose it.
-- Checked: omp 18.20.3 (`composer-attachments.ts`, `symbols.ts`), 2026-11-16;
-- the chips against omp 19.8.14 (`symbols.json`), 2026-12-25.
-- Used by: window.luau `through_composer` and `real_verbs.ask`,
-- lib/rewound.luau `Rewound.observe`.
-- Structured source: none in omp 19.5.1's extension API
-- (`ctx.ui.getEditorText()` gives the text only).
function OmpWords.has_attachment(text: string): boolean
	if OmpWords.has_marker(text) then
		return true
	end
	for _, chip in { "📷", "🎬", "🖼", "🎞", "📄", "\u{F03E}", "\u{F008}", "\u{F15C}" } do
		local at = string.find(text, chip, 1, true)
		while at ~= nil do
			local rest = string.sub(text, at + #chip)
			-- An emoji may carry its presentation selector (U+FE0F).
			if string.sub(rest, 1, 3) == "\u{FE0F}" then
				rest = string.sub(rest, 4)
			end
			if string.match(rest, "^ #[1-9]") ~= nil then
				return true
			end
			at = string.find(text, chip, at + 1, true)
		end
	end
	return string.find(text, "%f[%w]img #[1-9]") ~= nil
		or string.find(text, "%f[%w]vid #[1-9]") ~= nil
		or string.find(text, "%f[%w]txt #[1-9]") ~= nil
end

-- Queue ----------------------------------------------------------------------

-- Why a text cannot go through omp's submit as it is: one that starts with
-- `->` or `=>` omp queues for after the turn without that mark. Nil for any
-- other text. omp's follow-up key takes such a text as it is.
-- Checked: omp 19.8.14 (`queue-input.ts` `parseQueueShorthand`, on the
-- trimmed text), 2026-12-25.
-- Used by: window.luau `real_verbs.ask` and `real_verbs.steer`.
-- Structured source: none.
function OmpWords.queue_mark(text: string): string?
	if string.match(text, "^%s*[-=]>") == nil then
		return nil
	end
	return "omp reads a leading -> or => as its own queue mark: change the start of the message"
end


-- The title of a queued row (role `omp.queue.item`) in omp's steering group;
-- the other group's is "After yield".
-- Checked: omp 18.16 (`queued-messages.ts`), 2026-11-04.
-- Used by: lib/simul.luau `simul.queue` (`Queued.steer`, which
-- `simul.queue_next` and window.luau `real_verbs.recall` follow).
-- Structured source: none in omp 19.5.1's extension API (no queue listing by
-- mode).
OmpWords.QUEUE_STEERING = "Steering"

-- The white space other than a line break that JavaScript's `\s` takes past
-- ASCII, each as the space omp draws for it.
local WIDE_SPACES: { [string]: string } = {}
for _, range in { { 0xA0, 0xA0 }, { 0x1680, 0x1680 }, { 0x2000, 0x200A }, { 0x2028, 0x2029 }, { 0x202F, 0x202F }, { 0x205F, 0x205F }, { 0x3000, 0x3000 }, { 0xFEFF, 0xFEFF } } do
	for code = range[1], range[2] do
		WIDE_SPACES[utf8.char(code)] = " "
	end
end

-- A message as omp's queue shows it, on one row: a tab and every run of
-- white space as one space, each line break as " ↵ " (blank lines one each),
-- trimmed. omp keeps and gives back the message as it was.
-- Checked: omp 19.8.14 (`ui/dock/queue.tsx`, `atoms/format.ts`), 2026-12-25.
-- Used by: window.luau `real_verbs.recall` (whether omp's newest queued row
-- is the card's message).
-- Structured source: none in omp 19.5.1's extension API.
function OmpWords.queue_text(text: string): string
	local shown = if string.find(text, "[\128-\255]") then (string.gsub :: any)(text, utf8.charpattern, WIDE_SPACES) else text
	shown = string.gsub(shown, "\r\n?", "\n")
	shown = string.gsub(shown, "[ \t\v\f]+", " ")
	shown = string.gsub(shown, " ?\n ?", " ↵ ")
	shown = string.gsub(shown, "  +", " ")
	return (string.match(shown, "^%s*(.-)%s*$") :: string)
end

-- Ask card -------------------------------------------------------------------
-- Checked for all below, unless one says otherwise: omp 19.0.0's card in a
-- Tern 0.9.27 sandbox, 2026-11-19 (tests/samples/cards.luau).
-- Structured source for all below: none in omp 19.5.1's extension API for the
-- card's live state. The form itself comes from the `ask` call (omp/FEED.md
-- §4.10) and the final answers from its result (§4.3 `turn.answers`).

-- The option a note is for, from omp's note heading (role `omp.ask.note`),
-- or from the title of omp 19.7's note editor (role `omp.ask.note.editor`):
-- "Note for <label>"; nil for any other text.
-- Also checked: omp 18.15 (2026-11-02), omp 18.20 (2026-11-13), omp 19.7.0's
-- editor title (2026-12-16, its source).
-- Used by: lib/ask.luau `read_card` (`Read.note_for`, the "note" step), which
-- lib/ask.luau `Ask.converge` matches to the card's option labels.
function OmpWords.note_for(text: string): string?
	return string.match(text, "^Note for (.+)$")
end

-- How omp writes Other's typed answer: a folded field's pill (role
-- `omp.ask.pill`) "Other: <text>", and the answer in its Review.
-- Used by: lib/ask.luau `pill_item` (through `OmpWords.other_typed`),
-- lib/form_answers.luau `answer_text` (the Review row that `read_review`
-- compares with omp's).
OmpWords.OTHER = "Other: "

-- Other's typed answer from a pill's text "Other: <text>" (untrimmed); nil
-- for any other pill.
function OmpWords.other_typed(label: string): string?
	if string.sub(label, 1, #OmpWords.OTHER) ~= OmpWords.OTHER then
		return nil
	end
	return string.sub(label, #OmpWords.OTHER + 1)
end

-- Whether a span of an option row's detail is omp's note mark: a dim span
-- that starts with "✎" ("  ✎ draft · " before a draft note); the note
-- itself follows it. omp 19.7 draws no mark: the detail is the note alone.
-- Also checked: omp 18.15, 2026-11-02; omp 19.6.1 and 19.7.0, 2026-12-16
-- (their source).
-- Used by: lib/ask.luau `option_note` (`Item.note`).
local NOTE_MARK = "✎"
function OmpWords.note_mark(text: string, style: any): boolean
	return style == "dim" and string.sub(trim(text), 1, #NOTE_MARK) == NOTE_MARK
end

-- What is left of a text omp cut with "…" (a folded field's pill: omp cuts
-- one past 20 characters to its start and "…"); nil when it is not cut or
-- nothing is left.
-- Used by: lib/ask.luau `pill_shows` (Other's pill), lib/form_answers.luau
-- `pill_of` (an option's pill; 2026-11-19: "No, every pick stayed" showed as
-- "No, every pick stay…").
function OmpWords.cut_head(shown: string): string?
	local head = string.match(shown, "^(.-)…$")
	return if head ~= nil and head ~= "" then head else nil
end

-- How omp masks a password field's text: one "•" per character, in a folded
-- field's summary and in its Review.
-- Also checked: omp's Review (omp version not dated), 2026-11-11.
-- Used by: lib/ask.luau `fold_shows`, lib/form_answers.luau `answer_text`
-- (the Review row that `read_review` compares with omp's).
function OmpWords.mask(text: string): string
	return string.rep("•", utf8.len(text) or #text)
end

-- One span per card in a swipe deck's pips (role `omp.swipe.pips`); its
-- style tells a decided card (success, error, muted) from one that is not.
-- Checked: omp 19.4.0 in a Tern 0.9.41 sandbox, 2026-12-01
-- (tests/samples/decks.luau).
-- Used by: lib/ask.luau `read_deck` (the card on top and the deck's size).
OmpWords.DECK_PIP = "●"

return OmpWords
