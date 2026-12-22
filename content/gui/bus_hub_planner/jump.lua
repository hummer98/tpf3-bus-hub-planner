-- Bus Hub Planner: the "Open the planner" button in base's line, vehicle
-- and station windows (bhp_jump.script.lua, bhp_jump_*.res.lua). Why: from
-- a line the player is looking at, the planner took the town's window, a
-- scroll and a click, and then a search for the line's group; the button
-- opens the planner of that town on the lines tab with the group chosen.
--
-- Two parts, the button's and the e2e's alike:
--   jump.shows(kind, entity): whether the button is drawn (kind "line",
--   "vehicle" or "station"; entity: the window's line, vehicle or station
--   group) and the town it opens. Only what the planner works with: the
--   player's passenger line of buses or trams (none yet: road stops), all
--   of whose stops are in one town; a vehicle on such a line; a street stop
--   or a bus station in a town. Never in the map editor.
--   jump.press(kind, entity, gameCtx): the planner of that town on the
--   lines tab, with (jump.focusFor) the line's group chosen; a vehicle's
--   group with that line's vehicle list open; a stop's lowest group with
--   its stop list open; the hub, a stop of no group or a line the planner
--   made no group of: the lines tab only, the first group chosen as an open
--   from the town window chooses it.
--   The planner open on that town is not read again (its Undo history,
--   its changes and its open lists stay), unless it does not know the line
--   or stop (made in the game after it opened: the groups are read once, at
--   the open), then once per line or stop. Open on another town: that town's
--   planner instead, as the town window's button does.
--
-- The game is read through env only, on the main thread (the plugin's
-- join, the button's onClick, the bridge's poll), never in a recipe body.
-- A failure of a read is no button (shows) or a press that did nothing
-- (press), one line of the log each, as gamebar.lua's.
local present = require "hummer_bus_hub_planner::/gui/bus_hub_planner/present.lua"
local planMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/plan.lua"
local trace = require "hummer_bus_hub_planner::/gui/bus_hub_planner/trace.lua"

local jump = {}

jump.KINDS = { line = true, vehicle = true, station = true }
-- one id a window: two windows of a kind may be open at once
jump.BUTTON_ID = "hummer_bus_hub_planner.jump_button"
function jump.buttonId(kind, entity)
	return jump.BUTTON_ID .. "." .. tostring(kind) .. "." .. tostring(entity)
end
-- the game bar button's bus and tram (gamebar.ICON), so the two read as one
-- way into the planner
jump.ICON = "::/gui/hud/icons/relation_bus_tram_32.tga"
-- how often a drawn button reads its answer again (s): base's construction
-- menu reads its own at this interval (construction.tl, onStepTimer 1.0 and
-- a join); a line window open a minute reads 60 times, one line each
jump.READ_SECONDS = 1.0
-- the drawn buttons kept for the e2e's jumpshow (the newest)
jump.DRAWN_MAX = 20

local function read()
	return require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_read.lua"
end

