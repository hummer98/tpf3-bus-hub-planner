-- Bus Hub Planner: the window's side of the remote probe's commands (react
-- Lua state). The probe's side (content/remote_probe_ext.lua) leaves a
-- request in the GUI save data (e2e_proto.REQ_KEY); a recipe that hosts this
-- bridge (the town window section and the planner window) reads it, runs it
-- through controls.lua, the same functions the buttons and the map call, and
-- writes a report and what the window shows (e2e_proto.REP_KEY).
--
-- Without the remote probe there are no requests and nothing is written:
-- each host only reads two GUI save data entries (the requests and the
-- asks) every POLL seconds. With it, the window state is written only
-- within e2e_proto.ACTIVE seconds of the newest request; a read-only
-- command's ask gets one answer of its own (takeAsk), at any time.
--
-- Game API only in poll, which the hosts run in react.enqueueJoin (the main
-- thread): react runs recipe bodies and step functions on worker threads too,
-- where api.gui calls are restricted or crash (the remote probe's
-- remote_speed.script.lua, and the TF3 GUI modding notes).
local codec = require "hummer_bus_hub_planner::/gui/bus_hub_planner/codec.lua"
local controls = require "hummer_bus_hub_planner::/gui/bus_hub_planner/controls.lua"
local geometry = require "hummer_bus_hub_planner::/gui/bus_hub_planner/geometry.lua"
local present = require "hummer_bus_hub_planner::/gui/bus_hub_planner/present.lua"
local model = require "hummer_bus_hub_planner::/gui/bus_hub_planner/model.lua"
local routestore = require "hummer_bus_hub_planner::/gui/bus_hub_planner/routestore.lua"
local orderstore = require "hummer_bus_hub_planner::/gui/bus_hub_planner/orderstore.lua"
local namestore = require "hummer_bus_hub_planner::/gui/bus_hub_planner/namestore.lua"
local weights = require "hummer_bus_hub_planner::/gui/bus_hub_planner/weights.lua"
local consistMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consist.lua"
local consistadd = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consistadd.lua"
local settings = require "hummer_bus_hub_planner::/gui/bus_hub_planner/settings.lua"
local settingsWin = require "hummer_bus_hub_planner::/gui/bus_hub_planner/settings_window.lua"
local planMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/plan.lua"
local proto = require "hummer_bus_hub_planner::/gui/bus_hub_planner/e2e_proto.lua"
local guard = require "hummer_bus_hub_planner::/gui/bus_hub_planner/guard.lua"
local section = require "hummer_bus_hub_planner::/gui/bus_hub_planner/section.lua"
local diag = require "hummer_bus_hub_planner::/gui/bus_hub_planner/diag.lua"
local dumpMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/e2e_dump.lua"
local mousetrace = require "hummer_bus_hub_planner::/gui/bus_hub_planner/mousetrace.lua"
local trace = require "hummer_bus_hub_planner::/gui/bus_hub_planner/trace.lua"
local windowMove = require "hummer_bus_hub_planner::/gui/bus_hub_planner/windowmove.lua"
local resize = require "hummer_bus_hub_planner::/gui/bus_hub_planner/resize.lua"
local replaceDialog = require "hummer_bus_hub_planner::/gui/bus_hub_planner/replace_dialog.lua"
-- base's "Select Terminals" from a stop row (spec 11.47 stage 2; the e2e's
-- termopen, termset, termalt, termclose and state.termPopover)
local terminal = require "hummer_bus_hub_planner::/gui/bus_hub_planner/terminal.lua"
local vehmenu = require "hummer_bus_hub_planner::/gui/bus_hub_planner/vehmenu.lua"
local kindswitch = require "hummer_bus_hub_planner::/gui/bus_hub_planner/kindswitch.lua"
local platformsMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/platforms.lua"

local bridge = {}

bridge.POLL = 0.25          -- seconds between two reads of the requests
bridge.OPEN_WAIT = 6        -- seconds open and close wait for the window to come or go

