-- Bus Hub Planner: places the stops (the stops tab, placeAll), makes or
-- rewrites the lines and buys the buses (the lines tab, run). GUI side,
-- through api.cmd.sendCommand like the base GUI.
--
-- One command at a time: each step starts in the callback of the one
-- before, so a refused stop or a missing depot stops the run with a clear
-- message instead of leaving half-sent commands behind.
--
-- Buying follows the base GUI (line_vehicle_mgmt/vehicle_react_util.tl
-- HandleVehicleChanges): the purchase time is the current game time (a
-- purchase time of 0 priced vehicles wrongly and once crashed the game),
-- load configs are automatic, then makeVehicleSetLineCmd sends the bus or
-- tram to its line. The depot comes from
-- api.engine.util.vehicle.findBestDepotForLine (line_util.tl
-- getBestDepotForLine) with a road depot for buses and a tram depot for
-- trams; no depot is ever built.
local read = require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_read.lua"
local planMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/plan.lua"
local route = require "hummer_bus_hub_planner::/gui/bus_hub_planner/route.lua"
local trackMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/track.lua"
local consistMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consist.lua"
local calc = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consist_picker/calc.lua"
local catalog = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consist_picker/catalog.lua"
local oneway = require "hummer_bus_hub_planner::/gui/bus_hub_planner/oneway.lua"
local hand = require "hummer_bus_hub_planner::/gui/bus_hub_planner/handstop.lua"
local trace = require "hummer_bus_hub_planner::/gui/bus_hub_planner/trace.lua"
local diag = require "hummer_bus_hub_planner::/gui/bus_hub_planner/diag.lua"
local settings = require "hummer_bus_hub_planner::/gui/bus_hub_planner/settings.lua"
local kindswitch = require "hummer_bus_hub_planner::/gui/bus_hub_planner/kindswitch.lua"
local lanesMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/lanes.lua"

local build = {}

-- A failure on the way of a build that it goes on from as before (the
-- logging policy: warn): one entry in the record and in
-- diag (the save data), one log line a key. key: the place; what: what it
-- was doing; data: the ids it was about; got: what came back (the error).
local function failed(key, what, data, got)
	local d = { what = what, got = tostring(got) }
	for k, v in pairs(data or {}) do d[k] = v end
	pcall(read.log, "build:" .. key, what .. " failed: " .. tostring(got), "warn", d)
end
build._failed = failed

-- the lines (and whys) makeLine has warned of a stop left on the game's
-- platform (spec 5.8: one warn each, a Lua state); the tests' reset
local platformWarned = {}
function build._resetPlatformWarned() platformWarned = {} end

