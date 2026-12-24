--!strict
-- Settings › Projects › Kit: the host's Kit folder. Setting up a Kit folder
-- or linking this host to a copied one is host setup, done once, so it lives
-- here and not in Kit's display popup (which holds what Kit shows). The rows
-- read the folder from the spheres file (`editors.simul.kit_folder`); the
-- forms themselves are Kit's (kit_write.luau): `settings-kit=setup|existing`
-- opens Kit and queues the form there (roster.luau, kit_arena.luau).
-- The Spheres block has no Settings, so its Kit popup keeps these rows.

local C = require("./contracts")
local U = require("./ui")
local Spheres = require("./spheres")
local SpheresEditor = require("./spheres_editor")
local require = require("./once")(function(path: string): any return (require(path)) end)

local K = {}

-- The configured Kit folder as an absolute path, or nil when none is set.
function K.folder(ctx: C.ViewCtx): string?
	local view = SpheresEditor.view(ctx)
	if not view.exists then return nil end
	-- While `based_on` links resolve the editor has no tree yet; the file's
	-- own text still names its Kit folder.
	local tree = view.reg.tree or (if view.text ~= nil then Spheres.read(view.text, SpheresEditor.home()).tree else nil)
	local raw = if tree ~= nil then Spheres.editor_value(tree, "kit_folder") else nil
	return if type(raw) == "string" then Spheres.norm(raw, SpheresEditor.home()) else nil
end

function K.settings_page(ctx: C.ViewCtx): { any }
	local folder = K.folder(ctx)
	local info = require("./info").mark(ctx.ui, "kit-folder", "About the Kit folder", {
		"Kit reads the bundles that are on this host already. You do not need a Kit folder.",
		"A Kit folder holds the bundles that you move to Kit, in one folder that Git can track.",
		"Use existing links this host to a Kit folder copied from another host.",
	}, { align = "start" })
	local buttons: { any } = {}
	if folder ~= nil then
		table.insert(buttons, U.button("open", "Open", "settings-kit=open", { title = "Open the Kit folder" }))
	else
		table.insert(buttons, U.button("setup", "Set up…", "settings-kit=setup", { class = "is-primary", title = "Set up Kit folder" }))
	end
	table.insert(buttons, U.button("existing", "Use existing…", "settings-kit=existing", { title = "Use existing Kit folder" }))
	return {
		U.el("div", { key = "row-kit-folder", class = "ar-set ar-bx-set ar-bx-rule" }, {
			U.div("ar-set-b", {
				U.div("ar-set-b ar-bx-lab", { U.text("ar-set-l", "Kit folder", "l"), info }, "lab"),
				U.text("ar-set-h", if folder ~= nil then Spheres.short(folder, SpheresEditor.home()) else "Not set up", "h"),
			}, "b"),
			U.div("ar-set-r", buttons, "r"),
		}),
	}
end

return K