-- The game, replaceable for the unit tests.
jump.env = {
	-- the map editor, as the planner reads it (main thread: shows)
	isMapEditor = function() return read().isMapEditor() end,
	-- the same from the game's GUI alone, as the game bar button reads it
	-- in its recipe (gamebar.env.isMapEditor): the plugins' condition and
	-- their load, which run outside the main thread's reads
	editorShown = function()
		local ok, r = pcall(function() return api.gui.game.isMapEditor() end)
		return ok and r == true
	end,
	player = function() return read().player() end,
	-- the owner of an entity (PLAYER_OWNED.player), nil when it has none
	owner = function(e)
		local c = read().comp(e, "PLAYER_OWNED")
		return c and c.player or nil
	end,
	isLine = function(e) return read().comp(e, "LINE") ~= nil end,
	-- a line's stops in order: { group, station (entity), index, terminal };
	-- raises when they cannot be read
	lineStops = function(line)
		local comp = read().comp(line, "LINE")
		if not comp then error("no LINE component") end
		local out = {}
		for _, stop in ipairs(comp.stops) do
			local sg = read().comp(stop.stationGroup, "STATION_GROUP")
			out[#out + 1] = { group = stop.stationGroup, station = sg and sg.stations[stop.station + 1] or nil,
				index = stop.station, terminal = stop.terminal }
		end
		return out
	end,
	lineVehicles = function(line)
		local vs = api.engine.system.transportVehicleSystem.getLineVehicles(line)
		local out = {}
		for _, v in ipairs(vs) do out[#out + 1] = v end
		return out
	end,
	carrier = function(v) return read().vehicleCarrier(v) end,
	passengers = function(line) return read().carriesPassengers(line) end,
	stopModes = function(group, index, terminal) return read().stopModes(group, index, terminal) end,
	-- a vehicle's line: the line, nil for none (TRANSPORT_VEHICLE.line below
	-- 0), false when the entity is no vehicle
	vehicleLine = function(v)
		local tv = read().comp(v, "TRANSPORT_VEHICLE")
		if not tv then return false end
		local l = tv.line
		if type(l) ~= "number" or l < 0 then return nil end
		return l
	end,
	-- a station group's stations, nil when the entity is none
	groupStations = function(g)
		local sg = read().comp(g, "STATION_GROUP")
		if not sg then return nil end
		local out = {}
		for _, s in ipairs(sg.stations) do out[#out + 1] = s end
		return out
	end,
	takesBuses = function(g) return read().takesBuses(g) end,
	takesTrains = function(g) return read().takesTrains(g) end,
	tramOnly = function(g) return read().tramOnly(g) end,
	-- the town of a station (stationSystem.getTown, in the types of 40444
	-- and 40464); raises when this build has no such function
	getTown = function(station)
		local sys = api.engine.system.stationSystem
		local f = sys.getTown
		if f == nil then error("stationSystem.getTown is not there") end
		return f(station)
	end,
	ui = function() return require("hummer_bus_hub_planner::/gui/bus_hub_planner/ui.lua").get() end,
	model = function() return require "hummer_bus_hub_planner::/gui/bus_hub_planner/model.lua" end,
	controls = function() return require "hummer_bus_hub_planner::/gui/bus_hub_planner/controls.lua" end,
	-- the planner the bridge knows as drawn (gamebar.lua's)
	planner = function() return require("hummer_bus_hub_planner::/gui/bus_hub_planner/e2e_bridge.lua").planner end,
	-- base's window container, for a press with no gameCtx (the e2e)
	windowContainer = function()
		local globals = ug_require "::/gui/main/game_react_globals.tl"
		local wc = globals.getDefaultWindowContainer()
		if wc == nil or wc:hasExpired() then return nil end
		return wc
	end,
	log = function(key, msg, level, data) return read().log(key, msg, level, data) end,
	wallTime = function()
		local ok, t = pcall(os.time)
		return ok and t or nil
	end,
}

local function isTown(t)
	return type(t) == "number" and t >= 0
end

-- The town of a station: town or nil and why.
local function townOf(env, station)
	if station == nil then return nil, "no station" end
	local ok, t = pcall(env.getTown, station)
	if not ok then return nil, "getTown failed: " .. tostring(t) end
	if not isTown(t) then return nil, "no town" end
	return t
end

-- A line: show (boolean), town, why (when not shown).
local function lineShows(env, line)
	if not env.isLine(line) then return false, nil, "not a line" end
	if env.owner(line) ~= env.player() then return false, nil, "not the player's" end
	if not env.passengers(line) then return false, nil, "cargo only" end
	local stops = env.lineStops(line)
	if #stops == 0 then return false, nil, "no stops" end
	local veh = { bus = 0, tram = 0, other = 0 }
	for _, v in ipairs(env.lineVehicles(line)) do
		local c = env.carrier(v)
		veh[c] = (veh[c] or 0) + 1
	end
	-- a line without vehicles yet: what its stops take (read.lines)
	local modes = nil
	if veh.bus + veh.tram + veh.other == 0 then
		modes = {}
		for i, s in ipairs(stops) do modes[i] = env.stopModes(s.group, s.index, s.terminal) end
	end
	if not present.lineMode(veh, modes) then return false, nil, "not buses or trams" end
	local town = nil
	for _, s in ipairs(stops) do
		local t, why = townOf(env, s.station)
		if not t then return false, nil, "a stop's town: " .. why end
		if town == nil then
			town = t
		elseif t ~= town then
			return false, nil, "stops in two towns"
		end
	end
	return true, town
end

-- A station group: show, town, why.
local function stationShows(env, group)
	local stations = env.groupStations(group)
	if not stations then return false, nil, "not a station" end
	local owner = env.owner(group)
	if owner ~= nil and owner ~= env.player() then return false, nil, "not the player's" end
	if env.takesTrains(group) then return false, nil, "a train station" end
	if not env.takesBuses(group) and not env.tramOnly(group) then return false, nil, "no buses stop" end
	local why = "no station"
	for _, st in ipairs(stations) do
		local t, w = townOf(env, st)
		if t then return true, t end
		why = w
	end
	return false, nil, why
end

-- Whether the button is shown for (kind, entity): { show, town, line (a
-- vehicle's), why (not shown) }. Never raises: a read that fails is no
-- button (why "failed: ...").
function jump.shows(kind, entity)
	local env = jump.env
	local r = { kind = kind, entity = entity, show = false }
	local ok, err = pcall(function()
		if not jump.KINDS[kind] then
			r.why = "not a kind"
		elseif type(entity) ~= "number" or entity < 0 then
			r.why = "no entity"
		elseif env.isMapEditor() then
			r.why = "map editor"
		elseif kind == "station" then
			r.show, r.town, r.why = stationShows(env, entity)
		else
			local line = entity
			if kind == "vehicle" then
				line = env.vehicleLine(entity)
				if line == false then
					r.why = "not a vehicle"
					return
				elseif line == nil then
					r.why = "no line"
					return
				end
				r.line = line
			end
			r.show, r.town, r.why = lineShows(env, line)
		end
	end)
	if not ok then
		r.show, r.town, r.why = false, nil, "failed: " .. tostring(err)
	end
	if not r.show then r.town = nil end
	return r
end

------------------------------------------------------------------------
-- what the planner shows after a press
------------------------------------------------------------------------

-- The line the press is about (a vehicle's: its line).
local function lineOfPress(kind, entity, line)
	if kind == "vehicle" then return line end
	if kind == "line" then return entity end
	return nil
end

-- The group of the plan that holds a game line, and its k.
local function groupOfLine(m, line)
	for _, g in ipairs(m.state.groups or {}) do
		for k, l in ipairs(g.lines or {}) do
			if l == line then return g, k end
		end
	end
	return nil
end

-- The plan's stop at a station group, nil when none.
local function stopAt(m, group)
	for _, s in ipairs(m.state.stops or {}) do
		if s.entity == group then return s end
	end
	return nil
end

-- Whether the planner's model m knows what was pressed: a line its groups
-- hold or it read and made no group of (m.readSkipped), a stop of its
-- plan or a station of its candidates. What it does not know was made in
-- the game after it opened (its groups are read at the open only).
function jump.knows(m, kind, entity, line)
	local l = lineOfPress(kind, entity, line)
	if l ~= nil then
		if groupOfLine(m, l) then return true end
		return type(m.readSkipped) == "table" and m.readSkipped[l] ~= nil
	end
	if stopAt(m, entity) then return true end
	for _, c in ipairs(m.snap and m.snap.hubs or {}) do
		if c.id == entity then return true end
	end
	return false
end

-- What a press shows in the model m (after its read): { group (nil: the
-- plan has none), list ("stops", "vehicles" or nil), k (a line's place in
-- its group; the vehicle list's key), stop (the plan's stop, a stop's
-- list) or vehicle (the entity, a vehicle's list): the row to mark, why
-- (the lines tab only: why no group of its own) }. Pure: m is read, not
-- changed.
function jump.focusFor(m, kind, entity, line)
	local groups = m.state.groups or {}
	local first = groups[1] and groups[1].id or nil
	local function only(why) return { group = first, why = why } end
	local l = lineOfPress(kind, entity, line)
	if l ~= nil then
		local g, k = groupOfLine(m, l)
		if not g then
			local skipped = type(m.readSkipped) == "table" and m.readSkipped[l] or nil
			return only(skipped and ("no group: " .. tostring(skipped)) or "no group")
		end
		if kind == "vehicle" then
			-- a built group's line row has its own list (controls.toggleVehicles)
			local mod = jump.env.model()
			-- (the vehicle: its row in that list is the one marked, jump.apply)
			return { group = g.id, k = k, list = "vehicles", vehK = mod.hasLineRows(g) and k or 0, vehicle = entity }
		end
		return { group = g.id, k = k }
	end
	local s = stopAt(m, entity)
	local hub = planMod.hubStopId(m.state)
	local okH, h = pcall(function() return jump.env.model().hub(m) end)
	if (s and hub ~= nil and s.id == hub) or (okH and type(h) == "table" and h.group == entity) then
		return only("the hub")
	end
	if not s then return only("not a stop of the plan") end
	local best = nil
	for _, gid in ipairs(planMod.groupsOf(m.state, s)) do
		if best == nil or gid < best then best = gid end
	end
	if best == nil then return only("in no group") end
	return { group = best, list = "stops", stop = s.id }
end

-- Puts focus f on the model m: the lines tab, f's group current, its list
-- open (never closed: the toggles switch, so they are not called), and the
-- list scrolled to the group. With a list opened, the pressed stop's or
-- vehicle's row in it is marked (controls.markRow) and the scroll goes to
-- that row: in a long list the row is hard to find at a glance. A press
-- that marks no row (a line's, the hub's, a stop of no group's) takes
-- away the mark an earlier press set: it was of a row of another open.
-- The model's own setters are called here, not the traced actions, so the
-- mark set is not taken away by them. Returns nothing.
function jump.apply(m, f)
	local mod, controls = jump.env.model(), jump.env.controls()
	local marks = f.group ~= nil and ((f.list == "stops" and f.stop ~= nil) or (f.list == "vehicles" and f.vehicle ~= nil))
	if not marks then controls.clearMark(m, "jump") end
	mod.setTab(m, "lines")
	if f.group == nil then return end
	mod.setCurrent(m, f.group)
	if f.list == "stops" then
		m.openStops[f.group] = true
		m.wpMenu, m.wpHover = nil, nil
	elseif f.list == "vehicles" then
		local open = m.openVeh[f.group] or {}
		open[f.vehK or 0] = true
		m.openVeh[f.group] = open
	end
	local mark = nil
	if f.list == "stops" and f.stop ~= nil then
		mark = controls.markRow(m, { kind = "stop", group = f.group, stop = f.stop })
	elseif f.list == "vehicles" and f.vehicle ~= nil then
		mark = controls.markRow(m, { kind = "vehicle", group = f.group, vehicle = f.vehicle, vehK = f.vehK or 0 })
	end
	if f.list ~= nil or f.why == nil then controls.askScroll(m, f.group, nil, mark) end
end

------------------------------------------------------------------------
-- the press
------------------------------------------------------------------------

-- The last press (the e2e's state.jump), nil before the first.
jump.last = nil
local seq = 0

-- The open the planner is shown on (gamebar.lua's shownOf): ui's current
-- while the window it opened is drawn, else nil.
local function shownOf(env, ui)
	local okCur, cur = pcall(ui.current)
	if not okCur or type(cur) ~= "table" then return nil end
	local okP, p = pcall(env.planner)
	if okP and type(p) == "table" and p.token == cur.serial then return cur end
	return nil
end

local function note(r, f)
	r.group, r.list, r.k, r.why = f.group, f.list, f.k, f.why
end

-- the row mark the press set: its n, nil when none (a line's, the hub's)
local function markOf(m)
	return type(m.jumpMark) == "table" and m.jumpMark.n or nil
end

-- One press. gameCtx: the window's (its windowContainer); nil: base's
-- default container. via: the button pressed, "bar" (the window's action
-- bar, jumpbar.lua), "title" (under the window's title) or "linemanager"
-- (the line manager's row, lmbutton.lua); nil for the e2e's jump. Returns { seq, at, via, kind, entity, line, town, action
-- ("open": closed, "switch": open on another town, "refocus": the same
-- town, not read again, "reload": the same town read again, "none": no
-- button for it now, "failed"), group, list, k, why, mark (the row
-- mark's n, controls.markRow; nil: none) }.
-- Main thread (a button's onClick, the bridge's poll).
function jump.press(kind, entity, gameCtx, via)
	local env = jump.env
	seq = seq + 1
	local r = { seq = seq, at = env.wallTime(), via = via, kind = kind, entity = entity, action = "none" }
	local function fail(key, why)
		r.action, r.why = "failed", why
		pcall(env.log, key, "open from a window: " .. why, "error",
			{ what = "the planner button of a " .. tostring(kind) .. " window", entity = entity, town = r.town, got = why })
	end
	local sh = jump.shows(kind, entity)
	r.line = sh.line
	if not sh.show then
		r.why = sh.why
	else
		r.town = sh.town
		local okU, ui = pcall(env.ui)
		if not okU then
			fail("jump.ui", "the planner did not load: " .. tostring(ui))
		else
			local key = tostring(kind) .. ":" .. tostring(entity)
			local cur = shownOf(env, ui)
			local m = cur and cur.town == sh.town and type(cur.opened) == "table" and cur.opened.m or nil
			local okB, busy = true, false
			if m then okB, busy = pcall(env.model().isBusy, m) end
			local known = m and jump.knows(m, kind, entity, sh.line)
			if m and not (okB and busy) and (known or (type(m.jumpMissing) == "table" and m.jumpMissing[key])) then
				-- the same town: no read again
				local okR, done = pcall(ui.refocus, gameCtx, function(mm)
					local f = jump.focusFor(mm, kind, entity, sh.line)
					note(r, f)
					jump.apply(mm, f)
					r.mark = markOf(mm)
				end)
				if not okR then
					fail("jump.refocus", "refocus failed: " .. tostring(done))
				elseif not done then
					fail("jump.refocus", "no planner to refocus")
				else
					r.action = "refocus"
				end
			else
				local wc = gameCtx and gameCtx.windowContainer or env.windowContainer()
				if wc == nil then
					fail("jump.window", "no window container to open the planner in")
				else
					r.action = (cur and cur.town == sh.town) and "reload" or (cur and "switch" or "open")
					if m and okB and busy then r.busy = true end
					r.from = cur and cur.town or nil
					local okO, err = pcall(ui.open, { windowContainer = wc }, sh.town, nil, function(mm)
						local f = jump.focusFor(mm, kind, entity, sh.line)
						note(r, f)
						-- not known after the read either: the next press of it
						-- is not read again (each read loses the Undo history)
						if not jump.knows(mm, kind, entity, sh.line) then
							mm.jumpMissing = mm.jumpMissing or {}
							mm.jumpMissing[key] = true
							r.missing = true
						end
						jump.apply(mm, f)
						r.mark = markOf(mm)
					end)
					if not okO then fail("jump.open", "open failed: " .. tostring(err)) end
				end
			end
		end
	end
	jump.last = r
	pcall(trace.add, "jump.press", r)
	return r
end

------------------------------------------------------------------------
-- the buttons drawn (the plugin's record, for the e2e's jumpshow)
------------------------------------------------------------------------

-- { [kind:entity] = { kind, entity, show, town, why, reads, n } }; n: the
-- order they were first seen in, for the cap
jump.drawn = {}
local drawnN = 0

-- The plugin's read of (kind, entity) (a join): its answer, kept; a
-- change from the read before is one debug entry of the record (trace
-- kind jump.shows), nothing else is written. Returns the answer and
-- whether it changed.
function jump.check(kind, entity)
	local r = jump.shows(kind, entity)
	local key = tostring(kind) .. ":" .. tostring(entity)
	local d = jump.drawn[key]
	local changed = d == nil or d.show ~= r.show or d.town ~= r.town or d.line ~= r.line
	if d == nil then
		drawnN = drawnN + 1
		d = { kind = kind, entity = entity, reads = 0, n = drawnN }
		jump.drawn[key] = d
		-- the oldest out past the cap
		local count, oldest = 0, nil
		for k, x in pairs(jump.drawn) do
			count = count + 1
			if oldest == nil or x.n < jump.drawn[oldest].n then oldest = k end
		end
		if count > jump.DRAWN_MAX and oldest then jump.drawn[oldest] = nil end
	end
	d.reads = d.reads + 1
	d.show, d.town, d.line, d.why = r.show, r.town, r.line, r.why
	if changed then
		pcall(trace.add, "jump.shows", { kind = kind, entity = entity, show = r.show, town = r.town, line = r.line,
			why = r.why })
	end
	return r, changed
end

-- The drawn record as a list, newest first.
function jump.drawnList()
	local out = {}
	for _, d in pairs(jump.drawn) do out[#out + 1] = d end
	table.sort(out, function(a, b) return a.n > b.n end)
	return out
end

-- For the unit tests: a fresh state.
function jump.reset()
	jump.last = nil
	seq = 0
	jump.drawn = {}
	drawnN = 0
end

return jump
