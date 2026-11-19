--!strict
-- Adds omp 19's note to a folded field of a decoded card (tests/samples/
-- cards.luau): after the picked pill `pill`, at the end of its pills row, as
-- omp 19.0.0 draws it (packages/tui chrome: text role omp.ask.fold.note,
-- spans "✎ " dim and the note em, one line). True when the pill was found.
local function add(node: any, pill: string, note: string): boolean
	if type(node) ~= "table" then
		return false
	end
	local p = node.p
	if type(p) == "table" and p.role == "omp.ask.pills" then
		for _, kid in node.c or {} do
			if kid.p ~= nil and kid.p.text == pill and kid.p.on == true then
				table.insert(node.c, {
					id = node.id .. "/note",
					k = "text",
					p = { role = "omp.ask.fold.note", truncate = "end", lines = 1, spans = { { t = "✎ ", s = "dim" }, { t = note, s = "em" } } },
				})
				return true
			end
		end
	end
	for _, kid in (if type(node.c) == "table" then node.c else {}) :: { any } do
		if add(kid, pill, note) then
			return true
		end
	end
	return node.main ~= nil and add(node.main, pill, note)
end

return add
