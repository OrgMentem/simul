--!nonstrict
-- Supplies roster facts to the editor without making the editor load Simul.
local C = require("./contracts")
local Editor = require("./spheres_editor")
local Inventory = require("./inventory_host")
local Model = require("./model")
local canon = require("./probe").canon
local U = require("./ui")
local V = require("./v_spheres_edit")
local require = require("./once")(function(path: string): any return (require(path)) end)
local Source = {}
local project_facts = setmetatable({}, { __mode = "k" })

Source.home = Editor.home
function Source.view(ctx)
	return Editor.view(ctx)
end
function Source.projects(ctx, reg, home, text)
	local projects, evidence, status = Inventory.read(tern, ctx, reg, home, text)
	local list, repos = ctx.list, ctx.repo_projects
	if not list then return projects, evidence, status end
	local old = project_facts[ctx.ui]
	if old and old.list == list and old.repos == repos and old.reg == reg and old.input == projects and not old.unread then
		return old.projects, evidence, status
	end
	local colors, move_names = {}, {}
	-- A checkout that is not read yet names no root: look again at the next draw.
	local fs = require("./mount_fs").of(tern)
	local misses = fs.misses
	local Move, Page
	if next(reg.placements) ~= nil then
		Move, Page = require("./v_move"), require("./v_page")
	end
	-- Checks opens a Simul project by its roster name, not the inventory
	-- card's basename. Index only the same folders Checks accepts.
	for _, p in Model.projects(list, ctx.now, repos) do
		if p.cwd then colors[p.cwd] = p.color end
		if not Move then continue end
		for _, folder in Page.folders(ctx, p) do
			local root = Move.project_root(reg, p, folder)
			if root then
				local key = canon(root)
				if not move_names[key] or p.name < move_names[key] then move_names[key] = p.name end
			end
		end
	end
	local out = {}
	for i, p in projects do
		local color = colors[p.project.cwd]
		if color then
			local row = table.clone(p)
			row.project = table.clone(p.project)
			row.project.color = color
			out[i] = row
		else out[i] = p end
	end
	project_facts[ctx.ui] = { list = list, repos = repos, reg = reg, input = projects, projects = out, move_names = move_names,
		unread = fs.misses ~= misses }
	return out, evidence, status
end

function Source.rescan(ui) Inventory.invalidate(ui, true) end

function Source.label(ctx, name)
	return C.project_label(ctx.settings, name)
end

function Source.tile(ctx, name, label)
	return U.tile(name, ctx.logos, label, ctx.settings)
end

-- The logos the projects use now: at most the six the project page offers.
function Source.logos(ctx)
	local out = {}
	for i, file in require("./project_mark").files(ctx) do
		if i > 6 then break end
		out[i] = { path = file.path, blob = file.blob, label = Source.label(ctx, file.project) }
	end
	return out
end

function Source.color(ctx, project)
	return U.tile_color(project.name, ctx.settings, project.color)
end

function Source.move_control(st, card)
	local Move = require("./v_move")
	local primary = card.inventory.primary or card.primary
	local root = Move.root(st.snap.reg, card.root or card.path, primary)
	-- A non-Git folder below a hand placement can have its own inventory
	-- card. The bulb belongs on the card for the actual folder to move.
	if root == nil or not table.find(card.inventory.folders, canon(root)) then return nil end
	local offer = Move.eligible(st.snap.reg, root)
	local cached = project_facts[st.ui]
	local names = cached and cached.move_names
	local name = names and offer and (names[canon(root)] or names[offer.from])
	if not name then return nil end
	return U.ibutton("folder-move", "lightbulb", "Its folder can move to " .. Move.short(offer.to, st.home),
		"page-move-at=" .. #name .. ":" .. name .. offer.from, "sph-bulb ar-mv-bulb")
end

function Source.toggle(ctx, st)
	local status = ctx.ui.spheres_status
	if not st and status then
		return U.button("edit-spheres", status, "sph:open", { class = "ar-vm-lorder sph-toggle", title = status })
	end
	return V.toggle(st, if st then st.reason else V.mode.reason(Editor.view(ctx)))
end

return Source
