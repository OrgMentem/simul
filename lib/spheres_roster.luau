--!nonstrict
-- Supplies roster facts to the editor without making the editor load Simul.
local C = require("./contracts")
local Editor = require("./spheres_editor")
local Model = require("./model")
local U = require("./ui")
local V = require("./v_spheres_edit")
local Source = {}
local project_facts = setmetatable({}, { __mode = "k" })

Source.home = Editor.home
function Source.view(ctx)
	return Editor.view(ctx)
end
function Source.projects(ctx)
	local list = ctx.raw_list or ctx.list
	local repos = ctx.raw_repo_projects or ctx.repo_projects
	local primary = ctx.settings.primary
	local old = project_facts[ctx.ui]
	if old and old.list == list and old.repos == repos and old.primary == primary then return old.projects end
	local projects = {}
	if list then
		local Page = require("./v_page")
		local raw = table.clone(ctx)
		raw.list = list
		for _, p in Model.projects(list, ctx.now, if repos then Model.named_repos(list, repos) else nil) do
			table.insert(projects, {
				project = { name = p.name, cwd = p.cwd, color = p.color, repo = p.repo },
				primary = Page.primary(raw, p), folders = Page.folders(raw, p), worktrees = p.agents,
			})
		end
	end
	project_facts[ctx.ui] = { list = list, repos = repos, primary = primary, projects = projects }
	return projects
end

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
	local root = card.primary or Move.root(st.snap.reg, card.root or card.path)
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
