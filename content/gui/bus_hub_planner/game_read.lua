-- Bus Hub Planner: reads what the planner needs from the game (GUI side,
-- api.engine.* only; nothing here changes the game).
--
-- Every call is guarded: a field that is missing or an API that is not
-- there gives an empty answer and one log line, never an error in the
-- window. Where the type definitions (api/tealdef) and the base GUI do not
-- settle how something is read, the comment says so ([推測] in the report).
local geometry = require "hummer_bus_hub_planner::/gui/bus_hub_planner/geometry.lua"
local present = require "hummer_bus_hub_planner::/gui/bus_hub_planner/present.lua"
local trackMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/track.lua"
local roads = require "hummer_bus_hub_planner::/gui/bus_hub_planner/roads.lua"
local coverage = require "hummer_bus_hub_planner::/gui/bus_hub_planner/coverage.lua"
local trace = require "hummer_bus_hub_planner::/gui/bus_hub_planner/trace.lua"
local diag = require "hummer_bus_hub_planner::/gui/bus_hub_planner/diag.lua"
local lifespan = require "hummer_bus_hub_planner::/gui/bus_hub_planner/lifespan.lua"
local read = {}

-- Every call goes to the record (trace.lua: kind "log"; a repeat counted
-- on its entry). level (the logging policy): "error"
-- (failed, could not go on), "warn" (failed, went on another way; the
-- default), "info" (a main step done, with its counts), "debug" (the
-- rest). An error or a warn is a failure: one log line per key and Lua
-- state, "[BHP] <level> <msg>", whatever the setting, and into diag.lua,
-- which keeps it in the save data. An info or a debug reaches the log only
-- with the setting on, as its entry in the record ("[BHP] info trace ...
-- log key=... msg=..."). data: the values the failure is about (what it
-- did, the ids, what came back), in the record's entry and diag's detail.
-- each: a new entry each call, not counted on the last one of the key (a
-- summary whose values change: the slow searches' each recalculation).
read.LEVELS = { error = true, warn = true, info = true, debug = true }
local reported = {}
function read.log(key, msg, level, data, each)
	if not read.LEVELS[level] then level = "warn" end
	local entry = { key = tostring(key), msg = tostring(msg), level = level }
	if type(data) == "table" then
		for k, v in pairs(data) do
			if entry[k] == nil then entry[k] = v end
		end
	end
	local failure = level == "error" or level == "warn"
	pcall(trace.add, "log", entry, { merge = not each and ("log\0" .. tostring(key)) or nil, printed = failure or nil,
		level = level })
	if not failure then return end
	pcall(diag.warn, tostring(key), tostring(msg), type(data) == "table" and data or nil, level)
	if reported[key] then return end
	reported[key] = true
	if debugPrint then pcall(debugPrint, "[BHP] " .. level .. " " .. tostring(msg)) else pcall(print, "[BHP] " .. level .. " " .. tostring(msg)) end
end

-- The slow path searches (over PATH_SLOW_MS) since the last report, told
-- as one line a recalculation (read.slowReport; model.prepareWays, the end
-- of a build), not one a search: a lines tab asks one search a leg.
local slow = { n = 0, max = 0, kinds = {} }
function read.slowNote(kind, ms)
	if type(ms) ~= "number" then return end
	slow.n = slow.n + 1
	if ms > slow.max then slow.max = ms end
	kind = tostring(kind)
	slow.kinds[kind] = (slow.kinds[kind] or 0) + 1
end

-- One info line for the slow searches noted since the last report (none:
-- nothing); what: the recalculation. Returns how many there were.
function read.slowReport(what)
	local n = slow.n
	if n == 0 then return 0 end
	local parts = {}
	local names = {}
	for k in pairs(slow.kinds) do names[#names + 1] = k end
	table.sort(names)
	for _, k in ipairs(names) do parts[#parts + 1] = k .. " " .. slow.kinds[k] end
	local max = math.floor(slow.max + 0.5)
	read.log("slowpaths", string.format("%s: %d path searches over %d ms (max %d ms; %s)", tostring(what), n,
		read.PATH_SLOW_MS or 50, max, table.concat(parts, ", ")), "info", { n = n, maxMs = max, kinds = slow.kinds }, true)
	slow = { n = 0, max = 0, kinds = {} }
	return n
end

local function ctype(name)
	local ok, t = pcall(function() return api.type.ComponentType[name] end)
	return ok and t or nil
end

function read.comp(entity, name)
	if type(entity) ~= "number" or entity < 0 then return nil end
	local t = ctype(name)
	if not t then return nil end
	local ok, c = pcall(api.engine.getComponent, entity, t)
	if ok then return c end
	return nil
end

-- Whether the game has a stop's or a station's group: its component, with a
-- station in it. The group of a stop deleted stays with none for 20..30 days
-- of the game [計測], and a line sent to it is refused. Not entityExists: true
-- for a group long gone too. A list that cannot be read is taken for one that
-- is there, so a read that fails takes nothing off the plan.
function read.stands(group)
	local sg = read.comp(group, "STATION_GROUP")
	if sg == nil then return false end
	local ok, n = pcall(function() return #sg.stations end)
	if ok and type(n) == "number" then return n > 0 end
	read.log("stands", "a station group's stations not read, taken as there: " .. tostring(n), "warn",
		{ what = "read.stands", group = group, got = tostring(n) })
	return true
end

function read.exists(entity)
	if type(entity) ~= "number" or entity < 0 then return false end
	local ok, r = pcall(api.engine.entityExists, entity)
	return ok and r == true
end

function read.name(entity)
	local ok, n = pcall(api.engine.util.getEntityName, entity)
	if ok and type(n) == "string" then return n end
	return "?"
end

-- The x and y of a vector of the game, nil when they do not read. Never its
-- z: a street's position0 is a Vec3f, a lane's geometry.params.pos a Vec2f,
-- and asking a Vec2f for z is an exception of the engine, which pcall takes
-- but which writes a minidump each time: a town's lanes read in a command's
-- answer held the game for minutes (BHP-94).
local function xy(v)
	if v == nil then return nil end
	local ok, x, y = pcall(function() return v.x, v.y end)
	if ok and type(x) == "number" and type(y) == "number" then return x, y end
	return nil
end
read.xy = xy

local function vec2(x, y)
	return api.type.Vec2f.new(x, y)
end

-- Centre of an entity's bounding box (towns and town buildings have one;
-- Auto City Bus Lines reads them the same way).
-- The entity's box seen from above (its BOUNDING_VOLUME's bbox): x0, y0
-- (min), x1, y1 (max), or nil.
function read.box(entity)
	local bv = read.comp(entity, "BOUNDING_VOLUME")
	if not bv then return nil end
	local ok, x0, y0, x1, y1 = pcall(function()
		return bv.bbox.min.x, bv.bbox.min.y, bv.bbox.max.x, bv.bbox.max.y
	end)
	if not ok or type(x0) ~= "number" or type(y0) ~= "number" or type(x1) ~= "number" or type(y1) ~= "number" then
		return nil
	end
	return x0, y0, x1, y1
end

function read.center(entity)
	local x0, y0, x1, y1 = read.box(entity)
	if not x0 then return nil end
	return (x0 + x1) / 2, (y0 + y1) / 2
end

function read.player()
	local ok, p = pcall(api.engine.util.getPlayer)
	return ok and p or -1
end

-- The player's money (the ACCOUNT component's balance; a read-only eval
-- returned it [計測 2026-12-08]); nil when it
-- cannot be read. Main thread.
function read.balance()
	local ok, v = pcall(function()
		return api.engine.getComponent(api.engine.util.getPlayer(), api.type.ComponentType.ACCOUNT).balance
	end)
	if ok and type(v) == "number" and v == v then return v end
	return nil
end

function read.year()
	local ok, y = pcall(api.engine.util.getYear)
	return ok and y or 2000
end

-- The player's font setting as section.fontScaleName names it ("small",
-- "medium", "large"): base's api.util.getFontScaleClass() (build 40456;
-- "Only available in GUI thread", util.d.tl 191-193 [ソース]), so read on
-- the main thread only (the window's open, model.refreshLive), never in a
-- recipe body. Build 40444 has no such call: its setting is read from
-- api.util.getAppConfig().fontScaleClass, the same number, so the rows are
-- not measured at "small" under larger text (BHP-121). Neither
-- there, or failing, is "small".
function read.fontScale()
	local section = require "hummer_bus_hub_planner::/gui/bus_hub_planner/section.lua"
	local ok, v = pcall(function() return api.util.getFontScaleClass() end)
	if not ok then ok, v = pcall(function() return api.util.getAppConfig().fontScaleClass end) end
	if not ok then return "small" end
	local okE, enum = pcall(function() return api.type.enum.FontScaleClass end)
	return section.fontScaleName(v, okE and type(enum) == "table" and enum or nil)
end

local function landUse(t)
	-- PersonCapacity.type is a LandUseType: RESIDENTIAL 0, COMMERCIAL 1,
	-- INDUSTRIAL 2 (read in the game;
	-- the 1-3 once noted here were wrong); compared with the enum first.
	-- The fallback below, for a game with no enum only, reads the same 0-2.
	local ok, E = pcall(function() return api.type.enum.LandUseType end)
	if ok and E then
		if t == E.RESIDENTIAL then return "R" end
		if t == E.COMMERCIAL then return "C" end
		if t == E.INDUSTRIAL then return "I" end
	end
	if t == 0 then return "R" elseif t == 1 then return "C" elseif t == 2 then return "I" end
	return "R"
end

-- The town's building entities, the game's getTown2BuildingMap()[town],
-- apart from read.buildingsOf so a caller can read a part at a time (the
-- residents' record did, BHP-51, until spec 11.42; read.buildings reads
-- them whole). map: the game's
-- map when read already (a caller reading it once for every town), else
-- read here. nil when it cannot be read (logged once).
function read.buildingList(town, map)
	if type(map) ~= "table" then
		local ok
		ok, map = pcall(api.engine.system.townBuildingSystem.getTown2BuildingMap)
		if not ok or type(map) ~= "table" then
			read.log("buildings", "getTown2BuildingMap failed: " .. tostring(map))
			return nil
		end
	end
	local list = map[town]
	if type(list) ~= "table" then return nil end
	return list
end

-- The buildings among list[from] .. list[to] (read.buildingList's list):
-- { {entity, x, y, x0, y0, x1, y1, cap, use, level} }, in the list's order.
-- A building that cannot be read, or has no box or no capacity, is left
-- out. Read part by part, the parts put together are the whole of
-- read.buildings.
function read.buildingsOf(list, from, to)
	local out = {}
	if type(list) ~= "table" then return out end
	for i = from, to do
		local b = list[i]
		local tb = read.comp(b, "TOWN_BUILDING")
		if tb then
			local okC, pcEntity, level = pcall(function() return tb.personCapacity, tb.level end)
			local pc = okC and read.comp(pcEntity, "PERSON_CAPACITY") or nil
			-- the box too (x0, y0, x1, y1): the game counts a building in a
			-- stop's range when its box touches the circle (coverage.lua)
			local x0, y0, x1, y1 = read.box(b)
			if not x0 and okC then x0, y0, x1, y1 = read.box(tb.construction) end
			local x, y = nil, nil
			if x0 then x, y = (x0 + x1) / 2, (y0 + y1) / 2 end
			local okP, cap, use = false, 0, 1
			if pc then okP, cap, use = pcall(function() return pc.capacity, pc.type end) end
			if x and okP and type(cap) == "number" and cap > 0 then
				out[#out + 1] = { entity = b, x = x, y = y, x0 = x0, y0 = y0, x1 = x1, y1 = y1, cap = cap,
					use = landUse(use), level = type(level) == "number" and level or 1 }
			end
		end
	end
	return out
end

-- The town's buildings: { {entity, x, y, cap, use, level} }. map: the
-- game's getTown2BuildingMap() when read already, else read here.
function read.buildings(town, map)
	local list = read.buildingList(town, map)
	return read.buildingsOf(list, 1, list and #list or 0)
end

-- What the game itself says of a town's size, for the e2e's coverstat (to
-- set beside the buildings the window counts). Read only when that command
-- asks; every call guarded, a failed one leaves its reason in why.
--   centre: the town entity's box centre (read.center) [ソース: the
--     planner's town shape reads it the same way], or nil
--   landUse: townBuildingSystem.getLandUsePersonCapacities(town), an array
--     indexed by LandUseType + 1, as the base game reads it [ソース:
--     api/engine/system.d.tl 116; town_util.tl 13-15 and 143]; 1, 2, 3 for
--     R, C, I when the enum cannot be read [推測]
--   usage: api.engine.util.town.getTownCapacityUsage(town), indexed the
--     same way, each { used, capacity } [ソース: api/engine/util.d.tl 585,
--     643; town_util.tl 147-149]
--   population: usage's residential capacity, what the town window shows
--     as its population [ソース: town_react_util.tl 870 TownPopulationWidget,
--     town_util.tl 482]
-- Returns { centre = {x, y} or nil, landUse = {R, C, I} or nil, usage =
-- {R = {used, capacity}, ...} or nil, population, why = { field = reason } }.
local USE_ORDER = { "R", "C", "I" }
local USE_ENUM = { R = "RESIDENTIAL", C = "COMMERCIAL", I = "INDUSTRIAL" }
-- The index of a use in those arrays: LandUseType + 1 (town_util.tl 13),
-- else its place in USE_ORDER.
local function useIndex(k, u)
	local ok, v = pcall(function() return api.type.enum.LandUseType[USE_ENUM[u]] end)
	if ok and type(v) == "number" then return v + 1 end
	return k
end
function read.townFigures(town)
	local out = { why = {} }
	local cx, cy = read.center(town)
	if cx then out.centre = { x = cx, y = cy } else out.why.centre = "the town has no BOUNDING_VOLUME read" end
	local okL, caps = pcall(function()
		local t = api.engine.system.townBuildingSystem.getLandUsePersonCapacities(town)
		local r = {}
		for k, u in ipairs(USE_ORDER) do r[u] = t[useIndex(k, u)] end
		return r
	end)
	if okL and type(caps) == "table" and type(caps.R) == "number" then
		out.landUse = caps
	else
		out.why.landUse = okL and "no numbers in its answer" or tostring(caps)
	end
	local okU, usage = pcall(function()
		local t = api.engine.util.town.getTownCapacityUsage(town)
		local r = {}
		for k, u in ipairs(USE_ORDER) do
			local e = t[useIndex(k, u)]
			r[u] = { used = e.used, capacity = e.capacity }
		end
		return r
	end)
	if okU and type(usage) == "table" and type(usage.R.capacity) == "number" then
		out.usage = usage
		out.population = usage.R.capacity
	else
		out.why.usage = okU and "no numbers in its answer" or tostring(usage)
		out.why.population = "read from getTownCapacityUsage, which failed"
	end
	if next(out.why) == nil then out.why = nil end
	return out
end

-- Centre and radius of the town: the bounding box centre, and the distance
-- that holds 95 % of the buildings (at least 300 m).
function read.townShape(town, buildings)
	local cx, cy = read.center(town)
	if not cx then
		local sx, sy, n = 0, 0, 0
		for _, b in ipairs(buildings) do sx, sy, n = sx + b.x, sy + b.y, n + 1 end
		if n == 0 then return nil end
		cx, cy = sx / n, sy / n
	end
	local d = {}
	for _, b in ipairs(buildings) do d[#d + 1] = math.sqrt((b.x - cx) ^ 2 + (b.y - cy) ^ 2) end
	table.sort(d)
	local r = #d > 0 and d[math.max(1, math.floor(#d * 0.95))] or 0
	return { x = cx, y = cy, radius = math.max(r, 300) }
end

-- The construction a street belongs to (a station's or a depot's own
-- piece), or nil.
local function constructionOfEdge(e)
	local ok, con = pcall(api.engine.system.streetConnectorSystem.getConstructionEntityForEdge, e)
	if ok and type(con) == "number" and con >= 0 then return con end
	return nil
end


-- Adds a construction's frozenEdges to set (edge id -> true).
local function addFrozen(set, con, done)
	if con == nil or done[con] then return end
	done[con] = true
	local c = read.comp(con, "CONSTRUCTION")
	if not c then return end
	pcall(function()
		for _, e in ipairs(c.frozenEdges or {}) do set[e] = true end
	end)
end

-- The streets of the constructions around (x, y): the frozenEdges of the
-- stations' constructions in the circle (a bus station's own streets:
-- getConstructionEntityForEdge may not tell them all [推測]), as a set. A
-- street stop (an edge object) sits on a town street and is left out.
local function stationFrozen(x, y, r, done)
	local set = {}
	local ok, list = pcall(api.engine.util.octree.findEntitiesInCircle, vec2(x, y), r, ctype("STATION"))
	if not ok or type(list) ~= "table" then return set end
	for _, st in ipairs(list) do
		if read.comp(st, "EDGE_OBJECT") == nil then
			local okC, con = pcall(api.engine.system.streetConnectorSystem.getConstructionEntityForStation, st)
			if okC and type(con) == "number" and con >= 0 then addFrozen(set, con, done) end
		end
	end
	return set
end

-- The frozenEdges of the depots' constructions within r of (x, y), added to
-- set (a tram depot's own streets, when the game names no construction
-- for them [推測]). Main thread only: it walks the depots.
local function depotFrozen(set, x, y, r, done)
	local ct = ctype("VEHICLE_DEPOT")
	if not ct then return set end
	local list = {}
	local ok = pcall(api.engine.forEachEntityWithComponent, function(e) list[#list + 1] = e end, ct)
	if not ok then return set end
	for _, d in ipairs(list) do
		local okK, con = pcall(api.engine.system.streetConnectorSystem.getConstructionEntityForDepot, d)
		if okK and type(con) == "number" and con >= 0 and not done[con] then
			local cx, cy = read.center(con)
			if not cx then cx, cy = read.center(d) end
			if cx and (cx - x) ^ 2 + (cy - y) ^ 2 <= r * r then addFrozen(set, con, done) end
		end
	end
	return set
end

-- The construction streets around (x, y) within r: getConstructionEntityForEdge
-- for each of edges, and the frozenEdges of the stations' and the depots'
-- constructions there and of those the edges name. A set of edge ids.
local function constructionStreets(edges, x, y, r)
	local done = {}
	local set = stationFrozen(x, y, r, done)
	depotFrozen(set, x, y, r, done)
	for _, e in ipairs(edges) do
		local c = constructionOfEdge(e)
		if c ~= nil then
			set[e] = true
			addFrozen(set, c, done)
		end
	end
	return set
end

-- Whether a street is a construction's own (read.streets' con), read
-- around the street itself: the last check before track is laid on it.
-- The constructions are looked for within read.CON_REACH of its middle.
read.CON_REACH = 300
function read.edgeIsConstruction(e)
	if constructionOfEdge(e) ~= nil then return true end
	local be = read.comp(e, "BASE_EDGE")
	if not be then return false end
	local ok, x0, y0 = pcall(function() return be.position0.x, be.position0.y end)
	local ok1, x1, y1 = pcall(function() return be.position1.x, be.position1.y end)
	if not (ok and ok1) or type(x0) ~= "number" or type(x1) ~= "number" then return false end
	return constructionStreets({}, (x0 + x1) / 2, (y0 + y1) / 2, read.CON_REACH)[e] == true
end

-- The streets at a node as the street system lists them (engine/system.d.tl
-- streetSystem.getNodeStreetSegments; the remote probe and Track Connector
-- read a node's pieces so): edge ids, or nil when it cannot be read. Not
-- the node's lane connections: a node where no lane of one street goes on
-- into another (a tram-only street meeting a street without track) has
-- none that name its streets (BHP-68 [計測]: node 12452's laneConnections
-- [], its streets 6552 and 12453).
function read.nodeStreets(node)
	if type(node) ~= "number" or node < 0 then return nil end
	local ok, v = pcall(function() return api.engine.system.streetSystem.getNodeStreetSegments(node) end)
	if not ok or v == nil then return nil end
	local out = {}
	local okL = pcall(function()
		for i = 1, #v do
			local e = tonumber(v[i])
			if e then out[#out + 1] = e end
		end
	end)
	if not okL then return nil end
	return out
end

-- Which way buses may drive on a street, from its lanes (BASE_EDGE
-- laneConfigs, type.d.tl LaneConfig: forward, transportModes; the remote
-- probe's lanes command reads them the same way): dir 1 = only node0 ->
-- node1, -1 = only node1 -> node0, 0 = both; road = false when no lane takes
-- buses or cars (a footpath); tram = a lane has track (for a later tram
-- graph). Not read, or no lane's modes read as the enum's: 0 and true (both
-- ways). The keys of transportModes are the enum's values and forward reads
-- per lane as true / false (the remote probe's lanes command in a game,
-- 2026-11-26: BUS, CAR, TRUCK on the road lanes, PERSON on the sidewalks);
-- laneConfig is read when laneConfigs is empty, as the probe does. The fourth
-- value is the street's track for a tram that runs both ways (track.kindOf:
-- "none", "plain", "electric"), the fifth whether its traffic runs on the
-- left (track.trafficLeft: nil for a one-way street or one not read).
local function modeValues()
	local M = {}
	local ok = pcall(function()
		local TM = api.type.enum.TransportMode
		for name in pairs(trackMod.MODES) do
			local n = tonumber(tostring(TM[name]))
			if n then M[name] = n end
		end
	end)
	for name, v in pairs(trackMod.MODES) do
		if not ok or M[name] == nil then M[name] = v end
	end
	return M
end
read.modeValues = modeValues

local function lanesOf(edge, M)
	local ok, dir, road, tram, kind, left = pcall(function()
		local TM = api.type.enum.TransportMode
		local function has(m, mode) return mode ~= nil and (m[mode] == true or m[mode] == 1) end
		local fwd, back, known, tram = false, false, false, false
		local plain = {}
		local list = edge.laneConfigs
		if list == nil or #list == 0 then list = edge.laneConfig end
		for _, lc in ipairs(list or {}) do
			local m = lc.transportModes
			if m ~= nil then
				local car = has(m, TM.BUS) or has(m, TM.CAR) or has(m, TM.TRUCK)
				if has(m, TM.TRAM) or has(m, TM.ELECTRIC_TRAM) then tram = true end
				if car or tram or has(m, TM.PERSON) then known = true end
				if car then
					if lc.forward == true then fwd = true elseif lc.forward == false then back = true end
				end
				local set = {}
				for k, on in pairs(m) do
					local n = tonumber(tostring(k))
					if n and (on == true or on == 1) then set[n] = true end
				end
				plain[#plain + 1] = { forward = lc.forward == true, set = set }
			end
		end
		M = M or modeValues()
		local kind = tram and trackMod.kindOf(plain, M) or "none"
		-- no lane whose modes read as the enum's: nothing is known
		if not known then return 0, true, false, "none" end
		if not fwd and not back then return 0, false, tram, kind end
		if fwd and not back then return 1, true, tram, kind end
		if back and not fwd then return -1, true, tram, kind end
		return 0, true, tram, kind, trackMod.trafficLeft(plain, M)
	end)
	if not ok then
		read.log("lanes", "street lanes not read: " .. tostring(dir))
		return 0, true, false, "none"
	end
	return dir, road, tram == true, kind or "none", left
end
read._lanesOf = lanesOf

-- What a street has on it: "stop", "other" (a waypoint, a signal), nil
-- nothing. Not told apart (no enum): "stop", what it is nearly always.
local function objectsOn(objects)
	if type(objects) ~= "table" or #objects == 0 then return nil end
	local ok, stop = pcall(function()
		local T = api.type.enum.EdgeObjectType
		local left, right = T.STOP_LEFT, T.STOP_RIGHT
		if left == nil or right == nil then return true end
		for i = 1, #objects do
			local kind = objects[i][2]
			if kind == nil or kind == left or kind == right then return true end
		end
		return false
	end)
	return (ok and not stop) and "other" or "stop"
end
read._objectsOn = objectsOn

-- Streets around the town: { {id, node0, node1, x0, y0, x1, y1, tx0, ty0,
-- tx1, ty1, free, objects, dir, road, tram, track, left, con} }; tx0 .. ty1 the
-- tangents at its ends (numbers of their own, not tables: model.sameStreets
-- compares the fields as they are); objects: objectsOn; free = a plain street with nothing on it yet (a
-- stop can go there); dir, road, tram, track and left: lanesOf; con: the street
-- belongs to a construction (a depot's or a station's own piece:
-- getConstructionEntityForEdge names one, or it is one of the frozenEdges
-- of a station's or a depot's construction around or of a construction
-- another street names). No stop and no track goes on such a street (BHP-12).
-- extra: metres beyond the radius (200 by default, for the town's edge).
function read.streets(shape, extra)
	local out = {}
	local R = shape.radius + (extra or read.STREET_EXTRA)
	local ok, edges = pcall(api.engine.util.octree.findEntitiesInCircle, vec2(shape.x, shape.y),
		R, ctype("BASE_EDGE"))
	if not ok or type(edges) ~= "table" then
		read.log("streets", "findEntitiesInCircle(BASE_EDGE) failed: " .. tostring(edges))
		return out
	end
	local normal = nil
	pcall(function() normal = api.type.enum.BaseEdgeType.NORMAL end)
	local M = modeValues()
	local frozen = constructionStreets(edges, shape.x, shape.y, R)
	for _, e in ipairs(edges) do
		local edge = read.comp(e, "BASE_EDGE")
		if edge and read.comp(e, "BASE_EDGE_STREET") then
			local okE, n0, n1, p0, p1, objects, kind = pcall(function()
				return edge.node0, edge.node1, edge.position0, edge.position1, edge.objects, edge.type
			end)
			local x0, y0 = xy(okE and p0 or nil)
			local x1, y1 = xy(okE and p1 or nil)
			if x0 and x1 then
				local hasObjects = type(objects) == "table" and #objects > 0
				local dir, road, tram, trackKind, left = lanesOf(edge, M)
				local con = frozen[e] == true
				local okT, t0, t1 = pcall(function() return edge.tangent0, edge.tangent1 end)
				local tx0, ty0 = xy(okT and t0 or nil)
				local tx1, ty1 = xy(okT and t1 or nil)
				out[#out + 1] = { id = e, node0 = n0, node1 = n1, x0 = x0, y0 = y0, x1 = x1, y1 = y1,
					tx0 = tx0, ty0 = ty0, tx1 = tx1, ty1 = ty1, objects = objectsOn(objects),
					free = not hasObjects and (normal == nil or kind == normal) and not con,
					dir = dir, road = road, tram = tram, track = trackKind, left = left, con = con }
			end
		end
	end
	return out
end

-- The streets of the town and around its hub candidates (roads.readAreas:
-- a hub off the town's circle is tied to a street only when the streets
-- around it were read, BHP-22), each edge once (roads.mergeStreets), and
-- the circles read. Every candidate is read at once, not only the hub of
-- the plan: the lines tab may pick another, and the routers and the track
-- made from the streets (model.open) then need nothing read again. A
-- candidate whose SNAP_HUB circle is inside the town's read costs nothing;
-- one past it costs one more read.streets of HUB_READ metres, at open and at
-- each reloadStreets [推測: a few per town].
-- depots: the tram depots read (read.tramDepots). One past the town's read
-- adds a read of DEPOT_READ metres round it (spec 11.22), so its way to
-- the lines is found and laid on streets that were read; the read is
-- centred on the depot, so depotFrozen marks its own streets there too.
-- stops: the stops read (read.stations); those only trams stop at past the
-- town's read add a read reaching into it (roads.readAreas), as the lines
-- to them get their track on streets read too. None there: no read more.
local leftTold = nil
function read.townStreets(shape, hubs, depots, stops)
	local areas, left = roads.readAreas(shape, hubs, read.STREET_EXTRA, nil, depots, stops)
	-- (told once for the same stops: the streets are read again and again.
	-- An info: the limit as it is set, no failure to keep in the save)
	if type(left) == "table" and #left > 0 then
		local key = table.concat(left, ",")
		if key ~= leftTold then
			leftTold = key
			read.log("stopareas", "tram-only stops whose streets are not read, too much to read with the others': " .. key,
				"info", { what = "roads.readAreas (STOP_AREA_MAX)", stops = left, circles = #areas })
		end
	end
	if #areas == 0 then return {}, areas end
	local lists = { read.streets(shape) }
	for i = 2, #areas do
		local a = areas[i]
		lists[#lists + 1] = read.streets({ x = a.x, y = a.y, radius = 0 }, a.r)
	end
	return roads.mergeStreets(lists), areas
end

-- Carriers and transport modes of a station group: two sets.
local function carriersOf(group)
	local carriers, modes = {}, {}
	local ok, r = pcall(api.engine.system.stationGroupSystem.getCarriers, group, -1, -1)
	if ok and type(r) == "table" then
		for _, c in ipairs(r[1] or {}) do carriers[c] = true end
		for _, m in ipairs(r[2] or {}) do modes[m] = true end
	end
	return carriers, modes
end

local function enum(path)
	local ok, v = pcall(function()
		local t = api.type.enum
		for part in path:gmatch("[^.]+") do t = t[part] end
		return t
	end)
	return ok and v or nil
end

-- The read reaches this far beyond the town's radius (read.streets'
-- extra by default): every street that meets a node inside it was read.
read.STREET_EXTRA = 200
-- The tram depots are looked for this far beyond the town's radius
-- (read.tramDepots; spec 11.22). Apart from STREET_EXTRA: the streets are
-- still read to +200 m, and those round a depot past that are read on their
-- own (roads.readAreas' depots).
read.DEPOT_EXTRA = 300

-- A depot takes trams when its transportModes holds TRAM or ELECTRIC_TRAM
-- (keyed by the enum's values, as remote_probe's depotModes reads them), or
-- when its carrier is TRAM. The game's VEHICLE_DEPOT has no carrier field
-- [計測: an e2e, tram_depot.con's depot read carrier nil, and
-- remote_probe told it by its transportModes], so the modes come first;
-- carrier stays for a depot that has one.
local function isTramDepot(d, carrier, modes)
	if not d then return false end
	local ok, m = pcall(function() return d.transportModes end)
	if ok and m ~= nil then
		for _, v in ipairs(modes) do
			local okV, on = pcall(function() return m[v] end)
			if okV and (on == true or on == 1) then return true end
		end
	end
	local okC, c = pcall(function() return d.carrier end)
	return carrier ~= nil and okC and c ~= nil and c == carrier
end

-- A NodeId of a component as one of our own (read.nodeId), to be kept: the
-- component's own, kept over some hundred path searches, came to name
-- another node, with no error [計測]. With none to be made a table of the
-- same entity and index, as model.lua's (a node left out would shift the
-- places of those after it). nil only when its entity or index does not
-- read. Raises nothing, so one bad node takes no other with it.
local function copyNode(n)
	local ok, e, i = pcall(function() return tonumber(n.entity), tonumber(n.index) end)
	if not ok or e == nil or i == nil then
		read.log("nodecopy", "a node's entity or index not read, the node left out", "warn", { what = "copyNode",
			got = not ok and tostring(e) or nil })
		return nil
	end
	local c = read.nodeId(e, i)
	if c ~= nil then return c end
	read.log("nodecopy", "no NodeId to be made, a table of its entity and index instead", "warn", { what = "copyNode" })
	return { entity = e, index = i }
end

-- The NodeIds of the transport networks of some entities (a depot and its
-- streets: TRANSPORT_NETWORK edges' conns, as remote_probe's reach takes
-- a piece's own network nodes), once each, up to max: the depot's end of
-- the base game's path search (read.tramPath). Copies (copyNode).
local function networkNodes(entities, max)
	local out, seen = {}, {}
	for _, e in ipairs(entities) do
		local tn = read.comp(e, "TRANSPORT_NETWORK")
		if tn then
			pcall(function()
				for _, ed in ipairs(tn.edges) do
					for _, n in ipairs(ed.conns) do
						local key = tostring(n.entity) .. ":" .. tostring(n.index)
						if not seen[key] and #out < max then
							seen[key] = true
							out[#out + 1] = copyNode(n)
						end
					end
				end
			end)
		end
	end
	return out
end
-- how many nodes of each end the path search is given (remote_probe's
-- reach: PATH_NODES_MAX)
read.PATH_NODES = 32

-- Where a depot stands: the middle of its construction, else its own; and
-- the construction. nil when neither is read. Main thread only.
function read.depotCenter(depot)
	local ok, con = pcall(function()
		return api.engine.system.streetConnectorSystem.getConstructionEntityForDepot(depot)
	end)
	if not ok then con = nil end
	local x, y = read.center(con)
	if not x then x, y = read.center(depot) end
	return x, y, con
end

-- the transport modes a depot has to have for a vehicle of the kind
-- (game_build DEPOT_SEARCH's)
local DEPOT_MODES = { bus = { "BUS" }, tram = { "TRAM", "ELECTRIC_TRAM" } }

-- The player's depot of each kind nearest to a place, on the whole map: {
-- bus = depot, tram = depot }, a kind with none left out. A depot is the
-- player's by its construction or itself (base asks its construction,
-- maintenance_station.tl 30-32 [ソース]); one for trucks alone has not the
-- mode, and one with no way in or out sells nothing (base's
-- getDepotTransportModes gives none for it [ソース]). Main thread only: it
-- walks the depots, and asks where only those that will do are.
function read.nearestDepots(x, y)
	local out, best = {}, {}
	local ct = ctype("VEHICLE_DEPOT")
	local okP, player = pcall(read.player)
	if not ct or not okP or player == nil then return out end
	local function on(modes, kind)
		for _, name in ipairs(DEPOT_MODES[kind]) do
			local v = enum("TransportMode." .. name)
			local ok, set = pcall(function() return v ~= nil and modes[v] end)
			if ok and (set == true or set == 1) then return true end
		end
		return false
	end
	local function owned(e)
		local c = read.comp(e, "PLAYER_OWNED")
		local ok, p = pcall(function() return c.player end)
		return ok and p == player
	end
	local list = {}
	local ok, err = pcall(api.engine.forEachEntityWithComponent, function(e) list[#list + 1] = e end, ct)
	if not ok then
		read.log("neardepots", "depots not read: " .. tostring(err), "warn", { what = "looking for a depot to add a consist",
			got = tostring(err) })
		return out
	end
	for _, e in ipairs(list) do
		local d = read.comp(e, "VEHICLE_DEPOT")
		local okD, modes, ways = pcall(function() return d.transportModes, #d.inNodes + #d.outNodes end)
		if okD and modes ~= nil and ways > 0 then
			local bus, tram = on(modes, "bus"), on(modes, "tram")
			if bus or tram then
				local dx, dy, con = read.depotCenter(e)
				if dx and (owned(con) or owned(e)) then
					local far = (dx - x) ^ 2 + (dy - y) ^ 2
					for kind, has in pairs({ bus = bus, tram = tram }) do
						if has and (best[kind] == nil or far < best[kind]) then best[kind], out[kind] = far, e end
					end
				end
			end
		end
	end
	return out
end

-- Whether the entity is a depot now (one pulled down since it was asked for
-- is not: its id may be gone, or another thing's).
function read.isDepot(depot)
	return read.exists(depot) and read.comp(depot, "VEHICLE_DEPOT") ~= nil
end

-- Where a line's stops are ({ {x, y} }), as the game has the line now; a
-- stop whose place is not read is left out. Main thread only.
function read.lineStopPoints(line)
	local out = {}
	local comp = read.comp(line, "LINE")
	if not comp then return out end
	pcall(function()
		for _, stop in ipairs(comp.stops) do
			local group = read.comp(stop.stationGroup, "STATION_GROUP")
			local x, y = read.stationPosition(group and group.stations[stop.station + 1])
			if x then out[#out + 1] = { x = x, y = y } end
		end
	end)
	return out
end

-- Whether the depot is known to have no way in or out: base's road
-- maintenance station is a VEHICLE_DEPOT with the trams' modes too, but no
-- vehicle is sold there or leaves it [ソース 40464: road_maint_station
-- .script.lua gives no nodes] (BHP-140). Nodes that do not read say nothing.
local function noWayOut(d)
	local ok, ways = pcall(function() return #d.inNodes + #d.outNodes end)
	return ok and ways == 0
end

-- What makes a depot the trams' (isTramDepot's carrier and modes).
local function tramKinds()
	local modes = {}
	for _, name in ipairs({ "TransportMode.TRAM", "TransportMode.ELECTRIC_TRAM" }) do
		local v = enum(name)
		if v ~= nil then modes[#modes + 1] = v end
	end
	return enum("Carrier.TRAM"), modes
end

-- The tram depots near the town (isTramDepot; any company's, as the base
-- game's depot search takes them [推測]; not one with no way out,
-- noWayOut), within DEPOT_EXTRA of the town's circle: { {id, x, y, nodes,
-- all, net} }.
-- net: the NodeIds of the depot's and its own streets' transport network
-- (networkNodes), where read.tramPath starts.
-- nodes: the ends of the depot's own streets (its construction's
-- frozenEdges) that are not its frozen nodes, the nodes a tram leaves it
-- by [推測: a depot's street ends at a node it shares with the town's
-- street, as stations do]; all: every end of its own streets; x, y: the
-- construction's centre. Main thread only: it walks the depots.
function read.tramDepots(shape)
	local out = {}
	local ct = ctype("VEHICLE_DEPOT")
	local tram, modes = tramKinds()
	if not ct or (tram == nil and #modes == 0) or type(shape) ~= "table" then return out end
	local list = {}
	local ok, err = pcall(api.engine.forEachEntityWithComponent, function(e) list[#list + 1] = e end, ct)
	if not ok then
		read.log("depots", "depots not read: " .. tostring(err))
		return out
	end
	local reach = (shape.radius or 0) + read.DEPOT_EXTRA
	for _, e in ipairs(list) do
		local d = read.comp(e, "VEHICLE_DEPOT")
		if isTramDepot(d, tram, modes) and not noWayOut(d) then
			-- where it is, first: a depot past the reach is dropped before
			-- its streets are walked and its network asked (networkNodes),
			-- the costly part, as the map may hold many far depots
			local x, y, con = read.depotCenter(e)
			if x and (x - shape.x) ^ 2 + (y - shape.y) ^ 2 <= reach * reach then
				local c = type(con) == "number" and con >= 0 and read.comp(con, "CONSTRUCTION") or nil
				local frozen, ends, all, pieces = {}, {}, {}, { e }
				pcall(function()
					for _, n in ipairs(c.frozenNodes or {}) do frozen[n] = true end
					for _, edge in ipairs(c.frozenEdges or {}) do
						pieces[#pieces + 1] = edge
						local be = read.comp(edge, "BASE_EDGE")
						if be then
							for _, n in ipairs({ be.node0, be.node1 }) do
								if not all[n] then
									all[n] = true
									ends[#ends + 1] = n
								end
							end
						end
					end
				end)
				local nodes, allList = {}, {}
				for _, n in ipairs(ends) do
					allList[#allList + 1] = n
					if not frozen[n] then nodes[#nodes + 1] = n end
				end
				out[#out + 1] = { id = e, x = x, y = y, nodes = nodes, all = allList,
					net = networkNodes(pieces, read.PATH_NODES) }
			end
		end
	end
	table.sort(out, function(a, b) return a.id < b.id end)
	return out
end

-- Whether what a depot is for reads (isTramDepot takes one that does not for
-- none of the trams').
local function kindRead(d)
	for _, k in ipairs({ "transportModes", "carrier" }) do
		local ok, v = pcall(function() return d[k] end)
		if ok and v ~= nil then return true end
	end
	return false
end

-- Whether the town has a tram depot now, one read.tramDepots would list:
-- true, false, or nil and why when it cannot be told: the depots do not
-- read, or none was found and one of them does not (it may be the town's; its
-- id third). Not an empty read.tramDepots, which is "none" and "not read"
-- alike. Main thread only: it walks the depots.
function read.townHasTramDepot(shape)
	local ct = ctype("VEHICLE_DEPOT")
	local tram, modes = tramKinds()
	if not ct then return nil, "no type of depots" end
	if tram == nil and #modes == 0 then return nil, "no kind of trams" end
	if type(shape) ~= "table" or type(shape.x) ~= "number" or type(shape.y) ~= "number" then return nil, "no place of the town" end
	local list = {}
	local ok, err = pcall(api.engine.forEachEntityWithComponent, function(e) list[#list + 1] = e end, ct)
	if not ok then return nil, tostring(err) end
	local reach = (shape.radius or 0) + read.DEPOT_EXTRA
	local why, unread = nil, nil
	for _, e in ipairs(list) do
		local d = read.comp(e, "VEHICLE_DEPOT")
		if isTramDepot(d, tram, modes) then
			if not noWayOut(d) then
				local x, y = read.depotCenter(e)
				if not x then why, unread = why or "a depot's place", unread or e
				elseif (x - shape.x) ^ 2 + (y - shape.y) ^ 2 <= reach * reach then return true end
			end
		elseif not kindRead(d) then
			why, unread = why or "a depot", unread or e
		end
	end
	if why then return nil, why, unread end
	return false
end

-- Whether a tram can go from one of the nodes from to one of the nodes to
-- (NodeIds): the base game's path search with TRAM only, which takes only
-- the streets with track (api.engine.util.pathfinding.findPathNodeToNode
-- (fromNodes, toNodes, modes): the edges of one path, nothing when there
-- is none [計測: 2026-11-30, Newent's tram line, the path matched the
-- game's]). true / false, nil when it cannot be asked. wire: with
-- ELECTRIC_TRAM instead, the streets with the catenary only.
function read.tramPath(from, to, wire)
	local tram = enum(wire and "TransportMode.ELECTRIC_TRAM" or "TransportMode.TRAM")
	if tram == nil or type(from) ~= "table" or type(to) ~= "table" or #from == 0 or #to == 0 then return nil end
	local ok, path = pcall(api.engine.util.pathfinding.findPathNodeToNode, from, to, { tram })
	if not ok then
		read.log("trampath", "findPathNodeToNode: " .. tostring(path))
		return nil
	end
	if path == nil then return false end
	local n = 0
	local okN = pcall(function() n = #path end)
	if not okN then
		pcall(function()
			for _ in ipairs(path) do
				n = 1
				break
			end
		end)
	end
	return n > 0
end

-- The NodeIds where streets with track meet a junction, for the end of
-- read.tramPath's search: at = { {edge, node} } (a street and one of its end
-- nodes); of the street's TRANSPORT_NETWORK edges those trams take (wire:
-- ELECTRIC_TRAM) and their conns on that node, once each (copyNode's
-- copies). The streets that did not read are told in one line. Main thread.
function read.trackNodes(at, wire)
	local out, seen = {}, {}
	local failed, first, err = 0, nil, nil
	local mode = enum(wire and "TransportMode.ELECTRIC_TRAM" or "TransportMode.TRAM")
	if mode == nil then return out end
	for _, a in ipairs(type(at) == "table" and at or {}) do
		local ok, e = pcall(function()
			for _, ed in ipairs(read.comp(a.edge, "TRANSPORT_NETWORK").edges) do
				-- (a lane whose modes do not read is left out, not the street)
				local okM, on = pcall(function() return ed.transportModes[mode] end)
				if okM and (on == true or on == 1) then
					for _, n in ipairs(ed.conns) do
						local key = read.nodeKey(n)
						if key and not seen[key] and tonumber(n.entity) == tonumber(a.node) then
							seen[key] = true
							out[#out + 1] = copyNode(n)
						end
					end
				end
			end
		end)
		if not ok then
			failed = failed + 1
			if failed == 1 then first, err = type(a) == "table" and a.edge or nil, e end
		end
	end
	if failed > 0 then
		read.log("tracknodes", "the lanes of " .. failed .. " streets with track not read (first " .. tostring(first) .. "): "
			.. tostring(err), "warn", { what = "read.trackNodes (the depot's search without them)", n = failed, edge = first,
			got = tostring(err) })
	end
	return out
end

-- A NodeId as text ("entity.index"), to compare two of them: the engine
-- hands them as userdata, which compare by identity [推測]. nil when it
-- has no entity and index to read.
function read.nodeKey(n)
	local ok, k = pcall(function() return tostring(n.entity) .. "." .. tostring(n.index) end)
	if ok and n ~= nil then return k end
	return nil
end

-- A NodeId of an entity and index, as the game's path search takes them
-- (api.type.NodeId.new(entity, index) [ソース: type.d.tl 1180, build
-- 40456]; the waypoints' asks between two lanes' ends, model.planWaypoints).
-- nil when it cannot be made.
function read.nodeId(entity, index)
	local ok, n = pcall(function() return api.type.NodeId.new(entity, index) end)
	if ok and n ~= nil then return n end
	return nil
end

-- Whether v can be called: a function, or a table / userdata whose
-- metatable has __call. The engine's functions are no Lua functions: in
-- the game's GUI Lua, api.engine.util.pathfinding.findPathNodeToNode is a
-- table that can be called (type "table", eval calls it and gets a path)
-- [計測: 2026-11-30, St Mary Cray], and getmetatable gives false for the
-- engine's functions, their metatable protected (measured
-- 2026-11-26). So a protected
-- metatable (anything but a table or nil) counts as callable: a wrong
-- yes only makes the call fail inside read.findPath's pcall, and the leg
-- falls back to the own search. No metatable (a plain table): not.
function read.callable(v)
	local tv = type(v)
	if tv == "function" then return true end
	if tv ~= "table" and tv ~= "userdata" then return false end
	local ok, mt = pcall(getmetatable, v)
	if not ok then return true end
	if mt == nil then return false end
	if type(mt) ~= "table" then return true end
	local okC, call = pcall(function() return mt.__call end)
	return not okC or call ~= nil
end

-- Whether the base game's path search can be asked (read.findPath): the
-- window takes its ways from it, the planner's own search only when it
-- cannot (the list of 2026-11-30, 1).
function read.canFindPath()
	local ok, fn = pcall(function() return api.engine.util.pathfinding.findPathNodeToNode end)
	return ok and read.callable(fn) and enum("TransportMode.BUS") ~= nil
end

-- The last read.findPath call that asked the engine (the
-- e2e state's pathProbe.lastCall): { ok = its pcall went through, error =
-- the error's first 200 characters when not, mode }; nil before the first.
read.lastFindPath = nil
read.PROBE_ERROR_CHARS = 200

-- What the window sees of the base game's path search, measured where the
-- window runs (remote_probe's eval wraps what it reads, so its type and
-- metatable there need not be the window's [計測: eval gave "table" and
-- the text "eval: a read-only view", 2026-11-30]): { fnType =
-- type(findPathNodeToNode), mtType = type(getmetatable(it)) ("error" when
-- getmetatable failed, absent when there is no such field), bus, tram =
-- TransportMode.BUS and .TRAM (numbers as read, other values as text, nil
-- when missing), canFindPath = read.canFindPath() }. Main thread.
function read.pathProbe()
	local out = {}
	local okF, fn = pcall(function() return api.engine.util.pathfinding.findPathNodeToNode end)
	out.fnType = okF and type(fn) or "error"
	if okF and fn ~= nil then
		local okM, mt = pcall(getmetatable, fn)
		out.mtType = okM and type(mt) or "error"
	end
	local function plain(v)
		if v == nil or type(v) == "number" then return v end
		return tostring(v)
	end
	out.bus = plain(enum("TransportMode.BUS"))
	out.tram = plain(enum("TransportMode.TRAM"))
	local okC, can = pcall(read.canFindPath)
	out.canFindPath = okC and can == true
	return out
end

-- The vehicle nodes of every terminal of a station group (all its
-- stations), up to PATH_NODES: where a vehicle stops there, each side of
-- a street stop its own (the base game's search starts and ends at them).
-- Copies (copyNode), as every read of them below. {} when nothing is read.
function read.stopNodes(group)
	local out = {}
	local g = read.comp(group, "STATION_GROUP")
	if not g then return out end
	pcall(function()
		for _, station in ipairs(g.stations) do
			local st = read.comp(station, "STATION")
			if st then
				for _, t in ipairs(st.terminals) do
					if t.vehicleNodeId ~= nil and #out < read.PATH_NODES then out[#out + 1] = copyNode(t.vehicleNodeId) end
				end
			end
		end
	end)
	return out
end

-- The platforms of a station group as { {node (the terminal's
-- vehicleNodeId), station, terminal (0-based: Line.Stop's)} }, in the
-- order of read.stopNodes (spec 4.5 5b, 8: paths' depart and arrive say
-- the station and terminal a BHP leg left and reached). {} when the group
-- does not read. Main thread.
function read.stopPlatforms(group)
	local out = {}
	local g = read.comp(group, "STATION_GROUP")
	if not g then return out end
	pcall(function()
		for si, station in ipairs(g.stations) do
			local st = read.comp(station, "STATION")
			if st then
				for ti, t in ipairs(st.terminals) do
					if t.vehicleNodeId ~= nil and #out < read.PATH_NODES then
						local node = copyNode(t.vehicleNodeId)
						if node then out[#out + 1] = { node = node, station = si - 1, terminal = ti - 1 } end
					end
				end
			end
		end
	end)
	return out
end

-- The transport modes of a terminal as a set of numbers ({ [3] = true }):
-- its own transportModes joined with stationGroupSystem.getCarriers' for
-- that one terminal (as game_build's terminalModes, which the build's
-- alternatives go by; a tram platform's own transportModes have not been
-- read in a game, so either source saying TRAM is taken). nil when neither
-- reads.
function read.terminalModes(t, group, station, terminal)
	local out, any = {}, false
	pcall(function()
		for k, on in pairs(t.transportModes) do
			local n = tonumber(tostring(k))
			if n and (on == true or on == 1) then out[n], any = true, true end
		end
	end)
	pcall(function()
		local r = api.engine.system.stationGroupSystem.getCarriers(group, station, terminal)
		for _, m in ipairs(r[2]) do
			local n = tonumber(tostring(m))
			if n then out[n], any = true, true end
		end
	end)
	return any and out or nil
end

-- The platforms of a station group a vehicle of kind ("bus", "tram") may
-- stop at (spec 5.8: the candidates of a stop's platform; a train
-- station's platforms are not asked): read.stopPlatforms' entries whose
-- terminal takes passengers and one of the kind's modes (BUS; TRAM or
-- ELECTRIC_TRAM). A terminal whose modes or passengers do not read is
-- kept (as a platform of before: nothing left out for want of a read).
-- {} when the group does not read. Main thread.
function read.kindPlatforms(group, kind)
	local out = {}
	local want = {}
	pcall(function()
		local TM = api.type.enum.TransportMode
		local names = kind == "tram" and { "TRAM", "ELECTRIC_TRAM" } or { "BUS" }
		for _, name in ipairs(names) do
			local n = tonumber(tostring(TM[name]))
			if n then want[#want + 1] = n end
		end
	end)
	local g = read.comp(group, "STATION_GROUP")
	if not g then return out end
	pcall(function()
		for si, station in ipairs(g.stations) do
			local st = read.comp(station, "STATION")
			if st then
				for ti, t in ipairs(st.terminals) do
					if t.vehicleNodeId ~= nil and #out < read.PATH_NODES then
						local pax = nil
						pcall(function() pax = t.passengersLoad == true or t.passengersUnload == true end)
						local modes = #want > 0 and read.terminalModes(t, group, si - 1, ti - 1) or nil
						local fits = modes == nil
						for _, n in ipairs(want) do if modes and modes[n] then fits = true end end
						if fits and pax ~= false then
							local node = copyNode(t.vehicleNodeId)
							if node then out[#out + 1] = { node = node, station = si - 1, terminal = ti - 1 } end
						end
					end
				end
			end
		end
	end)
	return out
end

-- A path search slower than this (ms) is logged, each time: the window
-- asks one per leg of each line [推測: a few ms in a town].
read.PATH_SLOW_MS = 50

local function plainStep(step)
	local edge = step.edgeId
	if edge == nil then edge = step[1] end
	local dir = step.dir
	if dir == nil then dir = step[2] end
	return { entity = tonumber(edge.entity), index = tonumber(edge.index), dir = dir == true or dir == 1 }
end

-- The lane a step runs on: its entity's TRANSPORT_NETWORK edge (index + 1),
-- whose geometry is the street's middle moved geometry.params.offset metres
-- to the left of its own direction (pos[1] -> pos[2]) [計測: 2026-11-30,
-- St Mary Cray: the street lanes read offset -2, the nodes' 0, and a
-- street lane's end moved so meets its next lane's start]. Puts off and
-- ax, ay (that direction) on the step when the lane is off the middle
-- (roads.laneSide); nothing when it cannot be read.
-- tns: the components read in this path, by entity (a street split by a
-- stop's node comes as several steps: read once).
local function laneOf(st, tns)
	pcall(function()
		local tn = tns[st.entity]
		if tn == nil then
			tn = read.comp(st.entity, "TRANSPORT_NETWORK") or false
			tns[st.entity] = tn
		end
		-- its length (m: EdgeGeometry.length; spec 5.8: a Vanilla group's
		-- legs are weighed by the metres of the game's way)
		pcall(function()
			local len = tonumber(tn.edges[st.index + 1].geometry.length)
			if len and len == len and len >= 0 then st.len = len end
		end)
		local g = tn.edges[st.index + 1].geometry.params
		local off = tonumber(g.offset)
		if not off or off ~= off or math.abs(off) < 0.1 then return end
		local ax, ay = g.pos[2].x - g.pos[1].x, g.pos[2].y - g.pos[1].y
		if ax * ax + ay * ay < 1e-6 then ax, ay = g.tangent[1].x, g.tangent[1].y end
		st.off, st.ax, st.ay = off, tonumber(ax), tonumber(ay)
	end)
end

-- One step's lane read as read.findPath reads its steps' (laneOf): off,
-- ax, ay put on st when the lane is off the street's middle; st itself
-- (the waypoint's own lane of a built line's leg, model.gameLineLegs).
-- Main thread.
function read.laneOf(st)
	if type(st) == "table" then laneOf(st, {}) end
	return st
end

-- The base game's path from one of the nodes from to one of the nodes to
-- (NodeIds) for one transport mode ("BUS", "TRAM"): api.engine.util.
-- pathfinding.findPathNodeToNode(from, to, { mode }), the path a vehicle
-- of that mode takes (TRAM takes only streets with track) [計測:
-- 2026-11-30, Newent's tram line 126840: the way matched the trams'
-- MOVE_PATH; St Mary Cray's loop 43117: no U-turn at a stop]. Returns {
-- steps = { {entity, index, dir, off, ax, ay} } (each element's edgeId and
-- dir as plain values; off, ax, ay: its lane, laneOf; an edge inside a
-- station is no street and comes along too),
-- arrive = the node of to the path ends at (the last edge's conns that is
-- one of to; nil when not read), depart = the node of from it starts at
-- (the first edge's, the same way), ms = how long the search took, laneMs = reading the lanes, length
-- (m, the steps' lanes' EdgeGeometry.length summed; nil when none reads),
-- lenN (how many steps read one) }, false
-- when there is no path, nil when it cannot be asked. Main thread.
function read.findPath(from, to, modeName)
	local mode = enum("TransportMode." .. tostring(modeName))
	if mode == nil or type(from) ~= "table" or type(to) ~= "table" or #from == 0 or #to == 0 then return nil end
	-- real time inside one call: api.type.Clock (microseconds), as ui.lua's
	-- stopwatch; getApplicationTime may move only once a frame [推測], so
	-- the difference inside one join could stay 0
	local clock, t0 = nil, nil
	pcall(function()
		clock = api.type.Clock.new()
		t0 = clock:getTime()
	end)
	local ok, path = pcall(api.engine.util.pathfinding.findPathNodeToNode, from, to, { mode })
	read.lastFindPath = { ok = ok, mode = tostring(modeName),
		error = not ok and tostring(path):sub(1, read.PROBE_ERROR_CHARS) or nil }
	local ms = nil
	pcall(function() ms = (clock:getTime() - t0) / 1000 end)
	if type(ms) == "number" and ms >= read.PATH_SLOW_MS then read.slowNote("search " .. tostring(modeName), ms) end
	if not ok then
		read.log("findpath", "findPathNodeToNode: " .. tostring(path))
		return nil
	end
	if path == nil then return false end
	local steps = {}
	local okS = pcall(function()
		local n = #path
		for i = 1, n do steps[#steps + 1] = plainStep(path[i]) end
	end)
	if not okS then
		read.log("findpathsteps", "the path's edges not read")
		return nil
	end
	-- the lanes, timed apart from the search (ms stays the search's): a
	-- reading slower than PATH_SLOW_MS is logged too
	local tns, l0 = {}, nil
	pcall(function() l0 = clock:getTime() end)
	for _, st in ipairs(steps) do laneOf(st, tns) end
	local laneMs = nil
	pcall(function() laneMs = (clock:getTime() - l0) / 1000 end)
	if type(laneMs) == "number" and laneMs >= read.PATH_SLOW_MS then read.slowNote("lanes " .. tostring(modeName), laneMs) end
	if #steps == 0 then return false end
	local want = {}
	for _, n in ipairs(to) do
		local k = read.nodeKey(n)
		if k then want[k] = n end
	end
	local arrive = nil
	pcall(function()
		local last = steps[#steps]
		local tn = read.comp(last.entity, "TRANSPORT_NETWORK")
		local e = tn.edges[last.index + 1]
		for _, c in ipairs({ e.conns[1], e.conns[2] }) do
			local k = read.nodeKey(c)
			if k and want[k] then arrive = want[k] end
		end
	end)
	-- the node of from it starts at, as arrive (which of a stop's platforms
	-- a search given all of them leaves)
	local depart = nil
	local starts = {}
	for _, n in ipairs(from) do
		local k = read.nodeKey(n)
		if k then starts[k] = n end
	end
	pcall(function()
		local first = steps[1]
		local tn = tns[first.entity] or read.comp(first.entity, "TRANSPORT_NETWORK")
		local e = tn.edges[first.index + 1]
		for _, c in ipairs({ e.conns[1], e.conns[2] }) do
			local k = read.nodeKey(c)
			if k and starts[k] and depart == nil then depart = starts[k] end
		end
	end)
	-- the way's metres (spec 5.8): its steps' lanes' lengths summed; nil
	-- when none reads (lenN: how many steps had one)
	local length, lenN = 0, 0
	for _, st in ipairs(steps) do
		if type(st.len) == "number" then length, lenN = length + st.len, lenN + 1 end
	end
	return { steps = steps, arrive = arrive, depart = depart, ms = ms, laneMs = laneMs,
		length = lenN > 0 and length or nil, lenN = lenN }
end

-- The lanes of one TRANSPORT_NETWORK component that take buses (its
-- edges whose transportModes has BUS: the userdata is keyed by the enum's
-- value itself, from 0 [計測]), as plain numbers:
-- { index (0-based, EdgeId's), fromE, fromI, toE,
-- toI (conns[1], conns[2]), length (geometry.length), speed (speedLimit),
-- curve (curveSpeedLimit), offset (geometry.params.offset), forward
-- (forwardOnly) }. A lane whose conns do not read comes with no ends
-- (lanes.build counts it bad); a value that does not read is nil. nil when
-- the edges cannot be walked.
-- tram ({ TRAM, CAR, TRUCK }, the enum's values: a town with a tram group,
-- spec 5.7 7, 11.44): the lanes trams or road vehicles take come too, each
-- with bus, road (BUS, CAR or TRUCK) and tram (TRAM) true or false, and
-- ends (ends true: a street's) x0, y0, x1, y1, the lane's two ends (its
-- geometry's moved offset to its left): how long a turn no road vehicle
-- has would be. nil: the BUS lanes alone, as they always were read.
local function busLanes(tn, bus, tram, ends)
	local out = {}
	local function has(m, mode)
		if mode == nil then return false end
		local ok, on = pcall(function() return m[mode] end)
		return ok and (on == true or on == 1)
	end
	local ok = pcall(function()
		for k = 1, #tn.edges do
			pcall(function()
				local te = tn.edges[k]
				local m = te.transportModes
				local isBus, isTram, isRoad = has(m, bus), false, true
				if tram then
					isTram = has(m, tram.TRAM)
					isRoad = isBus or has(m, tram.CAR) or has(m, tram.TRUCK)
				end
				if not isBus and not (tram and (isTram or isRoad)) then return end
				local l = { index = k - 1 }
				if tram then l.bus, l.road, l.tram = isBus, isRoad, isTram end
				out[#out + 1] = l
				pcall(function()
					local c1, c2 = te.conns[1], te.conns[2]
					l.fromE, l.fromI = tonumber(c1.entity), tonumber(c1.index)
					l.toE, l.toI = tonumber(c2.entity), tonumber(c2.index)
				end)
				pcall(function() l.length = tonumber(te.geometry.length) end)
				pcall(function() l.speed = tonumber(te.speedLimit) end)
				pcall(function() l.curve = tonumber(te.curveSpeedLimit) end)
				pcall(function() l.offset = tonumber(te.geometry.params.offset) end)
				pcall(function() l.forward = te.forwardOnly == true end)
				if tram and ends then
					pcall(function()
						local g = te.geometry.params
						local x0, y0 = xy(g.pos[1])
						local x1, y1 = xy(g.pos[2])
						local dx, dy = x1 - x0, y1 - y0
						local L = math.sqrt(dx * dx + dy * dy)
						local o = L > 0 and (l.offset or 0) / L or 0
						l.x0, l.y0, l.x1, l.y1 = x0 - dy * o, y0 + dx * o, x1 - dy * o, y1 + dx * o
					end)
				end
			end)
		end
	end)
	if not ok then return nil end
	return out
end

-- How many path searches readLanes may ask to find the parts of the
-- stations in one read [仮: a mouth's searches end at the first platform
-- whose way finds a part, so a terminal of 2 mouths asks 4 when found].
read.LANE_SEARCHES = 48

-- The entities a base game's path from one of the NodeIds from to one of
-- to (BUS) passes, in order; {} when there is none or it cannot be asked.
-- Straight to findPathNodeToNode, not read.findPath: the e2e's
-- pathProbe.lastCall, the slow searches' line and the findpath warn stay
-- the ways' own.
local function pathEntities(from, to, bus)
	local out = {}
	pcall(function()
		local path = api.engine.util.pathfinding.findPathNodeToNode(from, to, { bus })
		for i = 1, #path do
			local st = path[i]
			local edge = st.edgeId
			if edge == nil then edge = st[1] end
			out[#out + 1] = tonumber(edge.entity)
		end
	end)
	return out
end

-- The lanes of the lane graph (spec 5.7 1, lanes.lua), read from the
-- game: req = { streets = street edge ids, nodes = the junctions at their
-- ends, stations = station groups (the hub's bus terminal, the plan's
-- terminal stops; those of BHP groups first) }. Each entity's
-- TRANSPORT_NETWORK once (busLanes).
-- A station group's stations with a bus lane come with the parts that tie
-- their platforms to their mouths: entities with neither BASE_NODE nor
-- BASE_EDGE whose lanes run between the station's nodes
-- (an e2e's 31567, which getConstructionEntityForNode gives
-- -1 and no component lists [計測]). They are found as the base game's
-- way from each mouth (a frozen street of the station's construction with
-- a bus lane) to a platform of the station (a terminal's vehicleNodeId on
-- the station's own network) and back passes them; a mouth stops at the
-- first platform whose ways found one [推測: no game read yet; a station
-- whose parts are not found has only its own lanes, and a leg into it
-- falls back as one the graph cannot reach, spec 5.7 6]. A station with
-- no bus lane (a train station's in a group buses stop at too) asks
-- nothing. Returns { entities = { { entity, kind ("street", "node",
-- "station", "part"), lanes } }, failed = { entity } (no
-- TRANSPORT_NETWORK read: sorted), searches = path searches asked, capped
-- = true when LANE_SEARCHES stopped them }. Main thread (path searches).
-- req.trams true (a plan with a tram group, spec 5.7 7, 11.44): the lanes
-- trams take too (busLanes' tram), for lanes.tramGraph, and the entities
-- of a station group say so: group on a station's and a part's, mouth on
-- the frozen streets of its construction. A station only trams stop at is
-- looked through with TRAM.
function read.readLanes(req)
	local out = { entities = {}, failed = {}, searches = 0 }
	local bus = enum("TransportMode.BUS")
	if bus == nil then
		out.why = "no TransportMode.BUS"
		return out
	end
	req = type(req) == "table" and req or {}
	local tram = nil
	if req.trams == true then
		tram = { TRAM = enum("TransportMode.TRAM"), CAR = enum("TransportMode.CAR"), TRUCK = enum("TransportMode.TRUCK") }
		if tram.TRAM == nil then
			out.tramWhy = "no TransportMode.TRAM"
			tram = nil
		end
	end
	out.trams = tram ~= nil or nil
	local seen, got, ents = {}, {}, {}
	local function take(e, kind)
		if type(e) ~= "number" or seen[e] then return end
		seen[e] = true
		local tn = read.comp(e, "TRANSPORT_NETWORK")
		local list = tn and busLanes(tn, bus, tram, kind == "street") or nil
		if list == nil then
			out.failed[#out.failed + 1] = e
			return
		end
		got[e] = list
		ents[e] = { entity = e, kind = kind, lanes = list }
		out.entities[#out.entities + 1] = ents[e]
	end
	-- whose station group's an entity is (with req.trams only)
	local function tag(e, key, group)
		if tram and ents[e] then ents[e][key] = group end
	end
	-- whether buses drive a lane of the entity (else only trams do)
	local function buses(e)
		if not tram then return true end
		for _, l in ipairs(got[e] or {}) do if l.bus then return true end end
		return false
	end
	for _, e in ipairs(type(req.streets) == "table" and req.streets or {}) do take(e, "street") end
	for _, e in ipairs(type(req.nodes) == "table" and req.nodes or {}) do take(e, "node") end
	-- a part: no street piece (BASE_EDGE, BASE_NODE); true when e is one
	-- with lanes (taken now or by an earlier way)
	local parts = {}
	local group = nil
	local function part(e)
		if type(e) ~= "number" then return false end
		if parts[e] then return true end
		if seen[e] then return false end
		if read.comp(e, "BASE_EDGE") or read.comp(e, "BASE_NODE") then return false end
		take(e, "part")
		tag(e, "group", group)
		parts[e] = got[e] ~= nil
		return parts[e]
	end
	local function search(from, to, mode)
		if out.searches >= read.LANE_SEARCHES then
			out.capped = true
			return false
		end
		out.searches = out.searches + 1
		local found = false
		for _, e in ipairs(pathEntities(from, to, mode)) do
			if part(e) then found = true end
		end
		return found
	end
	for _, sg in ipairs(type(req.stations) == "table" and req.stations or {}) do
		group = sg
		local g = read.comp(group, "STATION_GROUP")
		local stations = {}
		if g then pcall(function() for _, s in ipairs(g.stations) do stations[#stations + 1] = s end end) end
		for _, s in ipairs(stations) do
			take(s, "station")
			tag(s, "group", group)
			if got[s] and #got[s] > 0 then
				local platforms = {}
				pcall(function()
					for _, t in ipairs(read.comp(s, "STATION").terminals) do
						local n = t.vehicleNodeId
						if n ~= nil and tonumber(n.entity) == s then platforms[#platforms + 1] = copyNode(n) end
					end
				end)
				local mouths = {}
				pcall(function()
					local con = api.engine.system.streetConnectorSystem.getConstructionEntityForStation(s)
					for _, e in ipairs(read.comp(con, "CONSTRUCTION").frozenEdges) do mouths[#mouths + 1] = e end
				end)
				for _, mouth in ipairs(mouths) do
					-- the station's own streets and their ends, should the
					-- town's read have left them out (a terminal off its circle)
					take(mouth, "street")
					tag(mouth, "mouth", group)
					if got[mouth] and #got[mouth] > 0 then
						local be = read.comp(mouth, "BASE_EDGE")
						if be then
							pcall(function()
								take(be.node0, "node")
								take(be.node1, "node")
							end)
						end
						local ends = networkNodes({ mouth }, read.PATH_NODES)
						if #ends > 0 then
							local mode = buses(s) and buses(mouth) and bus or tram.TRAM
							for _, p in ipairs(platforms) do
								local a = search(ends, { p }, mode)
								local b = search({ p }, ends, mode)
								if a or b or out.capped then break end
							end
						end
					end
				end
			end
		end
	end
	table.sort(out.failed)
	return out
end

function read.stationGroup(station)
	local ok, g = pcall(api.engine.system.stationGroupSystem.getStationGroup, station)
	if ok and type(g) == "number" and g >= 0 then return g end
	return nil
end

local function stationPosition(station)
	local st = read.comp(station, "STATION")
	if not st then return nil end
	local ok, p = pcall(function() return st.catchmentAreas[1].position end)
	if ok then return xy(p) end
	return nil
end
read.stationPosition = stationPosition

-- Adds the middles of a station's catchment areas to pts ({x, y, r} each:
-- r its radius, catchmentAreas[].radius; coverage.RADIUS when that is not
-- a positive number).
local function catchmentPoints(station, pts)
	local st = read.comp(station, "STATION")
	if not st then return pts end
	-- by index, as stationPosition reads [1] (a list the engine hands as
	-- userdata may not take ipairs [推測]); a point that cannot be read
	-- ends the list, and what was read so far counts
	pcall(function()
		local areas = st.catchmentAreas
		for i = 1, 64 do
			local a = areas[i]
			if a == nil then break end
			local x, y = xy(a.position)
			if x then
				local okR, r = pcall(function() return a.radius end)
				if not (okR and type(r) == "number" and r == r and r > 0 and r < math.huge) then r = coverage.RADIUS end
				pts[#pts + 1] = { x = x, y = y, r = r }
			end
		end
	end)
	return pts
end

-- Where the map draws a station's mark: the mean of all its catchment
-- points (geometry.centroid). stationPosition takes the first point only,
-- which sat at one end of a long train station (St Mary Cray 84227, three
-- points along it) and drew it on the terminal next to it. The hubs' and
-- the train stations' marks use this; the ways keep stationPosition
-- (the shown place only). A street stop has one point, so
-- both are the same there. nil when no point is read.
function read.stationCentre(station)
	if not read.comp(station, "STATION") then return nil end
	return geometry.centroid(catchmentPoints(station, {}))
end

-- Where a stop's mark and its ground circle are drawn (cx, cy; spec 11.5;
-- its range is counted through its areas, read.groupAreas): the mean of
-- the catchment areas' middles of every station of the group. A street stop with a platform on each side of the
-- street is a group of two stations about 12 m apart, each with its own
-- area [計測 2026-12-01: St Mary Cray 134552 = 54297 and 61394]; x, y
-- (stationPosition) is one of them. nil when no point is read.
function read.groupCentre(group)
	return geometry.centroid(read.groupAreas(group))
end

-- The catchment areas of every station of a group, as the game has them:
-- { {x, y, r}, ... } (position and radius; spec 11.5 追記). A street stop
-- has one per platform, 160 m; a bus station had two 50 m apart, 175 m
-- [計測 2026-12-01: St Mary Cray 77168]. {} when none is read.
function read.groupAreas(group)
	local sg = read.comp(group, "STATION_GROUP")
	if not sg then return {} end
	local pts = {}
	pcall(function()
		for _, st in ipairs(sg.stations or {}) do catchmentPoints(st, pts) end
	end)
	return pts
end

-- The platforms of a street stop, one per station of its group (a stop
-- with a platform each side of the street has two, one with a platform on
-- one side one): { {station, x, y, edge, ex0, ey0, ex1, ey1} }. x, y: the
-- middle of the station's BOUNDING_VOLUME (about 7.6 x 3.5-5.3 m, its
-- catchment area's middle within 2 m of it); edge: the street its first
-- terminal's vehicle node is on (terminals[1].vehicleNodeId.entity, read
-- on a one-sided stop too), ex0 .. ey1 that street's ends (BASE_EDGE
-- position0, position1) [計測 2026-12-02: St Mary Cray, spec 11.7]. The
-- map draws each as a rectangle along its street (geometry.platformRect).
-- A station whose box or street is not read is left out; {} when none is.
function read.stopBoxes(group)
	local sg = read.comp(group, "STATION_GROUP")
	if not sg then return {} end
	local out = {}
	pcall(function()
		for _, station in ipairs(sg.stations or {}) do
			local x, y = read.center(station)
			local st = read.comp(station, "STATION")
			local okE, edge = pcall(function() return st.terminals[1].vehicleNodeId.entity end)
			local be = okE and edge ~= nil and read.comp(edge, "BASE_EDGE") or nil
			local okP, p0, p1 = pcall(function() return be.position0, be.position1 end)
			local ex0, ey0 = xy(okP and p0 or nil)
			local ex1, ey1 = xy(okP and p1 or nil)
			if x and ex0 and ex1 then
				out[#out + 1] = { station = station, x = x, y = y, edge = type(edge) == "number" and edge or nil,
					ex0 = ex0, ey0 = ey0, ex1 = ex1, ey1 = ey1 }
			end
		end
	end)
	return out
end

-- What a stop placed in this window is now that it is in the game: { cx,
-- cy, areas, boxes } as read.stations has a street stop's (the mean of its
-- catchment areas, the areas, its platforms). The build sets them on the
-- stop it placed (game_build): with only x, y (one platform's area, about
-- 6 m off the street's middle) its mark and disc stood off the street
-- until the window was opened again (spec 11.7, the stop n5).
function read.placedStop(group)
	local areas = read.groupAreas(group)
	local cx, cy = geometry.centroid(areas)
	return { cx = cx, cy = cy, areas = #areas > 0 and areas or nil, boxes = read.stopBoxes(group) }
end

-- Where a station group is: the mean of its catchment areas as read.stations
-- has a stop's cx, cy, else its first station's place; nil when neither
-- reads. Raises nothing.
function read.groupCentre(group)
	local ok, x, y = pcall(function() return geometry.centroid(read.groupAreas(group)) end)
	if ok and x and y then return x, y end
	ok, x, y = pcall(read.groupPosition, group)
	if ok and x and y then return x, y end
	return nil
end

-- Whether buses can stop at the group (the line manager asks
-- stationGroupSystem.getCarriers the same way, Bus Line Tool notes).
function read.takesBuses(group)
	local carriers, modes = carriersOf(group)
	local bus, road = enum("TransportMode.BUS"), enum("Carrier.ROAD")
	if bus and modes[bus] then return true end
	if next(modes) == nil and road and carriers[road] then return true end
	return false
end

-- Whether trains stop at the group (its carriers hold RAIL), as
-- read.stations tells a train station: no stop the planner works with.
function read.takesTrains(group)
	local carriers = carriersOf(group)
	local rail = enum("Carrier.RAIL")
	return rail ~= nil and carriers[rail] == true
end

-- Whether trams can stop at the group: true or false, nil when the game
-- gives no modes (not known). A bus station (modular_terminal.con) takes
-- TRAM only when built with Tram Track "Yes" or "Electric", or given it
-- later with the Tram Track Tool (modules.script.lua: the terminals'
-- transportModes are BUS and TRUCK, TRAM from tramTrack 2, ELECTRIC_TRAM
-- from 3; isAffectedByToolFn, upgradeFn) [ソース].
function read.takesTrams(group)
	local _, modes = carriersOf(group)
	if next(modes) == nil then return nil end
	local tram, etram = enum("TransportMode.TRAM"), enum("TransportMode.ELECTRIC_TRAM")
	return (tram and modes[tram] or etram and modes[etram]) and true or false
end

-- Whether only trams stop at the group, of the vehicles the planner works
-- with (spec 11.75: the base game's Underground Stop, whose modes are TRAM
-- and ELECTRIC_TRAM alone [計測]): trams, no buses, and no train station
-- (one with tram platforms stays a train station).
function read.tramOnly(group)
	return read.takesTrams(group) == true and not read.takesBuses(group) and not read.takesTrains(group)
end

-- Whether the trams' stop at the group has the catenary: true with
-- ELECTRIC_TRAM in its modes, false with TRAM alone (a bus station built
-- or given Tram Track "Yes"), nil when it takes no trams or the game gives
-- no modes. A consist that needs the catenary cannot stop at a "Yes" one,
-- so the planner rebuilds it "Electric" first (spec 5.6, 11.12) [ソース:
-- modules.script.lua, TRAM from tramTrack 2, ELECTRIC_TRAM from 3].
function read.tramsWired(group)
	local _, modes = carriersOf(group)
	if next(modes) == nil then return nil end
	local tram, etram = enum("TransportMode.TRAM"), enum("TransportMode.ELECTRIC_TRAM")
	if etram and modes[etram] then return true end
	if tram and modes[tram] then return false end
	return nil
end

-- Whether the planner may rebuild a hub's station (its CONSTRUCTION) to
-- give it tram track (read.tramTrackConstruction). On: the bus station
-- that is the hub is given tram track with catenary when there are tram
-- lines; the stop of 2026-11-28 (BHP-14) did the
-- opposite and was taken back. A bus station with one platform can still jam
-- a tram and the buses (BHP-14, not solved). false stops the rebuild again:
-- such a hub then takes no trams and the player is told to make a street stop
-- the hub.
read.HUB_REBUILD = true

-- The construction of a station group that can be given tram track the
-- way the base game gives it: its construction script has the param
-- tramTrack (modular_terminal.con: param_util.makeTramTrackDefaultParam and
-- makeTramTrackElectricParam, 1 = No, 2 = Yes, 3 = Electric; the Tram Track
-- Tool sets it through upgradeFn, and the construction window's params
-- send the construction again with createProposalReplaceConstruction,
-- gui/construction/construction.tl) [ソース]. Returns the construction
-- entity, or nil and why: "nostation" (no station read), "noparam" (no
-- construction of the group's stations has the param: a train station, a
-- mod's station), "norebuild" (one has it, but read.HUB_REBUILD is off:
-- the one place that decides it; not met while it is on).
function read.tramTrackConstruction(group)
	local sg = read.comp(group, "STATION_GROUP")
	local stations = {}
	pcall(function()
		for _, st in ipairs(sg.stations or {}) do stations[#stations + 1] = st end
	end)
	if #stations == 0 then return nil, "nostation" end
	for _, st in ipairs(stations) do
		-- a street stop is an edge object on a town street: no construction
		-- of its own to rebuild
		if read.comp(st, "EDGE_OBJECT") == nil then
			local okC, con = pcall(api.engine.system.streetConnectorSystem.getConstructionEntityForStation, st)
			local c = okC and type(con) == "number" and con >= 0 and read.comp(con, "CONSTRUCTION") or nil
			local has = false
			if c then
				pcall(function()
					local id = api.res.constructionRep.find(c.fileName)
					local desc = id and id >= 0 and api.res.constructionRep.get(id) or nil
					for _, p in ipairs(desc and desc.params or {}) do
						if p.key == "tramTrack" then has = true end
					end
				end)
			end
			if has then
				if not read.HUB_REBUILD then return nil, "norebuild" end
				return con
			end
		end
	end
	return nil, "noparam"
end

-- What a line carries: "passengers" (also with cargo), "cargo", or nil
-- when nothing is known (no vehicles yet, or the filter cannot be asked).
-- The line manager's filter (api.engine.util.line.filterLineCapacity
-- (showCargo, showPassenger, line), the set and the unset capacities of the
-- line's vehicles; statistic_vehicles.tl mirrors it per vehicle) [ソース].
function read.lineLoad(line)
	local okV, vs = pcall(api.engine.system.transportVehicleSystem.getLineVehicles, line)
	if not okV or type(vs) ~= "table" or #vs == 0 then return nil end
	local okP, pax = pcall(api.engine.util.line.filterLineCapacity, false, true, line)
	if not okP or type(pax) ~= "boolean" then return nil end
	if pax then return "passengers" end
	local okC, cargo = pcall(api.engine.util.line.filterLineCapacity, true, false, line)
	if okC and cargo == true then return "cargo" end
	return nil
end

-- Whether every station of the group is a cargo station and none a
-- passenger one (statistics_react_util.getStationGroupType asks
-- api.engine.util.station.isStationOfType(station, true / false) the same
-- way for its Cargo / Passenger / Mixed) [ソース]. false when anything
-- cannot be read.
function read.cargoStation(group)
	local sg = read.comp(group, "STATION_GROUP")
	local n, ok = 0, true
	pcall(function()
		for _, st in ipairs(sg and sg.stations or {}) do
			n = n + 1
			local okC, c = pcall(api.engine.util.station.isStationOfType, st, true)
			local okP, p = pcall(api.engine.util.station.isStationOfType, st, false)
			if not okC or not okP or c ~= true or p == true then ok = false end
		end
	end)
	return ok and n > 0
end

-- Whether a train station takes passengers: true when a station of its
-- group is a passenger station (api.engine.util.station.isStationOfType
-- (station, false), as base's passenger flow layer and the station window
-- tell a passenger station, layer_passenger_flow.tl, station_group.tl)
-- [ソース] or a passenger line stops there (read.stopLines); false when the
-- stations say cargo and no passenger line stops there; nil when nothing
-- could be read. The type comes first: a passenger station with no lines
-- yet (a new game) is a hub to be.
function read.passengerStation(group, loads)
	local sg = read.comp(group, "STATION_GROUP")
	local known, pax = false, false
	pcall(function()
		for _, st in ipairs(sg and sg.stations or {}) do
			local ok, p = pcall(api.engine.util.station.isStationOfType, st, false)
			if ok and type(p) == "boolean" then
				known = true
				if p then pax = true end
			end
		end
	end)
	if pax then return true end
	if read.stopLines(group, loads).passengers > 0 then return true end
	if known then return false end
	return nil
end

-- The lines that stop at a station group (any owner, as the station
-- window's list: lineSystem.getLinesForStationGroup) [ソース]: their names
-- in order, and how many carry passengers, cargo only, or nothing known
-- (read.lineLoad). loads: a cache { [line] = load or false } shared by the
-- stops of one read.
function read.stopLines(group, loads)
	loads = loads or {}
	local out = { names = {}, passengers = 0, cargo = 0, unknown = 0 }
	local ok, lines = pcall(api.engine.system.lineSystem.getLinesForStationGroup, group)
	if not ok or type(lines) ~= "table" then return out end
	pcall(function()
		for _, l in ipairs(lines) do
			if loads[l] == nil then loads[l] = read.lineLoad(l) or false end
			local load = loads[l]
			if load == "passengers" then out.passengers = out.passengers + 1
			elseif load == "cargo" then out.cargo = out.cargo + 1
			else out.unknown = out.unknown + 1 end
			out.names[#out.names + 1] = read.name(l)
		end
	end)
	table.sort(out.names)
	return out
end

-- How many lines stop at a station group, for what must not be done with a
-- stop in use (moved, deleted): the lines the game lists for the group and
-- for each of its stations (stations: their ids, nil read here), each once.
-- nil when any of it cannot be read: not known is not none.
function read.linesAt(group, stations)
	local set, n = {}, 0
	local function take(l)
		if type(l) ~= "number" then error("a line that is no number: " .. tostring(l)) end
		if not set[l] then set[l], n = true, n + 1 end
	end
	local ok = pcall(function()
		if stations == nil then
			stations = {}
			local list = read.comp(group, "STATION_GROUP").stations
			for i = 1, #list do stations[i] = list[i] end
		end
		local lines = api.engine.system.lineSystem.getLinesForStationGroup(group)
		for i = 1, #lines do take(lines[i]) end
		for _, st in ipairs(stations) do
			local stops = api.engine.system.lineSystem.getLineStopsForStation(st)
			for i = 1, #stops do take(stops[i][1]) end
		end
	end)
	return ok and n or nil
end

-- The street an edge object (a street stop's side, a STATION) is on, or nil
-- (a station building's, or not read).
function read.edgeOfObject(object)
	-- (not asked of an entity that is no more: an engine call that asserts
	-- is no error pcall takes)
	if not read.exists(object) or read.comp(object, "EDGE_OBJECT") == nil then return nil end
	local ok, e = pcall(function() return tonumber(api.engine.system.streetSystem.getEdgeForEdgeObject(object)) end)
	return ok and e and e >= 0 and e or nil
end

-- A node's lane connections and crosswalks (BASE_NODE_CONFIG), nil for a
-- node without them. Raises when it cannot be read: not read is not none.
function read.nodeConfig(node)
	return api.engine.getComponent(node, api.type.ComponentType.BASE_NODE_CONFIG)
end

-- A new record of the proposal's (SegmentAndEntity,
-- BaseNodeLaneConnectionAndEntity): both are right under api.type in the
-- builds 40444 and 40464 (type.d.tl); under api.type.Proposal only should a
-- later one move them. Raises with neither.
function read.newRecord(name)
	local ok, r = pcall(function() return api.type[name].new() end)
	if ok and r ~= nil then return r end
	return api.type.Proposal[name].new()
end

-- How many platforms a station group has: the terminals of its stations
-- (STATION.terminals, the count lineProblems flattens a line's stop
-- terminal with) [ソース]. 0 when nothing can be read.
function read.platforms(group)
	local n = 0
	pcall(function()
		local sg = read.comp(group, "STATION_GROUP")
		for _, st in ipairs(sg and sg.stations or {}) do
			local stc = read.comp(st, "STATION")
			n = n + (stc and #stc.terminals or 0)
		end
	end)
	return n
end

-- Whether a station building is an industry's own (a fishing ground's or an
-- oil platform's dock): its construction holds the industry. nil when the
-- construction does not read. Then the construction and its CONSTRUCTION.
local function industryStation(st)
	local okC, con = pcall(api.engine.system.streetConnectorSystem.getConstructionEntityForStation, st)
	local c = okC and type(con) == "number" and con >= 0 and read.comp(con, "CONSTRUCTION") or nil
	local okI, n = pcall(function() return #c.industries end)
	if not okI or type(n) ~= "number" then return nil end
	return n > 0, con, c
end

-- The station buildings of holder (a STATION_GROUP or a CONSTRUCTION: what
-- has stations) that say they take passengers (isStationOfType(station,
-- false)), an industry's docks too: their entities, whether every
-- building's type was read, and whether the list itself was. No street
-- stop: it stands on its street, which says nothing of the building's way
-- there.
local function paxTyped(holder)
	local out, whole = {}, true
	local ok = pcall(function()
		for _, st in ipairs(holder.stations) do
			if read.comp(st, "EDGE_OBJECT") == nil then
				local okP, p = pcall(api.engine.util.station.isStationOfType, st, false)
				if not okP or type(p) ~= "boolean" then whole = false
				elseif p then out[#out + 1] = st end
			end
		end
	end)
	return out, ok and whole, ok
end

-- The passenger stations whose links count for the group: those of its
-- buildings (constructions), whichever group they are in. An airport is one
-- building with two station groups, and only one of the two stations has the
-- links to the street [計測, build 40464]: asked by itself, the other group
-- would be on no road. Without the industries' own (their dock's road is no
-- way to the town's harbour beside it). Then what of the types and
-- constructions asked was not read, the first (UNREAD_TYPE, UNREAD_LIST; nil:
-- all read); a building whose stations do not read, or without the station
-- it was asked from, gives that station alone.
local UNREAD_TYPE = "a station's type or construction not read"
local UNREAD_LIST = "a building's list of stations not read"
local function paxStations(group)
	local typed, whole = paxTyped(read.comp(group, "STATION_GROUP"))
	local unread = not whole and UNREAD_TYPE or nil
	local out, have, buildings = {}, {}, {}
	local function add(st)
		if not have[st] then
			have[st] = true
			out[#out + 1] = st
		end
	end
	for _, st in ipairs(typed) do
		local industry, con, c = industryStation(st)
		if industry == nil then unread = unread or UNREAD_TYPE end
		if not industry then add(st) end
		if industry == false then
			local mates = buildings[con]
			if not mates then
				mates = {}
				buildings[con] = mates
				local list, all, listed = paxTyped(c)
				if not all then unread = unread or (listed and UNREAD_TYPE or UNREAD_LIST) end
				for _, mate in ipairs(list) do
					mates[mate] = true
					add(mate)
				end
			end
			if not mates[st] then unread = unread or UNREAD_LIST end
		end
	end
	return out, unread
end

-- The links (TpNetLink: the footpaths the game lays by itself between a
-- station building and the streets near it) of the stations in want ({
-- [entity] = true }): { count = { [entity] = how many }, edges = the map's
-- edges with links, broken = why a part of it did not read }, or nil and
-- why. In one read of the whole map's table, the read checked in the game:
-- joined harbours, train stations and airfields had 2 to 11 links, those off
-- the streets none [計測, build 40464]. Counted by the STATION entity: a
-- harbour's platforms' person nodes are another entity's and have none
-- [計測]. An empty table counts as not read, not as "no links": a map with
-- a town has some [推測].
function read.streetLinkMap(want)
	local ok, map = pcall(function() return api.engine.system.tpNetLinkSystem.getEdgeId2linkEntities() end)
	if not ok or map == nil then return nil, "getEdgeId2linkEntities failed: " .. tostring(map) end
	local out, seen = { count = {}, edges = 0 }, {}
	local okAll, err = pcall(function()
		for id, links in pairs(map) do
			out.edges = out.edges + 1
			local okE, errE = pcall(function()
				local e = id.entity
				if type(e) ~= "number" then error("an edge of " .. type(e)) end
				if not want[e] then return end
				local s = seen[e] or {}
				seen[e] = s
				-- (a link on two of the station's edges is one link)
				for i = 1, #links do
					if not s[links[i]] then
						s[links[i]] = true
						out.count[e] = (out.count[e] or 0) + 1
					end
				end
			end)
			if not okE then out.broken = tostring(errE) end
		end
	end)
	if not okAll then out.broken = tostring(err) end
	if out.edges == 0 then return nil, out.broken or "getEdgeId2linkEntities gave none" end
	return out
end

-- How many links to the streets the passenger stations of the group's
-- buildings have together (paxStations, spec 11.81): 0 = on no road; nil
-- and why = not known, which counts as linked: "nopax" for a group with no
-- passenger station (cargo stations have none even right beside a street
-- [計測]), else what did not read (a 0 is only one when everything read).
-- map: read.streetLinkMap's, read here when nil. It says that the
-- station's footpath meets a street, not that the street goes on to the
-- town.
function read.streetLinks(group, map)
	local stations, unread = paxStations(group)
	if #stations == 0 then return nil, unread or "nopax" end
	if map == nil then
		local want, why = {}, nil
		for _, st in ipairs(stations) do want[st] = true end
		map, why = read.streetLinkMap(want)
		if not map then return nil, why end
	end
	local n = 0
	for _, st in ipairs(stations) do n = n + (map.count[st] or 0) end
	if n == 0 and unread then return nil, unread end
	if n == 0 and map.broken then return nil, map.broken end
	return n
end

-- Sets apart = true on the entries of list (read.stations' train stations
-- and ports) whose stations are on no road. Returns what the read took and
-- found, for the open's record: { ms, stations (asked), links, edges (the
-- map's), apart, unread }, nil with nothing to ask. One line for all that
-- are not known.
local function markApart(list)
	if #list == 0 then return nil end
	local watch = read.stopwatch()
	local want, any = {}, false
	for _, e in ipairs(list) do
		for _, st in ipairs((paxStations(e.id))) do want[st], any = true, true end
	end
	local map, whyMap = nil, nil
	if any then map, whyMap = read.streetLinkMap(want) end
	local info = { stations = #list, links = 0, edges = map and map.edges or nil, apart = 0, unread = 0 }
	local groups, why, failed = {}, nil, false
	for _, e in ipairs(list) do
		local n, whyN = read.streetLinks(e.id, map or { count = {}, broken = whyMap or "no passenger station" })
		if n == nil then
			info.unread = info.unread + 1
			groups[#groups + 1] = e.id
			if whyN ~= "nopax" then failed, why = true, whyN end
		else
			info.links = info.links + n
			if n == 0 then
				e.apart = true
				info.apart = info.apart + 1
			end
		end
	end
	local ms = watch()
	info.ms = ms and math.floor(ms * 10 + 0.5) / 10 or nil
	if #groups > 0 then
		read.log("streetlinks", "stations whose road links are not known, taken as linked: " .. table.concat(groups, ",")
			.. " (" .. tostring(why or "no passenger station") .. ")", failed and "warn" or "info",
			{ what = "reading the stations' links to the streets", groups = groups, got = why or "nopax" })
	end
	return info
end

-- The building of a harbour's or an airport's group its mark stands for:
-- the first of its passenger stations that is no street stop's and no
-- industry's (an industry's own dock says it takes passengers too [計測]),
-- and its construction. nil when there is none (a cargo harbour a passenger
-- line or a street stop makes a passenger group: no passenger building to
-- mark) or its construction does not read.
local function portStation(group)
	for _, st in ipairs((paxTyped(read.comp(group, "STATION_GROUP")))) do
		local industry, con = industryStation(st)
		if industry == false and stationPosition(st) then return st, con end
	end
	return nil
end

-- The ports (sorted by id) with one for each building and kind: the first,
-- so the smallest id's. An airport has two station groups and would have
-- two marks on one building. building: { [port] = its construction }.
local function onePerBuilding(ports, building)
	local out, met = {}, {}
	for _, p in ipairs(ports) do
		local key = p.kind .. building[p]
		if not met[key] then
			met[key] = true
			out[#out + 1] = p
		end
	end
	return out
end

-- The town's own stations (stationSystem.getStations), as { [station group]
-- = true } and the list of the stations; nil and why when they cannot be
-- read. The open's townGroups, read again for a line changed since then that
-- stops at none of them (linewatch.lua).
function read.townGroups(town)
	local ok, st = pcall(api.engine.system.stationSystem.getStations, town)
	if not ok or type(st) ~= "table" then return nil, "getStations gave " .. (ok and type(st) or tostring(st)) end
	local own, list = {}, {}
	for _, s in ipairs(st) do
		list[#list + 1] = s
		local g = read.stationGroup(s)
		if g then own[g] = true end
	end
	return own, list
end

-- Stations of the town (or near it): the town's street stops, the hub
-- candidates (train stations and bus stations) and the ports.
--   returns stops = { {id = "g<group>", entity = group, x, y, cx, cy (where
--                      its mark is drawn, read.groupCentre), areas (the
--                      circles its range is counted through,
--                      read.groupAreas), name, lines =
--                      the names of the lines stopping there, cargo = true
--                      when only cargo stops there (present.cargoOnly),
--                      terminal = true for a bus station (also a hub
--                      candidate below) with mx, my as there, tramOnly =
--                      true for one only trams stop at (read.tramOnly;
--                      terminal too when it is a station building, but no
--                      hub candidate, spec 11.75)} },
--           hubs  = { {id = group, x, y, mx, my = where the map draws its
--                      mark (read.stationCentre; x, y: stationPosition, what
--                      the window works with), name, kind = "rail"|"bus", busReady,
--                      tramReady = read.takesTrams, tramUpgrade = whether
--                      a bus station without tram track can be given it
--                      (read.tramTrackConstruction), tramNoRebuild = it
--                      could, but read.HUB_REBUILD is off, tramWired =
--                      read.tramsWired for one that takes trams (false:
--                      tram track without the catenary; tramUpgrade then
--                      says whether it can be rebuilt with it), cargo = true
--                      for a station that takes no passengers
--                      (read.passengerStation false): not a first hub,
--                      town = true for a station the game lists as the
--                      town's (stationSystem.getStations), platforms =
--                      read.platforms, lines = how many passenger lines
--                      stop there (read.stopLines): model.defaultHub
--                      chooses by these, apart = true for a passenger
--                      train station (no buses) on no road
--                      (read.streetLinks 0)} },
--           own   = { [station group] = true } of the stations the game
--                      lists as the town's (stationSystem.getStations):
--                      a line of the game is read as a group only when all
--                      its stops are the town's (model.readGroups: the
--                      town only)
--           ports = { {id = group, x, y, mx, my, name, kind = "harbour"
--                      (also one planes stop at too) | "airport" (airfields
--                      and heliports too), apart as above} } of the
--                      passenger harbours and airports neither buses, trams
--                      nor trains stop at, one for each building and kind
--                      (onePerBuilding; spec 11.81): marks of the map
--                      only. A list of its own, so nothing that goes
--                      through the hubs meets one
--           links = markApart's record, nil when none was asked
function read.stations(town, shape)
	-- (own: by station group, the group is what a hub is)
	local own, list = read.townGroups(town)
	own, list = own or {}, own and list or {}
	-- stations just outside the town's own list (a stop placed between two
	-- towns belongs to the other one) still count when they are in range
	local okO, near = pcall(api.engine.util.octree.findEntitiesInCircle, vec2(shape.x, shape.y),
		shape.radius + 150, ctype("STATION"))
	if okO and type(near) == "table" then
		for _, s in ipairs(near) do list[#list + 1] = s end
	end
	local stops, hubs, ports, seen, loads = {}, {}, {}, {}, {}
	-- the train stations and ports whose links to the streets are asked
	local ask = {}
	-- [port] = the construction its mark stands for (onePerBuilding)
	local building = {}
	local rail, water, air = enum("Carrier.RAIL"), enum("Carrier.WATER"), enum("Carrier.AIR")
	for _, s in ipairs(list) do
		local group = read.stationGroup(s)
		local x, y = stationPosition(s)
		if group and x and not seen[group] then
			seen[group] = true
			local isStreet = read.comp(s, "EDGE_OBJECT") ~= nil
			local carriers = carriersOf(group)
			local buses = read.takesBuses(group)
			local tramOnly = not buses and read.tramOnly(group) or nil
			-- nil for a station buses do not stop at (it gets a street stop)
			-- and for a train station (the bus station's tram track is what
			-- was read, model.hubNoTram)
			local trams = nil
			local upgrade, noRebuild, wired = nil, nil, nil
			if buses and not isStreet and not (rail and carriers[rail]) then trams = read.takesTrams(group) end
			if trams == true then wired = read.tramsWired(group) end
			if trams == false then
				local con, why = read.tramTrackConstruction(group)
				upgrade = con ~= nil
				noRebuild = why == "norebuild" or nil
			elseif wired == false then
				-- tram track without the catenary: whether it can be rebuilt
				-- with it (a consist that needs it, spec 11.12)
				upgrade = read.tramTrackConstruction(group) ~= nil
			end
			-- cx, cy: where the stop's mark and its ground circle are drawn
			-- (the mean of its areas, read.groupCentre); x, y where it is
			-- unread
			-- areas: the circles its range is counted through and its
			-- discs drawn (read.groupAreas); one of coverage.RADIUS at x, y
			-- when none is read
			local areas = read.groupAreas(group)
			local cx, cy = geometry.centroid(areas)
			if not cx then cx, cy = x, y end
			if #areas == 0 then areas = { { x = x, y = y, r = coverage.RADIUS } } end
			if isStreet and (buses or tramOnly) then
				local info = read.stopLines(group, loads)
				info.station = read.cargoStation(group)
				-- boxes: its platforms, drawn as rectangles (read.stopBoxes)
				stops[#stops + 1] = { id = "g" .. group, entity = group, x = x, y = y, cx = cx, cy = cy,
					areas = areas, boxes = read.stopBoxes(group), name = read.name(group), lines = info.names,
					cargo = present.cargoOnly(info) or nil, tramOnly = tramOnly }
			elseif not isStreet and tramOnly then
				-- a stop as a bus station's is (all alike but the hub), and
				-- no hub candidate: the bus groups' lines could not stop there
				local info = read.stopLines(group, loads)
				info.station = read.cargoStation(group)
				local mx, my = read.stationCentre(s)
				stops[#stops + 1] = { id = "g" .. group, entity = group, x = x, y = y, mx = mx, my = my,
					cx = cx, cy = cy, areas = areas, name = read.name(group), lines = info.names,
					cargo = present.cargoOnly(info) or nil, terminal = true, tramOnly = true }
			elseif not isStreet and (rail and carriers[rail] or buses) then
				local isRail = rail and carriers[rail] and true or false
				-- a freight station is no hub for buses (St Mary
				-- Cray's grain station, 3.4 km off the town's stops, was
				-- chosen over its passenger station); it stays in the list,
				-- so the player may still pick it on the lines tab
				-- a bus station that takes no passengers (a truck terminal)
				-- is no first hub either (the
				-- terminals and stations a hub is chosen from are the
				-- passenger ones)
				local pax = read.passengerStation(group, loads)
				local cargoOnly = pax == false or nil
				-- mx, my: where the map draws its mark (the station's middle);
				-- x, y stay what the window works with
				local mx, my = read.stationCentre(s)
				-- a terminal buses stop at is a stop like the street stops
				-- too (all alike but the hub): in the
				-- stops, drawn at its middle (mx, my) and worked with from x, y, only
				-- cargo's by the same test as a street stop (present.cargoOnly). It
				-- stays a hub candidate: the toolbar's list and the first hub choose
				-- from those
				if not isRail and buses then
					local info = read.stopLines(group, loads)
					info.station = read.cargoStation(group)
					stops[#stops + 1] = { id = "g" .. group, entity = group, x = x, y = y, mx = mx, my = my,
						cx = cx, cy = cy, areas = areas, name = read.name(group), lines = info.names,
						cargo = present.cargoOnly(info) or nil, terminal = true }
				end
				hubs[#hubs + 1] = { id = group, x = x, y = y, mx = mx, my = my, name = read.name(group),
					kind = isRail and "rail" or "bus", busReady = buses,
					tramReady = trams, tramUpgrade = upgrade, tramNoRebuild = noRebuild, tramWired = wired,
					cargo = cargoOnly,
					town = own[group] or nil, platforms = read.platforms(group),
					lines = read.stopLines(group, loads).passengers }
				-- (not a cargo one: it has no links even beside a street;
				-- not one buses stop at: its street is its own)
				if isRail and not buses and pax == true then ask[#ask + 1] = hubs[#hubs] end
			-- (trains asked again: a truck stop on the street met first comes
			-- here with its group's train station)
			elseif not buses and not (rail and carriers[rail]) and (water and carriers[water] or air and carriers[air]) then
				local st, con = nil, nil
				if read.passengerStation(group, loads) == true then st, con = portStation(group) end
				if st then
					local px, py = stationPosition(st)
					local mx, my = read.stationCentre(st)
					ports[#ports + 1] = { id = group, x = px, y = py, mx = mx, my = my, name = read.name(group),
						kind = water and carriers[water] and "harbour" or "airport" }
					building[ports[#ports]] = con
				end
			end
		end
	end
	table.sort(hubs, function(a, b)
		if a.kind ~= b.kind then return a.kind == "rail" end
		return a.id < b.id
	end)
	table.sort(ports, function(a, b) return a.id < b.id end)
	ports = onePerBuilding(ports, building)
	for _, p in ipairs(ports) do ask[#ask + 1] = p end
	return stops, hubs, own, ports, markApart(ask)
end

-- Whether a line carries passengers. The line manager's own filter
-- (util.d.tl filterLineCapacity(showCargo, showPassenger, line): the
-- configured and the unset capacities of the line's vehicles; the base GUI
-- calls it with the window's two filter buttons, gui.zip
-- line_vehicle_mgmt) with only passengers asked: a line that also carries
-- cargo counts. A line without vehicles yet says nothing about its load, so
-- it stays, and so does one the filter cannot be asked about.
function read.carriesPassengers(line)
	local okV, vs = pcall(api.engine.system.transportVehicleSystem.getLineVehicles, line)
	if not okV or type(vs) ~= "table" or #vs == 0 then return true end
	local ok, r = pcall(api.engine.util.line.filterLineCapacity, false, true, line)
	if ok and type(r) == "boolean" then return r end
	read.log("linecap", "filterLineCapacity not read: " .. tostring(r))
	return true
end

-- What carries a vehicle: "tram" (Carrier.TRAM), "bus" (Carrier.ROAD, and
-- a carrier that cannot be read, as read.vehicleKind), "other" (a train, a
-- ship, a plane).
function read.vehicleCarrier(v, tv)
	tv = tv or read.comp(v, "TRANSPORT_VEHICLE")
	local tram, road = enum("Carrier.TRAM"), enum("Carrier.ROAD")
	local ok, c = pcall(function() return tv.carrier end)
	if not ok or c == nil then return "bus" end
	-- by value or by name, as read.tramModels compares it
	if (tram ~= nil and c == tram) or c == "TRAM" or tostring(c) == "TRAM" then return "tram" end
	if (road ~= nil and c == road) or c == "ROAD" or tostring(c) == "ROAD" then return "bus" end
	if tram == nil or road == nil then return "bus" end
	return "other"
end

-- What decides whether a vehicle may be sold for the switch between buses and
-- trams (spec 11.87): { mine (the player's), passenger (it has seats), kind
-- ("bus", "tram", nil for any other carrier or one not read) }, nil when it is
-- no vehicle any more. Not read.vehicleCarrier: that one takes what it cannot
-- read for a bus, and a sale cannot be taken back.
function read.vehicleFacts(v)
	local tv = read.comp(v, "TRANSPORT_VEHICLE")
	if not tv then return nil end
	local out = { mine = false, passenger = false }
	-- (the line it is on, nil when that does not read)
	pcall(function() out.line = present.num(tv.line) end)
	local ok, c = pcall(function() return tv.carrier end)
	for kind, name in pairs({ bus = "ROAD", tram = "TRAM" }) do
		local value = enum("Carrier." .. name)
		if ok and c ~= nil and ((value ~= nil and c == value) or tostring(c) == name) then out.kind = kind end
	end
	local pax = read.passengerCargo()
	pcall(function() out.passenger = (present.num(tv.config.capacities[pax + 1]) or 0) > 0 end)
	pcall(function()
		-- (-1: the player not read, and what a vehicle of nobody may hold)
		local player = read.player()
		out.mine = player ~= -1 and read.comp(v, "PLAYER_OWNED").player == player
	end)
	return out
end

-- What the terminal a line stop is given takes: { bus = BUS, tram = TRAM
-- or ELECTRIC_TRAM } (stationGroupSystem.getCarriers for that terminal, as
-- read.takesTrams asks for the group), {} when the game gives no modes.
local function stopModes(group, station, terminal)
	local modes = {}
	local ok, r = pcall(api.engine.system.stationGroupSystem.getCarriers, group, station or -1, terminal or -1)
	if ok and type(r) == "table" then
		for _, m in ipairs(r[2] or {}) do modes[m] = true end
	end
	if next(modes) == nil then return {} end
	local bus, tram, etram = enum("TransportMode.BUS"), enum("TransportMode.TRAM"), enum("TransportMode.ELECTRIC_TRAM")
	return { bus = (bus and modes[bus]) and true or false,
		tram = ((tram and modes[tram]) or (etram and modes[etram])) and true or false }
end

-- (the planner button of a line window: what a stop of a line without
-- vehicles takes, as read.lines asks)
read.stopModes = stopModes

-- The vehicle nodes of a line stop: the vehicleNodeId of the terminal the
-- line gives it (STATION.terminals[terminal + 1]), every terminal's when
-- that one or its node is not read [推測: a tram that reaches another platform of the
-- stop reaches the stop]. {} when nothing is read.
local function terminalNodes(station, terminal)
	local out = {}
	local st = station and read.comp(station, "STATION")
	if not st then return out end
	pcall(function()
		local t = type(terminal) == "number" and st.terminals[terminal + 1] or nil
		if t and t.vehicleNodeId ~= nil then
			out[1] = copyNode(t.vehicleNodeId)
			if out[1] ~= nil then return end
		end
		for _, tt in ipairs(st.terminals) do
			if tt.vehicleNodeId ~= nil then out[#out + 1] = copyNode(tt.vehicleNodeId) end
		end
	end)
	return out
end

-- The vehicle nodes of each stop of a line, in its order: the terminal the
-- line gives the stop (LINE.stops[i]: stationGroup, station, terminal ->
-- STATION.terminals[terminal + 1].vehicleNodeId; terminalNodes, every
-- terminal's when that one is not read). nil when the entity is no line.
function read.lineNodes(line)
	local comp = read.comp(line, "LINE")
	if not comp then return nil end
	local out = {}
	local ok = pcall(function()
		for _, stop in ipairs(comp.stops) do
			local group = read.comp(stop.stationGroup, "STATION_GROUP")
			local station = group and group.stations[stop.station + 1]
			out[#out + 1] = terminalNodes(station, stop.terminal)
		end
	end)
	if not ok then return nil end
	return out
end

-- The colour of a line {r, g, b} (0..1; its COLOR component), nil when
-- not read.
function read.lineColor(line)
	local c = read.comp(line, "COLOR")
	local out = nil
	pcall(function() out = present.rgbOf(c.color) end)
	return out
end

-- The colours base's line window offers for a line (line_react_util.tl
-- LineColorPicker: line_colors.gres, then grayscale.gres), as { {r, g, b} }
-- (0..1); nil when neither could be read. Read on the main thread at the
-- window's open (model.open): the recipes only turn them into Vec3f.
read.LINE_COLOR_FILES = { "::/gui/line_vehicle_mgmt/line_colors.gres", "::/gui/main/grayscale.gres" }
function read.lineColorPalette()
	local out = {}
	for _, file in ipairs(read.LINE_COLOR_FILES) do
		pcall(function()
			local data = api.gui.genericRep.get(api.gui.genericRep.find(file)).data
			for _, c in ipairs(data) do
				local rgb = present.rgbOf(c)
				if rgb then out[#out + 1] = rgb end
			end
		end)
	end
	if #out == 0 then
		read.log("palette", "no line colours read (line_colors.gres, grayscale.gres)")
		return nil
	end
	return out
end

-- The player's passenger lines (read.carriesPassengers): { [line] = {name,
-- points = {{x, y, group}}, groups = every stop's station group in the
-- line's order (also one whose place is not read), color = read.lineColor,
-- veh = { bus, tram, other } its vehicles by carrier (read.vehicleCarrier),
-- stops = per stop what its terminal takes (stopModes; only for a line
-- without vehicles: a stop that takes neither makes it no bus or tram
-- line, present.lineMode), nodes = its stops' vehicle nodes (terminalNodes;
-- only for a line without vehicles: model.emptyMode looks for a tram depot
-- that reaches them)} }. The
-- map draws them as thin grey lines; the trucks' and goods trains' lines
-- are not the buses' business. model.readGroups makes groups of the
-- town's bus and tram lines among them.
function read.lines(player)
	local out = {}
	local ok, lines = pcall(api.engine.system.lineSystem.getLinesForPlayer, player)
	if not ok or type(lines) ~= "table" then return out end
	for _, l in ipairs(lines) do
		local comp = read.carriesPassengers(l) and read.comp(l, "LINE") or nil
		local points, groups, raw = {}, {}, {}
		local okS = comp and pcall(function()
			for _, stop in ipairs(comp.stops) do
				groups[#groups + 1] = stop.stationGroup
				local group = read.comp(stop.stationGroup, "STATION_GROUP")
				local station = group and group.stations[stop.station + 1]
				raw[#raw + 1] = { group = stop.stationGroup, station = stop.station, terminal = stop.terminal,
					entity = station }
				local x, y = stationPosition(station)
				if x then points[#points + 1] = { x = x, y = y, group = stop.stationGroup } end
			end
		end)
		if okS and #points > 0 then
			local veh = { bus = 0, tram = 0, other = 0 }
			local okV, vs = pcall(api.engine.system.transportVehicleSystem.getLineVehicles, l)
			for _, v in ipairs(okV and type(vs) == "table" and vs or {}) do
				local c = read.vehicleCarrier(v)
				veh[c] = veh[c] + 1
			end
			local stops, nodes = nil, nil
			if veh.bus + veh.tram + veh.other == 0 then
				stops, nodes = {}, {}
				for i, r in ipairs(raw) do
					stops[i] = stopModes(r.group, r.station, r.terminal)
					for _, n in ipairs(terminalNodes(r.entity, r.terminal)) do
						if #nodes < read.PATH_NODES then nodes[#nodes + 1] = n end
					end
				end
			end
			out[l] = { name = read.name(l), points = points, groups = groups, color = read.lineColor(l), veh = veh,
				stops = stops, nodes = nodes }
		end
	end
	return out
end

-- Whether read.lines would list the line now: it carries passengers
-- (read.carriesPassengers) and one of its stops' places is read. false for a
-- line that is gone.
function read.lineListed(line)
	local comp = read.carriesPassengers(line) and read.comp(line, "LINE") or nil
	if not comp then return false end
	for _, stop in ipairs(comp.stops) do
		local group = read.comp(stop.stationGroup, "STATION_GROUP")
		if stationPosition(group and group.stations[stop.station + 1]) then return true end
	end
	return false
end

local passengerId = nil
function read.passengerCargo()
	if passengerId == nil then
		local ok, id = pcall(api.res.cargoTypeRep.getPassengerCargoTypeId)
		passengerId = ok and id or 0
	end
	return passengerId
end

-- Whether a load config carries passengers: its cargoEntry.cargoTypeSet
-- holds the passenger cargo type (api.res.cargoTypeRep.forEachCargoType,
-- as remote_probe's models command reads it). false when the set cannot be
-- read: a seat count must not take a cargo load for passengers (BHP-7);
-- second, whether it was read.
local function carriesPassengers(entry, pax)
	local found = false
	local ok = pcall(function()
		local set = entry.cargoTypeSet
		if set == nil then error("no cargo types") end
		api.res.cargoTypeRep.forEachCargoType(set, function(id)
			if tonumber(id) == pax then found = true end
		end)
	end)
	return found, ok
end

-- Seats of a vehicle model: in each compartment the largest passenger
-- capacity of its load configs (a compartment carries one config at a
-- time, as the vehicle store adds it up), summed. Load configs for goods
-- count nothing: the e2e (BHP-7) found a horse tram car 4313 whose seven
-- places were all grain, coal and the like, chosen over the 6-seat car.
-- Second: false when none were found and something was not read, so 0 is not
-- "no passengers".
function read.modelCapacity(modelId)
	local pax = read.passengerCargo()
	local known = true
	local ok, cap = pcall(function()
		local tv = api.res.modelRep.get(modelId).metadata.transportVehicle
		local n = 0
		for _, c in ipairs(tv.compartments or {}) do
			local best = 0
			for _, lc in ipairs(c.loadConfigs or {}) do
				local e = lc.cargoEntry
				if e and type(e.capacity) == "number" then
					local carries, readable = carriesPassengers(e, pax)
					if carries then best = math.max(best, e.capacity) end
					known = known and readable
				end
			end
			n = n + best
		end
		return n
	end)
	if not ok then return 0, false end
	return cap, known or cap > 0
end

-- Every vehicle model with its metadata: fn(id, fileName, metadata).
-- Returns nil, or why the models could not be read: the walk failed, or
-- not one of them could be read (one warn). So "none on sale" is told from
-- "not read" (spec 11.59). Some unread among others are left out and noted
-- in the record only.
local function eachVehicleModel(fn)
	local n, unread, first = 0, 0, nil
	local function skip(name, what)
		unread = unread + 1
		first = first or (tostring(name) .. ": " .. tostring(what))
	end
	local ok, err = pcall(function()
		api.res.modelRep.forEachModelWithMetadata("transportVehicle", function(name)
			local okM, id = pcall(api.res.modelRep.find, name)
			if not okM or type(id) ~= "number" or id < 0 then return skip(name, id) end
			local okD, md = pcall(function() return api.res.modelRep.get(id).metadata end)
			if not okD or not md then return skip(name, md) end
			n = n + 1
			if not md.transportVehicle then return end
			fn(id, name, md)
		end)
	end)
	local why = nil
	if not ok then why = tostring(err) elseif n == 0 and unread > 0 then why = tostring(first) end
	if why then
		read.log("models", "vehicle models not read", "warn", { what = "reading the models on sale", n = unread, got = why })
	elseif unread > 0 then
		read.log("models:some", "some vehicle models not read", "info", { n = unread, got = first })
	end
	return why
end

local function yearsOf(md)
	local from, to = 0, 0
	pcall(function() from, to = md.availability.yearFrom or 0, md.availability.yearTo or 0 end)
	return from, to
end

local function titleOf(md, name)
	local title = name
	pcall(function() title = md.description.name or name end)
	return title
end

-- The noise score the vehicle store shows (metadata.emissions.noise.score
-- [ソース]); nil when not read.
local function noiseOf(md)
	local s = nil
	pcall(function() s = md.emissions.noise.score end)
	return type(s) == "number" and s or nil
end

-- false for a model the vehicle store does not list by itself: its
-- filterTags read and empty (vehicle_store_util.tl
-- depotMatchesVehicleFilterTags, the same in 40444 and 40464; a model with
-- multipleUnitOnly and no tags gets the empty list when loaded,
-- model_metadata_util.lua addFilterTags) [ソース]. Tags that cannot be read
-- keep the model.
local function inStore(tv)
	local n = nil
	pcall(function()
		local tags = tv.filterTags
		if type(tags) ~= "table" and type(tags) ~= "userdata" then return end
		local c = 0
		for _ in ipairs(tags) do c = c + 1 end
		n = c
	end)
	return n ~= 0
end

-- Buses on sale this year: { {id, name, capacity, from, noise} }, most seats
-- first, then the newest; and why the models could not be read (nil: they
-- were). Main thread only: it walks the model list.
function read.buses()
	local year = read.year()
	local out = {}
	local bus = enum("TransportMode.BUS")
	local why = eachVehicleModel(function(id, name, md)
		local isBus = false
		pcall(function()
			for _, m in pairs(md.transportVehicle.transportModes or {}) do
				if m == bus or m == "BUS" then isBus = true end
			end
		end)
		if not isBus or not inStore(md.transportVehicle) then return end
		local from, to = yearsOf(md)
		if (from == 0 or from <= year) and (to == 0 or to > year) then
			local cap = read.modelCapacity(id)
			if cap > 0 then
				out[#out + 1] = { id = id, name = titleOf(md, name), capacity = cap, from = from, noise = noiseOf(md) }
			end
		end
	end)
	table.sort(out, function(a, b)
		if a.capacity ~= b.capacity then return a.capacity > b.capacity end
		if a.from ~= b.from then return a.from > b.from end
		return a.id < b.id
	end)
	return out, why
end

-- Whether a tram model runs on ELECTRIC_TRAM alone, and whether it runs
-- on a street's tram lane: electricOnly: engineTransportModes has
-- ELECTRIC_TRAM and not TRAM (the base electric trams, halle.mdl; a horse
-- car lists both, double_horse.mdl) [ソース]. onRoad: false when
-- engineTransportModes lists modes but neither TRAM nor ELECTRIC_TRAM, so
-- the model cannot run on the tram lane of a street the planner lays (a
-- suspended monorail mod: carrier TRAM, ELECTRIC_TRAM_TRACK only) [ソース];
-- nil when the modes cannot be read or the list is empty.
local function tramModes(tv, TRAM, ETRAM)
	local function is(v, value, name) return v ~= nil and (v == value or v == name or tostring(v) == name) end
	local plain, wired, listed = false, false, false
	local okModes = pcall(function()
		for _, m in pairs(tv.engineTransportModes or {}) do
			listed = true
			if is(m, TRAM, "TRAM") then plain = true end
			if is(m, ETRAM, "ELECTRIC_TRAM") then wired = true end
		end
	end)
	-- only a list read to its end that lacks both says "not on a street";
	-- a list that cannot be read (or breaks off) keeps the model, as before
	-- and only when the enum names could be read: else a list of numbers
	-- would look like "neither" and every tram would drop out
	local onRoad = nil
	if plain or wired then onRoad = true
	elseif listed and okModes and (TRAM ~= nil or ETRAM ~= nil) then onRoad = false end
	return wired and not plain, onRoad
end

local function topSpeedOf(md)
	local top = nil
	pcall(function() top = md.landVehicle.topSpeed end)
	return type(top) == "number" and top or nil
end

-- The tram models as plain data for track.tramChoices: { {id, name,
-- capacity, from, to, tram, engines, horse, electricOnly, onRoad,
-- topSpeed, noise} }. tram: transportVehicle.carrier is TRAM; engines and horse
-- from landVehicle.engines (type HORSE); electricOnly and onRoad: tramModes.
-- One the store does not list by itself is left out (inStore).
-- Also why the models could not be read (nil: they were).
function read.tramModels()
	local out = {}
	local carrier = enum("Carrier.TRAM")
	local horse = enum("VehicleEngineType.HORSE")
	local TRAM, ETRAM = enum("TransportMode.TRAM"), enum("TransportMode.ELECTRIC_TRAM")
	local function is(v, value, name) return v ~= nil and (v == value or v == name or tostring(v) == name) end
	local why = eachVehicleModel(function(id, name, md)
		local tv = md.transportVehicle
		local okC, isTram = pcall(function() return is(tv.carrier, carrier, "TRAM") end)
		if not okC or not isTram or not inStore(tv) then return end
		local engines, isHorse = 0, false
		pcall(function()
			for _, e in ipairs(md.landVehicle.engines or {}) do
				engines = engines + 1
				if is(e.type, horse, "HORSE") then isHorse = true end
			end
		end)
		local electricOnly, onRoad = tramModes(tv, TRAM, ETRAM)
		local from, to = yearsOf(md)
		out[#out + 1] = { id = id, name = titleOf(md, name), capacity = read.modelCapacity(id), from = from, to = to,
			tram = true, engines = engines, horse = isHorse, electricOnly = electricOnly,
			onRoad = onRoad, topSpeed = topSpeedOf(md), noise = noiseOf(md) }
	end)
	return out, why
end

-- What the consist lists need of a model (consist.lua): { id, name,
-- capacity, topSpeed, electricOnly, onRoad, price, tram }, read once per
-- model while the game runs (a model's metadata does not change). The
-- price is metadata.cost.price, as the vehicle store shows a part's
-- (vehicle_store_window.tl 3786-3796) [ソース]; whether it is the price
-- with the difficulty applied (postRun scales it) [推測].
-- A model that cannot be read gives {} (consist.label shows its id).
local infoCache = {}
function read.modelInfo(id)
	if type(id) ~= "number" then return {} end
	if infoCache[id] then return infoCache[id] end
	local okD, md = pcall(function() return api.res.modelRep.get(id).metadata end)
	if not okD or type(md) ~= "table" and type(md) ~= "userdata" then
		read.log("modelinfo", "model " .. tostring(id) .. " not read: " .. tostring(md))
		return {}
	end
	local file = nil
	pcall(function() file = api.res.modelRep.getName(id) end)
	local cap, known = read.modelCapacity(id)
	-- (capacity nil: the seats were not read)
	local info = { id = id, name = titleOf(md, file), capacity = known and cap or nil, topSpeed = topSpeedOf(md) }
	pcall(function()
		local p = md.cost.price
		if type(p) == "number" then info.price = p end
	end)
	local tv = nil
	pcall(function() tv = md.transportVehicle end)
	local tram = enum("Carrier.TRAM")
	-- by value or by name, as read.tramModels compares it
	local okC, isTram = pcall(function()
		local c = tv and tv.carrier
		return c ~= nil and ((tram ~= nil and c == tram) or c == "TRAM" or tostring(c) == "TRAM")
	end)
	info.tram = okC and isTram or false
	if info.tram then
		info.electricOnly, info.onRoad = tramModes(tv, enum("TransportMode.TRAM"), enum("TransportMode.ELECTRIC_TRAM"))
	else
		info.electricOnly = false
	end
	-- (asked again next time when the seats were not read)
	if known then infoCache[id] = info end
	return info
end

-- The vehicles on the player's lines as consist.lua takes them: { entity,
-- line, kind, models, reversed, groups, mu, purchase } (models, reversed:
-- transportVehicleConfig.vehicles[i].part.modelId / .reversed; groups:
-- vehicleGroups; mu: muFileNames; purchase: the largest purchaseTime of
-- its parts; type.d.tl 1557-1569 [ソース]). Also { n, first }: how many
-- vehicles could not be read and the first error (state.consists.readErr).
function read.consistVehicles(player)
	local out, errs = {}, { n = 0 }
	local function fail(msg)
		errs.n = errs.n + 1
		if not errs.first then errs.first = msg end
	end
	local okL, lines = pcall(api.engine.system.lineSystem.getLinesForPlayer, player or read.player())
	if not okL or type(lines) ~= "table" then
		fail("getLinesForPlayer: " .. tostring(lines))
		return out, errs
	end
	for _, l in ipairs(lines) do
		local okV, vs = pcall(api.engine.system.transportVehicleSystem.getLineVehicles, l)
		if not okV or type(vs) ~= "table" then
			fail("getLineVehicles " .. tostring(l) .. ": " .. tostring(vs))
		else
			for _, v in ipairs(vs) do
				local tv = read.comp(v, "TRANSPORT_VEHICLE")
				local kind = read.vehicleCarrier(v, tv)
				-- trains, ships and aircraft: their configs are not read (the
				-- lists are of buses and trams; this runs every 10 s)
				if kind == "bus" or kind == "tram" then
					local rec = { entity = v, line = l, kind = kind, models = {}, reversed = {} }
					local ok, err = pcall(function()
						local cfg = tv.transportVehicleConfig
						local best = nil
						for i, part in ipairs(cfg.vehicles) do
							rec.models[i] = part.part.modelId
							rec.reversed[i] = part.part.reversed == true
							local t = part.purchaseTime
							if type(t) == "number" and (best == nil or t > best) then best = t end
						end
						rec.purchase = best
						local groups, mu = {}, {}
						pcall(function() for i, n in ipairs(cfg.vehicleGroups) do groups[i] = n end end)
						pcall(function() for i, f in ipairs(cfg.muFileNames) do mu[i] = f end end)
						rec.groups = #groups > 0 and groups or nil
						rec.mu = #mu > 0 and mu or nil
					end)
					if ok and #rec.models > 0 then
						out[#out + 1] = rec
					else
						fail("vehicle " .. tostring(v) .. ": " .. tostring(ok and "no parts" or err))
					end
				end
			end
		end
	end
	-- (the numbers in data, not in the text: a text that changes would be
	-- a new failure in diag on every read)
	if errs.n > 0 then
		read.log("consists", "vehicles not read", "warn", { what = "reading the line's vehicles", n = errs.n,
			got = tostring(errs.first) })
	end
	return out, errs
end

-- One vehicle just bought in base's store, all that is asked before it is
-- remembered and sold (spec 11.85): { entity, kind ("bus", "tram", "other"),
-- models, reversed, groups, mu (read.consistVehicles'), purchase, oldest
-- (the newest and the oldest part's purchase; both nil when one part's is
-- not read), player (its owner), line (-1: none), inDepot, value (what its
-- sale brings), err }. A field that does not read is nil, never a guess
-- (read.vehicleCarrier's "bus" is one): what is not known is not sold.
function read.boughtVehicle(v)
	local out = { entity = v, models = {}, reversed = {} }
	local tv = read.comp(v, "TRANSPORT_VEHICLE")
	if tv == nil then
		out.err = "no vehicle there"
		return out
	end
	local function get(fn)
		local ok, r = pcall(fn)
		if ok then return r end
		return nil
	end
	local tram, road = enum("Carrier.TRAM"), enum("Carrier.ROAD")
	local c = get(function() return tv.carrier end)
	if c ~= nil and tram ~= nil and road ~= nil then out.kind = c == tram and "tram" or c == road and "bus" or "other" end
	local ok, err = pcall(function()
		local cfg = tv.transportVehicleConfig
		local newest, oldest, all = nil, nil, true
		for i, part in ipairs(cfg.vehicles) do
			out.models[i] = part.part.modelId
			out.reversed[i] = part.part.reversed == true
			local t = part.purchaseTime
			if type(t) == "number" then
				newest, oldest = math.max(newest or t, t), math.min(oldest or t, t)
			else
				all = false
			end
		end
		if all then out.purchase, out.oldest = newest, oldest end
	end)
	if not ok then out.err = tostring(err) end
	local groups, mu = {}, {}
	pcall(function() for i, n in ipairs(tv.transportVehicleConfig.vehicleGroups) do groups[i] = n end end)
	pcall(function() for i, f in ipairs(tv.transportVehicleConfig.muFileNames) do mu[i] = f end end)
	out.groups, out.mu = #groups > 0 and groups or nil, #mu > 0 and mu or nil
	out.line = get(function() return tv.line end)
	local inDepot, state = enum("TransportVehicleState.IN_DEPOT"), get(function() return tv.state end)
	if inDepot ~= nil and state ~= nil then out.inDepot = state == inDepot end
	out.player = get(function() return read.comp(v, "PLAYER_OWNED").player end)
	local value = get(function() return api.engine.util.vehicle.getDepreciatedValue(v) end)
	out.value = type(value) == "number" and value or nil
	return out
end

-- A model's file name, nil when not read; and the model of a file name, nil
-- when the game has none (find gives -1 then [ソース]).
function read.modelFile(id)
	local ok, name = pcall(function() return api.res.modelRep.getName(id) end)
	return ok and type(name) == "string" and name ~= "" and name or nil
end
function read.modelId(file)
	if type(file) ~= "string" then return nil end
	local ok, id = pcall(function() return api.res.modelRep.find(file) end)
	return ok and type(id) == "number" and id >= 0 and id or nil
end

-- Trams on sale this year that the planner can buy (track.tramChoices), and
-- why the models could not be read (nil: they were). Main thread only.
function read.trams()
	local models, why = read.tramModels()
	return trackMod.tramChoices(models, read.year()), why
end

-- "tram" for a vehicle whose carrier is TRAM, else "bus" (also when the
-- carrier cannot be read). tv: its TRANSPORT_VEHICLE when read already.
function read.vehicleKind(v, tv)
	tv = tv or read.comp(v, "TRANSPORT_VEHICLE")
	local tram = enum("Carrier.TRAM")
	local ok, is = pcall(function() return tv ~= nil and tram ~= nil and tv.carrier == tram end)
	return (ok and is) and "tram" or "bus"
end

-- A vehicle's age as base's line manager and vehicle statistics show it
-- (line_vehicle_mgmt/vehicle_util.tl 36-51, 297-313 getAge [ソース, build
-- 40460]): api.engine.util.formatAge from the oldest part's purchaseTime
-- (the least of the consist's parts) to the game's time now. Returns the
-- text and that purchaseTime; nil when a value is not read (no part, no
-- game time, formatAge failed or gave no text).
function read.vehicleAge(tv, now)
	local purchase = nil
	pcall(function()
		for _, part in ipairs(tv.transportVehicleConfig.vehicles) do
			local t = present.num(part.purchaseTime)
			if t and (purchase == nil or t < purchase) then purchase = t end
		end
	end)
	if purchase == nil or type(now) ~= "number" then return nil, purchase end
	local ok, age = pcall(api.engine.util.formatAge, purchase, now)
	if not ok then
		read.log("vehage", "formatAge failed: " .. tostring(age), "warn", { purchase = purchase, now = now })
		return nil, purchase
	end
	if type(age) ~= "string" or age == "" then return nil, purchase end
	return age, purchase
end

-- base's vehicle_util (lifespan.UTIL), loaded at the first need (not
-- while the mod loads); nil when it cannot be. Its function is looked up in
-- the table at each call (lifespan.answer), so a wrapper put on it later
-- is asked too.
local vehicleUtil = nil
function read.vehicleUtil()
	if vehicleUtil == nil then
		local ok, u = pcall(function() return ug_require(lifespan.UTIL) end)
		vehicleUtil = (ok and type(u) == "table") and u or false
	end
	return vehicleUtil or nil
end

-- The lifespan's failures since the last read.lifeFailures() (spec 11.67
-- (d)): counted, not logged a vehicle (model.refreshLive logs them once a
-- read).
local lifeFails = { n = 0 }
function read.lifeFailures()
	local f = lifeFails
	lifeFails = { n = 0 }
	return f
end

-- A vehicle's age and lifespan as base's line window reads them (spec
-- 11.67 2; line_eow.script.tl LineTableCellAge, vehicle_util.tl 36-51
-- [ソース, 40444 and 40464 alike]) through lifespan.answer: { purchase,
-- lifespan (ms), age (formatAge from that purchase to now), reached,
-- share (the share run, "50%": base's toStringPercentPrecision, nil with
-- no lifespan or once reached), left (formatAge to its end, the same) }.
-- nil and why when the function, its answer or formatAge fails: the row
-- then keeps read.vehicleAge's text with no colour.
function read.vehicleLife(tv, now)
	if type(now) ~= "number" then return nil, "no game time" end
	local util = read.vehicleUtil()
	if not util then return nil, "vehicle_util not loaded" end
	local buy, life = lifespan.answer(util, tv)
	if not buy then return nil, life end
	local okA, age = pcall(api.engine.util.formatAge, buy, now)
	if not okA or type(age) ~= "string" or age == "" then return nil, "formatAge: " .. tostring(age) end
	local out = { purchase = buy, lifespan = life, age = age, reached = lifespan.reached(buy, life, now) }
	local share = lifespan.share(buy, life, now)
	if share and not out.reached then
		local okP, pct = pcall(function() return api.util.toStringPercentPrecision(share, 0) end)
		out.share = (okP and type(pct) == "string" and pct ~= "") and pct
			or string.format("%d%%", math.floor(share * 100 + 0.5))
		local okL, left = pcall(api.engine.util.formatAge, now, buy + life)
		out.left = (okL and type(left) == "string" and left ~= "") and left or nil
	end
	return out
end

-- The vehicles of a line with their passengers and seats, and each one's
-- age (read.vehicleAge: age, the text, and oldest, its oldest part's
-- purchaseTime; the vehicle list's rows). Not
-- "purchase": read.consistVehicles' purchase is the newest part's, which
-- consist.lua orders by. life (spec 11.67: the game shows the lifespan):
-- each one's read.vehicleLife too, as life, its age the text from it.
function read.lineVehicles(line, life)
	local out = {}
	local ok, list = pcall(api.engine.system.transportVehicleSystem.getLineVehicles, line)
	if not ok or type(list) ~= "table" then return out end
	local pax = read.passengerCargo()
	-- the game's time, once for the line's vehicles
	local now = (read.gameTime())
	for _, v in ipairs(list) do
		local okN, n = pcall(api.engine.system.simEntityAtVehicleSystem.getVehicleSimEntitiesCount, v)
		local cap, model, models = 0, nil, {}
		local age, oldest, info = nil, nil, nil
		local tv = read.comp(v, "TRANSPORT_VEHICLE")
		if tv then
			-- config.capacities is indexed by cargo type id + 1 [推測]
			pcall(function() cap = present.num(tv.config.capacities[pax + 1]) or 0 end)
			-- every part's model (the consist it runs, spec 3.7) and the first
			-- (the e2e checks which tram was bought)
			pcall(function()
				for i, part in ipairs(tv.transportVehicleConfig.vehicles) do models[i] = part.part.modelId end
			end)
			model = models[1]
			age, oldest = read.vehicleAge(tv, now)
			if life then
				local why
				info, why = read.vehicleLife(tv, now)
				if info then
					age = info.age
				else
					lifeFails.n = lifeFails.n + 1
					lifeFails.first = lifeFails.first or { vehicle = v, why = tostring(why) }
				end
			end
		end
		-- what selling it brings now, as the vehicle store's sell button reads
		-- it (vehicle_store_window.tl 3520-3525, util.d.tl 482) [ソース]
		local okW, value = pcall(api.engine.util.vehicle.getDepreciatedValue, v)
		-- a table per cargo type, not the integer of the tealdef (BHP-2)
		out[#out + 1] = { entity = v, name = read.name(v), passengers = okN and present.cargoCount(n, pax) or nil,
			capacity = cap, model = type(model) == "number" and model or nil, models = models, kind = read.vehicleKind(v, tv),
			value = okW and type(value) == "number" and value or nil, age = age, oldest = oldest, life = info }
	end
	return out
end

-- Where a station group is: its first station's place (for the hub's bus
-- stop, whose place the plan does not keep).
function read.groupPosition(group)
	local g = read.comp(group, "STATION_GROUP")
	if not g then return nil end
	local ok, station = pcall(function() return g.stations[1] end)
	if not ok then return nil end
	return stationPosition(station)
end

-- The stops of a line that its vehicles cannot reach, as the line manager
-- counts them (line_manager_panel / manager_window.tl: a stop with noPath,
-- noPathToAlternative, noPathFromAlternative, duplicateStop or
-- incompatibleStop in api.engine.util.line.getDetailedLineProblems). nil
-- when the game does not answer. Whether it answers for a line without
-- vehicles is not known [推測].
function read.lineProblems(line)
	if not read.comp(line, "LINE") then return nil end
	local ok, list = pcall(api.engine.util.line.getDetailedLineProblems, line)
	if not ok or type(list) ~= "table" then
		read.log("lineproblems", "getDetailedLineProblems not read: " .. tostring(list))
		return nil
	end
	local n = 0
	local okC = pcall(function()
		for _, segment in ipairs(list) do
			for _, stop in ipairs(segment) do
				if stop.noPath == true or stop.noPathToAlternative ~= nil or stop.noPathFromAlternative ~= nil
					or stop.duplicateStop == true or stop.incompatibleStop == true then
					n = n + 1
				end
			end
		end
	end)
	return okC and n or nil
end

-- The base game's problems of a line: its problems
-- (getDetailedLineProblems) and its stops read as plain data, the terminal
-- flattened over the group's stations as the line window does
-- (line_manager_panel.tl flattenTerminalIndex) [ソース], each stop's
-- station group too (group: the section's short rows name it by the stop
-- list's name, spec 6.1, 11.50). nil when the game does not answer.
local function lineProblemData(line)
	-- not asked of an entity that is no line (any more): the game asserts
	-- on it, every 2 s while the window is open [計測: BHP-19, entities
	-- 74061 and 74063, 270 assertions each in one session]
	if not read.comp(line, "LINE") then return nil end
	local ok, list = pcall(api.engine.util.line.getDetailedLineProblems, line)
	if not ok or type(list) ~= "table" then
		read.log("lineproblems", "getDetailedLineProblems not read: " .. tostring(list))
		return nil
	end
	local function alt(a)
		if a == nil then return nil end
		local okA, t = pcall(function() return a[1] end)
		return { okA and type(t) == "number" and t or 0 }
	end
	local problems = {}
	local okP = pcall(function()
		for i, segment in ipairs(list) do
			local seg = {}
			for j, st in ipairs(segment) do
				seg[j] = { noPath = st.noPath == true, duplicateStop = st.duplicateStop == true,
					incompatibleStop = st.incompatibleStop == true,
					noPathFromAlternative = alt(st.noPathFromAlternative), noPathToAlternative = alt(st.noPathToAlternative) }
			end
			problems[i] = seg
		end
	end)
	if not okP then return nil end
	local stops = {}
	local comp = read.comp(line, "LINE")
	pcall(function()
		for i, stop in ipairs(comp and comp.stops or {}) do
			local name = read.name(stop.stationGroup)
			if name == "?" then name = present.tr(_, "Station", "Station") end
			local flat = stop.terminal or 0
			pcall(function()
				local group = read.comp(stop.stationGroup, "STATION_GROUP")
				for k, station in ipairs(group.stations) do
					if k == stop.station + 1 then break end
					local stc = read.comp(station, "STATION")
					flat = flat + (stc and #stc.terminals or 0)
				end
			end)
			local waypoints = 0
			pcall(function() waypoints = #stop.waypoints end)
			stops[i] = { name = name, terminal = flat, waypoints = waypoints, group = stop.stationGroup }
		end
	end)
	return problems, stops
end

-- A line's problems for the section's short rows (spec 6.1, 11.50; model.
-- refreshLive, every 2 s): { legs (present.lineLegs: a row a stop's leg
-- with a problem), problemLegs (present.problemLegs: every leg, the
-- record's and state.warnings'), stops ({ name, group } in the line's
-- order) }; nil when the game does not answer (no line, the call failed).
function read.lineProblemInfo(line)
	local problems, stops = lineProblemData(line)
	if not problems then return nil end
	local plain = {}
	for i, st in ipairs(stops or {}) do plain[i] = { name = st.name, group = st.group } end
	return { legs = present.lineLegs(problems), problemLegs = present.problemLegs(problems, stops), stops = plain }
end

-- The legs of a line with a problem, from which stop to which
-- (present.problemLegs); nil when the game does not answer (BHP-67: the
-- build's "stops without a way" names them).
function read.problemLegs(line)
	local problems, stops = lineProblemData(line)
	if not problems then return nil end
	return present.problemLegs(problems, stops)
end

-- The line's name as the game has it now (the player may rename a line in
-- its line window), for the Line Manager button's tooltip. nil when the
-- entity is no line (any more; its id may be another entity's now, BHP-19)
-- or the name is empty or cannot be read: the button keeps its tooltip
-- without a name then (read.name's "?" would be shown as a name).
function read.lineName(line)
	if not read.comp(line, "LINE") then return nil end
	local ok, n = pcall(api.engine.util.getEntityName, line)
	if ok and type(n) == "string" and n:match("%S") then return n end
	return nil
end

-- A line's frequency in seconds, the value base's line window shows (spec
-- 11.39): line_util.calculateFrequencySeconds
-- (line_util.tl 1608-1611, build 40459), math.floor(1 / getMaxFrequency), 0
-- below 0.0001 (the window's "--"). The row writes the number itself ("{n}
-- 秒", 11.39 6: the seconds alone are narrower), so no format call. nil when
-- the entity is no line (any more, BHP-19: its id may be another
-- entity's) or the call fails: a failure is a warn (read.log: one stdout
-- line a Lua state) and the row shows no frequency, not the old estimate.
-- Main thread only (model.refreshLive, every 2 s), never in a recipe body.
function read.lineFrequency(line)
	if not read.comp(line, "LINE") then return nil end
	local ok, f = pcall(function() return api.engine.util.line.getMaxFrequency(line) end)
	if not ok or type(f) ~= "number" or f ~= f then
		read.log("linefrequency", "getMaxFrequency failed: " .. tostring(f), "warn", { line = line })
		return nil
	end
	if f < 0.0001 then return 0 end
	return math.floor(1.0 / f)
end

-- Where one waypoint is (geometry.waypointAt takes it): { entity, index
-- (its lane, 0-based), param, node0, node1, x0, y0, x1, y1 (the street's
-- ends as read.streets reads them), from, to (the lane's conns) }; only
-- what could be read (a street not read: its edgePos alone). nil when the
-- waypoint has no edgePos. ends: entity -> what its street gave, kept for
-- one read of the lines.
local function waypointPlace(w, ends)
	local ok, ent, idx, param = pcall(function()
		local ep = w.edgePos
		return ep.edgeId.entity, ep.edgeId.index, ep.param
	end)
	if not ok or type(ent) ~= "number" or type(idx) ~= "number" then return nil end
	local e = ends[ent]
	if e == nil then
		e = { lanes = {} }
		local edge = read.comp(ent, "BASE_EDGE")
		if edge then
			pcall(function()
				e.node0, e.node1 = edge.node0, edge.node1
				e.x0, e.y0 = xy(edge.position0)
				e.x1, e.y1 = xy(edge.position1)
			end)
		end
		local tn = read.comp(ent, "TRANSPORT_NETWORK")
		if tn then
			pcall(function()
				for i = 1, #tn.edges do
					pcall(function()
						local c = tn.edges[i].conns
						-- (the nodes' index too: the way through a waypoint
						-- is asked from node to node, spec 11.47 R7)
						e.lanes[i - 1] = { from = c[1].entity, to = c[2].entity,
							fromI = tonumber(c[1].index), toI = tonumber(c[2].index) }
					end)
				end
			end)
		end
		ends[ent] = e
	end
	local lane = e.lanes[idx] or {}
	return { entity = ent, index = idx, param = type(param) == "number" and param or nil,
		node0 = e.node0, node1 = e.node1, x0 = e.x0, y0 = e.y0, x1 = e.x1, y1 = e.y1, from = lane.from, to = lane.to,
		fromI = lane.fromI, toI = lane.toI }
end
read._waypointPlace = waypointPlace

-- A line stop's alternative terminals as plain values: { {station,
-- terminal} } (0-based, as Line.Stop's; one that does not read is left
-- out), {} when it has none, nil when the field does not read. # and an
-- index, as the game's lists allow.
local function stopAlternatives(stop)
	local ok, alts = pcall(function() return stop.alternativeTerminals end)
	if not ok or alts == nil then return nil end
	local okN, n = pcall(function() return #alts end)
	if not okN or type(n) ~= "number" then return nil end
	local out = {}
	for k = 1, n do
		pcall(function()
			local a = alts[k]
			local s, t = tonumber(a.station), tonumber(a.terminal)
			if s and t then out[#out + 1] = { station = s, terminal = t } end
		end)
	end
	return out
end

-- The stops of a line as the game has them now, in its order: { {group =
-- station group, station = its station's index there, terminal = the
-- terminal there (0-based; nil when not read), alternatives = its
-- alternative terminals (stopAlternatives: { {station, terminal} }, nil
-- when not read; the player sets both in the line manager's "Select
-- Terminals", spec 11.47: BHP reads them again, as a line read anew),
-- name, waypoints = how many waypoints follow the stop (nil when not
-- read), wps = each of them where it is (waypointPlace; a waypoint with
-- no edgePos is left out; nil when none were read), for the marks on the
-- map} }, or nil when the entity is no line (the
-- e2e's linestops command; BHP-58: a rewrite keeps the line manager's
-- waypoints).
-- ends: the streets read already (entity -> waypointPlace's), shared by
-- the lines read together; nil: this line's own.
function read.lineStops(line, ends)
	local comp = read.comp(line, "LINE")
	if not comp then return nil end
	ends = type(ends) == "table" and ends or {}
	local out = {}
	local ok = pcall(function()
		for _, stop in ipairs(comp.stops) do
			local okW, nW = pcall(function() return #stop.waypoints end)
			local n = okW and type(nW) == "number" and nW or nil
			local wps = nil
			if n and n > 0 then
				-- # and an index, as game_build reads a line's vectors
				wps = {}
				for k = 1, n do
					local okP, place = pcall(function() return waypointPlace(stop.waypoints[k], ends) end)
					if okP and place then wps[#wps + 1] = place end
				end
			end
			local okT, term = pcall(function() return stop.terminal end)
			out[#out + 1] = { group = stop.stationGroup, station = stop.station, name = read.name(stop.stationGroup),
				terminal = okT and tonumber(term) or nil, alternatives = stopAlternatives(stop),
				waypoints = n, wps = wps }
		end
	end)
	if not ok then return nil end
	return out
end

-- What a line's stops are kept by (model.gameKey: a terminal changed in the
-- line manager asks the ways again, spec 11.47 R3), read light: { {group,
-- station, terminal (nil when not read), wps = the waypoints after it as
-- "entity:index" of their edgePos, in order} }; nil when the entity is no
-- line or its stops do not read. No street is read (read.lineStops reads
-- each waypoint's street; this runs at every working out of the ways).
-- Main thread.
function read.lineTerminals(line)
	local comp = read.comp(line, "LINE")
	if not comp then return nil end
	local out = {}
	local ok = pcall(function()
		local n = #comp.stops
		for i = 1, n do
			local stop = comp.stops[i]
			local okT, term = pcall(function() return stop.terminal end)
			local wps = {}
			pcall(function()
				local list = stop.waypoints
				for k = 1, #list do
					pcall(function()
						local ep = list[k].edgePos
						local e, x = tonumber(ep.edgeId.entity), tonumber(ep.edgeId.index)
						if e and x then wps[#wps + 1] = e .. ":" .. x end
					end)
				end
			end)
			out[#out + 1] = { group = stop.stationGroup, station = stop.station, terminal = okT and tonumber(term) or nil,
				wps = wps }
		end
	end)
	if not ok then return nil end
	return out
end

-- The streets a line's waypoints are on (spec 11.28: the one-way streets
-- of a group's first line count them), each once in the line's order:
-- the entity of each waypoint's edgePos (a street's lanes are its own
-- transport network). {} when the entity is no line or nothing is read.
function read.lineWaypointStreets(line)
	local out, seen = {}, {}
	local comp = read.comp(line, "LINE")
	if not comp then return out end
	-- # and an index, as game_build reads a line's vectors (no ipairs on a
	-- userdata list)
	pcall(function()
		for i = 1, #comp.stops do
			pcall(function()
				local wps = comp.stops[i].waypoints
				for k = 1, #wps do
					local okE, e = pcall(function() return wps[k].edgePos.edgeId.entity end)
					if okE and type(e) == "number" and e >= 0 and not seen[e] then
						seen[e] = true
						out[#out + 1] = e
					end
				end
			end)
		end
	end)
	return out
end

-- The tram track on a street now (track.kindOf: "none", "plain",
-- "electric"), or nil when the edge is no street any more (laying track
-- makes a new edge between the same nodes). The e2e's paths command.
function read.edgeTrack(edge)
	local e = read.comp(edge, "BASE_EDGE")
	if not e or not read.comp(edge, "BASE_EDGE_STREET") then return nil end
	local _, _, _, kind = lanesOf(e)
	return kind
end

-- People waiting for the line at its stop (zero-based stop index).
function read.waiting(line, stopIndex)
	local ok, n = pcall(api.engine.system.simEntityAtTerminalSystem.getLineStopSimEntitiesCount,
		line, stopIndex, read.passengerCargo())
	if ok and type(n) == "number" then return n end
	return nil
end

------------------------------------------------------------------------
-- the occupancy record's reads (spec 11.40 S9; occgui.lua's env, one
-- vehicle or one line a call: the round counts each call's time)
------------------------------------------------------------------------

-- The player's lines: a list of ids. Raises when the list cannot be read,
-- so the round tells "not read" (nothing taken out) from an empty list.
function read.playerLines()
	local okP, p = pcall(api.engine.util.getPlayer)
	if not okP or type(p) ~= "number" then error("no player: " .. tostring(p)) end
	local lines = api.engine.system.lineSystem.getLinesForPlayer(p)
	if type(lines) ~= "table" and type(lines) ~= "userdata" then error("getLinesForPlayer gave " .. type(lines)) end
	local out = {}
	for _, l in ipairs(lines) do out[#out + 1] = l end
	return out
end

-- A line's stops as their station groups in the game's order (the
-- record's sig, occlog.sigOf). nil when the line is gone (no entity, or
-- one that is no LINE now); raises when it cannot be told, so a line
-- whose read failed is not taken for one gone (occrec: only a line read
-- as gone loses its record).
function read.lineSig(line)
	if not api.engine.entityExists(line) then return nil end
	local comp = api.engine.getComponent(line, api.type.ComponentType.LINE)
	if comp == nil then return nil end
	local out = {}
	for _, stop in ipairs(comp.stops) do out[#out + 1] = stop.stationGroup end
	return out
end

-- A line's vehicles: a list of ids. Raises when they cannot be read (the
-- round counts it as a failure of the line, not as a line with none).
function read.lineVehicleIds(line)
	local vs = api.engine.system.transportVehicleSystem.getLineVehicles(line)
	if type(vs) ~= "table" and type(vs) ~= "userdata" then error("getLineVehicles gave " .. type(vs)) end
	local out = {}
	for _, v in ipairs(vs) do out[#out + 1] = v end
	return out
end

-- the carriers' enum values, read once (read.vehicleCarrier reads them
-- each call; this runs for every vehicle a round)
local occCarriers = nil
local function occCarrier(tv)
	if occCarriers == nil then
		occCarriers = { tram = enum("Carrier.TRAM"), road = enum("Carrier.ROAD") }
	end
	local ok, c = pcall(function() return tv.carrier end)
	if not ok or c == nil then return "road" end
	if (occCarriers.tram ~= nil and c == occCarriers.tram) or tostring(c) == "TRAM" then return "tram" end
	if (occCarriers.road ~= nil and c == occCarriers.road) or tostring(c) == "ROAD" then return "road" end
	-- the enum not readable: not told apart, as read.vehicleCarrier
	if occCarriers.tram == nil or occCarriers.road == nil then return "road" end
	return "other"
end

-- TRANSPORT_VEHICLE.state as a number: 1 moving, 2 at a stop [計測; the
-- spike's gui.lua stateNumber]
local function stateNumber(s)
	if type(s) == "number" then return s end
	local ok, n = pcall(function()
		local e = api.type.TransportVehicleState
		if s == e.EN_ROUTE then return 1 end
		if s == e.AT_TERMINAL then return 2 end
		return nil
	end)
	if ok and n then return n end
	return tonumber(tostring(s))
end

-- The time of a vehicle's last departure: lineStopDepartures (a time per
-- stop of the line, 0 before the first departure there) at the stop it
-- came from, which is the Lua index stopIndex (stopIndex is 0-based and
-- heads for the next stop; at 0 it came from the last stop, the list's
-- last). Not lastLineStopDeparture: that one stayed 0 after departures on
-- 6 of 9 vehicles until their list was full, and was older than the
-- newest departure after (BHP-84) [計測]. nil
-- when not read.
local function lastDeparture(tv, stopIndex)
	local ok, d = pcall(function()
		local deps = tv.lineStopDepartures
		local n = #deps
		if n == 0 or type(stopIndex) ~= "number" then return nil end
		local i = stopIndex
		if i < 1 then i = n end
		if i > n then return nil end
		return deps[i]
	end)
	return ok and present.num(d) or nil
end

-- One vehicle as the round reads it: { state (1 moving, 2 at a stop),
-- stopIndex (0-based), dep (its last departure's time: lastDeparture),
-- cap (its passenger seats, config.capacities at the passenger cargo + 1,
-- as read.lineVehicles), carrier ("road", "tram", "other") }. nil when it
-- has no TRANSPORT_VEHICLE (sold since the list).
function read.occVehicle(v)
	local tv = api.engine.getComponent(v, api.type.ComponentType.TRANSPORT_VEHICLE)
	if tv == nil then return nil end
	local pax = read.passengerCargo()
	local okC, cap = pcall(function() return tv.config.capacities[pax + 1] end)
	local stopIndex = tv.stopIndex
	return { state = stateNumber(tv.state), stopIndex = stopIndex, dep = lastDeparture(tv, stopIndex),
		cap = okC and present.num(cap) or nil, carrier = occCarrier(tv) }
end

-- The passengers on a vehicle now (getVehicleSimEntitiesCount, a table per
-- cargo type: present.cargoCount). nil when not read.
function read.occPax(v)
	local n = api.engine.system.simEntityAtVehicleSystem.getVehicleSimEntitiesCount(v)
	return present.cargoCount(n, read.passengerCargo())
end

-- The game's time (GAME_TIME.gameTime, game ms) and a day's ms
-- (GAME_SPEED.millisPerDay; 0 with the calendar stopped). nil when not
-- read.
function read.gameTime()
	local okW, world = pcall(api.engine.util.getWorld)
	if not okW or type(world) ~= "number" then return nil end
	local gt = read.comp(world, "GAME_TIME")
	local gs = read.comp(world, "GAME_SPEED")
	local okT, now = false, nil
	if gt then okT, now = pcall(function() return gt.gameTime end) end
	local okD, day = false, nil
	if gs then okD, day = pcall(function() return gs.millisPerDay end) end
	return okT and present.num(now) or nil, okD and present.num(day) or nil
end

-- Whether the game is the map editor (api.gui.game.isMapEditor, or else the
-- mod params' isMapEditor: either one saying so is enough).
function read.isMapEditor()
	local okG, g = pcall(function() return api.gui.game.isMapEditor() end)
	if okG and g == true then return true end
	local okP, p = pcall(function() return api.engine.config.getModParams()[""].isMapEditor end)
	return okP and p == true
end

------------------------------------------------------------------------
-- clocks, the camera, the residents
------------------------------------------------------------------------

-- A stopwatch in ms of real time: api.type.Clock counts µs [計測];
-- os.clock is the process's CPU time on Linux.
-- Returns a function giving the ms since, or nil when no Clock is made.
function read.stopwatch()
	local ok, c = pcall(function() return api.type.Clock.new() end)
	local okT, t0 = false, nil
	if ok and c then okT, t0 = pcall(function() return c:getTime() end) end
	if not okT or type(t0) ~= "number" then return function() return nil end end
	return function()
		local okE, t1 = pcall(function() return c:getTime() end)
		return okE and type(t1) == "number" and (t1 - t0) / 1000 or nil
	end
end

-- The game's 3D camera over x, y (spec 11.29 3: the locate buttons; the
-- 3D map's camera goes there too, its height and angle kept):
-- the camera's data as it is, x and y replaced, the distance (z), the angle
-- (w) and the pitch (q) kept, sent with setCameraData (as IWB's dialog.lua
-- view.show). Main thread (a button's press). Returns { sent = { x, y }, read
-- = { x, y } (read back after), kept = { before = { z, w, q }, after = { z,
-- w, q } }, error (why the call failed; the rest as far as it went) }.
function read.moveCamera(x, y)
	local out = {}
	local ok, err = pcall(function()
		local cam = api.gui.camera
		local cd = cam.getCameraData()
		out.kept = { before = { z = cd.z, w = cd.w, q = cd.q } }
		cam.setCameraData(api.type.Vec5f.new(x, y, cd.z, cd.w, cd.q))
		out.sent = { x = x, y = y }
		local back = cam.getCameraData()
		out.read = { x = back.x, y = back.y }
		out.kept.after = { z = back.z, w = back.w, q = back.q }
	end)
	if not ok then out.error = tostring(err) end
	return out
end

-- The ground under a point of the screen (px): x, y; nil and why: "nohit"
-- (the sky, past the map), else what failed. Over water it is the sea bed's
-- [計測]. Main thread only.
function read.groundAt(px, py)
	local ok, x, y = pcall(function()
		local cam = api.gui.camera
		local p = cam.traceToTerrain(cam.screen2World(api.type.Vec3f.new(px, py, 0)),
			cam.screen2World(api.type.Vec3f.new(px, py, 1)), 0, 30)
		if p == nil then return nil, "nohit" end
		if p.x ~= p.x or p.y ~= p.y then return nil, "not a number" end
		return p.x, p.y
	end)
	if not ok then return nil, tostring(x) end
	return x, y
end

-- The screen's size (px) and the camera's distance (m): { w, h, z }, nil and
-- why. Main thread only.
function read.cameraView()
	local ok, v = pcall(function()
		local size = api.gui.camera.getSize()
		return { w = size.x, h = size.y, z = api.gui.camera.getCameraData().z }
	end)
	if not ok then return nil, tostring(v) end
	for _, k in ipairs({ "w", "h", "z" }) do
		if type(v[k]) ~= "number" then return nil, "no number for " .. k end
	end
	return v
end

-- Seconds of real time on one api.type.Clock (only differences mean
-- anything), nil when no Clock is made. Used rather than
-- api.util.getApplicationTime: that one is the main thread's only and
-- crashed the game called on react's worker threads [ソース＋計測],
-- and whether a mouse handler runs on the main thread is
-- not on record [推測]; a Clock is a value type the recipes make too.
local clock = nil
function read.clockNow()
	if clock == nil then
		local ok, c = pcall(function() return api.type.Clock.new() end)
		clock = ok and c or false
	end
	if not clock then return nil end
	local ok, t = pcall(function() return clock:getTime() end)
	if ok and type(t) == "number" then return t / 1e6 end
	return nil
end

-- The people living in each home, read in one call (spec 11.19):
-- simPersonSystem.getDestination2SpMap(), typed { [entity]
-- = { person, ... } }, "the list of people for every destination"
-- [ソース: api/tealdef/api/engine/system.d.tl 136-138, build 40456]; 790
-- keys in 3 ms on a town of 2246 people [計測]. A key
-- is a destination: a home, a shop or a work (destinations[1..3]); the
-- base game's window takes getSimPersonsForDestination(home) as the home's
-- inhabitants [ソース: entity_window_util.tl 1517], so a home's list is the
-- people whose destinations[1] it is, as long as no one shops or works at a home [推測; 計測:
-- destinations[2], [3] were shops and works, 5248 of 5288].
-- Returns { [destination] = how many }, or nil and why (the caller keeps
-- the homes' capacity then).
function read.residents()
	local ok, map = pcall(function() return api.engine.system.simPersonSystem.getDestination2SpMap() end)
	if not ok then return nil, "getDestination2SpMap failed: " .. tostring(map) end
	if type(map) ~= "table" then return nil, "getDestination2SpMap gave " .. type(map) end
	local out = {}
	local okAll, err = pcall(function()
		for d, list in pairs(map) do
			-- by #, as the pax e2e read a person list; a list that has no
			-- length fails the whole read (the capacity is kept, not a 0)
			local okN, n = pcall(function() return #list end)
			if not okN or type(n) ~= "number" then error("a list of " .. type(list) .. " has no length") end
			out[d] = n
		end
	end)
	if not okAll then return nil, "getDestination2SpMap not read: " .. tostring(err) end
	return out
end

-- Everything the window draws and plans with, read once when it opens.
function read.snapshot(town)
	local buildings = read.buildings(town)
	local shape = read.townShape(town, buildings)
	if not shape then return nil, "no buildings" end
	local stops, hubs, own, ports, linkRead = read.stations(town, shape)
	-- the tram depots before the streets: those past the town's read have
	-- their streets read too (spec 11.22), from the open on; model.open
	-- keeps this list as m.depots, so the streets and the depots agree
	local depots = read.tramDepots(shape)
	-- after the hubs and the stops: the streets around those off the town's
	-- circle too
	local streets, areas = read.townStreets(shape, hubs, depots, stops)
	return {
		town = town, name = read.name(town), shape = shape, buildings = buildings,
		streets = streets, streetAreas = areas, stops = stops, hubs = hubs, lines = read.lines(read.player()),
		townGroups = own or {}, depots = depots, ports = ports or {}, linkRead = linkRead,
	}
end

return read