build.STOP_SEARCH = 80        -- m around a planned stop to find its street
build.HAND_NEAR = 5           -- m a hand stop's street may be off its place
build.MIN_EDGE = 30
-- new edge objects are numbered from here downwards (the engine expects
-- this range for new edge objects in a street proposal; Auto City Bus Lines
-- records the base game's own request)
local NEW_OBJECT_ID = -400000000

-- what: the command in the record (trace.lua, BHP-67): { what = its
-- name, and the ids it is about }. Each command sent is an entry "cmd",
-- the game's answer "cmd.done" (cmd: the sent entry's seq; ok; the
-- proposal's first message, when there is one)
local answerOf
local function send(cmd, cb, what)
	-- what == false: the caller records the step with its answer itself
	-- (a street's track: one entry a street, not three, so a large build's
	-- streets leave its start and its legs in the 500 kept)
	local sent = nil
	if what ~= false then pcall(function() sent = trace.add("cmd", what or { what = "?" }) end) end
	local ok, err = pcall(api.cmd.sendCommand, cmd, function(res, success, entities)
		if what ~= false then
			pcall(function()
				local msg = answerOf(res)
				trace.add("cmd.done", { cmd = sent and sent.n or nil, what = what and what.what or nil,
					ok = success == true, msg = msg })
			end)
		end
		local okCb, errCb = pcall(cb, res, success, entities)
		if not okCb then read.log("cb:" .. tostring(errCb), "callback failed: " .. tostring(errCb)) end
	end)
	if not ok then
		read.log("send:" .. tostring(err), "sendCommand failed: " .. tostring(err))
		if what ~= false then
			pcall(trace.add, "cmd.done", { cmd = sent and sent.n or nil, what = what and what.what or nil, ok = false,
				msg = "not sent: " .. tostring(err) })
		end
		pcall(cb, nil, false, nil)
	end
end

-- For what answers once, whatever fails on the way: answer(...) is done but
-- for a second call, and try(fn) a function that runs fn and gives an error
-- it raises to lost(err) (which answers) while there is no answer yet. In
-- the callback of a command nothing else would tell: send takes the error,
-- and the window would wait for the answer for good. An error past the
-- answer is that of what came after it, and goes on up.
local function answering(done, lost)
	local answered = false
	local function answer(...)
		if answered then return end
		answered = true
		return done(...)
	end
	local function try(fn)
		return function(...)
			local ok, err = pcall(fn, ...)
			if ok then return end
			if answered then error(err, 0) end
			lost(err)
		end
	end
	return answer, try
end

-- Runs fn for what must not keep the next step from coming (the plan
-- saved, a stop written into it); an error is told in the log only.
local function quietly(what, fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok then failed("after", what, nil, err) end
end

-- done(...) that first records kind with fields and the answer's first
-- values by the names given ("ok", "why", ...): each step of a build in the
-- record (trace.lua, BHP-67)
local function traced(kind, fields, names, done)
	return function(...)
		local a = { ... }
		pcall(function()
			local data = {}
			for k, v in pairs(fields) do data[k] = v end
			for i, name in ipairs(names) do
				if a[i] ~= nil and type(a[i]) ~= "function" then data[name] = a[i] end
			end
			trace.add(kind, data)
		end)
		return done(...)
	end
end

-- Gives a line of the game the colour rgb ({r, g, b}, 0..1), as base's
-- line window does (line_react_util.tl LineColorPicker:
-- makeEntitySetColorCmd). Only an entity that is a line now (its id may be
-- another entity's after the line went, BHP-19). done(ok) once the
-- command came back; false at once when nothing was sent. Returns whether
-- the command was sent.
function build.setLineColor(line, rgb, done)
	done = done or function() end
	if not (read.exists(line) and read.comp(line, "LINE")) or type(rgb) ~= "table" then
		pcall(done, false)
		return false
	end
	local okV, v = pcall(function() return api.type.Vec3f.new(rgb[1], rgb[2], rgb[3]) end)
	local okC, cmd = false, nil
	if okV then okC, cmd = pcall(api.cmd.makeEntitySetColorCmd, line, v) end
	if not okC or cmd == nil then
		read.log("setcolor", "makeEntitySetColorCmd failed: " .. tostring(cmd))
		pcall(done, false)
		return false
	end
	send(cmd, function(_, ok)
		-- (BHP-70: the game's refusal is a failure, not only the record's)
		if ok ~= true then failed("linecolor", "makeEntitySetColorCmd (the line's colour)", { line = line }, "answered " .. tostring(ok)) end
		done(ok == true)
	end, { what = "lineColor", line = line })
	return true
end

-- The base small street stop of the year, changing in the years base itself
-- gives them (availability in stations/street/small_stops/*_twosided.con.lua).
function build.stopResource(year)
	if year < 1940 then return "::/stations/street/small_stops/small_old_twosided.con" end
	if year < 1980 then return "::/stations/street/small_stops/small_mid_twosided.con" end
	return "::/stations/street/small_stops/small_new_twosided.con"
end

-- The street nearest to (x, y) that can take a stop, or nil.
function build.nearestFreeStreet(x, y, radius)
	local best, bestD = nil, math.huge
	for _, e in ipairs(read.streets({ x = x, y = y, radius = radius }, 0)) do
		if e.free then
			local len = math.sqrt((e.x1 - e.x0) ^ 2 + (e.y1 - e.y0) ^ 2)
			local mx, my = (e.x0 + e.x1) / 2, (e.y0 + e.y1) / 2
			local d = (mx - x) ^ 2 + (my - y) ^ 2
			if len >= build.MIN_EDGE and d < bestD and d <= radius * radius then best, bestD = e, d end
		end
	end
	return best
end

local function streetStations(x, y)
	local set = {}
	local ok, list = pcall(api.engine.util.octree.findEntitiesInCircle, api.type.Vec2f.new(x, y), 120,
		api.type.ComponentType.STATION)
	if ok and type(list) == "table" then
		for _, s in ipairs(list) do set[s] = true end
	elseif not ok then
		failed("stations", "findEntitiesInCircle (the stations before a stop)", { x = x, y = y }, list)
	end
	return set
end

------------------------------------------------------------------------
-- what the street had: its lanes (track), its edge objects, the track's
-- way through its end nodes
------------------------------------------------------------------------

-- replaceSegment lays the street again from its street type: the lanes of
-- the new piece are the type's, not the ones the street has in the game,
-- and a tram track laid by hand is a lane's transport mode (TRAM,
-- ELECTRIC_TRAM). Re-laid as it comes, the street loses its track and the
-- tram line over it is cut. Town Transit Planner (mod.io 6450165,
-- gleisschutz.lua) records this from a game; Road Upgrade Brush (6495139,
-- bb_upgrade.tl) adds that the node configs of the proposal are made from
-- the type's lanes too, so their lane connections carry no tram.
--
-- The game hands a lane's transport modes out as a table keyed by the
-- enum's values (the remote probe's lanes command reads them so,
-- measured 2026-11-26), but takes them in as a list of all 16 modes, one
-- boolean each, at the mode's value + 1; a table written back as it was read
-- shifts every mode by one (both mods record crashes from it). Only
-- laneConfigs is written, never laneConfig.
local MODE_COUNT = 16

local function modeSet(lane)
	local set = {}
	local ok, err = pcall(function()
		for k, on in pairs(lane.transportModes or {}) do
			local n = tonumber(tostring(k))
			if on == true and n then set[n] = true end
		end
	end)
	if not ok then failed("modes", "reading a lane's transportModes", nil, err) end
	return set
end

local function sameSet(a, b)
	for k in pairs(a) do if not b[k] then return false end end
	for k in pairs(b) do if not a[k] then return false end end
	return true
end

local function modeList(set)
	local list = {}
	for mode = 0, MODE_COUNT - 1 do list[mode + 1] = set[mode] == true end
	return list
end

local function laneList(comp)
	local out = {}
	local ok, err = pcall(function()
		for i, l in ipairs(comp.laneConfigs or {}) do out[i] = l end
	end)
	if not ok then failed("lanes", "reading a street's laneConfigs", nil, err) end
	return out
end

local function forwardOf(lane)
	local ok, f = pcall(function() return lane.forward == true end)
	return ok and f
end

-- The enum's values of the modes that mean track on a lane: TRAM,
-- ELECTRIC_TRAM (what Town Transit Planner reads for a hand-laid track),
-- TRAM_TRACK and ELECTRIC_TRAM_TRACK (type.d.tl; the remote probe's lanes
-- command counts them as track too). Which ones a track laid by hand gets
-- is not measured, so all four are kept. When the enum cannot be read:
-- TRAM 5, ELECTRIC_TRAM 6, as Town Transit Planner has them.
local function trackModes()
	local list = {}
	local ok = pcall(function()
		local TM = api.type.enum.TransportMode
		for _, name in ipairs({ "TRAM", "ELECTRIC_TRAM", "TRAM_TRACK", "ELECTRIC_TRAM_TRACK" }) do
			local n = tonumber(tostring(TM[name]))
			if n then list[#list + 1] = n end
		end
	end)
	if not ok or #list == 0 then list = { 5, 6 } end
	return list
end

local function hasTram(set)
	for _, m in ipairs(trackModes()) do
		if set[m] == true then return true end
	end
	return false
end

-- Whether a street (its BASE_EDGE) has a lane with track.
function build.hasTrack(comp)
	if not comp then return false end
	for _, l in ipairs(laneList(comp)) do
		if hasTram(modeSet(l)) then return true end
	end
	return false
end

-- The track of the street (old, its BASE_EDGE) written into the new piece
-- of the proposal (seg): each lane of the new piece gets the street's
-- track modes (trackModes) on top of its own, the others stay the street
-- type's (both mods only add or take away the tram modes too). A street
-- without track is left as replaceSegment made it, and so is a lane whose
-- modes already match. The getters may hand out copies: every level is
-- written back. Returns true, or false and why when the proposal must not
-- be sent: the new piece has another number of lanes or lanes in other
-- directions (the track could not be kept), or the lanes do not read back
-- as written.
function build.carryLanes(seg, old)
	if not build.hasTrack(old) then return true end
	local oldLanes = laneList(old)
	local comp = seg.comp
	local lanes = laneList(comp)
	if #lanes ~= #oldLanes then return false, "lanes" end
	for i = 1, #lanes do
		if forwardOf(lanes[i]) ~= forwardOf(oldLanes[i]) then return false, "lanes" end
	end
	local modes = trackModes()
	local meant, written = {}, false
	for i = 1, #lanes do
		local have, had = modeSet(lanes[i]), modeSet(oldLanes[i])
		local want = {}
		for k in pairs(have) do want[k] = true end
		for _, m in ipairs(modes) do want[m] = had[m] end
		meant[i] = want
		if not sameSet(want, have) then
			local lane = lanes[i]
			lane.transportModes = modeList(want)
			lanes[i] = lane
			written = true
		end
	end
	if not written then return true end
	comp.laneConfigs = lanes
	seg.comp = comp
	local back = laneList(seg.comp)
	if #back ~= #meant then return false, "readback" end
	for i = 1, #back do
		if not sameSet(modeSet(back[i]), meant[i]) then return false, "readback" end
	end
	return true
end

-- The new piece's edge objects: the ones replaceSegment kept (objects, the
-- piece's list) and the stop's two halves. The planner places stops on
-- streets with nothing on them (read.streets' free), so the list is empty
-- so far; a street with objects the proposal lost (oldCount more than it
-- kept) is refused rather than cleared.
function build.stopObjects(objects, oldCount)
	local list = {}
	local ok, err = pcall(function()
		for _, o in ipairs(objects or {}) do list[#list + 1] = o end
	end)
	if not ok then failed("objects", "reading the new piece's edge objects", { old = oldCount }, err) end
	if #list < (oldCount or 0) then return nil end
	list[#list + 1] = { NEW_OBJECT_ID, api.type.enum.EdgeObjectType.STOP_LEFT }
	list[#list + 1] = { NEW_OBJECT_ID - 1, api.type.enum.EdgeObjectType.STOP_RIGHT }
	return list
end

-- The tram's way through the new piece's end nodes: in the proposal's node
-- configs (configs, a plain list; changed in place) a lane connection of
-- the new piece gets withTram when the lanes on both of its sides have
-- track. Connections are only switched on, never added: the road's own
-- connections are there, and a tram lane is a road lane with track. The
-- lane numbers count from the left looking from the node along the piece
-- (type.d.tl LaneConnection), laneConfigs from the left looking from node0
-- to node1 (type.d.tl). The config's entity is the node, as Road Upgrade
-- Brush reads it. Returns how many connections it switched on.
function build.carryTramConnections(configs, seg)
	local segComp = seg.comp
	local function tramLane(entity, index, node)
		local comp = entity == seg.entity and segComp or read.comp(entity, "BASE_EDGE")
		if not comp or type(index) ~= "number" then return false end
		local lanes = laneList(comp)
		local ok, n0, n1 = pcall(function() return comp.node0, comp.node1 end)
		if not ok then return false end
		local i
		if n0 == node then i = index + 1 elseif n1 == node then i = #lanes - index else return false end
		local lane = lanes[i]
		return lane ~= nil and hasTram(modeSet(lane))
	end
	local set = 0
	for k, config in ipairs(configs) do
		local comp = config.comp
		local node = config.entity
		local conns = {}
		for i, c in ipairs(comp.laneConnections or {}) do conns[i] = c end
		local changed = false
		for i, c in ipairs(conns) do
			if (c.segment0 == seg.entity or c.segment1 == seg.entity) and c.withTram ~= true
				and tramLane(c.segment0, c.lane0, node) and tramLane(c.segment1, c.lane1, node) then
				c.withTram = true
				conns[i] = c
				changed = true
				set = set + 1
			end
		end
		if changed then
			comp.laneConnections = conns
			config.comp = comp
			configs[k] = config
		end
	end
	return set
end

-- The street is laid again with a two-sided stop on it: the game's own
-- request for re-laying it (api.engine.util.proposal.replaceSegment) with
-- the two halves of the stop added, as the base game does when a player
-- places a stop. What the street had stays: its lanes (a tram track laid
-- by hand), its trees and the like (edgeDecorations), its edge objects and
-- the track's way through its end nodes
-- (see above). Raises when that cannot be kept; placeStop then reports the
-- stop as not placed. param: where along the street (0 at node0, 1 at
-- node1), nil its middle.
-- without: the stations of the stops there that go in the same request (a
-- stop moved along its street, one deleted since): they must be all the
-- street has.
local function stopProposal(edgeId, resource, player, name, param, without)
	local old = read.comp(edgeId, "BASE_EDGE")
	local oldObjects = 0
	if old then pcall(function() oldObjects = #(old.objects or {}) end) end
	local native = api.engine.util.proposal.replaceSegment(edgeId)
	local sp = native.proposal
	local seg = sp.addedSegments[1]
	local okL, why = build.carryLanes(seg, old)
	if not okL then error("the street's lanes cannot be kept (" .. tostring(why) .. ")") end
	local comp = seg.comp
	local objects
	if without then
		if oldObjects ~= #without then error("the street has other edge objects than the stop that goes") end
		objects = build.stopObjects({}, 0)
	else
		objects = build.stopObjects(comp.objects, oldObjects)
	end
	if not objects then error("the street's edge objects are not in the proposal") end
	comp.objects = objects
	local trees = old and old.edgeDecorations or {}
	if #trees ~= #(comp.edgeDecorations or {}) then comp.edgeDecorations = trees end
	seg.comp = comp
	if #trees ~= #(seg.comp.edgeDecorations or {}) then
		error("the street's decorations cannot be kept")
	end
	local function half(left)
		local eo = api.type.SimpleStreetProposal.EdgeObject.new()
		eo.edgeEntity = seg.entity
		eo.param = param or 0.5
		eo.oneWay = false
		eo.left = left
		eo.model = resource
		eo.playerEntity = player
		if name then
			local ok, err = pcall(function() eo.name = name end)
			if not ok then failed("stopname", "naming the stop's half", { edge = edgeId, name = name }, err) end
		end
		return eo
	end
	local add, remove = {}, {}
	for _, c in ipairs(sp.nodeConfigsToAdd or {}) do add[#add + 1] = c end
	for _, n in ipairs(sp.nodeConfigsToRemove or {}) do remove[#remove + 1] = n end
	if build.hasTrack(old) then
		local n = build.carryTramConnections(add, seg)
		-- the tram-only connections the track laying added (joinTram) are
		-- not in the street type's node configs either: made again here,
		-- else the track would read as laid with its way through the node cut
		local okT, set, added = build.joinTram(add, seg, false, edgeId)
		if not okT then error("the tram's ways through the nodes do not read back") end
		read.log("track:" .. tostring(edgeId), "stop on a street with track " .. tostring(edgeId)
			.. ": lanes kept, " .. (n + set) .. " tram connections switched on, " .. added .. " added", "debug")
	end
	-- the piece is finished before it goes into the proposal (the
	-- proposal may keep a copy)
	local p = api.type.SimpleProposal.new()
	p.streetProposal.edgesToRemove = { edgeId }
	p.streetProposal.edgesToAdd = { seg }
	p.streetProposal.edgeObjectsToAdd = { half(true), half(false) }
	if without then p.streetProposal.edgeObjectsToRemove = without end
	if #add > 0 then p.streetProposal.nodeConfigsToAdd = add end
	if #remove > 0 then p.streetProposal.nodeConfigsToRemove = remove end
	return p
end

------------------------------------------------------------------------
-- taking a stop off its street (the stops tab's deletions and moves)
------------------------------------------------------------------------

-- A list the game hands out as plain items (it may be userdata)
local function itemsOf(v)
	local out = {}
	for i = 1, v ~= nil and #v or 0 do out[i] = v[i] end
	return out
end

-- A street stop as the game has it now: { group, stations (ids), edge, kept
-- (the street's other edge objects, { {entity, kind} }) }, or nil, why it
-- cannot be taken off and how many lines stop there: "gone" (no such stop
-- any more), "line", "building" (on no street of its own), "split" (on two
-- streets), "unread" (something is not known: nothing is done then).
-- at: { entity, x, y } the station group and where it was when the player
-- marked it (plan.markPlace). "elsewhere": the number is a stop's still, but
-- not there: moved since, or another stop with the number of one that is
-- gone. It is not the one the player marked, so nothing is done to it.
function build.stopNow(at)
	local group = at.entity
	local sg = read.comp(group, "STATION_GROUP")
	if not sg then return nil, "gone" end
	local ok, stations = pcall(function() return itemsOf(sg.stations) end)
	if not ok then return nil, "unread" end
	if #stations == 0 then return nil, "gone" end
	if at.x == nil or at.y == nil then return nil, "unread" end
	local x, y = read.groupCentre(group)
	if not x then return nil, "unread" end
	if not planMod.isMarked(at, x, y) then return nil, "elsewhere" end
	local n = read.linesAt(group, stations)
	if n == nil then return nil, "unread" end
	if n > 0 then return nil, "line", n end
	local edge = nil
	for _, st in ipairs(stations) do
		local e = read.edgeOfObject(st)
		if e == nil then return nil, "building" end
		if edge ~= nil and e ~= edge then return nil, "split" end
		edge = e
	end
	if read.edgeIsConstruction(edge) then return nil, "building" end
	local going, seen, kept = {}, 0, {}
	for _, st in ipairs(stations) do going[st] = true end
	local okO = pcall(function()
		local T = api.type.enum.EdgeObjectType
		local base = read.comp(edge, "BASE_EDGE")
		local L, R = tostring(T.STOP_LEFT), tostring(T.STOP_RIGHT)
		for _, o in ipairs(itemsOf(base.objects)) do
			local id, kind = o[1], o[2]
			if type(id) ~= "number" or kind == nil then error("an edge object not read") end
			if going[id] then
				if tostring(kind) ~= L and tostring(kind) ~= R then error("no stop") end
				seen = seen + 1
			else
				kept[#kept + 1] = { id, kind }
			end
		end
	end)
	if not okO or seen ~= #stations then return nil, "unread" end
	return { group = group, stations = stations, edge = edge, kept = kept }
end

-- The street laid again as it is but for the stop now (build.stopNow): its
-- BASE_EDGE cloned, so its lanes (track, catenary), its decorations and all
-- else stay, with the edge objects less the stop's; and the lane connections
-- and crosswalks of its two nodes, naming the new piece. Not
-- replaceSegment: that takes the lanes from the street's type. A request
-- that only takes the street away is never made (the game crashed on one).
-- Raises when something cannot be kept or does not read back as written.
local function removeProposal(now)
	local edge = now.edge
	local base = read.comp(edge, "BASE_EDGE")
	local seg = read.newRecord("SegmentAndEntity")
	seg.entity = -1
	-- a street, not a track (type.d.tl)
	seg.type = 0
	seg.comp = base:clone()
	local comp = seg.comp
	comp.objects = now.kept
	seg.comp = comp
	local street = read.comp(edge, "BASE_EDGE_STREET")
	if street == nil then error("the street's BASE_EDGE_STREET is not read") end
	seg.streetEdge = street
	local owned = read.comp(edge, "PLAYER_OWNED")
	if owned ~= nil then seg.playerOwned = owned end
	if #seg.comp.objects ~= #now.kept then error("the new piece's edge objects do not read back") end
	if #seg.comp.laneConfigs ~= #base.laneConfigs then error("the new piece's lanes do not read back") end
	if #(seg.comp.edgeDecorations or {}) ~= #(base.edgeDecorations or {}) then error("the new piece's decorations do not read back") end
	local add, remove = {}, {}
	for _, node in ipairs(base.node0 == base.node1 and { base.node0 } or { base.node0, base.node1 }) do
		local cfg = read.nodeConfig(node)
		if cfg ~= nil then
			local conns, walks, named = itemsOf(cfg.laneConnections), itemsOf(cfg.crosswalks), false
			for i, c in ipairs(conns) do
				if c.segment0 == edge then c.segment0, named = -1, true end
				if c.segment1 == edge then c.segment1, named = -1, true end
				conns[i] = c
			end
			for i, w in ipairs(walks) do
				if w == edge then walks[i], named = -1, true end
			end
			if named then
				local entry = read.newRecord("BaseNodeLaneConnectionAndEntity")
				entry.entity = node
				entry.comp = cfg
				local ec = entry.comp
				ec.laneConnections, ec.crosswalks = conns, walks
				entry.comp = ec
				local back = itemsOf(entry.comp.laneConnections)
				if #back ~= #conns then error("a node's lane connections do not read back") end
				for _, c in ipairs(back) do
					if c.segment0 == edge or c.segment1 == edge then error("a node's lane connection names the old street") end
				end
				add[#add + 1], remove[#remove + 1] = entry, node
			end
		end
	end
	local p = api.type.SimpleProposal.new()
	p.streetProposal.edgesToRemove = { edge }
	p.streetProposal.edgesToAdd = { seg }
	p.streetProposal.edgeObjectsToRemove = now.stations
	if #add > 0 then
		p.streetProposal.nodeConfigsToAdd = add
		p.streetProposal.nodeConfigsToRemove = remove
	end
	return p, base.node0, base.node1
end

------------------------------------------------------------------------
-- laying tram track on a street (the tram groups' streets, track.lua)
------------------------------------------------------------------------

-- The street's lanes as plain data for track.lua: { {forward, set} }.
local function plainLanes(comp)
	local out = {}
	for i, l in ipairs(laneList(comp)) do out[i] = { forward = forwardOf(l), set = modeSet(l) } end
	return out
end
build.plainLanes = plainLanes

-- The new piece's lanes with the track wanted on both sides
-- (track.laneWants), written back at every level and read back. The
-- street's own track (laid by hand) is carried first (carryLanes), so it is
-- not lost where the street type has none. left: the side the town drives
-- on (track.townLeft), for a one-way street. Returns how many lanes it wrote,
-- or nil and why: "lanes"/"readback" (carryLanes), "nolane" (no driving
-- lane), "trackback" (the lanes do not read back as written).
function build.trackLanes(seg, old, want, left)
	local okC, why = build.carryLanes(seg, old)
	if not okC then return nil, why end
	local M = read.modeValues()
	local wants, changed = trackMod.laneWants(plainLanes(seg.comp), want, M, left)
	if not wants then return nil, changed end
	if changed == 0 then return 0 end
	local comp = seg.comp
	local lanes = laneList(comp)
	for i = 1, #lanes do
		if not sameSet(wants[i], modeSet(lanes[i])) then
			local lane = lanes[i]
			lane.transportModes = modeList(wants[i])
			lanes[i] = lane
		end
	end
	comp.laneConfigs = lanes
	seg.comp = comp
	local back = laneList(seg.comp)
	if #back ~= #wants then return nil, "trackback" end
	for i = 1, #back do
		if not sameSet(modeSet(back[i]), wants[i]) then return nil, "trackback" end
	end
	return changed
end

-- Which end of a street (its BASE_EDGE or the new piece's comp) a node
-- is: true for node0, false for node1, nil when it is neither.
local function endAt(comp, node)
	local ok, n0, n1 = pcall(function() return comp.node0, comp.node1 end)
	if not ok then return nil end
	if n0 == node then return true end
	if n1 == node then return false end
	return nil
end

-- The other streets at a node, read from the game, apart from the new
-- piece and the street it replaces (gone): every segment a lane connection
-- of its config names, then the streets the street system lists at the
-- node (read.nodeStreets). The config alone misses a street no lane of the
-- others goes on into: a tram-only street (tram_new) meeting a street
-- without track has no connection at the node, so the track laid on the
-- street was never joined to it (BHP-68).
local function streetsAt(conns, node, seg, gone)
	local others, done = {}, { [seg.entity] = true }
	if gone then done[gone] = true end
	local function add(e)
		if e == nil or done[e] then return end
		done[e] = true
		local comp = read.comp(e, "BASE_EDGE")
		local at = comp and endAt(comp, node)
		if at ~= nil then others[#others + 1] = { entity = e, lanes = plainLanes(comp), atNode0 = at } end
	end
	for _, c in ipairs(conns) do
		add(c.segment0)
		add(c.segment1)
	end
	local listed = read.nodeStreets and read.nodeStreets(node)
	for _, e in ipairs(listed or {}) do add(e) end
	return others
end

-- One way through a node as a key: the node and the four numbers of the
-- lane connection (a join from track.tramJoins or a LaneConnection).
local function wayKey(node, c)
	return table.concat({ tostring(node), tostring(c.segment0), tostring(c.lane0), tostring(c.segment1),
		tostring(c.lane1) }, "/")
end

-- A connection for the tram's way where the street type's config has
-- none, or nil when the game has no LaneConnection type to make one with.
-- withRoad comes from the way (track.tramJoins): true where one lane
-- carries no road vehicle, as the game's own join to tram_new has it (with
-- withRoad false the game made no edge through the node, in an e2e).
local function tramOnly(j)
	local ok, c = pcall(function() return api.type.LaneConnection.new() end)
	if not ok or not c then return nil end
	c.segment0, c.lane0, c.segment1, c.lane1 = j.segment0, j.lane0, j.segment1, j.lane1
	c.withRoad, c.withTram = j.withRoad == true, true
	return c
end

-- Gives the tram its ways through the end nodes of the new piece (seg)
-- in the proposal's node configs (configs, a plain list, changed in
-- place). The configs replaceSegment makes follow the street type, whose
-- lanes have no track, so none of the piece's connections carries the
-- tram (the same as for the lanes, BHP-6). For each way track.tramJoins
-- finds, the connection the node has gets withTram, or a tram-only one is
-- added. gone: the street the piece replaces (not a neighbour). strict: a
-- way that cannot be added (no LaneConnection type) fails the proposal;
-- without it (a stop placed on a street with track, BHP-6) it is logged
-- and left. Returns true, how many connections were switched on and how
-- many added; or false and why when a way does not read back from the
-- configs (the getters may hand out copies), and then nothing is sent.
function build.joinTram(configs, seg, strict, gone)
	local M = read.modeValues()
	local pieceLanes = plainLanes(seg.comp)
	local expect = {}
	local switched, made = 0, 0
	local seen = {}
	for k, config in ipairs(configs) do
		local node, comp = config.entity, config.comp
		local at = endAt(seg.comp, node)
		if at ~= nil then
			seen[node] = true
			local conns = {}
			pcall(function()
				for i, c in ipairs(comp.laneConnections or {}) do conns[i] = c end
			end)
			local joins, unsure = trackMod.tramJoins({ entity = seg.entity, lanes = pieceLanes, atNode0 = at },
				streetsAt(conns, node, seg, gone), M)
			if unsure > 0 then
				-- (a node each: in the record; the build's sum says how many)
				build.tally.unsure = build.tally.unsure + unsure
				build.tally.unsureNodes = build.tally.unsureNodes + 1
				read.log("unsure:" .. tostring(node), "node " .. tostring(node) .. ": " .. unsure
					.. " tram ways not made (a street with two tram lanes one way)", "debug")
			end
			local index = {}
			for i, c in ipairs(conns) do index[wayKey(node, c)] = i end
			local touched = false
			for _, j in ipairs(joins) do
				local key = wayKey(node, j)
				local i = index[key]
				if i then
					local c = conns[i]
					if c.withTram ~= true then
						c.withTram = true
						conns[i] = c
						switched, touched = switched + 1, true
					end
					expect[key] = true
				else
					local c = tramOnly(j)
					if c then
						conns[#conns + 1] = c
						index[key] = #conns
						made, touched = made + 1, true
						expect[key] = true
					elseif strict then
						return false, "noconnection"
					else
						read.log("noconn", "no LaneConnection to make a tram-only way with")
					end
				end
			end
			if touched then
				comp.laneConnections = conns
				config.comp = comp
				configs[k] = config
			end
		end
	end
	-- an end node with no config in the proposal gets no way (one is not
	-- made up here: a node's config sent replaces all of it); said once, as
	-- the tram line's problems would only say "no way" (BHP-68)
	for _, at in ipairs({ true, false }) do
		local ok, node = pcall(function() if at then return seg.comp.node0 end return seg.comp.node1 end)
		if ok and type(node) == "number" and not seen[node] then
			local joins = trackMod.tramJoins({ entity = seg.entity, lanes = pieceLanes, atNode0 = at },
				streetsAt({}, node, seg, gone), M)
			if #joins > 0 then
				build.tally.noconfig = build.tally.noconfig + #joins
				build.tally.noconfigNodes = build.tally.noconfigNodes + 1
				read.log("noconfig:" .. tostring(node), "node " .. tostring(node) .. ": not among the proposal's node configs, "
					.. #joins .. " tram ways not made", "debug")
			end
		end
	end
	-- read the configs again: every way expected must carry the tram
	for _, config in ipairs(configs) do
		local ok, err = pcall(function()
			for _, c in ipairs(config.comp.laneConnections or {}) do
				if c.withTram == true then expect[wayKey(config.entity, c)] = nil end
			end
		end)
		if not ok then
			failed("configs", "reading a node config's laneConnections again", { node = config.entity,
				street = seg.entity }, err)
		end
	end
	if next(expect) ~= nil then return false, "connections" end
	return true, switched, made
end

-- The proposal that lays the track wanted ("plain" or "electric") on a
-- street: the street laid again as it is (replaceSegment, as for a stop),
-- with its lanes (trackLanes), its edge objects (the stops on it) and the
-- tram's ways through its nodes (joinTram). nil when the street has the
-- track already. left: as build.trackLanes. Raises when that cannot be kept.
local function trackProposal(edgeId, want, left)
	local old = read.comp(edgeId, "BASE_EDGE")
	if not old then error("no street " .. tostring(edgeId)) end
	if trackMod.satisfies(trackMod.kindOf(plainLanes(old), read.modeValues()), want) then return nil end
	local oldObjects = 0
	local okO, errO = pcall(function() oldObjects = #(old.objects or {}) end)
	if not okO then failed("oldobjects", "reading the street's edge objects", { edge = edgeId }, errO) end
	local native = api.engine.util.proposal.replaceSegment(edgeId)
	local sp = native.proposal
	local seg = sp.addedSegments[1]
	local n, why = build.trackLanes(seg, old, want, left)
	if not n then error("the lanes cannot take the track (" .. tostring(why) .. ")") end
	if n == 0 then return nil end
	local kept = 0
	local okK, errK = pcall(function() kept = #(seg.comp.objects or {}) end)
	if not okK then failed("keptobjects", "reading the new piece's edge objects", { edge = edgeId }, errK) end
	if kept < oldObjects then error("the street's edge objects are not in the proposal") end
	local add, remove = {}, {}
	for _, c in ipairs(sp.nodeConfigsToAdd or {}) do add[#add + 1] = c end
	for _, r in ipairs(sp.nodeConfigsToRemove or {}) do remove[#remove + 1] = r end
	local okT, set, added = build.joinTram(add, seg, true, edgeId)
	if not okT then error("the tram's ways through the nodes do not read back (" .. tostring(set) .. ")") end
	local p = api.type.SimpleProposal.new()
	p.streetProposal.edgesToRemove = { edgeId }
	p.streetProposal.edgesToAdd = { seg }
	if #add > 0 then p.streetProposal.nodeConfigsToAdd = add end
	if #remove > 0 then p.streetProposal.nodeConfigsToRemove = remove end
	return p, n, set, added
end

-- What the game answered for a proposal: its first error message and the
-- cost (resultProposalData; Road Upgrade Brush reads them the same way).
function answerOf(res)
	local msg, cost = nil, nil
	-- the answer of a command that is no proposal (a line, a vehicle) has
	-- none, and a command not sent no answer: nothing failed there
	local okP, pd = pcall(function() return res.resultProposalData end)
	if not okP or pd == nil then return msg, cost end
	local okM, errM = pcall(function()
		local es = res.resultProposalData.errorState
		local list = es.messages or {}
		if list[1] ~= nil then msg = tostring(list[1]) end
		if msg == nil and es.critical == true then msg = "critical" end
	end)
	if not okM then failed("answer", "reading the answer's errorState", nil, errM) end
	local okC, errC = pcall(function()
		local c = res.resultProposalData.costs
		if type(c) == "number" and c == c then cost = c end
	end)
	if not okC then failed("cost", "reading the answer's costs", nil, errC) end
	return msg, cost
end
build._answerOf = answerOf

-- What a street laid again became (replaceSegment gives the new piece a
-- new edge id between the same two nodes; the
-- laytrack of the e2e, build.layTrackOn, finds it the same way): the
-- edge between n0 and n1 now, and where it was read. The answer's own
-- entities first (the callback's third value; base's callback form is
-- {{Entity, Revision}}, cmd.d.tl 599 [ソース]; whether a street's new
-- piece is among them is not measured, so only an edge between the same
-- nodes is taken), else the streets the street system lists at n0
-- (read.nodeStreets). Returns id, from ("answer" / "nodes" / "same": the
-- old id is still the street there), or nil, "notfound". The record only
-- (build.renamed, ways.compare): the build goes on the same way.
function build.newEdgeOf(old, n0, n1, entities)
	if type(n0) ~= "number" or type(n1) ~= "number" then return nil, "notfound" end
	local function between(e)
		local c = read.comp(e, "BASE_EDGE")
		if not c then return false end
		local ok, a, b = pcall(function() return c.node0, c.node1 end)
		return ok and ((a == n0 and b == n1) or (a == n1 and b == n0))
	end
	local found = nil
	if entities ~= nil then
		pcall(function()
			for i = 1, #entities do
				local it = entities[i]
				local e = it
				if type(it) ~= "number" then
					local okI, x = pcall(function() return it[1] end)
					e = okI and x or nil
				end
				e = tonumber(e)
				if e and e ~= old and between(e) then
					found = e
					return
				end
			end
		end)
	end
	if found then return found, "answer" end
	for _, e in ipairs(read.nodeStreets and read.nodeStreets(n0) or {}) do
		if e ~= old and between(e) then return e, "nodes" end
	end
	if between(old) then return old, "same" end
	return nil, "notfound"
end

-- The streets a build laid again (its track, its stops), old edge id ->
-- { to = the new one, from = build.newEdgeOf's, kind = "track" / "stop",
-- n (the order they were laid in), earlier (the record the same id had
-- before) }, from the start of build.run; its result.renamed, for the
-- build's ways.compare (model.compareWays: a planned street laid again is
-- the same street under its new id). n and earlier: the game gives an id
-- it freed to a street it lays later in the same build (BHP-97, measured:
-- 19800 -> 43095, then 19437 -> 19800), so an id's records are told apart
-- by when they were laid (model's renamedTo), and its first one is kept.
build.renamed = {}
-- only goes up (a test may set build.renamed = {} without build.run)
local renamedN = 0
local function noteRenamed(old, new, from, kind)
	if new == nil or new == old then return end
	renamedN = renamedN + 1
	build.renamed[old] = { to = new, from = from, kind = kind, n = renamedN, earlier = build.renamed[old] }
end
build.noteRenamed = noteRenamed

-- How many times this build laid a street or a station again (a stop
-- placed, track laid, the hub's station given track), from the start of
-- build.run: a street laid again is a new edge and a station rebuilt new
-- entities, so the lane graph a BHP group's waypoints are worked out on
-- is read again before its line is made (spec 4.5 1: "道が変わっていても合
-- うように、作る前にもう一度"; ctx.waypointsFor's touched).
build.touched = 0

-- Lays the track wanted on one street. done(true, nil, cost) when the game
-- took it, done(true, "already") when the street has it, done(false, why)
-- otherwise (why: the game's first message, "refused", "construction" for
-- a construction's own street, or "proposal" when the proposal could not
-- be made; one log line each). A construction's street is never laid
-- again: replaceSegment takes its frozen node away and the game asserts
-- (BHP-12, TransportNetworkSystem AreAllNodesEmpty [計測]); the plan keeps
-- such streets out already, this is the last check before the game.
-- info: more fields for its entry in the record (layAll: the street's
-- nodes, the pass, left = the side the town drives on, build.trackLanes);
-- the entry is written once, with the answer.
function build.layTrack(edgeId, want, done, info)
	local fields = { edge = edgeId, want = want, sent = false }
	for k, v in pairs(info or {}) do fields[k] = v end
	done = traced("build.track", fields, { "ok", "why", "cost" }, done)
	if read.edgeIsConstruction and read.edgeIsConstruction(edgeId) then
		read.log("trackcon:" .. tostring(edgeId), "street " .. tostring(edgeId)
			.. " is a construction's own: no track laid there", "debug")
		return done(false, "construction")
	end
	local ok, p, n, set, added = pcall(trackProposal, edgeId, want, fields.left)
	if not ok then
		-- (a street each: debug; the build's one line, model.build's
		-- trackfailed, tells how many and why)
		read.log("trackproposal:" .. tostring(edgeId), "track proposal for street " .. tostring(edgeId)
			.. " failed: " .. tostring(p), "debug")
		-- the first one's error for the build's line (layAll)
		build.tally.proposals = build.tally.proposals + 1
		if not build.tally.proposalError then
			build.tally.proposalError, build.tally.proposalStreet = tostring(p), edgeId
		end
		return done(false, "proposal")
	end
	if not p then return done(true, "already") end
	-- the street's nodes, for its new id once laid (layAll gives them; read
	-- here before the street goes)
	local n0, n1 = fields.node0, fields.node1
	if n0 == nil or n1 == nil then
		pcall(function()
			local c = read.comp(edgeId, "BASE_EDGE")
			n0, n1 = c.node0, c.node1
		end)
	end
	local context = api.type.Context.new()
	context.player = read.player()
	fields.sent = true
	send(api.cmd.makeWorldBuildProposalCmd(p, context, false, true), function(res, success, entities)
		local msg, cost = answerOf(res)
		if success ~= true then
			read.log("track:" .. tostring(edgeId), "track on street " .. tostring(edgeId) .. " refused: "
				.. tostring(msg or "no message"), "debug")
			return done(false, msg or "refused")
		end
		-- the street laid again under a new id (the record's build.track
		-- newEdge, newFrom; the build's ways.compare)
		pcall(function()
			local new, from = build.newEdgeOf(edgeId, n0, n1, entities)
			fields.newEdge, fields.newFrom = new, from
			noteRenamed(edgeId, new, from, "track")
		end)
		build.touched = build.touched + 1
		done(true, nil, cost)
	end, false)
end

-- Lays this year's track on one street of any kind, also one no plan has
-- (the e2e's laytrack: a tram depot's access road put there by tf3ctl), the
-- same way the build lays a tram group's (layTrack). Laying lays the street
-- again as a new edge between the same two nodes: it is looked up there.
-- done({ ok, edge, reason, cost, track }): ok true with the new edge's id
-- (or the same id with reason "already"), or ok false with reason
-- ("nostreet": not a street; else layTrack's why, or "notfound" when the
-- new edge is not between the nodes after the game took it).
function build.layTrackOn(edgeId, done)
	local old = read.comp(edgeId, "BASE_EDGE")
	if not old or not read.comp(edgeId, "BASE_EDGE_STREET") then
		return done({ ok = false, edge = edgeId, reason = "nostreet" })
	end
	local n0, n1, x, y, r
	local okP = pcall(function()
		n0, n1 = old.node0, old.node1
		local p0, p1 = old.position0, old.position1
		x, y = (p0.x + p1.x) / 2, (p0.y + p1.y) / 2
		r = math.sqrt((p1.x - p0.x) ^ 2 + (p1.y - p0.y) ^ 2) / 2
	end)
	if not okP then return done({ ok = false, edge = edgeId, reason = "nostreet" }) end
	local want = trackMod.want(read.year())
	-- (no town here: the streets around tell the side driven on)
	local left = trackMod.townLeft(read.streets({ x = x, y = y, radius = r }))
	build.layTrack(edgeId, want, function(ok, reason, cost)
		if not ok then return done({ ok = false, edge = edgeId, reason = reason, want = want }) end
		for _, e in ipairs(read.streets({ x = x, y = y, radius = r }, 20)) do
			if (e.node0 == n0 and e.node1 == n1) or (e.node0 == n1 and e.node1 == n0) then
				return done({ ok = true, edge = e.id, reason = reason, cost = cost, track = e.track, want = want })
			end
		end
		done({ ok = false, edge = edgeId, reason = "notfound", cost = cost, want = want })
	end, { left = left })
end

-- The value of a construction's param tramTrack for the track wanted
-- (track.want: no catenary before 1910): 2 = Yes, 3 = Electric
-- (modules.script.lua selectTramTrack) [ソース].
build.TRAM_TRACK_PARAM = { plain = 2, electric = 3 }

-- Gives the hub, a station group buses stop at, tram track: the params the
-- Tram Track Tool changes (modular_terminal.script.lua upgradeFn sets
-- params.tramTrack), sent with the construction's own other params through
-- createProposalReplaceConstruction, as the base game's construction
-- window (gui/construction/construction.tl) and missions rebuild a
-- construction with changed params [ソース]. Its modules stay as they are
-- (they are in the params), and none of its streets is laid again through
-- replaceSegment (BHP-12: that took a frozen node away and the game
-- asserted). done(true, "already") when trams stop there already (with
-- the catenary when want is "electric": a "Yes" station is rebuilt
-- "Electric" for a consist that needs it, spec 5.6, 11.12) or the game
-- gives no modes, done(true, nil, cost) when the game took it,
-- done(false, why, cost) otherwise (why: "noparam" / "nostation" for a
-- station that cannot be given track this way, "proposal", the game's first
-- message or "refused"). One log line each. When the game took it but the
-- station group's modes read the same in the callback, it counts as done
-- (the game charged it; the modes may be read before they are updated
-- [推測]): a log line, and the tram line's problems tell the rest.
function build.hubTrack(group, want, done)
	done = traced("build.hubTrack", { group = group, want = want }, { "ok", "why", "cost" }, done)
	local takes = read.takesTrams(group)
	local unwired = want == "electric" and takes == true and read.tramsWired ~= nil and read.tramsWired(group) == false
	if takes ~= false and not unwired then return done(true, "already") end
	local con, whyNot = read.tramTrackConstruction(group)
	if not con then
		read.log("hubtrack:" .. tostring(group), "hub " .. tostring(group) .. " cannot be given tram track: "
			.. tostring(whyNot))
		return done(false, whyNot or "noparam")
	end
	local value = build.TRAM_TRACK_PARAM[want] or build.TRAM_TRACK_PARAM.plain
	local ok, p = pcall(function()
		local c = read.comp(con, "CONSTRUCTION")
		local params = c.params
		params.tramTrack = value
		return api.engine.util.proposal.createProposalReplaceConstruction(con, params)
	end)
	if not ok or not p then
		read.log("hubtrackproposal:" .. tostring(con), "tram track proposal for construction " .. tostring(con)
			.. " failed: " .. tostring(p))
		return done(false, "proposal")
	end
	local context = api.type.Context.new()
	context.player = read.player()
	send(api.cmd.makeWorldBuildProposalCmd(p, context, false, true), function(res, success)
		local msg, cost = answerOf(res)
		if success ~= true then
			read.log("hubtrack:" .. tostring(con), "tram track at construction " .. tostring(con) .. " refused: "
				.. tostring(msg or "no message"))
			return done(false, msg or "refused", cost)
		end
		if read.takesTrams(group) == false then
			read.log("hubtracknot:" .. tostring(group), "construction " .. tostring(con)
				.. " took tramTrack " .. value .. " but group " .. tostring(group) .. " reads no tram modes yet")
		end
		read.log("hubtrackok:" .. tostring(group), "tramTrack " .. value .. " at construction " .. tostring(con)
			.. " (group " .. tostring(group) .. ")", "info")
		build.touched = build.touched + 1
		done(true, nil, cost)
	end, { what = "hubTrack", construction = con, group = group, tramTrack = value })
end

-- Whether the hub (model.hub's form) takes no trams and cannot be given
-- tram track before the build: a station buses stop at, without tram
-- track, that read.stations found no way to give it (tramUpgrade false:
-- no construction with the param tramTrack, or tramNoRebuild, the rebuild
-- switched off with read.HUB_REBUILD). Known from the stations as read; a
-- rebuild the game refuses is only known in build.run. nil tramUpgrade
-- (not read) is not a refusal: the build asks the hub.
function build.hubRefusesTrams(hub)
	return hub ~= nil and hub.candId ~= nil and hub.busReady == true and hub.tramReady == false
		and (hub.tramUpgrade == false or hub.tramNoRebuild == true)
end

-- Lays the track of the tram groups (the reservation, made again from the
-- streets as they are now: placing a stop lays its street again as a new
-- edge), one street at a time. After a pass the streets are read again:
-- what still lacks track goes through once more (a street refused before
-- its neighbour had track may go after it), then what is left has failed.
--   jobs(): { lay = streets, laid = streets, want, noWay, left }
--     (model.trackJobs)
--   progress(i, n): the street being laid
-- done(summary) with summary = { want, total, laid, failed = { {id, node0,
-- node1, x0, y0, x1, y1, why} }, cost, noWay, wireTotal, wired, wireCost }:
-- wire* count the streets that had track and got only the catenary (want
-- "electric" on "plain" track; spec 6.3 BHP_WIRE_LAID tells them apart
-- from the streets laid from none), also in total, laid and cost.
build.TRACK_PASSES = 2

-- the tram ways joinTram could not make, counted over a laying of track
-- (layAll) for its one line, not one a node
-- (a stop placed outside a laying of track counts here too and is told
-- in the record only, its nodes' debug entries: layAll starts from 0)
build.tally = { unsure = 0, unsureNodes = 0, noconfig = 0, noconfigNodes = 0, proposals = 0 }

function build.layAll(jobs, progress, done)
	build.tally = { unsure = 0, unsureNodes = 0, noconfig = 0, noconfigNodes = 0, proposals = 0 }
	local first = jobs()
	local sum = { want = first.want, total = #first.lay, laid = 0, failed = {}, cost = 0, noWay = first.noWay or 0,
		wireTotal = 0, wired = 0, wireCost = 0 }
	local function wireOnly(e) return sum.want == "electric" and e.track == "plain" end
	for _, e in ipairs(first.lay) do if wireOnly(e) then sum.wireTotal = sum.wireTotal + 1 end end
	local why = {}
	local function pass(list, attempt)
		local i = 0
		local function nextStreet()
			i = i + 1
			local e = list[i]
			if not e then
				local again = jobs()
				sum.noWay = again.noWay or sum.noWay
				if #again.lay > 0 and attempt < build.TRACK_PASSES then return pass(again.lay, attempt + 1) end
				for _, f in ipairs(again.lay) do
					sum.failed[#sum.failed + 1] = { id = f.id, node0 = f.node0, node1 = f.node1, x0 = f.x0, y0 = f.y0,
						x1 = f.x1, y1 = f.y1, why = why[trackMod.pairKey(f.node0, f.node1)] or "notlaid" }
				end
				local t = build.tally
				pcall(trace.add, "build.trackSum", { want = sum.want, total = sum.total, laid = sum.laid,
					failed = #sum.failed, cost = sum.cost, noWay = sum.noWay, wired = sum.wired,
					unsure = t.unsure, noconfig = t.noconfig }, { level = "info" })
				if t.proposalError then
					read.log("trackproposal:" .. tostring(t.proposals) .. ":" .. t.proposalError,
						string.format("track proposal failed on %d streets, first street %s: %s", t.proposals,
						tostring(t.proposalStreet), t.proposalError), "warn", { what = "making the track's proposals",
						n = t.proposals, street = t.proposalStreet, got = t.proposalError })
				end
				if t.unsure + t.noconfig > 0 then
					read.log("trackways:" .. t.unsure .. ":" .. t.noconfig, string.format("tram ways through nodes not made: %d at %d nodes (two tram "
						.. "lanes one way), %d at %d nodes (not in the proposal's node configs)", t.unsure, t.unsureNodes,
						t.noconfig, t.noconfigNodes), "warn", { what = "joining the tram track through the nodes",
						unsure = t.unsure, unsureNodes = t.unsureNodes, noconfig = t.noconfig, noconfigNodes = t.noconfigNodes })
				end
				return done(sum)
			end
			progress(i, #list)
			local only = wireOnly(e)
			-- (its entry in the record: the nodes tell which street, its id
			-- changes when it is laid)
			build.layTrack(e.id, sum.want, function(ok, reason, cost)
				if ok and reason == nil then
					sum.laid = sum.laid + 1
					if cost then sum.cost = sum.cost + cost end
					if only then
						sum.wired = sum.wired + 1
						if cost then sum.wireCost = sum.wireCost + cost end
					end
				elseif not ok then
					why[trackMod.pairKey(e.node0, e.node1)] = reason
				end
				nextStreet()
			end, { node0 = e.node0, node1 = e.node1, pass = attempt, wireOnly = only or nil, left = first.left })
		end
		nextStreet()
	end
	if #first.lay == 0 then return done(sum) end
	pass(first.lay, 1)
end

-- The street and the share along it a hand stop goes on (at: its edge and
-- param), read from the game now: its own street, or the one laid in its
-- place since (handstop.resolve), never another near by: the player chose
-- it. at.without: the stops that go from there in the same request
-- (plan.markPlace's; read now); the stations are the third value. Returns the
-- street and the share, or nil and why ("nostreet", "taken", "street").
local function streetAt(x, y, at)
	local streets = read.streets({ x = x, y = y, radius = build.STOP_SEARCH }, 0)
	local e, param = hand.resolve(streets, { x = x, y = y, edge = at.edge, param = at.param }, build.HAND_NEAR)
	if not e then return nil, "nostreet" end
	if hand.streetWhy(e, hand.lengthOf(e)) then return nil, "street" end
	if e.objects or not e.free then
		local stations = {}
		for _, mark in ipairs(at.without or {}) do
			local now, why = build.stopNow(mark)
			if now and now.edge == e.id then
				for _, st in ipairs(now.stations) do stations[#stations + 1] = st end
			elseif not now and why ~= "gone" and why ~= "elsewhere" then
				return nil, "taken"
			end
		end
		-- (what else is on the street would have to stay beside the new stop)
		local okN, n = pcall(function() return #read.comp(e.id, "BASE_EDGE").objects end)
		if #stations == 0 or not okN or n ~= #stations then return nil, "taken" end
		return e, param, stations
	end
	return e, param
end

-- Asks the game whether a stop can go at `at` ({ x, y, edge, param }), as
-- the build would be asked but with nothing built. Once a click, not as the
-- mouse moves. Returns true, or false and why ("nostreet", "taken",
-- "street", "game") and the game's message. The real build is refused also
-- for messages and infos that are not critical, so any of them is a no
-- here. An evaluation that cannot be had is no refusal: true, "unchecked"
-- (the placing itself says when the game refuses).
function build.canPlaceAt(at)
	local e, param, without = streetAt(at.x, at.y, at)
	if not e then return false, param end
	local data = { edge = e.id, param = param, x = at.x, y = at.y }
	local player = read.player()
	local ok, proposal = pcall(stopProposal, e.id, build.stopResource(read.year()), player, nil, param, without)
	if not ok then
		failed("handproposal", "the proposal of a stop placed by hand", data, proposal)
		return false, "game", tostring(proposal)
	end
	local okD, pd = pcall(function()
		local context = api.type.Context.new()
		context.player = player
		return api.engine.util.proposal.makeProposalData(proposal, context)
	end)
	if not okD or pd == nil then
		failed("handcheck", "makeProposalData (whether a stop can go there)", data, okD and "no answer" or pd)
		return true, "unchecked"
	end
	local okE, critical, msg = pcall(function()
		local es = pd.errorState
		local first = (es.messages or {})[1]
		if first == nil then first = (es.infos or {})[1] end
		return es.critical == true, first
	end)
	if not okE then
		failed("handcheck", "reading errorState (whether a stop can go there)", data, critical)
		return true, "unchecked"
	end
	if critical or msg ~= nil then return false, "game", msg ~= nil and tostring(msg) or "critical" end
	return true
end

-- Places one stop near (x, y). done(group, x, y) with the station group of
-- the new stop and where it ended up, or done(nil, reason).
-- at: { edge, param } of a stop placed by hand: it goes on that street at
-- that place (streetAt); nil: the middle of the nearest free street.
-- at.without: the stops taken off that street in the same request
-- (plan.markPlace's). done is called once, also when the game's API raises
-- ("error").
function build.placeStop(x, y, name, done, at)
	-- the record: the stop asked, and the station group or the reason, and
	-- where it ended up
	local inner = done
	-- the street the stop went on, and its new id (placing a stop lays
	-- the street again, build.newEdgeOf)
	local street = {}
	done = function(group, a, b)
		pcall(trace.add, "stop.place", { name = name, x = x, y = y, group = group, why = group == nil and a or nil,
			px = group ~= nil and a or nil, py = group ~= nil and b or nil, edge = street.edge, param = street.param, newEdge = street.new,
			newFrom = street.from })
		return inner(group, a, b)
	end
	local answer, try = answering(done, function(err)
		failed("placestep", "placing a stop", { name = name, x = x, y = y, edge = street.edge }, err)
		done(nil, "error")
	end)
	done = answer
	try(function()
		local edge, param, without = nil, nil, nil
		if at then edge, param, without = streetAt(x, y, at) else edge = build.nearestFreeStreet(x, y, build.STOP_SEARCH) end
		if not edge then
			if at then failed("handstreet", "the street of a stop placed by hand", { name = name, edge = at.edge, x = x, y = y }, param) end
			return done(nil, at and param or "nostreet")
		end
		street.param = param
		local player = read.player()
		-- the stations around the street before and after are read around the
		-- same point, so a stop that was already there is never taken for the
		-- new one
		local mx, my = (edge.x0 + edge.x1) / 2, (edge.y0 + edge.y1) / 2
		-- (a long street's middle may be too far from a stop near its end)
		if param then mx, my = hand.pointAt(edge, param) end
		local before = streetStations(mx, my)
		-- (the ones that go: the new halves may get their numbers)
		for _, st in ipairs(without or {}) do before[st] = nil end
		local ok, proposal = pcall(stopProposal, edge.id, build.stopResource(read.year()), player, name, param, without)
		if not ok then
			read.log("proposal", "stop proposal failed: " .. tostring(proposal))
			return done(nil, "proposal")
		end
		local context = api.type.Context.new()
		context.player = player
		street.edge = edge.id
		send(api.cmd.makeWorldBuildProposalCmd(proposal, context, false, true), try(function(res, success, entities)
			if not success then
				-- (BHP-70: the game's refusal is a failure; the caller goes on
				-- with the other stops, placeAll, or ends there, run)
				failed("stop", "placing a stop (the game's answer)", { name = name, edge = edge.id, x = mx, y = my },
					answerOf(res) or ("answered " .. tostring(success)))
				return done(nil, "refused")
			end
			pcall(function()
				street.new, street.from = build.newEdgeOf(edge.id, edge.node0, edge.node1, entities)
				noteRenamed(edge.id, street.new, street.from, "stop")
			end)
			-- (the old one's halves would be taken for the new one's)
			if without and street.from == "same" then
				failed("movestands", "moving a stop the game says it did", { name = name, edge = edge.id }, "the street is as it was")
				return done(nil, "stands")
			end
			build.touched = build.touched + 1
			local okF, list = pcall(api.engine.util.octree.findEntitiesInCircle, api.type.Vec2f.new(mx, my), 120,
				api.type.ComponentType.STATION)
			if not okF then
				failed("newstop", "findEntitiesInCircle (the new stop)", { edge = edge.id, x = mx, y = my }, list)
			end
			for _, s in ipairs(okF and list or {}) do
				if not before[s] and read.comp(s, "EDGE_OBJECT") then
					local g = read.stationGroup(s)
					if g then
						local px, py = read.stationPosition(s)
						if name then
							-- (the stop is there, named or not)
							quietly("naming a stop", function()
								send(api.cmd.makeEntitySetNameCmd(g, name), function(_, okN)
									if okN ~= true then
										failed("stopnamecmd", "makeEntitySetNameCmd (the new stop's name)", { group = g, name = name },
											"answered " .. tostring(okN))
									end
								end, { what = "stopName", group = g })
							end)
						end
						return done(g, px or mx, py or my)
					end
				end
			end
			failed("stopfound", "finding the stop the game placed", { name = name, edge = edge.id, x = mx, y = my },
				"no new station near the street")
			done(nil, "notfound")
		end), { what = "stop", edge = edge.id, name = name })
	end)()
end

-- Takes a street stop out of the game: its street laid again without it
-- (removeProposal), everything read anew just before. done(true) when it is
-- gone (also when it was already), or done(false, why, n): build.stopNow's
-- reasons (n: its lines), "proposal" (something of the street cannot be
-- kept, nothing sent), "refused", "stands" (answered yes, and still there),
-- "error" (the game's API raised; done is called once then too). at:
-- { x, y } where the stop was when it was marked (build.stopNow).
function build.removeStop(group, done, at)
	local tell = traced("stop.remove", { group = group }, { "ok", "why", "n" }, done)
	local answer, try
	answer, try = answering(tell, function(err)
		failed("removestep", "deleting a stop", { group = group }, err)
		answer(false, "error")
	end)
	done = answer
	try(function()
		local now, why, n = build.stopNow({ entity = group, x = at and at.x, y = at and at.y })
		if not now then
			if why == "gone" then return done(true) end
			if why ~= "line" and why ~= "elsewhere" then failed("removestop", "reading a stop to delete", { group = group }, why) end
			return done(false, why, n)
		end
		local ok, p, n0, n1 = pcall(removeProposal, now)
		if not ok then
			failed("removeproposal", "the proposal of a street without its stop", { group = group, edge = now.edge }, p)
			return done(false, "proposal")
		end
		-- (a context that knocks nothing down: the street is laid where it was)
		local context = api.type.Context.new()
		context.player = read.player()
		context.cleanupStreetGraph, context.gatherBuildings, context.gatherFields = false, false, false
		send(api.cmd.makeWorldBuildProposalCmd(p, context, false, true), try(function(res, success, entities)
			if not success then
				failed("removestopcmd", "deleting a stop (the game's answer)", { group = group, edge = now.edge },
					answerOf(res) or ("answered " .. tostring(success)))
				return done(false, "refused")
			end
			local new, from = nil, nil
			pcall(function()
				new, from = build.newEdgeOf(now.edge, n0, n1, entities)
				noteRenamed(now.edge, new, from, "stop")
			end)
			build.touched = build.touched + 1
			local stands = from == "same"
			for _, st in ipairs(now.stations) do
				if read.edgeOfObject(st) ~= nil then stands = true end
			end
			if stands then
				failed("removestands", "deleting a stop the game says it did", { group = group, edge = now.edge, new = new }, "still there")
				return done(false, "stands")
			end
			done(true)
		end), { what = "stopRemove", edge = now.edge, group = group })
	end)()
end

-- Moves a stop of the game (s: the plan's stop, s.from what it is in the
-- game) to its new place. Along its own street in one request, the old one
-- off and the new one on: the station group stays. To another street the
-- new one first (a station group of its own, given the name), the old one
-- off when that is in the game. done(group, x, y, left) with the new
-- station group; left: why the old one is still there (build.removeStop's),
-- nil when it is gone. Or done(nil, why, nil, nil, n), nothing changed.
-- done is called once, also when the game's API raises ("error").
function build.moveStop(s, done)
	local mark = planMod.markPlace(s)
	local group = mark.entity
	-- the new one, once it is in the game: { group, x, y }
	local new = nil
	local answer, try
	answer, try = answering(done, function(err)
		failed("movestep", "moving a stop", { group = group, name = s.name }, err)
		if new then return answer(new[1], new[2], new[3], "error") end
		answer(nil, "error")
	end)
	done = answer
	try(function()
		local now, why, n = build.stopNow(mark)
		if not now and why ~= "gone" then
			if why ~= "line" and why ~= "elsewhere" then failed("movestop", "reading a stop to move", { group = group }, why) end
			return done(nil, why, nil, nil, n)
		end
		build.placeStop(s.x, s.y, s.name, try(function(g, x, y)
			if not g then return done(nil, x) end
			new = { g, x, y }
			-- (gone with the same request, or before)
			if g == group or not build.standing(now) then return done(g, x, y) end
			build.removeStop(group, function(ok, w) done(g, x, y, not ok and w or nil) end, mark)
		end), { edge = s.edge, param = s.param, without = now and { mark } or nil })
	end)()
end

-- Whether a stop read before (build.stopNow) is on a street now.
function build.standing(now)
	for _, st in ipairs(now and now.stations or {}) do
		if read.edgeOfObject(st) ~= nil then return true end
	end
	return false
end

local function passengerConfig()
	local pax = read.passengerCargo()
	local n = pax + 1
	pcall(function()
		for id in pairs(api.res.cargoTypeRep.getAll()) do
			if id + 1 > n then n = id + 1 end
		end
	end)
	local load, maxLoad = {}, {}
	for i = 1, n do load[i], maxLoad[i] = false, 1 end
	load[pax + 1] = true
	return load, maxLoad
end

-- The transport modes of a terminal as a set of numbers ({ [3] = true }),
-- read as the remote probe's line command reads them (STATION terminals[i]
-- transportModes: the enum's values as keys; the Yarmouth hub's four bus
-- platforms read 3 and 4 [計測], BUS and TRUCK in type.d.tl's order of
-- TransportMode [ソース]), joined with the modes stationGroupSystem.getCarriers
-- gives for that one terminal (what read.takesTrams goes by for the group):
-- a tram platform's own transportModes have not been read in a game, so
-- either source saying TRAM is taken. nil when neither can be read.
local function terminalModes(t, group, station, terminal)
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

-- The terminals of each station of a group as plain data:
-- stations[i][j] = { passengers = bool, modes = set or nil } (1-based here,
-- 0-based on the line stop). nil when the group cannot be read.
function build.groupTerminals(group)
	local g = read.comp(group, "STATION_GROUP")
	if not g then return nil end
	local out = {}
	local ok = pcall(function()
		for i, station in ipairs(g.stations) do
			local list = {}
			local sc = read.comp(station, "STATION")
			for j, t in ipairs(sc and sc.terminals or {}) do
				local pax = false
				pcall(function() pax = t.passengersLoad == true or t.passengersUnload == true end)
				list[j] = { passengers = pax, modes = terminalModes(t, group, i - 1, j - 1) }
			end
			out[i] = list
		end
	end)
	return ok and out or nil
end

-- The enum's values of the modes a line's vehicles need; nil when the enum
-- cannot be read (then no terminal can be told to take the vehicles).
local function vehicleModes()
	local ok, M = pcall(function()
		local TM = api.type.enum.TransportMode
		local function n(name) return tonumber(tostring(TM[name])) end
		return { BUS = n("BUS"), TRAM = n("TRAM"), ELECTRIC_TRAM = n("ELECTRIC_TRAM") }
	end)
	if not ok or not M or not M.BUS or not M.TRAM or not M.ELECTRIC_TRAM then return nil end
	return M
end
build.vehicleModes = vehicleModes

-- The other terminals of the preferred one's station that the line's
-- vehicles can use, 0-based, in order: the player does the fine tuning
-- (BHP-17: assigning all the platforms is enough), so the hub's
-- platforms all take the line and its buses do not queue at one. Only the
-- same station: the other station of a two-sided stop is the other side of
-- the street. A terminal must take passengers and every mode the vehicles
-- need: BUS for a bus line; for a tram line the tram modes of the preferred
-- terminal (TRAM, and ELECTRIC_TRAM where the preferred one has it), as the
-- line works there and an electric tram needs the catenary. Anything not
-- read: none (the line as before).
function build.alternativesFor(stations, station, terminal, kind, M)
	local list = stations and stations[station + 1]
	local preferred = list and list[terminal + 1]
	if not (M and preferred) then return {} end
	local need = {}
	if kind == "tram" then
		if not preferred.modes then return {} end
		for _, m in ipairs({ M.TRAM, M.ELECTRIC_TRAM }) do
			if preferred.modes[m] then need[#need + 1] = m end
		end
	else
		need[1] = M.BUS
	end
	if #need == 0 then return {} end
	local out = {}
	for j, t in ipairs(list) do
		local fits = j ~= terminal + 1 and t.passengers and t.modes ~= nil
		for _, m in ipairs(need) do
			if fits and not t.modes[m] then fits = false end
		end
		if fits then out[#out + 1] = j - 1 end
	end
	return out
end

-- The length of a game list (a userdata vector or a table) and one item of
-- it, read with # and an index as the game's vectors allow; 0 / nil when
-- it cannot be read.
local function count(list)
	if list == nil then return 0 end
	local ok, n = pcall(function() return #list end)
	return (ok and type(n) == "number") and n or 0
end
local function item(list, i)
	local ok, v = pcall(function() return list[i] end)
	if ok then return v end
	return nil
end
local function field(t, name)
	if t == nil then return nil end
	local ok, v = pcall(function() return t[name] end)
	if ok then return v end
	return nil
end

-- Which stop of a line's old stops each stop of the new order takes its
-- settings from (BHP-58): { [new index] = old index }, one old stop for at
-- most one new one (oneway.matchStops: a stop with the same stop after it
-- first, then by station group in the order they come). A new stop
-- matches nothing.
function build.matchStops(oldStops, groups)
	local n = count(oldStops)
	local og = {}
	for j = 1, n do og[j] = field(item(oldStops, j), "stationGroup") end
	return oneway.matchStops(og, n, groups)
end

-- The player's settings of an old stop on the new one (BHP-58): how it
-- loads, the waiting times, the stop config and the waypoints after it, as
-- the line manager left them. A field that cannot be read keeps BHP's
-- value. The waypoints are copied one by one into a list (the form the
-- e2e wrote back) with their tags, which stay
-- one per line as the old line had them.
-- Whether the player removed this one waypoint on the map (drop: makeLine's
-- opts.drop, plan.waypointKey's keys; group: the station group of the
-- stop it follows on the old line).
local function droppedOne(w, group, drop)
	if type(drop) ~= "table" or group == nil then return false end
	local ok, key = pcall(function()
		local ep = w.edgePos
		return planMod.waypointKey(group, ep.edgeId.entity, ep.edgeId.index, ep.param)
	end)
	return ok and key ~= nil and drop[key] == true
end

-- A stop's waypoints as a plain list (nil and unreadable ones left out,
-- and those dropped by key: group, drop as droppedOne's). skip: the place
-- of one of them left out too (build.editLine's dropWaypoint: that one
-- waypoint of that one stop, spec 11.48).
local function waypointList(o, group, drop, skip)
	local wp = field(o, "waypoints")
	local out = {}
	for k = 1, count(wp) do
		local w = item(wp, k)
		if w ~= nil and k ~= skip and not droppedOne(w, group, drop) then out[#out + 1] = w end
	end
	return out
end

-- noWaypoints: its waypoints are not kept on it (build.makeLine,
-- oneway.waypointFate: the stop after it is another one now, its leg is
-- run the other way, or the player removed them). group, drop, skip: the
-- waypoints left out (waypointList).
local function keepSettings(s, o, noWaypoints, group, drop, skip)
	for _, name in ipairs({ "loadMode", "minWaitingTime", "maxWaitingTime", "maxAdditionalWaitingTime", "stopConfig" }) do
		local v = field(o, name)
		if v ~= nil then pcall(function() s[name] = v end) end
	end
	if noWaypoints then return end
	if count(field(o, "waypoints")) > 0 then
		local keep = waypointList(o, group, drop, skip)
		local ok, err = pcall(function() s.waypoints = keep end)
		if not ok then failed("keepwaypoints", "keeping a stop's waypoints", { group = group, n = #keep }, err) end
	end
end

-- The lanes of a street's transport network as oneway.oppositeLane takes
-- them: { {index (0-based), from, to (conns[1], conns[2] node entities: a
-- lane runs conns[1] -> conns[2]), modes, offset
-- (geometry.params.offset)} }; {} when the street has none to read.
function build.streetLanes(entity)
	local out = {}
	local tn = read.comp(entity, "TRANSPORT_NETWORK")
	if not tn then return out end
	-- (one entry for the street: its lanes' first failure)
	local why = nil
	local okE, errE = pcall(function()
		for i, e in ipairs(tn.edges) do
			local l = { index = i - 1, modes = {} }
			local okC, errC = pcall(function() l.from, l.to = e.conns[1].entity, e.conns[2].entity end)
			if not okC then why = why or ("conns: " .. tostring(errC)) end
			local okM, errM = pcall(function()
				for k, on in pairs(e.transportModes) do
					local n = tonumber(tostring(k))
					if n and (on == true or on == 1) then l.modes[n] = true end
				end
			end)
			if not okM then why = why or ("transportModes: " .. tostring(errM)) end
			local okO, errO = pcall(function() l.offset = e.geometry.params.offset end)
			if not okO then why = why or ("offset: " .. tostring(errO)) end
			out[#out + 1] = l
		end
	end)
	if not okE then why = why or ("edges: " .. tostring(errE)) end
	if why then failed("streetlanes", "reading a street's TRANSPORT_NETWORK lanes", { street = entity }, why) end
	return out
end

-- The modes a line's vehicles take one of, for oneway.oppositeLane (nil M:
-- none, so no lane is found and every waypoint stays where it is)
local function wantModes(kind, M)
	if not M then return {} end
	if kind == "tram" then return { M.TRAM, M.ELECTRIC_TRAM } end
	return { M.BUS }
end

-- A waypoint moved to the lane of its street the other way (spec 11.28:
-- the waypoint goes to the opposite lane), its tag kept
-- (unique on the line as it was). nil when it stays as it is: no lane the
-- other way (a one-way street: kept on its lane rather than removed), a
-- waypoint with no edgePos, or one
-- not read. lanesOf: entity -> lanes, kept for one line.
local function flipWaypoint(w, want, lanesOf)
	local ok, nw = pcall(function()
		local ep = w.edgePos
		local ent, idx, param = ep.edgeId.entity, ep.edgeId.index, ep.param
		local other = oneway.oppositeLane(lanesOf(ent), idx, want)
		if other == nil then return nil end
		local x = api.type.Waypoint.new()
		local e = api.type.EdgePos.new()
		e.edgeId = api.type.EdgeId.new(ent, other)
		e.param = oneway.flipParam(param)
		x.edgePos = e
		x.tag = w.tag
		return x
	end)
	if ok then return nw end
	return nil
end
build._flipWaypoint = flipWaypoint

-- One of a BHP group's waypoints as plain values ({ entity, lane, param }:
-- waypoints.leg's, the street edge's lane and where on it), or nil when a
-- part is not a number the game takes (an id below 0 or not whole, a
-- param off 0..1 or NaN).
local function plainWaypoint(w)
	if type(w) ~= "table" then return nil end
	local e, l, p = w.entity, w.lane, w.param
	if type(e) ~= "number" or e < 0 or e % 1 ~= 0 or type(l) ~= "number" or l < 0 or l % 1 ~= 0 then return nil end
	if type(p) ~= "number" or p ~= p or p < 0 or p > 1 then return nil end
	return { entity = e, lane = l, param = p }
end
build._plainWaypoint = plainWaypoint

-- The waypoints each stop of a BHP group's line gets (spec 4.5 1・4,
-- 11.36): wp = { mode = "replace", legs = { [i] = {
-- waypoints = { {entity, lane, param} } } } } (leg i runs from stop i to
-- the next: its waypoints go after stop i, engine.d.tl Line.Stop) or {
-- mode = "clear" } (none on any stop: a bus group back to Vanilla from
-- BHP's ways, its own or a tram group's, 4.5 8, 11.44). Returns
-- { [i] = the plain waypoints } for n stops and the stops whose waypoints were left out ({ {stop, why} }: a
-- leg with a part the game does not take puts none, not half its way).
local function bhpPlaced(wp, n)
	local out, bad = {}, {}
	local legs = wp.mode == "replace" and type(wp.legs) == "table" and wp.legs or {}
	for i = 1, n do
		local leg = legs[i]
		local list = type(leg) == "table" and type(leg.waypoints) == "table" and leg.waypoints or {}
		local plain = {}
		for k = 1, #list do
			local p = plainWaypoint(list[k])
			if p == nil then
				plain = {}
				bad[#bad + 1] = { stop = i, why = "part" }
				break
			end
			plain[#plain + 1] = p
		end
		out[i] = plain
	end
	return out, bad
end

-- A new waypoint of the game on a street edge's lane (tag -1: the game
-- gives each of the line's a tag of its own).
local function newWaypoint(p)
	local x = api.type.Waypoint.new()
	local e = api.type.EdgePos.new()
	e.edgeId = api.type.EdgeId.new(p.entity, p.lane)
	e.param = p.param
	x.edgePos = e
	x.tag = -1
	return x
end

-- The platform of a BHP group's hub stop (spec 4.5 5, 5.7 4, 11.36: BHP
-- picks it, for this stop only): h = model.buildWaypoints' hub ({ node:
-- the vehicle node's key of
-- the platform picked, same: the keys of the platforms of the same way,
-- nil when not told; how }). The station group's stations and terminals
-- are read and the one whose vehicleNodeId is h.node is the stop's
-- (station, terminal: 0-based, Line.Stop's; found by its node, not by a
-- place in a list, so a terminal with no vehicle node shifts nothing).
-- Its alternatives: those of h.same of the same station (the other station
-- of a two-sided stop is the other side of the street, as
-- build.alternativesFor) on a terminal that takes passengers and buses;
-- when the same way is not told
-- (a hub by the street, a terminal whose loop is not found: h.same nil),
-- the station's all as for any stop (build.alternativesFor, BHP-17).
-- Returns { station, terminal, alternatives = { {station, terminal} },
-- how } or { why ("noNode": no platform of the group has that node,
-- "noGroup": the group not read) }.
function build.hubPlatform(group, h, kind, M)
	if type(h) ~= "table" or h.node == nil then return { why = type(h) == "table" and h.why or "noNode" } end
	local sg = read.comp(group, "STATION_GROUP")
	if not sg then return { why = "noGroup" } end
	local at = {}
	pcall(function()
		for si, station in ipairs(sg.stations) do
			local sc = read.comp(station, "STATION")
			for ti, t in ipairs(sc and sc.terminals or {}) do
				local okK, key = pcall(function() return lanesMod.keyOf(t.vehicleNodeId) end)
				if okK and key ~= nil and at[key] == nil then at[key] = { station = si - 1, terminal = ti - 1 } end
			end
		end
	end)
	local pick = at[h.node]
	if pick == nil then return { why = "noNode" } end
	local out = { station = pick.station, terminal = pick.terminal, alternatives = {}, how = h.how }
	local terms = build.groupTerminals(group)
	if type(h.same) == "table" then
		for _, key in ipairs(h.same) do
			local p = at[key]
			local t = p and terms and terms[p.station + 1] and terms[p.station + 1][p.terminal + 1]
			-- (one of the line's modes: a bus line's BUS; a tram group is no
			-- BHP group, 5.6)
			local fits = false
			if t and t.passengers and t.modes ~= nil then
				for _, mode in ipairs(wantModes(kind, M)) do
					if t.modes[mode] then fits = true end
				end
			end
			if fits and p.station == pick.station and p.terminal ~= pick.terminal then
				out.alternatives[#out.alternatives + 1] = { station = p.station, terminal = p.terminal }
			end
		end
	else
		for _, t in ipairs(build.alternativesFor(terms, pick.station, pick.terminal, kind, M)) do
			out.alternatives[#out.alternatives + 1] = { station = pick.station, terminal = t }
		end
	end
	return out
end

-- The platform of a stop of a BHP group that is not its paired hub (spec
-- 4.5 5b, 11.37: BHP sets the platform, also at a bus terminal that is
-- not the hub, with no other platform): p =
-- model.stopPlatforms' entry ({ node: the vehicle node's key where its BHP
-- way arrives, alts: "station" or "none" }). The platform is found by its
-- node among the group's stations' terminals (as build.hubPlatform). Its
-- alternatives: alts "station", the other passenger platforms of its own
-- station that take the line's vehicles (build.alternativesFor: the other
-- station of a two-sided stop is the other side of the street, never one);
-- "none", none. Returns { station, terminal, alternatives = { {station,
-- terminal} } } or { why ("noLeg": no BHP way at the stop; "noNode": no
-- platform of the group has that node; "noGroup": the group not read) }.
function build.stopPlatform(group, p, kind, M)
	if type(p) ~= "table" then return { why = "noLeg" } end
	if p.node == nil then return { why = p.why or "noLeg" } end
	local sg = read.comp(group, "STATION_GROUP")
	if not sg then return { why = "noGroup" } end
	local pick = nil
	pcall(function()
		for si, station in ipairs(sg.stations) do
			local sc = read.comp(station, "STATION")
			for ti, t in ipairs(sc and sc.terminals or {}) do
				local okK, key = pcall(function() return lanesMod.keyOf(t.vehicleNodeId) end)
				if pick == nil and okK and key ~= nil and key == p.node then pick = { station = si - 1, terminal = ti - 1 } end
			end
		end
	end)
	if pick == nil then return { why = "noNode" } end
	local out = { station = pick.station, terminal = pick.terminal, alternatives = {} }
	if p.alts ~= "none" then
		for _, t in ipairs(build.alternativesFor(build.groupTerminals(group), pick.station, pick.terminal, kind, M)) do
			out.alternatives[#out.alternatives + 1] = { station = pick.station, terminal = t }
		end
	end
	return out
end

-- The old stop's platform when it has one (station and terminal 0 or more)
local function keptTerminal(o)
	local st, t = field(o, "station"), field(o, "terminal")
	if type(st) == "number" and st >= 0 and type(t) == "number" and t >= 0 then return st, t end
	return nil
end

-- The game's Line component for station groups in order. The terminals
-- come from lineSystem.getBestLineAssignment, as the line manager picks them
-- (line_util.tl autoAssignTerminals): a two-sided stop is two stations in
-- one group, and the side depends on the direction. The preferred
-- terminal's station-mates that the vehicles can use are its alternative
-- terminals (build.alternativesFor). kind: "bus" or "tram" (nil = bus).
-- old: the line's LINE component when an existing line is rewritten (nil
-- for a new line). A stop that stays on the line (build.matchStops) keeps
-- what the player set on it: how it loads, the waiting times and the stop
-- config (BHP-58); only the new stops get BHP's
-- values. Its platform is the game's answer and BHP's alternatives, as a
-- new stop's (a reorder should make the route anew; the game always picks
-- the platform, as a kept platform of a stop
-- now come to from another stop made the vehicles go round the block to reach
-- it); the old platform only where the game gives no answer for the stop (not
-- 0 / 0).
-- Its waypoints (the way after it) go as oneway.waypointFate says: kept
-- when the stop after it is the same as before, gone when another stop
-- follows now, and a leg the new order runs the other way only (spec 11.28,
-- oneway.turnedLegs) gives its waypoints, last first and each on the lane
-- of its street the other way, to the new stop whose leg is that leg
-- turned. A new stop's own kept waypoints come first, then the moved ones.
-- mirror: for the second line of a loop both ways made new, the first
-- line's LINE component: its waypoints go to the second line so;
-- nothing else of it is copied.
-- opts: { keepPlatforms (turning a line round, spec 11.26 11b: the same
-- ring started elsewhere, so every stop keeps its platform and its
-- alternatives as they were; build.rotateLine, build.editLine), drop
-- ({ [tostring(station group)] = true }: the stops none of whose waypoints
-- is kept or moved; and { [plan.waypointKey] = true }: a single waypoint
-- neither kept nor moved. No plan gives one since spec 11.48: kept for the
-- old stop's form), dropAt ({ [old stop j] = q }: the q-th waypoint of the
-- old line's stop j left out, that stop only: build.editLine, spec 11.48),
-- waypoints (a BHP group's, spec 4.5 1・5・6・8, 11.36: bhpPlaced's wp;
-- every stop gets those of its leg in place of all it had, none kept,
-- moved or mirrored from the old line or mirror (a loop's second line
-- gets its own BHP way's, model.buildWaypoints, spec 4.5 6, 11.37); hub
-- (model.buildWaypoints'): the hub stop gets the platform BHP picked and
-- its alternatives of the same way, build.hubPlatform, in place of the
-- game's; platforms (model.stopPlatforms'): every other stop given one
-- gets the platform its BHP way arrives at, build.stopPlatform, in place
-- of the game's (spec 4.5 5b, 11.37), a stop it is not found for the
-- game's and one warn; nil: the waypoints as above), platforms (spec 5.8,
-- 11.49: a row a stop { node, alts = "same" | "station" | "none" |
-- "stationAll", same, how } in place of the game's answer, the one table
-- of the hub's and the other stops' platforms; a standard bus group's,
-- model.vanillaPlatforms: its waypoints still as above, kept, moved or
-- dropped; the 11.28 rule of a turned stop's platform is then not used:
-- every stop is put) }.
-- Returns the line, and with opts.waypoints what each stop got ({ [i] =
-- { {entity, lane, param} } }, the build's built.waypointsSent) and {
-- hub (build.hubPlatform's answer, nil when none was given),
-- platformFallback ({ "stop:why" }: the stops left on the game's
-- platform; with platforms only), platformsSent (a "replace" line's
-- stops as sent, also a line given opts.platforms; build.platformOf's),
-- platformBy ({ [i] = "bhp" | "game" | "kept" }), keptWaypoints (a line
-- with no BHP waypoints: { stops = how many keep waypoints, legs = those
-- stops' i }) }.
function build.makeLine(groups, lineEntity, kind, old, mirror, opts)
	opts = type(opts) == "table" and opts or {}
	local wpMode = type(opts.waypoints) == "table" and opts.waypoints.mode or nil
	local wpOpt = (wpMode == "replace" or wpMode == "clear") and opts.waypoints or nil
	local M = vehicleModes()
	local oldStops = field(old, "stops")
	local n = count(oldStops)
	local og = {}
	for j = 1, n do og[j] = field(item(oldStops, j), "stationGroup") end
	local fate, match, turned = {}, {}, {}
	if oldStops ~= nil then fate, match, turned = oneway.waypointFate(og, n, groups, opts.drop) end
	local want = wantModes(kind, M)
	local lanes = {}
	local function lanesOf(e)
		if lanes[e] == nil then lanes[e] = build.streetLanes(e) end
		return lanes[e]
	end
	local function flip(w) return flipWaypoint(w, want, lanesOf) end
	-- moved[new index]: the waypoints a turned leg gives that stop
	local moved = {}
	local function move(from, legs, gone)
		for j, i in pairs(legs) do
			if not (gone and gone[j]) then
				local o = item(from, j)
				local skip = from == oldStops and type(opts.dropAt) == "table" and opts.dropAt[j] or nil
				local wl = waypointList(o, field(o, "stationGroup"), opts.drop, skip)
				if #wl > 0 then moved[i] = oneway.reverseWaypoints(wl, flip) end
			end
		end
	end
	-- (a turned leg of a stop whose waypoints the player removed moves none)
	local removed = {}
	for j, f in pairs(fate) do if f == "removed" then removed[j] = true end end
	-- (a BHP group's every stop gets BHP's own: nothing moved or mirrored,
	-- so no lane of the other way is read)
	if not wpOpt then move(oldStops, turned, removed) end
	local mirrorStops = (oldStops == nil and not wpOpt) and field(mirror, "stops") or nil
	if mirrorStops ~= nil then
		local mn = count(mirrorStops)
		local mg = {}
		for j = 1, mn do mg[j] = field(item(mirrorStops, j), "stationGroup") end
		move(mirrorStops, oneway.turnedLegs(mg, mn, groups))
	end
	-- a BHP group's waypoints, the same in both rounds below; a stop whose
	-- leg cannot be put gets none (said once a line)
	local placedWp, badWp, wpFailed = nil, nil, {}
	local wpInfo = {}
	if wpOpt then
		placedWp, badWp = bhpPlaced(wpOpt, #groups)
		if #badWp > 0 then
			failed("bhpwaypoint", "putting a BHP group's waypoints (those stops' legs get none: the game's way there)",
				{ line = lineEntity or -1, stops = #badWp, first = badWp[1].stop }, badWp[1].why)
		end
	end
	-- the platforms BHP picked (spec 4.5 5・5b, 5.8, 11.49): one table, a
	-- row a stop ({ node, alts = "same" | "station" | "none" | "stationAll",
	-- same, how }), in place of the game's answer. opts.platforms (a
	-- standard bus group's, every stop "station"), else a BHP group's
	-- waypoints' platforms, its hub (wpOpt.hub) a row of the same table
	-- ("same" with the platforms of the same way, "stationAll" when the way
	-- is not told). The hub's row first: when it is not found, the stop's
	-- row of the platforms (the hub with no pair) [as before 11.49]. A row
	-- not found keeps the game's: one warn a line (the hub's "bhphub", the
	-- others' "bhpplatform:<why>"), wpInfo.platformFallback for the record
	local platSet = {}
	local hubStop = nil
	local function resolve(i, row)
		if type(row) ~= "table" then return false, "noLeg" end
		local ok, r
		if row.alts == "same" or row.alts == "stationAll" then
			ok, r = pcall(build.hubPlatform, groups[i], { node = row.node, why = row.why,
				same = row.alts == "same" and row.same or nil, how = row.how }, kind, M)
		else
			ok, r = pcall(build.stopPlatform, groups[i], row, kind, M)
		end
		if ok and type(r) == "table" and r.station ~= nil then return true, r end
		return false, ok and type(r) == "table" and r.why or "error", not ok and r or nil
	end
	if wpOpt and type(wpOpt.hub) == "table" then
		hubStop = type(wpOpt.hub.stop) == "number" and wpOpt.hub.stop or 1
		local h = wpOpt.hub
		local okH, r = pcall(build.hubPlatform, groups[hubStop], h, kind, M)
		wpInfo.hub = okH and type(r) == "table" and r or { why = "error" }
		if wpInfo.hub.station ~= nil then
			platSet[hubStop] = wpInfo.hub
			platSet[hubStop].isHub = true
		elseif h.node ~= nil then
			failed("bhphub", "putting a BHP group's hub stop on the platform it picked (the game's platform there)",
				{ line = lineEntity or -1, group = groups[hubStop], node = h.node }, okH and wpInfo.hub.why or r)
		end
	end
	local rows = type(opts.platforms) == "table" and opts.platforms
		or (wpOpt and type(wpOpt.platforms) == "table" and wpOpt.platforms) or nil
	if rows then
		wpInfo.platformFallback = {}
		local first = nil
		for i = 1, #groups do
			local row = rows[i]
			if row ~= nil and platSet[i] == nil then
				local okS, r, err = resolve(i, row)
				if okS then
					platSet[i] = r
				else
					wpInfo.platformFallback[#wpInfo.platformFallback + 1] = tostring(i) .. ":" .. tostring(r)
					first = first or { stop = i, why = r, err = err }
				end
			end
		end
		-- (one warn a line and a why in a Lua state: a standard group whose
		-- stop has no leg is built again and again; the record keeps
		-- platformFallback each time)
		local said = first and (tostring(lineEntity or table.concat(groups, ",")) .. ":" .. tostring(first.why)) or nil
		if said and platformWarned[said] then first = nil end
		if said and first then platformWarned[said] = true end
		if first then
			local name = nil
			pcall(function() name = read.name(groups[first.stop]) end)
			failed("bhpplatform:" .. tostring(first.why), "putting a BHP group's stop " .. tostring(first.stop) .. " ("
				.. tostring(name) .. ") on the platform its BHP way arrives at (the game's platform there)", { line = lineEntity or -1, stop = first.stop, group = groups[first.stop],
				name = name, stops = #wpInfo.platformFallback }, first.err or first.why)
		end
	end
	-- each stop's platform by whom (the record build.line's platformBy:
	-- "bhp", "game", "kept")
	local platformBy = {}
	local fellBack = {}
	local function stops(assign)
		local list = {}
		for i, g in ipairs(groups) do
			local s = api.type.Line.Stop.new()
			s.stationGroup = g
			local j = match[i]
			local o = j and item(oldStops, j) or nil
			local keptStation, keptTerm = keptTerminal(o)
			local a = assign and assign[i]
			local gameStation = a and type(a.station) == "number" and a.station >= 0 and a.station or nil
			local gameTerm = a and type(a.terminal) == "number" and a.terminal >= 0 and a.terminal or nil
			-- BHP's platform in place of the game's (the hub's or another
			-- stop's: one table, above; not in the first round, which asks
			-- the game)
			local put = assign ~= nil and platSet[i] or nil
			local platHere = put ~= nil and not put.isHub
			-- (hubHere: BHP puts this stop's platform, the hub's or this one's)
			local hubHere = put ~= nil
			if hubHere then gameStation, gameTerm = nil, nil end
			-- the old platform: on a turn (keepPlatforms, the same ring, not
			-- passed the other way), else only where the game gave no
			-- platform for the stop. Not in the first round (assign nil),
			-- which asks the game without them
			-- the game gave this stop no platform: 0 / 0 (said once a line, below)
			if assign and not hubHere and (gameStation == nil or gameTerm == nil) then fellBack[#fellBack + 1] = g end
			local keep = false
			if hubHere then
				s.station, s.terminal = put.station, put.terminal
				if #put.alternatives > 0 then
					local ok, err = pcall(function()
						local terminals = {}
						for _, t in ipairs(put.alternatives) do
							terminals[#terminals + 1] = api.type.StationTerminal.new(t.station, t.terminal)
						end
						s.alternativeTerminals = terminals
					end)
					if not ok then
						failed(platHere and "stopalts" or "hubalts", "setting a BHP stop's alternativeTerminals ("
							.. (platHere and "its station's" or "the same way") .. ")", { group = g,
							station = put.station, n = #put.alternatives }, err)
					end
				end
			elseif assign and keptStation then
				if opts.keepPlatforms then
					keep = not (j and oneway.turnedStop(turned, j, n))
				else
					keep = gameStation == nil or gameTerm == nil
				end
			end
			if assign then platformBy[i] = hubHere and "bhp" or (keep and "kept" or "game") end
			if hubHere then
				-- (set above)
			elseif keep then
				-- the platform the line used, with the alternatives as they were
				s.station, s.terminal = keptStation, keptTerm
				local alts = field(o, "alternativeTerminals")
				if alts ~= nil then
					local ok, err = pcall(function() s.alternativeTerminals = alts end)
					if not ok then failed("keepalts", "keeping a stop's alternativeTerminals", { group = g, line = lineEntity }, err) end
				end
			else
				s.station = gameStation or (assign and 0 or -1)
				s.terminal = gameTerm or (assign and 0 or -1)
			end
			-- only where the game chose the terminal: a stop put on 0 / 0 for
			-- want of an answer gets nothing added
			if not keep and gameStation and gameTerm then
				local alts = build.alternativesFor(build.groupTerminals(g), gameStation, gameTerm, kind, M)
				if #alts > 0 then
					local ok, err = pcall(function()
						local terminals = {}
						for _, t in ipairs(alts) do terminals[#terminals + 1] = api.type.StationTerminal.new(gameStation, t) end
						s.alternativeTerminals = terminals
					end)
					if not ok then
						failed("alts", "setting a stop's alternativeTerminals", { group = g, station = gameStation,
							terminals = alts }, err)
					end
				end
			end
			local okL, errL = pcall(function() s.loadMode = api.type.Line.LoadMode.LOAD_IF_AVAILABLE end)
			if not okL then failed("loadmode", "setting a stop's loadMode", { group = g }, errL) end
			-- buses wait 30 s at most, the line manager's default for road stops
			local okW, errW = pcall(function() s.maxAdditionalWaitingTime = 30 end)
			if not okW then failed("wait", "setting a stop's maxAdditionalWaitingTime", { group = g }, errW) end
			local cfg = s.stopConfig
			cfg.load, cfg.maxLoad = passengerConfig()
			cfg.forceUnload = false
			s.stopConfig = cfg
			local keepWp = j ~= nil and fate[j] == "keep"
			local skip = j and type(opts.dropAt) == "table" and opts.dropAt[j] or nil
			if o ~= nil then keepSettings(s, o, not keepWp, og[j], opts.drop, skip) end
			if moved[i] then
				local all = (o ~= nil and keepWp) and waypointList(o, og[j], opts.drop, skip) or {}
				for _, w in ipairs(moved[i]) do all[#all + 1] = w end
				local ok, err = pcall(function() s.waypoints = all end)
				if not ok then
					failed("movewaypoints", "setting a stop's waypoints (moved to the other side)", { group = g,
						n = #all }, err)
				end
			end
			-- (a stop with none to put and none kept is left as made: an
			-- empty list is never sent where there was nothing to take off)
			if placedWp and (#(placedWp[i] or {}) > 0 or count(field(s, "waypoints")) > 0) then
				-- BHP's in place of every one the stop had (kept by
				-- keepSettings above or none): its leg's, or none at all
				local okB, errB = pcall(function()
					local all = {}
					for _, p in ipairs(placedWp[i] or {}) do all[#all + 1] = newWaypoint(p) end
					s.waypoints = all
				end)
				if not okB then
					-- (none rather than the old ones: what the stop had is not
					-- BHP's way; said once a stop, not again in the second round)
					pcall(function() s.waypoints = {} end)
					if not wpFailed[i] then
						wpFailed[i] = true
						failed("bhpwaypoints", "setting a stop's BHP waypoints (none on it: the game's way there)",
							{ group = g, line = lineEntity or -1, stop = i }, errB)
					end
				end
			end
			list[#list + 1] = s
		end
		return list
	end
	local line = api.type.Line.new()
	fellBack = {}
	line.stops = stops(nil)
	fellBack = {}
	local ok, assign = pcall(api.engine.system.lineSystem.getBestLineAssignment, lineEntity or -1, line, true)
	if not ok then
		-- (every stop then gets station and terminal 0, stops' fallback)
		failed("assign", "getBestLineAssignment (the stops' platforms; each stop set to 0/0 instead)",
			{ line = lineEntity or -1, stops = groups }, assign)
	end
	local sentStops = stops(ok and assign or {})
	line.stops = sentStops
	-- a line written back keeps its own cargo filters and reservation
	-- priority (BHP-101): a new Line has the game's defaults, and base's
	-- line manager copies the two from the old line on an update
	-- (manager_window.tl 6755-6756, line_util.tl 120-121; both on 40444's
	-- Line, engine.d.tl 555-556). A new line (no old) sets neither.
	-- vehicleInfo is not copied: base's update does not either
	if old ~= nil then
		for _, name in ipairs({ "customFilters", "reservationPriority" }) do
			local v = field(old, name)
			if v ~= nil then
				local okF, errF = pcall(function() line[name] = v end)
				if not okF then
					failed("keepline:" .. name, "keeping the line's " .. name .. " (the game's default then)",
						{ line = lineEntity or -1 }, errF)
				end
			end
		end
	end
	-- (only when the game answered: its failure is said above)
	if ok and #fellBack > 0 then
		failed("assignstop", "getBestLineAssignment gave no platform (those stops on 0/0 or the old one)",
			{ line = lineEntity or -1, stops = fellBack }, "none")
	end
	-- (what each stop got: none on a stop whose waypoints could not be set)
	for i in pairs(wpFailed) do placedWp[i] = {} end
	wpInfo.platformBy = platformBy
	-- a standard line's stops that keep hand waypoints (spec 5.8 の読む口:
	-- the line manager's waypoints kept or moved; BHP's platform may not be
	-- the side they were put for): { stops, legs = { stop i } }
	if not wpOpt then
		local kw = { stops = 0, legs = {} }
		for i, st in ipairs(sentStops) do
			if count(field(st, "waypoints")) > 0 then
				kw.stops = kw.stops + 1
				kw.legs[#kw.legs + 1] = i
			end
		end
		wpInfo.keptWaypoints = kw
	end
	-- a BHP line's platforms as sent (built.platforms' sent, spec 4.5 9; a
	-- standard group's given platforms too, spec 5.8)
	if (wpOpt and wpOpt.mode == "replace") or rows ~= nil then
		wpInfo.platformsSent = {}
		-- (the Lua list stops() made: line.stops read back is the game's
		-- list, which ipairs may not walk)
		for i, st in ipairs(sentStops) do wpInfo.platformsSent[i] = build.platformOf(st) end
	end
	return line, placedWp, wpInfo
end

-- makeLine's platformBy as one text for the record (build.line: "bhp,game,
-- kept" a stop; the record keeps three tables deep), nil for none.
local function byText(info)
	local by = type(info) == "table" and type(info.platformBy) == "table" and info.platformBy or nil
	if by == nil then return nil end
	local out = {}
	for i = 1, #by do out[i] = tostring(by[i]) end
	return #out > 0 and table.concat(out, ",") or nil
end

-- makeLine's platformFallback as one text ("stop:why", "," between), nil
-- for none.
local function fallText(info)
	local f = type(info) == "table" and type(info.platformFallback) == "table" and info.platformFallback or nil
	return f and #f > 0 and table.concat(f, ",") or nil
end

-- A stop's platform as plain values: { station, terminal,
-- alternativeTerminals = { {station, terminal} } } (an alternative that
-- does not read is left out); nil when the stop does not read. # and an
-- index, as the game's lists allow.
function build.platformOf(st)
	if st == nil then return nil end
	local station, terminal = field(st, "station"), field(st, "terminal")
	if type(station) ~= "number" or type(terminal) ~= "number" then return nil end
	local out = { station = station, terminal = terminal, alternativeTerminals = {} }
	local alts = field(st, "alternativeTerminals")
	for k = 1, count(alts) do
		local a = item(alts, k)
		local as, at = field(a, "station"), field(a, "terminal")
		if type(as) == "number" and type(at) == "number" then
			out.alternativeTerminals[#out.alternativeTerminals + 1] = { station = as, terminal = at }
		end
	end
	return out
end

-- The platforms a line of the game has as read now: { [stop] =
-- build.platformOf's } (built.platforms' read, spec 4.5 9); nil when the
-- line's stops are not read.
function build.linePlatforms(line)
	local comp = read.comp(line, "LINE")
	local stops = field(comp, "stops")
	if stops == nil then return nil end
	local out = {}
	for j = 1, count(stops) do out[j] = build.platformOf(item(stops, j)) or false end
	return out
end

-- The waypoints a line of the game has after each stop as read now:
-- { [stop] = { {entity, lane, param} } } (an entry that does not read is
-- left out of its stop's list, counted in the second answer), nil when
-- the line's stops are not read. # and an index, as makeLine reads the
-- game's lists (a userdata has no ipairs).
function build.lineWaypoints(line)
	local comp = read.comp(line, "LINE")
	local stops = field(comp, "stops")
	if stops == nil then return nil, 0 end
	local out, unread = {}, 0
	for j = 1, count(stops) do
		local wps = field(item(stops, j), "waypoints")
		local list = {}
		for k = 1, count(wps) do
			local okP, p = pcall(function()
				local ep = item(wps, k).edgePos
				return { entity = ep.edgeId.entity, lane = ep.edgeId.index, param = ep.param }
			end)
			if okP and type(p) == "table" then list[#list + 1] = p else unread = unread + 1 end
		end
		out[j] = list
	end
	return out, unread
end

-- One part as base's vehicle_util.makePart makes it (one LoadConfig of
-- index 0 per compartment of the model, vehicle_util.tl 8-28) and its
-- buy fills it (vehicle_react_util.tl 333-340: autoLoadConfig true per
-- load config, purchaseTime the game time), maintenanceState 1 as base's
-- duplicate sets it (manager_window.tl 8744-8747) [ソース]. The colour is
-- not copied (the game's own). nil and why when the model's compartments
-- cannot be read: a part without them is not sent.
local function partFor(modelId, gameTime, reversed)
	local okC, comps = pcall(function() return api.res.modelRep.get(modelId).metadata.transportVehicle.compartments end)
	if not okC or comps == nil then return nil, "nomodel" end
	local loads, auto = {}, {}
	local okL, err = pcall(function()
		for _ in ipairs(comps) do
			local lc = api.type.LoadConfig.new()
			lc.loadConfigIndex = 0
			loads[#loads + 1] = lc
			auto[#auto + 1] = true
		end
	end)
	if not okL then return nil, "nomodel" end
	local part = api.type.TransportVehiclePart.new()
	part.part.modelId = modelId
	part.part.reversed = reversed == true
	part.part.compartment2loadConfig = loads
	part.autoLoadConfig = auto
	part.purchaseTime = gameTime
	local okS, errS = pcall(function() part.maintenanceState = 1 end)
	if not okS then failed("maintenance", "setting a part's maintenanceState", { model = modelId }, errS) end
	return part
end

-- Whether a tram consist has no engine: the game refuses it, with no reason
-- for the player. Looked at just before the command: what is bought may have
-- been put together by hand, and the lists were read a while ago.
local function noMotor(row)
	local models = type(row) == "table" and row.models or {}
	return catalog.car(models[1]).tram == true and calc.blocked(models, catalog.car) == "motor"
end

-- The TransportVehicleConfig of one vehicle of a consist row bought at
-- game time t (consist.buyParts: the models in order with their sides, the
-- groups, the purchase time now), as the base GUI makes the one it buys
-- (vehicle_react_util.tl 320-406: purchaseTime the game time for a part
-- with none, every load config automatic) [ソース]. nil and why when the
-- row gives none. sent: the same as plain data (state.lastBuy).
local function configFor(row, t)
	local b, why = consistMod.buyParts(row, t)
	if not b then return nil, why end
	local cfg = api.type.TransportVehicleConfig.new()
	local parts = {}
	for i, p in ipairs(b.parts) do
		local part, why2 = partFor(p.modelId, b.purchaseTime, p.reversed)
		-- a model not read: nothing is sent (a part with no load config is
		-- one the game may not take)
		if not part then return nil, why2 .. ":" .. tostring(p.modelId) end
		parts[i] = part
	end
	cfg.vehicles = parts
	cfg.vehicleGroups = b.groups
	if b.mu then
		local ok, err = pcall(function() cfg.muFileNames = b.mu end)
		if not ok then failed("mu", "setting the consist's muFileNames", { consist = row and row.key }, err) end
	end
	local models, rev = {}, {}
	for i, p in ipairs(b.parts) do models[i], rev[i] = p.modelId, p.reversed end
	return cfg, nil, { models = models, reversed = rev, groups = b.groups, mu = b.mu, purchaseTime = b.purchaseTime }
end

local function gameTime()
	local ok, t = pcall(function()
		return api.engine.getComponent(api.engine.util.getWorld(), api.type.ComponentType.GAME_TIME).gameTime
	end)
	return (ok and type(t) == "number") and t or nil
end

-- What a depot search asks for by kind of vehicle: the carrier and the
-- transport modes, as the base line manager asks for them
-- (line_vehicle_mgmt/line_util.tl getBestDepotForLine: a bus line ROAD
-- with BUS, a tram line TRAM with TRAM, ELECTRIC_TRAM, TRAM_TRACK and
-- ELECTRIC_TRAM_TRACK) [ソース].
build.DEPOT_SEARCH = {
	bus = { carrier = "ROAD", modes = { "BUS" } },
	tram = { carrier = "TRAM", modes = { "TRAM", "ELECTRIC_TRAM", "TRAM_TRACK", "ELECTRIC_TRAM_TRACK" } },
}

-- The depot to buy a vehicle of the kind ("bus" or "tram"; nil = bus) for
-- the line from, or nil when no depot of that kind reaches the line. A
-- depot is never built (for trams too).
function build.depotFor(line, x, y, kind)
	local search = build.DEPOT_SEARCH[kind or "bus"] or build.DEPOT_SEARCH.bus
	local ok, depot = pcall(function()
		local E = api.type.enum
		local modes = {}
		for _, name in ipairs(search.modes) do modes[#modes + 1] = E.TransportMode[name] end
		return api.engine.util.vehicle.findBestDepotForLine(E.Carrier[search.carrier], modes, line,
			api.type.Vec3f.new(x or 0, y or 0, 0))
	end)
	if ok and type(depot) == "number" and depot >= 0 then return depot end
	if not ok then failed("depot", "findBestDepotForLine", { line = line, kind = kind or "bus" }, depot) end
	return nil
end

-- What the event "buyVehicles" is given to open base's vehicle store at a
-- depot for a kind's list (spec 11.85), as base's line manager gives it
-- (manager_window.tl openVehicleDepot [ソース]); consistadd.lua adds onClose
-- and buyCallback. The depot's modes, only the kind's (a road depot sells
-- trucks too). depot is always given: without one the store looks for a line
-- itself. openedFromEOW: at the right edge, as the planner is on the left.
function build.consistStoreParam(kind, depot)
	local search = build.DEPOT_SEARCH[kind]
	local E = api.type.enum
	local d = read.comp(depot, "VEHICLE_DEPOT")
	local modes = {}
	for _, name in ipairs(search.modes) do
		local mode = E.TransportMode[name]
		if mode ~= nil and d.transportModes[mode] then modes[mode] = true end
	end
	-- base's own words
	local title = "Buy Vehicles At {name}"
	pcall(function() title = _(title) end)
	local name = tostring(read.name(depot) or "")
	return {
		title = (title:gsub("{name}", function() return name end)),
		depot = depot,
		carrier = E.Carrier[search.carrier],
		transportModes = modes,
		filterTags = d.filterTags or {},
		openedFromEOW = true,
		onLocate = function() pcall(function() api.gui.camera.followEntity(depot, true) end) end,
	}
end

-- A depot this far (m, straight) from the nearest stop of the line is far:
-- the planner asks before it buys there (spec 11.83), as the town's own
-- depot may have been forgotten. The game takes any depot the line can be
-- reached from, however far. How far is the player's setting (settings.lua,
-- spec 11.90); nil: no depot is.
function build.depotFarM() return settings.farDepotM() end

-- The depot a vehicle for the line would be bought at, and how far it is:
-- { depot (build.depotFor's; nil: none), depotM (m, straight, to the line's
-- nearest stop), far }. A place that cannot be read is not far: the
-- purchase goes on as it did, with a warn. Main thread only.
function build.depotCheck(kind, line, x, y)
	local depot = build.depotFor(line, x, y, kind)
	if not depot then return { far = false } end
	local okD, dx, dy = pcall(read.depotCenter, depot)
	local okP, points = pcall(read.lineStopPoints, line)
	local best = nil
	if okD and type(dx) == "number" and type(dy) == "number" and okP and type(points) == "table" then
		for _, p in ipairs(points) do
			local d = math.sqrt((p.x - dx) ^ 2 + (p.y - dy) ^ 2)
			if not best or d < best then best = d end
		end
	end
	if not best then
		local got = (not okD and tostring(dx)) or (not okP and tostring(points))
			or (type(dx) ~= "number" and "the depot has no place") or "no stop of the line has a place"
		read.log("depotfar:" .. tostring(line) .. ":" .. tostring(depot), "how far the depot is from the line was not read, bought there without asking: " .. got, "warn",
			{ what = "build.depotCheck", line = line, depot = depot, kind = kind, got = got })
		return { depot = depot, far = false }
	end
	local farM = build.depotFarM()
	return { depot = depot, depotM = math.floor(best + 0.5), far = farM ~= nil and best >= farM }
end

-- What each step of buying or replacing a vehicle was doing when the game
-- refused it or it could not be sent (BHP-70: a failure kept in the
-- record's build.buy alone, as debug, reached neither the save data nor
-- the log)
build.BUY_WHAT = {
	time = "reading the game time for the purchase",
	config = "making the consist's vehicle config",
	buycmd = "makeVehicleBuyCmd",
	buy = "vehicleBuy (the game's answer)",
	setlinecmd = "makeVehicleSetLineCmd",
	setline = "vehicleSetLine (the game's answer)",
	replacecmd = "makeVehicleReplaceCmd",
	replace = "vehicleReplace (the game's answer)",
}

-- Tells the vehicles that could not be bought, sent to their lines or
-- replaced (fails: { {step, line, kind, consist, depot, vehicle, got} }):
-- one warn for each step, with how many and the first one's values (the
-- logging policy: no line a vehicle; a build that buys ten
-- trams the game all refuses says it once, with 10). The other lines of
-- the same step are in lines.
function build.reportBuyFailures(fails)
	local order, by = {}, {}
	for _, f in ipairs(fails or {}) do
		local g = by[f.step]
		if not g then
			g = { first = f, n = 0, lines = {}, seen = {} }
			by[f.step] = g
			order[#order + 1] = f.step
		end
		g.n = g.n + 1
		if f.line ~= nil and not g.seen[f.line] then
			g.seen[f.line] = true
			g.lines[#g.lines + 1] = f.line
		end
	end
	for _, step in ipairs(order) do
		local g = by[step]
		local f = g.first
		local what = build.BUY_WHAT[step] or tostring(step)
		read.log("build:buy:" .. tostring(step) .. ":" .. tostring(f.line or f.vehicle) .. ":" .. g.n,
			string.format("%s failed %d time%s (first: line %s, consist %s, depot %s, vehicle %s): %s", what, g.n,
			g.n == 1 and "" or "s", tostring(f.line), tostring(f.consist), tostring(f.depot), tostring(f.vehicle),
			tostring(f.got)), "warn",
			{ what = what, n = g.n, line = f.line, lines = #g.lines > 1 and g.lines or nil, kind = f.kind,
			consist = f.consist, depot = f.depot, vehicle = f.vehicle, got = tostring(f.got) })
	end
end

-- A failure of buying (sink: the build's list, told at its end by
-- build.reportBuyFailures; nil: told now, a purchase on its own)
local function buyFailed(sink, step, info, row, kind)
	local f = { step = step, line = info and info.line, kind = kind, consist = row and row.key or nil,
		depot = info and info.depot, vehicle = info and info.vehicle, got = info and info.error }
	if type(sink) == "table" then
		sink[#sink + 1] = f
	else
		pcall(build.reportBuyFailures, { f })
	end
end

-- Buys one vehicle of a consist row (consist.collect's: the consist chosen
-- in the lines tab, spec 3.5 6, 3.7) for the line and sends it there
-- (starting at stopIndex), the way the base GUI buys: the models in order
-- as one vehicle, the purchase time the game time now (never 0), then
-- makeVehicleSetLineCmd. The depot is the one of the kind ("bus" or
-- "tram") the game finds for the line. done(true, nil, info) or
-- done(false, "nodepot" | "nomotor" | "notime" | "refused" | "setline", info); info:
-- { depot, sent (the config as plain data), vehicle, error } for
-- state.lastBuy. at: build.depotCheck's answer, the depot to buy at (the
-- one the player was asked about, also when the game would pick another by
-- now; none in it, or one that is gone: "nodepot"); nil: found here. sink: the build's list of failures (build.run tells them
-- at its end, one warn a step); nil: a failure is told at once. No depot
-- is no failure here: findBestDepotForLine's error is told by depotFor,
-- and the player's message says the line has none.
function build.buyConsist(kind, line, row, stopIndex, x, y, done, sink, at)
	local info = { line = line, kind = kind }
	local inner = done
	-- the step that failed (build.BUY_WHAT)
	local step = nil
	-- the record: what was bought for which line, or why not
	done = function(ok, why, i)
		pcall(trace.add, "build.buy", { kind = kind, line = line, consist = row and row.key or nil, ok = ok == true,
			why = why, depot = i and i.depot, vehicle = i and i.vehicle, error = i and i.error })
		-- (in a pcall as the record: an error here must not keep inner from
		-- answering, the build would wait for ever)
		if ok ~= true and step then pcall(buyFailed, sink, step, i, row, kind) end
		return inner(ok, why, i)
	end
	local depot
	if type(at) == "table" then
		depot, info.depotM, info.far = at.depot, at.depotM, at.far == true
		info.depot = depot
		if depot and not read.isDepot(depot) then depot = nil end
	else
		depot = build.depotFor(line, x, y, kind)
		info.depot = depot
	end
	if not depot then return done(false, "nodepot", info) end
	if noMotor(row) then return done(false, "nomotor", info) end
	local okC, cfg, why, sent = pcall(configFor, row, gameTime())
	if not okC then
		info.error = tostring(cfg)
		step = "config"
		return done(false, "refused", info)
	end
	info.sent = sent
	if not cfg then
		-- why it was not sent (a model not read: "nomodel:<id>")
		info.error = tostring(why)
		step = why == "notime" and "time" or "config"
		return done(false, why == "notime" and "notime" or "refused", info)
	end
	local okB, cmd = pcall(api.cmd.makeVehicleBuyCmd, read.player(), depot, cfg)
	if not okB then
		info.error = tostring(cmd)
		step = "buycmd"
		return done(false, "refused", info)
	end
	send(cmd, function(res, success)
		local vehicle = nil
		if success and res then pcall(function() vehicle = res.resultVehicleEntity end) end
		info.vehicle = vehicle
		if not vehicle or vehicle < 0 then
			info.error = info.error or ("buy answered " .. tostring(success))
			step = "buy"
			return done(false, "refused", info)
		end
		-- the command made here: an error must still answer (send's pcall
		-- would only log it, and the caller would wait for ever)
		local okS, setCmd = pcall(api.cmd.makeVehicleSetLineCmd, vehicle, line, stopIndex or 0)
		if not okS then
			info.error = "setline not made: " .. tostring(setCmd)
			step = "setlinecmd"
			return done(false, "setline", info)
		end
		send(setCmd, function(_, ok2)
			if ok2 == true then done(true, nil, info) else
				info.error = "setline answered " .. tostring(ok2)
				step = "setline"
				done(false, "setline", info)
			end
		end, { what = "vehicleSetLine", vehicle = vehicle, line = line, stop = stopIndex or 0 })
	end, { what = "vehicleBuy", depot = depot, line = line, kind = kind })
end

-- Replaces one vehicle with a consist row, the command the base line
-- manager's "replace" sends (manager_window.tl: makeVehicleReplaceCmd with
-- the vehicle and the new config; the game sells the old one) [ソース]. Whether
-- it is replaced at once or at the depot is the game's [推測].
-- done(true, nil, info) or done(false, "nomotor" | "notime" | "refused", info).
function build.replaceVehicle(vehicle, row, done, line)
	-- line: the vehicle's line, for the warn of a refusal (BHP-70)
	local info = { vehicle = vehicle, line = line }
	local inner = done
	local step = nil
	done = function(ok, why, i)
		pcall(trace.add, "build.replace", { vehicle = vehicle, consist = row and row.key or nil, ok = ok == true,
			why = why, error = i and i.error })
		-- (one vehicle a click: told at once, BHP-70)
		if ok ~= true and step then pcall(buyFailed, nil, step, i, row, nil) end
		return inner(ok, why, i)
	end
	if noMotor(row) then return done(false, "nomotor", info) end
	local okC, cfg, why, sent = pcall(configFor, row, gameTime())
	if not okC then
		info.error = tostring(cfg)
		step = "config"
		return done(false, "refused", info)
	end
	info.sent = sent
	if not cfg then
		-- why it was not sent (a model not read: "nomodel:<id>")
		info.error = tostring(why)
		step = why == "notime" and "time" or "config"
		return done(false, why == "notime" and "notime" or "refused", info)
	end
	local okR, cmd = pcall(api.cmd.makeVehicleReplaceCmd, vehicle, cfg)
	if not okR then
		info.error = tostring(cmd)
		step = "replacecmd"
		return done(false, "refused", info)
	end
	send(cmd, function(_, success)
		if success == true then return done(true, nil, info) end
		info.error = "replace answered " .. tostring(success)
		step = "replace"
		done(false, "refused", info)
	end, { what = "vehicleReplace", vehicle = vehicle })
end

-- Sells one vehicle (a vehicle row's menu, spec 11.72), the command base's
-- vehicle window sends for its sell button (vehicle.tl 359-363 in 40444:
-- makeVehicleSellCmd with the one vehicle) [ソース]. The command is in
-- both builds' cmd.d.tl (40444 908, 40464 920) [ソース]; it is looked for
-- before it is made, so a build without it is told, not raised.
-- done(true, nil, info) or done(false, "nocmd" | "refused", info); info:
-- { vehicle, line, error }. A refusal is one warn (as build.failed's other callers).
function build.sellVehicle(vehicle, done, line)
	local info = { vehicle = vehicle, line = line }
	local function answer(ok, why)
		pcall(trace.add, "build.sell", { vehicle = vehicle, line = line, ok = ok == true, why = why, error = info.error })
		if ok ~= true then
			failed("sell:" .. tostring(why), "vehicleSell", { vehicle = vehicle, line = line }, info.error)
		end
		return done(ok, why, info)
	end
	-- (the engine's functions may be callable tables, no Lua functions:
	-- game_read.lua read.callable; so only none is "not there", and one that
	-- cannot be called fails in the pcall below)
	local okF, make = pcall(function() return api.cmd.makeVehicleSellCmd end)
	if not okF or make == nil or make == false then
		info.error = "api.cmd.makeVehicleSellCmd is not there"
		return answer(false, "nocmd")
	end
	local okC, cmd = pcall(make, { vehicle })
	if not okC then
		info.error = tostring(cmd)
		return answer(false, "refused")
	end
	send(cmd, function(_, success)
		if success == true then return answer(true, nil) end
		info.error = "sell answered " .. tostring(success)
		answer(false, "refused")
	end, { what = "vehicleSell", vehicle = vehicle, line = line })
end

-- Sends a running vehicle to another line (a vehicle row's menu, spec
-- 11.72), as the rewrite of a loop one way sends the vehicles of the line
-- that goes (makeVehicleSetLineCmd, stop 0). The game refuses a tram
-- that needs the catenary on a line without it [計測 40456, 40460].
-- done(true, nil, info) or done(false, "refused", info); info: { vehicle,
-- line, from, error }. A refusal is one warn.
function build.setVehicleLine(vehicle, line, done, from)
	local info = { vehicle = vehicle, line = line, from = from }
	local function answer(ok, why)
		pcall(trace.add, "build.setline", { vehicle = vehicle, line = line, from = from, ok = ok == true, why = why,
			error = info.error })
		if ok ~= true then
			failed("setline:" .. tostring(why), "vehicleSetLine (a vehicle row's menu)",
				{ vehicle = vehicle, line = line, from = from }, info.error)
		end
		return done(ok, why, info)
	end
	local okC, cmd = pcall(api.cmd.makeVehicleSetLineCmd, vehicle, line, 0)
	if not okC then
		info.error = tostring(cmd)
		return answer(false, "refused")
	end
	send(cmd, function(_, success)
		if success == true then return answer(true, nil) end
		info.error = "setline answered " .. tostring(success)
		answer(false, "refused")
	end, { what = "vehicleSetLine", vehicle = vehicle, line = line, from = from, stop = 0 })
end

-- The reason key of a vehicle not bought: the bus reasons as they are,
-- a tram's with "tram" in front (BHP_WHY_TRAMNODEPOT...), so the message
-- names the right vehicle and depot.
function build.buyReason(kind, why)
	if kind == "tram" then return "tram" .. tostring(why) end
	return why
end

-- Buys the vehicles of one line, one after the other as the game answers
-- (a build's, and those it held back until the player was asked):
--   o = { g (the group), name (its name), k, kind, line, row (the consist),
--     want (how many), seqLen (the line's stops: the vehicles start spread
--     over them), x, y, at (build.depotCheck's answer) }
--   ctx: progress and noteBuy as build.run's
--   result: bought, boughtTrams, missingBuses, missingTrams, reason,
--     tramReason, buyError are counted there; sink: its failures
-- next() when done, also when the game refuses one (the rest are missing);
-- stop("error") when an answer raises.
function build.buyLine(o, ctx, result, sink, next, stop)
	local n = 0
	local kind = o.kind
	local function buyNext()
		if n >= o.want then return next() end
		ctx.progress(kind == "tram" and "BHP_PROGRESS_TRAM" or "BHP_PROGRESS_BUS", { name = o.name }, o.g)
		-- spread the vehicles over the line
		local startStop = math.floor(n * o.seqLen / math.max(o.want, 1))
		build.buyConsist(kind, o.line, o.row, startStop, o.x, o.y, function(ok, why, info)
			-- the game's answer comes outside the chain's own pcall:
			-- an error here would leave the build running for ever
			-- (only this answer's own work: the steps after it run
			-- outside, so their errors are not taken for the purchase's)
			local okCb, err = pcall(function()
				if ctx.noteBuy then ctx.noteBuy(o.g, o.k, o.row, ok, why, info) end
				if ok then
					n = n + 1
					if kind == "tram" then result.boughtTrams = result.boughtTrams + 1 end
					result.bought = result.bought + 1
				end
			end)
			if not okCb then
				read.log("buy:" .. tostring(err), "buying stopped on an error: " .. tostring(err))
				result.buyError = tostring(err)
				return stop("error")
			end
			if not ok then
				build.missing(result, kind, o.want - n, why)
				return next()
			end
			buyNext()
		end, sink, o.at)
	end
	buyNext()
end

-- n vehicles of the kind not bought, and why, into a build's result.
function build.missing(result, kind, n, why)
	if kind == "tram" then
		result.missingTrams = result.missingTrams + n
		result.tramReason = result.tramReason or build.buyReason(kind, why)
	else
		result.missingBuses = result.missingBuses + n
		result.reason = result.reason or why
	end
end

-- Runs a list of steps one after the other; a step calls next() or
-- stop(reason). finish(reason or nil) at the end.
local function chain(steps, finish)
	local i = 0
	local finished = false
	local function stop(reason)
		if finished then return end
		finished = true
		finish(reason)
	end
	local function nextStep()
		if finished then return end
		i = i + 1
		local s = steps[i]
		if not s then return stop(nil) end
		local ok, err = pcall(s, nextStep, stop)
		if not ok then
			read.log("step:" .. tostring(err), "build step failed: " .. tostring(err))
			stop("error")
		end
	end
	nextStep()
end

-- A stop the build placed (group: its station group, x, y: where it ended
-- up) takes its place in the game: x, y one platform's area as before, and
-- its mark's and disc's middle, areas and platforms as read.stations has a
-- street stop's (read.placedStop). Without them its mark stood about 6 m
-- off the street until the window was opened again (spec 11.7, n5).
local function placed(s, group, x, y)
	s.entity, s.phys, s.x, s.y = group, true, x, y
	-- in the game: its place is the game's from now on, not the player's
	-- share of a street that was laid again
	s.hand, s.param = nil, nil
	-- (one moved is what it was: the town's, or this window's)
	if s.from then s.existing, s.from = s.from.existing == true, nil end
	local ok, shape = pcall(function() return read.placedStop and read.placedStop(group) end)
	if ok and type(shape) == "table" then
		s.cx, s.cy, s.areas, s.boxes = shape.cx, shape.cy, shape.areas, shape.boxes
	end
end

-- A marked stop that is elsewhere in the game by now (build.stopNow): the
-- mark goes, the stop stays in the plan as the game has it. hasLines: as
-- plan.newStopGroup.
local function asInGame(state, s, hasLines)
	planMod.dropMark(state, s.id, hasLines)
	local cx, cy = read.groupCentre(s.entity)
	local x, y = read.groupPosition(s.entity)
	s.cx, s.cy = cx or s.cx, cy or s.cy
	placed(s, s.entity, x or cx or s.x, y or cy or s.y)
	local name = read.name(s.entity)
	if name ~= "?" then s.name = name end
end

-- The old stop of a move that did not go: back in the plan, so it is seen.
local function leftOne(state, from, name, why)
	return { id = planMod.leftBehind(state, from, name), name = name, why = tostring(why), entity = from.entity }
end

-- Where build.placeStop puts stop s of the plan: the street and the share
-- of one placed by hand, nil for the options'.
local function placeAtOf(s)
	return s.hand and { edge = s.edge, param = s.param } or nil
end

-- The step that gives the lines their first stop at the hub (hub:
-- model.hub's form, changed in place): a stop hub that is still planned is
-- placed, a terminal needs nothing. The build's (run): the stops tab's
-- placing (placeAll) places the hub's stop with the others, so it is there
-- unless the hub moved since. A step of chain(): next() or stop(reason).
local function hubStep(ctx, state, hub)
	local hubStop = planMod.hubStopId(state) and planMod.stop(state, planMod.hubStopId(state)) or nil
	return function(nextStep, stop)
		if hubStop then
			if hubStop.phys and hubStop.entity then
				hub.group = hubStop.entity
				return nextStep()
			end
			ctx.progress("BHP_PROGRESS_STOP", { name = hubStop.name })
			return build.placeStop(hubStop.x, hubStop.y, hubStop.name, function(g, x, y)
				if not g then return stop("hubstop:" .. tostring(x)) end
				quietly("the plan after a stop", placed, hubStop, g, x, y)
				hub.group, hub.x, hub.y = g, x, y
				quietly("saving the plan", ctx.save)
				nextStep()
			end, placeAtOf(hubStop))
		end
		if hub.busReady then return nextStep() end
		-- (no hub, or a station that is gone)
		return stop("nohub")
	end
end

-- The moves in the order they can be made: one whose new street another one
-- has still to leave goes after it. Two that change streets are not made by
-- hand (model.handAim); as they are should one read otherwise by now (the
-- first finds its street taken and says so).
local function movesInOrder(state)
	local list, out = {}, {}
	for _, s in ipairs(planMod.toMove(state)) do
		local now = build.stopNow(planMod.markPlace(s))
		local e = hand.resolve(read.streets({ x = s.x, y = s.y, radius = build.STOP_SEARCH }, 0) or {}, s, build.HAND_NEAR)
		list[#list + 1] = { stop = s, from = now and now.edge, to = e and e.id }
	end
	while #list > 0 do
		local pick = 1
		for i, a in ipairs(list) do
			local waits = false
			for j, b in ipairs(list) do
				if i ~= j and a.to ~= nil and a.to == b.from then waits = true end
			end
			if not waits then
				pick = i
				break
			end
		end
		out[#out + 1] = table.remove(list, pick).stop
	end
	return out
end

-- The stops tab's button: takes out the stops marked to delete, then moves
-- the ones moved, then places every stop of the plan not in the game
-- yet (not excluded; also those of no group), one at a time, and nothing
-- else: no line is made or changed, no vehicle bought (placing stops and
-- editing lines are apart). A stop the game refuses is told at the end; the
-- others are placed all the same. The hub's stop goes first: every line
-- starts there, so no option's stop may take its street. Then the ones
-- placed by hand: each needs its own street, an option's stop whose street
-- went takes the nearest free one.
--   ctx = { state, progress = fn(key, values), save = fn(),
--     hasLines (model.hasLines) }
-- A deletion or a move that fails does not stop the rest, but no stop goes
-- on the street the old one still stands on (each street has one).
-- done(result) with result = { deleted, moved (how many, nil: none), gone
-- (the station groups that are no more, or elsewhere), left = { {id, name,
-- why, entity} } the moves whose old stop is still there, placed (the stops
-- placed now, the hub's among them), hubPlaced (the hub's went in now), reason ("error": a step raised), failed = { {id,
-- name, why, op ("delete" / "move" / "place"), n (the lines, why "line")} }
-- the stops of the plan not done (nil: none; why: removeStop's, moveStop's
-- and placeStop's reasons, "error") }.
function build.placeAll(ctx, done)
	local state = ctx.state
	local result = { placed = 0 }
	local steps = {}
	local hubId = planMod.hubStopId(state)
	local function refused(s, why, op, n)
		result.failed = result.failed or {}
		result.failed[#result.failed + 1] = { id = s.id, name = s.name, why = tostring(why), op = op or "place", n = n }
	end
	-- the places whose old stop did not go: { x, y }
	local blocked = {}
	local function block(s) blocked[#blocked + 1] = { x = s.cx or s.x, y = s.cy or s.y } end
	-- (by place: the streets' numbers change with each stop)
	local function isBlocked(s)
		if #blocked == 0 then return false end
		local streets = read.streets({ x = s.x, y = s.y, radius = build.STOP_SEARCH }, 0) or {}
		local e = hand.resolve(streets, s, build.HAND_NEAR)
		for _, b in ipairs(e and blocked or {}) do
			if hand.distTo(e, b.x, b.y) <= build.HAND_NEAR then
				local at = hand.resolve(streets, b, build.HAND_NEAR)
				if at == nil or at.id == e.id then return true end
			end
		end
		return false
	end
	local function gone(entity)
		result.gone = result.gone or {}
		result.gone[#result.gone + 1] = entity
	end
	-- one step: run(answer) sends it; answer(...) is what take gets. An error
	-- before the answer is that stop's failure only
	local function step(s, op, key, run, take)
		return function(nextStep)
			ctx.progress(key, { name = s.name })
			local answered = false
			local ok, err = pcall(run, function(...)
				answered = true
				quietly("the plan after a stop", take, ...)
				quietly("saving the plan", ctx.save)
				nextStep()
			end)
			if not ok then
				if answered then error(err, 0) end
				failed(op .. "step", op .. " of a stop", { stop = s.id, name = s.name }, err)
				refused(s, "error", op)
				block(s.from or s)
				nextStep()
			end
		end
	end
	for _, s in ipairs(planMod.toErase(state)) do
		steps[#steps + 1] = step(s, "delete", "BHP_PROGRESS_DELETE", function(answer) build.removeStop(s.entity, answer, planMod.markPlace(s)) end, function(ok, why, n)
			if not ok then
				refused(s, why, "delete", n)
				if why == "elsewhere" then return asInGame(state, s, ctx.hasLines) end
				return block(s)
			end
			gone(s.entity)
			planMod.eraseDone(state, s.id)
			result.deleted = (result.deleted or 0) + 1
		end)
	end
	if #planMod.toMove(state) > 0 then
		-- (in the order the streets are free in once the deletions are done)
		steps[#steps + 1] = function(nextStep, stop)
			local moves = {}
			-- (not read: in the plan's order, each says itself what is wrong)
			local okO, order = pcall(movesInOrder, state)
			if not okO then
				failed("moveorder", "the order of the moves", nil, order)
				order = planMod.toMove(state)
			end
			for _, s in ipairs(order) do
				local from = s.from
				moves[#moves + 1] = step(s, "move", "BHP_PROGRESS_MOVE", function(answer) build.moveStop(s, answer) end, function(group, x, y, left, n)
					if not group then
						refused(s, x, "move", n)
						if x == "elsewhere" then return asInGame(state, s, ctx.hasLines) end
						return block(from)
					end
					placed(s, group, x, y)
					result.moved = (result.moved or 0) + 1
					gone(from.entity)
					if left ~= nil then
						result.left = result.left or {}
						result.left[#result.left + 1] = leftOne(state, from, s.name, left)
						block(from)
					end
				end)
			end
			chain(moves, function(reason)
				if reason then return stop(reason) end
				nextStep()
			end)
		end
	end
	local list = {}
	local function turnOf(s) return s.id == hubId and 1 or s.hand == true and 2 or 3 end
	for turn = 1, 3 do
		for _, s in ipairs(planMod.toPlace(state)) do
			if not s.from and turnOf(s) == turn then list[#list + 1] = s end
		end
	end
	for _, s in ipairs(list) do
		steps[#steps + 1] = function(nextStep)
			ctx.progress("BHP_PROGRESS_STOP", { name = s.name })
			local okB, blockedNow = pcall(isBlocked, s)
			if not okB then
				failed("blocked", "whether a stop's street still has another", { stop = s.id, name = s.name }, blockedNow)
				refused(s, "error")
				return nextStep()
			end
			if blockedNow then
				refused(s, "taken")
				return nextStep()
			end
			local answered = false
			local ok, err = pcall(build.placeStop, s.x, s.y, s.name, function(group, x, y)
				answered = true
				if group then
					quietly("the plan after a stop", placed, s, group, x, y)
					result.placed = result.placed + 1
					if s.id == hubId then result.hubPlaced = true end
					quietly("saving the plan", ctx.save)
				else
					refused(s, x)
				end
				nextStep()
			end, placeAtOf(s))
			if not ok then
				-- (past its answer it is the next step's, chain's to tell)
				if answered then error(err, 0) end
				failed("placestep", "placing a stop", { stop = s.id, name = s.name, x = s.x, y = s.y }, err)
				refused(s, "error")
				nextStep()
			end
		end
	end
	chain(steps, function(reason)
		result.reason = reason
		done(result)
	end)
end

-- The whole build for the plan.
--   ctx = { state, hubPos = {x, y, group, busReady, name},
--           consistFor = fn(kind) -> the consist row chosen for "bus" or
--             "tram" (consist.collect's), nil when that list is empty,
--           wireBlock = fn(group) -> true when a consist that needs the
--             catenary is not to be bought for the group (its streets lack it),
--           trackWant = fn() -> the track the build lays ("plain" or
--             "electric": the year's, or electric for a tram consist that
--             needs the catenary, model.trackWanted; the year's when absent),
--           consistWire = fn() -> true when the tram consist chosen needs the
--             catenary (model.consistWire): only then is a hub with tram track
--             but no catenary rebuilt with it,
--           noteBuy = fn(group, k, row, ok, why, info) after each purchase,
--           farOk = fn(line, depot) -> true when the player said yes to buying
--             for the line at that far depot; the vehicles of a line with
--             another far one are not bought but left in result.held (absent:
--             nobody is asked, they are bought),
--           switching = fn(group) -> { sell = { [vehicle] = true }, guard
--             (kindswitch.guard's) } for a group whose lines the player
--             agreed to switch between buses and trams (spec 11.87,
--             kindswitch.lua), switchGate = fn(group, buys) -> why its lines
--             cannot be the trams' yet (nil: they can), noteSell = fn(line)
--             after each sale and each vehicle moved,
--           plannedLegs = fn(group, k) -> the legs line k was planned on
--             ({fromName, toName, source}: model.traceLegs, the record's
--             build.legs), for the values of the problems' warn,
--           lineName = fn(group, dirIndex, dirCount, order, start), lineColor = fn(group) -> Vec3f,
--           lineRename = fn(group, dirIndex, dirCount, order, start, its
--             name now) -> the name a line written again gets, nil: it
--             keeps its own,
--           progress = fn(key, values), save = fn(), orders = fn(group) -> route.orders' form,
--           trackJobs = fn(hubGroup, noHubOnly) -> model.trackJobs' answer
--             (noHubOnly: the hub refused trams, only the tram groups that
--             do not stop at it), trackDone = fn(summary),
--           hubTrackDone = fn(result.hubTrack),
--           relay = fn(group) -> true for a built tram group whose track is
--             cut (model.relayGroups, spec 4.5, 11.50): built as a changed
--             one, its lines rewritten, no vehicle bought (its lines are
--             there: consist.buyCount),
--           refixFor = fn(group, k, as read) -> what to put right on a tram
--             line just made (model.refixLine), noteRefix = fn(group, k, fix,
--             as read after it) }
-- done(result) with result = { new, rebuilt, bought (buses and trams),
-- boughtTrams, missingBuses, reason, missingTrams, tramReason (a tram not
-- bought: "tramnodepot", "tramnone"...), otherKind (vehicles of the other
-- kind left on the lines), hubTrack = { ok, why, cost, want, upgrade (the
-- station had tram track and was to get the catenary) } (build.hubTrack,
-- when the hub was a bus station without tram track), skippedTrams (tram
-- groups left as they were: the hub takes no trams and could not be given
-- track), noWire = { group names, [gid] = true } (trams not bought: the
-- consist needs the catenary the streets lack), track = build.layAll's summary (when a tram group is built), problems =
-- { {line, group, k, stops} } of the tram lines, renamed = the streets it
-- laid again (build.renamed), made = { {group, lines, route} } (each group
-- made or rewritten: its line ids now and the route it was built with,
-- plan.route; the window keeps the route per line id, routestore.lua),
-- sold, switches = { {group, name, to, n, done, left, why, stopped, unsold,
-- stuck, lines} } (the groups switched between buses and trams; stopped:
-- still "changed", the next press goes on) }.
function build.run(ctx, done)
	local state = ctx.state
	local result = { new = 0, rebuilt = 0, bought = 0, missingBuses = 0, boughtTrams = 0, missingTrams = 0,
		otherKind = 0 }
	build.renamed = {}
	result.renamed = build.renamed
	build.touched = 0
	-- build.touched when the last BHP line's waypoints were worked out
	local touchedSeen = 0
	local steps = {}
	-- a hub that takes no trams and cannot be given tram track
	-- (build.hubRefusesTrams; BHP-14): its tram groups get no stop, track,
	-- line or tram, so they cost nothing; the build says why. A rebuild
	-- the game refuses does the same from the hub's step on (hubRefused)
	local hub = ctx.hubPos
	local noTrams = build.hubRefusesTrams(hub)
	-- a tram group that stops at the hub: one that does not (noHub) never
	-- asks whether the hub takes trams, nor rebuilds it nor is refused for
	-- it (BHP-28)
	local function atHub(g)
		return planMod.mode(g) == "tram" and not g.noHub
	end
	local todo = {}
	for _, g in ipairs(state.groups) do
		-- (a built tram group whose track is cut too: ctx.relay, spec 4.5,
		-- 11.50; rewritten as a changed one, its platforms kept)
		local relayed = ctx.relay ~= nil and ctx.relay(g) == true
		-- (ctx.inBuild: the window's one judgement, model.inBuild, which also
		-- leaves out a tram group on 標準 with a leg without track, 11.51)
		local wanted
		if ctx.inBuild then
			wanted = ctx.inBuild(g) == true
		else
			wanted = planMod.buildable(state, g) and (planMod.status(state, g) ~= "built" or relayed)
		end
		if wanted then
			if noTrams and atHub(g) then
				result.skippedTrams = (result.skippedTrams or 0) + 1
			else
				todo[#todo + 1] = g
			end
		end
	end
	if result.skippedTrams then
		result.hubTrack = { ok = false, why = hub.tramNoRebuild and "norebuild" or "noparam" }
		if ctx.hubTrackDone then ctx.hubTrackDone(result.hubTrack) end
	end
	-- lines that do not stop at the hub, one with a tram-only stop: no hub
	-- needed (spec 11.75)
	local hubSkipped = planMod.hubUnused(state, todo)
	-- the record (trace.lua, BHP-67): what this build is to do; done
	-- records what it did (build.done)
	pcall(function()
		local ids = {}
		for _, g in ipairs(todo) do ids[#ids + 1] = g.id end
		trace.add("build.start", { groups = ids, hub = hub and (hub.name or hub.group) or nil,
			hubGroup = hub and hub.group or nil, noTrams = noTrams or nil, skippedTrams = result.skippedTrams,
			hubSkipped = hubSkipped or nil })
	end)
	-- the vehicles not bought or not sent to their lines: told at the end,
	-- one warn a step with its count (BHP-70)
	local buyFails = {}
	local doneOuter = done
	done = function(r)
		pcall(build.reportBuyFailures, buyFails)
		pcall(trace.add, "build.done", { new = r.new, rebuilt = r.rebuilt, bought = r.bought,
			boughtTrams = r.boughtTrams, missingBuses = r.missingBuses, missingTrams = r.missingTrams,
			otherKind = r.otherKind, reason = r.reason, tramReason = r.tramReason, failedStop = r.failedStop,
			skippedTrams = r.skippedTrams, hubTrack = r.hubTrack, buyError = r.buyError,
			held = r.held and #r.held or nil }, { level = "info" })
		-- the slow searches of the build (the lines' ways): one line
		if read.slowReport then pcall(read.slowReport, "build") end
		-- the build's failures into the save data now (the logging policy:
		-- at the end of a build, in the player's game too; the callback
		-- of a command or the button's, on the main thread)
		pcall(diag.flush, "build")
		return doneOuter(r)
	end
	if #todo == 0 then return done(result) end
	-- the hub's step (below) failed: its tram groups are left as they are.
	-- Not when it only failed to add the catenary to a station with tram
	-- track (upgrade): the trams stop there, the lines are made, and a
	-- consist that needs the catenary is not bought (ctx.wireBlock)
	local function hubRefused(g)
		return atHub(g) and result.hubTrack ~= nil and not result.hubTrack.ok and not result.hubTrack.upgrade
	end

	-- 1. the hub's bus stop (hubStep): the stops tab places it (its button
	-- counts it, model.toPlaceCount), so the step finds it there; it places
	-- one only when the hub was changed on the lines tab since (a way out)
	if not hubSkipped then steps[#steps + 1] = hubStep(ctx, state, hub) end

	-- 1b. the hub's tram track: a bus station without tram track gets it
	-- (Electric from 1910, else Yes), before any stop is placed and before
	-- its streets are
	-- read for the track (rebuilding it gives it new ones). When it cannot
	-- (no proposal, the game refuses), the tram groups get no stop, track,
	-- line or tram, as at a hub known to refuse them (hubRefused): a line
	-- whose trams cannot stop at its first stop is no use (an e2e). Only
	-- for a tram group this build makes or rewrites: a
	-- build of bus groups alone does not rebuild the hub
	local tramTodo = false
	for _, g in ipairs(todo) do
		if atHub(g) then tramTodo = true end
	end
	local want = ctx.trackWant and ctx.trackWant() or trackMod.want(read.year())
	-- a station trams stop at, with tram track but no catenary, is rebuilt
	-- with it only for a tram consist chosen that needs it (spec 5.6, 11.12,
	-- from 1910 with one that runs without it, it is
	-- left as it is (the trams stop there)
	local wireConsist = ctx.consistWire ~= nil and ctx.consistWire() == true
	local upgrade = hub.tramReady == true and hub.tramWired == false and hub.tramUpgrade == true
		and want == "electric" and wireConsist
	if tramTodo and hub.candId ~= nil and hub.busReady == true and (hub.tramReady == false or upgrade) then
		steps[#steps + 1] = function(nextStep)
			ctx.progress("BHP_PROGRESS_HUBTRACK", { name = hub.name })
			build.hubTrack(hub.candId, want, function(ok, why, cost)
				result.hubTrack = { ok = ok, why = why, cost = cost, want = want, upgrade = upgrade or nil }
				if ok then
					hub.tramReady = true
					if want == "electric" then hub.tramWired = true end
				elseif upgrade then
					-- the trams stop there all the same: no group is skipped
				else
					for _, g in ipairs(todo) do
						if atHub(g) then result.skippedTrams = (result.skippedTrams or 0) + 1 end
					end
				end
				if ctx.hubTrackDone then ctx.hubTrackDone(result.hubTrack) end
				nextStep()
			end)
		end
	end

	-- 2. the planned stops of the groups to build. The window starts a
	-- build only when they are placed (the stops tab places them,
	-- controls.canBuild), so from the window this finds none; a caller that
	-- runs the build on a plan with stops to place gets them placed here
	for _, g in ipairs(todo) do
		for _, s in ipairs(planMod.groupStops(state, g.id)) do
			if not s.phys then
				steps[#steps + 1] = function(nextStep, stop)
					if hubRefused(g) then return nextStep() end
					ctx.progress(s.from and "BHP_PROGRESS_MOVE" or "BHP_PROGRESS_STOP", { name = s.name })
					local from = s.from
					local function answer(group, x, y, left)
						if not group then
							result.failedStop = s.name
							if x == "elsewhere" then quietly("the plan after a stop", asInGame, state, s) end
							return stop("stop:" .. s.id .. ":" .. tostring(x))
						end
						quietly("the plan after a stop", placed, s, group, x, y)
						if from and left ~= nil then quietly("the old stop of a move", leftOne, state, from, s.name, left) end
						quietly("saving the plan", ctx.save)
						nextStep()
					end
					if from then return build.moveStop(s, answer) end
					build.placeStop(s.x, s.y, s.name, answer, placeAtOf(s))
				end
			end
		end
	end

	-- 3. the tram groups' track: after the
	-- stops, which lay their streets again, and before the lines, so the
	-- lines find their way on it. A street that fails does not stop the
	-- build: it is reported, and the lines are made all the same.
	local anyTram, anyNoHub = false, false
	for _, g in ipairs(state.groups) do
		if planMod.mode(g) == "tram" and planMod.buildable(state, g) then
			anyTram = true
			if g.noHub then anyNoHub = true end
		end
	end
	if noTrams and not anyNoHub then anyTram = false end
	if anyTram and ctx.trackJobs then
		steps[#steps + 1] = function(nextStep)
			-- the hub could not be given track: no streets of the tram groups
			-- that stop there, those that do not stop at it are laid (BHP-28)
			-- a hub that takes no trams at all (noTrams) is the same: only
			-- the groups that do not stop there get track, also when no
			-- group that stops there is to build now. A built group nothing
			-- changed on gets none either way (model.trackJobs); with no
			-- tram group to build the step lays nothing, but reads the
			-- streets again, so one laid by hand since is no longer told
			-- as failed (spec 11.60)
			local refused = result.hubTrack ~= nil and not result.hubTrack.ok and not result.hubTrack.upgrade
			if refused and not anyNoHub then return nextStep() end
			local noHubOnly = noTrams or refused
			build.layAll(function() return ctx.trackJobs(hub.group, noHubOnly or nil) end, function(i, n)
				ctx.progress("BHP_PROGRESS_TRACK", { i = i, n = n })
			end, function(sum)
				result.track = sum
				if ctx.trackDone then ctx.trackDone(sum) end
				nextStep()
			end)
		end
	end

	-- 4. lines, 5. buses
	for _, g in ipairs(todo) do
		steps[#steps + 1] = function(nextStep, stop)
			-- left as it was (not built, a built group not rewritten)
			-- the switch between buses and trams (spec 11.87): its work as the
			-- lines are now, not as the question told it
			-- agreed: what the player said yes to; only those are sold
			local agreed = ctx.switching ~= nil and ctx.switching(g) or nil
			local switch = nil
			if agreed then switch = kindswitch.work(state, g, agreed.guard(), nil, agreed.sell)
			elseif ctx.switching then
				-- one nobody was asked about (left out of the question, buildable
				-- only since) is not switched here: the next press asks
				local w = kindswitch.work(state, g)
				if w then
					build.switchEntry(result, g, w, w.unread and "unread" or "unasked", w, true)
					return nextStep()
				end
			end
			-- gone, moved: the vehicles sold and sent to another line here;
			-- held: its lines that wait for the far depot's answer
			local run = switch and { lines = {}, gone = {}, moved = {}, from = switch.from, held = 0, guard = agreed.guard } or nil
			if run then
				-- (in the plan as it is then: an Undo makes its groups anew)
				run.count = function(v)
					local mark = (planMod.group(state, g.id) or g).switch
					if type(mark) == "table" and mark.counted then mark.counted[v] = true end
				end
			end
			if hubRefused(g) then
				if switch then build.switchEntry(result, g, switch, "hub", switch, true) end
				return nextStep()
			end
			local wasBuilt = g.built ~= nil
			-- the lines it has in the game, and what runs on its first line,
			-- before this build changes them (consist.buyCount)
			local oldLines, firstHad = 0, 0
			for _, l in ipairs(wasBuilt and g.lines or {}) do
				if read.exists(l) and read.comp(l, "LINE") then oldLines = oldLines + 1 end
			end
			if oldLines > 0 then firstHad = build.lineVehicleCount(g.lines[1], planMod.mode(g)) end
			-- where its lines start: the plan's hub (its bus stop as the hub's
			-- step left it), or the group's own first stop read from the game
			-- (g.start, model.groupHub)
			local gh = hub
			if g.start ~= nil and ctx.groupHub then gh = ctx.groupHub(g) or hub end
			-- the window's order (roads or the hand order); without it the
			-- straight-line one
			-- the tram lines made, for the one rewrite below (4.5 9b):
			-- { [k] = { line, seq, sent, platforms } }
			local madeTrams = {}
			local orders = ctx.orders and ctx.orders(g) or route.orders(g.kind, gh, planMod.groupStops(state, g.id))
			local lines = {}
			local sub = {}
			-- what the game has of line k after a command, set against what was
			-- sent (built.waypointsSent, mismatchLegs); the line read again
			-- only when it took the command (not refused)
			local function noteLine(k, line, wp, placedWp, op, info, refused)
				if not ctx.noteWaypoints then return end
				local back, unread, platBack = nil, 0, nil
				if not refused and type(line) == "number" then
					local okR, b, u = pcall(build.lineWaypoints, line)
					if okR then back, unread = b, u end
					-- the platforms as the game keeps them (spec 4.5 9:
					-- built.platforms' read, platformMismatch)
					local okP, pb = pcall(build.linePlatforms, line)
					if okP then platBack = pb end
				end
				info = type(info) == "table" and info or {}
				local okN, errN = pcall(ctx.noteWaypoints, g, k, { line = line, wp = wp, sent = placedWp, back = back,
					unread = unread, ok = not refused, op = op, hub = info.hub,
					platformsSent = info.platformsSent, platformsBack = platBack,
					platformFallback = info.platformFallback, keptWaypoints = info.keptWaypoints })
				if not okN then failed("notewaypoints", "noting a line's waypoints (built.waypointsSent)", { group = g.id, k = k }, errN) end
			end
			if switch then
				sub[#sub + 1] = function(nextSub, stopSub)
					run.why = (switch.unread and "unread")
						or (switch.to == "tram" and ctx.switchGate and ctx.switchGate(g, switch.buy > 0)) or nil
					if run.why then return stopSub("switch") end
					for _, l in ipairs(g.lines or {}) do run.lines[#run.lines + 1] = l end
					run.stay = lines
					-- (a press that goes on keeps the numbers it began with, and
					-- adds the vehicles agreed to since)
					g.switch = { targets = switch.targets, added = switch.added, counted = switch.counted, left = switch.left }
					nextSub()
				end
			end
			-- writes[k]: line k of the plan made or rewritten in the game
			local writes = {}
			for k, order in ipairs(orders) do
				sub[#sub + 1] = function(nextSub, stopSub)
					-- trams to buses: the line stays the trams' while one runs on
					-- it (it is rewritten last, settle below). A bus runs on a
					-- line made for trams, the other way round is not known
					local it = switch and switch.to == "bus" and switch.lines[k] or nil
					if it and it.line ~= nil then
						lines[k] = it.line
						return nextSub()
					end
					local mine = switch and switch.lines[k]
					writes[k](function()
						if mine then
							-- (noted here: whatever stops the group after this
							-- finds a line just made, stopped below)
							if mine.line == nil then
								mine.fresh = true
								run.lines[#run.lines + 1] = lines[k]
							end
							mine.line = lines[k]
						end
						nextSub()
					end, stopSub)
				end
				writes[k] = function(nextSub, stopSub)
					-- a group that does not stop at the hub (noHub) starts at its
					-- first stop (route.lineStops)
					local seq = g.noHub and {} or { gh.group }
					for _, s in ipairs(route.lineStops(g.kind, gh, order, g.noHub)) do
						if s ~= gh then seq[#seq + 1] = s.entity end
					end
					local old = g.lines and g.lines[k]
					-- a BHP group's waypoints worked out again now, on the
					-- streets as this build left them (spec 4.5 1: "作る直前
					-- に"), or none for a group back from BHP (4.5 8, 5.6):
					-- nil keeps the waypoints as before (a Vanilla group)
					local wp = nil
					if ctx.waypointsFor then
						local fresh = build.touched ~= touchedSeen
						-- (a loop's second line: its own BHP way, spec 4.5 6, 11.37)
						local okW, w = pcall(ctx.waypointsFor, g, k, { order = order, hub = gh, seq = seq, touched = fresh })
						if okW then
							wp = type(w) == "table" and w or nil
							-- (taken only by a line BHP worked out: a group before it
							-- that is no BHP group leaves it to the BHP line after)
							if wp and wp.mode == "replace" then touchedSeen = build.touched end
						else
							-- (a group whose waypoints are BHP's gets none rather than
							-- what it had: they are not BHP's way)
							if planMod.routeUsed(g).mode == "bhp" or planMod.routeBackToVanilla(g) then
								wp = { mode = "clear", why = "error" }
							end
							failed("waypointsfor", "working out a group's waypoints for its line"
								.. (wp and " (none sent: the game's way)" or ""), { group = g.id, k = k }, w)
						end
					end
					-- a standard bus group's platforms BHP picked over the round
					-- (spec 5.8, 11.49: ctx.platformsFor, nil with greedy: the
					-- game's as before); its line noted for the platforms only
					-- (a group back from BHP too: its "clear" takes the waypoints
					-- off, the platforms are still picked)
					local plats, keepPlats = nil, nil
					if (not wp or wp.mode == "clear") and ctx.platformsFor then
						local okP, pl = pcall(ctx.platformsFor, g, k, { order = order, hub = gh, seq = seq })
						if okP then
							plats = type(pl) == "table" and pl or nil
							-- (a tram group on 標準 with its stops and order as built:
							-- every stop keeps the game line's platform, spec 4.5
							-- 11.51; makeLine's keepPlatforms, no rows)
							if plats and plats.keep == true then plats, keepPlats = nil, true end
						else
							failed("platformsfor", "working out a standard group's platforms (the game's then)",
								{ group = g.id, k = k }, pl)
						end
					end
					local function noteWp(line, placedWp, okSent, op, info)
						if not wp and not plats and not keepPlats then return end
						noteLine(k, line, wp or { mode = "platforms", legs = {} }, placedWp, op, info, not okSent)
						if okSent and type(line) == "number" and planMod.mode(g) == "tram" and wp and wp.mode == "replace" then
							madeTrams[k] = { line = line, seq = seq, sent = placedWp,
								platforms = type(info) == "table" and info.platformsSent or nil }
						end
					end
					local function sentCount(placedWp)
						local n = 0
						for _, l in pairs(placedWp or {}) do n = n + #l end
						return n
					end
					if old and read.exists(old) and read.comp(old, "LINE") then
						ctx.progress("BHP_PROGRESS_LINE", { name = planMod.groupName(g) }, g)
						-- (keepPlatforms: a cut group's rewrite keeps every
						-- stop's platform, spec 4.5, 11.50)
						local data, placedWp, wpInfo = build.makeLine(seq, old, planMod.mode(g), read.comp(old, "LINE"), nil,
							{ waypoints = wp, platforms = plats, keepPlatforms = (wp and wp.keepPlatforms) or keepPlats or nil })
						send(api.cmd.makeLineUpdateCmd(old, data), function(_, ok)
							pcall(trace.add, "build.line", { op = "update", group = g.id, k = k, line = old, ok = ok == true,
								stops = seq, mode = wp and wp.mode or nil, platformBy = byText(wpInfo), why = fallText(wpInfo),
								keptWaypoints = wpInfo and wpInfo.keptWaypoints })
							noteWp(old, placedWp, ok, "update", wpInfo)
							if not ok then
								-- (BHP-70: the game's refusal is a failure, not only the record's)
								failed("lineupdate", "makeLineUpdateCmd (rewriting the group's line; the build stops)",
									{ group = g.id, k = k, line = old, stops = seq, waypoints = placedWp and sentCount(placedWp) or nil },
									"answered " .. tostring(ok))
								return stopSub("lineupdate")
							end
							if ctx.wroteLine then ctx.wroteLine("update", old, seq) end
							lines[k] = old
							g.lines = g.lines or {}
							g.lines[k] = old
							-- a loop turned round by hand: its name says the way
							-- it runs now (not waited for: the line runs without)
							local was = nil
							local okR, name = pcall(function()
								was = read.lineName(old)
								return ctx.lineRename and ctx.lineRename(g, k, #orders, order, gh, was)
							end)
							if not okR then
								failed("linename", "working out a line's name for the way it runs", { group = g.id, k = k, line = old }, name)
							elseif name then
								send(api.cmd.makeEntitySetNameCmd(old, name), function(_, okN)
									if okN ~= true then
										failed("linenamecmd", "makeEntitySetNameCmd (a line's name for the way it runs)",
											{ group = g.id, k = k, line = old, name = name }, "answered " .. tostring(okN))
									end
								end, { what = "lineName", line = old, group = g.id, k = k, from = was, to = name })
							end
							nextSub()
						end, { what = "lineUpdate", line = old, group = g.id, k = k })
					else
						ctx.progress("BHP_PROGRESS_LINE", { name = planMod.groupName(g) }, g)
						-- the second line of a loop both ways: the first line's
						-- waypoints on the lanes the other way (spec 11.28; a
						-- Vanilla group's only: makeLine takes no mirror for a
						-- BHP group, whose second line has its own, 4.5 6)
						local mirror = nil
						if k == 2 and g.kind == "loop" and not (wp and (wp.mode == "replace" or wp.mode == "clear"))
							and lines[1] and read.exists(lines[1]) then mirror = read.comp(lines[1], "LINE") end
						local data, placedWp, wpInfo = build.makeLine(seq, nil, planMod.mode(g), nil, mirror,
							{ waypoints = wp, platforms = plats })
						send(api.cmd.makeLineCreateCmd(ctx.lineName(g, k, #orders, order, gh), ctx.lineColor(g),
							read.player(), data), function(res, ok, entities)
							local line = nil
							local okE, errE = pcall(function() line = entities[1][1] end)
							if not line then
								-- the other way the game names the new line
								failed("newline", "reading the new line from entities (resultEntity instead)",
									{ group = g.id, k = k }, okE and "none" or errE)
								local okR, errR = pcall(function() line = res.resultEntity end)
								if not okR then
									failed("newlineresult", "reading the new line from resultEntity", { group = g.id, k = k }, errR)
								end
							end
							pcall(trace.add, "build.line", { op = "create", group = g.id, k = k,
								line = type(line) == "number" and line or nil, ok = ok == true, stops = seq,
								mode = wp and wp.mode or nil, platformBy = byText(wpInfo), why = fallText(wpInfo),
								keptWaypoints = wpInfo and wpInfo.keptWaypoints })
							local made = ok and type(line) == "number" and line >= 0
							noteWp(made and line or nil, placedWp, made, "create", wpInfo)
							if not ok or type(line) ~= "number" or line < 0 then
								failed("linecreate", "makeLineCreateCmd (the group's new line; the build stops)",
									{ group = g.id, k = k, line = line, stops = seq,
									waypoints = placedWp and sentCount(placedWp) or nil },
									ok and ("no line in the answer: " .. tostring(line)) or ("answered " .. tostring(ok)))
								return stopSub("linecreate")
							end
							if ctx.wroteLine then ctx.wroteLine("create", line, seq) end
							lines[k] = line
							-- kept at once: should a later step fail, the next build
							-- rewrites this line instead of making a second one
							g.lines = g.lines or {}
							g.lines[k] = line
							ctx.save()
							nextSub()
						end, { what = "lineCreate", group = g.id, k = k })
					end
				end
			end
			local function dropLine(extra)
				send(api.cmd.makeLineDestroyCmd(extra), function(_, okD)
					if okD ~= true then
						failed("linedestroy:" .. tostring(extra), "makeLineDestroyCmd (the line the group no longer has)",
							{ line = extra, group = g.id }, "answered " .. tostring(okD))
						if ctx.wroteLine then ctx.wroteLine("destroyRefused", extra) end
					end
				end, { what = "lineDestroy", line = extra, group = g.id })
			end
			-- a loop that became an out-and-back: its second line's buses
			-- move to the first line (none are sold), then the line goes
			-- (switched between buses and trams: settle below)
			sub[#sub + 1] = function(nextSub)
				if switch then return nextSub() end
				for k = #orders + 1, #(g.lines or {}) do
					local extra = g.lines[k]
					-- a line, not only an entity: the destroy must not reach
					-- another entity that got a removed line's id (BHP-19)
					if read.exists(extra) and read.comp(extra, "LINE") and lines[1] then
						local okV, vs = pcall(api.engine.system.transportVehicleSystem.getLineVehicles, extra)
						if not okV then
							failed("extravehicles", "getLineVehicles (the line that goes; its vehicles not moved)",
								{ line = extra, group = g.id }, vs)
						end
						-- (a refusal: one warn for the line, its vehicles counted on
						-- it, BHP-70; the vehicle's id is in the record's cmd)
						local to = lines[1]
						-- a copy: each vehicle moved leaves the line, and in the
						-- game's own list the next one would be passed over
						local moving = {}
						for _, v in ipairs(okV and vs or {}) do moving[#moving + 1] = v end
						for _, v in ipairs(moving) do
							send(api.cmd.makeVehicleSetLineCmd(v, to, 0), function(_, okS)
								if okS ~= true then
									failed("moveextra:" .. tostring(extra), "vehicleSetLine (a vehicle of the line that goes, to the "
										.. "group's first line)", { line = to, from = extra, group = g.id }, "answered " .. tostring(okS))
								end
							end, { what = "vehicleSetLine", vehicle = v, line = to, from = extra })
						end
						if ctx.wroteLine then
							ctx.wroteLine("vehicles", to)
							-- (empty now: it stays so when its delete is refused)
							ctx.wroteLine("vehicles", extra)
							ctx.wroteLine("destroy", extra)
						end
						dropLine(extra)
					end
				end
				nextSub()
			end
			-- a tram group's lines as the game has them now, set against their
			-- plan, and written once more where a leg is off it (spec 4.5 9b,
			-- 11.44: once; what is off after it is only
			-- noted). Before the vehicles: a new line has none to disturb.
			-- Whatever fails here, the line is there as first made and the
			-- build goes on
			sub[#sub + 1] = function(nextSub)
				if not ctx.refixFor or not ctx.noteRefix then return nextSub() end
				local function readLine(t)
					local okB, back = pcall(build.lineWaypoints, t.line)
					local okP, plats = pcall(build.linePlatforms, t.line)
					if not okB or type(back) ~= "table" then return nil end
					return { back = back, platformsBack = okP and plats or nil, sent = t.sent, platformsSent = t.platforms }
				end
				local function note(k, fix, r)
					local okN, errN = pcall(ctx.noteRefix, g, k, fix, r)
					if not okN then failed("noterefix", "noting a tram line's second look (built.lines[].refix)", { group = g.id, k = k }, errN) end
				end
				local function legsOf(fix)
					local out = {}
					for i, l in ipairs(fix.refix.legs or {}) do out[i] = l.leg end
					return out
				end
				local function none(why) return { refix = { sent = false, legs = {}, added = 0, left = {}, why = why } } end
				local k = 0
				local function nextLine()
					k = k + 1
					if k > #orders then return nextSub() end
					local at, t = k, madeTrams[k]
					if not t then return nextLine() end
					local r = readLine(t)
					if not r then
						-- (said at the end: finishWaypointRun's "unread")
						note(at, none("unread"))
						return nextLine()
					end
					local okF, fix = pcall(ctx.refixFor, g, at, r)
					if not okF then
						failed("refix", "setting a tram line against its plan (left as first made)", { group = g.id, k = at, line = t.line }, fix)
						note(at, none("error"))
						return nextLine()
					end
					if type(fix) ~= "table" then return nextLine() end
					if not fix.wp then
						note(at, fix)
						return nextLine()
					end
					-- (the command made inside the pcall too: a throw would end
					-- the build here, or be lost in the answer of the line
					-- before, with no vehicle bought)
					local okM, cmd, placedWp, info = pcall(function()
						local data, placed, how = build.makeLine(t.seq, t.line, "tram", read.comp(t.line, "LINE"), nil,
							{ waypoints = fix.wp, keepPlatforms = fix.wp.keepPlatforms or nil })
						return api.cmd.makeLineUpdateCmd(t.line, data), placed, how
					end)
					if not okM then
						failed("refix", "making a tram line's second command (left as first made)", { group = g.id, k = at, line = t.line }, cmd)
						fix.refix.why, fix.refix.added, fix.refix.left = "error", 0, legsOf(fix)
						note(at, fix)
						return nextLine()
					end
					send(cmd, function(_, ok)
						pcall(trace.add, "build.line", { op = "refix", group = g.id, k = at, line = t.line, ok = ok == true, stops = t.seq })
						if not ok then
							failed("refixrefused", "makeLineUpdateCmd (a tram line put right once more; left as first made)",
								{ group = g.id, k = at, line = t.line }, "answered " .. tostring(ok))
							fix.refix.why, fix.refix.added, fix.refix.left = "refused", 0, legsOf(fix)
							note(at, fix)
							return nextLine()
						end
						fix.refix.sent = true
						t.sent, t.platforms = placedWp, type(info) == "table" and info.platformsSent or nil
						noteLine(at, t.line, fix.wp, placedWp, "refix", info)
						local r2 = readLine(t)
						if not r2 then fix.refix.why, fix.refix.left = "unread", legsOf(fix) end
						note(at, fix, r2)
						nextLine()
					end, { what = "lineUpdate", line = t.line, group = g.id, k = at })
				end
				nextLine()
			end
			-- the vehicles (spec 4.5, 11.11): the consist chosen in the lines
			-- tab, as many as consist.buyCount says (a new group the plan on
			-- each line, a group with lines only on a line it gets now). None
			-- chosen (the kind's list is empty): the lines are made, nothing
			-- is bought. A vehicle that cannot be bought (no depot of its kind,
			-- no money) is counted and the build goes on (no depot is
			-- built)
			local kind = planMod.mode(g)
			local row = ctx.consistFor and ctx.consistFor(kind) or nil
			for k = 1, switch and 0 or #orders do
				sub[#sub + 1] = function(nextSub, stopSub)
					local line = lines[k]
					-- only the vehicles of the group's kind count; the others
					-- (left from before a switch) are reported, not sold
					local _, other = build.lineVehicleCount(line, kind)
					result.otherKind = result.otherKind + other
					local want = consistMod.buyCount(g.veh, oldLines, k, firstHad)
					if want <= 0 then return nextSub() end
					if not row then
						build.missing(result, kind, want, kind == "tram" and "none" or "nobus")
						return nextSub()
					end
					-- a consist that needs the catenary on a group whose streets
					-- lack it: not bought (spec 3.7, 4.5), another is not taken
					if kind == "tram" and row.needsWire and ctx.wireBlock and ctx.wireBlock(g) then
						result.noWire = result.noWire or {}
						if not result.noWire[g.id] then
							result.noWire[g.id] = true
							result.noWire[#result.noWire + 1] = planMod.groupName(g)
						end
						-- told by its own sentence (BHP_WHY_NOWIRE), not counted with
						-- the trams a missing depot left unbought
						return nextSub()
					end
					-- a group that does not stop at the hub: at its first stop
					local from = (g.noHub and orders[k][1]) or gh
					local o = { g = g, name = planMod.groupName(g), k = k, kind = kind, line = line, row = row, want = want,
						seqLen = #route.lineStops(g.kind, gh, orders[k], g.noHub), x = from.x, y = from.y,
						at = build.depotCheck(kind, line, from.x, from.y) }
					-- a far depot the player has not said yes to: the line stays
					-- without its vehicles, asked about once after the build
					-- (spec 11.83; model.askFar, build.buyHeld)
					if o.at.far and ctx.farOk and not ctx.farOk(line, o.at.depot) then
						result.held = result.held or {}
						result.held[#result.held + 1] = o
						return nextSub()
					end
					build.buyLine(o, ctx, result, buyFails, nextSub, stopSub)
				end
			end
			-- a tram line's stops the game finds no way to (track missing)
			if planMod.mode(g) == "tram" then
				sub[#sub + 1] = function(nextSub)
					for k = 1, #orders do
						local n = lines[k] and read.lineProblems(lines[k]) or nil
						result.problems = result.problems or {}
						result.problems[#result.problems + 1] = { line = lines[k], group = g.id, k = k, stops = n }
						if n and n > 0 then
							-- the legs, from which stop to which (read.problemLegs)
							local legs = read.problemLegs and read.problemLegs(lines[k]) or nil
							local parts = {}
							for _, l in ipairs(legs or {}) do
								parts[#parts + 1] = tostring(l.from) .. " -> " .. tostring(l.to)
							end
							-- the values in the save data's detail too (an e2e
							-- found it empty): each leg with no
							-- way "from>to:why:source" (source: how the build
							-- planned that leg, ctx.plannedLegs, the record's
							-- build.legs; "?" when no planned leg has those
							-- names), then every planned leg of the line
							local planned = ctx.plannedLegs and ctx.plannedLegs(g, k) or nil
							local sources, plan = {}, {}
							for _, l in ipairs(type(planned) == "table" and planned or {}) do
								local a, b = tostring(l.fromName or l.from), tostring(l.toName or l.to)
								if sources[a .. ">" .. b] == nil then sources[a .. ">" .. b] = tostring(l.source) end
								plan[#plan + 1] = a .. ">" .. b .. ":" .. tostring(l.source)
							end
							local noPath = {}
							for _, l in ipairs(legs or {}) do
								local a, b = tostring(l.from), tostring(l.to)
								noPath[#noPath + 1] = a .. ">" .. b .. ":" .. tostring(l.why) .. ":" .. (sources[a .. ">" .. b] or "?")
							end
							read.log("problems:" .. tostring(lines[k]), "tram line " .. tostring(lines[k]) .. " of group "
								.. tostring(g.id) .. ": " .. n .. " stops without a way"
								.. (#parts > 0 and (": " .. table.concat(parts, ", ")) or ""), "warn",
								{ what = "the game's line problems after the build", line = lines[k], group = g.id, k = k,
								n = n, noPath = noPath, planned = plan })
							pcall(trace.add, "build.noWay", { line = lines[k], group = g.id, k = k, n = n, legs = legs })
						end
					end
					nextSub()
				end
			end
			-- the switch's lines, one after the other (kindswitch.chain): not
			-- one is bought or sold where the trams have no way
			if switch and switch.to == "tram" then
				sub[#sub + 1] = function(nextSub, stopSub)
					for _, p in ipairs(result.problems or {}) do
						if p.group == g.id and (p.stops or 0) > 0 then run.why = "nopath" end
					end
					if run.why then return stopSub("switch") end
					nextSub()
				end
			end
			for k = 1, switch and #orders or 0 do
				sub[#sub + 1] = function(nextSub)
					local it, line = switch.lines[k], lines[k]
					local from = (g.noHub and orders[k][1]) or gh
					-- (trams to buses: the line has the stops of before still)
					local stops = not it.fresh and switch.to == "bus" and count(field(read.comp(line, "LINE"), "stops")) or 0
					local o = { g = g, name = planMod.groupName(g), k = k, kind = kind, line = line, row = row, want = it.need,
						seqLen = stops > 0 and stops or #route.lineStops(g.kind, gh, orders[k], g.noHub), x = from.x, y = from.y,
						item = it, run = run }
					if it.need > 0 and row then
						o.at = build.depotCheck(kind, line, from.x, from.y)
						if o.at.far and ctx.farOk and not ctx.farOk(line, o.at.depot) then
							result.held = result.held or {}
							result.held[#result.held + 1] = o
							run.held = run.held + 1
							return nextSub()
						end
					end
					kindswitch.chain(build, o, ctx, result, buyFails, nextSub)
				end
			end
			-- the lines made or rewritten so far and their route, for the
			-- save (spec 4.3): also when a later step stops the build, as
			-- those lines are in the game with that route
			-- done: the build of the group went through; a stopped one keeps
			-- the mark (11.51: a loop both ways switched to 標準 whose second
			-- line was not rewritten still has BHP's waypoints there, so its
			-- next 標準 build must take them off, spec 4.5 8)
			-- into: the result it goes to (a switch's end may come after the
			-- build's own, build.buyHeld)
			local function noteMade(done, into)
				local result = into or result
				local made = {}
				for k = 1, #orders do
					if lines[k] then made[#made + 1] = lines[k] end
				end
				if #made == 0 then return end
				result.made = result.made or {}
				-- a tram line's row has its track level (the mark that it is
				-- BHP's own way, spec 4.3, 11.44), a bus line's four fields
				-- (a tram line built カスタム: five fields beginning bhp, the
				-- mark; built 標準: four beginning vanilla, no mark, its track
				-- level gone, spec 4.3 11.51 補った点 6)
				local r = planMod.route(g)
				local isTram = planMod.mode(g) == "tram"
				local used = planMod.routeUsed(g)
				local custom = isTram and used.mode == "bhp"
				local mark = custom or (not done and isTram and g.routeMark == true) or nil
				if isTram then r.mode = used.mode end
				-- (the row keeps the mark too: five fields, read as カスタム)
				r.track = mark and used.track or nil
				g.routeMark = mark
				if isTram and done then g.tramMode = used.mode end
				if not isTram and type(g.route) == "table" then g.route.track = nil end
				result.made[#result.made + 1] = { group = g.id, lines = made, route = r }
			end
			-- the group is built: its lines are the plan's
			local function close(into)
				g.lines = lines
				g.switch = nil
				-- the order the lines got is the group's own from now on, as
				-- when the planner is opened again (before its signature)
				planMod.takeLineOrder(g, orders[1])
				g.built = planMod.signature(state, g)
				-- whether its kind follows its stops from now on, as when the
				-- planner is opened again (spec 11.86)
				planMod.markKind(state, g)
				-- made by its route now: not changed by it any more (spec 4.4)
				planMod.markRouteBuilt(g)
				-- the lines it has now and their route, for the save (spec 4.3)
				noteMade(true, into)
				if wasBuilt then into.rebuilt = (into.rebuilt or 0) + 1 else into.new = (into.new or 0) + 1 end
				ctx.save()
			end
			-- the end of a switch, here or once the far depot was answered for
			-- (build.buyHeld): built when every line got through, else left
			-- "changed" with its lines as they are, for the next press
			-- reason: a line the game refused, which stops the build
			local function settle(reason, into, nextG, stopG)
				local now = planMod.group(state, g.id) or g
				local after = kindswitch.work(state, now, run.guard(), run.gone, agreed.sell)
				local why = reason or run.why or (after and after.unread and "unread") or nil
				for _, it in ipairs(switch.lines) do why = why or it.why end
				local function empty(line)
					local s = kindswitch.survey(line, switch.to, nil, run.gone)
					for _, list in ipairs({ s.old, s.new, s.unsold }) do
						for _, v in ipairs(list) do if not run.moved[v] then return false end end
					end
					return not s.unread
				end
				local function stopped(because, all)
					if after and type(now.switch) == "table" then now.switch.left = after.left end
					for k = #switch.lines, 2, -1 do
						local it = switch.lines[k]
						-- a second line made just now that got no vehicle: a line
						-- nothing runs on is not left behind
						if it.fresh and (it.bought or 0) == 0 and it.line and now.lines and now.lines[k] == it.line
							and empty(it.line) then
							now.lines[k] = nil
							if ctx.wroteLine then ctx.wroteLine("destroy", it.line) end
							dropLine(it.line)
						end
					end
					-- (BHP's waypoints for trams are on its lines: made a 標準 bus
					-- group again, its next build takes them off)
					if next(madeTrams) ~= nil then now.routeMark = true end
					build.switchEntry(into, now, switch, because, after, true)
					ctx.save()
					if all then return stopG(because) end
					nextG()
				end
				local left = after and after.sell or 0
				for _, it in ipairs(switch.lines) do left = left + it.need end
				-- (which ones are protected never read: that none may be sold is
				-- not known, so it is no end)
				if not why and after and after.unsold > 0 and run.guard() == false then why = "unread" end
				-- trams nobody may sell: the line stays theirs
				if not why and switch.to == "bus" and after and after.unsold > 0 then why = "unsold" end
				-- (one of the old kind come on the lines since the question: told
				-- and asked about at the next press)
				if not why and after and after.late > 0 then why = "late" end
				if why or left > 0 then return stopped(why, reason ~= nil) end
				local last = {}
				for k, it in ipairs(switch.lines) do
					if switch.to == "bus" and not it.fresh then last[#last + 1] = writes[k] end
				end
				chain(last, function(r)
					if r then return stopped(r, true) end
					for k = #orders + 1, #(g.lines or {}) do
						local extra = g.lines[k]
						if read.exists(extra) and read.comp(extra, "LINE") and empty(extra) then
							if ctx.wroteLine then
								ctx.wroteLine("vehicles", extra)
								ctx.wroteLine("destroy", extra)
							end
							dropLine(extra)
						end
					end
					close(into)
					build.switchEntry(into, g, switch, nil, after, false)
					nextG()
				end)
			end
			chain(sub, function(reason)
				if switch then
					if reason == "switch" then reason = nil end
					if run.held > 0 and not reason then
						-- (the plan as it is now: another by the answer is not
						-- gone on with)
						run.settle = settle
						run.state = state
						run.plan = planMod.signature(state, g) .. "|" .. planMod.routeKey(g)
						return nextStep()
					end
					return settle(reason, result, nextStep, stop)
				end
				if reason then
					noteMade()
					return stop(reason)
				end
				close(result)
				nextStep()
			end)
		end
	end

	chain(steps, function(reason)
		result.reason = reason or result.reason
		done(result)
	end)
end

-- What a switch between buses and trams did for group g, into result.switches
-- and one record entry a line (build.switch). switch: kindswitch.work's at its
-- start, with what the chain did on its lines; why: what stopped it; after:
-- the work left now (nil: none); stopped: the group is "changed" still.
function build.switchEntry(result, g, switch, why, after, stopped)
	-- (another kind chosen since: what is left of that one is not this one's)
	if after and after.to ~= switch.to then after = nil end
	local e = { group = g.id, name = planMod.groupName(g), to = switch.to, n = switch.n, why = why, stopped = stopped == true,
		unsold = after and after.unsold or 0, late = after and after.late or 0, left = 0, stuck = 0, refused = false, lines = {} }
	for k, it in ipairs(switch.lines) do
		local rest = after and after.lines[k] and #after.lines[k].sell or #it.sell
		local row = { group = g.id, line = it.line, from = switch.from, to = switch.to, sold = it.sold or 0,
			bought = it.bought or 0, left = math.max(it.need, rest), why = it.why or why }
		e.lines[k] = row
		e.left = e.left + row.left
		e.stuck = e.stuck + (it.stuck or 0)
		e.refused = e.refused or it.why == "sell"
		pcall(trace.add, "build.switch", { group = row.group, line = row.line, from = row.from, to = row.to,
			sold = row.sold, bought = row.bought, left = row.left, why = row.why, unsold = e.unsold }, { level = "info" })
	end
	e.done = math.max(0, e.n - e.left)
	result.switches = result.switches or {}
	result.switches[#result.switches + 1] = e
	return e
end

-- Buys the vehicles a build held back (result.held) at the depots it found,
-- once the player said yes (spec 11.83). ctx: progress, noteBuy, noteSell as
-- build.run's. done(result): { bought, boughtTrams, missingBuses,
-- missingTrams, reason, tramReason, buyError } as a build's, with what the
-- switches waiting among them came to (sold, switches, made).
-- no: the answer was no: nothing is bought, and those switches stop there.
function build.buyHeld(held, ctx, done, no)
	local result = { bought = 0, boughtTrams = 0, missingBuses = 0, missingTrams = 0 }
	local fails, steps = {}, {}
	for _, o in ipairs(held) do
		local run = o.run
		if run then
			steps[#steps + 1] = function(next, stop)
				local function after()
					run.held = run.held - 1
					if run.held > 0 then return next() end
					run.settle(nil, result, next, stop)
				end
				local g = planMod.group(run.state, o.g.id)
				-- (an Undo makes the plan's groups anew: o.g is not in it then)
				if g ~= o.g or planMod.signature(run.state, g) .. "|" .. planMod.routeKey(g) ~= run.plan then
					run.why = "changed"
				elseif no then
					o.item.why = "far"
				else
					return kindswitch.chain(build, o, ctx, result, fails, after)
				end
				after()
			end
		elseif not no then
			steps[#steps + 1] = function(next, stop) build.buyLine(o, ctx, result, fails, next, stop) end
		end
	end
	chain(steps, function(reason)
		result.reason = reason or result.reason
		pcall(build.reportBuyFailures, fails)
		done(result)
	end)
end

-- Turns a line of the game round so that it starts at the station group
-- first (spec 11.26 11b: the window turns a loop
-- through the hub to start there when it opens, and writes it back to the
-- game at once). The stops are the line's own as the game has them now,
-- made again by build.makeLine with the old LINE component, so every stop
-- keeps the player's settings and its waypoints go round with it
-- (BHP-58), and its platform too (keepPlatforms: the
-- same ring, so the platform the line used still faces its way; a turn is
-- no reorder, 2026-12-09). done(ok, why): why "unread" (the line's
-- stops not read), route.turnedTo's, "error" (the line could not be
-- made), "refused" (the game refused the command); ok with why "same"
-- when it starts there already (nothing sent).
function build.rotateLine(line, first, kind, done)
	local old = read.comp(line, "LINE")
	local stops = field(old, "stops")
	local n = count(stops)
	if n == 0 then return done(false, "unread") end
	local groups = {}
	for j = 1, n do
		local g = field(item(stops, j), "stationGroup")
		if g == nil then return done(false, "unread") end
		groups[j] = g
	end
	local turned, why = route.turnedTo(groups, first)
	if not turned then return done(false, why) end
	if why == false then return done(true, "same") end
	-- (the same ring started at the hub: every stop keeps its platform, its
	-- leg and so its waypoints, build.makeLine's keepPlatforms)
	local ok, data = pcall(build.makeLine, turned, line, kind, old, nil, { keepPlatforms = true })
	if not ok then
		read.log("rotate:" .. tostring(data), "turning line " .. tostring(line) .. " failed: " .. tostring(data))
		return done(false, "error")
	end
	-- (the command made inside a pcall: a throw would leave the window
	-- waiting for an answer that never comes)
	local okC, cmd = pcall(api.cmd.makeLineUpdateCmd, line, data)
	if not okC then
		read.log("rotate:" .. tostring(cmd), "turning line " .. tostring(line) .. " failed: " .. tostring(cmd))
		return done(false, "error")
	end
	send(cmd, function(_, success)
		if success then return done(true, nil) end
		failed("rotate", "makeLineUpdateCmd (turning the line to start at the hub)", { line = line, first = first },
			"answered " .. tostring(success))
		done(false, "refused")
	end, { what = "rotateLine", line = line })
end

-- Writes a line of the game back with one thing changed (spec 3.3, 3.6,
-- 11.48: the stop list's waypoint row's × and the map
-- mark's "この通過点を削除" take the waypoint off the game's line at once;
-- the same form as build.rotateLine): the line's own stops as the game has
-- them now, in the same order, made again by build.makeLine with the old
-- LINE component and keepPlatforms, so every stop keeps the player's
-- settings, platform, alternatives and waypoints (tags too: none
-- twice), then makeLineUpdateCmd. edit: { dropWaypoint = { stop
-- (j, 1-based, of the line as read now), q (its place among that stop's
-- waypoints), key (plan.waypointKey) } }: that one waypoint of that one
-- stop is left out; at q only when its key there is key, else the first
-- of key on stop j (the line moved under it); another stop's waypoint
-- with the same key stays (an out-and-back's way back, a loop's second
-- stop at a station group). done(ok, why, info): why "noLine" (the
-- line's stops not read), "gone" (stop j has no waypoint of that key now:
-- moved or taken off in the line manager; nothing sent), "noEdit"
-- (nothing to change), "error" (the line or the command could not be
-- made; info.err), "refused" (the game refused the command); info: { q
-- (the place left out), entity, lane, param, tag (the waypoint's, so the
-- record says what went) }. Logs nothing: the caller (model.dropWaypoint)
-- says each failure once.
function build.editLine(line, kind, edit, done)
	local old = read.comp(line, "LINE")
	local stops = field(old, "stops")
	local n = count(stops)
	if n == 0 then return done(false, "noLine", {}) end
	local groups = {}
	for j = 1, n do
		local g = field(item(stops, j), "stationGroup")
		if g == nil then return done(false, "noLine", {}) end
		groups[j] = g
	end
	local dw = type(edit) == "table" and type(edit.dropWaypoint) == "table" and edit.dropWaypoint or nil
	if not dw then return done(false, "noEdit", {}) end
	local info = {}
	local j = dw.stop
	local o = (type(j) == "number" and j >= 1 and j <= n) and item(stops, j) or nil
	local wps = field(o, "waypoints")
	local function keyAt(q)
		local ok, key, w = pcall(function()
			local w = item(wps, q)
			local ep = w.edgePos
			return planMod.waypointKey(groups[j], ep.edgeId.entity, ep.edgeId.index, ep.param), w
		end)
		if ok then return key, w end
		return nil, nil
	end
	local at, got = nil, nil
	if o ~= nil and dw.key ~= nil then
		if type(dw.q) == "number" then
			local k, w = keyAt(dw.q)
			if k == dw.key then at, got = dw.q, w end
		end
		if not at then
			for q = 1, count(wps) do
				local k, w = keyAt(q)
				if k == dw.key then
					at, got = q, w
					break
				end
			end
		end
	end
	if not at then return done(false, "gone", info) end
	info.q = at
	pcall(function()
		local ep = got.edgePos
		info.entity, info.lane, info.param = ep.edgeId.entity, ep.edgeId.index, ep.param
	end)
	pcall(function() info.tag = got.tag end)
	local ok, data = pcall(build.makeLine, groups, line, kind, old, nil, { keepPlatforms = true, dropAt = { [j] = at } })
	if not ok then
		info.err = tostring(data)
		return done(false, "error", info)
	end
	-- (the command made inside a pcall: a throw would leave the window
	-- waiting for an answer that never comes)
	local okC, cmd = pcall(api.cmd.makeLineUpdateCmd, line, data)
	if not okC then
		info.err = tostring(cmd)
		return done(false, "error", info)
	end
	send(cmd, function(_, success)
		if success then return done(true, nil, info) end
		done(false, "refused", info)
	end, { what = "editLine", line = line, stop = j, q = at })
end

-- One stop of a line put on another platform, or given other alternatives,
-- everything else as it was (spec 3.6, 11.47 stage 2: a built group's stop
-- row's "Select Terminals", terminal.lua; the plan §4.4). The line is made
-- again as build.rotateLine makes it (makeLine's keepPlatforms on the
-- line's own order and the old LINE: every stop keeps its settings,
-- waypoints and platform; the line its cargo filters and reservation
-- priority, BHP-101), not with base's line manager's own way, which
-- differs between the builds (40444 Line.new and autoAssignTerminals,
-- 40460 createLineComponentFromReactLine [ソース]). Measured on 40460: only
-- that stop's station, terminal or alternatives changed [計測, T4].
-- stopIndex: 0-based, the stop only (no
-- waypoints); change: { station, terminal } (0-based, as the game's), {
-- alternatives = { {station, terminal} } } (the whole list), or { altAdd
-- = {station, terminal} } / { altRemove = ... } (one, on the old LINE's
-- list of that stop as read when sent); kind: "bus" or "tram" (nil =
-- bus). done(ok, why, info): why "unread" (the line's stops not read),
-- "nostop" (no stop stopIndex), "error" (not made), "refused" (the game
-- refused the command); info { before, after (build.platformOf's of that
-- stop), stops, copied = { customFilters, reservationPriority } (whether
-- the made line has the old line's) }.
function build.setStopPlatform(line, stopIndex, change, kind, done)
	local old = read.comp(line, "LINE")
	local stops = field(old, "stops")
	local n = count(stops)
	if n == 0 then return done(false, "unread") end
	local groups = {}
	for j = 1, n do
		local g = field(item(stops, j), "stationGroup")
		if g == nil then return done(false, "unread") end
		groups[j] = g
	end
	local i = type(stopIndex) == "number" and stopIndex + 1 or nil
	if not i or i < 1 or i > n or i % 1 ~= 0 or type(change) ~= "table" then return done(false, "nostop") end
	local info = { stops = n, before = build.platformOf(item(stops, i)), copied = {} }
	local ok, data = pcall(build.makeLine, groups, line, kind, old, nil, { keepPlatforms = true })
	if not ok then
		failed("terminal", "making line " .. tostring(line) .. " again for a platform change", { line = line, stop = stopIndex }, data)
		return done(false, "error", info)
	end
	local okE, errE = pcall(function()
		-- the stops as a Lua list (an item of the game's list may be a
		-- copy), changed, put back whole
		local list = {}
		for k = 1, count(data.stops) do list[k] = item(data.stops, k) end
		local s = list[i]
		local alts = change.alternatives
		if change.altAdd ~= nil or change.altRemove ~= nil then
			-- one added or taken off the stop's list as the line has it now,
			-- not as a popover read it:
			-- two adds in a row, before it read the line again, kept the
			-- second only
			-- (the old LINE's stop's list, not the copy's: a copy that lost
			-- them would take the others off)
			local x = change.altAdd or change.altRemove
			local cur, have = {}, false
			local l = field(item(stops, i), "alternativeTerminals")
			for k = 1, count(l) do
				local t = item(l, k)
				local st, te = field(t, "station"), field(t, "terminal")
				if st == x.station and te == x.terminal then
					have = true
					if change.altAdd ~= nil then cur[#cur + 1] = { station = st, terminal = te } end
				else
					cur[#cur + 1] = { station = st, terminal = te }
				end
			end
			if change.altAdd ~= nil and not have then cur[#cur + 1] = { station = x.station, terminal = x.terminal } end
			alts = cur
		end
		if alts ~= nil then
			local terminals = {}
			for _, t in ipairs(alts) do
				terminals[#terminals + 1] = api.type.StationTerminal.new(t.station, t.terminal)
			end
			s.alternativeTerminals = terminals
			info.alternatives = alts
		else
			s.station, s.terminal = change.station, change.terminal
		end
		data.stops = list
		info.after = build.platformOf(s)
	end)
	if not okE then
		failed("terminal", "changing stop " .. tostring(stopIndex) .. " of line " .. tostring(line), { line = line, stop = stopIndex }, errE)
		return done(false, "error", info)
	end
	for _, name in ipairs({ "customFilters", "reservationPriority" }) do
		info.copied[name] = field(old, name) ~= nil and field(data, name) ~= nil
	end
	local okC, cmd = pcall(api.cmd.makeLineUpdateCmd, line, data)
	if not okC then
		failed("terminal", "makeLineUpdateCmd (a stop's platform)", { line = line, stop = stopIndex }, cmd)
		return done(false, "error", info)
	end
	send(cmd, function(_, success)
		if success then return done(true, nil, info) end
		failed("terminal", "makeLineUpdateCmd (a stop's platform)", { line = line, stop = stopIndex },
			"answered " .. tostring(success))
		done(false, "refused", info)
	end, { what = "terminal", line = line, stop = stopIndex })
end

-- The vehicles of the kind ("bus" or "tram"; nil = bus) on a line, and
-- those of the other kind (a group switched between bus and tram keeps the
-- vehicles it had: nothing is sold here).
function build.lineVehicleCount(line, kind)
	local ok, vs = pcall(api.engine.system.transportVehicleSystem.getLineVehicles, line)
	if not ok then failed("linevehicles", "getLineVehicles (counted as 0)", { line = line, kind = kind or "bus" }, vs) end
	if not ok or type(vs) ~= "table" then return 0, 0 end
	local mine, other = 0, 0
	for _, v in ipairs(vs) do
		if read.vehicleKind(v) == (kind or "bus") then mine = mine + 1 else other = other + 1 end
	end
	return mine, other
end

return build
