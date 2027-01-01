-- Bus Hub Planner: the measures of a group's section (the card on the
-- planner's right side), with no game API, so the unit tests can check them.
-- The section follows the agreed mock and the base game's UI: a
-- ContentCard with the group's name as its heading, rows
-- of icon + number, Segmented Controls for bus / tram and the three kinds.
--
-- Sizes are logical pixels (the game's CSS values; the screen shows them
-- x 1.5 at a UI scale of 1.5), at the player's font setting "small" (body
-- 14, annotation 12, headline 16: font_scaling.css.lua). medium and large
-- make the text, not the buttons, bigger; they are not covered here.
local present = require "hummer_bus_hub_planner::/gui/bus_hub_planner/present.lua"

local section = {}

-- The side panel: base's TabWidget, as wide as SIDE; inside each tab a
-- ScrollArea of the cards and the tab's foot. It was 396, and a row ran
-- past it: the English "1.1 km" at the right end showed as "1.1 kr"
-- (BHP-18). The rows below are worked out for the widest English text, and
-- SIDE is what they need (rowWidths, tests/run.lua).
section.SIDE = 480
-- the tab's content keeps base's padding, 8 on each side (TabWidget::Content,
-- builtin.css.lua:1017-1028): the tab's inside
section.TAB_PAD = 8
section.TAB_INNER = section.SIDE - 2 * section.TAB_PAD
-- the room the ScrollArea's vertical bar keeps at the right of the
-- sections: base's bar, 8 wide (builtin.css.lua:1632-1637), and the gap of
-- 4 the agreed mock (drawn in screen
-- px: its bar 12 and gap 6 are 8 and 4) has before it, so a section never
-- reaches under the bar, shown or not
section.SCROLL_BAR = 12
-- the card's padding { top, right, bottom, left }: base's card-formatting
-- (content_card.css.lua:54-57)
section.CARD_PAD = { 6, 10, 6, 10 }
-- the card's outer width (its padding in it) and the width inside its
-- padding. A size in the game's CSS is the box inside the padding: a
-- padding adds to it (the ActionButtonBar: size 24,
-- padding 4, measured 32). So the card's CSS size is INNER, not CARD: as
-- CARD it was CARD + 20 wide, 4 past the scroll's 464, under the bar and
-- with a horizontal bar
section.CARD = section.TAB_INNER - section.SCROLL_BAR
section.INNER = section.CARD - section.CARD_PAD[2] - section.CARD_PAD[4]
-- an open list (stops, vehicles) inside the card: its padding left + right;
-- its outer width is INNER, its CSS size SUB_INNER (as the card's)
section.SUB_PAD = 6
section.SUB_INNER = section.INNER - 2 * section.SUB_PAD

-- The outer width of a box whose CSS rule is r ({ minSize/maxSize/size,
-- padding }): its size and its padding left + right (nil when no width is
-- set). The unit tests check every box with a width in a tab's scroll
-- against what the scroll shows (TAB_INNER less SCROLL_BAR).
function section.outerWidth(r)
	if type(r) ~= "table" then return nil end
	local sz = r.maxSize or r.size or r.minSize
	local w = type(sz) == "table" and sz[1] or nil
	if type(w) ~= "number" or w < 0 then return nil end
	local p = type(r.padding) == "table" and r.padding or { 0, 0, 0, 0 }
	return w + (p[2] or 0) + (p[4] or 0)
end

section.FONT = { headline = 16, body = 14, annotation = 12 }
-- The three text sizes at each of the player's font settings (base's
-- font_scaling.css.lua: font-scale-headline, -body, -annotation under
-- !font-small, !font-medium, !font-large [ソース, build 40456]). FONT above
-- is "small". The rows whose text sets a width (a stop row's name, a line
-- row) take the sizes of the setting the game runs with (section.fonts),
-- since an e2e (en, large: an excluded stop's row ran
-- past its list, a line row past its card).
section.FONT_SCALES = {
	small = { headline = 16, body = 14, annotation = 12 },
	medium = { headline = 19, body = 17, annotation = 15 },
	large = { headline = 21, body = 19, annotation = 17 },
}
-- The setting's name ("small", "medium", "large") from what
-- api.util.getFontScaleClass() returns (or getAppConfig().fontScaleClass,
-- read.fontScale): the enum's value (enum: base's
-- api.type.enum.FontScaleClass, { Small, Medium, Large }), or its number
-- when no enum is given (Small 0, Medium 1, Large 2 [計測,
-- build 40456]). Anything else (nil: the call is not in this
-- build, or it failed) is "small", the sizes the rows had before.
function section.fontScaleName(v, enum)
	if v == nil then return "small" end
	if type(enum) == "table" then
		if v == enum.Large then return "large" end
		if v == enum.Medium then return "medium" end
		if v == enum.Small then return "small" end
	end
	if v == 2 then return "large" end
	if v == 1 then return "medium" end
	return "small"
end
-- The sizes { headline, body, annotation } at a setting's name; small for
-- an unknown one.
function section.fonts(scale)
	return section.FONT_SCALES[scale] or section.FONT_SCALES.small
end
-- a heading's name is cut to this, so base's heading line beside it (a
-- 300 wide texture whose shrinking is not known [推測]) keeps some room
section.HEADING_TEXT = section.INNER - 120
-- what the build button has for its sentence: as narrow as it gets (CARD
-- wide, when the whole side scrolls) less its icon, their gap and its
-- padding, about 48 [推測]
section.BUILD_LABEL = section.CARD - 48
-- the space between the parts of a row: 8 between a row's groups (base's
-- IconAndLabelWidget innerSpacing, the kit's tf3-gap-icon), 4 inside a
-- button and between the buttons of row 3 (Button::Layout innerSpacing,
-- tf3-gap-inner)
section.GAP = 8
section.GAP_TIGHT = 4
-- a button's padding { top, right, bottom, left }: base's
-- EntityWindowContent Button {3,4,3,4} (entity_window.css.lua:74-86), the
-- mock's "ew" buttons; bhp.css.lua sets it from here. BUTTON_PAD is its
-- left + right, BUTTON_PAD_V (below) its top + bottom.
section.BUTTON_PADDING = { 3, 4, 3, 4 }
section.BUTTON_PAD = section.BUTTON_PADDING[2] + section.BUTTON_PADDING[4]
-- base's small button (the stock window's), 24 x 24 with no padding
-- (entity_window_util.css.lua:404-417); its icon is drawn 18 (the kit's s18)
section.SMALL = 24
section.SMALL_ICON = 18
-- the place of the icon before a consist list: the icon and 2 around it, for
-- the ground of the current group's (spec 11.93)
section.CONSIST_ICON = section.SMALL_ICON + 4
-- the trams' button beside it, as wide as the row (the buses' list leaves room
-- for its "+"); its content's width, in the group list (inScroll) a section's;
-- its pictures: their height, the room they take at most
section.CONSIST_PAD = 8
section.CONSIST_PIC = 18
section.CONSIST_PICS = 150
function section.consistButtonRoom(inScroll)
	return (inScroll and section.CARD or section.TAB_INNER) - section.CONSIST_ICON - section.GAP_TIGHT - 2 * section.CONSIST_PAD
end
-- the HUB button on a group's section: the map's
-- HUB tag (geometry.HUB_TAG 36 x 20, font 11) made smaller, no padding, so
-- it stays within the row's 24 high small buttons [the size is chosen
-- here, not the kit's]
section.HUB_BUTTON = { 30, 18 }
section.HUB_FONT = 10

-- the colour square of a group
section.SWATCH = 14
section.SWATCH_MARGIN = 6
-- a bar in a vehicle row (§15): 70 x 10, margin 2 on each side (6
-- before the vehicle's name became a button, 2026-12-12: the row's parts
-- are GAP_TIGHT apart besides, and the worst row went past its list at
-- the large font)
section.BAR = 70
section.BAR_MARGIN = 2
-- the stop number column of a stop row ("H", "12")
section.NUM = 20
-- the grip left of a stop row (spec 3.6, 11.26 11a): base's line
-- manager's regDragGrip, drawn in a column of its squareButtonSize 20
-- (line_vehicle_mgmt.css.lua 28, 1680-1683 [ソース]); the rows that cannot
-- be taken keep the column empty
section.GRIP = 20
-- a segment button's height (§15.1: minSize {W, 24}); a group of taller
-- icons is as high as its icon and the button's padding top + bottom
-- (segHeight)
section.SEG_HEIGHT = 24
section.BUTTON_PAD_V = section.BUTTON_PADDING[1] + section.BUTTON_PADDING[3]

-- The icons, all base game textures (as chosen for the
-- mock): name = { path, size }. size is the texture's own (the @2x file's
-- width / 2), which base draws when no size is set.
-- A value that is not read (the waiting people of a stop not on the game's
-- line yet): an en dash alone, grey (bhp-note), no
-- unit word. The dash is in the game's font's list; its look on the screen
-- is not measured [ソース]
section.NO_VALUE = "\226\128\147"

