--!nonstrict
-- The spheres over find (lib/find_spheres.luau): what each render draws as find
-- opens, takes text, the eye's taps and find's close.
local FindSpheres = require("../lib/find_spheres")
local T = require("./helpers/check")
local check = T.check
local MS = FindSpheres.FOLD_MS

local ui = {}
local function look(open, text, now) return FindSpheres.sync(ui, open, text, now) end
local function drawn() return if FindSpheres.shown(ui) then "shown" elseif FindSpheres.folding(ui) then "folding" else "none" end

look(false, "", 0)
check("closed find has no state", ui.find_spheres == nil and drawn() == "none")
look(true, "", 0)
check("find opens empty with the spheres shown", drawn() == "shown")
check("the same look again changes nothing", look(true, "", 10) == false and drawn() == "shown")
check("a space alone keeps them shown", look(true, " ", 20) == false and drawn() == "shown")
check("typing begins one fold", look(true, " d", 100) == true and drawn() == "folding")
check("more typing during the fold starts no second one", look(true, " de", 100 + MS - 1) == false and drawn() == "folding")
check("the fold ends after FOLD_MS", look(true, " dev", 100 + MS) == false and drawn() == "none")
FindSpheres.toggle(ui, " dev")
check("the eye's tap over text shows them at once", look(true, " dev", 400) == false and drawn() == "shown")
check("the eye's pick holds while the text stays", look(true, " dev", 500) == false and drawn() == "shown")
check("more typing folds them again", look(true, " devx", 600) == true and drawn() == "folding")
look(true, " devx", 600 + MS)
FindSpheres.toggle(ui, " devx"); look(true, " devx", 900)
FindSpheres.toggle(ui, " devx")
check("a second tap folds them", look(true, " devx", 1000) == true and drawn() == "folding")
check("clearing the text shows them, ending the fold", look(true, "", 1010) == false and drawn() == "shown")
check("an empty field's tap folds them too", (function() FindSpheres.toggle(ui, ""); return look(true, "", 1100) end)() == true and drawn() == "folding")
look(false, "kept", 1200)
check("closing find drops the state", ui.find_spheres == nil and drawn() == "none")
look(true, "kept", 1300)
check("a kept filter opens folded, with no fold to draw", drawn() == "none")
-- ⇥'s cursor held them up over the text: the eye's tap folds them, though
-- the text alone had folded them already.
FindSpheres.toggle(ui, "kept", true)
check("a tap that ends the cursor leaves them folded", look(true, "kept", 1310) == false and drawn() == "none")
look(false, "kept", 1400)
FindSpheres.reveal(ui)
check("a reveal waits for find to open", drawn() == "none")
look(true, "kept", 1500)
check("the closed eye's reveal shows them over a kept filter", drawn() == "shown")
check("typing still folds them after a reveal", look(true, "kept2", 1600) == true and drawn() == "folding")
ui = {}
FindSpheres.toggle(ui, "kept")
look(true, "kept", 0)
check("a tap before the first look shows them over text", drawn() == "shown")
ui = {}
look(true, "", 0)
FindSpheres.toggle(ui, "", true)
check("a tap that ends the cursor over an empty field folds them", look(true, "", 10) == true and drawn() == "folding")

ui = {}
look(true, "one", 0)
FindSpheres.toggle(ui, "two")
look(true, "two", 10)
check("an edit before a tap does not cancel the tap when both share a render", drawn() == "shown")
FindSpheres.toggle(ui, "two")
FindSpheres.toggle(ui, "two")
check("two taps before the next render cancel each other", not look(true, "two", 20) and drawn() == "shown")
ui = {}
FindSpheres.toggle(ui, "one")
look(true, "two", 30)
check("an edit after a tap wins even before the first render", drawn() == "none")

T.done()
