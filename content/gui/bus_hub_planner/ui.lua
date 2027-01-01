-- Bus Hub Planner: the window (react recipes). Left the minimap with, under
-- it, the building display, the map's legend and Undo/Redo; right two tabs
-- (base's TabWidget): the stops (the placement options, the excluded stops,
-- placing them) and the lines (the hub, the groups, building). The agreed
-- mock is the reference (placing stops and
-- editing lines are apart). The map and the
-- row under it stay for both tabs; only the right side changes, and only a
-- click on a tab changes it.
--
-- The map is a FloatingLayout: a Chart underneath draws the building cells
-- and the lines (streets, routes) as LINE series on 0..1 axes, buttons on
-- top are the stops and the hubs (the way Gegenlinien Reverse Lines draws
-- its route map); the stops' ranges are see-through discs placed as the
-- stops are (spec 11.5, present.FILL). The building cells were Components
-- with a styled size and colour, but those styles never matched (base
-- styles builtin.Component as R::Component) and the cells drew nothing
-- (BHP-3); a building is a small square filled with thin chart
-- strokes, drawn as the streets are (geometry.dot, BHP-5). Its size is
-- geometry.WIDTH/HEIGHT: the size its Chart is measured at (resize.lua,
-- BHP-48: the Chart stretches with the window; the base classes of
-- bhp.css.lua as the window opens, a StyleSheet asks for more when the
-- player makes the window larger, section.resizeLayout). The Chart keeps a fixed
-- strip free inside its box (left 8, right 2 screen px by its formula; its
-- font at 1 takes the rest almost away, BHP-31), so its lines sit up to that
-- much off the buttons.
--
-- No game calls in the recipe bodies: react runs them on worker threads too
-- (a game call there is not safe). open() reads the town on the main
-- thread and hands the model to the window; the running game's numbers come
-- in a react.enqueueJoin (model.refreshLive). Every body and callback runs
-- through guard.lua, so an error shows in the window and in the log instead
-- of reloading the UI.
--
-- Every recipe returns a layout at its root (BoxLayout, FloatingLayout), and
-- the window's content is one too: base's C++ react_transform takes only a
-- layout as a recipe's child ("Recipe child must be a layout", in the game
-- binary) and fails the whole step after the recipe returned, out of reach of
-- any pcall (found with a Component as a plugin's root; the
-- planner's root was a Component, BHP-1). A Component goes inside one.
--
-- Opening the window leaves marks (diag.lua) while an e2e runs, and the
-- open command's parts draws only a part of it, to find which part makes a
-- step fail (docs/e2e.md).
--
-- The symbols on the buttons are ASCII or glyphs that both Lato (English and
-- the other Latin-script languages) and the Noto CJK fonts have: the game
-- draws a glyph its language's font lacks as "?", with no fallback (▸, ＋
-- and ⤢ showed as "?" in an English game). tests/test_glyphs.py keeps it so.
local function build()
	local builtin = ug_require "::/gui/main/builtin.lua"
	-- the icons shrink to their box, as base's construction windows have it
	local AUTOFIT = nil
	pcall(function() AUTOFIT = builtin.type.ImageViewScaling.AutoFit end)
	local react = ug_require "::/gui/main/react.lua"
	local geometry = require "hummer_bus_hub_planner::/gui/bus_hub_planner/geometry.lua"
	local model = require "hummer_bus_hub_planner::/gui/bus_hub_planner/model.lua"
	local planMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/plan.lua"
	local weights = require "hummer_bus_hub_planner::/gui/bus_hub_planner/weights.lua"
	local present = require "hummer_bus_hub_planner::/gui/bus_hub_planner/present.lua"
	local coverage = require "hummer_bus_hub_planner::/gui/bus_hub_planner/coverage.lua"
	local buildMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_build.lua"
	local hand = require "hummer_bus_hub_planner::/gui/bus_hub_planner/handstop.lua"
	local read = require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_read.lua"
	-- what each button and gesture does (the remote probe's commands call the
	-- same, through e2e_bridge)
	local controls = require "hummer_bus_hub_planner::/gui/bus_hub_planner/controls.lua"
	local bridge = require "hummer_bus_hub_planner::/gui/bus_hub_planner/e2e_bridge.lua"
	-- A waypoint taken off the game's line (model.dropWaypoint, spec 11.48):
	-- the game answers in a later frame, after the line is read again the
	-- window then (the bridge's planner, as the open's turn of the loops)
	-- is drawn again
	local function redrawLater(m)
		return function()
			local p = bridge.planner
			if p and p.m == m and p.refresh then p.refresh() end
		end
	end
	local guard = require "hummer_bus_hub_planner::/gui/bus_hub_planner/guard.lua"
	local diag = require "hummer_bus_hub_planner::/gui/bus_hub_planner/diag.lua"
	local mousetrace = require "hummer_bus_hub_planner::/gui/bus_hub_planner/mousetrace.lua"
	-- the record of the player's actions and the builds (BHP-67)
	local trace = require "hummer_bus_hub_planner::/gui/bus_hub_planner/trace.lua"
	local proto = require "hummer_bus_hub_planner::/gui/bus_hub_planner/e2e_proto.lua"
	-- the measures and icons of a group's section
	local section = require "hummer_bus_hub_planner::/gui/bus_hub_planner/section.lua"
	-- the longest name a group's field takes
	local namestore = require "hummer_bus_hub_planner::/gui/bus_hub_planner/namestore.lua"
	local replaceDialog = require "hummer_bus_hub_planner::/gui/bus_hub_planner/replace_dialog.lua"
	local consistadd = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consistadd.lua"
	-- the gear and the settings' window (spec 11.90)
	local settingsWin = require "hummer_bus_hub_planner::/gui/bus_hub_planner/settings_window.lua"
	-- base's "Select Terminals" from a built group's stop row (spec 11.47
	-- stage 2)
	local terminal = require "hummer_bus_hub_planner::/gui/bus_hub_planner/terminal.lua"
	-- a vehicle row's right-click menu (spec 11.72)
	local vehmenu = require "hummer_bus_hub_planner::/gui/bus_hub_planner/vehmenu.lua"
	local kindswitch = require "hummer_bus_hub_planner::/gui/bus_hub_planner/kindswitch.lua"
	-- the content follows the window's size
	local resizeMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/resize.lua"
	-- spike: what the window's onMovedChange hands over (the e2e's state
	-- windowMoved; read only, the window's behaviour unchanged)
	local linewatch = require "hummer_bus_hub_planner::/gui/bus_hub_planner/linewatch.lua"
	local windowMove = require "hummer_bus_hub_planner::/gui/bus_hub_planner/windowmove.lua"
	-- spike: whether base's platform choice can be reached from here (the
	-- e2e's read vanillaprobe; read only, run only when asked)
	local spikeTerminal = require "hummer_bus_hub_planner::/gui/bus_hub_planner/spike_terminal.lua"
	bridge.vanillaProbe = function()
		-- by name where the name is known (the GUI Lua's _G is not on
		-- record), through _G for _react
		local function global(name)
			local ok, v = pcall(function() return _G[name] end)
			if ok then return v end
			return nil
		end
		local function direct(fn, name)
			local ok, v = pcall(fn)
			if ok and v ~= nil then return v end
			return global(name)
		end
		return spikeTerminal.probe({ react = react, debug = direct(function() return debug end, "debug"),
			package = direct(function() return package end, "package"),
			api = direct(function() return api end, "api"), global = global })
	end

	local T = model.T
	-- the planner window's id (BhpWindow below; the size follow reads it)
	local WINDOW_ID = "hummer_bhp.window"
	-- the open window (set by open() below; declared here for the replace
	-- dialog, which opens on its window container)
	local current = nil
	local H, V = builtin.type.Orientation.Horizontal, builtin.type.Orientation.Vertical
	local ZONE_KEY = "hummer_bhp_hover"
	-- the streets' lines drawn at most, counted as cut to the view and its
	-- margin: a guard for the Chart, whose cost per line is not measured
	-- [推測: 400 holds it light]; to be set again from a measure on a town
	-- bigger than Bewdley (BHP-90)
	local MAX_ROAD_SERIES = 400
	local MAX_CELLS = 350
	-- the hub's tag and a stop as the hub, in pixels (bhp.css.lua
	-- sizes them from geometry.HUB_TAG etc. too)
	local HUB_TAG, HUB_STOP = geometry.HUB_TAG, geometry.HUB_STOP
	local RAIL_MARK = geometry.RAIL_MARK
	-- The map's layers over one another, bottom up. The engine draws a
	-- FloatingLayout's child that was attached last on top, whatever its
	-- place in children [推測: it fits BHP-92 and BHP-93, and the
	-- author of "Better Minimap" saw it on his, minimap_hud.script.tl], so
	-- marks placed side by side in the map changed their order when the
	-- map was moved or another group chosen. Every layer is attached on the
	-- map's first draw and stays, also an empty one; a mark comes and goes
	-- inside its own.
	--   under, over: the range discs (the e2e's fill order), the map's
	--   Chart after under, no layer: it never goes
	--   flow: the running light; rects: the stops' rectangles
	--   waypoints, rail: spec 3.6, 3.3: under the stops' marks
	--   What is seen on top takes the mouse (spec 3.3, BHP-91), so a mark
	--   with no picture (over its stop's rectangles) is under every stop's
	--   or hub's mark with one that it can reach:
	--   aimsUnder: those that reach a number; numbers; aims: the others;
	--   hub: the "HUB" tag and the "H"; stops: the marks with a picture
	--   hand: where a stop would go by hand (BhpHandGhost)
	--   label: the hovered stop's name; calib; weights; menus
	local MAP_LAYERS = { "under", "flow", "over", "rects", "waypoints", "rail", "aimsUnder", "numbers", "aims", "hub",
		"stops", "hand", "label", "calib", "weights", "menus" }

	local function text(s, class)
		return builtin.TextView{ meta = { class = class or "bhp-text" }, text = tostring(s or "") }
	end
	-- A number of people: base's person icon (section.ICON.person, white)
	-- and the number (spec 11.26 3a, 3b; 11b's waiting people take it too).
	-- n: the number's text (present.thousands), textClass its TextView's
	-- classes, opts { class (the Component's), iconClass, tooltip,
	-- transparent (mouse-transparent: a label over the map's marks) }. The
	-- icon is left out when it cannot be drawn (section.UNREADABLE)
	-- (opts.icon: another of section.ICON than the person, the stops tab's
	-- label's town and industry, spec 11.41; a path the game cannot read
	-- leaves the number alone)
	local function personNumber(n, textClass, opts)
		opts = opts or {}
		local path = section.icon(opts.icon or "person")
		local kids = {}
		if path then
			kids[#kids + 1] = builtin.ImageView{ meta = { class = opts.iconClass or "bhp-person-icon" }, path = path,
				scaling = AUTOFIT }
		end
		kids[#kids + 1] = text(n, textClass)
		return builtin.Component{ meta = { class = opts.class or "bhp-person", tooltip = opts.tooltip },
			mouseTransparent = opts.transparent == true or nil,
			layout = builtin.BoxLayout{ orientation = H, children = kids } }
	end
	local function row(children, class)
		return builtin.Component{ meta = { class = class or "bhp-row" },
			layout = builtin.BoxLayout{ orientation = H, children = children } }
	end
	-- ref: a node ref the e2e measures (layoutrect), sheet: a StyleSheet
	-- of its own (the e2e's fixed layout); both nil in play's usual draw
	local function col(children, class, ref, sheet)
		local params = { meta = { class = class or "bhp-col", styleSheet = sheet },
			layout = builtin.BoxLayout{ orientation = V, children = children } }
		if ref then return builtin.Component(react.ref(ref), params) end
		return builtin.Component(params)
	end
	local function button(label, onClick, opts)
		opts = opts or {}
		return builtin.Button{ meta = { class = opts.class or "bhp-button", tooltip = opts.tooltip,
			enabled = opts.enabled ~= false }, content = text(label, opts.textClass or "bhp-button-text"),
			onClick = guard.wrap("click " .. tostring(label), onClick) }
	end
	-- a recipe's root: a layout around the node (see the header)
	local function root(children)
		return builtin.BoxLayout{ orientation = V, children = children }
	end
	-- what a recipe draws when its body failed (guard logged it): a root
	local function errorView(msg)
		return root({ text(T("BHP_UI_ERROR", { why = guard.shortError(msg) }), "bhp-text, bhp-message") })
	end
	-- the parts the open command asked for (e2e_proto.PARTS), "all" for
	-- anything else
	local function partsOf(v)
		for _, x in ipairs(proto.PARTS) do
			if v == x then return v end
		end
		return "all"
	end
	local function vec4(rgb, a)
		return api.type.Vec4f.new(rgb[1], rgb[2], rgb[3], a or 1)
	end
	-- the thin grey lines nobody here made, and the streets: dark since
	-- spec 11.10, so the groups' lines stand out (present.MAP_COLORS, trial
	-- values)
	local GREY = present.MAP_COLORS.OTHER_LINE
	local ROAD = present.MAP_COLORS.ROAD
	-- tram track, as the colour of the street's own line (no rails
	-- beside it): to lay (the tram groups'
	-- reservation), failed at a build in this window, and no catenary on a
	-- built group's way in the years only electric trams are on sale: base's
	-- Warning #daa520 (the group's row about it is a warning too) [推測:
	-- told apart from the orange in a game]. A street with track and none of
	-- these keeps the street's colour (the dark one
	-- was hard to tell). The width the street's (ROAD's 3)
	local TRACK_PLAN = present.PLAN_ORANGE
	local TRACK_FAIL = present.MAP_COLORS.TRACK_FAIL
	local ONEWAY, ONEWAY_EDGE = present.MAP_COLORS.ONEWAY, present.MAP_COLORS.ONEWAY_EDGE
	local ONEWAY_WIDTH = present.ONEWAY_WIDTH
	local ONEWAY_EDGE_WIDTH = present.ONEWAY_WIDTH + 2 * present.ONEWAY_EDGE_W
	local TRACK_WIDTH = 3
	local MAX_TRACK_SERIES = 240
	-- the groups' routes: built, a solid line (the current group's wider);
	-- new, changed or with no way on the streets, the same colour thin and
	-- see-through (the list of 2026-11-30, 5: no dashes). The thin widths
	-- and the alpha were not given [推測: half the width, under half the
	-- alpha, to be seen in a game]
	local ROUTE_WIDTH, ROUTE_WIDTH_OTHER, ROUTE_ALPHA = 4, 2, 0.95
	local ROUTE_FAINT_WIDTH, ROUTE_FAINT_WIDTH_OTHER, ROUTE_FAINT_ALPHA = 2, 1, 0.45
	-- the current group's thin line as opaque as a built one: at 0.45, and
	-- blinking on top of it, it was barely seen on the dark map; built and not built still differ by the
	-- width. The other groups' thin lines stay 0.45, so the current one stands
	-- out [推測: a provisional value, kept here alone]
	local ROUTE_FAINT_ALPHA_CURRENT = 0.95
	-- the routes off the street's middle, to the side their lanes are on,
	-- by map pixels, not metres (a lane's 2 m is about a
	-- pixel on the map): the blinking line of the current group (6 px by
	-- default, present.FLOW_DEFAULT) keeps off the track's line (3 px) with 0.5
	-- px between, so the street's colour shows beside it and a line the other
	-- way runs on the other side [推測: to be seen in a game]
	local ROUTE_OFFSET_PX = geometry.ROUTE_OFFSET_PX
	-- the stops tab's ranges (the toggle under the map): one disc each
	-- (present.FILL), the hovered one's darker. At most this many, so a town
	-- of many stops does not place hundreds more components on every draw
	-- (the streets' cap is MAX_ROAD_SERIES)
	local MAX_RANGES = 200
	-- the discs the e2e's fill measure = true can read (BHP-33): node refs
	-- for the first this many placed. A fixed count, made on every draw, so
	-- the map's hooks keep their order whatever the switch; a ref is only
	-- given to a disc while the switch is on, so play draws as before
	local FILL_REFS = 16
	-- How a drag moves the map. The streets, routes, track and building dots
	-- are worked out once per zoom for the view and PAN_MARGIN views on each
	-- side of it, in the Chart's units of that view; a drag within that
	-- margin works none of them out again (it did on every frame of a drag,
	-- and a drag felt heavy where only a zoom may be), only one
	-- past it does, around the new view. A zoom works them out again.
	--   "shift": the drag moves those points and cuts them to the Chart's 0..1
	--     box, so nothing depends on how the Chart draws a line past its axes
	--   "axis": the drag only moves the Chart's axis range and hands it every
	--     line of the margin as it is; right only if the Chart cuts what lies
	--     past its axes [推測: not known, base's charts never draw past them]
	-- The e2e pan command's mode switches it for the open window (docs/e2e.md).
	local PAN_MODE = "shift"
	local PAN_MARGIN = 0.5
	-- the current group's line, blinking (spike, present.FLOW): at most
	-- this many pieces within the view and its margin; past it the pieces
	-- grow, so a long line at a near zoom draws no more series than this
	local MAX_FLOW_PIECES = 240

	-- A stopwatch in milliseconds: api.type.Clock counts microseconds of real
	-- time and is a value type, as the Vec4f the bodies make (os.clock is the
	-- process's CPU time on Linux; api.util.getApplicationTime is for the
	-- main thread only, and react may run a body on a worker thread). Reads
	-- nil when no Clock can be made.
	local function stopwatch()
		local ok, c = pcall(function() return api.type.Clock.new() end)
		local okT, t0 = false, nil
		if ok and c then okT, t0 = pcall(function() return c:getTime() end) end
		if not okT or type(t0) ~= "number" then return function() return nil end end
		return function()
			local okE, t1 = pcall(function() return c:getTime() end)
			return okE and type(t1) == "number" and (t1 - t0) / 1000 or nil
		end
	end

	-- a small button of the map with one icon (its text when the icon
	-- cannot be drawn; section.lua)
	local function mapButton(name, iconName, fallback, onClick, tooltip)
		local path = section.icon(iconName)
		local content = path and builtin.ImageView{ path = path, scaling = AUTOFIT } or text(fallback)
		return builtin.Button{ meta = { class = "bhp-small, secondary", tooltip = tooltip },
			content = builtin.Component{ layout = builtin.BoxLayout{ orientation = H, children = { content } } },
			onClick = guard.wrap("click " .. name, onClick) }
	end

	-- zoneGen: a direct clear (the window closed or unmounted) counts up,
	-- and a show queued before it is not made after it
	local zoneGen = 0
	local function clearZone()
		zoneGen = zoneGen + 1
		pcall(api.gui.mission.removeZone, ZONE_KEY)
	end
	-- The game's own range circle on the ground round stop id (main thread:
	-- the zone is game GUI): around its mark (coverage.at: cx, cy, the mean
	-- of its areas), as wide as its widest area (spec 11.5 追記). The map's
	-- marks and the stop list's rows show the same (spec 11.24: the rows
	-- call it through controls.rowHover)
	-- The calls go to the main thread by react.enqueueJoin (as
	-- scrollToCurrent): a row's leave, follow and drag's end come from a
	-- step, which may run on a worker thread, and a game call there is not
	-- safe (getApplicationTime in a step crashed the game).
	-- All of them are queued, the mouse's too, so a circle shown and one
	-- cleared keep their order. Without enqueueJoin: not called.
	local function onMain(fn, what)
		if react.enqueueJoin then pcall(react.enqueueJoin, fn, what) end
	end
	local hoverZone = {
		show = function(m, id)
			local st = planMod.stop(m.state, id)
			local zx, zy = nil, nil
			if st then zx, zy = coverage.at(st) end
			if not zx then return end
			local r = coverage.maxRadius(st)
			local gen = zoneGen
			onMain(guard.wrap("zone show", function()
				if gen ~= zoneGen then return end
				pcall(api.gui.mission.setZoneCircle, ZONE_KEY, api.type.Vec2f.new(zx, zy),
					r, true, api.type.Vec4f.new(0.35, 0.66, 1.0, 0.35), false, false)
			end), "BhpZone:show")
		end,
		-- (a queued clear is not a close: the gen stays)
		clear = function()
			onMain(guard.wrap("zone clear", function() pcall(api.gui.mission.removeZone, ZONE_KEY) end), "BhpZone:clear")
		end,
	}

	------------------------------------------------------------------
	-- a stop's number badge (spec 3.3, 3.6, 11.24): base's line editor's
	-- (manager_hud_util.tl:46-100 stopNumberButton) in present.BADGE.SIZE:
	-- under, the ground picture tinted rgb (backgroundColor1); over it, the
	-- edge picture in rgb (borderColor) with the number, dark or light ink
	-- as base chooses it (present.badgeInk). The colours go in a StyleSheet
	-- made in Lua, as base's styleutil.makeStyle: a group's colour may be
	-- any the game's line has (11.18), no CSS class each. Mouse-transparent
	-- but for its number: in the list the row takes the mouse, on the map
	-- the stop's mark, whose Button has the number in it (inMark). rgb nil:
	-- base's waypoint ground (NeutralMedium half clear), the hub row's. With controls.badgeImage() off, or no
	-- StyleSheet, a plain square of the colour (no picture: the fallback
	-- the spec names). Returns the node and how it was drawn: "image",
	-- "plain" (a StyleSheet's backgroundColor) or "class" (no StyleSheet:
	-- the palette's nearest colour's class), and why when not "image".
	------------------------------------------------------------------
	-- A StyleSheet of one colour field, made a badge and a draw, as base
	-- makes its own (styleutil.makeStyle, manager_hud_util.tl:67): one given
	-- to several parts or kept over draws has no example in base
	local function colourSheet(field, c)
		local okN, st = pcall(function() return api.gui.StyleSheet.new() end)
		if not okN or st == nil then return nil, "StyleSheet.new: " .. tostring(st) end
		local ok, why = pcall(function() st[field] = api.type.Vec4f.new(c[1], c[2], c[3], c[4] or 1) end)
		if not ok then return nil, field .. ": " .. tostring(why) end
		return st
	end
	-- tooltip: on the number's TextView, the one part that cannot be
	-- mouse-transparent, of a badge that stands alone
	-- gone: the stop list's waypoints that the next build takes off (the
	-- neutral badge fainter, its number grey: section.WP_GONE_ALPHA)
	-- small: a waypoint's mark on the map (bhp-wpmark: section.WP_MARK)
	-- hot: a waypoint's mark whose list row has the mouse (spec 11.30): its ground not clear (1.0) and its edge white
	-- (NeutralLightest), its size as it was
	-- dry: no node at all, only the look and why (a badge off the map:
	-- a node made and not placed is a WARNING every frame, BHP-67)
	-- inMark: a map mark's (BhpStopMarker), function(face) giving the mark's
	-- Button with the number as its content, laid over the pictures: base's
	-- own form (stopNumberButton's Button over its ground). With the badge
	-- and the mark two children of the map, the number took the mouse and
	-- the mark got no hover, no right click (BHP-91). The box is not
	-- mouse-transparent then, as base's is not
	local function numberBadge(label, rgb, alpha, tooltip, gone, small, hot, dry, inMark)
		local S = small and ", bhp-wpmark" or ""
		local ground = rgb or present.BADGE.NEUTRAL
		local a = rgb and (alpha or 1) or (hot and 1 or gone and section.WP_GONE_ALPHA or present.BADGE.NEUTRAL_ALPHA)
		local edge = hot and { 1, 1, 1 } or ground
		-- the hub row's half-clear grey stands on the dark card: light ink
		local ink = rgb and present.badgeInk(ground) or (gone and "gone" or "light")
		local face = not dry and builtin.TextView{ meta = { class = "bhp-badge-text, bhp-badge-ink-" .. ink .. S,
			tooltip = tooltip }, text = tostring(label or "") } or nil
		local through = true
		if inMark and face then face, through = inMark(face), nil end
		local look, why = "image", nil
		local under, over = nil, nil
		if controls.badgeImage() then
			local sheetU, errU = colourSheet("backgroundColor1", { ground[1], ground[2], ground[3], a })
			local sheetO, errO = colourSheet("borderColor", { edge[1], edge[2], edge[3], 1 })
			if sheetU and sheetO and dry then
				return nil, look, why
			elseif sheetU and sheetO then
				under = builtin.Component{ meta = { class = "bhp-badge-ground" .. S, styleSheet = sheetU },
					mouseTransparent = true, layout = builtin.BoxLayout{ orientation = H, children = {} } }
				over = builtin.Component{ meta = { class = "bhp-badge-edge" .. S, styleSheet = sheetO },
					mouseTransparent = true, layout = builtin.BoxLayout{ orientation = H, children = { not inMark and face or nil } } }
			else
				why = errU or errO
			end
		else
			why = "badge image off"
		end
		if not under then
			local sheet, err = colourSheet("backgroundColor", { ground[1], ground[2], ground[3], a })
			look = sheet and "plain" or "class"
			why = why or err
			if not sheet then why = tostring(why) .. "; " .. tostring(err) end
			local cls = "bhp-badge-plain" .. S .. (sheet and "" or (", bhp-c" .. tostring(present.nearestColor(ground) or planMod.NEUTRAL)))
			if dry then return nil, look, why end
			return builtin.Component{ meta = { class = cls, styleSheet = sheet }, mouseTransparent = through,
				layout = builtin.BoxLayout{ orientation = H, children = { face } } }, look, why
		end
		return builtin.Component{ meta = { class = "bhp-badge" .. S }, mouseTransparent = through,
			layout = builtin.FloatingLayout{ meta = { class = "bhp-badge-float" .. S }, children = {
				builtin.FloatingLayoutChild{ h = -1, v = -1, item = under },
				builtin.FloatingLayoutChild{ h = -1, v = -1, item = over },
				inMark and builtin.FloatingLayoutChild{ h = -1, v = -1, item = face } or nil,
			} } }, look, why
	end

	-- The widgets the e2e's maprect and calibstate measure (e2e_bridge, on
	-- the main thread): the planner's and the map's own nodes, the map's
	-- FloatingLayout and Chart, the calibration marks; m: the model they
	-- were drawn for. The refs only: a node is read when it is measured.
	-- Without node refs (an older react, the unit tests' stub) the widgets
	-- are made as before and nothing can be measured.
	local nodes = { calib = {} }
	local canRef = react.useNodeRef ~= nil and react.ref ~= nil
	-- make(params), or make(react.ref(ref), params) to fill the ref
	local function withRef(ref, make, params)
		if ref then return make(react.ref(ref), params) end
		return make(params)
	end
	-- the swatch's chooser's colours as Vec3f (m.colorPalette, read at
	-- open on the main thread), made once per palette; Vec3f is a value
	-- type, as the Vec4f the bodies make. nil: no chooser, the plain square
	local paletteVecs, paletteFrom = nil, nil
	local function vec3(rgb)
		if type(rgb) ~= "table" then return nil end
		local ok, v = pcall(function() return api.type.Vec3f.new(rgb[1], rgb[2], rgb[3]) end)
		return ok and v or nil
	end
	local function chooserColors(m)
		local pal = m and m.colorPalette
		if type(pal) ~= "table" or #pal == 0 then return nil end
		if paletteFrom ~= pal then
			local out = {}
			for _, c in ipairs(pal) do
				local v = vec3(c)
				if not v then
					out = nil
					break
				end
				out[#out + 1] = v
			end
			paletteVecs, paletteFrom = out, pal
		end
		return paletteVecs
	end
	-- Whether a group's swatch is base's chooser in the group's own colour
	-- (model.groupRGB, spec 11.18): its colours, the colour as Vec3f and as
	-- rgb; nil when the swatch is the plain square in the palette's class
	-- (bhp-c<g.color>). One place for the section's swatch and the route
	-- bar's (BHP-74: the bar drew the palette's colour while the section
	-- drew the line's own, for a group read from the game)
	local function chooserColor(m, g)
		local colors = controls.swatchChooser() and builtin.ColorChooserButton and chooserColors(m) or nil
		local rgb = colors and model.groupRGB(g) or nil
		local now = rgb and vec3(rgb) or nil
		if not now then return nil end
		return colors, now, rgb
	end
	-- The columns the e2e's layoutrect measures (BHP-34, BHP-32), by
	-- name: the body's row, the left column, the three rows under the map,
	-- the side, the TabWidget, and of the shown tab only its column, scroll,
	-- the scroll's content (BHP-35: how far it can scroll), foot and first
	-- heading. One node ref each, made in the planner's body
	-- in this order every draw (the hooks keep their order); a ref is only
	-- attached, a node is read when layoutrect asks.
	-- A tab's parts have a ref per tab (tab_stops, tab_lines, ...), always
	-- on the same widget: a ref moved between the tabs' widgets on a tab
	-- switch would change how they are made (with or without a ref), and
	-- whether the engine makes them anew then (the scroll's place lost) is
	-- not on record [推測]. bridge.layoutRect picks the shown tab's.
	-- cover: the coverage row over the tabs' row and the two tab indicators
	-- it must not overlap (spec 11.14)
	local LAYOUT_REFS = { "body", "left", "topbar", "legend", "bottombar", "side", "tabs", "cover", "indStops", "indLines",
		-- the pencil after the group's name in the bar over the map and the
		-- field that takes their place (one of the two is drawn)
		"rename", "nameinput" }
	for _, t in ipairs({ "stops", "lines" }) do
		for _, k in ipairs({ "tab", "scroll", "content", "foot", "head" }) do LAYOUT_REFS[#LAYOUT_REFS + 1] = k .. "_" .. t end
	end
	-- The groups' sections get a node ref each by their place in the list,
	-- the first CARD_REFS of them: a fixed number made on every draw, so the
	-- hooks keep their order, and a ref stays on the same place's section
	-- (moved between widgets, whether the engine makes them anew and the
	-- list loses its place is not on record [推測]). A town has a few
	-- groups; one past them is not scrolled to.
	local CARD_REFS = 40
	-- The first row's parts of the top group's section (section.ROW1_PARTS),
	-- the row itself (row1) and the row under it (row2: its right edge is
	-- the card's inside), for the e2e's layoutrect row1 (BHP-46: the
	-- row ran past the rows under it). One node ref each, made on every
	-- draw and put on the first group's section only, so a ref is on one
	-- widget per draw (two widgets with one ref reloaded the UI [計測]) and stays on the same place's widgets.
	local ROW1_REFS = { "row1", "row2" }
	for _, k in ipairs(section.ROW1_PARTS) do ROW1_REFS[#ROW1_REFS + 1] = k end
	-- The first open occupancy field's parts (spec 11.40 5; the plan's S14
	-- trial: how the game lays its row out is read, not guessed): the field
	-- (rec), its first row of bars (recrow) and of shares (recpctrow), its
	-- first tag (rectag1), and of the row's legs (section.REC_REF_LEGS at
	-- most) the bar's cell (recleg<i>), the bar (recbar<i>) and the share's
	-- cell (recpct<i>), for the e2e's layoutrect rec; and the same, with
	-- the way back's bar and the row, of every row up to
	-- section.REC_REF_ROWS (section.recRefKeys). Made on every draw, put on
	-- the first field drawn only (one widget a ref, as ROW1_REFS)
	local REC_REFS = section.recRefKeys()
	-- The group list scrolls to the section the map made current (spec
	-- 11.9). The ScrollArea has no place to set [ソース]; a node ref's
	-- ensureVisible is
	-- the one way known, and on base's own window it was called but did not
	-- move it [計測 2026-11-19]. Whether it moves this list is
	-- read by the e2e's layoutrect (card, cardInScroll). focus() is not used:
	-- it made the UI load again there. Off (false) leaves the list as it is,
	-- should ensureVisible do nothing or harm (no other way is stacked on it).
	local SCROLL_TO_CURRENT = true
	-- The most ensureVisible calls for one ask (controls.scrollRetry on):
	-- a few frames, a fixed number, not a time
	local SCROLL_TRIES = 3
	-- A tall section's top this far under the list's top (UI px) is at the
	-- top: ensureVisible itself leaves 20 screen px at 2 screen px a UI px
	-- [計測 call 3: y0 681 under the list's 661];
	-- that the gap is 10 UI px at any scale is [推測] (only scale 2 read).
	-- A smaller slack would call again on a section already there. The screen
	-- px per UI px is the last measure's (bridge.uiScale), else
	-- SCROLL_SCALE_GUESS, the one every e2e so far read [計測 ui5-ui7].
	local SCROLL_TOP_SLACK = 16
	local SCROLL_SCALE_GUESS = 2

	-- Whether two reads of a rectangle (screen px) differ in size, half a
	-- pixel of play: w and h, or x1 - x0 and y1 - y0 without them. A read
	-- that is missing on either side is no difference (nothing to tell).
	local function sizeMoved(a, b)
		if type(a) ~= "table" or type(b) ~= "table" then return false end
		local function wh(r)
			local w = tonumber(r.w) or (tonumber(r.x1) and tonumber(r.x0) and r.x1 - r.x0)
			local h = tonumber(r.h) or (tonumber(r.y1) and tonumber(r.y0) and r.y1 - r.y0)
			return w, h
		end
		local aw, ah = wh(a)
		local bw, bh = wh(b)
		return (aw and bw and math.abs(aw - bw) > 0.5) or (ah and bh and math.abs(ah - bh) > 0.5) or false
	end

	-- the node ref on group gid's section, or nil (looked up on each call:
	-- the list's order may change between two)
	local function cardRef(m, gid)
		local i = type(m.cardRefIndex) == "table" and m.cardRefIndex[gid] or nil
		return i and nodes.cardsM == m and nodes.cards and nodes.cards[i] or nil
	end

	-- the node ref on the marked row (controls.markRow) as the last draw
	-- made it, or nil: a stop row's own (StopRow, told by noteRef), else
	-- the draw's mark ref. Looked up on each call, as cardRef
	local function markRefOf(m)
		local mk = type(m.jumpMark) == "table" and m.jumpMark or nil
		if not mk or not mk.drawn then return nil end
		if mk.via == "stoprow" then
			local r = nodes.markStop
			return type(r) == "table" and r.m == m and r.n == mk.n and r.ref or nil
		end
		return nodes.markRefM == m and nodes.markRef or nil
	end

	-- ensureVisible on a ref's node, as far as this build has it: the
	-- refs of a plain useNodeRef() have it in 40464's types, not in
	-- 40444's, so its absence is one more answer, not an error.
	-- Returns ok and why.
	local function ensureVisibleOn(ref)
		local okN, node = pcall(function() return ref:get() end)
		if not okN or node == nil then return false, "no node on the ref" end
		local okF, f = pcall(function() return node.ensureVisible end)
		if not okF or type(f) ~= "function" then return false, "no ensureVisible on the ref" end
		local ok, err = pcall(f, node)
		if not ok then return false, tostring(err) end
		return true
	end

	-- Scrolls the list to m.scrollTo's group (controls' askScroll) once
	-- the planner drew after the ask, on the main thread (a join, as the
	-- measures), one call a frame: each reads where the section is
	-- (e2e_bridge.cardPlace) and calls ensureVisible again while it does
	-- not lie within the list, SCROLL_TRIES at most (BHP-40: after a
	-- double click's new group one call moved the list only as far as the
	-- section before it [計測]; why is not settled [推測: the new section's
	-- size not yet laid out]). In the list counts only when the section
	-- and the list have the size the call before read (BHP-62: the
	-- stops list opened with ja's large text: the section's w went 928 ->
	-- 912 under the first call and its y0 stayed, yet the tall section's
	-- top was in the list, so no call followed [計測]; that the call came before the list laid out its new content is
	-- read from the w [推測]): a size that changed is called again, within
	-- SCROLL_TRIES; past them, a section in the list is reached whatever
	-- its size did (nothing more would be called).
	-- A tall section whose top is in the list but stopped short of its top
	-- with room left (geometry.topShort) is called again too, within the
	-- same SCROLL_TRIES (BHP-62: with the group's vehicle list open,
	-- the first call moved the list only by the room it had before the
	-- stops list opened, 96 px, though the content was already 1588 high,
	-- and nothing changed size before the second read [計測]; a call
	-- on the next frame went all the way [計測].
	-- That the scroll's range grows a frame late is [推測]; the call again
	-- is decided on the read values only). One call a frame whatever the
	-- reasons; a section that fits the list is not held to the top.
	-- When SCROLL_TRIES stop a call a reason still wanted, one log line
	-- (read.log, once a session) and the call's capped.
	-- controls.scrollRetry off: one call, as before. What was tried, for
	-- layoutrect: m.scrollTried = { group, n, retry, tries, ok, why,
	-- reached, again = { resized = n, short = n, out = n }, calls = { { k, draw,
	-- card, scroll, content, contentH, scrollRoom, scrolled, inScroll,
	-- topInScroll, tall, short, sized, resized, again, capped, what, ok,
	-- why } } } (card, scroll and content: screen px, read before that
	-- call's ensureVisible; sized = { card, scroll, content }: each one's
	-- size differs from the call before's read; resized: card or scroll of
	-- them, content is read only, BHP-62; short: the tall section's
	-- top short of the list's with room left, nil when not read; again:
	-- why this call was made after the first, the reasons that held
	-- ("not in the list", "resized", "short") joined by "+", and in tried
	-- the number of calls for each (resized, short, out: not in the
	-- list); capped:
	-- the reason SCROLL_TRIES stopped).
	-- An ask with a row mark (want.mark: jump.apply) goes to the marked row
	-- instead, by the same calls (tried.target "row"), when the draw after
	-- the ask made that row; else to the section, as before (tried.target
	-- "section", tried.rowWhy says why). Either way once: a row drawn
	-- later, a redraw or a read is no new ask (the player may have
	-- scrolled since). A row this build cannot scroll to keeps its ground
	-- only (tried.why).
	local function scrollToCurrent(m)
		local want = m.scrollTo
		if type(want) ~= "table" or want.done or want.pending or (m.plannerDraws or 0) <= (want.at or 0) then return end
		if not SCROLL_TO_CURRENT or m.tab ~= "lines" then
			want.done = true
			return
		end
		local tried = m.scrollTried
		if not (type(tried) == "table" and tried.n == want.n and tried.group == want.group) then
			tried = { group = want.group, n = want.n, retry = controls.scrollRetry(), tries = 0, calls = {},
				again = { resized = 0, short = 0, out = 0 }, target = "section" }
			-- the row asked for: chosen once, at the ask's first call
			if want.mark ~= nil then
				tried.mark = want.mark
				local mk = type(m.jumpMark) == "table" and m.jumpMark or nil
				if not mk or mk.n ~= want.mark then
					tried.rowWhy = "the mark is gone"
				elseif not mk.drawn then
					tried.rowWhy = "the row was not drawn"
				elseif not markRefOf(m) then
					tried.rowWhy = "no node ref on the row"
				else
					tried.target = "row"
				end
			end
			m.scrollTried = tried
		end
		local toRow = tried.target == "row"
		local function targetRef()
			if toRow then return markRefOf(m) end
			return cardRef(m, want.group)
		end
		if toRow and not targetRef() then
			tried.why = "no node ref on the row"
			want.done = true
			return
		end
		if not toRow and not cardRef(m, want.group) then
			tried.why = "no node ref on the group's section"
			want.done = true
			return
		end
		want.pending = true
		local function body()
			local okP, place, whyP
			if toRow then
				okP, place, whyP = pcall(bridge.markPlace, m, markRefOf(m))
			else
				okP, place, whyP = pcall(bridge.cardPlace, m, want.group)
			end
			if not okP then place, whyP = nil, tostring(place) end
			place = place or { why = whyP }
			local call = { k = #tried.calls + 1, draw = m.plannerDraws, card = place.card, scroll = place.scroll,
				inScroll = place.inScroll, topInScroll = place.topInScroll, tall = place.tall, why = place.why,
				-- the list's content as this call found it (BHP-62,
				-- read only: whether the scroll's range had grown yet)
				content = place.content, contentH = type(place.content) == "table" and place.content.h or nil,
				scrollRoom = place.scrollRoom, scrolled = place.scrolled }
			local prev = tried.calls[#tried.calls]
			if prev then
				-- what resized is made of, each apart (sized), and whether
				-- the content's size moved too (not in resized: read only,
				-- for BHP-62's cause)
				call.sized = { card = sizeMoved(prev.card, place.card), scroll = sizeMoved(prev.scroll, place.scroll),
					content = sizeMoved(prev.content, place.content) }
				call.resized = call.sized.card or call.sized.scroll
			end
			-- a tall section in the list by its top, but short of the
			-- list's top with room left (BHP-62); nil when not read
			if place.tall == true and place.topInScroll == true then
				local scale = bridge.uiScale(m.mapRects) or SCROLL_SCALE_GUESS
				call.short = geometry.topShort(place.card, place.scroll, place.scrollRoom, place.scrolled,
					SCROLL_TOP_SLACK * scale)
			end
			tried.calls[#tried.calls + 1] = call
			-- in the list; a section taller than the list fits only by its
			-- top, so that is as far as a call takes it. Not while the sizes
			-- still change (the call before was made on a layout not yet
			-- done) or the top stopped short with room left (BHP-62)
			local max = tried.retry and SCROLL_TRIES or 1
			local inList = place.inScroll == true or (place.tall == true and place.topInScroll == true)
			-- why a call after the first is wanted: each reason that holds,
			-- joined by "+" (nil: none, the section is where it should be)
			local why = nil
			if tried.tries > 0 then
				local parts = {}
				if not inList then parts[#parts + 1] = "not in the list" end
				if call.resized then parts[#parts + 1] = "resized" end
				if call.short then parts[#parts + 1] = "short" end
				if #parts > 0 then why = table.concat(parts, "+") end
			end
			local function capped(reason)
				call.capped = reason
				-- a row out of reach keeps its ground: the record says why,
				-- no warning (a build whose refs cannot scroll is no fault)
				if toRow then return end
				read.log("scroll cap", "scroll to group " .. tostring(want.group) .. ": " .. tostring(SCROLL_TRIES)
					.. " ensureVisible calls, still " .. reason .. " (BHP-40, BHP-62, card.tried)")
			end
			if tried.tries > 0 and inList and (why == nil or tried.tries >= max) then
				if why and tried.retry then capped(why) end
				call.what, tried.reached, want.done = "in the list", true, true
				return
			end
			if tried.tries >= max then
				if tried.retry then capped(why or "not in the list") end
				call.what, want.done = "no more calls", true
				return
			end
			if tried.tries > 0 then
				call.again = why
				if call.resized then tried.again.resized = tried.again.resized + 1 end
				if call.short then tried.again.short = tried.again.short + 1 end
				if not inList then tried.again.out = tried.again.out + 1 end
			end
			local ref = targetRef()
			if not ref then
				call.what, tried.why, want.done = "no node ref", "no node ref on the " .. tried.target, true
				return
			end
			local ok, err = ensureVisibleOn(ref)
			tried.tries = tried.tries + 1
			call.what, call.ok, tried.ok = "ensureVisible", ok, ok
			if not ok then
				call.why, tried.why = err, err
				-- a row: nothing to call again, its ground is what is left
				-- (a section is called again, as before)
				if toRow then want.done = true end
			end
			-- off: the one call of before, nothing read after it
			if not tried.retry then want.done = true end
		end
		local okJ = pcall(react.enqueueJoin, function()
			want.pending = nil
			-- an error ends the ask: else each frame would queue it again
			local ok, err = pcall(body)
			if not ok then
				want.done = true
				tried.why = "the scroll's join: " .. tostring(err)
			end
		end, "BhpPlanner:scroll")
		if not okJ then
			want.pending, want.done = nil, true
			tried.why = "enqueueJoin failed"
		end
	end

	-- the classes of each layout of the side (controls.layout, bhp.css.lua):
	-- "cap" (play's) and "grow" differ in the side and the tabs only
	-- "cap" takes its height from a class per step (capClasses below)
	local SIDE_CLASSES = {
		cap = { side = "bhp-side", tabs = "bhp-tabs", tab = "bhp-tab", scroll = "bhp-groups" },
		grow = { side = "bhp-side-grow", tabs = "bhp-tabs-grow", tab = "bhp-tab", scroll = "bhp-groups" },
		fixed = { side = "bhp-side-fixed", tabs = "bhp-tabs-fixed", tab = "bhp-tab-fixed", scroll = "bhp-groups-fixed" },
	}
	-- "cap"'s classes for the side's height h (section.resizeLayout's
	-- sideH: the left column's; the base's when the window is at its least)
	local function capClasses(h)
		h = h or section.sideHeight(geometry.BASE_HEIGHT)
		local c = SIDE_CLASSES.cap
		return { side = c.side .. ", " .. section.sideHClass(h), tabs = c.tabs .. ", " .. section.tabsHClass(h), tab = c.tab,
			scroll = c.scroll }
	end
	-- the planner's draw going on: { refs, tab, side, heights, sheets, classes }
	-- (BhpPlanner sets it before it builds its parts), nil outside one
	local lay = nil
	-- the ref of part key; tab: a tab's part, that tab's own ref
	local function layRef(key, tab)
		if not lay or not lay.refs then return nil end
		if tab ~= nil then return lay.refs[key .. "_" .. tab] end
		return lay.refs[key]
	end
	-- the fixed layout's StyleSheet for one widget: size w x h (UI px). A
	-- Lua StyleSheet takes size only: writing minSize or maxSize raised
	-- "no writable member" [計測]; a size of
	-- a Component's StyleSheet took [計測], a TabWidget's
	-- and a ScrollArea's are not on record [推測]. Made in the body as the
	-- range discs' are (an e2e switch only); nil and why in info when the
	-- game gives none
	local function sizeSheet(w, h, info)
		local okN, st = pcall(function() return api.gui.StyleSheet.new() end)
		if not okN or st == nil then
			info.sheetError = "StyleSheet.new: " .. tostring(st)
			return nil
		end
		local ok, why = pcall(function() st.size = api.type.Vec2f.new(w, h) end)
		if not ok then
			info.sheetError = "size: " .. tostring(why)
			return nil
		end
		return st
	end
	-- The legend under the map, worked out once for the map and the bar
	-- (the bar's second line takes its height from the map,
	-- spec 3.3, 11.28 14 (c)): its entries (present.legend), their
	-- widths at the font setting's annotation size and the lines they take
	-- in the bar as wide as the map (section.legendRows). Returns { entries,
	-- rows, room, width, extra, barW }.
	local legendSwatchW = nil
	local function legendPlan(m)
		if not legendSwatchW then
			legendSwatchW = {}
			for _, e in ipairs(present.legendSwatches()) do legendSwatchW[e.class] = e.size[1] end
		end
		local failed = m.tab ~= "stops" and #model.trackFailed(m) or 0
		-- the red of cut track (spec 3.8, 11.50): the same entry, its word
		-- 「線路の無い道」
		local cut = m.tab ~= "stops" and #model.cutStreets(m) or 0
		-- the one-way entry takes its room while some group has one-way
		-- streets, and is shown only while the map draws them (the mouse on
		-- a 両回りループ, model.onewayDrawn): the lines do not change as the
		-- mouse comes and goes, so the map keeps its height
		local oneWays = (m.tab ~= "stops" and model.anyOneWay(m)) and 1 or 0
		local entries = present.legend(m.tab, failed, oneWays, cut, m.tab == "stops" and model.toDeleteCount(m) or 0,
			m.tab == "stops" and model.toMoveCount(m) or 0)
		local px = section.fonts(m.fontScale).annotation
		local widths = {}
		for i, e in ipairs(entries) do
			widths[i] = section.legendItemWidth(legendSwatchW[e.swatch] or 0, section.textWidth(T(e.text), px))
		end
		local barW = type(m.resize) == "table" and m.resize.layout and m.resize.layout.underW or geometry.BASE_WIDTH
		local out = section.legendRows(widths, barW)
		out.entries, out.barW = entries, barW
		out.hidden = {}
		if oneWays > 0 and #model.onewayDrawn(m) == 0 then out.hidden.oneway = true end
		return out
	end

	-- the calibration's colours: the Chart's crosses and the marks
	local CALIB_CROSS, CALIB_MARK = { 1.0, 0.0, 1.0 }, { 0.0, 1.0, 1.0 }

	------------------------------------------------------------------
	-- one stop on the map
	------------------------------------------------------------------
	local StopMarker = react.RegisterRecipe("BhpStopMarker", function(q)
		diag.mark("body BhpStopMarker start")
		react.onMouseEvent(guard.wrap("mouse BhpStopMarker", function(evt)
			local ok, Type = pcall(function() return api.gui.mouse.Event.Type end)
			if not ok then return false end
			-- the double click: gui.d.tl Mouse.Event.Type.DoubleClicked, button 0
			if evt.type == Type.DoubleClicked and evt.button == 0 then
				q.onDouble(q.id)
				return true
			end
			-- right button (2): the menu, on press so it opens once; its
			-- release and click are the mark's too, so the map under it does
			-- not take them for a right click on nothing
			if evt.type == Type.Pressed and evt.button == 2 then
				q.onMenu(q.id)
				return true
			end
			if evt.button == 2 and (evt.type == Type.Released or (Type.Clicked ~= nil and evt.type == Type.Clicked)) then
				return true
			end
			return false
		end, false))
		local ok, out = guard.call("render BhpStopMarker", function()
			-- the button inside a layout, as Gegenlinien's map markers draw
			-- theirs: this recipe takes the mouse events (onMouseEvent), and
			-- a button with a tooltip comes back as a WithComponentParams
			-- node, a layout child; whether a recipe with mouse events may
			-- return one is not known, so the known form is used
			local function mark(content)
				return builtin.Button{
					meta = { class = q.class, tooltip = q.tooltip,
						onMouseOver = guard.wrap("hover BhpStopMarker", function(hovered) q.onHover(q.id, hovered) end) },
					content = content,
					onClick = guard.wrap("click BhpStopMarker", function() q.onClick(q.id) end),
				}
			end
			-- q.badge: the number badge around the Button, the number its
			-- content (numberBadge's inMark); q.box: the recipe's class for
			-- a badge bigger than its 16
			if q.box then react.setStyleClasses(q.box) end
			-- q.icon: a picture instead of the label (the excluded
			-- stop's ×, bhp-map-x: the legend's icon)
			return builtin.BoxLayout{ orientation = H, children = { q.badge and q.badge(mark)
				or mark(q.icon and builtin.ImageView{ meta = { class = q.iconClass }, path = q.icon, scaling = AUTOFIT }
					or text(q.label, "bhp-marker-text")) } }
		end)
		diag.mark("body BhpStopMarker end")
		if not ok then return root({ text("!", "bhp-marker-text") }) end
		return out
	end)

	------------------------------------------------------------------
	-- a group's card that makes its group the current one on a click in
	-- its empty part (the toggle at the card's top left is gone). A button in the card takes its own press and release
	-- (base's buttons return true for them, builtin.lua:629-649), so they
	-- come here only from the card's ground, its texts and icons. q.make
	-- draws the card (a function, so the card is not also a parameter of
	-- this recipe), q.onPick makes the group current, q.group is its id
	-- (the mouse trace's).
	-- Every event the card gets goes to the mouse trace with what the card
	-- answered (BHP-44: the wheel does not scroll the list over a
	-- card, and whether the wheel reaches the card at all is read there).
	------------------------------------------------------------------
	-- The card's left press waiting for its release (spec 11.63): which
	-- card took it, and whether a stop row's drag started since. Base's
	-- release carries endsDragAndDrop only from build 40456 on; on an older
	-- build the release of a drag let go in the card it began in would be a
	-- click. Kept here, not in a state: setting a state when the row is
	-- grabbed would draw the card again, and the row with it, which may cut
	-- the drag. One for all cards: one mouse, one press at a time.
	local cardPress = { card = nil, dragged = false }
	local Card = react.RegisterRecipe("BhpCard", function(q)
		-- the card itself, to tell a release on it from one elsewhere as
		-- base's ToggleButton does (containsPosition); without it (the unit
		-- tests' react) every release after a press on the card counts
		local selfRef = react.useSelfRef and react.useSelfRef() or nil
		-- which card took the press: its group (kept over a redraw that
		-- makes the card again), else this card's own token
		local tokenRef = react.useRef(nil)
		if tokenRef:get() == nil then tokenRef:set({}) end
		local key = q.group
		if key == nil then key = tokenRef:get() end
		-- why the last release was no click (nil: it was one), for the trace
		local noClick
		local function take(evt)
			noClick = nil
			local ok, Type = pcall(function() return api.gui.mouse.Event.Type end)
			if not ok or evt.button ~= 0 then return false end
			if evt.type == Type.Pressed then
				-- a new press: what an earlier drag left goes (a drag whose
				-- release never came to a card)
				cardPress.card, cardPress.dragged = key, false
				return true
			end
			if evt.type == Type.Released then
				-- any release ends the press, whatever it is taken as
				local pressedHere, dragged = cardPress.card == key, cardPress.dragged
				cardPress.card, cardPress.dragged = nil, false
				-- the release that ends a stop row's drag is no click (spec
				-- 11.23; gui.d.tl endsDragAndDrop, as base's CheckBox reads
				-- it, builtin.lua:644): the drag does not pick the group
				local okE, ends = pcall(function() return evt.endsDragAndDrop end)
				if okE and ends == true then
					noClick = "endsDnd"
					return true
				end
				-- a press taken by another card (or none): no click here
				if not pressedHere then
					noClick = "noPress"
					return true
				end
				-- a stop row's drag started after the press (a build with no
				-- endsDragAndDrop): no click either (spec 11.63)
				if dragged then
					noClick = "drag"
					return true
				end
				local inside = true
				if selfRef then
					pcall(function()
						inside = selfRef:get():containsPosition(api.type.Vec2i.new(evt.x, evt.y))
					end)
				end
				if inside then q.onPick() else noClick = "outside" end
				return true
			end
			return false
		end
		react.onMouseEvent(guard.wrap("mouse BhpCard", function(evt)
			local took = take(evt)
			-- after the answer and guarded on its own: the trace never
			-- changes what the card takes. A release tells whether it was a
			-- click and why not (spec 11.63: read by the e2e)
			local extra = nil
			local okR, isRel = pcall(function() return evt.type == api.gui.mouse.Event.Type.Released end)
			if took and okR and isRel then extra = { click = noClick == nil, noClick = noClick } end
			pcall(mousetrace.mouse, "card", q.group, evt, took, extra)
			return took
		end, false))
		local ok, out = guard.call("render BhpCard", function() return root({ q.make() }) end)
		if not ok then return errorView(out) end
		return out
	end)

	------------------------------------------------------------------
	-- a stop's row of a group's stop list, dragged onto another stop's row
	-- to put the stop there (spec 3.6, 11.23), as base's line manager's
	-- LineStopItem (line_manager_panel.tl:623-1182): the whole row is what
	-- is taken and what takes a drop; the taken row's ground goes
	-- AccentLight half clear; over another stop's row of the same group a
	-- line 2 px high at its top edge going up, its bottom edge going down;
	-- over itself the line too (base's lmp-dnd-hovered-self), at the edge
	-- it last had. q.group, q.stop: the row's; q.make(grabbed, rowRef) draws
	-- the row; q.grab(make) gives the drag's item or nil (controls.
	-- grabStop), q.drop(data) the drop (controls.dropStop; true: draw
	-- again), q.place(data) "before", "after" or nil (no line).
	-- The mouse's own events go to the mouse trace (part "srow"), and its
	-- Entered and Exited to q.hover(on, dragging) (spec 11.24: the stop's
	-- range on the map, as base's LineStopItem shows its hover by the same
	-- two events, line_manager_panel.tl:668-674); the row takes none, as
	-- LineStopItem's onMouseEvent answers false, so its buttons and the card
	-- work as before. q.over(on): a drag over the row (where its end is);
	-- q.dragEnd(): the drag ended (the hover goes to the row under it).
	------------------------------------------------------------------
	local function dndItems(ctx, all)
		local ok, items = pcall(function() return all and ctx.getAllItems() or ctx.getItems() end)
		return ok and items or {}
	end
	-- whether a drag runs; ours: only one of a stop row (not base's line
	-- manager's, which does not want the planner's redraw held)
	local function dragRunning(ours)
		local ok, items = pcall(function() return api.gui.dnd.getAllTransferData() end)
		if not ok or items == nil then return false end
		local okN, n = pcall(function() return #items end)
		if not okN or type(n) ~= "number" or n == 0 then return false end
		if ours then return controls.dndData(items) ~= nil end
		return true
	end
	local StopRow = react.RegisterRecipe("BhpStopRow", function(q)
		local grabbed = react.useState(false)
		local hovered = react.useState(false)
		local less = react.useState(false)
		-- the mouse on the row (its grip lighter, spec 11.26 11a), kept as
		-- base's LineStopItem keeps its hoveredState (line_manager_panel.tl
		-- 668-674)
		local mouseOn = react.useState(false)
		local rowRef = canRef and react.useNodeRef() or nil
		-- this part's own token (spec 11.24, controls.rowHover): a redraw
		-- may give the part another stop, or make a new part; the hover
		-- tells them apart by it, as base's row keeps its hover in its state
		local tokenRef = react.useRef(nil)
		if tokenRef:get() == nil then tokenRef:set({}) end
		local token = tokenRef:get()
		-- the row's own ref, told on every draw: the part may show
		-- another stop after a redraw, so whether it is the marked row is
		-- the stop list's to say (q.noteRef)
		if q.noteRef then q.noteRef(rowRef, token) end
		-- the part now shows another stop than the one the mouse hovered on
		-- it (after ↑ ↓ or a drop): the hover follows to it, in the step
		-- (not in the body: a redraw asked while drawing)
		if q.follow and q.follows and q.follows(token) then
			react.onStep(guard.wrap("follow BhpStopRow", function() q.follow(token) end))
		end
		-- the drag ended (dropped anywhere, or let go off the window): no
		-- event comes to the rows for it, so look as base's row does
		if grabbed:old() or hovered:old() then
			react.onStep(guard.wrap("step BhpStopRow", function()
				if not dragRunning() then
					-- the taken row tells the drag's end (spec 11.24: the range
					-- goes to the row under the mouse, or goes)
					if grabbed:old() and q.dragEnd then q.dragEnd() end
					grabbed:set(false)
					hovered:set(false)
				end
			end))
		end
		react.onMouseEvent(guard.wrap("mouse BhpStopRow", function(evt)
			pcall(mousetrace.mouse, "srow", q.group, evt, false)
			if q.hover then
				local okT, Type = pcall(function() return api.gui.mouse.Event.Type end)
				if okT and Type then
					if evt.type == Type.Entered then q.hover(true, dragRunning(true), token) end
					if evt.type == Type.Exited then q.hover(false, dragRunning(true), token) end
				end
			end
			local okT, Type = pcall(function() return api.gui.mouse.Event.Type end)
			if okT and Type then
				if evt.type == Type.Entered and not mouseOn:old() then mouseOn:set(true) end
				if evt.type == Type.Exited and mouseOn:old() then mouseOn:set(false) end
				-- (no right button: a menu opens on the map's marks only, spec
				-- 11.30)
			end
			return false
		end, false))
		-- (a react without it, as a build before the drag came, draws the
		-- row that cannot be dragged: since 11.26 11a no ↑ ↓ either, the
		-- e2e's move is then the only way to reorder [推測: no such build is
		-- known to be played])
		if react.onDragAndDrop then react.onDragAndDrop({
			grab = guard.wrap("grab BhpStopRow", function()
				local item = q.grab(function(res, data) return api.gui.DataTransferItem.new(res, data) end)
				-- cardPress: whether a card's press waits for its release (the
				-- release then is no click, spec 11.63)
				pcall(mousetrace.dnd, "srow", q.group, "grab", { stop = q.stop, ok = item ~= nil,
					cardPress = item ~= nil and cardPress.card ~= nil or nil })
				-- refused: nil, so no drag starts (base's react.lua:701 returns
				-- false; {} would still start one, with the grab cursor,
				-- react.lua:705-718). No part above the row takes a drag
				if not item then return nil end
				-- the drag started: the card's release that follows is no
				-- click (spec 11.63; base's grab runs on DragStarted)
				cardPress.dragged = true
				grabbed:set(true)
				return { item }, nil, rowRef or true
			end),
			filter = function(ty, data)
				return controls.dndData({ { type = ty, data = data } }) ~= nil
			end,
			enter = guard.wrap("enter BhpStopRow", function(ctx)
				local items = dndItems(ctx, true)
				local data = controls.dndData(items)
				pcall(mousetrace.dnd, "srow", q.group, "enter", { stop = q.stop, from = data and data.stop,
					types = controls.dndTypes(items) })
				if q.over then q.over(true, nil, token) end
				if not data or data.group ~= q.group then return false end
				-- over itself too (base's lmp-dnd-hovered-self): the line
				-- at the edge it last had
				hovered:set(true)
				if data.stop ~= q.stop then less:set(q.place(data) == "before") end
				return false
			end, false),
			exit = guard.wrap("exit BhpStopRow", function()
				hovered:set(false)
				if q.over then q.over(false, nil, token) end
				return false
			end, false),
			drop = guard.wrap("drop BhpStopRow", function(ctx)
				hovered:set(false)
				local items = dndItems(ctx, true)
				local data = controls.dndData(items)
				pcall(mousetrace.dnd, "srow", q.group, "drop", { stop = q.stop, from = data and data.stop,
					types = controls.dndTypes(items) })
				if not data then return false end
				-- ours, also when refused (its own row, another group's):
				-- taken here, so no parent acts on a stop row's drop
				local moved = q.drop(data)
				-- the drop ends the drag over this row (spec 11.24): the stop
				-- under the mouse is the one dropped when it moved (it took
				-- this row's place, before it going up, after it going down),
				-- else this row's own
				if q.over then q.over(true, moved and data.stop or nil, token) end
				if q.dragEnd then q.dragEnd() end
				return true
			end, false),
		}) end
		local ok, out = guard.call("render BhpStopRow", function()
			return builtin.FloatingLayout{ meta = { class = "bhp-dnd-float" }, children = {
				builtin.FloatingLayoutChild{ h = -1, v = -1, item = q.make(grabbed:old(), rowRef, mouseOn:old()) },
				-- the line takes no mouse: the row under it takes the drag
				builtin.FloatingLayoutChild{ h = -1, v = less:old() and 0 or 1, item = builtin.Component{
					meta = { class = hovered:old() and "bhp-dnd-guide, bhp-dnd-guide-on" or "bhp-dnd-guide" },
					mouseTransparent = true, layout = builtin.BoxLayout{ orientation = H, children = {} } } },
			} }
		end)
		if not ok then return errorView(out) end
		return out
	end)

	------------------------------------------------------------------
	-- a heading with a mouse handler that only records (BHP-44's
	-- read): it never takes an event, so set beside the cards it tells
	-- whether a handler that answers false is itself enough to keep the
	-- wheel from the list (the wheel over the heading scrolls or not), or
	-- whether the card's events differ. The groups' sections have no
	-- heading since spec 11.15, so it is the hub section's heading now
	-- (11.15 (8): kept as the control; q.group nil). q.make draws the
	-- heading. To go with BHP-44's fix.
	------------------------------------------------------------------
	local TraceHead = react.RegisterRecipe("BhpTraceHead", function(q)
		react.onMouseEvent(guard.wrap("mouse BhpTraceHead", function(evt)
			pcall(mousetrace.mouse, "head", q.group, evt, false)
			return false
		end, false))
		local ok, out = guard.call("render BhpTraceHead", function() return root({ q.make() }) end)
		if not ok then return errorView(out) end
		return out
	end)

	------------------------------------------------------------------
	-- a vehicle's row of an open vehicle list, where its right-click
	-- menu opens (spec 11.72). A right press in the planner closed the
	-- planner while the card under it answered false [計測]; the row takes
	-- the right button's Pressed, Released and Clicked (answers true), and
	-- with that the planner stays open on a real right click [計測, build
	-- 40464]. Every
	-- other event is not taken (false, as when the row had no handler):
	-- the left press and release still reach the card, which makes the
	-- group current; the buttons in the row keep theirs; and the wheel
	-- still scrolls the list (a part that takes the wheel stops the list's
	-- scroll over it). Each event goes to the mouse trace (part "vrow",
	-- with the vehicle and the line row k); a taken one also to
	-- q.onRight(type, evt, entry, x, y) (the state's vehMenu; the press
	-- opens the menu at x, y). q.make(ref) draws the row, ref on its first
	-- part (the name's button, at the row's left), whose bottom left is
	-- where the menu opens (x, y: shares of the screen, as a stop row's
	-- terminal button opens base's popover; nil when not read). The row's
	-- other ref, the row mark's, stays on the row itself: one ref, one part.
	-- q.opener (a table): its open() opens the menu as the press does (the
	-- e2e's vehmenu). q.group, q.k, q.vehicle: whose row.
	------------------------------------------------------------------
	local VEH_ROW_RIGHT = { "Pressed", "Released", "Clicked" }
	local VehRow = react.RegisterRecipe("BhpVehRow", function(q)
		local ref = canRef and react.useNodeRef() or nil
		-- the name button's bottom left (shares of the screen), nil, nil when
		-- it cannot be read
		local function place()
			local x, y = nil, nil
			if ref then
				pcall(function()
					if not ref:hasExpired() and ref:get() ~= nil then
						local p = ref:get():getPosition(0.0, 1.0)
						x, y = tonumber(p.x), tonumber(p.y)
					end
				end)
			end
			return x, y
		end
		-- the name button's box (shares of the screen: x, y its top left,
		-- w, h), nil when not read: the e2e's state.vehMenu.menu.row, to tell
		-- by numbers whether the menu hangs below the row or covers it
		local function rect()
			local out = nil
			if ref then
				pcall(function()
					if not ref:hasExpired() and ref:get() ~= nil then
						local a, b = ref:get():getPosition(0.0, 0.0), ref:get():getPosition(1.0, 1.0)
						local x0, y0, x1, y1 = tonumber(a.x), tonumber(a.y), tonumber(b.x), tonumber(b.y)
						if x0 and y0 and x1 and y1 then out = { x = x0, y = y0, w = x1 - x0, h = y1 - y0 } end
					end
				end)
			end
			return out
		end
		if type(q.opener) == "table" then q.opener.place, q.opener.rect = place, rect end
		react.onMouseEvent(guard.wrap("mouse BhpVehRow", function(evt)
			local right = nil
			local okT, Type = pcall(function() return api.gui.mouse.Event.Type end)
			local okB, button = pcall(function() return evt.button end)
			if okT and Type ~= nil and okB and button == 2 then
				local okE, t = pcall(function() return evt.type end)
				for _, name in ipairs(VEH_ROW_RIGHT) do
					local okV, v = pcall(function() return Type[name] end)
					if okE and okV and v ~= nil and t == v then right = name end
				end
			end
			local took = right ~= nil
			-- the trace and the record after the answer, each guarded on
			-- its own: neither changes what the row takes
			local okM, entry = pcall(mousetrace.mouse, "vrow", q.group, evt, took, { vehicle = q.vehicle, k = q.k })
			if took and q.onRight then
				local x, y = nil, nil
				if right == "Pressed" then x, y = place() end
				pcall(q.onRight, right, evt, okM and entry or nil, x, y)
			end
			return took
		end, false))
		local ok, out = guard.call("render BhpVehRow", function() return root({ q.make(ref) }) end)
		if not ok then return errorView(out) end
		return out
	end)

	------------------------------------------------------------------
	-- a waypoint row of a stop list (spec 3.6, 11.30): its Entered and
	-- Exited to q.hover(on, token), its mark on the map lit (controls.
	-- wpRowHover); it takes no event (its tooltip and its × stay), no drag
	-- (no place to drop a stop: the stop rows' own drop handlers take
	-- theirs) and no right button (a menu opens on the map's marks only).
	-- q.make draws the row. The token tells this part from the one the
	-- list's next redraw makes
	------------------------------------------------------------------
	local WpRow = react.RegisterRecipe("BhpWpRow", function(q)
		local tokenRef = react.useRef(nil)
		if tokenRef:get() == nil then tokenRef:set({}) end
		local token = tokenRef:get()
		react.onMouseEvent(guard.wrap("mouse BhpWpRow", function(evt)
			local ok, Type = pcall(function() return api.gui.mouse.Event.Type end)
			if ok and Type and q.hover then
				if evt.type == Type.Entered then q.hover(true, token) end
				if evt.type == Type.Exited then q.hover(false, token) end
			end
			return false
		end, false))
		local ok, out = guard.call("render BhpWpRow", function() return root({ q.make() }) end)
		if not ok then return errorView(out) end
		return out
	end)

	------------------------------------------------------------------
	-- the hub's marks (its "H", or the station's "HUB" tag standing for its
	-- stop). On the stops tab: a mark that does nothing when pressed
	-- (spec 11.42: its left click showed the stop info, taken down). It
	-- still takes the left press and release (q.onClick: controls.clickStop,
	-- which only writes lastPick there and closes an open menu) and the
	-- double click, as before, so the map under it gets none of them; it
	-- takes no right button: the right one still drags the map from it. But
	-- for a hub still to place (q.onMenu): it can be moved, and its menu
	-- says why it cannot be deleted.
	-- On the lines tab (spec 11.95) only the right button is its own: the
	-- menu (all three of its events taken: one no part takes closes the
	-- planner's window). q.onClick nil: the left button is the map's, as
	-- with no such mark.
	-- q.make draws the mark as before (no button: its look stays).
	------------------------------------------------------------------
	local InfoMark = react.RegisterRecipe("BhpInfoMark", function(q)
		local selfRef = react.useSelfRef and react.useSelfRef() or nil
		react.onMouseEvent(guard.wrap("mouse BhpInfoMark", function(evt)
			local ok, Type = pcall(function() return api.gui.mouse.Event.Type end)
			if not ok then return false end
			if evt.button == 2 and q.onMenu then
				if evt.type == Type.Pressed then
					q.onMenu(q.id)
					return true
				end
				return evt.type == Type.Released or (Type.Clicked ~= nil and evt.type == Type.Clicked)
			end
			if evt.button ~= 0 or not q.onClick then return false end
			if evt.type == Type.DoubleClicked then
				q.onDouble(q.id)
				return true
			end
			if evt.type == Type.Pressed then return true end
			if evt.type == Type.Released then
				local inside = true
				if selfRef then
					pcall(function()
						inside = selfRef:get():containsPosition(api.type.Vec2i.new(evt.x, evt.y))
					end)
				end
				if inside then q.onClick(q.id) end
				return true
			end
			return false
		end, false))
		local ok, out = guard.call("render BhpInfoMark", function() return root({ q.make() }) end)
		if not ok then return errorView(out) end
		return out
	end)

	------------------------------------------------------------------
	-- what lies over the map and is no mark of it: the lines tab's weight
	-- rows at its top left (spec 3.9, 11.36). A press, release or double
	-- click of any button on them is theirs (a button in them takes its
	-- own first, as base's do), so none reaches the map under them: no
	-- stop or line picked, no right-click menu, no drag (spec 3.9). The map's own handler still gets each one, handled: a
	-- press there ends no drag of its own and starts none
	-- (controls.mapPressHandled), a release ends one begun off the rows
	-- (controls.mapRelease). The wheel and the moves are left to the map
	-- (its zoom; a drag begun off the rows goes on over them). q.make
	-- draws the rows.
	-- Its size is its rows', not the map's: the form of BhpStopMarker (a
	-- recipe whose root is a layout, placed by a FloatingLayoutChild, that
	-- answers true to a right press), whose press does not take the whole
	-- map in play. Like BhpCard it does not set its mouse transparency (its
	-- ground between the buttons gets the events as the card's does). The
	-- rows' rectangle on the screen is for the e2e's frame [推測 until then]
	------------------------------------------------------------------
	local OverMap = react.RegisterRecipe("BhpOverMap", function(q)
		react.onMouseEvent(guard.wrap("mouse BhpOverMap", function(evt)
			local ok, Type = pcall(function() return api.gui.mouse.Event.Type end)
			if not ok or type(Type) ~= "table" then return false end
			return evt.type == Type.Pressed or evt.type == Type.Released or evt.type == Type.DoubleClicked
		end, false))
		local ok, out = guard.call("render BhpOverMap", function() return root({ q.make() }) end)
		if not ok then return errorView(out) end
		return out
	end)

	------------------------------------------------------------------
	-- the minimap's lines: worked out for a view and a margin, then drawn
	-- for the view the map shows (see PAN_MODE)
	------------------------------------------------------------------

	-- The lines of the map at view v: the buildings, the streets, the lines
	-- nobody here made, the groups' routes, the tram track, for the view and
	-- PAN_MARGIN views around it. The stops' ranges are no lines: the map
	-- places their discs on each draw (present.FILL), so neither a hover nor
	-- the ranges toggle works all of this out again.
	-- Points are in the Chart's units of v (0..1 across v, past it in the
	-- margin). Returns { b0, W, H, box, zoom, h, dots = { {u, t, size,
	-- color, xs, ys} }, strokes = { {xs, ys, color, width} }, cellInfo,
	-- descs }.
	-- (and roads: the streets' lines, how many of them the cap left out)
	-- descs: what each line is, bottom up as the lines are made, for the
	-- e2e's series command (e2e_dump.lua): { kind, the owner's ids, rgb,
	-- alpha, width, dashed (false since the list of 2026-11-30, 5), style
	-- ("solid" / "faint", a route), points (in metres, the table drawn, not a copy),
	-- strokes (the pieces it became in the margin) }. Only references and a
	-- few numbers: what the e2e asks for is made from them on request, not
	-- on each draw.
	-- numbers: model.stopNumbers(m), worked out once by the map's draw
	local function workOutLines(m, v, mode, numbers)
		local b0 = geometry.bounds(v)
		local W, H = b0.maxx - b0.minx, b0.maxy - b0.miny
		local box = { minx = b0.minx - PAN_MARGIN * W, maxx = b0.maxx + PAN_MARGIN * W,
			miny = b0.miny - PAN_MARGIN * H, maxy = b0.maxy + PAN_MARGIN * H }
		local c = { b0 = b0, W = W, H = H, box = box, zoom = v.zoom, h = v.h, dots = {}, strokes = {}, descs = {} }
		local strokes, descs = c.strokes, c.descs
		-- desc: the line's record (see descs above), or nil for a piece of
		-- one already recorded (a piece of the current group's blinking line)
		-- flow: the blink layer (1..n) its strokes go to, nil for the map's
		-- own Chart
		-- cut: the line's pieces in the box when the caller has cut it
		-- whole: a filled shape (a zigzag, geometry.rectFill) drawn whole or
		-- not at all: cut at an edge, its rows would come apart into pieces,
		-- a series each, and a part of it would still be filled
		local function add(points, rgb, width, alpha, desc, flow, whole, cut)
			local before = #strokes
			local parts
			if cut then
				parts = cut
			elseif whole then
				parts = { points }
				for _, pt in ipairs(points) do
					if pt.x < box.minx or pt.x > box.maxx or pt.y < box.miny or pt.y > box.maxy then
						parts = {}
						break
					end
				end
			else
				parts = geometry.clipPolyline(points, box)
			end
			for _, part in ipairs(parts) do
				local xs, ys = {}, {}
				for _, pt in ipairs(part) do
					xs[#xs + 1], ys[#ys + 1] = geometry.chartPoint(v, pt.x, pt.y)
				end
				strokes[#strokes + 1] = { xs = xs, ys = ys, color = vec4(rgb, alpha), width = width, flow = flow,
					whole = whole }
			end
			if desc then
				desc.rgb, desc.alpha, desc.width, desc.points = rgb, alpha, width, desc.points or points
				desc.strokes = #strokes - before
				descs[#descs + 1] = desc
			end
			return desc
		end

		-- buildings, under the streets: a cell of the use with most
		-- capacity as a filled square dot (geometry.dot: a zigzag of
		-- thin rows, as a thick stroke drew a flat dash, BHP-5),
		-- darker and bigger with the level. One series per cell and
		-- at most MAX_CELLS cells, so a town of a thousand buildings
		-- draws no more series than one of a few hundred (the cells
		-- grow past 8 px then, and no building is left out, BHP-13).
		-- The cells are of the view and its margin, so the margin's
		-- buildings count to the cap too. Opaque: the rows overlap, and a
		-- see-through colour would stripe.
		-- the cells found are kept, in metres, while the buildings stay:
		-- going past the margin works them out again around the new view
		-- on the same cells, so the dots do not jump; a zoom halves or
		-- doubles them to stay 8 to 16 px, so each cell splits into or
		-- joins whole cells, and the dots spread out from where they were
		-- (BHP-20: cells of 8 px from the view's corner at every zoom put
		-- other buildings together, and the dots moved every which way).
		-- The whole town button (geometry.fit, another h) starts again.
		local nb = #(m.buildings or {})
		local ch = m.cellHint
		local hint = nil
		if ch and ch.h == v.h and ch.n == nb and ch.buildings == m.buildings then
			hint = ch.metres / geometry.scale(v)
			if ch.zoom ~= v.zoom then
				while hint >= 16 do hint = hint / 2 end
				while hint < 8 do hint = hint * 2 end
			end
		end
		local cells
		cells, c.cellInfo = geometry.buildingCells(v, m.buildings, 8, MAX_CELLS, hint, box)
		m.cellHint = { zoom = v.zoom, h = v.h, n = nb, buildings = m.buildings,
			metres = c.cellInfo.cellPx * geometry.scale(v) }
		-- by use and level on both tabs (spec 11.26 item 4: the "dots only"
		-- display is gone)
		for _, cell in ipairs(cells) do
			local rgb = present.buildingColor(cell.use, cell.level)
			local u, t = geometry.chartPoint(v, cell.x, cell.y)
			local d = { u = u, t = t, size = 3 + cell.level, color = vec4(rgb, 1) }
			-- the axes move instead of the points: the dot as it is, once
			if mode == "axis" then d.xs, d.ys = geometry.dot(u, t, d.size, nil, true) end
			c.dots[#c.dots + 1] = d
			descs[#descs + 1] = { kind = "building", x = cell.x, y = cell.y, size = d.size, use = cell.use,
				level = cell.level, rgb = rgb, alpha = 1, width = geometry.DOT_LINE }
		end
		-- streets: every one in the box. Only what is in it counts to the
		-- cap, and past the cap the lines nearest the view's middle stay,
		-- where the player looks: counted as read, off the map too, a big
		-- town lost its outer streets without a word (BHP-90)
		local pieces, cuts = {}, {}
		for i, line in ipairs(m.roads) do
			cuts[i] = geometry.clipPolyline(line, box)
			for _, part in ipairs(cuts[i]) do pieces[#pieces + 1] = part end
		end
		local dropped = math.max(0, #pieces - MAX_ROAD_SERIES)
		if dropped > 0 then
			local kept = {}
			for _, part in ipairs(geometry.nearestLines(pieces, b0, MAX_ROAD_SERIES)) do kept[part] = true end
			for i, cut in ipairs(cuts) do
				local left = {}
				for _, part in ipairs(cut) do
					if kept[part] then left[#left + 1] = part end
				end
				cuts[i] = left
			end
			-- once while the window is open: a zoom changes the number, not
			-- what it says (the state's map.roads has it as it is now)
			if not m.roadCapTold then
				m.roadCapTold = true
				read.log("roadcap:" .. tostring(m.town), string.format(
					"map: %d of %d street lines not drawn (cap %d), the nearest the map's middle kept (town %s)", dropped,
					#pieces, MAX_ROAD_SERIES, tostring(m.town)), "warn", { what = "drawing the map's streets",
					town = m.town, dropped = dropped, pieces = #pieces, cap = MAX_ROAD_SERIES, zoom = v.zoom })
			end
		end
		for i, line in ipairs(m.roads) do
			if #cuts[i] > 0 then add(line, ROAD, 3, 0.9, { kind = "road", edges = line.edges }, nil, nil, cuts[i]) end
		end
		c.roads = { cap = MAX_ROAD_SERIES, lines = #m.roads, pieces = #pieces, drawn = #pieces - dropped,
			dropped = dropped }
		-- tram track, as the colour of the street's own line (the
		-- track's state is no longer told at an offset beside the
		-- street): to lay = orange (not drawn since 2026-12-03,
		-- present.DRAW_TRACK_LAY), failed at a build, + or 入れ替え in this
		-- window = red; a street whose track wants nothing is not drawn.
		-- No yellow for a built group's streets without
		-- the catenary since 2026-12-03: + and 入れ替え put it up (spec 3.3,
		-- 11.12). Under the routes, which run beside the middle
		-- (ROUTE_OFFSET_PX). Only the tram groups' streets, on the lines tab.
		local nTrack = 0
		local function centre(streets, rgb, state)
			for _, line in ipairs(geometry.chainEdges(streets)) do
				if nTrack >= MAX_TRACK_SERIES then return end
				add(line, rgb, TRACK_WIDTH, 0.95, { kind = "track", state = state, edges = line.edges })
				nTrack = nTrack + 1
			end
		end
		-- the red first, then the orange (when drawn): the red is what the
		-- player acts on, and it must not lose the series (MAX_TRACK_SERIES)
		local tr = model.track(m)
		local failedSet, failed = {}, {}
		local function fail(e)
			if not failedSet[e] then
				failedSet[e] = true
				failed[#failed + 1] = e
			end
		end
		-- red: only the streets a build in this window failed to lay (a
		-- built group nobody touched is not "could not
		-- be laid"); a built group's streets without track are no street
		-- to lay (its build is not run again), drawn as streets
		for _, f in ipairs(model.trackFailed(m)) do fail(f.street) end
		-- and the streets without track of a built tram line's cut legs
		-- (spec 3.3, 11.50: show where the track is missing):
		-- the same red, a street that failed too drawn once (as failed)
		local cut = {}
		for _, e in ipairs(model.cutStreets(m)) do
			if not failedSet[e] then cut[#cut + 1] = e end
		end
		local pending = {}
		for _, g in ipairs(m.state.groups) do
			local tg = planMod.mode(g) == "tram" and tr.groups[g.id]
			if tg and planMod.status(m.state, g) ~= "built" then
				for _, e in ipairs(tg.streets or {}) do pending[e] = true end
			end
			-- to the depot and to turn back: + on a built group lays
			-- them too, so they are to lay for every tram group
			for _, e in ipairs(tg and tg.extra or {}) do pending[e] = true end
		end
		local lay = {}
		for _, e in ipairs(tr.lay) do
			if pending[e] and not failedSet[e] then lay[#lay + 1] = e end
		end
		if m.tab == "stops" then failed, lay, cut = {}, {}, {} end
		-- the one-way streets that keep a group from a loop both
		-- ways (spec 11.28), on the lines tab, drawn as the red
		-- is, before it; only while the mouse is on the group's 両回りループ
		-- (model.onewayDrawn; any group)
		if m.tab ~= "stops" then
			local drawn = model.onewayDrawn(m)
			if #drawn > 0 then
				local recs = {}
				for _, id in ipairs(drawn) do
					local e = m.streetById and m.streetById[id]
					if e then recs[#recs + 1] = e end
				end
				-- a count of its own: the red keeps all of MAX_TRACK_SERIES
				-- (item 4: every outline first, then every yellow, so an
				-- outline does not cut the yellow of a street met before)
				local chains = {}
				for _, line in ipairs(geometry.chainEdges(recs)) do
					if #chains >= MAX_TRACK_SERIES then break end
					chains[#chains + 1] = line
				end
				for _, line in ipairs(chains) do
					add(line, ONEWAY_EDGE, ONEWAY_EDGE_WIDTH, 0.95, { kind = "onewayEdge", edges = line.edges })
				end
				for _, line in ipairs(chains) do
					add(line, ONEWAY, ONEWAY_WIDTH, 0.95, { kind = "oneway", edges = line.edges })
				end
			end
		end
		centre(failed, TRACK_FAIL, "failed")
		centre(cut, TRACK_FAIL, "cut")
		if present.DRAW_TRACK_LAY then centre(lay, TRACK_PLAN, "lay") end
		-- the player's bus and tram lines that are no group's: thin grey (the
		-- mod never touches them), on the lines tab only and along the
		-- streets they take (spec 11.29 2;
		-- model.otherLineDraws:
		-- searched once a read, not on a redraw), off the street's middle to
		-- the lanes' side as the groups' lines (geometry.sideOffset). A leg
		-- with no way found is not drawn: no straight line across the streets
		local otherOffset = ROUTE_OFFSET_PX * geometry.scale(v)
		for _, d in ipairs(model.otherLineDraws(m)) do
			local pts, side = geometry.sideOffset(d.points, d.sides, otherOffset)
			add(side == "none" and d.points or pts, GREY, 1, 0.8, { kind = "otherLine", line = d.line, name = d.name,
				leg = d.leg, edges = d.edges, source = d.source, side = side })
		end
		-- the groups' routes along the streets they take (model.routeInfo,
		-- worked out when the group changes, not on a redraw): a solid line
		-- of the group's width when built, a thin see-through one of the
		-- same colour when new or changed; a leg with no way on the streets
		-- (or not asked of the base game yet) is a thin straight one, built
		-- or not. No dashes: cutting a leg into pieces made a series of
		-- each, so dashes cost too much
		-- the current group last: on top of the other groups' routes
		local order = {}
		for _, g in ipairs(m.state.groups) do
			if g.id ~= m.state.current then order[#order + 1] = g end
		end
		for _, g in ipairs(m.state.groups) do
			if g.id == m.state.current then order[#order + 1] = g end
		end
		-- the groups' lines and their track only on the lines tab: the stops
		-- tab is about where the stops go (the mock: one colour, no lines)
		if m.tab == "stops" then order = {} end
		-- the current group's line in the blink layers (present.flowLayers;
		-- nil: drawn as the other groups'): cut along its way into pieces of
		-- the length's map pixels in metres, set 1 at its start, over the
		-- solid and the thin see-through legs alike (no dashes since the list
		-- of 2026-11-30, 5). What was cut, for the e2e's flowstate
		c.flow = nil
		local layers = present.flowLayers(controls.flow())
		local offsetM = ROUTE_OFFSET_PX * geometry.scale(v)
		-- the group whose notice of a better way the mouse is on: its line
		-- as it would be made, thin as a plan (spec 11.89)
		local updateG, updateK = model.updateDrawn(m)
		for _, g in ipairs(order) do
			local info = model.routeInfo(m, g)
			local draw = info.draw
			if g.id == updateG then draw = model.updateDraw(m, g, updateK) end
			if info.orders[1] and #draw > 0 then
				-- each leg off the street's middle to its lanes' side
				-- (geometry.sideOffset), worked out for this view's
				-- pixels; the blink cuts these points, as it cut the
				-- middle's before
				local legsDrawn = {}
				for i, legPts in ipairs(draw) do
					local pts, side = geometry.sideOffset(legPts.points, legPts.sides, offsetM)
					-- not moved: the leg's own points, as before
					legsDrawn[i] = { points = side == "none" and legPts.points or pts, side = side }
				end
				local rgb = model.groupRGB(g)
				local current = g.id == m.state.current
				-- a built solid leg of a group not the current one: darker,
				-- the same hue (spec 11.10); its thin see-through legs keep
				-- the colour (no darker plan lines)
				local solidRGB = current and rgb or present.dim(rgb, present.MAP_COLORS.DIM_OTHER)
				local width = current and ROUTE_WIDTH or ROUTE_WIDTH_OTHER
				-- (waypoints removed only: drawn as built, it runs so). A
				-- route set apart from the built one (spec 3.3, 4.4, 11.36:
				-- Vanilla <-> BHP, a level) is drawn thin: the line drawn is
				-- the way the next build makes, not the one that runs now
				local built = planMod.routeBuilt(m.state, g) and not planMod.routeChanged(g)
					and g.id ~= updateG
				local flowing = layers and g.id == m.state.current
				local segLen, s = nil, 0
				-- the layers' widths (present.flowWidths: the flow command's
				-- width for the solid line, half of it for the thin one)
				local fw = flowing and present.flowWidths(controls.flow()) or nil
				if flowing then
					segLen = controls.flow().length * geometry.scale(v)
					-- the line's length within the view and its margin, for the cap
					local inBox = 0
					for _, ld in ipairs(legsDrawn) do
						for _, part in ipairs(geometry.clipPolyline(ld.points, box)) do
							for j = 1, #part - 1 do
								inBox = inBox + math.sqrt((part[j + 1].x - part[j].x) ^ 2 + (part[j + 1].y - part[j].y) ^ 2)
							end
						end
					end
					segLen = math.max(segLen, inBox / MAX_FLOW_PIECES)
					c.flow = { group = g.id, n = layers.n, classes = layers.classes, pieces = 0, strokes = 0,
						lengthPx = segLen / geometry.scale(v), width = { solid = fw.solid, faint = fw.faint } }
				end
				for i, legPts in ipairs(draw) do
					local solid = built and legPts.road == true
					local pts = legsDrawn[i].points
					local desc = { kind = "route", group = g.id, leg = i, road = legPts.road == true, built = built,
						current = current, dashed = false, style = solid and "solid" or "faint",
						source = legPts.source, pending = legPts.pending == true or nil,
						side = legsDrawn[i].side, offsetPx = legsDrawn[i].side ~= "none" and ROUTE_OFFSET_PX or 0,
						points = pts, edges = legPts.edges }
					if flowing then
						-- the alpha as off (only the current group blinks:
						-- a solid leg and a thin one both 0.95), the width
						-- the flow command's (wider than off: the blink was
						-- hard to see), cut into the
						-- layers' pieces with no gaps: one record for the
						-- leg, its pieces as pieces of it
						local lw = solid and fw.solid or fw.faint
						local alpha = solid and ROUTE_ALPHA or ROUTE_FAINT_ALPHA_CURRENT
						local pieces
						pieces, s = geometry.flowCut(pts, segLen, layers.n, s)
						local n0 = #strokes
						for _, piece in ipairs(pieces) do add(piece.points, rgb, lw, alpha, nil, piece.k) end
						desc.rgb, desc.alpha, desc.width = rgb, alpha, lw
						desc.strokes = #strokes - n0
						desc.flow = #pieces
						descs[#descs + 1] = desc
						c.flow.pieces = c.flow.pieces + #pieces
						c.flow.strokes = c.flow.strokes + desc.strokes
					elseif solid then
						add(pts, solidRGB, width, ROUTE_ALPHA, desc)
					else
						add(pts, rgb, current and ROUTE_FAINT_WIDTH or ROUTE_FAINT_WIDTH_OTHER,
							current and ROUTE_FAINT_ALPHA_CURRENT or ROUTE_FAINT_ALPHA, desc)
					end
				end
				-- no bar across an out-and-back's far end: its way back is
				-- drawn (spec 11.7)
			end
		end
		-- the street stops' platforms as rectangles along their streets
		-- (spec 11.7, model.stopRectsOf): each filled by a zigzag of thin
		-- rows (geometry.rectFill; one line as wide as the rectangle drew
		-- no wider than a route, BHP-5). They go to a Chart of their
		-- own over the routes' and the blink layers' (layer "rect"), so the
		-- current group's blinking line does not run over its stops; a
		-- stop still to place is orange there (model.stopRectsOf, spec
		-- 11.8: its blink of before, white and the colour by turns on a
		-- second Chart, was not told from the stops in the game, BHP-38).
		-- A piece on a route line gets an edge of the map's
		-- ground: a rectangle BORDER px bigger all round under it. The round
		-- marks stay where they were, without a picture, for the mouse
		-- (ui's stops below).
		local R = geometry.STOP_RECT
		local scale = geometry.scale(v)
		for _, r in ipairs(model.stopRects(m, scale, numbers)) do
			local ux, uy = (r.x1 - r.x0), (r.y1 - r.y0)
			local L = math.sqrt(ux * ux + uy * uy)
			local fill = L > 0 and (r.outline and geometry.rectFrame or geometry.rectFill)(r.x, r.y, ux, uy,
				r.lengthPx, r.widthPx, scale)
			if fill then
				-- the e2e's points: the rectangle's two ends, as before
				local pts = { { x = r.x0, y = r.y0 }, { x = r.x1, y = r.y1 } }
				if r.border then
					add(geometry.rectFill(r.x, r.y, ux, uy, r.lengthPx + 2 * R.border, r.widthPx + 2 * R.border, scale),
						r.border, geometry.DOT_LINE, 1, nil, "rect", true)
				end
				local desc = { kind = "stopRect", stop = r.stop, station = r.station, group = r.group, x = r.x, y = r.y,
					lengthPx = r.lengthPx, widthPx = r.widthPx, planned = r.planned == true, border = r.border,
					colourFrom = r.colourFrom, outline = r.outline, points = pts }
				add(fill, r.rgb, geometry.DOT_LINE, 1, desc, "rect", true)
			end
		end
		return c
	end

	-- What the lines worked out depend on besides the view: every change of
	-- the plan goes through the planner's refresh (m.mapRev), but the live
	-- read of the running game (model.refreshLive, no refresh when only the
	-- streets or the year changed) may read the streets and depots again.
	local function linesKey(m, mode, numbers)
		return { m = m, rev = m.mapRev or 0, mode = mode, tab = m.tab, current = m.state.current, buildings = m.buildings, nBuildings = #(m.buildings or {}),
			roads = m.roads, snap = m.snap, streets = m.snap and m.snap.streets,
			streetsRev = m.streetsRev, depotsRev = m.depotsRev, want = model.trackWanted(m), vrev = m.vrev,
			flowRev = controls.flowRev(),
			-- the other lines' ways searched since (model.prepareOtherWays)
			otherWays = m.otherWaysRev,
			-- the one-way streets drawn while the 両回りループ is hovered (what
			-- is drawn, not the hover: a hover that draws nothing, a pressable
			-- button's, keeps the lines)
			oneways = table.concat(model.onewayDrawn(m), ","),
			-- the better way drawn while its notice is hovered (spec 11.89)
			update = table.concat({ model.updateDrawn(m) }, "/"),
			-- the red of cut track (BHP-108): from the live read, a
			-- cut that went (or came) draws the lines again
			cut = model.cutKey(m),
			-- the current group's numbers: a numbered stop has no
			-- rectangles (spec 11.45, model.stopRectsOf)
			numbers = present.stopNumbersKey(numbers or model.stopNumbers(m)),
			-- the map's size (the window follows its edges): the lines'
			-- 0..1 span the map as it was then
			mapW = geometry.WIDTH, mapH = geometry.HEIGHT }
	end

	-- Whether the lines worked out (c) still draw view v: the same key, the
	-- same zoom, and v inside the margin. The planner's draws that change
	-- nothing on the map (the live numbers every 2 s) keep them.
	local function linesFit(c, m, v, mode, numbers)
		if not c or c.zoom ~= v.zoom or c.h ~= v.h then return false end
		for k, x in pairs(linesKey(m, mode, numbers)) do
			if c.key[k] ~= x then return false end
		end
		local b, box = geometry.bounds(v), c.box
		local e = 1e-9 * c.W
		return b.minx >= box.minx - e and b.maxx <= box.maxx + e and b.miny >= box.miny - e and b.maxy <= box.maxy + e
	end

	-- The series of the lines (c) for view v, bottom up, into series; returns
	-- the building dots drawn and the Chart's axis range { x0, y0 } (0, 0 but
	-- for mode "axis"). A stroke of a blink layer goes into layers[its
	-- layer] instead (layers: { {series} }, one list per layer, and the stop
	-- rectangles' "rect", or nil).
	-- box: the data the Chart's axis range shows (geometry.chartBox, 0..1 less
	-- the Chart's gaps, BHP-31); mode "shift" cuts every line to it, so what
	-- the Chart does with a point past its axes never matters, and the thin
	-- bands of the gaps (4 UI px at most) stay empty.
	local function drawLines(c, v, mode, series, layers, box)
		local function into(s)
			if s.flow and layers and layers[s.flow] then return layers[s.flow] end
			return series
		end
		local b = geometry.bounds(v)
		local du, dt = (b.minx - c.b0.minx) / c.W, (b.miny - c.b0.miny) / c.H
		local nDots = 0
		if mode == "axis" then
			for _, d in ipairs(c.dots) do
				series[#series + 1] = builtin.Series{ label = "", type = "LINE", color = d.color,
					lineWidth = geometry.DOT_LINE, gradientFill = false, xValues = d.xs, yValues = d.ys }
				nDots = nDots + 1
			end
			for _, s in ipairs(c.strokes) do
				local out = into(s)
				out[#out + 1] = builtin.Series{ label = "", type = "LINE", color = s.color,
					lineWidth = s.width, gradientFill = false, xValues = s.xs, yValues = s.ys }
			end
			return nDots, du, dt
		end
		-- a dot whose middle is up to a cell past the edge may still hold
		-- buildings on the map (a building is within a cell of its cell's
		-- middle on each axis): drawn at the edge (geometry.dot keeps it in)
		local px = c.cellInfo and c.cellInfo.cellPx or 8
		local mu, mt = px / geometry.WIDTH, px / geometry.HEIGHT
		for _, d in ipairs(c.dots) do
			local u, t = d.u - du, d.t - dt
			if u >= -mu and u <= 1 + mu and t >= -mt and t <= 1 + mt then
				local xs, ys = geometry.dot(u, t, d.size)
				for i = 1, #xs do
					xs[i] = math.max(box.minx, math.min(box.maxx, xs[i]))
					ys[i] = math.max(box.miny, math.min(box.maxy, ys[i]))
				end
				series[#series + 1] = builtin.Series{ label = "", type = "LINE", color = d.color,
					lineWidth = geometry.DOT_LINE, gradientFill = false, xValues = xs, yValues = ys }
				nDots = nDots + 1
			end
		end
		for _, s in ipairs(c.strokes) do
			local out = into(s)
			-- a filled shape whole or not at all (add's whole above)
			local parts
			if s.whole then
				local xs, ys = {}, {}
				for i = 1, #s.xs do
					xs[i], ys[i] = s.xs[i] - du, s.ys[i] - dt
					if xs[i] < box.minx or xs[i] > box.maxx or ys[i] < box.miny or ys[i] > box.maxy then
						xs = nil
						break
					end
				end
				parts = xs and { { xs = xs, ys = ys } } or {}
			else
				parts = geometry.shiftClip(s.xs, s.ys, du, dt, box)
			end
			for _, part in ipairs(parts) do
				local xs, ys = part.xs, part.ys
				for i = 1, #xs do
					xs[i] = math.max(box.minx, math.min(box.maxx, xs[i]))
					ys[i] = math.max(box.miny, math.min(box.maxy, ys[i]))
				end
				out[#out + 1] = builtin.Series{ label = "", type = "LINE", color = s.color,
					lineWidth = s.width, gradientFill = false, xValues = xs, yValues = ys }
			end
		end
		return nDots, 0, 0
	end

	-- The map's Chart as last measured (e2e_bridge.measureDraw, after each
	-- draw: its rectangle in screen px), or nil.
	local function measuredChart(m)
		local r = m.mapRects
		local px = type(r) == "table" and r.px or nil
		return type(px) == "table" and type(px.chart) == "table" and px.chart or nil
	end

	-- Whether the map must be drawn again to fit its Chart (BHP-31, and
	-- since BHP-48 its size: resize.wantsRefit)
	local function refit(m)
		return resizeMod.wantsRefit(m)
	end

	------------------------------------------------------------------
	-- where a stop would go by hand (model.handAim), over the map's marks:
	-- its range, its two platforms and the people it adds, or why it cannot
	-- go there. A recipe of its own, as large as the map: a move of the mouse
	-- draws it alone, not the map's streets, routes and marks (hundreds of
	-- series). The mouse's moves are only noted (controls.handMouse); its
	-- step works them out once a frame. q.frame: the map's Chart as the map
	-- drew it (view, size classes, axes), q.m the model.
	------------------------------------------------------------------
	local Ghost = react.RegisterRecipe("BhpHandGhost", function(q)
		react.setMouseTransparent(true)
		local drawn = react.useState(0)
		local cur = react.useRef(nil)
		cur:set(q)
		local revRef = react.useRef(nil)
		react.onStep(guard.wrap("step BhpHandGhost", function()
			local c = cur:get()
			local m = c and c.m
			if not m or not model.handMode(m) then return end
			if controls.handDue(m) then
				-- (the window may have moved since the map was measured)
				local okC, chart = pcall(bridge.chartNow, m)
				controls.handStep(m, okC and chart or nil)
			end
			if revRef:get() ~= m.hand.rev then drawn:set(drawn:old() + 1) end
		end))
		local ok, out = guard.call("render BhpHandGhost", function()
			local watch = stopwatch()
			local m, f = q.m, q.frame
			local h = m.hand or {}
			revRef:set(h.rev)
			local g = model.handMode(m) and h.ghost or nil
			-- why a stop is not taken up: the label alone, by its mark
			local note = nil
			if not model.handMode(m) and h.note then
				local s = planMod.stop(m.state, h.note.stop)
				if s then
					note = h.note
					local x, y = geometry.markAt(s)
					g = { x = x, y = y, why = note.why }
				end
			end
			local v = f.view
			local kids = { builtin.FloatingLayoutChild{ localKey = "room", h = -1, v = -1, item = builtin.Component{
				meta = { class = "bhp-map-room" .. f.twoCls }, mouseTransparent = true,
				layout = builtin.BoxLayout{ orientation = H, children = {} } } } }
			local series = {}
			-- bottom up, as the map's; whole: a filled shape, not at all when
			-- cut by the edge
			local box = geometry.bounds(v)
			local function add(pts, rgb, alpha, width, whole)
				local parts = geometry.clipPolyline(pts, box)
				if whole and (#parts ~= 1 or #parts[1] ~= #pts) then return end
				for _, part in ipairs(parts) do
					local xs, ys = {}, {}
					for i, pt in ipairs(part) do
						local x, y = geometry.chartPoint(v, pt.x, pt.y)
						xs[i] = math.max(f.box.minx, math.min(f.box.maxx, x))
						ys[i] = math.max(f.box.miny, math.min(f.box.maxy, y))
					end
					series[#series + 1] = builtin.Series{ label = "", type = "LINE", color = vec4(rgb, alpha), lineWidth = width,
						gradientFill = false, xValues = xs, yValues = ys }
				end
			end
			local info = nil
			if g then
				local scale = geometry.scale(v)
				local px, py = geometry.project(v, g.x, g.y)
				local R = coverage.RADIUS / scale
				info = { px = px, py = py, why = g.why }
				if not g.why then
					-- the range: the stops' white disc, a little less clear
					-- than the shown ranges', and its edge
					local size, clamped = present.fillClassSize(present.fillFrame(2 * R))
					local b = size and not clamped and geometry.fillBox(v, g.x, g.y, size)
					if b and b.visible then
						kids[#kids + 1] = builtin.FloatingLayoutChild{ localKey = "disc", h = b.h, v = b.v, item = builtin.Component{
							meta = { class = "bhp-fill, " .. present.fillAlphaClass(0.15) .. ", " .. present.fillSizeClass(size) },
							mouseTransparent = true, layout = builtin.BoxLayout{ orientation = H, children = {} } } }
						info.disc = size
					end
					add(geometry.circle(g.x, g.y, coverage.RADIUS, 64), present.FILL.RGB, 1, 2)
				end
				local e = model.pieceAt(m.streetById and m.streetById[g.edge], g.param)
				local B = hand.RECT
				local rects = note and {} or geometry.plannedRects(g.x, g.y, e, scale, B.length, B.off)
				for pass = g.why and 2 or 1, 2 do
					for _, r in ipairs(rects) do
						local more = pass == 1 and 2 * B.border or 0
						local fill = geometry.rectFill(r.x, r.y, r.x1 - r.x0, r.y1 - r.y0, B.length + more, B.width + more, scale)
						if fill then
							add(fill, pass == 1 and present.FILL.RGB or (g.why and hand.BAD_RGB or present.PLAN_ORANGE), 1,
								geometry.DOT_LINE, true)
						end
					end
				end
				info.rects = #rects
				if #series > 0 then
					-- the Chart draws its first series on top (BHP-8)
					local n = #series
					for i = 1, math.floor(n / 2) do series[i], series[n + 1 - i] = series[n + 1 - i], series[i] end
					series[n + 1] = builtin.Series{ label = "", type = "LINE", color = api.type.Vec4f.new(0, 0, 0, 0), lineWidth = 1,
						gradientFill = false, xValues = { f.xMin, f.xMax }, yValues = { f.yMin, f.yMax } }
					kids[#kids + 1] = builtin.FloatingLayoutChild{ localKey = "chart", h = -1, v = -1, item = builtin.Chart{
						meta = { class = "bhp-map-chart, " .. f.sizeCls .. ", bhp-rects", mouseTransparent = true, styleSheet = f.sizeOf() },
						series = series, xAxisMin = f.xMin, xAxisMax = f.xMax, yAxisMin = f.yMin, yAxisMax = f.yMax,
						xAxisMarkers = { f.xMin, f.xMax }, yAxisMarkers = { f.yMin, f.yMax },
						xAxisLabelFormatter = function() return "" end, yAxisLabelFormatter = function() return "" end } }
				end
				-- the label: what it adds and its range's whole, or why not
				local function cells(list)
					local out = {}
					for i, x in ipairs(list) do
						out[i] = builtin.Component{ meta = { class = "bhp-hand-cell" }, mouseTransparent = true,
							layout = builtin.BoxLayout{ orientation = H, children = { x } } }
					end
					return builtin.Component{ meta = { class = "bhp-hand-col" }, mouseTransparent = true,
						layout = builtin.BoxLayout{ orientation = V, children = out } }
				end
				local padW, padH = 2 * section.LABEL_PAD_H, 2 * section.LABEL_PAD_V
				local w, lh, make
				if g.why then
					local why = T(note and (({ line = "BHP_HOLD_LINE", hub = "BHP_HOLD_HUB" })[g.why] or "BHP_HOLD_NO")
						or ({ taken = "BHP_HAND_TAKEN", near = "BHP_HAND_NEAR", street = "BHP_HAND_STREET" })[g.why]
						or "BHP_HAND_GAME")
					info.text = why
					w, lh = section.textWidth(why, 12) + padW, section.HAND_ROW + padH
					make = function() return { cells({ text(why, "bhp-hand-why") }) } end
				else
					local function plus(n) return n ~= nil and "+" .. present.thousands(n) or section.NO_VALUE end
					local function all(n) return n ~= nil and present.thousands(n) or section.NO_VALUE end
					local words = { T("BHP_HAND_NEW"), T("BHP_HAND_ALL") }
					local homes, comes = { plus(g.newCap), all(g.cap) }, { plus(g.newVisit), all(g.visit) }
					info.text = table.concat({ words[1], homes[1], comes[1], words[2], homes[2], comes[2] }, "|")
					local function wide(a, b, icon)
						return math.max(section.textWidth(a, 14), section.textWidth(b, 12))
							+ (icon and section.LABEL_ICON + section.PERSON_TIGHT or 0)
					end
					w = wide(words[1], words[2]) + wide(homes[1], homes[2], true) + wide(comes[1], comes[2], true)
						+ 2 * section.LABEL_GAP + padW
					lh = 2 * section.HAND_ROW + padH
					local function numbers(list, iconName)
						local o = { transparent = true, icon = iconName, iconClass = "bhp-label-icon" }
						return cells({ personNumber(list[1], "bhp-hand-new", o), personNumber(list[2], "bhp-hand-all", o) })
					end
					make = function()
						return { cells({ text(words[1], "bhp-hand-new"), text(words[2], "bhp-hand-all") }),
							numbers(homes, "town"), numbers(comes, "industry") }
					end
				end
				local at = hand.labelAt(px, py, R, w, lh)
				if at then
					kids[#kids + 1] = builtin.FloatingLayoutChild{ localKey = "label", h = at.h, v = at.v, item = builtin.Component{
						meta = { class = "bhp-hand-label" }, mouseTransparent = true,
						layout = builtin.BoxLayout{ orientation = H, children = make() } } }
					info.label = { left = at.left, top = at.top, w = w, h = lh }
				end
			end
			m.handDraws = (m.handDraws or 0) + 1
			-- what was drawn, for the e2e's state
			m.handDrawn = info
			local node = root({ builtin.Component{ meta = { class = "bhp-map-layer" }, mouseTransparent = true,
				layout = builtin.FloatingLayout{ meta = { class = "bhp-map-layer-in" }, children = kids } } })
			h.drawMs = watch()
			return node
		end)
		if not ok then return errorView(out) end
		return out
	end)

	------------------------------------------------------------------
	-- the minimap
	------------------------------------------------------------------
	-- the map's right-click menu (MapMenu.recipe): its recipe is made below,
	-- with the buttons it is drawn of
	local MapMenu = {}
	local Map = react.RegisterRecipe("BhpMap", function(p)
		diag.mark("body BhpMap start")
		local m = p.m
		-- the map's first draw after the window's (m.firstDraw.mapMs)
		local mapFirst = type(m) == "table" and type(m.firstDraw) == "table" and m.firstDraw.mapMs == nil
		local mapAt = mapFirst and read.clockNow and read.clockNow() or nil
		-- map-empty: the chart and the layout only; map: with the lines;
		-- markers and all: everything
		local parts = partsOf(p.parts)
		local withLines = parts ~= "map-empty"
		local withMarkers = parts == "markers" or parts == "all"
		react.setClipContent(true)
		react.setMouseTransparent(false)
		-- the lines worked out (workOutLines), kept while the map is mounted
		local lines = react.useRef(nil)
		-- a drag draws the map again, not the whole window: the list and the
		-- right side do not change with it
		local moved = react.useState(0)
		-- this render's model and params for the step and the mouse: the
		-- engine may keep the first closures it was given (BhpPlanner)
		local cur = react.useRef(nil)
		cur:set({ m = m, p = p })
		-- the nodes measured by the e2e (nodes above), after the hooks
		-- before them so their order does not change
		local selfRef = react.useSelfRef and react.useSelfRef() or nil
		local layoutRef = canRef and react.useNodeRef() or nil
		local chartRef = canRef and react.useNodeRef() or nil
		local calibRefs = {}
		if canRef then
			for i = 1, 5 do calibRefs[i] = react.useNodeRef() end
		end
		local fillRefs = {}
		if canRef then
			for i = 1, FILL_REFS do fillRefs[i] = react.useNodeRef() end
		end
		nodes.m, nodes.map, nodes.layout, nodes.chart, nodes.calib = m, selfRef, layoutRef, chartRef, calibRefs
		nodes.fill = fillRefs
		react.onStep(guard.wrap("step BhpMap", function()
			local c = cur:get()
			-- a stop row's leave, held one frame (controls.rowLeaveStep,
			-- spec 11.24): an Entered of the row made again comes first
			if c and c.m and controls.rowLeaveStep(c.m, hoverZone) and c.p and c.p.refresh then c.p.refresh() end
			-- the 両回りループ's leave, held one frame the same way
			-- (controls.kindLeaveStep)
			if c and c.m and controls.kindLeaveStep(c.m) and c.p and c.p.refresh then c.p.refresh() end
			-- the notice of a better way's too (controls.updateLeaveStep)
			if c and c.m and controls.updateLeaveStep(c.m) and c.p and c.p.refresh then c.p.refresh() end
			if c and controls.takePan(c.m) then moved:set(moved:old() + 1) end
			-- the group list to the section the map made current
			if c and c.m and c.m.scrollTo then scrollToCurrent(c.m) end
			-- the map's Chart measured at another size than it was drawn
			-- and fitted at (the first draw assumes CHART_SCALE and the size
			-- asked; BHP-48: the Chart stretches with the window): drawn
			-- again at the size measured
			if c and c.m and refit(c.m) then
				-- counted for the e2e's maprect: more than one or two a window
				-- would be a loop of measures that never agree
				c.m.mapRefits = (c.m.mapRefits or 0) + 1
				moved:set(moved:old() + 1)
			end
			-- the layout after a draw, measured on the main thread for the
			-- e2e's maprect (lastDraw): a few reads of the nodes, the frames
			-- after a draw only
			if c and c.m and bridge.wantsMeasure(c.m) then
				pcall(react.enqueueJoin, function() pcall(bridge.measureDraw, c.m) end, "BhpMap:measure")
			end
		end))
		react.onUnmount(guard.wrap("unmount BhpMap", clearZone))
		-- The map's mouse (controls.mapPress, mapMove, mapRelease; spec
		-- 11.9): the right button drags the map (controls.panButton), a
		-- left press released where it was is a click on a line, either
		-- closes the menu. A mark's button takes its own press (handled),
		-- so a click on a stop is the stop's, not a line's. Each event is
		-- counted (the e2e's state, mouse.counts): whether the right
		-- button's moves reach the map is read from them.
		react.onMouseEvent(guard.wrap("mouse BhpMap", function(evt)
			local ok, Type = pcall(function() return api.gui.mouse.Event.Type end)
			if not ok then return false end
			local c = cur:get() or { m = m, p = p }
			local cm, cp = c.m, c.p
			for _, name in ipairs({ "Pressed", "Released", "Moved", "Wheel", "DoubleClicked", "PressedOutside" }) do
				if Type[name] ~= nil and evt.type == Type[name] then
					controls.countMouse(cm, name, evt.button)
					break
				end
			end
			if evt.type == Type.Wheel and type(evt.yrel) == "number" and evt.yrel ~= 0 then
				cm.view = geometry.zoom(cm.view, evt.yrel > 0 and 1.2 or 1 / 1.2, nil, nil, controls.maxZoom(cm.view))
				cp.refresh()
				return true
			end
			-- where the mouse is, pressed or not and also over a mark: only
			-- noted (a stop placed by hand follows it, BhpHandGhost)
			if evt.type == Type.Moved then controls.handMouse(cm, evt.x, evt.y) end
			if evt.type == Type.Released or evt.type == Type.PressedOutside then
				local had, redraw = controls.mapRelease(cm, evt.x, evt.y, evt.type == Type.PressedOutside, evt.button,
					buildMod)
				if redraw then cp.refresh() end
				-- (the right button's is always the map's: one left to the
				-- game closed the window)
				return had or (evt.type == Type.Released and evt.button == 2)
			end
			if Type.Clicked ~= nil and evt.type == Type.Clicked and evt.button == 2 then return true end
			if evt.type == Type.Moved and cm.press then
				return controls.mapMove(cm, evt.x, evt.y)
			end
			if evt.handled then
				-- a stop's mark took the press: a press of the map whose
				-- Released never came (let go off the window) ends here
				if evt.type == Type.Pressed then controls.mapPressHandled(cm, evt.button) end
				return false
			end
			if evt.type == Type.Pressed then
				-- the Chart where it is now: the window may have moved since
				-- the map was last measured (controls.mapPress)
				local okC, chart, chartWhy = pcall(bridge.chartNow, cm)
				if not okC then chart, chartWhy = nil, tostring(chart) end
				local took, redraw = controls.mapPress(cm, evt.button, evt.x, evt.y, chart, chartWhy)
				if redraw then cp.refresh() end
				return took
			end
			return false
		end, false))

		local ok, out = guard.call("render BhpMap", function()
			local watch = stopwatch()
			-- the map's size (resize.lua): the base classes as the window
			-- opens; past them a StyleSheet of the size laid out on the
			-- layout and on each Chart, made per widget as the range discs'
			-- are. The legend's second line under the map takes its height
			-- off the map (extra: 0 or section.LEGEND_ROW2), so the window
			-- keeps its height (spec 3.3, 11.28 14 (c));
			-- the "2" classes are the base's and the free's that much lower
			local extra = parts == "all" and legendPlan(m).extra or 0
			if type(m.resize) == "table" then m.resize.legendExtra = extra end
			-- the legend's line came or went: the Chart measured at the
			-- other height is measured again (as resize.applyTo does), not
			-- drawn to
			if m.legendExtraDrawn ~= nil and m.legendExtraDrawn ~= extra then m.mapRects = nil end
			m.legendExtraDrawn = extra
			local twoCls = extra > 0 and "2" or ""
			local sizeCls, sizeOf = "bhp-map-base" .. twoCls, function() return nil end
			local askedW, askedH = geometry.BASE_WIDTH, geometry.BASE_HEIGHT - extra
			if resizeMod.enlarged(m.resize) then
				local L = m.resize.layout
				askedW, askedH = L.mapW, L.mapH - extra
				local info = {}
				m.mapSizeDrawn = info
				sizeCls = "bhp-map-free" .. twoCls
				sizeOf = function() return sizeSheet(L.mapW, L.mapH - extra, info) end
			else
				m.mapSizeDrawn = nil
			end
			-- drawn at the size the Chart came out at, not the one asked
			-- (BHP-48: it stretches with the window; the size asked
			-- until it was measured with a UI scale, resize.mapSize). A new
			-- height keeps the metres per pixel about the same middle, so a
			-- larger map shows more round it (the legend's line likewise)
			local mapW, mapH, mapFrom = resizeMod.mapSize(m, askedW, askedH)
			local prevPx = m.mapPx
			geometry.setSize(mapW, mapH)
			if type(prevPx) == "table" and prevPx.h ~= geometry.HEIGHT then
				m.view = geometry.resizeView(m.view, prevPx.h, geometry.HEIGHT)
			end
			m.mapPx = { w = geometry.WIDTH, h = geometry.HEIGHT, from = mapFrom, askedW = askedW, askedH = askedH }
			local v = m.view
			local hub = model.hub(m)
			-- (no stop's own range and name while one is placed by hand: its
			-- ghost shows those)
			local hovered = m.hover and not model.handMode(m) and planMod.stop(m.state, m.hover) or nil
			-- the current group's numbers (spec 11.45), once a draw: the
			-- lines' key, the rectangles and the badges take these
			local numbers = model.stopNumbers(m)
			local series = {}
			local nBuildings, cellInfo, kind = 0, nil, nil
			local roadInfo = nil
			local x0, y0 = 0, 0
			-- how the Chart is fitted to its box (BHP-31): its gaps made up for
			-- by its axis range, at the UI scale measured after the last draw
			-- (CHART_SCALE until then; the step draws again if a measure
			-- differs). Kept for the e2e's maprect and the step.
			local fit = geometry.chartFit(measuredChart(m))
			m.mapFit = fit
			local box = geometry.chartBox(fit)
			-- the blink layers' series (one list per layer) and what was cut;
			-- the stops' rectangles' (rect: their Chart below)
			local flowSeries, flow = nil, nil
			local rectSeries = { rect = {} }
			if withLines then
				local mode = m.panMode or PAN_MODE
				local c = lines:get()
				if linesFit(c, m, v, mode, numbers) then
					kind = "pan"
				else
					kind = "full"
					local key = linesKey(m, mode, numbers)
					c = workOutLines(m, v, mode, numbers)
					c.key = key
					lines:set(c)
					m.mapFull = (m.mapFull or 0) + 1
				end
				cellInfo = c.cellInfo
				roadInfo = c.roads
				flow = c.flow
				flowSeries = { rect = rectSeries.rect }
				if flow then
					for i = 1, flow.n do flowSeries[i] = {} end
				end
				nBuildings, x0, y0 = drawLines(c, v, mode, series, flowSeries, box)
			end
			-- the calibration's crosses (controls.calib, the e2e's calib),
			-- on top of every line; none while it is off
			local calibOn = controls.calib()
			local nCalib = 0
			if withLines and calibOn then
				for _, pt in ipairs(geometry.calibPoints()) do
					for _, a in ipairs(pt.arm) do
						series[#series + 1] = builtin.Series{ label = "", type = "LINE", color = vec4(CALIB_CROSS, 1),
							lineWidth = geometry.CALIB_LINE, gradientFill = false,
							xValues = { a.xs[1] + x0, a.xs[2] + x0 }, yValues = { a.ys[1] + y0, a.ys[2] + y0 } }
						nCalib = nCalib + 1
					end
				end
			end
			-- what the e2e's series command reads (e2e_dump.lua): the lines
			-- worked out (their descs), the view they were drawn for, the
			-- hovered stop's range on top. References only.
			-- (not c itself: its key holds m, and m must hold no cycle)
			local cl = withLines and lines:get() or nil
			m.mapLines = cl and { descs = cl.descs, box = cl.box } or nil
			m.mapView = v
			m.mapHover = withLines and hovered and hovered.id or nil
			m.mapMarkers = nil
			m.mapWaypoints = nil
			-- the axis range (geometry.chartAxes: 0..1 narrowed by the gaps, so the data 0..1 spans the whole box)
			local xMin, xMax, yMin, yMax = geometry.chartAxes(x0, y0, fit)
			-- keeps the axes at their range (Gegenlinien Reverse Lines adds
			-- the same at 0..1)
			series[#series + 1] = builtin.Series{ label = "", type = "LINE", color = api.type.Vec4f.new(0, 0, 0, 0),
				lineWidth = 1, gradientFill = false, xValues = { xMin, xMax }, yValues = { yMin, yMax } }
			-- what was drawn, for the e2e state (e2e_bridge.snapshot): the
			-- dots, the series (without the axes' one), the cells of the view
			-- and its margin (inView: buildings there, covered: in a dot), and
			-- whether this draw worked the lines out or only moved them
			m.mapDraws = (m.mapDraws or 0) + 1
			m.mapStats = { buildings = nBuildings, series = #series - 1 - nCalib, cellPx = cellInfo and cellInfo.cellPx,
				inView = cellInfo and cellInfo.inView, covered = cellInfo and cellInfo.covered,
				roads = roadInfo,
				kind = kind, mode = withLines and (m.panMode or PAN_MODE) or nil, full = m.mapFull or 0,
				draws = m.mapDraws, ranges = 0, rangesOn = m.showRanges == true }
			-- what the calibration drew (calibstate): the crosses' series
			-- (not in series above) and the marks
			m.mapCalib = calibOn and { series = nCalib, marks = 0 } or nil
			-- The Chart draws its first series on top [計測: e7_map.png, a
			-- street over the route added after it, so a route of width 2
			-- under a street of width 3 showed only off the street; bhp6b.png,
			-- a building dot over a route]. The list above runs from the
			-- bottom up: it goes to the Chart the other way round (BHP-8).
			local n = #series
			for i = 1, math.floor(n / 2) do series[i], series[n + 1 - i] = series[n + 1 - i], series[i] end

			-- the e2e's fill chart = false (BHP-33): no Chart on the layout,
			-- to see whether the discs' siblings squeeze them
			local fill = controls.fill()
			local withChart = fill.chart ~= false
			-- what each layer holds on this draw (MAP_LAYERS)
			local layers = {}
			for _, name in ipairs(MAP_LAYERS) do layers[name] = {} end
			local mapChart = nil
			if withChart then
				-- keyed as the layers are, so that it stays the one widget
				-- of the map's first draw
				mapChart = builtin.FloatingLayoutChild{ localKey = "bhp-chart", h = -1, v = -1,
					item = withRef(chartRef, builtin.Chart, {
					meta = { class = "bhp-map-chart, " .. sizeCls, mouseTransparent = true, styleSheet = sizeOf() }, series = series,
					xAxisMin = xMin, xAxisMax = xMax, yAxisMin = yMin, yAxisMax = yMax,
					xAxisMarkers = { xMin, xMax }, yAxisMarkers = { yMin, yMax },
					xAxisLabelFormatter = function() return "" end, yAxisLabelFormatter = function() return "" end }) }
			end
			if not withChart then m.mapStats.chart = false end
			-- the blink layers on top of the map's Chart, the same size and
			-- axes, each with its set's class (bhp.css.lua: its alpha up and
			-- down). Every layer is there, also one with no piece in view: the
			-- layers mount together, so their animations start together and
			-- keep their offsets [推測: an animation starts when its widget
			-- comes]. The localKey names the class, so new settings make new
			-- widgets (their animations start again, together), and the same
			-- settings keep them over a redraw or a drag [推測: whether the
			-- engine keeps a keyed widget's animation running]
			m.mapFlow = nil
			if flow and withChart then
				local counts = {}
				for i = 1, flow.n do
					local list = flowSeries[i]
					counts[i] = #list
					local n = #list
					for j = 1, math.floor(n / 2) do list[j], list[n + 1 - j] = list[n + 1 - j], list[j] end
					list[#list + 1] = builtin.Series{ label = "", type = "LINE", color = api.type.Vec4f.new(0, 0, 0, 0),
						lineWidth = 1, gradientFill = false, xValues = { xMin, xMax }, yValues = { yMin, yMax } }
					layers.flow[#layers.flow + 1] = builtin.FloatingLayoutChild{ localKey = "bhp-flow-" .. i .. "-" .. flow.classes[i],
						h = -1, v = -1, item = builtin.Chart{
						meta = { class = "bhp-map-chart, " .. sizeCls .. ", " .. flow.classes[i], mouseTransparent = true,
							styleSheet = sizeOf() }, series = list,
						xAxisMin = xMin, xAxisMax = xMax, yAxisMin = yMin, yAxisMax = yMax,
						xAxisMarkers = { xMin, xMax }, yAxisMarkers = { yMin, yMax },
						xAxisLabelFormatter = function() return "" end, yAxisLabelFormatter = function() return "" end } }
				end
				-- what the e2e's flowstate reads of this draw
				m.mapFlow = { group = flow.group, n = flow.n, classes = flow.classes, pieces = flow.pieces,
					strokes = flow.strokes, lengthPx = flow.lengthPx, width = flow.width, drawn = counts }
				-- the layers' series beside the map's own (m.mapStats.series)
				local total = 0
				for _, k in ipairs(counts) do total = total + k end
				m.mapStats.flowSeries = total
			end
			-- the stops' ranges (spec 11.5, present.FILL): a see-through disc
			-- per catchment area that reaches the map, no circle line
			-- (coverage.discs: a stop's areas of one radius within 30 m, its
			-- two platforms, are one disc at their mean). Its ground BHP's
			-- white disc, its disc as wide as the area (the frame
			-- present.fillFrame, a little wider), its middle the area's,
			-- see-through by an alpha class. The stops tab with the ranges
			-- toggle on: every stop not excluded (at most MAX_RANGES discs),
			-- at fill.alpha. The stop under the mouse: on either tab and with the
			-- toggle off too, darker (FILL.HOVER_ALPHA), in place of its own
			-- and after the others (on top of them). Sized by the nearest size
			-- class (mode "class") or a StyleSheet of its own (mode "style").
			-- Under the map's Chart or over it and the blink layers (the
			-- layers under, over); the stops' marks are on top either way.
			-- Mouse-transparent, so a drag and the stops' clicks go on as
			-- before. Placed on each draw (a drag moves them);
			-- off places none. What was placed, for the e2e's fillstate
			m.mapFill = nil
			if withLines and fill.mode ~= "off" then
				local byClass = fill.mode == "class"
				-- a disc's size for a radius r (metres), worked out once per
				-- radius on this draw
				local sizes = {}
				local function sizeFor(r)
					local z = sizes[r]
					if z then return z end
					local d = 2 * r / geometry.scale(v)
					-- the component's frame: the picture's disc is a little
					-- smaller than the picture, so the frame is a little
					-- wider than the range for the disc's edge to meet it
					local frame = present.fillFrame(d)
					local sizeClass, clamped = present.fillClassSize(frame, fill.force)
					local drawnD = byClass and sizeClass or math.max(1, math.floor(frame + 0.5))
					-- a frame as wide or high as the map has no free room to
					-- be placed by (geometry.fillBox): a pixel wider
					if not byClass and (drawnD == geometry.WIDTH or drawnD == geometry.HEIGHT) then drawnD = drawnD + 1 end
					z = { d = d, frame = frame, size = drawnD,
						sizeClass = byClass and present.fillSizeClass(sizeClass) or nil }
					if byClass then z.clamped = clamped end
					sizes[r] = z
					return z
				end
				-- d, frame, size, sizeClass, clamped: those of a street stop's
				-- range (coverage.RADIUS), as before the areas; each item has
				-- its own
				local z0 = sizeFor(coverage.RADIUS)
				local info = { mode = fill.mode, alpha = fill.alpha, order = fill.order, overflow = fill.overflow,
					hoverAlpha = present.FILL.HOVER_ALPHA, d = z0.d, frame = z0.frame, size = z0.size,
					sizeClass = z0.sizeClass, items = {} }
				-- the e2e's BHP-33 switches, only while on
				if fill.force then info.force = true end
				if fill.chart == false then info.chart = false end
				if fill.image == false then info.image = false end
				if fill.only then info.only = fill.only end
				if fill.measure then info.measure = true end
				-- the class drawn is smaller or larger than the range (that
				-- of any disc placed, below)
				if byClass then info.clamped = z0.clamped end
				-- no disc at all while the widest range's (a bus station's
				-- 175 m) frame is past the widest measured to draw right:
				-- wider ones came out as ellipses off their marks
				-- (BHP-33, cause not known yet). One test for every disc, so
				-- they all go and come back at the same zoom. The zoom stops
				-- at this size (controls.maxZoom), so in play only a town too
				-- small for it at MIN_ZOOM gets here; kept as the safe side.
				-- The game's own zone circle and the range label are not
				-- discs: they stay
				local zw = sizeFor(present.FILL.RADIUS)
				info.widestFrame, info.maxSize = zw.frame, present.FILL.MAX_SIZE
				-- fill force (the e2e, BHP-33): placed past it, to be measured
				local hidden = not fill.force and zw.frame > present.FILL.MAX_SIZE + 1e-6
				if hidden then
					info.hidden = true
					-- nothing placed, so nothing clamped
					if byClass then info.clamped = false end
				end
				local overflowMode = nil
				if fill.overflow ~= "none" then
					local okO, om = pcall(function()
						local t = builtin.type.FloatingLayoutOverflowMode
						return fill.overflow == "overflow" and t.Overflow or t.KeepInside
					end)
					if okO and om ~= nil then overflowMode = om else info.overflowMissing = true end
				end
				-- a StyleSheet per disc, as base makes one per widget
				-- (styleutil.makeStyle); which of its fields the engine took
				local function sheet(drawnD)
					local okN, st = pcall(function() return api.gui.StyleSheet.new() end)
					if not okN or st == nil then
						info.styleError = "StyleSheet.new: " .. tostring(st)
						return nil
					end
					local took = {}
					for _, k in ipairs({ "size", "minSize", "maxSize" }) do
						local okF, why = pcall(function() st[k] = api.type.Vec2f.new(drawnD, drawnD) end)
						took[k] = okF
						if not okF then info.styleError = k .. ": " .. tostring(why) end
					end
					info.styleFields = info.styleFields or took
					return st
				end
				local fills, nToggle = {}, 0
				-- the discs of stop s at alpha a, those that reach the map
				-- and fit in room (MAX_RANGES counts discs); how many were
				-- placed
				-- a stop's discs (coverage.discs); one without areas of its
				-- own (a stop to place) has one at its mark, as before
				local function discsOf(s)
					if coverage.hasAreas(s) then return coverage.discs(s) end
					local x, y = geometry.markAt(s)
					if not x then return {} end
					return { { x = x, y = y, r = coverage.RADIUS, n = 1 } }
				end
				-- fill image = false (the e2e, BHP-33): the colour alone, the
				-- box as bhp-fill's (bhp-fill-noimg) without the picture
				local baseClass = fill.image == false and "bhp-fill-noimg, " or "bhp-fill, "
				local nRefs = 0
				local function discs(s, a, room, isHover)
					local n = 0
					-- fill only (the e2e, BHP-33): that stop's first disc alone
					if fill.only and (s.id ~= fill.only or #fills >= 1) then return 0 end
					for k, c in ipairs(discsOf(s)) do
						if n >= room or (fill.only and k > 1) then break end
						local z = sizeFor(c.r)
						local b = geometry.fillBox(v, c.x, c.y, z.size)
						if b and b.visible then
							local cls = baseClass .. present.fillAlphaClass(a)
							if byClass then cls = cls .. ", " .. z.sizeClass end
							local meta = { class = cls }
							if not byClass then meta.styleSheet = sheet(z.size) end
							-- fill measure (the e2e): a node ref for the first
							-- FILL_REFS discs, its index kept in the item
							local ref = fill.measure and nRefs < #fillRefs and fillRefs[nRefs + 1] or nil
							if ref then nRefs = nRefs + 1 end
							fills[#fills + 1] = builtin.FloatingLayoutChild{ localKey = "fill-" .. tostring(s.id) .. "-" .. k,
								h = b.h, v = b.v, overflowMode = overflowMode,
								item = withRef(ref, builtin.Component, { meta = meta, mouseTransparent = true,
									layout = builtin.BoxLayout{ orientation = H, children = {} } }) }
							-- r: the area's radius (m); areas: how many of the
							-- stop's areas this disc stands for
							info.items[#info.items + 1] = { stop = s.id, px = b.px, py = b.py, d = z.d, size = z.size,
								r = c.r, areas = c.n, class = cls, h = b.h, v = b.v, clipped = b.clipped, alpha = a,
								-- the colour its alpha class paints (bhp.css.lua,
								-- present.FILL.RGB; spec 11.26 item 1)
								rgb = { present.FILL.RGB[1], present.FILL.RGB[2], present.FILL.RGB[3] },
								hover = isHover or nil, clamped = z.clamped, ref = ref and nRefs or nil }
							if z.clamped then info.clamped = true end
							n = n + 1
						end
					end
					return n
				end
				local hoverId = hovered and hovered.id
				local toggleOn = m.tab == "stops" and m.showRanges
				-- the hovered stop's discs, drawn below, take their places
				-- among the MAX_RANGES
				local room = MAX_RANGES - (hovered and math.min(#discsOf(hovered), MAX_RANGES) or 0)
				if toggleOn and not hidden then
					for _, s in ipairs(m.state.stops) do
						if nToggle >= room then break end
						-- the hovered one is drawn below, darker, on top of
						-- the others, not twice
						if not s.excluded and s.id ~= hoverId then
							nToggle = nToggle + discs(s, fill.alpha, room - nToggle)
						end
					end
				end
				-- counted among the toggle's when it is one of them
				if hovered and not hidden then
					local k = discs(hovered, present.FILL.HOVER_ALPHA, MAX_RANGES, true)
					if toggleOn and not hovered.excluded then nToggle = nToggle + k end
				end
				layers[fill.order == "under" and "under" or "over"] = fills
				info.n = #fills
				-- the refs given on this draw are the map's for this model
				nodes.fillM = fill.measure and m or nil
				m.mapFill = info
				m.mapStats.fills = #fills
				m.mapStats.ranges = nToggle
			end
			-- the stops' rectangles (spec 11.7, workOutLines): a Chart of
			-- the map's size and axes over the routes, the blink layers and
			-- the discs, under the marks (the hub's tag on top); one Chart,
			-- the stops to place on it too (spec 11.8: no second Chart to
			-- blink them). Only while there is one to draw: a Chart with
			-- nothing on it costs its node all the same. rectCharts: the
			-- Charts placed, for the e2e's map state
			m.mapStats.rectSeries = 0
			m.mapStats.rectCharts = 0
			if withLines and withChart then
				for _, layer in ipairs({ { "rect", "bhp-map-chart, " .. sizeCls .. ", bhp-rects" } }) do
					local list = rectSeries[layer[1]]
					local n = #list
					if n > 0 then
						-- the Chart draws its first series on top (BHP-8)
						for j = 1, math.floor(n / 2) do list[j], list[n + 1 - j] = list[n + 1 - j], list[j] end
						m.mapStats.rectSeries = m.mapStats.rectSeries + n
						m.mapStats.rectCharts = m.mapStats.rectCharts + 1
						list[#list + 1] = builtin.Series{ label = "", type = "LINE", color = api.type.Vec4f.new(0, 0, 0, 0),
							lineWidth = 1, gradientFill = false, xValues = { xMin, xMax }, yValues = { yMin, yMax } }
						layers.rects[#layers.rects + 1] = builtin.FloatingLayoutChild{ localKey = "bhp-" .. layer[1], h = -1, v = -1,
							item = builtin.Chart{ meta = { class = layer[2], mouseTransparent = true, styleSheet = sizeOf() },
								series = list,
								xAxisMin = xMin, xAxisMax = xMax, yAxisMin = yMin, yAxisMax = yMax,
								xAxisMarkers = { xMin, xMax }, yAxisMarkers = { yMin, yMax },
								xAxisLabelFormatter = function() return "" end,
								yAxisLabelFormatter = function() return "" end } }
					end
				end
			end
			-- The map: its layers (MAP_LAYERS), each as large as the map and
			-- mouse-transparent, so that a press, a drag, the wheel or a
			-- hover where it holds nothing goes on to the map, and the marks
			-- in it still take theirs. Each half of that has its example
			-- [ソース]: buttons pressed inside a mouse-transparent Component
			-- are base's (game_bar.tl's "statistics", no layer as large as
			-- what is under it; GameUIRoot, over the whole 3D view, is made
			-- so by its recipe's react.setMouseTransparent(true), game.tl
			-- 130); a layer as large as a window's map is "Better Minimap"'s
			-- (mod.io 6433435), whose markers are no buttons (its map works
			-- out from the mouse's place what is hit). The two together, on
			-- this map, are not seen in the game yet (docs/e2e.md).
			-- room: a part as large as the map in each layer. A layout with
			-- none put its children at the left edge whatever their h and v
			-- [計測]. The layer's gravity -1
			-- (bhp.css.lua) is as base has it for its own markers
			-- (finances.css.lua [ソース]); that base has it there against
			-- this is a guess [推測: the file gives no reason]
			local function finish()
				local children, counts = {}, {}
				for i, name in ipairs(MAP_LAYERS) do
					counts[i] = { name = name, n = #layers[name] }
					local kids = { builtin.FloatingLayoutChild{ localKey = "room", h = -1, v = -1, item = builtin.Component{
						meta = { class = "bhp-map-room" .. twoCls }, mouseTransparent = true,
						layout = builtin.BoxLayout{ orientation = H, children = {} } } } }
					for _, c in ipairs(layers[name]) do kids[#kids + 1] = c end
					children[#children + 1] = builtin.FloatingLayoutChild{ localKey = "layer-" .. name, h = -1, v = -1,
						item = builtin.Component{ meta = { class = "bhp-map-layer" }, mouseTransparent = true,
							layout = builtin.FloatingLayout{ meta = { class = "bhp-map-layer-in" }, children = kids } } }
					if name == "under" and mapChart then children[#children + 1] = mapChart end
				end
				-- how many each holds, bottom up, for the e2e's state
				m.mapStats.layers = counts
				local layout = withRef(layoutRef, builtin.FloatingLayout, { meta = { class = "bhp-map, " .. sizeCls,
					styleSheet = sizeOf() }, children = children })
				-- the time of this body in Lua (the engine's own drawing is not in it)
				m.mapStats.ms = watch()
				return layout
			end
			if not withMarkers then
				-- no marks, no badges (the e2e's parts: map)
				m.mapNumbers = nil
				return finish()
			end
			-- the marks placed, for the e2e's series command: { key, x, y
			-- (where it is drawn), size, shown (inside the view), class (a
			-- stop's), and for the hub and its candidates calcX, calcY (the
			-- place the window works with, geometry.markAt), station ("rail"
			-- or "bus") and choosable, layer (MAP_LAYERS) }, bottom up.
			local marks = {}
			m.mapMarkers = marks
			-- make: a function that makes the mark's node, called only when
			-- the mark is in view: a node made for a mark off the map and
			-- not placed was a "Preserved props ... not attached to the
			-- tree" WARNING every frame (BHP-67; zoomed in, most
			-- stops and stations are off the map)
			-- layer: the one of MAP_LAYERS it goes in
			-- childKey: the node's own key where it is not the mark's
			local function place(layer, key, x, y, size, make, height, cls, childKey)
				local pos = geometry.marker(v, x, y, size, height)
				if pos then
					local into = layers[layer]
					into[#into + 1] = builtin.FloatingLayoutChild{ localKey = childKey or key, h = pos.h, v = pos.v, item = make() }
				end
				-- height: a mark not square (the hub's tag), for a press on
				-- it not to be a click on a line under it (controls.pickAt)
				local mk = { key = key, x = x, y = y, size = size, height = height, shown = pos ~= nil, class = cls,
					layer = layer }
				marks[#marks + 1] = mk
				return pos, mk
			end
			local hubX, hubY = geometry.markAt(hub)

			-- the waypoints of the current group's game lines (the
			-- waypoints in the stop list, to be deleted there,
			-- and marks on the map; model.waypointMarks): each on
			-- the stop list's waypoint badge (base's line editor's
			-- waypoint: NeutralMedium half clear, line_vehicle_mgmt
			-- manager_hud_util.tl 67-72), as big as a stop's round mark
			-- (section.WP_MARK, smaller than a stop's number badge); fainter
			-- when the next build takes it off (section.WP_GONE_ALPHA, as the
			-- list's). The number its list row has (spec 11.30), the list
			-- open or not, as the stops' badges (spec 11.45: they count on
			-- together); none for a waypoint of no row or one that goes. Lit
			-- while its list row has the mouse (hot: controls.wpRowHover).
			-- In a layer under the stops' badges and marks: where they
			-- meet, the stop takes the mouse. A live one's badge (on the
			-- game's line now, no planned one: any group's, faded ones too,
			-- spec 11.48) is drawn in a mark as a numbered stop's
			-- (BhpStopMarker, BHP-91), which takes the right button: its menu
			-- (controls.openWpMenu); a left click there closes an open menu,
			-- as a press on the map does. A planned one has no menu, so its
			-- badge alone: a press there is the map's (the tooltip on its
			-- number). Only the current group's (model.waypointMarkGroups). The route lines
			-- stay as worked out without them (model.searchLine): a mark may
			-- lie off its line. What was placed, for the e2e's state
			-- (m.mapWaypoints)
			local wpDrawn = {}
			m.mapWaypoints = wpDrawn
			local WPB = section.WP_MARK
			local noop = function() end
			local function closeOnClick() if controls.closeMenu(m) then p.refresh() end end
			-- A planned mark (a BHP group's not built or changed, spec 3.6
			-- 11.36: the next build puts it in) has no menu, so no such mark
			-- and no "右クリック: メニュー" line (spec 11.48: the menu on the
			-- live ones only)
			for _, g in ipairs(model.waypointMarkGroups(m)) do
				for i, mk in ipairs(model.waypointMarks(m, g)) do
					local name = tostring(model.waypointStopName(m, g, mk) or "")
					local menu = mk.live == true
					local tip = T("BHP_TIP_WPMARK", { stop = name })
					if mk.gone then tip = tip .. "\n" .. T("BHP_TIP_WAYPOINTS_GONE") end
					if menu then tip = tip .. "\n" .. T("BHP_ACT_MENU") end
					local num = mk.n
					local pos = geometry.marker(v, mk.x, mk.y, WPB)
					local look, why
					if pos then
						local gid = g.id
						local sel = { line = mk.line, visit = mk.visit, q = mk.q, wp = mk.wp }
						local function badge(dry, inMark)
							return numberBadge(num and tostring(num) or "", nil, nil, not inMark and tip or nil,
								mk.gone == true, true, mk.hot == true, dry, inMark)
						end
						local item
						item, look, why = badge(menu)
						if menu then
							-- (its id the waypoint's key and its line, visit and
							-- place: two marks of one key, an out-and-back's way
							-- back, are two marks; spec 11.48)
							item = StopMarker{ id = tostring(mk.wp) .. "@" .. tostring(mk.line) .. ":" .. tostring(mk.visit) .. ":"
								.. tostring(mk.q), class = "bhp-stop-target, bhp-stop-t" .. WPB, tooltip = tip,
								badge = function(inMark) return (badge(false, inMark)) end,
								onClick = closeOnClick, onDouble = noop, onHover = noop,
								onMenu = function() if controls.openWpMenu(m, gid, sel) then p.refresh() end end }
						end
						layers.waypoints[#layers.waypoints + 1] = builtin.FloatingLayoutChild{ localKey = (menu and "wt" or "w") .. g.id .. "-" .. i,
							h = pos.h, v = pos.v, item = item }
					end
					wpDrawn[#wpDrawn + 1] = { group = g.id, stop = mk.stop, index = mk.index, wp = mk.wp, line = mk.line,
						visit = mk.visit, q = mk.q, n = num, x = mk.x, y = mk.y, gone = mk.gone == true,
						live = mk.live == true, hot = mk.hot == true, shown = pos ~= nil, sizePx = WPB, tooltip = tip,
						planned = mk.planned == true, menu = menu,
						name = name, look = look, why = why }
				end
			end

			-- a stop's mark's tooltip: its name, its range's people, on the
			-- stops tab the lines that stop there under it (to
			-- tell the trucks' stops from the buses'); an excluded stop a
			-- game line still stops at says so (lineIn: read so at open,
			-- the line keeps it after a build too);
			-- last what the mouse does there (spec 11.26 5a)
			local function markTip(s, old)
				local onS = m.tab == "stops"
				if onS and (old or s.erase) then return present.stopTip(s.name, nil, nil, nil, T("BHP_ACT_MENU")) end
				-- (in no group as the mark's grey has it, model.stopGroup)
				local g = model.stopGroup(m, s)
				local markKind = (model.canHold(m, s) and "movable") or (s.excluded and "excluded") or ((not onS and not g) and "loose") or "stop"
				local actKey = present.actionsKey(m.tab, markKind)
				-- (the stops tab: no range's people, the label the mouse
				-- shows over the mark has them,
				-- so they are not said twice; what its two numbers are instead, spec
				-- 11.41 3, not on the ×)
				local reachKey = present.reachKey(m.tab, s.excluded and "excluded" or "stop")
				-- (the lines tab: the stops tab's two numbers, the same
				-- values and "–" while the map was not read, as its label
				-- shows them; spec 11.41)
				local reach = nil
				if reachKey == "BHP_STOP_TIP_TWO" then
					reach = T(reachKey, { town = present.thousands(s.cap or 0),
						industry = s.visit ~= nil and present.thousands(s.visit) or section.NO_VALUE })
				elseif reachKey then reach = T(reachKey) end
				return present.stopTip(s.name, reach,
					onS and model.stopLines(m, s) or nil,
					(onS and s.excluded and s.lineIn) and T("BHP_EXCL_LINE_STOPS") or nil,
					actKey and T(actKey) or nil)
			end
			-- hub candidates: squares; the hub: the yellow "HUB" tag. A stop
			-- as the hub is its yellow "H" stop below, with no "HUB" tag on
			-- top: the tag over that stop hid "UB" (BHP-5, the mock draws
			-- one or the other). The text fills its tag and is centred in it
			-- (bhp.css.lua), so a narrow left-aligned text cannot be cut or
			-- hidden. Its name is not on the map at all times any more: only
			-- in the hovered stop's label with its range (spec 11.26 2:
			-- no name shown all the time, only with the range under the mouse),
			-- and in its tooltip. A train station is shown but is no hub to choose:
			-- a small grey station icon with no border or
			-- ground, as a display is drawn (a border or
			-- a ground makes it look like a button), in the station's
			-- middle (geometry.markAt). Its tooltip names the station (spec
			-- 11.6), so it takes the mouse as the hub tag does: a plain Component
			-- with a tooltip and no button. BhpMap's onMouseEvent takes the wheel
			-- either way and starts a drag (the right button) or a line click (the
			-- left) on a press not handled; that a tooltip alone leaves a press
			-- unhandled is not measured [推測], so a drag from the mark is a
			-- manual in-game check (docs/e2e.md), and a left click there
			-- chooses no line (controls.pickAt leaves the mark's box out,
			-- spec 11.9). The terminals had a
			-- square here that made them the hub; they are stops now (all
			-- alike but the hub),
			-- drawn with the stops below and made the hub from their menu.
			-- The train stations' layer is under the stops', so a stop over
			-- one stays on top and clickable. On both tabs alike (spec 11.29 4:
			-- the stops tab too): the stops tab took no click on
			-- them either (controls.pickAt chooses nothing there).
			local function candMark(mk, c)
				mk.calcX, mk.calcY = c.x, c.y
				mk.station, mk.choosable = c.kind, controls.hubChoosable(c)
			end
			-- The icon inside carries the mark's tooltip too: no station name
			-- showed over the mark though the mark had it [計測
			-- series]. As the number badge's TextView (numberBadge),
			-- the part inside takes the mouse; which one the
			-- game gives it is not measured [推測], with the same text on both
			-- either shows it.
			-- One on no road (c.apart, spec 11.81) has its icon yellow and
			-- says so under its name. The mark's own class is one for all, as
			-- controls.pressMarks goes by it.
			local function stationMark(key, c, iconName, kindKey)
				local cx, cy = geometry.markAt(c)
				local tip = present.stopTip(present.stationName(c.name, T(kindKey)), nil, nil,
					c.apart and T("BHP_NOT_ON_ROAD") or nil)
				local path = section.icon(iconName)
				local _, mk = place("rail", key, cx, cy, RAIL_MARK, function()
					return builtin.Component{
					meta = { class = "bhp-hubcand-rail", tooltip = tip },
					layout = builtin.BoxLayout{ orientation = H, children = { path and builtin.ImageView{
						meta = { class = c.apart and "bhp-hubcand-apart-icon" or "bhp-hubcand-rail-icon", tooltip = tip },
						path = path, scaling = AUTOFIT } or nil } } }
					end, nil, "bhp-hubcand-rail")
				candMark(mk, c)
				mk.tooltip, mk.apart = tip, c.apart
				-- the icon's own tooltip, for the e2e (none: no icon drawn)
				if path then mk.iconTooltip = tip end
				return mk
			end
			for _, c in ipairs(m.snap.hubs or {}) do
				if c.id ~= hub.candId and not controls.hubChoosable(c) then
					stationMark("h" .. c.id, c, "stations", "BHP_KIND_RAIL")
				end
			end
			-- the passenger harbours and airports, the same marks (spec
			-- 11.81): never a hub, so none to choose
			for _, c in ipairs(m.snap.ports or {}) do
				local harbour = c.kind == "harbour"
				stationMark("p" .. c.id, c, harbour and "harbour" or "airport",
					harbour and "BHP_KIND_HARBOUR" or "BHP_KIND_AIRPORT").choosable = false
			end
			-- the stops tab: the hub's marks take its stop's clicks, which do
			-- nothing there but lastPick (spec 11.42)
			local hubStop = planMod.hubStopId(m.state)
			local onStops = m.tab == "stops"
			local function onStopClick(id)
				if controls.clickStop(m, id, buildMod) then p.refresh() end
			end
			local function onStopDouble(id)
				if controls.doubleClickStop(m, id) then p.refresh() end
			end
			-- the mouse over a stop's mark, or the hub's (spec 3.3, 11.26 2
			-- and, for the hub, after an e2e: the
			-- hub's marks show its range and its name as every stop's do)
			-- node: the mark's own key. A click on another group's stop makes
			-- it a number, another node under the mouse (stopMark): the old
			-- one's leaving may come after the new one's entering, and is
			-- not the mouse leaving the stop (BHP-91). nil: the hub's
			local function hoverStop(id, on, node)
				-- a stop passing under the mouse while the map is
				-- dragged: no range, as a redraw for it would work
				-- every line out again on that frame
				if m.dragging then return end
				-- (nor while a stop is placed by hand: its ghost follows
				-- the mouse over the marks without the map drawn again)
				if on and model.handMode(m) then return end
				-- a mouse callback (main thread): the zone is game GUI
				if on then
					m.hover = id
					m.hoverNode = node
					m.hoverHub = nil
					-- another stop hovered: what a row's locate
					-- button kept is no longer kept (spec 11.24)
					m.hoverKept, m.hoverRow = nil, nil
					-- (no row's hover left to follow or to clear)
					m.rowIn, m.rowLeaving = nil, nil
					hoverZone.show(m, id)
				elseif m.hover == id and m.hoverNode == node then
					m.hover = nil
					hoverZone.clear()
				end
				p.refresh()
			end
			-- the hub's tag or H: its stop's range and its name as a stop's;
			-- a hub with no stop of its own (the town's middle) has no range:
			-- its name only (m.hoverHub)
			local function hoverHub(on)
				if hubStop then return hoverStop(hubStop, on) end
				if m.dragging then return end
				-- (as hoverStop: no redraw of the map while a stop is
				-- placed by hand)
				if on and model.handMode(m) then return end
				local was = m.hoverHub == true
				if on then
					-- a stop's range left by a row or a locate press
					-- goes with its ground circle
					if m.hover ~= nil then hoverZone.clear() end
					m.hover, m.hoverHub = nil, true
					m.hoverKept, m.hoverRow = nil, nil
					m.rowIn, m.rowLeaving = nil, nil
				else
					m.hoverHub = nil
				end
				if was ~= (on == true) then p.refresh() end
			end
			local function onHubOver(on) hoverHub(on == true) end
			local function onHubMenu(id) if controls.openMenu(m, id) then p.refresh() end end
			-- the lines tab: whether the hub's menu has an entry (a hub with
			-- a stop of its own and a current group, spec 11.95)
			local hubMenu = not onStops and hubStop ~= nil and #controls.menuItems(m, hubStop) > 0
			local function hubMark(make)
				if hubMenu then return InfoMark{ id = hubStop, make = make, onMenu = onHubMenu } end
				if not (onStops and hubStop) then return make() end
				-- (a stop as the hub has a menu: why it is not deleted; a
				-- station building has nothing there)
				local menu = planMod.eraseRefused(m.state, hubStop) ~= "building"
				return InfoMark{ id = hubStop, make = make, onClick = onStopClick, onDouble = onStopDouble,
					onMenu = menu and onHubMenu or nil }
			end
			-- the hub's marks' tooltip: its name; on the stops tab, a hub
			-- with a stop of its own, what its label's two numbers are
			-- under it (spec 11.41 3) and what the mouse does; on the lines
			-- tab the menu's line when there is one
			local function hubTip(name)
				local key = present.reachKey(m.tab, "hub", hubStop ~= nil)
				local s = onStops and hubStop and planMod.eraseRefused(m.state, hubStop) ~= "building"
					and planMod.stop(m.state, hubStop) or nil
				return present.stopTip(name, key and T(key) or nil, nil, nil,
					(s and T(present.actionsKey(m.tab, model.canHold(m, s) and "movable" or "stop")))
						or (hubMenu and T(present.actionsKey(m.tab, "hub"))) or nil)
			end
			-- stops. The stops tab: base's neutral group colour 0 for a
			-- stop in a group, filled = in the game, white with the colour's
			-- edge = to place (a dark ground
			-- in the same colour was hard to tell from the filled one), its
			-- ground blinking to the edge's colour (bhp.css.lua); the grey
			-- NeutralMedium for a placed stop in no group (bhp-stop-nogroup,
			-- as big; spec 3.3, 2026-12-12, mock C); dark × = excluded. The
			-- lines tab: the groups' colours (a stop of the current group in
			-- its colour and size, also one it shares: model.stopGroup), the
			-- placed stops only (the lines use those), a small grey mark for
			-- one in no group; no mark of an excluded stop, also one a game line runs
			-- through (lineIn: the line is drawn through its place), as
			-- wished. planned counts the stops tab's
			-- marks of stops to place (the hub's "H" among them), the number Place
			-- stops shows.
			local planned = 0
			-- the numbers placed, for the e2e's series (m.mapNumbers, bottom
			-- up)
			local BADGE = present.BADGE.SIZE
			local badgeRows = {}
			m.mapNumbers = badgeRows
			-- a stop's mark (toPlace: counted among the stops to place;
			-- under: it has no picture and reaches a number, below)
			-- old: a moved stop's mark where it is in the game still, its
			-- menu only
			local function stopMark(s, toPlace, under, old)
				-- the group whose colour it is in and why (the e2e's
				-- colourFrom; model.stopRectsOf draws the rectangles so)
				local g, from = model.stopGroup(m, s)
				local cls, size, label, xIcon
				local held = onStops and model.handHeld(m) == s.id
				if old or held then
					-- (its platforms were not read: a frame as its
					-- rectangles')
					cls, size, label, from = "bhp-stop, bhp-stop-movefrom, bhp-stop-phys", 16, "", "moveFrom"
				elseif s.erase then
					-- (the same: a round mark as red)
					cls, size, label, from = "bhp-stop, bhp-stop-delete, bhp-stop-phys", 16, "", "delete"
				elseif s.excluded and not s.from then
					-- its × base's window close icon, as the legend's
					-- (bhp-map-x); the text × where the icon
					-- cannot be drawn
					cls, size, label = "bhp-stop, bhp-stop-excluded", 16, "×"
					xIcon = section.icon("x")
					from = "excluded"
				elseif onStops then
					if s.phys and from == "loose" then
						-- a placed stop in no group: the grey, as big
						-- (no colour class with it: which of two rules'
						-- grounds the engine takes is not known)
						cls = "bhp-stop, bhp-stop-nogroup, bhp-stop-phys"
					else
						cls = "bhp-stop, bhp-c" .. planMod.NEUTRAL .. (s.phys and ", bhp-stop-phys" or ", bhp-stop-planned")
						from = s.phys and "neutral" or "planned"
					end
					size, label = 16, ""
				elseif not g then
					cls, size, label = "bhp-stop, bhp-stop-loose", 12, ""
				else
					cls = "bhp-stop, bhp-c" .. g.color .. (s.phys and ", bhp-stop-phys" or ", bhp-stop-planned")
					size, label = 16, ""
					if from == "current" then
						cls = cls .. ", bhp-stop-current"
						size = 20
					elseif s.phys and model.dimmed(m, g) then
						-- a stop with no platforms read keeps this round
						-- mark: as dark as the rectangles (spec 11.10)
						cls = cls .. ", bhp-stop-dim"
					end
				end
				-- a street stop drawn as its platforms' rectangles (spec
				-- 11.7, workOutLines): this mark stays where it was and
				-- as big, with no picture, for the clicks, the menu, the
				-- tooltip and the range under the mouse
				-- (one moved and held again has nothing where the plan had it)
				local asRects = held and s.from ~= nil and not old
				for _, r in ipairs(model.stopRectsOf(m, s, geometry.scale(v), numbers)) do
					if not s.from or (r.colourFrom == "moveFrom") == (old == true) then asRects = true end
				end
				-- a stop of the current group is its number badge (spec
				-- 3.3, 11.45), drawn in this mark, as big as the badge, the
				-- terminals' too (BHP-91)
				local num = numbers[s.id]
				if num then size = BADGE end
				-- (not bhp-stop: its marker picture must not come back
				-- by whichever of two rules the engine takes last)
				if asRects or num then cls = "bhp-stop-target, bhp-stop-t" .. size end
				local tip = markTip(s, old)
				local sx, sy = geometry.markAt(old and s.from or s)
				local badge, rgb = nil, nil
				if num then
					rgb = model.groupRGB(planMod.group(m.state, num.group))
					badge = function(inMark)
						return (numberBadge(tostring(num.n), rgb, nil, nil, nil, nil, nil, nil, inMark))
					end
				end
				local layer = (badge and "numbers") or (under and "aimsUnder") or (asRects and "aims") or "stops"
				-- (a numbered stop's node is another one than its mark's with
				-- no number, as the badge was; a mark that goes to another
				-- layer is another node too, so its leaving is told by the
				-- layer it was in: hoverStop)
				local key = (badge and "n" or (old and "o") or "s") .. s.id
				local node = layer .. key
				local pos = place(layer, (old and "o" or "s") .. s.id, sx, sy, size, function() return StopMarker{ id = s.id, from = old,
					class = cls, label = label,
					tooltip = tip, icon = xIcon, iconClass = xIcon and "bhp-map-x" or nil,
					badge = badge, box = badge and "bhp-marker-" .. BADGE or nil,
					onClick = old and function(id) if controls.clickStop(m, id, buildMod, true) then p.refresh() end end or onStopClick,
					onDouble = onStopDouble,
					onMenu = function(id) if controls.openMenu(m, id, old) then p.refresh() end end,
					onHover = function(id, on) hoverStop(id, on, node) end } end, nil, cls, key)
				if pos and toPlace then planned = planned + 1 end
				if num then
					-- how the badge is drawn, worked out with no node (dry):
					-- the mark's recipe makes it after this draw
					local _, look, why = numberBadge(tostring(num.n), rgb, nil, nil, nil, nil, nil, true)
					badgeRows[#badgeRows + 1] = { stop = s.id, group = num.group, n = num.n, x = sx, y = sy,
						tooltip = tip, sizePx = BADGE, rgb = rgb, shown = pos ~= nil,
						look = look, why = why, terminal = s.terminal == true or nil }
				end
				-- a terminal among the stops (the e2e's series)
				if s.terminal then marks[#marks].terminal = true end
				-- its tooltip (the e2e's series: the actions' line last)
				marks[#marks].tooltip = tip
				-- a mark with no picture over the rectangles or the badge
				-- (the e2e's series), and the badge's number; why a mark
				-- with its picture has its colour (stopRect's colourFrom
				-- for the rectangles; a badge is its list's group's)
				if asRects or num then marks[#marks].target = true
				else marks[#marks].colourFrom = from end
				if num then marks[#marks].number = num.n end
				-- the excluded stop's × as drawn (the e2e's series: xIcon,
				-- its path, class and size, the legend's form)
				if xIcon then
					local px = section.xMark(size)
					marks[#marks].xIcon = { icon = xIcon, class = "bhp-map-x", size = px, margin = (size - px) / 2 }
				end
			end
			-- the current group's numbered stops (spec 3.3, 11.24, 11.45),
			-- each its number badge at its mark (cx, cy, the middle of its
			-- platforms) instead of its rectangles or its round mark: over
			-- the train stations (spec 3.3: the stop's mark over them),
			-- under the hub's tag and the other stops' round marks, in the
			-- plan's order. The badge is in the stop's mark (BHP-91), so
			-- where they overlap the number seen on top takes the mouse. Not
			-- an excluded stop or the plan's hub stop (model.stopNumbers:
			-- they keep their own marks, or none). Every stop with a number
			-- in the list is here (the list's numbers and the map's are the
			-- same rows). In a layer under them the marks with no picture
			-- (another stop's, over its rectangles) that reach a number: over
			-- it, one would take the mouse from a number seen on top of it
			local placed = {}
			if next(numbers) ~= nil then
				-- where a stop's mark is on the map (px), nil off it
				local function at(s)
					local x, y = geometry.markAt(s)
					return geometry.marker(v, x, y, 0)
				end
				local shown = {}
				for _, s in ipairs(m.state.stops) do
					if numbers[s.id] then shown[#shown + 1] = at(s) end
				end
				-- (no mark is bigger than a badge)
				local function reaches(s)
					local a = at(s)
					for _, b in ipairs(a and shown or {}) do
						if math.abs(a.px - b.px) < BADGE and math.abs(a.py - b.py) < BADGE then return true end
					end
					return false
				end
				for _, s in ipairs(m.state.stops) do
					if not numbers[s.id] and s.id ~= hubStop and s.phys and not s.excluded and reaches(s)
						and #model.stopRectsOf(m, s, geometry.scale(v), numbers) > 0 then
						placed[s.id] = true
						stopMark(s, false, true)
					end
				end
				for _, s in ipairs(m.state.stops) do
					if numbers[s.id] then
						placed[s.id] = true
						stopMark(s, false)
					end
				end
			end
			if not hub.stopId then
				local tip = hubTip(hub.name)
				local _, mk = place("hub", "hub", hubX, hubY, HUB_TAG[1], function() return hubMark(function()
					return builtin.Component{ meta = { class = "bhp-hub", tooltip = tip,
						onMouseOver = guard.wrap("hover BhpHub", onHubOver) },
						layout = builtin.BoxLayout{ orientation = H, children = {
							text("HUB", "bhp-hub-text") } } }
				end) end, HUB_TAG[2])
				mk.calcX, mk.calcY = hub.x, hub.y
				mk.tooltip = tip
			end
			for _, s in ipairs(m.state.stops) do
				local toPlace = onStops and planMod.comes(s)
				if onStops and s.from then stopMark(s, false, nil, true) end
				if placed[s.id] then
					-- placed above
				elseif s.id ~= hubStop and (onStops or (s.phys and not s.excluded)) then
					stopMark(s, toPlace)
				elseif s.id == hubStop and hub.stopId then
					-- only the hub's stop: a stop not placed on the lines tab
					-- falls here too and would be drawn as the hub's H. A
					-- station hub's own stop (a terminal, plan.hubStopId) is
					-- not drawn: the station's HUB tag above stands for it
					local sx, sy = geometry.markAt(s)
					local tip = hubTip(s.name)
					local hcls = "bhp-hubstop"
					if place("hub", "s" .. s.id, sx, sy, HUB_STOP, function() return hubMark(function()
						return builtin.Component{ meta = { class = hcls, tooltip = tip,
							onMouseOver = guard.wrap("hover BhpHubStop", onHubOver) },
							layout = builtin.BoxLayout{ orientation = H, children = {
								text("H", "bhp-hubstop-text") } } }
					end) end, nil, hcls) and toPlace then planned = planned + 1 end
					marks[#marks].tooltip = tip
				end
			end
			m.mapStats.planned = onStops and planned or nil
			-- the record bottom up as drawn: by layer, as placed inside one
			do
				local byLayer = {}
				for _, mk in ipairs(marks) do
					byLayer[mk.layer] = byLayer[mk.layer] or {}
					table.insert(byLayer[mk.layer], mk)
				end
				local n = 0
				for _, name in ipairs(MAP_LAYERS) do
					for _, mk in ipairs(byLayer[name] or {}) do
						n = n + 1
						marks[n] = mk
					end
				end
			end

			if hovered or (m.hoverHub and not hubStop) then
				-- the stop's name and its people in reach as base's person
				-- icon and the number (spec 11.26 2, 3b: the name shows only
				-- here, for every stop alike, the hub no different; the
				-- people as the tabs' row shows them; no metres), one label on a ground (the legend mock's
				-- .tip) right over the stop's mark, kept inside the map,
				-- mouse-transparent. Over the range disc's top edge, as
				-- before, it was some 95 px off its stop and read as another
				-- stop's name.
				-- The hub's tag or H (as chosen after that e2e): its
				-- name over the tag, which stays; its stop's people, or the
				-- name only for a hub with no stop of its own (no range)
				local isHub = hovered == nil or hovered.id == hubStop
				local hx, hy, key
				if hovered and not (isHub and not hub.stopId) then
					hx, hy = geometry.markAt(hovered)
					key = "s" .. hovered.id
				else
					hx, hy, key = hubX, hubY, "hub"
				end
				local mk0
				for _, mk in ipairs(marks) do if mk.key == key then mk0 = mk end end
				local halfH = mk0 and (mk0.height or mk0.size or 0) / 2 or 8
				local _, reachUp = geometry.rectsReach(v, hx, hy,
					hovered and model.stopRectsOf(m, hovered, geometry.scale(v), numbers) or {})
				local top = math.max(halfH, reachUp)
				local name = tostring((isHub and hub.name) or (hovered and hovered.name) or "")
				local num = hovered and present.thousands(hovered.cap or 0) or nil
				-- the stops tab: the residents by the town's icon and the
				-- people whose destination is a reached shop or work by
				-- the industry's (spec 11.41), "–" when not
				-- read; the lines tab's row hover (11.24) keeps the person
				-- and the one number
				local two = onStops and num ~= nil
				local visit = two and (hovered.visit ~= nil and present.thousands(hovered.visit) or section.NO_VALUE) or nil
				local lw = section.labelWidth(name, num, visit)
				-- (under the mark where it does not fit over it, item 5)
				local box = geometry.labelAbove(v, hx, hy, lw, geometry.LABEL_H, top, halfH)
				if box then
					local kids = { text(name, "bhp-map-label") }
					if two then
						kids[2] = personNumber(num, "bhp-map-label", { transparent = true, icon = "town",
							iconClass = "bhp-label-icon" })
						kids[3] = personNumber(visit, "bhp-map-label", { transparent = true, icon = "industry",
							iconClass = "bhp-label-icon" })
					elseif num then kids[2] = personNumber(num, "bhp-map-label", { transparent = true }) end
					layers.label[1] = builtin.FloatingLayoutChild{ localKey = "hoverlabel", h = box.h, v = box.v,
						item = builtin.Component{ meta = { class = "bhp-hover-label" }, mouseTransparent = true,
							layout = builtin.BoxLayout{ orientation = H, children = kids } } }
				end
				-- the e2e's series: its middle (x, y, world), the mark it is
				-- over (markX, markY) and how far its bottom is over the
				-- mark's middle (lift, map px: top + LABEL_LIFT unless kept
				-- inside; below: under the mark, lift negative, its top
				-- LABEL_LIFT under the mark's bottom); hub: over the hub's
				-- tag or H
				local lx, ly = hx, hy
				local lift = nil
				if box then
					lx, ly = geometry.unproject(v, box.lx, box.ly)
					lift = box.py - (box.ly + geometry.LABEL_H / 2)
				end
				marks[#marks + 1] = { key = "hoverlabel", x = lx, y = ly, size = lw, height = geometry.LABEL_H,
					shown = box ~= nil, class = "bhp-hover-label", hoverLabel = true, layer = "label",
					stop = hovered and hovered.id or nil, name = name,
					n = hovered and (hovered.cap or 0) or nil, hub = isHub or nil, markX = hx, markY = hy,
					-- (spec 11.41: the stops tab's second number, nil when
					-- not read, and the icons drawn before the numbers)
					visit = two and hovered.visit or nil, twoNumbers = two or nil,
					icons = (two and { "town", "industry" }) or (num and { "person" }) or nil,
					markTop = top, lift = lift, ground = true,
					keptX = box and math.abs(box.lx - box.px) > 1e-6 or nil,
					below = box and box.below or nil, markBottom = halfH,
					keptY = box and (box.below
						and math.abs((box.ly - geometry.LABEL_H / 2) - (box.py + halfH + geometry.LABEL_LIFT)) > 1e-6
						or not box.below and math.abs((box.ly + geometry.LABEL_H / 2) - (box.py - top - geometry.LABEL_LIFT)) > 1e-6)
						or nil }
			end

			-- where a stop would go by hand, only while one is placed; or
			-- why the one clicked is not taken up
			if onStops and withChart and (model.handMode(m) or (m.hand and m.hand.note)) then
				layers.hand[1] = builtin.FloatingLayoutChild{ localKey = "hand", h = -1, v = -1, item = Ghost{ m = m,
					frame = { view = v, sizeCls = sizeCls, sizeOf = sizeOf, twoCls = twoCls, box = box, xMin = xMin, xMax = xMax,
						yMin = yMin, yMax = yMax } } }
			end

			-- the calibration's marks at the crosses' points, placed as a
			-- stop is (geometry.marker's h and v), on top of the stops
			if calibOn then
				for i, pt in ipairs(geometry.calibPoints()) do
					layers.calib[#layers.calib + 1] = builtin.FloatingLayoutChild{ localKey = "calib" .. i, h = pt.h, v = pt.v,
						item = withRef(calibRefs[i], builtin.Component, { meta = { class = "bhp-calib-mark" },
							mouseTransparent = true, layout = builtin.BoxLayout{ orientation = H, children = {} } }) }
				end
				if m.mapCalib then m.mapCalib.marks = 5 end
			end

			-- the weight rows at the map's top left (spec 3.9, 11.36: the
			-- lines tab, a bus group on "BHP" or a tram group), over the marks
			-- and under the menus; p.weights draws them (BhpPlanner). Made
			-- only when shown (a node made and not placed: BHP-67)
			if type(p.weights) == "function" and controls.routeBar(m).rowsShown then
				layers.weights[1] = builtin.FloatingLayoutChild{ localKey = "weights", h = 0, v = 0,
					item = OverMap{ make = p.weights } }
			end

			-- the right-click menu
			if m.menu then
				local s = planMod.stop(m.state, m.menu.id)
				-- (its nodes made only with a place on the map, BHP-67)
				local at = s and m.menu.from and s.from or s
				local x, y = at and at.x, at and at.y
				-- (the lines tab's hub: by its H or HUB tag as drawn, which
				-- may be off its stop's x, y; spec 11.95)
				if s and not onStops and s.id == hubStop then
					x, y = geometry.markAt(hub.stopId and s or hub)
				end
				local pos = at and geometry.marker(v, x, y, 0)
				local items = pos and controls.menuItems(m) or {}
				if #items > 0 then
					local stopId = s.id
					layers.menus[#layers.menus + 1] = builtin.FloatingLayoutChild{ localKey = "menu",
						h = math.min(pos.h + 0.02, 0.7), v = math.min(pos.v + 0.02, 0.6),
						-- the stop the menu was drawn for: a press may have
						-- closed the menu (m.menu) before this click arrives
						item = MapMenu.recipe{ m = m, menu = m.menu, head = controls.menuHead(m), items = items,
							pick = function(key) controls.pickMenu(m, key, stopId) p.refresh() end,
							close = closeOnClick } }
				end
			end

			-- a waypoint mark's menu (controls.openWpMenu), by its mark as the
			-- stop's: its name, the entries
			if m.wpMenu then
				local at
				local wm = m.wpMenu
				for _, d in ipairs(wpDrawn) do
					if d.group == wm.group and d.wp == wm.wp and d.line == wm.line and d.visit == wm.visit and d.q == wm.q then
						at = d
					end
				end
				local pos = at and geometry.marker(v, at.x, at.y, 0)
				local items = pos and controls.wpMenuItems(m) or {}
				if #items > 0 then
					local gid = at.group
					local sel = { line = at.line, visit = at.visit, q = at.q, wp = at.wp }
					layers.menus[#layers.menus + 1] = builtin.FloatingLayoutChild{ localKey = "wpmenu",
						h = math.min(pos.h + 0.02, 0.7), v = math.min(pos.v + 0.02, 0.6),
						-- the mark the menu was drawn for (as the stop's)
						item = MapMenu.recipe{ m = m, menu = wm, head = controls.menuHead(m), items = items,
							pick = function(key)
								controls.pickWpMenu(m, key, gid, sel, buildMod, redrawLater(m))
								p.refresh()
							end, close = closeOnClick } }
				end
			end

			-- (the zoom buttons are in the bar over the map since spec 11.26
			-- 5a: topBar)
			return finish()
		end)
		if mapFirst then
			local t1 = mapAt and read.clockNow() or nil
			m.firstDraw.mapMs = t1 and math.floor((t1 - mapAt) * 10000 + 0.5) / 10 or false
		end
		diag.mark("body BhpMap end")
		if not ok then return errorView(out) end
		return out
	end)

	------------------------------------------------------------------
	-- the groups: one section per group (the agreed mock;
	-- the measures and icons in section.lua). Its rows:
	--   1. the current toggle, the colour, the state, the Line Manager
	--      button(s) at the right end (always there; not built: disabled)
	--   2. bus / tram and the three kinds as Segmented Controls, the length
	--   3. the stop list and vehicle list buttons, - and +, the headway and
	--      the average occupancy
	-- then the open lists, and under a line the notes: a short word on
	-- screen, the sentence it stood for in its tooltip. Pressable things
	-- have a border or a ground, values (icon + number) neither.
	------------------------------------------------------------------
	local A, B, HEAD = "font-scale-annotation", "font-scale-body", "font-scale-headline"
	-- an icon by its name in section.ICON; nil when it cannot be drawn (the
	-- rows keep their text then)
	-- off: drawn enabled = false, the icon of a button that cannot be
	-- pressed now (partsButton's why; base's react reads meta when the
	-- node is made, so it is given here, not set after)
	local function icon(name, class, off)
		local path = section.icon(name)
		if not path then return nil end
		local meta = { class = class }
		if off then meta.enabled = false end
		return builtin.ImageView{ meta = meta, path = path, scaling = AUTOFIT }
	end
	-- the largest number key of t: table.maxn is not in the game's Lua
	-- (PUC Lua 5.2.2; LuaJIT, which runs the tests, has it)
	local function maxn(t)
		local n = 0
		for k in pairs(t) do
			if type(k) == "number" and k > n then n = k end
		end
		return n
	end
	-- the list without its nils, in order
	local function compact(list, n)
		local out = {}
		for i = 1, n or maxn(list) do
			if list[i] ~= nil then out[#out + 1] = list[i] end
		end
		return out
	end
	local function hbox(children, n)
		return builtin.BoxLayout{ orientation = H, children = compact(children, n) }
	end
	-- a row of the card; tooltip: the sentence a short note stands for
	-- ref: a node ref the e2e measures (layoutrect)
	-- key: the row's localKey, for a row among ones that come and go
	-- (given with no tooltip: base's react puts a node with one into a
	-- WithComponentParams that has no localKey, react.lua 322-373)
	local function srow(children, class, tooltip, n, ref, key)
		return withRef(ref, builtin.Component, { meta = { class = class or "bhp-srow", tooltip = tooltip, localKey = key },
			layout = hbox(children, n) })
	end
	-- An item of a ComboBox whose text may be another on the next draw
	-- (another hub, the first consist bought): with no localKey the box
	-- kept the old text while the chosen item's place in the list stayed
	-- the same (BHP-96). Base gives such an item a localKey that
	-- changes with the text, "required to trigger re-render with updated
	-- name" (vehicle_store_window.tl 2097-2101). The value is in it too:
	-- two items may read the same
	local function comboItem(value, label, class)
		return builtin.ComboBoxItem{ meta = { localKey = tostring(value) .. ":" .. tostring(label or "") }, value = value,
			content = text(label, class) }
	end
	-- ref: a node ref the e2e measures (layoutrect row1)
	local function spacer(ref)
		return withRef(ref, builtin.Component, { meta = { class = "bhp-spacer" }, layout = hbox({}) })
	end
	-- a value: icon and number, no border (it is not pressable)
	local function value(iconName, s, tooltip)
		return builtin.Component{ meta = { class = "bhp-value", tooltip = tooltip },
			layout = hbox({ icon(iconName), text(s, "bhp-text, " .. B) }, 2) }
	end
	-- a loop both ways' line row's direction (spec 3.6, 11.39): its icon
	-- (section.ICON lane_cw, lane_ccw) in a box with the tooltip, or its
	-- word (bhp-lane, at least LANE_W; as wide as the language's wider
	-- word, section.laneColumn, so both rows' buttons start at one place)
	-- where the icon cannot be drawn
	-- col: the column (section.laneColumn at the font setting's body size)
	local function laneHead(r, col)
		local pic = icon("lane_" .. r.lane)
		if pic then
			return builtin.Component{ meta = { class = "bhp-lane-icon", tooltip = r.laneTip }, layout = hbox({ pic }, 1) }
		end
		col = col or section.LANE_W
		return builtin.TextView{ meta = { class = "bhp-text, bhp-lane, " .. section.laneClass(col) .. ", " .. B,
			tooltip = r.laneTip }, text = T(r.lane == "cw" and "BHP_SEC_DIR_CW" or "BHP_SEC_DIR_CCW") }
	end
	-- a line row's place for the vehicles past their lifespan (spec 11.67
	-- 3), after the direction: base's alert, red (class negative, as UI
	-- Overhaul's ages), with the count in its tooltip, not pressable; the
	-- place left empty on a row with none, so every row's vehicles' button
	-- starts at one place (bhp-life, section.LIFE_ICON). nil while the game
	-- does not show the lifespan.
	local function lifeSlot(r)
		if not r.lifespanSlot then return nil end
		if r.lifespanIcon then
			return builtin.Component{ meta = { class = "bhp-life", tooltip = r.lifespanTip },
				layout = hbox({ icon("alert", "negative") }, 1) }
		end
		return builtin.Component{ meta = { class = "bhp-life" }, layout = hbox({}) }
	end
	-- a text with a tooltip (a value's word: no border, it is not pressable)
	local function tipText(s, class, tooltip, ref)
		return withRef(ref, builtin.TextView, { meta = { class = class, tooltip = tooltip }, text = tostring(s or "") })
	end
	-- a button of icons and text (parts in order; a string is a text)
	-- opts.why: why the button cannot be pressed now (with opts.enabled
	-- false), its tooltip. The game shows no tooltip on a disabled button
	-- ([計測]; BHP-61, BHP-88), so
	-- such a button is drawn as segment draws a refused one and as base's
	-- construction menu draws an entry it cannot build (construction.tl
	-- 335-364 [ソース]): the Button enabled, with the class disabled for
	-- base's grey (bhp.css.lua), its parts enabled = false (a node part is
	-- made so by its caller: icon's off), and a press does nothing. A
	-- disabled button with no why stays disabled as before (no reason to
	-- give, so no tooltip to keep).
	-- opts.m, opts.key: the press handler kept in m.pressDrawn[key] (the
	-- e2e's buttonpress calls the click's own function) and, when refused,
	-- { key, tooltip, class } in m.refusedDrawn[key] (state.refusedButtons)
	local function partsButton(name, parts, onClick, opts)
		opts = opts or {}
		local refused = opts.enabled == false and type(opts.why) == "string" and opts.why ~= ""
		local kids = {}
		for i = 1, maxn(parts) do
			local p = parts[i]
			if type(p) == "string" then
				local meta = { class = opts.textClass or ("bhp-text, " .. B) }
				if refused then meta.enabled = false end
				kids[#kids + 1] = builtin.TextView{ meta = meta, text = p }
			elseif p ~= nil then kids[#kids + 1] = p end
		end
		local class = opts.class or "bhp-ew, secondary"
		if refused then class = class .. ", disabled" end
		-- (only a refused one is held here: a disabled one's click never
		-- comes from the game, and its handler stays as it was)
		local press = guard.wrap("click " .. name, function(...)
			if refused then return end
			return onClick(...)
		end)
		if opts.m and opts.key then
			local m = opts.m
			m.pressDrawn = m.pressDrawn or {}
			m.pressDrawn[opts.key] = press
			m.refusedDrawn = m.refusedDrawn or {}
			m.refusedDrawn[opts.key] = refused and { key = opts.key, tooltip = opts.why, class = "disabled" } or nil
		end
		return withRef(opts.ref, builtin.Button, { meta = { class = class, tooltip = refused and opts.why or opts.tooltip,
			enabled = refused or opts.enabled ~= false },
			content = builtin.Component{ layout = builtin.BoxLayout{ orientation = H, children = kids } },
			onClick = press })
	end
	-- base's small button with one icon (its text instead when the icon
	-- cannot be drawn)
	local function smallButton(name, iconName, fallback, onClick, opts)
		opts = opts or {}
		opts.class = "bhp-small, secondary"
		return partsButton(name, { icon(iconName) or fallback }, onClick, opts)
	end
	------------------------------------------------------------------
	-- a stop row's terminal button (spec 3.6, 11.47 stage 2): base's
	-- "Select Terminals" picture in the small button, its own recipe so it
	-- has a node ref of its own (a hook: the hub rows are drawn in the
	-- list's recipe, not in a BhpStopRow). A press reads where the button
	-- is (its bottom left, as base's stop row opens its popover,
	-- line_manager_panel.tl 771-773, 783) and calls q.press(x, y) (shares of
	-- the screen; nil, nil when the place cannot be read: terminal.X, Y)
	------------------------------------------------------------------
	local TermButton = react.RegisterRecipe("BhpTermButton", function(q)
		local ref = canRef and react.useNodeRef() or nil
		local ok, out = guard.call("render BhpTermButton", function()
			-- (in a layout: a recipe's root must be one, "Recipe child must be
			-- a layout", BHP-1)
			return hbox({ smallButton("terminals", "terminal", "T", function()
				local x, y = nil, nil
				if ref then
					pcall(function()
						if not ref:hasExpired() and ref:get() ~= nil then
							local p = ref:get():getPosition(0.0, 1.0)
							x, y = tonumber(p.x), tonumber(p.y)
						end
					end)
				end
				q.press(x, y)
			end, { tooltip = q.tooltip, ref = ref }) })
		end)
		if not ok then return errorView(out) end
		return out
	end)
	------------------------------------------------------------------
	-- the small menu of a stop row with two stops of the group's lines (a
	-- loop both ways, an out-and-back's way back; spec 3.6, the plan §4.3):
	-- one button a stop, drawn in base's PopoverWindow (terminal.openMenu:
	-- q.items = { {text, pick} }). A press opens that stop's Select
	-- Terminals in the menu's place
	------------------------------------------------------------------
	local TermMenu = react.RegisterRecipe("BhpTermMenu", function(q)
		local ok, out = guard.call("render BhpTermMenu", function()
			local kids = {}
			for i, it in ipairs(type(q) == "table" and type(q.items) == "table" and q.items or {}) do
				kids[#kids + 1] = partsButton("terminal menu " .. i, { tostring(it.text or "") }, function()
					if type(it.pick) == "function" then it.pick() end
				end, { class = "bhp-ew, secondary, bhp-term-item", textClass = "bhp-text, " .. A })
			end
			-- (in a layout: a recipe's root must be one, BHP-1)
			return hbox({ col(kids, "bhp-term-menu") })
		end)
		if not ok then return errorView(out) end
		return out
	end)
	terminal.menuRecipe = TermMenu
	-- The box the node of ref is drawn in, { x, y, w, h } (shares of the
	-- screen), or nil and why it was not read. The game's getPosition gives
	-- a Vec2f, a userdata to Lua, so its type is not checked, only x and y
	-- as numbers
	local function drawnBox(ref)
		if not ref then return nil, "noRef" end
		local okE, expired = pcall(function() return ref.hasExpired ~= nil and ref:hasExpired() end)
		if okE and expired == true then return nil, "expired" end
		local okN, n = pcall(function() return ref:get() end)
		if not okN or n == nil then return nil, "noNode" end
		local okP, a, b = pcall(function() return n:getPosition(0.0, 0.0), n:getPosition(1.0, 1.0) end)
		if not okP then return nil, "getPosition: " .. tostring(a) end
		local okX, x0, y0, x1, y1 = pcall(function() return tonumber(a.x), tonumber(a.y), tonumber(b.x), tonumber(b.y) end)
		if not (okX and x0 and y0 and x1 and y1) then return nil, "noNumbers" end
		return { x = x0, y = y0, w = x1 - x0, h = y1 - y0 }
	end
	------------------------------------------------------------------
	-- the map's right-click menus (spec 11.80): a stop's on either tab, a
	-- waypoint's. q.head: controls.menuHead; q.items: the rows
	-- (controls.menuItems, wpMenuItems), at least one; q.pick(key) a row's
	-- press, q.close() the ×'s; q.menu: the open menu's own table (m.menu,
	-- m.wpMenu), told where it was drawn. It lies over the map as the weight
	-- rows do (BhpOverMap): a press on it is its own, so one on its head or
	-- between its rows neither closes it nor reaches the map
	------------------------------------------------------------------
	MapMenu.recipe = react.RegisterRecipe("BhpMapMenu", function(q)
		react.onMouseEvent(guard.wrap("mouse BhpMapMenu", function(evt)
			local ok, Type = pcall(function() return api.gui.mouse.Event.Type end)
			if not ok or type(Type) ~= "table" then return false end
			return evt.type == Type.Pressed or evt.type == Type.Released or evt.type == Type.DoubleClicked
				or (Type.Clicked ~= nil and evt.type == Type.Clicked and evt.button == 2)
		end, false))
		-- the box it is drawn in and the map's, for the e2e (state menu.drawn,
		-- menu.map). The menu in a ref: the engine may keep the first step it
		-- was given (as BhpMap's cur) while a right click on another stop
		-- opens another menu in the same node
		local selfRef = react.useSelfRef and react.useSelfRef() or nil
		local cur = react.useRef(nil)
		cur:set(q.menu)
		react.onStep(guard.wrap("step BhpMapMenu", function()
			local menu = cur:get()
			if type(menu) ~= "table" then return end
			local box, why = drawnBox(selfRef)
			menu.drawn, menu.drawnWhy = box or menu.drawn, why
			menu.map = drawnBox(nodes.map) or menu.map
		end))
		local ok, out = guard.call("render BhpMapMenu", function()
			local m = q.m
			-- a group's colour as the map draws its line (model.groupRGB), its
			-- palette's class where no StyleSheet can be made
			local function swatch(gid)
				local g = planMod.group(m.state, gid)
				if not g then return nil end
				local rgb = model.groupRGB(g)
				local sheet = colourSheet("backgroundColor", { rgb[1], rgb[2], rgb[3], 1 })
				return builtin.Component{ meta = { class = sheet and "bhp-menu-swatch"
					or "bhp-menu-swatch, bhp-c" .. tostring(g.color), styleSheet = sheet }, layout = hbox({}) }
			end
			local function line() return builtin.Component{ meta = { class = "bhp-menu-sep" }, layout = hbox({}) } end
			local head = q.head or {}
			local under
			if head.none then
				under = text(head.none, "bhp-text, bhp-menu-note, " .. A)
			elseif head.groups then
				local parts = {}
				for _, g in ipairs(head.groups) do
					parts[#parts + 1] = srow({ swatch(g.id), text(g.name, "bhp-text, bhp-menu-note, " .. A) }, "bhp-menu-group", nil, 2)
				end
				if head.more then parts[#parts + 1] = text(head.more, "bhp-text, bhp-menu-note, " .. A) end
				under = srow(parts, "bhp-menu-groups", head.groupsTip)
			end
			local kids = {
				srow({
					col(compact({ tipText(head.name, "bhp-text, bhp-menu-name, " .. B, head.tip), under }, 2), "bhp-menu-title"),
					spacer(),
					partsButton("menu close", { icon("x") or "x" }, function() q.close() end, { class = "bhp-small, bhp-menu-x" }),
				}, "bhp-menu-head", nil, 3),
				line(),
			}
			for _, it in ipairs(q.items) do
				if it.sep then kids[#kids + 1] = line() end
				-- (a node whose parts must be told it is refused, partsButton)
				local pic = icon(it.icon, nil, it.why ~= nil)
				local label = it.label
				if it.group ~= nil then
					label = srow({ swatch(it.group), text(it.label, "bhp-text, " .. B) }, "bhp-menu-words", nil, 2)
				end
				kids[#kids + 1] = partsButton("menu " .. it.key, compact({ pic, label }, 2), function() q.pick(it.key) end,
					{ class = "bhp-menu-item", enabled = it.why == nil, why = it.why, tooltip = it.tip })
			end
			-- (in a layout: a recipe's root must be one, BHP-1)
			return root({ col(kids, "bhp-menu") })
		end)
		if not ok then return errorView(out) end
		return out
	end)
	------------------------------------------------------------------
	-- a vehicle row's right-click menu (spec 11.72, vehmenu.open: q.items
	-- = { {key, text, tip, disabled, why, pick} }, the shown lines only),
	-- drawn in base's PopoverWindow as the stop row's small menu, with its
	-- look (one button a line, as wide as the menu). A grey line keeps its
	-- reason as its tooltip and does nothing; a send line's tooltip says
	-- which line it goes to
	------------------------------------------------------------------
	local VehMenu = react.RegisterRecipe("BhpVehMenu", function(q)
		-- the box it is drawn in (shares of the screen), told each step
		-- (q.report: state.vehMenu.menu.drawn): where the game put it.
		-- A step that cannot read it tells where it stopped
		-- (q.report(nil, why): state.vehMenu.menu.drawnWhy), as the e2e
		-- cannot tell a missing ref from a node not laid out otherwise
		local selfRef = react.useSelfRef and react.useSelfRef() or nil
		if type(q) == "table" and type(q.report) == "function" then
			react.onStep(guard.wrap("step BhpVehMenu", function() q.report(drawnBox(selfRef)) end))
		end
		local ok, out = guard.call("render BhpVehMenu", function()
			local kids = {}
			for _, it in ipairs(type(q) == "table" and type(q.items) == "table" and q.items or {}) do
				kids[#kids + 1] = partsButton("vehicle menu " .. tostring(it.key), { tostring(it.text or "") }, function()
					if type(it.pick) == "function" then it.pick() end
				end, { class = "bhp-ew, secondary, bhp-term-item", textClass = "bhp-text, " .. A,
					enabled = it.disabled ~= true, why = it.disabled and it.tip or nil, tooltip = it.tip })
			end
			-- (in a layout: a recipe's root must be one, as BhpTermButton's)
			return hbox({ col(kids, "bhp-term-menu") })
		end)
		if not ok then return errorView(out) end
		return out
	end)
	vehmenu.menuRecipe = VehMenu
	------------------------------------------------------------------
	-- the content of the popover or menu terminal.lua opens (q.bhpInner
	-- with q less BHP's fields: base's TerminalSelection, or BhpTermMenu), in BHP's
	-- own recipe so terminal.lua hears when its window is gone, however
	-- it went (base's removeAllWindows(PopoverWindow) gives no onClose),
	-- and closes it at once when its line goes (terminal.step)
	------------------------------------------------------------------
	local TermHost = react.RegisterRecipe("BhpTermHost", function(q)
		react.onUnmount(guard.wrap("unmount BhpTermHost", function() terminal.unmounted(q.bhpMe) end))
		react.onStep(guard.wrap("step BhpTermHost", function() terminal.step(q.bhpMe) end))
		local ok, out = guard.call("render BhpTermHost", function()
			-- the inner recipe's params: the popover's own, without BHP's
			-- two (terminal.lua addPopover)
			local inner = {}
			for k, v in pairs(q) do
				if k ~= "bhpInner" and k ~= "bhpMe" then inner[k] = v end
			end
			return builtin.BoxLayout{ orientation = V, children = { q.bhpInner(inner) } }
		end)
		if not ok then return errorView(out) end
		return out
	end)
	terminal.hostRecipe = TermHost
	-- a Segmented Control: one ToggleButtonGroup, its W
	-- from section.segWidth through the class bhp-seg-<name> (and for a
	-- group of section.SEG_BY_LANG, bhp-segw-<w> of the language drawn)
	-- only: the one value that may be chosen (the others look and are
	-- disabled, base's ToggleButtonGroup button meta.enabled, as the game
	-- bar's pause; their tooltip onlyTip), nil: every value
	-- changed: the chosen value differs from the group's lines in the game
	-- (spec 3.6, 11.8): its icon orange (bhp.css.lua bhp-seg-changed)
	-- ref: a node ref the e2e measures (layoutrect row1)
	-- blocked: { [value] = why } values that look and are disabled, the
	-- chosen one too, why after the value's name in the tooltip (the kinds'
	-- loop both ways on a one-way street, spec 11.28)
	-- A button that cannot be pressed now (only: the one value allowed, its
	-- reason onlyTip; blocked: { [value] = reason }) is drawn as base's
	-- construction menu draws an entry it cannot build (construction/
	-- construction.tl 335-364 [ソース]): the button stays
	-- enabled, so the game shows its tooltip (it shows none on a disabled
	-- one: BHP-61 [計測]), with the class
	-- disabled for base's grey (bhp.css.lua), and only its icon or word is
	-- enabled = false. Pressing it does nothing: onPick is not called. The
	-- group shows what selected says on every draw, also after such a
	-- press (base's ToggleButtonGroup and ToggleButton take selected and
	-- value over their own state, main/builtin.lua 813-917 [ソース]), so a
	-- press cannot leave another button looking chosen.
	-- out: a list the blocked buttons are written to ({ segment, value,
	-- tooltip, class }), for the e2e's state (groups[].blockedButtons);
	-- press: a table its press handler is kept in by name (the e2e's
	-- segpress calls the same function as a click)
	-- hover: { value, fn } a button whose mouse over goes to fn(on) (its
	-- meta.onMouseOver: base's Meta, react.d.tl 109; ToggleButtonGroup
	-- passes a button's meta to its ToggleButton, builtin.lua 885-895, so
	-- the whole button is hovered, its grey one too)
	-- opt: { off (every button refused as above, each keeping its own
	-- tooltip: no reason to give, the route bar while a build runs, spec
	-- 3.9), tips ({ [i] = text } a button's whole tooltip, the weight rows'
	-- levels "{項目}: {段}"), class (one more class on the group) }
	local function segment(name, current, onPick, only, onlyTip, changed, ref, blocked, out, press, hover, opt)
		opt = opt or {}
		local buttons = {}
		local refused = {}
		for i, c in ipairs(section.SEG[name]) do
			-- a refused button (only / blocked / opt.off): its content made
			-- disabled (base's react reads meta when the node is made, so it
			-- is passed then, not set after)
			local off = (only ~= nil and c.value ~= only) or (blocked ~= nil and blocked[c.value] ~= nil)
				or opt.off == true
			local en = nil
			if off then en = false end
			local iconPath = c.icon and section.icon(c.icon) or nil
			local content = iconPath and builtin.ImageView{ meta = { enabled = en }, path = iconPath,
				scaling = AUTOFIT } or nil
			local tip = c.tip and T(c.tip) or nil
			-- an icon's name goes first in its tooltip (the kinds)
			-- headTip: a word on the button, the heading it stands for first
			-- in its tooltip (the route's, spec 11.36)
			if (content and c.nameTip) or c.headTip then tip = T(c.name or c.label) .. (tip and ("\n" .. tip) or "") end
			if opt.tips and opt.tips[i] then tip = opt.tips[i] end
			-- a group of words (option, route): bhp-seg-word centres the
			-- word on its button ("BHP" sat left of the
			-- middle); an icon's group drawn as its word when the icon cannot be
			-- drawn keeps its look
			if not content then
				content = builtin.TextView{ meta = { class = "bhp-text, " .. (c.icon and "" or "bhp-seg-word, ") .. B,
					enabled = en }, text = tostring(T(c.label) or "") }
			end
			local meta = { tooltip = tip }
			if hover and hover.value == c.value then meta.onMouseOver = hover.fn end
			local why = nil
			-- every refused button: its name (the word of its tooltip when it
			-- can be pressed), then the reason, on two lines (the grey トラム
			-- had no name before)
			-- (the reason: onlyTip, else the value's own tip without its
			-- name; none: the name alone)
			if only ~= nil and c.value ~= only then
				local reason = onlyTip or (c.tip and T(c.tip)) or nil
				why = T(c.name or c.label) .. (reason and ("\n" .. reason) or "")
			end
			if blocked and blocked[c.value] then why = T(c.name or c.label) .. "\n" .. blocked[c.value] end
			if opt.off == true and not why then why = tip end
			if why or opt.off == true then
				refused[i] = true
				meta.class, meta.tooltip = "disabled", why
				if out then out[#out + 1] = { segment = name, value = c.value, tooltip = why, class = "disabled" } end
			end
			buttons[#buttons + 1] = { meta = meta, content = content }
		end
		local onValueChange = guard.wrap("segment " .. name, function(i)
			local c = section.SEG[name][i]
			if c and not refused[i] then onPick(c.value) end
			-- opt.onRefused(value): a refused button pressed (the route's grey
			-- 標準 records it, spec 8 11.51)
			if c and refused[i] and opt.onRefused then opt.onRefused(c.value) end
		end)
		if press then press[name] = onValueChange end
		-- a group whose W follows the language drawn (the route switch): the
		-- class of its W for this language (bhp.css.lua bhp-segw-<w>; en and
		-- ja the least W, as in 1.0)
		local wCls = section.SEG_BY_LANG[name] and (", " .. section.segClass(section.segWidth(name, T))) or ""
		return withRef(ref, builtin.ToggleButtonGroup, { meta = { class = "bhp-seg, bhp-seg-" .. name .. wCls
			.. (changed and ", bhp-seg-changed" or "")
			.. (opt.class and (", " .. opt.class) or "") }, buttons = buttons,
			selected = section.segIndex(name, current) or 1,
			onValueChange = onValueChange })
	end
	-- a note under the line: yellow with the alert icon when the player
	-- can act on it, white otherwise; tooltip: the sentence in full
	local function note(s, tooltip, warn)
		if warn then
			return srow({ icon("alert", "warning"), text(s, "bhp-text, warning, bhp-wrap, " .. A) }, "bhp-srow, bhp-srow-tight",
				tooltip, 2)
		end
		return srow({ text(s, "bhp-text, bhp-wrap, " .. A) }, "bhp-srow", tooltip)
	end
	-- a section: the heading (base's ContentCard title and its line) and
	-- the card; a group's section has no heading (spec 11.15: its name is
	-- in its first row, its state the card's frame)
	-- pick: a group's card, { current = whether it is the current group,
	-- onPick = what a click on its empty part does, group = its id, frame =
	-- the frame's kind: new, built, changed } (Card)
	-- headRef: the e2e's ref on the heading (a tab's first, layoutrect);
	-- sectionRef: a node ref on the whole section (a group's, CARD_REFS);
	-- trace: the heading records the mouse (TraceHead, the hub's: BHP-44)
	-- Each node is made only where it goes into the tree: a node made and
	-- left out is a "Preserved props ... not attached to the tree" WARNING
	-- every frame (BHP-67; a plain card made before a group's Card
	-- took its place was one per group and draw)
	local function sectionOf(title, cardChildren, pick, headRef, sectionRef, trace)
		if pick then
			-- the frame's colour by the group's state, the ground by whether
			-- it is the current group (bhp.css.lua bhp-frame-*)
			local cls = "bhp-card, bhp-frame-" .. tostring(pick.frame or "built")
				.. (pick.current and ", bhp-card-current" or "")
			local card = Card{ onPick = pick.onPick, group = pick.group, make = function()
				return col(cardChildren, cls)
			end }
			return withRef(sectionRef, builtin.Component, { meta = { class = "bhp-section, bhp-section-group" },
				layout = builtin.BoxLayout{ orientation = V, children = { card } } })
		end
		local headText = section.fit(title, section.FONT.headline, section.HEADING_TEXT)
		local function heading()
			return withRef(headRef, builtin.Component, { meta = { class = "bhp-heading" }, layout = hbox({
				text(headText, "bhp-text, bhp-heading-text, " .. HEAD),
				builtin.ImageView{ meta = { class = "bhp-heading-decor" },
					path = "::/gui/entity_window/design/window_card_heading_decor.tga" },
			}) })
		end
		local head = trace and TraceHead{ make = heading } or heading()
		return withRef(sectionRef, builtin.Component, { meta = { class = "bhp-section" }, layout = builtin.BoxLayout{ orientation = V, children = {
			head,
			col(cardChildren, "bhp-card"),
		} } })
	end

	-- the tram notes of a group: { {text, tooltip, warn} } in order
	local function tramNotes(m, g, st)
		local out = {}
		local tg = model.track(m).groups[g.id]
		-- a built group is not built again, so the planner lays no track
		-- on its streets: it has no "to lay" row (its tooltip says the
		-- track is laid when the lines are built, which a built group is
		-- not), and "could not be laid" only after
		-- a build or + in this window failed to lay some (a group nobody
		-- touched is not that). Else the state
		-- of its lines as the base game's search finds them
		-- (model.builtTram): no way for trams, and for a consist that needs
		-- the catenary the streets + and 入れ替え put it up on first (not a
		-- warning: nothing for the player to do, spec 6.1, 11.12). Track on
		-- every street says nothing.
		local nf
		local bt = st == "built" and model.builtTram(m, g) or nil
		if bt then
			-- (a leg with no TRAM way is told by the line's short row now,
			-- model.lineNotes, spec 6.1, 11.50)
			if #bt.noWire > 0 then
				out[#out + 1] = { T("BHP_SEC_NOWIRE_N", { n = #bt.noWire }), T("BHP_SEC_TIP_NOWIRE") }
			end
			nf = #bt.failed
		else
			-- the streets to the depot and to turn back count with the lines'
			local n = tg and (tg.lay + #(tg.extra or {})) or 0
			if tg and tg.waitHub then
				-- (a leg to the hub still to place: its streets, and so how
				-- many there are, are known once it is)
				out[#out + 1] = { T("BHP_SEC_TRACK_TOLAY", { n = section.NO_VALUE }), T("BHP_SEC_TIP_TRACK_WAITHUB") }
			elseif n > 0 then
				out[#out + 1] = { T("BHP_SEC_TRACK_TOLAY", { n = n }), T("BHP_SEC_TIP_TRACK_TOLAY") }
			end
			nf = #model.trackFailed(m, g.id)
		end
		if nf > 0 then
			out[#out + 1] = { T("BHP_SEC_TRACK_FAILED_N", { n = nf }), T("BHP_SEC_TIP_TRACK_FAILED"), true,
				icon = "track" }
		end
		-- the lines start at the hub station: a bus station without tram
		-- track takes no trams. One that can be given it gets it at the
		-- build or + (model.hubUpgrade) unless that failed before. One the
		-- planner does not rebuild (read.HUB_REBUILD off) says to make a
		-- street stop the hub. Not for a group that does not stop at the
		-- hub: its trams never go there (BHP-28). One with tram track but no
		-- catenary that is to get it (model.hubUpgrade: a tram consist
		-- chosen that needs it, spec 5.6, 11.12) says the same "to lay" row,
		-- from the build for a group not built (changed too) and from + for
		-- a built one. One that keeps it without (cannot be rebuilt, or its
		-- rebuild failed: model.hubNoWire) says trams cannot stop there: the
		-- consist chosen is not bought (spec 6.1)
		local upgradeHub = not model.hubNoTram(m) and model.hubUpgrade(m) ~= nil
		if model.hubNoWire(m) and not g.noHub then
			out[#out + 1] = { T("BHP_SEC_HUB_NOTRAM"), T("BHP_HUB_NOWIRE", { name = model.hub(m).name }), true }
		elseif upgradeHub and not g.noHub and not model.hubTrackFailed(m) then
			out[#out + 1] = { T("BHP_SEC_HUB_TRACK_PLAN"),
				T(st == "built" and "BHP_HUB_TRACK_PLAN_PLUS" or "BHP_HUB_TRACK_PLAN", { name = model.hub(m).name }), false }
		end
		if model.hubNoTram(m) and not g.noHub then
			local planned = model.hubUpgrade(m) ~= nil and not model.hubTrackFailed(m)
			-- a built group gets it from +, one to build from the build
			local key = model.hub(m).tramNoRebuild and "BHP_HUB_NOTRAM_STOP" or "BHP_HUB_NOTRAM"
			-- (a changed group: the build lays it, not +)
			if planned then key = st == "built" and "BHP_HUB_TRACK_PLAN_PLUS" or "BHP_HUB_TRACK_PLAN" end
			out[#out + 1] = { T(planned and "BHP_SEC_HUB_TRACK_PLAN" or "BHP_SEC_HUB_NOTRAM"),
				T(key, { name = model.hub(m).name }), not planned }
		end
		-- an end of an out-and-back with no place to turn back near it (not
		-- for a built group whose lines have a path: model.turnWarnings)
		for _, mt in ipairs(model.turnWarnings(m, g)) do
			out[#out + 1] = { T("BHP_SEC_NO_TURN"), T("BHP_NO_TURN", { stop = mt.name or "?" }), true }
		end
		-- (no row for a built tram group whose line no tram depot reaches:
		-- the game is asked only when a vehicle is bought, and its message
		-- says so then)
		-- (the lines with a stop the game finds no way to: the lines' short
		-- rows, model.lineNotes, read every 2 s; the build's own answer,
		-- model.noPath, is no row of its own any more, spec 6.1, 11.50)
		return out
	end

	-- the open stop list of a group: the card's rows
	local function stopList(m, g, refresh)
		-- the plan's hub stop (a row of a group starting elsewhere: no range)
		local planStopHub = planMod.hubStopId(m.state)
		local info = model.routeInfo(m, g)
		local orders = info.orders
		local list = {}
		local hub = model.hub(m)
		-- the stop the group's lines start at: the hub, or its own first
		-- stop read from the game (g.start, model.groupHub), which then
		-- heads the list in the hub's place, so the hub is listed once (spec
		-- 3.6 11b 2: the plan's hub stop is a row of such a group's order)
		local lineHead = model.groupHub(m, g)
		-- what the list drew, row by row, for the e2e's state (groups[].
		-- rows): kind ("stop", "hub", "turn", "order"), the
		-- stop, and what a stop row shows (its excluded tag; filled in by
		-- the row's own draw, parts below)
		local drawn = {}
		m.listDrawn = m.listDrawn or {}
		m.listDrawn[tostring(g.id)] = drawn
		-- the row a stop window's button opened the planner for
		-- (controls.markRow): in its group's list only, and of a stop
		-- listed twice there (a loop's) the first row only
		local mk = type(m.jumpMark) == "table" and m.jumpMark or nil
		local markStop = mk and mk.kind == "stop" and mk.group == g.id and mk.stop or nil
		local markTaken = false
		-- (the draw's mark ref, taken here: a row's own lay below is its
		-- name's layout)
		local markRef = lay and lay.markRef or nil
		-- the grip's empty column of a row that cannot be taken (spec 11.26
		-- 11a: the hub, turn-back and order rows), so the badges and the
		-- names start at one place
		local function gripNone()
			return builtin.Component{ meta = { class = "bhp-grip-none" }, mouseTransparent = true, layout = hbox({}) }
		end
		-- a row: grip, number, name, tag, and its button: locate (shows the
		-- stop on the map; the whole row was an invisible button). A stop
		-- moves on the line by dragging its row (11.23; the ↑ ↓ buttons
		-- went with 11.26 11a); the hub rows do not move
		-- noBadge: the row's stop excluded (no badge); hubRow: the plan's hub
		-- stop as a row (no range, as the hub rows and the hub's marks);
		-- exclLine: excluded, but the group's game line stops there (lineIn):
		-- a grey word 「除外」 right of the name, its
		-- tooltip the map's × says too, and the name wrapped, not cut
		-- the text sizes at the player's font setting (model.open,
		-- refreshLive: m.fontScale): the names' room is worked out at the
		-- sizes drawn (en large: an excluded stop's row
		-- ran past the list at the small sizes' estimate)
		local F = section.fonts(m.fontScale)
		-- the waiting people's column (spec 3.6 11b, section.waitColumn):
		-- a row per list row, the hub's first, and the total under it
		local wr = model.waitRows(m, g)
		local wc = section.waitColumn(wr.rows, wr.total, F.annotation)
		m.waitDrawn = m.waitDrawn or {}
		m.waitDrawn[tostring(g.id)] = { digits = wc.digits, width = wc.width, total = wr.total, totalText = wc.total,
			fontPx = F.annotation }
		-- a cell of the column: base's person icon and the padded number,
		-- the grey dash with the icon's room kept (not read), or the
		-- column's room alone (none: a row with no number)
		local function waitView(t, kind, tip)
			local icon = section.icon("person")
			local kids = {}
			if kind == "n" and icon then
				kids[1] = builtin.ImageView{ meta = { class = "bhp-person-icon" }, path = icon, scaling = AUTOFIT }
			else
				kids[1] = builtin.Component{ meta = { class = "bhp-person-room" }, mouseTransparent = true, layout = hbox({}) }
			end
			if kind == "none" then t = string.rep(section.WAIT_PAD, wc.digits) end
			kids[2] = text(t, "bhp-text, bhp-wait-num, " .. A .. (kind == "dash" and ", bhp-note" or ""))
			return builtin.Component{ meta = { class = "bhp-person, bhp-wait", tooltip = kind ~= "none" and tip or nil },
				layout = builtin.BoxLayout{ orientation = H, children = kids } }
		end
		-- row i of model.waitRows as a cell: { text, kind, n }
		local function waitOf(i)
			local r = wr.rows[i]
			if not r or r.none then return { kind = "none" } end
			return { text = wc.texts[i], kind = type(r.n) == "number" and "n" or "dash", n = r.n }
		end
		local waitTip = T("BHP_TIP_WAIT")
		-- the waypoints of the group's game line, one row each under the
		-- row of the stop they follow (spec 3.6, 11.30:
		-- folding the waypoints up was harder to read than listing them, so one
		-- numbered row each right under the stop before them;
		-- model.waypointListRows): the grip's room, the number on base's neutral
		-- waypoint badge (line_manager_panel.tl 864-868: waypoint-indicator,
		-- NeutralMedium half clear, as the hub row's H), the word, and its × (left
		-- click: that one goes off the game's line at once, model.
		-- dropWaypoint, as the map's mark's menu, spec 11.48; no right
		-- button: menus are the map's only). No waiting people, no locate (their
		-- room left empty). One the next build takes off: the badge fainter with
		-- no number, the word grey, its × too (it is on the game's line now). The
		-- mouse on a row lights its mark on the map (controls.wpRowHover); the
		-- row is no place to drop a stop (controls.dropCheck refuses a
		-- waypoint's).
		-- The × on a live row only (on the game's line now and no planned
		-- row: any group's); a BHP group's planned rows
		-- (spec 3.6 11.36: not built or changed, the next build puts them
		-- in) have none, their room kept (model.waypointListRows)
		local wpRows = model.waypointListRows(m, g)
		local wpWord = T("BHP_WP_ROW")
		local function waypointRows(stop)
			for _, e in ipairs(wpRows[stop] or {}) do
				local gone = e.gone == true
				local tip = T("BHP_TIP_WPMARK", { stop = tostring(model.waypointStopName(m, g, e) or "") })
				if gone then tip = tip .. "\n" .. T("BHP_TIP_WAYPOINTS_GONE") end
				local canDrop = e.live == true
				drawn[#drawn + 1] = { kind = "waypoint", stop = stop, wp = e.wp, n = e.n, gone = gone,
					live = canDrop, index = e.index, line = e.line, visit = e.visit, q = e.q, grip = false,
					removable = canDrop, x = canDrop, planned = e.planned == true, tooltip = tip }
				local gid, wk = g.id, e.wp
				local sel = { line = e.line, visit = e.visit, q = e.q, wp = e.wp }
				list[#list + 1] = WpRow{
					make = function()
						return srow({
							gripNone(),
							(numberBadge(e.n and tostring(e.n) or "", nil, nil, tip, gone)),
							text(wpWord, "bhp-text, " .. A .. (gone and ", bhp-note" or "")),
							spacer(),
							canDrop and smallButton("remove waypoint", "x", "x", function()
								if model.dropWaypoint(m, buildMod, gid, sel, redrawLater(m)) then refresh() end
							end, { tooltip = T("BHP_MENU_WPDELETE_ONE") })
								or builtin.Component{ meta = { class = "bhp-wp-xnone" }, mouseTransparent = true, layout = hbox({}) },
						}, "bhp-srow, bhp-srow-tight", tip)
					end,
					hover = function(on, token)
						if controls.wpRowHover(m, gid, wk, on, token) then refresh() end
					end }
			end
		end
		-- wait: the row's waiting cell (waitOf)
		local function stopRow(num, name, tag, target, stopId, noBadge, hubRow, exclLine, wait)
			-- the stop: the row's stop, or for a hub row the plan's hub (its
			-- id as the state's hub.id: a stop's or a station's, docs/e2e.md;
			-- model.hub's table has no id, BHP-59)
			-- (a group's own first stop heading its list, spec 11.26 11b: that
			-- stop's id, its candidate's or its station group)
			local hubId = not stopId and (g.start and type(target) == "table"
				and (target.stopId or target.candId or target.group)
				or type(m.state.hub) == "table" and m.state.hub.id) or nil
			local rec = { kind = stopId and "stop" or "hub", stop = stopId or hubId or (target and target.id) or nil, n = num,
				grip = stopId ~= nil and section.icon("grip") ~= nil }
			drawn[#drawn + 1] = rec
			-- its place in the list: a locate press says which row it was
			-- (controls.rowLocate's at; a stop can be listed twice)
			local at = { group = g.id, row = #drawn }
			-- the marked row: a stop's (its own recipe's ref), or the
			-- group's own first stop heading the list (no recipe: the
			-- draw's mark ref); never the plan's hub (no mark is set for it)
			local marked = false
			if markStop ~= nil and not markTaken and not hubRow
				and (stopId == markStop or (not stopId and g.start and hubId == markStop)) then
				marked, markTaken = true, true
				rec.mark = true
				mk.drawn, mk.via, mk.row = true, stopId and "stoprow" or "ref", at.row
			end
			local markClass = marked and ", bhp-row-mark" or ""
			-- the terminal button (spec 3.6, 11.47 stage 2): on a row whose
			-- stop the group's game line stops at now (terminal.row: from
			-- what refreshLive read, no game call here); else its room kept,
			-- so the columns stay where they are in every list
			local termKey = stopId or "hub"
			local term = terminal.row(m, g, termKey)
			do
				local vs = {}
				for i, v in ipairs(term.visits or {}) do
					vs[i] = { line = v.line, k = v.k, stopIndex = v.stopIndex, stopNumber = v.stopNumber,
						stopCount = v.stopCount }
				end
				rec.term = { shown = term.shown == true, why = term.why, visits = vs, row = termKey }
			end
			-- a name on more than one line (or the tags under it): the row's
			-- parts at its top, by the name's first line, not in its middle
			-- (bhp.css.lua bhp-srow-top). A one-line row stays centred as before. The waiting
			-- people's column (wc.width) is in the row, so the name's room
			-- and its lines are worked out with it: the same layout parts
			-- draws, made once here for both (the waiting cell is among the
			-- parts put at the top)
			-- the name and its tags (section.stopRowLayout): on one line
			-- when the whole name fits beside the tags, else the tags on a
			-- line of their own under the name, which wraps only past the
			-- row's room without them;
			-- never cut (spec 3.6). An excluded stop's row
			-- (exclLine)
			-- has the grey word right of the name
			local word = exclLine and T("BHP_TAG_EXCLUDED") or nil
			local lay = section.stopRowLayout(name, tag, word, F, wc.width)
			local top = lay.below or #lay.lines > 1
			local rowClass = "bhp-srow, bhp-srow-tight" .. (top and ", bhp-srow-top" or "")
			rec.align = top and "top" or "centre"
			-- the row's parts made by whoever draws the row: a stop's row is
			-- drawn again by its own recipe (StopRow's state, during a drag),
			-- and base's react makes a node in the recipe that calls the
			-- builtin, so parts made here would be put again from another
			-- recipe's draw
			local function parts(hot)
				-- the grip (spec 3.6, 11.26 11a): base's regDragGrip on every
				-- row that can be taken (a stop's), darker grey at rest and
				-- NeutralLight with the mouse on the row (hot); the hub rows
				-- keep its column empty. The whole row still takes the drag
				-- (11.23): the grip only shows where to
				-- (hot is the part's own Entered / Exited; the row the model
				-- has the mouse over (m.rowOver, kept through a drag and its
				-- end, controls.rowDragEnd) corrects it: a part made again by
				-- a redraw starts unlit though the mouse is on it, and a part
				-- left lit by a drag that ended over another row is not)
				local over = type(m.rowOver) == "table" and m.rowOver or nil
				if over and over.group == g.id and over.stop == stopId then hot = true
				elseif over then hot = false end
				local gripPath = stopId and section.icon("grip") or nil
				local grip = gripPath and builtin.ImageView{ meta = { class = "bhp-grip, " .. (hot and "bhp-grip-on" or "bhp-grip-off") },
					path = gripPath, scaling = AUTOFIT }
					or builtin.Component{ meta = { class = "bhp-grip-none" }, mouseTransparent = true, layout = hbox({}) }
				rec.grip, rec.gripHot = gripPath ~= nil, gripPath ~= nil and hot == true or nil
				-- the number as the map's badge (spec 3.6, 11.24): the
				-- group's colour, not darker (the list is the group's own
				-- section); the hub rows' H on the neutral ground. As wide
				-- as the number column was (section.NUM), so the row and
				-- the name's room stay
				-- an excluded stop a line runs through: its number kept, no
				-- badge (the map shows no excluded stop; spec 11.24), the
				-- badge's room kept
				local badge = noBadge and builtin.Component{ meta = { class = "bhp-badge-none" }, mouseTransparent = true,
					layout = hbox({}) }
					-- the plan's hub stop as a row: the hub rows' H, as its
					-- mark on the map (its number still counted)
					or hubRow and numberBadge("H", nil)
					or numberBadge(num, stopId and model.groupRGB(g) or nil)
				-- (the name and its tags: lay, worked out above)
				local excl = word and tipText(word, "bhp-text, bhp-note, bhp-excl-tag, " .. B, T("BHP_EXCL_LINE_STOPS")) or nil
				if word then
					-- grey: the player need not act on it (AoM's rule, the
					-- kit's tf3-note); as large as the name, no frame
					rec.excl = { key = "BHP_TAG_EXCLUDED", text = word, tipKey = "BHP_EXCL_LINE_STOPS",
						tip = T("BHP_EXCL_LINE_STOPS"), lines = #lay.lines, room = lay.room, fontPx = F.body }
				end
				-- what the e2e reads (groups[].rows[].name): the name's room
				-- and lines, its width on one line and its room beside the
				-- tags, and whether the tags went under it
				-- the tags as drawn, and whether they begin with the grey
				-- dash of a value not read (item 7)
				rec.tag = { text = tag }
				-- the waiting people's cell (spec 3.6 11b): its text, "n" (a
				-- number), "dash" (not read, grey) or "none" (no number)
				wait = wait or { kind = "none" }
				rec.wait = { text = wait.text, kind = wait.kind, n = wait.n }
				rec.name = { room = lay.room, width = lay.width, beside = lay.beside, lines = #lay.lines,
					tagsBelow = lay.below, tagLines = lay.below and #lay.tagLines or nil, fontPx = F.body }
				local nameViews = {}
				for i, l in ipairs(lay.lines) do nameViews[i] = text(l, "bhp-text, " .. B) end
				local kids = { grip, badge }
				if lay.below then
					-- the tags' line under the name: the grey word, then the
					-- tags, wrapped in the name's room
					local tagKids = {}
					if excl then tagKids[#tagKids + 1] = excl end
					for li, l in ipairs(lay.tagLines) do
						if l ~= "" then tagKids[#tagKids + 1] = text(l, "bhp-text, " .. A) end
					end
					local tagLine = #lay.tagLines > 1 and col(tagKids, "bhp-name-lines")
						or builtin.Component{ meta = { class = "bhp-tags-below" }, layout = hbox(tagKids, #tagKids) }
					nameViews[#nameViews + 1] = tagLine
					kids[#kids + 1] = col(nameViews, "bhp-name-lines")
				else
					kids[#kids + 1] = #nameViews == 1 and nameViews[1] or col(nameViews, "bhp-name-lines")
					if excl then kids[#kids + 1] = excl end
					kids[#kids + 1] = text(tag, "bhp-text, " .. A)
				end
				kids[#kids + 1] = spacer()
				for _, k in ipairs({
					-- the waiting people, a column right-aligned (spec 3.6 11b)
					waitView(wait.text, wait.kind, waitTip),
					smallButton("locate stop", "locate", "o", function()
						-- a stop's: its disc kept after the mouse leaves the
						-- row (spec 3.6, 11.24, controls.rowLocate)
						if stopId then
							if controls.rowLocate(m, stopId, at) then refresh() end
						elseif target then
							-- the hub row's: the game's camera too (spec 11.29 3)
							controls.hubLocate(m, target, hubId, at)
							refresh()
						end
					end, { tooltip = T("BHP_TIP_STOPROW") }),
					-- right of the locate, as base's stop row has "Select
					-- Terminals" after its locate (line_manager_panel.tl
					-- 974-1100 [ソース]); one button for a row with two stops
					-- of the group's lines, which opens a small menu
					term.shown and TermButton{ tooltip = T("BHP_TIP_TERMINALS"), press = function(x, y)
						local had = m.jumpMark
						controls.terminalPress(m, g.id, termKey, nil, x, y)
						-- another row's: the row mark went (controls.markTouch)
						if had ~= nil and m.jumpMark == nil then refresh() end
					end }
						or builtin.Component{ meta = { class = "bhp-term-none" }, mouseTransparent = true, layout = hbox({}) },
				}) do kids[#kids + 1] = k end
				-- no ↑ ↓: a stop moves by a drag only (spec 3.6, 11.26 11a:
				-- drag and drop only); the e2e's move still calls
				-- controls.moveStop
				return kids
			end
			if not stopId then
				list[#list + 1] = srow(parts(), rowClass .. markClass, nil, nil, marked and markRef or nil)
				return
			end
			-- a stop's row is dragged too (StopRow, spec 11.23); the hub
			-- rows are not
			local markN = marked and mk.n or nil
			list[#list + 1] = StopRow{ group = g.id, stop = stopId,
				make = function(grabbed, ref, hot)
					-- (the taken row's ground after the mark's, so it wins:
					-- bhp.css.lua)
					return srow(parts(hot), rowClass .. markClass .. (grabbed and ", bhp-dnd-grabbed" or ""), nil, nil, ref)
				end,
				-- the marked row's ref for the scroll (scrollToCurrent);
				-- a part that showed it and now shows another stop drops it
				noteRef = function(ref, token)
					if markN then
						nodes.markStop = { ref = ref, token = token, m = m, n = markN }
					elseif type(nodes.markStop) == "table" and nodes.markStop.token == token then
						nodes.markStop = nil
					end
				end,
				grab = function(make) return controls.grabStop(m, g.id, stopId, make) end,
				place = function(data)
					local _, _, place = controls.dropCheck(m, data.group, data.stop, stopId)
					return place
				end,
				drop = function(data)
					local moved = controls.dropStop(m, data.group, data.stop, stopId, "mouse")
					if moved then refresh() end
					return moved
				end,
				-- the mouse over the row: the stop's range on the map and the
				-- ground (spec 3.6, 11.24); the hub, turn-back and order rows
				-- have none (as the hub's marks on the lines tab)
				-- (the hub's stop as a row: no range of its own, but the leave
				-- of what its part hovered before a redraw gave it the hub)
				-- (an excluded stop's row the same: the map draws no excluded
				-- stop, so no range of it either)
				hover = function(on, dragging, token)
					if (hubRow or noBadge) and on then return end
					if controls.rowHover(m, g.id, stopId, on, hoverZone, dragging, token) then refresh() end
				end,
				-- the stop under the mouse during a drag (other: the one
				-- dropped here, which now stands in this row)
				-- (the hub's stop as a row: no range at a drag's end over it)
				over = function(on, other, token)
					local id = other or stopId
					-- over the hub's or an excluded stop: over no row with a
					-- range
					local st = planMod.stop(m.state, id)
					if id == planStopHub or (st and st.excluded) then
						if on then m.rowOver = nil end
						return
					end
					controls.rowOver(m, g.id, id, on, token)
				end,
				follows = function(token) return controls.rowFollows(m, stopId, token) end,
				follow = function(token)
					-- now the hub's stop: what the part hovered is left
					if hubRow or noBadge then
						-- (the row it was over is this part's: over no row now)
						if type(m.rowOver) == "table" and m.rowOver.token == token then m.rowOver = nil end
						controls.rowHover(m, g.id, stopId, false, hoverZone, false, token)
					elseif controls.rowFollow(m, g.id, stopId, token, hoverZone) then refresh() end
				end,
				dragEnd = function()
					if controls.rowDragEnd(m, hoverZone) then refresh() end
				end }
		end
		local function tags(base, noRoad)
			if noRoad then return (base ~= "" and (base .. " · ") or "") .. T("BHP_TAG_NOROAD") end
			return base
		end
		-- the column's cell right of the order row's button, and the
		-- buttons' room after it (a stop row's locate; no ↑ ↓ since 11a), so the
		-- total stands under the column (spec 3.6 11b 6, provisional)
		-- (one part, its own gaps the stop rows' tight one: the order row's
		-- are wider)
		local function totalCells()
			return builtin.Component{ meta = { class = "bhp-wait-tail" }, layout = hbox({
				waitView(wc.total, type(wr.total) == "number" and "n" or "dash", T("BHP_TIP_WAIT_TOTAL")),
				builtin.Component{ meta = { class = "bhp-wait-after" }, layout = hbox({}) } }) }
		end
		if orders[1] then
			-- the hub once, at the head (spec 3.6 11b 2): a loop's list no
			-- longer ends with it again
			-- (a group's own first stop is not the hub: no H badge, its room
			-- kept, as an excluded stop's row; the hub's H is its own row)
			stopRow("H", lineHead.name, tags(g.start and "" or T("BHP_TAG_HUB"), info.hubNoRoad), g.start and lineHead or hub,
				nil, g.start ~= nil,
				nil, nil, waitOf(1))
			waypointRows(model.HUB_ROW)
			-- the rows' numbers as the game's 3D view numbers the line's
			-- stops (spec 11.29 1: the hub H, the next 2, waypoints counted;
			-- a changed group the numbers after its build), the map's
			-- badges the same (model.stopNumbers)
			local nums = model.listNumbers(m, g)
			for i, s in ipairs(orders[1]) do
				-- its waiting people in the column (spec 3.6 11b): not read
				-- (not on the game's line yet) the grey dash alone
				--
				local tag = s.phys and "" or T("BHP_TAG_PLANNED")
				stopRow(tostring(nums[s.id] or i), s.name, tags(tag, info.noRoad[s.id]), s, s.id, s.excluded == true,
					s.id == planStopHub, s.excluded == true and s.lineIn == true, waitOf(i + 1))
				waypointRows(s.id)
			end
			if not planMod.isLoop(g.kind) then
				-- the end of an out-and-back: the reverse arrow and a word
				-- (the "←" the sentence began with is not known to show)
				drawn[#drawn + 1] = { kind = "turn", grip = false }
				list[#list + 1] = srow({ gripNone(), text("", "bhp-text, bhp-num, " .. B), icon("reverse"),
					text(T("BHP_SEC_TURN_BACK"), "bhp-text, " .. A) }, "bhp-srow, bhp-srow-tight",
					T("BHP_SEC_TIP_TURN_BACK"), 4)
			end
			-- the order row, whatever the order (how "the
			-- line's order" differs from the automatic one was unclear): whose
			-- order the list shows (the game's line as it runs, moved by hand
			-- since, or the recommended one) and one button to the recommended
			-- order, the same words whatever the kind, not pressable when the order
			-- is the recommended one already; its tooltip says what the order
			-- is for the group's kind and that the game's line waits for
			-- Build lines (spec 3.6)
			-- the total of the waiting people under the column, in the order
			-- row (spec 3.6 11b 6); none when no row has a number (wc.total
			-- nil)
			local orderKind = planMod.orderKind(m.state, g)
			local word = T(orderKind == "game" and "BHP_ORDER_GAME" or orderKind == "hand" and "BHP_ORDER_HAND"
				or "BHP_ORDER_AUTO")
			local btnText = T("BHP_REORDER")
			-- on one line when it fits the list, else the button on a
			-- line of its own under the word, the total kept beside the
			-- word under the column (section.orderRowLayout,
			-- BHP-63: en's large text pushed the total past the list)
			local lay = section.orderRowLayout(word, btnText, F, wc.total and wc.width or nil)
			drawn[#drawn + 1] = { kind = "order", order = orderKind, grip = false, total = wr.total, totalText = wc.total,
				layout = { below = lay.below, width = lay.width, rowW = lay.rowW, buttonRowW = lay.buttonRowW,
					room = lay.room, lines = #lay.lines, inner = section.SUB_INNER, fontPx = F.annotation } }
			local reorderTip = T(planMod.isLoop(g.kind) and "BHP_TIP_REORDER_LOOP" or "BHP_TIP_REORDER_P2P")
			local autoButton = partsButton("auto order", { icon("sort"), btnText }, function()
				if controls.autoOrder(m, g.id) then refresh() end
			end, { enabled = orderKind ~= "auto" and controls.canAutoOrder(m, g.id), tooltip = reorderTip,
				textClass = "bhp-text, " .. A })
			-- the game shows no tooltip on a button that cannot be pressed
			-- ([計測]), so in the
			-- recommended order, where the button is grey, the word carries
			-- the tooltip that says what the recommended order is
			local wordTip = orderKind == "auto" and reorderTip or nil
			local function wordText(s)
				return builtin.TextView{ meta = { class = "bhp-text, " .. A, tooltip = wordTip }, text = tostring(s or "") }
			end
			local wordView
			if #lay.lines > 1 then
				local views = {}
				for i, l in ipairs(lay.lines) do views[i] = wordText(l) end
				wordView = col(views, "bhp-name-lines")
			else
				wordView = wordText(word)
			end
			local kids = { gripNone(), wordView }
			if not lay.below then kids[#kids + 1] = autoButton end
			kids[#kids + 1] = spacer()
			if wc.total then kids[#kids + 1] = totalCells() end
			list[#list + 1] = srow(kids, #lay.lines > 1 and "bhp-srow, bhp-srow-top" or nil)
			if lay.below then
				-- the button's line: under the word, the grip's column kept
				list[#list + 1] = srow({ gripNone(), autoButton })
			end
		else
			list[#list + 1] = text(T("BHP_NO_STOPS"), "bhp-text, " .. A)
		end
		return col(list, "bhp-card-sub")
	end

	-- a vehicle row's bar's classes: the band of its occupancy as the
	-- occupancy record's bars (model.recordBand: 0-79 positive, 80-94
	-- warning, 95 up negative), none when the count is not known
	local function vehBarClass(occ)
		local band = model.recordBand(occ)
		return "bhp-vehbar" .. (band and (", bhp-vehbar-" .. band) or "")
	end
	-- the open vehicle list of a group (k: the line row's, 0 for a group
	-- with no lines). A row: the name (a button: the vehicle's window,
	-- controls.openVehicleWindow), the bar, the occupancy, the age at
	-- the right end (the same value as the Line Manager's;
	-- read.vehicleAge, read by model.refreshLive, not here) and the camera's
	-- button. The names take what the list's widest occupancy and age leave
	-- (section.vehNameRoom, the font setting's sizes). What was drawn, for the
	-- e2e (m.vehRowsDrawn["<group>:<k>"])
	-- (a vehicle row's menu: defined below with the replace dialog's)
	local openVehMenu
	local function vehicleList(m, g, k, vs, tram, refresh)
		local list = {}
		m.vehRowsDrawn = m.vehRowsDrawn or {}
		local F = section.fonts(m.fontScale)
		local occs, ages, lifes, occW, ageW = {}, {}, {}, 0, 0
		for i, v in ipairs(vs) do
			-- an unknown count shows "-", not a wrong 0 % (BHP-2); an age
			-- not read "-"
			occs[i] = T("BHP_VEH_OCC", { pax = v.passengers or "-", cap = v.capacity or "-", pct = v.occ or "-" })
			-- (its text, tooltip and red past the lifespan: spec 11.67 2)
			lifes[i] = model.vehAge(m, v)
			ages[i] = lifes[i].text
			occW = math.max(occW, section.vehOccWidth(section.textWidth(occs[i], F.annotation)))
			ageW = math.max(ageW, section.textWidth(ages[i], F.annotation))
		end
		local room = section.vehNameRoom(occW, ageW)
		local drawn = { nameRoom = room, width = room + section.vehRowRest(occW, ageW), rows = {} }
		m.vehRowsDrawn[tostring(g.id) .. ":" .. tostring(k or 0)] = drawn
		-- the row a vehicle window's button opened the planner for
		-- (controls.markRow): in that list only, its first row of the
		-- vehicle, with the draw's one mark ref
		local mk = type(m.jumpMark) == "table" and m.jumpMark or nil
		local markVeh = mk and mk.kind == "vehicle" and mk.group == g.id and (mk.vehK or 0) == (k or 0)
			and not mk.drawn and mk.vehicle or nil
		if #vs == 0 then
			list[1] = text(T(tram and "BHP_NO_TRAMS" or "BHP_NO_VEHICLES"), "bhp-text, " .. A)
		else
			for i, v in ipairs(vs) do
				local name = section.fit(v.name, F.body, room)
				-- a name cut to its room (the large font leaves 28-78)
				-- says itself in full in the tooltip, so the row can
				-- still be told for which vehicle it is
				local winTip = T("BHP_TIP_VEH_WINDOW")
				if name ~= tostring(v.name or "") then
					winTip = (T("BHP_TIP_VEH_WINDOW_NAMED"):gsub("{name}", function() return tostring(v.name or "") end))
				end
				local ageClass = "bhp-text, " .. (lifes[i].reached and "negative, " or "") .. A
				local marked = markVeh ~= nil and v.entity == markVeh
				if marked then
					markVeh = nil
					mk.drawn, mk.via = true, "ref"
				end
				drawn.rows[i] = { entity = v.entity, name = name, occ = occs[i], age = ages[i], mark = marked or nil,
					band = model.recordBand(v.occ), nameButton = { class = "secondary", tooltip = winTip },
					reached = lifes[i].reached, ageClass = ageClass, ageTip = lifes[i].tip,
					-- (what the red was worked out from: the purchase and
					-- the lifespan in game ms, as read)
					purchase = type(v.life) == "table" and v.life.purchase or nil,
					lifespan = type(v.life) == "table" and v.life.lifespan or nil }
				-- (the mark's ref is this draw's, read now: lay is gone once
				-- the planner's body is drawn, before the BhpVehRow draws)
				local rowRef = marked and lay and lay.markRef or nil
				local function makeRow(nameRef)
				return srow({
					-- the name opens the vehicle's window:
					-- base's secondary frame, as the row's other button, since
					-- the row holds values (the occupancy's icon and number): a
					-- pressable thing beside a value wants a frame or
					-- a ground, so not
					-- a link's bare AccentLight word. The e2e's vehwindow
					-- presses it (m.pressDrawn "vehwin:<entity>")
					partsButton("vehicle window", { name }, function()
						local had = m.jumpMark
						controls.openVehicleWindow(react.fireEvent, m, v.entity)
						-- another row's: the row mark went (controls.markTouch)
						if had ~= nil and m.jumpMark == nil and refresh then refresh() end
					end, { tooltip = winTip, textClass = "bhp-text, bhp-vname, bhp-vnamew-" .. room .. ", " .. B,
						m = m, key = "vehwin:" .. tostring(v.entity), ref = nameRef }),
					-- the occupancy record's ground and bands
					-- (bhp.css.lua bhp-vehbar); no band for an
					-- unknown count
					builtin.ProgressBar{ meta = { class = vehBarClass(v.occ) },
						value = math.max(0, math.min(1, (v.occ or 0) / 100)), applyGradient = false },
					-- the occupancy icon before the numbers, as a line
					-- row's (the occupancy icon as elsewhere, no
					-- 人), a value: no border
					builtin.Component{ meta = { class = "bhp-value" },
						layout = hbox({ icon("occupancy", "bhp-vehocc-icon"), text(occs[i], "bhp-text, " .. A) }, 2) },
					spacer(),
					-- the age, a value: base's word "Age" (年数) in its
					-- tooltip, no border; with the lifespan shown, base's
					-- line window's lifespan words instead, red once
					-- reached (model.vehAge, spec 11.67 2)
					tipText(ages[i], ageClass, lifes[i].tip),
					-- follow it with the camera (the whole row was an
					-- invisible button); base's locate does the same
					-- (view_manager.tl:263-270)
					smallButton("follow vehicle", "locate", "o", function()
						pcall(api.gui.camera.followEntity, v.entity, true)
						-- the row mark of another row goes (controls.markTouch)
						if controls.markTouch(m, "followVehicle", nil, { vehicle = v.entity }) and refresh then refresh() end
					end, { tooltip = T(tram and "BHP_TIP_VEHROW_TRAM" or "BHP_TIP_VEHROW") }),
				}, "bhp-srow, bhp-srow-tight" .. (marked and ", bhp-row-mark" or ""), nil, nil, rowRef)
				end
				-- the row in a BhpVehRow, which takes the right button and
				-- opens the row's menu on its press (spec 11.72). The row is
				-- made by make, as a card's children are (the row's nodes are no
				-- parameter of the recipe), with the BhpVehRow's ref on the
				-- name's button: where the menu opens. opener: the same open
				-- for the e2e's vehmenu (m.vehMenuRows, by the vehicle)
				local gid, kk, entity = g.id, k or 0, v.entity
				local opener = { group = gid, k = kk, vehicle = entity }
				opener.open = function(x, y)
					-- (x, y given: the e2e's place; else the name's)
					if x == nil and type(opener.place) == "function" then x, y = opener.place() end
					return openVehMenu(m, gid, kk, entity, x, y, refresh, opener.rect)
				end
				m.vehMenuRows = m.vehMenuRows or {}
				if entity ~= nil then m.vehMenuRows[entity] = opener end
				list[#list + 1] = VehRow{ group = gid, k = kk, vehicle = entity, opener = opener,
					onRight = function(kind, evt, entry, x, y)
						controls.vehRowRight(m, gid, kk, entity, kind, evt, entry)
						if kind == "Pressed" then openVehMenu(m, gid, kk, entity, x, y, refresh, opener.rect) end
					end,
					make = makeRow }
			end
		end
		return col(list, "bhp-card-sub")
	end

	-- The occupancy record's field under line row k of a built group (spec
	-- 11.40 5-9). Its head: one line, the
	-- note's sentence (unread: grey "記録を読めません"; off: yellow "記録が止
	-- まっています…" 【仮】; stale, fresh, none: grey "まだ 1 周していません…")
	-- or else "記録 {n} 回" (n: model.recordRows' laps). Then per row of
	-- legs (perRow: model.recordLegsPerRow() at most, fewer while a leg's
	-- column would not hold its texts: section.recordPerRow, BHP-83): a
	-- row of the shares ("{p}%", grey "–" with none), a row of a stop's tag
	-- (the lines tab's number, H, "–"; its name the tooltip) and a leg's
	-- cell in turn (the bar in its band's colour; the full passes are not
	-- drawn, 2026-12-12), the row's last stop's tag at the
	-- end, and a row of the waiting people (the person icon in the key, a
	-- leg's first stop's average under its tag; the row's last stop's is
	-- under the next row's first tag, a loop's first stop again at the end
	-- has none). An out-and-back (rr.trip, S16): per leg's column the way
	-- out's bar over the way back's (the key "行き" over "帰り"), the way
	-- out's shares over the bars and the way back's under them, the waits
	-- the two calls' sum (their
	-- tooltip says so), "折り返し" by the far end's tag: in the empty column
	-- after it when its row has one, else on a line of its own under the
	-- field's last row, flush right (where that tag ends). blank
	-- (model.recordRows: a note but off): no bar filled,
	-- grey "–" for the shares and the waits.
	-- model.recordBars() "share" gives every leg cell of the field one
	-- width, what the row leaves a leg (section.recordLegWidth, BHP-87;
	-- the last row of several filled with empty cells, so its columns
	-- stand under the first's; an out-and-back's "折り返し" in one cell
	-- over all of them), "fixed" makes them
	-- section.REC_BAR_FIXED_W_PROVISIONAL wide. The first field drawn carries REC_REFS. What it drew goes to
	-- m.recFieldsDrawn["<group>:<k>"]: { group, k, line, bars, perRow (the
	-- legs a row it drew), cols, rows, note, head (its text), headClass,
	-- keyW, tagW, legW (a shared field's leg cell's width, BHP-87), refs
	-- (it carries REC_REFS), legs = { { col, dir, num,
	-- pct, band, text, full (its "{k}/{n}" or nil) } } (an out-and-back's
	-- way out then back of each column), tags = { labels in order }, waits
	-- = { { col, text } }, trip, turn ("cell" | "row": where "折り返し"
	-- went), texts (every text drawn, in order), at (model.now()) }.
	-- Returns the field and what it drew.
	local function recordField(m, g, k)
		local okR, rr = pcall(model.recordRows, m, g, k)
		if not okR then
			pcall(trace.add, "recordField", { group = g.id, k = k, error = tostring(rr) }, { level = "warn",
				merge = "recordField" })
			rr = nil
		end
		local failed = type(rr) ~= "table"
		rr = type(rr) == "table" and rr or {}
		local F = section.fonts(m.fontScale)
		local px = F.annotation
		local bars = model.recordBars()
		local fixed = bars == "fixed"
		local blank = rr.blank == true
		local refs = nil
		if lay and lay.rec and lay.recFree then
			refs = lay.rec
			lay.recFree = false
		end
		local function RR(key) return refs and refs[key] or nil end
		local cols = rr.cols or 0
		local trip = rr.trip == true
		local tagOf, legOf, backOf = {}, {}, {}
		for _, st in ipairs(rr.stops or {}) do
			if st.col and tagOf[st.col] == nil then tagOf[st.col] = st end
		end
		for _, lg in ipairs(rr.legs or {}) do
			if lg.col and lg.dir == "go" then legOf[lg.col] = lg end
			if lg.col and lg.dir == "back" and trip then backOf[lg.col] = lg end
		end
		-- the texts, worked out first: the columns' widths come from them
		local function pctText(lg) return (not blank and lg and lg.pct) and (tostring(lg.pct) .. "%") or section.NO_VALUE end
		local function waitText(st) return (not blank and st and st.wait) and present.thousands(st.wait) or section.NO_VALUE end
		local pctW, waitTexts = 0, {}
		for c = 1, cols do
			for _, lg in ipairs({ legOf[c] or false, backOf[c] or false }) do
				if lg then pctW = math.max(pctW, section.textWidth(pctText(lg), px)) end
			end
		end
		for _, st in ipairs(rr.stops or {}) do waitTexts[#waitTexts + 1] = waitText(st) end
		local goWord, backWord = T("BHP_REC_GO"), T("BHP_REC_BACK")
		local keyW = section.recordKeyWidth(px, trip and { goWord, backWord } or nil)
		local tagW = section.recordTagWidth(px, waitTexts)
		local per = model.recordLegsPerRow()
		-- (an out-and-back: "折り返し" over one empty column and its room
		-- too, section.recordTurnNeed: a wider key in some languages leaves
		-- the legs less)
		local needW = trip and math.max(pctW, section.recordTurnNeed(section.textWidth(T("BHP_REC_TURN"), px), tagW)) or pctW
		if not fixed then per = section.recordPerRow(per, keyW, tagW, needW) end
		local keyCls, tagCls = ", bhp-recw-" .. keyW, ", bhp-recw-" .. tagW
		-- the leg cells' width, one for the whole field whatever a cell
		-- holds (BHP-87: a shorter row's shares stood off their bars): what
		-- a row of per legs leaves a leg, or, a field of one row with fewer
		-- legs (not filled with empty cells), what its own legs leave them
		local legW = (not fixed) and section.recordLegWidth(cols > per and per or math.max(1, cols), keyW, tagW) or nil
		-- the head (spec 11.40 6-8; the order of the notes: model.recordRows)
		local head, headCls, headTip
		if failed then head, headCls = section.NO_VALUE, "bhp-note"
		elseif rr.note == "unread" then head, headCls = T("BHP_REC_UNREAD"), "bhp-note"
		elseif rr.note == "off" then head, headCls = T("BHP_REC_OFF"), "bhp-rec-warn"
		elseif rr.note ~= nil then head, headCls = T("BHP_REC_NONE"), "bhp-note"
		else
			head, headCls, headTip = T("BHP_REC_LAPS", { n = rr.laps or 0 }), nil, T("BHP_REC_LAPS_TIP")
		end
		local drawn = { group = g.id, k = k, line = rr.line, bars = bars, perRow = per, cols = cols, rows = 0,
			note = rr.note, head = head, headClass = headCls, keyW = keyW, tagW = tagW, refs = refs ~= nil, legs = {},
			tags = {}, waits = {}, trip = trip or nil, texts = { head }, at = model.now(), legW = legW }
		local waitTip = T(trip and "BHP_REC_WAIT_TIP_SUM" or "BHP_REC_WAIT_TIP")
		local rgb = model.groupRGB(g)
		local legClass = fixed and "bhp-recleg-fixed" or ("bhp-recleg, bhp-reclegw-" .. legW)
		local function empty(class, ref) return withRef(ref, builtin.Component, { meta = { class = class }, layout = hbox({}) }) end
		local function tag(st, ref)
			local label = st and st.num or section.NO_VALUE
			drawn.tags[#drawn.tags + 1] = label
			local numbered = label ~= "H" and label ~= section.NO_VALUE
			local tip = st and st.name or nil
			-- (the name on the badge's number only: the part that takes the
			-- mouse, numberBadge)
			return withRef(ref, builtin.Component, { meta = { class = "bhp-rectag" .. tagCls },
				layout = hbox({ (numberBadge(label, numbered and rgb or nil, nil, tip)) }, 1) })
		end
		-- a leg's bar. The full passes' "{k}/{n}" that stood after it is
		-- not drawn (asked what to read from it: nothing, so
		-- it goes): it led to no action and narrowed the bar at large
		-- fonts; the record keeps its values (occlog), the e2e's rec too
		local function barLine(lg, ref)
			local pct = (not blank and lg) and lg.pct or nil
			local band = pct and model.recordBand(pct) or nil
			local cls = (fixed and "bhp-recbar-fixed" or "bhp-recbar") .. (band and (", bhp-recbar-" .. band) or "")
			local kids = { withRef(ref, builtin.ProgressBar, { meta = { class = cls },
				value = math.max(0, math.min(1, (pct or 0) / 100)), applyGradient = false }) }
			return kids
		end
		-- (row: the field's row, 1 the first; pos: the place in it)
		local function legDrawn(c, lg, dir, pt, row, pos)
			drawn.legs[#drawn.legs + 1] = { col = c, dir = dir, num = lg and lg.num or nil,
				pct = (not blank and lg) and lg.pct or nil, band = (not blank and lg) and lg.band or nil, text = pt,
				row = row, pos = pos }
		end
		-- a row of the shares: way "go" or "back"
		local function pctRow(c0, c1, which, RK)
			local kids = { empty("bhp-reckey" .. keyCls) }
			for c = c0, c1 do
				local i = c - c0 + 1
				local pt = pctText(which[c])
				drawn.texts[#drawn.texts + 1] = pt
				local first = which == legOf
				kids[#kids + 1] = empty("bhp-rectag-room" .. tagCls)
				kids[#kids + 1] = withRef(first and RK("pct", i) or nil, builtin.Component, { meta = { class = legClass },
					layout = hbox({ withRef(first and RK("pcttext", i) or nil, builtin.TextView, { meta = { class =
						"bhp-text, bhp-recpct, " .. A .. (pt == section.NO_VALUE and ", bhp-note" or "") }, text = pt }) }, 1) })
			end
			kids[#kids + 1] = empty("bhp-rectag-room" .. tagCls)
			return kids
		end
		-- (the head wraps: the notes' sentences run past the field at the
		-- medium and large fonts; its lines counted
		-- for the list's height)
		drawn.headLines = #section.wrapLines(head, px, section.SUB_INNER)
		local list = { builtin.TextView{ meta = { class = "bhp-rechead, " .. A .. (headCls and (", " .. headCls) or ""),
			tooltip = headTip }, text = head } }
		local c0 = 1
		while c0 <= cols do
			local c1 = math.min(cols, c0 + per - 1)
			local firstRow = c0 == 1
			local function R1(key) return firstRow and RR(key) or nil end
			-- this row's measured parts (rows past REC_REF_ROWS: none)
			local rowN = drawn.rows + 1
			local function RK(kind, i)
				if rowN > section.REC_REF_ROWS then return nil end
				return RR(section.recRefKey(rowN, kind, i))
			end
			local pctKids = pctRow(c0, c1, legOf, RK)
			local backKids = trip and pctRow(c0, c1, backOf, RK) or nil
			local keyKids = {}
			if trip then
				keyKids = { text(goWord, "bhp-text, bhp-reckey-word, " .. A), text(backWord, "bhp-text, bhp-reckey-word, " .. A) }
			end
			local barKids = { builtin.Component{ meta = { class = "bhp-reckey" .. keyCls },
				layout = builtin.BoxLayout{ orientation = V, children = keyKids } } }
			local waitKids = { builtin.Component{ meta = { class = "bhp-reckey" .. keyCls, tooltip = waitTip },
				layout = hbox({ icon("person", "bhp-reckey-icon") }, 1) } }
			local function waitCell(st)
				local t = waitText(st)
				drawn.waits[#drawn.waits + 1] = { col = st and st.col or nil, text = t }
				drawn.texts[#drawn.texts + 1] = t
				return builtin.Component{ meta = { class = "bhp-rectag-room" .. tagCls, tooltip = waitTip },
					layout = hbox({ text(t, "bhp-text, bhp-recwait, " .. A .. ((t == section.NO_VALUE) and ", bhp-note" or "")) }, 1) }
			end
			for c = c0, c1 do
				local i = c - c0 + 1
				local lg = legOf[c]
				barKids[#barKids + 1] = tag(tagOf[c], c == 1 and R1("rectag1") or nil)
				local kids = barLine(lg, RK("bar", i))
				legDrawn(c, lg, "go", pctText(lg), rowN, i)
				local cell
				if trip then
					local bk = backOf[c]
					local kidsB = barLine(bk, RK("back", i))
					legDrawn(c, bk, "back", pctText(bk), rowN, i)
					cell = builtin.BoxLayout{ orientation = V, children = {
						builtin.Component{ meta = { class = "bhp-recbarline" }, layout = hbox(kids, 2) },
						builtin.Component{ meta = { class = "bhp-recbarline" }, layout = hbox(kidsB, 2) } } }
				else
					cell = hbox(kids, 2)
				end
				barKids[#barKids + 1] = withRef(RK("leg", i), builtin.Component, { meta = { class = legClass }, layout = cell })
				waitKids[#waitKids + 1] = waitCell(tagOf[c])
				waitKids[#waitKids + 1] = empty(legClass)
			end
			-- the stop at the row's end (the next row starts with it again;
			-- its waiting people under that row's first tag)
			local endSt = tagOf[c1 + 1]
			barKids[#barKids + 1] = tag(endSt)
			if c1 == cols and endSt and not endSt.again then
				waitKids[#waitKids + 1] = waitCell(endSt)
			else
				waitKids[#waitKids + 1] = empty("bhp-rectag-room" .. tagCls)
			end
			-- a shorter last row of a shared field: empty cells after it,
			-- so its columns stand under the first row's
			-- (an out-and-back's far end: "折り返し" in the first of them)
			if not fixed and cols > per then
				-- (an out-and-back's "折り返し": one cell over all the empty
				-- columns and their rooms, as wide as they are together, so
				-- the word is not cut by one column's width (ja "折り返し" is
				-- wider than a column at the medium and large fonts) and the
				-- row stays as wide as the others; BHP-87)
				local spare = per - (c1 - c0 + 1)
				local turnHere = trip and c1 == cols and spare >= 1 and endSt and endSt.turn
				for j = c1 - c0 + 2, per do
					for _, kids in ipairs({ pctKids, barKids, waitKids, backKids or false }) do
						if kids and kids == barKids and turnHere then
							if j == c1 - c0 + 2 then
								local tt = T("BHP_REC_TURN")
								drawn.turn = "cell"
								drawn.texts[#drawn.texts + 1] = tt
								local spanW = spare * (legW + tagW) + (2 * spare - 1) * section.GAP_TIGHT
								kids[#kids + 1] = builtin.Component{ meta = { class = "bhp-recleg, bhp-reclegw-" .. spanW },
									layout = hbox({ text(tt, "bhp-text, bhp-recturn, " .. A) }, 1) }
							end
						elseif kids then
							kids[#kids + 1] = empty(legClass)
							kids[#kids + 1] = empty("bhp-rectag-room" .. tagCls)
						end
					end
				end
			end
			local rowClass = fixed and "bhp-recrow-fixed" or "bhp-recrow"
			list[#list + 1] = withRef(R1("recpctrow"), builtin.Component, { meta = { class = rowClass },
				layout = hbox(pctKids, #pctKids) })
			list[#list + 1] = withRef(RK("row"), builtin.Component, { meta = { class = rowClass },
				layout = hbox(barKids, #barKids) })
			if backKids then
				list[#list + 1] = builtin.Component{ meta = { class = rowClass }, layout = hbox(backKids, #backKids) }
			end
			list[#list + 1] = builtin.Component{ meta = { class = rowClass }, layout = hbox(waitKids, #waitKids) }
			drawn.rows = drawn.rows + 1
			c0 = c1 + 1
		end
		if trip and cols > 0 and drawn.turn == nil and tagOf[cols + 1] and tagOf[cols + 1].turn then
			-- no empty column after the far end (its row is full, or the
			-- field one row): under the last row, flush right
			local tt = T("BHP_REC_TURN")
			drawn.turn = "row"
			drawn.texts[#drawn.texts + 1] = tt
			list[#list + 1] = builtin.Component{ meta = { class = fixed and "bhp-recrow-fixed" or "bhp-recrow" },
				layout = hbox({ text(tt, "bhp-text, bhp-recturn-end, " .. A) }, 1) }
		end
		if cols == 0 and not failed then
			-- no stops read for the line: one dash under the head, no row
			-- (a part made is a part placed, BHP-67)
			list[2] = text(section.NO_VALUE, "bhp-text, bhp-note, " .. A)
		end
		m.recFieldsDrawn = type(m.recFieldsDrawn) == "table" and m.recFieldsDrawn or {}
		m.recFieldsDrawn[tostring(g.id) .. ":" .. tostring(k)] = drawn
		return col(list, "bhp-card-sub, bhp-rec", RR("rec")), drawn
	end

	-- "入れ替え" of line k (spec 3.7): base's confirmation dialog with the
	-- line, the number, the consist and the cost; "入れ替える" replaces. What
	-- it showed is kept for the e2e (state.lastBuy.dialog). When the dialog
	-- cannot be shown nothing is replaced and the foot says so.
	local function openReplaceDialog(m, gid, k, refresh)
		local g = planMod.group(m.state, gid)
		local d = g and model.replaceDialog(m, g, k)
		if not d then return end
		-- another group's replace: the row mark goes (controls.markTouch)
		if controls.markTouch(m, "replaceDialog", gid) then refresh() end
		local windows = nil
		pcall(function() windows = current.gameCtx.windowContainer:get():getApi() end)
		local shown = { n = d.n, label = d.label, cost = d.cost, costKind = d.costKind, text = d.text, line = d.line,
			group = gid, k = k, consist = d.consist, vehicles = d.vehicles, wire = d.wire }
		-- what the dialog says, readable before 入れ替える is pressed (spec
		-- 3.7: state.lastBuy.dialog); replaceLine keeps it with the items
		m.lastBuy = { action = "dialog", items = {}, dialog = shown }
		local ok = replaceDialog.open(windows, d, function()
			-- only on the window it was asked from (closing the planner closes
			-- the dialog too; this is the second guard)
			if not current or not current.opened or current.opened.m ~= m then return end
			controls.replaceLine(m, buildMod, gid, k, refresh, shown)
			refresh()
		end)
		if not ok then
			model.say(m, T("BHP_REPLACE_NODIALOG"), "lines", "fail")
			refresh()
		end
	end

	-- "この車両を買い替え" of a vehicle row's menu (spec 11.72): the line
	-- row's replace dialog for that one vehicle (model.replaceOneDialog); its
	-- "入れ替える" replaces it (model.replaceOne). What it showed is kept as
	-- the row's is (state.lastBuy.dialog). true when the dialog opened; when
	-- it cannot be shown nothing is replaced and the failures' dialog says so.
	local function openReplaceOneDialog(m, gid, k, entity, refresh)
		local g = planMod.group(m.state, gid)
		local d = g and model.replaceOneDialog(m, g, k, entity)
		if not d then return false end
		local windows = nil
		pcall(function() windows = current.gameCtx.windowContainer:get():getApi() end)
		local shown = { n = d.n, label = d.label, cost = d.cost, costKind = d.costKind, text = d.text, line = d.line,
			group = gid, k = k, consist = d.consist, vehicles = d.vehicles, wire = d.wire, one = true }
		m.lastBuy = { action = "dialog", items = {}, dialog = shown }
		local ok = replaceDialog.open(windows, d, function()
			-- only on the window it was asked from (as the line row's)
			if not current or not current.opened or current.opened.m ~= m then return end
			model.replaceOne(m, buildMod, gid, k, entity, refresh, shown)
			refresh()
		end)
		if not ok then
			model.say(m, T("BHP_REPLACE_NODIALOG"), "lines", "fail")
			refresh()
		end
		return ok == true
	end

	-- A vehicle row's right press (or the e2e's vehmenu): its menu
	-- (controls.openVehMenu) with what its lines need from the window: the
	-- planner's gameCtx (base's protected entities, vehmenu.protectedOf),
	-- the redraw, the replace dialog. true, or false and why.
	openVehMenu = function(m, gid, k, entity, x, y, refresh, rowRect)
		return controls.openVehMenu(m, gid, k, entity, x, y, {
			rowRect = rowRect,
			gameCtx = current and current.gameCtx or nil,
			refresh = refresh,
			buildMod = buildMod,
			replaceOne = function(g2, k2, e2) return openReplaceOneDialog(m, g2, k2, e2, refresh) end,
		})
	end

	-- Runs fn once the click or key now handled is over (a join, main
	-- thread): a window opened inside it would get that click too.
	local function afterClick(fn)
		react.enqueueJoin(guard.wrap("after a dialog's click", fn), "BhpPlanner:dialog")
	end
	local askFar, askSwitch

	-- A press that failed or did only part (model.say "fail" / "partial",
	-- m.dialog): base's dialog with its text and 閉じる, once for each
	-- (m.dialogShownSeq), on the window it was said in only. Whether it went
	-- up is kept for the e2e (m.dialog.shown, why).
	local function showDialog(m)
		local d = type(m) == "table" and m.dialog
		if type(d) ~= "table" or d.seq == m.dialogShownSeq then return end
		if not current or not current.opened or current.opened.m ~= m then return end
		m.dialogShownSeq = d.seq
		local windows = nil
		pcall(function() windows = current.gameCtx.windowContainer:get():getApi() end)
		local ok, why = replaceDialog.openNotice(windows, { title = d.title or T("BHP_CARD_TITLE"), text = d.text,
			close = T("BHP_DIALOG_CLOSE") }, function()
				afterClick(function()
					askFar(m)
					askSwitch(m)
				end)
			end)
		d.shown = ok == true
		d.why = (not ok) and why or nil
	end

	-- The question about a far depot that waits (model.askFar, spec 11.83),
	-- put to the player once: after a failure's dialog or a replace's is
	-- closed and nothing runs (each closing, each refresh and the window's
	-- step come here). Its planner gone: nothing is bought.
	askFar = function(m)
		local a = type(m) == "table" and m.farAsk
		if type(a) ~= "table" or a.asked then return end
		if not current or not current.opened or current.opened.m ~= m then
			model.farAnswer(m, "closed")
			return
		end
		if replaceDialog.noticeShown() or replaceDialog.shown() or model.isBusy(m) then return end
		a.asked = true
		local windows = nil
		pcall(function() windows = current.gameCtx.windowContainer:get():getApi() end)
		local ok, why = replaceDialog.openFar(windows, model.farDialog(m), function(yes)
			-- (only on the window it was asked from, as the replace's)
			local here = current and current.opened and current.opened.m == m
			model.farAnswer(m, here and (yes and "yes" or "no") or "closed")
		end, afterClick, function(index) bridge.showFarDepot(m, index) end)
		if not ok then model.farAnswer(m, "nodialog", why) end
	end

	-- The question before buses and trams are switched on running lines
	-- (model.askSwitch, spec 11.87), as the far depot's.
	askSwitch = function(m)
		local a = type(m) == "table" and m.switchAsk
		if type(a) ~= "table" or a.asked then return end
		if not current or not current.opened or current.opened.m ~= m then
			model.switchAnswer(m, "closed")
			return
		end
		if replaceDialog.noticeShown() or replaceDialog.shown() or model.isBusy(m) then return end
		a.asked = true
		local windows = nil
		pcall(function() windows = current.gameCtx.windowContainer:get():getApi() end)
		local ok, why = replaceDialog.openSwitch(windows, a.dialog, function(yes)
			local here = current and current.opened and current.opened.m == m
			model.switchAnswer(m, here and (yes and "yes" or "no") or "closed")
		end, afterClick)
		if not ok then model.switchAnswer(m, "nodialog", why) end
	end
	-- (what base keeps from being sold, for the switch's sales)
	kindswitch.env.protectedReader = function()
		local gameCtx = current and current.gameCtx
		return function() return vehmenu.protectedRead(gameCtx) end
	end

	-- i: the group's place in the list (its section's node ref, CARD_REFS)
	local function groupCard(m, g, refresh, i)
		local st = planMod.status(m.state, g)
		local stops = planMod.placedGroupStops(m.state, g.id)
		local n = #stops
		local current = g.id == m.state.current
		local mode = planMod.mode(g)
		local tram = mode == "tram"
		local children = {}
		-- a vehicle list's rows past its one child (the list's least height)
		local vehRows = 0
		-- the first row's buttons that cannot be pressed (segment's out),
		-- for the e2e's state
		local blockedOut = {}
		m.blockedDrawn = m.blockedDrawn or {}
		m.blockedDrawn[g.id] = blockedOut
		local pressOut = {}
		m.segPressDrawn = m.segPressDrawn or {}
		m.segPressDrawn[g.id] = pressOut
		-- the 両回りループ's mouse over (spec 11.28: the
		-- one-way streets on the map only while the mouse is on it), also
		-- for the e2e's kindhover
		local kindHoverFn = guard.wrap("hover kind loop", function(on)
			if controls.kindHover(m, g.id, on == true) then refresh() end
		end)
		m.kindHoverDrawn = m.kindHoverDrawn or {}
		m.kindHoverDrawn[g.id] = kindHoverFn
		-- the values the build would change, in orange (spec 3.6, 11.8,
		-- model.orange); ORANGE(k): the class to add to the value k's text
		local orange = {}
		for _, k in ipairs(model.orange(m, g)) do orange[k] = true end
		local function ORANGE(k) return orange[k] and ", bhp-changed" or "" end
		-- the first group's section carries the row refs (ROW1_REFS,
		-- layoutrect row1); R(k): part k's ref there, nil elsewhere
		local rowRefs = i == 1 and lay and lay.row1 or nil
		if rowRefs then m.row1Group = g.id end
		local function R(k) return rowRefs and rowRefs[k] or nil end

		-- 1. colour, name, then at the right end HUB, bus or tram, the kind
		-- and the stops, at one place in every section (spec 11.15, the
		-- mock's plan B: no heading row; the state is the frame's colour, its
		-- sentence the name's tooltip)
		local stopsButton = partsButton("stops", { icon("stops"),
			text(tostring(n), "bhp-text, " .. section.countClass(m.fontScale) .. ", " .. B .. ORANGE("stops")),
			icon(m.openStops[g.id] and "close" or "open") }, function()
			if controls.toggleStops(m, g.id) then refresh() end
		end, { tooltip = T(m.openStops[g.id] and "BHP_SEC_TIP_STOPS_CLOSE" or "BHP_SEC_TIP_STOPS_OPEN"), ref = R("stops") })
		-- the name as the heading's font, cut to what the row leaves
		-- (section.nameRoom: the row stays one line)
		-- the colour first: base's colour chooser
		-- (line_react_util.tl LineColorPicker, the colours of
		-- base's line window), showing the group's own colour (its line's,
		-- or the one chosen), not the palette's nearest. A colour chosen
		-- goes to a built group's lines at once (controls.setColor). No
		-- chooser (no colours read, no Vec3f): the square of before, in the
		-- palette's nearest. Which was drawn, for the e2e (state.groups[].swatch)
		m.swatchDrawn = m.swatchDrawn or {}
		local function swatch()
			local colors, now = chooserColor(m, g)
			if now then
				m.swatchDrawn[g.id] = "chooser"
				-- in the plain square's box (bhp-swatch: its size and
				-- margin), which the row centres as it centres the plain
				-- one; the chooser alone was put at the row's top, 6 UI
				-- above the name (BHP-47 [計測]: its node's cy 403.5,
				-- the plain square's and the name's 409.5)
				return withRef(R("swatch"), builtin.Component, { meta = { class = "bhp-swatch" }, layout = hbox({
					builtin.ColorChooserButton{ meta = { class = "bhp-swatch-pick",
						tooltip = T("Change Color"), enabled = controls.canSetColor(m, g.id) },
						colors = colors, color = now, resetButton = false, innerResetButton = false,
						onValueChange = guard.wrap("color group", function(c)
							if controls.setColor(m, buildMod, g.id, c) then refresh() end
						end) },
				}) })
			end
			m.swatchDrawn[g.id] = "plain"
			return withRef(R("swatch"), builtin.Component, { meta = { class = "bhp-swatch, bhp-c" .. g.color }, layout = hbox({}) })
		end
		local r1 = {
			swatch(),
			tipText(section.cardName(planMod.groupName(g), g.customName ~= nil, m.fontScale), "bhp-text, bhp-name, " .. HEAD,
				-- a cut name whole, a new or changed group's state, then its
				-- lines' names in the game; a built group's names alone (spec 11.39 9, 2026-12-12)
				model.nameTip(m, g), R("name")),
			spacer(R("spacer")),
			-- stops at the hub or not:
			-- the map's HUB tag as a small Button,
			-- bright while the lines stop at the hub, in base's disabled grey while
			-- not (bhp-hubbtn-off), pressable in both: a press switches it
			-- (controls.setNoHub)
			withRef(R("hub"), builtin.Button, { meta = { class = g.noHub and "bhp-hubbtn, bhp-hubbtn-off" or "bhp-hubbtn",
				tooltip = T("BHP_TIP_NOHUB") },
				content = text("HUB", (g.noHub and "bhp-hubbtn-text, bhp-hubbtn-text-off" or "bhp-hubbtn-text")
					.. (orange.noHub and ", bhp-hubbtn-text-changed" or "")),
				onClick = guard.wrap("click hub stop", function()
					if controls.setNoHub(m, g.id) then refresh() end
				end) }),
			-- bus or tram (per group, bus by default);
			-- also while vehicles run (the build switches them, spec 11.87); no
			-- bus with a tram-only stop in it (spec 11.75, model.modeRefused)
			segment("mode", mode, function(v) if controls.setMode(m, g.id, v) then refresh() end end,
				nil, nil, orange.mode, R("mode"), model.modeRefused(m, g),
				blockedOut, pressOut),
			-- the loop both ways grey while the first line runs on a one-way
			-- street (spec 11.28); both loops while the group
			-- is short of stops for one (spec 11.38, BHP-81): model.kindRefused
			segment("kind", g.kind, function(v) if controls.setKind(m, g.id, v) then refresh() end end,
				nil, nil, orange.kind, R("kind"), model.kindRefused(m, g),
				blockedOut, pressOut, { value = "loop", fn = kindHoverFn }),
			stopsButton,
		}
		children[#children + 1] = srow(r1, section.row1Class(m.fontScale), nil, nil, R("row1"))
		-- 2. the vehicles (spec 3.6, 11.11: the information right, the
		-- buttons left). A group with no lines: the planned number with
		-- - and + (no frequency: spec 11.39, no preview of it is needed).
		-- A group with lines: a row per line in the game (two both ways, each led
		-- by its direction): its vehicles, "1 編成増やす", "入れ替え", the Line
		-- Manager, then its frequency as the base line window has it (11.39) and
		-- its occupancy record's button (spec 11.66: the record's average; the
		-- vehicles' button's tooltip tells the average of the vehicles
		-- running now)
		local vs = model.liveVehicles(m, g)
		if not model.hasLineRows(g) then
			-- no line rows: nothing to put below (groups[].valuesBelow nil)
			if m.valuesBelowDrawn then m.valuesBelowDrawn[g.id] = nil end
			if m.valuesWidthDrawn then m.valuesWidthDrawn[g.id] = nil end
			local open = controls.vehiclesOpen(m, g.id, 0)
			-- the consist chosen and how many (or why none is bought), then
			-- what pressing does
			local vehTip = model.vehicleTip(m, g) .. "\n" .. T(open and "BHP_SEC_TIP_VEH_CLOSE" or "BHP_SEC_TIP_VEH_OPEN")
			children[#children + 1] = srow({
				partsButton("vehicles", { icon(tram and "tram" or "bus"),
					text(g.kind == "loop" and (tostring(g.veh) .. "×2") or tostring(g.veh), "bhp-text, " .. B .. ORANGE("veh")),
					icon(open and "close" or "open") }, function()
					if controls.toggleVehicles(m, g.id, 0) then refresh() end
				end, { tooltip = vehTip }),
				smallButton("vehicles minus", "minus", "-", function() if controls.vehMinus(m, g.id) then refresh() end end,
					{ enabled = controls.canVehMinus(m, g.id) }),
				smallButton("vehicles plus", "add", "+", function() if controls.vehPlus(m, g.id) then refresh() end end),
				-- (no length since spec 11.39 5: the km told
				-- nothing)
				spacer(),
			}, "bhp-srow, bhp-srow-tight", nil, 4, R("row2"))
			if open then
				children[#children + 1] = vehicleList(m, g, 0, vs, tram, refresh)
				vehRows = vehRows + math.max(1, #vs) - 1
			end
		else
			-- a line row's values go under its buttons when a row's
			-- estimate is past the card at the font setting's sizes, both
			-- rows of a loop both ways together (section.lineValuesWrap;
			-- by width, not "large only"); what
			-- was drawn, for the e2e's state (groups[].valuesBelow,
			-- valuesWidth)
			local lineRows = model.lineRows(m, g)
			local texts = {}
			local laneCol = section.laneColumn(T("BHP_SEC_DIR_CW"), T("BHP_SEC_DIR_CCW"), section.fonts(m.fontScale).body)
			for ri, r in ipairs(lineRows) do
				-- (the direction's icon, or its word where the icon cannot
				-- be drawn: laneIcon nil then)
				local laneIcon = r.lane and ("lane_" .. r.lane) or nil
				texts[ri] = {
					laneIcon = laneIcon and section.icon(laneIcon) and laneIcon or nil,
					lane = r.lane and T(r.lane == "cw" and "BHP_SEC_DIR_CW" or "BHP_SEC_DIR_CCW") or nil,
					laneCol = laneCol,
					-- (the lifespan's place, on every row while the game
					-- shows the lifespan: spec 11.67 3)
					lifeSlot = r.lifespanSlot == true or nil,
					-- (the record's number counted as "100%", the widest, and
					-- its "–" too, so a row does not go below and back as the
					-- number changes, spec 11.66)
					vehicles = tostring(r.vehicles),
					headway = r.frequency,
					occ = model.lineRecText(100),
				}
			end
			local valuesBelow, widest = section.lineValuesWrap(texts, m.fontScale)
			m.valuesBelowDrawn = m.valuesBelowDrawn or {}
			m.valuesBelowDrawn[g.id] = valuesBelow
			m.valuesWidthDrawn = m.valuesWidthDrawn or {}
			m.valuesWidthDrawn[g.id] = widest
			for ri, r in ipairs(lineRows) do
				local k, line = r.k, r.line
				local open = controls.vehiclesOpen(m, g.id, k)
				-- (every built line's row has the button, its vehicles sold
				-- or not: spec 11.66)
				local recOpen = controls.recordOpen(m, g.id, k)
				local mine = {}
				for _, v in ipairs(vs) do if v.k == k then mine[#mine + 1] = v end end
				-- the line's name in the game now (model.refreshLive reads it;
				-- the player may have renamed it), so the row can be matched
				-- with the line window and the Line Manager
				local name = model.lineName(m, line)
				local veh = ORANGE("veh")
				local row = {
					-- the direction (spec 3.6, 11.39: the
					-- directions as icons): the one-way loop's picture, mirrored for
					-- anticlockwise; its tooltip the direction and the line's name; the
					-- word as before where the icon cannot be drawn
					r.lane and laneHead(r, laneCol) or nil,
					-- the vehicles past their lifespan (spec 11.67 3)
					lifeSlot(r),
					-- the count; the average occupancy of the vehicles running
					-- now on its tooltip's first line (spec 11.66; none with
					-- no share read)
					partsButton("line vehicles", { icon(tram and "tram" or "bus"), text(tostring(r.vehicles), "bhp-text, " .. B .. veh),
						icon(open and "close" or "open") }, function()
						if controls.toggleVehicles(m, g.id, k) then refresh() end
					end, { tooltip = model.lineVehTip(r.occNow, open) }),
					-- base's own buttons' pictures (manager_window.tl 6534-6535:
					-- the base game's own pictures for the add button)
					-- not pressable: grey with the reason in the tooltip, a
					-- press doing nothing (partsButton's why, BHP-88)
					partsButton("add consist", { icon("copy", nil, r.add.disabled) or "+" }, function()
						controls.addConsist(m, buildMod, g.id, k, refresh)
						refresh()
					end, { class = "bhp-ew, secondary, bhp-add", enabled = not r.add.disabled, tooltip = model.addTip(m, g, r),
						why = r.add.disabled and model.addTip(m, g, r) or nil, m = m, key = "add:" .. g.id .. ":" .. k }),
					partsButton("replace consist", { icon("replace", nil, r.replace.disabled) or "R" }, function()
						openReplaceDialog(m, g.id, k, refresh)
					end, { class = "bhp-ew, secondary, bhp-replace", enabled = not r.replace.disabled,
						tooltip = model.replaceTip(m, g, r), why = r.replace.disabled and model.replaceTip(m, g, r) or nil,
						m = m, key = "replace:" .. g.id .. ":" .. k }),
					partsButton("line manager", { icon("manager") }, function()
						controls.openLineManager(react.fireEvent, m, g.id, k)
					end, { class = "bhp-ew, secondary, bhp-lm",
						-- the line's name alone, as the game has it (the
						-- line's real name; the icon says
						-- what it opens, as the train station mark's name
						-- alone, f7d2e54). Not through T: a name holds what
						-- the player typed ("{n}")
						tooltip = name
							or (r.lane and T("BHP_TIP_LM", { dir = T(r.lane == "cw" and "BHP_DIR_CW" or "BHP_DIR_CCW") }))
							or T("BHP_SEC_TIP_LM") }),
					spacer(),
					-- the base line window's value in seconds, "{n} 秒" or "--"
					-- (spec 11.39 6), its tooltip "運行頻度：…"
					-- (and under it the round and the average speed, spec
					-- 11.39 10)
					r.frequency and value("headway", r.frequency, r.frequencyTip or r.frequencyExact) or nil,
					-- the button of the line's occupancy record (spec 11.40
					-- 3, 11.66): its number the record's average, the
					-- same record the field shows ("–" grey while the field
					-- shows no values: not round once yet, the stops
					-- changed, not read); on every built line's row;
					-- secondary's frame, as a pressable thing beside values,
					-- the arrow down when closed, up when open
					partsButton("line record", { icon("occupancy"),
						text(r.recText, "bhp-text, " .. B .. (r.occRec == nil and ", bhp-note" or "")),
						icon(recOpen and "close" or "open") }, function()
						if controls.toggleRecord(m, g.id, k) then refresh() end
					end, { tooltip = model.lineRecTip(r.occRec, r.recLaps, recOpen) }),
				}
				if valuesBelow then
					-- a row past the card: the frequency and the
					-- occupancy on a line of their own, at the right as on
					-- one line (en large: they ran past
					-- the card's right edge)
					-- (a row with no values: no empty line under it; since
					-- spec 11.66 every built line's row has its record's
					-- button, so its line holds that at least)
					-- (its spacer made only for a line of values: one left
					-- out is a WARNING every frame, BHP-67)
					local top, below = {}, {}
					for i = 1, 7 do top[i] = row[i] end
					for i = 8, 9 do
						if row[i] ~= nil then below[#below + 1] = row[i] end
					end
					children[#children + 1] = srow(top, "bhp-srow, bhp-srow-tight", nil, 7, ri == 1 and R("row2") or nil)
					if #below > 0 then
						table.insert(below, 1, spacer())
						children[#children + 1] = srow(below, "bhp-srow, bhp-srow-tight, bhp-srow-values", nil, #below)
					end
				else
					children[#children + 1] = srow(row, "bhp-srow, bhp-srow-tight", nil, 9, ri == 1 and R("row2") or nil)
				end
				-- the occupancy record's field right under the row, over
				-- its vehicle list (spec 11.40 3)
				if recOpen then
					local field, fd = recordField(m, g, k)
					children[#children + 1] = field
					-- (its head, three rows a row of legs, four for an
					-- out-and-back, and its "折り返し" line)
					vehRows = vehRows + math.max(2, (fd.headLines or 1) + (fd.trip and 4 or 3) * fd.rows
						+ (fd.turn == "row" and 1 or 0)) - 1
				end
				if open then
					children[#children + 1] = vehicleList(m, g, k, mine, tram, refresh)
					vehRows = vehRows + math.max(1, #mine) - 1
				end
			end
		end
		-- the rows over an open stop list (a vehicle list counts its rows),
		-- for the list's least height (linesTab, section.listNeed)
		m.listAboveDrawn = m.listAboveDrawn or {}
		m.listAboveDrawn[g.id] = m.openStops[g.id] and (#children + vehRows) or nil
		if m.openStops[g.id] then children[#children + 1] = stopList(m, g, refresh) end

		-- the notes, under a line
		local notes = {}
		if tram then
			for _, nt in ipairs(tramNotes(m, g, st)) do
				-- the "could not be laid" row starts with the tram track icon
				-- when it can be drawn (section.ICON.track); one row made,
				-- not a plain one left out (BHP-67)
				local r
				if nt.icon and section.icon(nt.icon) then
					r = srow({ icon("alert", "warning"), icon(nt.icon, "warning"),
						text(nt[1], "bhp-text, warning, bhp-wrap2, " .. A) }, "bhp-srow, bhp-srow-tight", nt[2], 3)
				else
					r = note(nt[1], nt[2], nt[3])
				end
				notes[#notes + 1] = r
			end
		end
		-- stops whose way to the next is not on the streets (their legs are
		-- the straight line times route.DETOUR); the hub on no street is
		-- said as the hub's, not counted on the stops next to it (BHP-22)
		-- (model.routeNotes; spec 11.52: a tram group on 標準's legs without
		-- track their own yellow row, its switch to カスタム a grey one)
		local routeNotes = model.routeNotes(m, g)
		m.routeNotesDrawn = m.routeNotesDrawn or {}
		m.routeNotesDrawn[tostring(g.id)] = routeNotes
		for _, rn in ipairs(routeNotes) do
			if rn.warn then
				notes[#notes + 1] = note(rn.text, rn.tip, true)
			else
				local row = srow({ text(rn.text, "bhp-text, bhp-note, bhp-wrap, " .. A) }, "bhp-srow", rn.tip)
				-- (the mouse on the notice of a better way: the map draws it)
				if rn.hover then
					row = builtin.Component{ meta = { class = "bhp-srow", tooltip = rn.tip, localKey = "update",
						onMouseOver = guard.wrap("hover update notice", function(on)
							if controls.updateHover(m, g.id, on == true) then refresh() end
						end) }, layout = hbox({ text(rn.text, "bhp-text, bhp-note, bhp-wrap, " .. A) }) }
				end
				notes[#notes + 1] = row
			end
		end
		-- each line's problems in one short row of BHP's (spec 6.1, 11.50:
		-- one kind of warning, BHP's own), the
		-- base game's long sentence no more; a cut leg's row starts with the
		-- tram track icon, as "could not be laid" (one row made, BHP-67)
		local okN, lineNotes = pcall(model.lineNotes, m, g)
		if not okN then lineNotes = {} end
		m.lineNotesDrawn = m.lineNotesDrawn or {}
		m.lineNotesDrawn[tostring(g.id)] = lineNotes
		for _, ln in ipairs(lineNotes) do
			if ln.kind == "cut" and section.icon("track") then
				notes[#notes + 1] = srow({ icon("alert", "warning"), icon("track", "warning"),
					text(ln.text, "bhp-text, warning, bhp-wrap2, " .. A) }, "bhp-srow, bhp-srow-tight", ln.tip, 3)
			else
				notes[#notes + 1] = note(ln.text, ln.tip, true)
			end
		end
		if #notes > 0 then
			children[#children + 1] = builtin.Component{ meta = { class = "bhp-sep" }, layout = hbox({}) }
			for _, r in ipairs(notes) do children[#children + 1] = r end
		end
		-- what the card drew, for the e2e's state (cards; frame: the frame
		-- class drawn, not a copy of the status: spec 11.15 (7))
		local frame = (st == "new" or st == "changed") and st or "built"
		m.cardDrawn = m.cardDrawn or {}
		m.cardDrawn[g.id] = current and "current" or "plain"
		m.frameDrawn = m.frameDrawn or {}
		m.frameDrawn[g.id] = frame
		local ref = lay and lay.cards and lay.cards[i] or nil
		if ref then m.cardRefIndex[g.id] = i end
		return sectionOf(planMod.groupName(g), children, { current = current, group = g.id, frame = frame, onPick = function()
			if controls.setCurrent(m, g.id) then refresh() end
		end }, nil, ref)
	end

	-- a card of its own without a heading (the lines tab's yellow row)
	local function bareSection(cardChildren)
		return builtin.Component{ meta = { class = "bhp-section" }, layout = builtin.BoxLayout{ orientation = V,
			children = { col(cardChildren, "bhp-card") } } }
	end
	-- the bottom of a tab, out of its scroll: the tab's lines (rows) and its
	-- main button. No sentence of what was done last
	-- (model.say; a press running shows on its button, a failure in a
	-- dialog), so the height goes to the list above.
	-- tab: the tab it is the foot of (the e2e's ref, layoutrect)
	-- after: rows under the main button (the lines tab's consists)
	-- inScroll: the foot goes at the end of the group list (the whole side
	-- scrolls: an open stop list would get less than its least height,
	-- linesTab), as wide as the sections
	local function foot(m, rows, mainButton, tab, after, inScroll)
		local kids = {}
		for _, r in ipairs(rows) do kids[#kids + 1] = r end
		kids[#kids + 1] = mainButton
		for _, r in ipairs(after or {}) do kids[#kids + 1] = r end
		return col(kids, inScroll and "bhp-foot-col, bhp-foot-in" or "bhp-foot-col", layRef("foot", tab))
	end
	-- a tab's content: its sections in a ScrollArea, its foot under it.
	-- No horizontal bar (base's finance table, finances_table.tl:675): the
	-- sections are as wide as the scroll less its vertical bar's room
	-- (section.SCROLL_BAR), so nothing is left to scroll sideways (a
	-- horizontal scroll bar showed before)
	-- The column, the scroll and the foot are as tall as the side lets them
	-- (bhp.css.lua, BHP-34, BHP-35): in "cap" and "grow" the column
	-- and the scroll stretch (bhp-tab, bhp-groups), in the e2e's "fixed" the scroll gets
	-- its height in a StyleSheet (bhp-groups-fixed). tab: whose body it is
	-- (the e2e's refs go on the shown tab's only).
	-- onScroll only counts (m.scrollSeen, the e2e's layoutrect; and the
	-- mouse trace, to set it beside the wheel's events: BHP-44):
	-- whether the wheel reaches the list is read in the player's game with
	-- no command that changes it (BHP-35). base's ScrollAreaParam has onScroll
	-- : function(Vec2i, Vec2i), no return (builtin.d.tl:757) [ソース], so the
	-- engine takes nothing back from it; base itself sets none, and what
	-- the two vectors hold is not on record [推測]: both are kept as given.
	-- No redraw; the wall clock only (os.time, when it came: the player
	-- says when the wheel was turned)
	-- footNode nil: the foot is in cards (foot's inScroll)
	local function tabBody(m, cards, footNode, tab)
		local hOff = nil
		pcall(function() hOff = builtin.type.ScrollBarPolicy.AlwaysOff end)
		local fixed = lay and lay.side == "fixed"
		local onScroll = guard.wrap("scroll " .. tostring(tab), function(a, b)
			local function xy(v)
				local ok, r = pcall(function() return { x = v.x, y = v.y } end)
				return ok and r or nil
			end
			local seen = m.scrollSeen or { n = 0 }
			seen.n = seen.n + 1
			local e = mousetrace.scroll(tab, xy(a), xy(b))
			seen.last = { a = xy(a), b = xy(b), tab = tab, draw = m.plannerDraws, at = e.at, seq = e.seq }
			m.scrollSeen = seen
		end)
		return col({
			withRef(layRef("scroll", tab), builtin.ScrollArea, { meta = { class = (lay and lay.classes or capClasses()).scroll,
				styleSheet = fixed and lay.sheets.scroll or nil }, content = col(cards, "bhp-col", layRef("content", tab)),
				horizontalPolicy = hOff, onScroll = onScroll }),
			footNode,
		}, (lay and lay.classes or capClasses()).tab, layRef("tab", tab))
	end

	------------------------------------------------------------------
	-- the stops tab
	------------------------------------------------------------------
	local function stopsTab(m, refresh)
		local cards = {}
		local st = m.state
		local n = model.planCounts(m)
		-- the options: a Segmented Control of the three, their numbers in
		-- the tooltips (the mock: "60%" and so on on the buttons)
		local buttons = {}
		for i, o in ipairs(m.options or {}) do
			local pct = math.floor(o.target * 100 + 0.5)
			local num = model.optionNumbers(m, o)
			buttons[#buttons + 1] = { meta = { tooltip = T("BHP_TIP_OPTION", { pct = pct, n = num.n,
				have = num.have, add = num.add, got = math.floor(o.share * 100 + 0.5) }) },
				content = text(tostring(pct) .. "%", "bhp-text, bhp-seg-word, " .. B) }
		end
		local optSeg = builtin.ToggleButtonGroup{ meta = { class = "bhp-seg, bhp-seg-option",
			enabled = controls.canChooseOption(m) }, buttons = buttons, selected = st.option or 1,
			onValueChange = guard.wrap("segment option", function(i)
				if controls.chooseOption(m, i) then refresh() end
			end) }
		-- stops placed by hand on the map (the ranges toggle's form)
		local adding = model.handMode(m) == "add"
		local addToggle = builtin.ToggleButton{ meta = { class = "bhp-solo", enabled = controls.canAdd(m) },
			content = builtin.Component{ layout = hbox({ icon("add", "bhp-bar-icon"),
				text(T("BHP_HAND_ADD"), "bhp-text, " .. A) }, 2) },
			value = adding and 1 or 0,
			onValueChange = guard.wrap("toggle add stops", function()
				if controls.setAddMode(m) then refresh() end
			end) }
		m.handToggleDrawn = { on = adding, enabled = controls.canAdd(m) }
		local lostRow = m.handLost and srow({ text(T("BHP_HAND_LOST", { n = m.handLost.n }), "bhp-text, bhp-note, bhp-wrap, " .. A) },
			"bhp-srow, bhp-srow-tight", nil, 1) or nil
		local marksRow = m.marksOff and srow({ text(T("BHP_MARKS_OFF", { n = m.marksOff.n }), "bhp-text, bhp-note, bhp-wrap, " .. A) },
			"bhp-srow, bhp-srow-tight", nil, 1) or nil
		cards[#cards + 1] = sectionOf(T("BHP_LAYOUT_HEAD"), compact({
			-- the coverage is shown beside the tabs (spec 11.14 (4)), not here
			srow({ optSeg, spacer(), addToggle }, nil, nil, 3),
			srow({
				value("stations", tostring(n.total), T("BHP_TIP_STOPS_USED")),
				tipText(T("BHP_STOPS_HAVE", { n = n.have }), "bhp-text, " .. A, T("BHP_TIP_STOPS_HAVE")),
				tipText(T("BHP_STOPS_ADD", { n = n.add }), "bhp-text, " .. A, T("BHP_TIP_STOPS_ADD")),
				n.move > 0 and tipText(T("BHP_STOPS_MOVE", { n = n.move }), "bhp-text, " .. A, T("BHP_TIP_STOPS_MOVE")) or nil,
				n.delete > 0 and tipText(T("BHP_STOPS_DELETE", { n = n.delete }), "bhp-text, " .. A, T("BHP_TIP_STOPS_DELETE")) or nil,
				-- no count of the stops gone from the game (m.gone): the
				-- words alone did not tell what it meant and the player
				-- cannot act on it; model.sync takes
				-- them out of the plan silently, the e2e reads m.gone
			}, nil, nil, 5),
			lostRow, marksRow,
		}, 4), nil, layRef("head", "stops"))
		-- the excluded stops, one row each: name, what it was, show it on
		-- the map, put it back (also its menu on the map)
		local ex = {}
		for _, s in ipairs(st.stops) do
			-- (not one to delete or moved: those have their own marks)
			if s.excluded and not s.erase and not s.from then ex[#ex + 1] = s end
		end
		m.excludedRowsDrawn = nil
		if #ex > 0 then
			local rows = {}
			-- the name as a stop's in the lines tab's list, at the font
			-- setting's sizes: never cut with "...", the tag under it when
			-- the whole name does not fit beside it (section.
			-- excludedRowLayout);
			-- what was drawn, for the e2e's state (excludedRows)
			local F = section.fonts(m.fontScale)
			local drawn = {}
			for _, s in ipairs(ex) do
				local id = s.id
				local tag = T(s.phys and "BHP_EX_EXISTING" or "BHP_EX_PLANNED")
				local lay = section.excludedRowLayout(s.name, tag, T("BHP_EX_BACK"), F)
				drawn[#drawn + 1] = { stop = id, room = lay.room, width = lay.width, beside = lay.beside,
					lines = #lay.lines, tagBelow = lay.below, fontPx = F.body, text = table.concat(lay.lines, "\n") }
				local nameViews = {}
				for i, l in ipairs(lay.lines) do nameViews[i] = text(l, "bhp-text, " .. B) end
				local tagView = text(tag, "bhp-text, " .. A)
				local nameNode
				if lay.below then
					nameViews[#nameViews + 1] = tagView
					nameNode, tagView = col(nameViews, "bhp-name-lines"), nil
				else
					nameNode = #nameViews == 1 and nameViews[1] or col(nameViews, "bhp-name-lines")
				end
				local backWhy = controls.restoreWhy(m, id)
				rows[#rows + 1] = srow({
					nameNode,
					spacer(),
					tagView,
					smallButton("locate excluded", "locate", "o", function()
						-- the game's camera too (spec 11.29 3)
						controls.exLocate(m, id)
						refresh()
					end, { tooltip = T("BHP_TIP_EX_LOCATE") }),
					partsButton("restore excluded", { T("BHP_EX_BACK") }, function()
						if controls.restoreStop(m, id) then refresh() end
					end, { tooltip = T("BHP_TIP_EX_BACK"), textClass = "bhp-text, " .. A,
						enabled = not model.editBlocked(m) and backWhy == nil, why = backWhy }),
				}, "bhp-srow, bhp-srow-tight", nil, 5)
			end
			m.excludedRowsDrawn = drawn
			cards[#cards + 1] = sectionOf(T("BHP_EXCLUDED", { n = #ex }), rows)
		end
		-- while it places: its label is the step (model.say "progress"),
		-- greyed
		local words, placeTip = controls.placeWords(m)
		local placeLabel = (m.progress and m.progress.button == "place") and m.progress.text or words
		m.buttonsDrawn = m.buttonsDrawn or {}
		m.buttonsDrawn.place = { label = placeLabel, enabled = controls.canPlace(m), tooltip = placeTip,
			progress = (m.progress and m.progress.button == "place") or nil }
		local place = partsButton("place stops", { icon("stations"), placeLabel }, function()
			controls.place(m, buildMod, refresh)
			refresh()
		end, { class = "bhp-wide, primary", enabled = controls.canPlace(m), tooltip = placeTip })
		return tabBody(m, cards, foot(m, {}, place, "stops"), "stops")
	end

	------------------------------------------------------------------
	-- the lines tab
	------------------------------------------------------------------
	local function hubCard(m, refresh)
		local hub = model.hub(m)
		local combo, value = {}, nil
		-- (a train station is no hub: not in the list)
		for i, c in ipairs(m.snap.hubs) do
			if controls.hubChoosable(c) then
				combo[#combo + 1] = comboItem(i, present.stationLabel(c.name, T("BHP_KIND_BUSSTN")))
				if c.id == hub.candId then value = i end
			end
		end
		if hub.stopId then
			combo[#combo + 1] = comboItem(0, hub.name .. " (" .. T("BHP_KIND_STOP") .. ")")
			value = 0
		end
		local item
		if #combo > 0 then
			item = builtin.ComboBox{ meta = { class = "bhp-hubsel" }, items = combo, value = value,
				onValueChange = guard.wrap("hub list", function(i)
					if controls.pickHubIndex(m, i) then refresh() end
				end) }
		else
			item = text(T(model.noHubWhy(m) and "BHP_NO_HUB_TRAMONLY" or "BHP_NO_HUB"), "bhp-text, bhp-wrap, " .. A)
		end
		return sectionOf(T("BHP_HUB"), { item }, nil, layRef("head", "lines"), nil, true)
	end

	-- The consist the planner buys of a kind (spec 3.5 6, 11.11): the kind's
	-- icon, then the one chosen. Buses: base's ComboBox of the consists running
	-- on the player's lines and those added (with none running, the quietest
	-- model on sale too, spec 11.59; model.refreshConsists) and the "+" that
	-- adds one (spec 11.85); its tooltip the whole
	-- text (a long one is cut in the box). An empty list: the box greyed
	-- (Meta.enabled, react.d.tl 97-107; base's ComboBox:disabled rules,
	-- builtin.css.lua 662, 729) [ソース] with its one sentence. Choosing buys
	-- nothing. Which way it opens is base's (no parameter in ComboBoxParam,
	-- builtin.d.tl 1035-1047; attach-above is the engine's) [ソース].
	-- Trams: a button that opens the consist window.
	-- first: the upper of the two (its margin over it, the mock's 12 px)
	-- inScroll: in the group list (foot's inScroll), as wide as a section
	-- The current group's kind (model.currentKind) is lit by a class on the
	-- row (spec 11.93): the icon's ground and the box's edge, so the box's
	-- own classes, which size it, are the same lit or not. Both stay
	-- pressable: "Build lines" buys for the other groups too
	-- (on the bridge: this function is at Lua's 200 locals)
	bridge.consistWin = require("hummer_bus_hub_planner::/gui/bus_hub_planner/consistwin.lua").make({ react = react, builtin = builtin,
		T = T, planner = function() return bridge.planner end, gameCtx = function() return current and current.gameCtx end })

	local consistRow
	do
	-- The buses' list
	local function busBox(m, refresh, inScroll)
		local c = m.consists and m.consists.bus
		local list = c and c.list or {}
		local items, value = {}, nil
		for i, row in ipairs(list) do
			items[#items + 1] = comboItem(i, row.label, "bhp-text, " .. B)
			if row.key == c.chosen then value = i end
		end
		if #items > 0 then
			-- (grey while nothing can be chosen, model.chooseConsist)
			local meta = { class = inScroll and "bhp-consist, bhp-consist-in" or "bhp-consist", tooltip = model.consistTip(m, "bus") }
			if model.editBlocked(m) then meta.enabled, meta.tooltip = false, T("BHP_TIP_BUSY") end
			return builtin.ComboBox{ meta = meta, items = items,
				value = value or 1, onValueChange = guard.wrap("consist bus", function(i)
					local row = list[i]
					-- (the list read again can move the chosen row: the same key
					-- is no choice of the player's)
					local now = m.consists and m.consists.bus
					if row and not (now and now.chosen == row.key)
						and controls.chooseConsist(m, "bus", row.key) then refresh() end
				end) }
		end
		local empty = model.consistText(m, "bus")
		return builtin.ComboBox{ meta = { class = inScroll and "bhp-consist, bhp-consist-in" or "bhp-consist",
			enabled = false, tooltip = empty },
			items = { comboItem(0, empty, "bhp-text, " .. B) }, value = 0 }
	end

	-- The trams' button: the chosen one's pictures, its name cut to the room
	-- left (the tooltip has it whole) and a pencil; the window's name with
	-- nothing to choose. It opens while something is bought too: there is
	-- something to compare, and the window refuses the choice by itself.
	local function tramBox(m, inScroll)
		local row = model.chosen(m, "tram")
		local room = section.consistButtonRoom(inScroll)
		local pics, used = {}, 0
		if row then
			pics, used = bridge.consistWin.pictures(row.sample or { models = row.models }, section.CONSIST_PIC, "bhp-consist-pic",
				section.CONSIST_PICS, m.fontScale)
		end
		local label = section.fit(row and row.label or T("BHP_PICK_OPEN"), section.fonts(m.fontScale).body,
			room - used - section.GAP_TIGHT - section.SMALL_ICON - (used > 0 and section.GAP_TIGHT or 0))
		local kids = {}
		if #pics > 0 then kids[1] = builtin.Component{ meta = { class = "bhp-consist-pics" }, layout = builtin.BoxLayout{ orientation = H, children = pics } } end
		kids[#kids + 1] = text(label, "bhp-text, " .. B)
		kids[#kids + 1] = spacer()
		kids[#kids + 1] = icon("rename", "bhp-consist-pencil")
		local press = guard.wrap("click consist window", function() bridge.consistWin.open() end)
		m.pressDrawn = m.pressDrawn or {}
		m.pressDrawn.consistwin = press
		return builtin.Button{ meta = { class = inScroll and "bhp-consist-open, bhp-consist-open-in" or "bhp-consist-open",
			tooltip = T("BHP_PICK_OPEN") .. (row and "\n" .. model.consistTip(m, "tram") or "") },
			content = builtin.Component{ meta = { class = inScroll and "bhp-consist-line, bhp-consist-line-in" or "bhp-consist-line" }, layout = hbox(kids) },
			onClick = press }
	end

	consistRow = function(m, kind, refresh, first, inScroll)
		-- with no depot: grey, what to do first in its tooltip; while
		-- something runs, disabled as the other buttons
		local plus = nil
		if kind == "bus" then
			local can, why = model.canAddConsist(m, kind)
			plus = smallButton("add consist " .. kind, "add", "+", function()
				controls.openConsistStore(m, kind, current and current.gameCtx)
				-- (the depots were looked for again)
				refresh()
			end, { enabled = can, tooltip = T("BHP_CONSIST_ADD_TIP"), m = m, key = "consistadd:" .. kind,
				why = why == "nodepot" and T("BHP_CONSIST_ADD_NODEPOT_BUS") or nil })
		end
		local class = "bhp-srow, bhp-consist-row" .. (first and ", bhp-consist-first" or "")
			.. (model.currentKind(m) == kind and ", bhp-consist-current" or "")
		local place = builtin.Component{ meta = { class = "bhp-consist-icon" }, layout = hbox({ icon(kind) }, 1) }
		-- keyed: the row "追加する車両" comes and goes over the two, and
		-- with no key the bus row took the part that was the tram row, its
		-- text with it (BHP-82; base keys against "taking another
		-- child's identity", vehicle_store_window.tl 3205)
		return srow({ place, kind == "bus" and busBox(m, refresh, inScroll) or tramBox(m, inScroll), plus }, class, nil, 3, nil, "consist-" .. kind)
	end
	end

	-- Whether the lines tab's whole side scrolls: an open stop list needs LIST_ROWS_MIN rows under its
	-- section's top (section.listNeed, the rows over it as groupCard
	-- counted them), the group list gives the side less the foot
	-- (section.listRoom; over, under: the foot's rows). The largest need of
	-- the open lists counts. m.sideScrollDrawn { whole, need, room, rows }.
	-- In the e2e's "fixed" layout the list's height is the one given.
	local function sideScrolls(m, over, under)
		local F = section.fonts(m.fontScale)
		local need, rows = nil, nil
		for _, g in ipairs(m.state.groups) do
			local above = m.listAboveDrawn and m.listAboveDrawn[g.id]
			if above then
				local n = section.listNeed(above, F)
				if not need or n > need then need, rows = n, above end
			end
		end
		local size = type(m.resize) == "table" and m.resize.layout or nil
		local sideH = size and size.sideH or section.sideHeight(geometry.HEIGHT)
		local room = section.listRoom(sideH, section.footHeight(F, over, under))
		if lay and lay.side == "fixed" and lay.sheets and lay.sheets.scroll then room = nil end
		local whole = need ~= nil and room ~= nil and need > room
		m.sideScrollDrawn = { whole = whole, need = need, room = room, rows = rows }
		return whole
	end

	local function linesTab(m, refresh)
		local cards = {}
		-- the game's lines changed and the plan has work a reading of them
		-- would lose (spec 11.82): said, with the button that reads them all
		-- the same. Without such work the window reads them by itself
		m.linesRowDrawn = nil
		if model.linesChanged(m) then
			local can = controls.canReread(m)
			m.linesRowDrawn = { enabled = can }
			cards[1] = bareSection({ srow({
				text(T("BHP_LINES_CHANGED"), "bhp-text, bhp-note, bhp-wrap, " .. A), spacer(),
				partsButton("reread lines", { T("BHP_LINES_REREAD") }, function()
					-- (in a join: the town is read on the main thread, after this
					-- press is done with the model it replaces)
					react.enqueueJoin(guard.wrap("reread BhpPlanner", function()
						local p = bridge.planner
						if p and p.reread then p.reread("button") end
					end), "BhpPlanner:reread")
				end, { tooltip = T("BHP_LINES_REREAD_TIP"), textClass = "bhp-text, " .. A, enabled = can }),
			}, "bhp-srow, bhp-srow-tight", nil, 3) })
		end
		cards[#cards + 1] = hubCard(m, refresh)
		-- the placed stops in no group: the player puts them in (the lines
		-- are theirs to arrange; nothing sorts them by itself)
		local loose = #model.unsorted(m)
		if loose > 0 then
			cards[#cards + 1] = bareSection({
				note(T("BHP_UNSORTED", { n = loose }), T("BHP_TIP_UNSORTED"), true),
				note(T("BHP_UNSORTED_HINT")),
			})
		end
		-- the buttons drawn with a press handler and the refused ones
		-- (partsButton's m and key), drawn anew with this tab
		m.pressDrawn, m.refusedDrawn = {}, {}
		-- the open vehicle lists' rows (vehicleList)
		m.vehRowsDrawn = {}
		-- the sections' node refs by group (scrollToCurrent, layoutrect)
		m.cardRefIndex = {}
		m.row1Group = nil
		m.listAboveDrawn = {}
		for i, g in ipairs(m.state.groups) do cards[#cards + 1] = groupCard(m, g, refresh, i) end
		-- what the build buys (shown, not pressable: no border); a kind with
		-- none is left out
		local rows = {}
		-- the tooltips name the consist bought (spec 3.5 4: "{consist} ×
		-- {n}", model.buyTip); its numbers stay white (orange is the
		-- sections' only)
		local buy = model.toBuy(m)
		if buy.bus + buy.tram > 0 then
			rows[#rows + 1] = srow({
				text(T("BHP_BUY"), "bhp-text, " .. A),
				buy.bus > 0 and value("bus", tostring(buy.bus), model.buyTip(m, "bus", buy.bus)) or nil,
				buy.tram > 0 and value("tram", tostring(buy.tram), model.buyTip(m, "tram", buy.tram)) or nil,
			}, nil, nil, 3)
		end
		-- (a built tram group whose track is cut is rebuilt, spec 4.5,
		-- 11.50; the set the button was drawn with: model.build tells a
		-- group whose cut was gone by the press)
		-- (and one with a better way, 11.89)
		local new, rebuild, relay, updates = model.buildCounts(m)
		m.relayDrawn, m.updatesDrawn = relay, updates
		-- the loops left out for want of stops (spec 11.38 2, BHP-81): the
		-- first one's name and reason instead of "変更はありません", every
		-- one's in the tooltip. A number's name is not cut (cut names are to
		-- be avoided, spec 3.4 4; one the player gave is, model.groupSentence):
		-- the sentence is short so that 「グループ 12」 fits at the large font,
		-- also CARD wide (bhp-wide-in; tests/run_game.lua checks the sum)
		local inScroll = sideScrolls(m, #rows, 2)
		local needLabel, needTip = model.needStops(m)
		-- the tram groups on 標準 left out (spec 4.5, 6.2, 11.51: a leg
		-- without track, or not asked yet), after the loops short of stops
		local blockLabel, blockTip = model.buildBlockNote(m)
		needLabel = needLabel or blockLabel
		if blockTip then needTip = needTip and (needTip .. "\n" .. blockTip) or blockTip end
		local label, tip
		if m.progress and m.progress.button == "build" then
			-- a build, + or 入れ替え running: the step, greyed (+ and
			-- 入れ替え are icons, so their steps show here)
			label = m.progress.text
		elseif new + rebuild == 0 and needLabel then
			-- before "作成済み" too (the coordinator, 2026-12-10: right after
			-- a build the player is told a group was left out)
			label, tip = needLabel, needTip
		elseif new + rebuild == 0 and model.builtLabel(m) then
			-- built: what it cost, until the next change
			label, tip = model.builtLabel(m), T("BHP_TIP_BUILD_NONE")
		elseif new + rebuild == 0 then
			label, tip = T("BHP_NOTHING"), T("BHP_TIP_BUILD_NONE")
		elseif planMod.unplacedInBuild(m.state) > 0 then
			-- a group with stops not placed yet (the stops tab places them)
			label = T("BHP_BUILD_PLACE_FIRST")
		elseif rebuild == 0 then
			label = T("BHP_BUILD_NEW", { new = new })
		elseif new == 0 then
			label = T("BHP_BUILD_REBUILD", { rebuild = rebuild })
		else
			label = T("BHP_BUILD", { new = new, rebuild = rebuild })
		end
		-- built others: the ones left out say why on the tooltip
		if new + rebuild > 0 and not (m.progress and m.progress.button == "build") then tip = needTip end
		m.buttonsDrawn = m.buttonsDrawn or {}
		-- (grey also while a far depot is asked about, spec 11.91)
		local canBuild = controls.canBuild(m) and not model.editBlocked(m)
		m.buttonsDrawn.build = { label = label, enabled = canBuild,
			progress = (m.progress and m.progress.button == "build") or nil, tooltip = tip }
		-- an open stop list's least height (section.listNeed, LIST_ROWS_MIN
		-- rows): when the group list under which the foot stays cannot give
		-- it, the whole side scrolls (the foot at the end of the list).
		-- What was worked out, for the e2e's state (sideScroll)
		-- not pressable with a reason (no group changed, a group left out):
		-- grey with it in the tooltip, a press doing nothing (partsButton's
		-- why, BHP-88). While a build, a purchase or the placing
		-- runs, disabled as before: its tooltip then would tell the
		-- reason of the plan, not of the wait
		local buildWhy = (not canBuild and not model.editBlocked(m)) and tip or nil
		m.buttonsDrawn.build.refused = buildWhy ~= nil or nil
		local buildButton = partsButton("build lines", { icon("lineplus", nil, buildWhy ~= nil), label }, function()
			controls.build(m, buildMod, refresh)
			refresh()
		end, { class = inScroll and "bhp-wide, bhp-wide-in, primary" or "bhp-wide, primary", enabled = canBuild,
			tooltip = tip, why = buildWhy, m = m, key = "build" })
		-- the consists bought, under the build button (spec 3.5 6: a little
		-- below the build button)
		local consists = { consistRow(m, "bus", refresh, true, inScroll), consistRow(m, "tram", refresh, false, inScroll) }
		local footNode = foot(m, rows, buildButton, "lines", consists, inScroll)
		if inScroll then
			cards[#cards + 1] = footNode
			footNode = nil
		end
		return tabBody(m, cards, footNode, "lines")
	end

	-- base's tabs, on top and to the left; the tab
	-- shown is the model's (m.tab), so a draw keeps it
	local NORTH = nil
	pcall(function() NORTH = builtin.type.TabOrientation.North end)
	-- The coverage and the people at the right end of the tabs' row, on
	-- both tabs (spec 11.14): shown, not pressable, so no border and no
	-- ground (a border or a ground reads as pressable); each with its tooltip,
	-- its name first. The numbers come from one count (model.coverage)
	settingsWin = settingsWin.make({ react = react, builtin = builtin, T = T, sectionOf = sectionOf,
		planner = function() return bridge.planner end, blocked = model.settingsBlocked, change = model.setSetting,
		gameCtx = function() return current and current.gameCtx end })
	bridge.openSettings = settingsWin.open
	bridge.closeSettings = settingsWin.close
	bridge.changeSetting = settingsWin.change
	local function coverRow(m)
		local c = model.coverage(m)
		local people, total = present.thousands(c.people), present.thousands(c.total)
		-- (without the two icons where they and the gear would run over the
		-- tabs: a long language at a larger font)
		local icons = section.coverIcons({ T("BHP_TAB_STOPS"), T("BHP_TAB_LINES") }, people, total,
			section.fonts(m.fontScale))
		return withRef(layRef("cover"), builtin.Component, { meta = { class = "bhp-cover" }, layout = hbox({
			builtin.Component{ meta = { class = "bhp-value", tooltip = T("BHP_TIP_COVER_PCT") },
				layout = hbox({ icons and icon("coverage", "bhp-cover-icon") or nil, text(tostring(c.pct) .. "%", "bhp-text, " .. B) }, 2) },
			builtin.Component{ meta = { class = "bhp-value", tooltip = T("BHP_TIP_COVER_PEOPLE") },
				layout = hbox({ icons and icon("people", "bhp-cover-icon") or nil,
					text(people .. "/" .. total, "bhp-text, " .. B) }, 2) },
			mapButton("settings", "gear", "...", settingsWin.open, T("BHP_SET_TITLE")),
		}, 3) })
	end
	local function sidePanel(m, refresh)
		local function tab(value, key, item, ref)
			return builtin.TabWidgetChild{ localKey = "bhpTab_" .. value, value = value,
				indicator = withRef(ref, builtin.TextView, { meta = { class = "font-scale-tab-widget-indicator" }, text = T(key) }),
				item = item }
		end
		-- as tall as the left column (bhp.css.lua, BHP-34, BHP-35):
		-- the classes of the layout drawn (lay.classes); the e2e's "fixed"
		-- gives the side and the tabs their heights in StyleSheets
		local fixed = lay and lay.side == "fixed"
		local cls = lay and lay.classes or capClasses()
		local tabs = withRef(layRef("tabs"), builtin.TabWidget, { meta = { class = cls.tabs,
			styleSheet = fixed and lay.sheets.tabs or nil }, orientation = NORTH, deselectAllowed = false,
			value = m.tab, tabs = {
				tab("stops", "BHP_TAB_STOPS", stopsTab(m, refresh), layRef("indStops")),
				tab("lines", "BHP_TAB_LINES", linesTab(m, refresh), layRef("indLines")),
			},
			onValueChange = guard.wrap("tab", function(v)
				if controls.setTab(m, v) then refresh() end
			end) })
		-- the coverage row over the tabs' row, at its right end (spec 11.14
		-- (6)): base lays one part over another so, the first child filling
		-- the layout (h, v = -1) and the other at a corner (the station
		-- window's terminal warning, station_group.tl:337-361 [ソース]); the
		-- map's zoom buttons lie over its Chart the same way. Whether the
		-- row lines up with the tabs and leaves them pressable is for the
		-- e2e's layoutrect and frame [推測]
		return col({ builtin.FloatingLayout{ children = {
			builtin.FloatingLayoutChild{ localKey = "tabs", h = -1, v = -1, item = tabs },
			builtin.FloatingLayoutChild{ localKey = "cover", h = 1, v = 0, item = coverRow(m) },
		} } }, cls.side, layRef("side"), fixed and lay.sheets.side or nil)
	end

	------------------------------------------------------------------
	-- the bars over and under the map, for both tabs (spec 11.26 4, 5a, 6;
	-- the legend mock's bars, the agreed ones):
	-- over it the ranges toggle (the stops tab; the lines tab keeps its
	-- place empty, so nothing moves with the tab) and the zoom at the
	-- right; under it the legend (swatches and short words, by tab) and
	-- Undo / Redo as icons at the right. No sentence of what the mouse does
	-- (each mark's tooltip ends with it), no display switch, no count of
	-- the stops and groups (the coverage beside the tabs is the summary,
	-- spec 11.14). What was drawn, for the e2e's state (m.barsDrawn)
	------------------------------------------------------------------
	local function barWidth(m)
		return type(m.resize) == "table" and m.resize.layout and m.resize.layout.underW or geometry.BASE_WIDTH
	end
	-- The field a group's name is typed in (model.startNameEdit): base's
	-- TextInputField as its FocusTextInputField sets it up (gui_react_util
	-- .tl 407-430, marked deprecated, so not called): focused when it
	-- appears, the text taken on Enter and when the focus goes, no clear
	-- button. A recipe of its own, so it has its node and its focus()
	-- once. q.edit: the opening (m.nameEdit's): its value stays the text it
	-- opened with, so a draw while the player types gives the field nothing
	-- new to show. The calls name the opening by its seq: one that comes
	-- after it ended does nothing but draw the bar again.
	local NameField = react.RegisterRecipe("BhpNameField", function(q)
		local ref = canRef and react.useNodeRef() or nil
		if react.onMount then
			react.onMount(guard.wrap("mount BhpNameField", function()
				local node = ref and ref:get() or nil
				if node then node:focus() end
			end))
		end
		local ok, out = guard.call("render BhpNameField", function()
			local m, seq = q.m, q.edit.seq
			-- (in a layout: a recipe's root must be one, BHP-1)
			return hbox({ withRef(ref, builtin.TextInputField, {
				meta = { class = B .. ", no-clear-button, " .. section.nameFieldClass(q.width) },
				value = q.edit.start,
				onTyping = guard.wrap("type group name", function(s) controls.renameTyped(m, seq, s) end),
				onValueChange = guard.wrap("name group", function(s)
					controls.renameDone(m, seq, s)
					q.refresh()
				end),
				onCancel = guard.wrap("cancel group name", function()
					controls.renameCancelled(m, seq)
					q.refresh()
				end),
				acceptOnFocusLoss = true,
				deselectOnFocusLost = false,
				maxLength = namestore.MAX,
			}) })
		end)
		if not ok then return errorView(out) end
		return out
	end)

	-- the lines tab's route bar (spec 3.9, 11.36): where the stops tab has
	-- the ranges, the current group's colour square and name, then "経路"
	-- and the switch "標準｜カスタム" (a tram group's too, spec 3.9 11.51: its
	-- 標準 grey with the reason while controls.routeBar's vanillaBlocked,
	-- BHP-61's grey button that does nothing). The square
	-- is a value, not the card's chooser (no border or
	-- ground). The name is never cut: past what the bar leaves it, it
	-- wraps (section.routeNameRoom). Right after it a pencil, whose press
	-- puts a field in the two's place (rb.nameEdit, NameField). While a
	-- build runs the switch is greyed and does nothing (spec 3.9; model.setRoute refuses it too).
	-- rb: controls.routeBar(m). nil when nothing is shown.
	local function routeBar(m, rb, refresh)
		if not rb.shown then return nil end
		local g = planMod.group(m.state, rb.group)
		if not g then return nil end
		local F = section.fonts(m.fontScale)
		local routeWord = T("BHP_ROUTE")
		local switchW = rb.switch and section.routeSwitchWidth({ T("BHP_ROUTE_VANILLA"), T("BHP_ROUTE_BHP") }, F.body, T)
			or nil
		local room = section.routeNameRoom(barWidth(m), section.textWidth(routeWord, F.annotation), switchW)
		local whole = tostring(planMod.groupName(g) or "")
		local lines = section.wrapLines(whole, F.annotation, room)
		local nameNode
		if rb.nameEdit then
			local width = section.nameFieldWidth(room)
			-- (keyed by the opening: another group's field is another node,
			-- with its own text and focus)
			nameNode = withRef(layRef("nameinput"), builtin.Component, { meta = { class = "bhp-route-name",
				localKey = "bhpName_" .. tostring(rb.nameEdit.seq) },
				layout = hbox({ NameField{ m = m, edit = rb.nameEdit, width = width, refresh = refresh } }) })
			m.routeBarDrawn.field = { width = width }
		else
			local views = {}
			for i, l in ipairs(lines) do views[i] = text(l, "bhp-text, bhp-route-text, " .. A) end
			nameNode = builtin.Component{ meta = { class = "bhp-route-name" }, layout = hbox({
				col(views, "bhp-route-words"),
				smallButton("rename group", "rename", "...", function()
					if controls.openRename(m) then refresh() end
				end, { tooltip = T("Rename"), enabled = controls.canRename(m), ref = layRef("rename") }),
			}) }
		end
		m.routeBarDrawn.name = { text = whole, lines = #lines, room = room, fontPx = F.annotation }
		-- the colour square in the section swatch's colour (spec 3.9 "操作中
		-- のグループの色見本" = the section's, 11.18; BHP-74): while the
		-- section draws base's chooser in the group's own colour, the
		-- square has that colour as its ground (a StyleSheet, as base's line
		-- list draws a line's colour, line_react_util.tl 538, and the
		-- badges here); a value, not a second chooser. Else, or with no
		-- StyleSheet, the palette's class as the section's plain square
		local _, _, own = chooserColor(m, g)
		local sheet, sheetWhy
		if own then sheet, sheetWhy = colourSheet("backgroundColor", { own[1], own[2], own[3], 1 }) end
		m.routeBarDrawn.swatch = { look = sheet and "sheet" or "class", rgb = sheet and { own[1], own[2], own[3] } or nil,
			color = g.color, why = sheetWhy and tostring(sheetWhy) or nil }
		return builtin.Component{ meta = { class = "bhp-route-bar" }, layout = hbox({
			builtin.Component{ meta = { class = sheet and "bhp-route-swatch" or "bhp-route-swatch, bhp-c" .. tostring(g.color),
				styleSheet = sheet }, layout = hbox({}) },
			nameNode,
			rb.switch and text(routeWord, "bhp-text, bhp-route-text, " .. A) or nil,
			-- (a tram group's 標準 grey with its reason, spec 3.9 11.51: BHP-61's
			-- grey button, a press doing nothing)
			rb.switch and segment("route", rb.mode, function(v)
				if controls.setRoute(m, g.id, "mode", v) then refresh() end
			end, nil, nil, nil, nil, rb.vanillaBlocked and { vanilla = rb.vanillaBlocked.tip or "" } or nil,
				nil, nil, nil, { off = not rb.enabled,
				-- (the grey 標準 pressed: model.setRoute refuses it and records
				-- route.set blocked, as the e2e's route; not while a build runs)
				onRefused = function(v)
					if v == "vanilla" and rb.vanillaBlocked and rb.enabled then controls.setRoute(m, g.id, "mode", v) end
				end }) or nil,
		}, 4) }
	end
	-- the weight rows over the map's top left, three while the current bus
	-- group is on "BHP", four for a tram group (spec 3.9, 11.36, 11.44; the
	-- mock's B, the tram mock's D): each the item's icon (its name and
	-- sentence in its tooltip, a value: no border) and its levels 無視・弱・中・強 as
	-- a Segmented Control of icons, each level's tooltip "{項目}: {段}" and the
	-- item's sentence (6.2). A press goes through controls.setRoute (an Undo
	-- step, the record's route.set). Greyed and doing nothing while a build
	-- runs. nil when not shown. What was drawn, for the e2e
	-- (m.weightRowsDrawn).
	local function weightRows(m, refresh)
		local rb = controls.routeBar(m)
		if not rb.rowsShown then
			m.weightRowsDrawn = nil
			return nil
		end
		local g = planMod.group(m.state, rb.group)
		local r = planMod.route(g)
		local rows, drawn = {}, {}
		for _, w in ipairs(rb.tram and section.TRAM_WEIGHT_ROWS or section.WEIGHT_ROWS) do
			local item = w.item
			-- (a track level not set: 無視)
			local level = item == "track" and weights.trackLevel(r) or r[item]
			local tips = {}
			for i, c in ipairs(section.SEG.level) do tips[i] = section.levelTip(T, w, c.value) end
			local label = builtin.Component{ meta = { class = "bhp-weight-item", tooltip = section.itemTip(T, w) },
				layout = hbox({ icon(w.icon, "bhp-weight-icon") or text(T(w.name), "bhp-text, " .. A) }) }
			rows[#rows + 1] = builtin.Component{ meta = { class = "bhp-weight-row" }, layout = hbox({ label,
				segment("level", level, function(v)
					if controls.setRoute(m, rb.group, item, v) then refresh() end
				end, nil, nil, nil, nil, nil, nil, nil, nil, { off = not rb.enabled, tips = tips }) }) }
			drawn[#drawn + 1] = { item = item, level = level, icon = section.icon(w.icon), tooltip = section.itemTip(T, w) }
		end
		m.weightRowsDrawn = drawn
		return col(rows, "bhp-weights")
	end
	-- what the mouse does on the map now (controls.guide), right of the
	-- ranges toggle: "what to do:" grey, what it does white
	local function guideBar(m)
		local texts = {}
		for i, k in ipairs(controls.guide(m)) do texts[i] = T(k) end
		if #texts == 0 then
			m.guideDrawn = nil
			return nil
		end
		local px = section.fonts(m.fontScale).annotation
		-- the bar less the toggle, the three map buttons and the gaps
		local room = section.guideRoom(barWidth(m), section.textWidth(T("BHP_RANGES"), px))
		local plan = section.guideRows(texts, px, room)
		m.guideDrawn = { texts = texts, rows = #plan.rows, width = plan.width, room = room }
		local rows = {}
		for r, list in ipairs(plan.rows) do
			local items = {}
			for k, i in ipairs(list) do
				local head, rest = section.guideParts(texts[i])
				items[k] = builtin.Component{ layout = hbox({ head and text(head, "bhp-text, bhp-note, " .. A) or nil,
					text(rest, "bhp-text, " .. A) }, 2) }
			end
			rows[r] = builtin.Component{ meta = { class = "bhp-guide-row" }, layout = hbox(items) }
		end
		return col(rows, "bhp-guide")
	end
	local function topBar(m, refresh)
		local onStops = m.tab == "stops"
		m.barsDrawn = m.barsDrawn or {}
		m.barsDrawn.top = { ranges = onStops and (m.showRanges and "on" or "off") or nil, zoom = { "in", "out", "fit" } }
		-- the route bar (spec 3.9) as drawn, for the e2e's state.routeBar
		local rb = controls.routeBar(m)
		m.routeBarDrawn = rb
		-- (the rows are drawn by the map, weightRows: none drawn now)
		if not rb.rowsShown then m.weightRowsDrawn = nil end
		local function fit()
			local pts = {}
			for _, b in ipairs(m.buildings) do pts[#pts + 1] = b end
			m.view = geometry.fit(pts)
			refresh()
		end
		return srow({
			-- One ToggleButton alone: the kit's solo toggle (its border while
			-- off), the coverage's picture and the word
			onStops and builtin.ToggleButton{ meta = { class = "bhp-solo", tooltip = T("BHP_TIP_RANGES") },
				content = builtin.Component{ layout = hbox({ icon("coverage", "bhp-bar-icon"),
					text(T("BHP_RANGES"), "bhp-text, " .. A) }, 2) },
				value = m.showRanges and 1 or 0,
				onValueChange = guard.wrap("toggle ranges", function()
					if controls.setRanges(m) then refresh() end
				end) } or nil,
			onStops and guideBar(m) or nil,
			-- the lines tab: the route bar in the ranges' place (spec 3.9)
			(not onStops) and routeBar(m, rb, refresh) or nil,
			spacer(),
			-- base's small buttons with icons (the section mock), here since
			-- spec 11.26 5a (they lay over the map's top right before)
			mapButton("zoom in", "add", "+", function() controls.zoom(m, 1); refresh() end, T("BHP_ZOOM_IN")),
			mapButton("zoom out", "minus", "-", function() controls.zoom(m, -1); refresh() end, T("BHP_ZOOM_OUT")),
			mapButton("zoom fit", "town", T("BHP_ZOOM_FIT"), fit, T("BHP_SEC_TIP_ZOOM_FIT")),
		}, "bhp-bar, bhp-bar-top, " .. section.barWClass(barWidth(m)), nil, 7, layRef("topbar"))
	end
	local function bottomBar(m, refresh)
		-- the legend's entries and its lines (legendPlan: the map took the
		-- second line's height already)
		local plan = legendPlan(m)
		local entries, keys = {}, {}
		local marks = {}
		-- (an entry hidden now keeps its place in the lines, legendPlan:
		-- entries[i] false, not drawn)
		local shownKeys, hiddenKeys = {}, {}
		for i, e in ipairs(plan.entries) do
			keys[i] = e.key
			if plan.hidden[e.key] then
				entries[i] = false
				hiddenKeys[#hiddenKeys + 1] = e.key
			else
				shownKeys[#shownKeys + 1] = e.key
				-- the excluded swatch's ×: base's window close icon (the kit's
				-- symbol_close_18) in the swatch's middle (the
				-- text × sat about 4.5 px low);
				-- the dark square stays as agreed
				local mk = e.icon and icon(e.icon, "bhp-legend-x") or nil
				if mk then marks[e.key] = { icon = section.icon(e.icon), class = "bhp-legend-x" } end
				-- the one-way swatch's yellow in its dark outline (item 4)
				local inner = e.inner and builtin.Component{ meta = { class = e.inner }, layout = hbox({}) } or nil
				if inner then marks[e.key] = { inner = e.inner } end
				local sw = builtin.Component{ meta = { class = e.swatch },
					layout = hbox(mk and { mk } or inner and { inner } or {}) }
				entries[i] = builtin.Component{ meta = { class = "bhp-legend-item" },
					layout = hbox({ sw, text(T(e.text), "bhp-text, " .. A) }, 2) }
			end
		end
		local undoLabel, redoLabel = planMod.undoLabel(m.history), planMod.redoLabel(m.history)
		-- Undo / Redo: icons only, what they take back in
		-- the tooltip, base's words in front (base.mo: "もとに戻す", "やり直す";
		-- spec 3.8)
		local undoTip = undoLabel and T("BHP_UNDO_WHAT", { what = undoLabel }) or T("BHP_UNDO")
		local redoTip = redoLabel and T("BHP_REDO_WHAT", { what = redoLabel }) or T("BHP_REDO")
		local canUndo, canRedo = controls.canUndo(m), controls.canRedo(m)
		m.barsDrawn = m.barsDrawn or {}
		m.barsDrawn.legend = shownKeys
		-- the entries whose room is kept but not drawn now (the one-way's
		-- while the mouse is off the 両回りループ)
		m.barsDrawn.legendHidden = hiddenKeys
		-- what each swatch has on it (the e2e's bars.legendMarks: by the
		-- entry's key, { icon, class })
		m.barsDrawn.legendMarks = marks
		m.barsDrawn.undo = { enabled = canUndo, tooltip = undoTip, icon = section.icon("undo") }
		m.barsDrawn.redo = { enabled = canRedo, tooltip = redoTip, icon = section.icon("redo") }
		-- the legend's lines (spec 3.3, 11.28 14 (c)):
		-- what does not fit beside Undo / Redo goes on a second line under
		-- the first, Undo / Redo stay at the first's right
		local first, second, row2Keys = {}, {}, {}
		for _, i in ipairs(plan.rows[1] or {}) do
			if entries[i] then first[#first + 1] = entries[i] end
		end
		for _, i in ipairs(plan.rows[2] or {}) do
			if entries[i] then
				second[#second + 1] = entries[i]
				row2Keys[#row2Keys + 1] = keys[i]
			end
		end
		m.barsDrawn.legendRows = #plan.rows
		m.barsDrawn.legendRow2 = row2Keys
		m.barsDrawn.legendWidth, m.barsDrawn.legendRoom, m.barsDrawn.legendExtra = plan.width, plan.room, plan.extra
		-- two lines by the plan, also when the second's only entry is hidden
		-- now (the map took its height already)
		local two = #plan.rows > 1
		local line1 = srow({
			withRef(layRef("legend"), builtin.Component, { meta = { class = "bhp-legend" }, layout = hbox(first) }),
			spacer(),
			smallButton("undo", "undo", T("BHP_UNDO"), function() controls.undo(m); refresh() end,
				{ enabled = canUndo, tooltip = undoTip }),
			smallButton("redo", "redo", T("BHP_REDO"), function() controls.redo(m); refresh() end,
				{ enabled = canRedo, tooltip = redoTip }),
		}, "bhp-bar, " .. (two and "" or "bhp-bar-bottom, ") .. section.barWClass(barWidth(m)), nil, 4,
			not two and layRef("bottombar") or nil)
		if not two then return line1 end
		return col({ line1,
			builtin.Component{ meta = { class = "bhp-legend-row2" }, layout = hbox({
				builtin.Component{ meta = { class = "bhp-legend" }, layout = hbox(second) } }) },
		}, "bhp-bar-two, bhp-bar-bottom", layRef("bottombar"))
	end

	------------------------------------------------------------------
	-- the lines read again under the open window (spec 11.82)
	------------------------------------------------------------------
	local linesWatch = {}

	-- The first live read of a model just read, for the window's open and for
	-- a read under it: the first draw shows this read's numbers
	-- (model.liveDraw).
	function linesWatch.firstLive(m)
		local okL, sig = guard.call("live " .. tostring(m.town), model.timedLive, m, buildMod)
		if okL then m.liveSig = sig end
		m.rowsAt, m.rowsReadAt = model.now(), model.now()
	end

	-- Reads the town again for the window that shows opened, whose model is
	-- replaced (model.reread): the window, its recipe and what they hold stay.
	-- by: "auto" or "button" (the e2e's command too). The model of before
	-- stays when it fails, told once; by itself it is not tried again for the
	-- same change. Returns whether it was read and why not. Main thread.
	function linesWatch.reread(opened, by, refresh)
		local old = type(opened) == "table" and opened.m or nil
		if not old then return false, "no planner" end
		if not controls.canReread(old) then return false, "busy" end
		-- (what is open over the window goes with the model it was opened
		-- from; by itself, none is: controls.rereadWait)
		model.settleName(old)
		terminal.close("planner")
		if replaceDialog.shown() and current then
			pcall(function() replaceDialog.close(current.gameCtx.windowContainer:get():getApi()) end)
		end
		local W = old.lineWatch
		local lines, before = W and W.changed or {}, #old.state.groups
		local watch = read.stopwatch and read.stopwatch() or function() return nil end
		local okM, n, why = pcall(model.reread, old)
		if not okM or not n then
			local err = tostring(okM and why or n)
			if W then W.failedKey, W.waiting = W.key, nil end
			read.log("reread:" .. err, "the lines were not read again, the planner stays as it was: " .. err, "warn",
				{ what = "model.reread", town = old.town, lines = lines, got = err })
			return false, err
		end
		clearZone()
		opened.m = n
		-- (the window's own recipe is not drawn again: its size is the new
		-- model's to read)
		if nodes.windowM == old then nodes.windowM = n end
		-- (the e2e's bridge looks the model up there; the next draw sets it
		-- again)
		if bridge.planner and bridge.planner.m == old then bridge.planner.m = n end
		-- (the loops through the hub are not turned here, model.reread)
		linesWatch.firstLive(n)
		local ms = watch()
		local W2 = n.lineWatch
		W2.rereads, W2.lastMs, W2.last = (W2.rereads or 0) + 1, ms and math.floor(ms * 10 + 0.5) / 10 or nil, by
		pcall(trace.add, "lines.reread", { by = by, lines = lines, ms = W2.lastMs, before = before,
			groups = #n.state.groups, steps = n.openSteps and (model.stepsOut(n.openSteps.steps)) or nil }, { level = "info" })
		refresh()
		return true
	end

	-- After a read of the lines: the town read again when they changed and
	-- nothing would be lost by it, once what it waits for is over. Returns
	-- whether it was.
	function linesWatch.step(opened, refresh, dragged)
		local m = opened.m
		local W = m.lineWatch
		if type(W) ~= "table" then return false end
		W.waiting = nil
		if not linewatch.due(W) or model.unbuilt(m) then return false end
		W.waiting = dragged and "rowDrag" or controls.rereadWait(m, replaceDialog.shown() ~= nil)
		if W.waiting then return false end
		return (linesWatch.reread(opened, "auto", refresh))
	end

	------------------------------------------------------------------
	-- the window
	------------------------------------------------------------------
	local Planner = react.RegisterRecipe("BhpPlanner", function(p)
		diag.mark("body BhpPlanner start")
		-- the first draw of a model, head to end (m.firstDraw, to the record
		-- from the main thread: model.timedLive); later draws take no clock
		local firstOf = type(p.opened) == "table" and type(p.opened.m) == "table" and p.opened.m.firstDraw == nil
			and p.opened.m or nil
		local firstAt = firstOf and read.clockNow and read.clockNow() or nil
		local parts = partsOf(p.parts)
		local rev = react.useState(0)
		-- refresh: something changed (the map works its lines out again);
		-- liveRefresh: the live numbers (on the map only the stops' and the
		-- waypoints' numbers, which the map's own key takes, linesKey)
		local function liveRefresh()
			-- (model.liveDraw: the line rows' numbers are drawn with it)
			local om = type(p.opened) == "table" and p.opened.m
			if om then om.drawAsked = true end
			rev:set(rev:old() + 1)
		end
		local function refresh()
			local om = type(p.opened) == "table" and p.opened.m
			if om then om.mapRev = (om.mapRev or 0) + 1 end
			liveRefresh()
			-- a failure said since (model.say): its dialog
			if om then
				pcall(showDialog, om)
				guard.call("ask far depot", askFar, om)
				guard.call("ask switch", askSwitch, om)
			end
			-- the base game's ways of what changed (model.prepareWays):
			-- asked in a join, on the main thread, then drawn
			if om and om.vanillaOn then
				pcall(react.enqueueJoin, guard.wrap("ways BhpPlanner", function()
					local asked = model.prepareWays(om)
					-- a tram group on 標準 the edit marked: switched to カスタム
					-- before the draw when the answer is noTrack (spec 11.52
					-- 2), its own ways asked then
					local okA, switched = pcall(model.applyAutoCustom, om)
					if okA and switched then
						model.prepareWays(om)
						asked = true
					end
					if asked then
						om.mapRev = (om.mapRev or 0) + 1
						liveRefresh()
					end
				end), "BhpPlanner:ways")
			end
		end
		-- the model open() made on the main thread (prepare): reading the town
		-- here, in the recipe body, would call the game from a worker thread
		local opened = type(p.opened) == "table" and p.opened or { serial = 0, error = "no model was handed to the window" }
		local m = opened.m
		-- the step and the unmount below read the current open through a
		-- ref: the window may stay mounted when open() replaces the town, and
		-- the engine may keep the first closures it was given
		local cur = react.useRef(nil)
		cur:set(opened)
		-- the planner's node, for the e2e's maprect (nodes above)
		local plannerRef = react.useSelfRef and react.useSelfRef() or nil
		nodes.planner, nodes.plannerM = plannerRef, m
		-- the columns' refs for the e2e's layoutrect (LAYOUT_REFS), the same
		-- number on every draw so the hooks keep their order
		local layRefs = {}
		if canRef then
			for _, k in ipairs(LAYOUT_REFS) do layRefs[k] = react.useNodeRef() end
		end
		nodes.lay, nodes.layM = layRefs, m
		-- the groups' sections' refs, by place in the list (CARD_REFS),
		-- as many on every draw
		local cardRefs = {}
		if canRef then
			for i = 1, CARD_REFS do cardRefs[i] = react.useNodeRef() end
		end
		nodes.cards, nodes.cardsM = cardRefs, m
		-- the top group's first row's parts and the row under it (ROW1_REFS,
		-- layoutrect row1, BHP-46), as many on every draw
		local rowRefs = {}
		if canRef then
			for _, k in ipairs(ROW1_REFS) do rowRefs[k] = react.useNodeRef() end
		end
		nodes.row1, nodes.row1M = rowRefs, m
		-- the first open occupancy field's parts (REC_REFS, layoutrect rec),
		-- as many on every draw
		local recRefs = {}
		if canRef then
			for _, k in ipairs(REC_REFS) do recRefs[k] = react.useNodeRef() end
		end
		nodes.rec, nodes.recM = recRefs, m
		-- the marked row (controls.markRow) when it is no stop row of its
		-- own recipe (a vehicle's, a group's own first stop): one ref on
		-- every draw, put on that row only (one widget a ref, as ROW1_REFS)
		local markRef = canRef and react.useNodeRef() or nil
		nodes.markRef, nodes.markRefM = markRef, m
		-- the vehicle numbers and the waiting people change while the game
		-- runs: read in a join (main thread). A full redraw every 2 s for
		-- nothing would cost frame time with many streets, so model.liveDraw
		-- says when one is due: at once for what is in liveSig (the map's
		-- stop numbers too, spec 11.45) and an open list, every 10 s at most
		-- for the line rows' frequency and occupancy alone (BHP-116)
		react.onStepTimer(guard.wrap("step BhpPlanner", function()
			if not (cur:get() and cur:get().m) then return end
			-- not while a stop row is dragged (spec 11.23): an open stop list
			-- is drawn again on every read, which makes its rows again and
			-- might end the drag; the next read after it draws
			if dragRunning(true) then
				controls.dndHeld(cur:get().m)
				model.goneWait(cur:get().m, "rowDrag")
				linesWatch.step(cur:get(), refresh, true)
				return
			end
			react.enqueueJoin(guard.wrap("live BhpPlanner", function()
				local lm = cur:get() and cur:get().m
				if not lm then return end
				local before = lm.liveSig
				lm.liveSig = model.timedLive(lm, buildMod, controls.rereadWait(lm, replaceDialog.shown() ~= nil))
				if model.asking(lm) then
					replaceDialog.settleAsks()
					askFar(lm)
					askSwitch(lm)
				end
				if linesWatch.step(cur:get(), refresh) then return end
				if model.liveDraw(lm, before) then liveRefresh() end
			end), "BhpPlanner:live")
		end), 2, false)
		-- base's store is asked for some steps after the open one is closed
		-- (consistadd.lua); counted here, sent on the main thread
		react.onStep(guard.wrap("step consist store", function()
			if consistadd.step() then react.enqueueJoin(guard.wrap("consist store", consistadd.fire), "BhpPlanner:store") end
		end))
		-- and base's own stores asked for meanwhile (BHP-141)
		if react.onEvent then
			for _, name in ipairs(consistadd.EVENTS) do
				react.onEvent(name, guard.wrap("event consist store", function(_, param) consistadd.heard(name, param) end))
			end
		end
		-- the content follows the window's size (resize.lua): the window
		-- read every POLL s on the main thread, a draw only when the size
		-- laid out changes
		react.onStepTimer(guard.wrap("step BhpPlanner size", function()
			if not (cur:get() and cur:get().m) then return end
			pcall(react.enqueueJoin, guard.wrap("size BhpPlanner", function()
				local lm = cur:get() and cur:get().m
				if not lm then return end
				-- only the play's layout: in the e2e's "grow" the cards make
				-- the window higher, and in a part alone the window is not the
				-- planner's (either would be read as a drag)
				if controls.layout().side ~= "cap" or parts ~= "all" then return end
				local win = resizeMod.windowPx(bridge.env.sizeById(WINDOW_ID), bridge.env.viewport())
				-- each reason once a window (read.log writes a key once a
				-- session: keyed "resize" alone, a failure after the first
				-- window's was never written); the open's
				-- serial, as the same e2e again gives the same text
				local function log(msg)
					read.log("resize " .. tostring(opened.serial) .. " " .. tostring(msg), msg, "debug")
				end
				-- the map's Chart now and its measure again (BHP-48:
				-- the Chart stretches with the window's edge with no draw;
				-- the map's step then draws at the size measured)
				local function chartNow() return bridge.chartNow(lm) end
				local function remeasure() bridge.measureDraw(lm) end
				if resizeMod.follow(lm, win, log, chartNow, remeasure) then liveRefresh() end
			end), "BhpPlanner:size")
		end), resizeMod.POLL, false)
		-- the remote probe's commands reach this window through the bridge.
		-- The mark is the open's serial number: a ref object comes from the
		-- engine and may differ between renders, and the same window recipe
		-- may stay mounted when open() replaces it with another town.
		local token = opened.serial
		bridge.setPlanner({ token = token, m = m, refresh = refresh, town = p.town, gameCtx = p.gameCtx,
			error = opened.error, parts = parts,
			reread = function(by) return linesWatch.reread(cur:get(), by, refresh) end })
		bridge.host(react, function() return p.gameCtx end)
		react.onUnmount(guard.wrap("unmount BhpPlanner", function()
			bridge.clearPlanner(cur:get() and cur:get().serial)
			-- a name being typed is taken when the window goes by another way
			-- than its close button (in a join: it is written to the save)
			local gone = cur:get() and cur:get().m
			if gone and gone.nameEdit then
				pcall(react.enqueueJoin, guard.wrap("name BhpPlanner closed", function() model.settleName(gone) end),
					"BhpPlanner:name")
			end
			-- a last poll, past the once-per-frame check: answers a close and
			-- writes that the window is gone (no host may be left to do it)
			pcall(react.enqueueJoin, guard.wrap("poll bridge closed", function() bridge.poll(nil, true) end),
				"BhpE2E:closed")
		end))
		if not m then
			diag.mark("body BhpPlanner end", "no model")
			return root({ text(T("BHP_OPEN_FAILED", { why = opened.error or "?" })) })
		end
		-- the window's own Lua time, without the map's (its recipe draws
		-- after this body), for the e2e state: a drag draws the map only
		local watch = stopwatch()
		-- the side's layout (controls.layout, BHP-34) and this draw's
		-- refs for the parts below; what was drawn, for layoutrect
		local lo = controls.layout()
		-- the size laid out (resize.lua; the base's until the window grows)
		if type(m.resize) ~= "table" then m.resize = resizeMod.new() end
		local size = m.resize.layout
		local classes = SIDE_CLASSES[lo.side] or SIDE_CLASSES.cap
		if classes == SIDE_CLASSES.cap then classes = capClasses(size.sideH) end
		lay = { refs = layRefs, cards = cardRefs, row1 = rowRefs, rec = recRefs, recFree = true, tab = m.tab, side = lo.side,
			sheets = {}, classes = classes, markRef = markRef }
		-- the row mark: gone with a change of the plan, its row found again
		-- by this draw (stopList, vehicleList)
		controls.markCheck(m)
		-- the occupancy fields this draw makes (recordField), for layoutrect
		m.recFieldsDrawn = {}
		local drawn = { side = lo.side, classes = { side = classes.side, tabs = classes.tabs, tab = classes.tab,
			scroll = classes.scroll }, size = { mapW = size.mapW, mapH = size.mapH, sideH = size.sideH, underW = size.underW } }
		if lo.side == "fixed" then
			local hs = section.fixedHeights(geometry.HEIGHT, lo.max, lo.scroll)
			drawn.heights = hs
			lay.sheets.side = sizeSheet(section.SIDE, hs.side, drawn)
			lay.sheets.tabs = sizeSheet(section.SIDE, hs.side, drawn)
			lay.sheets.scroll = sizeSheet(section.TAB_INNER, hs.scroll, drawn)
		end
		m.layoutDrawn = drawn
		local ok, body = guard.call("render BhpPlanner", function()
			-- only a part (the open command's parts): the group list, or the map
			if parts == "list" then return root({ sidePanel(m, refresh) }) end
			if parts ~= "all" then return root({ Map{ m = m, refresh = refresh, rev = rev:old(), parts = parts } }) end
			-- the map and the row under it on the left, the tabs on the right
			return root({ col({
				withRef(layRef("body"), builtin.Component, { meta = { class = "bhp-body" },
					layout = builtin.BoxLayout{ orientation = H, children = {
						col({ topBar(m, refresh), Map{ m = m, refresh = refresh, rev = rev:old(), parts = parts,
								weights = function() return weightRows(m, refresh) end },
							bottomBar(m, refresh) }, "bhp-left", layRef("left")),
						sidePanel(m, refresh) } } }),
			}, "bhp-col") })
		end)
		lay = nil
		-- the line rows' numbers as drawn (model.liveDraw); nil: no rows on
		-- the window (the stops tab, the map alone, the error)
		m.rowsDrawn = ok and m.tab == "lines" and (parts == "all" or parts == "list") and model.rowNumbers(m) or nil
		m.plannerMs = watch()
		m.plannerDraws = (m.plannerDraws or 0) + 1
		if firstOf == m then
			local t1 = firstAt and read.clockNow() or nil
			m.firstDraw = { ms = t1 and math.floor((t1 - firstAt) * 10000 + 0.5) / 10 or false, plannerMs = m.plannerMs }
		end
		diag.mark("body BhpPlanner end")
		if not ok then return errorView(body) end
		return body
	end)

	-- The open window: { serial, town, townName, gameCtx, onClose, opened,
	-- parts }, nil when none is open. Kept here, not in the window's params:
	-- addSingletonWindow gets an empty table, as the AoM window's does (base
	-- passes tables with gameCtx, game.tl, so this only rules a cause out).
	current = nil
	-- what is bought in base's store comes to the planner open by then
	consistadd.env.planner = function()
		local m = current and type(current.opened) == "table" and current.opened.m or nil
		local p = bridge.planner
		return m, p and p.m == m and p.refresh or nil
	end
	local serial = 0

	-- A wrapper recipe must give a builtin.Window back, so a failure inside
	-- it draws the error in a plain window (the bridge then hears nothing:
	-- the e2e open times out; the error is in the errors command and the
	-- log). initialX/Y put the window's anchor point (bhp.css.lua) at that
	-- fraction of the screen: base's entity windows pass 1/0 with anchor
	-- { 1, 0 } (top right), its mod manager 0.5. The town window, from
	-- whose section this opens, stands at the right edge, so the planner
	-- goes to the left edge, middle height (0 / 0.5, anchor { 0, 0.5 }):
	-- with 0.5 and the default top-left anchor its left edge sat at the
	-- centre and its right part under the town window.
	-- autoFocusOnBecomingVisible: as base's vehicle store opened from an
	-- entity window, so that where they still overlap (a high UI scale on
	-- a narrow screen) the planner, not the town window that was clicked,
	-- is in front. The content is a layout (see the header). The unit
	-- tests pass the open as params.
	local Window = react.RegisterWrapperRecipe("BhpWindow", builtin.Window, function(p)
		diag.mark("body BhpWindow start")
		-- the unit tests hand an open over as params; the game, { serial }
		local c = (type(p) == "table" and p.opened) and p or current or {}
		-- the window's own node for the e2e's layoutrect (BHP-35: did
		-- the window reach its maxSize). A hook, so made on every draw, the
		-- error window's too; base's wrapper recipes of builtin.Window use
		-- hooks (useRef, useState: construction.tl:3083, context_helper_
		-- react.tl:809) [ソース], whether useSelfRef gives the Window's node
		-- there is not on record [推測]: layoutrect checks it against
		-- byId.getSize. Guarded: an error here would fail the whole window
		-- (no planner, not even the error window), a price no read is worth
		local windowRef = nil
		if react.useSelfRef then
			local okR, r = pcall(react.useSelfRef)
			if okR then windowRef = r end
		end
		nodes.window, nodes.windowM = windowRef, type(c.opened) == "table" and c.opened.m or nil
		local onClose = guard.wrap("close BhpWindow", c.onClose)
		-- spike (windowmove.lua): each call kept with the window's size of
		-- that moment; nothing else is done with it
		local onMovedChange = guard.wrap("moved BhpWindow", function(pos)
			local e = windowMove.note(pos)
			-- the size and the time on the main thread (the call's thread
			-- is not on record; base's own callbacks only set a state)
			pcall(react.enqueueJoin, guard.wrap("moved BhpWindow size", function()
				local size, sizeWhy = bridge.env.sizeById(WINDOW_ID)
				local px = nil
				if type(size) == "table" then
					local okV, vp = pcall(bridge.env.viewport)
					px = resizeMod.windowPx(size, okV and vp or nil)
				end
				local okT, at = pcall(bridge.env.appTime)
				windowMove.fill(e, size, sizeWhy, px, okT and at or nil, function(msg) read.log("movedchange", msg, "debug") end)
			end), "BhpWindow:moved")
		end)
		-- which of build 40456's fields this build's WindowParam takes
		-- (BHP-99: 40444 takes neither, and one it does not take
		-- fails the whole window). Asked once a Lua state, at the first draw
		local caps = windowMove.caps(function() return api.gui.react.params.builtin.Window end,
			function(msg) read.log("windowcaps", msg, "warn") end)
		local parts = partsOf(c.parts)
		local ok, win = guard.call("render BhpWindow", function()
			local content
			if parts == "window" then
				-- the window and one text: no child recipe at all. The bridge
				-- hears of this window here, as the planner's body tells it
				local opened = type(c.opened) == "table" and c.opened or {}
				bridge.setPlanner({ token = opened.serial, m = opened.m, refresh = function() end, town = c.town,
					gameCtx = c.gameCtx, error = opened.error, parts = parts })
				content = root({ text("Bus Hub Planner: parts = window") })
			else
				content = root({ Planner{ town = c.town, gameCtx = c.gameCtx, opened = c.opened, parts = parts } })
			end
			-- resizable: the player asked to size the window (build 40456
			-- added the param; base's statistics window uses it). Its least
			-- and widest sizes are the CSS's (bhp.css.lua). On a build
			-- without it (40444) the window keeps the size of its content
			local params = { meta = { class = "bhp-window" }, id = WINDOW_ID,
				title = T("BHP_TITLE", { town = c.townName or "" }), closable = true, movable = true,
				onClose = onClose, content = content, initialX = 0, initialY = 0.5,
				autoFocusOnBecomingVisible = true }
			if caps.resizable then params.resizable = true end
			if caps.onMovedChange then params.onMovedChange = onMovedChange end
			return builtin.Window(params)
		end)
		diag.mark("body BhpWindow end", ok and "ok" or "failed")
		if ok then return win end
		-- placed and focused as the planner, so the error is not hidden
		-- behind the town window either
		return builtin.Window{ title = T("BHP_TITLE", { town = "" }), closable = true, onClose = onClose,
			content = errorView(win), initialX = 0, initialY = 0.5, autoFocusOnBecomingVisible = true }
	end)

	-- Reads the town for a new window (main thread): { serial, town, m } or
	-- { serial, town, error }.
	local function prepare(town)
		diag.mark("open: prepare start", "town " .. tostring(town))
		-- the setting (main thread), before the open's own entries
		pcall(trace.pollSetting, false)
		serial = serial + 1
		local opened = { serial = serial, town = town }
		-- a new window opens at the base size (the view is fitted to it)
		geometry.setSize(geometry.BASE_WIDTH, geometry.BASE_HEIGHT)
		-- (the times of the steps below: model.openTimes, the record's
		-- window.open)
		local function readWatch() return read.stopwatch and read.stopwatch() or function() return nil end end
		local times = {}
		local watch = readWatch()
		local ok, m, err = guard.call("open " .. tostring(town), model.open, town)
		times.openMs = watch()
		if ok and m then
			opened.m = m
			m.resize = resizeMod.new()
			-- the loops through the hub turned to start there and written
			-- back to the game (spec 11.26 11b). The
			-- game answers in a later frame: the window drawn by then
			-- (the bridge's planner) is drawn again
			watch = readWatch()
			guard.call("rotate " .. tostring(town), model.rotateLoops, m, buildMod, function()
				local p = bridge.planner
				if p and p.m == m and p.refresh then p.refresh() end
			end)
			times.rotateMs = watch()
			watch = readWatch()
			linesWatch.firstLive(m)
			times.liveMs = watch()
		elseif ok then
			opened.error = tostring(err or "?")
			read.log("open", "open failed: " .. opened.error)
		else
			opened.error = tostring(m)
		end
		diag.mark("open: prepare end", opened.m and "model ok" or ("error: " .. tostring(opened.error)))
		local om = opened.m
		local okT, t = pcall(model.openTimes, om, times)
		t = okT and t or {}
		pcall(trace.add, "window.open", { town = town, name = om and om.snap and om.snap.name or nil,
			tab = om and om.tab or nil, groups = om and om.state and #om.state.groups or nil,
			stops = om and om.state and #om.state.stops or nil, error = opened.error, snapMs = t.snapMs,
			openMs = t.openMs, rotateMs = t.rotateMs, liveMs = t.liveMs, totalMs = t.totalMs,
			-- model.open's steps, what none holds, the open's search of the
			-- ways' steps, the live read's when slow (model.openTimes)
			steps = t.steps, stepsMs = t.stepsMs, restMs = t.restMs, ways = t.ways, live = t.live,
			liveGroups = t.liveGroups, links = t.links })
		return opened
	end

	-- Opens the window for a town (one window; another town replaces it).
	-- parts: what to draw (e2e_proto.PARTS; nil and anything else: all).
	-- front: nil, or fn(m) run on the model once read, before the window is
	-- drawn (the line, vehicle and station windows' button, jump.lua: the
	-- groups' ids are known only after the read). A failure of it is
	-- guard's line and the window opens as it is.
	-- Main thread: the marks so far are written before the window is drawn,
	-- so they are there when the drawing step fails. An error is raised on
	-- to the caller, whose guard records it (the command, the button).
	local function open(gameCtx, town, parts, front)
		diag.mark("open: start", "town " .. tostring(town) .. ", parts " .. partsOf(parts))
		local ok, err = xpcall(function()
			local windows = gameCtx.windowContainer:get():getApi()
			diag.mark("open: window api")
			-- a name being typed in the window this one replaces is taken,
			-- before this open reads the names
			local old = current and type(current.opened) == "table" and current.opened.m or nil
			if old then guard.call("open: name of before", model.settleName, old) end
			-- a window replaced by this open is not closed through its
			-- onClose: the e2e's BHP-33 switches end with it here too
			controls.resetFillProbe()
			windows.removeAllWindows(Window)
			replaceDialog.close(windows)
			replaceDialog.closeNotice(windows, true)
			if old then
				model.farAnswer(old, "closed")
				model.switchAnswer(old, "closed")
			end
			-- Select Terminals opened from the planner of before (another
			-- town, or the same opened again): its rows are gone
			terminal.close("planner")
			-- and base's store opened to add a consist
			consistadd.close("planner")
			settingsWin.close()
			bridge.consistWin.close()
			diag.mark("open: old window removed")
			local entry
			local function onClose()
				pcall(trace.add, "window.close", { town = town })
				-- the name being typed is taken, as when the focus goes
				if entry and type(entry.opened) == "table" and entry.opened.m then
					guard.call("close: name", model.settleName, entry.opened.m)
				end
				-- the row a window's button marked goes with the planner
				if entry and type(entry.opened) == "table" then controls.clearMark(entry.opened.m, "close") end
				clearZone()
				-- the replace dialog and a failure's asked from this window go
				-- with it
				replaceDialog.close(windows)
				replaceDialog.closeNotice(windows, true)
				-- and what waited for an answer is not bought
				if entry and type(entry.opened) == "table" then
					model.farAnswer(entry.opened.m, "closed")
					model.switchAnswer(entry.opened.m, "closed")
				end
				-- and Select Terminals opened from one of its rows
				terminal.close("planner")
				-- and base's store opened to add a consist
				consistadd.close("planner")
				settingsWin.close()
				bridge.consistWin.close()
				-- the e2e's BHP-33 switches end with the window (fill force:
				-- discs past the measured size are no state to leave on)
				controls.resetFillProbe()
				if current == entry then current = nil end
				-- the map's size goes back with the window (the next opens
				-- at the base)
				geometry.setSize(geometry.BASE_WIDTH, geometry.BASE_HEIGHT)
				-- the bridge forgets this window here too: with parts
				-- "window" no planner recipe unmounts to do it
				bridge.clearPlanner(entry.serial)
				windows.removeAllWindows(Window)
			end
			local opened = prepare(town)
			if front and opened.m then guard.call("open front " .. tostring(town), front, opened.m) end
			entry = { serial = opened.serial, town = town, townName = read.name(town), gameCtx = gameCtx,
				onClose = onClose, opened = opened, parts = partsOf(parts) }
			current = entry
			-- one small value that changes with each open, so the engine
			-- sees new params when a window open is replaced [推測: whether
			-- it compares them]; the rest stays in current
			windows.addSingletonWindow(Window, { serial = opened.serial })
			diag.mark("open: window pushed")
			windows.moveSingletonWindowToFront(Window)
			diag.mark("open: window in front")
		end, function(e) return debug.traceback(tostring(e), 2) end)
		pcall(diag.flush)
		if not ok then error(err, 0) end
	end

	-- What the close button does. Returns false when no window is open.
	local function close()
		if not current then return false end
		current.onClose()
		return true
	end

	-- The open window's model changed by fn(m) without a read of the town
	-- (jump.lua: a press for the town the planner is open on keeps its Undo
	-- history and its open lists), then drawn again and brought to the
	-- front. gameCtx: the pressed window's (its windowContainer, the
	-- container the planner was opened in). Returns false when no window
	-- with a model is open; fn's error is raised to the caller. Main thread.
	local function refocus(gameCtx, fn)
		local m = current and type(current.opened) == "table" and current.opened.m or nil
		if not m then return false end
		fn(m)
		local p = bridge.planner
		if p and p.m == m and p.refresh then p.refresh() end
		local okW, err = pcall(function()
			local wc = gameCtx and gameCtx.windowContainer or current.gameCtx.windowContainer
			wc:get():getApi().moveSingletonWindowToFront(Window)
		end)
		if not okW then
			read.log("refocus", "the planner was not brought to the front: " .. tostring(err), "warn",
				{ what = "bringing the planner to the front", got = tostring(err) })
		end
		return true
	end

	return { open = open, close = close, refocus = refocus, prepare = prepare, Window = Window, Planner = Planner, Map = Map,
		StopMarker = StopMarker, StopRow = StopRow, WpRow = WpRow, current = function() return current end,
		-- the ground circle a stop row's hover shows (the e2e's rowhover)
		hoverZone = hoverZone,
		-- the measured widgets (e2e_bridge.measure)
		nodes = function() return nodes end, WINDOW_ID = WINDOW_ID,
		SettingsWindow = settingsWin.Window, settingsPress = settingsWin.press,
		consistWin = bridge.consistWin,
		-- the marked row's node ref (layoutrect's mark)
		markRef = markRefOf,
		-- a failure's dialog of the shown window (refresh; the e2e)
		showDialog = showDialog,
		-- a far depot's question put to the player when it can be
		askFar = function(m) return askFar(m) end }
end

-- The recipes are registered on the first get: the town window section
-- calls it when it loads (bhp_town_card.script.lua), so registering does
-- not wait for the first open, which runs in a join of a step.
local module = nil
return {
	get = function()
		if not module then
			local diag = require "hummer_bus_hub_planner::/gui/bus_hub_planner/diag.lua"
			-- recorded before any poll (the town section loads first), and
			-- written once the remote probe's first request came
			diag.mark("ui: load start", nil, true)
			module = build()
			diag.mark("ui: load end", nil, true)
		end
		return module
	end,
}
