-- The consist picker: the styles of its window (window.lua; the sizes are
-- layout.lua's). The colours are base's by name. A padding adds to a size here.
local ssu = require "::/gui/main/stylesheetutil.lua"

function data()
	local result = {}
	local add = ssu.makeAdder(result)
	local layout = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consist_picker/layout.lua"
	local C = { BaseMedium = { 0.157, 0.184, 0.212, 1 }, BaseVeryLight = { 0.263, 0.306, 0.349, 1 },
		AccentLight = { 0.384, 0.616, 0.851, 1 }, AccentVeryLight = { 0.427, 0.690, 0.949, 1 }, Invisible = { 0, 0, 0, 0 },
		NeutralLightest = { 1, 1, 1, 1 }, NeutralLight = { 0.702, 0.702, 0.702, 1 }, NeutralMedium = { 0.502, 0.502, 0.502, 1 },
		NeutralDark = { 0.302, 0.302, 0.302, 1 }, NeutralVeryDark = { 0.2, 0.2, 0.2, 1 }, Warning = { 0.855, 0.647, 0.125, 1 } }
	pcall(function()
		local d = api.gui.genericRep.get(api.gui.genericRep.find("::/gui/main/default_colors.gres")).data
		for k in pairs(C) do
			if d[k] ~= nil then C[k] = d[k] end
		end
	end)
	local function clear(c, a) return { c[1], c[2], c[3], a } end
	local function nine(file, a, b)
		return { fileName = "::/gui/entity_window/design/" .. file .. ".tga", horizontal = { 0, a, b, a + b }, vertical = { 0, a, b, a + b } }
	end
	local function box(w, h) return { size = { w, h }, minSize = { w, h }, maxSize = { w, h } } end
	local function with(t, more)
		for k, v in pairs(more) do t[k] = v end
		return t
	end
	local PRE = layout.PRE
	local function part(name) return "R::Component!" .. PRE .. name end
	local function gaps(name, x, y) add(part(name) .. " > BoxLayout", { innerSpacing = { x, y or 0 } }) end
	local MID = { 0, 0.5 }

	add("Window!" .. PRE .. "window", { anchorPoint = { 0.5, 0.5 } })
	add("Window!" .. PRE .. "window Window::Content", { padding = { 8, 8, 8, 8 } })
	for w = layout.STEP, layout.WIDTH, layout.STEP do
		local c = layout.w(w)
		for _, widget in ipairs({ "R::Component!", "TextView!", "ScrollArea!" }) do
			add(widget .. c, { minSize = { w, -1 }, maxSize = { w, -1 } })
		end
	end
	add(part("left"), { margin = { 0, layout.GAP, 0, 0 }, gravity = { 0, 0 } })
	add(part("right"), { gravity = { 0, 0 } })

	-- a section: base's heading and card
	add(part("section"), { margin = { 0, 0, 8, 0 } })
	add("TextView!" .. PRE .. "title", { margin = { 4, 4, 4, 4 } })
	add("ImageView!" .. PRE .. "decor", { margin = { 0, 3, 0, 1 }, gravity = { -1, 0.5 } })
	add(part("card"), { padding = { 3, 0, 3, 0 }, backgroundImage1 = nine("card_surface", 6, 26), backgroundColor1 = C.BaseMedium,
		borderImage = nine("card_contour", 6, 26), borderColor = C.BaseVeryLight })
	add("TextView!" .. PRE .. "text", { textAutoWrap = false })
	add("TextView!" .. PRE .. "note", { color = C.NeutralLight })
	add("Button::Layout TextView!" .. PRE .. "note", { color = C.NeutralLight })
	add("TextView!" .. PRE .. "off", { color = C.NeutralMedium })
	add("Button::Layout TextView!" .. PRE .. "off", { color = C.NeutralMedium })
	add("TextView!" .. PRE .. "warn", { color = C.Warning, textAutoWrap = true, margin = { 6, 4, 0, 4 } })
	add(part("space"), { gravity = { -1, 0 } })

	-- a list: its head, the rows, which scroll past LIST_H, and the button
	-- under them, which does not
	add("ScrollArea!" .. PRE .. "list", { maxSize = { -1, layout.LIST_H } })
	add(part("line"), { padding = { 0, 0, 0, 0 } })
	gaps("line", layout.GAP)
	add(part("headline"), { minSize = { -1, layout.HEAD_H }, padding = { 0, layout.PAD, 0, layout.PAD } })
	add("Button!" .. PRE .. "head", { padding = { 2, 0, 2, 0 }, gravity = MID })
	add("Button!" .. PRE .. "head R::Component > BoxLayout", { innerSpacing = { layout.TIGHT, 0 } })
	local ROW = { padding = { 0, layout.PAD, 0, layout.PAD }, minSize = { -1, layout.ROW_H }, gravity = { -1, 0 } }
	add(part("row"), with({}, ROW))
	gaps("row", layout.GAP)
	add(part("row") .. " > BoxLayout > *", { gravity = MID })
	add(part("line") .. " > BoxLayout > *", { gravity = MID })
	-- a row to press: flat, the one shown on base's ground of a chosen row
	-- (its finance window's), the mouse on it on that of its store's
	local B = "Button!" .. PRE .. "row"
	for _, state in ipairs({ "", ":hover", ":active" }) do
		add(B .. state, with({ borderColor = C.Invisible, backgroundColor1 = C.Invisible,
			backgroundColor = state == "" and C.Invisible or clear(C.NeutralLight, 0.25) }, ROW))
	end
	for _, state in ipairs({ "", ":hover", ":active" }) do
		add(B .. "!" .. PRE .. "on" .. state, { backgroundColor = clear(C.AccentLight, 0.5) })
	end
	add(part("name"), { gravity = { 0, 0 } })
	gaps("name", layout.TIGHT)
	gaps("names", 0)
	add("TextView!" .. PRE .. "cell", { textAlignment = { 1, 0.5 } })
	add("TextView!" .. PRE .. "count", { textAlignment = { 0.5, 0.5 } })
	-- the empty list's sentence: as far from the card's edge as the button
	add(part("empty"), { padding = { 3, 6, 3, 6 } })
	add(part("new"), { padding = { 6, 6, 6, 6 } })

	-- the cars' pictures: a class a width
	gaps("strip", layout.PIC_GAP)
	for w = 8, layout.PIC_MAX.left do
		add("ImageView!" .. PRE .. "pic" .. string.format("%d", w), box(w, layout.PIC_H))
	end
	add("ImageView!" .. PRE .. "pic", { backgroundColor = C.BaseVeryLight, color = { 1, 1, 1, 1 }, gravity = MID })
	add(part("gray") .. " ImageView!" .. PRE .. "pic", { color = { 1, 1, 1, 0.4 } })

	-- the icons and the buttons
	local ICON = box(layout.ICON, layout.ICON)
	add("ImageView!" .. PRE .. "icon", with({ gravity = MID }, ICON))
	add("ImageView!" .. PRE .. "sorticon", with({ gravity = MID }, box(layout.SORT_ICON, layout.SORT_ICON)))
	add("ImageView!" .. PRE .. "grip", with({ gravity = MID, color = C.NeutralLight }, box(layout.GRIP, layout.GRIP)))
	add("Button!" .. PRE .. "small", with({ padding = { 0, 0, 0, 0 }, gravity = MID,
		backgroundImage1 = nine("collapsible_button_surface", 3, 9), borderImage = nine("collapsible_button_contour", 3, 9) },
		box(layout.SMALL, layout.SMALL)))
	add("Button!" .. PRE .. "small ImageView", { gravity = { 0.5, 0.5 } })
	add(part("buttons"), { margin = { 8, 2, 0, 2 }, gravity = { -1, 0 } })
	gaps("buttons", layout.TIGHT)
	local wide = layout.right("pick") - 4 - 16
	add("Button!" .. PRE .. "wide", { minSize = { wide, -1 }, maxSize = { wide, -1 } })
	-- one that cannot be pressed now and says why: enabled for its tooltip, the
	-- class disabled gives base's look of a disabled one, in every state
	for _, kind in ipairs({ "btn", "small" }) do
		local P, N = "Button!" .. PRE .. kind .. "!primary!disabled", "Button!" .. PRE .. kind .. "!secondary!disabled"
		for _, state in ipairs({ "", ":hover", ":active" }) do
			add(P .. state, { backgroundColor1 = C.NeutralDark, borderColor = C.Invisible })
			add(N .. state, { backgroundColor1 = C.Invisible, borderColor = C.NeutralDark })
		end
		add(P .. " Button::Layout TextView", { color = C.NeutralVeryDark })
		add(N .. " Button::Layout ImageView", { color = C.NeutralDark })
	end

	-- the right: the sums, the name's field
	add(part("sep"), { minSize = { layout.STEP, 1 }, size = { -1, 1 }, margin = { 2, 0, 2, 0 }, backgroundColor = C.BaseVeryLight })
	add(part("sum"), { padding = { 3, layout.SUM_PAD, 3, layout.SUM_PAD }, gravity = { -1, 0 } })
	gaps("sum", layout.SUM_GAP)
	add(part("namerow"), { padding = { 3, layout.PAD, 3, layout.PAD }, gravity = { -1, 0 } })
	local field = layout.right("edit") - 2 * layout.PAD
	add("TextInputField!" .. PRE .. "field", { minSize = { field - 8, layout.SMALL }, maxSize = { field - 8, -1 }, gravity = MID })

	-- a row dragged onto another: as base's line manager's stop rows
	add("R::ConsistPickerCar", { gravity = { -1, 0 } })
	add("FloatingLayout!" .. PRE .. "float", { padding = { 0, 0, 0, 0 } })
	add(part("taken"), { backgroundColor = clear(C.AccentLight, 0.5) })
	add(part("guide"), { size = { -1, 2 }, backgroundColor = C.Invisible })
	add(part("guideon"), { size = { -1, 2 }, backgroundColor = C.AccentVeryLight })
	return result
end