section.ICON = {
	manager = { "::/gui/hud/icons/line_vehicle_manager.tga", 24 },
	bus = { "::/gui/line_vehicle_mgmt/icons/vehicle_bus_18.tga", 18 },
	tram = { "::/gui/line_vehicle_mgmt/icons/vehicle_tram_18.tga", 18 },
	-- the bus / tram switch of a group's first row: base's HUD bus and tram
	-- (48 px @2x, drawn 24), so they are as large as the kinds' and the
	-- stops button's 24 beside them (the icons of the
	-- first row differed in size before). The vehicle rows keep the 18 ones above
	-- (their width is counted against INNER)
	mode_bus = { "::/gui/hud/icons/vehicle_bus.tga", 24 },
	mode_tram = { "::/gui/hud/icons/vehicle_tram.tga", 24 },
	stops = { "::/gui/line_vehicle_mgmt/icons/line_stations.tga", 24 },
	open = { "::/gui/line_vehicle_mgmt/icons/down_thin.tga", 12 },
	close = { "::/gui/line_vehicle_mgmt/icons/up_thin.tga", 12 },
	minus = { "::/gui/line_vehicle_mgmt/icons/minus.tga", 24 },
	add = { "::/gui/line_vehicle_mgmt/icons/add.tga", 20 },
	-- a line row's frequency: base's line window's stopwatch, as its value
	-- (spec 11.39; line_eow.script.tl 72 [ソース]), the size of watch below
	headway = { "::/gui/entity_window/icons/symbol_stop_watch.tga", 24 },
	occupancy = { "::/gui/entity_window/icons/passengers.tga", 24 },
	alert = { "::/gui/line_vehicle_mgmt/icons/alert_18.tga", 18 },
	locate = { "::/gui/line_vehicle_mgmt/icons/symbol_locate.tga", 24 },
	-- a stop row's "Select Terminals" (spec 11.47 stage 2): base's stop
	-- row's own (manager_window.tl rowSelectTerminals, 6501 in 40444, 6527
	-- in 40460 [ソース])
	terminal = { "::/gui/line_vehicle_mgmt/icons/indicator_terminal_20.tga", 20 },
	-- the pencil after the group's name in the bar over the map: base's
	-- line manager's rowRename (manager_window.tl 6523)
	rename = { "::/gui/line_vehicle_mgmt/icons/symbol_pencil_20.tga", 20 },
	-- a stop row's grip (spec 11.26 11a): base's regDragGrip
	-- (manager_window.tl 6525; drag_vertical_20@2x.tga, 40 px, in
	-- base/_content.json [ソース])
	grip = { "::/gui/line_vehicle_mgmt/icons/drag_vertical_20.tga", 20 },
	-- the order row's "Reorder as recommended" (spec 3.6): base's vehicle
	-- store's sort button (vehicle_store_window.tl 2034) [ソース]. It drew
	-- symbol_arrows_refresh before, base's Replace picture and BHP's own
	-- replace below (it looked the same as the one for
	-- replacing). base/_content.json has the @2x name only (2322
	-- bytes: 48 px if 8-bit grey as base's gui pictures, as the refresh one
	-- of the same size [推測]), written without it as base's own code does
	sort = { "::/gui/line_vehicle_mgmt/icons/sorting_bars_ascending.tga", 24 },
	-- a line row's "1 編成増やす" and "入れ替え": base's line manager's own
	-- (manager_window.tl 6534-6535, abDuplicate and abReplace) [ソース]
	copy = { "::/gui/line_vehicle_mgmt/icons/symbol_square_copy.tga", 24 },
	replace = { "::/gui/line_vehicle_mgmt/icons/symbol_arrows_refresh.tga", 24 },
	reverse = { "::/gui/line_vehicle_mgmt/icons/symbol_arrow_reverse.tga", 24 },
	town = { "::/gui/menu/icons/map_town.tga", 24 },
	-- the stops tab's label's second number (spec 11.41: the
	-- people living in range, then the people bound for its industries): base's industry building
	-- (gui/entity_window/icons/building_industry@2x.tga in base/_content.json,
	-- build 40459; the kit's i-building_industry) [ソース]
	industry = { "::/gui/entity_window/icons/building_industry.tga", 24 },
	-- base's finance window's tram track. Under game_mechanics, not gui:
	-- base's own GUI draws an icon from there (construction_react_util.tl,
	-- "::/game_mechanics/company/icons/lootbox_closed.tga") [ソース], so the
	-- path form loads; whether it does for this file is to be seen in the
	-- e2e frame [推測]. No game call says whether a texture exists, so a
	-- path found unreadable goes into UNREADABLE (below) and the row keeps
	-- its text without the icon.
	track = { "::/game_mechanics/finance/icons/infrastructure_tram_tracks.tga", 24 },
	-- the stops tab: the stops in the plan, the Place stops button (the
	-- tabs mock's building_stations, base's station windows' icon)
	stations = { "::/gui/entity_window/icons/building_stations.tga", 24 },
	-- the map's marks of the harbours and the airports (spec 11.81): the
	-- same pictures of base's finance window as building_stations is there,
	-- as large (2322 bytes @2x as it [ソース: base/_content.json 40464])
	harbour = { "::/game_mechanics/finance/icons/building_harbors_waves.tga", 24 },
	airport = { "::/game_mechanics/finance/icons/building_airports.tga", 24 },
	-- the lines tab's Build lines button (base's line manager's new line)
	lineplus = { "::/gui/line_vehicle_mgmt/icons/line_plus.tga", 24 },
	-- the three kinds, as icons:
	-- BHP's own pictures, not base's (the kit's i-bhp_kind_*,
	-- bhp_kind_*@2x.tga). 48 px @2x drawn 24, as the kit sets them. Named with
	-- @2x as AoM names its own pictures
	-- (hummer_age_of_mobility::/features/aom_window/aom_logo@2x.tga),
	-- the form known to load from a mod; rows stored bottom-up as base's
	-- icons are (the source files are top-down, flipped when copied in)
	kind_p2p = { "hummer_bus_hub_planner::/gui/bus_hub_planner/icons/bhp_kind_outback@2x.tga", 24 },
	kind_loop1 = { "hummer_bus_hub_planner::/gui/bus_hub_planner/icons/bhp_kind_loop@2x.tga", 24 },
	kind_loop = { "hummer_bus_hub_planner::/gui/bus_hub_planner/icons/bhp_kind_loop2@2x.tga", 24 },
	-- a loop both ways' line rows lead with their direction (spec 3.6,
	-- 11.39: the directions as icons):
	-- clockwise the one-way loop's picture, anticlockwise the same picture
	-- mirrored left to right, a file of its own (tests/test_icons.py checks
	-- it is lane_cw's rows reversed), not flipped in the game
	lane_cw = { "hummer_bus_hub_planner::/gui/bus_hub_planner/icons/bhp_kind_loop@2x.tga", 24 },
	lane_ccw = { "hummer_bus_hub_planner::/gui/bus_hub_planner/icons/bhp_kind_loop_ccw@2x.tga", 24 },
	-- the row beside the tabs (spec 11.14): the coverage, the kit's picture
	-- of three overlapping discs (the kit's i-bhp_coverage,
	-- bhp_coverage@2x.tga, already stored bottom-up as base's icons are, so
	-- copied as it is), and the people, base's town window's people
	-- (town_eow.script.tl)
	coverage = { "hummer_bus_hub_planner::/gui/bus_hub_planner/icons/bhp_coverage@2x.tga", 24 },
	people = { "::/gui/entity_window/icons/symbol_person_multiple.tga", 24 },
	-- the excluded stop's × (the legend's and the map's): base's window
	-- close (construction.tl 2534) [ソース]
	x = { "::/gui/builtin/window/icons/symbol_close_18.tga", 18 },
	-- a number of people (spec 11.26 3a, 3b; 11b's waiting people use it
	-- too): base's game bar's person (game_bar_display_transported.script.tl
	-- 36 [ソース]; the kit's i-symbol_person), drawn white beside the number
	-- (ui.lua personNumber, bhp.css.lua bhp-person-icon)
	person = { "::/gui/construction/menu/symbol_person.tga", 24 },
	-- Undo and Redo under the map, icons only (spec 11.26 4, 5a): base's
	-- node editor's (gui/node_editor/icons/undo@2x.tga, redo@2x.tga, 48 px
	-- [ソース: base/_content.json, the mock's undo.png])
	undo = { "::/gui/node_editor/icons/undo.tga", 24 },
	redo = { "::/gui/node_editor/icons/redo.tga", 24 },
	-- the planner's settings (spec 11.90): base's gear, 28 at @2x, drawn 24
	gear = { "::/gui/main/icons/symbol_gear_28.tga", 24 },
	-- the rows of the map's right-click menus (spec 11.80; with add,
	-- lineplus, stations and undo above), each drawn SMALL_ICON: all base's,
	-- in base/_content.json as @2x.tga [ソース 40456-40464]
	move = { "::/gui/line_vehicle_mgmt/icons/symbol_arrows_left_right.tga", 24 },
	only = { "::/gui/entity_window/icons/circle_check.tga", 24 },
	quit = { "::/gui/builtin/window/icons/symbol_quit_arrow_right.tga", 24 },
	exclude = { "::/gui/construction/build_control/symbol_x_20.tga", 20 },
	trash = { "::/gui/line_vehicle_mgmt/icons/symbol_trash_bin_20.tga", 20 },
	-- the lines tab's weight rows (spec 3.9, 11.36): the items' icons and
	-- the levels' icons, each drawn WEIGHT_ICON (the mock's s27 screen px, the
	-- kit's s18), not their textures' own 24 (48 px @2x); bhp.css.lua sizes
	-- them. The items and 弱・中 are base's (the kit's icons/README.md:
	-- build_mode_street_curve, symbol_noise, symbol_arrow_reverse, prio_high,
	-- prio_very_high, the paths base's own code names:
	-- construction_react_util.tl 1731, line.tl 26-27 [ソース]); 無視 (a
	-- prohibition sign) and 強 (three arrows, base's prio_high three times) are
	-- BHP's own, the mock's PNGs stored as the kinds'
	-- (8-bit grey, its value the PNG's alpha, rows bottom-up)
	w_turn = { "::/gui/construction/street_builder/build_mode_street_curve.tga", 18 },
	w_homes = { "::/gui/line_vehicle_mgmt/icons/symbol_noise.tga", 18 },
	w_hub = { "::/gui/entity_window/icons/symbol_arrow_reverse.tga", 18 },
	-- a tram group's fourth row (spec 3.9, 11.44): the picture of track
	-- above
	w_track = { "::/game_mechanics/finance/icons/infrastructure_tram_tracks.tga", 18 },
	lv_0 = { "hummer_bus_hub_planner::/gui/bus_hub_planner/icons/bhp_prohibit@2x.tga", 18 },
	lv_1 = { "::/gui/entity_window/icons/prio_high.tga", 18 },
	lv_2 = { "::/gui/entity_window/icons/prio_very_high.tga", 18 },
	lv_3 = { "hummer_bus_hub_planner::/gui/bus_hub_planner/icons/bhp_prio_3@2x.tga", 18 },
}
-- the size the weight rows' icons are drawn (ICON above: w_*, lv_*)
section.WEIGHT_ICON = 18
-- names of icons not to draw (a path the game cannot read): the row they
-- belong to shows its text only
section.UNREADABLE = {}

-- The path of an icon, nil when it is unknown or marked unreadable.
function section.icon(name)
	local i = section.ICON[name]
	if not i or section.UNREADABLE[name] then return nil end
	return i[1]
end

-- An excluded stop's × (base's window close, ICON.x) on its dark square:
-- the legend's swatch and the map's mark alike (the legend and
-- the map show the same thing). About X_SHARE of the square, rounded to
-- the whole px nearest to it whose margin is even all round (so the icon
-- sits in the square's very middle: 14 -> 10, margin 2; 16 -> 12, margin
-- 2). Returns the icon's size and the margin on each side.
section.X_SHARE = 0.7
function section.xMark(square)
	local want = square * section.X_SHARE
	local lo = square - 2 * math.ceil((square - want) / 2)
	local hi = lo + 2
	local px = (hi <= square and math.abs(hi - want) < math.abs(want - lo)) and hi or lo
	return px, (square - px) / 2
end

-- The icon's drawn width: the small buttons draw theirs SMALL_ICON.
function section.iconWidth(name)
	local i = section.ICON[name]
	if not i or section.UNREADABLE[name] then return 0 end
	return i[2]
end

-- The width a note's sentence wraps at: the card's inside less the icons
-- drawn before it in its row, each GAP_TIGHT from what follows (the row is
-- bhp-srow-tight). A row with two icons wrapping at one icon's width ran
-- past the card's right edge by about the second icon.
function section.noteWrapWidth(icons)
	local w = section.INNER
	for _, name in ipairs(icons or {}) do
		w = w - section.iconWidth(name) - section.GAP_TIGHT
	end
	return w
end

------------------------------------------------------------------------
-- text widths
------------------------------------------------------------------------

-- Lato Regular's advance widths of the ASCII characters 32..126, in 1/1000
-- of the font size, read from the game's locale/Lato2OFL/Lato-Regular.ttf
-- (hmtx through the cmap, 2026-11-29) [ソース]. Lato is the English
-- (and every Latin-script language's) font; Medium is within 1 % of these.
local LATO = { 256, 269, 370, 580, 580, 801, 712, 204, 267, 267, 425, 580, 227, 371, 236, 452,
	580, 580, 580, 580, 580, 580, 580, 580, 580, 580, 250, 261, 580, 580, 580, 447,
	836, 677, 646, 668, 760, 577, 565, 730, 763, 280, 422, 662, 513, 928, 763, 800,
	600, 800, 626, 542, 590, 735, 677, 1035, 649, 624, 602, 306, 452, 306, 580, 459,
	400, 497, 560, 477, 560, 528, 350, 520, 558, 240, 240, 508, 236, 822, 558, 567,
	560, 560, 364, 433, 358, 557, 516, 785, 498, 515, 452, 301, 250, 301, 580 }
-- Lato Regular's widths past ASCII (the same units, read the same way;
-- tests/fixtures/font_tables.json, made by tools/font_tables.py, 2026-12-18
-- [ソース]): Latin-1 and Latin Extended-A from U+00A0, Cyrillic from
-- U+0400, the quotation marks U+2018 to U+201E and the euro sign, so the
-- Latin-script languages and Russian are counted as Lato draws them. 0:
-- not counted here (U+00B7 · and U+00D7 × stay as before, so the English
-- and Japanese widths do not change; U+0487 is not in Lato).
local LATO_LATIN = {
	256, 252, 580, 580, 580, 580, 253, 495, 400, 831, 367, 429, 580, 371, 831, 400,
	414, 580, 334, 334, 400, 649, 700, 0, 400, 334, 402, 429, 734, 725, 742, 440,
	677, 677, 677, 677, 677, 677, 930, 668, 577, 577, 577, 577, 280, 280, 280, 280,
	768, 763, 800, 800, 800, 800, 800, 0, 800, 735, 735, 735, 735, 624, 598, 580,
	497, 497, 497, 497, 497, 497, 805, 478, 528, 528, 528, 528, 240, 240, 240, 240,
	566, 558, 567, 567, 567, 567, 567, 580, 566, 557, 557, 557, 557, 515, 560, 515,
	677, 497, 677, 497, 676, 497, 668, 477, 668, 477, 668, 477, 668, 477, 760, 560,
	768, 560, 577, 528, 577, 528, 577, 528, 577, 528, 577, 528, 730, 520, 730, 520,
	730, 520, 730, 520, 763, 558, 771, 558, 280, 240, 280, 240, 280, 240, 280, 240,
	280, 240, 735, 495, 422, 240, 662, 508, 508, 513, 236, 513, 236, 513, 236, 534,
	371, 528, 308, 763, 558, 763, 558, 763, 558, 603, 763, 558, 800, 567, 800, 567,
	800, 567, 1090, 873, 626, 364, 626, 364, 626, 364, 542, 433, 542, 433, 542, 433,
	542, 433, 590, 358, 590, 357, 605, 362, 735, 557, 735, 557, 735, 557, 735, 557,
	735, 557, 735, 557, 1035, 785, 624, 515, 624, 602, 452, 602, 452, 602, 452, 284 }
local LATO_CYRILLIC = {
	577, 577, 739, 538, 676, 542, 280, 280, 422, 1054, 1092, 747, 670, 763, 625, 735,
	675, 620, 646, 538, 786, 577, 1038, 575, 763, 763, 670, 725, 928, 763, 800, 735,
	600, 668, 590, 625, 782, 649, 780, 661, 1076, 1121, 737, 899, 608, 675, 1044, 665,
	497, 585, 496, 413, 618, 528, 788, 449, 575, 575, 517, 585, 705, 563, 567, 563,
	560, 477, 505, 515, 705, 498, 604, 515, 822, 864, 584, 721, 479, 482, 782, 493,
	528, 528, 551, 413, 482, 433, 240, 240, 240, 837, 816, 558, 517, 575, 515, 563,
	1075, 776, 725, 563, 952, 695, 697, 556, 995, 784, 821, 641, 1120, 872, 557, 440,
	816, 763, 800, 567, 698, 539, 698, 539, 1310, 1076, 845, 628, 1076, 780, 1075, 776,
	638, 459, 726, 0, 0, 0, 0, 0, 1119, 1083, 793, 611, 658, 522, 600, 560,
	538, 413, 589, 457, 632, 489, 1088, 841, 575, 449, 714, 570, 704, 555, 720, 560,
	799, 622, 808, 604, 1021, 746, 1084, 817, 831, 614, 668, 477, 594, 509, 622, 513,
	641, 517, 683, 546, 908, 710, 705, 556, 661, 514, 635, 511, 848, 652, 848, 652,
	280, 1038, 788, 701, 537, 763, 629, 763, 563, 801, 606, 661, 514, 966, 748, 280,
	675, 497, 675, 497, 929, 805, 577, 528, 722, 528, 722, 528, 1038, 788, 575, 448,
	587, 443, 763, 575, 763, 575, 800, 567, 800, 567, 800, 567, 675, 482, 625, 515,
	625, 515, 625, 515, 661, 515, 539, 414, 899, 721, 589, 458, 689, 545, 693, 531 }
local LATO_QUOTES = {
	214, 213, 215, 213, 365, 365, 367 }
local LATO_EURO = 580

-- × in Lato (the one non-ASCII glyph a row's number uses)
local TIMES = 580
-- any other character past ASCII (CJK, kana, Hangul, full-width signs, →,
-- ·): a full em, Noto Sans CJK's width of the CJK characters [推測: the
-- Latin glyphs of Noto are narrower, so this errs wide]. Japanese, Korean
-- and Chinese are counted alike: their ASCII as Lato's (they draw it with
-- Noto, about as wide [推測]; the fontMap of ko, zh_CN and zh_TW scales it
-- by 0.9, ja's does not, only its unicodeFontMap [ソース: base
-- locale/*.lang.lua, 40464]), the rest a full em.
local WIDE = 1000
-- hinting and the renderer may round each glyph up: the estimate is made
-- this much wider, plus one pixel
local SLACK = 1.05
-- one UTF-8 character. No %z: the game runs PUC Lua 5.2.2, where %z is
-- deprecated (a NUL never comes in a name or a label)
local UTF8 = "[\1-\127\194-\244][\128-\191]*"

-- The code point of one UTF-8 character ch (two or three bytes; nil for
-- four, which no table here holds).
local function codePoint(ch)
	local a, b, c = ch:byte(1, 3)
	if #ch == 2 then return (a - 0xC0) * 64 + (b - 0x80) end
	if #ch == 3 then return (a - 0xE0) * 4096 + (b - 0x80) * 64 + (c - 0x80) end
	return nil
end

-- The width of one character past ASCII in 1/1000 em.
local function wideWidth(ch)
	if ch == "×" then return TIMES end
	local cp = codePoint(ch)
	local w
	if cp then
		if cp >= 0xA0 and cp <= 0x17F then w = LATO_LATIN[cp - 0x9F]
		elseif cp >= 0x400 and cp <= 0x4FF then w = LATO_CYRILLIC[cp - 0x3FF]
		elseif cp >= 0x2018 and cp <= 0x201E then w = LATO_QUOTES[cp - 0x2017]
		elseif cp == 0x20AC then w = LATO_EURO end
	end
	if w and w > 0 then return w end
	return WIDE
end
-- (the tests compare these tables with the fixture)
section.LATO_EXT = { latin = { 0xA0, LATO_LATIN }, cyrillic = { 0x400, LATO_CYRILLIC },
	quotes = { 0x2018, LATO_QUOTES }, euro = { 0x20AC, { LATO_EURO } } }

-- The units of s (1/1000 of the font size) before the slack: textWidth's
-- sum.
function section.textUnits(s)
	local sum = 0
	for ch in tostring(s or ""):gmatch(UTF8) do
		if #ch == 1 then
			local b = ch:byte()
			sum = sum + (LATO[b - 31] or 580)
		else
			sum = sum + wideWidth(ch)
		end
	end
	return sum
end

-- The width of s at font size px, in pixels (ceiled).
function section.textWidth(s, px)
	local sum = section.textUnits(s)
	if sum == 0 then return 0 end
	return math.ceil(sum * px / 1000 * SLACK + 1)
end

-- The line over the map saying what the mouse does (controls.guide): texts
-- "what to do: what it does" at font size px in room (UI px): { rows = {
-- { i, ... } } (the texts' indexes, one row or, where they do not fit side
-- by side, one each), width (the widest row) }.
section.GUIDE_GAP = 16
function section.guideRows(texts, px, room)
	local sum, widest = 0, 0
	local all, each = {}, {}
	for i, s in ipairs(texts) do
		local w = section.textWidth(s, px)
		sum = sum + w + (i > 1 and section.GUIDE_GAP or 0)
		widest = math.max(widest, w)
		all[i], each[i] = i, { i }
	end
	if #texts == 0 then return { rows = {}, width = 0 } end
	if sum <= room then return { rows = { all }, width = sum } end
	return { rows = each, width = widest }
end
-- Its room in a bar barW wide beside the ranges toggle (its picture 20 and
-- its word wordW) and the three map buttons, a GAP between each
function section.guideRoom(barW, wordW)
	return barW - (20 + section.GAP_TIGHT + wordW + section.BUTTON_PAD + 2) - 3 * (section.SMALL + 2) - 6 * section.GAP
end
-- "what to do:" and the rest of such a text (the first is drawn grey); nil
-- and the text for one with no colon
function section.guideParts(s)
	for _, colon in ipairs({ ":", "\239\188\154" }) do
		local a, b = s:find(colon, 1, true)
		if a then return s:sub(1, b), (s:sub(b + 1):gsub("^%s+", "")) end
	end
	return nil, s
end

-- A number of people on the map (ui.lua personNumber, spec 11.26 3a, 3b):
-- base's person icon drawn PERSON_ICON, PERSON_TIGHT before the number
section.PERSON_ICON = 12
section.PERSON_TIGHT = 2
-- between the hovered stop's name and its people (bhp.css.lua
-- bhp-hover-label)
section.LABEL_GAP = 6
-- the width of a person icon and the number num (its text) at font size px
function section.personWidth(num, px)
	return section.PERSON_ICON + section.PERSON_TIGHT + section.textWidth(num, px or section.FONT.annotation)
end
-- the hovered stop's label's ground (bhp.css.lua bhp-hover-label): the
-- legend mock's .tip (padding 6 x 9, border 1
-- screen px at the kit's 1.5 = 4 x 6 and 1 here), BaseDarkMedium with a
-- NeutralMedium edge; given since an e2e where the
-- label without a ground lay over the dots and the rectangles
section.LABEL_PAD_V, section.LABEL_PAD_H, section.LABEL_BORDER = 4, 6, 1
-- the hovered stop's label: its ground's padding and edge round its name,
-- LABEL_GAP, the person icon and the number, at the map labels' 12 px
-- (bhp-map-label); num nil: the name only (a hub with no stop of its own);
-- where it is placed by (geometry.labelAbove), not a size given to it
-- The stops tab's two numbers (spec 11.41): the town's and the industry's
-- icons drawn LABEL_ICON (the size of the label's 12 px text and its
-- line, 18 as spec 11.41 1), PERSON_TIGHT before each number, LABEL_GAP
-- between the name and the two
section.LABEL_ICON = 18
section.HAND_ROW = 20
function section.iconNumberWidth(num, px)
	return section.LABEL_ICON + section.PERSON_TIGHT + section.textWidth(num, px or 12)
end
-- visit: the stops tab's second number's text (the industry's; "–" when
-- not read), nil on the lines tab (the person icon and num only, 11.24)
function section.labelWidth(name, num, visit)
	local w = 0
	if num ~= nil and visit ~= nil then
		w = section.iconNumberWidth(num, 12) + section.LABEL_GAP + section.iconNumberWidth(visit, 12)
	elseif num ~= nil then
		w = section.personWidth(num, 12)
	end
	local nw = section.textWidth(name, 12)
	if nw > 0 then w = w + nw + (num ~= nil and section.LABEL_GAP or 0) end
	return w + 2 * (section.LABEL_PAD_H + section.LABEL_BORDER)
end

-- s cut to fit maxPx at font size px, with "..." (ASCII: the fonts have it
-- in every language) when cut. A name too long for its row would push the
-- row's buttons past the card (TF3's CSS has no ellipsis).
function section.fit(s, px, maxPx)
	s = tostring(s or "")
	if section.textWidth(s, px) <= maxPx then return s end
	local chars = {}
	for ch in s:gmatch(UTF8) do chars[#chars + 1] = ch end
	for n = #chars - 1, 0, -1 do
		local t = table.concat(chars, "", 1, n) .. "..."
		if section.textWidth(t, px) <= maxPx then return t end
	end
	return ""
end

-- name cut with "..." so that the sentence with(name) has it within room
-- at font size px, or within the sentence with least in the name's place
-- when that is wider (a sentence too long for the room still shows as much
-- of the name as least has). A name that fits is whole.
function section.fitIn(name, px, room, with, least)
	name = tostring(name or "")
	local max = math.max(room, section.textWidth(with(least), px))
	if section.textWidth(with(name), px) <= max then return name end
	local chars = {}
	for ch in name:gmatch(UTF8) do chars[#chars + 1] = ch end
	for n = #chars - 1, 1, -1 do
		local t = table.concat(chars, "", 1, n) .. "..."
		if section.textWidth(with(t), px) <= max then return t end
	end
	return "..."
end

-- s broken into lines of at most maxPx at font size px, not cut (cut
-- names are to be avoided; spec 3.6). A line
-- breaks at its last space or after its last hyphen when it has one (Latin
-- names: "Saint-Pierre"), else before the character that does not fit (CJK);
-- a word with neither wider than maxPx breaks inside. The spaces a break
-- falls on go; a hyphen stays at the end
-- of its line. Returns the lines (at least one, "" for nil or "").
function section.wrapLines(s, px, maxPx)
	s = tostring(s or "")
	if type(maxPx) ~= "number" or maxPx <= 0 or section.textWidth(s, px) <= maxPx then return { s } end
	local lines, cur = {}, {}
	local function flush(chars)
		local t = table.concat(chars):gsub("^ +", ""):gsub(" +$", "")
		if t ~= "" then lines[#lines + 1] = t end
	end
	for ch in s:gmatch(UTF8) do
		cur[#cur + 1] = ch
		-- (the spaces at a line's end are not drawn: a space alone never
		-- breaks it, the next word does, at that space)
		if #cur > 1 and section.textWidth((table.concat(cur):gsub(" +$", "")), px) > maxPx then
			-- the last space or hyphen before this character, not the
			-- first one (a hyphen right before it: the break goes after the
			-- hyphen, so the hyphen's line must still fit, which it did)
			local at, hyphen
			for i = #cur - 1, 2, -1 do
				if cur[i] == " " or cur[i] == "-" then
					at, hyphen = i, cur[i] == "-"
					break
				end
			end
			if at then
				-- (no unpack with a range: the game's ignores it, IWB-1)
				local head, rest = {}, {}
				-- a space goes with the break, a hyphen stays on its line
				for i = 1, hyphen and at or at - 1 do head[#head + 1] = cur[i] end
				for i = at + 1, #cur do rest[#rest + 1] = cur[i] end
				flush(head)
				cur = rest
				-- the word after the space and this character may still be
				-- too wide (a short word before the space): this character
				-- starts the next line (the rest fitted the line before)
				if #cur > 1 and section.textWidth((table.concat(cur):gsub(" +$", "")), px) > maxPx then
					local last = cur[#cur]
					cur[#cur] = nil
					flush(cur)
					cur = { last }
				end
			else
				local last = cur[#cur]
				cur[#cur] = nil
				flush(cur)
				cur = { last }
			end
		end
	end
	flush(cur)
	if #lines == 0 then lines[1] = "" end
	return lines
end

------------------------------------------------------------------------
-- the Segmented Controls
------------------------------------------------------------------------

-- The English text of the labels whose width sets a segment's W.
-- tests/run_game.lua checks these against strings.json.
section.EN = {
	BHP_MODE_BUS = "Bus",
	BHP_MODE_TRAM = "Tram",
	BHP_KIND_P2P = "Out-and-back",
	BHP_SEC_KIND_LOOP1 = "1-way loop",
	BHP_SEC_KIND_LOOP = "2-way loop",
	-- the route switch (spec 3.9, 6.2; en provisional: "Default" for
	-- vanilla, and "Custom" as "BHP" says nothing to a player)
	BHP_ROUTE_VANILLA = "Default",
	BHP_ROUTE_BHP = "Custom",
}
-- The Japanese text of a word segment's labels that are wider in Japanese
-- than in English: W takes the wider, so the switch's two buttons are one
-- width in both languages at the small font ("カスタム"
-- is wider than "Custom", and with W from the English alone the ja buttons
-- were 68 and 76). tests/run_game.lua checks these against strings.json.
section.JA = {
	BHP_ROUTE_VANILLA = "標準",
	BHP_ROUTE_BHP = "カスタム",
}
-- The least W of a group of words is en's and ja's (the layout of 1.0, in
-- every language); a language whose word is wider gets its own W, set where
-- the window is made (T: the language drawn; whether the stylesheet can
-- tell the language when it loads is not on record), through a class per
-- px (bhp.css.lua bhp-segw-<w>, segClass) up to SEG_W_MAX. A wider word
-- runs past its button's minSize, as at the medium and large fonts.
section.SEG_W_MAX = 200
-- the groups whose W follows the language drawn (their buttons carry
-- segClass; their minSize is in those classes only)
section.SEG_BY_LANG = { route = true }

-- The groups: their choices in order, the label key (text) or icon of each.
-- nameTip: the button shows an icon, so its tooltip starts with its name
-- (the key name, else label; the kinds: the names 往復・片回りループ・
-- 両回りループ go in the tooltips, the strings BHP_KIND_*)
section.SEG = {
	mode = { { value = "bus", icon = "mode_bus", label = "BHP_MODE_BUS", tip = "BHP_TIP_MODE_BUS" },
		{ value = "tram", icon = "mode_tram", label = "BHP_MODE_TRAM", tip = "BHP_TIP_MODE_TRAM" } },
	kind = { { value = "p2p", icon = "kind_p2p", label = "BHP_KIND_P2P", name = "BHP_KIND_P2P", tip = "BHP_SEC_TIP_KIND_P2P", nameTip = true },
		{ value = "loop1", icon = "kind_loop1", label = "BHP_SEC_KIND_LOOP1", name = "BHP_KIND_LOOP1", tip = "BHP_SEC_TIP_KIND_LOOP1",
			nameTip = true },
		{ value = "loop", icon = "kind_loop", label = "BHP_SEC_KIND_LOOP", name = "BHP_KIND_LOOP", tip = "BHP_SEC_TIP_KIND_LOOP",
			nameTip = true } },
	-- the stops tab's placement options: the label is the target in % (the
	-- same in every language; coverage.TARGETS, checked in tests/run_game.lua)
	option = { { value = 1, label = "60%" }, { value = 2, label = "80%" }, { value = 3, label = "95%" } },
	-- the lines tab's route switch over the map (spec 3.9, 11.36): a word
	-- each, the tooltip its name and its sentence (6.2)
	route = { { value = "vanilla", label = "BHP_ROUTE_VANILLA", tip = "BHP_TIP_ROUTE_VANILLA", headTip = true },
		{ value = "bhp", label = "BHP_ROUTE_BHP", tip = "BHP_TIP_ROUTE_BHP", headTip = true } },
	-- a weight row's levels 無視・弱・中・強 (weights.lua 0..3) as icons; their
	-- tooltips name the row's item ("{項目}: {段}", section.levelTip)
	level = { { value = 0, icon = "lv_0", label = "BHP_LV_0" }, { value = 1, icon = "lv_1", label = "BHP_LV_1" },
		{ value = 2, icon = "lv_2", label = "BHP_LV_2" }, { value = 3, icon = "lv_3", label = "BHP_LV_3" } },
}

-- The weight rows over the map, in order (spec 3.9: 曲がり角・住宅街・ハブの
-- U ターン; weights.ITEMS): the item, its icon, its name and its sentence
section.WEIGHT_ROWS = {
	{ item = "turn", icon = "w_turn", name = "BHP_W_TURN", tip = "BHP_TIP_W_TURN" },
	{ item = "homes", icon = "w_homes", name = "BHP_W_HOMES", tip = "BHP_TIP_W_HOMES" },
	{ item = "hub", icon = "w_hub", name = "BHP_W_HUB", tip = "BHP_TIP_W_HUB" },
}
-- a tram group's rows (spec 3.9, 11.44; weights.TRAM_ITEMS): the same
-- three and 線路の無い道
section.TRAM_WEIGHT_ROWS = {}
for i, w in ipairs(section.WEIGHT_ROWS) do section.TRAM_WEIGHT_ROWS[i] = w end
section.TRAM_WEIGHT_ROWS[#section.TRAM_WEIGHT_ROWS + 1] =
	{ item = "track", icon = "w_track", name = "BHP_W_TRACK", tip = "BHP_TIP_W_TRACK" }

-- An item icon's tooltip (6.2): its name, then its sentence. T: the
-- strings' lookup (model.T).
function section.itemTip(T, row)
	return T(row.name) .. "\n" .. T(row.tip)
end

-- A level button's tooltip (6.2): "{項目}: {段}", then the item's sentence;
-- 無視's second line says the item is not used. T: model.T.
function section.levelTip(T, row, level)
	local second = level == 0 and T("BHP_TIP_LV_OFF") or T(row.tip)
	return T(row.name) .. ": " .. T("BHP_LV_" .. tostring(level)) .. "\n" .. second
end

-- The widest word of a label at font size px: its English word, its
-- Japanese word (section.JA) and, with T (model.T: the language drawn), its
-- word in that language (a label that is no key, "60%", is its own word; T
-- giving the key back, or no string, is no word).
function section.segLabelWidth(label, px, T)
	if label == nil then return 0 end
	local w = section.textWidth(section.EN[label] or label, px)
	if section.JA[label] then w = math.max(w, section.textWidth(section.JA[label], px)) end
	if type(T) == "function" then
		local ok, word = pcall(T, label)
		if ok and type(word) == "string" and word ~= label then w = math.max(w, section.textWidth(word, px)) end
	end
	return w
end

-- W of a group: the widest choice (its icon, or its widest word at body
-- size when it has no icon that can be drawn: section.segLabelWidth) and the
-- button's padding. T: the language drawn (nil: en's and ja's words, the
-- least W, as in 1.0); a W from a language's word is at most SEG_W_MAX.
function section.segWidth(name, T)
	local w = 0
	local worded = false
	for _, c in ipairs(section.SEG[name] or {}) do
		local cw
		if c.icon and section.icon(c.icon) then
			cw = section.iconWidth(c.icon)
		else
			cw = section.segLabelWidth(c.label, section.FONT.body, T)
			worded = true
		end
		if cw > w then w = cw end
	end
	w = w + section.BUTTON_PAD
	if worded and T ~= nil then w = math.min(w, math.max(section.SEG_W_MAX, section.segWidth(name))) end
	return w
end
-- The class of a group of words whose W is w (bhp.css.lua has one per px
-- from the least W to SEG_W_MAX)
function section.segClass(w) return "bhp-segw-" .. string.format("%d", w) end

-- The height of a group's buttons: SEG_HEIGHT, or its tallest drawn icon
-- (square: its width) and the button's padding when that is more (the
-- kinds: 24 + 6 = 30, the kit's 32 x 30)
function section.segHeight(name)
	local h = section.SEG_HEIGHT
	for _, c in ipairs(section.SEG[name] or {}) do
		local iw = c.icon and section.icon(c.icon) and section.iconWidth(c.icon) or 0
		if iw + section.BUTTON_PAD_V > h then h = iw + section.BUTTON_PAD_V end
	end
	return h
end

-- The minSize bhp.css.lua gives a group's buttons, so each is segWidth x
-- segHeight on the screen: the game adds a ToggleButton's padding outside
-- its minSize (an e2e read minSize 32 with padding
-- 4 + 4 as 40, BHP-46), and segWidth / segHeight already count it.
function section.segMinSize(name, T)
	return { section.segWidth(name, T) - section.BUTTON_PAD, section.segHeight(name) - section.BUTTON_PAD_V }
end

-- The groups of words (option, route): their buttons' room left and
-- right of the word, the kit's tf3-segment (--space-button-pad 12 screen
-- px = 8). With the ew buttons' 4 the words touched the edges at the
-- medium and large fonts, where a word is wider than minSize and the
-- button only its word and the padding (seen in an e2e). The padding and minSize the CSS gives such a group: the button is
-- segWidth + BUTTON_PAD wide at the small font as before (minSize its word
-- at the English width, the padding outside it), and at a larger font
-- the word keeps SEG_PAD_X off each edge. T: the language drawn
-- (segWidth; nil the least W).
section.SEG_PAD_X = 8
-- the widths a button of the settings' window can have (settings_window.lua
-- row; bhp.css.lua has a class for each)
section.SET_W_MIN, section.SET_W_MAX = 60, 216
function section.segWordStyle(name, T)
	return {
		padding = { section.BUTTON_PADDING[1], section.SEG_PAD_X, section.BUTTON_PADDING[3], section.SEG_PAD_X },
		minSize = { section.segWidth(name, T) + section.BUTTON_PAD - 2 * section.SEG_PAD_X, section.segHeight(name) },
	}
end

-- The index of value among a group's choices (nil when it is none of them).
function section.segIndex(name, value)
	for i, c in ipairs(section.SEG[name] or {}) do
		if c.value == value then return i end
	end
	return nil
end

------------------------------------------------------------------------
-- the rows' widths (worst case), for the tests
------------------------------------------------------------------------

-- A button of icon + text + icon: its padding, the parts and 4 between them.
local function buttonWidth(parts)
	local w, n = section.BUTTON_PAD, 0
	for _, p in ipairs(parts) do
		if p > 0 then
			w = w + p
			n = n + 1
		end
	end
	return w + math.max(0, n - 1) * section.GAP_TIGHT
end
section.buttonWidth = buttonWidth

-- The planner button of base's line, vehicle and station windows
-- (bhp_jump.script.lua, jumpbar.lua): a primary of base's action bar, its
-- padding (4 + 4), its icon (the bar's 24 high less the padding) and the
-- space after it (entity_window_util.css.lua), then its text at font size px.
section.JUMP_EXTRA = 4 + 4 + 16 + 4
function section.jumpWidth(text, px)
	return section.JUMP_EXTRA + section.textWidth(text, px or section.FONT.body)
end
-- the room it is given: base's inner width of an entity window's card
-- (entity_window_sizes.lua InnerCardWidth, 40444 and 40464); the plugins
-- of those windows stand in the same column [ソース]
section.JUMP_ROOM = 400

-- A row of parts (pixels) with gap between them.
local function rowWidth(parts, gap)
	local w = 0
	for i, p in ipairs(parts) do w = w + p + (i > 1 and gap or 0) end
	return w
end

-- The fixed parts of a group's first row (spec 11.15): the colour square,
-- the HUB button, bus / tram, the kinds and the stops button (two-digit
-- count), and the gap between the row's seven parts (the name and the
-- spacer among them). The name gets what is left (nameRoom).
-- the most seconds a line's frequency is written with (spec 11.39 6,
-- BHP_SEC_FREQ "{n} 秒"): math.floor(1 / f) with f from 0.0001 up, so at
-- most 10000 (below 0.0001 it is "--")
section.FREQ_MAX = "10000"

-- The first row's parts in their order (ui.lua groupCard), by the names
-- the e2e's layoutrect reads them under (row1, BHP-46)
-- (the free room right after the name, so the buttons stand at one place in
-- every section whatever the names' lengths)
section.ROW1_PARTS = { "swatch", "name", "spacer", "hub", "mode", "kind", "stops" }

-- The width of the stops button's number: two digits', also for one digit
-- (bhp.css.lua's bhp-count-<w>), so the buttons before it stand at one
-- place in every section. scale: the font setting's name, nil "small".
function section.countWidth(scale)
	return section.textWidth("99", section.fonts(scale).body)
end
function section.countClass(scale)
	return "bhp-count, bhp-count-" .. string.format("%d", section.countWidth(scale))
end

-- The gap between the first row's parts: GAP at the small font, less where
-- the name and the count are drawn larger, so that a number's name of two
-- digits fits the card whole in every language with the count's two digits
-- held free. row1Class: the row's class with it (bhp.css.lua); the small
-- font's is every row's.
section.ROW1_GAP = { small = section.GAP, medium = 6, large = 4 }
function section.row1Gap(scale)
	return section.ROW1_GAP[scale] or section.ROW1_GAP.small
end
function section.row1Class(scale)
	local gap = section.row1Gap(scale)
	if gap == section.GAP then return "bhp-srow" end
	return "bhp-srow, bhp-srow-gap-" .. string.format("%d", gap)
end

-- What the first row's fixed parts take, one by one (UI px): swatch, swatchMargin (the
-- swatch's right margin), hub, mode (two buttons), kind (three), stops
-- (two-digit count), gap (row1Gap), gaps (the six), fixed (their sum). The
-- e2e's layoutrect puts them beside the parts it reads (BHP-46). scale:
-- the font setting's name (the count and the gaps follow it), nil "small".
function section.row1Parts(scale)
	local p = { swatch = section.SWATCH, swatchMargin = section.SWATCH_MARGIN, hub = section.HUB_BUTTON[1],
		mode = 2 * section.segWidth("mode"), kind = 3 * section.segWidth("kind"),
		stops = buttonWidth({ section.iconWidth("stops"), section.countWidth(scale),
			section.iconWidth("open") }),
		gap = section.row1Gap(scale), gaps = 6 * section.row1Gap(scale) }
	p.fixed = p.swatch + p.swatchMargin + p.hub + p.mode + p.kind + p.stops + p.gaps
	return p
end

-- What a group's name may take in its first row (headline font): it is
-- cut to this with "..." (section.fit), so the row stays one line
-- (spec 11.15 (3), (6)).
function section.nameRoom(scale)
	return math.max(0, section.INNER - section.row1Parts(scale).fixed)
end

-- A group's name as its first row shows it. given: one the player gave,
-- cut to the row's room at the size it is drawn (scale). A number's name
-- is measured at the small font whatever the setting, as before there were
-- others: of one or two digits it fits at every setting (row1Gap); one of
-- three digits is whole too, a few px past the card at the larger fonts.
function section.cardName(s, given, scale)
	if given then return section.fit(s, section.fonts(scale).headline, section.nameRoom(scale)) end
	return section.fit(s, section.FONT.headline, section.nameRoom())
end

-- A vehicle row's age (the same value as the Line
-- Manager's): the text api.engine.util.formatAge gives, as base's line
-- manager shows it. Whole years or months, base.mo's "{} year" / "{} month"
-- (ja "{} 年" / "{} 月"; "{count} month" "{count} ヶ月") [ソース, base.mo
-- 40460; 計測 IWB's dialog: "0 months", "0 月"]: the widest
-- of these at font size px (a vehicle over 199 years is past any game
-- from 1900), over the 13 languages' base.mo, every plural form
-- (tests/fixtures/age_forms.json, made by tools/age_forms.py from 40464):
-- nl "11 maanden" (5436 of textWidth's units; en "11 months" 4712, ru
-- "11 месяцев" 5247) and de "199 Jahre" (4365; en "199 years" 4333). The
-- row's estimate does not know its language, so the widest of all holds
-- for each; the window itself measures the ages it draws (ui.lua).
-- (no CJK literal here: the fonts of a Latin game have none, test_glyphs)
section.VEH_AGE_WIDEST = { "11 maanden", "199 Jahre" }
-- forms: the ages to measure instead (one language's, for the tests:
-- rowWidths' ages); nil or empty, VEH_AGE_WIDEST
function section.vehAgeWidth(px, forms)
	if type(forms) ~= "table" or #forms == 0 then forms = section.VEH_AGE_WIDEST end
	local w = 0
	for _, t in ipairs(forms) do w = math.max(w, section.textWidth(t, px)) end
	return w
end

-- A vehicle row's occupancy (ui.lua vehicleList): the occupancy icon
-- (passengers.tga, as a line row's: the occupancy icon
-- as elsewhere, no 人) drawn VEH_OCC_ICON (the kit's s18: the row's text
-- is the annotation's, and at 24 the worst row went past the list at the
-- large font) GAP_TIGHT before its text (textW wide), as a value
-- (bhp-value); the text alone when the icon cannot be drawn
section.VEH_OCC_ICON = 18
function section.vehOccWidth(textW)
	local i = section.iconWidth("occupancy") > 0 and section.VEH_OCC_ICON or 0
	return i + (i > 0 and section.GAP_TIGHT or 0) + (textW or 0)
end
-- A vehicle row's parts but its name's text (ui.lua vehicleList): the
-- padding of the name's button (BUTTON_PAD: the name opens the vehicle
-- window, 2026-12-12), the bar and its margins, the occupancy (occW: its
-- width), the spacer, the age (ageW) and the camera's button, GAP_TIGHT
-- between them.
function section.vehRowRest(occW, ageW)
	return rowWidth({ section.BUTTON_PAD, section.BAR + 2 * section.BAR_MARGIN, occW or 0, 0, ageW or 0, section.SMALL },
		section.GAP_TIGHT)
end
-- What a vehicle list's names may take (UI px, even: the bhp-vnamew-<w>
-- classes): what the list's inside (SUB_INNER) leaves past the rest of
-- its widest row (occW, ageW: the list's widest texts at the font
-- setting's size), at most VEH_NAME (the room of before the age), at
-- least VEH_NAME_MIN. One room for the whole list, so its bars line up.
-- VEH_NAME_MIN: the longest ages (nl "11 maanden", pl, ru) at the large
-- font leave 29 (40 put the row 6-11 past the list); the name is cut
-- sooner ("...", its tooltip names it in full) rather than the row going
-- past. en and ja leave 42 and more, so their rooms are as before.
section.VEH_NAME_MIN = 28
function section.vehNameRoom(occW, ageW)
	local room = section.SUB_INNER - section.vehRowRest(occW, ageW)
	room = math.floor(room / 2) * 2
	return math.max(section.VEH_NAME_MIN, math.min(section.VEH_NAME, room))
end

-- The widest each row of a section gets in a language, from its strings
-- (key -> text; a missing key counts as its name): { row1, row3, lineRow,
-- stopRow, vehRow, lineButtons, lineValues }. Worst case: two direction
-- buttons, two-digit counts, the widest frequency (FREQ_MAX seconds),
-- 100 %, a loop both ways' "n×2". No length on any row since spec 11.39 5.
-- row1: the name at its widest (nameRoom). row3: a group with no lines
-- (its vehicles, - and +). lineRow: a line's row.
-- lineButtons, lineValues: a line row's two halves (its direction and
-- buttons; the frequency and the occupancy), which the large
-- font may draw as two lines (section.lineValuesWrap). scale: the font
-- setting's name (section.fonts), nil "small". ages: the language's age
-- texts (section.vehAgeWidth), nil the widest of every language. opts:
-- { lifeSlot = true } a line row with the lifespan's place (spec 11.67,
-- lineRowWidth).
function section.rowWidths(str, scale, ages, opts)
	local function s(k) return str[k] or k end
	local F = section.fonts(scale)
	local A, B = F.annotation, F.body
	local tw = section.textWidth
	local spacer = 0
	local row1 = section.row1Parts(scale).fixed + section.nameRoom(scale)
	local vehBtn = buttonWidth({ section.iconWidth("tram"), tw("99×2", B), section.iconWidth("open") })
	local freq = tw((s("BHP_SEC_FREQ"):gsub("{n}", section.FREQ_MAX)), B)
	local headway = rowWidth({ section.iconWidth("headway"), freq }, section.GAP_TIGHT)
	-- the occupancy: the occupancy record's button since spec 11.40 3
	-- (its icon, the number and the open arrow in a secondary frame)
	local occ = buttonWidth({ section.iconWidth("occupancy"), tw("100%", B), section.iconWidth("open") })
	-- a group with no lines: its vehicles, - and + (no length, no
	-- frequency since spec 11.39)
	local row3 = rowWidth({ vehBtn, section.SMALL, section.SMALL, spacer }, section.GAP_TIGHT)
	-- a line row (spec 3.6): the direction, its vehicles, "1 編成増やす",
	-- "入れ替え", the Line Manager, the headway and the occupancy
	-- (the direction an icon since spec 11.39; its word where the icon
	-- cannot be drawn, section.laneWidth)
	local lane = 0
	local laneCol = section.laneColumn(s("BHP_SEC_DIR_CW"), s("BHP_SEC_DIR_CCW"), B)
	for _, d in ipairs({ { "lane_cw", "BHP_SEC_DIR_CW" }, { "lane_ccw", "BHP_SEC_DIR_CCW" } }) do
		lane = math.max(lane, section.laneWidth(d[1], s(d[2]), B, laneCol))
	end
	local lineVeh = buttonWidth({ section.iconWidth("tram"), tw("99", B), section.iconWidth("open") })
	local lineButtonParts = { lane }
	if type(opts) == "table" and opts.lifeSlot then lineButtonParts[#lineButtonParts + 1] = section.LIFE_ICON end
	for _, w in ipairs({ lineVeh, buttonWidth({ section.iconWidth("copy") }), buttonWidth({ section.iconWidth("replace") }),
		buttonWidth({ section.iconWidth("manager") }) }) do
		lineButtonParts[#lineButtonParts + 1] = w
	end
	local lineParts = {}
	for i, w in ipairs(lineButtonParts) do lineParts[i] = w end
	for _, w in ipairs({ spacer, headway, occ }) do lineParts[#lineParts + 1] = w end
	local lineRow = rowWidth(lineParts, section.GAP_TIGHT)
	local lineButtons = rowWidth(lineButtonParts, section.GAP_TIGHT)
	local lineValues = rowWidth({ spacer, headway, occ }, section.GAP_TIGHT)
	-- a stop row: grip, number, name (cut by fit to what is left), tag, the
	-- locate button (no ↑ ↓ since spec 11.26 11a); its widest tag
	-- (the waiting people in their column, spec 3.6 11b: three digits)
	local tag = 0
	for _, k in ipairs({ "BHP_TAG_HUB", "BHP_TAG_PLANNED" }) do
		tag = math.max(tag, tw(s(k) .. " · " .. s("BHP_TAG_NOROAD"), A))
	end
	local wait = section.waitWidth(3, A)
	local stopRow = rowWidth({ section.GRIP, section.NUM, section.stopNameRoom(tag, wait), tag, spacer, wait,
		section.SMALL, section.SMALL }, section.GAP_TIGHT)
	local occText = tw((s("BHP_VEH_OCC"):gsub("{pax}", "999"):gsub("{cap}", "999"):gsub("{pct}", "100")), A)
	-- a vehicle row (ui.lua vehicleList, section.vehNameRoom): its name
	-- in the room the rest leaves, the bar, the occupancy, the spacer,
	-- its age (the widest formatAge gives, section.vehAgeWidth) and the
	-- camera's button
	local vehAge = section.vehAgeWidth(A, ages)
	local vehOcc = section.vehOccWidth(occText)
	local vehName = section.vehNameRoom(vehOcc, vehAge)
	local vehRow = vehName + section.vehRowRest(vehOcc, vehAge)
	return { row1 = row1, row3 = row3, lineRow = lineRow, stopRow = stopRow, vehRow = vehRow, vehName = vehName,
		lineButtons = lineButtons, lineValues = lineValues }
end

-- A line row's width as drawn (ui.lua: its direction, its vehicles'
-- button, "1 編成増やす", "入れ替え", the Line Manager, the spacer, then the
-- frequency and the occupancy, GAP_TIGHT between), estimated at the font
-- setting's sizes (section.fonts; scale nil "small"). p: the texts drawn:
-- laneIcon (the direction's icon, "lane_cw" or "lane_ccw", spec 11.39),
-- lane (the direction's word, drawn when its icon cannot be; both nil:
-- none), laneCol (the direction's column, section.laneColumn; nil
-- LANE_W), vehicles (the count), headway (the
-- frequency's text, "{n} 秒" or "--", spec 11.39), occ (with its "%",
-- drawn as the occupancy record's button, spec 11.40 3; ui.lua counts
-- "100%" for the record's average and its "–" alike, spec 11.66, so the
-- number does not move a row), lifeSlot (spec 11.67: the place of the
-- lifespan's alert after the direction, LIFE_ICON, on every row of a game
-- that shows the lifespan, the alert drawn or not, so it coming does not
-- move the row's parts or put its values below); a
-- value
-- nil is not drawn. Returns the row on one line, its buttons' half and
-- its values' half (the spacer first; 0 with no value).
function section.lineRowWidth(p, scale)
	p = type(p) == "table" and p or {}
	local F = section.fonts(scale)
	local B = F.body
	local tw = section.textWidth
	local buttons = {}
	local laneW = section.laneWidth(p.laneIcon, p.lane, B, tonumber(p.laneCol))
	if laneW > 0 then buttons[#buttons + 1] = laneW end
	if p.lifeSlot then buttons[#buttons + 1] = section.LIFE_ICON end
	buttons[#buttons + 1] = buttonWidth({ section.iconWidth("tram"), tw(p.vehicles or "", B), section.iconWidth("open") })
	for _, k in ipairs({ "copy", "replace", "manager" }) do buttons[#buttons + 1] = buttonWidth({ section.iconWidth(k) }) end
	local values = {}
	if p.headway ~= nil then
		values[#values + 1] = rowWidth({ section.iconWidth("headway"), tw(p.headway, B) }, section.GAP_TIGHT)
	end
	if p.occ ~= nil then
		-- the occupancy record's button (spec 11.40 3): the arrow and the
		-- button's padding on the value as it was
		values[#values + 1] = buttonWidth({ section.iconWidth("occupancy"), tw(p.occ, B), section.iconWidth("open") })
	end
	local all = {}
	for _, w in ipairs(buttons) do all[#all + 1] = w end
	all[#all + 1] = 0 -- the spacer
	for _, w in ipairs(values) do all[#all + 1] = w end
	local valuesW = 0
	if #values > 0 then
		local v = { 0 }
		for _, w in ipairs(values) do v[#v + 1] = w end
		valuesW = rowWidth(v, section.GAP_TIGHT)
	end
	return rowWidth(all, section.GAP_TIGHT), rowWidth(buttons, section.GAP_TIGHT), valuesW
end

-- The occupancy record's field (spec 11.40 5; the plan's S14 trial of how
-- its row is laid): a row is an empty key cell (S15's person icon and
-- "行き" / "帰り"), then a stop's tag (a number badge, present.BADGE.SIZE)
-- and a leg's cell in turn, the last stop's tag at the end, TIGHT between.
-- A leg's cell holds its bar (a ProgressBar REC_BAR_H high) or, in the
-- row over it, its share. model.recordBars() says how the cells are wide:
-- "share" = what the row leaves a leg, one width for all
-- (recordLegWidth, BHP-87; stretched before), at least REC_BAR_MIN; "fixed" =
-- REC_BAR_FIXED_W_PROVISIONAL. The plan's 54 px for "fixed" is the mock's
-- screen px (CSS 36), which fits 6 legs without the mock's key column; with
-- it 6 legs of 36 are 24 + 7 x 20 + 6 x 36 + 13 x 4 = 432, past the open
-- list's inside (SUB_INNER 420 less its padding, 408), so 32 [仮]: 408.
-- E3's stage 0 drew "share" evenly (7 legs: 25.0
-- to 25.5 UI px a cell) but cut "100%" in it (BHP-83) [計測]: 4 legs a row
-- since (model.RECORD_LEGS_PER_ROW_PROVISIONAL; recordCellWidth).
section.REC_BAR_H = 10
section.REC_BAR_MIN = 16
section.REC_BAR_FIXED_W_PROVISIONAL = 32
section.REC_KEY_W = 24
-- the legs of the first open field's first row whose cells the e2e's
-- layoutrect measures (ui.lua REC_REFS), as many as a row takes at most
-- (model.RECORD_LEGS_PER_ROW_PROVISIONAL 4, the fixed way's 6)
section.REC_REF_LEGS = 6
-- the rows of that field whose legs layoutrect measures too (the legs'
-- bars should be of one length, and were not; the first
-- row's alone could not tell why a second row's bars looked longer). A row
-- past these is drawn, not measured
section.REC_REF_ROWS = 6

-- The ref key of a measured part (ui.lua REC_REFS, the bridge's recRead):
-- row r (1 the first), kind "leg" (the leg's cell), "bar", "back" (an
-- out-and-back's way back's bar), "pct" (the share's cell), "pcttext" (its
-- text) at place i in the row, or "row" (the row of bars). The first
-- row's keep the names they had (recleg<i>, recbar<i>, recpct<i>,
-- recpcttext<i>, recrow) so layoutrect's rects and ui stay as before.
function section.recRefKey(r, kind, i)
	if r == 1 then
		if kind == "row" then return "recrow" end
		return "rec" .. kind .. tostring(i)
	end
	if kind == "row" then return "recr" .. r .. "row" end
	return "recr" .. r .. kind .. tostring(i)
end
-- Every measured part's key, the first row's first, in the order the
-- refs are made (the same number on every draw).
function section.recRefKeys()
	local keys = { "rec", "recrow", "recpctrow", "rectag1" }
	for i = 1, section.REC_REF_LEGS do
		for _, k in ipairs({ "leg", "bar", "pct", "pcttext" }) do keys[#keys + 1] = section.recRefKey(1, k, i) end
	end
	for i = 1, section.REC_REF_LEGS do keys[#keys + 1] = section.recRefKey(1, "back", i) end
	for r = 2, section.REC_REF_ROWS do
		keys[#keys + 1] = section.recRefKey(r, "row")
		for i = 1, section.REC_REF_LEGS do
			for _, k in ipairs({ "leg", "bar", "back", "pct", "pcttext" }) do keys[#keys + 1] = section.recRefKey(r, k, i) end
		end
	end
	return keys
end

-- A field's row of legs (UI px) as laid out: the key, legs + 1 tags and
-- legs cells, TIGHT between; a "share" row at its least (REC_BAR_MIN a
-- cell). bars: "share" or "fixed" (nil "share").
function section.recordRowWidth(legs, bars)
	legs = math.max(0, math.floor(tonumber(legs) or 0))
	local tag = present.BADGE and present.BADGE.SIZE or section.NUM
	local cell = bars == "fixed" and section.REC_BAR_FIXED_W_PROVISIONAL or section.REC_BAR_MIN
	local parts = { section.REC_KEY_W }
	for i = 1, legs do
		parts[#parts + 1] = tag
		parts[#parts + 1] = cell
	end
	parts[#parts + 1] = tag
	return rowWidth(parts, section.GAP_TIGHT)
end

-- A "share" field's leg column (UI px) as the game lays it out: what the
-- row (SUB_INNER wide: 420 measured [計測 rowW])
-- leaves after the key (keyW; nil REC_KEY_W), legs + 1 tags (tagW; nil
-- present.BADGE.SIZE) and TIGHT between all, shared by the legs evenly
-- (25.0 to 25.5 at 7 legs, this says 25.1 [計測, same]). The field's
-- texts in a leg's column ("100%") must fit in it: layoutrect cannot tell
-- (its textOver measures the TextView's box, which is the column's width
-- whatever the text, BHP-83), so the unit tests check this estimate
-- against section.textWidth's at every font.
function section.recordCellWidth(legs, keyW, tagW)
	legs = math.max(1, math.floor(tonumber(legs) or 1))
	local tag = tagW or (present.BADGE and present.BADGE.SIZE) or section.NUM
	local parts = { keyW or section.REC_KEY_W }
	for _ = 1, legs + 1 do parts[#parts + 1] = tag end
	for _ = 1, legs do parts[#parts + 1] = 0 end
	return (section.SUB_INNER - rowWidth(parts, section.GAP_TIGHT)) / legs
end

-- The field's columns that are not legs (spec 11.40 5, S15): the key
-- (the waiting people's person icon REC_KEY_ICON; an out-and-back's "行き"
-- and "帰り" too, S16) and the stops' tags (the badge, or the widest
-- waiting number under it: the mock's 3rd version sizes them to their
-- texts, 4c). Their widths go in steps of REC_W_STEP between REC_W_MIN and
-- REC_W_MAX, a CSS class each (bhp.css.lua bhp-recw-<w>), since a Lua
-- StyleSheet takes no minSize or maxSize [計測: ui.lua sizeSheet]. A
-- text past REC_W_MAX is cut there.
section.REC_KEY_ICON = section.SMALL_ICON
section.REC_W_STEP = 2
section.REC_W_MIN = 18
section.REC_W_MAX = 48
-- The key column's own cap: an out-and-back's "行き" / "帰り" in the
-- language drawn, not cut at REC_W_MAX (the words had been shortened to
-- fit 48 in some languages); the legs take what it leaves (recordPerRow
-- takes fewer a row when a column cannot hold its share). English and
-- Japanese are within 48 at every font, so their key column is as before.
section.REC_KEY_W_MAX = 96
-- 【仮】 a bar's own least width (the CSS's minSize of ProgressBar
-- bhp-recbar; not REC_BAR_MIN, a leg column's least, above)
section.REC_BAR_LEAST = 8

-- w as one of the steps: up to the next REC_W_STEP, within the bounds
-- (max: the upper one; nil REC_W_MAX).
function section.recordStepWidth(w, max)
	w = tonumber(w) or 0
	w = math.ceil(w / section.REC_W_STEP) * section.REC_W_STEP
	return math.max(section.REC_W_MIN, math.min(max or section.REC_W_MAX, w))
end

-- The key column's width at font size px: the person icon, and the words
-- (an out-and-back's "行き", "帰り"; none or nil: the icon only), up to
-- REC_KEY_W_MAX.
function section.recordKeyWidth(px, words)
	local w = section.REC_KEY_ICON
	for _, t in ipairs(type(words) == "table" and words or {}) do
		w = math.max(w, section.textWidth(t, px))
	end
	return section.recordStepWidth(w, section.REC_KEY_W_MAX)
end

-- A tag column's width at font size px: the badge, or the widest of texts
-- (the waiting numbers drawn under the tags).
function section.recordTagWidth(px, texts)
	local w = present.BADGE and present.BADGE.SIZE or section.NUM
	for _, t in ipairs(type(texts) == "table" and texts or {}) do
		w = math.max(w, section.textWidth(t, px))
	end
	return section.recordStepWidth(w)
end

-- The legs a row of a "share" field takes: maxPer, or fewer while a leg's
-- column (recordCellWidth) is narrower than the widest share's text
-- (pctW). The full passes' "{k}/{n}" beside the bars is not drawn
-- (2026-12-12), so the bar takes the whole column. 1 at least (a text too wide
-- even then is cut: the e2e's frame). BHP-83: the column cut "100%".
-- The "fixed" layout (REC_BAR_FIXED_W_PROVISIONAL, the trial's way back)
-- does not take this: its 32 holds no "100%" at any font, and it is kept
-- only as the switch's other side, not drawn since E3's stage 0.
function section.recordPerRow(maxPer, keyW, tagW, pctW)
	maxPer = math.max(1, math.floor(tonumber(maxPer) or 1))
	pctW = tonumber(pctW) or 0
	for per = maxPer, 2, -1 do
		-- (the width drawn: recordLegWidth's, down to a whole px, BHP-87)
		local cell = math.floor(section.recordCellWidth(per, keyW, tagW))
		if cell >= pctW then
			return per
		end
	end
	return 1
end

-- What a leg's column must hold so an out-and-back's "折り返し" (turnW
-- wide) fits the cell over one empty column and its tag's room (tagW),
-- as ui.lua draws it: the column, the tag and TIGHT between. recordPerRow
-- takes it with the shares' width, so the row takes fewer legs where the
-- word would be cut (a language whose key column is wider, REC_KEY_W_MAX).
function section.recordTurnNeed(turnW, tagW)
	return (tonumber(turnW) or 0) - (tonumber(tagW) or 0) - section.GAP_TIGHT
end

-- A "share" field's leg cells' width (UI px; the CSS's bhp-reclegw-<w>,
-- minSize and maxSize both). Every leg cell of the field gets it, in
-- every row: the shares', the bars', the waits', the empty ones filling
-- a shorter last row and the one that holds "折り返し". BHP-87: the cells
-- had stretched (gravity -1, least REC_BAR_MIN), and how the game shares
-- a row among them went by what they held: in a shorter row (4 + 3 legs)
-- the cells holding a share's text came out wider than the empty ones
-- after them, so its shares stood off their bars (the first
-- row's share cells 61.5 like the bars, the second's 69.9 to 70.4 [計測
-- a played game, layoutrect rows[]]). Whether a cell's minSize counts
-- in that sharing is not known [推測 either way: both fit the values], so
-- the cells are not left to it: one width for all, what the row leaves
-- them (recordCellWidth: 61.5 there, 61.45 measured), down to a whole px
-- so the row does not run past the field. legs, keyW, tagW: the row.
-- REC_BAR_MIN to REC_LEG_W_MAX (a class each; the most an out-and-back's
-- "折り返し" cell over a row's empty columns can take).
section.REC_LEG_W_MAX = section.SUB_INNER
function section.recordLegWidth(legs, keyW, tagW)
	local w = math.floor(section.recordCellWidth(legs, keyW, tagW))
	return math.max(section.REC_BAR_MIN, math.min(w, section.REC_LEG_W_MAX))
end

-- Whether a group's line rows put their frequency and occupancy on
-- a line of their own under the direction and the buttons
-- (by width, at every font size, not "large only"):
-- when one row's estimate (lineRowWidth) is past the card's inside
-- (INNER). A loop both ways' two rows go together: when one goes below,
-- both do, so their buttons and values stay in line (11.26 e2e fix 2
-- (iv)). rows: the rows' texts as lineRowWidth takes them. Returns the
-- answer and the widest row's estimate.
function section.lineValuesWrap(rows, scale)
	local widest = 0
	for _, p in ipairs(type(rows) == "table" and rows or {}) do
		widest = math.max(widest, (section.lineRowWidth(p, scale)))
	end
	return widest > section.INNER, widest
end

-- the space after a line row's direction (bhp.css.lua bhp-lane)
section.LANE_MARGIN = 4
-- the place of a line row's lifespan alert (spec 11.67 3: base's alert,
-- ICON.alert, drawn at its own 18; bhp.css.lua bhp-life), GAP_TIGHT after
-- it as between the row's other parts: 22 in all
section.LIFE_ICON = 18

-- A line row's direction as drawn, with the space after it (spec 3.6,
-- 11.39): the icon (name, section.ICON: 24) when it can be drawn, else the
-- word (text, at least LANE_W, as before the icon); 0 with neither.
-- least: the column's width (laneColumn; nil LANE_W).
function section.laneWidth(name, text, font, least)
	local w = name and section.iconWidth(name) or 0
	if w > 0 then return w + section.LANE_MARGIN end
	if text == nil then return 0 end
	return math.max(section.textWidth(tostring(text), font or section.FONT.body), least or section.LANE_W) + section.LANE_MARGIN
end
-- the least width of a line row's direction, so the two rows of a loop
-- both ways ("CW" / "CCW") start their buttons at the same place (the
-- mock's lane column): at least the wider of "右回り" and "CCW" at the body
-- font (a test reads both languages' strings)
section.LANE_W = 46
-- The direction's column (UI px, a whole number) at font size px (nil the
-- body font): LANE_W while both of the language's words (cw, ccw:
-- BHP_SEC_DIR_CW, _CCW) fit LANE_W at the body font, as before (English
-- and Japanese, at every font setting); past it, the wider word at px, so
-- a language's words are not shortened to fit 46 and its two rows still
-- start their buttons at one place. Up to LANE_W_MAX (bhp.css.lua has a
-- class per px, laneClass); a wider word runs past it.
section.LANE_W_MAX = 240
function section.laneColumn(cw, ccw, px)
	local small, wide = 0, 0
	for _, t in ipairs({ tostring(cw or ""), tostring(ccw or "") }) do
		small = math.max(small, section.textWidth(t, section.FONT.body))
		wide = math.max(wide, section.textWidth(t, px or section.FONT.body))
	end
	if small <= section.LANE_W then return section.LANE_W end
	return math.min(math.max(section.LANE_W, math.ceil(wide)), section.LANE_W_MAX)
end
function section.laneClass(w) return "bhp-lanew-" .. string.format("%d", w) end

-- A row of the question about a far depot (spec 11.91, replace_dialog.lua):
-- its text and its button side by side, together as wide as the text of base's
-- dialog (popover_react_util.css.lua: 400). A BoxLayout does not shrink its
-- children along itself [計測], so the text's width is worked out: what the
-- button's label (at the font setting scale) leaves, in steps of FAR_ROW_STEP
-- (a class each, bhp.css.lua). { text, button } (the button's with its space).
section.FAR_ROW = 400
section.FAR_ROW_STEP = 10
section.FAR_ROW_MIN, section.FAR_ROW_MAX = 120, 340
-- the button's padding (base's 8) and the space before it (8)
section.FAR_ROW_BUTTON = 8 + 8 + 8
function section.farRow(label, scale)
	local button = section.textWidth(label, section.fonts(scale).body) + section.FAR_ROW_BUTTON
	local text = math.floor((section.FAR_ROW - button) / section.FAR_ROW_STEP) * section.FAR_ROW_STEP
	return { text = math.max(section.FAR_ROW_MIN, math.min(section.FAR_ROW_MAX, text)), button = button }
end
function section.farRowClass(w) return "bhp-fardepot-w" .. string.format("%d", w) end

-- the vehicle name column of a vehicle row
section.VEH_NAME = 130

-- What is left for an excluded stop's name in its row of the stops tab:
-- the card's inside less its tag, the locate button, the back button
-- (backWidth) and the gaps between the five parts (the spacer among them).
function section.excludedNameRoom(tagWidth, backWidth)
	local fixed = tagWidth + section.SMALL + (backWidth or 0) + 4 * section.GAP_TIGHT
	return math.max(0, section.INNER - fixed)
end

-- What is left for a stop's name in its row, given the width of its tag:
-- the list's inside less the grip, the number, the tag, the locate button
-- and the gaps between the six parts (the spacer among them; no ↑ ↓ since
-- spec 11.26 11a). waitWidth: the waiting people's column
-- (section.waitWidth; nil or 0: none), one part more with its gap.
-- The terminal button right of the locate (spec 11.47 stage 2) is one
-- part more in every list (its room kept on a row with none): SMALL and
-- its gap, 28 less for the name.
function section.stopNameRoom(tagWidth, waitWidth)
	local fixed = section.GRIP + section.NUM + tagWidth + 2 * section.SMALL + 6 * section.GAP_TIGHT
	if type(waitWidth) == "number" and waitWidth > 0 then fixed = fixed + waitWidth + section.GAP_TIGHT end
	return math.max(0, section.SUB_INNER - fixed)
end

-- What stands right of the waiting people's column in a stop row: the
-- locate button, the tight gap and the terminal button (spec 11.47 stage
-- 2); the order row's total keeps that room after it (bhp-wait-after), so
-- the total stands under the column.
section.WAIT_AFTER = section.SMALL + section.GAP_TIGHT + section.SMALL

-- The stop list's waypoint rows (ui.lua, spec 11.30) and the map's marks
-- that the next build takes off: the neutral badge's ground this clear
-- (the neutral's own is present.BADGE.NEUTRAL_ALPHA 0.5), its word grey
-- (NeutralLight).
section.WP_GONE_ALPHA = 0.2
-- a waypoint's mark on the lines tab's map (ui.lua, 2026-12-09): smaller
-- than a stop's number badge (present.BADGE.SIZE 20), a stop's round
-- mark's size, so it is told from the stops
section.WP_MARK = 16

------------------------------------------------------------------------
-- the stop list's waiting people's column (spec 3.6 11b)
------------------------------------------------------------------------
-- A fixed column is easier to read. The column
-- is right of the row's spacer, left of its locate button: base's person icon
-- and the number, each number padded at its front with U+2007 FIGURE SPACE (a
-- digit's width in a font with tabular figures) to the
-- column's count of digits, so the numbers end at one x. A number not read is
-- the grey dash alone (section.NO_VALUE, item 7) at the digits' end, the
-- icon's room kept. The thousands' "," is not counted nor padded. Whether
-- the game's font draws U+2007 a digit wide is
-- for the e2e's frame [推測].
section.WAIT_PAD = "\226\128\135"

-- The count of digits of n (a number of people), 1 at least.
function section.waitDigits(n)
	if type(n) ~= "number" or n ~= n then return 1 end
	local d = 0
	for _ in present.thousands(math.floor(math.abs(n) + 0.5)):gmatch("%d") do d = d + 1 end
	return math.max(1, d)
end

-- The column's text of a row: n (a number) padded to digits, the dash
-- padded to it when n is nil.
function section.waitText(n, digits)
	digits = math.max(1, tonumber(digits) or 1)
	if type(n) ~= "number" or n ~= n then
		return string.rep(section.WAIT_PAD, digits - 1) .. section.NO_VALUE
	end
	local t = present.thousands(math.floor(n + 0.5))
	return string.rep(section.WAIT_PAD, math.max(0, digits - section.waitDigits(n))) .. t
end

-- The column's width at font size px for digits digits: the person icon,
-- its gap and the widest number of so many digits (its commas too).
function section.waitWidth(digits, px)
	digits = math.max(1, tonumber(digits) or 1)
	return section.PERSON_ICON + section.PERSON_TIGHT
		+ section.textWidth(present.thousands(10 ^ digits - 1), px or section.FONT.annotation)
end

-- The column of a list (model.waitRows' rows and total): { digits (the
-- widest number's, the total's among them), texts (by row, nil for a row
-- with none), total (its text, nil when the list has none to add: no row
-- with a number), width (section.waitWidth at px) }.
function section.waitColumn(rows, total, px)
	local digits = 1
	for _, r in ipairs(type(rows) == "table" and rows or {}) do
		if not r.none and type(r.n) == "number" then digits = math.max(digits, section.waitDigits(r.n)) end
	end
	if type(total) == "number" then digits = math.max(digits, section.waitDigits(total)) end
	local texts, any = {}, false
	for i, r in ipairs(type(rows) == "table" and rows or {}) do
		if not r.none then
			texts[i] = section.waitText(r.n, digits)
			any = true
		end
	end
	return { digits = digits, texts = texts, total = any and section.waitText(total, digits) or nil,
		width = section.waitWidth(digits, px) }
end

-- How a name and the tags after it share a row (spec
-- 3.6): on one line when the whole name fits beside the tags
-- (beside: the name's room with the tags in the row); else the tags go on
-- a line of their own under the name, which then has the room without
-- them (full) and wraps only when it is wider than that too, at its spaces
-- and hyphens (wrapLines). The name is never cut with "..."
-- nor wrapped beside its tags: a row with tags beside a wrapped name was
-- higher at the small font than at the large one, where the tags went under
-- (why the earlier rule of six characters is gone). name: the text; px: its font
-- size; tagW: the tags' width (0: none).
-- Returns { below (the tags under the name), room (the name's), width
-- (the name on one line), beside, lines (the name's) }.
function section.nameTagsLayout(name, px, tagW, beside, full)
	local width = section.textWidth(name, px)
	local out = { width = width, beside = beside }
	if (tagW or 0) > 0 and width > beside then
		out.below, out.room = true, full
	else
		out.below, out.room = false, beside
	end
	out.lines = section.wrapLines(name, px, out.room)
	return out
end

-- How a stop's row in the lines tab's stop list lays its name and its tags
-- (the waiting count or "new" / "transfer" with "not connected by road",
-- and an excluded stop's grey word) out, at the font setting's sizes F
-- (section.fonts): nameTagsLayout in the list's row (stopNameRoom); the
-- tags under the name wrap at their own spaces in the name's room.
-- tag: the tags' text ("" none); excl: the excluded word (nil: none);
-- waitW: the waiting people's column (stopNameRoom). Returns
-- nameTagsLayout's with tagLines (the tags' when below, else { tag }) and
-- tagRoom (theirs when below).
function section.stopRowLayout(name, tag, excl, F, waitW)
	F = F or section.fonts()
	local tagW = section.textWidth(tag, F.annotation)
	local exclW = excl and (section.textWidth(excl, F.body) + section.GAP_TIGHT) or 0
	local out = section.nameTagsLayout(name, F.body, tagW + exclW, section.stopNameRoom(tagW + exclW, waitW),
		section.stopNameRoom(0, waitW))
	if out.below then
		out.tagRoom = math.max(0, out.room - exclW)
		out.tagLines = section.wrapLines(tag, F.annotation, out.tagRoom)
		-- wrapped: the tags' lines stand in a column, the excluded word on
		-- a line of its own above them, so they take the whole room
		if #out.tagLines > 1 and exclW > 0 then
			out.tagRoom = out.room
			out.tagLines = section.wrapLines(tag, F.annotation, out.tagRoom)
		end
	else
		out.tagLines = { tostring(tag or "") }
	end
	return out
end

-- The order row under a group's stop list (ui.lua: "Stop order: ..." of
-- the three kinds, the button "Reorder as recommended" and the waiting
-- people's total; spec 3.6 11b 6) at the font setting's sizes F
-- (section.fonts). Its parts: the grip's empty column, the word, the
-- button (the sort icon and its text), the spacer and the total's part
-- (the column's cell, GAP_TIGHT and a locate button's room, so the total
-- stands under the column), GAP apart (bhp-srow). It was one line whatever
-- its width, and with en's large text the word and the button pushed the
-- total right of the column and past the list (BHP-63 [計測]). As a stop row sends its tags under its name
-- when the row would be too wide (stopRowLayout): on one line when it fits
-- the list's inside (SUB_INNER); else the button goes on a line of its own
-- under the word, and the word keeps the total beside it, wrapping (at its
-- spaces) only past the room the total leaves, so the total is never
-- moved off the column. word, btn: the texts; waitW: the column's width
-- (section.waitWidth; nil: no total drawn). Returns { below (the button
-- on its own line), width (the row on one line), room (the word's), lines
-- (the word's), wordW, buttonW, totalW, rowW (the first line as drawn),
-- buttonRowW (the button's line, nil when not below) }.
function section.orderRowLayout(word, btn, F, waitW)
	F = F or section.fonts()
	local A = F.annotation
	local G = section.GAP
	local wordW = section.textWidth(word, A)
	local buttonW = buttonWidth({ section.iconWidth("sort"), section.textWidth(btn, A) })
	local totalW = (type(waitW) == "number" and waitW > 0) and (waitW + section.GAP_TIGHT + section.WAIT_AFTER) or nil
	-- grip, word, button, spacer (0) and the total: a gap between each two
	local parts = { section.GRIP, wordW, buttonW, 0 }
	if totalW then parts[#parts + 1] = totalW end
	local width = rowWidth(parts, G)
	local out = { width = width, wordW = wordW, buttonW = buttonW, totalW = totalW }
	if width <= section.SUB_INNER then
		out.below, out.lines, out.rowW = false, { tostring(word or "") }, width
		out.room = math.max(0, section.SUB_INNER - (width - wordW))
		return out
	end
	-- the first line: grip, word, spacer and the total
	local fixed = rowWidth(totalW and { section.GRIP, 0, 0, totalW } or { section.GRIP, 0, 0 }, G)
	out.below = true
	out.room = math.max(0, section.SUB_INNER - fixed)
	out.lines = section.wrapLines(word, A, out.room)
	local widest = 0
	for _, l in ipairs(out.lines) do widest = math.max(widest, section.textWidth(l, A)) end
	out.rowW = fixed + widest
	out.buttonRowW = rowWidth({ section.GRIP, buttonW }, G)
	return out
end

-- How a row of the stops tab's excluded list lays its name and its tag
-- ("existing" / "planned") out, at the font setting's sizes F: as a stop's
-- row in the lines tab (nameTagsLayout:
-- no "..." there either), the show and put-back buttons staying at the
-- row's right. tag: the tag's text; back: the put-back button's word.
-- Returns nameTagsLayout's.
function section.excludedRowLayout(name, tag, back, F)
	F = F or section.fonts()
	local tagW = section.textWidth(tag, F.annotation)
	local backW = buttonWidth({ section.textWidth(back, F.annotation) })
	return section.nameTagsLayout(name, F.body, tagW, section.excludedNameRoom(tagW, backW),
		section.excludedNameRoom(0, backW))
end

-- The side column's height (BHP-34, BHP-35). It was capped at the
-- map's height + 60 and its scroll fixed at the map's - 120, numbers from
-- before the rows under the map grew: the left column ended lower than the
-- tabs (a band right of Undo / Redo). "grow" (9369598, BHP-34's fix) wrote
-- no height and let the side, the tabs, the tab's column and the scroll
-- stretch (gravity -1): the side then ended with the left column
-- [計測, one group], but with three groups the window was
-- 716 UI px high and the list scrolled about 15 [計測, a played game,
-- BHP-35]; that the list asked for its cards' height and the side pushed
-- the window up to its maxSize is the reading of those values [推測: the
-- window's own rectangle was not read]. "cap" (the default): the side and the tabs are exactly the left
-- column's height (sideHeight, CSS min = max), so the cards never ask for
-- more; the tab's column and the scroll still stretch (gravity -1) inside
-- that, and the scroll takes what the foot leaves and scrolls the rest.
-- "grow" and "fixed" stay as the e2e's layout command's switches, to
-- compare in a game without a restart: "fixed" gives heights in UI px (a
-- StyleSheet per widget).
section.LAYOUT_SIDES = { "cap", "grow", "fixed" }
-- The bars over and under the map (spec 11.26 4, 5a, 6): over it the
-- ranges toggle and the zoom, under it
-- the legend and Undo / Redo, one row each, BAR_HEIGHT high (base's small
-- buttons 24 and the toggle's padding 3 + 3) with BAR_GAP between a bar and
-- the map, the same on both tabs (BHP-32: the window's height does not change
-- with the tab; the lines tab keeps the toggle's place empty). The legend is
-- swatches and short words on one line, not a sentence that wraps (the three
-- rows under the map of before took 109 UI px with a legend of 3 lines
-- [計測]). The left column is the map + UNDER_HEIGHT: 520 + 68 = 588,
-- the same on both tabs [ソース: the CSS's min = max; to be measured,
-- layoutrect's gaps.rows].
section.BAR_HEIGHT = 30
section.BAR_GAP = 4
section.UNDER_HEIGHT = 2 * (section.BAR_HEIGHT + section.BAR_GAP)
-- The legend under the map on two lines (spec 3.3 and
-- 11.28 14 (c)): when its entries do not fit the bar's first line beside
-- Undo / Redo, the ones past it go on a second line under it, LEGEND_ROW2
-- high (the annotation's 17 px at the large font is about 24 high, the
-- Chart's 1.39 a font size [推測: a TextView's line height is not on
-- record]); Undo / Redo stay at the first line's right. The bar is that
-- much higher and the map that much lower: the window's height does not
-- change. An entry is its swatch, GAP_TIGHT and its word (bhp-legend-item),
-- LEGEND_GAP between two (bhp-legend).
section.LEGEND_ROW2 = 24
section.LEGEND_GAP = section.GAP
function section.legendItemWidth(swatchW, textW)
	return (swatchW or 0) + section.GAP_TIGHT + (textW or 0)
end
-- The legend's lines in a bar barW wide (UI px; the map's width) for its
-- entries' widths (legendItemWidth, in order): the first line holds what
-- fits beside Undo / Redo (barW less the two small buttons and the bar's
-- three gaps: the legend, the spacer, Undo, Redo), in order; from the
-- first that does not fit, the rest go on the second line, in order (no
-- later entry is pulled up past it). Returns { rows = { {i...}, {i...} }
-- (one row when all fit), room (the first line's), width (all on one
-- line), extra (what the bar is higher: 0 or LEGEND_ROW2) }.
function section.legendRows(widths, barW)
	widths = type(widths) == "table" and widths or {}
	local room = (barW or 0) - 2 * section.SMALL - 3 * section.GAP_TIGHT
	local first, second, used, all = {}, {}, 0, 0
	for i, w in ipairs(widths) do
		all = all + w + (i > 1 and section.LEGEND_GAP or 0)
		local add = w + (#first > 0 and section.LEGEND_GAP or 0)
		if #second == 0 and used + add <= room then
			first[#first + 1] = i
			used = used + add
		else
			second[#second + 1] = i
		end
	end
	local rows = { first }
	if #second > 0 then rows[2] = second end
	return { rows = rows, room = room, width = all, extra = #second > 0 and section.LEGEND_ROW2 or 0 }
end
-- The side's and the tabs' height in "cap" (UI px): the left column's.
-- mapHeight: geometry.HEIGHT.
function section.sideHeight(mapHeight)
	return mapHeight + section.UNDER_HEIGHT
end
-- (The window's highest was the map's height + 260 = 780 UI px until the
-- window followed its edges: BHP-35, a side as tall as its cards
-- pushed the window to it. Now it is WINDOW_MAX_VH of the screen, and the
-- side's height in "cap" is what keeps the cards from pushing it.)
-- The window's widest (bhp.css.lua's Window maxSize width, UI px): the
-- window is resizable (ui.lua) and its least width is the one the map and
-- the side need. 1800 is base's own cap for its resizable statistics
-- window (build 40456 statistics.css.lua: at most 1800 wide [ソース]); with
-- the planner's left margin 30 it ends at 1830, inside a 1920 screen at UI
-- scale 1. The content follows the window (section.resizeLayout).
section.WINDOW_MAX_W = 1800
-- The window's highest (its CSS maxSize height): base's own for its
-- resizable statistics window when detached (build 40456
-- statistics.css.lua: "90vh" [ソース]); the planner's content follows the
-- height up to it.
section.WINDOW_MAX_VH = 0.9

-- The window follows its edges (the tabs' width stays,
-- the map grows, and the list takes the added height): what the window has
-- over the size it opens at goes to the map, the width all of it, the height
-- to the map and, as the side is as tall as the left column (sideHeight), to
-- the side, whose tab and group list stretch (gravity -1) while the tabs' row
-- and the foot keep their heights. The side's width (SIDE) and the rows under
-- the map stay. In steps of RESIZE_STEP UI px (the CSS has a class per step
-- for the side's height and the width of the rows under the map,
-- bhp.css.lua), at most RESIZE_MAX_DW wider (WINDOW_MAX_W) and RESIZE_MAX_DH
-- higher (past it the window has room under the content).
section.RESIZE_STEP = 4
section.RESIZE_MAX_DH = 1200
-- the least window width less the map's (bhp.css.lua: the map's right
-- margin 8, the side, the content's padding 8 + 8)
section.WINDOW_FIXED_W = section.SIDE + 24
function section.resizeMaxDw(baseW)
	return section.WINDOW_MAX_W - (baseW + section.WINDOW_FIXED_W)
end
-- One extra (UI px, any number) to a step: down to a whole RESIZE_STEP,
-- within 0..max; 0 for no number.
local function resizeStep(d, max)
	if type(d) ~= "number" or d ~= d or not (d > 0) then return 0 end
	local q = math.floor(d / section.RESIZE_STEP + 1e-9) * section.RESIZE_STEP
	return math.max(0, math.min(q, math.floor(max / section.RESIZE_STEP) * section.RESIZE_STEP))
end
-- The planner's parts for a window dw wider and dh higher than it opens
-- (UI px, from the window's size): { dw, dh (in steps, within the
-- limits), mapW, mapH (the map), sideH (the side and the tabs, the left
-- column's height), underW (the rows under the map), windowW (the least
-- window width that holds them) }. baseW, baseH: the map's base size
-- (geometry.BASE_WIDTH, BASE_HEIGHT).
function section.resizeLayout(dw, dh, baseW, baseH)
	local qw = resizeStep(dw, section.resizeMaxDw(baseW))
	local qh = resizeStep(dh, section.RESIZE_MAX_DH)
	local mapW, mapH = baseW + qw, baseH + qh
	return { dw = qw, dh = qh, mapW = mapW, mapH = mapH, sideH = section.sideHeight(mapH), underW = mapW,
		windowW = mapW + section.WINDOW_FIXED_W }
end
-- The classes of one step (bhp.css.lua makes one per step, ui.lua draws
-- them): the side's and the tabs' height h, the width w of the rows under
-- the map and of its legend
function section.sideHClass(h) return "bhp-sideh-" .. string.format("%d", h) end
function section.tabsHClass(h) return "bhp-tabsh-" .. string.format("%d", h) end
-- the bars over and under the map: as wide as the map, BAR_HEIGHT high
function section.barWClass(w) return "bhp-barw-" .. string.format("%d", w) end

-- The lines tab's route bar at the left of the bar over the map (spec
-- 3.9): the group's colour square,
-- its name, "経路" and the switch. The name is never cut: past the room the
-- bar leaves it it wraps (spec 3.9: "名前を … で切らずに折り返す", as 3.6).
-- ROUTE_NAME_GAP: after the name, before "経路" (the mock's 12 screen px
-- margin and the bar's 6 between parts = 12 + 6 = 18 screen px, at the
-- kit's 1.5: 12 UI, of which the bar's GAP_TIGHT 4 is one)
section.ROUTE_NAME_GAP = 8
-- What the name may take: the bar's width barW less the square and its
-- margin, the gaps, "経路" (routeW, its width at the font drawn), the switch
-- (switchW, both buttons), the zoom's three small buttons at the right and
-- the pencil right after the name.
-- switchW nil: no "経路" and no switch (routeW too; since spec 11.51 every
-- group's bar has them, a tram group's too).
function section.routeNameRoom(barW, routeW, switchW)
	local gap = section.GAP_TIGHT
	local w = (type(barW) == "number" and barW or 0) - section.SWATCH - section.SWATCH_MARGIN - section.ROUTE_NAME_GAP
	if switchW then w = w - (routeW or 0) - switchW - 2 * gap end
	-- the spacer and the zoom: three small buttons, a gap before each
	w = w - 3 * (section.SMALL + gap) - gap
	-- the pencil after the name
	w = w - gap - section.SMALL
	return math.max(0, w)
end
-- The field that takes the place of the name and its pencil while the name
-- is typed: as wide as NAME_FIELD, or what the two may take (room:
-- routeNameRoom's) when that is less, down to a whole NAME_FIELD_STEP (the
-- CSS has a class per step).
section.NAME_FIELD = 220
section.NAME_FIELD_STEP = 4
function section.nameFieldWidth(room)
	local step = section.NAME_FIELD_STEP
	local w = math.min(section.NAME_FIELD, (room or 0) + section.GAP_TIGHT + section.SMALL)
	return math.floor(w / step) * step
end
function section.nameFieldClass(w) return "bhp-namefield-" .. string.format("%d", w) end
-- The width of the switch's two buttons at a font of px with the words
-- given (the drawn language's): each the wider of its least (segWordStyle's
-- minSize for the language drawn, T, and its padding: what the button's
-- class bhp-segw-<w> gives) and its word with SEG_PAD_X each side.
function section.routeSwitchWidth(words, px, T)
	local st = section.segWordStyle("route", T)
	local least = st.minSize[1] + 2 * section.SEG_PAD_X
	local w = 0
	for _, s in ipairs(type(words) == "table" and words or {}) do
		w = w + math.max(least, section.textWidth(s, px) + 2 * section.SEG_PAD_X)
	end
	return w
end
section.SCROLL_MIN = 120

-- The lines tab's open stop list gets at least LIST_ROWS_MIN rows of the
-- group list's height (at the font
-- setting's medium and large the list showed about 80 px). The heights
-- below are estimates in UI px, from an e2e's layoutrect
-- [計測: a row of buttons 34 at medium, 36-37 at large; the tab 523-528 of
-- a 588 side; the foot, less its sentence of 2 lines, about 85 at medium
-- and 92 at large] and a text line at 1.39 times its font (the legend's
-- second line, [推測]). They err on the high side: a list that would fit
-- is taken as not fitting rather than the other way.
section.LIST_ROWS_MIN = 3
-- a row of buttons (a group's first row, a line row, its values below)
function section.rowHeight(F)
	return math.max(34, math.ceil((F or section.FONT).body * 1.9))
end
-- one line of body text
function section.lineHeight(F)
	return math.ceil((F or section.FONT).body * 1.39)
end
-- a stop row of one line (its grip, its name)
function section.listRowHeight(F)
	return math.max(section.GRIP + 6, section.lineHeight(F) + 8)
end
-- the foot under the group list: its margin, the rows over the main
-- button (the lines tab's vehicles to buy), the main button, and rows under
-- it (the lines tab's two consist lists)
function section.footHeight(F, over, under)
	local row = section.lineHeight(F) + 3
	return 4 + (over or 0) * section.rowHeight(F) + row + (under or 0) * row + ((under or 0) > 0 and 8 or 0)
end
-- The group list's height when the foot is under it: the side less the
-- tabs' row, the tab's padding and the foot (at least SCROLL_MIN).
function section.listRoom(sideH, footH)
	return math.max(section.SCROLL_MIN, sideH - section.TABS_HEAD - 2 * section.TAB_PAD - footH)
end
-- What an open stop list needs of the group list (UI px): its section's
-- top (the card's padding and the rows over the list: rowsAbove) and
-- LIST_ROWS_MIN rows of the list, with the section brought to the list's
-- top (ui.lua scrollToCurrent).
function section.listNeed(rowsAbove, F)
	return section.CARD_PAD[1] + (rowsAbove or 1) * section.rowHeight(F)
		+ section.LIST_ROWS_MIN * section.listRowHeight(F) + section.CARD_PAD[3]
end
-- fixed's heights when the e2e gives none: the left column (sideHeight),
-- the tabs' row of indicators (about 43, base's finance window), the
-- tab's padding and a foot of the main button and
-- one line [推測: the e2e gives the measured ones]
section.TABS_HEAD = 43
section.FOOT_GUESS = 72

-- The coverage and the people at the right end of the tabs' row (spec
-- 11.14): base's TabWidget has no place for a part beside its tabs
-- (builtin.d.tl:1088-1112 [ソース]), so the row lies over it, the way
-- base's own windows lay a part over another (a FloatingLayout: the
-- station window's terminal warning, station_group.tl:337-361 [ソース]).
-- It is as high as the tabs' row (TABS_HEAD) and keeps the tab's padding
-- at its right, so its numbers end where the tab's content does.
section.COVER_PAD = section.TAB_PAD

-- The row's width: the coverage's icon and "100%", the people's icon and
-- "people/total" (present.thousands, ASCII), GAP_TIGHT inside each, GAP
-- between them, COVER_PAD at the right. The tests check it against the
-- room the tabs leave (coverRoom). F: the fonts drawn (section.fonts, nil
-- the small ones); noIcons: the two icons left out. The settings' gear at
-- its end is not in it (GEAR_ROOM).
section.GEAR_ROOM = section.GAP + section.SMALL
function section.coverWidth(people, total, F, noIcons)
	local B = (F or section.FONT).body
	local function group(iconName, s)
		local iw = noIcons and 0 or section.iconWidth(iconName)
		return iw + (iw > 0 and section.GAP_TIGHT or 0) + section.textWidth(s, B)
	end
	return group("coverage", "100%") + section.GAP + group("people", tostring(people) .. "/" .. tostring(total))
		+ section.COVER_PAD
end

-- The tab indicators' width: each tab's text at the indicator's font
-- (font-scale-tab-widget-indicator, small 16) and
-- its padding 18 on each side (builtin.css.lua:740-747). texts: the
-- tabs' labels in the language drawn. F: the fonts drawn (the indicator's
-- is taken as the headline's: both 16 at the small font [推測]).
section.TAB_FONT = 16
section.TAB_TEXT_PAD = 18
function section.tabsWidth(texts, F)
	local w = 0
	for _, s in ipairs(texts or {}) do w = w + section.textWidth(s, F and F.headline or section.TAB_FONT) + 2 * section.TAB_TEXT_PAD end
	return w
end
-- What the tabs leave at the right of their row for the coverage row
function section.coverRoom(texts, F)
	return section.SIDE - section.tabsWidth(texts, F)
end
-- Whether the coverage row has its two icons: without them where the row
-- with the settings' gear would run over the tabs. They are wider than the
-- gear, so the row never takes more than it did before it had one.
function section.coverIcons(texts, people, total, F)
	return section.coverWidth(people, total, F) + section.GEAR_ROOM <= section.coverRoom(texts, F)
end

-- The heights of the "fixed" layout: { side, scroll } (UI px) from the
-- e2e's max (the side's and the tabs' height) and scroll, or the guesses.
-- mapHeight: geometry.HEIGHT.
function section.fixedHeights(mapHeight, max, scroll)
	local side = max or section.sideHeight(mapHeight)
	return { side = side, scroll = scroll or (side - section.TABS_HEAD - 2 * section.TAB_PAD - section.FOOT_GUESS) }
end

return section