-- The game, replaceable for the unit tests.
bridge.env = {
	getData = function(key)
		local ok, d = pcall(function() return api.gui.game.getGuiSaveData(key) end)
		if ok then return d end
		return nil
	end,
	setData = function(key, value)
		return pcall(function() api.gui.game.setGuiSaveData(key, value) end)
	end,
	appTime = function() return model.now() end,
	wallTime = function()
		local ok, t = pcall(function() return os.time() end)
		return ok and t or nil
	end,
	-- a failure to load ui.lua (its requires, the recipes it registers)
	-- raises into the command, whose guard records it with the traceback
	ui = function() return require("hummer_bus_hub_planner::/gui/bus_hub_planner/ui.lua").get() end,
	-- the game bar button's press (gamebar.lua)
	gamebar = function() return require "hummer_bus_hub_planner::/gui/bus_hub_planner/gamebar.lua" end,
	-- the line, vehicle and station windows' button (jump.lua)
	jump = function() return require "hummer_bus_hub_planner::/gui/bus_hub_planner/jump.lua" end,
	-- the line manager's button (lmbutton.lua)
	lmbutton = function() return require "hummer_bus_hub_planner::/gui/bus_hub_planner/lmbutton.lua" end,
	buildMod = function() return require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_build.lua" end,
	fireEvent = function(...)
		local react = ug_require "::/gui/main/react.lua"
		return react.fireEvent(...)
	end,
	-- (warnOnce's: a failure of the e2e's own writes, the logging policy's warn)
	log = function(msg) pcall(debugPrint, "[BHP] warn " .. tostring(msg)) end,
	-- the viewport in pixels (gui.d.tl Camera.getSize: "Width and height
	-- of the viewport, in pixels"): { w, h } or nil and why
	viewport = function()
		local ok, v = pcall(function() return api.gui.camera.getSize() end)
		if not ok or v == nil then return nil, "api.gui.camera.getSize: " .. tostring(v) end
		return { w = v.x, h = v.y }
	end,
	-- a widget's size by its id (gui.d.tl ById.getSize, as base's
	-- construction.tl:3975 reads its window's): { w, h } or nil and why
	sizeById = function(id)
		local ok, v = pcall(function() return api.gui.byId.getSize(id) end)
		if not ok or v == nil then return nil, "api.gui.byId.getSize: " .. tostring(v) end
		return { w = v.x, h = v.y }
	end,
	-- whether the widget of a node ref holds the screen point (x, y), as
	-- base's buttons test a mouse event's (builtin.lua:633): true, false,
	-- or nil and why
	contains = function(ref, x, y)
		local ok, r = pcall(function()
			return ref:get():containsPosition(api.type.Vec2i.new(math.floor(x + 0.5), math.floor(y + 0.5)))
		end)
		if not ok then return nil, tostring(r) end
		return r == true
	end,
}

-- The open planner: { token, m (nil when it could not open), refresh, town,
-- gameCtx, error }. Set by the window's recipe on each render.
bridge.planner = nil

-- diag.lua writes through the same game functions (looked up on each call,
-- so a test's replacement of bridge.env reaches it)
diag.env.getData = function(key) return bridge.env.getData(key) end
diag.env.setData = function(key, value) return bridge.env.setData(key, value) end
diag.env.wallTime = function() return bridge.env.wallTime() end
diag.env.appTime = function() return bridge.env.appTime() end

-- askSeen: the seq of the last ask taken (false until the first poll read
-- what a loaded save holds); dumpAt: when the dump was written, until its
-- stub replaces it
local S = { handled = {}, reports = nil, pending = {}, lastWrite = nil, lastPoll = nil, warned = {}, askSeen = nil,
	dumpAt = nil }

function bridge.reset()
	S = { handled = {}, reports = nil, pending = {}, lastWrite = nil, lastPoll = nil, warned = {}, askSeen = nil,
		dumpAt = nil }
	bridge.planner = nil
end

local function warnOnce(key, msg)
	if S.warned[key] then return end
	S.warned[key] = true
	bridge.env.log(msg)
end

-- The game bar button's highlight follows the planner shown (gamebar.sync:
-- it compares, and only a change draws the button again). Called on the
-- planner's every render and on its close and unmount, not each frame.
local function syncGamebar(why)
	local ok, err = pcall(function() bridge.env.gamebar().sync(why) end)
	if not ok then warnOnce("gamebar.sync", "the game bar button's highlight was not updated: " .. tostring(err)) end
end

function bridge.setPlanner(entry)
	bridge.planner = entry
	syncGamebar("render")
end

-- Only the planner that set itself: a window opened again mounts the new one
-- before the old one is unmounted.
function bridge.clearPlanner(token)
	if bridge.planner and bridge.planner.token == token then bridge.planner = nil end
	syncGamebar("gone")
end

------------------------------------------------------------------------
-- what the window shows
------------------------------------------------------------------------

local function sortedKeys(t)
	local out = {}
	for k in pairs(t or {}) do out[#out + 1] = k end
	table.sort(out)
	return out
end

-- The groups whose card was drawn as the current one, in order.
local function currentCards(t)
	local out = {}
	for k, v in pairs(t or {}) do
		if v == "current" then out[#out + 1] = k end
	end
	table.sort(out)
	return out
end

-- The frames drawn ({ [id] = kind }) by the id as text, so the table is no
-- JSON list
local function framesOf(t)
	local out = {}
	for k, v in pairs(type(t) == "table" and t or {}) do out[tostring(k)] = v end
	return out
end

local snapshotOf

-- state.lineWatch (docs/e2e.md), copies
function bridge.lineWatchState(m)
	local W = m.lineWatch
	if type(W) ~= "table" then return nil end
	local changed = {}
	for i, l in ipairs(W.changed) do changed[i] = l end
	local okU, why = pcall(model.unbuilt, m)
	return { changed = changed, pending = okU and why ~= nil, pendingWhy = okU and why or nil,
		waiting = model.isBusy(m) and W.key ~= "" and "busy" or W.waiting, rereads = W.rereads or 0, lastMs = W.lastMs,
		last = W.last, shown = m.linesRowDrawn ~= nil and m.tab == "lines", reads = W.reads, unread = W.unread }
end

-- state.goneWatch (docs/e2e.md), copies
function bridge.goneWatchState(m)
	local W = m.goneWatch
	if type(W) ~= "table" then return nil end
	local function list(t)
		local out = {}
		for i, x in ipairs(t) do out[i] = x end
		return out
	end
	local seen, l = {}, W.last
	for e in pairs(W.seen) do seen[#seen + 1] = e end
	table.sort(seen)
	local rest = nil
	if m.goneRest then
		rest = {}
		for i = m.goneRest.step, #model.GONE_STEPS do rest[#rest + 1] = model.GONE_STEPS[i].name end
	end
	return { waiting = W.waiting, seen = seen, dropped = W.dropped, rest = rest,
		last = l and { ids = list(l.ids), stops = list(l.stops), hub = l.hub, by = l.by } or nil }
end

-- The window state for the probe's state command (without "at"), with the
-- window's onMovedChange calls (windowmove.lua, a spike: also with no
-- planner open, as they outlive a window).
function bridge.snapshot()
	local out = snapshotOf()
	-- the last press of the windows' planner button, with or without a
	-- planner open
	local okJ, j = pcall(function() return bridge.env.jump().last end)
	if okJ and type(j) == "table" then out.jump = j end
	local ok, wm = pcall(windowMove.read)
	if ok then out.windowMoved = wm end
	out.settings = settings.view()
	out.settings.window = settingsWin.isOpen()
	if bridge.consistWin then
		local okC, cw = pcall(bridge.consistWin.look)
		out.consistWin = okC and cw or { open = bridge.consistWin.isOpen(), saleErr = tostring(cw) }
	end
	local okT, tp = pcall(terminal.read)
	if okT then out.termPopover = tp end
	return out
end

-- An open right-click menu of the map as the window draws it (spec 11.80):
-- base's fields (which stop or waypoint), head { name, tip, none, more,
-- groupsTip, groups = { {id, name, rgb} } } (controls.menuHead), items = {
-- {key, text, icon, group, rgb, sep, disabled, tip} } in the order shown,
-- icon the picture's path (nil: the text alone), drawn and map the boxes of
-- the menu and the map (ui.lua BhpMapMenu, shares of the screen; drawnWhy:
-- not read), inside whether the whole menu lies on the map.
local function menuState(m, menu, items, out)
	local function rgbOf(gid)
		local g = gid ~= nil and planMod.group(m.state, gid) or nil
		return g and model.groupRGB(g) or nil
	end
	local head = controls.menuHead(m)
	for _, g in ipairs(head and head.groups or {}) do g.rgb = rgbOf(g.id) end
	out.head, out.items = head, {}
	for i, it in ipairs(items) do
		out.items[i] = { key = it.key, text = it.label, icon = it.icon and section.icon(it.icon) or nil, group = it.group,
			rgb = rgbOf(it.group), sep = it.sep, disabled = it.why ~= nil, tip = it.why or it.tip }
	end
	local a, b = menu.drawn, menu.map
	out.drawn, out.drawnWhy, out.map = a, menu.drawnWhy, b
	if a and b then
		-- (a screen pixel's worth, the shares being rounded)
		local e = 0.0005
		out.inside = a.x >= b.x - e and a.y >= b.y - e and a.x + a.w <= b.x + b.w + e and a.y + a.h <= b.y + b.h + e
	end
	return out
end

-- The stops placed by hand (m.hand, model.handAim): plain values only.
local function handState(m)
	local h = type(m.hand) == "table" and m.hand or {}
	local g = h.ghost
	local r = m.placeResult
	local failed = nil
	if type(r) == "table" and type(r.failed) == "table" then
		failed = {}
		for i, f in ipairs(r.failed) do failed[i] = { id = f.id, name = f.name, why = f.why, op = f.op, lines = f.n } end
	end
	local left = nil
	if type(r) == "table" and type(r.left) == "table" then
		left = {}
		for i, f in ipairs(r.left) do left[i] = { id = f.id, name = f.name, why = f.why, entity = f.entity } end
	end
	local last = nil
	if type(h.last) == "table" then
		last = {}
		for k, v in pairs(h.last) do last[k] = v end
	end
	return { mode = model.handMode(m), adding = h.mode == "add", held = h.held, canAdd = controls.canAdd(m),
		ghost = g and { edge = g.edge, param = g.param, x = g.x, y = g.y, why = g.why, msg = g.msg, cap = g.cap,
			visit = g.visit, newCap = g.newCap, newVisit = g.newVisit } or nil,
		note = h.note and { stop = h.note.stop, why = h.note.why, lines = h.note.n } or nil,
		last = last, aimMs = h.aimMs, drawMs = h.drawMs, draws = m.handDraws,
		-- what the last draw put over the map, and the line over it
		drawn = m.handDrawn, guide = m.guideDrawn, toggle = m.handToggleDrawn,
		lost = m.handLost and { n = m.handLost.n, from = m.handLost.from } or nil,
		counts = model.planCounts(m),
		marksOff = m.marksOff and m.marksOff.n or nil,
		placeResult = r and { placed = r.placed, deleted = r.deleted, moved = r.moved, left = left, hubPlaced = r.hubPlaced, reason = r.reason, failed = failed } or nil }
end

snapshotOf = function()
	local p = bridge.planner
	if not p then return { open = false } end
	if not p.m then return { open = true, town = p.town, error = tostring(p.error or "?") } end
	local m = p.m
	local opts = {}
	for i, o in ipairs(m.options or {}) do
		opts[i] = { target = o.target, count = o.count, share = o.share }
	end
	local routes, paths, oranges, lineRows, oneWays, nameTips = {}, {}, {}, {}, {}, {}
	local plannedWaypoints, lineWaypoints, expectWaypoints = {}, {}, {}
	local rotated, waits = {}, {}
	-- the groups whose kind follows their stops (spec 11.64, g.kindAuto):
	-- not in the plan's text (codec), as the groups' other window-only reads
	-- (loopKinds: the loop one is with enough stops, spec 11.96, g.loopKind)
	local kindAutos, loopKinds = {}, {}
	for _, g in ipairs(m.state.groups) do
		if g.kindAuto then kindAutos[tostring(g.id)] = true end
		loopKinds[tostring(g.id)] = g.loopKind
		-- the open's turn of its lines to start at the hub (spec 11.26 11b,
		-- model.rotateLoops): { state (the group's: "refused" or "skipped"
		-- when one line is, "pending" while one runs, else "done"), why,
		-- lines = { { line, k, state, why, from, to } } }; nil when no line
		-- of it started elsewhere
		local rl, gstate, gwhy = {}, nil, nil
		for k, line in ipairs(g.lines or {}) do
			local r = type(m.rotations) == "table" and m.rotations[line] or nil
			if r then
				rl[#rl + 1] = { line = line, k = k, state = r.state, why = r.why, from = r.from, to = r.to }
				local rank = { refused = 4, skipped = 3, pending = 2, done = 1 }
				-- (the line the game refused names the why, not "group": the
				-- other line turned back for it)
				local rr, gr = rank[r.state] or 0, rank[gstate] or 0
				if not gstate or rr > gr or (rr == gr and gwhy == "group" and r.why ~= "group") then
					gstate, gwhy = r.state, r.why
				end
			end
		end
		if #rl > 0 then rotated[tostring(g.id)] = { state = gstate, why = gwhy, lines = rl } end
		-- the stop list's waiting people (spec 3.6 11b, model.waitRows): a
		-- row each, the hub's first, and the total; read whether or not
		-- the list is open
		local okWR, wr = pcall(model.waitRows, m, g)
		if okWR and type(wr) == "table" then
			local rows = {}
			for i, r in ipairs(wr.rows or {}) do rows[i] = { stop = r.stop, n = r.n, none = r.none } end
			waits[tostring(g.id)] = { rows = rows, total = wr.total,
				column = type(m.waitDrawn) == "table" and m.waitDrawn[tostring(g.id)] or nil }
		end
		-- the one-way streets of its first line (spec 11.28, model.oneWay):
		-- any keeps the loop both ways from being chosen
		local okW, ow = pcall(model.oneWay, m, g)
		if okW and type(ow) == "table" then oneWays[tostring(g.id)] = ow end
		-- the waypoints the next build sends a BHP group not built as it
		-- is (spec 4.5, 8, 11.36: model.bhpWaypoints, every line's)
		local okP, planned = pcall(model.bhpPlanned, m, g)
		local okX, wp = pcall(model.bhpWaypoints, m, g)
		if okP and planned and okX and type(wp) == "table" then plannedWaypoints[tostring(g.id)] = wp.count end
		-- the waypoints its game lines have now, and those the last build
		-- here sent them (spec 4.4, 4.5 9, 8, 11.36: a line whose waypoints'
		-- streets went has fewer than were sent)
		local okLW, lw = pcall(model.lineWaypointCount, m, g)
		if okLW and type(lw) == "number" then lineWaypoints[tostring(g.id)] = lw end
		local okEW, ew = pcall(model.expectWaypoints, m, g)
		if okEW and type(ew) == "number" then expectWaypoints[tostring(g.id)] = ew end
		-- the section's orange values (spec 3.6, 11.8, model.orange) and its
		-- line rows (spec 3.6, 3.7, model.lineRows); a read only, also in
		-- the player's own game
		local okO, orange = pcall(model.orange, m, g)
		if okO and type(orange) == "table" then oranges[tostring(g.id)] = orange end
		local okR, rows = pcall(model.lineRows, m, g)
		if okR and type(rows) == "table" then
			local out = {}
			-- an open field's values (spec 11.40 受入条件 e, f; the plan's
			-- 4.2): what model.recordRows works out now and what the window
			-- drew last (ui.lua recordField: m.recFieldsDrawn), read only
			local function recOf(r)
				local okC, rr = pcall(model.recordRows, m, g, r.k)
				if not okC or type(rr) ~= "table" then return { why = tostring(rr) } end
				local legs, stops = {}, {}
				for j, lg in ipairs(rr.legs or {}) do
					legs[j] = { leg = lg.leg, col = lg.col, dir = lg.dir, from = lg.from, to = lg.to, num = lg.num, toNum = lg.toNum,
						pct = lg.pct, band = lg.band, full = lg.full, n = lg.n }
				end
				for j, st in ipairs(rr.stops or {}) do
					stops[j] = { group = st.group, num = st.num, name = st.name, wait = st.wait, col = st.col, turn = st.turn,
						again = st.again }
				end
				local d = type(m.recFieldsDrawn) == "table" and m.recFieldsDrawn[tostring(g.id) .. ":" .. tostring(r.k)] or nil
				return { line = rr.line, laps = rr.laps, note = rr.note, blank = rr.blank, trip = rr.trip, cols = rr.cols,
					rows = d and d.rows or rr.rows, perRow = d and d.perRow or rr.perRow, legs = legs, stops = stops,
					drawn = d and { head = d.head, headClass = d.headClass, note = d.note, perRow = d.perRow, rows = d.rows,
						keyW = d.keyW, tagW = d.tagW, legW = d.legW, turn = d.turn, legs = d.legs, tags = d.tags, waits = d.waits,
						texts = d.texts } or nil,
					drawnAt = d and d.at or nil }
			end
			for i, r in ipairs(rows) do
				-- frequencySec: the base line window's seconds (spec 11.39;
				-- 0 its "--", none when not read), frequency its text,
				-- frequencyExact its tooltip's value
				-- name: the line's name in the game; laneTip: the
				-- direction icon's tooltip; roundM, roundKm, avgKmh,
				-- frequencyTip: the round, the average speed and the
				-- frequency's whole tooltip (spec 11.39 8, 10)
				out[i] = { k = r.k, line = r.line, lane = r.lane, vehicles = r.vehicles, frequencySec = r.frequencySec,
					frequency = r.frequency, frequencyExact = r.frequencyExact, occ = r.occ,
					-- the two numbers (spec 11.66): occNow the vehicles
					-- running now (the vehicles' button's tooltip; occ's
					-- value, kept), occRec the record's
					-- average (nil: "–"), recLaps its passes, recBlank the
					-- field shows no values; vehText, recText the two
					-- buttons' texts as drawn
					occNow = r.occNow, occRec = r.occRec, recLaps = r.recLaps, recBlank = r.recBlank,
					vehText = r.vehText, recText = r.recText,
					-- the vehicles past their lifespan (spec 11.67: only
					-- while the game shows the lifespan): lifespanSlot the
					-- alert's place on the row, lifespanReached their count,
					-- lifespanIcon the alert drawn, lifespanTip its tooltip,
					-- lifespanVehicles those vehicles' entities (one or more)
					lifespanSlot = r.lifespanSlot, lifespanReached = r.lifespanReached, lifespanIcon = r.lifespanIcon,
					lifespanTip = r.lifespanTip, lifespanVehicles = r.lifespanVehicles,
					name = r.name, laneTip = r.laneTip, roundM = r.roundM, roundKm = r.roundKm, avgKmh = r.avgKmh,
					frequencyTip = r.frequencyTip,
					-- recOpen: its occupancy record's field open (spec 11.40
					-- 3; every built line's row has the button, spec 11.66)
					recOpen = model.recordOpen(m, g, r.k),
					rec = model.recordOpen(m, g, r.k) and recOf(r) or nil,
					wire = r.wire,
					add = { disabled = r.add.disabled, why = r.add.why },
					-- other, aged: of n, another consist's and the consist's
					-- own past their lifespan
					replace = { disabled = r.replace.disabled, why = r.replace.why, n = r.replace.n, label = r.replace.label,
						cost = r.replace.cost, costKind = r.replace.costKind, consist = r.replace.consist,
						other = r.replace.other, aged = r.replace.aged } }
			end
			lineRows[tostring(g.id)] = out
		end
		-- the name's tooltip: its state, its lines' names (spec 11.39 9)
		local okN, nt = pcall(model.nameTip, m, g)
		if okN and type(nt) == "string" then nameTips[tostring(g.id)] = nt end
		local ok, info = pcall(model.routeInfo, m, g)
		local ids = {}
		if ok and info.orders[1] then
			for _, s in ipairs(info.orders[1]) do ids[#ids + 1] = s.id end
			local roadLegs, points, noRoad = 0, 0, {}
			for _, d in ipairs(info.draw) do
				if d.road then roadLegs = roadLegs + 1 end
				points = points + #d.points
			end
			for id in pairs(info.noRoad) do noRoad[#noRoad + 1] = id end
			table.sort(noRoad)
			local tooFar = {}
			for id in pairs(info.tooFar or {}) do tooFar[#tooFar + 1] = id end
			table.sort(tooFar)
			paths[tostring(g.id)] = { legs = #info.draw, roadLegs = roadLegs, points = points, noRoad = noRoad, tooFar = tooFar,
				hubNoRoad = info.hubNoRoad, hubOff = info.hubOff, length = math.floor((info.lengths[1] or 0) + 0.5) }
		end
		routes[tostring(g.id)] = ids
	end
	local menu = nil
	if m.menu then menu = menuState(m, m.menu, controls.menuItems(m), { stop = m.menu.id }) end
	-- a waypoint mark's menu (controls.openWpMenu): its group, waypoint
	-- key, the waypoint's line, visit and place (spec 11.48) and entries
	local wpMenu = nil
	if m.wpMenu then
		wpMenu = menuState(m, m.wpMenu, controls.wpMenuItems(m), { group = m.wpMenu.group, wp = m.wpMenu.wp,
			line = m.wpMenu.line, visit = m.wpMenu.visit, q = m.wpMenu.q })
	end
	-- the waypoint marks the map drew last (ui.lua, model.waypointMarks):
	-- { group, stop (the stop list's row it is under or follows, "hub" or
	-- a stop id), index (its place among that stop's waypoints: the list
	-- row's, wpdeleteone's and wprowhover's), wp (its key), line, visit, q
	-- (its place among that visit's waypoints), n (the number drawn in it:
	-- its list row's, the list open or not, spec 11.30, 11.45), x, y (metres),
	-- gone, live (on the game's line now, no planned one: its menu and
	-- row's × take it off at once, spec 11.48), hot (its list row has the
	-- mouse), shown, sizePx, tooltip, look, planned (BHP's planned
	-- waypoint, spec 3.6 11.36), menu (its right click opens the menu;
	-- BHP-77) }
	local wpMarks = {}
	for _, d in ipairs(type(m.mapWaypoints) == "table" and m.mapWaypoints or {}) do
		wpMarks[#wpMarks + 1] = { group = d.group, stop = d.stop, index = d.index, wp = d.wp, line = d.line,
			visit = d.visit, q = d.q, n = d.n, x = d.x and math.floor(d.x * 10 + 0.5) / 10 or nil,
			y = d.y and math.floor(d.y * 10 + 0.5) / 10 or nil, gone = d.gone, live = d.live, hot = d.hot,
			shown = d.shown, sizePx = d.sizePx, tooltip = d.tooltip, look = d.look, why = d.why,
			planned = d.planned, menu = d.menu }
	end
	-- the waypoint row the mouse is on (controls.wpRowHover): { group, wp }
	local wpRowHover = type(m.wpHover) == "table" and { group = m.wpHover.group, wp = m.wpHover.wp } or nil
	local okH, hub = pcall(model.hub, m)
	local okC, cover = pcall(model.coverage, m)
	-- the buildings the window read, and the cells the map drew last
	-- (BHP-3: read = 0 is the reading, drawn = 0 with read > 0 the map)
	local sample = {}
	for i = 1, math.min(3, #(m.buildings or {})) do
		local bd = m.buildings[i]
		sample[i] = { x = bd.x, y = bd.y, cap = bd.cap, use = bd.use, level = bd.level }
	end
	-- the tram track (model.track) and the last build's (m.trackRun)
	local trackState = nil
	local okT, tr = pcall(model.track, m)
	if okT and tr then
		local function streets(list)
			local out = {}
			for _, e in ipairs(list or {}) do
				out[#out + 1] = { edge = e.id, node0 = e.node0, node1 = e.node1, track = e.track or "none" }
			end
			return out
		end
		local groups = {}
		for gid, c in pairs(tr.groups or {}) do
			-- a built group (model.builtTram): short = its streets a build
			-- in this window failed to lay (red; the only "could not be
			-- laid"), noRoute = a leg the TRAM search found no way for,
			-- noWire = the streets + and 入れ替え put the catenary on first,
			-- for a consist that needs it (spec 6.1, 11.12)
			local g = planMod.group(m.state, gid)
			local okB, bt = false, nil
			if g then okB, bt = pcall(model.builtTram, m, g) end
			if not okB then bt = nil end
			local short, noRoute = nil, nil
			if bt then short, noRoute = #bt.failed, bt.noRoute end
			-- the extras (model.extras): the depot and its way, where an
			-- out-and-back turns back, the ends with no place to
			local turns = {}
			for key, t in pairs(c.turns or {}) do
				turns[key] = { kind = t.kind, cost = t.cost, edges = t.edges }
			end
			-- noTurn: the ends the group's section warns of
			-- (model.turnWarnings: a built group whose lines have a path has
			-- none); missing: those the planner found no turn for, warned
			-- of or not (a terminal's end is never looked at)
			local noTurn, missing = {}, {}
			local okW, warned = false, nil
			if g then okW, warned = pcall(model.turnWarnings, m, g) end
			for _, mt in ipairs(okW and warned or c.missingTurns or {}) do noTurn[#noTurn + 1] = mt.key end
			for _, mt in ipairs(c.missingTurns or {}) do missing[#missing + 1] = mt.key end
			-- cut: the streets drawn red for its cut track (spec 3.3, 8,
			-- 11.50: model.trackCut's), nil when none
			local cutIds, seenCut = nil, nil
			local okC, cut = false, nil
			if g then okC, cut = pcall(model.trackCut, m, g) end
			if okC and cut then
				cutIds, seenCut = {}, {}
				for _, l in ipairs(cut.legs) do
					for _, id in ipairs(l.streets) do
						if not seenCut[id] then
							seenCut[id] = true
							cutIds[#cutIds + 1] = id
						end
					end
				end
			end
			groups[tostring(gid)] = { lay = c.lay, laid = c.laid, noWay = c.noWay, short = short, cut = cutIds,
				noRoute = noRoute, noWire = bt and streets(bt.noWire) or nil,
				extra = streets(c.extra), extraLaid = c.extraLaid,
				-- by: how the way was found (model.depotWay: "path", "track",
				-- "lay"); waitHub: a leg waits for the hub to be placed
				depot = c.depot and { id = c.depot.id, d = c.depot.d, edges = c.depot.edges, by = c.depot.by } or nil,
				waitHub = c.waitHub,
				noDepot = c.noDepot or nil, depotNoWay = c.depotNoWay or nil, turns = turns, noTurn = noTurn, missing = missing,
				-- why the ways out of its ends could not be looked for (the
				-- lanes not read: no end is warned of then)
				turnsUnread = c.turnsUnread,
				-- the lines (k) with no path at the group's last build, as its
				-- section tells them (model.noPath)
				noPath = g and model.noPath(m, g) or {} }
		end
		local run = m.trackRun
		local problems = {}
		for line, n in pairs(m.lineProblems or {}) do problems[#problems + 1] = { line = line, stops = n } end
		table.sort(problems, function(a, b) return a.line < b.line end)
		-- the depots read (m.depots, the town's circle + DEPOT_EXTRA): dist =
		-- metres from the town's centre past its radius (spec 11.22: 200 to
		-- 300 is past the streets' read), read = the streets round it were
		-- read on their own (a streetAreas circle of the depot)
		local sh = m.snap and m.snap.shape
		local areaOf = {}
		for _, a in ipairs(m.snap and m.snap.streetAreas or {}) do
			if a.depot ~= nil then areaOf[a.depot] = true end
		end
		local depots = {}
		for _, d in ipairs(m.depots or {}) do
			local past = nil
			if type(sh) == "table" and type(sh.radius) == "number" and type(d.x) == "number" and type(d.y) == "number" then
				past = math.floor(math.sqrt((d.x - sh.x) ^ 2 + (d.y - sh.y) ^ 2) - sh.radius + 0.5)
			end
			depots[#depots + 1] = { id = d.id, x = d.x, y = d.y, nodes = d.nodes, past = past,
				read = areaOf[d.id] == true }
		end
		trackState = { want = tr.want, year = m.year, lay = streets(tr.lay), laid = streets(tr.laid), noWay = tr.noWay,
			depots = depots,
			groups = groups, problems = problems, hubNoTram = model.hubNoTram(m),
			hubUpgrade = model.hubUpgrade(m), hubTrackRun = m.hubTrackRun,
			-- the hub station's tram track as read: with the catenary (true),
			-- without (false), nil not known or no trams; hubNoWire: its trams
			-- of a consist that needs it are not bought (spec 5.6, 11.12)
			hubTramWired = model.hub(m).tramWired, hubNoWire = model.hubNoWire(m),
			lastRun = run and { want = run.want, total = run.total, laid = run.laid, cost = run.cost,
				failed = run.failed, noWay = run.noWay } or nil }
	end
	-- the vehicle lists open by group: the line rows' k (0: the button of a
	-- group with no lines; spec 3.6 11.11)
	local openVehLines = {}
	for gid, ks in pairs(m.openVeh or {}) do openVehLines[tostring(gid)] = sortedKeys(ks) end
	-- the consists the planner buys (model.refreshConsists), as plain data
	local consists = nil
	if type(m.consists) == "table" then
		consists = { readErr = m.consists.readErr }
		for _, kind in ipairs({ "bus", "tram" }) do
			local c = m.consists[kind] or {}
			local list = {}
			for i, row in ipairs(c.list or {}) do
				list[i] = { key = row.key, models = row.models, label = row.label, capacity = row.capacity, count = row.count,
					newest = row.newest, needsWire = row.needsWire, price = row.price, noise = row.noise,
					added = row.added, pick = row.pick, name = row.name, quietest = row.quietest }
			end
			-- the models on sale the quietest was picked from (spec 11.59)
			local candidates = nil
			if c.candidates then
				candidates = {}
				for i, v in ipairs(c.candidates) do
					candidates[i] = { id = v.id, noise = v.noise, capacity = v.capacity, from = v.from }
				end
			end
			consists[kind] = { list = list, chosen = c.chosen, why = c.why, group = c.group, candidates = candidates,
				none = c.none, current = model.currentKind(m) == kind or nil }
		end
	end
	-- the game's problems of the built lines (model.refreshLive): no text
	-- (the section says them in BHP's short rows, spec 8, 11.50), the legs
	-- (present.problemLegs, stop: the line's stop of the leg)
	local warnings = {}
	for _, g in ipairs(m.state.groups) do
		for _, w in ipairs(model.lineWarnings(m, g)) do
			local legs = {}
			for i, l in ipairs(w.problemLegs or {}) do
				legs[i] = { from = l.from, to = l.to, why = l.why, terminalFrom = l.terminalFrom,
					terminalTo = l.terminalTo, stop = l.stop }
			end
			warnings[#warnings + 1] = { group = g.id, line = w.line, k = w.k, n = w.n, legs = legs }
		end
	end
	-- per group (state.groups[].trackCut, lineNotes; spec 8, 11.50): its
	-- cut legs (model.trackCut) and the short rows its section drew
	local trackCuts, lineNotes, routeNotes, routeUpdates = {}, {}, {}, {}
	-- (state.groups[].buildBlock, spec 8 11.51: why the build leaves a tram
	-- group on 標準 out, model.buildBlocks)
	local buildBlocks = {}
	do
		local okB, blocks = pcall(model.buildBlocks, m)
		for gid, b in pairs(okB and blocks or {}) do
			local legs = {}
			for i, l in ipairs(b.legs or {}) do legs[i] = { k = l.k, i = l.i, from = l.from, to = l.to } end
			buildBlocks[tostring(gid)] = { why = b.why, legs = legs }
		end
	end
	for _, g in ipairs(m.state.groups) do
		local okC, cut = pcall(model.trackCut, m, g)
		if okC and cut then
			local legs = {}
			for i, l in ipairs(cut.legs) do
				local ids = {}
				for j, id in ipairs(l.streets) do ids[j] = id end
				legs[i] = { k = l.k, i = l.i, from = l.from, to = l.to, line = l.line, stop = l.stop, problem = l.problem,
					streets = ids }
			end
			trackCuts[tostring(g.id)] = { legs = legs, streets = cut.streets, inBuild = cut.inBuild == true,
				fixable = cut.fixable == true, why = cut.why }
		end
		local drawn = type(m.lineNotesDrawn) == "table" and m.lineNotesDrawn[tostring(g.id)] or nil
		local okN, rows = true, drawn
		if rows == nil then okN, rows = pcall(model.lineNotes, m, g) end
		local list = {}
		for i, r in ipairs(okN and type(rows) == "table" and rows or {}) do
			local legs = {}
			for j, l in ipairs(r.legs or {}) do legs[j] = { kind = l.kind, from = l.from, to = l.to, src = l.src } end
			list[i] = { k = r.k, kind = r.kind, from = r.from, to = r.to, more = r.more, legs = legs, text = r.text }
		end
		lineNotes[tostring(g.id)] = list
		-- the rows of its planned ways (spec 6.1, 11.52: model.routeNotes,
		-- as last drawn, else worked out now): { key, text, warn }
		local rdrawn = type(m.routeNotesDrawn) == "table" and m.routeNotesDrawn[tostring(g.id)] or nil
		local okR, rrows = true, rdrawn
		if rrows == nil then okR, rrows = pcall(model.routeNotes, m, g) end
		local rlist = {}
		for i, r in ipairs(okR and type(rrows) == "table" and rrows or {}) do
			rlist[i] = { key = r.key, text = r.text, warn = r.warn == true }
		end
		routeNotes[tostring(g.id)] = rlist
		-- (state.groups[].routeUpdate, routeSame: model.routeUpdate's)
		local okU, up, same = pcall(model.routeUpdate, m, g)
		if okU then routeUpdates[tostring(g.id)] = { update = up or nil, same = same } end
	end
	-- the lines tab's yellow row (model.unsorted: no group, no line of the
	-- player stops there)
	local unsorted = {}
	for _, s in ipairs(model.unsorted(m)) do unsorted[#unsorted + 1] = s.id end
	-- cellPx, inView and covered (BHP-13): a cell grows past 8 px when the
	-- town fills more than the map's cap, and covered < inView would be
	-- buildings on the map in no dot
	local ms = m.mapStats or {}
	local buildings = { read = #(m.buildings or {}), drawn = ms.buildings, series = ms.series,
		cellPx = ms.cellPx, inView = ms.inView, covered = ms.covered, sample = sample }
	-- the map's last draw (ui.lua): whether it worked the lines out (full)
	-- or only moved them (pan), its Lua time, the window's Lua time
	-- ranges: the range discs of the stops tab's toggle placed (rangesOn);
	-- planned: the stops tab's marks of stops to place; toPlaceCount:
	-- Place stops' number
	-- flowSeries: the series of the current group's blink layers, on top of
	-- series (the map's own Chart; spike, present.FLOW)
	-- roads: the streets' lines (BHP-90): lines of the whole town, pieces of
	-- them in the view and its margin, those drawn and those past the cap;
	-- buildMs: working the lines out when the streets were read
	local rd = ms.roads
	-- the circles whose streets were read, the town's first (roads.
	-- readAreas): what each past it was read for (hub, depot, stop: a
	-- tram-only stop's station group) and its radius
	local readAreas = {}
	for i, a in ipairs(m.snap and m.snap.streetAreas or {}) do
		readAreas[i] = { r = a.r, hub = a.hub, depot = a.depot, stop = a.stop }
	end
	local map = { readAreas = readAreas, kind = ms.kind, ms = ms.ms, series = ms.series, flowSeries = ms.flowSeries, full = ms.full,
		roads = rd and { cap = rd.cap, lines = rd.lines, pieces = rd.pieces, drawn = rd.drawn, dropped = rd.dropped,
			buildMs = m.roadsMs } or nil,
		draws = ms.draws, mode = ms.mode,
		plannerMs = m.plannerMs, plannerDraws = m.plannerDraws,
		-- what the open took (model.openTimes), its first draw (firstDraw:
		-- ms, plannerMs, mapMs) and the last live read's ms, its steps
		-- (liveSteps: model.refreshLive's, the groups' reads summed) and its
		-- slowest groups (liveGroups: "id:ms,...")
		openTimes = m.openTimes, firstDraw = m.firstDraw, liveMs = m.liveMs,
		liveSteps = type(m.liveTimes) == "table" and (model.stepsOut(m.liveTimes.steps)) or nil,
		liveGroups = type(m.liveTimes) == "table" and model.groupsText(m.liveTimes.groups) or nil,
		-- (and what its slow steps did: liveCounts, model.refreshLive's counts)
		liveCounts = type(m.liveTimes) == "table" and m.liveTimes.counts or nil,
		-- the draws of the 2 s read by why, and the line rows' numbers as
		-- drawn last (model.liveDraw; groups[].lineRows has those read last)
		liveDraws = m.liveDraws, rowsDrawn = m.rowsDrawn, ranges = ms.ranges, rangesOn = ms.rangesOn,
		planned = ms.planned, toPlaceCount = model.toPlaceCount(m),
		-- the stops' rectangles: their series and the Charts they are on
		-- (spec 11.8: one; the stops to place blinked on a second before)
		rectSeries = ms.rectSeries, rectCharts = ms.rectCharts,
		-- the map's layers bottom up, { name, n: what each holds }
		layers = ms.layers }
	-- what the window read at open about the town's stops: the lines that
	-- stop there and whether only cargo does, by stop id
	local stopInfo = {}
	for _, s in ipairs(m.state.stops) do
		local info = s.entity ~= nil and m.stopInfo and m.stopInfo[s.entity]
		if info then stopInfo[s.id] = { lines = info.lines, cargo = info.cargo == true } end
	end
	-- how the hub was last chosen (model.defaultHub):
	-- the rule of the list of 2026-11-30, the candidates compared, the
	-- train station and its distances; a copy, so the window's table is
	-- not marked as a JSON list
	local skipped = {}
	for line, why in pairs(type(m.readSkipped) == "table" and m.readSkipped or {}) do
		local info = m.snap and m.snap.lines and m.snap.lines[line]
		skipped[#skipped + 1] = { line = line, why = why, name = type(info) == "table" and info.name or nil }
	end
	table.sort(skipped, function(a, b) return a.line < b.line end)
	local hubPick = nil
	if type(m.hubPick) == "table" then
		local hp = m.hubPick
		local function cands(list)
			local out = {}
			for _, c in ipairs(type(list) == "table" and list or {}) do
				out[#out + 1] = { id = c.id, name = c.name, platforms = c.platforms, lines = c.lines }
			end
			return out
		end
		-- the stations left out as on no road (their ids)
		local apart = {}
		for i, id in ipairs(type(hp.apart) == "table" and hp.apart or {}) do apart[i] = id end
		hubPick = { rule = hp.rule, from = hp.from, hub = hp.hub, station = hp.station, stop = hp.stop,
			stationDist = hp.stationDist, nearestStop = hp.nearestStop, noStreet = hp.noStreet,
			terminals = cands(hp.terminals), stations = cands(hp.stations), apart = apart }
	end
	return {
		-- the town's lines read at open and made no group, with why
		-- (model.readGroups: outside, notroad, shape, start, stop, nostops)
		skipped = skipped,
		open = true, town = m.town, plan = codec.planToText(m.state, { window = true }), current = m.state.current, hubPick = hubPick,
		options = opts, undo = #m.history.undo, redo = #m.history.redo, tab = m.tab, gone = m.gone,
		-- the stops saved twice and made one at the open (BHP-36); none: nil
		merged = (m.merged or 0) > 0 and m.merged or nil,
		-- the saved option placed again at the open (BHP-55,
		-- model.reapplyOption); nil for a fresh plan
		reopen = m.reopen,
		-- the stops to place whose street went while open, placed again
		-- (spec 3.3 2026-12-12, model.replanLost): the last time; nil
		-- when it has not been
		replan = m.replan,
		undoLabel = planMod.undoLabel(m.history), redoLabel = planMod.redoLabel(m.history),
		message = m.message, busy = model.isBusy(m), hubName = okH and hub.name or nil, menu = menu,
		wpMenu = wpMenu, waypointMarks = wpMarks, wpRowHover = wpRowHover,
		-- the last waypoint taken off (or not) by a row's ×, a mark's menu
		-- or wpdeleteone (model.dropWaypoint, spec 11.48): { group, line,
		-- k, stop, q, wp, state, at }
		wpDelete = m.wpDelete,
		-- the kind of the last sentence and the failure's dialog
		-- (model.say): { kind, text, seq, shown (it went
		-- up), why (when not), open (on screen now) }; the main buttons as
		-- last drawn { label, enabled, progress }
		messageKind = m.messageKind, dialog = bridge.dialogState(m), farDepot = bridge.farDepotState(m), switch = bridge.switchState(m), buttons = m.buttonsDrawn,
		-- the lines tab's open stop list's least height (ui.lua sideScrolls):
		-- { whole (the side scrolls, the foot at the list's end), need, room,
		-- rows (over the list) }
		sideScroll = m.sideScrollDrawn,
		-- the first row's buttons drawn grey with their reason (ui.lua
		-- segment, BHP-61), by group id: { { segment, value, tooltip,
		-- class } }
		blockedButtons = (function()
			local out = {}
			for gid, list in pairs(type(m.blockedDrawn) == "table" and m.blockedDrawn or {}) do out[tostring(gid)] = list end
			return out
		end)(),
		-- the Buttons drawn grey with their reason in the tooltip, enabled
		-- so the game shows it (ui.lua partsButton's why, BHP-88):
		-- { key (add:<group>:<k>, replace:<group>:<k>, build), tooltip,
		-- class }, by key; as the lines tab last drew them
		refusedButtons = (function()
			local out = {}
			for _, b in pairs(type(m.refusedDrawn) == "table" and m.refusedDrawn or {}) do out[#out + 1] = b end
			table.sort(out, function(x, y) return tostring(x.key) < tostring(y.key) end)
			return out
		end)(),
		-- the open vehicle lists' rows as the lines tab last drew them
		-- (ui.lua vehicleList), by "<group>:<k>" (k 0: a group with no
		-- lines): { nameRoom, width, rows = { { entity, name, occ, age,
		-- band, reached, ageClass, ageTip, purchase, lifespan } } }; age the
		-- text shown ("-" when not read), reached past its lifespan (spec
		-- 11.67), ageClass and ageTip the age's class and tooltip as drawn,
		-- purchase and lifespan (game ms) what reached was worked out from
		vehicleRows = m.vehRowsDrawn,
		-- whether the window shows the lifespan (spec 11.67 1,
		-- lifespan.read as model.refreshLive last read it): state, source
		-- ("params", "save"), raw, present, aging, why
		aom = type(m.aom) == "table" and { state = m.aom.state, source = m.aom.source, raw = m.aom.raw,
			present = m.aom.present, aging = m.aom.aging, why = m.aom.why } or nil,
		-- the last press of a vehicle row's name (controls.openVehicleWindow):
		-- { entity, ok (selectEntity went out), why, seq }
		lastVehWindow = m.lastVehWindow,
		-- the right button on a vehicle row (controls.vehRowRight, spec
		-- 11.72): { n, last, lastPress }; nil before the first
		vehMenu = m.vehMenu,
		-- the routes kept in the save (spec 4.3, 11.36: state.routeStore)
		routeStore = routestore.view(m.routeStore),
		-- the groups' order kept in the save (state.orderStore) and whether
		-- the open could read it (false: the groups are in the order of
		-- their line ids and nothing is written over it)
		orderStore = orderstore.view(m.orderStore), orderRead = m.orderRead == true,
		-- the last write of it: { what ("open", "build"), ok, put, why }
		orderWrite = m.orderWrite,
		-- the names the player gave the groups, kept in the save per line
		-- (state.nameStore), whether the open could read them, the last write
		-- { what ("name", "build"), ok, why }, and the bar's field while a
		-- name is typed (state.nameEdit: model.startNameEdit's)
		nameStore = namestore.view(m.nameStore), nameRead = m.nameRead == true, nameWrite = m.nameWrite,
		nameEdit = type(m.nameEdit) == "table" and { group = m.nameEdit.group, text = m.nameEdit.text } or nil,
		-- how the lines' platforms are picked now (spec 5.8, 11.49: round or
		-- greedy; the e2e's platformchoice)
		platformChoice = platformsMod.choice(),
		openStops = sortedKeys(m.openStops), openVeh = sortedKeys(m.openVeh), openVehLines = openVehLines, routes = routes, paths = paths, oneWays = oneWays,
		kindAutos = kindAutos,
		loopKinds = loopKinds,
		plannedWaypoints = plannedWaypoints, lineWaypoints = lineWaypoints, expectWaypoints = expectWaypoints,
		-- the last build's waypoints (spec 4.5 9, 8: built.waypointsSent,
		-- mismatchLegs; model.builtState)
		built = (function()
			local okB, b = pcall(model.builtState, m)
			return okB and b or nil
		end)(),
		oranges = oranges, lineRows = lineRows, nameTips = nameTips, consists = consists, lastBuy = m.lastBuy,
		-- base's store opened to add a consist and what came from it (spec
		-- 11.85, consistadd.state), the depots found for the kinds
		consistAdd = (function()
			local s = consistadd.state()
			s.depots = type(m.addDepots) == "table" and { bus = m.addDepots.bus, tram = m.addDepots.tram } or nil
			return s
		end)(),
		-- the window's last read of the occupancy record (spec 11.40 S11,
		-- model.readRecord; the plan's 4.2): at, ms, lines (decoded), why,
		-- off, unread, empty, reads
		recRead = (function()
			local R = m.recRead
			if type(R) ~= "table" then return nil end
			return { at = R.at, ms = R.ms, lines = R.n, why = R.why, off = R.off, offWhy = R.offWhy, unread = R.unread,
				empty = R.empty, reads = R.reads }
		end)(),
		buildings = buildings, track = trackState, warnings = warnings, map = map,
		trackCuts = trackCuts, lineNotes = lineNotes, buildBlocks = buildBlocks, routeNotes = routeNotes,
		routeUpdates = routeUpdates,
		-- the groups it rewrites for a better way (model.routeUpdateGroups)
		updates = (function()
			local okU, set = pcall(model.routeUpdateGroups, m)
			local list = {}
			for gid in pairs(okU and set or {}) do list[#list + 1] = gid end
			table.sort(list, function(a, b) return tostring(a) < tostring(b) end)
			return list
		end)(),
		-- the groups the build rewrites for their cut track (toBuild counts
		-- them as the button does, model.buildCounts)
		relay = (function()
			local okR, set = pcall(model.relayGroups, m)
			local list = {}
			for gid in pairs(okR and set or {}) do list[#list + 1] = gid end
			table.sort(list, function(a, b) return tostring(a) < tostring(b) end)
			return list
		end)(),
		unsorted = unsorted, showRanges = m.showRanges == true, stopInfo = stopInfo,
		-- the bars over and under the map as last drawn (spec 11.26 4, 5a:
		-- ui.lua topBar, bottomBar): top { ranges = "on" | "off" (the stops
		-- tab only), zoom }, legend (its entries' keys in order), undo and
		-- redo { enabled, tooltip, icon }
		bars = m.barsDrawn,
		-- the lines tab's route bar and weight rows as last drawn (spec 3.9,
		-- 11.36: ui.lua routeBar, weightRows; controls.routeBar): shown,
		-- switch, rowsShown, group, mode, enabled, name; the rows' item,
		-- level, icon, tooltip
		routeBar = m.routeBarDrawn, weightRows = m.weightRowsDrawn,
		-- the groups whose card the lines tab drew, and of them the one in
		-- the current group's ground (ui.lua's groupCard, bhp-card-current)
		cardsDrawn = sortedKeys(m.cardDrawn), cardsCurrent = currentCards(m.cardDrawn),
		-- the frame class each section was drawn with (spec 11.15: new,
		-- built, changed), by the group's id as text
		framesDrawn = framesOf(m.frameDrawn),
		-- whether each group's line rows were drawn with their values on a
		-- line of their own (section.lineValuesWrap: a row's estimate past
		-- the card), and the widest row's estimate (UI px), by the group's
		-- id as text, and the font setting the rows were worked out for
		-- (read.fontScale: "small", "medium", "large")
		valuesBelowDrawn = framesOf(m.valuesBelowDrawn), valuesWidthDrawn = framesOf(m.valuesWidthDrawn),
		fontScale = m.fontScale,
		-- what each group's swatch was drawn as ("chooser", "plain"), by
		-- the group's id as text, and the last colour a group took
		-- (model.setColor, model.syncColors)
		swatchesDrawn = framesOf(m.swatchDrawn), lastColor = m.lastColor,
		-- the base game's path search as the window saw it at open, and its
		-- last call (model.pathProbe)
		pathProbe = model.pathProbe(m),
		-- what the view the window opened at left out (model.viewPoints,
		-- spec 11.22: { cargo, far } stops) and bus or tram for a group the
		-- planner makes now (model.firstMode: a tram depot in m.depots)
		viewLeft = m.viewLeft, firstMode = model.firstMode(m),
		-- the last click on the map (controls' notePick; spec 11.9) and the
		-- map's mouse: the button that drags it, the one that moved it last
		-- (button, moves, dx, dy) and the events it got by type.button
		lastPick = m.lastPick,
		-- the stop whose range the map shows under the mouse (a mark's or a
		-- stop row's, spec 11.24), and whether a row's locate keeps it
		hover = m.hover, hoverKept = m.hoverKept, hoverHub = m.hoverHub == true or nil,
		mouse = { panButton = controls.panButton(), lastPan = m.lastPan, counts = m.mouseCounts or {} },
		-- the stop rows' drags (spec 11.23): the player's drags are read
		-- here, as a tool sends none
		dnd = controls.dndRead(m),
		-- the mouse over the stop rows (spec 11.24): whether a redraw sends
		-- the rows Entered again and again is read here
		rowHover = controls.rowHoverRead(m),
		-- the other lines' ways searched along the streets (spec 11.29 2,
		-- model.prepareOtherWays): lines, legs, found, none, candidates, outside, ms, at, asked;
		-- at changes only when something was searched, not on a redraw
		otherWays = m.otherWays,
		-- the lane graph (spec 5.7 1, 11.36; model.readLanes): reads, ms,
		-- town, why, the counts (edges, nodes, streets, junctions,
		-- stations, parts, bad, loops), failed, firstFailed, searches,
		-- capped, skipped, current (false: the counts are of an earlier
		-- read); nil before the first open's call
		lanes = model.lanesState(m),
		-- the last locate button's press (spec 11.29 3, model.locate): the
		-- stop, the point the map went to and what the game's camera did
		-- { sent, read, kept = { before, after } (z, w, q), error }
		locate = m.locate,
		-- the mouse over a group's 両回りループ (spec 11.28): the one-way
		-- streets on the map only then
		onewayHover = controls.kindHoverRead(m),
		-- the stop lists' rows as last drawn (spec 3.6, 11.26: the grip, the
		-- excluded word), by the group's id as text
		listRows = m.listDrawn,
		-- the row a window's button marked (controls.markRow) and the scroll
		-- to it (state.mark)
		mark = bridge.markState(m),
		-- the stops placed by hand (state.hand)
		hand = handState(m),
		-- the open's turn of the loops (spec 11.26 11b) and the stop lists'
		-- waiting people, by the group's id as text (rotated, waits above)
		rotated = rotated, waits = waits,
		-- the stops tab's excluded list's rows as last drawn
		-- (section.excludedRowLayout): { stop, room,
		-- width, beside, lines, tagBelow, fontPx, text }; nil when that tab
		-- drew no excluded stop
		excludedRows = m.excludedRowsDrawn,
		-- the game's lines against those the groups were made from (spec
		-- 11.82, linewatch.lua)
		lineWatch = bridge.lineWatchState(m),
		-- the plan's stops deleted in the game while the window is open
		goneWatch = bridge.goneWatchState(m),
		-- the numbers beside the tabs (spec 11.14: model.coverage, the
		-- count the window draws)
		coverage = okC and cover or nil,
	}
end

------------------------------------------------------------------------
-- running one request
------------------------------------------------------------------------

local function needPlanner()
	local p = bridge.planner
	if not p then return nil, "the planner is not open (send open first)" end
	if not p.m then return nil, "the planner window shows an error: " .. tostring(p.error or "?") end
	return p
end

local function needStop(m, id)
	if planMod.stop(m.state, id) then return true end
	return nil, "no stop " .. tostring(id) .. " in the plan of town " .. tostring(m.town)
end

local function needGroup(m, gid)
	if planMod.group(m.state, gid) then return true end
	local ids = {}
	for _, g in ipairs(m.state.groups) do ids[#ids + 1] = tostring(g.id) end
	return nil, "no group " .. tostring(gid) .. " (groups: " .. table.concat(ids, ", ") .. ")"
end

-- Each returns a report (changed, disabled, started), or nil and an error,
-- or { wait = fn } for a report that comes on a later poll (fn returns the
-- report, or nil while it waits, or nil and an error).
local RUN = {}

function RUN.open(args, gameCtx)
	local p = bridge.planner
	local gc = gameCtx or (p and p.gameCtx)
	if not gc then
		return nil, "no window to open the planner from: open the town's window first (tf3ctl window --town ...)"
	end
	local before = p and p.token
	diag.mark("open: request", "town " .. tostring(args.town) .. ", parts " .. tostring(args.parts or "all"))
	bridge.env.ui().open(gc, args.town, args.parts)
	return { wait = function()
		local q = bridge.planner
		if not q or q.token == before or q.town ~= args.town then return nil end
		diag.mark("open: the window answered")
		if not q.m then return nil, "the planner could not open: " .. tostring(q.error or "?") end
		return { changed = true, parts = q.parts }
	end }
end

-- The game bar button's press (gamebar.press, the button's own function).
-- open and switch answer once the planner on that town drew, close once it
-- went; none at once (no town).
function RUN.gamebar()
	local p = bridge.planner
	local before = p and p.token
	local r = bridge.env.gamebar().press()
	if r.action == "failed" then return nil, "the press failed: " .. tostring(r.why) end
	if r.action == "none" then return { changed = false, gamebar = r } end
	if r.action == "close" then
		return { wait = function()
			if bridge.planner and bridge.planner.token == before then return nil end
			return { changed = true, gamebar = r }
		end }
	end
	return { wait = function()
		local q = bridge.planner
		if not q or q.token == before or q.town ~= r.town then return nil end
		if not q.m then return nil, "the planner could not open: " .. tostring(q.error or "?") end
		return { changed = true, gamebar = r }
	end }
end

-- The planner button of a line, vehicle or station window (jump.press,
-- the button's own function). open, switch and reload answer once the
-- planner on that town drew, refocus and none at once.
local function jumpAnswer(r, before)
	if r.action == "failed" then return nil, "the press failed: " .. tostring(r.why) end
	if r.action == "none" or r.action == "refocus" then return { changed = r.action == "refocus", jump = r } end
	return { wait = function()
		local q = bridge.planner
		if not q or q.token == before or q.town ~= r.town then return nil end
		if not q.m then return nil, "the planner could not open: " .. tostring(q.error or "?") end
		return { changed = true, jump = r }
	end }
end

function RUN.jump(args, gameCtx)
	local p = bridge.planner
	local before = p and p.token
	return jumpAnswer(bridge.env.jump().press(args.kind, args.entity, gameCtx or (p and p.gameCtx)), before)
end

-- The line manager's button (lmbutton.press, its own function): the line
-- chosen there now, in base's default window container as the button's.
function RUN.lmjump()
	local p = bridge.planner
	local before = p and p.token
	return jumpAnswer(bridge.env.lmbutton().press(), before)
end

function RUN.close()
	local p, err = bridge.planner, nil
	if not p then return nil, "the planner is not open" end
	local token = p.token
	if not bridge.env.ui().close() then err = "the planner window has no close function" end
	if err then return nil, err end
	return { wait = function()
		if bridge.planner and bridge.planner.token == token then return nil end
		return { changed = true }
	end }
end

local function withPlanner(fn)
	return function(args)
		local p, err = needPlanner()
		if not p then return nil, err end
		local rep, why = fn(p.m, args, p)
		if rep and rep.changed then p.refresh() end
		return rep, why
	end
end

RUN.option = withPlanner(function(m, a)
	local can = controls.canChooseOption(m)
	return { changed = controls.chooseOption(m, a.option), disabled = not can }
end)

RUN.click = withPlanner(function(m, a)
	local ok, err = needStop(m, a.stop)
	if not ok then return nil, err end
	return { changed = controls.clickStop(m, a.stop, bridge.env.buildMod()) }
end)

-- the mouse's own order: the first click, then the double click event
RUN.double = withPlanner(function(m, a)
	local ok, err = needStop(m, a.stop)
	if not ok then return nil, err end
	local first = controls.clickStop(m, a.stop, bridge.env.buildMod())
	local second = controls.doubleClickStop(m, a.stop)
	return { changed = first or second }
end)

RUN.menu = withPlanner(function(m, a, p)
	local ok, err = needStop(m, a.stop)
	if not ok then return nil, err end
	controls.openMenu(m, a.stop)
	if a.item == nil then return { changed = true } end
	if not controls.pickMenu(m, a.item) then
		local keys = {}
		for _, it in ipairs(controls.menuItems(m)) do
			keys[#keys + 1] = it.key
			if it.key == a.item and it.why then
				p.refresh()
				return nil, "the menu of " .. a.stop .. ": " .. a.item .. " cannot be pressed (" .. it.why .. ")"
			end
		end
		p.refresh() -- the menu is open, as after the right click
		return nil, "the menu of " .. a.stop .. " has no entry " .. a.item .. " (it has: " .. table.concat(keys, ", ") .. ")"
	end
	return { changed = true }
end)

-- The stops placed by hand: the mouse's own functions.
RUN.handmode = withPlanner(function(m, a)
	return { changed = controls.setAddMode(m, a.on == "on"), hand = handState(m) }
end)

RUN.handhold = withPlanner(function(m, a)
	local ok, err = needStop(m, a.stop)
	if not ok then return nil, err end
	return { changed = controls.holdStop(m, a.stop), hand = handState(m) }
end)

-- (no redraw of the window: the layer over the map follows by itself, as
-- with the mouse, so its times are the mouse's)
function RUN.handaim(a)
	local p, err = needPlanner()
	if not p then return nil, err end
	if not model.handMode(p.m) then return nil, "no stop is placed by hand now (send handmode or handhold first)" end
	local changed = controls.handAimAt(p.m, a.x, a.y)
	return { changed = changed, hand = handState(p.m) }
end

RUN.handclick = withPlanner(function(m, a)
	if not model.handMode(m) then return nil, "no stop is placed by hand now (send handmode or handhold first)" end
	if (a.x == nil) ~= (a.y == nil) then return nil, "x and y go together" end
	if a.x ~= nil then controls.handAimAt(m, a.x, a.y) end
	return { changed = controls.handClick(m, bridge.env.buildMod()), hand = handState(m) }
end)

RUN.handcancel = withPlanner(function(m)
	return { changed = controls.handRight(m), hand = handState(m) }
end)

RUN.erase = withPlanner(function(m, a)
	local ok, err = needStop(m, a.stop)
	if not ok then return nil, err end
	-- (the lines that stop there now, as the menu's opening reads them)
	local s = planMod.stop(m.state, a.stop)
	if s and s.entity ~= nil then model.readStopLines(m, s.entity) end
	local why, n = model.eraseRefused(m, a.stop)
	return { changed = controls.eraseStop(m, a.stop), why = why, lines = n, hand = handState(m) }
end)

for name in pairs({ unerase = true, unmove = true }) do
	RUN[name] = withPlanner(function(m, a)
		local ok, err = needStop(m, a.stop)
		if not ok then return nil, err end
		local why = model.unmarkRefused(m, a.stop)
		return { changed = controls[name](m, a.stop), why = why, hand = handState(m) }
	end)
end

RUN.hub = withPlanner(function(m, a)
	if a.candidate ~= nil then
		local ids = {}
		for _, c in ipairs(m.snap.hubs) do
			-- a train station is shown, not a hub to choose: changed false,
			-- rail true
			if c.id == a.candidate then
				return { changed = controls.pickHub(m, a.candidate), rail = c.kind == "rail" or nil }
			end
			ids[#ids + 1] = tostring(c.id)
		end
		return nil, "no hub candidate " .. tostring(a.candidate) .. " on the map (candidates: "
			.. (#ids > 0 and table.concat(ids, ", ") or "none") .. ")"
	end
	if not m.snap.hubs[a.index] then
		return nil, "the hub list has " .. #m.snap.hubs .. " entries, not " .. tostring(a.index)
	end
	return { changed = controls.pickHubIndex(m, a.index), rail = m.snap.hubs[a.index].kind == "rail" or nil }
end)

-- A press of a first-row segment's button through the handler the
-- window drew (ui.lua segment, BHP-61): a grey one does nothing.
RUN.segpress = withPlanner(function(m, a, p)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	local press = type(m.segPressDrawn) == "table" and m.segPressDrawn[a.group]
	local fn = type(press) == "table" and press[a.segment] or nil
	if type(fn) ~= "function" then
		return nil, "group " .. tostring(a.group) .. "'s " .. a.segment .. " segment is not drawn (the lines tab draws it)"
	end
	local seg = section.SEG[a.segment]
	if not seg[a.index] then return nil, a.segment .. " has " .. #seg .. " buttons" end
	local g = planMod.group(m.state, a.group)
	local function now() return a.segment == "mode" and planMod.mode(g) or g.kind end
	local before = now()
	local blocked = false
	for _, b in ipairs(type(m.blockedDrawn) == "table" and m.blockedDrawn[a.group] or {}) do
		if b.segment == a.segment and b.value == seg[a.index].value then blocked = true end
	end
	fn(a.index, 1)
	local after = now()
	-- (a change draws again through withPlanner)
	return { pressed = true, blocked = blocked, changed = after ~= before, value = after,
		selected = section.segIndex(a.segment, after) }
end)

-- The failure's dialog closed, as its 閉じる: the
-- e2e cannot click it. No planner needed (the dialog can outlive it).
function RUN.dialogclose()
	return { changed = replaceDialog.closeNotice(nil) }
end

-- The answer to the question about a far depot (spec 11.83), its buttons'
-- own functions.
RUN.fardepot = withPlanner(function(m, a)
	local shown = replaceDialog.farShown() ~= nil
	local done = shown and replaceDialog.pressFar(a.ok == true)
	return { changed = done, started = (done and a.ok == true) or nil, disabled = not shown or nil,
		why = not shown and (m.farAsk and "waiting" or "none") or nil }
end)

-- "Show depot" of one of its rows (spec 11.91), the button's own function.
RUN.fardepotshow = withPlanner(function(m, a)
	if m.farAsk and not replaceDialog.farShown() then return { changed = false, disabled = true, why = "waiting" } end
	local moved, why = bridge.showFarDepot(m, a.index)
	return { changed = moved, disabled = why == "none" or nil, why = why, shownDepot = m.farAsk and m.farAsk.shownDepot or nil }
end)

RUN.tab = withPlanner(function(m, a) return { changed = controls.setTab(m, a.tab) } end)

-- The stops tab's range toggle under the map (controls.setRanges): show
-- on / off, or switched as a press when not given.
RUN.ranges = withPlanner(function(m, a)
	local on = nil
	if a.show ~= nil then on = a.show == "on" end
	return { changed = controls.setRanges(m, on), showRanges = m.showRanges == true }
end)

-- The mouse over a stop's mark (the map's onHover): the stop whose range
-- is drawn darker (present.FILL.HOVER_ALPHA), so the e2e can read that
-- disc in fillstate; without stop, the mouse leaves. The game's own zone
-- circle the mouse also shows is not drawn (game GUI, not the planner's).
-- hub = on: over the hub's tag or H (ui.lua hoverHub): its stop hovered
-- as a stop's mark, or for a hub with no stop of its own its name only
-- (m.hoverHub).
RUN.hover = withPlanner(function(m, a)
	if a.stop ~= nil then
		local ok, err = needStop(m, a.stop)
		if not ok then return nil, err end
	end
	local stop, onHub = a.stop, nil
	if a.hub == "on" then
		if a.stop ~= nil then return nil, "stop or hub, not both" end
		stop = planMod.hubStopId(m.state)
		if stop == nil then onHub = true end
	end
	local changed = m.hover ~= stop or (m.hoverHub == true) ~= (onHub == true)
	m.hover, m.hoverHub = stop, onHub
	-- as the map's onHover: a row's locate is no longer kept (spec 11.24)
	-- (without stop, the mouse leaves: nothing kept either)
	m.hoverKept, m.hoverRow = nil, nil
	return { changed = changed, hover = m.hover, hoverHub = m.hoverHub }
end)

RUN.place = withPlanner(function(m, _, p)
	local can = controls.canPlace(m)
	local changed = controls.place(m, bridge.env.buildMod(), p.refresh)
	return { changed = changed, disabled = not can, started = changed }
end)

RUN.undo = withPlanner(function(m)
	local can = controls.canUndo(m)
	return { changed = controls.undo(m), disabled = not can }
end)

-- "読み直す" of the lines tab (spec 11.82), the button's own function,
-- also when it is not shown.
function RUN.linesreread()
	local p, err = needPlanner()
	if not p then return nil, err end
	if not p.reread then return nil, "this window has no lines to read again" end
	if not controls.canReread(p.m) then return { changed = false, disabled = true } end
	local ok, why = p.reread("button")
	return { changed = ok, why = why }
end

RUN.redo = withPlanner(function(m)
	local can = controls.canRedo(m)
	return { changed = controls.redo(m), disabled = not can }
end)

-- A click on the map at (x, y) metres (spec 11.9): the line clicks'
-- choice (controls.pickMetres), without the mouse. Answers changed, the
-- current group after it and the lastPick record.
RUN.pick = withPlanner(function(m, a)
	local changed = controls.pickMetres(m, a.x, a.y)
	return { changed = changed, current = m.state.current, lastPick = m.lastPick }
end)

-- The list's scroll to the current group's section, asked now
-- (BHP-40): the same call as after a click on the map (ui.lua
-- scrollToCurrent, on the map's next frame), no change of the plan. Read
-- what it did with layoutrect's card.tried.
RUN.scrollto = withPlanner(function(m)
	controls.askScroll(m, m.state.current, true)
	return { changed = false, group = m.state.current, n = m.scrollTo.n }
end)

-- Whether the list's scroll is called again until the section is in the
-- list (controls.setScrollRetry; on is play's), in no save.
function RUN.scrollretry(a)
	return { changed = controls.setScrollRetry(a.retry == "on"), scrollRetry = controls.scrollRetry() and "on" or "off" }
end

-- The swatch as base's colour chooser or the plain square
-- (controls.setSwatchChooser), for every planner of this Lua state, in no
-- save; the open planner is drawn again.
function RUN.swatchchooser(a)
	local changed = controls.setSwatchChooser(a.chooser == "on")
	local p = bridge.planner
	if changed and p and p.refresh then p.refresh() end
	return { changed = changed, chooser = controls.swatchChooser() and "on" or "off" }
end

-- How the lines' platforms are picked (spec 5.8, 11.49 §6: platforms.
-- setChoice), round or greedy, for every planner of this Lua state, in no
-- save; the open planner is drawn again (its ways' keys change, so they
-- are asked again).
function RUN.platformchoice(a)
	local changed = platformsMod.setChoice(a.choice)
	local p = bridge.planner
	if changed and p and p.refresh then p.refresh() end
	return { changed = changed, platformChoice = platformsMod.choice() }
end

-- The button that drags the map (controls.setPanButton): right (play's)
-- or left, for every planner of this Lua state, in no save.
function RUN.panbutton(a)
	return { changed = controls.setPanButton(a.button), panButton = controls.panButton() }
end

RUN.current = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	return { changed = controls.setCurrent(m, a.group) }
end)

RUN.kind = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	-- blocked: a kind the card draws grey (model.kindRefused): the loop
	-- both ways on a one-way street (spec 11.28), both loops while the
	-- group is short of stops (spec 11.38); changed is false then
	local refused = model.kindRefused(m, planMod.group(m.state, a.group) or {})
	return { changed = controls.setKind(m, a.group, a.kind),
		blocked = (refused and refused[a.kind] ~= nil) or nil }
end)

-- The answer to the question before buses and trams are switched (spec 11.87),
-- its buttons' own functions; one not up yet (a failure's dialog before it) is
-- answered all the same. Whether there was one.
local function answerSwitch(m, yes)
	if not m.switchAsk then return false end
	if replaceDialog.switchShown() then return replaceDialog.pressSwitch(yes == true) end
	return model.switchAnswer(m, yes == true and "yes" or "no")
end

RUN.mode = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	-- blocked: refused for a tram-only stop in the group (model.modeRefused)
	local refused = model.modeRefused(m, planMod.group(m.state, a.group) or {})
	local out = { changed = controls.setMode(m, a.group, a.mode), disabled = model.editBlocked(m) or nil,
		blocked = (refused and refused[a.mode] ~= nil) or nil }
	-- switch: a question about a switch that is up is answered with it (the
	-- button itself asks nothing, spec 11.87)
	if a.switch ~= nil then out.answered = answerSwitch(m, a.switch) end
	return out
end)

-- the route switch and the weight rows (spec 3.9, 11.36): every part
-- given in one change (model.setRoute, which the buttons' controls.setRoute
-- calls a part at a time), so one Undo step; why: what kept it from
-- changing ("busy"; "blocked": a tram group's grey 標準, spec 3.9 11.51,
-- blocked = true; "bus": a bus group has no track row, spec 11.44;
-- "same": the value it has). route.mode: the one its lines are made by
-- (plan.routeUsed: a tram group's 標準｜カスタム)
RUN.route = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	local change = {}
	for _, k in ipairs({ "mode", "turn", "homes", "hub", "track" }) do
		if a[k] ~= nil then change[k] = a[k] end
	end
	if next(change) == nil then return nil, "give mode, turn, homes, hub or track" end
	local changed, refused = model.setRoute(m, a.group, change)
	local g = planMod.group(m.state, a.group)
	local why = nil
	if not changed then
		local tram = planMod.mode(g) == "tram"
		why = (model.editBlocked(m) and "busy") or (refused == "blocked" and "blocked")
			or (not tram and change.track ~= nil and "bus") or "same"
	end
	local r = planMod.routeUsed(g)
	return { changed = changed, why = why, disabled = model.editBlocked(m) or nil, blocked = refused == "blocked" or nil,
		route = { mode = r.mode, turn = r.turn, homes = r.homes, hub = r.hub,
			track = planMod.mode(g) == "tram" and weights.trackLevel(r) or nil } }
end)

RUN.nohub = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	local on = nil
	if a.on ~= nil then on = a.on == "on" end
	local changed = controls.setNoHub(m, a.group, on)
	return { changed = changed, noHub = planMod.group(m.state, a.group).noHub == true,
		disabled = model.editBlocked(m) or nil }
end)

-- a colour chosen in a group's swatch (controls.setColor, the chooser's
-- own function): its answer has the group's colour after it and the
-- lines the command went to
RUN.setcolor = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	local can = controls.canSetColor(m, a.group)
	local changed, sent = controls.setColor(m, bridge.env.buildMod(), a.group, { a.r, a.g, a.b })
	local g = planMod.group(m.state, a.group)
	return { changed = changed == true, rgb = model.groupRGB(g), sent = sent or 0, disabled = not can or nil }
end)

-- A group's name as the bar's field gives it on Enter (model.setGroupName,
-- after a field left open is taken, as any press takes it). Refused while a
-- build runs, as the pencil is.
RUN.groupname = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	if model.editBlocked(m) then return { changed = false, disabled = true } end
	model.settleName(m)
	local changed = model.setGroupName(m, a.group, a.name)
	local g = planMod.group(m.state, a.group)
	-- (name: what the window shows now; customName nil: its number's)
	return { changed = changed, name = planMod.groupName(g), customName = g.customName }
end)

-- The pencil of the bar over the map (on, the lines tab's current group),
-- and Esc in its field (off: the name stays).
RUN.groupedit = withPlanner(function(m, a)
	if a.on == "off" then
		return { changed = m.nameEdit ~= nil and controls.renameCancelled(m, m.nameEdit.seq) }
	end
	local can = controls.canRename(m)
	return { changed = controls.openRename(m), disabled = not can or nil,
		nameEdit = m.nameEdit and { group = m.nameEdit.group, text = m.nameEdit.text } or nil }
end)

-- - and + of a group with no lines (spec 3.6, 11.11): the planned number
-- only. A group with lines has none (disabled).
RUN.veh = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	if a.delta < 0 then
		local can = controls.canVehMinus(m, a.group)
		return { changed = controls.vehMinus(m, a.group), disabled = not can }
	end
	local can = controls.canVehPlus(m, a.group)
	return { changed = controls.vehPlus(m, a.group), disabled = not can }
end)

-- the line row k of a group by its lane: of a loop both ways the line that
-- runs that way (model.lineTurn, as its row says); no lane: 1. Any other
-- group: ccw 2, a line it does not have
function bridge.laneK(m, a)
	if a.lane == nil then return 1 end
	local g = planMod.group(m.state, a.group)
	if g and type(g.lines) == "table" and #g.lines == 2 then
		for k = 1, 2 do
			if model.lineTurn(m, g, k) == a.lane then return k end
		end
	end
	return a.lane == "ccw" and 2 or 1
end

RUN.toggle = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	-- scroll: the list's scroll asked by opening it (m.scrollTo.n, as
	-- scrollto's n; nil when closed), read with layoutrect's card.tried
	if a.list == "stops" then
		local before = type(m.scrollTo) == "table" and m.scrollTo.n or nil
		local changed = controls.toggleStops(m, a.group)
		local n = type(m.scrollTo) == "table" and m.scrollTo.n or nil
		return { changed = changed, scroll = (n ~= before) and n or nil }
	end
	local g = planMod.group(m.state, a.group)
	return { changed = controls.toggleVehicles(m, a.group, model.hasLineRows(g) and bridge.laneK(m, a) or 0) }
end)

-- a line row's occupancy, the button of its occupancy record (spec 11.40
-- 3): the click's own function; k, else the lane, else 1
RUN.rectoggle = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	local k = a.k or bridge.laneK(m, a)
	local changed, why = controls.toggleRecord(m, a.group, k)
	return { changed = changed == true, open = controls.recordOpen(m, a.group, k), why = not changed and why or nil }
end)

RUN.consist = withPlanner(function(m, a)
	local c = m.consists and m.consists[a.kind]
	-- a key the list does not have is a mistake in the test, not "no change"
	if c and #(c.list or {}) > 0 and not consistMod.find(c.list, a.key) then
		local keys = {}
		for _, row in ipairs(c.list) do keys[#keys + 1] = row.pick or row.key end
		return nil, "consist " .. tostring(a.key) .. " is not in the " .. tostring(a.kind) .. " list (" .. table.concat(keys, " / ") .. ")"
	end
	local changed = controls.chooseConsist(m, a.kind, a.key)
	return { changed = changed, chosen = c and c.chosen or nil,
		disabled = model.editBlocked(m) or not (c and c.list and #c.list > 0) or nil }
end)

-- The "+" beside the buses' list (spec 11.85), its click's own function.
RUN.consistadd = withPlanner(function(m, a, p)
	local opened, why = controls.openConsistStore(m, a.kind, p.gameCtx)
	return { changed = opened, disabled = not opened or nil, why = why }
end)

-- The trams' consist window: opened by its button's function, or closed by
-- its x's.
RUN.consistwin = withPlanner(function(_, a)
	local win = bridge.consistWin
	local was = win.isOpen()
	if a.open ~= "off" then win.open() else win.close() end
	return { changed = win.isOpen() ~= was, open = win.isOpen() }
end)

-- A press in it, by the function its button, head, row or field calls.
RUN.consistedit = withPlanner(function(_, a)
	local win, w = bridge.consistWin, a.what
	local args = ({ show = { a.key }, add = { a.key }, sort = { a.col }, name = { a.text or "", true }, answer = { a.yes == "on" },
		more = { a.i }, less = { a.i }, flip = { a.i }, move = { a.i, a.to, a.place ~= "after" } })[w] or {}
	local changed, why = win.run(w, args[1], args[2], args[3])
	return { changed = changed == true, why = why, open = win.isOpen() }
end)

-- A vehicle bought in a depot by the test, handed over as base's store hands
-- one (the mouse of the test cannot press the store's own button).
RUN.consistgot = withPlanner(function(m, a)
	local it = consistadd.got(a.vehicle)
	return { changed = it.listed, key = it.key, sold = it.sold, why = it.why }
end)

-- The settings' window (spec 11.90): opened by the gear's own function, or
-- closed by its x's.
RUN.settings = withPlanner(function(_, a)
	local was, open = settingsWin.isOpen(), a.open ~= "off"
	if open then bridge.openSettings() else bridge.closeSettings() end
	return { changed = settingsWin.isOpen() ~= was, open = settingsWin.isOpen() }
end)

-- A setting changed by the window's own function; value "default" for the
-- key "all": all put back, by its button's.
RUN.setting = withPlanner(function(_, a)
	local all = a.key == "all"
	if all and a.value ~= "default" or not all and not settings.valid(a.key, a.value) then
		return nil, "no such setting or value: " .. tostring(a.key) .. " " .. tostring(a.value)
	end
	local changed, why = bridge.changeSetting(not all and a.key or nil, a.value)
	return { changed = changed, why = why, values = settings.view().values }
end)

-- a line row of a group with lines, or why there is none
local function lineRow(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	local g = planMod.group(m.state, a.group)
	if not model.hasLineRows(g) then return nil, "group " .. tostring(a.group) .. " has no lines in the game (use veh)" end
	local r = model.lineRows(m, g)[bridge.laneK(m, a)]
	if not r then return nil, "group " .. tostring(a.group) .. " has no line " .. tostring(a.lane) end
	return g, r
end

RUN.addconsist = withPlanner(function(m, a, p)
	local g, r = lineRow(m, a)
	if not g then return nil, r end
	-- (grey for the question, as while a purchase runs: which of the two)
	if r.add.disabled then
		return { changed = false, disabled = true, why = m.farAsk and not model.isBusy(m) and "farDepot" or r.add.why }
	end
	local started = controls.addConsist(m, bridge.env.buildMod(), a.group, r.k, p.refresh)
	return { changed = started, started = started, why = not started and (m.farAsk and "farDepot" or m.switchAsk and "switch") or nil }
end)

RUN.replace = withPlanner(function(m, a, p)
	local g, r = lineRow(m, a)
	if not g then return nil, r end
	if r.replace.disabled then return { changed = false, disabled = true, why = r.replace.why } end
	local d = model.replaceDialog(m, g, r.k)
	local shown = { n = d.n, label = d.label, cost = d.cost, costKind = d.costKind, text = d.text, line = d.line,
		group = a.group, k = r.k, consist = d.consist, vehicles = d.vehicles, wire = d.wire }
	if a.confirm ~= true then
		return { changed = false, n = d.n, label = d.label, cost = d.cost, costKind = d.costKind, text = d.text, wire = d.wire }
	end
	local started = controls.replaceLine(m, bridge.env.buildMod(), a.group, r.k, p.refresh, shown)
	return { changed = started, started = started, n = d.n, label = d.label, cost = d.cost, costKind = d.costKind }
end)

-- A press of a lines tab's Button through the click's own function as
-- last drawn (ui.lua partsButton, m.pressDrawn; BHP-88): add (a
-- line row's 1 編成増やす), replace (入れ替え: opens its dialog as the
-- click does) or build (路線を作る). A grey one (state.refusedButtons) does
-- nothing; a pressable one does what the click does. Answers pressed,
-- refused, changed (the plan's text, busy, the last purchase's record or
-- the dialog's changed), busy
RUN.buttonpress = withPlanner(function(m, a)
	local key
	if a.button == "build" then
		key = "build"
	else
		local ok, err = needGroup(m, a.group)
		if not ok then return nil, err end
		key = a.button .. ":" .. a.group .. ":" .. bridge.laneK(m, a)
	end
	local fn = type(m.pressDrawn) == "table" and m.pressDrawn[key] or nil
	if type(fn) ~= "function" then
		return nil, key .. " is not drawn (the lines tab draws it; add and replace: a line row of a built group)"
	end
	local refused = type(m.refusedDrawn) == "table" and m.refusedDrawn[key] ~= nil
	local function snap()
		return { plan = codec.planToText(m.state, { window = true }), busy = model.isBusy(m), buy = m.lastBuy,
			dialog = type(m.dialog) == "table" and m.dialog.seq or nil }
	end
	local before = snap()
	fn()
	local after = snap()
	local changed = before.plan ~= after.plan or before.busy ~= after.busy or before.buy ~= after.buy
		or before.dialog ~= after.dialog
	-- (a change draws again through withPlanner)
	return { pressed = true, refused = refused, changed = changed, busy = after.busy, key = key }
end)

-- A press of a vehicle row's name through the click's own function as
-- last drawn (ui.lua vehicleList, m.pressDrawn "vehwin:<entity>"): the
-- vehicle's window opens as the click opens it (controls.openVehicleWindow,
-- selectEntity with stack true). Answers pressed, sent (the event went
-- out), why (its error), fireType (the type of the fireEvent it was
-- given, BHP-89) and pressSeq (state.lastVehWindow's seq)
RUN.vehwindow = withPlanner(function(m, a)
	local key = "vehwin:" .. tostring(a.vehicle)
	local fn = type(m.pressDrawn) == "table" and m.pressDrawn[key] or nil
	if type(fn) ~= "function" then
		return nil, "vehicle " .. tostring(a.vehicle) .. "'s row is not drawn (open its line row's vehicle list on the lines tab)"
	end
	local before = type(m.lastVehWindow) == "table" and m.lastVehWindow.seq or 0
	fn()
	local w = type(m.lastVehWindow) == "table" and m.lastVehWindow or {}
	-- (pressSeq, not seq: the report's seq is the request's)
	return { pressed = true, sent = (w.seq or 0) > before and w.ok == true, why = w.why, fireType = w.fireType,
		pressSeq = w.seq, changed = false }
end)

-- A vehicle row's right-click menu (spec 11.72, vehmenu.lua): the same
-- open as the row's right press (its row's opener, as last drawn: the
-- menu at the name's bottom left; x, y given: there). item given: then
-- that line's press, as its click (a grey or hidden one sends nothing and
-- says why); confirm with item replace: the replace dialog's 入れ替える as
-- well. Answers once the game did (sell, a send): changed, opened, why,
-- picked, vehMenu (vehmenu.read).
RUN.vehmenu = withPlanner(function(m, a)
	local rows = type(m.vehMenuRows) == "table" and m.vehMenuRows or {}
	local opener = rows[a.vehicle]
	if type(opener) ~= "table" or type(opener.open) ~= "function"
		or not controls.vehiclesOpen(m, opener.group, opener.k) then
		return nil, "vehicle " .. tostring(a.vehicle) .. "'s row is not drawn (open its line row's vehicle list on the lines tab)"
	end
	local okO, whyO
	if a.x ~= nil and a.y ~= nil then
		okO, whyO = opener.open(a.x, a.y)
	else
		okO, whyO = opener.open()
	end
	local out = { opened = okO == true, why = whyO }
	if okO ~= true or a.item == nil then
		out.changed = okO == true
		out.vehMenu = vehmenu.read(m)
		return out
	end
	local c = vehmenu.current(m)
	local row = nil
	for _, r in ipairs(c and c.rows or {}) do if r.key == a.item then row = r end end
	local r
	if row then
		r = row.pick()
	else
		-- not drawn (not shown): the press's own refusal, recorded
		r = controls.vehMenuPick(m, a.item, {})
	end
	out.picked = { ran = r and r.ran == true, why = r and r.why }
	out.changed = true
	if a.item == "replace" then
		if r and r.ran and a.confirm == true then out.confirmed = replaceDialog.confirm() == true end
		out.dialog = replaceDialog.shown()
		out.vehMenu = vehmenu.read(m)
		return out
	end
	if not (r and r.ran) then
		out.vehMenu = vehmenu.read(m)
		return out
	end
	return { wait = function()
		local st = vehmenu.read(m)
		if st.lastSent and st.lastSent.sent and st.lastSent.ok == nil and st.lastSent.why == nil then return nil end
		out.vehMenu = st
		return out
	end }
end)

-- Closes the vehicle row's menu (its own key only). Answers changed (one
-- was open), vehMenu.
RUN.vehmenuclose = withPlanner(function(m)
	return { changed = vehmenu.close("vehmenuclose", m) == true, vehMenu = vehmenu.read(m) }
end)

-- skipFirst: the tram lines made without the waypoints worked out before
-- (spec 8, 11.44), for the rewrite after it (4.5 9b) to have some to put
-- switch: the answer to the question before buses and trams are switched on
-- running lines (spec 11.87), of the one that is up, else of the one this press
-- asks; without it a press that asks answers asked and starts nothing
RUN.build = withPlanner(function(m, a, p)
	if a.switch ~= nil and m.switchAsk then
		local done = answerSwitch(m, a.switch)
		return { changed = done, started = (done and a.switch == true) or nil }
	end
	local can = controls.canBuild(m)
	local changed, how = controls.build(m, bridge.env.buildMod(), p.refresh, { skipFirst = a.skipFirst == true })
	if how == "refused" then return { changed = false, refused = true } end
	if how == "asked" then
		if a.switch == nil then return { changed = false, asked = true } end
		local done = answerSwitch(m, a.switch)
		return { changed = done, asked = true, started = (done and a.switch == true) or nil }
	end
	return { changed = changed, disabled = not can, started = changed }
end)

RUN.move = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	local inGroup = false
	-- the placed stops: the lines tab lists only those (plan.placedGroupStops)
	for _, s in ipairs(planMod.placedGroupStops(m.state, a.group)) do
		if s.id == a.stop then inGroup = true end
	end
	if not inGroup then
		return nil, "stop " .. a.stop .. " is not on the lines of group " .. a.group .. " (route: "
			.. table.concat(model.orderIds(m, planMod.group(m.state, a.group)), ", ") .. ")"
	end
	local can = controls.canMoveStop(m, a.group, a.stop, a.delta)
	return { changed = controls.moveStop(m, a.group, a.stop, a.delta), disabled = not can }
end)

-- The mouse's drop of a stop row onto another's, through the same function
-- (controls.dropStop). Every stop and onto answers (no error): what the
-- mouse's drop would do there, changed false with why when nothing moves.
RUN.drop = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	local changed, why, place = controls.dropStop(m, a.group, a.stop, a.onto, "e2e")
	return { changed = changed, place = place, why = why }
end)

-- The mouse over a stop row of a group's stop list (spec 3.6, 11.24),
-- through the row's own function (controls.rowHover): the stop's range on
-- the map (m.hover, fillstate) and the game's ground circle; without stop,
-- the mouse leaves the row it is over. The map does not move. A stop not
-- in the group's list is refused (the hub's, turn-back and order rows have
-- no hover). Not while a stop row is dragged (a tool sends no drag: never
-- here).
local function needListStop(m, gid, stopId)
	local g = planMod.group(m.state, gid)
	for _, id in ipairs(model.orderIds(m, g)) do
		if id == stopId then return true end
	end
	return nil, "stop " .. tostring(stopId) .. " is not a row of group " .. tostring(gid)
		.. "'s stop list (rows: " .. table.concat(model.orderIds(m, g), ", ") .. ")"
end
RUN.rowhover = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	local zone = bridge.env.ui().hoverZone
	local changed
	if a.stop ~= nil then
		ok, err = needListStop(m, a.group, a.stop)
		if not ok then return nil, err end
		-- the plan's hub stop as a row (g.start): no range, as its row
		if a.stop == planMod.hubStopId(m.state) then
			return nil, "stop " .. tostring(a.stop) .. " is the hub's: its row shows no range"
		end
		-- an excluded stop's row (a line runs through it): no range, as
		-- the map draws no excluded stop
		local st = planMod.stop(m.state, a.stop)
		if st and st.excluded then
			return nil, "stop " .. tostring(a.stop) .. " is excluded: its row shows no range"
		end
		changed = controls.rowHover(m, a.group, a.stop, true, zone, false)
	else
		-- the row entered last (m.rowOver); none: nothing to leave
		local over = type(m.rowOver) == "table" and m.rowOver.group == a.group and m.rowOver.stop or nil
		-- the leave waits for the window's next step (controls.
		-- rowLeaveStep); the command is that step at once
		if over ~= nil then
			controls.rowHover(m, a.group, over, false, zone, false)
			changed = controls.rowLeaveStep(m, zone)
		else
			changed = false
		end
	end
	return { changed = changed, hover = m.hover }
end)

-- The mouse on or off a group's 両回りループ (spec 11.28), through the
-- handler the button was last drawn with (its
-- meta.onMouseOver): that group's one-way streets on the map and
-- the legend's entry only while it is on. The leave waits for the
-- window's next step (controls.kindLeaveStep); the command is that step.
RUN.kindhover = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	local fn = type(m.kindHoverDrawn) == "table" and m.kindHoverDrawn[a.group] or nil
	if type(fn) ~= "function" then
		return nil, "group " .. tostring(a.group) .. "'s 両回りループ is not drawn (the lines tab draws it)"
	end
	local before = table.concat(model.onewayDrawn(m), ",")
	-- (the handler draws again itself when the map changes: the reply's
	-- changed is that, and withPlanner then draws once more)
	fn(a.on == "on")
	if a.on ~= "on" then controls.kindLeaveStep(m) end
	-- (the streets, not their count: from one group's to another's)
	local after = table.concat(model.onewayDrawn(m), ",")
	return { changed = before ~= after, onewayHover = controls.kindHoverRead(m) }
end)

-- A waypoint of a group's game lines by the stop list's row it is under
-- or follows (a stop id or "hub") and its index there (state groups[].
-- rows[] kind "waypoint", waypointMarks[]: the same stop and index), or
-- nil and why.
local function needWaypoint(m, gid, stop, index)
	local g = planMod.group(m.state, gid)
	local e = model.waypointAt(m, g, stop == "hub" and model.HUB_ROW or stop, index)
	if e then return e end
	local have = {}
	for _, rows in pairs(model.waypointListRows(m, g)) do
		for _, x in ipairs(rows) do have[#have + 1] = tostring(x.stop) .. "#" .. tostring(x.index) end
	end
	for _, x in ipairs(model.waypointMarks(m, g)) do
		if not x.listed then have[#have + 1] = tostring(x.stop) .. "#" .. tostring(x.index) end
	end
	table.sort(have)
	return nil, "group " .. tostring(gid) .. " has no waypoint " .. tostring(stop) .. "#" .. tostring(index)
		.. " (waypoints: " .. table.concat(have, ", ") .. ")"
end

-- A waypoint row's × in a group's stop list and a waypoint mark's menu
-- entry この通過点を削除 (spec 3.3, 3.6, 11.30, 11.48: the same function,
-- model.dropWaypoint): the waypoint under or after the list's row stop (a
-- stop id or "hub"), the index-th of that stop's (state groups[].rows[].
-- index, waypointMarks[].index), taken off the game's line at once:
-- a command that changes the game. Any group's, as the
-- row's ×: not only the current one's. Answers sent, why (busy, planned,
-- gone, noLine, error), line (the entity), k and stop (its visit j); the
-- game answers later: state wpDelete.state, linestops.
RUN.wpdeleteone = withPlanner(function(m, a, p)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	local g = planMod.group(m.state, a.group)
	local e, why = needWaypoint(m, a.group, a.stop, a.index)
	if not e then return nil, why end
	local sel = { line = e.line, visit = e.visit, q = e.q, wp = e.wp }
	local sent, whyNot = model.dropWaypoint(m, bridge.env.buildMod(), a.group, sel, p.refresh)
	return { changed = sent == true, sent = sent == true, why = whyNot, line = type(g.lines) == "table" and g.lines[e.line] or nil,
		k = e.line, stop = e.visit, q = e.q, wp = e.wp }
end)

-- A waypoint mark's right click (spec 3.3, 11.48), the same function
-- (controls.openWpMenu): the mark of the waypoint under or after the
-- list's row stop, index as wpdeleteone's. Window only. Answers changed,
-- opened (state wpMenu: its line, visit, q and items).
RUN.wpmenu = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	local e, why = needWaypoint(m, a.group, a.stop, a.index)
	if not e then return nil, why end
	local opened = controls.openWpMenu(m, a.group, { line = e.line, visit = e.visit, q = e.q, wp = e.wp })
	return { changed = opened, opened = opened }
end)

-- The mouse on a waypoint row of a group's stop list (spec 3.6, 11.30),
-- through the row's own function (controls.wpRowHover): its mark on the
-- map lit (state waypointMarks[].hot), the stop's range and the map left
-- as they are (state hover). stop and index: the row's (groups[].rows[]
-- kind "waypoint"); without index, the mouse leaves the row it is on. A
-- row of a group not the current one lights nothing (its marks are not
-- drawn). Answers changed, hot (the waypoint lit: its wp) and hover.
RUN.wprowhover = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	local changed
	if a.index ~= nil then
		if a.stop == nil then return nil, "index without stop: the row's stop (a stop id or \"hub\") and index" end
		local e, why = needWaypoint(m, a.group, a.stop, a.index)
		if not e then return nil, why end
		if not e.listed then
			return nil, "waypoint " .. tostring(a.stop) .. "#" .. tostring(a.index) .. " has no row in the stop list (a mark only)"
		end
		changed = controls.wpRowHover(m, a.group, e.wp, true)
	else
		local h = type(m.wpHover) == "table" and m.wpHover or nil
		changed = h ~= nil and h.group == a.group and controls.wpRowHover(m, a.group, h.wp, false) or false
	end
	return { changed = changed, hot = type(m.wpHover) == "table" and m.wpHover.wp or nil, hover = m.hover }
end)

-- A stop row's locate button (spec 3.6, 11.24), the same function
-- (controls.rowLocate): the map goes to the stop, its disc kept until
-- another stop or row is hovered. row: the row's place in the group's
-- list (groups[].rows); none: the stop's first row there, as last drawn.
RUN.rowlocate = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	ok, err = needListStop(m, a.group, a.stop)
	if not ok then return nil, err end
	local row = a.row
	if row == nil then
		local drawn = type(m.listDrawn) == "table" and m.listDrawn[tostring(a.group)] or nil
		for i, r in ipairs(type(drawn) == "table" and drawn or {}) do
			if r.stop == a.stop then
				row = i
				break
			end
		end
	end
	return { changed = controls.rowLocate(m, a.stop, { group = a.group, row = row }), hover = m.hover,
		locate = m.locate }
end)

-- An excluded stop's locate button on the stops tab (spec 3.4 4, 11.29
-- 3), the same function (controls.exLocate): the map and the game's 3D
-- camera to the stop (state.locate says what the camera did).
RUN.exlocate = withPlanner(function(m, a)
	local ok, err = needStop(m, a.stop)
	if not ok then return nil, err end
	local s = planMod.stop(m.state, a.stop)
	if not s.excluded then return nil, "stop " .. tostring(a.stop) .. " is not excluded (no row of the excluded list)" end
	return { changed = controls.exLocate(m, a.stop), hover = m.hover, locate = m.locate }
end)

-- The stops' number badges as base's pictures or a plain square
-- (controls.setBadgeImage), for every planner of this Lua state, in no
-- save; the open planner is drawn again.
function RUN.numberbadge(a)
	local changed = controls.setBadgeImage(a.image == "on")
	local p = bridge.planner
	if changed and p and p.refresh then p.refresh() end
	return { changed = changed, image = controls.badgeImage() and "on" or "off" }
end

RUN.autoorder = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	local can = controls.canAutoOrder(m, a.group)
	return { changed = controls.autoOrder(m, a.group), disabled = not can }
end)

-- A stop row's terminal button (spec 3.6, 11.47 stage 2): the same
-- controls.terminalPress as its click (the button's place aside: x, y
-- given, or the popover's default). visit given: that stop's Select
-- Terminals; none and the row has two stops: the menu.
RUN.termopen = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	local r = controls.terminalPress(m, a.group, a.stop, a.visit, a.x, a.y)
	return { changed = r.opened == true or r.closed == true, why = r.why, menu = r.menu, closed = r.closed,
		visit = r.visit, visits = r.visits, termPopover = terminal.read() }
end)

-- termset / termalt: the open popover's changeMainTerminal /
-- selectAlternativeTerminal, as a click in it calls them (test maps only:
-- they change the game's line). The stop is the row's (group, stop,
-- visit), the same as termopen opens; a platform the stop's station group
-- does not have is refused before anything is sent (the popover offers
-- none). Answers once the game did.
local function termChange(op)
	return withPlanner(function(m, a)
		local ok, err = needGroup(m, a.group)
		if not ok then return nil, err end
		local g = planMod.group(m.state, a.group)
		local row = terminal.row(m, g, a.stop)
		if not row.shown then return { changed = false, why = row.why, termPopover = terminal.read() } end
		local i = a.visit or 1
		local v = row.visits[i]
		if not v then return { changed = false, why = "noVisit", visits = row.visits, termPopover = terminal.read() } end
		local okV, whyV = terminal.validTerminal(v.stationGroup, a.station, a.terminal)
		if not okV then return { changed = false, why = whyV, termPopover = terminal.read() } end
		-- the popover open for this stop: its own functions (its lineState
		-- is read again after the change, BHP-100); else the same made anew
		local c = terminal.current
		local common
		if c and c.kind == "terminal" and c.ctx and c.ctx.line == v.line and c.ctx.stopIndex == v.stopIndex
			and c.common then
			common = c.common
		else
			common = terminal.common({ line = v.line, k = v.k, stopIndex = v.stopIndex, stopNumber = v.stopNumber,
				stopCount = v.stopCount, stationGroup = v.stationGroup, kind = planMod.mode(g), group = a.group,
				row = a.stop, visit = i, busy = function() return model.editBlocked(m) end })
		end
		local e
		if op == "main" then
			e = common.changeMainTerminal(v.stopNumber, a.station, a.terminal)
		else
			e = common.selectAlternativeTerminal(v.stopNumber, a.station, a.terminal, a.add)
		end
		return { wait = function()
			if type(e) ~= "table" then return nil, "no change was made" end
			if e.ok == nil then return nil end
			local sent = {}
			for k, x in pairs(e) do sent[k] = x end
			return { changed = e.ok == true, why = e.why, sent = sent, termPopover = terminal.read() }
		end }
	end)
end
RUN.termset = termChange("main")
RUN.termalt = termChange("alt")

-- The open menu's line item, as its press (the stop's Select Terminals
-- comes at the menu's place)
function RUN.termpick(a)
	local ok, why = terminal.pick(a.item)
	return { changed = ok == true, why = why, termPopover = terminal.read() }
end

function RUN.termclose()
	return { changed = terminal.close("termclose"), termPopover = terminal.read() }
end

RUN.manager = withPlanner(function(m, a)
	local ok, err = needGroup(m, a.group)
	if not ok then return nil, err end
	local g = planMod.group(m.state, a.group)
	local k = a.k or 1
	if not (g.built and g.lines and g.lines[k]) then
		return nil, "group " .. a.group .. " has no line manager icon " .. k .. " (it shows one per built line: "
			.. #(g.built and g.lines or {}) .. ")"
	end
	return { changed = controls.openLineManager(bridge.env.fireEvent, m, a.group, k) }
end)

-- A drag of the map: the same controls.pan as the mouse's moves, taken by
-- the map's step on the next frame (no refresh of the window: a drag draws
-- the map only). mode switches how a drag moves the lines for this window
-- (ui.lua PAN_MODE): with a mode, or with no move, the window draws again
-- (all worked out) instead. The answer waits for the map's next draw.
function RUN.pan(a)
	local p, err = needPlanner()
	if not p then return nil, err end
	local m = p.m
	local before = m.mapDraws or 0
	local dx, dy = a.dx or 0, a.dy or 0
	if a.mode ~= nil or (dx == 0 and dy == 0) then
		-- a draw of the window (all worked out): with a mode, the move goes
		-- into the view first, so the answer is that one draw
		m.panMode = a.mode or m.panMode
		if dx ~= 0 or dy ~= 0 then m.view = geometry.pan(m.view, dx, dy) end
		p.refresh()
	else
		controls.pan(m, dx, dy)
	end
	return { wait = function()
		if (m.mapDraws or 0) == before then return nil end
		local ms = m.mapStats or {}
		return { changed = true, kind = ms.kind, ms = ms.ms, series = ms.series, flowSeries = ms.flowSeries,
			full = ms.full, mode = ms.mode,
			buildings = ms.buildings }
	end }
end

-- The map's + / - (controls.zoom, as the buttons), steps presses at once.
-- The window draws again; the answer waits for the map's draw and gives
-- the zoom after it and what that draw covered (BHP-20: covered < inView is
-- buildings on the map in no dot). At the limit nothing changes and the
-- answer is the last draw's.
function RUN.zoom(a)
	local p, err = needPlanner()
	if not p then return nil, err end
	local m = p.m
	local before = m.mapDraws or 0
	local changed = controls.zoom(m, a.steps)
	local function answer()
		local ms = m.mapStats or {}
		return { changed = changed, zoom = m.view and m.view.zoom,
			buildings = { covered = ms.covered, inView = ms.inView, cellPx = ms.cellPx } }
	end
	if not changed then return answer() end
	p.refresh()
	return { wait = function()
		if (m.mapDraws or 0) == before then return nil end
		return answer()
	end }
end

-- Lays track on one street (game_build.layTrackOn), for the e2e only: no
-- button does this, as it lays track where no plan wants it. The window's
-- streets are read again after it (each lay makes a new edge).
function RUN.laytrack(a)
	-- not while a build runs: it lays track with the streets' ids it read,
	-- and this would read the streets again under it
	local p0 = bridge.planner
	if p0 and p0.m and model.isBusy(p0.m) then return { changed = false, disabled = true, from = a.edge } end
	local res
	bridge.env.buildMod().layTrackOn(a.edge, function(r) res = r end)
	local function report()
		local p = bridge.planner
		if (res.ok or res.reason == "notfound") and res.reason ~= "already" and p and p.m then
			model.reloadStreets(p.m, "e2e")
			p.refresh()
		end
		-- changed: the game took a proposal (also when the new edge was not
		-- found after it), not for a street that had the track already
		local took = (res.ok == true or res.reason == "notfound") and res.reason ~= "already"
		return { changed = took, ok = res.ok == true, edge = res.edge, from = a.edge, reason = res.reason,
			cost = res.cost, track = res.track, want = res.want }
	end
	if res then return report() end
	return { wait = function()
		if not res then return nil end
		return report()
	end }
end

-- The current group's blink (spike, present.FLOW): the settings change for
-- every planner of this Lua state, also with none open (the next open draws
-- them); an open planner draws again. In no save.
function RUN.flow(a)
	local changed, why = controls.setFlow(a)
	if changed == nil then return nil, why end
	local p = bridge.planner
	if changed and p and p.m then p.refresh() end
	return { changed = changed, flow = controls.flow() }
end

-- What the e2e's flowstate reads (an ask: also in the player's own game):
-- the settings, the values each takes, and the open planner map's last
-- draw of the blink (ui.lua m.mapFlow: the layers, their classes, the
-- pieces cut, the strokes in the view and its margin, the piece length in
-- map pixels after the cap, the series each layer drew).
function bridge.flowState()
	local F = present.FLOW
	local function copy(t)
		local out = {}
		for k, v in pairs(t) do out[k] = v end
		return out
	end
	local out = { flow = controls.flow(), default = copy(present.FLOW_DEFAULT),
		values = { mode = copy(F.MODES), period = copy(F.PERIODS), low = copy(F.LOWS), high = copy(F.HIGHS),
			groups = copy(F.GROUPS), length = { F.MIN_LENGTH, F.MAX_LENGTH }, width = { F.MIN_WIDTH, F.MAX_WIDTH },
			shape = copy(F.SHAPES) } }
	local p = bridge.planner
	out.plannerOpen = (p and p.m) and true or false
	if p and p.m then
		local m = p.m
		out.tab, out.current = m.tab, m.state and m.state.current
		local d = m.mapFlow
		if type(d) == "table" then
			out.drawn = { group = d.group, n = d.n, classes = copy(d.classes), pieces = d.pieces, strokes = d.strokes,
				lengthPx = d.lengthPx, series = copy(d.drawn),
				width = type(d.width) == "table" and copy(d.width) or nil }
		elseif out.flow.mode ~= "off" then
			out.note = "not drawn: only on the lines tab, for a current group with a line on the map"
		end
	end
	return out
end

------------------------------------------------------------------------
-- the map's widgets as laid out (maprect, calibstate, calib)
------------------------------------------------------------------------

-- the APIs the measure goes through (maprect's tried)
bridge.MEASURE_APIS = { "nodeRef:getPosition(0, 0) and (1, 1) (react.d.tl ReactNodeRef)",
	"nodeRef:containsPosition(Vec2i) (react.d.tl)", "api.gui.byId.getSize(\"hummer_bhp.window\") (gui.d.tl ById)",
	"api.gui.camera.getSize() (gui.d.tl Camera)" }

-- One node ref's rectangle: geometry.rect of its corners, or nil and why.
local function nodeRect(ref)
	if ref == nil then return nil, "no node ref (react has no useNodeRef / useSelfRef here)" end
	-- a ref whose node is gone (react.d.tl ReactRefWrap.hasExpired): not read
	local okE, expired = pcall(function() return ref.hasExpired ~= nil and ref:hasExpired() end)
	if okE and expired == true then return nil, "the node ref has expired" end
	local ok, r = pcall(function()
		local n = ref:get()
		if n == nil then error("the node is not mounted (the ref is empty)", 0) end
		local a, b = n:getPosition(0, 0), n:getPosition(1, 1)
		return geometry.rect(a.x, a.y, b.x, b.y)
	end)
	if not ok then return nil, "getPosition: " .. tostring(r) end
	if r == nil then return nil, "getPosition gave no numbers" end
	return r
end

local RECT_NAMES = { "planner", "map", "layout", "chart" }

-- Measures the open planner's widgets now (main thread): { at, tab, draws,
-- unit, raw = { planner, map, layout, chart, calib = {5} }, px = { the same
-- in screen pixels }, viewport, window = { w, h }, scale, chartOff,
-- contains, errors }. m: the planner's model (the nodes must have been
-- drawn for it). Every read is guarded: an error is named in errors.
function bridge.measure(m)
	local env = bridge.env
	local out = { at = env.appTime(), tab = m and m.tab, draws = m and m.mapDraws, raw = { calib = {} },
		px = { calib = {} }, errors = {} }
	local okU, ui = pcall(env.ui)
	local nodes = okU and type(ui) == "table" and type(ui.nodes) == "function" and ui.nodes() or nil
	if not nodes then
		out.errors.nodes = okU and "the window module has no nodes" or tostring(ui)
		nodes = { calib = {} }
	end
	local refs = { planner = nodes.planner, map = nodes.map, layout = nodes.layout, chart = nodes.chart }
	if m ~= nil and nodes.m ~= m then
		refs.map, refs.layout, refs.chart = nil, nil, nil
		for _, k in ipairs({ "map", "layout", "chart" }) do
			out.errors[k] = "the map was not drawn for the open planner"
		end
	end
	if m ~= nil and nodes.plannerM ~= m then
		refs.planner = nil
		out.errors.planner = "the planner node was not drawn for the open planner"
	end
	for _, k in ipairs(RECT_NAMES) do
		local r, why = nodeRect(refs[k])
		out.raw[k] = r
		if not r and not out.errors[k] then out.errors[k] = why end
	end
	local calibOn = controls.calib()
	for i = 1, 5 do
		local ref = (nodes.m == m or m == nil) and nodes.calib and nodes.calib[i] or nil
		local r, why = nil, "calib is off"
		if calibOn then r, why = nodeRect(ref) end
		-- false, not nil: the list stays a JSON list
		out.raw.calib[i] = r or false
		if not r and calibOn then out.errors["calib" .. i] = why end
	end
	local vp, whyV = env.viewport()
	out.viewport = vp
	if not vp then out.errors.viewport = whyV end
	local win, whyW = env.sizeById(okU and type(ui) == "table" and ui.WINDOW_ID or "hummer_bhp.window")
	out.window = win
	if not win then out.errors.window = whyW end
	local all = {}
	for _, k in ipairs(RECT_NAMES) do all[k] = out.raw[k] end
	for i = 1, 5 do all["calib" .. i] = out.raw.calib[i] end
	out.unit = geometry.rectUnit(all)
	-- each part's own guess, so one widget off the screen is seen
	out.units = {}
	for k, r in pairs(all) do
		if r then out.units[k] = geometry.rectUnit({ r }) end
	end
	for _, k in ipairs(RECT_NAMES) do out.px[k] = geometry.rectPx(out.raw[k], out.unit, vp) end
	for i = 1, 5 do out.px.calib[i] = geometry.rectPx(out.raw.calib[i], out.unit, vp) or false end
	-- the map's scale on each axis against geometry.WIDTH x HEIGHT (the
	-- same on both when nothing stretches it), and the Chart's edges off
	-- the layout's (screen pixels; positive = right of / below it)
	local W, H = geometry.WIDTH, geometry.HEIGHT
	local function scaleOf(r)
		if not r or W == 0 or H == 0 then return nil end
		local sx, sy = r.w / W, r.h / H
		return { x = sx, y = sy, yOverX = sx ~= 0 and sy / sx or nil }
	end
	local L, C = out.px.layout, out.px.chart
	out.scale = { layout = scaleOf(L), chart = scaleOf(C), map = scaleOf(out.px.map) }
	if L and C then
		out.chartOff = { left = C.x0 - L.x0, top = C.y0 - L.y0, right = C.x1 - L.x1, bottom = C.y1 - L.y1 }
	end
	-- the pixels checked against the mouse's (containsPosition): 2 px in
	-- from each edge's middle must be inside the layout and 2 px out must
	-- not; matches only when all eight are so (a middle alone is inside
	-- also at a wrong scale)
	if refs.layout and L then
		local d = 2
		local inPts = { { L.x0 + d, L.cy }, { L.x1 - d, L.cy }, { L.cx, L.y0 + d }, { L.cx, L.y1 - d } }
		local outPts = { { L.x0 - d, L.cy }, { L.x1 + d, L.cy }, { L.cx, L.y0 - d }, { L.cx, L.y1 + d } }
		local inside, outside, known = 0, 0, true
		for _, q in ipairs(inPts) do
			local c = env.contains(refs.layout, q[1], q[2])
			if c == nil then known = false elseif c then inside = inside + 1 end
		end
		for _, q in ipairs(outPts) do
			local c = env.contains(refs.layout, q[1], q[2])
			if c == nil then known = false elseif c then outside = outside + 1 end
		end
		out.contains = { insideHits = inside, outsideHits = outside }
		if known then out.contains.matches = inside == 4 and outside == 0 end
		if not known then out.errors.contains = "containsPosition could not be called" end
	end
	if next(out.errors) == nil then out.errors = nil end
	return out
end

-- The map's Chart on the screen now, in screen px ({ x0, y0, w, h, ... }),
-- or nil and why: read at a press on the map (controls.mapPress), as the
-- measure after a draw (m.mapRects) is taken on its first frames only and
-- the window may have moved since without a draw. The unit is the last
-- measure's (else this rectangle's own guess). Every read is guarded.
-- key: the node's name, owner: the field with the planner it was drawn for.
local function rectNow(m, key, owner, what)
	local okU, ui = pcall(bridge.env.ui)
	local nodes = okU and type(ui) == "table" and type(ui.nodes) == "function" and ui.nodes() or nil
	if not nodes then return nil, okU and "the window module has no nodes" or tostring(ui) end
	if nodes[owner] ~= m then return nil, what .. " was not drawn for the open planner" end
	local raw, why = nodeRect(nodes[key])
	if not raw then return nil, why end
	local last = type(m.mapRects) == "table" and m.mapRects.unit or nil
	local unit = (last == "px" or last == "fraction") and last or geometry.rectUnit({ raw })
	local vp, whyV = nil, nil
	if unit == "fraction" then vp, whyV = bridge.env.viewport() end
	local px = geometry.rectPx(raw, unit, vp)
	if not px then return nil, "no screen pixels (unit " .. tostring(unit) .. (whyV and (", " .. whyV) or "") .. ")" end
	return px
end
function bridge.chartNow(m) return rectNow(m, "chart", "m", "the map") end

-- The planner itself on the screen now, as the Chart above: read at a press
-- of "Show depot" (spec 11.91), whose depot must not come to lie under it.
function bridge.plannerNow(m) return rectNow(m, "planner", "plannerM", "the planner node") end

-- "Show depot" of row index: the button's and the e2e's one way.
function bridge.showFarDepot(m, index)
	return controls.showFarDepot(m, index, function() return bridge.plannerNow(m) end)
end

-- Group gid's section and the list's scroll on the screen now (screen
-- px), and whether the section lies within it (geometry.cardInScroll):
-- { group, card, scroll, content (the list's content), scrollRoom
-- (content's h less the list's), scrolled (the list's y0 less the
-- content's), inScroll, topInScroll, tall (the section taller than the
-- list), why }. The list scrolls to
-- the section the map made current (ui.lua scrollToCurrent, which reads
-- this before each call); the e2e's layoutrect reads the same. Every
-- read is guarded; what was not read is named in why.
-- (placeOf reads it for any part of the list, cardPlace below and
-- markPlace: out, what it fills; the part's ref, nil: whyC says why.)
local function placeOf(out, m, nodes, cref, whyC)
	local sref = nodes.layM == m and type(nodes.lay) == "table" and nodes.lay["scroll_" .. tostring(m.tab)] or nil
	local cr = nil
	if cref then cr, whyC = nodeRect(cref) end
	local sr, whyS = nil, "the list was not drawn for the open planner"
	if sref then sr, whyS = nodeRect(sref) end
	-- the list's content (BHP-62: whether the scroll's range had
	-- grown with an opened list when ensureVisible was called): its rect,
	-- its height, the scroll's room (content less list, as layoutrect's
	-- gaps.scrollRoom) and how far it is scrolled; nil when not read
	local tref = nodes.layM == m and type(nodes.lay) == "table" and nodes.lay["content_" .. tostring(m.tab)] or nil
	local tr = nil
	if tref then tr = nodeRect(tref) end
	local last = type(m.mapRects) == "table" and m.mapRects.unit or nil
	local unit = (last == "px" or last == "fraction") and last or geometry.rectUnit({ cr, sr })
	local vp, whyV = nil, nil
	if unit == "fraction" then vp, whyV = bridge.env.viewport() end
	out.card, out.scroll = geometry.rectPx(cr, unit, vp), geometry.rectPx(sr, unit, vp)
	out.content = geometry.rectPx(tr, unit, vp)
	if out.content and out.scroll then
		out.scrollRoom = out.content.h - out.scroll.h
		out.scrolled = out.scroll.y0 - out.content.y0
	end
	if out.card and out.scroll then
		out.inScroll, out.topInScroll = geometry.cardInScroll(out.card, out.scroll)
		-- taller than the list: in view by its top only (ui.lua scrollToCurrent)
		out.tall = out.card.h > out.scroll.h + 0.5
	else
		out.why = (not cr and whyC) or (not sr and ("the list: " .. tostring(whyS)))
			or ("no screen pixels (unit " .. tostring(unit) .. (whyV and (", " .. whyV) or "") .. ")")
	end
	return out
end

local function uiNodes()
	local okU, ui = pcall(bridge.env.ui)
	local nodes = okU and type(ui) == "table" and type(ui.nodes) == "function" and ui.nodes() or nil
	if not nodes then return nil, okU and "the window module has no nodes" or tostring(ui) end
	return nodes
end

function bridge.cardPlace(m, gid)
	local out = { group = gid }
	local nodes, why = uiNodes()
	if not nodes then
		out.why = why
		return out
	end
	local idx = type(m.cardRefIndex) == "table" and m.cardRefIndex[gid] or nil
	local cref = idx and nodes.cardsM == m and type(nodes.cards) == "table" and nodes.cards[idx] or nil
	return placeOf(out, m, nodes, cref, idx and "the sections were not drawn for the open planner"
		or "the group has no section ref (not the lines tab, or past ui.lua CARD_REFS)")
end

-- state.mark: the row mark (controls.markRow) and the scroll asked with
-- it (ui.lua scrollToCurrent's record, when it was that ask's): { kind,
-- group, stop, vehicle, vehK, n, drawn, via, gone = { by, draw },
-- scroll = { target ("row" or "section"), rowWhy, tries, ok, reached,
-- why } }; kind nil when no row is marked now.
function bridge.markState(m)
	local mk = type(m.jumpMark) == "table" and m.jumpMark or nil
	local out = {}
	if mk then
		out.kind, out.group, out.stop, out.vehicle, out.vehK = mk.kind, mk.group, mk.stop, mk.vehicle, mk.vehK
		out.n, out.drawn, out.via = mk.n, mk.drawn == true, mk.via
	end
	local gone = type(m.jumpMarkGone) == "table" and m.jumpMarkGone or nil
	if gone then out.gone = { by = gone.by, draw = gone.draw } end
	local t = type(m.scrollTried) == "table" and m.scrollTried or nil
	if t and t.mark ~= nil then
		out.scroll = { mark = t.mark, target = t.target, rowWhy = t.rowWhy, tries = t.tries, ok = t.ok,
			reached = t.reached, why = t.why }
	end
	return out
end

-- Where the marked row (controls.markRow) is, as cardPlace's (its rect
-- in card): ref, the row's node ref as ui.lua found it (nil: none).
-- ui.lua scrollToCurrent reads it before each call to the row, and
-- layoutrect's mark the same.
function bridge.markPlace(m, ref)
	local mk = type(m.jumpMark) == "table" and m.jumpMark or nil
	local out = { group = mk and mk.group or nil, row = true }
	local nodes, why = uiNodes()
	if not nodes then
		out.why = why
		return out
	end
	return placeOf(out, m, nodes, ref, mk and "the marked row has no node ref" or "no row is marked")
end

-- Whether the map's step should measure its layout (bridge.measureDraw):
-- after a draw it has not measured, and on the frame after it (the layout
-- may settle a frame later).
function bridge.wantsMeasure(m)
	if type(m) ~= "table" or m.mapDraws == nil then return false end
	local r = m.mapRects
	return r == nil or r.draws ~= m.mapDraws or (r.frames or 0) < 2
end

-- The range discs' rectangles (the e2e's fill measure, BHP-33: the discs
-- past 268 px came out as ellipses off their marks) against meas, a
-- bridge.measure of the same frame (its unit, viewport, layout and the
-- layout's scale: the UI scale). nil unless the map's last draw gave its
-- discs node refs. A list by m.mapFill.items' index, one entry each:
-- { rect = screen px x0, y0,
-- x1, y1, w, h, ratio = { w, h } (the width and height over size x the
-- layout's scale on that axis: 1 = as planned), off = { x, y } (the
-- rectangle's middle off where the item's px, py falls on the layout,
-- screen px) } or { why }.
function bridge.fillRects(m, meas)
	local info = type(m) == "table" and m.mapFill or nil
	if type(info) ~= "table" or not info.measure then return nil end
	local okU, ui = pcall(bridge.env.ui)
	local nodes = okU and type(ui) == "table" and type(ui.nodes) == "function" and ui.nodes() or nil
	local refs = nodes and nodes.fillM == m and nodes.fill or nil
	local out, raws = {}, {}
	for i, it in ipairs(info.items or {}) do
		local e
		if not it.ref then
			e = { why = "no node ref: only the first discs placed get one (ui.lua FILL_REFS)" }
		elseif not refs then
			e = { why = "the map's node refs were not drawn for the open planner" }
		else
			local r, why = nodeRect(refs[it.ref])
			if r then
				raws[i] = r
				e = { raw = r }
			else
				e = { why = why }
			end
		end
		out[i] = e
	end
	-- the measure's unit (the map's widgets), else the discs' own guess
	local unit = type(meas) == "table" and meas.unit or nil
	if unit == nil or unit == "none" then unit = geometry.rectUnit(raws) end
	local vp = type(meas) == "table" and meas.viewport or nil
	local L = type(meas) == "table" and type(meas.px) == "table" and meas.px.layout or nil
	local sc = type(meas) == "table" and type(meas.scale) == "table" and meas.scale.layout or nil
	for i, e in ipairs(out) do
		if e.raw then
			local px = geometry.rectPx(e.raw, unit, vp)
			if not px then
				e.why = "no screen pixels (unit " .. tostring(unit) .. ", viewport " .. (vp and "read" or "not read") .. ")"
			else
				local it = info.items[i]
				e.rect = { x0 = px.x0, y0 = px.y0, x1 = px.x1, y1 = px.y1, w = px.w, h = px.h }
				if sc and sc.x and sc.y and sc.x > 0 and sc.y > 0 and type(it.size) == "number" and it.size > 0 then
					e.ratio = { w = px.w / (it.size * sc.x), h = px.h / (it.size * sc.y) }
					if L and type(it.px) == "number" and type(it.py) == "number" then
						e.off = { x = px.cx - (L.x0 + it.px * sc.x), y = px.cy - (L.y0 + it.py * sc.y) }
					end
				else
					e.why = "no ratio: the map's layout was not measured (maprect)"
				end
			end
		end
	end
	return out
end

-- The measure after a draw, kept in m.mapRects (plain numbers) with how
-- many frames measured it.
function bridge.measureDraw(m)
	local before = m.mapRects
	local ok, r = pcall(bridge.measure, m)
	-- a failed measure is kept too, so the step does not ask again each frame
	if not ok then r = { draws = m.mapDraws, errors = { measure = tostring(r) } } end
	-- the discs too, only while the e2e's fill measure gave them refs
	if ok then
		local okF, f = pcall(bridge.fillRects, m, r)
		if okF then
			r.fills = f
		else
			r.errors = r.errors or {}
			r.errors.fills = tostring(f)
		end
	end
	r.frames = (before and before.draws == m.mapDraws) and (before.frames or 0) + 1 or 1
	m.mapRects = r
end

-- What the e2e's maprect reads (an ask: also in the player's own game):
-- the measure now and the one after the last draw.
function bridge.mapRect()
	local p = bridge.planner
	local out = { plannerOpen = (p and p.m) and true or false, expected = { w = geometry.WIDTH, h = geometry.HEIGHT },
		tried = bridge.MEASURE_APIS, calib = controls.calib() }
	if not out.plannerOpen then
		out.note = "no planner open: nothing to measure"
		return out
	end
	out.now = bridge.measure(p.m)
	out.lastDraw = p.m.mapRects
	out.tab = p.m.tab
	-- how the last draw fitted the Chart to its box (BHP-31, geometry.chartFit):
	-- the gaps made up for (insets, screen px), the scale, the box, measured
	-- or assumed; refits: the draws made again because a measure differed
	if type(p.m.mapFit) == "table" then
		local f = p.m.mapFit
		out.fit = { scale = f.scale, wpx = f.wpx, hpx = f.hpx, fontSize = f.fontSize, H = f.H, measured = f.measured,
			insets = f.insets and { left = f.insets.left, right = f.insets.right, top = f.insets.top,
				bottom = f.insets.bottom } or nil,
			refits = p.m.mapRefits or 0 }
	end
	return out
end

-- The UI scale (screen px per UI px) from a bridge.measure: the map's
-- FloatingLayout over geometry.WIDTH, else its Chart's (CSS: the same
-- WIDTH x HEIGHT). The layout's node ref gave 0 at all four corners in the
-- game [計測], so its scale came out 0 and
-- layoutrect had no UI px (BHP-34's "scale 0, ui empty", read in an
-- e2e): a scale of 0 is no scale. Returns scale, from ("layout"
-- or "chart"), or nil.
function bridge.uiScale(meas)
	local sc = type(meas) == "table" and type(meas.scale) == "table" and meas.scale or {}
	for _, k in ipairs({ "layout", "chart" }) do
		local v = type(sc[k]) == "table" and sc[k].x or nil
		if type(v) == "number" and v > 0 and v == v and v < math.huge then return v, k end
	end
	return nil
end

-- layoutrect's row1 (BHP-46: in ja the first row of a group's
-- section ran some 6 UI px past the rows under it): the first group's
-- section's first row (ui.lua ROW1_REFS: the row, its parts
-- section.ROW1_PARTS, and the row under it, row2, whose right edge is the
-- card's inside) in screen px (rects) and UI px (ui), and what
-- section.row1Parts reckoned for each (estimate), with geometry.rowRead of
-- the two: gaps, diff (a part's UI width less its estimate), fixed,
-- innerRight, pastInner, lastPastInner, width. The name's estimate is its
-- text as drawn (section.fit to nameRoom, at section.textWidth); the
-- spacer's what nameRoom leaves of it; the gap after the swatch is row1Gap and
-- the swatch's right margin (the node's rectangle is read without its
-- margin [推測]). m: the open planner's model, nodes: ui.nodes().
function bridge.row1Read(m, nodes, unit, viewport, scale)
	local out = { group = m.row1Group, tab = m.tab }
	local p = section.row1Parts(m.fontScale)
	-- the name's text as drawn, at the size it is drawn, and its room
	local nameRoom = section.nameRoom(m.fontScale)
	-- the name's width alone guarded: the rectangles below are read without it
	local nameText
	for _, g in ipairs(type(m.state) == "table" and m.state.groups or {}) do
		if g.id == m.row1Group then
			local okN, w = pcall(function()
				return section.textWidth(section.cardName(planMod.groupName(g), g.customName ~= nil, m.fontScale),
					section.fonts(m.fontScale).headline)
			end)
			if okN then nameText = w else out.nameError = tostring(w) end
		end
	end
	local G = p.gap
	out.estimate = { inner = section.INNER, nameRoom = nameRoom, fixed = p.fixed, swatchMargin = p.swatchMargin,
		parts = { swatch = p.swatch, name = nameText, hub = p.hub, mode = p.mode, kind = p.kind, stops = p.stops,
			spacer = nameText and math.max(0, nameRoom - nameText) or nil },
		gaps = { G + p.swatchMargin, G, G, G, G, G } }
	local refs = nodes and nodes.row1M == m and type(nodes.row1) == "table" and nodes.row1 or nil
	if not refs then
		out.why = nodes and "the row's refs were not drawn for the open planner" or "the window module has no nodes"
		return out
	end
	if m.row1Group == nil then
		out.why = "no group's section was drawn (no groups, or no node refs here)"
		return out
	end
	local px, errs = {}, {}
	out.rects, out.ui = {}, {}
	local names = { "row1", "row2" }
	for _, k in ipairs(section.ROW1_PARTS) do names[#names + 1] = k end
	for _, k in ipairs(names) do
		local r, why = nodeRect(refs[k])
		if r then
			px[k] = geometry.rectPx(r, unit, viewport)
			if not px[k] then errs[k] = "no screen pixels" end
		else
			errs[k] = why
		end
		out.rects[k] = px[k]
		out.ui[k] = geometry.rectUi(px[k], scale)
	end
	local rr = { row = px.row1, inner = px.row2 }
	for _, k in ipairs(section.ROW1_PARTS) do rr[k] = px[k] end
	local read = geometry.rowRead(section.ROW1_PARTS, rr, scale, out.estimate, { "name", "spacer" })
	for k, v in pairs(read) do out[k] = v end
	if next(errs) ~= nil then out.errors = errs end
	return out
end

-- layoutrect's rec (spec 11.40 5, the plan's S14 trial): the first open
-- occupancy field as laid out (ui.lua REC_REFS: the field, its first row
-- of bars and of shares, its first tag, and each leg's cell, bar and
-- share cell) in screen px (rects) and UI px (ui), with what the window
-- drew (drawn: m.recFieldsDrawn, each field's bars, perRow, cols, rows,
-- legs, tags; field: the one measured) and the switch (bars, perRow,
-- fixedW, minW). legs: per leg of the first row { i, cell, bar, pct (UI
-- widths), cellX, pctX (UI left edges), text (the share's text's width),
-- over (text less pct) }; textOver: the most over; spread: the widest bar less the
-- narrowest (0: shared evenly), cellSpread the same of the cells, offset:
-- the most a share's cell stands off its bar's cell (0: the columns line
-- up), rowW, pctRowW, fieldW. rows: every measured row (up to
-- section.REC_REF_ROWS), { row, rowW, legs = { { row, pos, col, cell,
-- bar, back, pct, text, cellX, barX, pctX } } } in UI px; allSpread and
-- allCellSpread: the widest bar (go and back) and cell less the
-- narrowest over all of them (saw a second row's
-- bars longer); allOffset: the most a share's cell stands off its leg's
-- cell over all of them, by its left edge or its width (0: every row's
-- shares over their bars, BHP-87; rows' legs carry pctX). Nothing open:
-- why.
function bridge.recRead(m, nodes, unit, viewport, scale)
	local out = { bars = model.recordBars(), perRow = model.recordLegsPerRow(),
		fixedW = section.REC_BAR_FIXED_W_PROVISIONAL, minW = section.REC_BAR_MIN, drawn = m.recFieldsDrawn }
	for key, d in pairs(type(m.recFieldsDrawn) == "table" and m.recFieldsDrawn or {}) do
		if type(d) == "table" and d.refs then out.field = key end
	end
	if out.field == nil then
		out.why = "no occupancy field drawn with the refs (none open, not the lines tab, or no node refs here)"
		return out
	end
	local refs = nodes and nodes.recM == m and type(nodes.rec) == "table" and nodes.rec or nil
	if not refs then
		out.why = "the field's refs were not drawn for the open planner"
		return out
	end
	local names = section.recRefKeys()
	out.rects, out.ui = {}, {}
	local errs = {}
	for _, k in ipairs(names) do
		local r, why = nodeRect(refs[k])
		local px = r and geometry.rectPx(r, unit, viewport) or nil
		if px then
			out.rects[k] = px
			out.ui[k] = geometry.rectUi(px, scale)
		elseif (k:match("^rec[a-z]*1$") or not k:match("%d$")) and not k:match("^recr%d") and not k:match("^recback") then
			-- (a leg past the row's last, a row past the field's last and
			-- the way back's bar of a field one way have no node: not an
			-- error)
			errs[k] = r and "no screen pixels" or why
		end
	end
	local function w(k) local u = out.ui[k] return u and (u.x1 - u.x0) or nil end
	local function x(k) local u = out.ui[k] return u and u.x0 or nil end
	out.legs = {}
	local bmin, bmax, cmin, cmax, off = nil, nil, nil, nil, nil
	for i = 1, section.REC_REF_LEGS do
		local cell, bar = w("recleg" .. i), w("recbar" .. i)
		if cell or bar then
			-- text: the share's text part itself; over: how far it is wider
			-- than its cell (0 or less: within it; a
			-- "100%" may not fit a cell at all)
			local leg = { i = i, cell = cell, bar = bar, pct = w("recpct" .. i), cellX = x("recleg" .. i), pctX = x("recpct" .. i),
				text = w("recpcttext" .. i) }
			if leg.text and leg.pct then
				leg.over = leg.text - leg.pct
				out.textOver = math.max(out.textOver or leg.over, leg.over)
			end
			out.legs[#out.legs + 1] = leg
			if bar then
				bmin, bmax = math.min(bmin or bar, bar), math.max(bmax or bar, bar)
			end
			if cell then
				cmin, cmax = math.min(cmin or cell, cell), math.max(cmax or cell, cell)
			end
			if leg.cellX and leg.pctX then off = math.max(off or 0, math.abs(leg.cellX - leg.pctX)) end
		end
	end
	out.spread = bmin and (bmax - bmin) or nil
	out.cellSpread = cmin and (cmax - cmin) or nil
	out.offset = off
	out.rowW, out.pctRowW, out.fieldW = w("recrow"), w("recpctrow"), w("rec")
	-- every row's legs (the first row's again, in the same form): the
	-- column is the row's first column plus the place less 1, by the
	-- perRow the field drew
	local d = m.recFieldsDrawn[out.field]
	local per = type(d) == "table" and tonumber(d.perRow) or nil
	out.rows = {}
	local amin, amax, acmin, acmax, aoff
	for r = 1, section.REC_REF_ROWS do
		local K = function(kind, i) return section.recRefKey(r, kind, i) end
		local row = { row = r, rowW = w(K("row")), legs = {} }
		for i = 1, section.REC_REF_LEGS do
			local leg = { row = r, pos = i, col = per and ((r - 1) * per + i) or nil,
				cell = w(K("leg", i)), bar = w(K("bar", i)), back = w(K("back", i)), pct = w(K("pct", i)),
				text = w(K("pcttext", i)), cellX = x(K("leg", i)), barX = x(K("bar", i)), pctX = x(K("pct", i)) }
			if leg.cell or leg.bar or leg.back then
				row.legs[#row.legs + 1] = leg
				for _, b in ipairs({ leg.bar or false, leg.back or false }) do
					if b then amin, amax = math.min(amin or b, b), math.max(amax or b, b) end
				end
				if leg.cell then acmin, acmax = math.min(acmin or leg.cell, leg.cell), math.max(acmax or leg.cell, leg.cell) end
				-- how far the share's cell stands off its leg's cell, its
				-- left edge or its width (BHP-87: the second row's were 9
				-- wider than their bars)
				if leg.cell and leg.pct then aoff = math.max(aoff or 0, math.abs(leg.pct - leg.cell)) end
				if leg.cellX and leg.pctX then aoff = math.max(aoff or 0, math.abs(leg.pctX - leg.cellX)) end
			end
		end
		if #row.legs > 0 or row.rowW then out.rows[#out.rows + 1] = row end
	end
	out.allSpread = amin and (amax - amin) or nil
	out.allCellSpread = acmin and (acmax - acmin) or nil
	out.allOffset = aoff
	if type(d) == "table" and tonumber(d.rows) and d.rows > section.REC_REF_ROWS then
		out.rowsNotMeasured = d.rows - section.REC_REF_ROWS
	end
	if next(errs) ~= nil then out.errors = errs end
	return out
end

-- What the e2e's layoutrect reads (an ask: also in the player's own game;
-- BHP-34, BHP-32, BHP-35): the window's columns as laid out now
-- (ui.lua LAYOUT_REFS: the left column, the rows under the map, the side,
-- the TabWidget and the shown tab's column, scroll, the scroll's content,
-- foot and first heading) and the window itself (its own node), in screen
-- px (rects) and UI px (ui: over bridge.uiScale), with geometry.layoutGaps
-- of them, the window's CSS height cap (limits), the list's scrolls seen
-- since the planner opened (scroll: ui.lua's onScroll), the layout asked
-- (controls.layout) and the one the last draw made (drawn). Read only when
-- asked: the refs are made on every draw, nothing measures in play.
function bridge.layoutRect()
	local p = bridge.planner
	local out = { plannerOpen = (p and p.m) and true or false, layout = controls.layout() }
	if not out.plannerOpen then
		out.note = "no planner open: nothing to measure"
		return out
	end
	local m = p.m
	out.tab = m.tab
	out.drawn = m.layoutDrawn
	local errors = {}
	-- the unit, viewport and UI scale as maprect reads them
	local okM, meas = pcall(bridge.measure, m)
	if not okM then
		errors.measure = tostring(meas)
		meas = {}
	end
	out.unit, out.viewport = meas.unit, meas.viewport
	out.scale, out.scaleFrom = bridge.uiScale(meas)
	if not out.scale then
		errors.scale = "no UI scale: neither the map's layout nor its Chart measured over 0 wide, no UI px"
	end
	local okU, ui = pcall(bridge.env.ui)
	local nodes = okU and type(ui) == "table" and type(ui.nodes) == "function" and ui.nodes() or nil
	local refs = nodes and nodes.layM == m and nodes.lay or nil
	if not refs then errors.refs = nodes and "the columns were not drawn for the open planner" or "the window module has no nodes" end
	local raw, all = {}, {}
	-- (the bar's pencil and the name's field are there only while they are
	-- drawn: their absence is no error)
	local bar = type(m.routeBarDrawn) == "table" and m.routeBarDrawn or {}
	local absent = { rename = bar.shown ~= true or bar.field ~= nil, nameinput = bar.shown ~= true or bar.field == nil }
	for _, k in ipairs(bridge.LAYOUT_NAMES) do
		local r, why = nil, "not read"
		if k == "window" then
			-- the window's own node (ui.lua BhpWindow), drawn for this planner
			if not nodes then
				why = "the window module has no nodes"
			elseif nodes.windowM ~= m then
				why = "the window's node was not drawn for the open planner"
			else
				r, why = nodeRect(nodes.window)
			end
			if not r then errors.window = why end
		else
			-- a tab's part: the shown tab's own ref (ui.lua LAYOUT_REFS)
			local key = bridge.LAYOUT_TAB_PARTS[k] and (k .. "_" .. tostring(m.tab)) or k
			if refs then r, why = nodeRect(refs[key]) end
			if not r and refs and not absent[k] then errors[k] = why end
		end
		raw[k] = r
		if r then all[k] = r end
	end
	-- the unit: the map's measure's, else the columns' own guess
	local unit = out.unit
	if unit == nil or unit == "none" then unit = geometry.rectUnit(all) end
	out.unit = unit
	out.rects, out.ui = {}, {}
	for _, k in ipairs(bridge.LAYOUT_NAMES) do
		local px = geometry.rectPx(raw[k], unit, out.viewport)
		out.rects[k] = px
		out.ui[k] = geometry.rectUi(px, out.scale)
	end
	out.gaps = geometry.layoutGaps(out.rects, out.scale)
	-- the current group's section (ui.lua CARD_REFS) in screen px and
	-- whether it lies within the list's scroll: the list scrolled to the
	-- group the map made current (spec 11.9). inScroll: the whole section,
	-- topInScroll: its top within the list, not on its bottom edge (a
	-- section taller than the list fits only so; geometry.cardInScroll);
	-- tried: what the window did last (ui.lua scrollToCurrent: group, n,
	-- retry, tries, ok, why, reached, calls = each call's card and scroll
	-- read before it, BHP-40)
	do
		local idx = type(m.cardRefIndex) == "table" and m.cardRefIndex[m.state.current] or nil
		local cref = idx and nodes and nodes.cardsM == m and type(nodes.cards) == "table" and nodes.cards[idx] or nil
		local cr, why = nil, idx and "the sections were not drawn for the open planner"
			or "the current group has no section ref (not the lines tab, or past ui.lua CARD_REFS)"
		if cref then cr, why = nodeRect(cref) end
		local card = { group = m.state.current, rect = geometry.rectPx(cr, unit, out.viewport) }
		if not card.rect then card.why = cr and "no screen pixels" or why end
		local sr = out.rects.scroll
		if card.rect and sr then
			card.inScroll, card.topInScroll = geometry.cardInScroll(card.rect, sr)
		end
		card.tried = m.scrollTried
		card.retry = controls.scrollRetry()
		out.card = card
	end
	-- the marked row (controls.markRow): its rect in screen px, whether it
	-- lies within the list (inScroll, topInScroll), what it is (state.mark)
	-- and why it was not read; nil when no row is marked
	if type(m.jumpMark) == "table" then
		local okR, ref = pcall(function()
			local u = bridge.env.ui()
			return u.markRef(m)
		end)
		local okP, place = pcall(bridge.markPlace, m, okR and ref or nil)
		local mk = bridge.markState(m)
		if okP and type(place) == "table" then
			mk.rect, mk.inScroll, mk.topInScroll, mk.tall, mk.why = place.card, place.inScroll, place.topInScroll,
				place.tall, place.why
		else
			mk.why = tostring(place)
		end
		out.mark = mk
	end
	-- the top group's first row part by part beside section.lua's
	-- reckoning (BHP-46); a failure there leaves the rest
	do
		local okR, row1 = pcall(bridge.row1Read, m, nodes, unit, out.viewport, out.scale)
		if okR then out.row1 = row1 else errors.row1 = tostring(row1) end
	end
	-- the first open occupancy field (spec 11.40 S14's trial)
	do
		local okC, rec = pcall(bridge.recRead, m, nodes, unit, out.viewport, out.scale)
		if okC then out.rec = rec else errors.rec = tostring(rec) end
	end
	-- the window's size by its id (byId.getSize, in the same unit as the
	-- node refs [計測: 0.4586 x 0.6417 of 5120 x 2160]), to
	-- check the window's node against: { w, h } in screen px and UI px
	local win = meas.window
	if type(win) == "table" and type(win.w) == "number" and type(win.h) == "number" then
		local w, h = win.w, win.h
		if unit == "fraction" and type(out.viewport) == "table" then
			w, h = w * out.viewport.w, h * out.viewport.h
		end
		if unit == "px" or unit == "fraction" then
			out.windowSize = { px = { w = w, h = h },
				ui = out.scale and { w = w / out.scale, h = h / out.scale } or nil }
		end
	end
	-- the window's CSS caps (bhp.css.lua): its height section.WINDOW_MAX_VH
	-- of the viewport, in UI px when the scale is known (windowMax), its
	-- least and widest width; the most the map grows by (section.resizeLayout)
	local vh = type(out.viewport) == "table" and out.viewport.h or nil
	out.limits = { windowMaxVh = section.WINDOW_MAX_VH,
		windowMax = (vh and out.scale) and vh * section.WINDOW_MAX_VH / out.scale or nil,
		windowMinW = geometry.BASE_WIDTH + section.WINDOW_FIXED_W, windowMaxW = section.WINDOW_MAX_W,
		maxDw = section.resizeMaxDw(geometry.BASE_WIDTH), maxDh = section.RESIZE_MAX_DH, step = section.RESIZE_STEP }
	-- the content's follow of the window's size (resize.lua): the size laid
	-- out (dw, dh, mapW, mapH, sideH, underW), the window read (base, window,
	-- screen px), the scale, reads, applies, forced (the e2e's resize),
	-- failed (the window grew with its content: back to the base), the UI
	-- scale the map's size is measured at and the size it was drawn at
	-- (drawn: measured or asked, BHP-48)
	out.resize = resize.read(m.resize, m)
	out.map = { w = geometry.WIDTH, h = geometry.HEIGHT }
	-- the list's scrolls since this planner opened (ui.lua tabBody's
	-- onScroll): n, and the last one's two vectors as the game gave them
	local seen = type(m.scrollSeen) == "table" and m.scrollSeen or nil
	out.scroll = { n = seen and seen.n or 0, last = seen and seen.last or nil }
	if next(errors) ~= nil then out.errors = errors end
	return out
end
-- What the e2e's mousetrace reads (an ask: also in the player's own game,
-- BHP-44): the mouse trace (mousetrace.read: the newest entries,
-- after: only those past that seq) and, with a planner open, its tab and
-- the list's scrolls since it opened (m.scrollSeen, as layoutrect's
-- scroll). Read only when asked.
function bridge.mouseTrace(a)
	local out = mousetrace.read(type(a) == "table" and a.after or nil)
	local p = bridge.planner
	out.plannerOpen = (p and p.m) and true or false
	if out.plannerOpen then
		out.tab = p.m.tab
		local seen = type(p.m.scrollSeen) == "table" and p.m.scrollSeen or nil
		out.plannerScroll = { n = seen and seen.n or 0, last = seen and seen.last or nil }
	end
	return out
end

-- the parts layoutrect reads, in ui.lua's LAYOUT_REFS' names, and the window
bridge.LAYOUT_NAMES = { "window", "body", "left", "topbar", "legend", "bottombar", "side", "tabs", "tab", "scroll", "content",
	"foot", "head", "cover", "indStops", "indLines",
	-- the bar's pencil, and the field while a name is typed: one of the two
	"rename", "nameinput" }
-- those with a ref per tab (ui.lua: <name>_stops, <name>_lines)
bridge.LAYOUT_TAB_PARTS = { tab = true, scroll = true, content = true, foot = true, head = true }

-- The side column's layout (BHP-34, controls.setLayout): for every
-- planner of this Lua state, also with none open; an open planner draws
-- again. In no save.
function RUN.layout(a)
	local changed = controls.setLayout(a)
	local p = bridge.planner
	if changed and p and p.m then p.refresh() end
	return { changed = changed, layout = controls.layout() }
end

-- The planner laid out as if its window were dw x dh larger (resize.force:
-- no drag reaches the game from the e2e), or off: following the window
-- again. Answers once the map drew at the new size.
function RUN.resize(a)
	local p, err = needPlanner()
	if not p then return nil, err end
	local m = p.m
	if type(m.resize) ~= "table" then m.resize = resize.new() end
	local before = m.mapDraws or 0
	local changed = resize.applyTo(m, resize.force(m.resize, a.dw, a.dh, a.off == true))
	local function answer() return { changed = changed, resize = resize.read(m.resize) } end
	if not changed then return answer() end
	p.refresh()
	return { wait = function()
		if (m.mapDraws or 0) == before then return nil end
		return answer()
	end }
end

-- What the e2e's calibstate reads: the switch, the five points with each
-- mark's measured rectangle, and where each point falls on the measured
-- layout and Chart (screen pixels), with maprect's answer.
function bridge.calibState()
	local out = { calib = controls.calib(), mark = geometry.CALIB_MARK, arm = geometry.CALIB_ARM,
		inset = geometry.CALIB_INSET, line = geometry.CALIB_LINE, colors = { cross = "magenta", mark = "cyan" } }
	local rect = bridge.mapRect()
	out.maprect = rect
	local now = rect.now
	local px = now and now.px or {}
	local points = {}
	for i, pt in ipairs(geometry.calibPoints()) do
		local e = { name = pt.name, px = pt.px, py = pt.py, u = pt.u, t = pt.t, h = pt.h, v = pt.v }
		local lx, ly = geometry.onRect(px.layout, pt.px, pt.py)
		if lx then e.onLayout = { x = lx, y = ly } end
		-- where the FloatingLayout puts the mark by its rule (geometry.marker:
		-- h * (width - size) + size / 2), with the mark's measured size
		local cx, cy = geometry.onRect(px.chart, pt.px, pt.py)
		if cx then e.onChart = { x = cx, y = cy } end
		local mk = px.calib and px.calib[i]
		if mk then
			e.mark = mk
			local L = px.layout
			if L then
				local fx, fy = L.x0 + pt.h * (L.w - mk.w) + mk.w / 2, L.y0 + pt.v * (L.h - mk.h) + mk.h / 2
				e.onFloat = { x = fx, y = fy }
				e.markOff = { x = mk.cx - fx, y = mk.cy - fy }
			end
		end
		points[i] = e
	end
	out.points = points
	local p = bridge.planner
	out.drawn = p and p.m and p.m.mapCalib or nil
	return out
end

-- The calibration marks on or off (show; nil switches): the setting of
-- every planner of this Lua state, also with none open; an open planner
-- draws again. In no save.
function RUN.calib(a)
	local on = nil
	if a.show == "on" then on = true elseif a.show == "off" then on = false end
	local changed = controls.setCalib(on)
	local p = bridge.planner
	if changed and p and p.m then p.refresh() end
	return { changed = changed, calib = controls.calib() }
end

-- The range discs (spec 11.5, present.FILL): the settings change for every
-- planner of this Lua state, also with none open; an open planner draws
-- again. In no save.
function RUN.fill(a)
	local changed = controls.setFill(a)
	local p = bridge.planner
	-- force off: a view zoomed past the play's limit comes back to it
	-- (BHP-33), so the map is one play can reach again
	if changed and p and p.m then
		controls.holdZoom(p.m)
		p.refresh()
	end
	return { changed = changed, fill = controls.fill() }
end

-- What the e2e's fillstate reads (an ask: also in the player's own game):
-- the settings, the values each takes, the classes bhp.css.lua is to make
-- (counted from present, not read from the CSS), and
-- the open planner map's last draw of the fill (ui.lua m.mapFill).
function bridge.fillState()
	local F = present.FILL
	local function copy(t)
		local out = {}
		for k, v in pairs(t) do out[k] = type(v) == "table" and copy(v) or v end
		return out
	end
	local sizes = present.fillSizes()
	local out = { fill = controls.fill(), default = copy(present.FILL_DEFAULT),
		values = { mode = copy(F.MODES), alpha = copy(F.ALPHAS), order = copy(F.ORDERS), overflow = copy(F.OVERFLOWS),
			sizes = { F.MIN_SIZE, F.MAX_SIZE, F.STEP } },
		-- the picture's size and its disc's (the frame is the range's width
		-- x px / d, present.fillFrame)
		disc = { px = F.DISC_PX, d = F.DISC_D },
		classes = { size = #sizes, alpha = #F.ALPHAS, total = #sizes + #F.ALPHAS + 1 }, hoverAlpha = F.HOVER_ALPHA }
	-- the e2e's own classes past the play's total (BHP-33: fill force's
	-- sizes up to FORCE_MAX_SIZE, fill image = false's bhp-fill-noimg)
	out.classes.force = #present.fillForceSizes()
	out.classes.forceMax = F.FORCE_MAX_SIZE
	out.classes.e2e = out.classes.force + 1
	local p = bridge.planner
	out.plannerOpen = (p and p.m) and true or false
	if p and p.m then
		local m = p.m
		out.tab, out.showRanges = m.tab, m.showRanges == true
		if type(m.mapFill) == "table" then
			out.drawn = copy(m.mapFill)
			-- fill measure (BHP-33): each disc's rectangle now (measured for
			-- this read) and after the last draw (bridge.measureDraw)
			if m.mapFill.measure then
				local okM, meas = pcall(bridge.measure, m)
				local okF, now = false, nil
				if okM then okF, now = pcall(bridge.fillRects, m, meas) end
				local last = type(m.mapRects) == "table" and m.mapRects.draws == m.mapDraws and m.mapRects.fills or nil
				for i, it in ipairs(out.drawn.items or {}) do
					local e = okF and type(now) == "table" and now[i] or nil
					if e then
						it.rect, it.ratio, it.off, it.why = e.rect, e.ratio, e.off, e.why
					else
						it.why = okM and (okF and "not measured" or ("fillRects: " .. tostring(now)))
							or ("measure: " .. tostring(meas))
					end
					local l = type(last) == "table" and last[i] or nil
					it.lastDraw = l and { rect = l.rect, ratio = l.ratio, off = l.off, why = l.why }
						or { why = "the last draw was not measured yet (the two frames after it)" }
				end
				if okM and type(meas) == "table" then
					out.scale = meas.scale and meas.scale.layout or nil
					out.unit = meas.unit
				end
			end
		elseif out.fill.mode ~= "off" then
			out.note = "not drawn yet: the map has not drawn its lines"
		end
	end
	return out
end

-- The last failure's dialog of planner m for the e2e's state; nil when
-- none was said since the open.
function bridge.dialogState(m)
	local d = type(m) == "table" and m.dialog
	if type(d) ~= "table" then return nil end
	local shown = replaceDialog.noticeShown()
	return { kind = d.kind, text = d.text, seq = d.seq, shown = d.shown, why = d.why,
		open = shown ~= nil and shown.text == d.text and m.dialogShownSeq == d.seq }
end

-- The question about a far depot that waits for its answer (model.askFar)
-- for the e2e's state: shown false while another dialog is up before it.
-- nil when none waits.
function bridge.farDepotState(m)
	local a = type(m) == "table" and m.farAsk
	if type(a) ~= "table" then return nil end
	local items = {}
	for i, it in ipairs(a.items) do
		items[i] = { line = it.line, depot = it.depot, name = it.depotName or nil, m = it.depotM, group = it.group, n = it.n }
	end
	local d = replaceDialog.farShown()
	return { from = a.from, shown = d ~= nil, text = d and d.full or nil, items = items, shownDepot = a.shownDepot }
end

-- Buses and trams switched on running lines (spec 11.87) for the e2e's state:
-- groups ({ group, to, targets (the numbers its lines are to have, with the
-- vehicles added since) }: those asked about, else those half way), lines ({
-- line, from, to, sell (the vehicles to sell), bought, sold, left, why }: what
-- the question would do, else what the last build did), dialog ({ shown, text,
-- warn (the warning over it, nil: none) }) while the question waits. nil when
-- there is none of it.
function bridge.switchState(m)
	if type(m) ~= "table" then return nil end
	local out = { groups = {}, lines = {} }
	local a = m.switchAsk
	if type(a) == "table" then
		for i, x in ipairs(a.works) do
			out.groups[i] = { group = x.w.group, to = x.w.to, targets = kindswitch.targets(x.w) }
			for _, it in ipairs(x.w.lines) do
				out.lines[#out.lines + 1] = { group = x.w.group, line = it.line, from = x.w.from, to = x.w.to, sell = it.sell,
					bought = 0, sold = 0, left = math.max(it.need, #it.sell) }
			end
		end
		local d = replaceDialog.switchShown()
		out.dialog = { shown = d ~= nil, text = a.dialog.text, warn = a.dialog.warn }
		return out
	end
	for _, g in ipairs(m.state.groups) do
		if type(g.switch) == "table" then
			out.groups[#out.groups + 1] = { group = g.id, to = planMod.mode(g), targets = kindswitch.targets(g.switch) }
		end
	end
	for _, e in ipairs(type(m.switchRun) == "table" and m.switchRun or {}) do
		for _, l in ipairs(e.lines) do
			out.lines[#out.lines + 1] = { group = l.group, line = l.line, from = l.from, to = l.to, sell = {}, bought = l.bought,
				sold = l.sold, left = l.left, why = l.why }
		end
	end
	if #out.groups == 0 and #out.lines == 0 then return nil end
	return out
end

-- Runs one request. Returns a report or { wait = fn }.
function bridge.run(req, gameCtx)
	local base = { seq = req.seq, op = req.op }
	local function finish(rep, err)
		local out = { seq = req.seq, op = req.op }
		if rep == nil then
			out.error = tostring(err or "failed")
			return out
		end
		for k, v in pairs(rep) do out[k] = v end
		local p = bridge.planner
		if p and p.m then
			out.message = p.m.message
			out.busy = model.isBusy(p.m)
		end
		return out
	end
	-- checked again here: the GUI save data may hold anything
	local args, why = proto.check(req.op, req.args)
	local fn = RUN[req.op]
	if not args or not fn then return finish(nil, why or ("not a window command: " .. tostring(req.op))) end
	-- the marks and errors from here on belong to this command (diag.lua)
	if req.op == "open" then
		diag.setContext(string.format("open %s town %s parts %s", tostring(req.seq), tostring(args.town),
			tostring(args.parts or "all")))
	else
		diag.setContext(string.format("%s %s", tostring(req.op), tostring(req.seq)))
	end
	-- guard: the error goes to diag with its traceback, not only into the report
	-- (the record marks what the command did as the e2e's, not the player's)
	-- marked e2e outside guard.call: guard's traceback stays the error's own
	local before = trace.setSource("e2e")
	local ok, rep, err = guard.call("command " .. tostring(req.op), fn, args, gameCtx)
	trace.setSource(before)
	if not ok then return finish(nil, "the command raised an error: " .. tostring(rep)) end
	if rep and rep.wait then
		return { wait = function()
			local okW, r, e = guard.call("command " .. tostring(req.op) .. " wait", rep.wait)
			if not okW then return finish(nil, tostring(r)) end
			if r == nil and e == nil then return nil end
			return finish(r, e)
		end, seq = base.seq, op = base.op }
	end
	return finish(rep, err)
end

------------------------------------------------------------------------
-- the read-only commands' asks (series, paths: e2e_dump.lua)
------------------------------------------------------------------------

-- The answer to one ask: { result } or { error }.
function bridge.dump(ask)
	-- what the window shows (the state's window values, bridge.snapshot)
	if ask.op == "ui" then
		local snap = bridge.snapshot()
		snap.at = bridge.env.appTime()
		return { result = snap }
	end
	-- the blink's settings: also with no planner open (a town window answers)
	if ask.op == "flowstate" then return { result = bridge.flowState() } end
	-- the map's measure and the calibration: also with no planner open
	if ask.op == "maprect" then return { result = bridge.mapRect() } end
	if ask.op == "calibstate" then return { result = bridge.calibState() } end
	-- the game bar button's last press: also with no planner open; an
	-- object, { pressed = false } before the first press
	if ask.op == "gamebarstate" then
		local gb = bridge.env.gamebar()
		local last = gb.last
		local res = last and { pressed = true, last = last } or { pressed = false }
		-- the highlight: shown (the town the planner is shown on, as
		-- synced), checked (what the button last drew) and drawn
		res.shown = gb.shown
		res.checked = gb.drawn and gb.drawn.checked or false
		res.drawn = gb.drawn
		return { result = res }
	end
	-- the windows' planner button: also with no planner open
	if ask.op == "jumpshow" then
		local a, why = proto.check("jumpshow", ask.args)
		if not a then return { error = why } end
		local j = bridge.env.jump()
		local res = { drawn = j.drawnList(), last = j.last }
		-- the action bar's button (jumpbar.lua): installed, the bars drawn
		local okB, bar = pcall(function() return require("hummer_bus_hub_planner::/gui/bus_hub_planner/jumpbar.lua").read() end)
		res.bar = okB and bar or { error = tostring(bar) }
		-- the line manager's button (lmbutton.lua): installed, the line
		-- chosen, its last draw and press
		local okL, lm = pcall(function() return bridge.env.lmbutton().read() end)
		res.lm = okL and lm or { error = tostring(lm) }
		if a.kind ~= nil and a.entity ~= nil then
			res.now = j.shows(a.kind, a.entity)
		elseif a.kind ~= nil or a.entity ~= nil then
			return { error = "give kind and entity both, or neither" }
		end
		return { result = res }
	end
	-- the columns' measure (BHP-34): likewise
	if ask.op == "layoutrect" then return { result = bridge.layoutRect() } end
	-- the fill's settings: likewise
	if ask.op == "fillstate" then return { result = bridge.fillState() } end
	-- spike: base's platform choice seen from the window's Lua state (ui.lua
	-- sets the read when it loads; spike_terminal.lua)
	if ask.op == "vanillaprobe" then
		if type(bridge.vanillaProbe) ~= "function" then return { error = "the planner's UI has not loaded in this state" } end
		local ok, res = guard.call("read vanillaprobe", bridge.vanillaProbe)
		if not ok then return { error = "the read raised an error: " .. tostring(res) } end
		return { result = res }
	end
	-- the record of actions and builds (trace.lua, BHP-67): likewise, also
	-- with no planner open (a town window answers; the record outlives the
	-- planner)
	if ask.op == "trace" then
		local a, why = proto.check("trace", ask.args)
		if not a then return { error = why } end
		return { result = trace.read(a) }
	end
	-- the mouse trace (BHP-44): likewise
	if ask.op == "mousetrace" then
		local a, why = proto.check("mousetrace", ask.args)
		if not a then return { error = why } end
		return { result = bridge.mouseTrace(a) }
	end
	local args, why = proto.check(ask.op, ask.args)
	if not args or not proto.DUMP_OPS[ask.op] then return { error = why or ("not a read of the window: " .. tostring(ask.op)) } end
	local p, err = needPlanner()
	if not p then return { error = err } end
	local ok, res, e = guard.call("read " .. tostring(ask.op), dumpMod[ask.op], p.m, args)
	if not ok then return { error = "the read raised an error: " .. tostring(res) } end
	if res == nil then return { error = tostring(e or "nothing read") } end
	return { result = res }
end

-- Takes a new ask and writes its answer once, also when no test runs (a
-- read in the player's own game: the read commands work
-- without a changing command first): the ask is the only thing asked, so
-- one answer is all that is written, never the heartbeat. Puts the stub in
-- place of a dump older than DUMP_KEEP, and at the first poll of this Lua
-- state in place of one a loaded save holds (the window closed before).
local function takeAsk(now, wall)
	local env = bridge.env
	if S.askSeen == nil then
		S.askSeen = false
		local d = env.getData(proto.DUMP_KEY)
		if type(d) == "table" and (d.result ~= nil or d.error ~= nil) then
			env.setData(proto.DUMP_KEY, { v = proto.VERSION, seq = d.seq, cleared = true })
		end
	end
	if S.dumpAt and type(now) == "number" and now - S.dumpAt > proto.DUMP_KEEP then
		S.dumpAt = nil
		-- the probe's side clears it as it reads it; this is for an answer
		-- nobody read (the command timed out)
		local d = env.getData(proto.DUMP_KEY)
		if not (type(d) == "table" and d.cleared == true) then
			env.setData(proto.DUMP_KEY, { v = proto.VERSION, seq = S.dumpSeq, cleared = true })
		end
	end
	local ask = env.getData(proto.ASK_KEY)
	local seq = type(ask) == "table" and type(ask.seq) == "number" and ask.seq or false
	-- done: the probe's side read the answer; stale: an ask a loaded save
	-- holds (os.time of an earlier game)
	if not seq or seq == S.askSeen or ask.done == true then return end
	S.askSeen = seq
	if proto.stale(ask, wall) then return end
	local out = bridge.dump(ask)
	out.v, out.seq, out.op, out.at = proto.VERSION, seq, ask.op, now
	local ok, err = env.setData(proto.DUMP_KEY, out)
	if ok then
		S.dumpAt = type(now) == "number" and now or nil
		S.dumpSeq = seq
	else
		warnOnce("dump", "e2e read not written: " .. tostring(err))
	end
end

------------------------------------------------------------------------
-- the poll (main thread)
------------------------------------------------------------------------

local function reportsList()
	if S.reports == nil then
		-- the first poll of this Lua state: what a loaded save holds was
		-- answered (or not) by an earlier game
		S.reports = proto.reports(bridge.env.getData(proto.REP_KEY))
		for _, r in ipairs(S.reports) do S.handled[r.seq] = true end
	end
	return S.reports
end

-- force: past the once-per-frame check (the window's last poll as it goes)
function bridge.poll(gameCtx, force)
	local env = bridge.env
	local now = env.appTime()
	if not force and type(now) == "number" and S.lastPoll and now - S.lastPoll >= 0
		and now - S.lastPoll < bridge.POLL * 0.5 then
		return -- another host polled this frame
	end
	S.lastPoll = now
	-- what the Lua states before this one left in diag (guard's printed
	-- lines: its MAX_LOGS holds past a UI reload); once a state
	pcall(diag.load)
	-- the mod setting for the record's log lines (left by the GUI script's
	-- state; one read a poll until it is known here)
	pcall(trace.pollSetting, false)
	-- a read-only command's ask (state, series, paths, linestops): before
	-- the requests, as it is answered without them too
	local okA, errA = pcall(takeAsk, now, env.wallTime())
	if not okA then warnOnce("ask", "e2e read failed: " .. tostring(errA)) end
	local reqData = env.getData(proto.REQ_KEY)
	if reqData == nil then
		diag.setActive(false, false)
		-- the player's game: a new failure goes to the save data (diag.lua
		-- writes nothing else here)
		local okD, errD = pcall(diag.flush)
		if not okD then warnOnce("diag", "e2e diagnostics not written: " .. tostring(errD)) end
		return -- no request was ever sent (no remote probe): nothing else to do
	end
	-- the window state is written only while the tests run: some request
	-- within ACTIVE seconds (os.time), so a save played with the remote
	-- probe installed but no test gets no writes every second
	local wall = env.wallTime()
	-- the marks (diag.lua) only while a test runs, as the window state
	diag.setActive(proto.active(reqData, wall), true)
	local reports = reportsList()
	local dirty = false
	local function add(rep)
		reports = proto.addReport(reports, rep)
		S.reports = reports
		dirty = true
	end
	-- the requests that wait for the window to come or go
	local keep = {}
	for _, w in ipairs(S.pending) do
		local rep = w.check()
		w.polls = (w.polls or 0) + 1
		if rep then
			add(rep)
		elseif (type(now) == "number" and now > w.deadline)
			or w.polls > bridge.OPEN_WAIT / bridge.POLL * 4 then -- (no clock: counted in polls)
			local what = w.op == "close" and "the window did not close" or w.op == "open" and "the window did not open"
				or "the game did not answer"
			add({ seq = w.seq, op = w.op, error = what .. " within " .. bridge.OPEN_WAIT .. " s" })
		else
			keep[#keep + 1] = w
		end
	end
	S.pending = keep
	-- one new request per poll, oldest first, as clicks come one by one
	for _, req in ipairs(proto.requests(reqData)) do
		if not S.handled[req.seq] then
			S.handled[req.seq] = true
			if proto.stale(req, wall) then
				add({ seq = req.seq, op = req.op, skipped = true, error = "left from an earlier game: not run" })
			else
				local rep = bridge.run(req, gameCtx)
				if rep.wait then
					S.pending[#S.pending + 1] = { seq = rep.seq, op = rep.op, check = rep.wait,
						deadline = (type(now) == "number" and now or 0) + bridge.OPEN_WAIT }
					-- taken: the probe's side waits on for the final report,
					-- which replaces this one (a later poll)
					add({ seq = rep.seq, op = rep.op, taken = true })
				else
					add(rep)
				end
				break
			end
		end
	end
	-- the errors and marks: here on the main thread, only when new ones came
	local okD, errD = pcall(diag.flush)
	if not okD then warnOnce("diag", "e2e diagnostics not written: " .. tostring(errD)) end
	-- what the window shows, with the reports in one write: only while the
	-- tests run, and rebuilt (routes, plan text) only when a report came or
	-- the heartbeat is due, not on every poll
	if not dirty and not proto.active(reqData, wall) then return end
	if not dirty and not force and S.lastWrite ~= nil and type(now) == "number" and now - S.lastWrite >= 0
		and now - S.lastWrite < proto.HEARTBEAT then return end
	local snap = bridge.snapshot()
	snap.at = now
	local plainReports = {}
	for i, r in ipairs(reports) do plainReports[i] = r end
	local ok, err = env.setData(proto.REP_KEY, { v = proto.VERSION, reports = plainReports, ui = snap })
	if ok then
		S.lastWrite = now
	else
		warnOnce("write", "e2e report not written: " .. tostring(err))
	end
end

-- Called in a recipe's body: polls while the recipe is mounted.
-- The step and the join are guarded (BHP-1: nothing on the way to
-- the window may fail unseen).
function bridge.host(react, getGameCtx)
	react.onStepTimer(guard.wrap("step bridge", function()
		react.enqueueJoin(guard.wrap("poll bridge", function()
			bridge.poll(getGameCtx and getGameCtx() or nil)
		end), "BhpE2E:poll")
	end), bridge.POLL)
end

return bridge
