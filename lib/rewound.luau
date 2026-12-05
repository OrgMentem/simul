--!strict
-- The prompt omp gives back to its composer when it rewinds (window side).
-- omp 19.4's Edit & resend (the pen on a user message), Rewind to here… and
-- /branch move the session to a new session file that ends before that
-- message, and put the message in omp's composer (probed 2026-12-05 in a
-- Tern 0.9.43 sandbox with a real omp 19.4.4: a plugin's `action` event
-- `edit-turn` on that pen does the same as a click). The card's reply field
-- shows that text too (lib/reply.luau `Reply.sync`), so a rewind in the pane
-- or from the card leaves the prompt ready in both fields.
--
-- A rewind is told by a change of the pane's omp session (`omp_session`)
-- followed, within ARM_S, by text in omp's composer; or by the card's own
-- Edit & resend (`Rewound.arm`, with the text omp is about to put there).
-- The text stays linked while omp's composer still holds it, word for
-- word: a send from the pane, an edit there or a cleared field ends it, and
-- the card's untouched copy goes with it. A send from the card takes the
-- text out of omp's composer (window.luau `ask`, `through_composer`).
--
-- One table per window half; a reload starts empty, so a rewind seen only
-- by the half before it is not mirrored.

local simul = require("./simul")

local Rewound = {}

-- How long after a session change, or the card's Edit & resend, a text in
-- omp's composer counts as the prompt the rewind gave back. omp fills its
-- composer within a second of the session change (the probe: 1.5 s after
-- the click it was there); the window reads the composer every 3 s.
Rewound.ARM_S = 10

type Pane = {
	session: string?,
	-- Epoch s a rewind began, while its text has not shown in omp's composer.
	armed: number?,
	-- The prompt the rewind gave back, while omp's composer holds it (or,
	-- while `armed` from the card, the text omp is about to put there).
	text: string?,
}

local panes: { [number]: Pane } = {}

local function blank(text: string): boolean
	return string.find(text, "%S") == nil
end

-- One look at a pane: its omp session now (nil: unknown this poll) and the
-- text of omp's composer when it was read this poll (nil: not read).
-- Returns the prompt the card's field should mirror, or nil.
function Rewound.observe(pane: number, session: string?, composer: string?, now: number): string?
	local p = panes[pane]
	if p == nil then
		-- First sight (a new pane, a reload): no rewind to tell.
		panes[pane] = { session = session }
		return nil
	end
	if session ~= nil and p.session ~= nil and session ~= p.session then
		-- The card's own Edit & resend armed it first, with its text.
		if p.armed == nil then
			p.armed, p.text = now, nil
		end
	end
	if session ~= nil then
		p.session = session
	end
	if p.armed ~= nil then
		if composer ~= nil and not blank(composer) then
			-- omp's words win over the card's copy of the prompt. An
			-- attachment's marker cannot travel: the card leaves that one to
			-- the pane (simul.attached).
			p.armed = nil
			p.text = if simul.attached(composer) then nil else composer
		elseif now - p.armed > Rewound.ARM_S then
			p.armed, p.text = nil, nil
		end
		return p.text
	end
	if p.text ~= nil and composer ~= nil and composer ~= p.text then
		p.text = nil
	end
	return p.text
end

-- The card's Edit & resend went to omp: `text` is the message omp is about
-- to put in its composer, which the card's field shows at once.
function Rewound.arm(pane: number, text: string?, now: number)
	local kept = if text ~= nil and not blank(text) and not simul.attached(text) then text else nil
	local p = panes[pane]
	if p == nil then
		panes[pane] = { session = nil, armed = now, text = kept }
	else
		p.armed, p.text = now, kept
	end
end

-- The prompt linked to omp's composer (or about to be), or nil.
function Rewound.held(pane: number): string?
	local p = panes[pane]
	return if p ~= nil then p.text else nil
end

-- A send from the card: the rewind ends, whether its prompt went or the
-- user sent something else before omp's composer showed it.
function Rewound.forget(pane: number)
	local p = panes[pane]
	if p ~= nil then
		p.armed, p.text = nil, nil
	end
end

-- Drops the panes no longer listed.
function Rewound.keep(live: { [number]: boolean })
	for pane in panes do
		if not live[pane] then
			panes[pane] = nil
		end
	end
end

-- Whether a user message's text (`full`, omp's own) is the prompt the card
-- shows (`shown`): the same words, whitespace aside, or `shown` cut with a
-- closing "…" (the feed's prompt is cut at LIMIT.prompt) and `full` starts
-- with what is left of it.
function Rewound.matches(full: string, shown: string): boolean
	local function words(text: string): string
		return (string.match((string.gsub(text, "%s+", " ")), "^ ?(.-) ?$") :: string)
	end
	local a, b = words(full), words(shown)
	if a == b then
		return true
	end
	local head = string.match(b, "^(.-) ?…$")
	return head ~= nil and head ~= "" and string.sub(a, 1, #head) == head
end

-- omp's Edit & resend for its newest user message, from a read of the
-- pane's transcript region (`top`: its top-level rows, `root = "main"`,
-- depth 1) and `read`, which reads one row's nodes. omp 19.4 draws a user
-- message as a `card` with the role `omp.user`: a row of tools (copy, Edit &
-- resend with `actions.click = "edit-turn"`, its time), then an `md` whose
-- text is the message (probed 2026-12-05, omp 19.4.4: ids
-- `main/3/tools/edit`). Returns the pen's id and the message's text, or nil
-- and why: the newest message is not `shown`, or the omp has no pen.
function Rewound.target(top: any, read: (id: string) -> any, shown: string): (string?, string?, string?)
	local main = if type(top) == "table" then top.main else nil
	if type(main) ~= "table" or type(main.c) ~= "table" then
		return nil, nil, "its pane cannot be read"
	end
	local row: any = nil
	for i = #main.c, 1, -1 do
		local node = main.c[i]
		if type(node) == "table" and type(node.id) == "string" and type(node.p) == "table" and node.p.role == "omp.user" then
			row = node
			break
		end
	end
	if row == nil then
		return nil, nil, "its pane shows no message of yours"
	end
	local tree = read(row.id)
	local card = if type(tree) == "table" then tree.main else nil
	local text: string? = nil
	local pen: string? = nil
	local stack: { any } = { card }
	local visited = 0
	while #stack > 0 and visited < 200 do
		local node = table.remove(stack)
		visited += 1
		if type(node) == "table" then
			local p = node.p
			if type(p) == "table" then
				if node.k == "md" and text == nil and type(p.text) == "string" then
					text = p.text
				elseif type(p.actions) == "table" and p.actions.click == "edit-turn" and type(node.id) == "string" then
					pen = node.id
				end
			end
			if type(node.c) == "table" then
				for j = #node.c, 1, -1 do
					table.insert(stack, node.c[j])
				end
			end
		end
	end
	if text == nil or not Rewound.matches(text, shown) then
		return nil, nil, "that is no longer its newest message"
	end
	if pen == nil then
		return nil, nil, "its omp has no Edit & resend: update omp"
	end
	return pen, text, nil
end

return Rewound
