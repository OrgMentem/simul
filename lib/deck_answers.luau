--!strict
-- The card's answers to a recorded deck (a form of yes/no cards): the verdicts
-- so far, in order. They stay here until Submit, which sends the whole deck at
-- once; omp's own deck in the pane does not move with them.
--
-- `q` is the question of omp's record. Pure: the caller gives `json`
-- (`tern.json`) for JSON's null and the lists that may be empty.

local DeckAnswers = {}

-- `names`: every card's name, in the deck's order. `to[i]`: the verdict on card
-- i, so `#to` cards are decided and the next one is on top.
export type State = { id: string, names: { string }, to: { boolean | "skip" } }

function DeckAnswers.new(q: any): State
	local names: { string } = {}
	for _, card in q.cards do
		table.insert(names, card.name)
	end
	return { id = q.id, names = names, to = {} }
end

-- The verdict on the card on top; false when none is left.
function DeckAnswers.decide(state: State, verdict: "yes" | "no" | "skip"): boolean
	if #state.to >= #state.names then
		return false
	end
	local to: boolean | "skip" = if verdict == "skip" then "skip" else verdict == "yes"
	table.insert(state.to, to)
	return true
end

-- Takes the last verdict back; false when there is none.
function DeckAnswers.undo(state: State): boolean
	return table.remove(state.to) ~= nil
end

function DeckAnswers.restart(state: State)
	table.clear(state.to)
end

-- The whole answer. `set` marks each decided card: a skip (null) then wins over
-- a verdict in the pane, and a card not reached yet leaves the pane's as it is.
function DeckAnswers.answer(state: State, json: any): any
	local cards: { any } = {}
	for i, name in state.names do
		local to = state.to[i]
		table.insert(cards, { name = name, to = if type(to) == "boolean" then to else json.null, set = if to ~= nil then true else nil })
	end
	return { fields = json.array({}), cards = json.array(cards) }
end

-- The verdicts as the block saves them for a reload.
function DeckAnswers.dump(state: State): any
	return { id = state.id, names = table.clone(state.names), to = table.clone(state.to) }
end

-- The store of `q` with the verdicts `dump` saved; nil when they are not this
-- deck's.
function DeckAnswers.restore(saved: any, q: any): State?
	local state = DeckAnswers.new(q)
	if type(saved) ~= "table" or saved.id ~= state.id or type(saved.names) ~= "table" or type(saved.to) ~= "table"
		or #saved.names ~= #state.names or #saved.to > #state.names then
		return nil
	end
	for i, name in state.names do
		if saved.names[i] ~= name then
			return nil
		end
	end
	for _, to in ipairs(saved.to) do
		if type(to) ~= "boolean" and to ~= "skip" then
			return nil
		end
		table.insert(state.to, to)
	end
	return state
end

return DeckAnswers
