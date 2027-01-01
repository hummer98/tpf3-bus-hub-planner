-- Bus Hub Planner: styles of the planner window and the town window section.
-- Selectors: Widget!class (several classes chain with !), sizes in pixels,
-- margins and paddings { top, right, bottom, left }. A builtin.Component is
-- R::Component here, as in base (layer_terrain.tl's water-legend and
-- layers.css.lua): "Component!x" matched nothing, so none of these styles
-- reached the window (BHP-3, BHP-4).
local ssu = require "::/gui/main/stylesheetutil.lua"

function data()
	local result = {}
	local add = ssu.makeAdder(result)
	local okP, present = pcall(require, "hummer_bus_hub_planner::/gui/bus_hub_planner/present.lua")
	local okG, geometry = pcall(require, "hummer_bus_hub_planner::/gui/bus_hub_planner/geometry.lua")
	local okS, section = pcall(require, "hummer_bus_hub_planner::/gui/bus_hub_planner/section.lua")
	local W, H = 640, 520
	-- the map's base size, the one it opens at (the window follows its
	-- edges: ui.lua sizes the map past it, section.resizeLayout)
	if okG then W, H = geometry.BASE_WIDTH, geometry.BASE_HEIGHT end
	local SIDE = okS and section.SIDE or 480
	-- base's colours by name (default_colors.gres, as base's stylesheets
	-- read them); base's values as measured when the
	-- file cannot be read (the unit tests)
	local C = { BaseDark = { 0.114, 0.129, 0.149, 1 }, BaseMedium = { 0.157, 0.184, 0.212, 1 },
		BaseVeryLight = { 0.263, 0.306, 0.349, 1 }, AccentDark = { 0.204, 0.325, 0.451, 1 },
		NeutralLight = { 0.702, 0.702, 0.702, 1 }, NeutralLightest = { 1, 1, 1, 1 },
		NeutralDark = { 0.302, 0.302, 0.302, 1 }, NeutralVeryDark = { 0.2, 0.2, 0.2, 1 },
		BaseVeryDark = { 0.090, 0.106, 0.122, 1 }, AccentVeryDark = { 0.157, 0.255, 0.349, 1 },
		Info = { 0.176, 0.408, 0.769, 1 }, Invisible = { 0, 0, 0, 0 }, NeutralVeryLight = { 0.8, 0.8, 0.8, 1 },
		AccentMedium = { 0.294, 0.471, 0.651, 1 }, NeutralMedium = { 0.502, 0.502, 0.502, 1 },
		BaseDarkMedium = { 0.133, 0.157, 0.180, 1 },
		-- (base's default_colors: HSV(210, .25, .27), #343c45)
		BaseLight = { 0.204, 0.235, 0.271, 1 },
		Positive = { 0.541, 0.725, 0.945, 1 }, Negative = { 0.941, 0.502, 0.502, 1 },
		AccentLight = { 0.384, 0.616, 0.851, 1 }, AccentVeryLight = { 0.427, 0.690, 0.949, 1 },
		Warning = { 0.855, 0.647, 0.125, 1 } }
	pcall(function()
		local d = api.gui.genericRep.get(api.gui.genericRep.find("::/gui/main/default_colors.gres")).data
		for k in pairs(C) do
			if d[k] ~= nil then C[k] = d[k] end
		end
	end)
	local MARKER = { fileName = "::/gui/builtin/chart/marker.tga" }
	local function c4(rgb, a) return { rgb[1], rgb[2], rgb[3], a or 1 } end

	-- anchored at its left middle, 30 from the edge (base's entity windows
	-- keep 30 from the right): ui.lua places that point at the screen's
	-- left middle, away from the town window at the right edge
	-- the least width: the map (W) and its right margin 8, the side and the
	-- content's padding 8 + 8; the window opens at it
	-- the widest: section.WINDOW_MAX_W, the highest WINDOW_MAX_VH of the
	-- screen (the window is resizable and its content follows, ui.lua,
	-- section.resizeLayout; the reasons for the numbers are there). The
	-- side's height (cap) keeps the cards from pushing it (BHP-35)
	local WINDOW_MAX_W = okS and section.WINDOW_MAX_W or 1800
	local WINDOW_MAX_H = string.format("%dvh", math.floor(100 * (okS and section.WINDOW_MAX_VH or 0.9) + 0.5))
	add("Window!bhp-window", { minSize = { W + SIDE + 24, -1 }, maxSize = { WINDOW_MAX_W, WINDOW_MAX_H },
		anchorPoint = { 0, 0.5 }, margin = { 0, 0, 0, 30 } })
	add("Window!bhp-window Window::Content", { padding = { 8, 8, 8, 8 } })
	add("Window!bhp-settings", { anchorPoint = { 0.5, 0.5 } })
	add("Window!bhp-settings Window::Content", { padding = { 8, 8, 8, 8 } })
	add("R::Component!bhp-row", { margin = { 2, 0, 2, 0 } })
	add("R::Component!bhp-row Button", { margin = { 0, 4, 0, 0 } })
	add("TextView!bhp-text", { textAutoWrap = false })
	-- the error line drawn in place of a part that failed (guard.lua)
	add("TextView!bhp-message", { color = { 1.0, 0.85, 0.5, 1 } })
	-- the bars over and under the map (spec 11.26 4, 5a, 6; section.BAR_HEIGHT):
	-- as wide as the map, one row each, BAR_HEIGHT high (min = max), BAR_GAP
	-- from the map, no ground of their own (the window's, as the legend
	-- mock's bar). Their width is a class of its own per step of the map's
	-- width (section.barWClass): the window follows its edges and the bars
	-- follow the map (section.resizeLayout); the base width's is the one it
	-- opens with (min = max, as before). A wider step's least stays the
	-- base's and it stretches (gravity -1) up to its width in the left
	-- column, so no bar holds the window wider when the player makes it
	-- narrower again [推測: whether a dragged window keeps to its content's
	-- least size is not on record]
	local BAR_H = okS and section.BAR_HEIGHT or 30
	local BAR_GAP = okS and section.BAR_GAP or 4
	local STEP = okS and section.RESIZE_STEP or 4
	local MAX_DW = okS and section.resizeMaxDw(W) or 0
	local MAX_DH = okS and section.RESIZE_MAX_DH or 0
	add("R::Component!bhp-bar", { padding = { 0, 0, 0, 0 } })
	add("R::Component!bhp-bar > BoxLayout", { innerSpacing = { okS and section.GAP_TIGHT or 4, 0 } })
	add("R::Component!bhp-bar-top", { margin = { 0, 0, BAR_GAP, 0 } })
	add("R::Component!bhp-bar-bottom", { margin = { BAR_GAP, 0, 0, 0 } })
	-- the parts in the bar's middle line (the toggle is 2 px lower than the
	-- bar, the small buttons 6)
	add("R::Component!bhp-bar Button", { gravity = { 0, 0.5 } })
	add("R::Component!bhp-bar ToggleButton", { gravity = { 0, 0.5 } })
	add("R::Component!bhp-bar R::Component!bhp-legend", { gravity = { 0, 0.5 } })
	for w = W, W + MAX_DW, STEP do
		local bc = okS and section.barWClass(w) or ("bhp-barw-" .. w)
		if w == W then
			add("R::Component!" .. bc, { minSize = { w, BAR_H }, maxSize = { w, BAR_H } })
		else
			add("R::Component!" .. bc, { minSize = { W, BAR_H }, maxSize = { w, BAR_H }, gravity = { -1, 0 } })
		end
	end
	-- the legend (spec 11.26 5a): a swatch and a short word each, the
	-- swatches in the map's own colours (present.LEGEND): the buildings'
	-- level 3 (spec 3.8), the stops' rectangles (neutral, the
	-- orange of a stop to add), the × of an excluded stop, the groups' lines
	-- in white (their colours differ by group; the mock's), built 4 px and
	-- not built 2 px wide, the other lines' grey and the failed track's red
	add("R::Component!bhp-legend > BoxLayout", { innerSpacing = { okS and section.GAP or 8, 0 } })
	-- the bar under the map on two lines (section.legendRows): the first
	-- line the bar as before (bhp-bar, its width class, BAR_HEIGHT), the
	-- second the legend's entries past it, LEGEND_ROW2 high, from the left;
	-- the two in a column without padding or spacing of its own
	local ROW2 = okS and section.LEGEND_ROW2 or 24
	-- (stretched across as its first line's wider width classes are, so
	-- that line reaches the map's width in a wider window)
	add("R::Component!bhp-bar-two", { padding = { 0, 0, 0, 0 }, gravity = { -1, 0 } })
	add("R::Component!bhp-bar-two > BoxLayout", { innerSpacing = { 0, 0 } })
	add("R::Component!bhp-legend-row2", { padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 },
		minSize = { 0, ROW2 }, maxSize = { -1, ROW2 } })
	add("R::Component!bhp-legend-row2 R::Component!bhp-legend", { gravity = { 0, 0.5 } })
	add("R::Component!bhp-legend-item > BoxLayout", { innerSpacing = { okS and section.GAP_TIGHT or 4, 0 } })
	add("R::Component!bhp-legend-item R::Component", { gravity = { 0, 0.5 } })
	-- round: the map's stop mark's picture (Button!bhp-stop's MARKER)
	-- tinted rgb, as the map draws the excluded stop, with no square ground
	-- frame: only its edge, that thick, nothing in it
	local function swatch(cls, wh, rgb, margin, round, frame)
		local st = { size = wh, minSize = wh, maxSize = wh, padding = { 0, 0, 0, 0 }, margin = margin or { 0, 0, 0, 0 } }
		if round then
			st.backgroundImage1, st.backgroundColor1 = MARKER, { rgb[1], rgb[2], rgb[3], 1 }
		elseif frame then
			st.backgroundColor, st.borderColor = { 0, 0, 0, 0 }, { rgb[1], rgb[2], rgb[3], 1 }
			st.borderWidth = { frame, frame, frame, frame }
		else
			st.backgroundColor = { rgb[1], rgb[2], rgb[3], 1 }
		end
		add("R::Component!" .. cls, st)
	end
	if okP and present.LEGEND then
		for _, e in ipairs(present.legendSwatches()) do swatch(e.class, e.size, e.rgb, e.margin, e.round, e.frame) end
	end
	-- the × on the excluded swatch: base's window close icon (section.ICON.x,
	-- the kit's symbol_close_18) LEGEND_X_SHARE of the swatch's size, in
	-- its middle by an even margin, in NeutralVeryLight
	-- (the text × of before sat about 4.5 screen px low
	-- in the square, S09; a picture has no font's line to sit on)
	local XS = { 14, 14 }
	if okP and present.LEGEND then
		for _, e in ipairs(present.legendSwatches()) do
			if e.class == "bhp-key-excluded" then XS = e.size end
		end
	end
	-- (section.xMark: the size and margin the map's excluded mark's × takes
	-- too, bhp-map-x below)
	local XI = okS and section.xMark(XS[1]) or 10
	local XM = (XS[1] - XI) / 2
	local XMV = (XS[2] - XI) / 2
	add("ImageView!bhp-legend-x", { size = { XI, XI }, minSize = { XI, XI }, maxSize = { XI, XI },
		padding = { 0, 0, 0, 0 }, margin = { XMV, XM, XMV, XM }, color = C.NeutralVeryLight, gravity = { 0.5, 0.5 } })
	add("TextView!bhp-card-text", { textAutoWrap = true, maxSize = { 360, -1 } })
	-- a vehicle row's bar (ui.lua vehicleList): its ground BaseVeryLight
	-- and its fill the occupancy record's bands, as the record's bars below
	--. A class of its own: bhp-bar is the map bars'
	-- Component class too
	local VBM = okS and section.BAR_MARGIN or 2
	add("ProgressBar!bhp-vehbar", { minSize = { 70, 10 }, maxSize = { 70, 10 }, margin = { 4, VBM, 4, VBM },
		backgroundColor1 = C.BaseVeryLight })
	-- a vehicle row's name: as wide as the list's room (section.
	-- vehNameRoom, one of the even widths VEH_NAME_MIN..VEH_NAME), so the
	-- bars of a list line up and the age fits at the right end
	local VNAME = okS and section.VEH_NAME or 130
	local VNAME_MIN = okS and section.VEH_NAME_MIN or 28
	add("TextView!bhp-vname", { textAutoWrap = false })
	-- a vehicle row's occupancy icon (section.VEH_OCC_ICON), centred on
	-- the row's line
	local VOI = okS and section.VEH_OCC_ICON or 18
	add("ImageView!bhp-vehocc-icon", { size = { VOI, VOI }, minSize = { VOI, VOI }, maxSize = { VOI, VOI },
		padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 }, gravity = { 0, 0.5 } })
	for w = VNAME_MIN, VNAME, 2 do
		add("TextView!bhp-vnamew-" .. w, { minSize = { w, -1 }, maxSize = { w, -1 } })
	end

	-- the map. Its size: bhp-map-base, the base size W x H it opens at (as
	-- before the window followed its edges); bhp-map-free while the window
	-- is larger: no size of its own past the base, ui.lua gives the map's
	-- FloatingLayout and Charts their size in a StyleSheet each
	-- (section.resizeLayout). The Chart may come out at another size (it
	-- stretches with its parent, BHP-48): the map is drawn at the
	-- size measured (resize.mapSize). The
	-- recipe's own node holds what its layout takes, up to the largest
	add("FloatingLayout!bhp-map", { padding = { 0, 0, 0, 0 }, backgroundColor = { 0.18, 0.29, 0.17, 1 } })
	-- (the "2" classes: the map LEGEND_ROW2 lower, while the legend under
	-- it takes a second line, section.legendRows; the window keeps its
	-- height)
	local H2 = H - (okS and section.LEGEND_ROW2 or 24)
	add("FloatingLayout!bhp-map-base", { size = { W, H }, minSize = { W, H }, maxSize = { W, H } })
	add("FloatingLayout!bhp-map-free", { minSize = { W, H } })
	add("FloatingLayout!bhp-map-base2", { size = { W, H2 }, minSize = { W, H2 }, maxSize = { W, H2 } })
	add("FloatingLayout!bhp-map-free2", { minSize = { W, H2 } })
	-- the map's layers (ui.lua MAP_LAYERS): as large as the map, however it
	-- is stretched (gravity -1, as base's own for the markers it places by h
	-- and v: finances.css.lua "R::CargoLifetimeMarkers FloatingLayout"), with
	-- no look of their own; room: what keeps each at least the map's size
	add("R::Component!bhp-map-layer", { padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 }, gravity = { -1, -1 } })
	add("FloatingLayout!bhp-map-layer-in", { padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 }, gravity = { -1, -1 } })
	add("R::Component!bhp-map-room", { minSize = { W, H }, padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 },
		gravity = { -1, -1 } })
	add("R::Component!bhp-map-room2", { minSize = { W, H2 }, padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 },
		gravity = { -1, -1 } })
	add("R::BhpMap", { minSize = { W, H2 }, maxSize = { W + MAX_DW, H + MAX_DH }, padding = { 0, 0, 0, 0 },
		margin = { 0, 8, 0, 0 } })
	-- fontSize 1: the Chart draws its lines inside its own box less room for
	-- the axes' text, top the text's height H, bottom H + (H + 1) / 2 - 6
	-- (screen px, H about 1.39 x fontSize x UI scale). With the inherited 14
	-- the lines were 0.91 as high as the box, off the stops (FloatingLayout
	-- children on the whole box) away from the middle and the range circle an
	-- ellipse (BHP-31). At 1 the room is about 3 screen
	-- px at the top and none at the bottom. Left 8 and right 2 screen px stay
	-- (the labels are ""): ui.lua narrows the axis range inside 0..1 by them and the top
	-- (geometry.chartAxes). The blink layers carry this class too (ui.lua).
	add("Chart!bhp-map-chart", { padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 }, fontSize = 1 })
	add("Chart!bhp-map-base", { size = { W, H }, minSize = { W, H }, maxSize = { W, H } })
	add("Chart!bhp-map-free", { minSize = { W, H } })
	add("Chart!bhp-map-base2", { size = { W, H2 }, minSize = { W, H2 }, maxSize = { W, H2 } })
	add("Chart!bhp-map-free2", { minSize = { W, H2 } })
	-- the axes and their labels are hidden by their colour; a size on them is
	-- not read (an e2e: lifting it changed nothing)
	add("Chart!bhp-map-chart > Axis", { color = { 0, 0, 0, 0 } })
	add("Chart!bhp-map-chart > AxisLabel", { color = { 0, 0, 0, 0 }, padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 } })
	add("Chart!bhp-map-chart > Grid", { color = { 0, 0, 0, 0 } })
	-- the hovered stop's label (spec 11.26 2, 3b): its name, the person
	-- icon and the number, white as the person icon and the white range
	-- discs (the light blue of before went with the blue discs, 11.26 1)
	add("TextView!bhp-map-label", { fontSize = 12, fontWeight = "Bold", color = C.NeutralLightest, textAutoWrap = false })
	local LGAP = okS and section.LABEL_GAP or 6
	-- its ground: the legend mock's .tip,
	-- BaseDarkMedium, an edge of 1 in NeutralMedium, padding 4 x 6 (the
	-- mock's 6 x 9 screen px); as the right-click menu's Component draws
	-- its ground and edge
	local LPV, LPH = okS and section.LABEL_PAD_V or 4, okS and section.LABEL_PAD_H or 6
	local LB = okS and section.LABEL_BORDER or 1
	add("R::Component!bhp-hover-label", { padding = { LPV, LPH, LPV, LPH }, margin = { 0, 0, 0, 0 },
		backgroundColor = C.BaseDarkMedium, borderWidth = { LB, LB, LB, LB }, borderColor = C.NeutralMedium })
	add("R::Component!bhp-hover-label > BoxLayout", { innerSpacing = { LGAP, 0 } })
	-- a number of people (ui.lua personNumber): base's person icon drawn
	-- PERSON_ICON, white as the number beside it, PERSON_TIGHT apart
	local PI = okS and section.PERSON_ICON or 12
	local PT = okS and section.PERSON_TIGHT or 2
	add("R::Component!bhp-person", { padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 } })
	add("R::Component!bhp-person > BoxLayout", { innerSpacing = { PT, 0 } })
	add("ImageView!bhp-person-icon", { size = { PI, PI }, minSize = { PI, PI }, maxSize = { PI, PI },
		padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 }, color = C.NeutralLightest, gravity = { 0, 0.5 } })
	-- the stops tab's label's town and industry icons (spec 11.41): as
	-- the person icon, drawn LABEL_ICON
	local LI = okS and section.LABEL_ICON or 18
	add("ImageView!bhp-label-icon", { size = { LI, LI }, minSize = { LI, LI }, maxSize = { LI, LI },
		padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 }, color = C.NeutralLightest, gravity = { 0, 0.5 } })

	-- the label of the place a stop would go to by hand (ui.lua
	-- BhpHandGhost): two rows in three columns (the words, the residents,
	-- the shops' and works' people), each cell HAND_ROW high so the columns'
	-- rows meet; the first row is what the stop adds, bigger; the second the
	-- whole of its range, grey
	local HR = okS and section.HAND_ROW or 20
	add("R::Component!bhp-hand-label", { padding = { LPV, LPH, LPV, LPH }, margin = { 0, 0, 0, 0 },
		backgroundColor = C.BaseVeryDark })
	add("R::Component!bhp-hand-label > BoxLayout", { innerSpacing = { LGAP, 0 } })
	add("R::Component!bhp-hand-col", { padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 } })
	add("R::Component!bhp-hand-col > BoxLayout", { innerSpacing = { 0, 0 } })
	add("R::Component!bhp-hand-cell", { padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 },
		minSize = { -1, HR }, maxSize = { -1, HR } })
	add("R::Component!bhp-hand-cell > BoxLayout", { innerSpacing = { PT, 0 } })
	add("TextView!bhp-hand-new", { fontSize = 14, fontWeight = "Bold", color = C.NeutralLightest, textAutoWrap = false,
		gravity = { 0, 0.5 } })
	add("TextView!bhp-hand-all", { fontSize = 12, color = C.NeutralLight, textAutoWrap = false, gravity = { 0, 0.5 } })
	add("TextView!bhp-hand-why", { fontSize = 12, color = C.Warning, textAutoWrap = false })
	-- the line over the map saying what the mouse does (section.guideRows)
	add("R::Component!bhp-guide", { padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, okS and section.GAP or 8 } })
	add("R::Component!bhp-guide-row > BoxLayout", { innerSpacing = { okS and section.GUIDE_GAP or 16, 0 } })

	-- the buildings are chart series (ui.lua), no styles here

	-- the calibration's marks (the e2e's calib, geometry.calibPoints): a
	-- cyan square of CALIB_MARK, placed as a stop is, to see against the
	-- Chart's magenta crosses at the same points
	local CM = okG and geometry.CALIB_MARK or 8
	add("R::Component!bhp-calib-mark", { size = { CM, CM }, minSize = { CM, CM }, maxSize = { CM, CM },
		padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 }, backgroundColor = { 0, 1, 1, 1 } })

	-- hubs
	add("Button!bhp-hubcand", { size = { 18, 18 }, minSize = { 18, 18 }, maxSize = { 18, 18 }, padding = { 0, 0, 0, 0 },
		backgroundColor1 = { 0.11, 0.16, 0.27, 1 }, borderWidth = { 2, 2, 2, 2 }, borderColor = { 0.54, 0.59, 0.69, 1 } })
	-- the tag and the stop as the hub: the text fills the box and is centred
	-- in it (textAlignment, as base's line_react_util.css.lua), so it cannot
	-- sit left and be hidden or cut (BHP-5)
	local TAG = okG and geometry.HUB_TAG or { 36, 20 }
	local FONT = okG and geometry.HUB_FONT or 11
	local STOP = okG and geometry.HUB_STOP or 22
	local function box(t) return { size = t, minSize = t, maxSize = t, padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 } } end
	local function with(a, b) for k, x in pairs(b) do a[k] = x end return a end
	-- the HUB tag is base's info tape (default.css.lua "!info-tape": the
	-- button surface in Info, white text): yellow is only for a warning the
	-- player can act on (the tabs mock)
	add("R::Component!bhp-hub", with(box(TAG), { backgroundImage1 = { fileName = "::/gui/builtin/button/default_surface.tga",
		horizontal = { 0, 9, 21, 30 }, vertical = { 0, 9, 21, 30 } }, backgroundColor1 = C.Info }))
	add("R::Component!bhp-hubstop", with(box({ STOP, STOP }), { backgroundImage = MARKER,
		backgroundColor = { 1.0, 0.83, 0.35, 1 } }))
	add("TextView!bhp-hub-text", with(box(TAG), { fontSize = FONT, fontWeight = "Bold", textAutoWrap = false,
		color = C.NeutralLightest, textAlignment = { 0.5, 0.5 } }))
	add("TextView!bhp-hubstop-text", with(box({ STOP, STOP }), { fontSize = 10, fontWeight = "Bold", textAutoWrap = false,
		color = { 0.1, 0.13, 0.19, 1 }, textAlignment = { 0.5, 0.5 } }))
	-- the HUB button on a group's section: the
	-- tag above, smaller (section.HUB_BUTTON), as a Button. Stopping at the
	-- hub: the tag's Info ground and white text. Not stopping: base's
	-- disabled primary button (default.css.lua:91-101): NeutralDark
	-- ground, NeutralVeryDark text, though it can still
	-- be pressed (grey is otherwise "cannot be pressed")
	local HB = okS and section.HUB_BUTTON or { 30, 18 }
	local HB_FONT = okS and section.HUB_FONT or 10
	add("Button!bhp-hubbtn", with(box(HB), { backgroundImage1 = { fileName = "::/gui/builtin/button/default_surface.tga",
		horizontal = { 0, 9, 21, 30 }, vertical = { 0, 9, 21, 30 } }, backgroundColor1 = C.Info }))
	add("Button!bhp-hubbtn!bhp-hubbtn-off", { backgroundColor1 = C.NeutralDark })
	add("TextView!bhp-hubbtn-text", with(box(HB), { fontSize = HB_FONT, fontWeight = "Bold", textAutoWrap = false,
		color = C.NeutralLightest, textAlignment = { 0.5, 0.5 } }))
	add("TextView!bhp-hubbtn-text!bhp-hubbtn-text-off", { color = C.NeutralVeryDark })

	-- stops: filled = in the game, blinking white with the group colour's
	-- edge = still to place, grey = an existing stop of no group (the kit's
	-- NeutralMedium on both tabs: the lines tab's small bhp-stop-loose, the
	-- stops tab's bhp-stop-nogroup as big as a stop's 16; spec 3.3,
	-- 2026-12-12, the mock's C, model.LOOSE_RGB the rectangles'), dark with × =
	-- excluded. The white is the kit's NeutralLightest (base's lightest
	-- neutral): the dark ground of before, in the same colour as a filled
	-- stop, was hard to tell from one
	local function stopSize(sel, s)
		add(sel, { size = { s, s }, minSize = { s, s }, maxSize = { s, s }, padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 } })
	end
	add("Button!bhp-stop", { backgroundImage1 = MARKER, borderImage = { fileName = "" }, borderWidth = { 0, 0, 0, 0 } })
	stopSize("R::BhpStopMarker", 16)
	stopSize("Button!bhp-stop", 16)
	stopSize("Button!bhp-stop-current", 20)
	stopSize("Button!bhp-stop-loose", 12)
	add("Button!bhp-stop-loose", { backgroundColor1 = C.NeutralMedium })
	add("Button!bhp-stop-nogroup", { backgroundColor1 = C.NeutralMedium })
	-- to delete, when its platforms are not read (else red rectangles)
	add("Button!bhp-stop-delete", { backgroundColor1 = { present.DELETE_RED[1], present.DELETE_RED[2], present.DELETE_RED[3], 1 } })
	-- the old place of one moved or held, the same: a frame, as its rectangles are
	add("Button!bhp-stop-movefrom", { backgroundColor1 = { 0, 0, 0, 0 }, borderWidth = { 2, 2, 2, 2 },
		borderColor = { present.MOVE_FROM_RGB[1], present.MOVE_FROM_RGB[2], present.MOVE_FROM_RGB[3], 1 } })
	add("Button!bhp-stop-excluded", { backgroundColor1 = { 0.23, 0.25, 0.29, 1 } })
	add("TextView!bhp-marker-text", { fontSize = 11, color = { 0.8, 0.8, 0.85, 1 }, gravity = { 0.5, 0.5 } })
	-- the excluded stop's × on the map: the legend's (bhp-legend-x), base's
	-- window close icon in the dark mark's middle at section.xMark of its 16
	-- (12, margin 2), NeutralVeryLight; the text × of before differed from
	-- the legend's
	local MX, MXM = 12, 2
	if okS then MX, MXM = section.xMark(16) end
	add("ImageView!bhp-map-x", { size = { MX, MX }, minSize = { MX, MX }, maxSize = { MX, MX },
		padding = { 0, 0, 0, 0 }, margin = { MXM, MXM, MXM, MXM }, color = C.NeutralVeryLight, gravity = { 0.5, 0.5 } })
	local palette = okP and present.PALETTE or {}
	-- a stop still to place as a round mark (no street for its rectangles;
	-- the rectangles are orange, spec 11.8) blinks: its ground goes slowly from the white
	-- to its edge's colour and back, so it stands out from the stops in the
	-- game (the white ground alone was about as light
	-- as the filled grey-blue of the stops tab). base blinks a line's
	-- problem the same way (line_vehicle_mgmt.css.lua: result.animations,
	-- animationIterationCount -1), in 1 s; slower here, as it is not a
	-- problem. No red or yellow: yellow is only for a warning the player
	-- can act on. Only the ground moves: the edge stays the group's colour.
	result.animations = {}
	local BLINK = 2.4
	for c = 0, 10 do
		local rgb = palette[c] or { 0.81, 0.84, 0.89 }
		add("Button!bhp-c" .. c, { backgroundColor1 = c4(rgb) })
		local blink = "bhp-planned-blink-" .. c
		result.animations[blink] = {
			[0.0] = { backgroundColor1 = C.NeutralLightest },
			[0.5] = { backgroundColor1 = c4(rgb) },
			[1.0] = { backgroundColor1 = C.NeutralLightest },
		}
		add("Button!bhp-c" .. c .. "!bhp-stop-planned", { backgroundColor1 = C.NeutralLightest,
			borderWidth = { 3, 3, 3, 3 }, borderColor = c4(rgb),
			animationName = blink, animationIterationCount = -1, animationDuration = BLINK })
		add("R::Component!bhp-c" .. c, { backgroundColor = c4(rgb) })
		-- a stop of a built group not the current one, kept as a round
		-- mark (no platforms read): as dark as its line (spec 11.10)
		local f = okP and present.MAP_COLORS and present.MAP_COLORS.DIM_OTHER or 0.55
		add("Button!bhp-c" .. c .. "!bhp-stop-dim", { backgroundColor1 = c4({ rgb[1] * f, rgb[2] * f, rgb[3] * f }) })
	end
	add("Button!bhp-stop-current", { borderWidth = { 2, 2, 2, 2 }, borderColor = { 1, 1, 1, 1 } })
	-- a street stop drawn as rectangles (spec 11.7, ui.lua): its round mark
	-- stays for the mouse, with no picture, no ground and no edge, as big
	-- as before (bhp-stop-t*: only a size, so no colour or edge of the
	-- round mark's classes comes with it)
	add("Button!bhp-stop-target", { backgroundImage1 = { fileName = "" }, backgroundColor1 = C.Invisible,
		borderImage = { fileName = "" }, borderWidth = { 0, 0, 0, 0 }, padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 } })
	-- (nothing under the mouse or pressed either: base's Button:active has a
	-- dark ground, which would lie over a number badge)
	for _, st in ipairs({ ":hover", ":active" }) do
		add("Button!bhp-stop-target" .. st, { backgroundColor1 = C.Invisible, borderColor = C.Invisible })
	end
	for _, t in ipairs({ 12, 16, 20 }) do stopSize("Button!bhp-stop-t" .. t, t) end
	-- (the rectangles' Chart is told from the map's by bhp-rects: the e2e
	-- and the tests read the map's own Chart; nothing to style but that).
	-- The stops to place are orange on it, not blinking (spec 11.8, BHP-38:
	-- the blink of a 9 x 3 px rectangle was not told from a stop in the game)
	add("Chart!bhp-rects", { padding = { 0, 0, 0, 0 } })

	-- the stops' number badges (spec 3.3, 3.6, 11.24; ui.lua numberBadge):
	-- base's line editor's (line_vehicle_mgmt.css.lua:1418-1431 stop-number:
	-- the ground picture tinted by backgroundColor1, the edge picture by
	-- borderColor, padding 0, the number in the middle), present.BADGE.SIZE
	-- square on the map and in the stop list's number column (section.NUM,
	-- the same 20), so the row's height and the name's room stay. The
	-- colours come in each badge's StyleSheet. bhp-badge-plain: the
	-- fallback, a square of the colour with no picture (controls.
	-- badgeImage off). The number as big as the map's HUB tag's
	local BADGE = okP and present.BADGE and present.BADGE.SIZE or 20
	local badgeBox = box({ BADGE, BADGE })
	add("R::Component!bhp-badge", badgeBox)
	add("FloatingLayout!bhp-badge-float", with(box({ BADGE, BADGE }), {}))
	add("R::Component!bhp-badge-ground", with(box({ BADGE, BADGE }), {
		backgroundImage1 = { fileName = "::/gui/entity_window/icons/stock_rule_quantity_surface.tga" } }))
	add("R::Component!bhp-badge-edge", with(box({ BADGE, BADGE }), {
		borderImage = { fileName = "::/gui/entity_window/icons/stock_rule_quantity_contour.tga" } }))
	add("R::Component!bhp-badge-plain", box({ BADGE, BADGE }))
	-- an excluded stop's row: no badge, its room kept
	add("R::Component!bhp-badge-none", box({ BADGE, BADGE }))
	-- the grip left of a stop row (spec 3.6, 11.26 11a): base's regDragGrip
	-- always shown (base shows it only under the mouse, dnd-grip-show
	-- NeutralLight, line_vehicle_mgmt.css.lua 1684-1689 [ソース]): a darker
	-- grey at rest, NeutralLight with the mouse on the row [仮];
	-- the rows that cannot be taken keep its column empty, one high so the
	-- row's height stays the small buttons'
	local GRIP = okS and section.GRIP or 20
	add("ImageView!bhp-grip", box({ GRIP, GRIP }))
	add("ImageView!bhp-grip-off", { color = C.NeutralMedium })
	add("ImageView!bhp-grip-on", { color = C.NeutralLight })
	add("R::Component!bhp-grip-none", box({ GRIP, 1 }))
	add("TextView!bhp-badge-text", with(box({ BADGE, BADGE }), { fontSize = FONT, fontWeight = "Bold",
		textAutoWrap = false, textAlignment = { 0.5, 0.5 }, gravity = { 0.5, 0.5 } }))
	-- the ink base chooses (present.badgeInk): white on a dark ground, the
	-- hub tag's dark text on a light one
	add("TextView!bhp-badge-ink-light", { color = C.NeutralLightest })
	add("TextView!bhp-badge-ink-dark", { color = { 0.1, 0.13, 0.19, 1 } })
	-- the stop list's waypoints the next build takes off (ui.lua's waypoint
	-- rows and marks):
	-- the number grey, NeutralLight (AoM's grey for what the player need
	-- not act on; the badge's ground fainter, section.WP_GONE_ALPHA)
	add("TextView!bhp-badge-ink-gone", { color = C.NeutralLight })
	-- a stop list's waypoint row (ui.lua BhpWpRow, spec 11.30) stretches
	-- across the card as the plain rows do (bhp-srow's gravity)
	add("R::BhpWpRow", { gravity = { -1, 0 }, margin = { 0, 0, 0, 0 }, padding = { 0, 0, 0, 0 } })
	-- the stop's mark with its badge in it (BHP-91): the Button over the
	-- pictures has none of its own, as big as the badge, the recipe's box
	-- too (its 16 would squeeze the badge)
	stopSize("Button!bhp-stop-t" .. BADGE, BADGE)
	stopSize("R::BhpStopMarker!bhp-marker-" .. BADGE, BADGE)
	-- the number is the Button's content there: base gives any text in a
	-- Button NeutralLightest (builtin.css.lua "Button::Layout TextView"), so
	-- the inks are named through the Button too, as base names its stop
	-- numbers' (line_vehicle_mgmt.css.lua "Button TextView!dark")
	for ink, col in pairs({ light = C.NeutralLightest, dark = { 0.1, 0.13, 0.19, 1 }, gone = C.NeutralLight }) do
		add("Button!bhp-stop-target Button::Layout TextView!bhp-badge-ink-" .. ink, { color = col })
	end
	-- a waypoint's mark on the map (ui.lua): the
	-- badge smaller (section.WP_MARK, a stop's round mark's 16, under the
	-- number badge's 20), the parts of numberBadge with bhp-wpmark too
	local WPM = okS and section.WP_MARK or 16
	for _, part in ipairs({ "R::Component!bhp-badge", "R::Component!bhp-badge-ground", "R::Component!bhp-badge-edge",
		"R::Component!bhp-badge-plain" }) do
		add(part .. "!bhp-wpmark", box({ WPM, WPM }))
	end
	add("FloatingLayout!bhp-badge-float!bhp-wpmark", box({ WPM, WPM }))
	add("TextView!bhp-badge-text!bhp-wpmark", box({ WPM, WPM }))

	-- the current group's line, blinking (spike, present.FLOW): one Chart
	-- per set on top of the map's, its alpha up and down by its own
	-- keyframes. Every class the e2e's flow command can pick is here, as a
	-- StyleSheet made in Lua cannot hold an animation
	if okP and present.flowAnimations then
		for _, a in ipairs(present.flowAnimations()) do
			result.animations[a.name] = a.keyframes
			add("Chart!" .. a.name, { animationName = a.name, animationIterationCount = -1, animationDuration = a.period })
		end
	end

	-- the stops' ranges as see-through discs (spec 11.5, present.FILL): BHP's
	-- own white disc (icons/bhp_fill_disc.tga, tools/make_fill_disc.py;
	-- base's marker.tga blurred and left a square's trace at the corners when
	-- stretched) stretched to its frame (the range's width x 256 / 250, so
	-- the disc inside the picture is as wide as the range: present.fillFrame;
	-- 2 px apart up to the widest frame placed at all (present.FILL.MAX_SIZE,
	-- BHP-33), present.fillSizes), in the range's colour at each alpha
	-- (the toggle's and the hovered stop's). One class per size (mode
	-- "class", the default) and per alpha (both modes)
	if okP and present.FILL then
		local F = present.FILL
		add("R::Component!bhp-fill", { backgroundImage1 = { fileName = "hummer_bus_hub_planner::/gui/bus_hub_planner/icons/bhp_fill_disc.tga" }, padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 } })
		for _, sz in ipairs(present.fillSizes()) do
			add("R::Component!" .. present.fillSizeClass(sz), box({ sz, sz }))
		end
		-- the e2e's extra sizes past the widest placed in play (fill force,
		-- BHP-33: the ellipses came by class, so they are measured by class)
		-- and its disc without the picture (fill image = false: whether the
		-- picture's stretch or the box itself is squeezed); play uses neither
		if present.fillForceSizes then
			for _, sz in ipairs(present.fillForceSizes()) do
				add("R::Component!" .. present.fillSizeClass(sz), box({ sz, sz }))
			end
			add("R::Component!bhp-fill-noimg", { padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 } })
		end
		for _, a in ipairs(F.ALPHAS) do
			add("R::Component!" .. present.fillAlphaClass(a), { backgroundColor1 = c4(F.RGB, a) })
		end
	end

	-- the groups: one section per group, as the agreed mock
	-- (section.lua): base's ContentCard, its heading the
	-- group's name, the card's ground and border base's
	-- (content_card.css.lua). The current group's card has its own
	-- ground (below, bhp-card-current).
	local CARD = okS and section.CARD or (SIDE - 32)
	local INNER = okS and section.INNER or (CARD - 20)
	local PAD = okS and section.CARD_PAD or { 6, 10, 6, 10 }
	local GAP, TIGHT = okS and section.GAP or 8, okS and section.GAP_TIGHT or 4
	local SMALL, SMALL_ICON = okS and section.SMALL or 24, okS and section.SMALL_ICON or 18
	local SEG_H = okS and section.SEG_HEIGHT or 24
	local CARD_NINE = { horizontal = { 0, 6, 26, 32 }, vertical = { 0, 6, 26, 32 } }
	local function nine(file, n)
		return { fileName = file, horizontal = n.horizontal, vertical = n.vertical }
	end
	local SURFACE = nine("::/gui/entity_window/design/card_surface.tga", CARD_NINE)
	local CONTOUR = nine("::/gui/entity_window/design/card_contour.tga", CARD_NINE)
	-- a train station on the map: shown, no hub to choose. A display, so
	-- no border and no ground (a border or a ground
	-- makes it look like a button): base's station icon (building_stations,
	-- the kit's) in NeutralLight #b3b3b3, smaller than a terminal's square
	-- (18). The icon's own size is 24 and the kit has no smaller station
	-- icon, so 16 shrinks it (AUTOFIT): a size chosen here, not the kit's
	-- [推測: whether it blurs is for the e2e frame]. ui.lua makes it
	-- mouse-transparent.
	local RAIL = okG and geometry.RAIL_MARK or 16
	add("R::Component!bhp-hubcand-rail", box({ RAIL, RAIL }))
	add("ImageView!bhp-hubcand-rail-icon", with(box({ RAIL, RAIL }), { color = C.NeutralLight }))
	-- one on no road (spec 11.81): Warning, a note the player can act on
	add("ImageView!bhp-hubcand-apart-icon", with(box({ RAIL, RAIL }), { color = C.Warning }))
	-- the right side: base's TabWidget as it comes (its tabs, the content's
	-- ground, border and padding TAB_PAD), SIDE wide.
	-- In a tab the cards scroll, and the foot (the sentence of what was
	-- done, the vehicles to buy, the main button) stays under them.
	-- The side is as tall as the left column (section.LAYOUT_SIDES,
	-- BHP-34, BHP-35): "cap" (play's) gives the side and the tabs the left
	-- column's height, min = max = section.sideHeight (the map and the
	-- rows under it, section.UNDER_HEIGHT), so the cards do not push the
	-- window taller (with no height, the list asked for its cards' and
	-- the window grew to its maxSize: BHP-35). Inside it the tab's column
	-- and the scroll stretch (gravity -1, as base's TabWidget::Content and
	-- TabWidget::Content > BoxLayout, builtin.css.lua, and the line
	-- window's LineCarriage ScrollArea, entity_window.css.lua) and the
	-- scroll takes what the foot leaves, at least SCROLL_MIN, and scrolls
	-- the rest. The foot keeps its own height at the tab's bottom. "grow"
	-- (BHP-34's 9369598, an e2e switch to compare): no height on the side
	-- and the tabs. "fixed" (the e2e's): the -fixed classes have no
	-- height; ui.lua gives each widget its size in a StyleSheet of its own.
	-- Both are tried without a restart (the layout command)
	local TAB_INNER = okS and section.TAB_INNER or (SIDE - 16)
	local SCROLL_MIN = okS and section.SCROLL_MIN or 120
	-- the height of "cap" is a class per step of the map's height
	-- (section.sideHClass, tabsHClass: the window follows its edges, and
	-- the side the left column, section.resizeLayout); the base's opens
	-- (min = max, as before). A higher step caps the side at its height
	-- (so the cards never push the window, BHP-35) and stretches it there
	-- (gravity -1, as "grow" ended with the left column [計測]), its least
	-- the base's, so the side does not hold the
	-- window higher when the player makes it lower again [推測, as above]
	local SIDE_H = okS and section.sideHeight(H) or (H + 109)
	add("R::Component!bhp-side", { gravity = { 0, -1 } })
	add("TabWidget!bhp-tabs", { gravity = { -1, -1 } })
	for h = SIDE_H, SIDE_H + MAX_DH, STEP do
		local sc = okS and section.sideHClass(h) or ("bhp-sideh-" .. h)
		local tc = okS and section.tabsHClass(h) or ("bhp-tabsh-" .. h)
		add("R::Component!" .. sc, { minSize = { SIDE, SIDE_H }, maxSize = { SIDE, h } })
		add("TabWidget!" .. tc, { minSize = { SIDE, SIDE_H }, maxSize = { SIDE, h } })
	end
	add("R::Component!bhp-side-grow", { minSize = { SIDE, -1 }, maxSize = { SIDE, -1 }, gravity = { 0, -1 } })
	add("TabWidget!bhp-tabs-grow", { minSize = { SIDE, -1 }, maxSize = { SIDE, -1 }, gravity = { -1, -1 } })
	add("R::Component!bhp-tab", { minSize = { TAB_INNER, -1 }, maxSize = { TAB_INNER, -1 }, gravity = { -1, -1 } })
	add("ScrollArea!bhp-groups", { minSize = { TAB_INNER, SCROLL_MIN }, maxSize = { TAB_INNER, -1 }, gravity = { -1, -1 } })
	add("R::Component!bhp-side-fixed", { margin = { 0, 0, 0, 0 } })
	add("TabWidget!bhp-tabs-fixed", { margin = { 0, 0, 0, 0 } })
	add("R::Component!bhp-tab-fixed", { minSize = { TAB_INNER, -1 }, maxSize = { TAB_INNER, -1 } })
	add("ScrollArea!bhp-groups-fixed", { margin = { 0, 0, 0, 0 } })
	add("R::Component!bhp-foot-col", { minSize = { TAB_INNER, -1 }, maxSize = { TAB_INNER, -1 }, margin = { 4, 0, 0, 0 } })
	-- the coverage row over the tabs' row (spec 11.14, ui.lua coverRow): as
	-- high as the tabs (section.TABS_HEAD, base's finance window's 43) with
	-- its parts in the middle of it, so it neither reaches the tab content's
	-- top line nor sits higher than the tabs' text; the tab's padding at
	-- its right. GAP between the coverage and the people, TIGHT between an
	-- icon and its number (the mock's tf3-gap-icon and tf3-gap-inner)
	local TABS_HEAD = okS and section.TABS_HEAD or 43
	local COVER_PAD = okS and section.COVER_PAD or 8
	add("R::Component!bhp-cover", { minSize = { -1, TABS_HEAD }, maxSize = { -1, TABS_HEAD },
		padding = { 0, COVER_PAD, 0, 0 }, margin = { 0, 0, 0, 0 } })
	add("R::Component!bhp-cover > BoxLayout", { innerSpacing = { okS and section.GAP or 8, 0 } })
	add("R::Component!bhp-cover R::Component!bhp-value", { gravity = { 0, 0.5 } })
	add("R::Component!bhp-cover Button!bhp-small", { gravity = { 0, 0.5 } })
	-- the two icons drawn 24, as the kinds' (their @2x 48)
	-- the ranges toggle's coverage picture in the bar over the map (the
	-- mapbar mock's s20)
	add("ImageView!bhp-bar-icon", { size = { 20, 20 }, minSize = { 20, 20 }, maxSize = { 20, 20 },
		padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 }, gravity = { 0, 0.5 } })
	add("ImageView!bhp-cover-icon", { size = { 24, 24 }, minSize = { 24, 24 }, maxSize = { 24, 24 },
		padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 } })
	-- the tab's main button: base's primary (AccentDark ground,
	-- default.css.lua:77-101), as wide as the tab
	add("Button!bhp-wide", { minSize = { TAB_INNER, -1 }, maxSize = { TAB_INNER, -1 }, margin = { 4, 0, 0, 0 } })
	-- the foot at the end of the group list when the whole side scrolls
	-- (ui.lua sideScrolls): as wide as the sections, not the tab
	local CARD_W = okS and section.CARD or (TAB_INNER - 12)
	add("R::Component!bhp-foot-in", { minSize = { CARD_W, -1 }, maxSize = { CARD_W, -1 } })
	add("Button!bhp-wide-in", { minSize = { CARD_W, -1 }, maxSize = { CARD_W, -1 } })
	-- a word or value the player cannot act on (a dash for no value): grey
	-- NeutralLight #b3b3b3 (the kit's tf3-note, AoM's grey rule)
	add("TextView!bhp-note", { color = C.NeutralLight })
	-- the same in a Button (a line row's record button with no average,
	-- spec 11.66): base gives any text in a Button NeutralLightest
	-- ("Button::Layout TextView"), so named through the Button too, as the
	-- stop badges' inks
	add("Button::Layout TextView!bhp-note", { color = C.NeutralLight })
	-- an excluded stop's row whose line stops there (spec 3.6, 11.26): the
	-- grey word right of the name, no frame or ground, the name's size; the
	-- name over two lines or more in a column with no room of its own
	add("TextView!bhp-excl-tag", { color = C.NeutralLight, textAutoWrap = false })
	add("R::Component!bhp-name-lines", { padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 } })
	-- a stop row's tags on a line of their own under its name (section.
	-- stopRowLayout: the whole name did not fit beside them)
	add("R::Component!bhp-tags-below", { padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 } })
	-- the excluded word and the tags apart by the row's tight gap, as beside
	-- the name (section.stopRowLayout counts GAP_TIGHT after the word)
	add("R::Component!bhp-tags-below > BoxLayout", { innerSpacing = { okS and section.GAP_TIGHT or 4, 0 } })
	-- the lines tab's hub list fills its card (the mock's ComboBox)
	add("ComboBox!bhp-hubsel", { minSize = { INNER, -1 }, maxSize = { INNER, -1 } })
	-- the consists bought (spec 3.5 6):
	-- the kind's icon, the list filling the rest of the tab and the "+"; 4
	-- between them, 4 between
	-- The rows over the text of the question about a far depot (spec 11.91,
	-- replace_dialog.lua). With base's own prefix, so they go before its rules
	-- for the dialog's ScrollArea and Button; the height and the text's width
	-- are its text's (popover_react_util.css.lua: 240, 400)
	do
		local ASK = "Window!popover!dialog R::DialogWindowContent "
		local ROW = okS and section.FAR_ROW or 400
		-- (a dialog's empty part, replace_dialog.lua onGone: it takes no room)
		add(ASK .. "R::Component!bhp-dialog-hook", { size = { 0, 0 }, margin = { 0, 0, 0, 0 }, padding = { 0, 0, 0, 0 } })
		-- a warning over the text (onGone's warn), as wide as the text
		add(ASK .. "TextView!bhp-dialog-warn", { size = { ROW, -1 }, textAutoWrap = true, margin = { 16, 0, 0, 0 },
			gravity = { 0.5, 0.5 }, color = C.Warning })
		add(ASK .. "ScrollArea!bhp-fardepot-rows", { maxSize = { -1, 240 }, margin = { 16, 0, 0, 0 }, gravity = { -1, -1 } })
		add(ASK .. "R::Component!bhp-fardepot-col", { gravity = { 0.5, 0 } })
		add(ASK .. "R::Component!bhp-fardepot-col > BoxLayout", { innerSpacing = { 0, 4 } })
		add(ASK .. "R::Component!bhp-fardepot-row > BoxLayout", { innerSpacing = { 0, 0 } })
		add(ASK .. "Button!bhp-fardepot-show", { margin = { 0, 0, 0, 8 }, padding = { 4, 8, 4, 8 }, gravity = { 0, 0.5 } })
		add(ASK .. "TextView!bhp-fardepot-label", { textAutoWrap = false })
		add(ASK .. "TextView!bhp-fardepot-full", { size = { ROW, -1 }, textAutoWrap = true, margin = { 16, 0, 0, 0 },
			gravity = { 0.5, 0.5 } })
		if okS then
			for w = section.FAR_ROW_MIN, section.FAR_ROW_MAX, section.FAR_ROW_STEP do
				add(ASK .. "TextView!" .. section.farRowClass(w), { size = { w, -1 }, textAutoWrap = true, gravity = { 0, 0.5 } })
			end
		end
	end
	-- the two rows as between the foot's other rows, 8 over the first (the
	-- mock's 12 screen px at 1.5: wider than the rows' gap)
	add("R::Component!bhp-consist-row", { margin = { 4, 0, 0, 0 } })
	add("R::Component!bhp-consist-first", { margin = { 8, 0, 0, 0 } })
	local CONSIST_ICON = okS and section.CONSIST_ICON or 22
	local CONSIST_W = TAB_INNER - CONSIST_ICON - 4 - SMALL - 4
	add("ComboBox!bhp-consist", { minSize = { CONSIST_W, -1 }, maxSize = { CONSIST_W, -1 } })
	add("ComboBox!bhp-consist-in", { minSize = { CONSIST_W - (TAB_INNER - CARD_W), -1 },
		maxSize = { CONSIST_W - (TAB_INNER - CARD_W), -1 } })
	-- the trams' button: the closed list's ground and height, flat pictures
	local OPEN, PAD_C = "Button!bhp-consist-open", okS and section.CONSIST_PAD or 8
	add(OPEN, { padding = { PAD_C, PAD_C, PAD_C, PAD_C }, backgroundColor1 = C.AccentVeryDark, borderColor = C.AccentDark })
	for _, x in ipairs({ { "bhp-consist-line", false }, { "bhp-consist-line-in", true } }) do
		local w = okS and section.consistButtonRoom(x[2]) or 400
		add("R::Component!" .. x[1], { minSize = { w, -1 }, maxSize = { w, -1 } })
	end
	add("R::Component!bhp-consist-line > BoxLayout", { innerSpacing = { okS and section.GAP_TIGHT or 4, 0 } })
	add("R::Component!bhp-consist-line > BoxLayout > TextView", { gravity = { 0, 0.5 } })
	add("R::Component!bhp-consist-pics > BoxLayout", { innerSpacing = { 2, 0 } })
	local PIC = okS and section.CONSIST_PIC or 18
	for w = 8, 100 do add("ImageView!bhp-consist-pic" .. string.format("%d", w), box({ w, PIC })) end
	add("ImageView!bhp-consist-pencil", with(box({ SMALL_ICON, SMALL_ICON }), { gravity = { 0, 0.5 } }))
	-- the icon's place, the same on both rows, so the list stays where it is
	-- when the current group's kind changes (spec 11.93; lit further below)
	add("R::Component!bhp-consist-icon", with(box({ CONSIST_ICON, CONSIST_ICON }), { gravity = { 0, 0.5 } }))
	local ICON_GAP = (CONSIST_ICON - SMALL_ICON) / 2
	add("R::Component!bhp-consist-icon ImageView", with(box({ SMALL_ICON, SMALL_ICON }),
		{ margin = { ICON_GAP, ICON_GAP, ICON_GAP, ICON_GAP } }))
	-- a line row's direction's word ("右回り"), before its buttons
	local LANE_W = okS and section.LANE_W or 46
	add("TextView!bhp-lane", { minSize = { LANE_W, -1 }, margin = { 0, okS and section.LANE_MARGIN or 4, 0, 0 } })
	-- the column as wide as the language's wider word (section.laneColumn):
	-- the language is known only when the window draws, so a class per px.
	-- With bhp-lane in the selector and after its rule, so it is the one
	-- that sizes the word (which of a longer selector or a later rule wins
	-- is not on record; this is both)
	if okS then
		for w = section.LANE_W, section.LANE_W_MAX do
			add("TextView!bhp-lane!" .. section.laneClass(w), { minSize = { w, -1 } })
		end
	end
	-- its icon since spec 11.39 (the word above where the icon cannot be
	-- drawn): 24 wide, the same space after it, in the row's middle
	add("R::Component!bhp-lane-icon", { margin = { 0, okS and section.LANE_MARGIN or 4, 0, 0 }, gravity = { 0, 0.5 } })
	-- drawn 24 and white as the kinds' icons in the first row (BHP's own
	-- grey pictures, tinted)
	local LANE_ICON = okS and section.ICON.lane_cw[2] or 24
	add("R::Component!bhp-lane-icon ImageView", with(box({ LANE_ICON, LANE_ICON }), { color = C.NeutralLightest }))
	-- the place of the vehicles past their lifespan (spec 11.67 3), after
	-- the direction: as wide on a row with the alert as on one without, so
	-- the rows' buttons start at one place; the alert at its own 18, its
	-- red from base's class negative (no colour here, so that one holds)
	local LIFE = okS and section.LIFE_ICON or 18
	add("R::Component!bhp-life", with(box({ LIFE, LIFE }), { gravity = { 0, 0.5 } }))
	add("R::Component!bhp-life ImageView", box({ LIFE, LIFE }))
	-- a section: the heading, then the card; 8 under the card to the next
	-- heading
	add("R::Component!bhp-section", { margin = { 0, 0, 8, 0 } })
	-- a group's section has no heading (spec 11.15): 4 to the next, the
	-- mock's 6 screen px (the kit's --space-plugin-gap, base's 4 between a
	-- window's plugins)
	add("R::Component!bhp-section!bhp-section-group", { margin = { 0, 0, 4, 0 } })
	-- a group's name in its first row, the heading's font, on one line
	add("TextView!bhp-name", { textAutoWrap = false })
	-- the stops button's number, two digits wide also for one, against the
	-- open arrow: a class per font setting (section.countWidth)
	add("TextView!bhp-count", { textAutoWrap = false, textAlignment = { 1, 0.5 } })
	if okS then
		for scale in pairs(section.FONT_SCALES) do
			local w = section.countWidth(scale)
			add("TextView!bhp-count!bhp-count-" .. string.format("%d", w), { minSize = { w, -1 } })
		end
	end
	add("R::Component!bhp-heading", { minSize = { CARD, -1 }, maxSize = { CARD, -1 } })
	add("TextView!bhp-heading-text", { textAutoWrap = false, padding = { 0, 0, 0, 0 }, margin = { 4, 4, 4, 4 } })
	add("ImageView!bhp-heading-decor", { margin = { 0, 3, 0, 1 }, gravity = { -1, 0.5 } })
	-- the card's width is fixed, so a row inside it lays out in INNER
	-- and its spacer takes what is left (section.rowWidths: every row fits).
	-- The size is the box inside the padding (section.CARD's note): INNER,
	-- so the card is CARD wide with its padding and leaves the scroll bar
	-- its room
	add("R::Component!bhp-card", { padding = PAD, backgroundImage1 = SURFACE, backgroundColor1 = C.BaseMedium,
		borderImage = CONTOUR, borderColor = C.BaseVeryLight, minSize = { INNER, -1 }, maxSize = { INNER, -1 } })
	-- the current group: its whole card's ground (not only the
	-- toggle). The kit's AccentVeryDark
	-- #284159: base marks what is chosen with the Accent blues (a chosen
	-- ToggleButton is AccentMedium), and the darkest of them keeps the
	-- white text and icons as readable as on BaseMedium. AccentDark would
	-- hide the secondary buttons' and the segments' AccentDark borders and
	-- is the primary button's ground; the lighter Base greys are the tab's
	-- own ground (BaseLight) and the card's border (BaseVeryLight)
	add("R::Component!bhp-card!bhp-card-current", { backgroundColor1 = C.AccentVeryDark })
	-- a group's state by its frame (spec 11.15, the mock's plan B):
	-- not built NeutralVeryLight, changed the orange of the values the
	-- build would change (present.PLAN_ORANGE, 11.8), built base's frame as it
	-- is (BaseVeryLight, bhp-card). Written as the current group's ground is, a
	-- class on the card tinting its contour picture (borderColor) [ソース:
	-- bhp-card's borderImage and borderColor above; whether the game redraws
	-- the frame in another colour is for the e2e's frame]. The ground (current)
	-- and the frame (state) are two rules, so both show together
	local FRAME_ORANGE = c4(okP and present.PLAN_ORANGE or { 1.00, 0.55, 0.10 })
	add("R::Component!bhp-card!bhp-frame-new", { borderColor = C.NeutralVeryLight })
	add("R::Component!bhp-card!bhp-frame-changed", { borderColor = FRAME_ORANGE })
	-- a built group's card while it is the current one: base's frame
	-- (BaseVeryLight #434e59) on the current ground (AccentVeryDark #284159)
	-- is about as bright, so the frame vanished [計測: a frame, frame
	-- ~#444C57 on ground ~#264058]; so AccentMedium #4b78a6 (the kit's, a
	-- chosen ToggleButton's ground).
	-- Only for built: new and changed keep their frames on the blue ground.
	-- The selector names both classes, so it never competes with the
	-- new/changed rules (one frame class per card, ui.lua groupCard)
	add("R::Component!bhp-card!bhp-frame-built!bhp-card-current", { borderColor = C.AccentMedium })
	-- an open list (stops, vehicles): base's collapsible part of a card
	-- (card-content, BaseDark); INNER wide with its padding
	local SUB = okS and section.SUB_PAD or 6
	local SUB_INNER = okS and section.SUB_INNER or (INNER - 2 * SUB)
	add("R::Component!bhp-card-sub", { padding = { 3, SUB, 3, SUB }, margin = { 4, 0, 2, 0 },
		backgroundImage1 = SURFACE, backgroundColor1 = C.BaseDark, borderImage = CONTOUR, borderColor = C.Invisible,
		minSize = { SUB_INNER, -1 }, maxSize = { SUB_INNER, -1 } })
	-- the line between the rows and the notes (base's card-children-separator)
	add("R::Component!bhp-sep", { size = { INNER, 1 }, minSize = { INNER, 1 }, maxSize = { INNER, 1 },
		margin = { 2, 0, 2, 0 }, backgroundColor = C.BaseVeryLight })
	-- a row: its parts centred on the row's height, GAP between them (base's
	-- IconAndLabelWidget innerSpacing), TIGHT between buttons; a value is an
	-- icon and its number, TIGHT apart
	add("R::Component!bhp-srow", { margin = { 2, 0, 2, 0 }, gravity = { -1, 0 } })
	add("R::Component!bhp-srow > BoxLayout", { innerSpacing = { GAP, 0 } })
	-- a group's first row at the medium and large fonts (section.row1Class)
	for _, g in pairs(okS and section.ROW1_GAP or {}) do
		if g ~= GAP then add("R::Component!bhp-srow-gap-" .. string.format("%d", g) .. " > BoxLayout", { innerSpacing = { g, 0 } }) end
	end
	add("R::Component!bhp-srow-tight > BoxLayout", { innerSpacing = { TIGHT, 0 } })
	add("R::Component!bhp-value > BoxLayout", { innerSpacing = { TIGHT, 0 } })
	add("R::Component!bhp-spacer", { gravity = { -1, 0 } })
	-- a row whose name runs to more lines (the lines tab's stop list): its parts at the row's top, by the name's first
	-- line, not in its middle. As
	-- base's "Window!entity-window !card-center > *"
	-- (entity_window_util.css.lua 62) [ソース]: gravity's y 0 is the top
	-- [ソース]. The spacer keeps its stretch
	-- across, named after so either way the game ranks rules keeps it
	add("R::Component!bhp-srow-top > BoxLayout > *", { gravity = { 0, 0 } })
	add("R::Component!bhp-srow-top > BoxLayout > R::Component!bhp-spacer", { gravity = { -1, 0 } })
	add("TextView!bhp-num", { minSize = { okS and section.NUM or 20, -1 } })
	-- a sentence in a card wraps inside it (BHP-9): INNER less the
	-- alert icon (18) and the gap before the text
	add("TextView!bhp-wrap", { textAutoWrap = true, maxSize = { INNER - 18 - TIGHT, -1 } })
	-- the rows with the tram track icon after the alert (could not be laid,
	-- a cut line): both icons and their gaps off the width, a class of
	-- its own in place of bhp-wrap
	add("TextView!bhp-wrap2", { textAutoWrap = true,
		maxSize = { okS and section.noteWrapWidth({ "alert", "track" }) or (INNER - 18 - 24 - 2 * TIGHT), -1 } })
	-- buttons beside values: base's EntityWindowContent Button (card
	-- textures, padding {3,4,3,4}, entity_window.css.lua:74-86); with base's
	-- class secondary the border is AccentDark
	-- the padding of the buttons beside values, from section.BUTTON_PADDING
	-- (a copy for each rule), which section's estimates count (BHP-46)
	local function PAD4()
		local p = okS and section.BUTTON_PADDING or { 3, 4, 3, 4 }
		return { p[1], p[2], p[3], p[4] }
	end
	add("Button!bhp-ew", { padding = PAD4(), backgroundImage1 = SURFACE, borderImage = CONTOUR })
	-- base's small button (the stock window's, entity_window_util.css.lua:404-417)
	local SMALL_NINE = { horizontal = { 0, 3, 9, 12 }, vertical = { 0, 3, 9, 12 } }
	add("Button!bhp-small", { size = { SMALL, SMALL }, minSize = { SMALL, SMALL }, maxSize = { SMALL, SMALL },
		padding = { 0, 0, 0, 0 },
		backgroundImage1 = nine("::/gui/entity_window/design/collapsible_button_surface.tga", SMALL_NINE),
		borderImage = nine("::/gui/entity_window/design/collapsible_button_contour.tga", SMALL_NINE) })
	-- at most 18 (the kit's s18): a 24 icon shrinks into the button, a
	-- smaller one (up_thin, 12) keeps its own size
	add("Button!bhp-small ImageView", { maxSize = { SMALL_ICON, SMALL_ICON }, gravity = { 0.5, 0.5 } })
	-- the game bar's button (bhp_gamebar.script.lua): in the bar's info row,
	-- 28 high (game_bar.css.lua bottomBarHeight), so a 24 icon and 2 above
	-- and below, not base's 8 (builtin.css.lua Button). Centred in the row
	-- as base's earnings plugin is (game_bar_display_earnings.css.lua)
	add("R::BhpGameBarButton", { gravity = { 0.5, 0.5 } })
	-- no border in any state, as the bar's own buttons (game_bar.css.lua:
	-- borderColor Invisible on its ToolButtons); base's
	-- Button:hover and :active would draw one (builtin.css.lua). Off: no ground,
	-- the white icon on the bar; the mouse on it: a ground as Area Bulldozer's
	-- bar button (BaseMedium's hover). Checked while the planner is shown
	-- (gamebar.CLASS_CHECKED): base's chosen tool button in the bar,
	-- AccentLight under a white icon (game_bar.css.lua, the upper row's and
	-- the statistics' ToolButton!checked), its hover and press base's
	-- shades of it
	local okCU, colorUtil = pcall(require, "::/gui/main/color_util.tl")
	local function shade(c, how)
		if okCU and type(colorUtil) == "table" and type(colorUtil[how]) == "function" then
			local ok, v = pcall(colorUtil[how], c)
			if ok and v ~= nil then return v end
		end
		return c
	end
	-- the consist list of the current group's kind (ui.lua consistRow, spec
	-- 11.93): the icon on the ground of a chosen segment, round as the "+",
	-- and the closed box's edge in base's hover of that colour. The edge is
	-- ComboBox::Button's borderImage in its borderColor (builtin.css.lua
	-- 616-635). With the mouse on it the edge stays (base's hover edge is
	-- darker); pressed, greyed and open are base's own (636-671), written
	-- again after it as CUR_SEG's are, whichever way the game ranks rules
	local CON = "R::Component!bhp-consist-row!bhp-consist-current "
	local EDGE = shade(C.AccentMedium, "getHoverFromRaw")
	-- (#77a8d9, what base's shade makes of it, when that cannot be asked)
	if EDGE == C.AccentMedium then EDGE = { 0.467, 0.659, 0.851, 1 } end
	add(CON .. "R::Component!bhp-consist-icon", { backgroundColor1 = C.AccentMedium,
		backgroundImage1 = nine("::/gui/entity_window/design/collapsible_button_surface.tga", SMALL_NINE) })
	add(CON .. "ComboBox::Button", { borderColor = EDGE })
	add(CON .. "ComboBox::Button:hover", { borderColor = EDGE })
	add(CON .. "ComboBox::Button:active", { borderColor = C.Invisible })
	add(CON .. "ComboBox:disabled ComboBox::Button", { borderColor = C.NeutralMedium })
	add(CON .. "ComboBox::Button!above", { borderColor = C.Invisible })
	add(CON .. "ComboBox::Button!below", { borderColor = C.Invisible })
	add(CON .. "Button!bhp-consist-open", { borderColor = EDGE })
	add(CON .. "Button!bhp-consist-open:hover", { borderColor = EDGE })
	local GB, GBC = "Button!bhp-gamebar", "Button!bhp-gamebar!bhp-gamebar-checked"
	add(GB, { padding = { 2, 4, 2, 4 }, minSize = { 32, 28 }, maxSize = { 32, 28 },
		gravity = { 0, 0.5 }, backgroundColor1 = C.Invisible, borderColor = C.Invisible })
	add(GB .. ":hover", { backgroundColor1 = shade(C.BaseMedium, "getHoverFromRaw"), borderColor = C.Invisible })
	add(GB .. ":active", { backgroundColor1 = shade(C.BaseMedium, "getActiveFromRaw"), borderColor = C.Invisible })
	add(GBC, { backgroundColor1 = C.AccentLight, borderColor = C.Invisible })
	add(GBC .. ":hover", { backgroundColor1 = shade(C.AccentLight, "getHoverFromRaw"), borderColor = C.Invisible })
	add(GBC .. ":active", { backgroundColor1 = shade(C.AccentLight, "getActiveFromRaw"), borderColor = C.Invisible })
	add(GB .. " ImageView", { size = { 24, 24 }, minSize = { 24, 24 }, maxSize = { 24, 24 },
		gravity = { 0.5, 0.5 }, color = C.NeutralLightest })
	add(GBC .. " ImageView", { color = C.NeutralLightest })
	-- the line manager's button (lmbutton.lua): its icon is 32, the row's
	-- own icons 24, so the button was 8 wider than A+. Only a most, no least:
	-- the row is lower than a 24 icon with its padding, and base's icons
	-- shrink into it; a least could make this button higher than A+. The rest
	-- (padding, margin, ground, hover, press) is base's, by the button's class
	add("ImageView!bhp-lm-icon", { maxSize = { 24, 24 } })
	-- one toggle on its own (the ranges): not in a ToggleButtonGroup,
	-- whose one child would take both !first and !last. Its
	-- ground stays base's ToggleButton (BaseMedium, AccentMedium when on);
	-- off, the border is secondary's AccentDark, on, none
	add("ToggleButton!bhp-solo", { padding = PAD4(), borderColor = C.AccentDark })
	add("ToggleButton!bhp-solo!checked", { borderColor = C.Invisible })
	-- the Segmented Controls: every button's border
	-- AccentDark, the chosen one's too (base hides it, which cut the outer
	-- line there), no space between the buttons, one width W per group:
	-- its widest icon, or its longest English text when it has none
	-- (section.segWidth); its height from its icon (section.segHeight: the
	-- kinds' 24 icons make 32 x 30). The game adds the padding
	-- outside minSize, so the first row's groups (mode, kind) take
	-- section.segMinSize, the size less the padding: their buttons were
	-- 8 wider each than section.row1Parts counts and the row ran past the
	-- card in Japanese (BHP-46). option (the stops tab) is
	-- left as it was, padding outside segWidth: their width is in no
	-- reckoning a row is cut to, and changing them is not BHP-46's.
	add("ToggleButtonGroup!bhp-seg > BoxLayout", { innerSpacing = { 0, 0 } })
	add("ToggleButtonGroup!bhp-seg ToggleButton", { padding = PAD4(), borderColor = C.AccentDark })
	add("ToggleButtonGroup!bhp-seg ToggleButton!checked", { borderColor = C.AccentDark })
	-- on the current group's card, a button not chosen keeps the card's
	-- ground, as it does on the other cards (what is not chosen gets no
	-- ground). Base grounds it BaseMedium
	-- (builtin.css.lua "ToggleButton!unchecked"), the other cards' own
	-- ground, so it reads as none there; on the current card's
	-- AccentVeryDark it was a dark block. The rule names
	-- the card, so the other cards
	-- and the stops tab keep base's. Pressed and disabled are written again
	-- after it as base has them (BaseDark, NeutralMedium), so the grey of a
	-- button that cannot be pressed stays [推測: whether the game ranks a
	-- rule by its classes or by its order; written so either way keeps it]
	local CUR_SEG = "R::Component!bhp-card!bhp-card-current ToggleButtonGroup!bhp-seg ToggleButton!unchecked"
	add(CUR_SEG, { backgroundColor1 = C.Invisible })
	add(CUR_SEG .. ":active", { backgroundColor1 = C.BaseDark })
	add(CUR_SEG .. ":disabled", { backgroundColor1 = C.NeutralMedium })
	for _, name in ipairs({ "mode", "kind" }) do
		-- without section: the 32 x 30 of its 24 icons, less the padding
		local ms = okS and section.segMinSize(name) or { 32 - 8, 30 - 6 }
		add("ToggleButtonGroup!bhp-seg-" .. name .. " ToggleButton", { minSize = ms })
	end
	-- the groups of words: the kit's tf3-segment room left and right of
	-- the word (section.segWordStyle; the words touched the edges at the
	-- medium and large fonts), as wide as before at the small font
	-- A group whose W follows the language drawn (section.SEG_BY_LANG:
	-- route) has its minSize in a class per W only (bhp-segw-<w>, from the
	-- least W, en's and ja's, to SEG_W_MAX), which the window puts on the
	-- group with the drawn language's W (section.segClass): the language is
	-- known there, and one rule a button means no question of which wins.
	for _, name in ipairs({ "option", "route" }) do
		local st = okS and section.segWordStyle(name) or { padding = { 3, 8, 3, 8 }, minSize = { 60, SEG_H } }
		local byLang = okS and section.SEG_BY_LANG[name]
		add("ToggleButtonGroup!bhp-seg-" .. name .. " ToggleButton",
			{ minSize = (not byLang) and st.minSize or nil, padding = st.padding })
		if byLang then
			for w = section.segWidth(name), section.SEG_W_MAX do
				add("ToggleButtonGroup!bhp-seg-" .. name .. "!" .. section.segClass(w) .. " ToggleButton",
					{ minSize = { w + section.BUTTON_PAD - 2 * section.SEG_PAD_X, st.minSize[2] } })
			end
		end
	end
	-- their word in the middle of its button, whatever its width ("BHP"
	-- sat left of the middle; measured on a
	-- frame of the game: 14 screen px left of "BHP", 39 right, the button's
	-- minSize wider than the word): the text centred in its view
	-- (textAlignment, as the HUB tag's) for a view as wide as the button,
	-- and the view centred in the button (gravity, base's "ToggleButton >
	-- FloatingLayout > *") for one as wide as its word. The route bar's
	-- gravity { 0, 0.5 } is now on its own words only (bhp-route-text): it
	-- also hit the switch's words and put them at the left
	-- the settings' choices (settings_window.lua, spec 11.90): the mock's
	-- small words, one width for an item's buttons, a class per px as the
	-- route switch's
	local SEG_PAD = okS and section.SEG_PAD_X or 8
	add("ToggleButtonGroup!bhp-set-seg ToggleButton", { padding = { 3, SEG_PAD, 3, SEG_PAD } })
	for w = okS and section.SET_W_MIN or 60, okS and section.SET_W_MAX or 216 do
		add("ToggleButtonGroup!bhp-setw-" .. string.format("%d", w) .. " ToggleButton", { minSize = { w - 2 * SEG_PAD, SEG_H } })
	end
	add("R::Component!bhp-set-turn", { gravity = { 0.5, 0.5 } })
	add("R::Component!bhp-set-turn > BoxLayout", { innerSpacing = { TIGHT, 0 } })
	add("ImageView!bhp-set-icon", with(box({ 18, 18 }), { gravity = { 0, 0.5 } }))
	add("ToggleButtonGroup!bhp-set-seg ToggleButton!checked ImageView", { color = C.BaseVeryDark })
	add("R::Component!bhp-set-foot", { margin = { 4, 0, 0, 0 } })
	add("TextView!bhp-seg-word", { textAlignment = { 0.5, 0.5 }, gravity = { 0.5, 0.5 } })
	-- the kinds' icons: drawn 24 (their @2x size), white, and BaseVeryDark
	-- on the chosen one's AccentMedium (the kit's tf3-segment
	-- checked; base's ToggleButton!checked text, vehicle_store.css.lua's
	-- ToggleButton!checked ImageView form)
	local KIND_ICON = okS and section.ICON.kind_p2p[2] or 24
	add("ToggleButtonGroup!bhp-seg-kind ToggleButton ImageView", with(box({ KIND_ICON, KIND_ICON }),
		{ color = C.NeutralLightest }))
	add("ToggleButtonGroup!bhp-seg-kind ToggleButton!checked ImageView", { color = C.BaseVeryDark })
	-- bus / tram: drawn 24 as the kinds beside them (their HUD icons' own
	-- size); their colours stay base's, so the disabled grey and the
	-- changed orange (bhp-seg-changed) work as before
	local MODE_ICON = okS and section.ICON.mode_bus[2] or 24
	add("ToggleButtonGroup!bhp-seg-mode ToggleButton ImageView", box({ MODE_ICON, MODE_ICON }))
	-- what the build would change, in orange (spec 3.6, 11.8), the colour
	-- of the map's track still to lay
	-- (present.PLAN_ORANGE): a value's text (bhp-changed), the chosen button of
	-- a switched segment (its icon, or its text when the icon cannot be drawn:
	-- bhp-seg-changed) and the HUB button's text (bhp-hubbtn-text-changed,
	-- after its -off grey). The icon's colour, not an edge of 2 px under the
	-- button: the segments' and the HUB button's own edges are set on every
	-- side, and the icon's colour is one rule [推測: whether orange reads on
	-- the chosen button's AccentMedium is for a game]
	local ORANGE = c4(okP and present.PLAN_ORANGE or { 1.00, 0.55, 0.10 })
	add("TextView!bhp-changed", { color = ORANGE })
	add("ToggleButtonGroup!bhp-seg-changed ToggleButton!checked ImageView", { color = ORANGE })
	add("ToggleButtonGroup!bhp-seg-changed ToggleButton!checked TextView", { color = ORANGE })
	add("TextView!bhp-hubbtn-text!bhp-hubbtn-text-changed", { color = ORANGE })
	-- a segment's button that cannot be pressed now (ui.lua segment,
	-- BHP-61): enabled for its tooltip, with the class disabled, grey as
	-- base greys a disabled one (builtin.css.lua 243-274: NeutralMedium
	-- ground, NeutralLight when it is the chosen one, its icon or word
	-- NeutralDark), written last so it wins over the kinds' white icon and
	-- the current card's ground [推測: whether the game ranks a rule by
	-- its classes or by its order; written so either way keeps it]
	add("ToggleButtonGroup!bhp-seg ToggleButton!unchecked!disabled", { backgroundColor1 = C.NeutralMedium })
	add("ToggleButtonGroup!bhp-seg ToggleButton!checked!disabled", { backgroundColor1 = C.NeutralLight })
	add(CUR_SEG .. "!disabled", { backgroundColor1 = C.NeutralMedium })
	-- (the mouse on it or pressing it: the same grey; the button is
	-- enabled, so base's :hover and :active would ground it as a pressable
	-- one)
	for _, st in ipairs({ ":hover", ":active" }) do
		add("ToggleButtonGroup!bhp-seg ToggleButton!unchecked!disabled" .. st, { backgroundColor1 = C.NeutralMedium })
		add("ToggleButtonGroup!bhp-seg ToggleButton!checked!disabled" .. st, { backgroundColor1 = C.NeutralLight })
		add(CUR_SEG .. "!disabled" .. st, { backgroundColor1 = C.NeutralMedium })
	end
	-- (the chosen one's icon keeps the chosen colour on its light grey, as
	-- before: that grey is not changed)
	add("ToggleButtonGroup!bhp-seg ToggleButton!unchecked!disabled ImageView", { color = C.NeutralDark })
	add("ToggleButtonGroup!bhp-seg ToggleButton!unchecked!disabled TextView", { color = C.NeutralDark })
	add("ToggleButtonGroup!bhp-seg-kind ToggleButton!unchecked!disabled ImageView", { color = C.NeutralDark })
	-- a Button that cannot be pressed now, with its reason in the tooltip
	-- (ui.lua partsButton's why, BHP-88): enabled for the tooltip,
	-- with the class disabled, grey as base greys a disabled one. Primary
	-- (路線を作る): NeutralDark ground, NeutralVeryDark icon and word
	-- (default.css.lua 91-101); secondary (1 編成増やす, 入れ替え): the
	-- border NeutralDark (default.css.lua 116-119), the icon and word
	-- NeutralDark (builtin.css.lua 268-275). The mouse on it or pressing it
	-- keeps that look: the Button is enabled, so base's :hover and :active
	-- would light it as a pressable one (builtin.css.lua 202-216,
	-- default.css.lua 81-90, 108-115)
	-- (on the mod's own classes only: bhp-wide is the tab's main button,
	-- bhp-ew the buttons beside values; another mod's Button with the
	-- classes primary and disabled is left alone)
	local PRIM, SEC = "Button!bhp-wide!primary!disabled", "Button!bhp-ew!secondary!disabled"
	for _, st in ipairs({ "", ":hover", ":active" }) do
		add(PRIM .. st, { backgroundColor1 = C.NeutralDark, borderColor = C.Invisible })
		add(SEC .. st, { borderColor = C.NeutralDark, backgroundColor1 = C.Invisible })
	end
	add(PRIM .. " Button::Layout TextView", { color = C.NeutralVeryDark })
	add(PRIM .. " Button::Layout ImageView", { color = C.NeutralVeryDark })
	add(SEC .. " Button::Layout TextView", { color = C.NeutralDark })
	add(SEC .. " Button::Layout ImageView", { color = C.NeutralDark })
	-- the lines tab's route bar and weight rows (spec 3.9, 11.36; the mock's
	-- sizes at the kit's 1.5 screen px a
	-- UI px). The bar: the group's colour square (14 x
	-- 14, a value: no border), its name, "経路" and the switch (a group of
	-- words, as option above), centred on the bar's line,
	-- GAP_TIGHT apart (the mock's 6), the name ROUTE_NAME_GAP more before
	-- "経路" (its 12 margin)
	local RNG = okS and section.ROUTE_NAME_GAP or 8
	add("R::Component!bhp-route-bar", { padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 }, gravity = { 0, 0.5 } })
	add("R::Component!bhp-route-bar > BoxLayout", { innerSpacing = { TIGHT, 0 } })
	add("R::Component!bhp-route-bar R::Component", { gravity = { 0, 0.5 } })
	add("TextView!bhp-route-text", { gravity = { 0, 0.5 } })
	add("R::Component!bhp-route-bar ToggleButtonGroup", { gravity = { 0, 0.5 } })
	add("R::Component!bhp-route-swatch", { size = { 14, 14 }, minSize = { 14, 14 }, maxSize = { 14, 14 },
		margin = { 0, 0, 0, 0 } })
	add("R::Component!bhp-route-name", { margin = { 0, RNG, 0, 0 }, padding = { 0, 0, 0, 0 } })
	-- (the name, on one line or more, and its pencil GAP_TIGHT after it)
	add("R::Component!bhp-route-name > BoxLayout", { innerSpacing = { TIGHT, 0 } })
	add("R::Component!bhp-route-words", { margin = { 0, 0, 0, 0 }, padding = { 0, 0, 0, 0 } })
	add("R::Component!bhp-route-words > BoxLayout", { innerSpacing = { 0, 0 } })
	-- the field in their place while the name is typed: a class per width
	-- (section.nameFieldWidth), as high as the small buttons beside it.
	-- Its look is base's TextInputField's
	if okS then
		local step = section.NAME_FIELD_STEP
		for w = math.floor((SMALL + TIGHT) / step) * step, section.NAME_FIELD, step do
			add("TextInputField!" .. section.nameFieldClass(w), { minSize = { w, SMALL }, maxSize = { w, -1 },
				margin = { 0, 0, 0, 0 }, gravity = { 0, 0.5 } })
		end
	end
	-- the weight rows over the map's top left: the ground of base's window
	-- over the map (the kit's window-surface-onmap, measured on the screen
	-- as base's window ground BaseDarkMedium at 0.9 over the map),
	-- padding the mock's 6 9 9 9, a row
	-- 4 below the one before (its 6), the icon 8 left of its levels (its
	-- 12). Each icon WEIGHT_ICON (the mock's s27, the kit's s18), white as
	-- the text there; on the chosen level BaseVeryDark (the kit's
	-- tf3-segment checked, as the kinds)
	local WI = okS and section.WEIGHT_ICON or 18
	add("R::Component!bhp-weights", { backgroundColor = c4(C.BaseDarkMedium, 0.9), padding = { 4, 6, 6, 6 },
		margin = { 0, 0, 0, 0 } })
	add("R::Component!bhp-weights > BoxLayout", { innerSpacing = { 0, 4 } })
	add("R::Component!bhp-weight-row", { padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 } })
	add("R::Component!bhp-weight-row > BoxLayout", { innerSpacing = { okS and section.GAP or 8, 0 } })
	add("R::Component!bhp-weight-item", { padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 }, gravity = { 0, 0.5 } })
	add("ImageView!bhp-weight-icon", with(box({ WI, WI }), { color = C.NeutralLightest }))
	-- (the levels' buttons have the padding of every BHP segment,
	-- PAD4 = 3 x 4, as the card's kinds since BHP-46; the mock's kit
	-- button has 8 each side, so each is about 8 narrower and 10 lower
	-- than the mock's: to be set against the mock B in the e2e's frame)
	local LV = okS and section.segMinSize("level") or { WI, WI }
	add("ToggleButtonGroup!bhp-seg-level ToggleButton", { minSize = LV })
	add("ToggleButtonGroup!bhp-seg-level ToggleButton ImageView", with(box({ WI, WI }), { color = C.NeutralLightest }))
	add("ToggleButtonGroup!bhp-seg-level ToggleButton!checked ImageView", { color = C.BaseVeryDark })
	-- (greyed while a build runs, as the kinds: after their white)
	add("ToggleButtonGroup!bhp-seg-level ToggleButton!unchecked!disabled ImageView", { color = C.NeutralDark })
	add("R::Component!bhp-swatch", { size = { 14, 14 }, minSize = { 14, 14 }, maxSize = { 14, 14 }, margin = { 4, 6, 0, 0 } })
	-- the swatch as base's colour chooser (ui.lua): as
	-- big as the square, its parts filling it as base's line window's
	-- colour bar has them (entity_window.css.lua "ColorChooserButton!color-bar
	-- *": a thin contour round the colour, no margin), not its 8 px high
	-- bar ("color-bar" itself is not used: its size is a bar's)
	-- The chooser sits inside a bhp-swatch box (ui.lua), which keeps the
	-- row's width (its size and margin) and is centred on the row as the
	-- plain square is. The chooser itself has no margin and fills the box.
	-- Alone in the row it was put at the row's top: its node 18 high (the
	-- square and margin 4) at the top of the row's 30, the plain one's 6
	-- lower (BHP-47 [計測: layoutrect, cy 403.5 against 409.5]).
	-- No stylesheet of base's or ours gave it a gravity [ソース: grep of
	-- base's gui]; base gives Button and ToggleButton {0, 0.5}
	-- (builtin.css.lua "Button, ToggleButton, ..."), and so does this rule,
	-- should the box be taller than the chooser
	add("ColorChooserButton!bhp-swatch-pick", { size = { 14, 14 }, minSize = { 14, 14 }, maxSize = { 14, 14 },
		margin = { 0, 0, 0, 0 }, padding = { 0, 0, 0, 0 }, gravity = { 0, 0.5 } })
	add("ColorChooserButton!bhp-swatch-pick *", { gravity = { -1, -1 }, margin = { 0, 0, 0, 0 }, padding = { 1, 1, 1, 1 },
		borderColor = C.Invisible, borderImage = { fileName = "::/gui/entity_window/design/collapsible_button_contour.tga",
			horizontal = { 0, 3, 9, 12 }, vertical = { 0, 3, 9, 12 } } })
	add("R::Component!bhp-c-excluded", { backgroundColor = { 0.23, 0.25, 0.29, 1 } })
	-- the stop list's waiting people's column (spec 3.6 11b, ui.lua
	-- waitView): the icon's room on a row whose number is the dash or none,
	-- the room of a stop row's locate after the total (no ↑ ↓ since spec
	-- 11.26 11a), and the total with that room as one part whose gap is the
	-- stop rows' tight one, so the total stands under the column. The
	-- numbers' right ends line up by their U+2007 padding (section.waitText)
	local PIW = okS and section.PERSON_ICON or 12
	add("R::Component!bhp-person-room", { size = { PIW, 1 }, minSize = { PIW, 1 }, maxSize = { PIW, 1 } })
	add("TextView!bhp-wait-num", { textAutoWrap = false })
	-- (and the terminal column's room right of the locate, spec 11.47
	-- stage 2: section.WAIT_AFTER = locate, the tight gap, the terminal)
	local WA = okS and section.WAIT_AFTER or (SMALL + 4 + SMALL)
	add("R::Component!bhp-wait-after", { size = { WA, 1 }, minSize = { WA, 1 }, maxSize = { WA, 1 } })
	-- a stop row's terminal button's room when it has none (ui.lua: no
	-- game line, not on it now, one platform), so the columns stay
	add("R::Component!bhp-term-none", { size = { SMALL, SMALL }, minSize = { SMALL, SMALL }, maxSize = { SMALL, SMALL } })
	-- the small menu of a row with two stops of its line (terminal.lua,
	-- ui.lua BhpTermMenu) in base's PopoverWindow: base's Window!popover is
	-- 440 wide (popover_react_util.css.lua 14-17 [ソース]), for its
	-- dialogs; the menu as wide as its widest line, the content's padding
	-- 8 as base's popover dialog (ibid. 24-26), the lines GAP_TIGHT apart,
	-- each as wide as the menu, a stop row's height
	local GT = okS and section.GAP_TIGHT or 4
	-- opaque, as base's line manager popovers (Window!select-terminal
	-- BaseLight, AccentLight border: line_vehicle_mgmt.css.lua 982-1001
	-- [ソース 40464]): with a class of BHP's own only, the window took the
	-- ground every Window gets (BaseDarkMedium at 0.9, builtin.css.lua 16),
	-- and the map and text under it showed through. Here, not on each
	-- menu: the vehicle row's menu carries this class too, so the two keep
	-- one look
	add("Window!popover!bhp-term-menu", { size = { -1, -1 }, backgroundColor1 = C.BaseLight,
		borderColor = C.AccentLight })
	-- the vehicle row's menu (vehmenu.lua WINDOW_CLASS): down from the
	-- name's bottom left, as base's line manager popovers
	-- (Window!management!popover anchorPoint 0, 0 [ソース 40464]); the
	-- anchor set here too, not left to that sheet. Its ground and border
	-- are bhp-term-menu's, above
	add("Window!popover!bhp-vehmenu", { anchorPoint = { 0, 0 } })
	-- no title bar: the menu has no title to give, and base's
	-- PopoverWindow hands its Window the windowTitle as is
	-- (popover_react_util.tl 35 [ソース 40444, 40460]). With none, "Name"
	-- (名前) shows large over the lines (BHP-102 [計測]); that it
	-- is the preview of the Window's title edit field (Window::Title >
	-- Preview) is a guess: the C++ side is not read [推測]. Base's own
	-- popovers that show none hide the
	-- bar the same way (line_vehicle_mgmt.css.lua 978
	-- "Window!management!popover Window::TitleBar" [ソース])
	add("Window!popover!bhp-term-menu Window::TitleBar", { visibility = "none" })
	add("Window!popover!bhp-term-menu Window::Content", { padding = { 8, 8, 8, 8 } })
	add("R::Component!bhp-term-menu > BoxLayout", { innerSpacing = { 0, GT } })
	add("Button!bhp-term-item", { minSize = { 120, SMALL }, gravity = { -1, -1 } })
	-- the map's right-click menus (spec 11.80, ui.lua BhpMapMenu; the agreed
	-- mock's sizes at 1.5 screen px a UI px): the ground and border of the
	-- menu above, opaque, on the card's pictures (no window here: the menu
	-- lies on the map), 250 wide with its padding, wider for a longer line
	add("R::Component!bhp-menu", { padding = { 6, 6, 6, 6 }, margin = { 0, 0, 0, 0 }, backgroundImage1 = SURFACE,
		backgroundColor1 = C.BaseLight, borderImage = CONTOUR, borderColor = C.AccentLight, minSize = { 238, -1 } })
	add("R::Component!bhp-menu > BoxLayout", { innerSpacing = { 0, 0 } })
	-- its head: the name, the groups the stop is in under it, the × at the
	-- right end by the name's line
	add("R::Component!bhp-menu-head", { padding = { 2, 3, 4, 6 }, margin = { 0, 0, 0, 0 }, gravity = { -1, 0 } })
	add("R::Component!bhp-menu-head > BoxLayout", { innerSpacing = { GAP, 0 } })
	add("R::Component!bhp-menu-head > BoxLayout > *", { gravity = { 0, 0 } })
	add("R::Component!bhp-menu-head > BoxLayout > R::Component!bhp-spacer", { gravity = { -1, 0 } })
	add("R::Component!bhp-menu-title", { padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 } })
	add("R::Component!bhp-menu-title > BoxLayout", { innerSpacing = { 0, 2 } })
	add("TextView!bhp-menu-name", { color = C.NeutralLightest, fontWeight = "Medium" })
	add("TextView!bhp-menu-note", { color = C.NeutralLight, gravity = { 0, 0.5 } })
	add("R::Component!bhp-menu-groups", { padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 } })
	add("R::Component!bhp-menu-groups > BoxLayout", { innerSpacing = { 10, 0 } })
	add("R::Component!bhp-menu-group", { padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 } })
	add("R::Component!bhp-menu-group > BoxLayout", { innerSpacing = { TIGHT, 0 } })
	add("R::Component!bhp-menu-swatch", { size = { 10, 10 }, minSize = { 10, 10 }, maxSize = { 10, 10 },
		padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 }, gravity = { 0, 0.5 } })
	-- the lines in it: as wide as the menu (bhp-sep is the card's width)
	add("R::Component!bhp-menu-sep", { size = { -1, 1 }, minSize = { -1, 1 }, maxSize = { -1, 1 }, gravity = { -1, 0 },
		margin = { 4, 2, 4, 2 }, backgroundColor = C.BaseVeryLight })
	-- a row: base's Button as it is (its border shows with the mouse on it),
	-- as wide as the menu, its icon and text from the left (base centres a
	-- button's content, builtin.css.lua Button::Layout > *)
	add("Button!bhp-menu-item", { padding = { 4, 6, 4, 6 }, margin = { 0, 0, 0, 0 }, gravity = { -1, 0 } })
	add("Button!bhp-menu-item Button::Layout > *", { gravity = { 0, 0.5 } })
	add("Button!bhp-menu-item Button::Layout > R::Component > BoxLayout", { innerSpacing = { GAP, 0 } })
	add("Button!bhp-menu-item ImageView", with(box({ SMALL_ICON, SMALL_ICON }), { gravity = { 0, 0.5 } }))
	add("R::Component!bhp-menu-words", { padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 }, gravity = { 0, 0.5 } })
	add("R::Component!bhp-menu-words > BoxLayout", { innerSpacing = { TIGHT, 0 } })
	-- one that cannot be pressed now (ui.lua partsButton's why): grey as the
	-- secondary buttons above, no border with the mouse on it
	for _, st in ipairs({ "", ":hover", ":active" }) do
		add("Button!bhp-menu-item!disabled" .. st, { borderColor = C.Invisible, backgroundColor1 = C.Invisible })
	end
	add("Button!bhp-menu-item!disabled Button::Layout TextView", { color = C.NeutralDark })
	add("Button!bhp-menu-item!disabled Button::Layout ImageView", { color = C.NeutralDark })
	-- a waypoint row's × (spec 11.30, ui.lua) on a row the next build
	-- takes off: the room it would take, as high as it (the row stays a
	-- stop row's height, section.SMALL)
	add("R::Component!bhp-wp-xnone", { size = { SMALL, SMALL }, minSize = { SMALL, SMALL }, maxSize = { SMALL, SMALL } })
	add("R::Component!bhp-wait-tail", { padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 } })
	add("R::Component!bhp-wait-tail > BoxLayout", { innerSpacing = { TIGHT, 0 } })
	-- a stop row dragged in a group's stop list (spec 11.23, ui.lua
	-- StopRow): base's line manager's values (line_vehicle_mgmt.css.lua
	-- 1751-1759): the taken row AccentLight at transparency.Medium (0.5),
	-- the line where it goes 2 px of AccentVeryLight. The row's recipe
	-- stretches across the card as the plain rows do (bhp-srow's gravity)
	add("R::BhpStopRow", { gravity = { -1, 0 }, margin = { 0, 0, 0, 0 }, padding = { 0, 0, 0, 0 } })
	add("FloatingLayout!bhp-dnd-float", { padding = { 0, 0, 0, 0 } })
	-- the row a stop's or a vehicle's window opened the planner for
	-- (ui.lua, controls.markRow): base's line manager's chosen row,
	-- NeutralLight at 0.25 (line_vehicle_mgmt.css.lua 488-494). Before the
	-- taken row's, so a row dragged shows as taken (the colour is a first
	-- choice, to be looked at in the game). backgroundColor, not
	-- backgroundColor1: a part with no picture draws no backgroundColor1
	add("R::Component!bhp-row-mark", { backgroundColor = c4(C.NeutralLight, 0.25) })
	add("R::Component!bhp-dnd-grabbed", { backgroundColor = c4(C.AccentLight, 0.5) })
	add("R::Component!bhp-dnd-guide-on", { size = { -1, 2 }, backgroundColor = c4(C.AccentVeryLight) })
	-- the occupancy record's field (spec 11.40 5, ui.lua recordField): in
	-- the open list's ground (bhp-card-sub),
	-- its head line, then per row of legs a row of shares over a row of
	-- the stops' tags and the legs' cells in turn, the waiting people's row
	-- under. "share" (model.recordBars): the row stretches (gravity -1);
	-- the leg cells are one width, what the key and the tags leave a leg
	-- (bhp-reclegw-<w>, section.recordLegWidth; before BHP-87 they
	-- stretched, evenly while they held alike [計測: 25.0-25.5 at 7 legs]
	-- but not a shorter row's); the bar
	-- stretches across its cell. "fixed":
	-- the cells and bars REC_BAR_FIXED_W_PROVISIONAL wide. The key, the
	-- tags and their rooms are as wide as one of the bhp-recw-<w> classes
	-- (section.recordKeyWidth, recordTagWidth: sized to their texts)
	local RMIN = okS and section.REC_BAR_MIN or 16
	local RFIX = okS and section.REC_BAR_FIXED_W_PROVISIONAL or 32
	local RH = okS and section.REC_BAR_H or 10
	local RICON = okS and section.REC_KEY_ICON or 18
	local function flat(t) return with({ padding = { 0, 0, 0, 0 }, margin = { 0, 0, 0, 0 } }, t or {}) end
	add("R::Component!bhp-rec > BoxLayout", { innerSpacing = { 0, 2 } })
	add("R::Component!bhp-recrow", flat({ gravity = { -1, 0 } }))
	add("R::Component!bhp-recrow > BoxLayout", { innerSpacing = { TIGHT, 0 } })
	add("R::Component!bhp-recrow-fixed", flat())
	add("R::Component!bhp-recrow-fixed > BoxLayout", { innerSpacing = { TIGHT, 0 } })
	add("R::Component!bhp-reckey", flat({ gravity = { 0, 0.5 } }))
	add("R::Component!bhp-reckey > BoxLayout", { innerSpacing = { 0, 2 } })
	add("ImageView!bhp-reckey-icon", with(box({ RICON, RICON }), { gravity = { 0, 0.5 } }))
	add("TextView!bhp-reckey-word", flat({ textAutoWrap = false, gravity = { 0, 0.5 } }))
	add("R::Component!bhp-rectag", flat({ gravity = { 0, 0.5 } }))
	add("R::Component!bhp-rectag-room", flat())
	-- (up to the key's own cap, section.REC_KEY_W_MAX: the tags stop at
	-- REC_W_MAX)
	for w = okS and section.REC_W_MIN or 18, okS and math.max(section.REC_W_MAX, section.REC_KEY_W_MAX or 0) or 48,
		okS and section.REC_W_STEP or 2 do
		add("R::Component!bhp-recw-" .. w, { minSize = { w, 0 }, maxSize = { w, -1 } })
	end
	-- a shared leg cell's width: one of the bhp-reclegw-<w> classes, the
	-- same in every leg cell of a field, whatever it holds
	-- (section.recordLegWidth, BHP-87; an out-and-back's "折り返し" cell
	-- over the empty columns, up to the row's width); no size on
	-- bhp-recleg too, so no two rules give the cell one. Gravity 0 as the
	-- tags' columns (bhp-recw-<w>, minSize = maxSize, laid at their width
	-- [計測 layoutrect rectag1]), not -1: the cell keeps its width
	add("R::Component!bhp-recleg", flat({ gravity = { 0, 0.5 } }))
	for w = RMIN, okS and section.REC_LEG_W_MAX or 420 do
		add("R::Component!bhp-reclegw-" .. w, { minSize = { w, 0 }, maxSize = { w, -1 } })
	end
	add("R::Component!bhp-recleg-fixed", flat({ minSize = { RFIX, 0 }, maxSize = { RFIX, -1 }, gravity = { 0, 0.5 } }))
	add("R::Component!bhp-recleg > BoxLayout", { innerSpacing = { TIGHT, 2 } })
	add("R::Component!bhp-recleg-fixed > BoxLayout", { innerSpacing = { TIGHT, 2 } })
	-- a leg's bar (an out-and-back's cell holds two)
	add("R::Component!bhp-recbarline", flat({ gravity = { -1, 0.5 } }))
	add("R::Component!bhp-recbarline > BoxLayout", { innerSpacing = { TIGHT, 0 } })
	-- the bar's ground: BaseVeryLight, the ground of base's vehicle
	-- window's passengers bar ([計測 #424c58]; option
	-- C of the bar ground mock). base's
	-- ProgressBar's own BaseVeryDark (builtin.css.lua 1587-1595) was hardly told
	-- from the field's BaseDark
	add("ProgressBar!bhp-recbar", { minSize = { okS and section.REC_BAR_LEAST or 8, RH }, maxSize = { -1, RH },
		margin = { 0, 0, 0, 0 }, gravity = { -1, 0.5 }, backgroundColor1 = C.BaseVeryLight })
	add("ProgressBar!bhp-recbar-fixed", with(box({ RFIX, RH }), { gravity = { 0, 0.5 }, backgroundColor1 = C.BaseVeryLight }))
	-- the bands of a leg's share (spec 11.40 補った点 "欄の帯の色" 【仮】:
	-- the bar's fill, base's ProgressBar color [ソース: builtin.css.lua
	-- 1587 (build 40459), entity_window.css.lua 425-443; not seen in the
	-- game yet: E3's frame]); a vehicle row's bar the same (bhp-vehbar-*,
	-- model.recordBand)
	for _, b in ipairs({ { "positive", C.Positive }, { "warning", C.Warning }, { "negative", C.Negative } }) do
		add("ProgressBar!bhp-recbar-" .. b[1], { color = b[2] })
		add("ProgressBar!bhp-vehbar-" .. b[1], { color = b[2] })
	end
	add("TextView!bhp-recpct", flat({ textAutoWrap = false, textAlignment = { 0.5, 0.5 }, gravity = { -1, 0.5 } }))
	-- the waiting people's numbers, under the tags
	add("TextView!bhp-recwait", flat({ textAutoWrap = false, textAlignment = { 0.5, 0.5 }, gravity = { -1, 0.5 } }))
	-- the head's "記録が止まっています" (spec 11.40 8: the player can load
	-- again, so yellow, Warning 【仮】); the other notes grey (bhp-note)
	add("TextView!bhp-rec-warn", { color = C.Warning })
	-- the head wraps within the field (its notes' sentences are longer
	-- than the field at the medium and large fonts)
	add("TextView!bhp-rechead", { textAutoWrap = true, maxSize = { okS and section.SUB_INNER or 420, -1 } })
	-- an out-and-back's "折り返し" by its last stop
	add("TextView!bhp-recturn", flat({ textAutoWrap = false, gravity = { -1, 0.5 } }))
	add("TextView!bhp-recturn-end", flat({ textAutoWrap = false, gravity = { -1, 0.5 }, textAlignment = { 1, 0.5 } }))
	return result
end
