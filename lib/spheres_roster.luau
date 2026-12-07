--!nonstrict
-- Supplies roster facts to the editor without making the editor load Simul.
local C = require("./contracts")
local Editor = require("./spheres_editor")
local Inventory = require("./inventory_host")
local Model = require("./model")
local U = require("./ui")
local V = require("./v_spheres_edit")
local Source = {}
local project_facts = setmetatable({}, { __mode = "k" })

Source.home = Editor.home
function Source.view(ctx)
	return Editor.view(ctx)
end
function Source.projects(ctx, reg, home, text)
	local projects, evidence, status = Inventory.read(tern, ctx, reg, home, text)
	local list = ctx.raw_list or ctx.list
	if not list then return projects, evidence, status end
	local old = project_facts[ctx.ui]
	if old and old.list == list and old.input == projects then return old.projects, evidence, status end
	-- Roster colour is a display preference. Do not add a path, checkout,
	-- session, or worktree merely because Simul has a roster record for it.
	local colors = {}
	for _, p in Model.projects(list, ctx.now) do if p.cwd then colors[p.cwd] = p.color end end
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
	project_facts[ctx.ui] = { list = list, input = projects, projects = out }
	return out, evidence, status
end

function Source.rescan(ui) Inventory.invalidate(ui, true) end

function Source.label(ctx, name)
	return C.project_label(ctx.settings, name)
end

function Source.tile(ctx, name, label)
	return U.tile(name, ctx.logos, label, ctx.settings)
end

function Source.color(ctx, project)
	return U.tile_color(project.name, ctx.settings, project.color)
end

function Source.move_control(st, card)
	local Move = require("./v_move")
	local root = Move.root(st.snap.reg, card.root or card.path)
	local offer = Move.eligible(st.snap.reg, root)
	if not offer then return nil end
	local name = card.project.name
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
