--!strict
-- A fake of `tern.ui` for view tests. Builders return the TSP wire shape
-- `{ k = kind, p = props, c = children }` (`el` puts its tag in `p.tag`), and
-- the finders below search the tree. Install it with
-- `require("../lib/ui").use(Fake.ui)` before a view renders.

local Fake = {}

export type Node = { k: string, p: { [string]: any }, c: { Node }? }

local function make(kind: string, props: { [string]: any }?, children: { any }?): Node
	return { k = kind, p = props or {}, c = children }
end

Fake.ui = {
	el = function(tag: string, props: { [string]: any }?, children: { any }?): Node
		local p = table.clone(props or {})
		p.tag = tag
		return make("el", p, children)
	end,
	node = function(kind: string, props: { [string]: any }?, children: { any }?): Node
		return make(kind, props, children)
	end,
	md = function(text: string, opts: { [string]: any }?): Node
		local props = table.clone(opts or {})
		props.text = text
		return make("md", props)
	end,
}

-- Calls `fn(node, parents)` for every node, depth first.
function Fake.walk(root: any, fn: (Node, { Node }) -> ())
	local function go(node: any, parents: { Node })
		if type(node) ~= "table" or type(node.k) ~= "string" then
			return
		end
		fn(node, parents)
		local below = table.clone(parents)
		table.insert(below, node)
		for _, child in node.c or {} do
			go(child, below)
		end
	end
	go(root, {})
end

-- The id Tern gives `target`'s events: the region (`root` is the region's
-- node, as `Sheets.render` returns the layer), then each node below it by its
-- key, or by its 0-based place among its parent's children when it has none
-- (Tern 0.9.27: an unkeyed wrapper put `0` into a settings switch's change
-- id, `layer.scrim.….row-1.r.0.sw`, 2026-11-18). Nil when `target` is not in
-- the tree.
function Fake.event_id(root: Node, target: Node, region: string): string?
	local found: string? = nil
	local function go(node: Node, path: { string })
		if found ~= nil then
			return
		end
		if node == target then
			found = table.concat(path, ".")
			return
		end
		local place = 0
		for _, child in node.c or {} do
			if type(child) == "table" and type(child.k) == "string" then
				local below = table.clone(path)
				table.insert(below, if child.p.key ~= nil then tostring(child.p.key) else tostring(place))
				go(child, below)
			end
			place += 1
		end
	end
	go(root, { region })
	return found
end

function Fake.all(root: any, pred: (Node) -> boolean): { Node }
	local out = {}
	Fake.walk(root, function(node)
		if pred(node) then
			table.insert(out, node)
		end
	end)
	return out
end

function Fake.find(root: any, pred: (Node) -> boolean): Node?
	return Fake.all(root, pred)[1]
end

-- Whether a node's class list holds `class` as a whole word.
function Fake.has_class(node: Node, class: string): boolean
	local list = node.p.class
	if type(list) ~= "string" then
		return false
	end
	for word in string.gmatch(list, "%S+") do
		if word == class then
			return true
		end
	end
	return false
end

function Fake.by_class(root: any, class: string): { Node }
	return Fake.all(root, function(node)
		return Fake.has_class(node, class)
	end)
end

function Fake.by_key(root: any, key: string): Node?
	return Fake.find(root, function(node)
		return node.p.key == key
	end)
end

-- The node at a dotted key path such as "main.app.body.lanes.a.needs.body.a101"
-- (the same form `cx:frame` reveal takes; the first segment is the root's key).
function Fake.path(root: any, dotted: string): Node?
	local node: any = root
	local first = true
	for segment in string.gmatch(dotted, "[^%.]+") do
		if first then
			first = false
			if node.p.key ~= segment then
				return nil
			end
		else
			local found = nil
			for _, child in node.c or {} do
				if type(child) == "table" and child.p and child.p.key == segment then
					found = child
					break
				end
			end
			if found == nil then
				return nil
			end
			node = found
		end
	end
	return node
end

-- Every text the node and its children show, in order, joined by spaces.
function Fake.text(root: any): string
	local parts = {}
	Fake.walk(root, function(node)
		local p = node.p
		if type(p.text) == "string" and p.text ~= "" and node.k ~= "md" then
			table.insert(parts, p.text)
		elseif node.k == "md" and type(p.text) == "string" then
			table.insert(parts, p.text)
		end
	end)
	return table.concat(parts, " ")
end

-- The click act of a node, if any.
function Fake.act(node: Node): string?
	local actions = node.p.actions
	return if type(actions) == "table" then actions.click else nil
end

-- Tern refuses a whole view when one node has two children with the same
-- key ("<path>: duplicate child key \"cache\""); the first such place in the
-- tree, in that form, or nil.
function Fake.duplicate_key(root: any): string?
	local function go(node: any, path: string): string?
		if type(node) ~= "table" or type(node.c) ~= "table" then
			return nil
		end
		local seen: { [string]: boolean } = {}
		for _, child in node.c do
			local key = if type(child) == "table" and type(child.p) == "table" then child.p.key else nil
			if type(key) == "string" then
				if seen[key] then
					return path .. ": duplicate child key \"" .. key .. "\""
				end
				seen[key] = true
			end
		end
		for i, child in node.c do
			local key = if type(child) == "table" and type(child.p) == "table" then child.p.key else nil
			local found = go(child, path .. "." .. (if type(key) == "string" then key else tostring(i - 1)))
			if found ~= nil then
				return found
			end
		end
		return nil
	end
	local key = if type(root) == "table" and type(root.p) == "table" then root.p.key else nil
	return go(root, if type(key) == "string" then key else "")
end

return Fake
