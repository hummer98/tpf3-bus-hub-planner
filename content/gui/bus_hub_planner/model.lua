-- Bus Hub Planner: the window's model. It ties the pure modules (plan,
-- coverage, route) to what game_read found and to the savegame
-- (store). The recipes in ui.lua only draw it and call its actions.
local consistMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consist.lua"
local consiststore = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consiststore.lua"
local catalog = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consist_picker/catalog.lua"
local pickstore = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consist_picker/store.lua"
local settings = require "hummer_bus_hub_planner::/gui/bus_hub_planner/settings.lua"
local coverage = require "hummer_bus_hub_planner::/gui/bus_hub_planner/coverage.lua"
local geometry = require "hummer_bus_hub_planner::/gui/bus_hub_planner/geometry.lua"
local hand = require "hummer_bus_hub_planner::/gui/bus_hub_planner/handstop.lua"
local linegroups = require "hummer_bus_hub_planner::/gui/bus_hub_planner/linegroups.lua"
local planMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/plan.lua"
local present = require "hummer_bus_hub_planner::/gui/bus_hub_planner/present.lua"
local read = require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_read.lua"
local roads = require "hummer_bus_hub_planner::/gui/bus_hub_planner/roads.lua"
local route = require "hummer_bus_hub_planner::/gui/bus_hub_planner/route.lua"
local store = require "hummer_bus_hub_planner::/gui/bus_hub_planner/store.lua"
local track = require "hummer_bus_hub_planner::/gui/bus_hub_planner/track.lua"
local oneway = require "hummer_bus_hub_planner::/gui/bus_hub_planner/oneway.lua"
local trace = require "hummer_bus_hub_planner::/gui/bus_hub_planner/trace.lua"
local platformsMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/platforms.lua"
local weights = require "hummer_bus_hub_planner::/gui/bus_hub_planner/weights.lua"
local routestore = require "hummer_bus_hub_planner::/gui/bus_hub_planner/routestore.lua"
local section = require "hummer_bus_hub_planner::/gui/bus_hub_planner/section.lua"
local orderstore = require "hummer_bus_hub_planner::/gui/bus_hub_planner/orderstore.lua"
local namestore = require "hummer_bus_hub_planner::/gui/bus_hub_planner/namestore.lua"
-- base's "Select Terminals" opened from a stop row (spec 11.47 stage 2):
-- refreshLive reads what its button needs and closes it when its line goes
local terminal = require "hummer_bus_hub_planner::/gui/bus_hub_planner/terminal.lua"
-- the occupancy record (spec 11.40): read here through occlog only (its
-- save data key is named there alone)
local occlog = require "hummer_bus_hub_planner::/gui/bus_hub_planner/occlog.lua"
-- the game's lines changed while the window is open (spec 11.82)
local linewatch = require "hummer_bus_hub_planner::/gui/bus_hub_planner/linewatch.lua"
-- the vehicles past their lifespan, with Age of Mobility's ageing on (spec
-- 11.67)
local lifespan = require "hummer_bus_hub_planner::/gui/bus_hub_planner/lifespan.lua"
-- buses and trams switched on lines that run vehicles (spec 11.87)
local kindswitch = require "hummer_bus_hub_planner::/gui/bus_hub_planner/kindswitch.lua"

local model = {}
-- Helpers and constants of this file alone, which keep nothing between two
-- calls: in a table and not each a local of the file, as a function of the
-- game's Lua holds 200 locals at most and the game puts seven of its own
-- before the file (past that the file does not load, and the game's whole
-- UI goes with it). A new one goes here too. Not handed out: what the other
-- files use is model's.
local inner = {}

-- (the store knows nothing of the planner: its failures are told here)
pickstore.log = read.log

-- translated text with {name} placeholders
function model.T(key, values)
	local tr = nil
	pcall(function() tr = _ end)
	return present.format(present.tr(tr, key, key), values)
end
local T = model.T

-- What goes between two sentences of one message: strings.json's
-- BHP_SENTENCE_SEP (ja "": "。" ends a sentence and a space after it
-- shows as a gap; en " "). Only
-- one or more spaces are taken from it as they are: how the game's _
-- hands back an empty value (the key, "", or a space trimmed) is not on
-- record [推測], so anything else, "" included, lets the sentence before
-- decide (a full-width full stop, ！, ？ or bracket: none, else a space).
-- ja's and zh's sentences end in 。 (or ！ ？), so both ways give the same.
function model.sentenceSep(before)
	local tr = nil
	pcall(function() tr = _ end)
	if type(tr) == "function" then
		local ok, s = pcall(tr, "BHP_SENTENCE_SEP")
		if ok and type(s) == "string" and s:match("^%s+$") then return s end
	end
	local tail = type(before) == "string" and before:sub(-3) or ""
	-- (！ U+FF01 and ？ U+FF1F as bytes: a literal of a glyph Lato lacks
	-- fails test_glyphs, though these are never drawn from here)
	if tail == "。" or tail == "\239\188\129" or tail == "\239\188\159" or tail == "）" or tail == "」" then return "" end
	return " "
end

-- Sentences joined with model.sentenceSep; nil and "" are left out; nil
-- when none is left.
function model.joinSentences(...)
	local out = nil
	for i = 1, select("#", ...) do
		local s = select(i, ...)
		if type(s) == "string" and s ~= "" then
			out = out and (out .. model.sentenceSep(out) .. s) or s
		end
	end
	return out
end
local join = model.joinSentences

-- A cost as the sentences put it after what was done: "（$311,210）" /
-- " ($311,210)" (BHP_COST_PAREN), and nothing for none, as the build's
-- button drops it (no "（$0）").
function model.costParen(v)
	if type(v) ~= "number" or v ~= v or v <= 0 then return "" end
	return T("BHP_COST_PAREN", { cost = present.money(v) })
end

function model.now()
	local ok, t = pcall(api.util.getApplicationTime)
	if ok and type(t) == "number" then return t end
	return nil
end

-- A stop's two numbers (spec 11.41): the residents reached (cap, as
-- before) and the people whose destination is a reached shop or work
-- (visit, the stops tab's label's second number). visit nil while the
-- map was not read (m.peopleBy "capacity"): the label's "–", as a stop of
-- homes only could not tell that apart from a 0 itself.
-- On the grid of the town's buildings made once at open (m.buildingGrid:
-- the same buildings, so the same counts as a grid made for the stop);
-- one made for the stop when it is not of m.buildings.
local function stopCounts(m, p)
	local bg = m.buildingGrid
	local grid = type(bg) == "table" and bg.buildings == m.buildings and type(m.buildings) == "table"
		and bg.n == #m.buildings and bg.grid or nil
	local cap, visit = coverage.numbersOfStopOn(grid, m.buildings, p)
	if m.peopleBy ~= "residents" then visit = nil end
	return cap, visit
end
model.stopCounts = stopCounts

local function stopName(snap, n)
	return T("BHP_STOP_NAME", { town = snap.name, n = n })
end

-- The new stops of placement option i, named and weighted.
local function placedFor(m, i)
	local out = {}
	local o = m.options[i]
	for k, c in ipairs(o and o.stops or {}) do
		local cap, visit = stopCounts(m, c)
		out[#out + 1] = { x = c.x, y = c.y, name = stopName(m.snap, k), edge = c.edge,
			cap = cap, visit = visit }
	end
	return out
end

-- The town's stops as read (snap.stops): its street stops and its
-- terminals that buses or trams stop at (terminal = true; mx, my the
-- station's middle; cx, cy where the mark is drawn; areas the circles the
-- range is counted through; boxes a street stop's platforms; tramOnly: only
-- trams stop there, read.stations).
local function existingStops(m)
	local out = {}
	for _, s in ipairs(m.snap.stops) do
		local cap, visit = stopCounts(m, s)
		out[#out + 1] = { id = s.id, x = s.x, y = s.y, name = s.name, entity = s.entity,
			cap = cap, visit = visit, terminal = s.terminal, mx = s.mx, my = s.my,
			cx = s.cx, cy = s.cy, areas = s.areas, boxes = s.boxes, tramOnly = s.tramOnly }
	end
	return out
end

-- The stops the placement options build on: the town's stops as read, and
-- the plan's stops placed since (the stops tab's button), so the options
-- after a placing count them as there, not as stops to add. Not a stop the
-- plan has excluded (BHP-56: excluding keeps a stop out
-- of the coverage and off the lines tab): the options count without it,
-- as the coverage beside the tabs does (model.coverage), and fill what it
-- reached with stops elsewhere (plan.excludedPlaces keeps them off its
-- street). Before, the options counted an excluded stop in the game and
-- the tooltip's numbers were not the stops tab's row nor the coverage
-- after the option was chosen [計測: 95 % option 15
-- stops, 0.9613; the row 6 + 8, the coverage 94 %]. The cargo's only
-- (cargoOut) are left out too: the coverage leaves them out, and no bus
-- stops there. Only the counting: the groups still run through an
-- excluded stop a game line stops at (model.readGroups, lineIn).
-- The stops to place put there by hand are in it too: the options leave
-- them where they are, so they count what those reach and add the rest. One
-- moved from its place in the game counts where it goes, not there.
local function optionBase(m)
	local excl, keep = {}, {}
	for _, s in ipairs(m.state and m.state.stops or {}) do
		if s.entity ~= nil then
			if s.excluded then excl[s.entity] = true else keep[s.entity] = true end
		end
	end
	local function isOut(e) return e ~= nil and excl[e] and not keep[e] end
	local out, seen, moved = {}, {}, {}
	for _, s in ipairs(planMod.toMove(m.state or {})) do moved[s.from.entity] = true end
	for _, e in ipairs(existingStops(m)) do
		if e.entity then seen[e.entity] = true end
		if not isOut(e.entity) and not (e.entity and moved[e.entity]) then out[#out + 1] = e end
	end
	for _, s in ipairs(m.state and m.state.stops or {}) do
		if (s.phys or s.hand) and not s.excluded and not (s.entity and seen[s.entity]) then
			out[#out + 1] = { id = s.id, x = s.x, y = s.y, cx = s.cx, cy = s.cy, areas = s.areas, name = s.name,
				entity = s.entity, cap = s.cap, visit = s.visit }
		end
	end
	return out
end

-- Whether a passenger line of the player stops at one of the town's stops
-- (read once at open, from the snapshot): with model.hasLines, it decides
-- whether stops new to the plan join the first group (plan.newStopGroup).
local function townLines(snap)
	local stops = {}
	for _, s in ipairs(snap.stops or {}) do
		if s.entity then stops[s.entity] = true end
	end
	for _, info in pairs(snap.lines or {}) do
		for _, pt in ipairs(type(info) == "table" and info.points or {}) do
			if pt.group and stops[pt.group] then return true end
		end
	end
	return false
end

-- Whether the town has lines: a line of the player stops at one of its
-- stops, or the plan has a built group. While it has none, the stops new
-- to the plan join the first group, a loop one way (spec 11.61), so the
-- build makes the town's first loop, one line; once it
-- has, they join no group and the player sorts them on the lines tab.
function model.hasLines(m)
	return m.townLines == true or planMod.anyBuilt(m.state)
end

-- The station groups a passenger line of the player stops at, as the
-- window read them at open (snap.lines): { [station group] = true }. A line
-- the plan's groups hold is the plan's own (built by the planner), not the
-- player's: a stop taken out of its group still counts, the player can put
-- it back.
function model.servedStops(m)
	local planned = {}
	for _, g in ipairs(m.state and m.state.groups or {}) do
		for _, l in ipairs(g.lines or {}) do planned[l] = true end
	end
	local out = {}
	for line, info in pairs(m.snap and m.snap.lines or {}) do
		if not planned[line] then
			for _, pt in ipairs(type(info) == "table" and info.points or {}) do
				if pt.group ~= nil then out[pt.group] = true end
			end
		end
	end
	return out
end

-- The lines tab's yellow row: the placed stops in no group that no line of
-- the player stops at (plan.unsorted). A stop of a line made by hand is the
-- player's network, not one to act on (yellow is only for that).
function model.unsorted(m)
	return planMod.unsorted(m.state, model.servedStops(m))
end

-- What the window read at open about each of the town's stops (snap.stops):
-- { [station group] = { lines = names of the lines stopping there, cargo =
-- only cargo stops there } }.
local function stopInfo(snap)
	local out = {}
	for _, s in ipairs(snap and snap.stops or {}) do
		if s.entity ~= nil then
			out[s.entity] = { lines = type(s.lines) == "table" and s.lines or {}, cargo = s.cargo == true }
		end
	end
	return out
end

-- The station groups only cargo stops at, as read at open: { [group] = true }.
function model.cargoStops(m)
	local out = {}
	for e, info in pairs(m and m.stopInfo or {}) do
		if info.cargo then out[e] = true end
	end
	return out
end

-- The names of the lines that stop at a stop of the plan, as read at open
-- ({} for a stop not in the game yet, or one with no lines).
function model.stopLines(m, s)
	local info = s and s.entity ~= nil and m and m.stopInfo and m.stopInfo[s.entity]
	return info and info.lines or {}
end

-- How many lines stop at each of the plan's stops in the game, read from
-- the game now (read.linesAt: also the lines from out of the town, whatever
-- group the stop is in): { [station group] = n, false when not read }. Read
-- at open, at each live read of the stops tab and, for the stop pressed, at
-- a click or a menu: a line may be made in the Line Manager meanwhile.
-- entity: only that one. Main thread. Returns whether any changed.
function model.readStopLines(m, entity)
	local had = m.linesNow or {}
	local now, changed = {}, false
	local function readOne(e)
		local ok, n = pcall(function() return read.linesAt(e) end)
		now[e] = ok and type(n) == "number" and n or false
		if now[e] ~= had[e] then changed = true end
	end
	if entity ~= nil then
		for k, v in pairs(had) do now[k] = v end
		readOne(entity)
	else
		for _, s in ipairs(m.state and m.state.stops or {}) do
			local e = s.entity or (s.from and s.from.entity)
			if e ~= nil then readOne(e) end
		end
	end
	m.linesNow = now
	return changed
end

-- "line" and how many when lines stop at a stop in the game, "unread" when
-- that is not known; nil when none does (as last read).
local function lineWhy(m, s)
	if s.entity == nil then return nil end
	local n = m.linesNow and m.linesNow[s.entity]
	if type(n) ~= "number" then return "unread" end
	if n > 0 then return "line", n end
	return nil
end

-- Why a stop cannot be taken up with the mouse (plan.relocateRefused's, or
-- lineWhy's), nil when it can.
function model.holdRefused(m, id)
	local why = planMod.relocateRefused(m.state, id)
	if why then return why end
	return lineWhy(m, planMod.stop(m.state, id))
end

-- Why a stop has no delete (plan.eraseRefused's, or lineWhy's), nil when it
-- can go; and how many lines stop there.
function model.eraseRefused(m, id)
	local why = planMod.eraseRefused(m.state, id)
	if why then return why end
	return lineWhy(m, planMod.stop(m.state, id))
end

-- How far from a train station a stop of the town may be to stand for it
-- as the hub (m).
model.HUB_STOP_REACH = 200

local function num(v) return type(v) == "number" and v or 0 end
local function placedAt(p) return type(p) == "table" and type(p.x) == "number" and type(p.y) == "number" end

-- The stop that stands for a train station c (a snap.hubs entry) as the
-- hub (the list's 1): the stop in the game nearest to it within
-- HUB_STOP_REACH, else the nearest one to place there that the player put
-- there by hand (an option's goes with the option, so it is none). A stop
-- the player took out of the plan is none to stand for it (plan.setHub
-- refuses one), nor one only cargo stops at (read at open,
-- model.cargoStops, so a new plan, whose cargo stops are excluded only
-- after the hub is chosen, leaves them out too), nor one to delete or on
-- the move. Returns the hub, nil when none stands for it (the list's 2:
-- model.frontStop), and { rule = 1 | 2, station, stationDist (m to the
-- stop, rule 1), stop, nearestStop (m to the nearest stop in the game, rule
-- 2, nil when none) }.
function model.hubNearStation(m, c)
	if not placedAt(c) then return nil, { rule = 2, station = type(c) == "table" and c.id or nil } end
	local cargo = model.cargoStops(m)
	local best, bestD = {}, { [true] = math.huge, [false] = math.huge }
	for _, s in ipairs(m and m.state and m.state.stops or {}) do
		-- (nor a tram-only one: no hub, spec 11.75)
		if (s.phys or s.hand) and not s.excluded and not s.erase and not s.from and not s.tramOnly and placedAt(s)
			and not (s.entity ~= nil and cargo[s.entity]) then
			local there = s.phys == true
			local d = math.sqrt((s.x - c.x) ^ 2 + (s.y - c.y) ^ 2)
			if d < bestD[there] then best[there], bestD[there] = s, d end
		end
	end
	for _, there in ipairs({ true, false }) do
		local s, d = best[there], bestD[there]
		if s and d <= model.HUB_STOP_REACH then
			-- a terminal (a stop of the plan since the list's A) is the hub as
			-- the station it is, as its menu makes it (model.stopToHub)
			local hub = s.terminal and s.entity ~= nil and { kind = "cand", id = s.entity } or { kind = "stop", id = s.id }
			return hub, { rule = 1, station = c.id, stationDist = math.floor(d + 0.5), stop = s.id }
		end
	end
	return nil, { rule = 2, station = c.id, nearestStop = best[true] and math.floor(bestD[true] + 0.5) or nil }
end

-- The hub a new plan starts with (and one whose hub left the game, and a
-- saved plan's train station hub: sync), by this order (fcf199e made the train station itself the hub, a misreading
-- of the order wanted: nearest the town's middle, passenger stations only,
-- else any stop):
--   0. the town's passenger bus or tram terminal with the most platforms;
--      a tie goes to more passenger lines, then to the first found (the
--      order of snap.hubs);
--   1. else the town's passenger train station (with the most platforms;
--      a tie goes to the one nearer the centre, then to the lower id) stands for the hub through the nearest
--      stop within 200 m of it that is not only cargo's;
--   2. none there: a stop to place on the street beside the station, added
--      to the plan for it (model.frontStop; model.chooseHub adds it);
--   3. no passenger train station either, or no street for that stop: the
--      stop nearest the centre.
-- The train station itself is never the hub: no bus stops there, so the
-- lines had no platform to start from (spec 11.84).
-- A train station on no road (c.apart, read.streetLinks) is not one of 1
-- and 2: no passenger could walk from a stop to it (spec 11.81). Its id is
-- in pick.apart.
-- "The town's" is what the game lists as the town's (c.town, read.stations),
-- not a distance from its centre (the town's area is the town itself, the
-- distance from its middle does not matter). A terminal is a station
-- building, never a street stop (those are snap.stops, not snap.hubs).
-- Returns the hub and what decided it (m.hubPick, the e2e state's hubPick): {
-- rule, terminals, stations = the candidates compared {id, name, platforms,
-- lines}, apart = the ids left out, for 1 and 2 hubNearStation's station and distances, noStreet =
-- true when 2 found no street }, and for 2 the stop to add (no hub then). nil
-- without a town shape or with nothing to choose. avoid: frontStop's.
-- Changes nothing.
function model.defaultHub(m, avoid)
	local shape = m and m.snap and m.snap.shape
	if type(shape) ~= "table" or type(shape.x) ~= "number" or type(shape.y) ~= "number" then return nil end
	local pick = { terminals = {}, stations = {}, apart = {} }
	local function entry(c)
		return { id = c.id, name = c.name, platforms = num(c.platforms), lines = num(c.lines) }
	end
	local terminal, station = nil, nil
	for _, c in ipairs(m.snap.hubs or {}) do
		if c.town and not c.cargo and placedAt(c) then
			if c.kind == "bus" then
				pick.terminals[#pick.terminals + 1] = entry(c)
				local pc, pb = num(c.platforms), terminal and num(terminal.platforms)
				if not terminal or pc > pb or (pc == pb and num(c.lines) > num(terminal.lines)) then terminal = c end
			elseif c.kind == "rail" and c.apart then
				pick.apart[#pick.apart + 1] = c.id
			elseif c.kind == "rail" then
				pick.stations[#pick.stations + 1] = entry(c)
				-- a platform tie: the one nearer the centre, then the lower
				-- id (how the train station was chosen before)
				local better = not station
				if station then
					local pc, ps = num(c.platforms), num(station.platforms)
					if pc ~= ps then
						better = pc > ps
					else
						local dc = (c.x - shape.x) ^ 2 + (c.y - shape.y) ^ 2
						local ds = (station.x - shape.x) ^ 2 + (station.y - shape.y) ^ 2
						better = dc < ds or (dc == ds and c.id < station.id)
					end
				end
				if better then station = c end
			end
		end
	end
	if terminal then
		pick.rule, pick.hub = 0, terminal.id
		return { kind = "cand", id = terminal.id }, pick
	end
	if station then
		local hub, near = model.hubNearStation(m, station)
		for k, v in pairs(near) do pick[k] = v end
		if hub then return hub, pick end
		local front = model.frontStop(m, station, avoid)
		if front then return nil, pick, front end
		pick.rule, pick.noStreet = nil, true
	end
	local best, bestD = nil, math.huge
	for _, s in ipairs(m.state and m.state.stops or {}) do
		-- a street stop, as before the list's A made terminals stops: a
		-- terminal left here is cargo's or outside the town (rule 0 takes
		-- the others). Nor a tram-only stop: no hub (spec 11.75)
		-- Nor one to delete or to move elsewhere
		if not s.terminal and not s.tramOnly and not s.erase and not s.from then
			local dd = (s.x - shape.x) ^ 2 + (s.y - shape.y) ^ 2
			if dd < bestD then best, bestD = s, dd end
		end
	end
	if not best then return nil, pick end
	pick.rule = 3
	return { kind = "stop", id = best.id }, pick
end

-- Chooses the hub of a plan that has none (model.defaultHub) and keeps how
-- (m.hubPick, from: what asked). The one way in for every place that does,
-- as the list's 2 adds a stop to the plan: one as the player's own by hand
-- (it stays when the options change, plan.changeOption), so inside an edit
-- it is a part of that edit's Undo step. again: the options' stops are
-- placed again round it (model.settleOptions); the open does that itself,
-- later. Returns whether a stop was added.
function model.chooseHub(m, from, again)
	local st = m.state
	-- (instead of one deleted in the game: not where one was, and those
	-- places stay remembered, the new stop is on another street)
	local avoid = from == "gone" and m.goneAt or nil
	local hub, pick, front = model.defaultHub(m, avoid)
	local added = false
	if front then
		local _, id = planMod.addStop(st, front, function() return front.name end, model.hasLines(m), avoid and function(p)
			for _, a in ipairs(avoid) do if a.px == p.x and a.py == p.y then return true end end
			return false
		end)
		hub, pick.stop, added = { kind = "stop", id = id }, id, true
	end
	st.hub, m.hubPick = hub, pick
	if pick then pick.from = from end
	-- (it came in as one of the group's, and is none of them as the hub: the
	-- group's kind may follow how many it has)
	if added then planMod.tidyOrders(st) end
	if added and again then model.settleOptions(m) end
	return added
end

-- The hub of a plan saved while a train station could be one (before spec
-- 11.84): taken off the plan with the marks of that time (busStop: the stop
-- its lines used, street, hubStops: other stations' stops kept), which are
-- not written any more. The stops themselves come into the plan with the
-- town's. A station no more read (gone from the game) was a train station
-- when it has one of the marks. Returns { station, busStop } for such a hub,
-- nil for any other.
function inner.takeRailHub(m)
	local st = m.state
	local h = st.hub
	st.hubStops = nil
	if not h then return nil end
	local busStop, street = h.busStop, h.street
	h.busStop, h.street = nil, nil
	if h.kind ~= "cand" then return nil end
	local c = nil
	for _, x in ipairs(m.snap.hubs or {}) do
		if x.id == h.id then c = x end
	end
	if c and c.kind == "rail" or not c and (busStop ~= nil or street) then
		st.hub = nil
		return { station = h.id, busStop = busStop }
	end
	-- a terminal gone from the game: no hub (its lines have no first stop)
	if not c and not read.stands(h.id) then st.hub = nil end
	return nil
end

-- The hub instead of a train station (takeRailHub's was): the terminal or
-- the stop its lines used, so the lines and the groups stay as they are;
-- else the list's choice (no such stop, one that is gone, or one only trams
-- stop at).
function inner.replaceRailHub(m, was)
	local st = m.state
	if was.busStop ~= nil then
		for _, c in ipairs(m.snap.hubs or {}) do
			if c.id == was.busStop and c.kind == "bus" and c.busReady then st.hub = { kind = "cand", id = c.id } end
		end
		for _, s in ipairs(st.hub and {} or st.stops) do
			if s.phys and s.entity == was.busStop and not s.tramOnly and not s.erase then
				st.hub = { kind = "stop", id = s.id }
				-- (the hub is in the plan)
				if s.excluded then s.excluded, s.cargoOut, s.kept = false, nil, true end
				break
			end
		end
	end
	if st.hub then
		m.hubPick = { rule = "busStop", from = "rail", station = was.station,
			hub = st.hub.kind == "cand" and st.hub.id or nil, stop = planMod.hubStopId(st) }
	else
		model.chooseHub(m, "rail")
	end
	pcall(trace.add, "hub.fromRail", { town = m.town, station = was.station, busStop = was.busStop,
		kind = st.hub and st.hub.kind, hub = st.hub and st.hub.id, rule = m.hubPick and m.hubPick.rule }, { level = "info" })
end

-- The saved plan meets today's town: a stop of the game takes its place and
-- name as the game has them now, stops placed by hand since then come in
-- unsorted, and a stop that was removed from the game leaves the plan (and
-- its group). Before (BHP-19) a removed town stop stayed in the plan as
-- excluded and a removed stop of this mod as planned, both on the map, and
-- no stop's place or name was read again, so a town played for a while
-- showed stops deleted long ago and old names. Whether a stop is still
-- there is read from the stops the window read now (the snapshot), then
-- from its components, not from entityExists alone: a removed entity's id
-- may be handed out again [計測: a played game gave lines of a group
-- entityExists true and then asserted in getDetailedLineProblems on a
-- missing component of them; that the ids were reused is 推測].
local function sync(m)
	local st = m.state
	-- a placed stop saved twice (BHP-36) is one stop again before anything
	-- below counts it: not "gone", and model.open saves the plan once
	m.merged = planMod.mergeTwins(st)
	local rail = inner.takeRailHub(m)
	local now, hubs = {}, {}
	for _, e in ipairs(existingStops(m)) do now[e.entity] = e end
	-- Whether the station group a mark (to delete, to move) is about is
	-- elsewhere by now: the stop moved since, or another one has the number
	-- of the one marked. Not known where it is: no (the button reads it
	-- again and sends nothing then).
	local function otherNow(s)
		local at = planMod.markPlace(s)
		if not at or at.x == nil or at.y == nil then return false end
		local e, x, y = now[at.entity], nil, nil
		if e then x, y = e.cx or e.x, e.cy or e.y
		elseif read.comp(at.entity, "STATION_GROUP") then x, y = read.groupCentre(at.entity) end
		return x ~= nil and y ~= nil and not planMod.isMarked(at, x, y)
	end
	for _, c in ipairs(m.snap.hubs or {}) do hubs[c.id] = true end
	-- such a mark goes, the stop stays (its place is read below as any's);
	-- the stops tab says how many (m.marksOff, until the next edit)
	local off = 0
	for _, s in ipairs(st.stops) do
		if otherNow(s) and planMod.dropMark(st, s.id, model.hasLines(m)) then off = off + 1 end
	end
	m.marksOff = off > 0 and { n = off } or nil
	local byEntity, keep = {}, {}
	for _, s in ipairs(st.stops) do
		local gone = false
		if s.phys and s.entity and tostring(s.id):find("^g%d+$") and s.id ~= "g" .. s.entity
			and not planMod.stop(st, "g" .. s.entity) then
			-- moved to another street, it is another station group: its old
			-- one's number may be handed out again
			local id = "g" .. s.entity
			if planMod.hubStopId(st) == s.id and st.hub.kind == "stop" then st.hub.id = id end
			s.id = id
		end
		if s.from and not s.phys then
			-- moved, not done yet: where it goes stays, what it is in the
			-- game is read again
			local e = now[s.from.entity]
			if e then
				s.name = e.name or s.name
				-- (cx, cy: where it was when it was marked, plan.markPlace)
				local cx, cy = s.from.cx or s.from.x, s.from.cy or s.from.y
				for _, k in ipairs({ "x", "y", "areas", "boxes", "cap", "visit" }) do s.from[k] = e[k] end
				s.from.cx, s.from.cy = cx, cy
			elseif not read.stands(s.from.entity) then
				gone = true
			else
				local shape = read.placedStop and read.placedStop(s.from.entity) or {}
				s.from.areas, s.from.boxes = shape.areas, shape.boxes
			end
		elseif s.phys and s.entity then
			local e = now[s.entity]
			if e then
				s.x, s.y, s.name = e.x, e.y, e.name or s.name
				s.terminal, s.mx, s.my, s.cx, s.cy, s.areas = e.terminal, e.mx, e.my, e.cx, e.cy, e.areas
				s.boxes, s.tramOnly = e.boxes, e.tramOnly
			elseif hubs[s.entity] or not read.comp(s.entity, "STATION_GROUP")
				or not (read.takesBuses(s.entity) or read.tramOnly(s.entity)) then
				gone = true
			else
				-- a station group the town's list did not have (a stop past
				-- its range): kept, where the game has it now
				s.tramOnly = read.tramOnly(s.entity) or nil
				local x, y = read.groupPosition(s.entity)
				if x then s.x, s.y = x, y end
				local areas = read.groupAreas and read.groupAreas(s.entity) or {}
				local cx, cy = geometry.centroid(areas)
				s.cx, s.cy = cx or s.x, cy or s.y
				s.areas = #areas > 0 and areas or nil
				s.boxes = read.stopBoxes and read.stopBoxes(s.entity) or nil
				local name = read.name(s.entity)
				if name ~= "?" then s.name = name end
			end
		elseif s.existing and not s.phys then
			-- a town's stop the sync before this one found removed and kept
			-- as excluded (a plan saved before BHP-19): it is not in the game
			gone = true
		end
		if gone then
			m.gone = (m.gone or 0) + 1
			if st.hub and st.hub.kind == "stop" and st.hub.id == s.id then st.hub = nil end
		else
			keep[#keep + 1] = s
			if s.entity then byEntity[s.entity] = s end
			if s.from then byEntity[s.from.entity] = s end
		end
	end
	st.stops = keep
	-- a stop placed by hand since joins as a stop new to the plan: the first
	-- group while the town has no lines, else none (plan.newStopGroup)
	local group = planMod.newStopGroup(st, model.hasLines(m))
	for _, e in ipairs(existingStops(m)) do
		if not byEntity[e.entity] and not planMod.stop(st, e.id) then
			st.stops[#st.stops + 1] = { id = e.id, x = e.x, y = e.y, name = e.name, group = group,
				excluded = false, phys = true, existing = true, entity = e.entity, cap = e.cap, visit = e.visit,
				terminal = e.terminal, mx = e.mx, my = e.my, cx = e.cx, cy = e.cy, areas = e.areas, boxes = e.boxes,
				tramOnly = e.tramOnly }
			planMod.settleTramOnly(st, st.stops[#st.stops])
		end
	end
	for _, s in ipairs(st.stops) do
		s.cap, s.visit = stopCounts(m, s)
		-- the saved hub is a stop only trams stop at by now: no hub (spec
		-- 11.75), chosen again below
		if s.tramOnly and planMod.hubStopId(st) == s.id then st.hub = nil end
	end
	-- the groups are not in the save: model.readGroups reads them from the
	-- game's lines after this
	if not st.hub then
		if rail then inner.replaceRailHub(m, rail) else model.chooseHub(m, "gone") end
	end
end

-- The window's hub for a group's lines: the plan's hub (model.hub), or
-- the group's own first stop when its game line starts at another one
-- (g.start, model.readGroups: the first stop is
-- shown as the game has it). Same form as model.hub.
function model.groupHub(m, g)
	local st = type(g) == "table" and g.start
	if type(st) ~= "table" then return model.hub(m) end
	local s = st.stop ~= nil and planMod.stop(m.state, st.stop)
	if s then return { x = s.x, y = s.y, cx = s.cx, cy = s.cy, name = s.name, group = s.entity, busReady = true,
		stopId = s.id, terminal = s.terminal == true or nil, tramOnly = s.tramOnly } end
	for _, c in ipairs(m.snap.hubs or {}) do
		if c.id == st.group then
			return { x = c.x, y = c.y, mx = c.mx, my = c.my, name = c.name, group = c.id, busReady = c.busReady,
				candId = c.id, tramReady = c.tramReady }
		end
	end
	local x, y = read.groupPosition(st.group)
	return { x = x or m.snap.shape.x, y = y or m.snap.shape.y, name = read.name(st.group), group = st.group,
		busReady = true }
end

-- Where a group's lines start, in model.groupHub's form: its hub, or the
-- first stop of its order for a group that does not stop at the hub
-- (noHub; route.lineStops). groupHub stays the plan's hub for such a group:
-- its automatic order is worked out round the hub, as before.
function model.lineStart(m, g)
	if type(g) == "table" and g.noHub then
		local first = model.orders(m, g)[1]
		local s = first and first[1]
		if s then return { x = s.x, y = s.y, cx = s.cx, cy = s.cy, name = s.name, group = s.entity, busReady = true,
			stopId = s.id, tramOnly = s.tramOnly } end
	end
	return model.groupHub(m, g)
end

-- A locate button's press (spec 11.29 3: a stop row's, the hub row's and
-- an excluded stop's "地図の中央にこの停留所を出す"): the planner's map goes
-- there, and the game's 3D camera too, its height and angles kept
-- (read.moveCamera). x, y: the point the map is centred on (a stop's x,
-- y: on its street, not its range's middle). A camera call that fails
-- leaves the map moved and says nothing to the player; m.locate keeps
-- what was done for the e2e's state.locate { stop, at, camera }. Only on
-- a press: a row's hover and a mark's click move no camera.
function model.locate(m, stop, x, y)
	if type(x) ~= "number" or type(y) ~= "number" then return false end
	m.view = geometry.centerOn(m.view, x, y)
	local cam = read.moveCamera and read.moveCamera(x, y) or { error = "no camera read" }
	m.locate = { stop = stop, at = { x = x, y = y }, camera = cam }
	return true
end

-- The colour of a group's route on the map: its game line's own, else
-- its palette colour.
function model.groupRGB(g)
	if type(g) == "table" and type(g.gameColor) == "table" then return g.gameColor end
	return model.PALETTE[g and g.color] or model.PALETTE[0]
end

-- the grey of a placed stop in no group, on both tabs (bhp.css.lua's
-- bhp-stop-loose and bhp-stop-nogroup, the round marks): the kit's
-- NeutralMedium #808080 (spec 3.3: a
-- new colour for a placed stop without a line, that is, one in no group). The
-- lines tab's #99a1ad of before was near the stops tab's colour 0 of the
-- stops in a group, so the two were not told apart. (present.LOOSE_RGB: the
-- legend's swatch is the same)
model.LOOSE_RGB = present.LOOSE_RGB
-- the map's ground (bhp.css.lua's bhp-map): the edge of a stop's piece on
-- a route line
model.MAP_GROUND = { 0.18, 0.29, 0.17 }

-- The street of a stop still to place (its rectangles' direction): the
-- one its candidate was the middle of (s.edge, coverage's candidates),
-- else the nearest one read; nil when none is within STOP_STREET_NEAR
-- metres (a stop put off the streets keeps its round mark). s.edge is not
-- saved: after the window is opened again the nearest street stands for
-- it, and a candidate is on its street's middle, so it finds the same.
model.STOP_STREET_NEAR = 5
local function findStreet(m, s)
	if not (type(s.x) == "number" and type(s.y) == "number") then return nil end
	-- (a stop placed by hand is on the street's curve: hand.distTo)
	local function dist(e)
		if s.hand then return hand.distTo(e, s.x, s.y) end
		return geometry.pointSegDist(s.x, s.y, e.x0, e.y0, e.x1, e.y1)
	end
	local e = s.edge ~= nil and m.streetById and m.streetById[s.edge]
	if e and dist(e) <= model.STOP_STREET_NEAR then return e end
	local best, bestD = nil, model.STOP_STREET_NEAR
	for _, st in ipairs(m.snap and m.snap.streets or {}) do
		local d = dist(st)
		if d <= bestD then best, bestD = st, d end
	end
	return best
end
-- kept per stop and place while the streets are the same: the map's marks
-- ask it on every draw, a drag's too, and the search runs over every street
local function streetOf(m, s)
	local c = m.stopStreets
	local streets = m.snap and m.snap.streets
	if not c or c.streets ~= streets or c.rev ~= m.streetsRev then
		-- weak keys: an Undo makes new stop tables, the old ones go
		c = { streets = streets, rev = m.streetsRev, of = setmetatable({}, { __mode = "k" }) }
		m.stopStreets = c
	end
	local k = c.of[s]
	if not k or k.x ~= s.x or k.y ~= s.y or k.edge ~= s.edge then
		k = { x = s.x, y = s.y, edge = s.edge, street = findStreet(m, s) or false }
		c.of[s] = k
	end
	return k.street or nil
end

-- How far from a train station the middle of the street may be that takes
-- the stop to place for it (m)
model.HUB_STOP_SEARCH = 200

-- The stop to place that stands for a train station c as the hub (the hub
-- list's 2): at the middle of the nearest street that can take one, as a
-- stop put there by hand (plan.addStop's at, and its name). A street with
-- another stop to place is left alone: a street takes one. So is one a stop
-- was deleted from in the game (avoid: m.goneAt): the player wants none
-- there. Also a street read round a station past the town (hubArea): only
-- the options keep to the town's. nil when there is none.
function model.frontStop(m, c, avoid)
	if not placedAt(c) then return nil end
	local taken = {}
	for _, s in ipairs(m.state and m.state.stops or {}) do
		local e = planMod.comes(s) and streetOf(m, s)
		if e and e.id ~= nil then taken[e.id] = true end
	end
	for _, a in ipairs(avoid or {}) do
		local e = a.x and findStreet(m, { x = a.x, y = a.y, hand = true })
		if e and e.id ~= nil then taken[e.id] = true end
	end
	local best, bestD = nil, model.HUB_STOP_SEARCH
	for _, e in ipairs(m.snap and m.snap.streets or {}) do
		if e.free and not e.con and e.road ~= false and e.id ~= nil and not taken[e.id]
			and hand.lengthOf(e) >= hand.MIN_STREET then
			local x, y = hand.pointAt(e, 0.5)
			local d = math.sqrt((x - c.x) ^ 2 + (y - c.y) ^ 2)
			if d <= bestD and (best == nil or d < bestD) then
				best, bestD = { x = x, y = y, edge = e.id, param = 0.5, name = c.name }, d
			end
		end
	end
	if best then best.cap, best.visit = model.stopCounts(m, best) end
	return best
end

-- The street a stop in the game is on: its platforms' (the id read at
-- open; a street laid again since has another), else the one its middle is
-- on.
local function gameStreet(m, s)
	for _, b in ipairs(type(s.boxes) == "table" and s.boxes or {}) do
		local e = b.edge ~= nil and m.streetById and m.streetById[b.edge]
		if e then return e end
	end
	return findStreet(m, { x = s.cx or s.x, y = s.cy or s.y })
end

-- The streets whose stops all go, so another may come there: { [edge id] =
-- the stops that go, { entity, x, y } each (plan.markPlace's) } (deleted, moved away, or the one held). Not
-- one with another stop that stays.
local function vacantStreets(m)
	local out, any = {}, false
	local held = model.handHeld(m)
	local going, inPlan = {}, {}
	local function goes(s, entity)
		going[entity] = true
		local e = gameStreet(m, s)
		if not e or e.id == nil then return end
		out[e.id] = out[e.id] or {}
		table.insert(out[e.id], { entity = entity, x = s.cx or s.x, y = s.cy or s.y })
		any = true
	end
	for _, s in ipairs(m.state.stops) do
		if s.from then goes(s.from, s.from.entity)
		elseif s.phys and s.entity ~= nil and (s.erase or s.id == held) then goes(s, s.entity) end
	end
	if not any then return out end
	local function stays(s)
		local e = gameStreet(m, s)
		if e and e.id ~= nil then out[e.id] = nil end
	end
	for _, s in ipairs(m.state.stops) do
		if s.entity ~= nil then inPlan[s.entity] = true end
		if s.phys and s.entity ~= nil and not going[s.entity] then stays(s) end
	end
	for _, s in ipairs(m.snap.stops or {}) do
		if s.entity ~= nil and not going[s.entity] and not inPlan[s.entity] then stays(s) end
	end
	return out
end

-- streetOf for the plan's questions (plan.restoreRefused, unmarkRefused): a
-- stop in the game is on its platforms' street, and one whose stop goes has
-- nothing on it.
local function planStreets(m)
	local vacant = vacantStreets(m)
	return function(s)
		local e = s.phys and gameStreet(m, s) or streetOf(m, s)
		if e and vacant[e.id] then return { id = e.id } end
		return e
	end
end

-- Street e as the rectangles of a stop at share param of it are drawn
-- along: a short straight piece the curve's way there, not the line
-- between the street's ends. { x0, y0, x1, y1 }, or e as it is.
function model.pieceAt(e, param)
	if type(e) ~= "table" or type(param) ~= "number" then return e end
	local x, y = hand.pointAt(e, param)
	local dx, dy = hand.wayAt(e, param)
	if not (x and dx) or (dx == 0 and dy == 0) then return e end
	return { x0 = x - dx, y0 = y - dy, x1 = x + dx, y1 = y + dy }
end

-- Whether group g's stops are drawn darker on the map (spec 11.10: "操作中
-- でないグループの作成済みの実線と、その駒"): a group not the current one
-- that is built as it stands. One not built or changed is drawn as thin
-- see-through lines that keep their colour, so its stops keep it too.
function model.dimmed(m, g)
	return type(g) == "table" and g.id ~= m.state.current and planMod.status(m.state, g) == "built"
end

-- The group whose colour stop s is drawn in on the lines tab, and why
-- (the e2e's colourFrom of series' stopRect and marker rows):
--   "current": s is in the current group, also as one of its other groups
--     (alsoIn): it is drawn as the current group's stop, its colour and
--     size (only the chosen line's stops matter, not
--     whether other lines stop there; before, a stop
--     shared with group 1 was drawn in group 1's colour whichever group was
--     chosen)
--   "owner": a stop of other groups only, in its first group's colour
--     (s.group) as before; the first of its groups in the list's order
--     when s.group is no group of the plan
--   "loose": a stop in no group (nil group), LOOSE_RGB
function model.stopGroup(m, s)
	local cur = m.state.current
	if cur ~= nil and planMod.inGroup(s, cur) then
		local g = planMod.group(m.state, cur)
		if g then return g, "current" end
	end
	local g = s.group ~= nil and planMod.group(m.state, s.group) or nil
	if not g then
		local first = planMod.groupsOf(m.state, s)[1]
		g = first ~= nil and planMod.group(m.state, first) or nil
	end
	if g then return g, "owner" end
	return nil, "loose"
end

-- The rectangles stop s is drawn as on the map at scale (metres per map
-- pixel; spec 11.7): one per platform of a street stop in the game
-- (s.boxes, read.stopBoxes), two for one still to place (the stops tab:
-- "停留所を置く" places a platform each side), each { stop, station (nil
-- for one to place), x, y (its middle), x0, y0, x1, y1 (its ends), lengthPx,
-- widthPx, rgb, planned, border (the rgb of its edge, a piece on the route
-- line), group, colourFrom (why rgb: the lines tab's model.stopGroup;
-- the stops tab's "planned" orange, "neutral" colour 0 of a stop in a
-- group, "loose" grey of one in no group, "delete" red, "moveFrom" the old
-- place of one moved or held), outline (true: a frame with nothing in it,
-- the old place's) }. {} for what keeps its own mark: the hub's stop (H), a
-- terminal, an excluded stop (×), a stop the tab does not show (the lines
-- tab: placed stops only), a placed stop whose platforms were not read and
-- a stop to place with no street (both keep the round mark).
function model.stopRectsOf(m, s, scale, numbers)
	local R = geometry.STOP_RECT
	local onStops = m.tab == "stops"
	-- (one to delete or moved is drawn also when excluded: it is what the
	-- button does)
	if s.excluded and not (onStops and (s.erase or s.from)) then return {} end
	if s.terminal or s.id == planMod.hubStopId(m.state) then return {} end
	if not onStops and not s.phys then return {} end
	-- a stop of the current group is its number badge instead (spec 3.3,
	-- 11.45), but for its lines' own first stop (g.start, no row of the
	-- list): the current group's pieces below are that one's. numbers:
	-- model.stopNumbers(m), worked out once by a caller of many stops
	if not onStops and (numbers or model.stopNumbers(m))[s.id] then return {} end
	local out = {}
	local function add(r, len, width, rgb, extra)
		if not r then return end
		r.stop, r.lengthPx, r.widthPx, r.rgb = s.id, len, width, rgb
		for k, x in pairs(extra or {}) do r[k] = x end
		out[#out + 1] = r
	end
	if onStops then
		-- a placed stop in no group grey, one in a group colour 0 (spec
		-- 3.3, 2026-12-12: the plan as it is now, s.group and alsoIn)
		local loose = not planMod.inAnyGroup(m.state, s)
		local rgb = loose and model.LOOSE_RGB or model.PALETTE[planMod.NEUTRAL]
		local from = loose and "loose" or "neutral"
		-- (held: its old place as one moved has it, from the moment it is
		-- taken up)
		local held = model.handHeld(m) == s.id
		local function platforms(boxes, colour, why, outline)
			local sides = geometry.platformSides(boxes)
			for i, b in ipairs(type(boxes) == "table" and boxes or {}) do
				add(geometry.platformRect(b, scale, R.length, nil, R.minOffset, sides[i]), R.length,
					outline and R.frameWidth or R.width, colour,
					{ station = b.station, colourFrom = why, outline = outline })
			end
		end
		if s.phys and held then
			platforms(s.boxes, present.MOVE_FROM_RGB, "moveFrom", true)
		elseif s.phys then
			platforms(s.boxes, s.erase and present.DELETE_RED or rgb, s.erase and "delete" or from)
		else
			-- one moved: a white frame where the game has it
			if s.from then platforms(s.from.boxes, present.MOVE_FROM_RGB, "moveFrom", true) end
			-- (that is the old place of one moved and held again: none where
			-- the plan had it)
			if held and s.from then return out end
			-- orange, as the track still to lay (spec 11.8: the blink of
			-- before was not told from the stops in the game, BHP-38)
			local e = streetOf(m, s)
			if s.hand then e = model.pieceAt(e, s.param) end
			for _, r in ipairs(geometry.plannedRects(s.x, s.y, e, scale, R.length, R.minOffset)) do
				if held then
					add(r, R.length, R.frameWidth, present.MOVE_FROM_RGB, { planned = true, colourFrom = "moveFrom", outline = true })
				else
					add(r, R.length, R.width, present.PLAN_ORANGE, { planned = true, colourFrom = "planned" })
				end
			end
		end
		return out
	end
	local g, from = model.stopGroup(m, s)
	local sides = geometry.platformSides(s.boxes)
	for i, b in ipairs(type(s.boxes) == "table" and s.boxes or {}) do
		if g then
			-- a piece on the group's route line: as far off the middle as
			-- the line, wider than it, the map's ground round it, so it is
			-- told from a line of the same colour. A stop of the current
			-- group is its piece, also one it shares (model.stopGroup)
			local current = from == "current"
			local len = current and R.currentLength or R.length
			local width = current and R.pieceWidth.current or R.pieceWidth.other
			-- a built group not the current one darker, as its solid line
			-- (spec 11.10, model.dimmed)
			local rgb = model.groupRGB(g)
			if model.dimmed(m, g) then rgb = present.dim(rgb, present.MAP_COLORS.DIM_OTHER) end
			add(geometry.platformRect(b, scale, len, geometry.ROUTE_OFFSET_PX, nil, sides[i]), len, width, rgb,
				{ station = b.station, border = model.MAP_GROUND, group = g.id, colourFrom = from })
		else
			add(geometry.platformRect(b, scale, R.length, nil, R.minOffset, sides[i]), R.length, R.width, model.LOOSE_RGB,
				{ station = b.station, colourFrom = from })
		end
	end
	return out
end

-- Every stop's rectangles on the map at scale (model.stopRectsOf), in the
-- stops' order.
function model.stopRects(m, scale, numbers)
	local out = {}
	numbers = numbers or model.stopNumbers(m)
	for _, s in ipairs(m.state.stops) do
		for _, r in ipairs(model.stopRectsOf(m, s, scale, numbers)) do out[#out + 1] = r end
	end
	return out
end

-- The number badges of the lines tab's map (spec 3.3, 11.24): stop id ->
-- { n, group } (present.stopNumbers), the current group's stops, whether
-- its stop list is open or not (spec 11.45: the chosen
-- group has them, an open list no longer matters; before, every group with
-- its list open had them). Another group's stops keep their rectangles,
-- its list open or not; a stop it shares with the current group has the
-- current one's number. {} on the stops tab.
function model.stopNumbers(m)
	if m.tab == "stops" then return {} end
	local g = planMod.group(m.state, m.state.current)
	if not g then return {} end
	-- the plan's hub stop keeps its hub marks (H, its tag; spec 11.24, not
	-- changed), also as a row of a group whose lines start elsewhere
	-- (g.start); an excluded stop a game line runs through (plan.counts:
	-- a row of its list, numbered there) has no badge: the lines tab shows
	-- no excluded stop (excluded stops are hidden on the lines tab).
	-- The others keep the list's numbers (an excluded row's number is not
	-- given to the next one)
	-- (the numbers the 3D view gives them, spec 11.29 1: the list's rows
	-- show the same)
	local out = present.stopNumbers({ group = g.id, ids = model.orderIds(m, g), nums = model.listNumbers(m, g) },
		planMod.hubStopId(m.state))
	for id in pairs(out) do
		local s = planMod.stop(m.state, id)
		if s and s.excluded then out[id] = nil end
	end
	return out
end

-- The groups as the game has them now (linegroups.read): each bus or tram
-- line of the player whose stops are all the town's is a group, a loop's
-- two lines the other way round one, with the game's order, vehicles,
-- first stop and colour. Nothing of the groups comes from the save: a group made in the
-- window and not built is gone once the window is closed (a plan may be lost
-- with the window). Each group starts "built" (its signature now), so
-- "changed" is only what the window changes after this; origin keeps what the
-- game had (plan.originDiff, the e2e). A stop of two lines is in both groups
-- (alsoIn). A town without such lines gets the first group of a fresh plan:
-- every stop in it while the town has no lines at all (plan.newStopGroup),
-- none when it has. The lines that are no group are kept in
-- m.readSkipped (line -> why) and drawn grey as the other lines. Main thread
-- (read.name, groupPosition).
-- The plan's stops a game line may run through, by station group: every
-- stop of the plan in the game, the excluded ones too, not those excluded
-- as cargo's only (cargoOut is no exclusion by hand). model.readGroups and
-- the turn of a loop (model.rotationJobs) read the lines with it.
function inner.stopsByEntity(st)
	local byEntity = {}
	for _, s in ipairs(st.stops) do
		if s.phys and s.entity ~= nil and not (s.excluded and s.cargoOut) then byEntity[s.entity] = s end
	end
	return byEntity
end

-- A stop of the plan into group gid as the game's line runs through it
-- (model.readGroups): its group, or another one of its groups (alsoIn); a
-- stop the player excluded is one the line runs through (lineIn).
function inner.joinGroup(s, gid)
	if s.excluded then s.lineIn = true end
	if s.group == nil then
		s.group = gid
	elseif s.group ~= gid then
		s.alsoIn = s.alsoIn or {}
		s.alsoIn[gid] = true
	end
end

-- The trace's line for each kind plan.autoKind set by itself (spec 11.64 5):
-- the group, the kinds before and after, its stops, the stops a loop needs
-- and what brought it (op: the edit's name, "open", "reopen", "replan").
function inner.traceAutoKinds(list, op)
	for _, c in ipairs(type(list) == "table" and list or {}) do
		pcall(trace.add, "plan.autoKind", { group = c.group, from = c.from, to = c.to, stops = c.stops,
			need = c.need, op = op }, { level = "info" })
	end
end

function model.readGroups(m)
	local st = m.state
	for _, s in ipairs(st.stops) do
		s.group, s.alsoIn, s.lineIn = nil, nil, nil
	end
	st.groups, st.nextGroup = {}, 0
	local hub = model.hub(m)
	-- the stops a line may run through: every stop of the plan in the game,
	-- the terminals among them, the excluded ones too (a stop excluded by hand is in the group's order, the
	-- exclusion counts for the coverage plan only)
	local byEntity = inner.stopsByEntity(st)
	local terminals = {}
	for _, c in ipairs(m.snap.hubs or {}) do terminals[c.id] = c end
	-- the order the groups were made in, as the save keeps it per line
	-- (orderstore.lua); not read: the order of their line ids
	local ost = m.orderRead and m.orderStore or nil
	local res = linegroups.read({
		lines = m.snap.lines, town = m.snap.townGroups, hub = hub.group,
		orderOf = ost and function(line) return orderstore.lineNo(ost, line) end or nil,
		stopId = function(sg) return byEntity[sg] and byEntity[sg].id or nil end,
		emptyMode = function(_, info) return model.emptyMode(m, info) end,
		-- the plan's hub, a stop of the plan, or a station buses stop at
		canStart = function(sg)
			if sg == hub.group or byEntity[sg] then return true end
			return terminals[sg] ~= nil and terminals[sg].busReady == true
		end,
		pos = function(sg)
			local s = byEntity[sg]
			if s then return { x = s.x, y = s.y } end
			if sg == hub.group then return { x = hub.x, y = hub.y } end
			local c = terminals[sg]
			if c then return { x = c.x, y = c.y } end
			return nil
		end,
	})
	m.readSkipped = res.skipped
	if ost then
		-- the groups with no number yet (lines made in the Line Manager, or
		-- before the numbers were kept) take the next ones behind the rest,
		-- written at once so the next open finds the same order. Only the
		-- order's key: no plan written, no change counted, no Undo step. A
		-- write that fails gives none (orderstore.assignSaved); the e2e
		-- reads which it was (m.orderWrite, nil: nothing to write)
		local put, written = orderstore.assignSaved(ost, res.groups)
		if written ~= nil then m.orderWrite = { what = "open", ok = written, put = put } end
	end
	local join = inner.joinGroup
	for _, r in ipairs(res.groups) do
		local g = planMod.newGroupRecord(st, r.kind)
		g.name = T("BHP_GROUP_NAME", { n = g.id + 1 })
		-- the player's name, kept in the save on each of its lines: the
		-- first one found (its number above may be another at each open)
		g.customName = namestore.nameFor(m.nameStore, r.lines)
		-- a group read from the game is no new group: not the last choice
		-- but its first line's value kept in the save (routestore.lua),
		-- Vanilla with each level 中 when none (spec 3.9, 4.3);
		-- routeStored: the save had one
		-- routeMark: that value is of BHP's own tram way (its fifth field,
		-- 11.44)
		g.route, g.routeStored = routestore.valueFor(m.routeStore, r.lines)
		g.routeMark = g.route.track ~= nil or nil
		g.mode = r.mode == "tram" and "tram" or nil
		-- a tram group's 標準｜カスタム by the mark alone (spec 3.9, 11.51
		-- 補った点 7): カスタム when BHP's own way made its lines, else
		-- 標準 (made by hand, or 標準 since); the row's mode is not looked
		-- at (a row of 11.44 has the bus value's vanilla with five fields)
		if g.mode == "tram" then g.tramMode = g.routeMark and weights.BHP or weights.VANILLA end
		-- (a bus line's fifth field: its mark is kept, its level not)
		if not g.mode then g.route.track = nil end
		g.veh = r.veh
		g.lines = {}
		for k, l in ipairs(r.lines) do g.lines[k] = l end
		-- a line without the hub: the group does not stop there; its order holds every stop
		g.noHub = r.noHub == true or nil
		if not g.noHub and r.start ~= hub.group then
			local s = byEntity[r.start]
			g.start = { group = r.start, stop = s and s.id or nil }
			-- its first stop is the group's, not one left to sort
			if s then join(s, g.id) end
		end
		g.order = {}
		for i, id in ipairs(r.order) do
			g.order[i] = id
			join(planMod.stop(st, id), g.id)
		end
		g.gameColor = r.color
		g.color = present.nearestColor(r.color) or g.color
		-- why bus or tram for a line with no vehicles (model.emptyMode),
		-- kept in origin for the e2e
		g.pick = r.pick
		-- its place in the save's order, which a rebuild of its lines keeps
		g.orderNo = r.orderNo
	end
	for _, g in ipairs(st.groups) do
		g.built = planMod.signature(st, g)
		-- (once every group has its stops: spec 11.86)
		planMod.markKind(st, g)
		local ids = {}
		for i, id in ipairs(g.order) do ids[i] = id end
		g.builtOrder = ids
		local lines = {}
		for k, l in ipairs(g.lines) do lines[k] = l end
		local order = {}
		for i, id in ipairs(g.order) do order[i] = id end
		-- the route the lines were read with: right after the open the
		-- group is built (spec 4.4), its route changes counted from here
		planMod.markRouteBuilt(g)
		g.origin = { lines = lines, kind = g.kind, mode = planMod.mode(g), veh = g.veh, order = order,
			hub = planMod.hubKey(st, g), color = g.gameColor, noHub = g.noHub, pick = g.pick,
			route = planMod.routeKey(g) }
		g.pick = nil
	end
	if #st.groups == 0 then
		-- bus or tram by the town's tram depots (model.firstMode, spec
		-- 11.22): a town with lines none of which became a group too
		st.groups[1] = { id = 0, name = T("BHP_GROUP_NAME", { n = 1 }), color = planMod.NEUTRAL, kind = "loop1",
			mode = model.firstMode(m) == "tram" and "tram" or nil, veh = planMod.DEFAULT_VEH, lines = {},
			route = planMod.newRoute({ routeLast = m.routeLast }) }
		st.nextGroup = 1
		if not model.hasLines(m) then
			for _, s in ipairs(st.stops) do
				s.group = 0
				planMod.settleTramOnly(st, s)
			end
			-- its kind follows its stops (spec 11.64): out-and-back in a town
			-- too small for a loop. Not in a town whose lines made no group:
			-- its stops are not in #1, the player sorts them
			st.groups[1].kindAuto, st.groups[1].kindFirst = true, true
		end
	end
	st.current = st.groups[1].id
end

------------------------------------------------------------------------
-- a loop through the hub starts at the hub (spec 11.26 11b)
------------------------------------------------------------------------
-- A loop through the hub always lists the hub
-- first, lines opened from the game too, as turning a loop's order changes
-- nothing: the window turns such a line round
-- when it opens and writes it back to the game at once; the Undo history
-- starts after the turn (no Undo takes it back), and the turn alone makes
-- no group "changed". [計測]: a running vehicle's
-- next stop stays the same station group, the people waiting go with
-- their stop. A loop whose list has a station group twice, an
-- out-and-back and a group that does not stop at the hub are left as the
-- game has them (until the e2e covers them). So is every loop when the lines
-- are read again under the open window (model.reread).
-- m.rotations[line] = { state, why, from, to, k, group }: what the open
-- did with each line of a group through the hub that did not start there
-- (state "pending" while its command runs, "done", "refused" (the game
-- refused it or it was not sent: why), "skipped" (not to be turned: why);
-- from / to the station group it started at and the hub's) — the e2e's
-- state.groups[].rotated.

-- The groups whose game lines are to be turned to start at the hub: a
-- loop (one way or both ways) that stops at the hub, read from the game
-- (built), with a line that does not start there. Returns { { gid, lines
-- = { { k, line, from (its station groups as the game has them), to
-- (turned) } }, order (line 1's stop ids after the hub, nil when line 1
-- starts there) } }; the lines left as they are get m.rotations with why:
-- "p2p" (an out-and-back), "nofirst" (a line of the group does not stop at
-- the hub: line 1 of a loop both ways whose line 2 does), "twice", "empty"
-- (route.turnedTo), "unread" (the line's stops not read), "stop" (a stop of
-- line 1 is no stop of the plan, as a terminal the line started at may
-- be: the group could not list it after the hub). One line left out
-- leaves the group's other lines too, so a loop both ways stays one pair.
function model.rotationJobs(m)
	m.rotations = m.rotations or {}
	local jobs = {}
	local hub = model.hub(m)
	if type(m.state) ~= "table" or hub.group == nil then return jobs end
	local byEntity = inner.stopsByEntity(m.state)
	for _, g in ipairs(m.state.groups or {}) do
		if not g.noHub and g.built ~= nil and type(g.lines) == "table" then
			local job, why, need = { gid = g.id, lines = {} }, nil, {}
			for k, line in ipairs(g.lines) do
				local info = m.snap and m.snap.lines and m.snap.lines[line]
				local seq = type(info) == "table" and type(info.groups) == "table" and info.groups or nil
				if not seq then
					why = why or "unread"
				elseif seq[1] ~= hub.group then
					need[#need + 1] = { k = k, line = line, from = seq }
					if not planMod.isLoop(g.kind) then why = why or "p2p" end
				end
				if seq and planMod.isLoop(g.kind) then
					-- every line of the pair: one that cannot be turned keeps
					-- the other as it is too
					local to, w = route.turnedTo(seq, hub.group)
					if not to then why = why or w end
					for _, n in ipairs(need) do if n.line == line then n.to = to end end
				end
			end
			if #need > 0 then
				local first = need[1].k == 1 and need[1] or nil
				if not why and first then
					job.order = {}
					for i = 2, #first.to do
						local s = byEntity[first.to[i]]
						if not s then why = "stop" break end
						job.order[#job.order + 1] = s.id
					end
				end
				for _, n in ipairs(need) do
					m.rotations[n.line] = { state = why and "skipped" or "pending", why = why, k = n.k, group = g.id,
						from = n.from[1], to = hub.group }
				end
				if not why then
					job.lines = need
					jobs[#jobs + 1] = job
				end
			end
		end
	end
	return jobs
end

-- A group's "as built" taken again after its order or start changed with
-- the game's line (a turn, or a turn taken back): what the game has now
-- is what the group was read as, so it stays "built" and its changes
-- empty (a turn alone does not make it "changed").
function inner.settleBuilt(st, g)
	g.built = planMod.signature(st, g)
	local ids, again = {}, {}
	for i, id in ipairs(type(g.order) == "table" and g.order or {}) do ids[i], again[i] = id, id end
	g.builtOrder, g.put = ids, nil
	if type(g.origin) == "table" then
		g.origin.order = again
		g.origin.hub = planMod.hubKey(st, g)
	end
end

function inner.copyIds(list)
	local out = {}
	for i, v in ipairs(type(list) == "table" and list or {}) do out[i] = v end
	return out
end

-- Turns group g's plan to start at the hub: no own first stop (g.start),
-- order the ids after the hub; the hub's stop leaves its list as a group
-- read from a line that starts at the hub has it. Returns what puts it
-- back (unturnPlan).
function inner.turnPlan(m, g, order)
	local st = m.state
	local hubStop = inner.stopsByEntity(st)[model.hub(m).group]
	local back = { start = g.start, order = inner.copyIds(g.order) }
	if hubStop then
		local also = nil
		if type(hubStop.alsoIn) == "table" then
			also = {}
			for k, v in pairs(hubStop.alsoIn) do also[k] = v end
		end
		back.hubStop = { s = hubStop, group = hubStop.group, alsoIn = also, lineIn = hubStop.lineIn }
	end
	g.start = nil
	g.order = inner.copyIds(order)
	for _, id in ipairs(g.order) do
		local s = planMod.stop(st, id)
		if s then inner.joinGroup(s, g.id) end
	end
	if hubStop then
		if type(hubStop.alsoIn) == "table" then hubStop.alsoIn[g.id] = nil end
		if hubStop.group == g.id then
			-- its next group, the first that read it (the groups are read,
			-- and numbered, in order)
			local nxt = nil
			for id in pairs(type(hubStop.alsoIn) == "table" and hubStop.alsoIn or {}) do
				if nxt == nil or id < nxt then nxt = id end
			end
			hubStop.group = nxt
			if nxt ~= nil then hubStop.alsoIn[nxt] = nil end
		end
		if type(hubStop.alsoIn) == "table" and next(hubStop.alsoIn) == nil then hubStop.alsoIn = nil end
	end
	inner.settleBuilt(st, g)
	return back
end

-- Puts a group's plan back as it was read (the game refused the turn).
function inner.unturnPlan(m, g, back)
	g.start = back.start
	g.order = inner.copyIds(back.order)
	local h = back.hubStop
	if h then h.s.group, h.s.alsoIn, h.s.lineIn = h.group, h.alsoIn, h.lineIn end
	inner.settleBuilt(m.state, g)
end

-- Turns the loops through the hub to start there (model.rotationJobs),
-- in the plan at once and in the game one command at a time
-- (buildMod.rotateLine: makeLineUpdateCmd with every stop's settings and
-- waypoints kept, BHP-58). The window is busy until the game answered
-- (no change, Undo or build meanwhile), then the Undo history starts
-- again: the turn is no step of it. A line refused: the group's lines
-- turned already are turned back, its plan is as read (the list not
-- turned either), the why in m.rotations. Main thread (the window's
-- open, after model.open). refresh: called once all came back. Returns
-- whether anything was sent.
function model.rotateLoops(m, buildMod, refresh)
	local jobs = model.rotationJobs(m)
	if #jobs == 0 then return false end
	-- a build or a purchase running (another window's, model.running): its
	-- command and this one would write the same line; left for the next open
	if model.isBusy(m) then
		for _, job in ipairs(jobs) do
			for _, n in ipairs(job.lines) do
				local r = m.rotations[n.line]
				r.state, r.why = "skipped", "busy"
			end
		end
		return false
	end
	if not (buildMod and buildMod.rotateLine) then
		for _, job in ipairs(jobs) do
			for _, n in ipairs(job.lines) do
				local r = m.rotations[n.line]
				r.state, r.why = "refused", "nobuild"
			end
		end
		return false
	end
	-- model.running too: no other window builds or buys meanwhile
	m.busy, model.running = true, true
	-- the ways of the turned lines are asked by their stops, not by the
	-- game line's nodes, until the game has the line turned (model.lineKey)
	m.rotating = true
	local backs = {}
	local i = 0
	local nextJob
	local finished = false
	local function finish()
		if finished then return end
		finished = true
		m.busy, m.rotating, model.running = false, nil, false
		-- the history starts after the turn
		m.history = planMod.history()
		m.rotateRev = (m.rotateRev or 0) + 1
		m.mapRev = (m.mapRev or 0) + 1
		if refresh then pcall(refresh) end
	end
	nextJob = function()
		i = i + 1
		local job = jobs[i]
		if not job then return finish() end
		local g = planMod.group(m.state, job.gid)
		local mode = planMod.mode(g)
		local turned = {}
		local function step(k)
			local n = job.lines[k]
			if not n then return nextJob() end
			local r = m.rotations[n.line]
			buildMod.rotateLine(n.line, n.to[1], mode, function(ok, why)
				if ok then
					r.state, r.why = "done", why
					-- the snapshot as the game has the line now
					local info = m.snap.lines and m.snap.lines[n.line]
					if type(info) == "table" then info.groups = inner.copyIds(n.to) end
					linewatch.sent(m.lineWatch, n.line, n.to)
					turned[#turned + 1] = n
					return step(k + 1)
				end
				r.state, r.why = "refused", why or "refused"
				-- the group's other lines: not sent, or turned back
				for k2 = k + 1, #job.lines do
					local r2 = m.rotations[job.lines[k2].line]
					r2.state, r2.why = "refused", "group"
				end
				-- line 1 left turned (its turn back refused): the plan keeps
				-- the turn, as the game has it
				local keep = false
				local function back(j)
					local t = turned[j]
					if not t then
						if g and backs[job.gid] and not keep then inner.unturnPlan(m, g, backs[job.gid]) end
						return nextJob()
					end
					buildMod.rotateLine(t.line, t.from[1], mode, function(okB, whyB)
						local rt = m.rotations[t.line]
						if okB then
							rt.state, rt.why = "refused", "group"
							local info = m.snap.lines and m.snap.lines[t.line]
							if type(info) == "table" then info.groups = inner.copyIds(t.from) end
							linewatch.sent(m.lineWatch, t.line, t.from)
						else
							-- left turned in the game: said so, not hidden
							rt.state, rt.why = "done", "back:" .. tostring(whyB)
							if t.k == 1 then keep = true end
						end
						back(j + 1)
					end)
				end
				back(1)
			end)
		end
		step(1)
	end
	-- an error on the way (a game call that throws): the plan as read where
	-- it was not sent yet, the window not left waiting
	local okRun, err = pcall(function()
		for _, job in ipairs(jobs) do
			local g = planMod.group(m.state, job.gid)
			if g and job.order then backs[job.gid] = inner.turnPlan(m, g, job.order) end
		end
		nextJob()
	end)
	if not okRun then
		read.log("rotate:" .. tostring(err), "turning the loops failed: " .. tostring(err))
		for _, job in ipairs(jobs) do
			local sent = false
			for _, n in ipairs(job.lines) do
				local r = m.rotations[n.line]
				if r.state == "done" then sent = true end
				if r.state == "pending" then r.state, r.why = "refused", "error" end
			end
			-- a group none of whose lines the game turned: its list as read
			local g = planMod.group(m.state, job.gid)
			if not sent and g and backs[job.gid] then
				local okU, errU = pcall(inner.unturnPlan, m, g, backs[job.gid])
				if not okU then
					read.log("model:unturn", "putting a group's order back after the turn failed: " .. tostring(errU), "warn",
						{ what = "unturnPlan", group = g.id, got = tostring(errU) })
				end
			end
		end
		finish()
	end
	return true
end

-- Bus or tram for a game line with no vehicles (linegroups.read's
-- emptyMode; info: its read.lines entry): a tram when it stops at a
-- tram-only stop, whatever the depots (why "tramonly", spec 11.75: no bus
-- stops there). Else a bus, but a tram when a tram
-- depot of the town (m.depots, read.tramDepots: within the town's radius
-- and DEPOT_EXTRA) reaches one of the line's stops by tram (a tram when a tram depot in the town is connected).
-- Whether one does is the base game's own path search on the track
-- (read.tramPath, findPathNodeToNode with TRAM: it takes only
-- streets with track [計測: 2026-11-30, Newent's tram line, the path matched
-- the game's]), from the depots' network nodes (read.tramDepots' net) to the
-- vehicle nodes of the terminals the line's stops are given (info.nodes).
-- Returns { mode, why = "nodepot" (no tram depot in town), "nonodes" (a
-- depot or the stops gave no node to search from), "noask" (the search
-- could not be asked), "nopath", "path", depots = how many depots }.
-- Main thread (the engine's path search).
function model.emptyMode(m, info)
	local depots = m and m.depots or {}
	local groups = {}
	for _, sg in ipairs(type(info) == "table" and type(info.groups) == "table" and info.groups or {}) do groups[sg] = true end
	for _, s in ipairs(m and m.state and m.state.stops or {}) do
		if s.tramOnly and s.entity ~= nil and groups[s.entity] then
			return { mode = "tram", why = "tramonly", depots = #depots }
		end
	end
	if #depots == 0 then return { mode = "bus", why = "nodepot", depots = 0 } end
	local from = {}
	for _, d in ipairs(depots) do
		for _, n in ipairs(type(d.net) == "table" and d.net or {}) do from[#from + 1] = n end
	end
	local to = type(info) == "table" and type(info.nodes) == "table" and info.nodes or {}
	if #from == 0 or #to == 0 then return { mode = "bus", why = "nonodes", depots = #depots } end
	local found = read.tramPath(from, to)
	if found == nil then return { mode = "bus", why = "noask", depots = #depots } end
	return { mode = found and "tram" or "bus", why = found and "path" or "nopath", depots = #depots }
end

-- Bus or tram for a group the planner makes: the double click's (and the
-- menu's) new group and the first group "#1" of a plan with none (spec
-- 11.22: the depots looked for within the town's circle + 300 m).
-- A tram when the town has a tram depot of any company (m.depots, the list
-- read last), else a bus. The track to the stops is not looked at:
-- "路線を作る" lays it to the depot and along the lines (spec 5.6). Nor are
-- the trams on sale: with none running in the game "路線を作る" buys the
-- quietest on sale (spec 11.59), and with none on sale either it makes the
-- track and the lines only (spec 11.11). Groups read from the game's lines
-- keep their own way (model.emptyMode).
function model.firstMode(m)
	local depots = type(m) == "table" and type(m.depots) == "table" and m.depots or {}
	return #depots > 0 and "tram" or "bus"
end

-- The e2e state's pathProbe: what model.open measured (read.pathProbe) and
-- the last call of the base game's path search (read.lastFindPath, as it is
-- now), copies; nil when nothing was measured.
function model.pathProbe(m)
	if type(m) ~= "table" or type(m.pathProbe) ~= "table" then return nil end
	local out = {}
	for k, v in pairs(m.pathProbe) do out[k] = v end
	local last = read.lastFindPath
	if type(last) == "table" then out.lastCall = { ok = last.ok == true, mode = last.mode, error = last.error } end
	return out
end

-- How far beyond the town's radius a stop may be and still count for the
-- view the window opens at (model.viewPoints; spec 11.22: stops
-- farther than the town's circle + 300 m are left out; the tram depots are
-- looked for as far)
model.VIEW_EXTRA = 300

-- The points the view the window opens at is fitted to (geometry.fit): the
-- town's buildings and the plan's stops, but not a stop only cargo stops
-- at (model.cargoStops, as read at open: one the player put back too) nor
-- one, the hub too, farther from the town's centre than its radius and
-- VIEW_EXTRA, cargo's or not (spec 11.22: stops only cargo uses,
-- and stops farther than the town's circle + 300 m, cargo's or not). Before,
-- a far industry's stop moved the view off the town. Only the view: the stops
-- stay in the plan, on the map and in the tabs. A station hub is not one of
-- the stops and never counted. m.viewLeft keeps what was left out for the
-- e2e: { cargo = n, far = n }.
function model.viewPoints(m)
	local pts = {}
	for _, b in ipairs(m.buildings or {}) do pts[#pts + 1] = b end
	local cargo = model.cargoStops(m)
	local sh = m.snap and m.snap.shape
	local reach = nil
	if type(sh) == "table" and type(sh.x) == "number" and type(sh.y) == "number" and type(sh.radius) == "number" then
		reach = sh.radius + model.VIEW_EXTRA
	end
	local left = { cargo = 0, far = 0 }
	for _, s in ipairs(m.state and m.state.stops or {}) do
		if s.entity ~= nil and cargo[s.entity] then
			left.cargo = left.cargo + 1
		elseif reach and placedAt(s) and (s.x - sh.x) ^ 2 + (s.y - sh.y) ^ 2 > reach * reach then
			left.far = left.far + 1
		else
			pts[#pts + 1] = s
		end
	end
	m.viewLeft = left
	return pts
end

-- The placement options' candidates (coverage.candidatesFromEdges) on
-- streets: the town's free streets only. Those read around a hub off the
-- town's circle (hubArea, read.townStreets) tie the hub to the roads and
-- take no stop, so the placement options stay in the town (BHP-22). At
-- open and at each reading of the streets (model.reloadStreets).
function model.freeCandidates(streets)
	local free = {}
	for _, e in ipairs(type(streets) == "table" and streets or {}) do
		if e.free and not e.hubArea then free[#free + 1] = e end
	end
	return coverage.candidatesFromEdges(free)
end

-- An open past this many ms in all (the town's read, the model, the
-- loops turned, the first live read) leaves one info line; the live read
-- every 2 s past LIVE_SLOW_MS one too (the 200 ms of the other reads)
model.OPEN_SLOW_MS = 500
model.LIVE_SLOW_MS = 200

local function roundMs(ms)
	return type(ms) == "number" and math.floor(ms * 10 + 0.5) / 10 or nil
end

-- The steps of a slow piece of work timed on one clock (the open's
-- model.open, the live read's model.refreshLive, model.prepareWays): an
-- open taking a second with no record of where it went is what the
-- times of before left. lap(name) adds the ms since the last
-- lap (or the start) to steps[name] (a name may come again: summed),
-- order keeps the names as they first came; at() the ms since the
-- start; timed: a lap read the clock. No clock: nothing kept. Main thread.
function model.laps()
	local watch = read.stopwatch and read.stopwatch() or function() return nil end
	local out = { steps = {}, order = {} }
	local last = 0
	function out.lap(name)
		local t = watch()
		if type(t) ~= "number" then return end
		out.timed = true
		if out.steps[name] == nil then out.order[#out.order + 1] = name end
		out.steps[name] = (out.steps[name] or 0) + (t - last)
		last = t
	end
	function out.at() return last end
	return out
end

-- A copy of laps' steps with the ms rounded (the record's and the
-- state's), nil for none; and their sum.
function model.stepsOut(steps)
	if type(steps) ~= "table" or next(steps) == nil then return nil, 0 end
	local out, sum = {}, 0
	for k, v in pairs(steps) do
		if type(v) == "number" then
			out[k] = roundMs(v)
			sum = sum + v
		end
	end
	return out, sum
end

-- The steps as one text, the slowest first, at most n of them ("ways
-- 830, lanes 209"), for the info lines.
function model.stepsText(steps, n)
	local list = {}
	for k, v in pairs(type(steps) == "table" and steps or {}) do
		if type(v) == "number" then list[#list + 1] = { k = k, v = v } end
	end
	table.sort(list, function(a, b) if a.v ~= b.v then return a.v > b.v end return a.k < b.k end)
	local parts = {}
	for i = 1, math.min(#list, n or 6) do
		parts[i] = list[i].k .. " " .. string.format("%d", math.floor(list[i].v + 0.5))
	end
	return table.concat(parts, ", ")
end

-- What an open took (the window's prepare: t = { openMs, rotateMs,
-- liveMs }, the model's own snapMs): { snapMs, openMs, rotateMs, liveMs,
-- totalMs }, kept in m.openTimes for the e2e and the record's window.open.
-- Also model.open's own steps (m.openSteps, model.laps: steps = { name =
-- ms }, stepsMs their sum, restMs = openMs - stepsMs, what no step
-- holds), the ways' steps of the open's search (m.openWaysTimes: ways), and
-- the open's live read's (m.liveTimes: live, groups) when it was
-- LIVE_SLOW_MS or more, and the stations' links read (links). One info line (key openslow) when totalMs is
-- OPEN_SLOW_MS or more, its slowest steps in it.
-- m may be nil (the open failed). Main thread.
function model.openTimes(m, t)
	t = type(t) == "table" and t or {}
	local out = { snapMs = roundMs(type(m) == "table" and m.snapMs or nil), openMs = roundMs(t.openMs),
		rotateMs = roundMs(t.rotateMs), liveMs = roundMs(t.liveMs) }
	local total = 0
	for _, k in ipairs({ "openMs", "rotateMs", "liveMs" }) do total = total + (out[k] or 0) end
	out.totalMs = roundMs(total)
	local ost = type(m) == "table" and type(m.openSteps) == "table" and m.openSteps or nil
	local steps, sum = model.stepsOut(ost and ost.steps)
	if steps then
		out.steps, out.stepsMs = steps, roundMs(sum)
		if type(t.openMs) == "number" then out.restMs = roundMs(t.openMs - sum) end
	end
	local wt = type(m) == "table" and type(m.openWaysTimes) == "table" and m.openWaysTimes or nil
	out.ways = wt and (model.stepsOut(wt.steps)) or nil
	local lt = type(m) == "table" and type(m.liveTimes) == "table" and m.liveTimes or nil
	if lt and type(t.liveMs) == "number" and t.liveMs >= model.LIVE_SLOW_MS then
		out.live, out.liveGroups = model.stepsOut(lt.steps), model.groupsText(lt.groups)
		out.liveCounts = type(lt.counts) == "table" and lt.counts or nil
	end
	-- the read of the stations' links to the streets, in the snapshot's
	-- time (read.stations; spec 11.81)
	out.links = type(m) == "table" and type(m.snap) == "table" and m.snap.linkRead or nil
	if type(m) == "table" then m.openTimes = out end
	if total >= model.OPEN_SLOW_MS then
		local function n(v) return string.format("%d", math.floor((v or 0) + 0.5)) end
		read.log("openslow", "open slow: " .. n(total) .. " ms (snapshot " .. n(out.snapMs) .. ", model " .. n(out.openMs)
			.. ", loops " .. n(out.rotateMs) .. ", live " .. n(out.liveMs) .. ")"
			.. (steps and ("; model: " .. model.stepsText(ost.steps) .. ", rest " .. n(out.restMs)) or "")
			.. (out.ways and ("; ways: " .. model.stepsText(wt.steps)) or "")
			.. (out.live and ("; live: " .. model.stepsText(lt.steps)) or ""), "info",
			{ town = type(m) == "table" and m.town or nil, snapMs = out.snapMs, openMs = out.openMs,
			rotateMs = out.rotateMs, liveMs = out.liveMs, totalMs = out.totalMs, steps = out.steps,
			restMs = out.restMs, ways = out.ways, live = out.live, liveGroups = out.liveGroups,
			liveCounts = out.liveCounts }, true)
	end
	return out
end

-- The slowest groups of a live read ({ [group id] = ms }) as one text,
-- "id:ms" by ms, at most n (5); nil for none.
function model.groupsText(groups, n)
	local list = {}
	for id, v in pairs(type(groups) == "table" and groups or {}) do
		if type(v) == "number" then list[#list + 1] = { id = id, v = v } end
	end
	if #list == 0 then return nil end
	table.sort(list, function(a, b) if a.v ~= b.v then return a.v > b.v end return tostring(a.id) < tostring(b.id) end)
	local parts = {}
	for i = 1, math.min(#list, n or 5) do
		parts[i] = tostring(list[i].id) .. ":" .. string.format("%d", math.floor(list[i].v + 0.5))
	end
	return table.concat(parts, ",")
end

-- model.refreshLive measured (main thread: the open and the window's
-- read every 2 s): its ms in m.liveMs, one info line (key liveslow,
-- counted on its entry when it comes again) when LIVE_SLOW_MS or more.
-- The first draw's times (m.firstDraw, taken in the recipe bodies, where
-- the record's clock is not to be read) go to the record here, once.
-- Returns refreshLive's answer and the ms.
-- wait: what the taking off of stops deleted in the game waits for
-- (model.watchGone), nil nothing.
function model.timedLive(m, buildMod, wait)
	local watch = read.stopwatch and read.stopwatch() or function() return nil end
	-- (first: the rest reads the plan without them)
	model.watchGone(m, wait)
	local sig = model.refreshLive(m, buildMod)
	if m.goneWatch.dropped > 0 then sig = sig .. ",GW" .. m.goneWatch.dropped end
	-- (its ms are in liveMs)
	model.watchLines(m)
	if model.linesChanged(m) then sig = sig .. ",LW" end
	local ms = roundMs(watch())
	m.liveMs = ms
	if ms and ms >= model.LIVE_SLOW_MS then
		-- what it went on (m.liveTimes, refreshLive's steps: each read of
		-- the groups summed over them, and the slowest groups)
		local lt = type(m.liveTimes) == "table" and m.liveTimes or {}
		local steps = model.stepsOut(lt.steps)
		local slowest = model.groupsText(lt.groups)
		read.log("liveslow", "live read slow: " .. string.format("%d", math.floor(ms + 0.5)) .. " ms"
			.. (steps and (" (" .. model.stepsText(lt.steps) .. (slowest and ("; groups " .. slowest) or "") .. ")") or ""),
			"info", { town = m.town, ms = ms, groups = type(m.state) == "table" and #(m.state.groups or {}) or nil,
			steps = steps, slowest = slowest })
	end
	local fd = m.firstDraw
	if type(fd) == "table" and not fd.traced and fd.ms ~= nil then
		fd.traced = true
		pcall(trace.add, "window.draw", { town = m.town, ms = fd.ms, plannerMs = fd.plannerMs, mapMs = fd.mapMs,
			tab = m.tab, groups = type(m.state) == "table" and #(m.state.groups or {}) or nil }, { level = "info" })
	end
	return sig, ms
end

-- Whether the plan has work of the lines tab that reading the game's
-- lines again would lose (plan.unbuilt): what it is, or nil.
function model.unbuilt(m)
	return planMod.unbuilt(m.state, m.firstMark)
end

-- Sets the player's lines against those the groups were made from
-- (linewatch.lua, spec 11.82). Not while a build, a purchase or the turn of
-- the loops runs: what they write is told to the watch as the game answers.
-- A read that fails changes nothing. Main thread: the window's read every
-- 2 s, and the open's.
function model.watchLines(m)
	local W = m.lineWatch
	if type(W) ~= "table" or not read.playerLines or model.isBusy(m) then return end
	local ok, err = pcall(function()
		local mine, group = {}, {}
		for _, s in ipairs(m.state.stops) do
			if s.entity ~= nil then mine[s.entity] = true end
			-- (one to be moved is in the game still)
			if s.from and s.from.entity ~= nil then mine[s.from.entity] = true end
		end
		local h, hub = m.state.hub, model.hub(m)
		if h and h.kind == "cand" then mine[h.id] = true end
		if hub.group ~= nil then mine[hub.group] = true end
		for _, g in ipairs(m.state.groups) do
			for _, l in ipairs(g.lines or {}) do group[l] = true end
		end
		local town = m.snap.townGroups or {}
		local okL, why = linewatch.read(W, { lines = read.playerLines, stops = read.lineSig,
			vehicles = read.lineVehicleIds, carrier = read.vehicleCarrier, listed = read.lineListed,
			townGroups = function() return read.townGroups(m.town) end,
			known = function(sg) return mine[sg] or town[sg] == true end,
			inGroup = function(l) return group[l] == true end })
		if why then
			read.log("linewatch:" .. (okL and "line" or "lines"), "the game's lines not read, set against the plan at the next read: "
				.. tostring(why), "warn", { what = "setting the game's lines against the plan (linewatch.read)", got = tostring(why) })
		end
		if W.ready and W.key == W.doneKey and not W.told then
			W.told = true
			read.log("linewatch:again", "the lines differ from the plan just read from them; not read again by itself", "warn",
				{ what = "the lines read again (linewatch.due)", lines = W.changed })
		end
	end)
	if not ok then
		read.log("linewatch", "setting the game's lines against the plan failed: " .. tostring(err), "warn",
			{ what = "model.watchLines", got = tostring(err) })
	end
end

-- Whether the lines tab says that the game's lines changed: they did, and
-- the plan has work a reading of them would lose (without, the window reads
-- them by itself, model.reread).
function model.linesChanged(m)
	local W = m.lineWatch
	return type(W) == "table" and W.shown and model.unbuilt(m) ~= nil
end

-- What the planner did to a line's vehicles (a purchase, a sale, a
-- replacement, one moved): no change of the line for the watch. main
-- thread or a game's answer.
function model.ownVehicles(m, line)
	linewatch.ownVehicles(m.lineWatch, line)
end

-- What a line of the plan was sent (game_build's ctx.wroteLine): op
-- "create" or "update" with its stops, "destroy", "destroyRefused", or
-- "vehicles".
function model.wroteLine(m, op, line, stops)
	local W = m.lineWatch
	if op == "create" or op == "update" then linewatch.sent(W, line, stops, op == "create")
	elseif op == "destroy" then linewatch.sentGone(W, line)
	elseif op == "destroyRefused" then linewatch.goneRefused(W, line)
	elseif op == "vehicles" then linewatch.ownVehicles(W, line) end
end

-- What the window keeps when the lines are read again under it: its size
-- and the map's measures, and what the e2e counts. The counts and revisions
-- go on, so nothing drawn is taken for what it was.
local KEPT = { "tab", "view", "resize", "showRanges", "panMode", "plannerDraws", "liveDraws", "firstDraw", "openTimes",
	"mapDraws", "mapRects", "mapPx", "mapFit", "mapSizeDrawn", "mapStats", "mapCalib", "mapRefits", "mapRefitDraw",
	"mapRefitHeld", "mapRefitHolds", "mapRefitRun", "mapRefitWin", "legendExtraDrawn", "scrollSeen", "jumpMarkN",
	"nameEditSeq", "dialogSeq", "dialogShownSeq", "pressSeq", "mouseCounts", "mouseAt", "lastPan", "lastPick", "lastBuy",
	"farOk", "lastVehWindow", "vehMenu", "dnd", "rowHover", "kindHoverCount", "handDraws", "wpDelete", "goneWatch", "goneAt",
	"routeTried", "routeTriedDue", "addDepots", "addDepotsAt", "consistOnce" }

-- The town read again as model.open reads it, for the window that has m
-- (spec 11.82 6): a new model with the window's tab, view, size, open lists
-- and choices. The groups are found by their lines; one whose lines are gone
-- is closed. The history starts empty. Nothing is written to the game: a
-- loop that no longer starts at the hub is left as a loop the game would not
-- turn (its rotations "skipped", "reread") until the next open turns it.
-- The line manager holds the place of its next stop by number (base's
-- manager_window.tl [ソース, build 40464]), so a line turned while the
-- player edits it would get that stop at another place. Returns the new model, or nil and why;
-- m is not changed, so it stays in the window when this fails, and an answer
-- of the game that has m changes nothing of the new one. Main thread.
function model.reread(m)
	local n, why = model.open(m.town)
	if not n then return nil, why end
	for _, k in ipairs(KEPT) do n[k] = m[k] end
	for _, job in ipairs(model.rotationJobs(n)) do
		for _, l in ipairs(job.lines) do
			local r = n.rotations[l.line]
			r.state, r.why = "skipped", "reread"
		end
	end
	n.mapRev = (m.mapRev or 0) + 1
	-- (the hand's revision goes on: the map's upper layer is drawn by it)
	local adding = model.handMode(m) == "add" and n.tab == "stops"
	n.hand = { rev = (type(m.hand) == "table" and m.hand.rev or 0) + 1, mode = adding and "add" or nil }
	local at = {}
	for _, g in ipairs(n.state.groups) do
		for k, l in ipairs(g.lines or {}) do at[l] = { g = g, k = k } end
	end
	-- the id of the group made from a line of g; with no line, the town's
	-- first group, which has none here either
	local function same(g)
		for _, l in ipairs(g.lines or {}) do
			if at[l] then return at[l].g.id end
		end
		if #(g.lines or {}) == 0 then
			local x = planMod.group(n.state, g.id)
			if x and #(x.lines or {}) == 0 then return x.id end
		end
		return nil
	end
	local first = n.state.groups[1]
	if first then n.state.current = first.id end
	local ids = {}
	for _, g in ipairs(m.state.groups) do
		local id = same(g)
		ids[g.id] = id
		if id ~= nil then
			if g.id == m.state.current then n.state.current = id end
			if m.openStops[g.id] then n.openStops[id] = true end
			if type(m.openVeh[g.id]) == "table" and m.openVeh[g.id][0] then
				n.openVeh[id] = n.openVeh[id] or {}
				n.openVeh[id][0] = true
			end
		end
		for k, l in ipairs(g.lines or {}) do
			local to = at[l]
			if to and type(m.openVeh[g.id]) == "table" and m.openVeh[g.id][k] then
				n.openVeh[to.g.id] = n.openVeh[to.g.id] or {}
				n.openVeh[to.g.id][to.k] = true
			end
			if to and model.recordOpen(m, g, k) then
				n.recOpen = n.recOpen or {}
				n.recOpen[tostring(to.g.id) .. ":" .. tostring(to.k)] = true
			end
		end
	end
	-- the consists chosen (spec 3.5 6), the player's own choice too; one no
	-- longer in its list is chosen as at an open
	local fresh, prev = n.consists, {}
	for _, kind in ipairs({ "bus", "tram" }) do
		local c = type(m.consists) == "table" and m.consists[kind] or nil
		if type(c) == "table" and c.chosen ~= nil then
			prev[kind] = { chosen = c.chosen, why = c.why, group = c.group ~= nil and ids[c.group] or nil,
				list = type(fresh) == "table" and fresh[kind] and fresh[kind].list or {} }
		end
	end
	if next(prev) ~= nil then
		n.consists = prev
		model.refreshConsists(n, true)
	end
	n.consistsRev = (m.consistsRev or 0) + (n.consistsRev or 0) + 1
	local W, was = n.lineWatch, m.lineWatch
	if type(was) == "table" then
		linewatch.follow(was, W)
		W.rereads, W.doneKey = was.rereads, was.key
	end
	return n
end

-- Reads the town and the saved plan. Returns the model or nil and a reason.
function model.open(town)
	-- each step's ms (m.openSteps, model.openTimes: the record's
	-- window.open and the e2e's map.openTimes.steps)
	local laps = model.laps()
	-- (first: the plan made below already goes by them)
	settings.load()
	-- (the consists' prices as they are now)
	catalog.forget()
	local snap, err = read.snapshot(town)
	laps.lap("snapshot")
	local snapMs = laps.steps.snapshot
	if not snap then return nil, err end
	-- tab: the right side's tab, "stops" or "lines" (model.TABS); the window
	-- opens on the stops (the flow starts there) and never switches by itself
	-- showRanges: the stops tab's map draws the range of every stop in the
	-- plan (its toggle under the map); on at each open, as the building
	-- display, not saved: seeing the cover is what that map is for
	-- gone: the plan's stops the game no longer has, dropped at this open
	-- (sync); the stops tab counts them. merged: the stops saved twice and
	-- made one at this open (sync, BHP-36), for the e2e
	local m = { town = town, snap = snap, openStops = {}, openVeh = {}, message = nil, busy = false,
		hover = nil, menu = nil, tab = "stops", gone = 0, merged = 0, showRanges = true }
	-- what read.snapshot took (model.openTimes)
	m.snapMs = snapMs
	m.townLines = townLines(snap)
	m.stopInfo = stopInfo(snap)
	m.buildings = coverage.cleanBuildings(snap.buildings)
	-- one grid of them for every stop's counts below (stopCounts: the sync,
	-- the options' base and the option placed again each counted every
	-- stop on a grid of the whole town made for it [ソース]; that this is
	-- most of a large town's plan, options and reapply steps is 推測)
	m.buildingGrid = { buildings = m.buildings, n = #m.buildings, grid = coverage.grid(m.buildings) }
	laps.lap("town")
	-- the people living in each home, read once with the buildings (spec
	-- 11.19): every count of people (the stops' tooltips and
	-- "範囲 {n} 人", the people beside the tabs) is of residents from here;
	-- not read, the homes' capacity as before. One call, 3 ms [計測],
	-- at the same open the buildings are read at, not
	-- on a draw. peopleBy: "residents" or "capacity" (the e2e's reads)
	-- peopleMs: the read's ms (the whole map's destinations: measured on a
	-- town of 2246 people only), for the e2e
	local counts, whyRes = nil, "read.residents is not there"
	local watch = read.stopwatch and read.stopwatch() or function() return nil end
	if read.residents then counts, whyRes = read.residents() end
	m.peopleMs = watch()
	local by, whyApply = coverage.applyResidents(m.buildings, counts)
	m.peopleBy = by
	m.peopleWhy = by == "capacity" and tostring(counts and whyApply or whyRes) or nil
	if m.peopleWhy then
		read.log("residents", "residents not read, the homes' capacity counted", "warn",
			{ what = "reading the residents (the homes' capacity instead)", got = tostring(m.peopleWhy) })
	end
	laps.lap("residents")
	m.candidates = model.freeCandidates(snap.streets)
	laps.lap("candidates")
	-- (the options: worked out once the plan is read, below. A fresh plan
	-- is made from them as they are with no plan, so it works them out
	-- first; a saved plan's were worked out here too and always worked out
	-- again or kept the same below, nothing read them in between [ソース])
	laps.lap("options")
	model.roadLines(m, snap.streets)
	laps.lap("roads")
	m.router = roads.router(roads.graph(snap.streets, model.MODES.bus, model.GRAPH.bus))
	laps.lap("router")
	m.routes = {}
	-- the ways come from the base game's path search when it can be asked
	-- (model.prepareWays, the list of 2026-11-30, 1); vlines keeps them
	m.vanillaOn = read.canFindPath ~= nil and read.canFindPath() == true
	-- what the window sees of that search, measured once here (the e2e
	-- state's pathProbe: the probe's eval wraps what it
	-- reads, so only the window can tell)
	m.pathProbe = read.pathProbe and read.pathProbe() or nil
	laps.lap("pathProbe")
	m.vlines, m.vrev = {}, 0
	model.indexStreets(m)
	-- the year, for the track wanted (track.want); read here and in
	-- refreshLive, on the main thread, never in a recipe body
	m.year = read.year()
	-- the player's font setting (section.fonts: the stop rows' names and
	-- the line rows follow it); read here and in refreshLive, as the year
	m.fontScale = read.fontScale and read.fontScale() or "small"
	-- the depots the snapshot read its streets with (spec 11.22: those
	-- past the town's read have their streets read too), not read again
	model.refreshDepots(m, snap.depots)
	-- the colours the swatch's chooser offers (base's line window's),
	-- read here on the main thread; nil: the swatch is the plain square
	m.colorPalette = read.lineColorPalette and read.lineColorPalette() or nil
	laps.lap("reads")
	m.state = store.load(town)
	local saved = m.state ~= nil
	if m.state then
		sync(m)
	else
		laps.lap("plan")
		model.refreshOptions(m)
		laps.lap("options")
		m.state = planMod.fresh(town, 2, placedFor(m, 2), existingStops(m), nil, m.townLines, model.firstMode(m))
		model.chooseHub(m, "fresh")
	end
	laps.lap("plan")
	-- the stops only cargo stops at, as read now (plan.excludeCargo); after
	-- the hub is known, as excludeCargo leaves the hub's stop in, and
	-- before the groups, so a stop no longer cargo's only is back in the
	-- plan when the lines through it are read
	planMod.excludeCargo(m.state, model.cargoStops(m), model.hasLines(m))
	-- the routes kept per line (spec 4.3, 11.36), the lines gone swept: the
	-- groups read take their lines' value, a new group the last choice
	m.routeStore = routestore.load()
	m.routeLast = routestore.last(m.routeStore)
	-- the groups' order kept per line, the lines gone swept; orderRead
	-- false: not read, so neither used nor written over
	m.orderStore, m.orderRead = orderstore.load()
	-- the players' names of the groups kept per line, the lines gone swept;
	-- nameRead false: not read, so a build erases none (model.storeNames)
	m.nameStore, m.nameRead = namestore.load()
	-- the consists the player added to the lists (spec 11.85)
	m.added = consiststore.load()
	-- the trams among them went to the consist window's own list
	pickstore.import(consiststore.tramRows(m.added.list, function(models)
		return consistMod.names(models, read.modelInfo, T)
	end))
	m.saved = pickstore.load()
	laps.lap("stores")
	-- the groups from the game's lines, once the hub is known (a line that
	-- starts there runs from the plan's hub)
	model.readGroups(m)
	laps.lap("groups")
	-- the consists to buy, chosen from the groups read (spec 3.5 6)
	model.refreshConsists(m, true)
	laps.lap("consists")
	-- a hand stop whose street went since the plan was saved: off it before
	-- the options count it
	local lostHand = model.dropLostHand(m, "open")
	-- a saved plan's excluded stops are places the options keep away from
	model.refreshOptions(m)
	-- (apart from the first: whether this one works them out again is
	-- what the e2e reads)
	laps.lap("optionsAgain")
	-- a saved plan's new stops to the options as worked out now (BHP-55):
	-- after the exclusions and the hub, with the options final; before the
	-- history, so it is no Undo step. A fresh plan was made from the options
	-- worked out before its cargo stops were excluded: since those are out
	-- of the options' base (BHP-56) the options may have changed, so it is
	-- placed again too, quietly (no m.reopen, which tells of a saved plan;
	-- not saved, as a fresh plan is not until the first action) [再現 in
	-- a fresh plan with a cargo stop showed the 80 % option 11
	-- new stops, 0.8225, the row 10, the coverage 0.7725]
	local reapplied = false
	if saved then
		reapplied = model.reapplyOption(m)
	else
		model.reapplyOption(m)
		m.reopen = nil
		if m.hubPick and m.hubPick.from == "reopen" then m.hubPick.from = "fresh" end
	end
	-- the kinds that follow the stops (spec 11.64), also when the
	-- reapply above returned early and no change ran plan.tidyOrders
	inner.traceAutoKinds(planMod.autoKind(m.state), "open")
	m.history = planMod.history()
	laps.lap("reapply")
	-- the lane graph, once the groups and their routes are known (spec 5.7
	-- 1: only with a BHP bus group), before the ways are worked out
	model.readLanes(m, "open")
	laps.lap("lanes")
	-- (its own steps in m.waysTimes, marked as the open's)
	model.prepareWays(m, true)
	laps.lap("ways")
	m.view = geometry.fit(model.viewPoints(m))
	laps.lap("view")
	model.readStopLines(m)
	laps.lap("stopLines")
	-- the twins made one are saved at once, so the save has them once
	-- even when the window is closed without a change (BHP-36). What else
	-- this open read anew (stops gone, the hub chosen again, cargo's
	-- exclusions) is saved with it, as the next action would save it. The
	-- option placed again (BHP-55) is saved as its button saves
	if m.merged > 0 or reapplied or lostHand > 0 or m.marksOff then model.save(m) end
	laps.lap("save")
	m.openSteps = laps
	-- what the 2 s reads set the game's lines and the plan against: the
	-- lines the groups were made from, and the group no line gave
	m.lineWatch = linewatch.new(snap.lines)
	m.firstMark = planMod.firstMark(m.state, model.hasLines(m))
	return m
end

-- The three placement options (m.options, what the toolbar shows and
-- changeOption places) worked out again when the places the player took
-- out of the plan (plan.avoidPlaces, plan.excludedPlaces) or the stops they
-- build on (optionBase) have changed since the last time. Each action,
-- Undo and Redo calls it, so the recipes only read m.options.
function model.refreshOptions(m)
	local avoid = m.state and planMod.avoidPlaces(m.state) or {}
	-- the stops in the game excluded by hand: not in the base (BHP-56), and
	-- no new stop beside them
	for _, a in ipairs(m.state and planMod.excludedPlaces(m.state) or {}) do avoid[#avoid + 1] = a end
	local parts = {}
	for _, a in ipairs(avoid) do parts[#parts + 1] = string.format("%.1f,%.1f", a.x, a.y) end
	table.sort(parts)
	-- the stops placed since count as the town's (optionBase), the
	-- excluded ones not: the key names them, so an exclusion and a putting
	-- back that leave the number as it was still work the options out
	-- again (a stop of cargo's only is in no avoided place)
	local base = optionBase(m)
	local names = {}
	for _, s in ipairs(base) do names[#names + 1] = tostring(s.entity or s.id) end
	table.sort(names)
	-- a stop by hand moves with its name kept, and its street takes no
	-- stop of an option (one stop a street): where it is, and the street
	local own, ownIds, nHand = {}, {}, 0
	for _, s in ipairs(m.state and m.state.stops or {}) do
		if s.hand and planMod.comes(s) then
			local e = streetOf(m, s)
			if e and e.id ~= nil then own[e.id] = true end
			if not s.excluded then nHand = nHand + 1 end
			ownIds[#ownIds + 1] = string.format("%s@%.1f,%.1f/%s", tostring(s.id), s.x, s.y, tostring(e and e.id))
		end
	end
	table.sort(ownIds)
	local candidates = m.candidates
	if #ownIds > 0 then
		candidates = {}
		for _, c in ipairs(m.candidates or {}) do
			if not own[c.edge] then candidates[#candidates + 1] = c end
		end
	end
	-- (and the candidates: read again with the streets, model.reloadStreets)
	local key = "c" .. tostring(m.candRev or 0) .. "|" .. table.concat(parts, ";") .. "|" .. table.concat(names, ",")
		.. "|" .. table.concat(ownIds, ";") .. "|" .. #base
	if m.options and m.optionsKey == key then return false end
	m.options = coverage.options(m.buildings, candidates, base, { avoid = avoid })
	-- how many of the base are still to place (optionNumbers)
	m.optionsHand = nHand
	m.optionsKey = key
	m.optionsRev = (m.optionsRev or 0) + 1
	return true
end

-- Option o's numbers of stops for its tooltip: { n, have (in the game), add
-- (to place) }. The stops by hand still to place are in the option's base,
-- for the people they reach, but are new stops as the tab's row counts them.
function model.optionNumbers(m, o)
	local add = o.newCount + (m.optionsHand or 0)
	return { n = o.count, have = o.count - add, add = add }
end

function model.save(m)
	store.save(m.town, m.state)
end

-- Why a plan has no hub, for the words shown then: "tramonly" when every
-- stop of the plan is a tram-only one and no bus station can be chosen
-- (spec 11.75: "right-click a stop to make it the hub" cannot be done
-- there; the group's HUB button off can), nil else, as with a hub.
function model.noHubWhy(m)
	local st = type(m) == "table" and m.state or nil
	if type(st) ~= "table" or st.hub then return nil end
	for _, c in ipairs(type(m.snap) == "table" and m.snap.hubs or {}) do
		if c.kind ~= "rail" then return nil end
	end
	local any = false
	for _, s in ipairs(st.stops or {}) do
		if s.tramOnly then any = any or not s.excluded
		elseif not s.excluded then return nil end
	end
	return any and "tramonly" or nil
end

-- How many stops Place stops would add to the game: the plan's stops to
-- place (plan.toPlace, a stop hub among them) less the ones it moves
-- (model.toMoveCount).
function model.toPlaceCount(m)
	return #planMod.toPlace(m.state) - model.toMoveCount(m)
end

-- How many stops of the game the button moves: each is one stop, neither
-- one added nor one deleted.
function model.toMoveCount(m)
	return #planMod.toMove(m.state)
end

-- How many stops the button deletes.
function model.toDeleteCount(m)
	return #planMod.toErase(m.state)
end

-- The plan's stops as the stops tab counts them: { have (in the game, as
-- they are), add, move, delete, total (have + add + move) }.
function model.planCounts(m)
	local have = 0
	for _, s in ipairs(m.state.stops) do
		if not planMod.comes(s) and not s.excluded then have = have + 1 end
	end
	local c = { have = have, add = model.toPlaceCount(m), move = model.toMoveCount(m), delete = model.toDeleteCount(m) }
	c.total = c.have + c.add + c.move
	return c
end

-- Where the hub is: {x, y, name, group, busReady} (group = station group
-- that buses stop at, when known). A station hub also has mx, my: where
-- the map draws it (geometry.markAt); x, y are what the window works with.
function model.hub(m)
	local h = m.state.hub
	if h and h.kind == "stop" then
		local s = planMod.stop(m.state, h.id)
		-- cx, cy: the stop's mark (geometry.markAt), so its name and the
		-- legs drawn meet it
		if s then return { x = s.x, y = s.y, cx = s.cx, cy = s.cy, name = s.name, group = s.entity, busReady = true,
			stopId = s.id, terminal = s.terminal == true or nil, tramOnly = s.tramOnly } end
	elseif h and h.kind == "cand" then
		for _, c in ipairs(m.snap.hubs) do
			if c.id == h.id then
				return { x = c.x, y = c.y, mx = c.mx, my = c.my, name = c.name, group = c.busReady and c.id or nil,
					busReady = c.busReady, candId = c.id, tramReady = c.tramReady, tramUpgrade = c.tramUpgrade,
					tramNoRebuild = c.tramNoRebuild, tramWired = c.tramWired }
			end
		end
	end
	return { x = m.snap.shape.x, y = m.snap.shape.y, name = m.snap.name, busReady = false }
end

------------------------------------------------------------------------
-- the ways of a group's lines on the roads
------------------------------------------------------------------------

-- Which streets each kind of vehicle may use (roads.graph's accept). A
-- tram group takes the streets a bus may take: its track is laid where its
-- lines run, so a street without track yet is one
-- it can have.
model.MODES = {
	bus = function(e) return e.road ~= false end,
	tram = function(e) return e.road ~= false end,
}
-- roads.graph's opts per kind: a bus may drive along a construction's
-- street (nothing is laid on its ways); a tram's ways and track keep off
-- them (BHP-12: re-laying one asserts in the game).
model.GRAPH = { bus = { throughCon = true }, tram = nil }

-- The streets as the map draws them (m.roads, geometry.roadTrails), worked
-- out when they are read, not on a draw; roadsMs: what it took (nil: no
-- clock), for the e2e's state.
function model.roadLines(m, streets)
	local watch = read.stopwatch and read.stopwatch() or function() return nil end
	m.roads = geometry.roadTrails(streets)
	m.roadsMs = watch()
end

-- The streets by edge id, for the track of the tram groups.
function model.indexStreets(m)
	m.streetById = {}
	for _, e in ipairs(m.snap and m.snap.streets or {}) do
		if e.id ~= nil then m.streetById[e.id] = e end
	end
	m.streetsRev = (m.streetsRev or 0) + 1
end

-- Whether a read of the streets is the one the window works with: the same
-- edges (by id) with the same values in every field the read gives (nodes,
-- ends, free, lanes, track, construction, hubArea), and the same circles
-- read. The routers, the ways, the track, the base game's answers and the
-- lane graph are all made from those fields, so with them the same nothing
-- made from them is out of date. Pure Lua.
function model.sameStreets(oldStreets, oldAreas, streets, areas)
	if type(oldStreets) ~= "table" or type(streets) ~= "table" then return false end
	if oldStreets == streets then return true end
	if #oldStreets ~= #streets then return false end
	local byId = {}
	for _, e in ipairs(oldStreets) do
		if type(e) ~= "table" or e.id == nil or byId[e.id] ~= nil then return false end
		byId[e.id] = e
	end
	for _, e in ipairs(streets) do
		local o = type(e) == "table" and e.id ~= nil and byId[e.id] or nil
		if o == nil then return false end
		byId[e.id] = nil
		for k, v in pairs(e) do
			if o[k] ~= v or type(v) == "table" then return false end
		end
		for k in pairs(o) do
			if e[k] == nil then return false end
		end
	end
	-- (an empty list of circles keeps the one before, as reloadStreets does)
	if type(areas) == "table" and #areas > 0 then
		if type(oldAreas) ~= "table" or #oldAreas ~= #areas then return false end
		for i, a in ipairs(areas) do
			local o = oldAreas[i]
			if type(a) ~= "table" or type(o) ~= "table" then return false end
			for k, v in pairs(a) do
				if o[k] ~= v then return false end
			end
			for k in pairs(o) do
				if a[k] == nil then return false end
			end
		end
	end
	return true
end

-- The streets read again (after the build placed stops and laid track:
-- each lays a street again as a new edge). The ways and the track are
-- worked out again from them. ifChanged: when the read is the same as the
-- streets the window has (model.sameStreets), nothing is dropped: the ways
-- and the other lines' ways searched on them stay (+ and 入れ替え with
-- nothing laid asked them all again before). Without it they are read
-- again whatever they are, for the callers that know the game changed
-- something (a stop placed, a station rebuilt: its own lanes are not in
-- the streets' fields; a path problem of the game's).
-- why: who asked, for the record. Returns whether the streets were taken.
-- Main thread only.
function model.reloadStreets(m, why, ifChanged)
	local watch = read.stopwatch and read.stopwatch() or function() return nil end
	local function note(n, same)
		local ms = watch()
		pcall(trace.add, "streets.reload", { why = why or "?", ms = type(ms) == "number" and math.floor(ms * 10 + 0.5) / 10
			or nil, streets = n, same = same, ifChanged = ifChanged or nil }, { level = "info" })
	end
	-- the town's and those around its hub candidates, as at open (BHP-22):
	-- a hub off the town's circle keeps its way to the roads; and those
	-- around the tram depots read last (m.depots) past the town's read, so
	-- the way to a depot built since is on the streets too (spec 11.22); and
	-- those of the tram-only stops past the town's read
	local streets, areas = read.townStreets(m.snap.shape, m.snap.hubs, m.depots, m.snap.stops)
	-- a read that came back empty (findEntitiesInCircle failing gives {})
	-- is no town without streets: taken as it is, the candidates went too,
	-- and the options worked out from them placed no new stop, so the next
	-- option pressed or the replan dropped every stop to place. The streets
	-- read before stay, as with no read (warn: the
	-- planner goes on with them)
	-- (the town's circle's streets: the hubs' and the depots' circles alone
	-- give no candidate either, hubArea)
	local townN = 0
	for _, e in ipairs(type(streets) == "table" and streets or {}) do
		if type(e) == "table" and not e.hubArea then townN = townN + 1 end
	end
	if townN == 0 then
		read.log("reload", "streets not read again (" .. (type(streets) == "table" and "the read came back empty"
			or "no read") .. "): the planner goes on with the " .. #(m.snap.streets or {}) .. " streets read before",
			"warn", { what = "the town's streets read again", got = type(streets) == "table" and 0 or tostring(streets),
			kept = #(m.snap.streets or {}) })
		return false
	end
	-- whether a depot reaches the lines (model.askDepots) is asked again too:
	-- a station the trams pass through is in no street's fields
	m.depotAskStale = true
	if ifChanged and model.sameStreets(m.snap.streets, m.snap.streetAreas, streets, areas) then
		-- (a lane graph wanted since the last read is read by the next
		-- search of the ways, model.prepareWays, as with no read here)
		note(#streets, true)
		return false
	end
	m.snap.streets = streets
	if type(areas) == "table" and #areas > 0 then m.snap.streetAreas = areas end
	model.roadLines(m, streets)
	m.router = nil
	m.routers = {}
	m.routes = {}
	m.track = nil
	-- the base game's ways on the streets as they were: a street laid
	-- again is a new edge, and track laid since opens new TRAM ways
	m.vlines = {}
	m.otherVlines = {}
	m.vrev = (m.vrev or 0) + 1
	model.indexStreets(m)
	-- the placement options' candidates on the streets read now: the next
	-- working out of the options (refreshOptions, its key has candRev)
	-- puts no new stop on a street that went
	m.candidates = model.freeCandidates(streets)
	m.candRev = (m.candRev or 0) + 1
	-- a stop to place whose street went is placed again by the options
	-- (model.replanLost, spec 3.3 2026-12-12), at the next live read: not
	-- here, as a build's and a purchase's steps read the streets again
	-- between their own
	m.replanDue = "streets"
	-- the lane graph on the streets read now (spec 5.7 1: read again with
	-- the streets)
	model.readLanes(m, "streets")
	note(#streets, false)
	return true
end

------------------------------------------------------------------------
-- the lane graph (spec 5.7 1, 11.36; lanes.lua)
------------------------------------------------------------------------
local lanesMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/lanes.lua"

-- A read of the lanes this slow (ms) or slower is one info line (spec 5.7
-- 1: 200 ms [仮]; a town of 222 streets read in
-- 47..102 ms).
model.LANES_SLOW_MS = 200

-- Whether a group's ways are BHP's: a group whose route is カスタム, a bus
-- group's or a tram group's (spec 1 【補った点 1】, 11.44, 11.51; plan.
-- routeUsed: a tram group with no tram lines is カスタム).
-- The build puts BHP's waypoints and platforms on its lines.
function model.bhpRoute(g)
	return type(g) == "table" and planMod.routeUsed(g).mode == weights.BHP
end

-- Whether a group's ways are worked out and drawn as BHP's now: a group of
-- model.bhpRoute but for a built, unchanged tram group without the mark
-- (g.routeMark, spec 4.3: its line was made by hand, or by a build of
-- before 11.44), which keeps its game line's way until it is changed (spec
-- 3.3 【補った点 13】: BHP put no waypoint on it, so its own search would
-- draw a way no tram runs).
function model.ownWays(m, g)
	if not model.bhpRoute(g) then return false end
	return not (planMod.mode(g) == "tram" and g.routeMark ~= true and type(m) == "table"
		and planMod.status(m.state, g) == "built")
end

-- Whether a tram group's line is one BHP made by its own way, built and not
-- changed since: what is told of the line then comes from the game's way
-- (model.lineTramLegs), not from the way drawn.
local function markedLine(m, g)
	return planMod.mode(g) == "tram" and g.routeMark == true and planMod.status(m.state, g) == "built"
end

-- Whether a tram group is on 標準 (spec 3.9, 11.51): its ways are the
-- game's TRAM search's, its build lays no track on them and puts no
-- waypoint of BHP's.
local function standardTram(g)
	return planMod.mode(g) == "tram" and not model.bhpRoute(g)
end
model.standardTram = standardTram

-- A tram group on 標準 the build would make (changed, spec 4.5 11.51): no
-- track on its ways, no place to turn back looked for. A built one keeps
-- the ways of before (+ and 入れ替え, 5.6 as it was).
local function standardBuild(m, g)
	return standardTram(g) and planMod.status(m.state, g) ~= "built"
end

-- Whether the plan has a group whose ways are BHP's (model.bhpRoute): with
-- none the lanes are not read (spec 5.7 1, the weight of the window as
-- before).
function model.lanesWanted(m)
	for _, g in ipairs(m and m.state and m.state.groups or {}) do
		if model.bhpRoute(g) then return true end
	end
	return false
end

-- The station groups the lane graph reads for the hubs (laneRequest): the
-- plan's hub when it is a terminal buses stop at, then the own first stop
-- (model.groupHub, g.start) of each BHP group whose line starts at
-- another terminal (its platforms were in no
-- lane). Each once, in that order.
local function hubStations(m)
	local out, seen = {}, {}
	local function add(hub)
		hub = hub or {}
		if ((hub.candId ~= nil and hub.busReady) or hub.terminal) and type(hub.group) == "number" and not seen[hub.group] then
			seen[hub.group] = true
			out[#out + 1] = hub.group
		end
	end
	if not (m.state and m.snap) then return out end
	add(model.hub(m))
	for _, g in ipairs(m.state.groups or {}) do
		if type(g.start) == "table" and model.bhpRoute(g) then add(model.groupHub(m, g)) end
	end
	return out
end

-- Whether the plan has a tram group: the lanes are then read with the
-- trams' too (game_read.readLanes' trams), else as before.
local function tramsWanted(m)
	for _, g in ipairs(m and m.state and m.state.groups or {}) do
		if planMod.mode(g) == "tram" then return true end
	end
	return false
end

-- What a read of the lane graph is of: the reading of the streets
-- (m.streetsRev), the hubs' stations (hubStations) and whether the trams'
-- lanes are in it.
function model.lanesToken(m)
	return tostring(m.streetsRev or 0) .. ":" .. table.concat(hubStations(m), ",") .. (tramsWanted(m) and ":tram" or "")
end

-- Whether the lane graph is to be read again for the next search of the
-- ways (model.prepareWays): none read, of other streets, or a hub station
-- now wanted not in the last read (the first switch to BHP, an Undo back
-- to it, a hub made a terminal), or the first tram group since a read
-- without the trams' lanes; a hub made a street stop reads nothing.
-- Not again for what a read already tried (m.lanesTried).
function model.lanesStale(m)
	if m.lanesTried == model.lanesToken(m) then return false end
	if m.lanes == nil or m.lanesRev ~= m.streetsRev then return true end
	if tramsWanted(m) and m.lanesTrams ~= true then return true end
	local had = {}
	for _, s in ipairs(m.lanesHubs or {}) do had[s] = true end
	for _, s in ipairs(hubStations(m)) do
		if not had[s] then return true end
	end
	return false
end

-- What the lane graph is read of (game_read.readLanes' req): the streets
-- read (m.snap.streets' ids) and the junctions at their ends, and the
-- station groups whose stations' lanes go in: the hub's when it is a
-- terminal buses stop at, and every terminal stop of the plan (spec 5.7 1),
-- whatever its group: a terminal is a few lanes, and a
-- stop moved into a BHP group later is in the graph read already
-- [補った点]. Each id once: the hub's, then the terminals of the groups
-- whose ways are BHP's, then the rest (game_read.LANE_SEARCHES may stop
-- the search for the parts of the last ones).
local function laneRequest(m)
	local req = { streets = {}, nodes = {}, stations = {}, trams = tramsWanted(m) or nil }
	local seenN, seenS = {}, {}
	for _, e in ipairs(m.snap and m.snap.streets or {}) do
		if type(e.id) == "number" then req.streets[#req.streets + 1] = e.id end
		for _, n in ipairs({ e.node0, e.node1 }) do
			if type(n) == "number" and not seenN[n] then
				seenN[n] = true
				req.nodes[#req.nodes + 1] = n
			end
		end
	end
	local function station(g)
		if type(g) == "number" and not seenS[g] then
			seenS[g] = true
			req.stations[#req.stations + 1] = g
		end
	end
	for _, s in ipairs(hubStations(m)) do station(s) end
	for _, first in ipairs({ true, false }) do
		for _, s in ipairs(m.state and m.state.stops or {}) do
			if s.terminal and not s.excluded then
				local bhp = model.bhpRoute(planMod.group(m.state, s.group))
				if bhp == first then station(s.entity) end
			end
		end
	end
	return req
end

-- Reads the lane graph (m.lanes, lanes.build) when the plan has a group
-- whose ways are BHP's (model.lanesWanted): at the open and with the
-- streets read again (model.reloadStreets), why = "open" / "streets".
-- With none it reads nothing, and a graph of the streets before is
-- dropped (it is no more theirs). m.lanesStat (the e2e's state.lanes):
-- reads (how many reads), ms (the last read's), town, why, rev (the
-- streets' reading it is of, m.streetsRev), the counts (lanes.summary),
-- searches, capped (the searches for the stations' parts stopped at
-- game_read.LANE_SEARCHES), failed (entities whose TRANSPORT_NETWORK did not read) and
-- firstFailed, skipped (why the last call read nothing). One info line
-- past LANES_SLOW_MS, one warn for the entities not read (their count and
-- the first id), one record entry each read (lanes.read). Main thread.
-- Returns whether it read.
function model.readLanes(m, why)
	local st = m.lanesStat or { reads = 0 }
	m.lanesStat = st
	if not model.lanesWanted(m) then
		if m.lanes ~= nil and m.lanesRev ~= m.streetsRev then m.lanes, m.lanesRaw = nil, nil end
		st.skipped = "no group of BHP's own ways"
		return false
	end
	-- what this read is of (model.lanesToken): tried once, so a read that
	-- fails is not asked again every refresh (model.prepareWays)
	local token = model.lanesToken(m)
	m.lanesTried = token
	if not read.readLanes then
		st.skipped = "read.readLanes is not there"
		return false
	end
	local watch = read.stopwatch and read.stopwatch() or function() return nil end
	local ok, r = pcall(function() return read.readLanes(laneRequest(m)) end)
	if not ok then
		read.log("lanesread", "the lanes not read: " .. tostring(r), "warn", { what = "reading the lane graph",
			town = m.town, got = tostring(r) })
		st.skipped = "failed"
		return false
	end
	local g = lanesMod.build(r)
	local ms = watch()
	m.lanes, m.lanesRev, m.lanesFor, m.lanesHubs = g, m.streetsRev, token, hubStations(m)
	-- the read itself: the ways kept over opens (model.keptTown) are
	-- used again only on a read the same as the one they were searched on
	m.lanesRead = r
	-- (the trams' graph is made from the same read when one is asked,
	-- model.tramGraph; nothing of it is kept for a plan of buses alone)
	m.lanesTrams = tramsWanted(m)
	m.lanesRaw = m.lanesTrams and type(r) == "table" and r or nil
	st.tramWhy = m.lanesTrams and type(r) == "table" and r.tramWhy or nil
	st.reads = (st.reads or 0) + 1
	st.ms = type(ms) == "number" and math.floor(ms * 10 + 0.5) / 10 or nil
	st.town, st.why, st.rev, st.skipped = m.town, why, m.streetsRev, nil
	local failed = type(r) == "table" and type(r.failed) == "table" and r.failed or {}
	st.failed, st.firstFailed = #failed, failed[1]
	st.searches = type(r) == "table" and r.searches or nil
	st.capped = type(r) == "table" and r.capped == true or nil
	st.readWhy = type(r) == "table" and r.why or nil
	for k, v in pairs(lanesMod.summary(g)) do st[k] = v end
	if #failed > 0 then
		read.log("lanesfailed", string.format("lanes: %d entities' TRANSPORT_NETWORK not read (first %s)", #failed,
			tostring(failed[1])), "warn", { what = "reading the lane graph", town = m.town, n = #failed,
			first = failed[1] })
	end
	if st.ms and st.ms >= model.LANES_SLOW_MS then
		read.log("lanesslow", string.format("lanes slow: %d lanes, %d nodes, %d streets in %.1f ms (%s)", st.edges,
			st.nodes, st.streets, st.ms, tostring(why)), "info", { town = m.town, edges = st.edges, nodes = st.nodes,
			ms = st.ms }, true)
	end
	pcall(trace.add, "lanes.read", { town = m.town, why = why, ms = st.ms, edges = st.edges, nodes = st.nodes,
		streets = st.streets, junctions = st.junctions, stations = st.stations, parts = st.parts,
		failed = st.failed, searches = st.searches, capped = st.capped }, { level = "info" })
	return true
end

-- The e2e's state.lanes (spec 8): m.lanesStat and whether the graph is of
-- the streets read now (current); nil before the first call.
function model.lanesState(m)
	local st = m.lanesStat
	if type(st) ~= "table" then return nil end
	local out = {}
	for k, v in pairs(st) do out[k] = v end
	out.current = m.lanes ~= nil and m.lanesRev == m.streetsRev
	local t = model.tramGraph(m)
	if t then
		out.tram = { edges = #t.edges }
		for k, v in pairs(t.tram or {}) do out.tram[k] = v end
	end
	return out
end

-- The hub's station group when BHP is to give it tram track at the build
-- (spec 5.6): its road lanes stand in for the trams' until then (lanes.
-- tramGraph's predict, spec 5.7 7 (e)). nil else.
local function hubPredicted(m)
	if not (m.state and m.snap) or not model.hubNoTram(m) then return nil end
	local hub = model.hub(m)
	if hub.tramUpgrade ~= true or model.hubTrackFailed(m) then return nil end
	return hub.group
end

-- The graph the tram groups' ways are searched on (lanes.tramGraph, spec
-- 5.7 7), from the last read of the lanes; nil when that is not of the
-- streets read now, or could not tell the trams' lanes (readLanes' why,
-- tramWhy) or read no entity at all: a leg is then missed for the read
-- (noGraph), not for a way the town lacks. Made once a read and a state of
-- the hub. Pure Lua.
function model.tramGraph(m)
	if type(m) ~= "table" or m.lanesRaw == nil or m.lanesRev ~= m.streetsRev then return nil end
	local raw = m.lanesRaw
	if raw.trams ~= true or type(raw.entities) ~= "table" or #raw.entities == 0 then return nil end
	local hub = hubPredicted(m)
	local kept = m.tramLanes
	if kept and kept.raw == m.lanesRaw and kept.hub == hub then return kept.graph end
	local streets = m.snap and m.snap.streets or {}
	local g = lanesMod.tramGraph(m.lanesRaw, { streets = streets, left = track.townLeft(streets),
		predict = hub ~= nil and { [hub] = true } or nil })
	m.tramLanes = { raw = m.lanesRaw, hub = hub, graph = g }
	return g
end

local builtOrder

local function straight(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

-- What the key of a group's ways is made of: its kind, the hub, its stops
-- with their places, and its hand order. The same key, the same ways.
-- The order a group built as planned was built with (game_build keeps it):
-- the roads may have changed since, and the window must show what runs.
-- nil for a group with a hand order (that is the built one) or one that is
-- new or changed.
builtOrder = function(m, g)
	if g.order ~= nil or type(g.builtOrder) ~= "table" then return nil end
	-- (waypoints removed only: the order is the built one still)
	if not planMod.routeBuilt(m.state, g) then return nil end
	return g.builtOrder
end

local function routeKey(m, g, hub, stops)
	local parts = { g.kind, string.format("%.1f,%.1f", hub.x, hub.y) }
	-- where the hub's mark is drawn: the legs drawn start there
	local hx, hy = geometry.markAt(hub)
	parts[#parts + 1] = string.format("mark %.1f,%.1f", hx or 0, hy or 0)
	-- a stop's mark too (cx, cy): the legs drawn end there
	for _, s in ipairs(stops) do
		local sx, sy = geometry.markAt(s)
		parts[#parts + 1] = string.format("%s@%.1f,%.1f@%.1f,%.1f", s.id, s.x, s.y, sx or 0, sy or 0)
	end
	parts[#parts + 1] = g.mode or "bus"
	parts[#parts + 1] = g.noHub and "nohub" or "hub"
	parts[#parts + 1] = type(g.order) == "table" and ("hand:" .. table.concat(g.order, ",")) or "auto"
	local built = builtOrder(m, g)
	if built then parts[#parts + 1] = "built:" .. table.concat(built, ",") end
	-- the way an automatic loop runs (the player's setting, spec 11.90);
	-- nothing for clockwise, nor for a group whose order it does not set
	if not built and type(g.order) ~= "table" and g.kind == "loop1" and settings.turn() == "ccw" then parts[#parts + 1] = "ccw" end
	-- and by its cost (model.settleWay): worked out again with each answer
	local turned = type(m.waySerial) == "table" and model.wayChosen(m, g) and m.waySerial[g.id] or nil
	if turned then parts[#parts + 1] = "way:" .. tostring(turned) end
	-- a built line's terminals (and waypoints) as the game has them now
	-- (m.lineTerms, spec 11.47 R3): its ways are asked again by a new key
	-- (model.gameKey), and what is kept here is worked out again with them
	for k, line in ipairs(type(m.lineTerms) == "table" and g.lines or {}) do
		local t = model.builtLine(m, g, k) ~= nil and m.lineTerms[line] or nil
		if type(t) == "table" then parts[#parts + 1] = "lt" .. k .. ":" .. tostring(t.terms) .. "/" .. tostring(t.wps) end
	end
	-- how the lines' platforms are picked (platforms.choice, spec 5.8):
	-- switched, model.lineKey asks the ways again under the new choice's
	-- key, and what is kept here must be worked out again to take them
	-- (BHP-104: the old choice's ways stayed until the planner was
	-- opened again)
	parts[#parts + 1] = "pc:" .. tostring(platformsMod.choice())
	-- a group whose ways are BHP's: its weights, the bus's top speed and the
	-- lane graph read (model.bhpToken), so a change of any is worked out
	-- again; a Vanilla group's key is as it was
	local bhp = model.bhpToken(m, g)
	if bhp then
		parts[#parts + 1] = bhp
		-- its automatic order weighed by BHP's costs once they are worked
		-- out (model.bhpOrderCosts: the order is worked out again then).
		-- Also a table with no costs (no lane graph): the order by the
		-- metres worked out while it was to come was not recorded
		-- (model.bhpOrderPending), so it is worked out again once it is
		-- tried (BHP-113)
		local ot = model.bhpOrderTried(m, g, hub, stops)
		if ot then parts[#parts + 1] = "order:" .. tostring(ot.serial) end
	end
	return table.concat(parts, "|")
end

-- The ways of a group, worked out once per key (see routeKey) and kept in
-- m.routes:
--   orders: route.orders' form ({ order } or { forward, backward })
--   lengths: metres of one round of each line (road metres, route.DETOUR
--     times the straight line for a leg with no way)
--   draw: the first line's legs to draw, { {points, road = true|false,
--     sides (per piece: the side of the street its lane is on, 1 left, -1
--     right, nil not known; the base game's ways only)} }:
--     the loop hub -> stops -> hub, the out-and-back hub -> its end
--   noRoad: { [stop id] = true } for stops with a leg that has no way on
--     the roads; hubNoRoad: the hub has one; hubOff: the hub is on no
--     street (roads.snap finds none within SNAP_HUB): its legs have no way
--     because of the hub, so they mark no stop (a stop is marked when it
--     is on no street itself or a leg without the hub has no way), and the
--     group's note names the hub (BHP-22). A tram group on 標準: its
--     legs with source "none" (no track) count in neither (spec 11.52 6)
--   tooFar: { [stop id] = true } for the tram-only stops with such a leg
--     whose streets were not read (roads.pointRead): whether they are
--     joined is not known, so they and the leg's other end are in no noRoad
--   waitLegs: legs between a tram-only stop and a hub still to place, how
--     many: no way yet and nothing wrong (drawn as a pending one)
--   noTrackLegs: those legs of a tram group on 標準, how many (its
--     section's BHP_NOTRACK_STD)
--   hand: the group has a hand order
--   legs: per line, every leg as the line runs it (route.lineStops, back
--     to its start): { from, to (stop ids, "hub"), source = "vanilla"
--     (the base game's search, model.prepareWays; a tram's with TRAM
--     alone), "bhp" (BHP's own, model.searchBhp), "none" (no way found),
--     "self" (the planner's own search: the base game could not be asked,
--     or a stop gave no vehicle node), "pending" (not asked yet: drawn
--     straight, no note),
--     w = the way (roads.stepsWay's form) or false, ms }
--   pending: a leg is still to be asked
-- A redraw asks again and gets the kept answer; only a change of the group
-- (or the hub) works anything out. What is kept holds stop ids, not the
-- stops: Undo and Redo put copies of the stops in the plan, and the build
-- writes where a placed stop ended up into the plan's own stop.
-- The record of a loop's automatic order (BHP-112:
-- a debug log to follow the algorithm's choice by):
-- one debug entry "route.order" when the group's order (or how it was
-- chosen) is not the one worked out last for it in this window, or when
-- 「おすすめの順に並べ直す」 was pressed (model.autoOrder) — not at each
-- reread, which works the same order out again, and not the first one of
-- a group in a window (opening the planner would write one per loop; the
-- order then is paths' orderEval). ev: route.evalRecord's; orderBy: "bhp"
-- (BHP's costs) or nil (the streets' metres). The entry: group, kind, why
-- ("changed", "reorder"), was (the order worked out before: method:ids),
-- orderBy and the record's fields (dir: how the way it runs was set; ms:
-- the count's real time). Returns whether it wrote one. A BHP group's
-- order by the metres while its costs are still to come is not given
-- here (routeInfo, BHP-113), nor a loop's one way while the other way
-- round is still to be searched (model.wayOf). ways: the two ways round.
function model.noteOrder(m, g, ev, orderBy)
	if type(m) ~= "table" or type(g) ~= "table" or type(ev) ~= "table" then return false end
	m.orderSeen = m.orderSeen or {}
	local sig = tostring(ev.method) .. ":" .. tostring(ev.order)
	local was = m.orderSeen[g.id]
	local forced = m.orderForce and m.orderForce[g.id]
	m.orderSeen[g.id] = sig
	if forced then m.orderForce[g.id] = nil end
	if not forced and (was == nil or was == sig) then return false end
	local why = forced and "reorder" or "changed"
	pcall(trace.add, "route.order", { group = g.id, kind = g.kind, why = why, was = was, orderBy = orderBy,
		method = ev.method, n = ev.n, count = ev.count, order = ev.order, cost = ev.cost, est = ev.est,
		dir = ev.dir, dirWhy = ev.dirWhy, flat = ev.flat, ms = ev.ms, ways = ev.ways,
		top = ev.top, pairs = ev.pairs }, { level = "debug" })
	return true
end

-- Whether the planner's own search of the streets has no say on a leg from a
-- to b: an end only trams stop at. Such a stop is on none of the streets
-- that search knows (model.MODES), so it would take another one passing over
-- or beside it and lay track there.
local function selfBlind(a, b)
	return a.tramOnly == true or b.tramOnly == true
end

local compute
function model.routeInfo(m, g)
	m.routes = m.routes or {}
	local hub = model.groupHub(m, g)
	-- the placed stops only: the lines tab works with the stops in the game
	-- (a stop still to place is the stops tab's)
	local stops = planMod.placedGroupStops(m.state, g.id)
	local key = routeKey(m, g, hub, stops)
	local kept = m.routes[g.id]
	-- a way the base game's search had not given yet (pending) is there
	-- once model.prepareWays has asked (vrev went up)
	if kept and kept.key == key and (kept.pending or kept.wayPending) and kept.vrev ~= (m.vrev or 0) then kept = nil end
	if not (kept and kept.key == key) then
		kept = compute(m, g, hub, stops, key)
		m.routes[g.id] = kept
	end
	local byId = {}
	for _, s in ipairs(stops) do byId[s.id] = s end
	local orders = {}
	for k, ids in ipairs(kept.orderIds) do
		local list = {}
		for _, id in ipairs(ids) do
			if byId[id] then list[#list + 1] = byId[id] end
		end
		orders[k] = list
	end
	-- the order whose other way round is still to be searched (model.
	-- wayToSettle)
	local wayAsked = nil
	if kept.wayPending then
		wayAsked = {}
		for _, id in ipairs(kept.wayAsked) do wayAsked[#wayAsked + 1] = byId[id] end
	end
	return { wayPending = kept.wayPending, wayHeld = kept.wayHeld, wayAsked = wayAsked,
		orders = orders, lengths = kept.lengths, draw = kept.draw, noRoad = kept.noRoad,
		hubNoRoad = kept.hubNoRoad, hubOff = kept.hubOff, hand = kept.hand, ways = kept.ways,
		tooFar = kept.tooFar, waitLegs = kept.waitLegs or 0,
		noWayLegs = kept.noWayLegs, noTrackLegs = kept.noTrackLegs or 0, legs = kept.legs, pending = kept.pending == true, orderBy = kept.orderBy,
		-- how a loop's automatic order was chosen (route.evalRecord; nil
		-- for an out-and-back and a fixed order)
		orderEval = kept.orderEval,
		-- each line's platforms' record (the e2e's paths, spec 5.8;
		-- BHP-103: it was worked out and kept, not handed on)
		platformChoice = kept.platformChoice }
end

-- Whether the tram groups' lines start at a station trams cannot stop at:
-- a station the buses stop at is the lines' first stop (game_build), and a
-- bus station without tram track takes no trams (read.takesTrams). A
-- stop hub is a street stop: trams stop there once the street has track.
function model.hubNoTram(m)
	local hub = model.hub(m)
	return hub.candId ~= nil and hub.busReady == true and hub.tramReady == false
end

-- The track a build or + gives the hub (game_build.hubTrack): "plain" or
-- "electric", nil when it needs none or cannot be given it that way
-- (read.tramTrackConstruction). A bus station without tram track gets the
-- track the build lays (model.trackWanted, as on the streets). One trams
-- stop at already, with tram track but no catenary, is rebuilt "Electric"
-- only for a tram consist chosen that needs it (spec 5.6, 11.12):
-- by the build and by + and 入れ替え alike; from 1910
-- with a consist that runs without it, it is left as it is (the trams
-- stop there; a rebuild of a station in use is not risked for nothing).
function model.hubUpgrade(m)
	local hub = model.hub(m)
	if hub.candId == nil or hub.busReady ~= true or hub.tramUpgrade ~= true then return nil end
	if hub.tramReady == false then return model.trackWanted(m) end
	if hub.tramReady == true and hub.tramWired == false and model.consistWire(m) then return "electric" end
	return nil
end

-- What giving the hub tram track left (game_build.hubTrack's answer as
-- build.run keeps it): the hub read as taking trams when the game took it
-- (the window reads the stations again later), the failure kept for the
-- group's list and the e2e.
function model.hubTrackDone(m, r)
	local hub = model.hub(m)
	m.hubTrackRun = { hub = hub.candId, ok = r.ok, why = r.why, cost = r.cost, want = r.want, upgrade = r.upgrade }
	if r.ok then
		for _, c in ipairs(m.snap.hubs or {}) do
			if c.id == hub.candId then
				c.tramReady = true
				if r.want == "electric" then c.tramWired = true end
			end
		end
	end
end

-- The sentence for the hub's track: laid (with its cost); a station the
-- planner does not rebuild (read.HUB_REBUILD off) takes no trams, so a
-- street stop should be the hub; a station that cannot be given it takes
-- no trams; else the game's reason why it was not laid. nil when nothing
-- was done.
function model.hubTrackText(m, r)
	if not r or (r.ok and r.why ~= nil) then return nil end
	local name = model.hub(m).name
	if r.ok then return T("BHP_HUB_TRACK_LAID", { name = name, cost = model.costParen(r.cost) }) end
	if r.why == "norebuild" then return T("BHP_HUB_NOTRAM_STOP", { name = name }) end
	if r.why == "noparam" or r.why == "nostation" then return T("BHP_HUB_NOTRAM", { name = name }) end
	local why = (r.why == "refused" or r.why == "proposal") and T("BHP_HUB_TRACK_WHY_" .. r.why:upper()) or tostring(r.why)
	return T("BHP_HUB_TRACK_FAILED", { name = name, why = why })
end

-- Whether the last try at the hub's track failed (the list says trams
-- cannot stop there, not that the build will lay it).
function model.hubTrackFailed(m)
	local run = m.hubTrackRun
	return run ~= nil and run.ok == false and run.hub == model.hub(m).candId
end

-- Whether the hub's station keeps tram track without the catenary while
-- the tram consist chosen needs it (spec 5.6, 11.12): it cannot be rebuilt
-- (read.tramTrackConstruction found no Tram Track param), or the rebuild
-- of this hub failed and it still reads as without it (a run of another
-- hub, or one the station got the catenary since, does not count). Its
-- trams are not bought: the build's (model.wireBlock), + and 入れ替え's
-- (model.tramPrep).
function model.hubNoWire(m)
	local hub = model.hub(m)
	if hub.candId == nil or hub.busReady ~= true or hub.tramReady ~= true or hub.tramWired ~= false then return false end
	if not model.consistWire(m) then return false end
	if hub.tramUpgrade ~= true then return true end
	local run = m.hubTrackRun
	return run ~= nil and run.ok == false and run.upgrade == true and run.hub == hub.candId
end

------------------------------------------------------------------------
-- the tram groups' track
------------------------------------------------------------------------

-- The track the planner lays where it lays any (spec 5.6, 11.12): with the
-- catenary from 1910 (track.want), or before that when the tram consist
-- chosen needs it (the catenary is put up unasked where
-- it is needed and missing). A line row's buttons put the catenary on track
-- that has none only for such a consist (model.wireStreets), not by the year.
function model.trackWanted(m)
	if model.consistWire(m) then return "electric" end
	return track.want(m.year)
end

-- The town's tram depots (read.tramDepots), read again. depotsRev goes up
-- when the depots are not those read before (one built or pulled down), so
-- the track worked out with them is worked out again. Main thread only.
-- list: the depots already read (the snapshot's), taken as they are.
-- Returns whether they changed; when they did, the streets are to be read
-- again (model.reloadStreets) so a depot past the town's read has its own.
function model.refreshDepots(m, list)
	if type(list) ~= "table" then
		list = read.tramDepots and read.tramDepots(m.snap and m.snap.shape) or {}
	end
	local parts = {}
	for _, d in ipairs(list) do parts[#parts + 1] = tostring(d.id) end
	local key = table.concat(parts, ",")
	local changed = m.depotsKey ~= nil and m.depotsKey ~= key
	m.depots, m.depotsKey = list, key
	if changed then m.depotsRev = (m.depotsRev or 0) + 1 end
	return changed
end

-- The area whose streets were all read (read.streets reaches
-- STREET_EXTRA beyond the town's radius, and read.townStreets HUB_READ
-- around a hub off it and DEPOT_READ around a tram depot past it:
-- snap.streetAreas): at its rim a street seems to end
-- where the read stopped, so no end there is a place to turn back.
local function insideRead(m)
	local areas = m.snap and m.snap.streetAreas
	if type(areas) == "table" and #areas > 0 then
		return function(x, y) return roads.inAreas(areas, x, y) end
	end
	local sh = m.snap and m.snap.shape
	if type(sh) ~= "table" or type(sh.radius) ~= "number" then return nil end
	local R = sh.radius + (read.STREET_EXTRA or 200)
	return function(x, y) return (x - sh.x) ^ 2 + (y - sh.y) ^ 2 < R * R end
end

-- metres around a depot to find its way out on the streets when its own
-- streets do not say (roads.entryNodes)
model.DEPOT_SNAP = 80

-- Why a leg has no way of BHP's though nothing was found out of the streets
-- (model.searchBhp's missWhy): the lane graph or the costs not made.
model.UNREAD_WAY = { noGraph = true, noCosts = true }

-- The streets as a tram from a depot may take them (roads.graph): those the
-- tram groups' lines may be laid on, and those with track no car takes or of
-- a construction, which it runs along as they are. Kept while the streets
-- are the same.
function inner.depotGraph(m)
	local streets = m.snap and m.snap.streets or {}
	local kept = m.depotRoads
	if not (kept and kept.streets == streets and kept.rev == m.streetsRev) then
		kept = { streets = streets, rev = m.streetsRev, g = roads.graph(streets, function(e)
			return e.road ~= false or e.tram == true or track.satisfies(e.track or "none", "plain")
		end, { throughCon = true }) }
		m.depotRoads = kept
	end
	return kept.g
end

-- The track a depot's tram can run on to reach a line: with the catenary
-- when the consist chosen needs it ("electric"), else any ("plain").
function inner.depotTrack(m)
	return model.consistWire(m) and "electric" or "plain"
end

-- The nodes each of the town's tram depots leaves by on the graph W
-- (depotGraph): { { id, nodes, all (from the depot's every node), near (only
-- a node of G within DEPOT_SNAP: see model.depotWay) } }. G nil: no near.
function inner.depotStarts(m, W, G)
	local starts = {}
	for _, d in ipairs(m.depots or {}) do
		local nodes, all, near = roads.entryNodes(W, d.nodes), nil, nil
		if #nodes == 0 then
			nodes, all = roads.entryNodes(W, d.all), true
			if #nodes == 0 and G then nodes, near = roads.entryNodes(G, nil, d.x, d.y, model.DEPOT_SNAP), true end
		end
		starts[#starts + 1] = { id = d.id, nodes = nodes, all = all, near = near }
	end
	return starts
end

-- The shortest way from one of starts (depotStarts) to targets over the
-- streets pass takes: { id, d, edges, by }, nil when none. which(start):
-- those to look from, nil: all.
function inner.nearestDepot(W, starts, targets, pass, by, which)
	local best = nil
	for _, st in ipairs(starts) do
		local w = (not which or which(st)) and roads.reachLine(W, st.nodes, targets, pass) or nil
		if w and (not best or w.d < best.d) then best = { id = st.id, d = w.d, edges = w.edges, by = by } end
	end
	return best
end

-- The streets with the track a depot's tram needs (depotTrack), and the
-- starts that are a depot's own: a node only near a depot does not say its
-- track is the depot's.
function inner.trackedPass(m)
	local need = inner.depotTrack(m)
	return function(e) return track.satisfies(e.track or "none", need) end
end
function inner.ownStart(st) return not st.near end

-- The way from a tram depot to a group's lines: { id, d, edges = the street
-- ids to have track, by }, or nil when no depot has one. by:
--   "path", "track": a depot reaches the lines already, by the base game's
--     search (reach, model.askDepots) or along the streets with track; no
--     street gets new track then, however short a way without it would be.
--     edges: the streets of that way that may still get the catenary. A
--     way read tells before the game's search, which is not asked then
--   "lay": over the streets a car may take, the shortest; edges: those of
--     them. Track no car takes and a construction's own is run along as it
--     is, never laid on, and only when it has what the consist needs
-- A depot leaves by its own streets' nodes. Only one whose own streets meet
-- no street of the town's or trams' at all is taken to leave at the node
-- nearest to it within DEPOT_SNAP: beside one with track of its own that
-- would be another street, and track would be laid from there.
--   G: the trams' streets (roads.graph); targets: the lines' street ids (a
--   set); tried: model.extras' depotTried, filled in
function model.depotWay(m, G, targets, reach, tried)
	local W = inner.depotGraph(m)
	local tracked = inner.trackedPass(m)
	local function layable(e) return e.road and not e.con end
	local starts = inner.depotStarts(m, W, G)
	for _, st in ipairs(starts) do tried[#tried + 1] = { id = st.id, entries = #st.nodes, all = st.all } end
	local best = inner.nearestDepot(W, starts, targets, tracked, "track", inner.ownStart)
	if not best and reach and reach.ok then
		-- (through a station, whose own track is in no street read: no way
		-- here, and nothing to lay. A depot whose own streets were not read
		-- is known to reach by now, so track near it is the way it takes,
		-- which may still want the catenary)
		best = inner.nearestDepot(W, starts, targets, tracked, "path", function(st) return st.near and st.id == reach.id end)
			or { id = reach.id, edges = {}, by = "path" }
	end
	best = best or inner.nearestDepot(W, starts, targets, function(e) return layable(e) or tracked(e) end, "lay")
	if best then
		local edges = {}
		for _, id in ipairs(best.edges) do
			local e = m.streetById and m.streetById[id]
			if e and e.road ~= false and e.con ~= true then edges[#edges + 1] = id end
		end
		best.edges = edges
	end
	return best
end

-- The street id lists of a group's lines the way to the depot goes to
-- (model.track): the ways drawn, but for a line BHP made by its own way
-- (markedLine) the game's way: the one drawn is worked out again and may
-- run on other streets than the line by now (spec 3.3 【補った点 31】), and
-- track to a street no tram of it uses is of no use (spec 5.6 【補った点 32】).
function inner.depotLineWays(m, g, info)
	if not (markedLine(m, g) and m.vanillaOn) then return info.ways end
	local out = {}
	for k = 1, #(info.legs or {}) do
		for _, lg in ipairs(model.lineTramLegs(m, g, k)) do
			if lg.w and lg.w.edges then out[#out + 1] = lg.w.edges end
		end
	end
	return out
end

-- The station groups a group's lines stop at now (the hub's when they stop
-- there and it is placed).
local function lineGroups(m, g)
	local out = {}
	for _, s in ipairs(planMod.placedGroupStops(m.state, g.id)) do out[#out + 1] = s.entity end
	if not g.noHub then out[#out + 1] = model.groupHub(m, g).group end
	return out
end

-- What an answer of model.askDepots is of: the streets and the depots read,
-- the track needed, the lines' streets and stops.
function inner.depotAskKey(m, lineWays, ents)
	local ids, stops, seen = {}, {}, {}
	for _, w in ipairs(lineWays or {}) do
		for _, id in ipairs(w) do
			if not seen[id] then seen[id], ids[#ids + 1] = true, tostring(id) end
		end
	end
	-- (once each: an out-and-back's line stops twice at its middle ones)
	local once = {}
	for _, e in pairs(ents) do
		if not once[e] then once[e], stops[#stops + 1] = true, tostring(e) end
	end
	table.sort(ids)
	table.sort(stops)
	return table.concat({ inner.depotTrack(m), tostring(m.streetsRev), tostring(m.depotsRev or 0), table.concat(ids, ","),
		table.concat(stops, ",") }, "|")
end

-- Whether one of the town's tram depots reaches a group's lines already, by
-- the base game's path search (read.tramPath) from the depot's network nodes
-- to the lines' stops (ents: their station groups) or to the track that meets
-- the lines' streets (lineWays), which may have none themselves yet: { ok,
-- id = the depot's, asks (how many searches), tracked }. It tells what the
-- streets read do not: a way through a station. Not asked (tracked) when
-- the track on them reaches the lines: most towns with trams cost no search.
-- ok nil when it was not or could not be asked. Main thread.
local function askGame(m, key, lineWays, ents)
	local wire = inner.depotTrack(m) == "electric"
	local ask = { key = key, asks = 0 }
	local from = {}
	for _, d in ipairs(m.depots or {}) do
		if type(d.net) == "table" and #d.net > 0 then from[#from + 1] = d end
	end
	if #from == 0 then return ask end
	local W, targets = inner.depotGraph(m), {}
	for _, w in ipairs(lineWays or {}) do
		for _, id in ipairs(w) do targets[id] = true end
	end
	if inner.nearestDepot(W, inner.depotStarts(m, W), targets, inner.trackedPass(m), "track") then
		ask.tracked = true
		return ask
	end
	local to = {}
	for _, e in pairs(ents) do
		for _, n in ipairs(read.stopNodes and read.stopNodes(e) or {}) do to[#to + 1] = n end
	end
	local at, seen = {}, {}
	for _, w in ipairs(lineWays or {}) do
		for _, id in ipairs(w) do
			local line = m.streetById and m.streetById[id]
			for _, node in ipairs(line and { line.node0, line.node1 } or {}) do
				for _, i in ipairs(not seen[node] and W.at[node] or {}) do
					local e = W.edges[i]
					if track.satisfies(e.track or "none", inner.depotTrack(m)) then at[#at + 1] = { edge = e.id, node = node } end
				end
				seen[node] = true
			end
		end
	end
	for _, n in ipairs(read.trackNodes and read.trackNodes(at, wire) or {}) do to[#to + 1] = n end
	-- no more than PATH_NODES an end at a time, as the other searches
	local max = read.PATH_NODES or 32
	for _, d in ipairs(from) do
		for i = 1, #to, max do
			local part = {}
			for j = i, math.min(#to, i + max - 1) do part[#part + 1] = to[j] end
			ask.asks = ask.asks + 1
			local found = read.tramPath(d.net, part, wire)
			if found then
				ask.ok, ask.id = true, d.id
				return ask
			elseif found == false then
				ask.ok = false
			end
		end
	end
	return ask
end

-- askGame's answer for a group, kept in m.depotAsk[g.id] for the map
-- (model.track reads it there, and only while its key is that of now). A new
-- one, of another key too (the same answer: what was drawn meanwhile was
-- worked out without any), makes the track worked out again (depotAskRev).
-- Returns the answer and whether it is new. Main thread.
function model.askDepots(m, g, lineWays, ents)
	local ask = askGame(m, inner.depotAskKey(m, lineWays, ents), lineWays, ents)
	m.depotAsk = m.depotAsk or {}
	local was = m.depotAsk[g.id]
	m.depotAsk[g.id] = ask
	local new = was == nil and ask.ok == true or was ~= nil and (was.key ~= ask.key or was.ok ~= ask.ok or was.id ~= ask.id)
	if new then m.depotAskRev = (m.depotAskRev or 0) + 1 end
	return ask, new
end

-- One line of how a group's depot is reached at a build or a + (depot:
-- model.extras', nil for none), again only when that changed: the build asks
-- its jobs more than once.
function inner.noteDepotWay(m, g, ex, ask)
	local d = ex.depot
	local by = d and d.by or ex.noDepot and "noDepot" or "none"
	-- (a build's own memory, so each build has its line)
	local told = type(m.tramPlans) == "table" and m.tramPlans or m
	told.depotTold = told.depotTold or {}
	local sig = by .. ":" .. tostring(d and d.id) .. ":" .. (d and table.concat(d.edges, ",") or "")
	if told.depotTold[g.id] == sig then return end
	told.depotTold[g.id] = sig
	read.log("depotway:" .. tostring(g.id), string.format("the way from the depot to tram group %s: %s (depot %s, %d streets, "
		.. "the game asked %d times)", tostring(g.id), by, tostring(d and d.id), d and #d.edges or 0, ask.asks), "info",
		{ what = "model.depotWay", group = g.id, by = by, depot = d and d.id, streets = d and #d.edges or 0, asks = ask.asks,
		reached = ask.ok, depots = #(m.depots or {}) }, true)
end

-- Asks model.askDepots for the tram groups whose answer is not of the
-- streets and lines now, all of them once the streets were read again
-- (m.depotAskStale). Returns whether an answer changed. Main thread.
function model.prepareDepots(m)
	local changed = false
	for _, g in ipairs(m.state.groups) do
		if planMod.mode(g) == "tram" and #(m.depots or {}) > 0 then
			local info = model.routeInfo(m, g)
			local lineWays, ents = inner.depotLineWays(m, g, info), lineGroups(m, g)
			local was = m.depotAsk and m.depotAsk[g.id]
			if #lineWays > 0 and (m.depotAskStale or not was or was.key ~= inner.depotAskKey(m, lineWays, ents)) then
				local _, new = model.askDepots(m, g, lineWays, ents)
				changed = changed or new
			end
		end
	end
	m.depotAskStale = nil
	return changed
end

-- The track a tram group needs besides its lines' streets
-- (track to the tram depot, and where an out-and-back turns back):
--   r: the tram router (roads.router); at: the hub's point { x, y, snap,
--     name, turn = false for a station the buses stop at, whose own streets
--     are where the trams turn [推測] }; order: the stops after the hub
--     (an out-and-back's way out); lineWays: the street id lists of its
--     lines' legs
--   legs: the first line's legs (model.routeInfo's) of a group whose ways
--     are BHP's own (model.ownWays, spec 5.6 11.44): where it turns back is
--     in its way already, on the streets its lines get track on, so no
--     place to turn back is looked for and no track laid for one; an end
--     is in missingTurns when the trams' graph had no way out of it. nil:
--     the search for a place, as before 11.44
-- Returns { ways = street id lists to lay, depot = model.depotWay's answer
-- (edges empty when it reaches the lines' streets already), noDepot (no tram depot in town), depotNoWay (none
-- reaches them), turns = { hub = , far = roads.turnaround's answer; for a
-- group that does not stop at the hub (noHub) "hub" is its first stop },
-- missingTurns = { {key, name, why} } (an end with no place to turn back
-- within roads.TURN_REACH; why "nosnap": the end is on no street of the
-- tram's graph, "noturn": no dead end or ring within the reach, or with
-- legs no way of BHP's own out of it), turnsUnread (with legs: why the way
-- out of an end could not be looked for, UNREAD_WAY's: no missing turn),
-- depotTried = { {id, entries, all} } (each depot looked at, the nodes it
-- was searched from, all = true when its own streets gave none and the
-- entries were looked for among all its nodes near it) }. A loop of either kind runs through the hub and does
-- not turn back. An end at a terminal (a stop with terminal = true, read
-- from the game as a bus station; the hub with turn = false) is not
-- looked at: the trams turn inside it, on its own streets (in a
-- played game an out-and-back to a terminal with one way in ran with
-- no warning from the game, spec 5.6, 11.33), so it gets no turn track
-- and no warning. At an end only trams stop at (tramOnly) no place is
-- looked for on the streets; with legs its missing way out is told.
--   reach: whether a depot reaches the lines by the base game's search
--     (model.askDepots' answer); nil: not asked
function model.extras(m, g, r, at, order, lineWays, legs, reach)
	local out = { ways = {}, turns = {}, missingTurns = {}, noDepot = false, depotNoWay = false, depotTried = {} }
	if planMod.mode(g) ~= "tram" or not r or not r.graph then return out end
	local G = r.graph
	if g.kind == "p2p" and type(order) == "table" and #order > 0 then
		local ends = {}
		-- (leg: the leg that leaves the end, route.lineStops)
		if g.noHub then
			-- a group that does not stop at the hub turns at its first stop
			-- (route.lineStops)
			local near = order[1]
			if near.terminal ~= true then
				ends[#ends + 1] = { key = "hub", leg = 1, tramOnly = near.tramOnly, p = { x = near.x, y = near.y, snap = roads.SNAP_STOP }, name = near.name }
			end
		elseif at and at.turn ~= false then
			ends[#ends + 1] = { key = "hub", leg = 1, tramOnly = at.tramOnly, p = { x = at.x, y = at.y, snap = at.snap or roads.SNAP_HUB }, name = at.name }
		end
		local far = order[#order]
		if far.terminal ~= true then
			ends[#ends + 1] = { key = "far", leg = #order + (g.noHub and 0 or 1), tramOnly = far.tramOnly, p = { x = far.x, y = far.y, snap = roads.SNAP_STOP }, name = far.name }
		end
		local inside = insideRead(m)
		-- no way out of a stop: the trams' graph was asked and had none (not
		-- a stop with no vehicle node yet: nothing was asked; nor where the
		-- lanes or the costs could not be read: a failure of the planner's,
		-- told in the log and the state, says nothing of the streets)
		local function noWay(lg)
			return type(lg) == "table" and lg.bhpMiss == true and lg.source == "none" and lg.missWhy ~= "noNode"
				and not model.UNREAD_WAY[lg.missWhy]
		end
		if legs then
			for _, e in ipairs(ends) do
				local miss = noWay(legs[e.leg])
				local why = type(legs[e.leg]) == "table" and legs[e.leg].missWhy or nil
				if why ~= nil and model.UNREAD_WAY[why] then out.turnsUnread = why end
				-- (the round could not be closed at its first stop: the leg
				-- into it found no way to the platform the next one leaves
				-- from, so the tram cannot turn there either) [補った点]
				local last = legs[#legs]
				if e.key == "hub" and type(last) == "table" and last.missWhy == "settle" then miss = true end
				if miss then out.missingTurns[#out.missingTurns + 1] = { key = e.key, name = e.name, why = "noturn" } end
			end
			ends = {}
		end
		for _, e in ipairs(ends) do
			-- (an end only trams stop at is on none of G's streets: the one
			-- found near it is another's, passing over or beside it; the trams
			-- turn on the stop's own track, as at a terminal)
			local sp = not e.tramOnly and r.snapOf(e.p)
			local t = sp and roads.turnaround(G, sp, roads.TURN_REACH, inside) or nil
			if e.tramOnly then
				-- no turn looked for, none missing
			elseif t then
				out.turns[e.key] = t
				out.ways[#out.ways + 1] = t.edges
			else
				-- why (the warning's record, model.noteWarnings)
				out.missingTurns[#out.missingTurns + 1] = { key = e.key, name = e.name, why = sp and "noturn" or "nosnap" }
			end
		end
	end
	local targets = {}
	for _, w in ipairs(lineWays or {}) do
		for _, id in ipairs(w) do targets[id] = true end
	end
	local depots = m.depots or {}
	if #depots == 0 then
		out.noDepot = true
	elseif next(targets) ~= nil then
		out.depot = model.depotWay(m, G, targets, reach, out.depotTried)
		if out.depot then
			if #out.depot.edges > 0 then out.ways[#out.ways + 1] = out.depot.edges end
		else
			out.depotNoWay = true
		end
	end
	return out
end

-- The hub's point for the extras as the window knows it (model.hub): the
-- trams turn back at a stop hub or at the bus stop of a station buses do
-- not stop at, not at a bus station or a terminal stop (its own streets,
-- spec 5.6, 11.33).
local function hubAt(m, g)
	local hub = model.groupHub(m, g)
	return { x = hub.x, y = hub.y, snap = roads.SNAP_HUB, name = hub.name, tramOnly = hub.tramOnly,
		turn = not ((hub.candId ~= nil and hub.busReady == true) or hub.terminal == true) }
end

-- The track the tram groups need (the reservation): the streets their
-- lines run along (model.routeInfo's ways), once each, split into those to
-- lay and those that have the track wanted. Worked out again when a tram
-- group's ways, the year's track or the streets change; a redraw gets the
-- kept answer. Pure Lua on what the window read: the recipes may call it.
--   { want, lay = streets, laid = streets, noWay = legs without a way,
--     groups = { [gid] = { lay, laid, noWay, streets = the streets to lay,
--     bare = those of them without any track, extra = the streets to lay
--     to the depot and to turn back (not the lines'), extraLaid, extraPlain
--     (a built group's extras with track but not the catenary wanted), depot,
--     turns, missingTurns, noDepot, depotNoWay (model.extras), waitHub (a
--     leg waits for the hub to be placed, model.routeInfo's waitLegs: lay
--     is not all of its streets yet) } },
--     failed = { [pair key] = why } }
-- The lay and laid lists hold the extra streets too.
function model.track(m)
	local want = model.trackWanted(m)
	local parts = { want, tostring(m.streetsRev or 0), tostring(m.depotsRev or 0), tostring(roads.TURN_REACH),
		tostring(m.vrev or 0), tostring(m.depotAskRev or 0), inner.depotTrack(m) }
	local list = {}
	for _, g in ipairs(m.state.groups) do
		if planMod.mode(g) == "tram" then
			local info = model.routeInfo(m, g)
			list[#list + 1] = { g = g, info = info }
			-- (built or not and its mark: whose ways its streets are, below)
			parts[#parts + 1] = g.id .. "=" .. ((m.routes[g.id] and m.routes[g.id].key) or "")
				.. (planMod.status(m.state, g) == "built" and (g.routeMark and "|mark" or "|built") or "|plan")
				.. (standardTram(g) and "|std" or "")
		end
	end
	local key = table.concat(parts, "#")
	if m.track and m.track.key == key then return m.track end
	local ways, groups, noWay = {}, {}, 0
	for _, it in ipairs(list) do
		local at = hubAt(m, it.g)
		local lineWays = inner.depotLineWays(m, it.g, it.info)
		local ask = m.depotAsk and m.depotAsk[it.g.id]
		if ask and ask.key ~= inner.depotAskKey(m, lineWays, lineGroups(m, it.g)) then ask = nil end
		-- (a group on 標準 to build: its ways are the game's TRAM way, on
		-- track already, so only the catenary wanted on them counts, as
		-- trackJobs lays it, spec 6.1 11.51 補った点 13)
		local std = standardBuild(m, it.g)
		local r = track.reserve(it.info.ways, m.streetById, want)
		-- bare: the streets to lay with no track at all. From 1910 a street
		-- laid before has plain track and is "to lay" (the catenary), but a
		-- built group is not built again: such a street is not one that
		-- could not be laid (model.builtTram tells what lacks the catenary)
		local bare = {}
		for _, e in ipairs(r.lay) do
			if not track.satisfies(e.track or "none", "plain") then bare[#bare + 1] = e end
		end
		-- to the depot and to turn back: the streets that are not the lines'
		local first = it.info.orders[1]
		local legs = (model.ownWays(m, it.g) or std) and m.vanillaOn and (it.info.legs or {})[1] or nil
		local ex = model.extras(m, it.g, m.routers and m.routers.tram, at, first, lineWays, legs, ask)
		local rx = track.reserve(ex.ways, m.streetById, want)
		local mine = {}
		for _, e in ipairs(r.lay) do mine[e] = true end
		for _, e in ipairs(r.laid) do mine[e] = true end
		local extra, extraLaid, extraPlain = {}, 0, {}
		-- a built group is not built again: + lays its extras that have no
		-- track at all, as it counts its lines' streets (bare); those with
		-- track but not the catenary wanted get it from + only for a
		-- consist that needs it (extraPlain, model.wireStreets)
		local built = planMod.status(m.state, it.g) == "built"
		for _, e in ipairs(rx.lay) do
			if not mine[e] then
				if built and track.satisfies(e.track or "none", "plain") then
					extraLaid = extraLaid + 1
					extraPlain[#extraPlain + 1] = e
				else
					extra[#extra + 1] = e
				end
			end
		end
		for _, e in ipairs(rx.laid) do if not mine[e] then extraLaid = extraLaid + 1 end end
		groups[it.g.id] = { lay = #r.lay, laid = #r.laid, noWay = it.info.noWayLegs or 0, streets = r.lay, bare = bare,
			extra = extra, extraLaid = extraLaid, extraPlain = extraPlain, depot = ex.depot, turns = ex.turns, missingTurns = ex.missingTurns,
			turnsUnread = ex.turnsUnread,
			-- (the streets of legs to a hub still to place are not known)
			waitHub = (it.info.waitLegs or 0) > 0 or nil,
			noDepot = ex.noDepot, depotNoWay = ex.depotNoWay, depotTried = ex.depotTried }
		noWay = noWay + (it.info.noWayLegs or 0)
		for _, w in ipairs(it.info.ways or {}) do ways[#ways + 1] = w end
		for _, w in ipairs(ex.ways) do ways[#ways + 1] = w end
	end
	local r = track.reserve(ways, m.streetById, want)
	m.track = { key = key, want = want, lay = r.lay, laid = r.laid, noWay = noWay, groups = groups }
	return m.track
end

-- The streets that failed at the last build and still lack track
-- (pair key -> why), for the map and the list.
-- gid: only the streets of that group.
function model.trackFailed(m, gid)
	local out = {}
	local failed = m.trackRun and m.trackRun.failedBy or {}
	local t = model.track(m)
	local list = t.lay
	if gid ~= nil then
		local tg = t.groups[gid]
		list = {}
		for _, e in ipairs(tg and tg.streets or {}) do list[#list + 1] = e end
		for _, e in ipairs(tg and tg.extra or {}) do list[#list + 1] = e end
	end
	for _, e in ipairs(list) do
		local why = failed[track.pairKey(e.node0, e.node1)]
		if why then out[#out + 1] = { street = e, why = why } end
	end
	return out
end

-- The game's TRAM answers for line k of a group as it was last asked
-- (model.searchLine's legs, kept by model.gameKey), {} while not asked;
-- the line's stops in order (route.lineStops); and the key. Pure Lua.
function model.tramAnswer(m, g, k)
	local order = (model.routeInfo(m, g).orders or {})[k]
	if type(order) ~= "table" then return {}, {}, nil end
	local hub = model.groupHub(m, g)
	local seq = route.lineStops(g.kind, hub, order, g.noHub)
	local key = model.gameKey(m, g, k, seq, hub)
	local vl = type(m.vlines) == "table" and m.vlines[key] or nil
	return type(vl) == "table" and type(vl.legs) == "table" and vl.legs or {}, seq, key
end

-- The legs of line k of a tram group as its track is told by ({ [leg] = {
-- source, w } }): the ways drawn (model.routeInfo), but for a line BHP made
-- by its own way (markedLine) the game's TRAM way of the line, which
-- model.prepareWays asks beside it; none while not asked.
function model.lineTramLegs(m, g, k)
	if not (markedLine(m, g) and m.vanillaOn) then return (model.routeInfo(m, g).legs or {})[k] or {} end
	local out = {}
	local legs, seq = model.tramAnswer(m, g, k)
	for i, v in ipairs(legs) do
		out[i] = { source = v.source,
			w = v.source == "vanilla" and roads.stepsWay(m.streetById, v.steps, seq[i], seq[i % #seq + 1]) or false }
	end
	return out
end

-- What a built tram group's section and the map tell of its track while
-- nobody has touched it (a group just opened is a line
-- already built, so "streets without track" told nothing, and the "could not
-- be laid" row was to be put right). The planner does not build a built group
-- again, so no street of it is one it failed to lay unless a build in this
-- window failed (failed); the rest is the state of its lines as the base
-- game's search finds them:
--   noRoute: a leg of its lines the TRAM search found no way for (source
--     "none"; a line BHP made by its own way: the game's way of the line,
--     model.lineTramLegs, not the way drawn, spec 6.1 11.44). A leg of
--     the planner's own search ("self") or not asked yet says nothing
--   noWire: the streets with track but no catenary on the legs the TRAM
--     search found (wireLeg: the legs model.noWireOf wires) and on its ways to the depot and to turn back
--     (extraPlain), while the tram consist chosen needs the catenary
--     (model.consistWire, spec 5.6, 11.12): + and 入れ替え put it up there
--     before they buy (spec 3.7; the section's "架線を張る道 n"). Empty when
--     the consist chosen runs without it or none is chosen. Streets, once
--     each
--   failed: model.trackFailed's streets of the group (a build or + in this
--     window), streets once each; not in noWire
-- nil for a group that is no tram group or not built.
-- Whether a leg of model.lineTramLegs runs on its streets as drawn: the
-- game's search's (vanilla), BHP's own (bhp) and a built BHP line's leg as
-- the game's line runs it (line, spec 11.47 R7). The section's count of
-- streets to put the catenary on (model.builtTram's noWire) and what "1
-- 編成増やす" and "入れ替え" put it on (model.noWireOf) both take these, so
-- the count is the streets the button wires (line
-- was taken by noWireOf only). For a built group lineTramLegs gives the
-- game's search's legs when it can ask it; bhp and line come when it
-- cannot (m.vanillaOn false).
local function wireLeg(lg)
	return (lg.source == "vanilla" or lg.source == "bhp" or lg.source == "line" or lg.source == "lineBhp")
		and lg.w and lg.w.edges ~= nil
end

function model.builtTram(m, g)
	if type(g) ~= "table" or planMod.mode(g) ~= "tram" or planMod.status(m.state, g) ~= "built" then return nil end
	local out = { noRoute = false, noWire = {}, failed = {} }
	-- the streets that failed here first: such a street is told (and red)
	-- as that, not also as one without catenary
	local fs = {}
	for _, f in ipairs(model.trackFailed(m, g.id)) do
		if not fs[f.street] then
			fs[f.street] = true
			out.failed[#out.failed + 1] = f.street
		end
	end
	local info = model.routeInfo(m, g)
	local wire = model.consistWire(m)
	local seen = {}
	for k = 1, #(info.legs or {}) do
		for _, lg in ipairs(model.lineTramLegs(m, g, k)) do
			if lg.source == "none" then out.noRoute = true end
			if wire and wireLeg(lg) then
				for _, id in ipairs(lg.w.edges) do
					local e = m.streetById and m.streetById[id]
					-- (a construction's own street: not one it lays, model.noWireOf)
					if e and not seen[e] and not fs[e] and e.con ~= true and track.satisfies(e.track or "none", "plain")
						and not track.satisfies(e.track or "none", "electric") then
						seen[e] = true
						out.noWire[#out.noWire + 1] = e
					end
				end
			end
		end
	end
	if wire then
		local tg = model.track(m).groups[g.id]
		for _, e in ipairs(tg and tg.extraPlain or {}) do
			if not seen[e] and not fs[e] then
				seen[e] = true
				out.noWire[#out.noWire + 1] = e
			end
		end
	end
	return out
end

-- The renamed street an old id is now (renamed: game_build's build.renamed,
-- old -> { to, n, earlier }; a street laid twice, its stop then its track,
-- goes on). id is one read when the records went up to since (nil: from
-- before the build; renamedLast). A step goes on only by a
-- record laid after the one it came by: the game gives a freed id to a
-- street it lays later (BHP-97, measured: 19800 -> 43095, then 19437 ->
-- 19800), and 19437's street is 19800 now, not 43095. Of an id's records
-- the first one laid after that is taken (the id's own street went then;
-- a later one is the street that got the id since). A record without n
-- (one kept before n was) is taken as it comes, as before.
local function renamedTo(renamed, id, since)
	if type(renamed) ~= "table" then return id end
	local cur = id
	if type(since) ~= "number" then since = nil end
	for _ = 1, 8 do
		local pick, r = nil, renamed[cur]
		for _ = 1, 8 do
			if type(r) ~= "table" then break end
			if since ~= nil and type(r.n) == "number" and r.n <= since then break end
			pick, r = r, r.earlier
		end
		if pick == nil or pick.to == nil then break end
		cur, since = pick.to, type(pick.n) == "number" and pick.n or since
	end
	return cur
end
model.renamedTo = renamedTo

-- The order the last of renamed's records was laid in (nil: none, or none
-- with an order), for an id read now: renamedTo goes on from it only by
-- the records laid after. An id read while the build goes on may be one
-- the game gave again already (the hub's step and the stops lay streets
-- before the tram plan is worked out, BHP-97), and its earlier record is
-- the street that had the id before, not the one read. (The newest of an
-- id's records is the one kept at the top: its earlier ones are older.)
local function renamedLast(renamed)
	if type(renamed) ~= "table" then return nil end
	local last = nil
	for _, r in pairs(renamed) do
		if type(r) == "table" and type(r.n) == "number" and (last == nil or r.n > last) then last = r.n end
	end
	return last
end
model.renamedLast = renamedLast

-- The ways a tram group's lines are made on, worked out on the streets as
-- they are now (spec 4.5 の順, 11.44): {
--   orders (model.orders' form, the order planned with), lines = { [k] = {
--   vl (model.searchBhp's ways), seq (the stops), ents } },
--   nodes = { [node key] = { ent, station, terminal, street (true: the node
--   is a street's, not a bus terminal's own) } } (the platforms its ways
--   stop at, to find them again once the track is laid),
--   streets(leg) = the streets of a "bhp" leg in order under their ids of
--   now }.
-- hubGroup: the hub's stop this build placed, as model.trackJobs has it.
-- While a build runs (m.tramPlans, model.build) it is worked out once, on
-- the first call: the streets the build lays lose what W4 adds, so a
-- search after that could pick another way than the one just laid (spec 4.5
-- 【補った点 31】); the streets laid since are only read under their new ids
-- (build.renamed). Main thread.
function model.tramPlan(m, g, hubGroup)
	local run = type(m.tramPlans) == "table" and m.tramPlans or nil
	if run and run.groups[g.id] then return run.groups[g.id] end
	if model.lanesStale(m) then model.readLanes(m, "build") end
	local okC, ctx = pcall(model.bhpContext, m, g)
	if not okC then
		read.log("model:bhpcontext", "the costs of a BHP group failed: " .. tostring(ctx), "warn",
			{ what = "bhpContext (its legs get no way)", group = g.id, got = tostring(ctx), at = "build" })
		ctx = { route = planMod.routeUsed(g), failed = true }
	end
	-- (its automatic order by the costs of now, as the window's)
	pcall(model.bhpOrderCosts, m, g, function() return ctx end)
	local hub = model.groupHub(m, g)
	local first = hub.group
	if g.start == nil and hubGroup and not hub.busReady then first = hubGroup end
	local plan = { orders = model.orders(m, g), lines = {}, nodes = {} }
	local streets = m.streetById or {}
	for k, order in ipairs(plan.orders) do
		-- (a built line rewritten: its own vehicles' speed, as the window's)
		local ctx = ctx
		if model.keepsPlatforms(m, g) and model.lineMaxSpeed(m, g, k) ~= model.lineMaxSpeed(m, g) then
			local okL, one = pcall(model.bhpContext, m, g, k)
			if okL then ctx = one end
		end
		local seq = route.lineStops(g.kind, hub, order, g.noHub)
		local ents = {}
		for i, s in ipairs(seq) do if s == hub then ents[i] = first else ents[i] = s.entity end end
		for i = 1, #seq do
			local okP, list = pcall(read.stopPlatforms or function() return nil end, ents[i])
			for _, p in ipairs(okP and type(list) == "table" and list or {}) do
				local key = type(p) == "table" and lanesMod.keyOf(p.node) or nil
				if key ~= nil then
					plan.nodes[key] = { ent = ents[i], station = p.station, terminal = p.terminal,
						street = streets[lanesMod.nodeOf(key)] ~= nil or nil }
				end
			end
		end
		-- a built group rewritten for its cut track or for a better way (spec
		-- 4.5, 11.50, 11.89: the platforms are the game line's as they are
		-- now): each leg between the platforms its line has now
		local lctx = model.keepsPlatforms(m, g) and model.fixedContext(m, g, k, ents, ctx) or ctx
		plan.lines[k] = { seq = seq, ents = ents, vl = model.searchBhp(m, g, seq, ents, nil, lctx) }
	end
	function plan.streets(leg)
		local out = {}
		for _, e in ipairs(leg.bhpEdges or {}) do out[#out + 1] = plan.renamed(e.id) end
		return out
	end
	-- the streets' ids are those of now: the build's records so far are
	-- not followed again (renamedLast; BHP-97)
	plan.since = renamedLast(run and run.renamed and run.renamed())
	function plan.renamed(id) return renamedTo(run and run.renamed and run.renamed(), id, plan.since) end
	if run then run.groups[g.id] = plan end
	return plan
end

-- Whether the build that runs rewrites the built group g on the platforms
-- its lines have (m.tramPlans, model.build): its track is cut (relay, spec
-- 11.50) or a better way was told (updates, 11.89).
function model.keepsPlatforms(m, g)
	local run = type(m) == "table" and type(m.tramPlans) == "table" and m.tramPlans or nil
	if run == nil then return false end
	return type(run.relay) == "table" and run.relay[g.id] == true
		or type(run.updates) == "table" and run.updates[g.id] == true
end

-- A copy of ctx (model.bhpContext's) that searches line k of a built group
-- between the platforms its game line has now (ctx.fixed; ents: the station
-- groups the build sends), with one record entry build.relay; ctx itself and
-- a warn when they do not read (the planned platforms searched). Main
-- thread.
function model.fixedContext(m, g, k, ents, ctx)
	local line = g.lines and g.lines[k] or nil
	local fixedNodes, why = model.lineFixed(line, ents, g.noHub)
	local update = type(m.tramPlans.updates) == "table" and m.tramPlans.updates[g.id] or nil
	pcall(trace.add, "build.relay", { group = g.id, k = k, line = line, update = update,
		fixed = fixedNodes ~= nil, why = why }, { level = "info" })
	if not fixedNodes then
		read.log("relay:" .. tostring(g.id) .. ":" .. tostring(k), string.format("%s group %s line %s rewritten "
			.. "for %s: its platforms not read from the line (%s), the planned ones searched", planMod.mode(g),
			tostring(g.id), tostring(k), update and "a better way" or "its cut track", tostring(why)), "warn",
			{ what = "model.lineFixed (the plan's platforms)", group = g.id, k = k, got = tostring(why) })
		return ctx
	end
	local out = {}
	for key, v in pairs(ctx) do out[key] = v end
	out.fixed = fixedNodes
	return out
end

-- The platform each stop of a game line has now, as BHP's search takes it
-- (ctx.fixed of model.searchBhp; spec 4.5, 11.50: a cut group's rewrite):
-- { [i] = node } for line's stops i, when the line's stops are ents (the
-- station groups the build sends, in order; the first, the hub's, may be
-- another group: the line's own is taken) and each has one node
-- (read.lineNodes). nil and why ("noLine", "notSame", "noNode") else.
-- Main thread.
function model.lineFixed(line, ents, noHub)
	if line == nil or type(ents) ~= "table" then return nil, "noLine" end
	local stops = read.lineStops and read.lineStops(line) or nil
	local nodes = read.lineNodes and read.lineNodes(line) or nil
	if type(stops) ~= "table" or type(nodes) ~= "table" then return nil, "noLine" end
	if #stops ~= #ents or #nodes ~= #ents then return nil, "notSame" end
	local out = {}
	for i = 1, #ents do
		local st = stops[i]
		local hubAt = i == 1 and not noHub
		if type(st) ~= "table" or (st.group ~= ents[i] and not hubAt) then return nil, "notSame" end
		if type(nodes[i]) ~= "table" or #nodes[i] ~= 1 or lanesMod.keyOf(nodes[i][1]) == nil then return nil, "noNode" end
		out[i] = nodes[i][1]
	end
	return out
end

-- The build's reservation, made again from the streets as they are now
-- (model.reloadStreets) for the tram groups the build makes or rewrites
-- (model.inBuild: new, changed, or with their track cut): their lines'
-- streets and the extras (model.extras: to the depot, to turn back). A
-- built group nothing changed on gets neither track nor catenary from
-- another group's build: the button tells none and it would be paid
-- (spec 5.6, 11.60, BHP-120). The lines start at the hub's bus stop
-- (hubGroup, placed by then): the ways start there, not at the station the
-- map shows. The stops keep the order the lines get (model.orders). Main
-- thread only.
--   only: { gid, extrasOnly } for one group (+ on a built group lays its
--     extras alone: its lines' streets are not built again); { noHubOnly }
--     for the groups that do not stop at the hub (the hub refused trams:
--     the others are not built, BHP-28); with extrasOnly, wireLine = k
--     also puts the catenary on that line's streets the TRAM search runs
--     along and on the extras that have track without it (+ and 入れ替え
--     for a consist that needs it, spec 3.7, 11.12; model.wireStreets)
--   { want, lay, laid, noWay, extras = { [gid] = model.extras' answer },
--     wireGap (with wireLine: the line's legs with no way the base game's
--     TRAM search found), left = the side the town drives on
--     (track.townLeft, for its one-way streets: model.tramGraph tells the
--     trams' way by the same) }
function model.trackJobs(m, hubGroup, only)
	-- the changed tram groups on 標準 the build leaves out (model.buildBlock;
	-- a build's own set while it runs, m.buildSkip): judged before the
	-- streets are read again below, which drops the ways asked
	local skip = m.buildSkip
	if skip == nil then
		skip = {}
		for gid in pairs(model.buildBlocks(m)) do skip[gid] = true end
	end
	-- the groups the build takes (model.inBuild), judged here for the same
	-- reason; the cut ones by the press's own set (the run's relay): their
	-- track once laid, model.trackCut no longer tells them, and layAll asks
	-- again for what is left. Not for + and 入れ替え, whose group is built
	local relay = type(m.tramPlans) == "table" and type(m.tramPlans.relay) == "table" and m.tramPlans.relay or nil
	-- (and those with a better way, by the press's own set too, spec 11.89)
	local updates = type(m.tramPlans) == "table" and type(m.tramPlans.updates) == "table" and m.tramPlans.updates or nil
	local extrasOnly = only and only.extrasOnly
	local taken = {}
	for _, g in ipairs(m.state.groups) do
		taken[g.id] = extrasOnly or planMod.mode(g) == "tram" and model.inBuild(m, g, relay, updates)
	end
	-- the depots first: the streets are read around them too (spec 11.22)
	model.refreshDepots(m)
	-- + and 入れ替え keep the streets when they are the same (nothing laid
	-- since: the ways stay); a build reads them again whatever they are, as
	-- it may have rebuilt the hub's station, whose own lanes the streets do
	-- not show
	model.reloadStreets(m, "track", extrasOnly == true)
	m.year = read.year()
	local want = model.trackWanted(m)
	local hub = model.hub(m)
	-- the plan's hub: its bus stop (hubGroup) when buses do not stop at the
	-- station; a group with its own first stop starts there (model.groupHub)
	local function atOf(g)
		local at = hubAt(m, g)
		if g.start == nil and hubGroup and not hub.busReady then
			local x, y = read.groupPosition(hubGroup)
			if x then at.x, at.y, at.snap = x, y, roads.SNAP_STOP end
		end
		return at
	end
	m.routers = m.routers or {}
	if not m.routers.tram then
		m.routers.tram = roads.router(roads.graph(m.snap.streets, model.MODES.tram, model.GRAPH.tram))
	end
	local r = m.routers.tram
	local ways, noWay, extras = {}, 0, {}
	-- the streets that may get the catenary alone (wireLine): that line's
	-- TRAM ways and the extras' streets
	local wireIds = {}
	local wireGap = 0
	for _, g in ipairs(m.state.groups) do
		local wanted = not only or (only.noHubOnly and g.noHub == true) or (only.gid ~= nil and only.gid == g.id)
		-- (a changed tram group on 標準 the build leaves out, model.buildBlock,
		-- gets no track, catenary nor way to the depot from another group's
		-- build, spec 4.5 6.1 11.51)
		if planMod.mode(g) == "tram" and planMod.buildable(m.state, g) and wanted and taken[g.id] and not skip[g.id] then
			local at = atOf(g)
			local lineWays, lineEnts = {}, {}
			-- a group to make or rewrite: its ways are planned here, once a
			-- build (model.tramPlan), before its streets get track. A built
			-- one: the game's way of its line
			-- (a built group rewritten for its cut track too, spec 4.5, 11.50:
			-- the run's relay)
			local relayed = relay and relay[g.id] or updates and updates[g.id]
			-- (a group on 標準 to build: the game's TRAM way, no plan of BHP's
			-- and no track on it, spec 4.5 11.51)
			local std = standardBuild(m, g)
			local plan = not standardTram(g) and (planMod.status(m.state, g) ~= "built" or relayed) and m.vanillaOn
				and model.tramPlan(m, g, hubGroup) or nil
			local marked = markedLine(m, g)
			local orders = plan and plan.orders or model.orders(m, g)
			for k, order in ipairs(orders) do
				-- the line's stops as it runs them (route.lineStops; a group
				-- that does not stop at the hub leaves it out)
				local pts, ents = {}, {}
				local seq = route.lineStops(g.kind, at, order, g.noHub)
				for i, s in ipairs(seq) do
					if s == at then
						pts[#pts + 1] = { x = at.x, y = at.y, snap = at.snap }
						-- the hub's bus stop placed by the build, or the
						-- group's own first stop
						ents[i] = (g.start == nil and hubGroup and not hub.busReady) and hubGroup
							or model.groupHub(m, g).group
					else
						pts[#pts + 1] = { x = s.x, y = s.y, snap = roads.SNAP_STOP }
						ents[i] = s.entity
					end
				end
				for i = 1, #seq do lineEnts[#lineEnts + 1] = ents[i] end
				-- the planner's own search only where the base game cannot be
				-- asked (or, for the plan, a stop has no vehicle node)
				local vl = plan and plan.lines[k] and plan.lines[k].vl or nil
				if not plan and m.vanillaOn and #seq > 0 then
					-- (a 標準 one to build: from its line's terminals only while its
					-- stops and order are the line's, model.builtLine)
					local line = g.lines and g.lines[k] or nil
					if std then line = model.builtLine(m, g, k) end
					vl = model.searchLine("tram", ents, #seq, line)
				end
				r.prepare(pts)
				-- the line's legs the trams run (as model.noWireOf counts
				-- them): those get the catenary
				local wireThis = only and only.wireLine == k
				for i = 1, #pts do
					local v = vl and vl.legs[i]
					local w
					if v and v.source == "bhp" then
						w = { edges = plan.streets(v) }
					elseif v and v.source == "vanilla" then
						w = roads.stepsWay(m.streetById, v.steps, pts[i], pts[i % #pts + 1])
					elseif (marked or std) and m.vanillaOn or (v and v.source == "none")
						or selfBlind(seq[i], seq[i % #seq + 1]) then
						w = false
					else
						w = r.way(pts[i], pts[i % #pts + 1])
					end
					if w and w.edges then lineWays[#lineWays + 1] = w.edges else noWay = noWay + 1 end
					if wireThis and v and (v.source == "vanilla" or v.source == "bhp") and w and w.edges then
						ways[#ways + 1] = w.edges
						for _, id in ipairs(w.edges) do wireIds[id] = true end
					elseif wireThis then
						-- a leg the TRAM search gave no way for (or not
						-- asked: pending, the planner's own): its streets
						-- are not known, so the catenary cannot be told put
						-- up there (tramPrep buys nothing)
						wireGap = wireGap + 1
					end
				end
			end
			if not (only and only.extrasOnly) then
				for _, w in ipairs(lineWays) do ways[#ways + 1] = w end
			end
			-- (asked now, not the map's answer: the build may have laid track
			-- or rebuilt a station since)
			local ask = model.askDepots(m, g, lineWays, lineEnts)
			local ex = model.extras(m, g, r, at, orders[1], lineWays, plan and plan.lines[1] and plan.lines[1].vl.legs
				or (marked or std) and m.vanillaOn and {} or nil, ask)
			extras[g.id] = ex
			inner.noteDepotWay(m, g, ex, ask)
			-- + lays the extras alone: not the lines' streets, which a turn
			-- starts on (the stop's street)
			local lineSet = {}
			if only and only.extrasOnly then
				for _, w in ipairs(lineWays) do
					for _, id in ipairs(w) do lineSet[id] = true end
				end
			end
			for _, w in ipairs(ex.ways) do
				local kept = {}
				for _, id in ipairs(w) do
					if not lineSet[id] then
						kept[#kept + 1] = id
						wireIds[id] = true
					end
				end
				ways[#ways + 1] = kept
			end
		end
	end
	local res = track.reserve(ways, m.streetById, want)
	local lay = res.lay
	if only and only.extrasOnly then
		-- a built group is not built again: only the streets with no track,
		-- and with wireLine those of its ways with track but no catenary
		lay = {}
		for _, e in ipairs(res.lay) do
			local bare = not track.satisfies(e.track or "none", "plain")
			if bare or (only.wireLine and wireIds[e.id]) then lay[#lay + 1] = e end
		end
	end
	return { want = want, lay = lay, laid = res.laid, noWay = noWay, extras = extras, wireGap = wireGap,
		left = track.townLeft(m.snap.streets) }
end

-- The planner's own search of the streets for g's kind of vehicle.
local function groupRouter(m, g)
	-- one graph per kind of vehicle (g.mode, nil = bus): a tram group would
	-- take the streets with track (model.MODES)
	local mode = g.mode or "bus"
	m.routers = m.routers or {}
	if mode == "bus" and m.router then m.routers.bus = m.router end
	if not m.routers[mode] then
		m.routers[mode] = roads.router(roads.graph(m.snap and m.snap.streets or {}, model.MODES[mode], model.GRAPH[mode]))
		if mode == "bus" then m.router = m.routers.bus end
	end
	return m.routers[mode]
end

-- How the order of g's stops weighs a pair of them (compute's automatic
-- order, and insertPlace): { both(a, b) (the mean of the two ways; a
-- second value true when it is guessed), way(a, b) (the planner's own way
-- on the streets), pt(s) (its point there), r (the router), hubPt, byStop
-- (the points) }.
-- stops: those asked of; ot: the table of BHP's costs, nil: the streets'
-- metres. Pure Lua.
function model.orderDist(m, g, hub, stops, ot)
	local r = groupRouter(m, g)
	local hubPt = { id = false, x = hub.x, y = hub.y, snap = hub.snap or roads.SNAP_HUB }
	local pts, byStop = { hubPt }, {}
	for _, s in ipairs(stops) do
		local p = { id = s.id, x = s.x, y = s.y, snap = roads.SNAP_STOP }
		pts[#pts + 1] = p
		byStop[s] = p
	end
	byStop[hub] = hubPt
	r.prepare(pts)
	local function pt(s) return byStop[s] or { x = s.x, y = s.y } end
	local function way(a, b) return r.way(pt(a), pt(b)) end
	-- the order: the same both ways (a loop runs both directions), so the
	-- mean of the two ways where a street is one-way. The second value: no
	-- way either way, the straight line guessed (the order's record,
	-- BHP-112)
	local function metres(a, b)
		local w1, w2 = way(a, b), way(b, a)
		if w1 and w2 then return (w1.d + w2.d) / 2 end
		if w1 then return w1.d end
		if w2 then return w2.d end
		return straight(a, b) * route.DETOUR, true
	end
	-- a BHP group with no fixed order (spec 5.7 5): BHP's cost of the two
	-- ways (seconds, model.bhpOrderCosts' table); a pair the lane graph
	-- does not join either way: its metres as seconds at the lanes'
	-- FALLBACK_SPEED [補った点: the 2-opt sets the pairs against each other,
	-- so one unit for all]
	local function both(a, b)
		if ot then
			local ka, kb = a == hub and "hub" or a.id, b == hub and "hub" or b.id
			local ab, ba = ot.cost[ka] and ot.cost[ka][kb], ot.cost[kb] and ot.cost[kb][ka]
			if ab and ba then return (ab + ba) / 2 end
			if ab then return ab end
			if ba then return ba end
			-- (not in the table: guessed, whatever the metres are)
			local v = metres(a, b)
			return v / lanesMod.FALLBACK_SPEED, true
		end
		return metres(a, b)
	end
	return { both = both, way = way, pt = pt, r = r, hubPt = hubPt, byStop = byStop }
end

-- The pieces the map draws of one line (seq: its stops, route.lineStops;
-- legs: { {source, w} } as routeInfo keeps them): one a leg, its round
-- closed; none with fewer than two stops (info.draw's form).
local function drawLegs(seq, legs)
	local out = {}
	-- Each leg ends where the map draws the mark (geometry.markAt: a
	-- station hub's middle), so the line meets its mark; the ways and
	-- lengths are worked out from x, y
	local function markPoint(p)
		local x, y = geometry.markAt(p)
		return { x = x, y = y }
	end
	for i = 1, #seq >= 2 and #seq or 0 do
		local a, b = seq[i], seq[i % #seq + 1]
		local lg = legs and legs[i]
		local w = lg and lg.w
		if w and #w.points >= 2 then
			-- from the mark to its street and from the street to the next
			-- mark: a stop may be 80 m, the hub 200 m off its street
			local p = { markPoint(a) }
			for _, q in ipairs(w.points) do p[#p + 1] = q end
			p[#p + 1] = markPoint(b)
			-- the side of the street's middle each piece's lane is on
			-- (roads.stepsWay; geometry.sideOffset): the pieces from and to
			-- the marks are on no street, nil
			local sides = {}
			for j = 1, #w.points - 1 do sides[j + 1] = w.sides and w.sides[j] end
			-- edges: the streets it runs on, for the e2e's series (spec 11.7:
			-- the same as paths' leg)
			out[#out + 1] = { points = p, road = true, source = lg.source, sides = sides, edges = w.edges }
		else
			out[#out + 1] = { points = { markPoint(a), markPoint(b) }, road = false,
				pending = lg and (lg.source == "pending" or lg.source == "self" and selfBlind(a, b)) or nil, source = lg and lg.source }
		end
	end
	return out
end

compute = function(m, g, hub, stops, key)
	-- (made with no stops too: the e2e's paths count its searches)
	groupRouter(m, g)
	local info = { key = key, orders = {}, orderIds = {}, lengths = {}, draw = {}, noRoad = {}, hubNoRoad = false,
		hubOff = false, hand = g.order ~= nil, ways = {}, noWayLegs = 0, noTrackLegs = 0,
		tooFar = {}, waitLegs = 0 }
	if #stops == 0 then
		-- (no order: a press of the button has nothing to record, as below)
		if m.orderForce and g.order == nil then m.orderForce[g.id] = nil end
		return info
	end
	-- what the order weighs the stops apart by (model.orderDist; "bhp": the
	-- table of BHP's costs)
	local ot = model.bhpOrderTable(m, g, hub, stops)
	info.orderBy = ot and "bhp" or nil
	local od = model.orderDist(m, g, hub, stops, ot)
	local r, byStop, pt, way, both = od.r, od.byStop, od.pt, od.way, od.both
	-- the hub on no street: its legs say nothing of the stops (BHP-22). A
	-- group that does not stop at the hub has no legs to it
	info.hubOff = not g.noHub and not r.snapOf(od.hubPt)
	local hand = planMod.handOrder(m.state, g)
	local built = builtOrder(m, g)
	if not hand and built then hand = planMod.handOrder(m.state, { id = g.id, order = built }) end
	-- the hand order of the stops given (the placed ones, routeInfo)
	if hand then
		local kept = {}
		for _, s in ipairs(hand) do
			if byStop[s] then kept[#kept + 1] = s end
		end
		hand = kept
	end
	if hand then
		if planMod.lineCount(g.kind) < 2 then
			info.orders = { hand }
		else
			local back = {}
			for i = #hand, 1, -1 do back[#back + 1] = hand[i] end
			info.orders = { hand, back }
		end
	else
		local ev
		-- (the count's real time, BHP-113: getApplicationTime does
		-- not move within a frame [計測])
		local watch = read.stopwatch and read.stopwatch() or function() return nil end
		info.orders, ev = route.orders(g.kind, hub, stops, both, settings.turn())
		local orderMs = watch()
		-- the way round a loop one way runs, by its cost
		if ev and info.orders[1] and model.wayChosen(m, g) then
			local asked = info.orders[1]
			local w = model.wayOf(m, g, hub, asked)
			ev.ways = w.ways
			if w.turned then info.orders = { (route.turnBack(asked, ev)) } end
			info.wayPending, info.wayHeld = w.pending, w.held
			if w.pending then
				info.wayAsked = {}
				for i, s in ipairs(asked) do info.wayAsked[i] = s.id end
			end
		end
		-- how a loop's order was chosen (BHP-112): paths' orderEval,
		-- and the record when it changed
		info.orderEval = route.evalRecord(ev)
		if info.orderEval then
			info.orderEval.ms = type(orderMs) == "number" and math.floor(orderMs * 10 + 0.5) / 10 or nil
			-- a BHP group whose costs are still to be worked out for these
			-- stops is ordered by the streets' metres for now, and again in
			-- the same frame once model.bhpOrderCosts has the table: only
			-- that one is recorded (BHP-113: each join wrote two); so is
			-- one whose way round is still to come
			if not info.wayPending and not (info.orderBy == nil and model.bhpOrderPending(m, g, hub, stops)) then
				model.noteOrder(m, g, info.orderEval, info.orderBy)
			end
		end
	end
	-- (a press of 「おすすめの順に並べ直す」 that left nothing to record,
	-- model.autoOrder: the group on its built order, or an out-and-back;
	-- kept, it would mark a later, unrelated loop's order as the press's)
	if m.orderForce and g.order == nil and not info.orderEval then m.orderForce[g.id] = nil end
	-- every leg of each line as it runs (route.lineStops, back to its
	-- start): its way from the base game's path search, as
	-- model.prepareWays asked it on the main thread (m.vlines; the list of
	-- 2026-11-30, 1: the planner's own search drew U-turns at stops). The
	-- planner's own search only where the base game could not be asked;
	-- the order above still weighs the stops with it
	local function idOf(s) return s == hub and "hub" or s.id end
	info.legs, info.vrev = {}, m.vrev or 0
	local stdTram = standardTram(g)
	local seqs = {}
	-- a tram-only stop whose streets were not read (roads.pointRead)
	local areas = m.snap and m.snap.streetAreas
	local function far(s) return s.tramOnly == true and not roads.pointRead(areas, s.x, s.y) end
	for k, order in ipairs(info.orders) do
		local ids = {}
		for i, s in ipairs(order) do ids[i] = s.id end
		info.orderIds[k] = ids
		local seq = route.lineStops(g.kind, hub, order, g.noHub)
		local vl = nil
		if m.vanillaOn then
			vl = m.vlines and m.vlines[model.lineKey(m, g, k, seq, hub)]
			if not vl then info.pending = true end
		end
		-- (how its platforms were picked: paths' platformChoice, spec 5.8, 8)
		info.platformChoice = info.platformChoice or {}
		info.platformChoice[k] = vl and vl.platformChoice or nil
		local legs, L = {}, 0
		for i = 1, #seq do
			local a, b = seq[i], seq[i % #seq + 1]
			local lg = { from = idOf(a), to = idOf(b) }
			if m.vanillaOn and not vl then
				lg.source, lg.w = "pending", false
			else
				local v = vl and vl.legs[i]
				lg.source = v and v.source or "self"
				lg.ms = v and v.ms
				-- a BHP group's leg (model.searchBhp): its cost and the hub;
				-- bhpMiss on a leg the lane graph did not reach (its way is
				-- the search above's, source theirs)
				-- a tram group's: graph "tram", newTrack (the streets of the leg
				-- that get track), turnBack (the dead ends it turns back at),
				-- hubPredicted
				if v then
					lg.graph, lg.newTrack, lg.turnBack, lg.hubPredicted = v.graph, v.newTrack, v.turnBack, v.hubPredicted
					lg.cost, lg.hubTerminal, lg.hubLoops, lg.hubLoopUnknown = v.cost, v.hubTerminal, v.hubLoops, v.hubLoopUnknown
					lg.bhpMiss, lg.missWhy = v.bhpMiss, v.missWhy
					-- (a built line's: BHP's way by the settings now, spec
					-- 11.89; the e2e's paths)
					lg.calc = type(vl.calc) == "table" and vl.calc.legs[i] or nil
					-- (where it left and arrived: paths' depart and arrive, 5b)
					lg.departAt, lg.arriveAt = v.departAt, v.arriveAt
					-- (a "line" leg: the waypoints it runs through and the BHP
					-- leg's ends it replaced, spec 11.47 R7)
					if v.source == "line" or v.source == "lineBhp" then
						lg.lineWaypoints, lg.planDepart, lg.planArrive = v.waypoints, v.planDepart, v.planArrive
					end
				end
				-- ("line": a built BHP leg as the game's line runs it,
				-- model.gameLineLegs, its length too)
				if lg.source == "vanilla" or lg.source == "bhp" or lg.source == "line" or lg.source == "lineBhp" then
					lg.w = roads.stepsWay(m.streetById, v.steps, a, b) or false
				elseif lg.source == "none" then
					lg.w = false
				elseif selfBlind(a, b) then
					lg.w = false
					lg.waitHub = (a == hub or b == hub) and hub.group == nil or nil
				else
					lg.w = way(a, b)
				end
			end
			legs[i] = lg
			local w = lg.w
			L = L + (w and w.d or straight(a, b) * route.DETOUR)
		end
		info.legs[k], seqs[k] = legs, seq
		-- one round: the legs' metres (route.roundLength's sum, a leg with
		-- no way as the straight line times route.DETOUR)
		info.lengths[k] = L
	end
	-- an own first stop only trams stop at is on no street the planner's
	-- own search knows: it is off the roads only when its legs have no way
	-- either (one too far is told as that, not as a hub with no road near)
	if info.hubOff and hub.tramOnly then
		if far(hub) then info.hubOff = false end
		for k, seq in ipairs(seqs) do
			for i, lg in ipairs(info.legs[k]) do
				if (seq[i] == hub or seq[i % #seq + 1] == hub) and (lg.w or lg.source == "pending") then info.hubOff = false end
			end
		end
	end
	for k, seq in ipairs(seqs) do
		local farLine = false
		for _, s in ipairs(seq) do farLine = farLine or far(s) end
		for i, lg in ipairs(info.legs[k]) do
			local a, b = seq[i], seq[i % #seq + 1]
			local w = lg.w
			if lg.waitHub then info.waitLegs = info.waitLegs + 1 end
			-- a stop with a leg that has no way; the streets of the legs
			-- that have one (a tram group's track). A leg not asked yet
			-- says nothing
			if not w and lg.source == "none" and stdTram then
				-- a tram group on 標準: a leg the TRAM search finds no track
				-- for is no stop off the roads (spec 6.1, 11.52 6: its own
				-- row, BHP_NOTRACK_STD; neither noRoad nor hubNoRoad)
				info.noWayLegs = info.noWayLegs + 1
				info.noTrackLegs = info.noTrackLegs + 1
			elseif not w and lg.source ~= "pending" and not lg.waitHub then
				info.noWayLegs = info.noWayLegs + 1
				local viaHub = a == hub or b == hub
				-- (nor from a leg whose platforms did not come out because the
				-- legs to one too far gave none)
				local farLeg = far(a) or far(b) or farLine and lg.missWhy == "settle"
				for _, s in ipairs({ a, b }) do
					if far(s) then
						info.tooFar[s == hub and hub.stopId or s.id] = true
					elseif farLeg and (s == hub or s.tramOnly or r.snapOf(pt(s))) then
						-- nothing known of this end from a leg to one too far
					elseif s == hub then
						info.hubNoRoad = true
					elseif not (viaHub and info.hubOff) or not r.snapOf(pt(s)) then
						-- a leg to a hub on no street marks the stop only
						-- when it is on no street too
						info.noRoad[s.id] = true
					end
				end
			elseif w and w.edges then
				info.ways[#info.ways + 1] = w.edges
			end
		end
	end
	-- what the map draws of the first line: every leg of its round, as the
	-- loop always was, the out-and-back's way back too (spec 11.7,
	-- BHP-37: drawing it only to its far end, as when the way back was the
	-- way out reversed, hid a tram's turn round a block, and a bus's way
	-- back on the other side of the street); a group that does not stop at
	-- the hub from its first stop.
	info.draw = drawLegs(route.lineStops(g.kind, hub, info.orders[1], g.noHub), info.legs[1])
	info.orders = nil
	return info
end

------------------------------------------------------------------------
-- the base game's ways (the list of 2026-11-30, 1)
------------------------------------------------------------------------

-- The station group each stop of a line's seq is (route.lineStops; the
-- hub: its group, nil for a station hub whose bus stop is not placed).
local function seqEntities(seq, hub)
	local ents = {}
	for i, s in ipairs(seq) do
		if s == hub then ents[i] = hub.group else ents[i] = s.entity end
	end
	return ents
end

-- The game line k of a built group whose ways are read from its own
-- nodes (model.searchLine), nil: by the stops. Not while the open's turn
-- of the loops runs (model.rotateLoops): the plan has the line turned,
-- the game not yet, so its nodes would be a leg off.
function model.builtLine(m, g, k)
	-- (waypoints removed only: the line runs that way still)
	if m.rotating or not planMod.routeBuilt(m.state, g) then return nil end
	return g.lines and g.lines[k] or nil
end

-- What a line's ways from the base game's search are kept by (m.vlines):
-- the group's kind of vehicle, its game line when the group is built (the
-- ways start at the terminals the line gives its stops) or "plan", and the
-- station groups of its stops in order. Pure Lua: the recipes ask it.
-- gameKey: the game's way of the line, whatever way is drawn (a tram line
-- BHP made by its own way: model.lineTramLegs); lineKey: the way drawn, a
-- BHP group's also by its weights, its vehicle and the lane graph.
-- A built line's part of the key also has the station and terminal of each
-- of its stops as the game has them now (m.lineTerms, model.readLineTerms;
-- spec 11.47 R3): a terminal changed in the line manager ("Select
-- Terminals") makes another key, so its ways are asked again from the new
-- terminals, as a line read anew. Nothing while not read (the key as
-- before).
function model.gameKey(m, g, k, seq, hub)
	local ents = seqEntities(seq, hub)
	local parts = {}
	for i = 1, #seq do parts[i] = tostring(ents[i]) end
	local line = model.builtLine(m, g, k)
	local key = table.concat({ planMod.mode(g), line and ("line" .. tostring(line)) or "plan", table.concat(parts, ",") }, "|")
	local t = line ~= nil and type(m) == "table" and type(m.lineTerms) == "table" and m.lineTerms[line] or nil
	if type(t) == "table" and t.terms then key = key .. "|t" .. t.terms end
	return key
end

-- Whether a built line's stops read (m.lineTerms, model.readLineTerms) are
-- not as many as seq: model.searchLine then does not read its ways from
-- the line (read.lineNodes, fromLine) but picks the platforms (spec 5.8),
-- so its key takes the choice. False when not read (as before).
function model.lineStopsOff(m, g, k, seq)
	local line = model.builtLine(m, g, k)
	local t = line ~= nil and type(m) == "table" and type(m.lineTerms) == "table" and m.lineTerms[line] or nil
	if type(t) ~= "table" or type(t.terms) ~= "string" or type(seq) ~= "table" then return false end
	local count = t.terms == "" and 0 or select(2, t.terms:gsub(";", ";")) + 1
	return count ~= #seq
end

-- lineKey: a group of BHP's own ways built and unchanged also by the game
-- line's waypoints (its legs off the plan's terminals are drawn through
-- them, model.gameLineLegs); every line's also by how its platforms are
-- picked (platforms.choice, spec 5.8). noReads: bhpToken's.
function model.lineKey(m, g, k, seq, hub, noReads)
	local key = model.gameKey(m, g, k, seq, hub)
	-- (the platforms' choice, spec 5.8: switched, the ways are asked again;
	-- greedy's key as before 11.49. A standard group's built line is read
	-- from the game's line, not picked: no part)
	if platformsMod.choice() == "round" and (model.ownWays(m, g) or model.builtLine(m, g, k) == nil
		or model.lineStopsOff(m, g, k, seq)) then
		key = key .. "|pc:round"
	end
	local bhp = model.bhpToken(m, g, noReads, k)
	if bhp then
		key = key .. "|" .. bhp
		local line = model.builtLine(m, g, k)
		local t = line ~= nil and type(m.lineTerms) == "table" and m.lineTerms[line] or nil
		if type(t) == "table" and t.wps and planMod.status(m.state, g) == "built" then key = key .. "|w" .. t.wps end
	end
	return key
end

-- The keys' part of a line's stops as read.lineTerminals reads them: {
-- terms = "station:terminal" of each stop, ";" between; wps = the
-- waypoints after each stop ("entity:index", "/" between), ";" between };
-- nil for junk. Pure Lua.
function model.lineTermsText(stops)
	if type(stops) ~= "table" then return nil end
	local terms, wps = {}, {}
	for i, st in ipairs(stops) do
		st = type(st) == "table" and st or {}
		terms[i] = tostring(st.station) .. ":" .. tostring(st.terminal)
		local w = {}
		for j, x in ipairs(type(st.wps) == "table" and st.wps or {}) do w[j] = tostring(x) end
		wps[i] = table.concat(w, "/")
	end
	return { terms = table.concat(terms, ";"), wps = table.concat(wps, ";") }
end

-- Reads the stops of every built group's lines for the keys (m.lineTerms[line]
-- = model.lineTermsText's; read.lineTerminals), each working out of the
-- ways: a line not read has none (its key as before). Main thread.
function model.readLineTerms(m)
	local out = {}
	if read.lineTerminals then
		for _, g in ipairs(type(m.state) == "table" and m.state.groups or {}) do
			if g.built then
				for _, line in ipairs(g.lines or {}) do
					if out[line] == nil then
						local ok, stops = pcall(read.lineTerminals, line)
						out[line] = ok and model.lineTermsText(stops) or nil
					end
				end
			end
		end
	end
	m.lineTerms = out
end

-- A vehicle node (a NodeId: entity, index) as the record writes it,
-- "entity:index" (the stop's or the terminal's entity and its node's
-- index); nil when it is none or cannot be read.
function model.nodeText(n)
	if n == nil then return nil end
	local ok, s = pcall(function()
		if n.entity == nil or n.index == nil then return nil end
		return tostring(n.entity) .. ":" .. tostring(n.index)
	end)
	if ok then return s end
	return nil
end

-- The edges a way of the base game's path search runs on (read.findPath's
-- steps), in order, each once in a row: the entity of each step's lane
-- (a street's edge id; a station's or a depot's entity inside one). A
-- street split by a stop's node, or its lanes one after another, comes as
-- several steps on the same entity. For the record (trace.lua: the way
-- planned and the way the made line takes, street by street). {} when
-- steps is no list.
function model.stepEdges(steps)
	local out = {}
	if type(steps) ~= "table" then return out end
	for _, st in ipairs(steps) do
		local e = type(st) == "table" and st.entity or nil
		if e ~= nil and out[#out] ~= e then out[#out + 1] = e end
	end
	return out
end

-- Puts a way's edges on a leg of the record: edges (trace.ids: at most
-- trace.IDS_MAX, the first and the last kept), edgeN (how many there
-- were), truncated (true when some in the middle were left out).
local function traceEdges(rec, list)
	if type(list) ~= "table" then return end
	local ids, n, cut = trace.ids(list)
	rec.edges, rec.edgeN, rec.truncated = ids, n, cut or nil
end

-- The ways of one line from the base game's path search, leg by leg (n
-- stops in ents, the station groups; the round goes back to the first).
-- A built line (line): each leg from the vehicle node of the terminal the
-- line gives its stop to the next one's (read.lineNodes), when the line
-- has as many stops as the plan. Else from the vehicle nodes of every
-- terminal of the stop (read.stopNodes), and each next leg from the node
-- the leg before arrived at (a vehicle leaves a stop the way it came in).
-- A tram's is asked with TRAM alone (spec 5.5, 11.44: the base
-- game's point to point search is of no use for a tram line): BUS answered
-- with streets the trams were not to take and U-turns no tram makes. A leg of
-- a line with a gap in its track is "none".
-- opts.round (a standard bus group's line, model.prepareWays): with the
-- choice "round" the platforms over the whole round (model.vanillaRound,
-- spec 5.8) in place of the legs leg by leg.
-- Returns { legs = { { source = "vanilla" | "none" | "self", steps, ms } },
-- fromLine, platformChoice (opts.round only: platforms.lua's record) }.
-- Main thread (the engine's path search).
function model.searchLine(mode, ents, n, line, opts)
	local per, fromLine = {}, false
	if line ~= nil and read.lineNodes then
		local ln = read.lineNodes(line)
		if type(ln) == "table" and #ln == n then per, fromLine = ln, true end
	end
	if not fromLine then
		for i = 1, n do
			per[i] = ents[i] ~= nil and read.stopNodes and read.stopNodes(ents[i]) or {}
		end
	end
	local ask = mode == "tram" and "TRAM" or "BUS"
	local function nodeKey(x)
		if read.nodeKey then return read.nodeKey(x) end
		return x
	end
	-- one leg: { source, steps, ms }, and the node it arrived at (asks: the
	-- game's searches, the record's greedySearches)
	local asks = 0
	local function searchLeg(from, to)
		if n < 2 or type(from) ~= "table" or #from == 0 or type(to) ~= "table" or #to == 0 then
			-- a stop without a vehicle node to search from (a station hub
			-- whose bus stop is not placed): the planner's own search
			return { source = "self" }, nil
		end
		local res = read.findPath(from, to, ask)
		asks = asks + 1
		local ms = type(res) == "table" and type(res.ms) == "number" and res.ms or 0
		if res == nil then return { source = "self" }, nil end
		-- fromN, toN: how many vehicle nodes the search was given each end
		-- (the record, trace.lua: a leg with no way says where it looked)
		if res == false then return { source = "none", ms = ms, fromN = #from, toN = #to }, nil end
		-- (departKey, arriveKey: the nodes as lane graph keys, for departAt
		-- and arriveAt below)
		return { source = "vanilla", steps = res.steps, ms = ms, depart = model.nodeText(res.depart),
			arrive = model.nodeText(res.arrive), fromN = #from, toN = #to,
			departKey = lanesMod.keyOf(res.depart), arriveKey = lanesMod.keyOf(res.arrive) },
			(not fromLine) and res.arrive or nil
	end
	local legs, arrived, carry = {}, {}, nil
	for i = 1, n do
		legs[i], arrived[i] = searchLeg(carry and { carry } or per[i], per[i % n + 1])
		carry = arrived[i]
	end
	-- the round goes on: its first leg leaves where the last arrived, and
	-- each next one where that one arrived, until a leg arrives where it
	-- did before (one more round at most)
	if carry ~= nil and not fromLine then
		for i = 1, n do
			local before = arrived[i]
			legs[i], arrived[i] = searchLeg({ carry }, per[i % n + 1])
			carry = arrived[i]
			if carry == nil or (before ~= nil and nodeKey(before) == nodeKey(carry)) then break end
		end
	end
	-- the platforms over the whole round (spec 5.8, 11.49): asked by a
	-- standard bus group's line not read from the game's line (opts.round,
	-- model.prepareWays); the legs above are greedy's
	local pf = nil
	if type(opts) == "table" and opts.round and not fromLine then
		pf = { mode = platformsMod.choice() }
		if pf.mode == "round" and n >= 2 and read.findPath then
			pf.greedySearches = asks
			local okR, errR = pcall(model.vanillaRound, ents, n, per, legs, ask, pf, opts.budget)
			if not okR then
				pf.why = "error"
				read.log("bhpplatform:vanilla", "a standard line's platforms over the round not worked out: "
					.. tostring(errR), "warn", { what = "vanillaRound (the legs as picked leg by leg)", got = tostring(errR) })
			end
		end
	end
	model.legPlaces(legs, ents, n)
	return { legs = legs, fromLine = fromLine, platformChoice = pf }
end

-- The round of a standard bus line (spec 5.8, 11.49 §3, model.searchLine's
-- legs leg by leg = greedy's): each stop's platforms buses stop at
-- (read.kindPlatforms; read.stopNodes' when it is not there) are the
-- candidates (platforms.prepare, "pairs": the game's search answers one
-- end of many, so one search a pair), each pair asked once of the game
-- (read.findPath from one platform to one, mode ask), the cost the way's
-- metres (its lanes' EdgeGeometry.length, read.findPath's length; the
-- game's way is not BHP's to weigh: the plan weighs distance), the one platform a stop with the least round
-- (platforms.solve). When a pick is not greedy's every leg is put in
-- place by the game's way between the picks (a leg with no way for any
-- pair keeps greedy's). Fills pf (searches, ms, dpMs, round, greedy (m),
-- roundM, greedyM,
-- changed, capped, dead, why; greedySearches is searchLine's own count).
-- Main thread (the game's search).
-- A game's way's metres for the round (model.vanillaRound; read.findPath's
-- answer): its length when every step read one; when only some did, their
-- sum with each step not read as long as the mean of those read (guessed
-- true: a lane not read is not 0 m, which would make that way the
-- shortest); nil when no step read one (an empty way: 0). Pure Lua.
function model.wayMetres(res)
	if type(res) ~= "table" or type(res.steps) ~= "table" then return nil end
	local steps = #res.steps
	if steps == 0 then return type(res.length) == "number" and res.length or 0, false end
	local sum, read = 0, 0
	for _, st in ipairs(res.steps) do
		if type(st) == "table" and type(st.len) == "number" then sum, read = sum + st.len, read + 1 end
	end
	if read == steps then return sum, false end
	if read == 0 then
		-- (findPath's length without its steps' own: taken as it is)
		if type(res.length) == "number" and type(res.lenN) ~= "number" then return res.length, false end
		return nil
	end
	return sum + (sum / read) * (steps - read), true
end

-- The pairs one recalculation of the ways may ask the game for the
-- standard bus groups' rounds (model.prepareWays' budget; spec 5.8, plan
-- §4): the plan's 200 ms for opening (model.ROUTE_SEARCH_SLOW_MS) at the
-- measured median 0.10 ms a search is 2000;
-- half of it is left for the BHP groups' walks and the slow searches
-- (1.76 ms the slowest measured): 1000. The lines past it keep greedy's
-- platforms (why tooManyAll).
model.ROUND_PAIRS_ALL = 1000

function model.vanillaRound(ents, n, per, legs, ask, pf, budget)
	local watch = read.stopwatch and read.stopwatch() or function() return nil end
	local cands, nodeOf = {}, {}
	for i = 1, n do
		local src = nil
		if read.kindPlatforms and ents[i] ~= nil then
			local okK, pl = pcall(read.kindPlatforms, ents[i], "bus")
			-- (none of the kind read: read.stopNodes' as before 11.49, not a
			-- stop with no candidate that sends the whole line to greedy)
			if okK and type(pl) == "table" and #pl > 0 then
				src = {}
				for _, p in ipairs(pl) do if type(p) == "table" then src[#src + 1] = p.node end end
			end
		end
		local list = {}
		for _, x in ipairs(src or per[i] or {}) do
			local k = lanesMod.keyOf(x)
			if k ~= nil then
				list[#list + 1] = k
				if nodeOf[k] == nil then nodeOf[k] = x end
			end
		end
		cands[i] = list
	end
	local function isVanilla(lg) return lg.source == "vanilla" end
	local greedy = {}
	for i = 1, n do greedy[i] = model.pickedAt(legs, i, n, nil, isVanilla) end
	local prep = platformsMod.prepare(cands, greedy, n, "pairs")
	pf.capped = prep.capped
	if prep.why == nil and type(budget) == "table" then
		-- (the recalculation's pairs all told: past them, greedy's)
		if type(prep.searches) == "number" and prep.searches > (budget.left or 0) then
			prep.why = "tooManyAll"
			-- (the pairs it wanted: asked again when a recalculation has room)
			pf.wanted = prep.searches
			budget.over = (budget.over or 0) + 1
		else
			budget.left = (budget.left or 0) - (prep.searches or 0)
		end
	end
	if prep.why then
		pf.why = prep.why
		pf.ms = watch()
		return
	end
	local raw, cost = {}, {}
	local searches = 0
	for i = 1, n do
		local A, B = prep.cands[i], prep.cands[i % n + 1]
		raw[i], cost[i] = {}, {}
		for a = 1, #A do
			raw[i][a], cost[i][a] = {}, {}
			for b = 1, #B do
				if A[a] ~= B[b] then
					local res = read.findPath({ nodeOf[A[a]] }, { nodeOf[B[b]] }, ask)
					searches = searches + 1
					if type(res) == "table" and type(res.steps) == "table" then
						local len, guessed = model.wayMetres(res)
						if guessed then pf.lenGuessed = (pf.lenGuessed or 0) + 1 end
						if len == nil then
							-- (no step's metres read: the pair left out, not a way of 0 m
							-- that would win the round)
							pf.lenUnread = (pf.lenUnread or 0) + 1
						else
							raw[i][a][b], cost[i][a][b] = res, len
						end
					end
				end
			end
		end
	end
	pf.searches = searches
	local searchMs = watch()
	local r = platformsMod.solve(prep, cost, greedy)
	local dead = {}
	for _, i in ipairs(r.dead) do dead[i] = true end
	pf.round, pf.greedy, pf.changed, pf.why = r.round, r.greedy, r.changed, r.why
	pf.dead = #r.dead > 0 and #r.dead or nil
	pf.roundM, pf.greedyM = r.round, r.greedy
	if r.why == nil and r.changed > 0 then
		for i = 1, n do
			local a, b = r.at[i], r.at[i % n + 1]
			local res = not dead[i] and raw[i][a] and raw[i][a][b] or nil
			if res then
				local from, to = nodeOf[prep.cands[i][a]], nodeOf[prep.cands[i % n + 1][b]]
				legs[i] = { source = "vanilla", steps = res.steps, ms = type(res.ms) == "number" and res.ms or 0,
					depart = model.nodeText(from), arrive = model.nodeText(to), fromN = 1, toN = 1,
					departKey = prep.cands[i][a], arriveKey = prep.cands[i % n + 1][b], length = res.length }
			end
		end
	end
	local total = watch()
	pf.ms = total
	pf.dpMs = (type(total) == "number" and type(searchMs) == "number") and total - searchMs or nil
end

-- Puts on each leg found where it left and arrived: departAt, arriveAt = {
-- node ("entity:index"), station, terminal (0-based, Line.Stop's; nil when
-- the node is no platform of the stops read) } (paths' depart and arrive,
-- spec 4.5 5b, 8; a standard group's legs too, spec 11.47: the platform
-- the game's line uses now), from its departKey and arriveKey (lane graph
-- keys) and the platforms of the line's stops (read.stopPlatforms of ents,
-- the station groups). A leg with no node text gets none.
-- Main thread (the stops' platforms are read).
function model.legPlaces(legs, ents, n)
	local where = {}
	if read.stopPlatforms and type(ents) == "table" then
		for i = 1, n do
			if ents[i] ~= nil then
				local okP, list = pcall(read.stopPlatforms, ents[i])
				for _, p in ipairs(okP and type(list) == "table" and list or {}) do
					local k = type(p) == "table" and lanesMod.keyOf(p.node) or nil
					if k ~= nil and where[k] == nil then where[k] = { station = p.station, terminal = p.terminal } end
				end
			end
		end
	end
	local function at(key, text)
		if text == nil then return nil end
		local w = key ~= nil and where[key] or nil
		return { node = text, station = w and w.station, terminal = w and w.terminal }
	end
	for i = 1, n do
		local lg = legs[i]
		if type(lg) == "table" then
			lg.departAt = at(lg.departKey, lg.depart)
			lg.arriveAt = at(lg.arriveKey, lg.arrive)
		end
	end
end

------------------------------------------------------------------------
-- a built BHP group's lines drawn as the game's lines run them, through
-- their waypoints (spec 11.47 R7, 11.89)
------------------------------------------------------------------------

-- The legs of a built, unchanged group of BHP's own ways (vl: { legs },
-- one a stop) as the game's line runs them: each from the line's terminal
-- (nodes: read.lineNodes, one node a stop) through the waypoints after the
-- stop (stops: read.lineStops; each waypoint's lane from its from-node to
-- its to-node, the lane itself a step) to the next stop's terminal, each
-- piece the base game's search (read.findPath, mode "BUS" or "TRAM")
-- [推測: a vehicle runs terminal -> waypoint's lane -> next terminal; an
-- e2e recorded such ways]. BHP's own search draws a way the vehicles need
-- not run: the streets, the settings of the build or the game's own choice
-- may differ (spec 11.89), and so may a terminal changed in the line
-- manager.
-- Such a leg: { source = "line", steps, ms, depart, arrive (node text),
-- departKey, arriveKey, departAt, arriveAt ({ node, station, terminal }:
-- the line's stops'), waypoints (how many it runs through), fromN = 1,
-- toN = 1 }.
-- Not when the line is not the plan's (its stops' station groups are not
-- ents, in order, or not as many) or a stop's terminal is not one node:
-- why "notSame" / "noNode", nothing changed. A leg whose way does not read
-- (a waypoint's lane ends not read, the search finds none or cannot be
-- asked) stays as it was and is listed in missed.
-- Returns { changed = the legs made "line" (their i), missed = { {i, why} },
-- why }. Main thread (the game's search).
function model.gameLineLegs(vl, stops, nodes, ents, mode)
	local out = { changed = {}, missed = {} }
	local legs = type(vl) == "table" and type(vl.legs) == "table" and vl.legs or nil
	if legs == nil or type(stops) ~= "table" or type(nodes) ~= "table" then
		out.why = "notRead"
		return out
	end
	local n = #legs
	if n < 2 or #stops ~= n or #nodes ~= n then
		out.why = "notSame"
		return out
	end
	for i = 1, n do
		local st = stops[i]
		if type(st) ~= "table" or type(ents) ~= "table" or ents[i] == nil or st.group ~= ents[i] then
			out.why = "notSame"
			return out
		end
		if type(nodes[i]) ~= "table" or #nodes[i] ~= 1 or lanesMod.keyOf(nodes[i][1]) == nil then
			out.why = "noNode"
			return out
		end
	end
	local function nodeAt(e, x)
		if type(e) ~= "number" or type(x) ~= "number" then return nil end
		local id = read.nodeId and read.nodeId(e, x) or nil
		if id ~= nil then return id end
		return { entity = e, index = x }
	end
	for i = 1, n do
		local lg = legs[i]
		local j = i % n + 1
		local a, b = nodes[i][1], nodes[j][1]
		local ka, kb = lanesMod.keyOf(a), lanesMod.keyOf(b)
		if type(lg) == "table" then
			-- the pieces: terminal -> each waypoint's lane -> next terminal
			local steps, ms, why = {}, 0, nil
			local cur = a
			local function piece(to)
				-- already there (a waypoint's lane starting at the stop's
				-- node, two waypoints' lanes end to start, the last lane
				-- ending at the next stop's node): nothing to search. The
				-- game's search from a node to itself finds no path (false),
				-- which would leave the leg BHP's (noWay) for a line the
				-- buses run
				if lanesMod.keyOf(cur) ~= nil and lanesMod.keyOf(cur) == lanesMod.keyOf(to) then return nil end
				if not read.findPath then return "notAsked" end
				local res = read.findPath({ cur }, { to }, mode)
				if res == nil then return "notAsked" end
				if type(res) ~= "table" or type(res.steps) ~= "table" then return "noWay" end
				for _, x in ipairs(res.steps) do steps[#steps + 1] = x end
				ms = ms + (type(res.ms) == "number" and res.ms or 0)
				return nil
			end
			local wps = type(stops[i].wps) == "table" and stops[i].wps or {}
			-- the lane the last waypoint was on: a second waypoint on the
			-- same lane ahead of the first is run on that lane already
			-- (searching from its end back to its start would draw a loop
			-- round the block the buses do not run). One behind it (its
			-- param back along the lane's way: the lane runs from the
			-- street's node0 when its from is node0, the param then grows
			-- along it) is reached round the block, so the lane again.
			-- Its way along not read: ahead, as before.
			-- [推測] that edgePos.param grows from the street's node0 to
			-- node1 whichever way the lane runs: not measured; the e2e
			-- (docs/e2e.md, "コードのコメントが「ゲームで未確認」としていること")
			-- reads paths and MOVE_PATH for two waypoints on a lane from node1 to
			-- node0
			local lastLane, lastParam = nil, nil
			local function ahead(w)
				if type(w.param) ~= "number" or type(lastParam) ~= "number" then return true end
				local sign = nil
				if w.from ~= nil and w.from == w.node0 then sign = 1
				elseif w.from ~= nil and w.from == w.node1 then sign = -1 end
				if sign == nil then return true end
				return (w.param - lastParam) * sign >= 0
			end
			for _, w in ipairs(wps) do
				if why == nil then
					local from = type(w) == "table" and nodeAt(w.from, w.fromI) or nil
					local to = type(w) == "table" and nodeAt(w.to, w.toI) or nil
					if from == nil or to == nil or type(w.entity) ~= "number" or type(w.index) ~= "number" then
						why = "waypointNotRead"
					elseif lastLane == w.entity .. ":" .. w.index and ahead(w) then
						lastParam = w.param
					else
						why = piece(from)
						if why == nil then
							-- the lane as read.findPath gives its steps: off the
							-- street's middle by its offset (read.laneOf), so the
							-- map draws it on its side, as the pieces round it
							local st = { entity = w.entity, index = w.index, dir = true }
							if read.laneOf then pcall(read.laneOf, st) end
							steps[#steps + 1] = st
							cur = to
							lastLane, lastParam = w.entity .. ":" .. w.index, w.param
						end
					end
				end
			end
			if why == nil then why = piece(b) end
			if why ~= nil then
				out.missed[#out.missed + 1] = { i = i, why = why }
			else
				local function at(st, text)
					return { node = text, station = st.station, terminal = st.terminal }
				end
				local da, aa = model.nodeText(a), model.nodeText(b)
				legs[i] = { source = "line", steps = steps, ms = ms, depart = da, arrive = aa, departKey = ka,
					arriveKey = kb, departAt = at(stops[i], da), arriveAt = at(stops[j], aa), waypoints = #wps,
					fromN = 1, toN = 1 }
				out.changed[#out.changed + 1] = i
			end
		end
	end
	return out
end

-- What the game's ways of a line hang on (model.useGameLine keeps them by
-- it): its stops with their terminals and waypoints, the nodes there, and
-- the streets read. Nil for what does not read.
local function lineWaysKey(m, stops, nodes, mode)
	if type(stops) ~= "table" or type(nodes) ~= "table" then return nil end
	local parts = { mode, tostring(m.streetsRev) }
	for i, st in ipairs(stops) do
		st = type(st) == "table" and st or {}
		local node = type(nodes[i]) == "table" and nodes[i][1] or nil
		parts[#parts + 1] = table.concat({ tostring(st.group), tostring(st.station), tostring(st.terminal),
			tostring(lanesMod.keyOf(node)) }, ":")
		for _, w in ipairs(type(st.wps) == "table" and st.wps or {}) do
			parts[#parts + 1] = type(w) == "table" and table.concat({ "w", tostring(w.entity), tostring(w.index),
				tostring(w.param) }, ":") or tostring(w)
		end
	end
	return table.concat(parts, "|")
end

-- The ways line k of a built, unchanged group of BHP's own ways is drawn
-- with (spec 3.3, 11.89): the game's of its line (model.gameLineLegs), leg
-- by leg; a leg whose way does not read as calc has it, BHP's way between
-- the platforms the line has. vl: { legs (calc's), calc }; plan: the ways
-- BHP would make the line on with its platforms its own to pick
-- (model.searchBhp): a leg that starts or ends elsewhere than the plan's
-- keeps the plan's nodes (planDepart, planArrive).
-- A tram leg whose game way does not read (its track is cut): on the
-- plan's platforms with streets without track it stays "bhp" (the red and
-- the rewrite, spec 11.50), else "lineBhp" (11.50 補った点 18); with no way
-- of BHP's either it is bhpMiss (missWhy "lineNoWay"), drawn as the plan's:
-- no cut leg, a 経路なし row only.
-- The game's answer is kept by line (m.lineWays) while the line and the
-- streets are the same: a setting changed and back asks nothing again.
-- The record, as before 11.89 of the legs off the plan's platforms only:
-- one entry "ways.line" when one changed or missed, one warn line a key
-- for those not drawn from the line. Returns model.gameLineLegs' answer
-- (changed and missed: every leg's). Main thread.
function model.useGameLine(m, g, k, line, vl, ents, plan)
	if line == nil or type(vl) ~= "table" or not model.ownWays(m, g) or planMod.status(m.state, g) ~= "built" then
		return nil
	end
	local stops = read.lineStops and read.lineStops(line) or nil
	local nodes = read.lineNodes and read.lineNodes(line) or nil
	local mode = planMod.mode(g) == "tram" and "TRAM" or "BUS"
	local n = type(vl.legs) == "table" and #vl.legs or 0
	local function copy(t)
		local c = {}
		for x, v in pairs(t) do c[x] = v end
		return c
	end
	m.lineWays = type(m.lineWays) == "table" and m.lineWays or {}
	local key = lineWaysKey(m, stops, nodes, mode)
	local kept = m.lineWays[line]
	local r
	if kept and key ~= nil and kept.key == key and kept.n == n then
		r = { changed = {}, missed = {} }
		for _, i in ipairs(kept.changed) do
			vl.legs[i] = copy(kept.legs[i])
			r.changed[#r.changed + 1] = i
		end
		for _, x in ipairs(kept.missed) do r.missed[#r.missed + 1] = { i = x.i, why = x.why } end
	else
		r = model.gameLineLegs(vl, stops, nodes, ents, mode)
		local entry = { key = key, n = n, changed = {}, missed = {}, legs = {} }
		local asked = key ~= nil and r.why == nil
		for _, i in ipairs(r.changed) do
			entry.changed[#entry.changed + 1] = i
			entry.legs[i] = copy(vl.legs[i])
		end
		for _, x in ipairs(r.missed) do
			entry.missed[#entry.missed + 1] = { i = x.i, why = x.why }
			-- (the game could not be asked: again the next time)
			if x.why == "notAsked" then asked = false end
		end
		m.lineWays[line] = asked and entry or nil
	end
	r.lineBhp, r.lineMiss = {}, {}
	if r.why ~= nil then return r end
	local planLegs = type(plan) == "table" and type(plan.legs) == "table" and plan.legs or {}
	-- whether leg i leaves or arrives elsewhere than the plan's
	local function moved(i)
		local p = planLegs[i]
		if type(p) ~= "table" or p.source ~= "bhp" or p.bhpMiss then return false end
		return lanesMod.keyOf(nodes[i][1]) ~= p.departKey or lanesMod.keyOf(nodes[i % n + 1][1]) ~= p.arriveKey
	end
	local offChanged, offMissed, offBhp = {}, {}, {}
	for _, i in ipairs(r.changed) do
		if moved(i) then
			offChanged[#offChanged + 1] = i
			vl.legs[i].planDepart, vl.legs[i].planArrive = planLegs[i].depart, planLegs[i].arrive
		end
	end
	for _, x in ipairs(r.missed) do
		local i = x.i
		local off = moved(i)
		if off then offMissed[#offMissed + 1] = x end
		local lg = copy(vl.legs[i])
		-- (no way of BHP's between the platforms the line has: drawn as the
		-- plan's, a miss all the same)
		if (lg.source ~= "bhp" or lg.bhpMiss) and type(planLegs[i]) == "table" and planLegs[i].source == "bhp"
			and not planLegs[i].bhpMiss then
			lg = copy(planLegs[i])
			lg.bhpMiss, lg.missWhy = true, "lineNoWay"
		end
		vl.legs[i] = lg
		lg.lineMissed = x.why
		if mode == "TRAM" then
			local function at(st, node)
				return { node = node, station = type(st) == "table" and st.station or nil,
					terminal = type(st) == "table" and st.terminal or nil }
			end
			if lg.source ~= "bhp" or lg.bhpMiss then
				lg.bhpMiss, lg.missWhy = true, "lineNoWay"
				r.lineMiss[#r.lineMiss + 1] = i
			elseif off or type(lg.newTrack) ~= "table" or #lg.newTrack == 0 then
				lg.source = "lineBhp"
				lg.departAt, lg.arriveAt = at(stops[i], lg.depart), at(stops[i % n + 1], lg.arrive)
				if off then lg.planDepart, lg.planArrive = planLegs[i].depart, planLegs[i].arrive end
				r.lineBhp[#r.lineBhp + 1] = i
				if off then offBhp[#offBhp + 1] = i end
			end
		end
	end
	if #offChanged > 0 or #offMissed > 0 then
		trace.add("ways.line", { group = g.id, k = k, line = line, mode = mode, changed = offChanged, missed = offMissed,
			lineBhp = #offBhp > 0 and offBhp or nil, lineMiss = #r.lineMiss > 0 and r.lineMiss or nil })
	end
	if #offMissed > 0 then
		local whys = {}
		for _, x in ipairs(offMissed) do whys[#whys + 1] = tostring(x.i) .. ":" .. tostring(x.why) end
		read.log("ways:line", "a built line's leg off the plan's terminal not drawn from the game's line: "
			.. table.concat(whys, ","), "warn", { what = "gameLineLegs (the leg stays BHP's)", group = g.id, k = k,
			line = line, got = table.concat(whys, ",") })
	end
	return r
end

-- The ways of line k of a built, unchanged group of BHP's own ways as the
-- window has them (spec 11.89): plan (model.searchBhp's, its platforms its
-- own to pick) turned into { plan's fields, legs = the way the game's line
-- runs (model.useGameLine), calc = BHP's ways by the settings now between
-- the platforms the line has }. calc is what the line would be made on by
-- 路線を作る (model.routeUpdate); search(fixed): it, searched
-- (fixed: model.lineFixed's nodes); the plan's own when its platforms are
-- the line's. When the line's stops are not the plan's or a platform does
-- not read there is no calc (no guess): plan itself, calcWhy = why. Main
-- thread.
function model.lineWaysOf(m, g, k, line, plan, ents, search)
	local fixed, why = model.lineFixed(line, ents, true)
	if not fixed then
		plan.calcWhy = why
		return plan
	end
	local n = #plan.legs
	local same = true
	for i, lg in ipairs(plan.legs) do
		if lg.source ~= "bhp" or lg.bhpMiss or lg.departKey ~= lanesMod.keyOf(fixed[i])
			or lg.arriveKey ~= lanesMod.keyOf(fixed[i % n + 1]) then same = false end
	end
	local calc = same and plan or search(fixed)
	local vl = {}
	for x, v in pairs(plan) do vl[x] = v end
	vl.calc, vl.legs = calc, {}
	for i, lg in ipairs(calc.legs) do vl.legs[i] = lg end
	model.useGameLine(m, g, k, line, vl, ents, plan)
	return vl
end

------------------------------------------------------------------------
-- the ways of a "BHP" bus group on the lane graph (spec 5.5, 5.7 3・4・6,
-- 11.36): its legs are BHP's own search (lanes.lua) with
-- the group's weights, built or not; a leg the graph does not reach is the
-- search above's (bhpMiss)
------------------------------------------------------------------------

-- The search of the ways of one recalculation (model.prepareWays) this
-- slow (ms, every BHP group's together) or slower is one info line (the
-- task of stage 6: 200 ms [仮]).
model.ROUTE_SEARCH_SLOW_MS = 200
-- At most this many missed legs a group's record lists (the rest counted)
model.ROUTE_MISS_LIST = 20

-- The top speed (m/s) of the consist chosen in the lines tab's foot for the
-- kind (mode: "tram", else the bus's; spec 3.5 6, 5.7 2: the cap of every
-- lane's speed); nil with the list empty (no cap).
function model.bhpMaxSpeed(m, mode)
	local ok, row = pcall(model.chosen, m, mode == "tram" and "tram" or "bus")
	if not ok or type(row) ~= "table" then return nil end
	local v = row.topSpeed
	if type(v) ~= "number" or v ~= v or v <= 0 then return nil end
	return v
end

-- The top speed (m/s) of each game line of the groups whose lines are drawn
-- as they run (m.lineSpeeds[line], spec 11.89): its slowest vehicle's
-- (consist.topSpeed); none with no vehicle, or none whose speed reads. From
-- the vehicles read for the window (m.live), the line read here only before
-- the first such read. Once a working out of the ways, so the ways follow a
-- change of the vehicles with no read of their own. Main thread.
function model.readLineSpeeds(m)
	local out = {}
	local function info(id) return read.modelInfo and read.modelInfo(id) or {} end
	for _, g in ipairs(m.state.groups or {}) do
		if g.lines and #g.lines > 0 and planMod.status(m.state, g) == "built" and model.ownWays(m, g) then
			local live = type(m.live) == "table" and type(m.live.vehicles) == "table" and m.live.vehicles[g.id] or nil
			for k, line in ipairs(g.lines) do
				local vs = {}
				if type(live) == "table" then
					for _, v in ipairs(live) do if v.k == k then vs[#vs + 1] = v end end
				elseif read.lineVehicles then
					local okV, list = pcall(read.lineVehicles, line)
					vs = okV and type(list) == "table" and list or {}
				end
				for _, v in ipairs(vs) do
					local speed = type(v) == "table" and consistMod.topSpeed(v.models, info) or nil
					if speed ~= nil and (out[line] == nil or speed < out[line]) then out[line] = speed end
				end
			end
		end
	end
	m.lineSpeeds = out
end

-- The top speed the ways of line k of g are worked out with (spec 11.89): a
-- built, unchanged line's own vehicles' (model.readLineSpeeds), so another
-- consist chosen for the next purchase says nothing of it; any other's, and
-- one with no speed read, the chosen consist's (model.bhpMaxSpeed; k nil:
-- that). Pure Lua.
function model.lineMaxSpeed(m, g, k)
	if k ~= nil and type(m) == "table" and type(m.lineSpeeds) == "table" and next(m.lineSpeeds) ~= nil
		and planMod.status(m.state, g) == "built" then
		local v = g.lines and m.lineSpeeds[g.lines[k]] or nil
		if v ~= nil then return v end
	end
	return model.bhpMaxSpeed(m, planMod.mode(g))
end

-- What a BHP group's ways hang on besides its stops: "bhp:" its weights
-- (weights.encodeFull: a tram group's four), its consist's top speed, and
-- how many times the lane graph was read (m.lanesStat.reads); a tram
-- group's also whether the hub is to get its track (model.tramGraph). nil
-- for a group whose ways are not BHP's now (model.ownWays): its keys stay
-- as they were. noReads: without the reads (the ways kept over opens,
-- model.keptLine: each open reads the lanes anew, and what they are is
-- set against the kept read itself). k: line k's (model.lineMaxSpeed); nil:
-- the group's, each of its lines' speeds when they are not one. Pure Lua.
function model.bhpToken(m, g, noReads, k)
	if not model.ownWays(m, g) then return nil end
	local mode = planMod.mode(g)
	local function text(v) return v and string.format("%.2f", v) or "-" end
	local speed = text(model.lineMaxSpeed(m, g, k or 1))
	for j = 2, k == nil and #(g.lines or {}) or 0 do
		local other = text(model.lineMaxSpeed(m, g, j))
		if other ~= text(model.lineMaxSpeed(m, g, j - 1)) then speed = speed .. "," .. other end
	end
	local reads = type(m) == "table" and type(m.lanesStat) == "table" and m.lanesStat.reads or 0
	local hub = mode == "tram" and hubPredicted(m) or nil
	return "bhp:" .. weights.encodeFull(planMod.routeUsed(g)) .. ":" .. speed
		.. (noReads and "" or (":" .. tostring(reads))) .. (hub ~= nil and (":hub" .. tostring(hub)) or "")
end

-- The residents of each street (lanes.homes), once a reading of the
-- streets: { rev, homes, stats }.
local function lanesHomes(m)
	local rev = m.streetsRev or 0
	if not (m.lanesHomes and m.lanesHomes.rev == rev) then
		local homes, stats = lanesMod.homes(m.snap and m.snap.streets or {}, m.buildings or {})
		m.lanesHomes = { rev = rev, homes = homes, stats = stats }
	end
	return m.lanesHomes
end

-- A lane graph key (lanes.nodeKey) as the record writes a node, "entity:
-- index" (model.nodeText's form); nil when it is none.
local function keyText(k)
	local e, i = lanesMod.nodeOf(k)
	if e == nil then return nil end
	return string.format("%d:%d", e, i)
end

-- The hub's platforms for lanes.hub, from its vehicle nodes (read.stopNodes,
-- the STATION.terminals of each station in order): terminal = the place of
-- the node among its station's [推測: a terminal with no vehicleNodeId
-- would shift the ones after it; none seen].
local function hubPlatforms(nodes)
	local out, per = {}, {}
	for _, x in ipairs(type(nodes) == "table" and nodes or {}) do
		local k = lanesMod.keyOf(x)
		if k ~= nil then
			local e = lanesMod.nodeOf(k)
			local t = per[e] or 0
			per[e] = t + 1
			out[#out + 1] = { terminal = t, node = k }
		end
	end
	return out
end

-- Puts on step (a lane of a BHP leg, the game's EdgeId: entity, index)
-- the side of its street the lane is on, as read.findPath's steps carry
-- it (game_read laneOf: off, ax, ay; roads.laneSide reads them, and the
-- map moves the line 5 px to that side, spec 3.3): off = the lane's
-- geometry.params.offset (metres left of its own direction), ax, ay =
-- its own direction along the street, conns[1] -> conns[2] told by the
-- street's ends (node0 -> node1 is x0, y0 -> x1, y1) [推測: a lane's
-- geometry runs from conns[1] to conns[2], as laneOf's pos[1] -> pos[2];
-- the e2e reads paths' sides of a BHP leg]. lane: the graph's edge
-- (lanes.build's). Nothing for a lane of no street read, one on the
-- middle, or one whose ends are neither of its street's (both inside it:
-- a street cut at two stops; the street's other lanes tell its side).
local function laneSideOf(step, lane, byId)
	if type(lane) ~= "table" or lane.kind ~= "street" or type(byId) ~= "table" then return end
	local s = byId[lane.entity]
	local off = lanesMod.num(lane.offset)
	if type(s) ~= "table" or off == nil or math.abs(off) < roads.LANE_SIDE_MIN then return end
	local fromE, toE = lanesMod.nodeOf(lane.from), lanesMod.nodeOf(lane.to)
	local d = nil
	if fromE == s.node0 or toE == s.node1 then
		d = 1
	elseif fromE == s.node1 or toE == s.node0 then
		d = -1
	end
	if d == nil or type(s.x0) ~= "number" or type(s.y0) ~= "number" or type(s.x1) ~= "number"
		or type(s.y1) ~= "number" then return end
	step.off, step.ax, step.ay = off, (s.x1 - s.x0) * d, (s.y1 - s.y0) * d
end

-- A way on the lane graph (lanes.search's answer) as read.findPath's steps,
-- each with its lane's side of the street.
local function laneSteps(m, G, res)
	local steps = {}
	for _, l in ipairs(res.lanes or {}) do
		local st = { entity = l.entity, index = l.index, dir = true }
		laneSideOf(st, G and G.edges and l.edge and G.edges[l.edge], m.streetById)
		steps[#steps + 1] = st
	end
	return steps
end

-- What a BHP group's legs are searched with, made once a group a search of
-- the ways (the carry-over of stage 5: hubCosts copies every lane): {
-- graph (m.lanes, a tram group's model.tramGraph; nil when it is not of
-- the streets read now), tram (it is the trams'), route
-- (plan.routeUsed), hub (lanes.hub of the group's hub, model.groupHub),
-- costs (lanes.costs with the group's weights and bus, then lanes.hubCosts:
-- W3 at a terminal hub, the hub's inside left out for a group that does
-- not stop at it), homes (lanes.homes' stats) }. k: line k's top speed
-- (model.lineMaxSpeed). Main thread (the hub's vehicle nodes are read).
function model.bhpContext(m, g, k)
	local mode = planMod.mode(g)
	local ctx = { route = planMod.routeUsed(g), tram = mode == "tram" or nil }
	local G = m.lanes
	if ctx.tram then G = model.tramGraph(m) end
	if G == nil or m.lanesRev ~= m.streetsRev then return ctx end
	ctx.graph = G
	local hm = lanesHomes(m)
	ctx.homes = hm.stats
	local c = lanesMod.costs(G, { route = ctx.route, maxSpeed = model.lineMaxSpeed(m, g, k), homes = hm.homes,
		streets = m.snap and m.snap.streets or {} })
	local hub = model.groupHub(m, g)
	local nodes = hub.group ~= nil and read.stopNodes and read.stopNodes(hub.group) or {}
	local terminal = (hub.candId ~= nil and hub.busReady == true) or hub.terminal == true
	ctx.hub = lanesMod.hub(G, { terminal = terminal, platforms = hubPlatforms(nodes) })
	ctx.costs = lanesMod.hubCosts(c, ctx.hub, { route = ctx.route, skip = g.noHub == true })
	return ctx
end

-- The automatic order of a BHP group (spec 5.7 5, 11.36 補った点 17): the
-- 2-opt of a loop and the nearest-first of an out-and-back count the
-- stops apart by the same cost as its legs (seconds, the mean of the two
-- ways), worked out once on the main thread (model.prepareWays: the
-- stops' vehicle nodes are read) into m.bhpOrder[g.id] and read by
-- compute (a recipe may draw the map: no game read there).

-- Whether g's automatic order is BHP's to weigh: a group of BHP's own ways
-- with no fixed order, neither a hand order nor the one it was built with
-- (those are not changed, spec 5.7 5).
local function bhpOrdered(m, g)
	return model.ownWays(m, g) and g.order == nil and builtOrder(m, g) == nil
end

-- What an order table is of: the group's weights, bus and lane graph
-- (model.bhpToken), its hub's station group, and its stops with theirs.
local function orderToken(m, g, hub, stops, noReads)
	local parts = { model.bhpToken(m, g, noReads) or "-", tostring(hub and hub.group), g.noHub and "nohub" or "hub" }
	for _, s in ipairs(stops or {}) do parts[#parts + 1] = tostring(s.id) .. "@" .. tostring(s.entity) end
	return table.concat(parts, "|")
end

-- The order table compute weighs g's automatic order by: m.bhpOrder[g.id]
-- when it is of g, its hub and stops now (orderToken) and has costs; nil
-- else (the order by the streets' metres, as a Vanilla group's). Pure Lua.
function model.bhpOrderTable(m, g, hub, stops)
	if type(m) ~= "table" or type(m.bhpOrder) ~= "table" or not bhpOrdered(m, g) then return nil end
	local t = m.bhpOrder[g.id]
	if type(t) ~= "table" or type(t.cost) ~= "table" or t.token ~= orderToken(m, g, hub, stops) then return nil end
	return t
end

-- Whether g's automatic order is to be weighed by BHP's costs that are
-- not worked out yet for its hub and stops now (model.bhpOrderCosts has
-- not run for them): its order by the streets' metres is for now. Once it
-- ran (also with no costs: no lane graph) it is not pending. Pure Lua.
-- With the base game's search off (m.vanillaOn false) model.prepareWays
-- works no costs out, so the order by the metres is the last: not pending.
function model.bhpOrderPending(m, g, hub, stops)
	if type(m) ~= "table" or type(g) ~= "table" or not m.vanillaOn or not bhpOrdered(m, g) then return false end
	return model.bhpOrderTried(m, g, hub, stops) == nil
end

-- g's order table when model.bhpOrderCosts has run for its hub and stops
-- now (with costs or not: no lane graph), else nil. Pure Lua.
function model.bhpOrderTried(m, g, hub, stops)
	if type(m) ~= "table" or type(g) ~= "table" or type(m.bhpOrder) ~= "table" or not bhpOrdered(m, g) then return nil end
	local t = m.bhpOrder[g.id]
	if type(t) == "table" and t.token == orderToken(m, g, hub, stops) then return t end
	return nil
end

------------------------------------------------------------------------
-- the ways of the BHP groups kept over opens: a large town's
-- カスタム groups took 0.6..0.86 s to search at each open of the planner
-- though nothing they are searched on had changed [計測]
------------------------------------------------------------------------

-- What is kept, by town (the GUI's Lua state [推測: made anew with a
-- load; kept past one, a town of another save is not taken, as its
-- streets and lanes are set against the kept], never in the save): { streets (copies of the streets read), areas, lanes (the lane
-- graph's read, game_read.readLanes'), homes (lanes.homes' residents by
-- street), lines = { [keptLine's key] = model.searchBhp's answer, copied },
-- orders = { [keptOrder's key] = an order table, copied } }. At most
-- KEPT_TOWNS towns, the last opened kept.
model.KEPT_TOWNS = 4
-- and at most this many lines' answers and order tables a town (each
-- change of the plan keeps new ones on the same streets): past it, those
-- kept are dropped and kept anew
model.KEPT_LINES = 200
local keptWays = { towns = {}, order = {} }

-- Forgets every town's kept ways (the tests; a load starts a new state).
function model.forgetWays()
	keptWays = { towns = {}, order = {} }
end

-- A copy of v, tables in tables too (a table met twice is copied once).
function inner.deepCopy(v, seen)
	if type(v) ~= "table" then return v end
	seen = seen or {}
	if seen[v] then return seen[v] end
	local out = {}
	seen[v] = out
	for k, x in pairs(v) do out[inner.deepCopy(k, seen)] = inner.deepCopy(x, seen) end
	return out
end
model.deepCopy = inner.deepCopy

-- Whether a and b hold the same values, tables in tables too (a NaN is
-- never the same: such a read is searched again). Pure Lua.
function inner.deepSame(a, b)
	if a == b then return a == a end
	if type(a) ~= "table" or type(b) ~= "table" then return false end
	for k, v in pairs(a) do
		if not inner.deepSame(v, b[k]) then return false end
	end
	for k in pairs(b) do
		if a[k] == nil then return false end
	end
	return true
end
model.deepSame = inner.deepSame

-- The streets as kept: each street's fields copied (a field changed on
-- the window's own table later is not in the kept one).
function inner.copyStreets(streets)
	local out = {}
	for i, e in ipairs(type(streets) == "table" and streets or {}) do
		local c = {}
		for k, v in pairs(type(e) == "table" and e or {}) do c[k] = v end
		out[i] = c
	end
	return out
end

-- The town's kept ways when they were searched on the streets and the
-- lane graph read now (model.sameStreets, the lane read the same), else a
-- new empty entry for them in its place; nil when nothing is to be kept
-- (no lane graph of the streets read now). Set against them once a
-- reading (m.keptCheck). entry.why: what the entry before differed in
-- ("none": no entry, "streets", "lanes"), nil when the same; homesWhy
-- "homes" when the residents by street were not the same (the kept ways
-- of the groups that weigh them dropped then); checkMs. Main thread.
function model.keptTown(m)
	if type(m) ~= "table" or m.town == nil or type(m.snap) ~= "table" then return nil end
	if m.lanes == nil or m.lanesRead == nil or m.lanesRev ~= m.streetsRev then return nil end
	local c = m.keptCheck
	if type(c) == "table" and c.rev == m.streetsRev and c.lanes == m.lanesRead and c.entry == keptWays.towns[m.town] then
		return c.entry
	end
	local watch = read.stopwatch and read.stopwatch() or function() return nil end
	local e = keptWays.towns[m.town]
	local why = nil
	if type(e) ~= "table" then
		why = "none"
	elseif not model.sameStreets(e.streets, e.areas, m.snap.streets, m.snap.streetAreas) then
		why = "streets"
	elseif not inner.deepSame(e.lanes, m.lanesRead) then
		why = "lanes"
	end
	local homes = lanesHomes(m).homes
	if why ~= nil then
		e = { streets = inner.copyStreets(m.snap.streets), areas = inner.deepCopy(m.snap.streetAreas), lanes = m.lanesRead,
			homes = inner.deepCopy(homes), lines = {}, orders = {} }
		keptWays.towns[m.town] = e
	else
		e.homesWhy = nil
		if not inner.deepSame(e.homes, homes) then
			-- the ways that weigh the residents dropped: searched again, and
			-- kept for the residents of now (those of the others stay)
			e.homes, e.homesWhy = inner.deepCopy(homes), "homes"
			local lines, orders = {}, {}
			local nl, no = 0, 0
			for k, x in pairs(e.lines) do if not x.homes then lines[k], nl = x, nl + 1 end end
			for k, x in pairs(e.orders) do if not x.homes then orders[k], no = x, no + 1 end end
			e.lines, e.orders, e.nLines, e.nOrders = lines, orders, nl, no
		end
	end
	-- the last opened last, kept or new (a town opened again unchanged is
	-- the last one too: one opened before it is the first dropped)
	local order = {}
	for _, t in ipairs(keptWays.order) do if t ~= m.town then order[#order + 1] = t end end
	order[#order + 1] = m.town
	while #order > model.KEPT_TOWNS do
		keptWays.towns[table.remove(order, 1)] = nil
	end
	keptWays.order = order
	e.why = why
	local ms = watch()
	e.checkMs = type(ms) == "number" and math.floor(ms * 10 + 0.5) / 10 or nil
	m.keptCheck = { rev = m.streetsRev, lanes = m.lanesRead, entry = e }
	return e
end

-- What a stop's ways are searched from besides the lane graph: its
-- vehicle nodes (read.stopNodes) and, with the platforms picked over the
-- round (spec 5.8), its platforms of the kind (read.kindPlatforms), as
-- one text; memo: { [entity] = text } of this search of the ways. Main
-- thread.
function inner.stopText(ent, kind, memo)
	local key = tostring(ent) .. "/" .. tostring(kind)
	if memo[key] ~= nil then return memo[key] end
	local parts = {}
	local nodes = ent ~= nil and read.stopNodes and read.stopNodes(ent) or {}
	for _, x in ipairs(type(nodes) == "table" and nodes or {}) do
		parts[#parts + 1] = tostring(lanesMod.keyOf(x))
	end
	if platformsMod.choice() == "round" and ent ~= nil and read.kindPlatforms then
		local okK, pl = pcall(read.kindPlatforms, ent, kind)
		parts[#parts + 1] = "|"
		for _, p in ipairs(okK and type(pl) == "table" and pl or {}) do
			parts[#parts + 1] = tostring(type(p) == "table" and lanesMod.keyOf(p.node)) .. "@"
				.. tostring(type(p) == "table" and p.station) .. ":" .. tostring(type(p) == "table" and p.terminal)
		end
	end
	memo[key] = table.concat(parts, ",")
	return memo[key]
end

-- What a BHP group's search hangs on besides its stops and the town's
-- streets and lanes: its kind, whether it stops at the hub, the hub's
-- station group and whether that is a terminal, its weights for the
-- residents (none: the residents do not count), and the nodes of the
-- hub's station. Returns the text and whether the residents count.
function inner.keptGroupText(m, g, memo)
	local hub = model.groupHub(m, g)
	local terminal = (hub.candId ~= nil and hub.busReady == true) or hub.terminal == true
	local homes = weights.value(planMod.routeUsed(g), "homes") ~= 0
	local kind = planMod.mode(g) == "tram" and "tram" or "bus"
	return table.concat({ tostring(g.kind), g.noHub and "nohub" or "hub", tostring(hub.group), terminal and "t" or "s",
		homes and "homes" or "nohomes", inner.stopText(hub.group, kind, memo) }, "|"), homes
end

-- The key line k of g's ways are kept by (model.lineKey without the lane
-- reads, keptGroupText, and the nodes of each stop), and whether the
-- residents count.
function model.keptLineKey(m, g, k, seq, hub, ents, memo)
	local kind = planMod.mode(g) == "tram" and "tram" or "bus"
	local text, homes = inner.keptGroupText(m, g, memo)
	local parts = { model.lineKey(m, g, k, seq, hub, true), text }
	for i = 1, #seq do parts[#parts + 1] = inner.stopText(ents[i], kind, memo) end
	return table.concat(parts, "#"), homes
end

-- The kept answer of model.searchBhp for key (a copy), when the town's
-- kept ways are of the streets, lanes and residents now (e: model.
-- keptTown's); else nil.
function model.keptLine(e, key)
	local x = type(e) == "table" and e.lines[key] or nil
	if x == nil then return nil end
	return inner.deepCopy(x.vl)
end

-- Keeps model.searchBhp's answer vl for key (a copy, before anything puts
-- the game line's legs or waypoints on it). Not one with a leg missed: the
-- game's search it went to sees more than the town's streets and lanes.
function model.keepLine(e, key, homes, vl)
	if type(e) ~= "table" or type(vl) ~= "table" then return false end
	for _, l in ipairs(type(vl.legs) == "table" and vl.legs or {}) do
		if type(l) ~= "table" or l.bhpMiss or l.source ~= "bhp" then return false end
	end
	if e.lines[key] == nil then
		e.nLines = (e.nLines or 0) + 1
		if e.nLines > model.KEPT_LINES then e.lines, e.nLines = {}, 1 end
	end
	e.lines[key] = { vl = inner.deepCopy(vl), homes = homes or nil }
	return true
end

-- The key g's order table is kept by (orderToken without the lane reads,
-- keptGroupText, the nodes of each stop), and whether the residents count.
function inner.keptOrderKey(m, g, hub, stops, memo)
	local kind = planMod.mode(g) == "tram" and "tram" or "bus"
	local text, homes = inner.keptGroupText(m, g, memo)
	local parts = { orderToken(m, g, hub, stops, true), text }
	for _, s in ipairs(stops) do parts[#parts + 1] = inner.stopText(s.entity, kind, memo) end
	return table.concat(parts, "#"), homes
end
model.keptOrderKey = inner.keptOrderKey

-- Works out g's order table (above) when it is not there for its hub and
-- stops now: from each stop (and the hub) one walk of the lane graph to
-- every other's platforms (lanes.searchAll; from all its own platforms:
-- the first leg's start, spec 5.7 3), the cheapest platform of each other
-- taken. ctxOf(g): the group's context (model.bhpContext, made once a
-- search of the ways). Returns the table when one was worked out now
-- (also one with no costs: no lane graph, why), nil when none was to be.
-- { token, serial, cost = { [from id] = { [to id] = s } } (the hub's id
-- "hub"; a pair the graph does not join is missing), pairs (joined, of
-- from -> to), missing, searches (walks), points, ms (the walks'), why
-- ("noGraph", "noCosts") }.
-- Main thread (read.stopNodes).
function model.bhpOrderCosts(m, g, ctxOf)
	if type(m) ~= "table" or type(m.state) ~= "table" or not bhpOrdered(m, g) then return nil end
	local hub = model.groupHub(m, g)
	local stops = planMod.placedGroupStops(m.state, g.id)
	if #stops == 0 then return nil end
	local token = orderToken(m, g, hub, stops)
	m.bhpOrder = m.bhpOrder or {}
	local old = m.bhpOrder[g.id]
	-- worked out (or tried with no graph) for these already
	if type(old) == "table" and old.token == token then return nil end
	m.bhpOrderSerial = (m.bhpOrderSerial or 0) + 1
	-- the table worked out at an open before on the same streets, lanes
	-- and stops (model.keptTown): its walks not done again
	local e = model.keptTown(m)
	local kkey, homes = nil, false
	if e then
		kkey, homes = inner.keptOrderKey(m, g, hub, stops, m.keptMemo or {})
		local x = e.orders[kkey]
		if x then
			local t = inner.deepCopy(x.t)
			t.token, t.serial, t.kept = token, m.bhpOrderSerial, true
			m.bhpOrder[g.id] = t
			return t
		end
	end
	local t = { token = token, serial = m.bhpOrderSerial }
	m.bhpOrder[g.id] = t
	model.fillOrderCosts(t, g, hub, stops, ctxOf)
	-- (one with costs: a table with none is of no lane graph)
	if e and kkey and type(t.cost) == "table" then
		local c = inner.deepCopy(t)
		c.token, c.serial = nil, nil
		if e.orders[kkey] == nil then
			e.nOrders = (e.nOrders or 0) + 1
			if e.nOrders > model.KEPT_LINES then e.orders, e.nOrders = {}, 1 end
		end
		e.orders[kkey] = { t = c, homes = homes or nil }
	end
	return t
end

-- Works BHP's costs between the hub and the stops out into t (above, also
-- what it returns), t.cost nil with no lane graph (t.why). Main thread.
function model.fillOrderCosts(t, g, hub, stops, ctxOf)
	t.pairs, t.missing, t.searches, t.points = 0, 0, 0, #stops + 1
	local ctx = type(ctxOf) == "function" and ctxOf(g) or {}
	-- the walks' own ms (the costs' are ctxMs): the e2e weighs them apart
	local watch = read.stopwatch and read.stopwatch() or function() return nil end
	local G, c = ctx.graph, ctx.costs
	if G == nil or c == nil then
		-- (as route.search's why: the costs failed, or no graph)
		t.why = ctx.failed and "noCosts" or "noGraph"
		return t
	end
	local pts = { { id = "hub", ent = hub.group } }
	for _, s in ipairs(stops) do pts[#pts + 1] = { id = s.id, ent = s.entity } end
	for _, p in ipairs(pts) do
		p.nodes = {}
		local list = p.ent ~= nil and read.stopNodes and read.stopNodes(p.ent) or {}
		for _, x in ipairs(type(list) == "table" and list or {}) do
			local k = lanesMod.keyOf(x)
			if k ~= nil then p.nodes[#p.nodes + 1] = k end
		end
	end
	local cost = {}
	for _, a in ipairs(pts) do
		cost[a.id] = {}
		local to = {}
		for _, b in ipairs(pts) do
			if b ~= a then
				for _, k in ipairs(b.nodes) do to[#to + 1] = k end
			end
		end
		local res = nil
		if #a.nodes > 0 and #to > 0 then
			res = lanesMod.searchAll(G, c, a.nodes, to)
			t.searches = t.searches + 1
		end
		for _, b in ipairs(pts) do
			if b ~= a then
				local best = nil
				for _, k in ipairs(b.nodes) do
					local r = res and res[k]
					local v = r and r.cost and r.cost.total
					if type(v) == "number" and v == v and (best == nil or v < best) then best = v end
				end
				cost[a.id][b.id] = best
				if best then t.pairs = t.pairs + 1 else t.missing = t.missing + 1 end
			end
		end
	end
	t.cost = cost
	local ms = watch()
	t.ms = type(ms) == "number" and math.floor(ms * 10 + 0.5) / 10 or nil
	return t
end

------------------------------------------------------------------------
-- the way round a loop one way runs, by its cost
------------------------------------------------------------------------
-- The order of a loop is chosen by the mean of each leg's two ways, so
-- which way round it runs is the setting's (route.orient) whatever it
-- costs: at a hub whose platforms run one way, the wrong way round is a
-- detour. So both ways round are worked out by the search the line itself
-- is made by, and the line runs the other way when that is clearly shorter
-- (route.shorterBack). The answers are those of m.vlines (model.lineKey),
-- so the way chosen is not searched again for the line, and compute (pure
-- Lua) tells the way from them, at once when the setting changes. The
-- table of BHP's costs (m.bhpOrder) does not do: it takes the cheapest
-- platform of each pair alone, which leaves a detour in the hub out.

-- Whether g's order is one whose way round is chosen: a loop one way on
-- its automatic order, not as built (that one stays as its lines run).
function model.wayChosen(m, g)
	return g.kind == "loop1" and g.order == nil and not planMod.routeBuilt(m.state, g)
end

-- One round by the ways searched (vl: model.searchBhp's or model.
-- searchLine's answer): its cost in seconds (own: BHP's) or its metres,
-- and how its platforms were picked ("round", or "greedy": leg by leg); or
-- nil and why it cannot be counted: a leg without its own way ("bhpMiss",
-- "none", "self"), metres not read ("noLength"), or the platforms left leg
-- by leg for this time only ("error", "tooManyAll"). Pure Lua.
function model.wayRound(vl, own)
	local pc = type(vl.platformChoice) == "table" and vl.platformChoice or {}
	if pc.why == "error" or pc.why == "tooManyAll" then return nil, pc.why end
	local sum = 0
	for _, l in ipairs(vl.legs or {}) do
		if own and l.bhpMiss then return nil, "bhpMiss" end
		if l.source ~= (own and "bhp" or "vanilla") then return nil, tostring(l.source) end
		local v = nil
		if own then v = type(l.cost) == "table" and l.cost.total or nil else v = model.wayMetres(l) end
		if type(v) ~= "number" or v ~= v then return nil, "noLength" end
		sum = sum + v
	end
	local round = pc.mode == "round" and (pc.why == nil or pc.why == "single")
	return sum, round and "round" or "greedy", pc.why
end

-- The keys of a loop's two ways round (order: as asked, route.orders'), its
-- stops both ways, and the two keys as one, the same whichever is asked.
function model.wayKeys(m, g, hub, order)
	local back = {}
	for i = #order, 1, -1 do back[#back + 1] = order[i] end
	local seq, seqBack = route.lineStops(g.kind, hub, order, g.noHub), route.lineStops(g.kind, hub, back, g.noHub)
	local a, b = model.lineKey(m, g, 1, seq, hub), model.lineKey(m, g, 1, seqBack, hub)
	return { asked = a, back = b, seq = seq, seqBack = seqBack, pair = a < b and a .. "\n" .. b or b .. "\n" .. a }
end

-- Why two ways round are not to be compared though the ways are there
-- (m.wayMiss[pair]: a search that failed; the pairs of platforms past the
-- recalculation's, which must not turn a line later only because there is
-- room again); of the ways searched now (m.vlines), so gone with them.
function model.wayMissed(m, pair, why)
	local t = m.wayMiss
	if why ~= nil then
		if type(t) ~= "table" or t.of ~= m.vlines then
			t = { of = m.vlines, why = {} }
			m.wayMiss = t
		end
		t.why[pair] = why
	end
	return type(t) == "table" and t.of == m.vlines and t.why[pair] or nil
end

-- Which way round g runs, for the order asked: { turned, ways (the
-- record's: { asked, back, unit } or { why }), pending (a way is still to
-- be searched, model.settleWay), held (the answer before, given on) }. Until it
-- is known, the answer last given for the same order, else as asked. While
-- a build runs that answer stays: the streets it lays drop the ways
-- searched, and the lines must be made in the order the map showed. Pure
-- Lua.
function model.wayOf(m, g, hub, order)
	-- (fewer than three places: the same round both ways)
	if #order + (g.noHub and 0 or 1) < 3 then return { turned = false, ways = { why = "single" } } end
	if not m.vanillaOn then return { turned = false, ways = { why = "noSearch" } } end
	local ids = {}
	for i, s in ipairs(order) do ids[i] = tostring(s.id) end
	local asked = table.concat(ids, ",")
	m.wayLast = m.wayLast or {}
	local last = m.wayLast[g.id]
	if last and last.asked ~= asked then last = nil end
	local vlines = m.vlines or {}
	local keys = model.wayKeys(m, g, hub, order)
	local own = model.ownWays(m, g)
	local function no(why)
		if why == "tooManyAll" then model.wayMissed(m, keys.pair, why) end
		return { turned = false, ways = { why = why } }
	end
	local function told()
		local miss = model.wayMissed(m, keys.pair)
		if miss then return no(miss) end
		local A, B = vlines[keys.asked], vlines[keys.back]
		-- (one that cannot be counted is enough, whichever way is asked: the
		-- setting changed asks nothing again)
		local a, pickA, whyA, b, pickB, whyB
		if A then a, pickA, whyA = model.wayRound(A, own) end
		if A and a == nil then return no(pickA) end
		if B then b, pickB, whyB = model.wayRound(B, own) end
		if B and b == nil then return no(pickB) end
		if a == nil or b == nil then return nil end
		-- (one with its platforms over the round, one leg by leg: not the
		-- same measure)
		if pickA ~= pickB then return no(pickA == "greedy" and whyA or whyB or "greedy") end
		return { turned = route.shorterBack(a, b), ways = { asked = a, back = b, unit = own and "s" or "m" } }
	end
	local r = not (last and model.isBusy(m)) and told() or nil
	if r then
		m.wayLast[g.id] = { asked = asked, turned = r.turned, ways = r.ways }
		return r
	end
	if last then
		return { turned = last.turned, ways = last.ways, pending = true, held = true }
	end
	return { turned = false, ways = { why = "pending" }, pending = true }
end

-- Whether g's way round is still to be worked out by model.prepareWays:
-- its two ways' keys (model.wayKeys), nil when not (or not now: a build
-- runs on the answer before it). hub: model.groupHub's, the one the stops
-- are then set against.
function model.wayToSettle(m, g, hub)
	if not m.vanillaOn or not model.wayChosen(m, g) then return nil end
	local info = model.routeInfo(m, g)
	if not info.wayPending or info.wayHeld and model.isBusy(m) or not info.wayAsked then return nil end
	return model.wayKeys(m, g, hub, info.wayAsked)
end

-- Works out the ways of the two rounds not searched yet: search(seq, key)
-- gives one's answer. The other way round only when the one asked can be
-- counted. A search that fails: the way asked stays (one warn; not tried
-- again on the same ways). The group's order is worked out again then
-- (m.waySerial, routeKey). Main thread.
function model.settleWay(m, g, keys, search)
	local ok, err = pcall(function()
		if m.vlines[keys.asked] == nil then m.vlines[keys.asked] = search(keys.seq, keys.asked) end
		if model.wayRound(m.vlines[keys.asked], model.ownWays(m, g)) and m.vlines[keys.back] == nil then
			m.vlines[keys.back] = search(keys.seqBack, keys.back)
		end
	end)
	if not ok then
		model.wayMissed(m, keys.pair, "error")
		read.log("model:loopway", "the two ways round a loop not compared: " .. tostring(err), "warn",
			{ what = "settleWay (the way round as asked)", group = g.id, got = tostring(err) })
	end
	m.waySerial = m.waySerial or {}
	m.waySerial[g.id] = (m.waySerial[g.id] or 0) + 1
end

-- One leg of BHP's own search (lanes.search's res) as model.searchBhp
-- keeps it: { source = "bhp", steps, bhpEdges, cost, ms, noDir, graph,
-- newTrack (a tram group's: the streets of it that get track), turnBack,
-- hubPredicted, depart, arrive, fromN, toN, departKey, arriveKey,
-- hubTerminal, hubLoops, hubLoopUnknown }. ctx: model.bhpContext's (tram).
function model.bhpLeg(m, G, ctx, res, ms, fromN, toN)
	local steps = laneSteps(m, G, res)
	local cost = {}
	for k, v in pairs(res.cost or {}) do cost[k] = v end
	local noDir = 0
	for _, e in ipairs(res.edges or {}) do if e.dir == nil then noDir = noDir + 1 end end
	local newTrack, hubPred = nil, nil
	if ctx.tram then
		local had = {}
		for _, l in ipairs(res.lanes or {}) do
			local e = G.edges[l.edge]
			if e and e.hub then hubPred = true end
			if e and e.lay and e.kind == "street" and not had[e.entity] then
				had[e.entity] = true
				newTrack = newTrack or {}
				newTrack[#newTrack + 1] = e.entity
			end
		end
	end
	return { source = "bhp", steps = steps, bhpEdges = res.edges, cost = cost, ms = ms, noDir = noDir,
		graph = ctx.tram and "tram" or nil, newTrack = newTrack, turnBack = res.turnBack, hubPredicted = hubPred,
		depart = keyText(res.from), arrive = keyText(res.to), fromN = fromN, toN = toN,
		departKey = res.from, arriveKey = res.to,
		hubTerminal = res.hubTerminal, hubLoops = res.hubLoops, hubLoopUnknown = res.hubLoopUnknown }
end

-- Each platform of a terminal hub with the mouths it is entered and left
-- by without going round (lanes.hubWays' 0 loops), as one text for the
-- record (route.search's hubs[].sides; three tables deep at most):
-- "<terminal> in <mouth>,… out <mouth>,…; …", "-" for none; nil when the
-- hub's ways are not told.
local function hubSides(G, hub)
	local ok, ways = pcall(lanesMod.hubWays, G, hub)
	if not ok or type(ways) ~= "table" then return nil end
	local parts = {}
	for _, p in ipairs(type(hub.platforms) == "table" and hub.platforms or {}) do
		local w = type(p) == "table" and ways[p.key] or nil
		if w then
			local side = {}
			for _, name in ipairs({ "ins", "outs" }) do
				local list = {}
				for mth, l in pairs(w[name]) do if l == 0 then list[#list + 1] = keyText(mth) end end
				table.sort(list)
				side[#side + 1] = #list > 0 and table.concat(list, ",") or "-"
			end
			parts[#parts + 1] = string.format("%s in %s out %s", tostring(p.terminal), side[1], side[2])
		end
	end
	return table.concat(parts, "; ")
end

-- The ways of one line of a BHP group (seq: route.lineStops; ents: their
-- station groups, seqEntities), in model.searchLine's form: { legs = { {
-- source = "bhp", steps (the lanes as the game's steps: entity, index; the
-- record's edges and the map's way read them as the base game's),
-- bhpEdges (lanes.search's edges: street id and dir), cost = { time,
-- turn, homes, hub, total } (s), hubTerminal, hubLoops, hubLoopUnknown,
-- ms, depart, arrive ("entity:index"), fromN, toN } }, fromLine = false,
-- bhp = the record's counts, hub = the hub's platform the legs into and
-- out of it picked together: { terminal, node (its key), same (the
-- platforms of the same way: { {terminal, key} }, nil when not told),
-- how (lanes.sameWay's how or why), mouthIn, mouthOut } or nil (no pair) }.
-- Each leg from the platform the leg before arrived at (from every
-- platform of its stop for the first, and after a leg that missed), to
-- the cheaper platform of the next stop (spec 5.7 3), the round once more
-- until a leg arrives where it did (as model.searchLine). With the hub in
-- the line (not noHub), the leg into it and the leg out of it are picked
-- together (lanes.hubLegs, spec 5.7 4; a hub by the street: the cheaper
-- platform, as any stop).
-- A leg the graph does not reach (no graph, a stop with no vehicle node,
-- its platforms not in the graph, no way) is the leg of model.searchLine
-- (the game's search, asked once for the line when one misses), with
-- bhpMiss = true and missWhy ("noGraph", "noNode", "fromOff", "toOff",
-- "noWay"); no waypoint is put on it (spec 5.7 6). A tram group's is not
-- asked of the game (spec 5.7 6, 11.44): source "none", no way; "self" only
-- where a stop has no vehicle node yet (the hub's stop still to place) or
-- the line no second stop [補った点].
-- A tram group's leg also has graph = "tram", newTrack (the streets it
-- runs on that get track), turnBack (the dead ends it turns back at) and
-- hubPredicted (it runs through the hub's station that is to get track).
-- Main thread (the stops' vehicle nodes; the game's search for a miss).
function model.searchBhp(m, g, seq, ents, line, ctx)
	ctx = type(ctx) == "table" and ctx or {}
	local n = #seq
	local G, c = ctx.graph, ctx.costs
	local stat = { legs = n, bhp = 0, miss = 0, cost = 0, ms = 0, misses = {}, noDir = 0, hubs = {} }
	local per = {}
	-- ctx.fixed ({ [i] = node }): stop i's one platform, the game line's
	-- (a cut group's rewrite keeps every stop's, spec 4.5, 11.50): no hub
	-- pair, no round over the platforms
	local fixed = type(ctx.fixed) == "table" and ctx.fixed or nil
	for i = 1, n do
		if fixed and fixed[i] ~= nil then
			per[i] = { fixed[i] }
		else
			per[i] = ents[i] ~= nil and read.stopNodes and read.stopNodes(ents[i]) or {}
		end
	end
	local legs, arrivedAt, carry = {}, {}, nil
	local function watch() return read.stopwatch and read.stopwatch() or function() return nil end end
	local function inGraph(list)
		for _, x in ipairs(list) do
			local k = lanesMod.keyOf(x)
			if k ~= nil and G.out[k] ~= nil then return true end
		end
		return false
	end
	local function missWhy(from, to)
		if G == nil then return ctx.failed and "noCosts" or "noGraph" end
		if #from == 0 or #to == 0 then return "noNode" end
		if not inGraph(from) then return "fromOff" end
		if not inGraph(to) then return "toOff" end
		return "noWay"
	end
	local function found(res, ms, fromN, toN) return model.bhpLeg(m, G, ctx, res, ms, fromN, toN) end
	-- leg i from where the last arrived (or its stop's platforms) to the
	-- next stop's
	local function plain(i)
		local from = carry ~= nil and { carry } or per[i]
		local to = per[i % n + 1]
		local w = watch()
		local res = (G ~= nil and n >= 2) and lanesMod.search(G, c, from, to) or nil
		if res then
			legs[i] = found(res, w(), #from, #to)
			carry = res.to
		else
			legs[i] = { miss = n < 2 and "noNode" or missWhy(from, to) }
			carry = nil
		end
		arrivedAt[i] = carry
	end
	-- the hub is the line's first stop (route.lineStops): its last leg in
	-- and its first leg out, together
	local hub = ctx.hub
	-- the hub's platform the legs picked (nil: none paired)
	local hubPick = nil
	local pairAt = n >= 2 and not g.noHub and G ~= nil and type(hub) == "table" and type(hub.platforms) == "table"
		and #hub.platforms > 0 and not fixed
	local function pair()
		local from, to = carry ~= nil and { carry } or per[n], per[2]
		local w = watch()
		local p = lanesMod.hubLegs(G, c, hub, from, to)
		local ms = w()
		local rec = { kind = hub.kind, platforms = #hub.platforms, loopLanes = hub.loops, entries = hub.entries,
			mixed = hub.mixed, mouthsIn = hub.mouthsIn, mouthsOut = hub.mouthsOut, unknown = hub.unknown, why = hub.why,
			tried = #hub.platforms, reached = 0 }
		if p then
			legs[n] = found(p.arrive, ms, #from, #hub.platforms)
			legs[1] = found(p.depart, 0, #hub.platforms, #to)
			carry = p.depart.to
			arrivedAt[n], arrivedAt[1] = p.arrive.to, carry
			rec.terminal, rec.loops, rec.together, rec.reached = p.hubTerminal, p.hubLoops, p.together, p.reached
			-- the platform picked and those of the same way (the build's hub
			-- stop, spec 4.5 5; stage 11), each platform's mouths in and out
			-- without going round (the carry-over of stages 5 and 6)
			hubPick = { terminal = p.hubTerminal, node = p.hubNode, same = p.same, how = p.sameHow,
				mouthIn = p.mouthIn, mouthOut = p.mouthOut }
			rec.same = type(p.same) == "table" and #p.same or nil
			rec.sameHow, rec.mouthIn, rec.mouthOut = p.sameHow, keyText(p.mouthIn), keyText(p.mouthOut)
			rec.sides = hubSides(G, hub)
		else
			-- no platform of the hub has both ways (the logging policy: what
			-- was tried, the legs going on one by one): the leg in alone;
			-- the leg out stays as first searched
			plain(n)
			hubPick = nil
		end
		stat.hubs[#stat.hubs + 1] = rec
		return p ~= nil
	end
	if pairAt then
		plain(1)
		local first = arrivedAt[1]
		for i = 2, n - 1 do plain(i) end
		local paired = pair()
		-- the leg out of the hub arrives elsewhere than first searched: the
		-- legs after it again, until one arrives where it did, and the hub's
		-- pair once more when none did. Not when no pair was made: the leg
		-- out is the first search's still, and carry is where the leg in
		-- arrived at the hub (the next leg would have
		-- been searched from the hub)
		if paired and carry ~= nil and carry ~= first then
			local settled = false
			for i = 2, n - 1 do
				local before = arrivedAt[i]
				plain(i)
				if carry ~= nil and carry == before then
					settled = true
					break
				end
			end
			if not settled then pair() end
		end
	else
		for i = 1, n do plain(i) end
		-- the round goes on (model.searchLine): the first leg from where the
		-- last arrived, until a leg arrives where it did before
		if carry ~= nil and n >= 2 then
			for i = 1, n do
				local before = arrivedAt[i]
				plain(i)
				if carry == nil or carry == before then break end
			end
		end
	end
	-- spec 4.5 5b (11.37): every stop's platform is where its leg in
	-- arrived, so the leg out must leave from there. The rounds above can
	-- leave a leg out of step with the one before it: the hub's pair made
	-- again moves where leg 1 arrives (the legs after it were searched from
	-- the old one), and a loop with no hub that does not settle in a round
	-- ends with its last leg arriving elsewhere than leg 1 departs. One
	-- pass from the front searches again each leg whose start is not where
	-- the leg before arrived (from there), the leg closing the ring to the
	-- one platform it must reach (the hub's picked platform, else the
	-- platform leg 1 leaves from). Leg 1 and the hub's pair are never
	-- searched again, so the pass is one round: at most n - 1 searches
	-- (stat.again). A leg that cannot reach is bhpMiss (missWhy "settle").
	stat.again = 0
	if n >= 2 and G ~= nil then
		local close = nil
		if hubPick ~= nil and hubPick.node ~= nil then
			close = hubPick.node
		elseif legs[1] and legs[1].source == "bhp" then
			close = legs[1].departKey
		end
		for i = 2, n do
			local prev, lg = legs[i - 1], legs[i]
			local want = (prev and prev.source == "bhp") and prev.arriveKey or nil
			local last = i == n and close ~= nil
			local off = false
			if lg and lg.source == "bhp" then
				if want ~= nil and lg.departKey ~= want then off = true end
				if last and lg.arriveKey ~= close then off = true end
			end
			if off then
				stat.again = stat.again + 1
				local from = want ~= nil and { want } or per[i]
				local to = last and { close } or per[i % n + 1]
				local w = watch()
				local res = lanesMod.search(G, c, from, to)
				if res then
					local keep = lg
					legs[i] = found(res, w(), #from, #to)
					-- (the hub's leg in: its platform as the pair picked it)
					if last and hubPick ~= nil then
						legs[i].hubTerminal, legs[i].hubLoopUnknown = keep.hubTerminal, keep.hubLoopUnknown
					end
				else
					legs[i] = { miss = "settle" }
				end
			end
		end
	end
	-- the platforms over the whole round (spec 5.8, 11.49): the legs above
	-- are greedy's (the commit before 11.49, also its record); round puts
	-- in their place the legs between the platforms whose round is least
	local pf = { mode = platformsMod.choice() }
	if fixed then pf.why = "fixed" end
	if pf.mode == "round" and n >= 2 and G ~= nil and not fixed then
		local okR, errR = pcall(model.bhpRound, m, g, seq, ents, ctx, legs, hubPick, per, found, pf)
		if not okR then
			-- (greedy's legs stay: the logging policy's "switched to another way")
			pf.why = "error"
			read.log("bhpplatform:round", "the BHP round's platforms not worked out: " .. tostring(errR), "warn",
				{ what = "bhpRound (the legs as picked leg by leg)", group = type(g) == "table" and g.id or nil,
				got = tostring(errR) })
		elseif pf.used then
			hubPick = pf.hubPick
			-- (every stop leaves where it arrived by the round itself; the
			-- record keeps the settling greedy's pass ran: stat.again)
			pf.greedyAgain = stat.again
		end
		pf.used, pf.hubPick = nil, nil
	end
	-- the legs missed: the search above's, the game's search asked once
	local fallback = nil
	for i = 1, n do
		local lg = legs[i]
		if lg.source == "bhp" then
			stat.bhp = stat.bhp + 1
			stat.cost = stat.cost + (lg.cost.total or 0)
			stat.ms = stat.ms + (type(lg.ms) == "number" and lg.ms or 0)
			stat.noDir = stat.noDir + (lg.noDir or 0)
		else
			local out = {}
			if ctx.tram then
				-- a tram group's does not go back to the game's search
				local a, b = per[i], per[i % n + 1]
				out.source = (n < 2 or #a == 0 or #b == 0) and "self" or "none"
				out.graph, out.fromN, out.toN = "tram", #a, #b
			else
				if fallback == nil then fallback = model.searchLine(planMod.mode(g), ents, n, line) end
				local v = fallback and fallback.legs and fallback.legs[i] or { source = "self" }
				for k, x in pairs(v) do out[k] = x end
			end
			out.bhpMiss, out.missWhy = true, lg.miss
			legs[i] = out
			stat.miss = stat.miss + 1
			local a, b = seq[i], seq[i % n + 1]
			if #stat.misses < model.ROUTE_MISS_LIST then
				stat.misses[#stat.misses + 1] = { i = i, from = a and a.name or "?", to = b and b.name or "?",
					why = lg.miss, source = out.source }
			end
		end
	end
	-- where each leg left and arrived: the node and its station and
	-- terminal (paths' depart and arrive, spec 4.5 5b, 8); a missed leg's
	-- from the game's search's nodes
	model.legPlaces(legs, ents, n)
	return { legs = legs, fromLine = false, bhp = stat, hub = hubPick, platformChoice = pf }
end

-- The platform of stop i a line's legs leave from and arrive at, as the
-- legs picked them (spec 4.5 5b): the hub's pick, else the leg in's
-- arrive, else (the leg in missed) the leg out's depart; nil for none.
-- legs: model.searchBhp's (source "bhp" with arriveKey, departKey, or a
-- miss), or model.searchLine's. Pure Lua.
local function pickedAt(legs, i, n, hubNode, ok)
	if i == 1 and hubNode ~= nil then return hubNode end
	local into, outOf = legs[(i - 2) % n + 1], legs[i]
	if type(into) == "table" and ok(into) and into.arriveKey ~= nil then return into.arriveKey end
	if type(outOf) == "table" and ok(outOf) and outOf.departKey ~= nil then return outOf.departKey end
	return nil
end
model.pickedAt = pickedAt

-- The metres of a way on the lane graph (lanes.search's answer): its lanes'
-- lengths summed (nil when no lane reads one).
local function lanesLength(G, res)
	local s, any = 0, false
	for _, l in ipairs(type(res) == "table" and res.lanes or {}) do
		local e = G.edges[l.edge]
		local v = e and lanesMod.num(e.length) or nil
		if v then s, any = s + v, true end
	end
	if not any then return type(res) == "table" and #(res.lanes or {}) == 0 and 0 or nil end
	return s
end

-- The round of a BHP line (spec 5.8, 11.49 §3): after model.searchBhp's
-- legs leg by leg (greedy's), each stop's platforms of its kind (the hub's:
-- ctx.hub's platforms; the others: read.kindPlatforms, those of the lane
-- graph G) are the candidates (platforms.prepare, "starts": one
-- lanes.searchAll from each to every platform of the next stop), the
-- costs the lanes' (s, as the legs are picked by), and the one platform a
-- stop with the least round (platforms.solve). When a stop's pick is not
-- greedy's, every leg is put in place by the leg between the picks (a leg
-- with no way for any pair keeps greedy's), and the hub's pick with its
-- mouths and the platforms of the same way (lanes.hubMouths, lanes.sameWay;
-- a hub by the street "street"). Fills pf (the record: searches,
-- greedySearches (none counted: the legs above), ms, dpMs, round, greedy,
-- roundM, greedyM, changed, capped, dead, why; used and hubPick when the
-- legs were put in place). Main thread (the stops' platforms).
function model.bhpRound(m, g, seq, ents, ctx, legs, hubPick, per, found, pf)
	local G, c = ctx.graph, ctx.costs
	local n = #seq
	local watch = read.stopwatch and read.stopwatch() or function() return nil end
	local hub = ctx.hub
	local hubIn = not g.noHub and type(hub) == "table" and type(hub.platforms) == "table" and #hub.platforms > 0
	local cands, termOf = {}, {}
	for i = 1, n do
		local list = {}
		if i == 1 and hubIn then
			for _, p in ipairs(hub.platforms) do
				if type(p) == "table" and p.key ~= nil then
					list[#list + 1] = p.key
					termOf[p.key] = p.terminal
				end
			end
		else
			local src = nil
			if read.kindPlatforms and ents[i] ~= nil then
				local okK, pl = pcall(read.kindPlatforms, ents[i], ctx.tram and "tram" or "bus")
				-- (none of the kind read, e.g. a street stop whose track is not
				-- laid yet: read.stopNodes' as before 11.49)
				if okK and type(pl) == "table" and #pl > 0 then
					src = {}
					for _, p in ipairs(pl) do if type(p) == "table" then src[#src + 1] = p.node end end
				end
			end
			for _, x in ipairs(src or per[i] or {}) do
				local k = lanesMod.keyOf(x)
				if k ~= nil and G.out[k] ~= nil then list[#list + 1] = k end
			end
		end
		cands[i] = list
	end
	local function isBhp(lg) return lg.source == "bhp" end
	local greedy = {}
	for i = 1, n do greedy[i] = pickedAt(legs, i, n, hubIn and hubPick and hubPick.node or nil, isBhp) end
	local prep = platformsMod.prepare(cands, greedy, n, "starts")
	pf.capped = prep.capped
	if prep.why then
		pf.why = prep.why
		pf.ms = watch()
		return
	end
	-- the costs: one walk from each candidate to the next stop's (walkMs:
	-- a leg's walks' ms, the leg's own when it is made again)
	local raw, cost, len, walkMs = {}, {}, {}, {}
	local searches = 0
	for i = 1, n do
		local A, B = prep.cands[i], prep.cands[i % n + 1]
		raw[i], cost[i], len[i] = {}, {}, {}
		walkMs[i] = 0
		for a = 1, #A do
			local before = watch()
			local res = lanesMod.searchAll(G, c, { A[a] }, B)
			local after = watch()
			if type(before) == "number" and type(after) == "number" then walkMs[i] = walkMs[i] + (after - before) end
			searches = searches + 1
			raw[i][a], cost[i][a], len[i][a] = {}, {}, {}
			for b = 1, #B do
				local r = type(res) == "table" and res[B[b]] or nil
				if type(r) == "table" and type(r.cost) == "table" and type(r.cost.total) == "number" then
					raw[i][a][b], cost[i][a][b], len[i][a][b] = r, r.cost.total, lanesLength(G, r)
				end
			end
		end
	end
	pf.searches = searches
	local searchMs = watch()
	local r = platformsMod.solve(prep, cost, greedy)
	local dead = {}
	for _, i in ipairs(r.dead) do dead[i] = true end
	pf.round, pf.greedy, pf.changed, pf.why = r.round, r.greedy, r.changed, r.why
	pf.dead = #r.dead > 0 and #r.dead or nil
	local gAt = {}
	for i = 1, n do
		for j, k in ipairs(prep.cands[i]) do if greedy[i] ~= nil and k == greedy[i] then gAt[i] = j end end
	end
	pf.roundM = platformsMod.sum(len, r.at, n, dead)
	pf.greedyM = platformsMod.sum(len, gAt, n, dead)
	if r.why == nil and r.changed > 0 then
		for i = 1, n do
			local x = not dead[i] and raw[i][r.at[i]] and raw[i][r.at[i]][r.at[i % n + 1]] or nil
			if x then legs[i] = found(x, walkMs[i] or 0, 1, 1) end
		end
		pf.used = true
		if hubIn then
			local key = r.pick[1]
			local arrive = raw[n][r.at[n]] and raw[n][r.at[n]][r.at[1]] or nil
			local depart = raw[1][r.at[1]] and raw[1][r.at[1]][r.at[2]] or nil
			local unknown = (hub.kind == "terminal" and hub.unknown) and true or nil
			local h = { terminal = termOf[key], node = key }
			if hub.kind == "terminal" then
				h.mouthIn, h.mouthOut = lanesMod.hubMouths(G, hub, arrive, depart)
				h.same, h.how = lanesMod.sameWay(G, hub, key, h.mouthIn, h.mouthOut)
			else
				h.how = "street"
			end
			for _, i in ipairs({ n, 1 }) do
				local lg = legs[i]
				if type(lg) == "table" and lg.source == "bhp" then
					lg.hubTerminal, lg.hubLoopUnknown = termOf[key], unknown
					lg.hubLoops = lg.hubLoops or 0
				end
			end
			pf.hubPick = h
		end
	end
	local total = watch()
	pf.ms = total
	pf.dpMs = (type(total) == "number" and type(searchMs) == "number") and total - searchMs or nil
end

-- The platform each stop of a BHP line takes (spec 4.5 5・5b, 11.37): vl = model.searchBhp's ways of the line, stops
-- = its stops in order (route.lineStops: the hub first unless noHub; a
-- stop with terminal = true is a bus terminal). Returns { [i] = { node
-- (the platform's vehicle node key), from ("arrive": the leg in's;
-- "depart": the leg out's, when the leg in is bhpMiss), alts ("station":
-- the other passenger bus platforms of its own station; "none": a bus
-- terminal that is not the hub) } or { why =
-- "noLeg" (neither leg is BHP's way: the game's platform) } }. The hub
-- stop is left out when its legs were paired (vl.hub: 4.5 5, the build's
-- hub); a hub with no pair is as any stop (4.5 5 の末尾), its alternatives
-- its station's (as a hub whose way is not known) [補った点].
-- Pure Lua.
function model.stopPlatforms(vl, stops, noHub)
	local out = {}
	local legs = type(vl) == "table" and type(vl.legs) == "table" and vl.legs or {}
	local n = #legs
	if type(stops) ~= "table" then stops = {} end
	local paired = not noHub and type(vl) == "table" and type(vl.hub) == "table" and vl.hub.node ~= nil
	local function bhp(lg) return type(lg) == "table" and lg.source == "bhp" and not lg.bhpMiss end
	for i = 1, n do
		if not (paired and i == 1) then
			local into, outOf = legs[(i - 2) % n + 1], legs[i]
			local s = stops[i]
			local hubHere = not noHub and i == 1
			local alts = (type(s) == "table" and s.terminal == true and not hubHere) and "none" or "station"
			if bhp(into) and lanesMod.num(into.arriveKey) ~= nil then
				out[i] = { node = into.arriveKey, from = "arrive", alts = alts }
			elseif bhp(outOf) and lanesMod.num(outOf.departKey) ~= nil then
				out[i] = { node = outOf.departKey, from = "depart", alts = alts }
			else
				out[i] = { why = "noLeg" }
			end
		end
	end
	return out
end

------------------------------------------------------------------------
-- the made ways against the plan (BHP-71)
------------------------------------------------------------------------

-- What an id in a way's edges is (model.stepEdges gives the entities of
-- the search's steps): "node" (a street node: the lane through a junction,
-- BASE_NODE), "edge" (a street, BASE_EDGE; also an id that is no more: a
-- street laid again is gone under its old id), "other" (a station's or a
-- depot's entity, neither), "gone" (no entity now: a street laid again
-- whose new id the build did not keep, e.g. inside a station rebuilt
-- for its track; or the old id of one it did, before the rename is
-- applied). Main thread (the game's components).
function model.entityKind(id)
	if read.comp(id, "BASE_NODE") then return "node" end
	if read.comp(id, "BASE_EDGE") then return "edge" end
	if read.exists and read.exists(id) then return "other" end
	return "gone"
end

local function entityOf(text)
	return type(text) == "string" and tonumber(text:match("^(%-?%d+):")) or nil
end

-- How far apart the lists the compare names may run (missed, extra).
model.COMPARE_LIST = 10

-- One leg, planned against made (both { edges, depart, arrive, source }),
-- street by street. Only the streets are set against each other ("edge":
-- kindOf, model.entityKind); the nodes and the stations' entities in the
-- lists are landmarks only (the game's search may go through a junction or
-- a station another way in and out of the same streets). The plan's
-- streets laid again since are taken under their new ids (renamed).
-- Returns { result = "same" |
-- "renamed" (the same streets, some under a new id) | "off" | "none"
-- (nothing to compare: why), planN, madeN (the streets), at = { i (the
-- street's place in both lists), planned, made (the street each list has
-- there; nil past its end), after (the last street both had), node (the
-- last node passed before it on the made way, else the plan's) }, missed,
-- missedN (streets planned and not taken), extra, extraN (taken and not
-- planned), renamed ("old>new" used), depart / arrive (the made way's
-- stop, "entity:index"), planDepart / planArrive (the plan's, when the
-- text differs), departMatch / arriveMatch ("same" / "renamed" / "moved")
-- }. Pure Lua with kindOf given.
function model.compareWay(plan, made, renamed, kindOf)
	local out = { planSource = plan and plan.source, madeSource = made and made.source }
	local pe = type(plan) == "table" and type(plan.edges) == "table" and #plan.edges > 0 and plan.edges or nil
	local me = type(made) == "table" and type(made.edges) == "table" and #made.edges > 0 and made.edges or nil
	if not pe or not me then
		out.result = "none"
		out.why = (not pe and not me) and "noWays" or (not pe and "noPlan" or "noWay")
		-- a made leg with a way but no list of streets (the planner's own)
		if pe and not me and type(made) == "table" and made.source == "self" then out.why = "noEdges" end
		return out
	end
	-- the plan's ids are of before the build (model.traceLegs' plans are
	-- kept before it starts): followed from the first record; a plan read
	-- while it went on says how far the records went then (since, as
	-- model.tramPlan's; BHP-97)
	local since = plan.since
	local used, usedSeen = {}, {}
	-- the streets in order (each once in a row), each with the last node
	-- passed before it
	local function streets(list, rename)
		local res, node = {}, nil
		for _, id in ipairs(list) do
			local cur = id
			if rename then
				cur = renamedTo(renamed, id, since)
				if cur ~= id and not usedSeen[id] then
					usedSeen[id] = true
					out.renamedN = (out.renamedN or 0) + 1
					if #used < model.COMPARE_LIST then used[#used + 1] = tostring(id) .. ">" .. tostring(cur) end
				end
			end
			local kind = kindOf(cur)
			if kind == "node" then
				node = cur
			elseif kind == "edge" or kind == "gone" then
				if #res == 0 or res[#res].id ~= cur then res[#res + 1] = { id = cur, node = node, gone = kind == "gone" or nil } end
			end
		end
		return res
	end
	local P, M = streets(pe, true), streets(me, false)
	out.planN, out.madeN = #P, #M
	if #used > 0 then out.renamed = used end
	-- the stops the ways left and reached
	local function match(planText, madeText)
		local a, b = entityOf(planText), entityOf(madeText)
		if a == nil or b == nil then return nil end
		if a == b then return "same" end
		if renamedTo(renamed, a, since) == b then return "renamed" end
		return "moved"
	end
	out.depart, out.arrive = made.depart, made.arrive
	if plan.depart ~= made.depart then out.planDepart = plan.depart end
	if plan.arrive ~= made.arrive then out.planArrive = plan.arrive end
	out.departMatch, out.arriveMatch = match(plan.depart, made.depart), match(plan.arrive, made.arrive)
	local first = nil
	for i = 1, math.max(#P, #M) do
		if P[i] == nil or M[i] == nil or P[i].id ~= M[i].id then
			first = i
			break
		end
	end
	if not first then
		out.result = (out.renamedN or 0) > 0 and "renamed" or "same"
		return out
	end
	out.result = "off"
	local landmark = (M[first] and M[first].node) or (P[first] and P[first].node)
	out.at = { i = first, planned = P[first] and P[first].id, made = M[first] and M[first].id,
		after = first > 1 and P[first - 1].id or nil, node = landmark }
	local inP, inM = {}, {}
	for _, x in ipairs(P) do inP[x.id] = true end
	for _, x in ipairs(M) do inM[x.id] = true end
	local missed, extra = {}, {}
	out.missedN, out.extraN = 0, 0
	local goneN, missedLive = 0, 0
	for _, x in ipairs(P) do
		if not inM[x.id] then
			out.missedN = out.missedN + 1
			if x.gone then goneN = goneN + 1 else missedLive = missedLive + 1 end
			if #missed < model.COMPARE_LIST then missed[#missed + 1] = x.id end
			inM[x.id] = true
		end
	end
	for _, x in ipairs(M) do
		if not inP[x.id] then
			out.extraN = out.extraN + 1
			if #extra < model.COMPARE_LIST then extra[#extra + 1] = x.id end
			inP[x.id] = true
		end
	end
	out.missed, out.extra = missed, extra
	-- planned streets that are no more and whose new id is not known: the
	-- made way may run on their new ids; off only when it also missed a
	-- street that is still there
	if goneN > 0 then
		out.goneN = goneN
		if missedLive == 0 then out.result, out.why = "none", "goneIds" end
	end
	return out
end

-- A check an earlier build left (no search of the ways came between it and
-- this build): dropped when the next build starts (model.build) and again
-- at its end (startWayCheck, also for a build with no plan), so no search
-- sets this build's lines against that build's plan; one info entry says
-- so (left: the lines not set against their plan yet; off: the legs found
-- off it and not warned of yet; when: "start" or "end" of the build). In
-- the game only "start" is seen: builds do not overlap (model.isBusy), so
-- the end's drop is a second guard for a check set some other way.
function model.dropWayCheck(m, when)
	local old = type(m) == "table" and m.wayCheck or nil
	if not old then return end
	m.wayCheck = nil
	-- only for the record: an odd table here must not stop the build
	pcall(function()
		local groups, left = {}, 0
		for gid, lines in pairs(type(old.plans) == "table" and old.plans or {}) do
			groups[#groups + 1] = gid
			for k in pairs(type(lines) == "table" and lines or {}) do
				if not (type(old.done) == "table" and old.done[tostring(gid) .. "/" .. tostring(k)]) then left = left + 1 end
			end
		end
		table.sort(groups, function(a, b) return tostring(a) < tostring(b) end)
		trace.add("ways.checkDropped", { groups = groups, left = left,
			off = type(old.off) == "table" and #old.off or 0, when = when,
			why = "a new build before the search of the ways" }, { level = "info" })
	end)
end

-- After a build (model.build's end): the plan of each line it made or
-- rewrote (plans: model.traceLegs' second answer by group id), and the
-- streets it laid again (renamed), until the next search of the ways
-- (model.prepareWays) sets the made lines against them.
function model.startWayCheck(m, plans, renamed)
	if type(m) ~= "table" then return end
	model.dropWayCheck(m, "end")
	if type(plans) ~= "table" or next(plans) == nil then return end
	m.wayCheck = { plans = plans, renamed = type(renamed) == "table" and renamed or {}, done = {}, off = {} }
	-- the made lines' ways may have been searched while the build went on
	-- (the window's 2 seconds after a group's step), or kept from before (a
	-- line rewritten with the same stops): searched again once, so the
	-- check sees them
	if type(m.vlines) ~= "table" or type(m.state) ~= "table" then return end
	local marks = {}
	for gid in pairs(plans) do
		local g = planMod.group(m.state, gid)
		for _, l in ipairs(g and g.lines or {}) do marks[#marks + 1] = "|line" .. tostring(l) .. "|" end
	end
	if #marks == 0 then return end
	local drop = {}
	for key in pairs(m.vlines) do
		for _, mk in ipairs(marks) do
			if tostring(key):find(mk, 1, true) then drop[#drop + 1] = key break end
		end
	end
	for _, key in ipairs(drop) do m.vlines[key] = nil end
	for gid in pairs(plans) do
		local g = planMod.group(m.state, gid)
		for _, l in ipairs(g and g.lines or {}) do
			if type(m.lineWays) == "table" then m.lineWays[l] = nil end
		end
	end
end

-- One entry ways.compare (info) a leg of line k of group g, made line
-- `line`, its ways as just searched (vl: model.searchLine's answer; seq:
-- the stops, for the names). Once a line a build (m.wayCheck.done).
function model.compareWays(m, g, k, line, seq, vl)
	local check = m.wayCheck
	local plan = check and check.plans[g.id] and check.plans[g.id][k]
	if type(plan) ~= "table" then return end
	local key = tostring(g.id) .. "/" .. tostring(k)
	if check.done[key] then return end
	check.done[key] = true
	local legs = type(vl) == "table" and vl.legs or {}
	for i = 1, math.max(#plan, #legs) do
		local p, l = plan[i], legs[i]
		local a, b = seq[i], seq[i % #seq + 1]
		local made = nil
		if type(l) == "table" then
			made = { source = l.source, depart = l.depart, arrive = l.arrive,
				edges = type(l.steps) == "table" and model.stepEdges(l.steps) or nil }
		end
		local r
		local madeFrom, madeTo = a and a.name or nil, b and b.name or nil
		if made and made.source == "bhp" then
			-- a BHP group's way is BHP's own search again, not the game's:
			-- set against the plan it would always be the same (spec 11.36;
			-- the made line's own way is read at the build's waypoints)
			r = { result = "none", why = "bhp", planSource = p and p.source, madeSource = made.source }
		elseif p == nil or made == nil or p.from ~= madeFrom or p.to ~= madeTo then
			-- the line's legs are not the plan's (another number of stops,
			-- another order)
			r = { result = "none", why = "otherLegs", planSource = p and p.source, madeSource = made and made.source }
		else
			r = model.compareWay(p, made, check.renamed, model.entityKind)
		end
		r.group, r.k, r.line, r.i = g.id, k, line, i
		r.from, r.to = p and p.from or madeFrom, p and p.to or madeTo
		r.fromLine = vl and vl.fromLine or nil
		-- a plan on the planner's own streets lacks the streets inside a
		-- station: off near the hub may be that alone, so no warn for it
		if p and p.edgesFrom == "roads" then r.planFrom = "roads" end
		trace.add("ways.compare", r, { level = "info" })
		if r.result == "off" and r.planFrom ~= "roads" then check.off[#check.off + 1] = r end
	end
end

-- The end of a build's check (the search of the ways after it): the lines
-- planned and not searched get one ways.compare each (result none, why:
-- "noLine" when the group has no line k, else why), then one warn line for
-- the legs off the plan (the logging policy: a build's one line, also with
-- the setting off). m.wayCheck goes.
function model.finishWayCheck(m, why)
	local check = m.wayCheck
	if not check then return end
	m.wayCheck = nil
	for gid, lines in pairs(check.plans) do
		local g = planMod.group(m.state, gid)
		for k in pairs(lines) do
			if not check.done[tostring(gid) .. "/" .. tostring(k)] then
				local line = g and model.builtLine(m, g, k) or nil
				pcall(trace.add, "ways.compare", { group = gid, k = k, line = line, result = "none",
					why = line == nil and "noLine" or why }, { level = "info" })
			end
		end
	end
	local off = check.off
	if #off == 0 then return end
	local f = off[1]
	local at = f.at or {}
	local list = {}
	for _, r in ipairs(off) do
		if #list < model.COMPARE_LIST then
			list[#list + 1] = string.format("%s/%s/%s:%s>%s@%s", tostring(r.group), tostring(r.k), tostring(r.i),
				tostring(r.from), tostring(r.to), tostring(r.at and r.at.i))
		end
	end
	read.log("waysoff:" .. tostring(f.line) .. ":" .. tostring(f.i) .. ":" .. tostring(at.planned) .. ":" .. tostring(at.made),
		string.format("made ways off the plan on %d legs (first: line %s of group %s, leg %s %s -> %s, street %s of the plan: "
		.. "planned %s, took %s, after %s)", #off, tostring(f.line), tostring(f.group), tostring(f.i), tostring(f.from),
		tostring(f.to), tostring(at.i), tostring(at.planned), tostring(at.made), tostring(at.after)), "warn",
		{ what = "the made lines' ways against the plan, street by street (ways.compare)", n = #off, line = f.line,
		group = f.group, k = f.k, leg = f.i, at = at.i, planned = at.planned, made = at.made, after = at.after,
		node = at.node, legs = list })
end

-- The record of one recalculation's search of the BHP groups' ways
-- (model.prepareWays; groups: those searched, in order; ctx, stat: by
-- group id): one entry route.search (info) a group: lines, legs, bhp (the
-- legs on the lane graph), miss (those that went to the game's search)
-- and misses (k, i, from, to, why, source), cost (the bhp legs' total, s),
-- ms (their searches'), noDir (street edges whose way along them is not
-- told: stages 8's waypoints compare by it), hubs (the pair at the hub per
-- line: kind, platforms, loopLanes, entries, mixed, mouthsIn, mouthsOut,
-- unknown, why, tried, reached, terminal, loops, together), graph (false:
-- no lane graph), route (its weights), homes (lanes.homes' placed and
-- missed). One warn line for the missed legs of every group (the logging
-- policy: "switched to another way"), one info line when the groups' ms
-- are model.ROUTE_SEARCH_SLOW_MS or more. m.bhpSearch keeps the last
-- totals (the e2e). A tram group's missed legs have no way at all (spec
-- 5.7 6, 11.44); its entry says tram = true.
-- Adds line k's platforms' record (a search's platformChoice: platforms.lua,
-- spec 5.8) to a group's (st.platforms, route.search's and ways.platforms'
-- platforms = { mode, lines, searches, greedySearches, ms, dpMs, round,
-- greedy, roundM, greedyM (summed over the lines; nil when a line has
-- none), changed, capped, dead, why ("<k>:<why>" of the lines that kept
-- greedy's, "," between) }). other: the search was of a loop's way round
-- that is not drawn: its time and pairs alone, apart (otherMs,
-- otherSearches). Pure Lua.
function model.notePlatforms(st, k, pc, other)
	if type(st) ~= "table" or type(pc) ~= "table" then return end
	local p = st.platforms
	if p == nil then
		p = { mode = pc.mode, lines = 0, changed = 0, capped = 0 }
		for _, f in ipairs({ "round", "greedy", "roundM", "greedyM" }) do p[f] = 0 end
		st.platforms = p
	end
	if other then
		for f, to in pairs({ ms = "otherMs", searches = "otherSearches" }) do
			if type(pc[f]) == "number" then p[to] = platformsMod.r1((p[to] or 0) + pc[f]) end
		end
		return
	end
	p.lines = p.lines + 1
	for _, f in ipairs({ "searches", "greedySearches", "ms", "dpMs", "dead", "lenGuessed", "lenUnread" }) do
		if type(pc[f]) == "number" then p[f] = platformsMod.r1((p[f] or 0) + pc[f]) end
	end
	for _, f in ipairs({ "changed", "capped" }) do p[f] = p[f] + (type(pc[f]) == "number" and pc[f] or 0) end
	for _, f in ipairs({ "round", "greedy", "roundM", "greedyM" }) do
		if p[f] ~= nil then p[f] = type(pc[f]) == "number" and platformsMod.r1(p[f] + pc[f]) or nil end
	end
	if pc.why ~= nil then p.why = (p.why and (p.why .. ",") or "") .. tostring(k) .. ":" .. tostring(pc.why) end
end

-- The record of one recalculation's standard bus groups' platforms (spec
-- 5.8, 8.1; model.prepareWays: groups in order, stat by group id with
-- model.notePlatforms' platforms): one entry ways.platforms (info) a
-- group (group, platforms). Their ms with bhp (noteBhpSearch's totals,
-- nil: none) are model.ROUTE_SEARCH_SLOW_MS or more and the BHP groups'
-- alone were not: the info line routesearchslow (the same key; not a new
-- line of its own). Their ms count the loops' ways round searched and not
-- drawn (otherMs) too. Returns the groups' ms.
function model.noteVanillaPlatforms(m, groups, stat, bhp)
	local ms = 0
	for _, g in ipairs(type(groups) == "table" and groups or {}) do
		local st = type(stat) == "table" and stat[g.id] or nil
		local p = type(st) == "table" and st.platforms or nil
		if p then
			trace.add("ways.platforms", { group = g.id, platforms = p }, { level = "info" })
			ms = ms + (type(p.ms) == "number" and p.ms or 0) + (type(p.otherMs) == "number" and p.otherMs or 0)
		end
	end
	local bhpMs = type(bhp) == "table" and type(bhp.ms) == "number" and bhp.ms or 0
	if bhpMs < model.ROUTE_SEARCH_SLOW_MS and bhpMs + ms >= model.ROUTE_SEARCH_SLOW_MS then
		read.log("routesearchslow", string.format("BHP ways slow: %.1f ms (the standard groups' platforms %.1f ms)",
			bhpMs + ms, ms), "info", { ms = bhpMs + ms, platformsMs = ms }, true)
	end
	return ms
end

function model.noteBhpSearch(m, groups, ctx, stat)
	local total = { groups = 0, legs = 0, bhp = 0, miss = 0, ms = 0 }
	local first = nil
	for _, g in ipairs(groups) do
		local st, cx = stat[g.id] or {}, ctx[g.id] or {}
		local ms = math.floor((st.ms or 0) * 10 + 0.5) / 10
		trace.add("route.search", { group = g.id, lines = st.lines, legs = st.legs, bhp = st.bhp, miss = st.miss,
			missN = (st.missN or 0) > #(st.misses or {}) and st.missN or nil, misses = st.misses,
			cost = math.floor((st.cost or 0) * 10 + 0.5) / 10, ms = ms,
			ctxMs = math.floor((st.ctxMs or 0) * 10 + 0.5) / 10, noDir = st.noDir, hubs = st.hubs, order = st.order,
			again = (st.again or 0) > 0 and st.again or nil, platforms = st.platforms,
			graph = cx.graph ~= nil, route = weights.encodeFull(cx.route), tram = cx.tram, homes = cx.homes }, { level = "info" })
		total.groups = total.groups + 1
		for _, f in ipairs({ "legs", "bhp", "miss", "ms" }) do total[f] = total[f] + (st[f] or 0) end
		if first == nil and (st.miss or 0) > 0 then first = { group = g.id, miss = st.misses and st.misses[1] or {}, tram = cx.tram } end
	end
	total.ms = math.floor(total.ms * 10 + 0.5) / 10
	m.bhpSearch = total
	if first then
		local x = first.miss
		read.log("bhpmiss:" .. tostring(first.group) .. ":" .. tostring(x.k) .. ":" .. tostring(x.i) .. ":" .. tostring(x.why),
			string.format("BHP ways: %d of %d legs not on the lane graph, %s (first: group %s, "
			.. "line %s, leg %s %s -> %s, %s)", total.miss, total.legs, first.tram
			and (model.UNREAD_WAY[x.why] and "the trams' lanes or their costs not read" or "no way for the trams there")
			or "the game's search instead", tostring(first.group), tostring(x.k), tostring(x.i),
			tostring(x.from), tostring(x.to), tostring(x.why)), "warn",
			{ what = "the BHP groups' ways (route.search)", n = total.miss, legs = total.legs, group = first.group,
			k = x.k, leg = x.i, why = x.why, lanes = model.UNREAD_WAY[x.why] and type(m.lanesStat) == "table"
			and (m.lanesStat.tramWhy or m.lanesStat.readWhy or m.lanesStat.skipped) or nil })
	end
	if total.ms >= model.ROUTE_SEARCH_SLOW_MS then
		read.log("routesearchslow", string.format("BHP ways slow: %d groups, %d legs in %.1f ms", total.groups, total.legs,
			total.ms), "info", { groups = total.groups, legs = total.legs, ms = total.ms }, true)
	end
	return total
end

------------------------------------------------------------------------
-- a BHP group's waypoints (spec 4.5 1・2・3・6・10, 11.36; stage 8)
------------------------------------------------------------------------
local waypointsMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/waypoints.lua"

-- The record's lists of a group's legs are cut at this many (the rest
-- counted)
model.WAYPOINT_LIST = 20

-- The ends of the streets read now, { [id] = { node0, node1 } } (the
-- direction of a way along a street, waypoints.runs), once a reading.
function inner.streetEnds(m)
	local rev = m.streetsRev or 0
	if not (type(m.streetEnds) == "table" and m.streetEnds.rev == rev) then
		local ends = {}
		for _, s in ipairs(m.snap and m.snap.streets or {}) do
			if type(s) == "table" and lanesMod.num(s.id) ~= nil then ends[s.id] = { s.node0, s.node1 } end
		end
		m.streetEnds = { rev = rev, ends = ends }
	end
	return m.streetEnds.ends
end

-- A leg's platform as model.searchBhp writes it ("entity:index") as a
-- lane graph key, nil when it does not read.
function inner.keyOfText(t)
	if type(t) ~= "string" then return nil end
	local e, i = t:match("^(%d+):(%d+)$")
	if e == nil then return nil end
	return lanesMod.nodeKey(tonumber(e), tonumber(i))
end

-- The game's way between two lane graph keys (read.findPath; mode "BUS" or
-- "TRAM") as its steps; false: no way; nil: the game not asked
-- (waypoints.leg's ask). Main thread.
local function askGame(a, b, mode)
	local function node(k)
		local e, i = lanesMod.nodeOf(k)
		if e == nil then return nil end
		local n = read.nodeId and read.nodeId(e, i) or nil
		if n ~= nil then return n end
		return { entity = e, index = i }
	end
	local from, to = node(a), node(b)
	if from == nil or to == nil then return nil end
	local r = read.findPath({ from }, { to }, mode)
	if r == nil then return nil end
	if type(r) ~= "table" then return false end
	return type(r.steps) == "table" and r.steps or false
end

-- What a group's lines' ways are kept by (m.vlines, as model.prepareWays
-- asks them): { [k] = { key, ents (the station groups of its stops) } }.
function inner.lineKeys(m, g)
	local out = {}
	local hub = model.groupHub(m, g)
	for k, order in ipairs(model.routeInfo(m, g).orders or {}) do
		local seq = route.lineStops(g.kind, hub, order, g.noHub)
		if #seq > 0 then out[k] = { key = model.lineKey(m, g, k, seq, hub), ents = seqEntities(seq, hub) } end
	end
	return out
end

-- Whether the group's waypoints are BHP's planned ones: a BHP group
-- that is "new" or "changed" (spec 4.5 10: a built one shows and counts
-- the game line's own).
function model.bhpPlanned(m, g)
	return model.bhpRoute(g) and planMod.status(m.state, g) ~= "built"
end

-- The waypoints of a line's legs (vl: model.searchBhp's ways) worked out
-- on the lane graph now: { legs = waypoints.leg's answers by leg, count,
-- asks, ms }; the record's route.waypoints (at: "preview" or "build"; k:
-- the line, so a loop's two lines' ms stand side by side, spec 11.37) and
-- the warn as model.planWaypoints says. A tram group's: the trams' graph,
-- the game asked with TRAM; a leg that needs new track has none while it
-- lies not (why "newTrack": the game has no way there to set BHP's against
-- yet), and one the game has no TRAM way for is why
-- "noEngineWay" (spec 4.5 2). At the build the track lies: every leg of
-- BHP's is asked. Main thread.
function inner.workOutWaypoints(m, g, vl, at, k)
	local tram = planMod.mode(g) == "tram"
	local G = m.lanes
	if tram then G = model.tramGraph(m) end
	local mode = tram and "TRAM" or "BUS"
	local function ask(a, b) return askGame(a, b, mode) end
	local ends = inner.streetEnds(m)
	local watch = read.stopwatch and read.stopwatch() or function() return nil end
	local plan = { legs = {}, count = 0, asks = 0 }
	local rec = { group = g.id, k = k, legs = #vl.legs, waypoints = 0, capped = 0, splits = {}, why = {}, asks = 0, at = at }
	local bad = nil
	for i, lg in ipairs(vl.legs) do
		local res
		if tram and type(lg) == "table" and lg.source == "bhp" and at == "build" and type(lg.steps) ~= "table" then
			-- the lanes of its streets not found after the track was laid
			-- (model.relaidWays): no way for the trams there
			res = { waypoints = {}, splits = 0, asks = 0, why = "noEngineWay" }
		elseif tram and type(lg) == "table" and lg.source == "bhp" and at ~= "build" and (lg.newTrack ~= nil or lg.hubPredicted) then
			res = { waypoints = {}, splits = 0, asks = 0, why = "newTrack" }
		elseif type(lg) == "table" and lg.source == "bhp" and type(lg.steps) == "table" then
			res = waypointsMod.leg(G, ends, { steps = lg.steps, from = inner.keyOfText(lg.depart), to = inner.keyOfText(lg.arrive) },
				ask)
			if tram and res.why == "noPath" then res.why = "noEngineWay" end
		else
			-- a leg the lane graph did not reach: the game's way, none on it
			-- (spec 5.7 6)
			res = { waypoints = {}, same = false, splits = 0, asks = 0, why = "miss" }
		end
		plan.legs[i] = res
		plan.count = plan.count + #res.waypoints
		plan.asks = plan.asks + res.asks
		if i <= model.WAYPOINT_LIST then
			rec.splits[i] = res.splits
			rec.why[i] = res.why or (res.same and "same" or "placed")
		end
		if res.capped then rec.capped = rec.capped + 1 end
		if bad == nil and (res.why == "noEngine" or res.why == "noPath" or res.why == "noEngineWay"
			or res.why == "asks") then bad = { i = i, why = res.why } end
	end
	plan.ms = watch()
	rec.waypoints, rec.asks = plan.count, plan.asks
	rec.ms = type(plan.ms) == "number" and math.floor(plan.ms * 10 + 0.5) / 10 or nil
	pcall(trace.add, "route.waypoints", rec, { level = "info" })
	if bad then
		-- (the line in the key: a second line's warn is not the first's)
		read.log("bhpwp:" .. tostring(bad.why) .. ":" .. tostring(k), string.format("BHP waypoints: leg %d of group %s's line %s left with none "
			.. "(%s), the game's way there", bad.i, tostring(g.id), tostring(k), tostring(bad.why)), "warn",
			{ what = "the waypoints of a BHP group (route.waypoints)", group = g.id, k = k, leg = bad.i, why = bad.why, at = at })
	end
	return plan
end

-- The lines of a group BHP works waypoints out for (spec 4.5 1・6): the
-- first, and a loop both ways' second (its own BHP way, 11.37)
function inner.plannedLine(g, k)
	return k == 1 or (k == 2 and g.kind == "loop")
end

-- A better way is one whose round costs less than the line's by more than
-- this share of it (spec 11.89: below it the two are one).
model.UPDATE_SHARE = 0.001

-- The streets of the town as one short text (their ids, whatever their
-- order), worked out once a reading of them: the same after a reading that
-- found the same.
function inner.streetsPrint(m)
	local c = m.streetsPrint
	if type(c) ~= "table" or c.rev ~= (m.streetsRev or 0) then
		local ids = {}
		for id in pairs(type(m.streetById) == "table" and m.streetById or {}) do ids[#ids + 1] = tonumber(id) or 0 end
		table.sort(ids)
		local a, b = 7, 11
		for _, id in ipairs(ids) do
			a = (a * 31 + id) % 2147483647
			b = (b * 131 + id) % 2147483629
		end
		c = { rev = m.streetsRev or 0, text = string.format("%d:%d:%d", #ids, a, b) }
		m.streetsPrint = c
	end
	return c.text
end

-- One line's ways set against each other (vl: model.lineWaysOf's; seq: its
-- stops; ctx(): what calc was searched with): { why = "same" (the same
-- streets), "tie", "worse", or "unread" with legs = { {i, why} } } when it
-- has no better way; else { legs (the legs on other streets, their i), cost
-- = { now, calc } (s), length = { now, calc } (m), newTrack (how many legs
-- of calc need track) }. Costs only of a line whose streets differ. Main
-- thread.
function inner.compareLine(m, vl, seq, ctx)
	local calc = type(vl) == "table" and type(vl.calc) == "table" and vl.calc or nil
	if calc == nil then return { why = "unread", legs = { { why = vl and vl.calcWhy or "noWays" } } } end
	local function kindOf(id)
		if type(m.streetById) == "table" and m.streetById[id] ~= nil then return "edge" end
		return model.entityKind(id)
	end
	local unread, diff = {}, {}
	for i, c in ipairs(calc.legs) do
		local l = vl.legs[i]
		if l.source ~= "line" then
			unread[#unread + 1] = { i = i, why = l.lineMissed or "notRead" }
		elseif c.source ~= "bhp" or c.bhpMiss then
			unread[#unread + 1] = { i = i, why = c.missWhy or "noWay" }
		else
			local r = model.compareWay({ edges = model.stepEdges(c.steps) }, { edges = model.stepEdges(l.steps) }, {}, kindOf)
			if r.result == "off" then
				diff[#diff + 1] = i
			elseif r.result == "none" and r.why ~= "noWays" then
				unread[#unread + 1] = { i = i, why = r.why }
			end
		end
	end
	if #unread > 0 then return { why = "unread", legs = unread } end
	if #diff == 0 then return { why = "same" } end
	local cx = ctx()
	local now, best, lenNow, lenCalc, tracks = 0, 0, 0, 0, 0
	local function metres(steps, a, b)
		local w = roads.stepsWay(m.streetById, steps, a, b)
		return w and w.d or straight(a, b) * route.DETOUR
	end
	for i, c in ipairs(calc.legs) do
		local l, a, b = vl.legs[i], seq[i], seq[i % #seq + 1]
		local cost, why = lanesMod.over(cx.graph, cx.costs, l.steps, l.departKey)
		if cost == nil then return { why = "unread", legs = { { i = i, why = why } } } end
		now, best = now + cost.cost.total, best + c.cost.total
		lenNow, lenCalc = lenNow + metres(l.steps, a, b), lenCalc + metres(c.steps, a, b)
		if type(c.newTrack) == "table" and #c.newTrack > 0 then tracks = tracks + 1 end
	end
	if now - best <= model.UPDATE_SHARE * now then return { why = best - now > model.UPDATE_SHARE * now and "worse" or "tie" } end
	return { legs = diff, cost = { now = now, calc = best }, length = { now = lenNow, calc = lenCalc }, newTrack = tracks }
end

-- Sets the ways the lines of g run against those by the settings now
-- (spec 11.89), when either was worked out anew: m.routeCmp[g.id] = { vls
-- (the ways compared, by line), update = { lines = { compareLine's with k
-- and line } } or same = { why, legs = { {k, i, why} } } }. One line that
-- does not read leaves the whole group untold: the build writes them all.
-- The first comparison that reads after a build made the lines
-- (m.routeTriedDue[line], model.build) finding still a better way: that
-- build did not get it, so the lines are not told again
-- (m.routeTried[line]) while their stops, the settings and the streets are
-- the same. ctxOf(g, k): model.bhpContext's. One record
-- entry route.update when the answer changes. Main thread.
function model.compareRoute(m, g, ctxOf)
	m.routeCmp = type(m.routeCmp) == "table" and m.routeCmp or {}
	if planMod.status(m.state, g) ~= "built" or not model.ownWays(m, g) or #(g.lines or {}) == 0 then
		m.routeCmp[g.id] = nil
		return
	end
	local hub = model.groupHub(m, g)
	local keys = inner.lineKeys(m, g)
	local old = m.routeCmp[g.id]
	local fresh = old == nil or #old.vls ~= #keys
	local vls = {}
	for k, one in ipairs(keys) do
		vls[k] = m.vlines[one.key] or false
		if old and old.vls[k] ~= vls[k] then fresh = true end
	end
	if not fresh then return end
	local cmp = { vls = vls }
	local lines, unread, same = {}, {}, nil
	for k, order in ipairs(model.routeInfo(m, g).orders or {}) do
		local seq = route.lineStops(g.kind, hub, order, g.noHub)
		if keys[k] ~= nil then
			local r = inner.compareLine(m, vls[k], seq, function() return ctxOf(g, k) end)
			if r.why == nil then
				r.k, r.line = k, g.lines[k]
				lines[#lines + 1] = r
				local ents = {}
				for i, e in ipairs(keys[k].ents) do ents[i] = tostring(e) end
				r.key = table.concat({ table.concat(ents, ","), weights.encodeFull(planMod.routeUsed(g)), inner.streetsPrint(m) }, "|")
			elseif r.why == "unread" then
				for _, x in ipairs(r.legs) do unread[#unread + 1] = { k = k, i = x.i, why = x.why } end
			elseif same == nil or same == "same" then
				same = r.why
			end
		end
	end
	if #unread > 0 then
		cmp.same = { why = "unread", legs = unread }
	elseif #lines == 0 then
		cmp.same = { why = same or "same" }
	else
		cmp.update = { lines = lines }
	end
	-- (not read: the next that reads is the first)
	if #unread == 0 and type(m.routeTriedDue) == "table" then
		m.routeTried = type(m.routeTried) == "table" and m.routeTried or {}
		for _, l in ipairs(lines) do
			if m.routeTriedDue[l.line] then m.routeTried[l.line] = l.key end
		end
		for _, line in ipairs(g.lines) do m.routeTriedDue[line] = nil end
	end
	if cmp.update then
		local tried = true
		for _, l in ipairs(lines) do
			if type(m.routeTried) ~= "table" or m.routeTried[l.line] ~= l.key then tried = false end
		end
		if tried then
			cmp.same = { why = "tried", legs = {} }
			for _, l in ipairs(lines) do
				for _, i in ipairs(l.legs) do cmp.same.legs[#cmp.same.legs + 1] = { k = l.k, i = i } end
			end
			cmp.update = nil
		end
	end
	m.routeCmp[g.id] = cmp
	-- the record: only what changed, and nothing for a group first read as
	-- the same
	local rec = { group = g.id, why = cmp.same and cmp.same.why or "better", lines = {}, legs = cmp.same and cmp.same.legs }
	local sig = { rec.why }
	for i, l in ipairs(cmp.update and lines or {}) do
		rec.lines[i] = { k = l.k, line = l.line, legs = table.concat(l.legs, ","), costNow = platformsMod.r1(l.cost.now),
			costCalc = platformsMod.r1(l.cost.calc), lengthNow = math.floor(l.length.now + 0.5),
			lengthCalc = math.floor(l.length.calc + 0.5), newTrack = l.newTrack }
		sig[#sig + 1] = table.concat({ l.k, rec.lines[i].legs, rec.lines[i].costNow, rec.lines[i].costCalc }, ":")
	end
	for _, x in ipairs(rec.legs or {}) do sig[#sig + 1] = tostring(x.k) .. ":" .. tostring(x.i) .. ":" .. tostring(x.why) end
	m.routeCmpSeen = type(m.routeCmpSeen) == "table" and m.routeCmpSeen or {}
	local text, before = table.concat(sig, "|"), m.routeCmpSeen[g.id]
	m.routeCmpSeen[g.id] = text
	if text ~= before and not (before == nil and rec.why == "same") then
		pcall(trace.add, "route.update", rec, { level = "info" })
	end
end

-- Whether 路線を作る would give the built, unchanged group g of BHP's own
-- ways a better way than its lines run now (spec 11.89, model.
-- compareRoute's last answer): { lines = { {k, line, legs, cost, length,
-- newTrack} } }; nil and { why, legs } when not ("same", "tie", "worse",
-- "cut": its track is cut, the rewrite of 11.50 takes it, "unread",
-- "tried"); nil alone for any other group and while the ways are being
-- worked out. Pure Lua: the recipes ask it.
function model.routeUpdate(m, g)
	if type(m) ~= "table" or type(g) ~= "table" or type(m.state) ~= "table" then return nil end
	local cmp = type(m.routeCmp) == "table" and m.routeCmp[g.id] or nil
	if cmp == nil or type(m.vlines) ~= "table" or not model.ownWays(m, g) or planMod.status(m.state, g) ~= "built" then
		return nil
	end
	local keys = inner.lineKeys(m, g)
	if #keys ~= #cmp.vls then return nil end
	for k, one in ipairs(keys) do if m.vlines[one.key] ~= cmp.vls[k] then return nil end end
	if model.trackCut(m, g) then return nil, { why = "cut" } end
	return cmp.update, cmp.same
end

-- The groups the next 路線を作る rewrites for a better way (spec 11.89):
-- { [gid] = true }. Pure Lua.
function model.routeUpdateGroups(m)
	local out = {}
	for _, g in ipairs(type(m) == "table" and type(m.state) == "table" and m.state.groups or {}) do
		local okU, up = pcall(model.routeUpdate, m, g)
		if okU and up and planMod.buildable(m.state, g) then out[g.id] = true end
	end
	return out
end

-- The group whose notice of a better way the mouse is on (m.updateHover,
-- controls.updateHover) and the line of it drawn as it would be made (the
-- first that differs); nil while there is none to draw. Pure Lua.
function model.updateDrawn(m)
	if type(m) ~= "table" or m.updateHover == nil or type(m.state) ~= "table" then return nil end
	local g = planMod.group(m.state, m.updateHover)
	local up = g and model.routeUpdate(m, g) or nil
	if not up then return nil end
	return g.id, up.lines[1].k
end

-- Forgets the mouse on a notice of a better way that is no more: its row
-- goes with it and its Exited may not come, so a later notice would be drawn
-- as if the mouse were on it. Pure Lua.
function model.settleUpdateHover(m)
	if m.updateHover ~= nil and model.updateDrawn(m) == nil then m.updateHover, m.updateLeaving = nil, nil end
end

-- What the map draws of the line of model.updateDrawn: the way worked out
-- (routeInfo's draw form), kept with the comparison. Pure Lua.
function model.updateDraw(m, g, k)
	local cmp = m.routeCmp[g.id]
	if cmp.draw == nil or cmp.drawK ~= k then
		local hub = model.groupHub(m, g)
		local seq = route.lineStops(g.kind, hub, model.routeInfo(m, g).orders[k], g.noHub)
		local legs = {}
		for i, lg in ipairs(cmp.vls[k].calc.legs) do
			legs[i] = { source = lg.source, w = roads.stepsWay(m.streetById, lg.steps, seq[i], seq[i % #seq + 1]) or false }
		end
		cmp.draw, cmp.drawK = drawLegs(seq, legs), k
	end
	return cmp.draw
end

-- Works out the waypoints of a BHP group's lines (spec 4.5 1・2・3; a loop
-- both ways' second line from its own BHP way as the first, 4.5 6, 11.37)
-- when their ways are known and they are not yet: kept on each line's
-- ways (m.vlines[key].wp = { legs = waypoints.leg's answers by leg,
-- count, ms, asks }), so they go with them (a new way, a new graph, new
-- weights: a new key). Only for model.bhpPlanned (a built group's are the
-- game's) and with the lane graph of the streets now. One record entry
-- route.waypoints (info) a line a working out: its k, the waypoints, the
-- legs capped, each leg's splits, the asks of the game and the ms. One
-- warn line when the game could not be asked or had no way for a piece
-- (the legs left with none: the logging policy, "switched to another
-- way"). Returns whether any were worked out now. Main thread (the
-- game's search).
function model.planWaypoints(m, g)
	if type(m) ~= "table" or type(g) ~= "table" then return false end
	-- (the build side: a built group whose track is cut is built too, spec
	-- 4.5, 11.50; the list side stays model.bhpPlanned. One with a better
	-- way (11.89) has none here: nothing shows them, and the build works
	-- its own out, model.buildWaypoints)
	if not model.bhpPlanned(m, g) then
		local okC, cut = pcall(model.trackCut, m, g)
		if not (okC and cut and cut.inBuild) then return false end
	end
	local G = m.lanes
	if planMod.mode(g) == "tram" then G = model.tramGraph(m) end
	if G == nil or m.lanesRev ~= m.streetsRev or type(m.vlines) ~= "table" then return false end
	local did = false
	local keys = inner.lineKeys(m, g)
	-- (the first line first: the record's entries in line order)
	for k = 1, 2 do
		local one = keys[k]
		local vl = one and inner.plannedLine(g, k) and m.vlines[one.key] or nil
		if type(vl) == "table" and type(vl.legs) == "table" and vl.wp == nil then
			-- (marked before the asks: a failure on the way leaves a plan of
			-- none for this way, not one worked out again every refresh)
			vl.wp = { legs = {}, count = 0, asks = 0, failed = true }
			-- (a built line's: those of the way the build would make it on)
			vl.wp = inner.workOutWaypoints(m, g, type(vl.calc) == "table" and vl.calc or vl, "preview", k)
			did = true
		end
	end
	return did
end

-- The waypoints BHP plans for a group's lines (model.planWaypoints): {
-- lines = { [1] = the first line's legs (waypoints.leg's answers), [2] =
-- a loop both ways' second line's, from its own BHP way (spec 4.5 6,
-- 11.37; none while not worked out) }, count (every line's), ms, asks };
-- nil when the first line's are not worked out (not a BHP group, or not
-- yet). first: the first line's only (the stop list's numbers, 3.6: the
-- second line's are no rows and count for no number). Pure Lua: the
-- recipes ask it.
function model.bhpWaypoints(m, g, first)
	if type(m) ~= "table" or type(g) ~= "table" or not model.bhpRoute(g) or type(m.vlines) ~= "table" then return nil end
	local keys = inner.lineKeys(m, g)
	local vl = keys[1] and m.vlines[keys[1].key]
	local plan = type(vl) == "table" and vl.wp or nil
	if type(plan) ~= "table" then return nil end
	local out = { lines = { plan.legs }, count = plan.count, ms = plan.ms, asks = plan.asks }
	if keys[2] and inner.plannedLine(g, 2) and not first then
		local vl2 = m.vlines[keys[2].key]
		local plan2 = type(vl2) == "table" and vl2.wp or nil
		if type(plan2) == "table" and type(plan2.legs) == "table" then
			out.lines[2] = plan2.legs
			out.count = out.count + (plan2.count or 0)
			out.asks = (out.asks or 0) + (plan2.asks or 0)
			if type(plan2.ms) == "number" then out.ms = (out.ms or 0) + plan2.ms end
		end
	end
	return out
end

------------------------------------------------------------------------
-- a BHP group's waypoints in the build (spec 4.5 1・4・8・9, 5.6, 11.36;
-- stage 10)
------------------------------------------------------------------------

-- The reasons a leg's waypoints leave the game's way other than BHP's
-- (waypoints.leg's why; "miss" is a leg BHP has no way of its own for,
-- "noWay" one it could not compare): the build's mismatchLegs.
inner.OFF_WAY = { capped = true, noEngine = true, noPath = true, noEngineWay = true, noPlace = true, asks = true }

-- What the build puts on line k of group g (game_build.run's
-- ctx.waypointsFor; a = { order (the build's order of that line), hub (the
-- stop it starts at, model.groupHub's), seq (the station groups it sends),
-- touched (the build laid a street or a station again since the last
-- call: the streets are read again first) }):
--   a BHP group's first line (model.bhpRoute: a bus group's on "BHP", any
--     tram group's), and a loop both ways'
--     second line from its own BHP way (the reverse order searched by
--     5.7, every leg set against the engine, spec 4.5 6, 11.37,
--     BHP-76): { mode = "replace",
--     legs (waypoints.leg's answers by leg: each stop gets its leg's in
--     place of all it had), count, asks, ms }, worked out again now on
--     the streets as they are (spec 4.5 1: "作る直前にもう一度"), and kept
--     with its ways (the stop list's numbers and paths then say what was
--     sent);
--   a bus group back from BHP, or from a tram group's own ways, to
--     Vanilla (plan.routeBackToVanilla), every line: { mode = "clear", why
--     = "vanilla" } (4.5 8); a group made a tram is of the first kind: BHP's
--     replace them (11.44);
--   nil for the rest: a Vanilla group's waypoints as before (4.5 the
--     2026-12-09 fate).
-- A tram group's ways are not worked out again: those its track was laid by
-- (model.tramPlan), under the new ids of the streets laid (model.
-- relaidWays); its answer has plan ({ [leg] = { edges, turnBack } }, what
-- built.lines[].plan shows) and relaid (the streets with a new id).
-- With the hub in the line (not noHub) and its legs paired, a BHP line's
-- answer has hub = { stop = 1 (the line's first stop), node (the platform
-- picked: its vehicle node's key, lanes.nodeKey), terminal, same (the
-- keys of the platforms of the same way; nil: not told), how } (spec 4.5
-- 5, 5.7 4: the build's hub stop; the second line's
-- picked on its own ways, the other way round). A BHP line's answer has
-- platforms = model.stopPlatforms' (every other stop on the platform its
-- BHP way arrives at, spec 4.5 5b, 11.37; the second line's by its own
-- ways).
-- Main thread (the game's search, the lanes read).
function model.buildWaypoints(m, g, k, a)
	local tram = type(g) == "table" and planMod.mode(g) == "tram"
	if type(m) ~= "table" or type(g) ~= "table" then return nil end
	if not model.bhpRoute(g) then
		if planMod.routeBackToVanilla(g) then
			return { mode = "clear", why = "vanilla" }
		end
		return nil
	end
	if not inner.plannedLine(g, k) then return nil end
	a = type(a) == "table" and a or {}
	local seq = type(a.seq) == "table" and a.seq or {}
	local okS, stops = pcall(route.lineStops, g.kind, a.hub, a.order, g.noHub)
	if not okS or type(stops) ~= "table" or #stops == 0 or #stops ~= #seq then
		-- (the stops the build sends are not the order's: none put, the
		-- game's way, rather than BHP's of other stops)
		read.log("bhpwp:seq", string.format("BHP waypoints of group %s not worked out for the build: %s stops "
			.. "against %d sent", tostring(g.id), okS and type(stops) == "table" and tostring(#stops) or "no", #seq), "warn",
			{ what = "the build's BHP waypoints (none sent: the game's way)", group = g.id, k = k,
			got = okS and (type(stops) == "table" and #stops or "none") or tostring(stops), sent = #seq })
		return { mode = "replace", legs = {}, count = 0, why = "seq" }
	end
	-- the streets as the build left them: read again when it laid one
	-- again (a new edge, a station's new entities); else the lane graph
	-- once more when it is not of them
	if a.touched then
		model.reloadStreets(m, "waypoints")
	elseif model.lanesStale(m) then
		model.readLanes(m, "build")
	end
	local vl, trams = nil, nil
	if tram then
		trams = model.tramPlan(m, g)
		vl = model.relaidWays(m, trams, k)
		if vl == nil or #vl.legs ~= #stops then
			read.log("bhpwp:tramplan", string.format("the ways of tram group %s line %s are not those of its %d stops: "
				.. "none of BHP's waypoints", tostring(g.id), tostring(k), #stops), "warn",
				{ what = "model.tramPlan (the line is made by the game's way)", group = g.id, k = k,
				got = vl and #vl.legs or "none", sent = #stops })
			return { mode = "replace", legs = {}, count = 0, why = "seq" }
		end
	else
		local okC, ctx = pcall(model.bhpContext, m, g, k)
		if not okC then
			read.log("model:bhpcontext", "the costs of a BHP group failed: " .. tostring(ctx), "warn",
				{ what = "bhpContext (its legs by the game's search)", group = g.id, got = tostring(ctx), at = "build" })
			ctx = { route = planMod.routeUsed(g), failed = true }
		end
		-- (a built group with a better way: between its line's platforms)
		if model.keepsPlatforms(m, g) then ctx = model.fixedContext(m, g, k, seq, ctx) end
		vl = model.searchBhp(m, g, stops, seq, model.builtLine(m, g, k), ctx)
	end
	local hub = nil
	if not g.noHub and type(vl.hub) == "table" and vl.hub.node ~= nil then
		local same = nil
		if type(vl.hub.same) == "table" then
			same = {}
			for _, p in ipairs(vl.hub.same) do if type(p) == "table" and p.key ~= nil then same[#same + 1] = p.key end end
		end
		hub = { stop = 1, node = vl.hub.node, terminal = vl.hub.terminal, same = same, how = vl.hub.how }
	elseif not g.noHub then
		-- (no platform of the hub with both legs: the game's, said in the
		-- record's built.lines[].hub)
		hub = { stop = 1, why = "noPair" }
	end
	-- every other stop's platform: where its BHP way arrives (spec 4.5 5b,
	-- 11.37), the second line's by its own ways (4.5 6)
	local okP, platforms = pcall(model.stopPlatforms, vl, stops, g.noHub)
	if not okP then
		read.log("bhpwp:platforms", "the stops' platforms of a BHP line not worked out: " .. tostring(platforms), "warn",
			{ what = "model.stopPlatforms (the game's platforms there)", group = g.id, k = k, got = tostring(platforms) })
		platforms = nil
	end
	local plan = inner.workOutWaypoints(m, g, vl, "build", k)
	-- the e2e's build '{"skipFirst":true}' (spec 8): none of them sent, so
	-- the rewrite after the line is made (spec 4.5 9b) has them to put
	if tram and m.tramPlans and m.tramPlans.skipFirst then
		for _, l in ipairs(plan.legs) do l.waypoints = {} end
		plan.count = 0
	end
	-- kept with its ways under the key the window reads them by: the
	-- stop list's numbers and paths say what the build sent (the
	-- carry-over of stage 8), also when the build stops after this
	m.vlines = m.vlines or {}
	local okK, key = pcall(model.lineKey, m, g, k, stops, a.hub)
	if okK and type(key) == "string" then
		vl.wp = plan
		m.vlines[key] = vl
		m.vrev = (m.vrev or 0) + 1
		m.wpPlanRev = (m.wpPlanRev or 0) + 1
	end
	local out = { mode = "replace", legs = plan.legs, count = plan.count, asks = plan.asks, ms = plan.ms, hub = hub,
		platforms = platforms }
	-- a built group rewritten for its cut track or a better way (spec 4.5,
	-- 11.50, 11.89): every stop keeps the game line's platform and
	-- alternatives (makeLine's keepPlatforms, as build.rotateLine), BHP's
	-- picks not sent
	if model.keepsPlatforms(m, g) then
		out.hub, out.platforms, out.keepPlatforms = nil, nil, true
	end
	if tram then
		out.plan, out.relaid = {}, vl.relaid
		for i, lg in ipairs(vl.legs) do
			local edges = {}
			for _, e in ipairs(lg.source == "bhp" and lg.bhpEdges or {}) do edges[#edges + 1] = e.id end
			out.plan[i] = { edges = edges, turnBack = lg.turnBack }
		end
		trams.made = trams.made or {}
		trams.made[k] = { vl = vl, wp = out, ents = seq }
	end
	return out
end

-- The platforms of line k of a standard bus group for the build (spec 5.8,
-- 11.49 §5.1; game_build.run's ctx.platformsFor): with the choice "round",
-- its ways searched again now from its stops (a.seq: the station groups
-- the build sends; model.searchLine with opts.round, not from the game's
-- line: the build makes it anew), and a row a stop { node (the platform
-- its leg in arrives at, else its leg out leaves from), alts = "station"
-- (the hub too: its station's; a bus terminal not the hub
-- too, as before) } or { why = "noLeg" }; makeLine puts them in place of
-- getBestLineAssignment's, also on a line that keeps the line manager's
-- waypoints (no exception). nil with "greedy" (the
-- game's as before 11.49), for a BHP group, a tram group, no stops or no
-- leg the game's search answered.
-- Main thread (the game's search).
function model.vanillaPlatforms(m, g, k, a)
	if type(g) ~= "table" or model.bhpRoute(g) then return nil end
	if planMod.mode(g) == "tram" then return model.standardPlatforms(m, g, k, a) end
	if platformsMod.choice() ~= "round" then return nil end
	a = type(a) == "table" and a or {}
	local seq = type(a.seq) == "table" and a.seq or {}
	if #seq < 2 then return nil end
	-- (a line the recalculation's budget left greedy, spec 5.8: its map is
	-- greedy's, so is its build; model.prepareWays' capped)
	local capped = type(m) == "table" and type(m.roundCapped) == "table" and m.roundCapped[tostring(g.id) .. ":" .. tostring(k)]
	local vl = model.searchLine("bus", seq, #seq, nil, { round = not capped })
	local out, any = {}, false
	local function isVanilla(lg) return lg.source == "vanilla" end
	for i = 1, #seq do
		local node = model.pickedAt(vl.legs, i, #seq, nil, isVanilla)
		out[i] = node ~= nil and { node = node, alts = "station" } or { why = "noLeg" }
		if node ~= nil then any = true end
	end
	pcall(trace.add, "build.platforms", { group = g.id, k = k, platforms = vl.platformChoice, picked = any,
		capped = capped and true or nil },
		{ level = "info" })
	-- (no leg of the game's way at all: the game's platforms, as before,
	-- not a warn a line)
	if not any then return nil end
	return out
end

-- The platforms of line k of a tram group on 標準 for the build (spec 4.5
-- 11.51 補った点 10; game_build.run's ctx.platformsFor): its stops and
-- order as built (plan.routeBuilt: only the route switched) { keep = true }
-- (every stop on the game line's platform and alternatives as they are,
-- makeLine's keepPlatforms, as 11.47 and 11.50); else a row a stop {
-- node (the platform its leg in arrives at by the game's TRAM search from
-- the stops, as the gate and the map ask it, model.vanillaBlocked), alts =
-- "station" } or { why = "noLeg" }, the 5.8 choice not looked at; nil
-- with no stops or no leg found. Main thread (the game's search).
function model.standardPlatforms(m, g, k, a)
	if type(m) ~= "table" or type(g) ~= "table" or type(m.state) ~= "table" then return nil end
	if planMod.routeBuilt(m.state, g) then return { keep = true } end
	a = type(a) == "table" and a or {}
	local seq = type(a.seq) == "table" and a.seq or {}
	if #seq < 2 then return nil end
	local vl = model.searchLine("tram", seq, #seq, nil)
	local out, any = {}, false
	local function isVanilla(lg) return lg.source == "vanilla" end
	for i = 1, #seq do
		local node = model.pickedAt(vl.legs, i, #seq, nil, isVanilla)
		out[i] = node ~= nil and { node = node, alts = "station" } or { why = "noLeg" }
		if node ~= nil then any = true end
	end
	pcall(trace.add, "build.platforms", { group = g.id, k = k, tram = true, picked = any }, { level = "info" })
	if not any then return nil end
	return out
end

-- The ways of line k of a tram group's plan (model.tramPlan) on the streets
-- as the build left them, in model.searchBhp's form: the same streets the
-- same way, each under its id of now (plan.renamed) and by the lanes it has
-- now (lanes.along), the platforms by the same node of the street under its
-- id of now: a street laid again keeps its nodes' indices and takes its
-- stop's platforms with it, but the stop's two stations change places in
-- their group [計測 2026-12-13: 8998:1 of station 1 -> 9177:1 of station 0,
-- and so each of the stops read], so the station's number would name the
-- platform across the street, where no lane goes the planned way
-- (BHP-95). No way is searched again (spec 4.5 【補った点 31】). A leg whose
-- lanes are not found has no steps. relaid: how many of the line's streets
-- have a new id. nil when the plan has no such line. Main thread.
function model.relaidWays(m, plan, k)
	local ln = type(plan) == "table" and plan.lines[k] or nil
	if type(ln) ~= "table" or type(ln.vl) ~= "table" then return nil end
	local G = model.tramGraph(m)
	local ends = inner.streetEnds(m)
	-- the platforms a stop has now: at (by key: their station and terminal),
	-- by (by "station:terminal": their key)
	local nowOf = {}
	local function platformsOf(ent)
		local now = nowOf[ent]
		if now == nil then
			now = { at = {}, by = {} }
			nowOf[ent] = now
			local okP, list = pcall(read.stopPlatforms, ent)
			for _, x in ipairs(okP and type(list) == "table" and list or {}) do
				local k2 = type(x) == "table" and lanesMod.keyOf(x.node) or nil
				if k2 ~= nil then
					now.at[k2] = now.at[k2] or x
					now.by[tostring(x.station) .. ":" .. tostring(x.terminal)] = k2
				end
			end
		end
		return now
	end
	-- a platform's key now, and its { station, terminal } now (nil: not read)
	local function keyNow(key)
		if key == nil then return nil end
		local e, i = lanesMod.nodeOf(key)
		local own = e ~= nil and lanesMod.nodeKey(plan.renamed(e), i) or key
		local p = plan.nodes[key]
		if not p then return own, nil end
		local now = platformsOf(p.ent)
		-- only a bus terminal's own platform whose node is gone (the station
		-- built again) is looked up by its numbers: they stay there [計測
		-- 2026-12-13, M3], a street stop's do not
		if now.at[own] == nil and not p.street then
			own = now.by[tostring(p.station) .. ":" .. tostring(p.terminal)] or own
		end
		return own, now.at[own]
	end
	local out = { legs = {}, fromLine = false, bhp = ln.vl.bhp, relaid = 0 }
	local seen = {}
	for i, lg in ipairs(ln.vl.legs) do
		local n = {}
		for key, v in pairs(lg) do n[key] = v end
		if lg.source == "bhp" then
			local seq, new = {}, nil
			for j, e in ipairs(lg.bhpEdges or {}) do
				seq[j] = { id = plan.renamed(e.id), dir = e.dir }
				if seq[j].id ~= e.id and not seen[e.id] then
					seen[e.id] = true
					out.relaid = out.relaid + 1
				end
			end
			for _, id in ipairs(lg.newTrack or {}) do
				new = new or {}
				new[#new + 1] = plan.renamed(id)
			end
			n.newTrack, n.bhpEdges = new, seq
			for _, side in ipairs({ "depart", "arrive" }) do
				local key, at = keyNow(lg[side .. "Key"])
				n[side .. "Key"], n[side] = key, keyText(key)
				if type(lg[side .. "At"]) == "table" then
					n[side .. "At"] = { node = n[side], station = at and at.station, terminal = at and at.terminal }
				end
			end
			local way = G and lanesMod.along(G, ends, seq, n.departKey, n.arriveKey) or nil
			n.steps = nil
			if way then
				n.steps, n.turnBack = laneSteps(m, G, way), way.turnBack
			end
		end
		out.legs[i] = n
	end
	local hub = ln.vl.hub
	if type(hub) == "table" then
		out.hub = {}
		for key, v in pairs(hub) do out.hub[key] = v end
		out.hub.node = keyNow(hub.node)
		if type(hub.same) == "table" then
			out.hub.same = {}
			for _, p in ipairs(hub.same) do
				local q = {}
				for key, v in pairs(type(p) == "table" and p or {}) do q[key] = v end
				q.key = keyNow(q.key)
				out.hub.same[#out.hub.same + 1] = q
			end
		end
	end
	return out
end

-- The plain waypoints of a list ({ entity, lane, param }), for the record
-- and the e2e
function inner.plainList(list)
	local out = {}
	for _, w in ipairs(type(list) == "table" and list or {}) do
		if type(w) == "table" then out[#out + 1] = { entity = w.entity, lane = w.lane, param = w.param } end
	end
	return out
end

-- Whether two lists of plain waypoints are the same: one by one, the same
-- street edge's lane, the param within 0.001 (the game keeps a float)
function inner.sameWaypoints(a, b)
	if #a ~= #b then return false end
	for i = 1, #a do
		local x, y = a[i], b[i]
		if x.entity ~= y.entity or x.lane ~= y.lane then return false end
		if type(x.param) ~= "number" or type(y.param) ~= "number" or math.abs(x.param - y.param) > 0.001 then return false end
	end
	return true
end

-- Notes what a line of the build got (game_build.run's
-- ctx.noteWaypoints): r = { line, wp (model.buildWaypoints' answer), sent
-- (makeLine's: { [stop] = plain waypoints }), back (build.lineWaypoints:
-- the line as read after the command, nil when not read), unread, ok (the
-- game took the command), op }. Kept in m.wpBuilt[g.id].lines[k] (the
-- e2e's built, paths after the build, routeValue.expectWaypoints) and
-- m.wpRun (this build's lines, its record entry): { line, k, mode, op,
-- ok, sent (per stop), sentTotal, capped (legs), mismatchLegs ({ leg,
-- why }: why a leg's way is not BHP's ("capped", "noEngine", "noPath",
-- "noPlace", "asks") or the line does not hold what was sent ("lost"),
-- or { why = "unread" } when the line was not read; none for a refused
-- command: nothing changed), back (per stop, as read), legs (paths'), hub
-- (r.hub: the hub stop's platform as sent, makeLine's: { station,
-- terminal, alternatives, how, why }), plan (a tram line's: per leg {
-- edges, turnBack, waypoints = the ones sent }, spec 4.5 9b), relaid }.
-- A line has one row a build: noted again (a tram line written once more,
-- spec 4.5 9b), its row is put in place of the first, so nothing is
-- counted twice; what the first had different is in refix.legs.
function model.noteBuiltWaypoints(m, g, k, r)
	if type(m) ~= "table" or type(g) ~= "table" or type(r) ~= "table" or type(r.wp) ~= "table" then return nil end
	local wp = r.wp
	-- a standard group's line given BHP's platforms (spec 5.8, wp.mode
	-- "platforms"): its platforms, keptWaypoints, nothing of waypoints
	-- (its hand waypoints are the line manager's, not sent)
	local platformsOnly = wp.mode == "platforms"
	local sent = type(r.sent) == "table" and r.sent or {}
	local n = 0
	for i in pairs(sent) do if type(i) == "number" and i > n then n = i end end
	local per, total, legs = {}, 0, {}
	for i = 1, n do
		local list = inner.plainList(sent[i])
		per[i] = #list
		total = total + #list
		local src = type(wp.legs) == "table" and type(wp.legs[i]) == "table" and wp.legs[i] or {}
		legs[i] = { waypoints = list, why = src.why, same = src.same, capped = src.capped, splits = src.splits }
	end
	local rec = { line = r.line, k = k, mode = wp.mode, why = wp.why, op = r.op, ok = r.ok == true, sent = per,
		sentTotal = total, capped = 0, mismatchLegs = {}, legs = legs,
		hub = type(r.hub) == "table" and r.hub or nil, relaid = wp.relaid }
	if type(wp.plan) == "table" then
		rec.plan = {}
		for i, p in ipairs(wp.plan) do
			rec.plan[i] = { edges = p.edges, turnBack = p.turnBack, waypoints = inner.plainList(sent[i]) }
		end
	end
	-- each stop's platform as sent and as the line holds it after (spec 4.5
	-- 9, 11.37: built.platforms, platformMismatch = the stops whose station
	-- or terminal read is not the one sent; not counted when not read)
	if type(r.platformsSent) == "table" then
		local plats, off, unreadN = {}, 0, 0
		local back = rec.ok and type(r.platformsBack) == "table" and r.platformsBack or nil
		for i, sentP in ipairs(r.platformsSent) do
			local got = back and back[i] or nil
			if type(got) ~= "table" then got = nil end
			plats[i] = { sent = type(sentP) == "table" and sentP or nil, read = got }
			if got and type(sentP) == "table" and (got.station ~= sentP.station or got.terminal ~= sentP.terminal) then
				off = off + 1
			end
			if back and not got then unreadN = unreadN + 1 end
		end
		rec.platforms, rec.platformMismatch = plats, off
		-- the line not read: true; some stops not read: their count (not in
		-- platformMismatch, so a 0 there is not a pass by itself)
		rec.platformsUnread = rec.ok and back == nil or (unreadN > 0 and unreadN) or nil
	end
	if type(r.platformFallback) == "table" and #r.platformFallback > 0 then rec.platformFallback = r.platformFallback end
	if type(r.keptWaypoints) == "table" and platformsOnly then rec.keptWaypoints = r.keptWaypoints end
	for i, l in ipairs(legs) do
		if l.capped then rec.capped = rec.capped + 1 end
		if inner.OFF_WAY[l.why] then rec.mismatchLegs[#rec.mismatchLegs + 1] = { leg = i, why = l.why } end
	end
	if rec.ok and not platformsOnly then
		if type(r.back) ~= "table" then
			rec.mismatchLegs[#rec.mismatchLegs + 1] = { why = "unread" }
		else
			local back = {}
			for j = 1, math.max(n, #r.back) do
				local got = inner.plainList(r.back[j])
				back[j] = #got
				if not inner.sameWaypoints(legs[j] and legs[j].waypoints or {}, got) then
					rec.mismatchLegs[#rec.mismatchLegs + 1] = { leg = j, why = "lost", sent = per[j] or 0, got = #got }
				end
			end
			rec.back = back
			rec.unread = (r.unread or 0) > 0 and r.unread or nil
		end
	end
	m.wpRun = m.wpRun or { lines = {}, groups = {} }
	m.wpRun.groups = m.wpRun.groups or {}
	-- (a standard group's: not in wpBuilt, whose sent waypoints the stop
	-- list and paths read as BHP's)
	if rec.ok and not platformsOnly then
		m.wpBuilt = m.wpBuilt or {}
		-- (the first line of the group this build: what an earlier build
		-- sent its lines is no more)
		local b = m.wpRun.groups[g.id] and m.wpBuilt[g.id] or nil
		if b == nil then b = { lines = {}, sent = 0 } end
		m.wpRun.groups[g.id] = true
		m.wpBuilt[g.id] = b
		b.lines[k] = rec
		b.sent = 0
		for _, x in pairs(b.lines) do b.sent = b.sent + (x.sentTotal or 0) end
	end
	rec.group = g.id
	local at = #m.wpRun.lines + 1
	for i, x in ipairs(m.wpRun.lines) do if x.group == g.id and x.k == k then at = i end end
	m.wpRun.lines[at] = rec
	return rec
end

-- The row of line k of group g in this build's run, nil when none.
local function runRow(m, g, k)
	for _, x in ipairs(type(m.wpRun) == "table" and m.wpRun.lines or {}) do
		if x.group == g.id and x.k == k then return x end
	end
	return nil
end

-- A tram line as the game has it, set against its plan leg by leg (spec
-- 4.5 9b): made = model.buildWaypoints' kept { vl, wp, ents }, r = { back
-- (build.lineWaypoints), platformsBack (build.linePlatforms), sent
-- (makeLine's waypoints by leg), platformsSent }. Each leg is asked of the
-- game from the platform its stop has now, through the waypoints it has
-- now, to the next stop's. Returns { off = { { leg, why } } (the legs not
-- as planned: another way, none, a waypoint sent that is gone, a stop at
-- its end on another platform), platforms (how many stops are on another),
-- noWay (the legs with no way), sum = #off + platforms }. A leg BHP has no
-- way of its own for is no leg of the plan. Main thread.
local function lineOff(m, made, r)
	local G, ends = model.tramGraph(m), inner.streetEnds(m)
	local function ask(a, b) return askGame(a, b, "TRAM") end
	local legs = made.vl.legs
	local n = #legs
	local out = { off = {}, platforms = 0, noWay = 0 }
	local moved, key = {}, {}
	for i = 1, n do
		local s = type(r.platformsSent) == "table" and r.platformsSent[i] or nil
		local b = type(r.platformsBack) == "table" and r.platformsBack[i] or nil
		if type(s) == "table" and type(b) == "table" and (s.station ~= b.station or s.terminal ~= b.terminal) then
			moved[i] = true
			out.platforms = out.platforms + 1
			local okP, list = pcall(read.stopPlatforms, made.ents[i])
			for _, p in ipairs(okP and type(list) == "table" and list or {}) do
				if type(p) == "table" and p.station == b.station and p.terminal == b.terminal then key[i] = lanesMod.keyOf(p.node) end
			end
		end
	end
	for i, lg in ipairs(legs) do
		if lg.source == "bhp" then
			local j = i % n + 1
			local from, to = moved[i] and key[i] or lg.departKey, moved[j] and key[j] or lg.arriveKey
			if moved[i] and key[i] == nil then from = nil end
			if moved[j] and key[j] == nil then to = nil end
			local back = inner.plainList(type(r.back) == "table" and r.back[i] or nil)
			local res = { same = false, why = "noPath" }
			if type(lg.steps) == "table" then
				res = waypointsMod.through(G, ends, { steps = lg.steps, from = from, to = to }, back, ask)
			end
			local why = not res.same and (res.why or "off") or nil
			if why == "noPath" or why == "noLane" then out.noWay = out.noWay + 1 end
			-- (the game has no TRAM way there: the build's word for it)
			if why == "noPath" then why = "noEngineWay" end
			if not inner.sameWaypoints(inner.plainList(type(r.sent) == "table" and r.sent[i] or nil), back) then why = why or "lost" end
			if moved[i] or moved[j] then why = why or "platform" end
			if why then out.off[#out.off + 1] = { leg = i, why = why } end
		end
	end
	out.sum = #out.off + out.platforms
	return out
end

-- What is to be put right on a tram line just made, before its vehicles
-- are bought (spec 4.5 9b, 11.44: waypoints
-- are added and the line put right once more; if it still differs, that is
-- only recorded; game_build.run's ctx.refixFor): r = lineOff's. Returns { wp
-- (what makeLine takes, nil: nothing to send), refix (the row's: { sent, legs
-- (the legs off: { leg, why }), added (the waypoints it puts that the line
-- has not), left, why }) }; nil for a line that is no tram group's of this
-- build. The legs off get their waypoints worked out again from none between
-- the planned platforms, the others keep those read, every stop is sent its
-- planned platform; only when the game, asked first, has no more legs without
-- a way and fewer legs and platforms off than now (why "noGain" else). Main
-- thread.
function model.refixLine(m, g, k, r)
	local plan = type(m) == "table" and type(g) == "table" and m.tramPlans and m.tramPlans.groups[g.id] or nil
	local made = plan and plan.made and plan.made[k] or nil
	if planMod.mode(g) ~= "tram" or not made or type(r) ~= "table" then return nil end
	local now = lineOff(m, made, r)
	made.first = now
	local legs, isOff = {}, {}
	for i, x in ipairs(now.off) do legs[i], isOff[x.leg] = x.leg, true end
	local refix = { sent = false, legs = now.off, added = 0, left = {} }
	if #legs == 0 and now.platforms == 0 then return { refix = refix, off = now } end
	local wp = {}
	for key, v in pairs(made.wp) do wp[key] = v end
	wp.legs, wp.count = {}, 0
	local G, ends = model.tramGraph(m), inner.streetEnds(m)
	local sent = {}
	for i, lg in ipairs(made.vl.legs) do
		local back = inner.plainList(r.back[i])
		if isOff[i] and type(lg.steps) == "table" then
			local res = waypointsMod.leg(G, ends, { steps = lg.steps, from = lg.departKey, to = lg.arriveKey },
				function(a, b) return askGame(a, b, "TRAM") end)
			if res.why == "noPath" then res.why = "noEngineWay" end
			for _, w in ipairs(res.waypoints) do
				local had = false
				for _, b in ipairs(back) do if b.entity == w.entity and b.lane == w.lane then had = true end end
				if not had then refix.added = refix.added + 1 end
			end
			wp.legs[i] = res
		else
			local was = type(made.wp.legs) == "table" and made.wp.legs[i] or {}
			wp.legs[i] = { waypoints = back, why = was.why, same = was.same, splits = was.splits }
		end
		sent[i] = wp.legs[i].waypoints
		wp.count = wp.count + #sent[i]
	end
	-- as the line would be: every stop on its planned platform
	local after = lineOff(m, made, { back = sent, sent = sent })
	if after.noWay > now.noWay or after.sum >= now.sum then
		refix.added, refix.left, refix.why = 0, legs, "noGain"
		return { refix = refix, off = now }
	end
	return { wp = wp, refix = refix, off = now }
end

-- The refix of line k kept on its row (game_build.run's ctx.noteRefix):
-- fix = model.refixLine's answer (its refix's why set by the build where
-- the second command failed: "refused", "error", "unread"), r = the line
-- as read after the second command (nil: none sent, or not read). The
-- row's mismatchLegs are then the legs still off (spec 4.5 9: the values
-- after 9b); worse: more off than before it, said once (no third command,
-- the first not put back). Returns the row.
function model.noteRefix(m, g, k, fix, r)
	local row = runRow(m, g, k)
	if not row or type(fix) ~= "table" or type(fix.refix) ~= "table" then return nil end
	local refix = fix.refix
	row.refix = refix
	local off = fix.off
	if type(r) == "table" then
		local plan = m.tramPlans and m.tramPlans.groups[g.id] or nil
		local made = plan and plan.made and plan.made[k] or nil
		if made then
			off = lineOff(m, made, r)
			refix.left = {}
			for i, x in ipairs(off.off) do refix.left[i] = x.leg end
			local first = made.first
			if first and (off.sum > first.sum or off.noWay > first.noWay) then
				refix.worse = true
				read.log("bhpwp:refixworse", string.format("tram line %s of group %s written once more is further off its plan: "
					.. "%d legs and platforms, %d before", tostring(row.line), tostring(g.id), off.sum, first.sum), "warn",
					{ what = "the second command of a tram line (spec 4.5 9b; left as it is)", group = g.id, k = k,
					line = row.line, n = off.sum, before = first.sum, noWay = off.noWay })
			end
		end
	end
	if type(off) == "table" and refix.why ~= "unread" then
		-- why a leg could not be put right is what its waypoints said
		local list = {}
		for i, x in ipairs(off.off) do
			local l = type(row.legs) == "table" and row.legs[x.leg] or nil
			list[i] = { leg = x.leg, why = l and inner.OFF_WAY[l.why] and l.why or x.why }
		end
		row.mismatchLegs = list
	end
	return row
end

-- A refix as one text for the record: "-" nothing off, else "sent" or the
-- reason, the legs off, the waypoints put, the legs left, "worse".
local function refixText(x)
	if type(x) ~= "table" then return nil end
	if not x.sent and x.why == nil and #(x.legs or {}) == 0 then return "-" end
	local legs = {}
	for i, l in ipairs(x.legs or {}) do legs[i] = string.format("%s:%s", tostring(l.leg), tostring(l.why)) end
	return string.format("%s legs=%s added=%d left=%s%s", x.sent and (x.why and "sent," .. tostring(x.why) or "sent")
		or tostring(x.why or "no"), table.concat(legs, ","), x.added or 0, table.concat(x.left or {}, ","),
		x.worse and " worse" or "")
end

-- The end of a build's waypoints (model.build's done): one record entry
-- build.waypoints (info) when a line got BHP's or had them taken off: per
-- line the waypoints sent, the legs capped and those not on BHP's way
-- (mismatchLegs); one warn line when a line does not hold what was sent
-- (the logging policy: the game's answer is a failure; a refused command
-- is game_build's warn).
-- m.wpRun stays as the e2e's built (model.builtState). made: the build's
-- result.made ({ {group, lines} }): a group made with no line noted (none
-- given: a Vanilla group's) forgets what an earlier build here sent it
-- (routeValue.expectWaypoints, paths).
function model.finishWaypointRun(m, made)
	local run = type(m) == "table" and m.wpRun or nil
	if type(run) ~= "table" then return end
	if type(m.wpBuilt) == "table" then
		for _, d in ipairs(type(made) == "table" and made or {}) do
			if type(d) == "table" and d.group ~= nil and not (type(run.groups) == "table" and run.groups[d.group]) then
				m.wpBuilt[d.group] = nil
			end
		end
	end
	if type(run.lines) ~= "table" or #run.lines == 0 then return end
	local lines, sentAll, mismatch, bad = {}, 0, 0, nil
	for i, r in ipairs(run.lines) do
		sentAll = sentAll + (r.ok and r.sentTotal or 0)
		mismatch = mismatch + #r.mismatchLegs
		if i <= model.WAYPOINT_LIST then
			-- (the legs and why as one text: the record keeps three tables deep)
			local ws = {}
			for j, x in ipairs(r.mismatchLegs) do if j <= model.WAYPOINT_LIST then ws[j] = tostring(x.leg) .. ":" .. x.why end end
			lines[i] = { group = r.group, k = r.k, line = r.line, mode = r.mode, ok = r.ok, sent = r.sentTotal,
				capped = r.capped, mismatch = #r.mismatchLegs, why = #ws > 0 and table.concat(ws, ",") or nil,
				hub = model.hubText(r.hub),
				platformMismatch = r.platformMismatch, refix = refixText(r.refix), relaid = r.relaid,
				platformFallback = r.platformFallback and table.concat(r.platformFallback, ",") or nil,
				keptWaypoints = r.keptWaypoints and r.keptWaypoints.stops or nil }
		end
		-- (a refused command is said by game_build's build:linecreate /
		-- build:lineupdate warn already)
		if bad == nil and r.ok then
			for _, x in ipairs(r.mismatchLegs) do
				if x.why == "lost" or x.why == "unread" then bad = { r = r, why = x.why, leg = x.leg } break end
			end
		end
	end
	local platOff, platBad = 0, nil
	for _, r in ipairs(run.lines) do
		platOff = platOff + (r.platformMismatch or 0)
		if platBad == nil and (r.platformMismatch or 0) > 0 then platBad = r end
	end
	run.sent, run.mismatch, run.platformMismatch = sentAll, mismatch, platOff
	-- the streets of the tram groups' plans read under new ids (spec 8)
	local re = { lines = 0, streets = 0, lost = 0 }
	for _, r in ipairs(run.lines) do
		if r.plan then
			re.lines, re.streets = re.lines + 1, re.streets + (r.relaid or 0)
			for _, l in ipairs(r.legs or {}) do if l.why == "noEngineWay" then re.lost = re.lost + 1 end end
		end
	end
	if re.lines > 0 then pcall(trace.add, "tram.relaid", re, { level = "info" }) end
	pcall(trace.add, "build.waypoints", { lines = lines, n = #run.lines, sent = sentAll, mismatch = mismatch,
		platformMismatch = platOff }, { level = "info" })
	-- the game kept another platform than BHP's on a stop (spec 4.5 9: not
	-- a notice to the player; the game's answer is a failure to the log)
	if platBad then
		read.log("bhpwp:built:platform", string.format("the build's platforms of group %s line %s: %d stops hold "
			.. "another platform than the one sent", tostring(platBad.group), tostring(platBad.line),
			platBad.platformMismatch), "warn", { what = "the platforms the build sent (build.waypoints)",
			group = platBad.group, k = platBad.k, line = platBad.line, stops = platBad.platformMismatch, all = platOff })
	end
	if bad then
		local r = bad.r
		read.log("bhpwp:built:" .. tostring(bad.why), string.format("the build's waypoints of group %s line %s: %s "
			.. "(%d sent)", tostring(r.group), tostring(r.line), tostring(bad.why), r.sentTotal or 0), "warn",
			{ what = "the waypoints the build sent (build.waypoints)", group = r.group, k = r.k, line = r.line,
			why = bad.why, leg = bad.leg, sent = r.sentTotal })
	end
end

-- The hub stop a build sent as one text for the record (makeLine's hub:
-- "<station>:<terminal>" and "+<alternatives' terminals>" or "~<how>"
-- when they were the station's all; "-<why>" when the game's platform
-- was left); nil for none.
function model.hubText(h)
	if type(h) ~= "table" then return nil end
	if h.station == nil or h.terminal == nil then return "-" .. tostring(h.why) end
	local alts = {}
	for _, x in ipairs(type(h.alternatives) == "table" and h.alternatives or {}) do
		if type(x) == "table" then alts[#alts + 1] = tostring(x.station) .. ":" .. tostring(x.terminal) end
	end
	return string.format("%s:%s+%s%s", tostring(h.station), tostring(h.terminal), table.concat(alts, ","),
		h.how ~= "mouths" and h.how ~= "sides" and ("~" .. tostring(h.how)) or "")
end

-- The e2e's built (spec 4.5 9, 8: beside state.track): the last build's
-- lines that got BHP's waypoints or had them taken off: { waypointsSent
-- (every line's that the game took), mismatchLegs (how many legs, every
-- line's), lines = { { group, k, line, mode, op, ok, sent (per stop),
-- sentTotal, capped, mismatchLegs, back (per stop as read after), hub
-- (model.noteBuiltWaypoints'); a tram line's also plan ({ edges,
-- turnBack, waypoints } a leg: the way it was made on and what it was
-- sent), refix (model.refixLine's: the one rewrite after it was made) and
-- relaid (its streets laid again since it was planned) } } };
-- nil when the last build in this window put or took off none.
function model.builtState(m)
	local run = type(m) == "table" and m.wpRun or nil
	if type(run) ~= "table" or type(run.lines) ~= "table" or #run.lines == 0 then return nil end
	local lines, platforms, platOff = {}, {}, 0
	for i, r in ipairs(run.lines) do
		lines[i] = { group = r.group, k = r.k, line = r.line, mode = r.mode, why = r.why, op = r.op, ok = r.ok,
			sent = r.sent, sentTotal = r.sentTotal, capped = r.capped, mismatchLegs = r.mismatchLegs, back = r.back,
			unread = r.unread, hub = r.hub, platformMismatch = r.platformMismatch, refix = r.refix, plan = r.plan,
			relaid = r.relaid,
			platformFallback = r.platformFallback, keptWaypoints = r.keptWaypoints }
		if r.platforms then
			platforms[#platforms + 1] = { group = r.group, k = r.k, line = r.line, stops = r.platforms,
				unread = r.platformsUnread }
		end
		platOff = platOff + (r.platformMismatch or 0)
	end
	return { waypointsSent = run.sent or 0, mismatchLegs = run.mismatch or 0, lines = lines, platforms = platforms,
		platformMismatch = platOff }
end

-- How many waypoints the group's game lines have now (every line's, as
-- model.refreshLive read them: routeValue.lineWaypoints, spec 4.4, 8);
-- nil when not read (no lines, or not read since the build).
function model.lineWaypointCount(m, g)
	if type(m) ~= "table" or type(g) ~= "table" then return nil end
	local ls = m.live and m.live.lineStops and m.live.lineStops[g.id]
	if type(ls) ~= "table" or next(ls) == nil then return nil end
	local n = 0
	for _, stops in pairs(ls) do
		for _, st in ipairs(type(stops) == "table" and stops or {}) do
			if type(st) == "table" and type(st.waypoints) == "number" then n = n + st.waypoints end
		end
	end
	return n
end

-- The waypoints the last build in this window sent the group
-- (routeValue.expectWaypoints, spec 4.4, 8): every line's it noted; nil
-- when it built none of them here.
function model.expectWaypoints(m, g)
	local b = type(m) == "table" and type(g) == "table" and type(m.wpBuilt) == "table" and m.wpBuilt[g.id] or nil
	return type(b) == "table" and b.sent or nil
end

-- Asks the base game's path search for every line of every group whose
-- ways it has not given yet (model.lineKey), and keeps them in m.vlines;
-- routeInfo draws and counts from them. Main thread only: model.open,
-- refreshLive and the window's refresh (a join) call it. Returns whether
-- there is something new to draw: ways asked or an order worked out again
-- by BHP's costs (vrev went up: the map works its lines out again), BHP
-- waypoints worked out (the stop list's numbers), the other lines' ways or
-- whether a depot reaches a group (the track to lay);
-- false with the base game's search off (m.vanillaOn).
function model.prepareWays(m, atOpen)
	if type(m) ~= "table" or type(m.state) ~= "table" then return false end
	if not m.vanillaOn then
		-- no search of the made lines' ways to set against the plan
		if m.wayCheck then pcall(model.finishWayCheck, m, "noSearch") end
		return false
	end
	m.vlines = m.vlines or {}
	-- each step's ms (m.waysTimes, the last search's; the open's also in
	-- m.openWaysTimes: the record's window.open)
	local laps = model.laps()
	if atOpen then m.openWaysTimes = laps else m.waysTimes = laps end
	-- the built lines' terminals as the game has them now (the keys, spec
	-- 11.47 R3)
	local okT, errT = pcall(model.readLineTerms, m)
	if not okT then
		read.log("model:lineterms", "the built lines' terminals not read: " .. tostring(errT), "warn",
			{ what = "readLineTerms (the keys as before)", got = tostring(errT) })
	end
	-- and the top speeds of their vehicles (spec 11.89)
	local okV, errV = pcall(model.readLineSpeeds, m)
	if not okV then
		m.lineSpeeds = nil
		read.log("model:linespeeds", "the built lines' top speeds not read: " .. tostring(errV), "warn",
			{ what = "readLineSpeeds (the chosen consist's)", got = tostring(errV) })
	end
	laps.lap("lineTerms")
	-- the lane graph for the groups whose ways are BHP's, when it is not
	-- of the streets and the hub now (model.lanesToken): the first switch
	-- to BHP (or an Undo back to it) reads it here, once, and the ways
	-- below are BHP's at once (spec 5.7 1: state.lanes.reads 0 -> 1)
	if model.lanesWanted(m) then
		if model.lanesStale(m) then
			local reads = m.lanesStat and m.lanesStat.reads or 0
			model.readLanes(m, reads > 0 and "hub" or "route")
		end
	end
	laps.lap("lanes")
	local asked = 0
	-- per BHP group: what its legs are searched with (once a group) and
	-- the record's counts (route.search)
	local bhpCtx, bhpStat, bhpOrder = {}, {}, {}
	-- per standard bus group: its lines' platforms' record (ways.platforms)
	local vanStat, vanOrder = {}, {}
	-- the standard groups' round pairs of this recalculation (spec 5.8:
	-- model.ROUND_PAIRS_ALL; the lines past it greedy's, said once below)
	local roundBudget = { left = model.ROUND_PAIRS_ALL, over = 0 }
	-- the lines left greedy by it, "<group>:<k>" (the build sends greedy's
	-- platforms for them, model.vanillaPlatforms: as their map); a line
	-- kept from before keeps its mark
	m.roundCapped = type(m.roundCapped) == "table" and m.roundCapped or {}
	local roundCapped = m.roundCapped
	local function stopwatch() return read.stopwatch and read.stopwatch() or function() return nil end end
	-- the BHP lines' ways taken from those kept at an open before
	-- (model.keptTown) and those searched and kept now: the record's
	-- ways.reuse; the stops' nodes read once for the keys (m.keptMemo)
	local reuse = { groups = {}, lines = 0, legs = 0, searched = {}, searchedLines = 0, kept = 0 }
	m.keptMemo = {}
	-- a BHP group's context, made once a top speed (its costs: ctxMs, the
	-- record's); k: line k's (model.lineMaxSpeed)
	local ctxBySpeed = {}
	local function ctxOf(g, k)
		local at = tostring(g.id) .. "/" .. tostring(model.lineMaxSpeed(m, g, k))
		if ctxBySpeed[at] == nil then
			local watchC = stopwatch()
			local okC, ctx = pcall(model.bhpContext, m, g, k)
			local ms = watchC()
			if not okC then
				read.log("model:bhpcontext", "the costs of a BHP group failed: " .. tostring(ctx), "warn",
					{ what = "bhpContext (its legs by the game's search)", group = g.id, got = tostring(ctx) })
				ctx = { route = planMod.routeUsed(g), failed = true }
			end
			ctx.ms = type(ms) == "number" and ms or 0
			ctxBySpeed[at] = ctx
			if bhpCtx[g.id] == nil then
				bhpCtx[g.id] = ctx
				bhpOrder[#bhpOrder + 1] = g
			else
				bhpCtx[g.id].ms = bhpCtx[g.id].ms + ctx.ms
			end
		end
		return ctxBySpeed[at]
	end
	local function statOf(g)
		local st = bhpStat[g.id] or { lines = 0, legs = 0, bhp = 0, miss = 0, cost = 0, ms = 0, noDir = 0,
			misses = {}, missN = 0, hubs = {}, ctxMs = 0, again = 0 }
		bhpStat[g.id] = st
		return st
	end
	local ordered = 0
	-- a BHP line's ways: the answer of an open before on the same streets,
	-- lanes, stops and weights when kept (model.keptLine: the same as
	-- searched again), else searched and kept
	local function askBhp(g, k, seq, key, hub, line)
		local e = model.keptTown(m)
		local got = { e = e }
		if e then got.kkey, got.homes = model.keptLineKey(m, g, k, seq, hub, seqEntities(seq, hub), m.keptMemo) end
		got.was = got.kkey and model.keptLine(e, got.kkey) or nil
		got.vl = got.was or model.searchBhp(m, g, seq, seqEntities(seq, hub), line, ctxOf(g, k))
		if not got.was then
			got.keptNow = e ~= nil and got.kkey ~= nil and model.keepLine(e, got.kkey, got.homes, got.vl)
		end
		return got
	end
	-- the ways searched to choose a loop's way round before its line is
	-- drawn: recorded with the line drawn by them, not searched again
	local early = {}
	-- the standard bus loops whose other way round is searched after every
	-- line drawn, with the pairs of platforms left then
	local later = {}
	-- the record (trace.lua, BHP-67): what the game's search answered, leg
	-- by leg
	local function noteSearch(g, k, seq, key, line)
		pcall(function()
			local legs = {}
			for i, l in ipairs(m.vlines[key].legs or {}) do
				local a, b = seq[i], seq[i % #seq + 1]
				legs[i] = { from = a and a.name or "?", to = b and b.name or "?", source = l.source,
					steps = type(l.steps) == "table" and #l.steps or nil, ms = l.ms,
					depart = l.depart, arrive = l.arrive, fromN = l.fromN, toN = l.toN }
				-- the edges it runs on: a built line's (fromLine)
				-- to set against the plan's (build.legs)
				if type(l.steps) == "table" then
					traceEdges(legs[i], model.stepEdges(l.steps))
					legs[i].edgesFrom = "steps"
				end
			end
			trace.add("ways.search", { group = g.id, k = k, mode = planMod.mode(g), line = line,
				fromLine = m.vlines[key].fromLine or nil, legs = legs })
		end)
	end
	-- a standard line's platforms' record
	-- (other: of a loop's way round searched to choose, not drawn)
	local function noteVanilla(g, k, key, other)
		local pc = m.vlines[key].platformChoice
		if pc == nil then return end
		if not other then roundCapped[tostring(g.id) .. ":" .. tostring(k)] = pc.why == "tooManyAll" or nil end
		vanStat[g.id] = vanStat[g.id] or {}
		model.notePlatforms(vanStat[g.id], k, pc, other)
		if vanStat[g.id].g == nil then
			vanStat[g.id].g = g
			vanOrder[#vanOrder + 1] = g
		end
	end
	-- the place of a stop just put into a line, before the ways of its
	-- group (a line in another order is new to draw, also when its ways
	-- are all kept from before)
	if model.settleInsert(m, ctxOf) then ordered = ordered + 1 end
	laps.lap("insert")
	for _, g in ipairs(m.state.groups) do
		local bhp = model.ownWays(m, g)
		-- a BHP group's work timed whole (the record's ms: its costs, its
		-- order's walks, the searches again in the round, the game's
		-- search for a miss)
		local watchG = bhp and stopwatch() or nil
		-- its automatic order by BHP's costs (spec 5.7 5), before its ways
		-- are worked out with that order
		if bhp then
			local okO, t = pcall(model.bhpOrderCosts, m, g, ctxOf)
			if not okO then
				read.log("model:bhporder", "the order costs of a BHP group failed: " .. tostring(t), "warn",
					{ what = "bhpOrderCosts (its order by the streets' metres)", group = g.id, got = tostring(t) })
			elseif t then
				ordered = ordered + 1
				statOf(g).order = { pairs = t.pairs, missing = t.missing, searches = t.searches, points = t.points,
					why = t.why, ms = t.ms }
			end
		end
		local hub = model.groupHub(m, g)
		-- the way round a loop one way runs, by both ways' cost; a standard
		-- bus group's the other way after the lines drawn (later)
		local way = model.wayToSettle(m, g, hub)
		if way and (bhp or planMod.mode(g) == "tram") then
			model.settleWay(m, g, way, function(seq, key)
				asked = asked + 1
				local got = bhp and askBhp(g, 1, seq, key, hub)
					or { vl = model.searchLine("tram", seqEntities(seq, hub), #seq, nil, {}) }
				early[key] = got
				return got.vl
			end)
			ordered = ordered + 1
			way = nil
		end
		local info = model.routeInfo(m, g)
		for k, order in ipairs(info.orders or {}) do
			local seq = route.lineStops(g.kind, hub, order, g.noHub)
			if #seq > 0 then
				local key = model.lineKey(m, g, k, seq, hub)
				-- a tram line BHP made by its own way: the game's TRAM way of
				-- the line too, what its track is told by (model.lineTramLegs);
				-- and of every tram group on カスタム with tram lines, whether
				-- 標準 can be chosen (model.vanillaBlocked, spec 3.9 11.51 補った
				-- 点 1: a changed one's stops as they are now)
				if (markedLine(m, g) and model.builtLine(m, g, k) ~= nil)
					or (bhp and planMod.mode(g) == "tram" and planMod.tramLines(g)) then
					local gk = model.gameKey(m, g, k, seq, hub)
					if m.vlines[gk] == nil then
						m.vlines[gk] = model.searchLine("tram", seqEntities(seq, hub), #seq, model.builtLine(m, g, k))
						asked = asked + 1
					end
				end
				-- (a standard line the budget left greedy, spec 5.8: searched again
				-- once this recalculation has room for its pairs; not each time)
				local old = m.vlines[key]
				local capped = type(old) == "table" and type(old.platformChoice) == "table"
					and old.platformChoice.why == "tooManyAll" and old.platformChoice or nil
				if capped and type(capped.wanted) == "number" and capped.wanted <= roundBudget.left then
					m.vlines[key] = nil
				end
				-- (the build's mark from the ways this line is drawn with: also a
				-- way taken from the cache, which another group of the same stops
				-- or the choice switched back may have left; searched below: set
				-- again there)
				if not bhp then
					roundCapped[tostring(g.id) .. ":" .. tostring(k)] = (m.vlines[key] ~= nil and capped) and true or nil
				end
				if way then
					later[#later + 1] = { g = g, way = way, hub = hub, key = key, searched = m.vlines[key] == nil }
				end
				local got = early[key]
				early[key] = nil
				if m.vlines[key] == nil or got then
					local line = model.builtLine(m, g, k)
					if bhp then
						-- spec 5.5, 5.7: BHP's own search, built or not
						if not got then
							got = askBhp(g, k, seq, key, hub, line)
							asked = asked + 1
						end
						m.vlines[key] = got.vl
						local e, kkey, homes, was = got.e, got.kkey, got.homes, got.was
						if was then
							reuse.groups[g.id] = true
							reuse.lines = reuse.lines + 1
							reuse.legs = reuse.legs + #(was.legs or {})
						else
							reuse.searched[g.id] = true
							reuse.searchedLines = reuse.searchedLines + 1
							if got.keptNow then reuse.kept = reuse.kept + 1 end
						end
						-- built and unchanged: as the game's line runs it, with
						-- BHP's ways between its platforms beside it (spec 11.89)
						if line ~= nil and planMod.status(m.state, g) == "built" then
							local plan = m.vlines[key]
							local ents = seqEntities(seq, hub)
							local okL, vlL = pcall(model.lineWaysOf, m, g, k, line, plan, ents, function(fixed)
								local fkey = nil
								if kkey then
									local at = {}
									for i, x in ipairs(fixed) do at[i] = tostring(lanesMod.keyOf(x)) end
									fkey = kkey .. "#fixed:" .. table.concat(at, ",")
								end
								local kept = fkey and model.keptLine(e, fkey) or nil
								if kept then return kept end
								local fctx = {}
								for x, v in pairs(ctxOf(g, k)) do fctx[x] = v end
								fctx.fixed = fixed
								local calc = model.searchBhp(m, g, seq, ents, line, fctx)
								if fkey then model.keepLine(e, fkey, homes, calc) end
								return calc
							end)
							if okL and type(vlL) == "table" then
								m.vlines[key] = vlL
							else
								plan.calcWhy = "error"
								read.log("model:gameline", "a built line's legs not set against its terminals: " .. tostring(vlL),
									"warn", { what = "lineWaysOf (the legs stay BHP's)", group = g.id, k = k, line = line,
									got = tostring(vlL) })
							end
						end
						-- (the record's counts: of a search only)
						local st = was == nil and statOf(g) or { lines = 0, legs = 0, bhp = 0, miss = 0, cost = 0, noDir = 0,
							again = 0, misses = {}, hubs = {}, missN = 0 }
						local one = m.vlines[key].bhp or {}
						st.lines = st.lines + 1
						for _, f in ipairs({ "legs", "bhp", "miss", "cost", "noDir", "again" }) do
							st[f] = st[f] + (one[f] or 0)
						end
						-- (ms: the group's whole, below; the legs' own ms
						-- leave out the searches done again and the game's)
						st.legMs = (st.legMs or 0) + (one.ms or 0)
						st.missN = st.missN + (one.miss or 0)
						for _, x in ipairs(one.misses or {}) do
							x.k = k
							if #st.misses < model.ROUTE_MISS_LIST then st.misses[#st.misses + 1] = x end
						end
						for _, h in ipairs(one.hubs or {}) do
							h.k = k
							st.hubs[#st.hubs + 1] = h
						end
						model.notePlatforms(st, k, m.vlines[key].platformChoice)
					else
						-- (a standard bus group's platforms over the round, spec 5.8)
						if not got then
							m.vlines[key] = model.searchLine(planMod.mode(g), seqEntities(seq, hub), #seq, line,
								{ round = planMod.mode(g) ~= "tram", budget = roundBudget })
							asked = asked + 1
						end
						-- (one that may be turned below: recorded then)
						if not way then noteVanilla(g, k, key) end
					end
					if not way then noteSearch(g, k, seq, key, line) end
					-- a line the last build made: its ways against the plan
					-- (BHP-71), once
					if line ~= nil and m.wayCheck then
						local okC, errC = pcall(model.compareWays, m, g, k, line, seq, m.vlines[key])
						if not okC then
							read.log("model:waycheck", "setting the made ways against the plan failed: " .. tostring(errC),
								"warn", { what = "compareWays (ways.compare not recorded)", group = g.id, k = k, line = line,
								got = tostring(errC) })
						end
					end
				end
			end
		end
		-- whether the ways its lines run and those by the settings now
		-- differ (spec 11.89)
		if bhp then
			local okU, errU = pcall(model.compareRoute, m, g, ctxOf)
			if not okU then
				read.log("model:routeupdate", "a built group's ways not set against the settings': " .. tostring(errU), "warn",
					{ what = "compareRoute (no notice of a better way)", group = g.id, got = tostring(errU) })
			end
		end
		-- a BHP group that worked something out: its whole ms, and its
		-- costs' (ctxMs: whether groups of the same weights share one table
		-- is decided by these in the e2e, the carry-over of stage 6)
		if watchG and bhpCtx[g.id] ~= nil then
			local st = statOf(g)
			local ms = watchG()
			st.ctxMs = bhpCtx[g.id].ms or 0
			st.ms = type(ms) == "number" and ms or (st.ctxMs + (st.legMs or 0))
		end
		-- (a group's work: BHP's own ways, or the base game's search)
		laps.lap(bhp and "bhp" or "standard")
	end
	-- the standard bus loops' other way round, by the pairs of platforms
	-- the lines drawn left (none taken from them); recorded: the way chosen
	for _, x in ipairs(later) do
		local g, left = x.g, { left = roundBudget.left, over = 0 }
		local searched = { [x.key] = x.searched }
		model.settleWay(m, g, x.way, function(seq, key)
			asked = asked + 1
			searched[key] = true
			return model.searchLine("bus", seqEntities(seq, x.hub), #seq, nil, { round = true, budget = left })
		end)
		roundBudget.left = left.left
		ordered = ordered + 1
		local order = (model.routeInfo(m, g).orders or {})[1]
		local seq = order and route.lineStops(g.kind, x.hub, order, g.noHub) or {}
		local key = model.lineKey(m, g, 1, seq, x.hub)
		if m.vlines[key] ~= nil and (x.searched or key ~= x.key) then
			noteVanilla(g, 1, key)
			noteSearch(g, 1, seq, key)
		end
		-- (the time of the one not drawn, apart)
		local other = key == x.way.asked and x.way.back or x.way.asked
		if searched[other] and m.vlines[other] ~= nil then noteVanilla(g, 1, other, true) end
	end
	if #later > 0 then laps.lap("standard") end
	-- the edits judged once the way round is known (markAutoCustom)
	model.settleMarks(m)
	-- the BHP groups' searches of this recalculation (the logging policy):
	-- one record entry a group, one warn for the legs that went to the
	-- game's search, one info line when slow
	local bhpTotal = nil
	if #bhpOrder > 0 then
		local okN, t = pcall(model.noteBhpSearch, m, bhpOrder, bhpCtx, bhpStat)
		if okN and type(t) == "table" then bhpTotal = t end
	end
	-- the standard groups' platforms (spec 5.8, 8.1): one entry a group;
	-- their ms with the BHP groups' one info line when slow
	pcall(model.noteVanillaPlatforms, m, vanOrder, vanStat, bhpTotal)
	if roundBudget.over > 0 then
		read.log("roundbudget", string.format("BHP platforms: %d standard lines kept their leg-by-leg platforms "
			.. "(more than %d pairs to ask in one recalculation)", roundBudget.over, model.ROUND_PAIRS_ALL), "info",
			{ over = roundBudget.over, limit = model.ROUND_PAIRS_ALL }, true)
	end
	laps.lap("records")
	m.keptMemo = nil
	-- one entry when a BHP line's ways were kept or taken from those kept
	if reuse.lines > 0 or reuse.searchedLines > 0 then
		local function n(set) local c = 0 for _ in pairs(set) do c = c + 1 end return c end
		-- why: what the kept ways before differed in (nil: the same;
		-- "noLanes": no lane graph to keep them by)
		local e = model.keptTown(m)
		local why = "noLanes"
		if e then why = e.why end
		m.waysReuse = { town = m.town, groups = n(reuse.groups), lines = reuse.lines, legs = reuse.legs,
			searchedGroups = n(reuse.searched), searchedLines = reuse.searchedLines, kept = reuse.kept,
			why = why, homes = e and e.homesWhy or nil, checkMs = e and e.checkMs or nil }
		pcall(trace.add, "ways.reuse", m.waysReuse, { level = "info" })
	end
	model.settleUpdateHover(m)
	-- the waypoints of the BHP groups not built as they are now (spec 4.5
	-- 1: worked out with their ways, for the stop list's numbers, 4.5 10),
	-- once a way: also for a group changed since its ways were searched
	-- (its key the same: another number of buses)
	local planned = false
	for _, g in ipairs(m.state.groups) do
		local okW, did = pcall(model.planWaypoints, m, g)
		if not okW then
			read.log("model:waypoints", "working out a BHP group's waypoints failed: " .. tostring(did), "warn",
				{ what = "planWaypoints (its numbers count none)", group = g.id, got = tostring(did) })
		elseif did then
			planned = true
		end
	end
	-- (refreshLive's text: the numbers they change are drawn again, the
	-- carry-over of stages 7 and 8)
	if planned then m.wpPlanRev = (m.wpPlanRev or 0) + 1 end
	laps.lap("waypoints")
	-- the build's check ends with this search of the ways: the legs not
	-- searched again, and one warn line for those off the plan
	if m.wayCheck then pcall(model.finishWayCheck, m, "notSearched") end
	-- (an order worked out again by BHP's costs is something new too: the
	-- map works its lines out again)
	if asked > 0 or ordered > 0 then m.vrev = (m.vrev or 0) + 1 end
	-- whether a depot reaches the lines as they run now (model.track)
	local okD, depots = pcall(model.prepareDepots, m)
	if not okD then
		read.log("model:askdepots", "whether a depot reaches the lines not asked: " .. tostring(depots), "warn",
			{ what = "prepareDepots (the way by the streets read)", got = tostring(depots) })
		depots = false
	end
	laps.lap("depots")
	-- the other lines' ways (spec 11.29 2), on the lines tab only
	local others = model.prepareOtherWays(m)
	laps.lap("others")
	-- the slow searches of this recalculation: one line (the logging
	-- policy: no line a search)
	if read.slowReport then pcall(read.slowReport, "ways") end
	-- (something new to draw: an order worked out again by BHP's costs, or
	-- waypoints worked out, which change the stop list's numbers)
	return asked > 0 or ordered > 0 or others or planned or depots
end

------------------------------------------------------------------------
-- the other lines along their streets (spec 11.29 2)
------------------------------------------------------------------------

-- How far past a circle the streets were read in (snap.streetAreas) a
-- stop of another line, or the straight line between two of its stops,
-- may be for the line to be one the map may draw: its way runs along the
-- streets, not straight, and may bend onto those read. A line farther off
-- has no leg on a street read, so nothing of it is drawn (model.
-- otherLineDraws draws a leg along the streets read only) [推測: no way
-- between two stops bends this far off the straight line onto the town's
-- streets].
model.OTHER_REACH = 500
-- and past that, a share of the straight length between the two stops: a
-- long leg (one town to another) may leave the straight line far more
-- than a short one does, onto the streets of the town on its way (the
-- share is a guess, not measured: such a way bends off the straight line
-- by no more than a quarter of its length)
model.OTHER_REACH_SHARE = 0.25

-- The square of the distance from (px, py) to the piece a - b.
local function pieceDist2(px, py, ax, ay, bx, by)
	local dx, dy = bx - ax, by - ay
	local len2 = dx * dx + dy * dy
	local t = len2 > 0 and ((px - ax) * dx + (py - ay) * dy) / len2 or 0
	if t < 0 then t = 0 elseif t > 1 then t = 1 end
	local qx, qy = ax + t * dx - px, ay + t * dy - py
	return qx * qx + qy * qy
end

-- Whether another line may be drawn on this town's map: a stop of it is
-- one of the town's (snap.stops, snap.townGroups), or a stop or the
-- straight line between two of its stops in the order the map draws its
-- legs (model.otherLineDraws) comes within OTHER_REACH, and
-- OTHER_REACH_SHARE of that piece's length, of a circle read.
-- near: the town's stops and the circles (model.otherLines).
local function otherNear(near, info, groups)
	for _, gr in ipairs(groups) do
		if gr ~= nil and near.stops[gr] then return true end
	end
	local at = {}
	for _, q in ipairs(type(info.points) == "table" and info.points or {}) do
		if type(q) == "table" and q.group ~= nil and at[q.group] == nil and type(q.x) == "number"
			and type(q.y) == "number" then
			at[q.group] = q
		end
	end
	local n = #groups
	for i = 1, n do
		local a, b = at[groups[i]], at[groups[i % n + 1]]
		if a then
			b = b or a
			local len = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
			for _, c in ipairs(near.areas) do
				local r = c.r + model.OTHER_REACH + len * model.OTHER_REACH_SHARE
				if pieceDist2(c.x, c.y, a.x, a.y, b.x, b.y) <= r * r then return true end
			end
		end
	end
	return false
end

-- The player's bus and tram lines that are no group's (not
-- drawn on the stops tab, along the streets on the lines tab; the first
-- spec's "手で引いた路線＝灰色の細い線（触らない）"): { { line, info
-- (read.lines'), mode ("bus" / "tram", present.lineMode), groups (its stops'
-- station groups in order), key (what its ways are kept by: mode, line,
-- groups) } }, by line id. Trains, ships and planes are not drawn (the
-- map is the buses' and trams'). Only the lines that may be drawn on this
-- town's map (otherNear): those elsewhere in the game are not searched
-- (snap.lines holds every line of the player). With no circles read, all.
-- Second answer: { candidates (the bus and tram lines that are no group's),
-- outside (those left out as elsewhere) }. Pure Lua: the map's draw asks
-- it.
function model.otherLines(m)
	local out = {}
	local counts = { candidates = 0, outside = 0 }
	if type(m) ~= "table" or type(m.snap) ~= "table" or type(m.state) ~= "table" then return out, counts end
	local ours = {}
	for _, g in ipairs(m.state.groups or {}) do
		for _, l in ipairs(g.lines or {}) do ours[l] = true end
	end
	local near = nil
	local areas = {}
	for _, c in ipairs(type(m.snap.streetAreas) == "table" and m.snap.streetAreas or {}) do
		if type(c) == "table" and type(c.x) == "number" and type(c.y) == "number" and type(c.r) == "number" then
			areas[#areas + 1] = c
		end
	end
	if #areas > 0 then
		near = { areas = areas, stops = {} }
		for _, s in ipairs(type(m.snap.stops) == "table" and m.snap.stops or {}) do
			if type(s) == "table" and s.entity ~= nil then near.stops[s.entity] = true end
		end
		for gr in pairs(type(m.snap.townGroups) == "table" and m.snap.townGroups or {}) do near.stops[gr] = true end
	end
	for line, info in pairs(m.snap.lines or {}) do
		if not ours[line] and type(info) == "table" then
			local mode = present.lineMode(info.veh, info.stops)
			if mode == "bus" or mode == "tram" then
				local groups = {}
				if type(info.groups) == "table" then
					for i, gr in ipairs(info.groups) do groups[i] = gr end
				else
					for i, q in ipairs(type(info.points) == "table" and info.points or {}) do groups[i] = q.group end
				end
				counts.candidates = counts.candidates + 1
				if near and not otherNear(near, info, groups) then
					counts.outside = counts.outside + 1
				else
					local parts = {}
					for i, gr in ipairs(groups) do parts[i] = tostring(gr) end
					out[#out + 1] = { line = line, info = info, mode = mode, groups = groups,
						key = table.concat({ mode, tostring(line), table.concat(parts, ",") }, "|") }
				end
			end
		end
	end
	table.sort(out, function(a, b) return tostring(a.line) < tostring(b.line) end)
	return out, counts
end

-- Asks the base game's path search for the other lines' ways not asked
-- yet (model.searchLine, as a built group's: from the vehicle nodes the
-- line gives its stops, read.lineNodes), kept in m.otherVlines by
-- model.otherLines' key, so a redraw searches nothing; the lines read
-- again (another key) are asked again. Only on the lines tab: the stops
-- tab does not draw them, so a town opened there asks once the tab is
-- switched. m.otherWays: what was searched, for the e2e's state.otherWays
-- (lines, legs, found, none, candidates, outside, ms, at; at changes only when something was
-- searched). Main thread (model.prepareWays). Returns whether something
-- was asked.
function model.prepareOtherWays(m)
	if type(m) ~= "table" or m.tab == "stops" or not m.vanillaOn then return false end
	m.otherVlines = m.otherVlines or {}
	local t0 = read.clockNow and read.clockNow() or nil
	local asked, searchMs = 0, 0
	local others, counts = model.otherLines(m)
	-- candidates: the other bus and tram lines looked at; outside: those
	-- of them left out as elsewhere in the game (model.otherLines)
	local stat = { lines = 0, legs = 0, found = 0, none = 0, candidates = counts.candidates, outside = counts.outside }
	for _, o in ipairs(others) do
		if m.otherVlines[o.key] == nil and #o.groups >= 2 then
			local vl = model.searchLine(o.mode, o.groups, #o.groups, o.line)
			m.otherVlines[o.key] = vl
			asked = asked + 1
			for _, lg in ipairs(vl.legs or {}) do searchMs = searchMs + (tonumber(lg.ms) or 0) end
		end
		local vl = m.otherVlines[o.key]
		if vl then
			stat.lines = stat.lines + 1
			for _, lg in ipairs(vl.legs or {}) do
				stat.legs = stat.legs + 1
				if lg.source == "vanilla" then stat.found = stat.found + 1 else stat.none = stat.none + 1 end
			end
		end
	end
	if asked == 0 then return false end
	local t1 = read.clockNow and read.clockNow() or nil
	-- (no clock: the searches' own times, read.findPath's ms)
	stat.ms = math.floor(((t0 and t1) and (t1 - t0) * 1000 or searchMs) + 0.5)
	stat.at = t1
	stat.asked = asked
	m.otherWays = stat
	m.otherWaysRev = (m.otherWaysRev or 0) + 1
	pcall(trace.add, "otherways", { town = m.town, ms = stat.ms, asked = asked, lines = stat.lines, legs = stat.legs,
		found = stat.found, candidates = stat.candidates, outside = stat.outside }, { level = "info" })
	-- the time a town's other lines take is measured, not known: above
	-- 200 ms they should be asked a line a frame (spec 11.29 2)
	if stat.ms and stat.ms > 200 and read.log then
		read.log("otherways", string.format("other lines' ways took %d ms (%d lines, %d legs)", stat.ms, asked, stat.legs),
			"info")
	end
	return true
end

-- What the lines tab's map draws of the other lines: { { line, name, leg (i:
-- from its i-th stop to the next, the last back to the first), points, sides
-- (roads.stepsWay), edges, source } }, a leg on the streets only (the base
-- game's search found it: "vanilla"; a tram line's with TRAM alone, spec 3.3
-- 【補った点 14】). A leg with no way found, or not asked, is not drawn: no straight
-- line across the streets (a straight line that ignores the streets
-- is not wanted). A stop whose place was not read ends no leg. {} on the
-- stops tab.
function model.otherLineDraws(m)
	local out = {}
	if type(m) ~= "table" or m.tab == "stops" or type(m.otherVlines) ~= "table" then return out end
	for _, o in ipairs(model.otherLines(m)) do
		local vl = m.otherVlines[o.key]
		if vl then
			local at = {}
			for _, q in ipairs(type(o.info.points) == "table" and o.info.points or {}) do
				if q.group ~= nil and at[q.group] == nil and type(q.x) == "number" and type(q.y) == "number" then
					at[q.group] = { x = q.x, y = q.y }
				end
			end
			local n = #o.groups
			for i, lg in ipairs(vl.legs or {}) do
				local a, b = at[o.groups[i]], at[o.groups[i % n + 1]]
				if a and b and lg.source == "vanilla" then
					-- (a way on no street the window read is a straight line
					-- from stop to stop: not drawn either)
					local w = roads.stepsWay(m.streetById, lg.steps, a, b)
					if w and #w.points >= 2 and type(w.edges) == "table" and #w.edges > 0 then
						out[#out + 1] = { line = o.line, name = o.info.name, leg = i, points = w.points, sides = w.sides,
							edges = w.edges, source = lg.source }
					end
				end
			end
		end
	end
	return out
end

------------------------------------------------------------------------
-- one-way streets (spec 11.28)
------------------------------------------------------------------------

-- The one-way streets of the group's first line (oneway.blockers): the
-- streets of its legs as the window works them out (model.routeInfo's
-- legs[1]: the game line's own ways for a built group) and the streets its
-- game line's waypoints are on (model.refreshLive's read). Sorted ids.
-- A leg not asked of the base game yet (pending) gives none.
-- A BHP group (spec 5.5, 4.5 11.36): its legs are BHP's ways (the lane
-- graph's street edges; a leg the graph missed, the game's search), and
-- the game line's waypoints are left out: the build puts BHP's own on its
-- way in place of every one of them (4.5 1), so they are not where it runs.
-- (A built tram group without the mark runs by its game line: they count.)
-- So for a group back from BHP to Vanilla (plan.routeBackToVanilla): its
-- build takes them all off (4.5 8; the carry-over of stage 7).
function model.oneWay(m, g)
	if type(m) ~= "table" or type(g) ~= "table" then return {} end
	local ok, info = pcall(model.routeInfo, m, g)
	if not ok then
		read.log("model:onewayroute", "the group's ways for its one-way streets failed: " .. tostring(info), "warn",
			{ what = "routeInfo (none taken as one-way)", group = g.id, got = tostring(info) })
	end
	local legs = ok and info and info.legs and info.legs[1] or {}
	local wp = not model.ownWays(m, g) and not planMod.routeBackToVanilla(g) and m.live and m.live.wpStreets
		and m.live.wpStreets[g.id] or nil
	return oneway.blockers(legs, m.streetById, wp)
end

-- Whether "両回りループ" cannot be chosen for the group: its first line runs
-- on a one-way street (any one-way
-- street of the legs or the waypoints). A group that is a loop both ways
-- already keeps it, the button grey; the player turns it
-- into a loop one way by pressing that.
function model.kindBlocked(m, g)
	return #model.oneWay(m, g) > 0
end

-- The kind buttons the group cannot take now, { [value] = reason }, nil
-- when none (the card's segment draws them grey, BHP-61; setKind and the
-- e2e's kind refuse them):
-- - both loops while the group is short of stops for one (spec 11.38: the
--   loop buttons are disabled then;
--   plan.loopNeed). A group that is a loop already keeps it, grey; the
--   player turns it into an out-and-back by pressing that.
-- - the loop both ways on a one-way street (spec 11.28, kindBlocked).
-- Both on the loop both ways: the stops' reason first (adding stops is
-- the first thing to do), the one-way one under it, so the
-- sentence on the yellow streets its hover draws stays.
function model.kindRefused(m, g)
	if type(m) ~= "table" or type(g) ~= "table" then return nil end
	local out = nil
	if planMod.loopNeed(m.state, g) > 0 then
		local why = T(g.noHub and "BHP_TIP_KIND_NEED_STOPS_NOHUB" or "BHP_TIP_KIND_NEED_STOPS")
		out = { loop1 = why, loop = why }
	end
	if model.kindBlocked(m, g) then
		out = out or {}
		local oneway = T("BHP_TIP_KIND_ONEWAY")
		out.loop = out.loop and (out.loop .. "\n" .. oneway) or oneway
	end
	return out
end

-- The sentence key (values besides {group}, or besides the placeholder
-- named slot) of group g with its name in it. cut: as it stands on the
-- build button, where a name the player gave is cut to what the button
-- leaves it (section.fitIn), but never shorter than a number's name of two
-- digits takes. A number's name is never cut: the sentences are short
-- enough for it at every font.
function model.groupSentence(m, key, g, values, cut, slot)
	local v = {}
	for k, x in pairs(values or {}) do v[k] = x end
	slot = slot or "group"
	local function with(name)
		v[slot] = name
		return T(key, v)
	end
	local name = tostring(planMod.groupName(g) or g.id)
	if cut and g.customName ~= nil then
		name = section.fitIn(name, section.fonts(m.fontScale).body, section.BUILD_LABEL, with,
			T("BHP_GROUP_NAME", { n = 12 }))
	end
	return with(name)
end

-- What the build button tells of the loops it leaves out for want of
-- stops (spec 11.38 2, plan.shortLoops): label, the first one's
-- "{group}: 停留所があと {n} つ要ります" (BHP_BUILD_NEED_STOPS), for
-- when nothing else is to build; tip, every one's on a line of its own,
-- for the button's tooltip. The number's name is whole in both, one the
-- player gave is cut in label to what the button has
-- (model.groupSentence). nil, nil when none.
function model.needStops(m)
	if type(m) ~= "table" then return nil, nil end
	local short = planMod.shortLoops(m.state)
	if #short == 0 then return nil, nil end
	local function line(s, cut)
		return model.groupSentence(m, "BHP_BUILD_NEED_STOPS", s.group, { n = s.need }, cut)
	end
	local lines = {}
	for i, s in ipairs(short) do lines[i] = line(s) end
	return line(short[1], true), table.concat(lines, "\n")
end

-- The one-way streets the lines tab's map draws now, and its legend names
-- (during a test play: only while the mouse is on the
-- 両回りループ button): those of the group whose button it is on
-- (m.onewayHover, controls.kindHover; model.oneWay), the current group or
-- not (the button's tooltip says they are shown); none on the stops tab or with the mouse off every button. Sorted
-- ids.
function model.onewayDrawn(m)
	if type(m) ~= "table" or m.tab == "stops" or type(m.state) ~= "table" then return {} end
	if m.onewayHover == nil then return {} end
	local g = planMod.group(m.state, m.onewayHover)
	if not g then return {} end
	return model.oneWay(m, g)
end

-- Whether some group's first line runs on a one-way street (the legend
-- keeps the One-way entry's room then, whichever button the mouse is on,
-- so its lines do not change as it comes and goes)
function model.anyOneWay(m)
	if type(m) ~= "table" or type(m.state) ~= "table" or type(m.state.groups) ~= "table" then return false end
	for _, g in ipairs(m.state.groups) do
		if #model.oneWay(m, g) > 0 then return true end
	end
	return false
end

function model.orders(m, g)
	return model.routeInfo(m, g).orders
end

-- The stop ids of the group in the order its list shows (the out-and-back's
-- way out, the loop's first line).
function model.orderIds(m, g)
	local ids = {}
	for _, s in ipairs(model.orders(m, g)[1] or {}) do ids[#ids + 1] = s.id end
	return ids
end

function model.length(m, g)
	return model.routeInfo(m, g).lengths[1] or 0
end

-- The buses and the trams on sale that the planner can buy (read.buses,
-- track.tramChoices), read again when the year has changed since the last
-- read (1910 brings the electric trams). Asked only while no consist of the
-- kind runs in the game, to pick the quietest (spec 11.59): they walk the
-- whole model list, so main thread only and once a year, a list that could
-- not be read too (m.busesErr, m.tramsErr: why; the warn is game_read's).
function model.refreshBuses(m)
	if m.buses and m.busYear == m.year then return end
	m.buses, m.busesErr = read.buses()
	m.busYear = m.year
end
function model.refreshTrams(m)
	if m.trams and m.tramYear == m.year then return end
	m.trams, m.tramsErr = read.trams()
	m.tramYear = m.year
end

-- For a kind none of which runs in the game (spec 11.59): the row of the
-- quietest model on sale, and the models it was picked from, the quietest
-- first; nil with none on sale, or when the models could not be read (a part
-- of them may lack the quietest).
local function saleRow(m, kind, info)
	local models, err
	if kind == "tram" then
		model.refreshTrams(m)
		models, err = m.trams, m.tramsErr
	else
		model.refreshBuses(m)
		models, err = m.buses, m.busesErr
	end
	if err then return nil end
	local quiet = consistMod.quietest(models)
	local row = consistMod.saleRow(quiet[1], info, T)
	if not row then return nil end
	return row, quiet
end

-- The rows of the consists the player added to the kind's list (spec
-- 11.85), the newest first.
local function addedRows(m, kind, info)
	local out = {}
	for _, e in ipairs(type(m.added) == "table" and m.added.list or {}) do
		local row = e.kind == kind and not e.missing and consistMod.addedRow(e, info, T) or nil
		if row then out[#out + 1] = row end
	end
	return out
end

-- The trams of the consist window that can be bought now: the saved ones, the
-- newest first, and the one chosen for now only (consist.pickRow).
local function savedRows(m, info)
	local out = {}
	for _, e in ipairs(type(m.saved) == "table" and m.saved.list or {}) do
		out[#out + 1] = consistMod.pickRow(e, "saved:" .. e.id, info, T)
	end
	return out, consistMod.pickRow(m.consistOnce, "once", info, T)
end

-- The consists the planner buys (spec 3.5 6, 3.7, 11.11; consist.lua):
-- the bus and the tram consists running on the player's lines, read from
-- the game at the open, after a purchase or a replacement (force), and
-- every CONSIST_EVERY seconds while the window is open (the whole game's
-- vehicles: less often than the town's every 2 s). The choice is kept while
-- its consist is listed, else chosen again (consist.choose: the town's
-- groups by their number). After those running come the ones the player
-- added (spec 11.85). A kind with no consist running has the quietest
-- model on sale as its last row (saleRow, spec 11.59), unless a
-- vehicle could not be read: it may be the one running. The trams' list has
-- the consist window's (savedRows) in place of those added. The choice is not
-- saved, not in the history. Main thread only.
--   m.consists = { bus = { list, chosen, why, group, candidates, none },
--     tram = ..., readErr }   (candidates: the models on sale, when none runs;
--     none: no consist of the kind is known to run, model.noneRuns)
-- Returns whether the lists or the choices changed.
model.CONSIST_EVERY = 10
local refreshConsistsNow
function model.refreshConsists(m, force)
	-- a failure here must not keep the window from opening or drawing:
	-- the lists stay as they were, the error in readErr (state.consists)
	local ok, changed = pcall(refreshConsistsNow, m, force)
	if ok then return changed end
	read.log("consists:" .. tostring(changed), "consists not worked out: " .. tostring(changed))
	local c = type(m.consists) == "table" and m.consists or {}
	for _, kind in ipairs({ "bus", "tram" }) do
		if type(c[kind]) ~= "table" then c[kind] = { list = {}, why = "empty" } end
	end
	c.readErr = { n = 1, first = tostring(changed) }
	m.consists = c
	return false
end
refreshConsistsNow = function(m, force)
	local now = model.now()
	if not force and m.consistsAt and now and now - m.consistsAt < model.CONSIST_EVERY then return false end
	m.consistsAt = now
	local okR, vs, errs = pcall(read.consistVehicles)
	if not okR or type(vs) ~= "table" then
		errs = { n = 1, first = tostring(vs) }
		vs = {}
	end
	local function info(id) return read.modelInfo(id) end
	local lists = consistMod.collect(vs, info, T)
	local byLine = {}
	for _, v in ipairs(vs) do
		byLine[v.line] = byLine[v.line] or {}
		table.insert(byLine[v.line], v)
	end
	-- the town's groups by their number (the lower number first)
	local groups = {}
	for _, g in ipairs(m.state and m.state.groups or {}) do groups[#groups + 1] = g end
	table.sort(groups, function(a, b) return (tonumber(a.id) or 0) < (tonumber(b.id) or 0) end)
	local old = m.consists or {}
	local out = { readErr = (type(errs) == "table" and (errs.n or 0) > 0) and { n = errs.n, first = errs.first } or nil }
	local unread = out.readErr or consistMod.unread(vs, info)
	local sig = {}
	for _, kind in ipairs({ "bus", "tram" }) do
		local none = #lists[kind] == 0
		local sale, candidates = nil, nil
		if none then
			if unread then out.readErr = unread else sale, candidates = saleRow(m, kind, info) end
		end
		if kind == "tram" then
			local saved, once = savedRows(m, info)
			local list = lists.tram
			for _, row in ipairs(saved) do list[#list + 1] = row end
			list[#list + 1] = sale
			list[#list + 1] = once
		else
			lists[kind] = consistMod.merge(lists[kind], addedRows(m, kind, info), sale)
		end
		local gs = {}
		for _, g in ipairs(groups) do
			local gv = {}
			for _, line in ipairs(g.built and g.lines or {}) do
				for _, v in ipairs(byLine[line] or {}) do
					if v.kind == kind then gv[#gv + 1] = v end
				end
			end
			gs[#gs + 1] = { id = g.id, vehicles = gv }
		end
		local prev = old[kind]
		local c = consistMod.choose(lists[kind], gs,
			prev and prev.chosen and { key = prev.chosen, why = prev.why, group = prev.group } or nil)
		for _, row in ipairs(lists[kind]) do
			-- what the replace dialog says it costs (read here, on the main
			-- thread: the recipes cannot ask the game)
			row.price = consistMod.price(row.models, info)
			sig[#sig + 1] = row.key .. "x" .. row.count
			-- (the window shows it all; the sides and sets are what is bought)
			if kind == "tram" then
				sig[#sig + 1] = tostring(consistMod.mark(row)) .. "|" .. row.label .. "|" .. tostring(row.price)
			end
		end
		if c.why == "quietest" and candidates and not (prev and prev.why == "quietest" and prev.chosen == c.key) then
			pcall(trace.add, "consists.quietest", { kind = kind, year = m.year, n = #candidates, id = candidates[1].id,
				noise = candidates[1].noise })
		end
		out[kind] = { list = lists[kind], chosen = c.key, why = c.why, group = c.group, candidates = candidates,
			none = none }
		sig[#sig + 1] = kind .. "=" .. tostring(c.key)
	end
	m.consists = out
	local key = table.concat(sig, ";")
	if key == m.consistsKey then return false end
	m.consistsKey = key
	m.consistsRev = (m.consistsRev or 0) + 1
	return true
end

-- The consist row chosen for kind ("bus" or "tram"), nil when its list is
-- empty (or not read).
function model.chosen(m, kind)
	local c = m.consists and m.consists[kind]
	if not c then return nil end
	return consistMod.find(c.list, c.chosen)
end

-- The player's choice in the lines tab's foot: key of the kind's list.
-- Buys nothing; no Undo, no "changed" (spec 3.5 6). false when the key is
-- not listed, and while something is bought or a far depot is asked about:
-- what is bought stays the consist of the press, so the list would show
-- another than comes (spec 11.91).
function model.chooseConsist(m, kind, key)
	if model.editBlocked(m) then return false end
	local c = m.consists and m.consists[kind]
	if not c or not consistMod.find(c.list, key) then return false end
	-- (the quietest on sale chosen already: nothing to choose)
	if c.chosen == key and (c.why == "user" or c.why == "quietest") then return false end
	c.chosen, c.why, c.group = key, "user", nil
	if kind == "tram" and key ~= "once" and m.consistOnce then
		-- (nothing shows one for now only any more)
		m.consistOnce = nil
		for i, row in ipairs(c.list) do
			if row.pick == "once" then table.remove(c.list, i); break end
		end
	end
	m.consistsRev = (m.consistsRev or 0) + 1
	return true
end

-- A tram consist (consist_picker/calc.lua's content) chosen without saving
-- it: until another is chosen or the planner closes. false as
-- model.chooseConsist, and when it cannot be bought (consist.pickRow).
function model.chooseOnce(m, content)
	if model.editBlocked(m) then return false end
	if not consistMod.pickRow(content, "once", read.modelInfo, T) then return false end
	m.consistOnce = content
	model.refreshConsists(m, true)
	local c = m.consists.tram
	if not consistMod.find(c.list, "once") then return false end
	c.chosen, c.why, c.group = "once", "user", nil
	m.consistsRev = (m.consistsRev or 0) + 1
	return true
end

-- Whether the saved consist of id is the tram chosen and may not change now:
-- something is bought, or a question about it is up (model.editBlocked).
function model.savedHeld(m, id)
	local c = m.consists and m.consists.tram
	return id ~= nil and c ~= nil and c.chosen == "saved:" .. id and model.editBlocked(m)
end

-- Saves a tram consist under a name: a new one, or over the one of id.
-- Chooses nothing; one chosen already is bought as it is saved now. Returns
-- its id, or nil and why: "busy" (model.savedHeld), or the store's.
function model.saveTram(m, name, content, id)
	if model.savedHeld(m, id) then return nil, "busy" end
	local got, why = pickstore.save(name, content, id)
	m.saved = pickstore.load()
	model.refreshConsists(m, true)
	return got, why
end

-- Removes a saved tram consist; one chosen is chosen anew as at an open.
-- Returns whether it went, and why not.
function model.removeTram(m, id)
	if model.savedHeld(m, id) then return false, "busy" end
	local ok, why = pickstore.remove(id)
	m.saved = pickstore.load()
	model.refreshConsists(m, true)
	return ok, why
end

-- The saved consists read again (another mod may have written them) and the
-- lists with them: the consist window opens.
function model.rereadSaved(m)
	m.saved = pickstore.load()
	model.refreshConsists(m, true)
end

model.consistMark = consistMod.mark

-- Whether no passenger consist of the kind is known to run in the game: what
-- is on a line of the kind is then a monorail or a truck, and nothing is
-- bought beside it, whichever row is chosen (the quietest on sale or an added
-- one, spec 11.59, 11.85).
function model.noneRuns(m, kind)
	local c = m.consists and m.consists[kind]
	return c ~= nil and c.none == true
end

-- A consist came from base's store (consistadd.lua, spec 11.85): store, the
-- added consists as kept now; kind, key, the one to choose. It is not chosen
-- while a build or a purchase runs, or waits for an answer: what it buys
-- stays what it was started with.
function model.consistsAdded(m, store, kind, key)
	m.added = store
	model.refreshConsists(m, true)
	local c = m.consists[kind]
	if model.isBusy(m) or model.asking(m) or not consistMod.find(c.list, key) then return end
	c.chosen, c.why, c.group = key, "added", nil
	m.consistsRev = (m.consistsRev or 0) + 1
end

-- Reads which depots a consist could be added at (m.addDepots, by kind;
-- read.nearestDepots): the hub's nearest, else the town's. nil when not read.
-- It walks the depots of the whole map: without force every CONSIST_EVERY
-- seconds as the lists, and the press reads anew. Main thread.
function model.refreshAddDepots(m, force)
	local now = model.now()
	if not force and m.addDepotsAt and now and now - m.addDepotsAt < model.CONSIST_EVERY then return m.addDepots end
	m.addDepotsAt = now
	local ok, d = pcall(function()
		local x, y = model.addPlace(m)
		return read.nearestDepots(x, y)
	end)
	if not ok then
		read.log("adddepots", "depots to add a consist at not looked for: " .. tostring(d), "warn",
			{ what = "model.refreshAddDepots", got = tostring(d) })
	end
	m.addDepots = ok and d or nil
	return m.addDepots
end

-- the place a depot is looked for near: the hub, with none the town's middle
function model.addPlace(m)
	local hub = model.hub(m)
	if hub and hub.x and hub.y then return hub.x, hub.y end
	return m.snap.x or 0, m.snap.y or 0
end

-- Whether the "+" of the kind's list can be pressed, and why not: "kind" (the
-- buses' alone has one: the trams have the consist window), "busy",
-- "farDepot", "switch" (the question about it waits), "nodepot", "unread"
-- (the depots not read yet).
function model.canAddConsist(m, kind)
	if kind ~= "bus" then return false, "kind" end
	if model.isBusy(m) then return false, "busy" end
	if m.farAsk then return false, "farDepot" end
	if m.switchAsk then return false, "switch" end
	if type(m.addDepots) ~= "table" then return false, "unread" end
	if not m.addDepots[kind] then return false, "nodepot" end
	return true
end

-- Whether the tram consist chosen needs the catenary (spec 5.6, 11.12): a
-- model of it runs on ELECTRIC_TRAM alone. With no tram running in the
-- game the one chosen is the quietest on sale (spec 11.59), and its
-- catenary is put up as any other's. false with the list empty (none on
-- sale, or not read): nothing is bought then, so nothing needs the
-- catenary put up for it.
function model.consistWire(m)
	local row = model.chosen(m, "tram")
	return row ~= nil and row.needsWire == true
end

-- The streets of line k of a group with tram track but no catenary on the
-- legs the TRAM search found, or of BHP's own way for a group not built
-- or changed (model.lineTramLegs; model.builtTram's noWire for that line,
-- whatever consist is chosen): "1 編成増やす" and "入れ替え" buy none that
-- needs the catenary while any is left (spec 3.7). Not a construction's
-- own street (con: the hub station's): the planner cannot lay it again
-- (track.reserve, BHP-12), so it is no street to put the catenary on
-- (spec 5.6: the hub's is the station's rebuild).
function model.noWireOf(m, g, k)
	local out, seen = {}, {}
	for _, lg in ipairs(model.lineTramLegs(m, g, k)) do
		if wireLeg(lg) then
			for _, id in ipairs(lg.w.edges) do
				local e = m.streetById and m.streetById[id]
				if e and not seen[e] and e.con ~= true and track.satisfies(e.track or "none", "plain")
					and not track.satisfies(e.track or "none", "electric") then
					seen[e] = true
					out[#out + 1] = e
				end
			end
		end
	end
	return out
end

-- The streets line k of tram group g gets the catenary on before + or
-- 入れ替え buys (spec 3.7, 5.6, 11.12; lineRows[].wire counts them): its
-- route's streets with track but no catenary (model.noWireOf) and the
-- group's ways to the depot and to turn back with track but no catenary
-- (model.track's extraPlain; extra for a group not built: what the build
-- lays). Streets once each; {} when the consist chosen runs without it.
function model.wireStreets(m, g, k)
	local out, seen = {}, {}
	if planMod.mode(g) ~= "tram" or not model.consistWire(m) then return out end
	local function add(e)
		if not seen[e] then
			seen[e] = true
			out[#out + 1] = e
		end
	end
	for _, e in ipairs(model.noWireOf(m, g, k)) do add(e) end
	local tg = model.track(m).groups[g.id]
	for _, e in ipairs(tg and tg.extraPlain or {}) do add(e) end
	for _, e in ipairs(tg and tg.extra or {}) do
		if track.satisfies(e.track or "none", "plain") and not track.satisfies(e.track or "none", "electric") then add(e) end
	end
	return out
end

-- Whether the build buys no trams for group g although it would (spec 3.7,
-- 4.5): the consist chosen needs the catenary and the group's streets lack
-- it: laid without it (before 1910), or a street of it failed. Asked once
-- its track is laid.
function model.wireBlock(m, g)
	local row = model.chosen(m, "tram")
	if not row or not row.needsWire then return false end
	if model.trackWanted(m) ~= "electric" then return true end
	-- the hub's station has tram track without the catenary and keeps it
	-- (cannot be rebuilt, or its rebuild failed, spec 5.6, 11.12): the
	-- trams that stop there cannot run on it
	if model.hubNoWire(m) and not g.noHub and not g.start then return true end
	-- a street of its own route the catenary could not be put on (not the
	-- way to the depot or to turn back: the trams run the route)
	local own = {}
	local tg = model.track(m).groups[g.id]
	for _, e in ipairs(tg and tg.streets or {}) do own[track.pairKey(e.node0, e.node1)] = true end
	for _, f in ipairs(model.trackFailed(m, g.id)) do
		if own[track.pairKey(f.street.node0, f.street.node1)] then return true end
	end
	return false
end

-- The empty list's sentence of a kind.
local function emptyText(kind)
	return T(kind == "tram" and "BHP_NO_TRAM_CONSIST" or "BHP_NO_BUS_CONSIST")
end

-- The text of a consist row for the tooltips (spec 3.5 6), or the empty
-- list's sentence.
function model.consistText(m, kind)
	local row = model.chosen(m, kind)
	if row then return row.label end
	return emptyText(kind)
end

-- The kind of consist the current group buys: its plan's, as its row's bus /
-- tram buttons show it, whatever runs on its lines; nil with no group chosen
-- (spec 11.93). The one place that tells it, for the window and the e2e.
function model.currentKind(m)
	local g = planMod.group(m.state, m.state.current)
	return g and planMod.mode(g) or nil
end

-- A tooltip that names the consist chosen, with its cars on a line of their
-- own when its name is the player's.
local function withCars(m, kind, tip)
	local row = model.chosen(m, kind)
	return row and row.cars and tip .. "\n" .. row.cars or tip
end

-- A consist list's tooltip: the consist chosen, and on the current group's
-- list that this is the one it buys. An empty list's sentence stays alone.
function model.consistTip(m, kind)
	local tip = withCars(m, kind, model.consistText(m, kind))
	if model.currentKind(m) == kind and model.chosen(m, kind) then tip = tip .. "\n" .. T("BHP_CONSIST_CURRENT_TIP") end
	return tip
end

-- The vehicles button's tooltip of a group with no lines (spec 3.6): the
-- consist chosen and "× {n}" ("× {n} × 2 方向" both ways), or the empty
-- list's sentence.
function model.vehicleTip(m, g)
	local kind = planMod.mode(g)
	local row = model.chosen(m, kind)
	if not row then return model.consistText(m, kind) end
	local key = (kind == "tram" and "BHP_VEH_TRAM" or "BHP_VEH") .. (g.kind == "loop" and "_LOOP" or "")
	return withCars(m, kind, T(key, { consist = row.label, n = g.veh }))
end

-- The "to buy" row's tooltip of a kind ("bus", "tram"): "{consist} × {n}"
-- (spec 3.5 4). nil when the kind buys none.
function model.buyTip(m, kind, n)
	n = n or model.toBuy(m)[kind]
	if not n or n <= 0 then return nil end
	local row = model.chosen(m, kind)
	if not row then return nil end
	return withCars(m, kind, T(kind == "tram" and "BHP_TIP_BUY_MODEL_TRAM" or "BHP_TIP_BUY_MODEL_BUS", { consist = row.label, n = n }))
end

-- The stops placement option i counts (coverage.options): the stops it
-- builds on (optionBase: the town's, and the plan's placed since, not the
-- excluded ones) and its new ones, together. For the e2e's coverstat; nil for no such option.
-- base: optionBase(m) when the caller has it already (it weighs every
-- stop, so it is made once for all three options).
function model.optionStops(m, i, base)
	local o = m.options and m.options[i]
	if not o then return nil end
	local out = {}
	for _, s in ipairs(base or optionBase(m)) do out[#out + 1] = s end
	for _, c in ipairs(o.stops or {}) do out[#out + 1] = c end
	return out
end

function model.optionBase(m)
	return optionBase(m)
end

function model.coverageShare(m)
	local act = {}
	for _, s in ipairs(m.state.stops) do
		if not s.excluded then act[#act + 1] = s end
	end
	return coverage.share(m.buildings, act)
end

-- What the tabs' row shows (spec 11.14, 11.16): the percent of the town's
-- buildings the stops not excluded reach, by count, and the people they
-- reach of the town's (the homes' residents, their capacity when not
-- read: by), { pct, hit, n, people, total, by } (coverage.summary).
-- Worked out on each draw (pure Lua, no game read), so it follows the plan
-- before "Build lines", as the coverage did.
function model.coverage(m)
	local act = {}
	for _, s in ipairs(m.state.stops) do
		if not s.excluded then act[#act + 1] = s end
	end
	local c = coverage.summary(m.buildings, act)
	c.by = m.peopleBy or "capacity"
	return c
end

------------------------------------------------------------------------
-- actions (each saves the plan when it changed)
------------------------------------------------------------------------

-- The tabs of the right side: the stops (the placement options, the
-- excluded stops, placing) and the lines (the hub, the groups, building).
model.TABS = { stops = true, lines = true }

-- Another tab (not a change of the plan: no Undo step). Returns whether it
-- changed.
function model.setTab(m, tab)
	if not model.TABS[tab] or m.tab == tab then return false end
	-- (the bar with the name's field goes with the lines tab)
	model.settleName(m)
	m.tab = tab
	m.menu = nil
	model.handEnd(m, "tab")
	model.clearNote(m)
	-- (the waypoint rows' and marks' with it: model.waypointMarks' hot)
	m.wpMenu, m.wpHover = nil, nil
	-- the lines tab's 両回りループ is gone with its tab: its Exited may not
	-- come (model.onewayDrawn)
	m.onewayHover, m.onewayLeaving = nil, nil
	-- (nor the notice of a better way's, model.updateDrawn)
	m.updateHover, m.updateLeaving = nil, nil
	return true
end

-- The sentence of what was done last (tab: the tab it was done in, by
-- default the open one; the build's in the lines tab, placing's in the
-- stops tab), by kind (no sentence row under the tabs
-- any more; spec 6.3):
--   "edit" (the default): an edit's answer (Undo's history); not shown.
--   "progress": a press still running; shown as the label of the button
--     pressed (m.progress.button: "place" for the stops tab, "build" for
--     the lines tab, also when + or 入れ替え was pressed: those are icons
--     with no label), which is greyed while it runs.
--   "done": a press that ended as asked; not shown (the build's cost goes
--     on its button, model.builtLabel).
--   "fail", "partial": a press that did nothing, or only part of it;
--     shown in base's dialog with "閉じる" only: m.dialog { kind, text, tab, seq }, a new seq each time, which
--     the window opens once (ui.lua showDialog).
-- m.message (the e2e's state.message) keeps the sentence of every kind.
model.SAY_KINDS = { edit = true, progress = true, done = true, fail = true, partial = true }
function model.say(m, text, tab, kind)
	kind = model.SAY_KINDS[kind] and kind or "edit"
	m.message = text
	m.messageTab = tab or m.tab
	m.messageKind = kind
	if kind == "progress" then
		m.progress = { text = text, button = (m.messageTab == "stops") and "place" or "build" }
	else
		m.progress = nil
	end
	if kind == "fail" or kind == "partial" then
		m.dialogSeq = (m.dialogSeq or 0) + 1
		m.dialog = { kind = kind, text = text, tab = m.messageTab, seq = m.dialogSeq }
	end
end

-- A failure told from outside the presses (a vehicle that came from base's
-- store): as model.say's "fail", but while something runs only the dialog,
-- for the running press keeps its sentence and its button's label.
function model.tellAside(m, text)
	if not model.isBusy(m) then return model.say(m, text, "lines", "fail") end
	m.dialogSeq = (m.dialogSeq or 0) + 1
	m.dialog = { kind = "fail", text = text, tab = "lines", seq = m.dialogSeq }
end

-- The label of the "路線を作る" button once a build ended, until the next
-- change: "作成済み（$n）" with what the build
-- cost, "作成済み" when the money could not be read. nil when there is
-- none (no build since the last change).
function model.builtLabel(m)
	local b = m.built
	if type(b) ~= "table" then return nil end
	-- (nothing spent, or the money read the same: no "$0")
	if type(b.cost) == "number" and b.cost > 0 then return T("BHP_BUILT_COST", { cost = present.money(b.cost) }) end
	return T("BHP_BUILT_DONE")
end

-- The legs' key of every tram group on 標準 (spec 11.52 1: the groups
-- whose legs an edit or a placing changes are marked): each line's stops
-- in the order it runs them (route.lineStops of routeInfo's orders: the
-- placed stops; the hub only when the line stops there) with where they
-- are. A group that does not stop at the hub keeps its key when the hub
-- moves. { [gid] = key }.
local function standardLegKeys(m)
	local keys = {}
	for _, g in ipairs(type(m.state) == "table" and type(m.state.groups) == "table" and m.state.groups or {}) do
		if type(g) == "table" and planMod.mode(g) == "tram" and planMod.tramMode(g) == weights.VANILLA then
			local okK, key = pcall(function()
				local hub = model.groupHub(m, g)
				local lines = {}
				for k, order in ipairs(model.routeInfo(m, g).orders or {}) do
					local list = {}
					for i, st in ipairs(route.lineStops(g.kind, hub, order, g.noHub)) do
						list[i] = string.format("%s@%.1f,%.1f", st == hub and "hub" or tostring(st.id),
							tonumber(st.x) or 0, tonumber(st.y) or 0)
					end
					lines[k] = table.concat(list, ";")
				end
				return table.concat(lines, "|")
			end)
			if okK then keys[g.id] = key end
		end
	end
	return keys
end

model.standardLegKeys = standardLegKeys
planMod.staysP2p = settings.staysP2p

-- Marks the tram groups on 標準 whose legs' key (standardLegKeys) is not
-- the one of before (spec 11.52 1): g.autoCustom, and op for the record. A
-- loop whose way round is still to be searched (model.wayOf) may not run
-- the legs it shows: judged once it is known (g.wayWait, by model.
-- settleMarks), against its legs before the first such edit. In the state,
-- as the mark: an Undo or a Redo brings back what was still to judge there.
local function markAutoCustom(m, before, op)
	local after = standardLegKeys(m)
	for _, g in ipairs(m.state.groups) do
		local w = g.wayWait
		g.wayWait = nil
		local was, now = w and w.was or before[g.id], after[g.id]
		if was ~= nil and now ~= nil then
			local info = model.routeInfo(m, g)
			if info.wayPending and not (info.wayHeld and model.isBusy(m)) then
				g.wayWait = { was = was, op = op or w and w.op }
			elseif was ~= now then
				g.autoCustom, g.autoCustomBy = true, op or w and w.op or "edit"
			end
		end
	end
end
model.markAutoCustom = markAutoCustom

-- The groups left to judge by markAutoCustom, now that the ways round are
-- searched (model.prepareWays; model.applyAutoCustom comes after it).
function model.settleMarks(m)
	for _, g in ipairs(m.state.groups) do
		if g.wayWait then return markAutoCustom(m, {}, nil) end
	end
end

local placeFor

-- op: the edit's name for the record (spec 11.52: route.set's op when the
-- edit's group is switched to カスタム by itself); nil "edit".
function model.act(m, label, fn, op)
	model.settleName(m)
	if model.editBlocked(m) then return false end
	-- the tram groups on 標準 before the edit (spec 11.52 1): one whose legs
	-- it changes gets the mark, judged by model.applyAutoCustom
	local legKeys = standardLegKeys(m)
	-- the first group a change leaves when it empties the plan
	-- (plan.pruneEmpty's #1) is a tram when the town has a tram depot (spec
	-- 11.22). Given to the plan for the change only: set after commit kept
	-- the state before and taken away before it is saved, so neither the
	-- save nor the Undo history has it
	local first = model.firstMode(m)
	-- whether that group's kind follows its stops (spec 11.64: a town with
	-- no lines), given and taken away as firstMode
	local firstAuto = not model.hasLines(m)
	-- the last route chosen, for a group the change makes (plan.newRoute):
	-- given and taken away as firstMode, kept by the window (m.routeLast)
	-- where a stop that comes into a line goes, whatever change brings it
	-- (plan.tidyOrders), and what was worked out for it
	local puts = {}
	-- the kinds the change set by itself (plan.autoKind), for the trace
	local kinds = {}
	local changed = planMod.commit(m.history, m.state, label, function(st)
		st.firstMode, st.routeLast, st.firstAuto, st.kindLog = first, m.routeLast, firstAuto, kinds
		st.placeOf = function(g, others, s) return placeFor(m, puts, g, others, s) end
		local ok, r = pcall(fn, st)
		st.firstMode, st.routeLast, st.placeOf, st.firstAuto, st.kindLog = nil, nil, nil, nil, nil
		if not ok then error(r, 0) end
		return r
	end)
	if changed then
		inner.traceAutoKinds(kinds, op or "edit")
		-- a place still to be set is the last edit's only
		model.closeInserts(m, "edited")
		model.noteInserts(m, puts)
		m.built = nil
		-- the notice of a switch to カスタム is until the next edit (spec
		-- 11.52 5)
		m.autoNote = nil
		-- the groups on 標準 whose legs the edit changed get the mark (spec
		-- 11.52 1): in the state, so the Undo copy after it has it and the
		-- one before has not (an Undo brings back 標準 with no mark)
		markAutoCustom(m, legKeys, op)
		-- the notices of hand stops and of marks taken off are until the
		-- next edit too
		m.handLost, m.marksOff = nil, nil
		model.clearNote(m)
		-- a mark's menu is for the marks as they were
		m.wpMenu = nil
		-- a stop to place still without a street is tried again at the
		-- next live read (model.replanLost)
		m.replanTried = nil
		model.say(m, label)
		model.refreshOptions(m)
		model.save(m)
	end
	return changed
end

local function stopLabel(m, id)
	local s = planMod.stop(m.state, id)
	return s and s.name or tostring(id)
end
-- A group's name as a line of a right-click menu has it: cut to MENU_NAME
-- UI px (the menu is as wide as its widest line). MENU_NAME_TWO: each of
-- two names side by side in a menu's head (controls.menuHead).
model.MENU_NAME, model.MENU_NAME_TWO = 240, 110
function model.menuName(m, g)
	return section.fit(planMod.groupName(g) or "?", section.fonts(m.fontScale).body, model.MENU_NAME)
end

local function groupLabel(m, gid)
	-- (the text typed in the bar's field decides first: the sentence made
	-- with this is of the group as the player named it)
	model.settleName(m)
	return planMod.groupName(planMod.group(m.state, gid)) or tostring(gid)
end

-- Where stop s goes into group g's line, the game's order of others kept
-- (route.insertEval; BHP-115): the place that adds least by what the
-- automatic order weighs (model.orderDist): BHP's costs (t, made by
-- model.fillOrderCosts) or the streets' metres (t nil, or with no costs).
-- watch: a stopwatch started before. Returns the place and the record:
-- paths' insertEval and the debug entry "route.insert" { group, kind,
-- stop, orderBy ("bhp" or nil), costWhy (a BHP group's costs not made:
-- why), route.insertRecord's, order (the ids before), ms }.
local function insertPlace(m, g, others, s, t, watch)
	local hub = model.groupHub(m, g)
	local stops, ids = { s }, {}
	for i, x in ipairs(others) do stops[#stops + 1], ids[i] = x, tostring(x.id) end
	local ot = type(t) == "table" and type(t.cost) == "table" and t or nil
	local at, ev = route.insertEval(g.kind, hub, others, s, model.orderDist(m, g, hub, stops, ot).both, g.noHub)
	local rec = route.insertRecord(ev)
	rec.group, rec.kind, rec.stop, rec.order = g.id, g.kind, s.id, table.concat(ids, ",")
	rec.orderBy, rec.costWhy = ot and "bhp" or nil, type(t) == "table" and t.why or nil
	local ms = watch()
	rec.ms = type(ms) == "number" and math.floor(ms * 10 + 0.5) / 10 or nil
	return at, rec
end

local function noteInsert(m, rec, pending)
	m.insertEval = m.insertEval or {}
	m.insertEval[rec.group] = rec
	-- a place still to be set by BHP's costs is not the last word: one
	-- entry a join (as the automatic order's, BHP-113)
	rec.pending = pending or nil
	if pending then return end
	local data = {}
	for k, v in pairs(rec) do data[k] = v end
	pcall(trace.add, "route.insert", data, { level = "debug" })
end

-- Puts down the places still to be set by BHP's costs that will not be
-- (why: "edited", "undone", "error"): the one by the metres is the last
-- word, so it gets the join's one entry and no pending mark stays.
local function closeInserts(m, why)
	local list = m.insertPending
	m.insertPending = nil
	for _, p in ipairs(type(list) == "table" and list or {}) do
		local rec = p.rec
		if type(rec) == "table" and rec.pending then
			rec.costWhy = why
			noteInsert(m, rec, false)
		end
	end
end
model.closeInserts = closeInserts

-- plan.tidyOrders' placeOf, for every edit (model.act): a stop that comes
-- into a built group's line goes where it adds least (insertPlace). A
-- group of BHP's own ways has no costs for the stop yet and they are worked
-- out on the main thread only: its place by the streets' metres is for
-- now, and model.settleInsert sets it by the costs in the join that draws
-- the edit, so the player sees the one place. Never set again after that:
-- a stop that moved later by itself would be a change nobody asked for.
-- puts: gets { group, stop, rec, wait (for the costs) } for each.
placeFor = function(m, puts, g, others, s)
	local watch = read.stopwatch and read.stopwatch() or function() return nil end
	local ok, at, r = pcall(insertPlace, m, g, others, s, nil, watch)
	if not ok then
		read.log("model:insert", "the place of a stop put into a line not worked out: " .. tostring(at), "warn",
			{ what = "insertPlace (the stop at the end)", group = g.id, stop = s.id, got = tostring(at) })
		return nil
	end
	puts[#puts + 1] = { group = g.id, stop = s.id, rec = r,
		-- (no other stop: one place, whatever the costs)
		wait = m.vanillaOn and #others > 0 and s.phys and model.ownWays(m, g) or nil }
	return at
end

-- The edit is made: its places recorded, those for the costs kept for
-- model.settleInsert.
function model.noteInserts(m, puts)
	local wait = {}
	for _, p in ipairs(puts) do
		if p.wait then wait[#wait + 1] = p end
		noteInsert(m, p.rec, p.wait)
	end
	if #wait > 0 then m.insertPending = wait end
end

-- A tram-only stop is not put into a bus group (spec 11.75): the plan stays
-- as it is and base's dialog says why and what to do about it. While a build
-- runs nothing is said, as for every edit. op: the refused edit's name for the
-- record. Returns whether it was refused.
local function tramOnlyRefused(m, id, op)
	if model.editBlocked(m) or not planMod.joinRefused(m.state, id) then return false end
	local gid = m.state.current
	pcall(trace.add, "plan." .. op, { stop = id, group = gid, refused = "tramonly" }, { level = "info" })
	model.say(m, T("BHP_JOIN_TRAMONLY_SWITCH",
		{ stop = stopLabel(m, id), group = groupLabel(m, gid) }), "lines", "fail")
	return true
end

-- The menu's "put into the current group" (plan.join): an Undo step.
function model.join(m, id)
	m.menu = nil
	if planMod.canJoin(m.state, id) and tramOnlyRefused(m, id, "join") then return false end
	return model.act(m, T("BHP_DID_JOIN", { stop = stopLabel(m, id), group = groupLabel(m, m.state.current) }),
		function(st) return planMod.join(st, id) end, "join")
end

-- The menu's "also add to the current group" (plan.share, spec 11.80): an
-- Undo step.
function model.share(m, id)
	m.menu = nil
	if planMod.canShare(m.state, id) and tramOnlyRefused(m, id, "share") then return false end
	return model.act(m, T("BHP_DID_SHARE", { stop = stopLabel(m, id), group = groupLabel(m, m.state.current) }),
		function(st) return planMod.share(st, id) end, "share")
end

-- The places of the stops just put into lines of BHP's own ways, by BHP's
-- costs (placeFor above), once: model.prepareWays calls it before the
-- ways are worked out. No Undo step: the edit's takes the stop out
-- whichever place it got. With no costs (no lane graph, an error) the
-- place by the metres stays. Returns whether an order changed. Main thread.
function model.settleInsert(m, ctxOf)
	local list = m.insertPending
	if type(list) ~= "table" then return false end
	local moved, left = false, {}
	for _, p in ipairs(list) do
		local ok, did = pcall(function()
			local g, s = planMod.group(m.state, p.group), planMod.stop(m.state, p.stop)
			if not g or not s or type(g.order) ~= "table" or not planMod.inGroup(s, g.id) then return nil end
			local watch = read.stopwatch and read.stopwatch() or function() return nil end
			local others = planMod.orderOthers(m.state, g, s.id)
			local t = nil
			if model.ownWays(m, g) then
				t = model.fillOrderCosts({}, g, model.groupHub(m, g), planMod.placedGroupStops(m.state, g.id), ctxOf)
			end
			local at, rec = insertPlace(m, g, others, s, t, watch)
			local put = planMod.putAt(g, s.id, others, at)
			noteInsert(m, rec, false)
			return put
		end)
		if not ok then
			read.log("model:insert", "the place of a stop put into a line not worked out by BHP's costs: " .. tostring(did),
				"warn", { what = "settleInsert (its place by the streets' metres)", group = p.group, stop = p.stop,
				got = tostring(did) })
		end
		if not ok or did == nil then left[#left + 1] = p end
		moved = moved or (ok and did == true)
	end
	m.insertPending = left
	closeInserts(m, "error")
	if moved then model.save(m) end
	return moved
end

-- The lines tab's menu "take it out of this group" (plan.leave): an Undo
-- step.
function model.leave(m, id)
	m.menu = nil
	return model.act(m, T("BHP_DID_LEAVE", { stop = stopLabel(m, id), group = groupLabel(m, m.state.current) }),
		function(st) return planMod.leave(st, id) end, "leave")
end

local function nameNewGroups(m)
	for _, g in ipairs(m.state.groups) do
		if g.name:match("^#%d+$") then g.name = T("BHP_GROUP_NAME", { n = g.id + 1 }) end
	end
end

-- Runs fn (a change of the plan that is no edit of the player's) with what
-- model.act gives the plan for one (plan.pruneEmpty's first group), taken
-- away after it. Returns what fn does.
local function givenKinds(m, from, fn)
	local st, kinds = m.state, {}
	st.firstMode, st.routeLast, st.firstAuto, st.kindLog = model.firstMode(m), m.routeLast, not model.hasLines(m), kinds
	local ok, r = pcall(fn)
	st.firstMode, st.routeLast, st.firstAuto, st.kindLog = nil, nil, nil, nil
	if not ok then error(r, 0) end
	inner.traceAutoKinds(kinds, from)
	return r
end

function model.doubleClick(m, id)
	m.menu = nil
	-- the depots as they are now, so the first depot built with the window
	-- open counts (spec 11.22), and the streets round it when they changed;
	-- not while a build or a purchase runs (its steps read the streets):
	-- then the depots read last decide
	if not model.isBusy(m) and model.refreshDepots(m) then model.reloadStreets(m, "depots") end
	local mode = model.firstMode(m)
	return model.act(m, T("BHP_DID_NEWGROUP", { stop = stopLabel(m, id) }), function(st)
		local ok = planMod.newGroupFrom(st, id, mode)
		nameNewGroups(m)
		return ok
	end, "newGroup")
end

function model.exclude(m, id)
	m.menu = nil
	return model.act(m, T("BHP_DID_EXCLUDE", { stop = stopLabel(m, id) }), function(st) return planMod.exclude(st, id) end, "exclude")
end

------------------------------------------------------------------------
-- the stops placed by hand (the stops tab's map)
------------------------------------------------------------------------

-- m.hand: what the mouse is doing, not a part of the plan (nothing of it
-- is saved or undone): { mode = "add" | nil, held = the id of the stop
-- taken up | nil, moved (the mouse aimed since it was taken up), at = { x,
-- y, reach } the last point aimed at, ghost = where the stop would go |
-- nil, note = { stop, why, n } why the stop clicked is not taken up
-- (model.holdRefused; said on the map till the next click or change), rev
-- (counts up when any of it changes: the map's upper layer follows it),
-- last = what the last click did, aimMs }.
--   ghost: { edge, param, x, y, why ("taken" | "near" | "street" | "nostreet" |
--     "game" | nil), msg (the game's), cap, visit, newCap, newVisit }
local function handOf(m)
	if type(m.hand) ~= "table" then m.hand = { rev = 0 } end
	return m.hand
end

local function handChanged(m)
	local h = handOf(m)
	h.rev = (h.rev or 0) + 1
	return h
end

function model.handHeld(m)
	local h = m and m.hand
	return type(h) == "table" and h.held or nil
end

function model.handMode(m)
	local h = m and m.hand
	if type(h) ~= "table" then return nil end
	return h.held ~= nil and "hold" or h.mode
end

-- Takes back what the map says of a stop not taken up. Returns whether it
-- said something.
function model.clearNote(m)
	local h = m and m.hand
	if type(h) ~= "table" or not h.note then return false end
	h.note = nil
	handChanged(m)
	return true
end

-- Ends adding and holding with the plan as it is. why: what ended it (the
-- record's). Returns whether either was on.
function model.handEnd(m, why)
	local h = m and m.hand
	if type(h) ~= "table" or not (h.mode or h.held) then return false end
	pcall(trace.add, "hand.end", { why = why, mode = h.mode, held = h.held }, { level = "debug" })
	h.mode, h.held, h.ghost, h.at, h.moved = nil, nil, nil, nil, nil
	handChanged(m)
	return true
end

-- The toolbar's "Add stops": on or off. A stop held is let go first.
function model.setAddMode(m, on)
	if on and (model.editBlocked(m) or m.tab ~= "stops") then return false end
	if (model.handMode(m) == "add") == (on == true) then return false end
	model.handEnd(m, "toggle")
	model.clearNote(m)
	m.menu = nil
	if on then handChanged(m).mode = "add" end
	return true
end

-- Whether a click on stop s's mark takes it up: one still to place or one
-- in the game no line stops at (model.holdRefused, as last read), on the
-- stops tab, not while adding (the click adds there) or with one held.
function model.canHold(m, s)
	return type(s) == "table" and m.tab == "stops" and not model.editBlocked(m) and model.handMode(m) == nil
		and model.holdRefused(m, s.id) == nil
end

-- One in the game is asked for its lines now. Not taken up: m.hand.note
-- says why on the map. Returns whether it was taken up.
function model.holdStop(m, id)
	local s = planMod.stop(m.state, id)
	if not s or m.tab ~= "stops" or model.editBlocked(m) or model.handMode(m) then return false end
	m.menu = nil
	if s.entity ~= nil then model.readStopLines(m, s.entity) end
	local why, n = model.holdRefused(m, id)
	local h = handChanged(m)
	h.note = why and { stop = id, why = why, n = n } or nil
	if why then return false end
	h.held, h.moved, h.ghost, h.at = id, nil, nil, nil
	return true
end

-- The button moves one stop after the other, each to a street that is free
-- by then: takes off vacant (vacantStreets) the streets that would not be,
-- as their stop waits for the one held to leave its own (two that change
-- streets, or more in a ring). One still to place comes last, after all
-- moves.
local function noRing(m, vacant, held)
	local s = held and planMod.stop(m.state, held)
	if not s or not (s.phys or s.from) then return end
	local own = gameStreet(m, s.from or s)
	if not own then return end
	local to = {}
	for _, o in ipairs(planMod.toMove(m.state)) do
		if o.id ~= held then
			local from, at = gameStreet(m, o.from), streetOf(m, o)
			if from and at then to[from.id] = at.id end
		end
	end
	for id in pairs(vacant) do
		local e, seen = id, {}
		while e ~= nil and e ~= own.id and not seen[e] do
			seen[e] = true
			e = to[e]
		end
		if id ~= own.id and e == own.id then vacant[id] = nil end
	end
end

-- What the hand stop's place is judged by and counted against: the other
-- stops, the streets they are on and the buildings they reach. Made once
-- while the plan and the streets stay, not at each move of the mouse.
local function handOthers(m)
	local held = model.handHeld(m)
	local parts = { tostring(held), tostring(m.streetsRev or 0) }
	for _, s in ipairs(m.state.stops) do
		parts[#parts + 1] = string.format("%s@%.1f,%.1f%s%s%s", tostring(s.id), s.x, s.y, s.excluded and "x" or "", s.phys and "p" or "",
			(s.erase and "e") or (s.from and "f") or "")
	end
	local key = table.concat(parts, ";")
	local c = m.handOthers
	if type(c) == "table" and c.key == key and c.streets == m.snap.streets then return c end
	c = { key = key, streets = m.snap.streets, taken = {}, near = {}, vacant = vacantStreets(m) }
	noRing(m, c.vacant, held)
	local count, seen = {}, {}
	for _, s in ipairs(m.state.stops) do
		if s.entity ~= nil then seen[s.entity] = true end
		if s.from then seen[s.from.entity] = true end
		if s.id ~= held then
			-- an excluded stop still to place is not there; one in the
			-- game is, unless it is to be deleted
			if (s.phys and not s.erase) or planMod.comes(s) then c.near[#c.near + 1] = s end
			if planMod.comes(s) then
				local e = streetOf(m, s)
				if e and e.id ~= nil then c.taken[e.id] = true end
			end
			if not s.excluded then count[#count + 1] = s end
		end
	end
	-- the town's stops the plan does not have
	for _, s in ipairs(m.snap.stops or {}) do
		if s.entity ~= nil and not seen[s.entity] then c.near[#c.near + 1] = s end
	end
	c.hits = coverage.hitSet(m.buildings, count)
	m.handOthers = c
	return c
end

-- The mouse is at (x, y) of the town: where the stop would go, or nothing
-- with no street within reach metres. Pure Lua, no question to the game.
-- Returns whether what is drawn changed.
function model.handAim(m, x, y, reach)
	if not model.handMode(m) then return false end
	local watch = read.stopwatch and read.stopwatch() or function() return nil end
	local h = handOf(m)
	h.at, h.moved = { x = x, y = y, reach = reach }, true
	local old = h.ghost
	local e, f = hand.nearest(m.snap.streets, x, y, reach)
	local g = nil
	if e then
		if old and old.edge == e.id and old.param == f.param then return false end
		local others = handOthers(m)
		g = { edge = e.id, param = f.param, x = f.x, y = f.y, why = hand.why(e, f, others.taken, others.near, others.vacant) }
		if not g.why then
			local bg = m.buildingGrid
			local n = hand.people(bg and bg.grid, m.buildings, others.hits, f)
			g.cap, g.newCap = n.cap, n.newCap
			-- (as stopCounts: no second number without the map's read)
			if m.peopleBy == "residents" then g.visit, g.newVisit = n.visit, n.newVisit end
		end
	elseif not old then
		return false
	end
	h.ghost = g
	handChanged(m)
	h.aimMs = watch() or h.aimMs
	return true
end

-- The mouse left the map: nothing under it.
function model.handAway(m)
	local h = m and m.hand
	if type(h) ~= "table" or not h.ghost then return false end
	h.ghost, h.at = nil, nil
	handChanged(m)
	return true
end

-- Whether place g is where stop s stands: for one in the game the middle of
-- its platforms (s.x, s.y is one side's).
local function sameSpot(s, g)
	local x, y = s.phys and s.cx or s.x, s.phys and s.cy or s.y
	return (x - g.x) ^ 2 + (y - g.y) ^ 2 <= planMod.SAME_PLACE * planMod.SAME_PLACE
end

-- A click puts the stop where the mouse last aimed. buildMod: game_build,
-- asked once here whether the game takes a stop there (canPlaceAt); nil:
-- not asked. Returns whether the plan changed (or a held stop was let go
-- where it was) and why not. m.hand.last keeps it for the e2e.
function model.handClick(m, buildMod)
	local mode = model.handMode(m)
	if not mode or model.editBlocked(m) then return false end
	local h = handOf(m)
	local function done(ok, what, extra)
		h.last = { ok = ok, what = what }
		for k, v in pairs(extra or {}) do h.last[k] = v end
		pcall(trace.add, "hand.click", h.last, { level = "info" })
		return ok, what
	end
	-- taken up and put down with no move between: as it was
	if mode == "hold" and not h.moved then
		local id = h.held
		model.handEnd(m, "same")
		return done(true, "same", { stop = id })
	end
	-- the streets may have been read again since the mouse moved
	local at = h.at
	if at then
		h.ghost = nil
		model.handAim(m, at.x, at.y, at.reach)
	end
	local g = h.ghost
	if not g then return done(false, "nostreet") end
	local where = { edge = g.edge, param = g.param, x = g.x, y = g.y }
	if g.why then return done(false, g.why, where) end
	if mode == "hold" then
		local s = planMod.stop(m.state, h.held)
		-- a line may have come to stop there since it was taken up
		if s and s.entity ~= nil then
			model.readStopLines(m, s.entity)
			local why, n = model.holdRefused(m, s.id)
			if why then
				model.handEnd(m, why)
				h.note = { stop = s.id, why = why, n = n }
				handChanged(m)
				return done(true, why, { stop = s.id })
			end
		end
		if s and sameSpot(s, g) then
			model.handEnd(m, "same")
			return done(true, "same", { stop = s.id })
		end
	end
	if buildMod and buildMod.canPlaceAt then
		-- (a street whose stop goes: asked with that one off it)
		where.without = handOthers(m).vacant[g.edge]
		local ok, yes, why, msg = pcall(buildMod.canPlaceAt, where)
		if not ok then
			read.log("handcheck", "asking the game for a hand stop's place failed: " .. tostring(yes), "warn",
				{ what = "asking the game whether a stop can go there", edge = g.edge, param = g.param, got = tostring(yes) })
		elseif not yes then
			-- (the streets read again may say why themselves: a stop there
			-- by now, no street for one, the street gone)
			g.why, g.msg = why or "game", msg
			handChanged(m)
			where.msg = g.msg
			return done(false, g.why, where)
		end
	end
	local to = { x = g.x, y = g.y, edge = g.edge, param = g.param, cap = g.cap, visit = g.visit }
	if mode == "hold" then
		local id = h.held
		model.handEnd(m, "put")
		where.stop = id
		local ok = model.act(m, T("BHP_DID_MOVESTOP", { stop = stopLabel(m, id) }),
			function(st) return planMod.relocateStop(st, id, to) end, "moveStop")
		return done(ok, "moved", where)
	end
	local hasLines = model.hasLines(m)
	local id = nil
	local ok = model.act(m, T("BHP_DID_ADDSTOP", { stop = stopName(m.snap, planMod.freeNumber(m.state)) }), function(st)
		local added = nil
		added, id = planMod.addStop(st, to, function(k) return stopName(m.snap, k) end, hasLines)
		if added and not st.hub then
			model.chooseHub(m, "hand", true)
			nameNewGroups(m)
		end
		return added
	end, "addStop")
	where.stop = id
	-- the mode stays on, with nothing shown until the mouse moves: the
	-- stop just added is under it, and would only say it is in the way
	if ok then
		h.ghost = nil
		handChanged(m)
	end
	return done(ok, "added", where)
end

-- The menu's delete: a stop still to place goes off the plan at once, one in
-- the game is marked for the button (plan.eraseStop), unless a line stops
-- there now.
function model.eraseStop(m, id)
	m.menu = nil
	local s = planMod.stop(m.state, id)
	if s and s.entity ~= nil then model.readStopLines(m, s.entity) end
	if model.eraseRefused(m, id) then return false end
	return model.act(m, T("BHP_DID_ERASE", { stop = stopLabel(m, id) }), function(st) return planMod.eraseStop(st, id) end, "eraseStop")
end

-- Why the mark of a stop to delete or moved cannot be taken back
-- (plan.unmarkRefused), or nil.
function model.unmarkRefused(m, id)
	return planMod.unmarkRefused(m.state, id, planStreets(m))
end

function model.unerase(m, id)
	m.menu = nil
	local hasLines, streets = model.hasLines(m), planStreets(m)
	return model.act(m, T("BHP_DID_UNERASE", { stop = stopLabel(m, id) }),
		function(st) return planMod.unerase(st, id, hasLines, streets) end, "unerase")
end

function model.unmove(m, id)
	m.menu = nil
	local streets = planStreets(m)
	return model.act(m, T("BHP_DID_UNMOVE", { stop = stopLabel(m, id) }),
		function(st) return planMod.unmove(st, id, streets) end, "unmove")
end

-- The hand stops with no street within STOP_STREET_NEAR any more: off the
-- plan (one moved is back where the game has it), the others stay (no other street stands for the one chosen).
-- m.handLost = { n, from } until the next edit: the stops tab says so. Not
-- with no street read at all (a read that failed is no town without
-- streets). Returns how many went.
function model.dropLostHand(m, from)
	if #(m.snap and m.snap.streets or {}) == 0 then return 0 end
	local ids, names = {}, {}
	for _, s in ipairs(m.state.stops) do
		-- (an excluded one stays: it only marks a place to keep away from)
		if s.hand and planMod.comes(s) and not streetOf(m, s) then
			ids[s.id] = true
			names[#names + 1] = tostring(s.id)
		end
	end
	if #names == 0 then return 0 end
	local n = planMod.dropLost(m.state, ids)
	if n > 0 then
		if ids[model.handHeld(m)] then model.handEnd(m, "lost") end
		if not m.state.hub then
			-- (the open places the options' stops again later)
			givenKinds(m, from, function() model.chooseHub(m, from, from ~= "open") end)
			nameNewGroups(m)
		end
		m.handLost = { n = n, from = from }
		read.log("handlost", n .. " stops placed by hand taken off the plan, their streets are gone (" .. tostring(from) .. ")",
			"info", { what = "hand stops whose street went", n = n, stops = names, from = from })
	end
	return n
end

-- Why an excluded stop cannot be put back (plan.restoreRefused), or nil.
function model.restoreRefused(m, id)
	return planMod.restoreRefused(m.state, id, planStreets(m))
end

function model.restore(m, id)
	m.menu = nil
	local hasLines, streets = model.hasLines(m), planStreets(m)
	return model.act(m, T("BHP_DID_RESTORE", { stop = stopLabel(m, id) }),
		function(st) return planMod.restore(st, id, hasLines, streets) end, "restore")
end

function model.setHub(m, hub, name)
	m.menu = nil
	-- (the plan has no stations: what kind it is comes from the read)
	local kind = nil
	for _, c in ipairs(type(hub) == "table" and hub.kind == "cand" and m.snap.hubs or {}) do
		if c.id == hub.id then kind = c.kind end
	end
	return model.act(m, T("BHP_DID_HUB", { name = name or "?" }), function(st) return planMod.setHub(st, hub, kind) end, "hub")
end

-- A hub candidate's square on the lines tab's map: a terminal's makes the
-- terminal itself the hub. A train station is shown on the map but is no
-- hub to choose (783d407 made its square choose the
-- stop near it): nothing changes, false. The hub list's 1 and 2 choose the
-- stop by one (model.defaultHub).
function model.pickStation(m, c)
	if type(c) ~= "table" or c.kind == "rail" then return false end
	return model.setHub(m, { kind = "cand", id = c.id }, c.name)
end

function model.setCurrent(m, gid)
	model.settleName(m)
	m.menu = nil
	-- the map marks the current group's waypoints only: their menu goes,
	-- and a waypoint row's hover (only the current group's lights a mark)
	m.wpMenu, m.wpHover = nil, nil
	return planMod.setCurrent(m.state, gid)
end

-- The group's "does not stop at the hub" toggle (plan.setNoHub): an Undo
-- step; a built group becomes changed. on: true / false.
function model.setNoHub(m, gid, on)
	return model.act(m, T(on and "BHP_DID_NOHUB_ON" or "BHP_DID_NOHUB_OFF", { group = groupLabel(m, gid) }),
		function(st) return planMod.setNoHub(st, gid, on) end, "noHub")
end

-- "Make it the hub" on a stop's menu: a terminal becomes the hub as the
-- station it is (a candidate: its tram track, its mark), so it is the same
-- hub as one chosen in the toolbar's list; a street stop as the stop.
function model.stopToHub(m, s)
	if type(s) ~= "table" then return false end
	if s.terminal and s.entity ~= nil then
		return model.setHub(m, { kind = "cand", id = s.entity }, s.name)
	end
	return model.setHub(m, { kind = "stop", id = s.id }, s.name)
end

local KIND_DID = { p2p = "BHP_DID_P2P", loop1 = "BHP_DID_LOOP1", loop = "BHP_DID_LOOP" }

function model.setKind(m, gid, kind)
	-- a loop both ways is not chosen while the first line runs on a
	-- one-way street (spec 11.28); the card shows it grey
	local g = planMod.group(m.state, gid)
	-- nor a loop while the group is short of stops for one (spec 11.38):
	-- model.kindRefused
	if g and g.kind ~= kind and (model.kindRefused(m, g) or {})[kind] then return false end
	return model.act(m, T(KIND_DID[kind] or "BHP_DID_LOOP", { group = groupLabel(m, gid) }),
		function(st) return planMod.setKind(st, gid, kind) end, "kind")
end

-- The mode buttons the group cannot take for its stops, { [value] =
-- reason }, nil when none (drawn grey as model.kindRefused's): the bus of a
-- tram group with a tram-only stop (spec 11.75). Vehicles that run keep
-- neither from being chosen: the build switches them (spec 11.87).
function model.modeRefused(m, g)
	if type(m) ~= "table" or type(g) ~= "table" then return nil end
	if planMod.mode(g) ~= "tram" or not planMod.hasTramOnly(m.state, g) then return nil end
	return { bus = T("BHP_TIP_MODE_TRAMONLY") }
end

function model.setMode(m, gid, mode)
	local g = planMod.group(m.state, gid) or {}
	if (model.modeRefused(m, g) or {})[mode] then return false end
	return model.act(m, T(mode == "tram" and "BHP_DID_TRAM" or "BHP_DID_BUS", { group = groupLabel(m, gid) }),
		function(st) return planMod.setMode(st, gid, mode) end)
end

-- The route switch and the weight rows (spec 3.9, 11.36, 11.44): sets parts of
-- group gid's route (plan.setRoute: { mode = "bhp" }, { turn = 3 }, several at
-- once for the e2e; { track = 3 } a tram group's). A tram group's change gives
-- the last choice its three levels only: its mode is not the player's choice
-- there, and track starts at 無視 in a new group. An Undo step ("経路"); the value
-- becomes the last choice, which the groups made after it start with
-- (plan.newRoute; an Undo leaves the last choice as it is: it is what the
-- player chose, not what the plan has). Changes the plan only, never the game:
-- the lines get it at the build (spec 4.5). One record entry per change
-- (route.set, info: the logging policy's step done; not per frame).
-- A tram group's 標準 while model.vanillaBlocked has a reason is refused
-- (spec 3.9, 11.51: the grey 標準, no Undo step): false and "blocked", one
-- record entry route.set { group, blocked, why }. A tram group's switch
-- leaves the last choice as it is (11.51 補った点 11).
function model.setRoute(m, gid, change)
	local g = planMod.group(m.state, gid)
	local was = g and planMod.routeKey(g) or nil
	if g and type(change) == "table" and change.mode == weights.VANILLA and planMod.mode(g) == "tram"
		and planMod.tramMode(g) ~= weights.VANILLA and not model.editBlocked(m) then
		local okB, vb = pcall(model.vanillaBlocked, m, g)
		if not okB then vb = { why = "noSearch", legs = {} } end
		if vb then
			pcall(trace.add, "route.set", { group = gid, from = was, blocked = true, why = vb.why,
				legs = #(vb.legs or {}) }, { level = "info" })
			return false, "blocked"
		end
	end
	local changed = model.act(m, T("BHP_UNDO_ROUTE"), function(st) return planMod.setRoute(st, gid, change) end)
	if not changed then return false end
	g = planMod.group(m.state, gid)
	local lastWas = m.routeLast and weights.encode(m.routeLast) or nil
	local tram = planMod.mode(g) == "tram"
	local modeOnly = type(change) == "table" and change.mode ~= nil and next(change, nil) ~= nil
	if modeOnly then
		for k in pairs(change) do if k ~= "mode" then modeOnly = false end end
	end
	if not (tram and modeOnly) then
		local last = planMod.route(g)
		last.track = nil
		if tram then last.mode = weights.copy(m.routeLast).mode end
		m.routeLast = last
	end
	pcall(trace.add, "route.set", { group = gid, from = was, to = planMod.routeKey(g),
		status = planMod.status(m.state, g) }, { level = "info" })
	-- the last choice is kept in the save when it changes (spec 4.3)
	if weights.encode(m.routeLast) ~= lastWas then
		m.routeStore = routestore.write(nil, m.routeLast, "last") or m.routeStore
	end
	return true
end

function model.setVehicles(m, gid, n)
	local g = planMod.group(m.state, gid)
	return model.act(m, T(planMod.mode(g) == "tram" and "BHP_DID_VEH_TRAM" or "BHP_DID_VEH",
		{ group = groupLabel(m, gid), n = n }),
		function(st) return planMod.setVehicles(st, gid, n) end)
end

-- Group gid takes colour rgb in the plan and in every state the Undo
-- history keeps (plan.setColor): the colour is no Undo step, so an Undo
-- of another step must not bring the old one back. ingame: the group's
-- lines have it in the game (origin's colour too).
local function applyColor(m, gid, rgb, ingame)
	local index = present.nearestColor(rgb)
	planMod.setColor(m.state, gid, rgb, index, ingame)
	local h = m.history or {}
	for _, list in ipairs({ h.undo or {}, h.redo or {} }) do
		for _, op in ipairs(list) do
			local st = op.before or op.after
			if type(st) == "table" then planMod.setColor(st, gid, rgb, index, ingame) end
		end
	end
	m.colorRev = (m.colorRev or 0) + 1
	m.mapRev = (m.mapRev or 0) + 1
end

-- The swatch's colour chooser (a click on the
-- colour square opens a colour chooser): group gid takes colour rgb ({r, g,
-- b} or a Vec3f, 0..1). No Undo step and no change to build (the colour is no
-- part of the signature, so the frame and the build button stay as they
-- were). A built group's lines get it in the game at once
-- (buildMod.setLineColor, as base's line window: one command per line, both
-- lines of a loop), and origin has it too; a group with no lines keeps it for
-- its build (lineColor). Main thread (the chooser's callback, the e2e's
-- setcolor in the bridge's join). Returns whether it changed and how many
-- lines the command went to; false while a build runs (the lines it makes
-- take the colour they started with).
function model.setColor(m, buildMod, gid, rgb)
	local g = planMod.group(m.state, gid)
	rgb = present.rgbOf(rgb)
	if not g or not rgb or model.editBlocked(m) then return false, 0 end
	if present.sameRGB(rgb, model.groupRGB(g)) then return false, 0 end
	local lines = {}
	if g.built then
		for _, l in ipairs(g.lines or {}) do lines[#lines + 1] = l end
	end
	-- no way to send it (no build module): the lines keep their colour,
	-- so the group keeps it too rather than drift from the game
	local canSend = buildMod ~= nil and buildMod.setLineColor ~= nil
	if #lines > 0 and not canSend then return false, 0 end
	local ingame = #lines > 0
	applyColor(m, gid, rgb, ingame)
	local sent = 0
	if ingame then
		-- what the window sent is what it saw last (model.syncColors), and
		-- the group is not read until the game answered: a read before the
		-- command lands would bring the old colour back for a moment
		m.lineColorSeen = m.lineColorSeen or {}
		m.colorPending = m.colorPending or {}
		-- counted before any is sent: a command that fails at once (its
		-- done called in the call) must not end the wait for the others
		local pend = { n = #lines, at = model.now() }
		m.colorPending[gid] = pend
		for _, line in ipairs(lines) do m.lineColorSeen[line] = { rgb[1], rgb[2], rgb[3] } end
		for _, line in ipairs(lines) do
			if buildMod.setLineColor(line, rgb, function()
				pend.n = pend.n - 1
				if pend.n <= 0 and m.colorPending[gid] == pend then m.colorPending[gid] = nil end
			end) then sent = sent + 1 end
		end
	end
	m.lastColor = { group = gid, rgb = { rgb[1], rgb[2], rgb[3] }, from = "window", sent = sent }
	-- not saved (model.save): the savegame keeps no groups; the window
	-- reads a built group's colour from its lines at the next open
	return true, sent
end

------------------------------------------------------------------------
-- the groups' names (namestore.lua, the lines tab's bar over the map)
------------------------------------------------------------------------

-- The player's name of group gid: text as typed (namestore.clean; nothing
-- left, or the group's own "Group n": its number's name again). As its
-- colour, no change to build and no Undo step: every state the history
-- keeps gets it, so an Undo of another step does not bring the old name
-- back, and a new group an Undo took away has it again after the Redo. The
-- lines the group has in the game keep it in the save at once; a group
-- with none keeps it in the window till its build (model.storeNames). No
-- line in the game is renamed. A write that fails is namestore's warn and
-- the window keeps the name. Main thread. Returns whether it changed.
function model.setGroupName(m, gid, text)
	local g = planMod.group(m.state, gid)
	if not g then return false end
	local name = namestore.clean(text)
	if name == T("BHP_GROUP_NAME", { n = g.id + 1 }) then name = nil end
	if name == g.customName then return false end
	planMod.setGroupName(m.state, gid, name)
	local h = m.history or {}
	for _, list in ipairs({ h.undo or {}, h.redo or {} }) do
		for _, op in ipairs(list) do
			local st = op.before or op.after
			if type(st) == "table" then planMod.setGroupName(st, gid, name) end
		end
	end
	pcall(trace.add, "group.name", { group = gid, name = name, lines = #(g.lines or {}) }, { level = "info" })
	if #(g.lines or {}) > 0 then
		local nst, why = namestore.write({ { lines = g.lines, name = name } }, "name")
		m.nameWrite = { what = "name", ok = nst ~= nil, why = why }
		if nst then m.nameStore = nst end
	end
	return true
end

-- The names after a build (made: game_build's result.made): every line it
-- made or wrote again gets its group's name, and loses its row when the
-- group has none: the game may have given the line the id of one the same
-- build removed, whose name is another group's. The open could not read
-- the names (m.nameRead false): the rows of groups with none stay, as they
-- may have one the window does not know.
function model.storeNames(m, made)
	if type(made) ~= "table" or #made == 0 then return end
	local rows = {}
	for _, d in ipairs(made) do
		local g = type(d) == "table" and planMod.group(m.state, d.group) or nil
		if g then rows[#rows + 1] = { lines = d.lines, name = g.customName } end
	end
	local nst, why = namestore.write(rows, "build", m.nameRead == true)
	m.nameWrite = { what = "build", ok = nst ~= nil, why = why }
	if nst then m.nameStore = nst end
end

-- The field the bar shows in the name's place while the player types
-- (ui.lua BhpNameField): m.nameEdit = { group, text (as typed so far),
-- start (what the field opened with), seq }. seq tells one opening from
-- another: the field's own calls name it, and one that comes after its
-- opening ended (a press of a button and the loss of focus come in no
-- known order, and may both come) does nothing.
function model.canNameEdit(m)
	return m.tab == "lines" and planMod.group(m.state, m.state.current) ~= nil and not model.editBlocked(m)
end

-- Opens the field for the current group (the pencil). Returns whether it did.
function model.startNameEdit(m)
	if not model.canNameEdit(m) then return false end
	local gid = m.state.current
	if m.nameEdit and m.nameEdit.group == gid then return false end
	model.settleName(m)
	local name = tostring(planMod.groupName(planMod.group(m.state, gid)))
	m.nameEditSeq = (m.nameEditSeq or 0) + 1
	m.nameEdit = { group = gid, text = name, start = name, seq = m.nameEditSeq }
	return true
end

-- The text of the field with each key, so whatever ends the typing has it.
function model.typeName(m, seq, text)
	local e = m.nameEdit
	if e and e.seq == seq and type(text) == "string" then e.text = text end
end

-- The field closed with its text taken (Enter, the focus gone): text as
-- the field gives it. Returns whether that opening was still going on.
function model.commitName(m, seq, text)
	local e = m.nameEdit
	if not e or e.seq ~= seq then return false end
	m.nameEdit = nil
	if type(text) ~= "string" then text = e.text end
	-- (left as it opened: not a name given, whatever stood there)
	if text ~= e.start then model.setGroupName(m, e.group, text) end
	return true
end

-- The field closed, the name left as it was (Esc).
function model.cancelName(m, seq)
	local e = m.nameEdit
	if not e or e.seq ~= seq then return false end
	m.nameEdit = nil
	return true
end

-- What is typed so far taken as the name, before anything that uses it or
-- takes the field away: a build, another tab, another group, the window
-- closed, every step of the plan. No field open: nothing. Returns whether
-- one was.
function model.settleName(m)
	local e = m.nameEdit
	if not e then return false end
	return model.commitName(m, e.seq)
end

-- How long (s) a group whose colour the window sent is not read again
-- while the game has not answered (model.syncColors)
model.COLOR_WAIT = 5

-- Colours changed in the game (the line window, the Line Manager: a
-- change made there shows at once on coming back):
-- model.refreshLive (every 2 s) reads the colour of each built group's
-- lines. A line whose colour differs from what the last read saw (for the
-- first line of a group read for the first time: from the group's own) was
-- changed there, and the group takes it, the first such line's when both
-- of a loop changed. The two lines of a loop may differ in the game; the
-- window shows one, and a line that keeps its colour changes nothing, so
-- the swatch does not swing between them. A group the window sent a
-- colour to is not read until the game answered (model.setColor), at
-- most COLOR_WAIT s: a command that failed leaves the game's colour, and
-- the next read brings it back. Main thread. Returns whether a colour
-- changed (the map and the swatch are drawn again: model.colorRev,
-- m.mapRev).
function model.syncColors(m)
	if not read.lineColor then return false end
	m.lineColorSeen = m.lineColorSeen or {}
	local now = model.now()
	local changed = false
	for _, g in ipairs(m.state.groups) do
		local pend = m.colorPending and m.colorPending[g.id]
		local wait = false
		if pend then
			if now and pend.at and now - pend.at >= model.COLOR_WAIT then
				m.colorPending[g.id] = nil
			else
				wait = true
			end
		end
		if g.built and not wait then
			local to = nil
			for k, line in ipairs(g.lines or {}) do
				local c = present.rgbOf(read.lineColor(line))
				if c then
					local was = m.lineColorSeen[line]
					if was == nil and k == 1 then was = model.groupRGB(g) end
					m.lineColorSeen[line] = c
					if was and not to and not present.sameRGB(was, c) then to = c end
				end
			end
			if to and not present.sameRGB(to, model.groupRGB(g)) then
				applyColor(m, g.id, to, true)
				m.lastColor = { group = g.id, rgb = { to[1], to[2], to[3] }, from = "game" }
				changed = true
			end
		end
	end
	return changed
end

-- A stop one place up (delta -1) or down (1) in its group's list: the
-- group keeps the hand order from then on.
function model.moveStop(m, gid, stopId, delta)
	local g = planMod.group(m.state, gid)
	if not g then return false end
	local current = model.orderIds(m, g)
	return model.act(m, T("BHP_DID_MOVE", { group = groupLabel(m, gid), stop = stopLabel(m, stopId) }),
		function(st) return planMod.moveStop(st, gid, current, stopId, delta) end, "move")
end

-- A stop dragged onto another stop's row (spec 3.6, 11.23): one Undo step
-- and the ↑ ↓'s words, as the drop is that many of their moves
-- (plan.dropStop).
function model.dropStop(m, gid, stopId, ontoId)
	local g = planMod.group(m.state, gid)
	if not g then return false end
	local current = model.orderIds(m, g)
	return model.act(m, T("BHP_DID_MOVE", { group = groupLabel(m, gid), stop = stopLabel(m, stopId) }),
		function(st) return planMod.dropStop(st, gid, current, stopId, ontoId) end, "move")
end

function model.autoOrder(m, gid)
	-- the order worked out next is recorded whatever it was before
	-- (BHP-112: model.noteOrder). Set before the change, as the change may
	-- work it out at once (standard groups' legs, markAutoCustom)
	m.orderForce = m.orderForce or {}
	m.orderForce[gid] = true
	-- one button whatever the order (spec 3.6), so one message
	local changed = model.act(m, T("BHP_DID_REORDER", { group = groupLabel(m, gid) }),
		function(st) return planMod.autoOrder(st, gid) end, "reorder")
	if not changed then m.orderForce[gid] = nil end
	return changed
end

-- The option's stops replace the plan's new stops; the groups, the
-- excluded marks and the town's stops stay (plan.changeOption). Choosing
-- the option the plan has places it again when stops were excluded since:
-- the option then has other stops in their place. Lines in the game do not
-- stop it (stops are added where the town lacks them); the
-- new stops join no group then.
function model.changeOption(m, i)
	model.handEnd(m, "option")
	model.refreshOptions(m)
	local hasLines = model.hasLines(m)
	return model.act(m, T("BHP_DID_OPTION", { pct = math.floor(coverage.TARGETS[i] * 100 + 0.5) }), function(st)
		local ok = planMod.changeOption(st, i, placedFor(m, i), existingStops(m),
			function(k) return stopName(m.snap, k) end, hasLines)
		if ok then
			if not st.hub then model.chooseHub(m, "option", true) end
			nameNewGroups(m)
		end
		return ok
	end, "option")
end

-- The plan's option placed again round a stop just added for the hub
-- (model.chooseHub): the options were worked out without it, so some of
-- their stops reach what it reaches. A part of the change that asked.
function model.settleOptions(m)
	model.refreshOptions(m)
	local st = m.state
	local i = st.option
	-- (as reapply: no candidate read would drop every stop to place)
	if type(i) ~= "number" or not (m.options and m.options[i]) or #(m.candidates or {}) == 0 then return false end
	return planMod.changeOption(st, i, placedFor(m, i), existingStops(m), function(k) return stopName(m.snap, k) end,
		model.hasLines(m))
end

-- reapply(m, from): the work of model.reapplyOption and model.replanLost:
-- returns whether the plan changed and { option, applied, why, before,
-- after, kept, replaced, added }; from: hubPick.from when the hub was a new
-- stop that went ("reopen", "replan")
local reapply

-- The saved option placed again at open, as its button would place it
-- (BHP-55: the plan was not worked out again at open). The open
-- works the options out from the town as it is now, but a saved plan's new
-- stops not placed yet are where the options put them when the plan was
-- saved: before, only pressing the option's button (the same one again) moved
-- them to the options' places. What the button keeps stays
-- (plan.changeOption): the town's stops, the stops placed, the excluded ones,
-- the groups and the hub, unless the hub was a new stop that went. Not the
-- player's action: no Undo step (the history starts after it) and no
-- "〜にしました" line; saved when it changed the plan, as the button saves. A
-- fresh plan is made from these options and is not placed again. m.reopen
-- keeps what it did for the e2e: { option, applied, why, before, after, kept,
-- replaced, added } (why: "nooption" the save has no option, "nostops" the
-- option is not among the options, "nocandidates" no free place on the
-- streets read, "same" nothing to change).
function model.reapplyOption(m)
	local applied, info = reapply(m, "reopen")
	m.reopen = info
	return applied
end

reapply = function(m, from)
	-- the options as the button has them (model.changeOption): the open
	-- calls this after the exclusions, so this does nothing then
	model.refreshOptions(m)
	local st = m.state
	local i = st and st.option
	local function loose()
		local out = {}
		for _, s in ipairs(st.stops) do
			if not (s.existing or s.phys or s.excluded or s.hand) then out[#out + 1] = s end
		end
		return out
	end
	if type(i) ~= "number" then
		return false, { applied = false, why = "nooption" }
	end
	if not (m.options and m.options[i]) then
		return false, { option = i, applied = false, why = "nostops" }
	end
	-- no candidate on the streets read (a town's read that came back empty
	-- at open; model.reloadStreets keeps the streets before an empty one):
	-- the options place no new stop, and placing one would drop every stop
	-- to place and save it with no Undo
	if #(m.candidates or {}) == 0 then
		return false, { option = i, applied = false, why = "nocandidates" }
	end
	local before = {}
	for _, s in ipairs(loose()) do before[s.id] = { x = s.x, y = s.y } end
	local nBefore = #loose()
	local r = givenKinds(m, from, function()
		local did = planMod.changeOption(st, i, placedFor(m, i), existingStops(m),
			function(k) return stopName(m.snap, k) end, model.hasLines(m))
		if did and not st.hub then model.chooseHub(m, from, true) end
		return did
	end)
	local after = loose()
	local kept = 0
	for _, s in ipairs(after) do
		local b = before[s.id]
		if b and b.x == s.x and b.y == s.y then kept = kept + 1 end
	end
	local info = { option = i, applied = r == true, why = (not r) and "same" or nil, before = nBefore, after = #after,
		kept = kept, replaced = nBefore - kept, added = #after - kept }
	if not r then return false, info end
	nameNewGroups(m)
	model.refreshOptions(m)
	return true, info
end

-- The stops to place (not in the game, not excluded, not the town's: what
-- the option's button and model.reapplyOption replace) with no street
-- within STOP_STREET_NEAR (streetOf): the map would draw them as round
-- marks, and the game has no street to put them on. Not the hand stops:
-- they go off the plan (model.dropLostHand).
function model.lostPlanned(m)
	local out = {}
	for _, s in ipairs(m and m.state and m.state.stops or {}) do
		if not (s.existing or s.phys or s.excluded or s.hand) and not streetOf(m, s) then out[#out + 1] = s end
	end
	return out
end

-- The stops to place whose street went while the window is open, placed
-- again (spec 3.3: the places should be looked for again
-- when that happens, by the same algorithm, as opening again does): the
-- chosen option worked out from the streets as they are (the candidates read
-- with them, reloadStreets) and placed as the open places it (reapply,
-- BHP-55): the same stops kept (the town's, the placed, the excluded, the
-- groups, the hub unless it was a new stop that went), no Undo step and no
-- "〜にしました" line, saved when the plan changed. The stops are placed
-- again only when some stop to place has no street (lostPlanned): a reading
-- of the streets comes after each stop placed, each track laid and each depot
-- read, and placing again at each would move the stops to place that many
-- times. The toolbar's three options are worked out once after each reading
-- all the same (from the streets as they are; m.optionsRev in the live sig
-- redraws them), and when that fails nothing is placed again that time. Not
-- while busy (a build's or a purchase's steps: refreshLive asks again). The
-- same streets with the same stops without one are tried once (an option that
-- cannot place them is not worked out every live read); an Undo, a Redo or an
-- action of the player's tries again (m.replanTried cleared: Undo brings
-- back the same stops at the same places on the same streets). A reading
-- that came back empty changes nothing (model.reloadStreets keeps the
-- streets before); no candidate at all: reapply's "nocandidates". from:
-- what asked ("streets" after a reading, "undo", "redo", "live" the live
-- read otherwise). m.replan keeps the last for the e2e: { seq, from, lost,
-- stops (their ids), option, applied, why, before, after, kept, replaced,
-- added, left (stops to place still without a street) }. Returns whether
-- the plan changed.
model.REPLAN_IDS = 40
function model.replanLost(m, from)
	if not (type(m) == "table" and type(m.state) == "table") or model.isBusy(m) then return false end
	local lostHand = model.dropLostHand(m, from)
	if lostHand > 0 then
		m.replanDue = true
		m.mapRev = (m.mapRev or 0) + 1
		m.menu, m.wpMenu = nil, nil
		model.save(m)
	end
	if m.replanDue then
		m.replanDue = nil
		local okO, errO = pcall(model.refreshOptions, m)
		if not okO then
			-- reapply works them out first too: it would fail again, a
			-- second line for the same failure
			read.log("replan:options", "options not worked out after the streets were read: " .. tostring(errO), "warn",
				{ what = "the options from the streets read again", got = tostring(errO) })
			return lostHand > 0
		end
	end
	local lost = model.lostPlanned(m)
	if #lost == 0 then return lostHand > 0 end
	local ids, keys = {}, {}
	for _, s in ipairs(lost) do
		if #ids < model.REPLAN_IDS then ids[#ids + 1] = tostring(s.id) end
		keys[#keys + 1] = string.format("%s@%s,%s", tostring(s.id), tostring(s.x), tostring(s.y))
	end
	table.sort(keys)
	local key = tostring(m.streetsRev or 0) .. "|" .. table.concat(keys, ";")
	if m.replanTried == key then return lostHand > 0 end
	m.replanTried = key
	local ok, applied, info = pcall(reapply, m, "replan")
	if not ok then
		read.log("replan:error", "stops to place without a street (" .. table.concat(ids, ",") .. ") not placed again: "
			.. tostring(applied), "warn",
			{ what = "the option worked out again for stops to place whose street went", from = from,
			lost = #lost, stops = ids, option = m.state.option, got = tostring(applied) })
		return lostHand > 0
	end
	info = info or {}
	local left = #model.lostPlanned(m)
	m.replanSeq = (m.replanSeq or 0) + 1
	m.replan = { seq = m.replanSeq, from = from, lost = #lost, stops = ids, option = info.option,
		applied = applied == true, why = info.why, before = info.before, after = info.after, kept = info.kept,
		replaced = info.replaced, added = info.added, left = left }
	-- one line a time it is worked out (info: the setting's; warn when
	-- some stop is still without a street, once a session)
	local msg = info.why
		and string.format("%d stops to place had no street: option %s not placed again (%s), %d still without a street "
			.. "(%s; %s)", #lost, tostring(info.option), tostring(info.why), left, tostring(from), table.concat(ids, ","))
		or string.format("%d stops to place had no street: option %s worked out again, %s replaced, %s added, "
			.. "%d still without a street (%s; %s)", #lost, tostring(info.option), tostring(info.replaced or 0),
			tostring(info.added or 0), left, tostring(from), table.concat(ids, ","))
	read.log(left > 0 and "replan:left" or "replan", msg, left > 0 and "warn" or "info",
		{ what = "stops to place whose street went, placed again", from = from, lost = #lost, stops = ids,
		option = info.option, applied = applied == true, why = info.why, replaced = info.replaced,
		added = info.added, left = left }, left == 0)
	if applied then
		m.mapRev = (m.mapRev or 0) + 1
		-- a mark's menu is for the stops as they were (as model.act)
		m.menu, m.wpMenu = nil, nil
		model.save(m)
	end
	return applied == true or lostHand > 0
end

-- The setting "stay out-and-back" is off: the groups it kept while it was on
-- are not turned into loops later (plan.keepP2p). Asked when it goes off and
-- when an Undo or a Redo brings back a plan from while it was on, whose
-- groups have their marks again.
local function keepKinds(m)
	if not settings.staysP2p() then planMod.keepP2p(m.state) end
end

-- Whether the player's settings cannot be changed now (spec 11.90): as the
-- plan's edits, and while the question about buses and trams is up.
function model.settingsBlocked(m)
	return model.editBlocked(m) or model.asking(m)
end

-- Changes one of the planner's settings (settings.lua), or with no key puts
-- all back, and what follows from it in the plan at once. No Undo step.
-- Returns whether anything changed; "busy" when it cannot be now.
function model.setSetting(m, key, value)
	if model.settingsBlocked(m) then return false, "busy" end
	-- (a standard tram group whose legs change, as after an edit: spec 11.52)
	local turn, legKeys = settings.turn(), model.standardLegKeys(m)
	local changed
	if key == nil then changed = settings.reset() else changed = settings.set(key, value) end
	if not changed then return false end
	keepKinds(m)
	if settings.turn() ~= turn then
		m.autoNote = nil
		model.markAutoCustom(m, legKeys, "setting")
	end
	return true
end

function model.undo(m)
	-- (first, so the name is in every state the history keeps)
	model.settleName(m)
	if model.editBlocked(m) then return end
	m.menu = nil
	-- a stop held may be gone in the state brought back
	if model.handHeld(m) then model.handEnd(m, "undo") end
	local label = planMod.undo(m.history, m.state)
	if label then
		keepKinds(m)
		model.closeInserts(m, "undone")
		m.built = nil
		-- the notice of a switch to カスタム is until the next edit, an Undo
		-- too (spec 11.52 5); the state brought back has its own mark
		m.autoNote = nil
		m.handLost, m.marksOff = nil, nil
		model.say(m, T("BHP_DID_UNDO", { what = label }))
		model.refreshOptions(m)
		-- a step from before a street went brings back its stops to place
		-- there, the same ids at the same places (model.replanLost)
		m.replanTried = nil
		model.replanLost(m, "undo")
		model.save(m)
	end
end

function model.redo(m)
	model.settleName(m)
	if model.editBlocked(m) then return end
	m.menu = nil
	-- a stop held may be gone in the state brought back
	if model.handHeld(m) then model.handEnd(m, "redo") end
	local label = planMod.redo(m.history, m.state)
	if label then
		keepKinds(m)
		m.built = nil
		-- the notice of a switch to カスタム is until the next edit, an Redo
		-- too (spec 11.52 5); the state brought back has its own mark
		m.autoNote = nil
		m.handLost, m.marksOff = nil, nil
		model.say(m, T("BHP_DID_REDO", { what = label }))
		model.refreshOptions(m)
		m.replanTried = nil
		model.replanLost(m, "redo")
		model.save(m)
	end
end

------------------------------------------------------------------------
-- the game side of the window
------------------------------------------------------------------------

-- a group's colour as the game takes it: the one its swatch shows
-- (model.groupRGB: a colour chosen in the window, else its palette's)
local function color3(g)
	local p = model.groupRGB(g)
	return api.type.Vec3f.new(p[1], p[2], p[3])
end

-- What a laying of track (game_build.layAll) left: kept for the map (red)
-- and the list, the streets that failed logged once each. failedBy adds up
-- over the window's runs: a run does not try the streets of the built
-- groups it leaves alone (spec 11.60), so it says nothing of them, and
-- those that have their track by now model.trackFailed leaves out. The rest
-- is this run's own.
function model.trackDone(m, sum)
	local failedBy = {}
	for key, why in pairs(m.trackRun and m.trackRun.failedBy or {}) do failedBy[key] = why end
	for _, f in ipairs(sum.failed) do failedBy[track.pairKey(f.node0, f.node1)] = f.why end
	m.trackRun = { want = sum.want, total = sum.total, laid = sum.laid, cost = sum.cost,
		failed = sum.failed, failedBy = failedBy, noWay = sum.noWay }
	-- one line for the build (the logging policy: no line a street; each
	-- street's answer is in the record, build.track): how many, the first,
	-- and how many for each reason
	local n = #sum.failed
	if n > 0 then
		local f = sum.failed[1]
		local whys, names = {}, {}
		for _, x in ipairs(sum.failed) do
			local w = tostring(x.why)
			if not whys[w] then names[#names + 1] = w end
			whys[w] = (whys[w] or 0) + 1
		end
		table.sort(names)
		local parts = {}
		for _, w in ipairs(names) do parts[#parts + 1] = w .. " " .. whys[w] end
		read.log("trackfailed:" .. track.pairKey(f.node0, f.node1), string.format(
			"track not laid on %d streets (%s; first street %s, nodes %s-%s)", n, table.concat(parts, ", "),
			tostring(f.id), tostring(f.node0), tostring(f.node1)), "warn",
			{ what = "laying the tram track", n = n, why = whys, street = f.id, node0 = f.node0, node1 = f.node1 })
	end
end

-- The sentences of a laying of track (game_build.layAll's summary): the
-- streets laid from none (BHP_TRACK_LAID, BHP_TRACK_FAILED with the
-- streets left), then those that got only the catenary (BHP_WIRE_LAID,
-- spec 6.3, 11.12: its own cost, the one place the catenary's is told).
-- Streets left with none laid from none say only what was left
-- (BHP_TRACK_FAILED_ONLY, after the catenary's): no "0 streets laid".
-- nil when there is nothing to tell.
function model.trackText(sum)
	if type(sum) ~= "table" then return nil end
	local wired, wireCost = sum.wired or 0, sum.wireCost or 0
	local failed = #(sum.failed or {})
	local laid = (sum.laid or 0) - wired
	local parts = {}
	if laid > 0 then
		parts[#parts + 1] = T(failed > 0 and "BHP_TRACK_FAILED" or "BHP_TRACK_LAID",
			{ n = laid, failed = failed, cost = model.costParen((sum.cost or 0) - wireCost) })
	end
	if wired > 0 then parts[#parts + 1] = T("BHP_WIRE_LAID", { n = wired, cost = model.costParen(wireCost) }) end
	if laid <= 0 and failed > 0 then parts[#parts + 1] = T("BHP_TRACK_FAILED_ONLY", { failed = failed }) end
	if #parts == 0 then return nil end
	local text = nil
	for _, t in ipairs(parts) do text = join(text, t) end
	return text
end

-- Runs the build (game_build.run) and records the result.
-- true while a build or a purchase runs, in any planner window: a window
-- opened again in the meantime must not start a second one
model.running = false

function model.isBusy(m)
	return m.busy or model.running
end

-- Whether the player's edits are refused: as while a build or a purchase
-- runs, also while the question about a far depot is up (spec 11.91 5). Its
-- dialog stays open at a click outside it, so the planner could be pressed
-- meanwhile, and a group changed to trams then would get the bus agreed to.
-- Only what the player presses, and what greys it, asks this: the answer's
-- own purchase and the 2 s reads ask model.isBusy, or nothing would be bought.
function model.editBlocked(m)
	return model.isBusy(m) or m.farAsk ~= nil
end

-- What the record says of a leg's way (model.routeInfo's legs): why a
-- leg has none on the streets
local LEG_WHY = { none = "the game's path search found no way",
	self = "the planner's own street search (the game could not be asked, or a stop gave no vehicle node)",
	pending = "not asked yet" }

local OTHER_WAY = { cw = "ccw", ccw = "cw" }

-- The way round line k of g runs in the game as its stops were read last
-- (m.live.lineStops): route.turn's answer, and whether they told anything
-- (the line read, three of its places known). A stop not in the plan (put
-- in with the line manager) has no place here and is passed over.
local function gameTurn(m, g, k)
	local all = type(m.live) == "table" and type(m.live.lineStops) == "table" and m.live.lineStops[g.id] or nil
	local stops = type(all) == "table" and all[k] or nil
	if type(stops) ~= "table" then return nil, false end
	local byEntity = {}
	for _, s in ipairs(m.state.stops or {}) do
		if s.entity ~= nil then byEntity[s.entity] = s end
	end
	local hubSet, hub = terminal.stationGroups(m.state, g, "hub"), nil
	local pts = {}
	for _, st in ipairs(stops) do
		local sg = type(st) == "table" and st.group or nil
		local at = sg ~= nil and byEntity[sg] or nil
		if not at and sg ~= nil and hubSet and hubSet[sg] then
			hub = hub or model.groupHub(m, g)
			at = hub
		end
		pts[#pts + 1] = at
	end
	return route.turn(nil, pts, true), #pts > 2
end

-- "ccw" when g is a loop one way whose automatic order was made to run
-- anticlockwise (route.orient; the setting then, not now, so a line written
-- again in its order keeps its name), else nil. Asked where the stops do not
-- tell: nearly on one line.
local function autoTurn(m, g)
	if g.kind ~= "loop1" then return nil end
	local ok, info = pcall(model.routeInfo, m, g)
	local ev = ok and type(info) == "table" and info.orderEval or nil
	return type(ev) == "table" and ev.dir == "ccw" and "ccw" or nil
end

-- The way round line k of group g runs, "cw" or "ccw": the one answer for
-- its name, its row, its menus and its warnings. Its place alone does not
-- tell it: a loop ordered by hand may run anticlockwise on its first line.
-- With order (its stops) and at (where it starts), as a build has them:
-- by those. Else by the game's line as read last (a changed group's lines
-- run as they were built), its other line's when it does not tell, and
-- with none read by the plan's order. Stops that do not tell (route.turn):
-- the way its automatic order was made to run (autoTurn), else the first
-- line clockwise, the second anticlockwise.
function model.lineTurn(m, g, k, order, at)
	local way = nil
	if order then
		way = route.turn(at, order, g.noHub) or autoTurn(m, g)
	else
		local told, toldOther, other
		way, told = gameTurn(m, g, k)
		if not way and type(g.lines) == "table" and #g.lines == 2 then
			other, toldOther = gameTurn(m, g, 3 - k)
			way = OTHER_WAY[other]
		end
		if not way and not told and not toldOther then
			local ok, orders = pcall(model.orders, m, g)
			way = ok and type(orders) == "table" and route.turn(model.groupHub(m, g), orders[1], g.noHub) or autoTurn(m, g)
			if k == 2 then way = OTHER_WAY[way] end
		end
	end
	return way or (k == 2 and "ccw" or "cw")
end

-- Whether nothing says which way a loop one way runs, nor that it was
-- turned: its order was not worked out now (as built, or by hand) and is
-- nearly on one line, and so is its line in the game. A name with a way in
-- it is right as it is then: an automatic order may have made it
-- anticlockwise (spec 11.90).
function model.turnUntold(m, g, k, order, at)
	if g.kind ~= "loop1" or route.turn(at, order, g.noHub) ~= nil then return false end
	local way, told = gameTurn(m, g, k)
	if way ~= nil or not told then return false end
	local ok, info = pcall(model.routeInfo, m, g)
	return ok and type(info) == "table" and info.orderEval == nil
end

-- The key of the name of a group's line k of count (order, at: as
-- model.lineTurn's)
local function lineNameKey(m, g, k, count, order, at)
	if count < 2 and g.kind ~= "loop1" then return "BHP_LINE_NAME" end
	return model.lineTurn(m, g, k, order, at) == "ccw" and "BHP_LINE_NAME_CCW" or "BHP_LINE_NAME_CW"
end

-- A line's name by its key (lineNameKey's) and its group's name, for the
-- lines the build makes and for telling one of them again (turnedName).
-- given: the name is the player's; one that is the town's name or starts
-- with it and a space does not get the town's before it once more.
local function lineNameText(m, key, name, given)
	local town = m.snap.name
	if given and type(town) == "string" and town ~= ""
		and (name == town or name:sub(1, #town + 1) == town .. " " or name:sub(1, #town + 3) == town .. "\227\128\128") then
		-- (every language's form starts with the town)
		return (T(key, { town = "", group = name }):gsub("^ +", ""))
	end
	return T(key, { town = town, group = name })
end

-- The name a line gets when it runs the other way round now (key: its way,
-- lineNameKey's), or nil when its name stays: only a name exactly as BHP
-- gives it, with the other way in it, is BHP's to change; any other is the
-- player's. The group's number is the name's own: the groups may be
-- numbered anew since. given: the name the player gave its group (nil
-- none), as it is now: a line made under an earlier one stays.
function model.turnedName(m, name, key, given)
	local other = key == "BHP_LINE_NAME_CW" and "BHP_LINE_NAME_CCW" or key == "BHP_LINE_NAME_CCW" and "BHP_LINE_NAME_CW" or nil
	if other == nil or type(name) ~= "string" then return nil end
	if given ~= nil and name == lineNameText(m, other, given, true) then return lineNameText(m, key, given, true) end
	for n in name:gmatch("%d+") do
		local group = T("BHP_GROUP_NAME", { n = n })
		if name == lineNameText(m, other, group) then return lineNameText(m, key, group) end
	end
	return nil
end

-- The record of the ways a build makes its lines on (trace.lua, BHP-67):
-- per line of group g, each leg as routeInfo has it: from, to (stop ids,
-- "hub") and their names, source, found (a way on the streets: the game's
-- search's, or the planner's own for source self), len (metres on the streets; with no way the straight line times
-- route.DETOUR is what the lengths count), why. Returns the legs a line
-- ({ [k] = legs }), for the build's warn of a line with stops without a
-- way (game_build ctx.plannedLegs), and the plan as kept for the build's
-- ways.compare ({ [k] = { { from, to (names), source, edges (every one, not
-- cut at trace.IDS_MAX), depart, arrive } } }, model.startWayCheck).
function model.traceLegs(m, g)
	local out, plans, planned = {}, {}, {}
	local info = model.routeInfo(m, g)
	local hub = model.groupHub(m, g)
	local function name(id)
		if id == "hub" then return hub and hub.name or "hub" end
		local st = planMod.stop(m.state, id)
		return st and st.name or tostring(id)
	end
	for k, list in ipairs(info.legs or {}) do
		-- the base game's answer for each leg (model.prepareWays' m.vlines,
		-- kept by the same key routeInfo reads it by)
		local vl = nil
		local order = info.orders and info.orders[k]
		if type(order) == "table" and m.vlines then
			local seq = route.lineStops(g.kind, hub, order, g.noHub)
			vl = m.vlines[model.lineKey(m, g, k, seq, hub)]
			planned[k] = seq
		end
		local legs, kept = {}, {}
		for i, l in ipairs(list) do
			local len = type(l.w) == "table" and type(l.w.d) == "number" and math.floor(l.w.d + 0.5) or nil
			local v = type(vl) == "table" and type(vl.legs) == "table" and vl.legs[i] or nil
			-- (a built group rewritten: planned on BHP's way between its
			-- platforms, not the one its line runs, spec 11.89)
			if v and type(vl.calc) == "table" and type(vl.calc.legs[i]) == "table" then
				v = vl.calc.legs[i]
				local a, b = planned[k][i], planned[k][i % #list + 1]
				l = { from = l.from, to = l.to, source = v.source,
					w = type(v.steps) == "table" and roads.stepsWay(m.streetById, v.steps, a, b) or false }
				len = l.w and math.floor(l.w.d + 0.5) or nil
			end
			legs[i] = { from = l.from, to = l.to, fromName = name(l.from), toName = name(l.to), source = l.source,
				found = type(l.w) == "table", len = len, why = LEG_WHY[l.source] }
			-- the way planned, edge by edge: the steps of the game's search
			-- (model.stepEdges, as ways.search records them), else the
			-- streets of the planner's own (roads' edges)
			-- edgesFrom: which of the two (the planner's streets leave out
			-- the entities inside a station)
			kept[i] = { from = legs[i].fromName, to = legs[i].toName, source = l.source }
			-- (edgesFrom: a plan on the planner's own streets has no station's)
			if type(l.w) == "table" then
				if v and type(v.steps) == "table" then
					kept[i].edges = model.stepEdges(v.steps)
					traceEdges(legs[i], kept[i].edges)
					legs[i].edgesFrom = "steps"
				elseif type(l.w.edges) == "table" then
					kept[i].edges, kept[i].edgesFrom = l.w.edges, "roads"
					traceEdges(legs[i], l.w.edges)
					legs[i].edgesFrom = "roads"
				end
			end
			if v then
				legs[i].depart, legs[i].arrive, legs[i].fromN, legs[i].toN = v.depart, v.arrive, v.fromN, v.toN
				kept[i].depart, kept[i].arrive = v.depart, v.arrive
			end
		end
		plans[k] = kept
		-- fromLine: the ways were searched from the terminals of the line
		-- the group runs now (a group rebuilt with its line kept,
		-- model.builtLine), not from every terminal of its stops
		out[k] = legs
		-- (relay: a built group rewritten for its cut track, not for a
		-- change of its plan, spec 8.1, 11.50)
		trace.add("build.legs", { group = g.id, name = g.name, k = k, mode = planMod.mode(g), kind = g.kind,
			fromLine = type(vl) == "table" and vl.fromLine or nil, legs = legs,
			relay = (type(m.tramPlans) == "table" and type(m.tramPlans.relay) == "table" and m.tramPlans.relay[g.id]) or nil,
			update = (type(m.tramPlans) == "table" and type(m.tramPlans.updates) == "table" and m.tramPlans.updates[g.id]) or nil })
	end
	return out, plans
end

-- opts: { skipFirst (the e2e's), switching ({ [gid] = { sell, guard } }: the
-- groups whose buses and trams the player agreed to switch and the vehicles to
-- sell for it, model.askSwitch; none: asked first) }. Returns "asked" or
-- "refused" when that is all it did.
function model.build(m, buildMod, refresh, opts)
	model.settleName(m)
	if model.isBusy(m) or model.asking(m) then return end
	local switching = type(opts) == "table" and opts.switching or nil
	if not switching then
		local how
		how, switching = model.askSwitch(m, buildMod, refresh, opts)
		if how then return how end
	end
	-- the notice of a switch to カスタム goes with the press (spec 11.52 5)
	m.autoNote = nil
	-- the built tram groups whose track is cut (spec 4.5, 11.50): their
	-- lines' problems and relayFix read again at the press, so a cut gone
	-- since the last read (2 s), or no longer fixable, is not built; one
	-- the button was drawn with (or counted) and left out now is recorded
	-- once (build.legs skipped: "noCut" the cut is gone, the relayFix why
	-- "notSame" / "noNode" it is no longer fixable, "notBuildable" it is
	-- still cut and fixable but not buildable: below)
	local asked = {}
	-- toldRelay: those the button as drawn told of. One cut with no vehicle
	-- (spec 11.98) is made only when told: what the press's own reading
	-- finds is shown after the build, as a better way is (askedUp below)
	local toldRelay = {}
	for gid in pairs(type(m.relayDrawn) == "table" and m.relayDrawn or model.relayGroups(m)) do toldRelay[gid] = true end
	for gid in pairs(toldRelay) do asked[gid] = true end
	for gid in pairs(model.relayGroups(m)) do asked[gid] = true end
	if next(asked) ~= nil and m.live and m.live.warnings then
		for _, g in ipairs(m.state.groups) do
			if asked[g.id] and g.built then
				-- (and how many vehicles its lines have)
				m.live.lineCounts = m.live.lineCounts or {}
				for _, line in ipairs(g.lines or {}) do
					local okV, list, known = pcall(read.lineVehicles, line)
					m.live.lineCounts[line] = okV and known == true and #list or nil
				end
				local okP, warns = pcall(model.readProblems, g)
				if okP then
					m.live.warnings[g.id] = warns
					m.live.relayFix = m.live.relayFix or {}
					local okF, fix = pcall(model.relayFix, m, g, warns)
					m.live.relayFix[g.id] = okF and fix or nil
					model.noteRelayFix(m, g, okF and fix or nil)
				end
			end
		end
	end
	-- the changed tram groups on 標準 (spec 4.5, 11.51): their ways asked
	-- again at the press; one with a leg without track by then is not
	-- built (build.legs skipped "noTrack")
	for _, g in ipairs(m.state.groups) do
		if standardBuild(m, g) and planMod.buildable(m.state, g) then
			local okA, errA = pcall(model.askVanillaAgain, m, g)
			if not okA then
				read.log("model:askvanilla", "a standard tram group's ways not asked again at the press: " .. tostring(errA),
					"warn", { what = "askVanillaAgain (the ways of the last working out)", group = g.id, got = tostring(errA) })
			end
			local b = model.buildBlock(m, g)
			if b and b.why == "noTrack" then
				pcall(trace.add, "build.legs", { group = g.id, skipped = "noTrack", legs = #b.legs }, { level = "info" })
			end
		end
	end
	-- the groups with a better way (spec 11.89): the streets and their lines
	-- read again at the press, so one the player or the game put right since
	-- is not rewritten (build.legs skipped: model.routeUpdate's why)
	-- askedUp: those told by the button as drawn. Only they are made: one the
	-- press's own reading finds was not told, and its waypoints put by hand
	-- would go unasked; it is told after the build
	local askedUp = {}
	for gid in pairs(type(m.updatesDrawn) == "table" and m.updatesDrawn or model.routeUpdateGroups(m)) do
		askedUp[gid] = true
	end
	-- and the groups cut with no vehicle (spec 11.98): the game tells no
	-- problem of them, so the streets and its TRAM search are their only
	-- answer. The search is asked again also on the same streets
	local again = false
	for _, g in ipairs(m.state.groups) do
		local okC, cut = pcall(model.trackCut, m, g)
		for _, l in ipairs(asked[g.id] and okC and cut and cut.legs or {}) do
			if l.problem == model.CUT_NO_TRAM then
				again = true
				local _, _, key = model.tramAnswer(m, g, l.k)
				if key ~= nil then m.vlines[key] = nil end
			end
		end
	end
	if next(askedUp) ~= nil or again then
		local okU, errU = pcall(function()
			model.reloadStreets(m, "press", true)
			model.prepareWays(m)
			model.relayFixEmpty(m)
		end)
		if not okU then
			read.log("model:updatepress", "the ways not worked out again at the press: " .. tostring(errU), "warn",
				{ what = "prepareWays (the notice of the last working out)", got = tostring(errU) })
		end
	end
	-- the groups this build leaves out, as judged now: trackJobs reads the
	-- streets again, which drops the ways asked (m.vlines), so it cannot
	-- judge them itself while the build runs (cleared when it ends)
	m.buildSkip = {}
	for gid in pairs(model.buildBlocks(m)) do m.buildSkip[gid] = true end
	local new, rebuild, relay, updates = model.buildCounts(m, askedUp, toldRelay)
	-- (one left out as not told has no entry: it is told after the build)
	local cutNow = model.relayGroups(m)
	for _, g in ipairs(m.state.groups) do
		if asked[g.id] and not relay[g.id] and (toldRelay[g.id] or not cutNow[g.id]) then
			-- (still cut but no longer fixable by the press's read: its
			-- relayFix why, "notSame" or "noNode"; noCut only when the cut
			-- is gone, spec 11.50 補った点 19)
			-- (still cut and fixable but no longer buildable at the press:
			-- "notBuildable", spec 11.50 補った点 19)
			local okC, cut = pcall(model.trackCut, m, g)
			local skipped = "noCut"
			if okC and cut then skipped = cut.fixable == false and cut.why or "notBuildable" end
			pcall(trace.add, "build.legs", { group = g.id, relay = true, skipped = skipped }, { level = "info" })
		end
	end
	for _, g in ipairs(m.state.groups) do
		if askedUp[g.id] and not updates[g.id] and planMod.status(m.state, g) == "built" then
			local _, same = model.routeUpdate(m, g)
			pcall(trace.add, "build.legs", { group = g.id, update = true, skipped = same and same.why or "noUpdate" },
				{ level = "info" })
		end
	end
	m.relayDrawn, m.updatesDrawn = nil, nil
	-- (the rows go with the build, their Exited may not come: a later notice
	-- would be drawn as if the mouse were on it)
	m.updateHover, m.updateLeaving = nil, nil
	if new + rebuild == 0 then
		m.buildSkip = nil
		-- (the notice pressed for is gone: its row and the button drawn anew;
		-- so is the red of a cut read again)
		if (next(askedUp) ~= nil or again) and refresh then refresh() end
		return
	end
	-- the searches of the ways while this build goes on (the window's 2
	-- seconds, its refresh) set nothing against an earlier build's plan
	model.dropWayCheck(m, "start")
	-- the ways each line to make or rewrite is to take, before anything is
	-- sent (the record; and the build's warn of a line with stops without
	-- a way names how each leg was planned, ctx.plannedLegs)
	local planned, plans = {}, {}
	-- this build's waypoints (model.noteBuiltWaypoints)
	m.wpRun = { lines = {}, groups = {} }
	-- and its tram groups' ways, each planned once (model.tramPlan)
	m.tramPlans = { groups = {}, skipFirst = type(opts) == "table" and opts.skipFirst == true or nil,
		renamed = function() return buildMod.renamed end, relay = relay, updates = updates }
	for _, g in ipairs(m.state.groups) do
		if model.inBuild(m, g, relay, updates) then
			local okT, errT, kept = pcall(model.traceLegs, m, g)
			if okT then planned[g.id], plans[g.id] = errT, kept end
			if not okT then
				read.log("model:tracelegs", "recording a group's planned legs failed: " .. tostring(errT), "warn",
					{ what = "traceLegs (build.legs not recorded)", group = g.id, got = tostring(errT) })
			end
		end
	end
	m.year = read.year()
	m.busy, model.running = true, true
	m.menu = nil
	m.built, m.switchRun = nil, nil
	-- the money before, for the cost on the button after (model.builtLabel)
	local moneyBefore = read.balance()
	model.say(m, T("BHP_BUILDING"), "lines", "progress")
	local buys = {}
	local hub = model.hub(m)
	buildMod.run({
		state = m.state,
		hubPos = hub,
		-- a built tram group rewritten for its cut track (spec 4.5, 11.50):
		-- made as a changed one, its platforms the game line's; so is a
		-- built group with a better way (11.89)
		relay = function(g) return type(g) == "table" and (relay[g.id] == true or updates[g.id] == true) end,
		-- the one judgement of what is made or rewritten (spec 4.5 対象,
		-- 11.50, 11.51: a tram group on 標準 with a leg without track not)
		inBuild = function(g) return model.inBuild(m, g, relay, updates) end,
		-- a group read from a game line that starts at another stop keeps it
		groupHub = function(g) return model.groupHub(m, g) end,
		-- the consist chosen in the lines tab (spec 3.5 6, 4.5)
		consistFor = function(kind) return model.chosen(m, kind) end,
		wireBlock = function(g) return model.wireBlock(m, g) end,
		trackWant = function() return model.trackWanted(m) end,
		consistWire = function() return model.consistWire(m) end,
		noteBuy = function(g, k, row, ok, why, info)
			buys[#buys + 1] = model.buyRecord(g, k, row, ok, why, info)
			model.ownVehicles(m, type(info) == "table" and info.line or (g.lines and g.lines[k]))
		end,
		farOk = function(line, depot) return model.farOk(m, line, depot) end,
		switching = function(g) return switching[g.id] end,
		switchGate = function(g, buys) return model.switchGate(m, g, buys) end,
		noteSell = function(line) model.ownVehicles(m, line) end,
		-- each line written, as the game answers: also of a build that stops
		-- on the way (linewatch.lua)
		wroteLine = function(op, line, stops) model.wroteLine(m, op, line, stops) end,
		plannedLegs = function(g, k)
			local p = planned[g.id]
			return type(p) == "table" and p[k] or nil
		end,
		-- the lines get the stops in the order the window shows (the roads,
		-- or the hand order), worked out when each line's step runs: the
		-- stops placed before it are where the game put them
		-- (a tram group's: those its track was laid by, model.tramPlan)
		orders = function(g)
			local plan = planMod.mode(g) == "tram" and not standardTram(g) and m.vanillaOn and model.tramPlan(m, g) or nil
			return plan and plan.orders or model.orders(m, g)
		end,
		lineName = function(g, k, count, order, at)
			return lineNameText(m, lineNameKey(m, g, k, count, order, at), planMod.groupName(g), g.customName ~= nil)
		end,
		-- a line written again keeps its name but for the way round in it
		-- (model.turnedName)
		lineRename = function(g, k, count, order, at, name)
			if model.turnUntold(m, g, k, order, at) then return nil end
			return model.turnedName(m, name, lineNameKey(m, g, k, count, order, at), g.customName)
		end,
		lineColor = function(g) return color3(g) end,
		-- g: the group it names ({name}); on the button a name the player
		-- gave is cut as the button's other sentences (model.groupSentence)
		progress = function(key, values, g)
			model.say(m, T(key, values), "lines", "progress")
			if g and m.progress then m.progress.text = model.groupSentence(m, key, g, nil, true, "name") end
			refresh()
		end,
		save = function() model.save(m) end,
		-- the tram groups' track, made again from the streets at that step
		trackJobs = function(hubGroup, noHubOnly)
			return model.trackJobs(m, hubGroup, noHubOnly and { noHubOnly = true } or nil)
		end,
		trackDone = function(sum) model.trackDone(m, sum) end,
		hubTrackDone = function(r) model.hubTrackDone(m, r) end,
		-- a BHP group's waypoints worked out again for its line, or taken
		-- off a group back from BHP (spec 4.5 1・8, 5.6), and what the line
		-- got (4.5 9)
		waypointsFor = function(g, k, a) return model.buildWaypoints(m, g, k, a) end,
		-- a standard bus group's platforms over the round (spec 5.8, 11.49)
		platformsFor = function(g, k, a) return model.vanillaPlatforms(m, g, k, a) end,
		noteWaypoints = function(g, k, r) return model.noteBuiltWaypoints(m, g, k, r) end,
		-- a tram line just made read back and put right once (4.5 9b)
		refixFor = function(g, k, r) return model.refixLine(m, g, k, r) end,
		noteRefix = function(g, k, fix, r) return model.noteRefix(m, g, k, fix, r) end,
	}, function(result)
		m.busy, model.running = false, false
		m.tramPlans = nil
		-- a group whose switch between buses and trams stopped, or waits for
		-- the far depot's answer, does not run by its plan yet: the ways of
		-- one that waits are set against it at the switch's end
		local waiting = {}
		for _, o in ipairs(result.held or {}) do
			if o.run then waiting[o.g.id], plans[o.g.id] = waiting[o.g.id] or plans[o.g.id], nil end
		end
		for _, e in ipairs(result.switches or {}) do if e.stopped then plans[e.group] = nil end end
		model.afterMade(m, result.made, plans, result.renamed)
		m.buildSkip = nil
		-- a purchase that stopped on an error (game_build: result.buyError)
		if result.buyError then
			buys[#buys + 1] = model.buyRecord(nil, nil, nil, false, "error", { error = result.buyError })
		end
		if #buys > 0 or result.held then
			m.lastBuy = { action = "build", items = buys }
			model.refreshConsists(m, true)
		end
		-- only tram groups at a hub that takes no trams and could not be
		-- given track (BHP-14): nothing was made, so Undo keeps its history
		-- and the notice is all there is
		-- (a build that stopped, e.g. at a bus group's stop, goes on below:
		-- what it placed is kept and its reason told)
		if result.skippedTrams and not result.reason and (result.new or 0) + (result.rebuilt or 0) == 0
			and (result.bought or 0) == 0 then
			model.say(m, join(model.hubTrackText(m, result.hubTrack), (model.switchText(m, result))), "lines", "fail")
			return refresh()
		end
		planMod.clearHistory(m.history)
		-- the stop lists' waypoints as read before the build are no more:
		-- none shown until the next read (model.refreshLive), not the old
		-- counts as if kept
		if m.live then m.live.lineStops = {} end
		-- what it cost, on the button until the next change (the money read
		-- again: an income booked while it ran is in it [推測])
		local moneyAfter = read.balance()
		m.built = { cost = (moneyBefore and moneyAfter) and math.max(0, moneyBefore - moneyAfter) or nil }
		-- anything left undone makes it a partial build, told in the dialog
		-- (spec 6.3): the parts after the lines' sentence are each one
		local partial = false
		-- the lines, then the vehicles bought (none of a kind: no sentence),
		-- what went wrong, and last that Undo stops here
		local trams = result.boughtTrams or 0
		local buses = (result.bought or 0) - trams
		local switchText = model.switchText(m, result)
		-- (not "0 new, 0 rebuilt" before a switch that stopped: a line of it may
		-- be rewritten, and its own words tell how far it came)
		local none = switchText and (result.new or 0) + (result.rebuilt or 0) == 0
		local text = not none and T("BHP_BUILT", { new = result.new, rebuilt = result.rebuilt }) or nil
		if buses > 0 then text = join(text, T("BHP_BUILT_BUSES", { n = buses })) end
		if trams > 0 then text = join(text, T("BHP_BUILT_TRAMS", { n = trams })) end
		if (result.otherKind or 0) > 0 and not switchText then
			text = join(text, T("BHP_OTHER_KIND", { n = result.otherKind }))
			partial = true
		end
		m.lineProblems = nil
		local hubText = model.hubTrackText(m, result.hubTrack)
		text = join(text, hubText)
		if type(result.hubTrack) == "table" and not result.hubTrack.ok then partial = true end
		local trackText = result.track and model.trackText(result.track)
		text = join(text, trackText)
		if type(result.track) == "table" and #(result.track.failed or {}) > 0 then partial = true end
		if result.problems then
			m.lineProblems = {}
			local bad = 0
			-- per group too, for its section: a group built this time
			-- forgets what its last build found
			m.noPath = m.noPath or {}
			local fresh = {}
			for _, p in ipairs(result.problems) do
				m.lineProblems[p.line] = p.stops
				if p.stops and p.stops > 0 then bad = bad + 1 end
				local g = p.group ~= nil and planMod.group(m.state, p.group)
				if g then
					if not fresh[p.group] then
						fresh[p.group] = true
						m.noPath[p.group] = { sig = g.built, lines = {} }
					end
					if p.stops and p.stops > 0 then
						local ls = m.noPath[p.group].lines
						ls[#ls + 1] = p.k
					end
				end
			end
			if bad > 0 then
				text = join(text, T("BHP_TRAM_NOPATH", { n = bad }))
				partial = true
			end
		end
		if result.held then model.holdBuild(m, buildMod, result.held, refresh, waiting) end
		if result.reason then
			local why = result.reason:match("^[^:]+")
			local key = "BHP_WHY_" .. why:upper()
			if why == "nohub" and model.noHubWhy(m) then key = "BHP_NO_HUB_TRAMONLY" end
			text = join(text, T(key, { n = result.missingBuses, stop = result.failedStop or "?" }))
			partial = true
		end
		if result.tramReason then
			text = join(text, T("BHP_WHY_" .. result.tramReason:upper(), { n = result.missingTrams }))
			partial = true
		end
		for _, name in ipairs(result.noWire or {}) do
			text = join(text, T("BHP_WHY_NOWIRE", { group = name }))
			partial = true
		end
		if switchText then
			text = join(text, switchText)
			partial = true
		end
		-- nothing built nor bought at all: it failed
		local kind = "done"
		if partial then
			kind = ((result.new or 0) + (result.rebuilt or 0) + (result.bought or 0) + (result.sold or 0) == 0) and "fail" or "partial"
		end
		model.say(m, join(text, T("BHP_BUILT_UNDO")), "lines", kind)
		model.save(m)
		refresh()
	end)
end

-- What follows groups made or rewritten in the game (game_build's
-- result.made), at a build's end and at the end of a switch that waited for
-- a far depot's answer. plans: their planned ways (model.traceLegs), renamed:
-- the streets laid again.
function model.afterMade(m, made, plans, renamed)
	-- the lines' waypoints: one record entry, a warn when the game did
	-- not take or keep them; a group whose lines this build made with
	-- none given (a Vanilla group) forgets what an earlier one sent
	pcall(model.finishWaypointRun, m, made)
	-- the made lines' ways set against the plan, once, at the next
	-- search of their ways (model.prepareWays; BHP-71)
	model.startWayCheck(m, plans, renamed)
	-- a better way still there at that search is not told again
	-- (model.compareRoute, spec 11.89)
	m.routeTriedDue = type(m.routeTriedDue) == "table" and m.routeTriedDue or {}
	for _, d in ipairs(type(made) == "table" and made or {}) do
		local g = planMod.group(m.state, d.group)
		for _, line in ipairs(g and g.lines or {}) do m.routeTriedDue[line] = true end
	end
	-- each made or rewritten line keeps its group's route in the save,
	-- the last choice beside them (spec 4.3)
	model.storeRoutes(m, made)
	-- and its place in the groups' order: a new group behind the rest
	model.storeOrder(m, made)
	-- and the name the player gave it, or none
	model.storeNames(m, made)
end

-- The routes of the groups a build made (game_build's result.made) to the
-- save, per line id (routestore.write); the groups then have a value kept
-- (routeStored, state.groups[].routeValue.stored). None made: nothing
-- written.
function model.storeRoutes(m, made)
	if type(made) ~= "table" or #made == 0 then return end
	local rs = routestore.write(made, m.routeLast, "build")
	if not rs then return end
	m.routeStore = rs
	for _, d in ipairs(made) do
		local g = planMod.group(m.state, d.group)
		if g then g.routeStored = true end
	end
end

-- The groups a build made (game_build's result.made) to the save's order
-- (orderstore.write), in the order they were built: a group with a number
-- (read at the open, or given by an earlier build) gives it to its lines,
-- a new one takes the next. The groups of the open still with none (its
-- write failed, or the save was not read) take theirs first, in the
-- window's order. None made, or the save not read: nothing written, the
-- groups keep what they had.
function model.storeOrder(m, made)
	if type(made) ~= "table" or #made == 0 then return end
	local known = {}
	for _, g in ipairs(m.state.groups) do
		-- origin: read from the game at the open (a group made since has none)
		if type(g.origin) == "table" and type(g.orderNo) ~= "number" then
			known[#known + 1] = { group = g.id, lines = g.lines }
		end
	end
	local ost, given = orderstore.write(made, function(gid)
		local g = planMod.group(m.state, gid)
		return g and g.orderNo or nil
	end, function(gid)
		-- only the lines it had at the open: a line made since may have the
		-- id of a removed line of another group, and that number is not its
		local g = planMod.group(m.state, gid)
		if not g or type(g.origin) ~= "table" then return nil end
		return g.origin.lines
	end, known)
	-- the e2e's state.orderStore.write: the last write, whether it went and
	-- why not ("unread", "write failed")
	m.orderWrite = { what = "build", ok = ost ~= nil, why = (not ost) and given or nil }
	if not ost then return end
	m.orderStore = ost
	for gid, n in pairs(given) do
		local g = planMod.group(m.state, gid)
		if g then g.orderNo = n end
	end
end

-- The stops not deleted, not moved and not placed (failed: f.op "delete",
-- "move", else placed) and the moves whose old stop is still there (left),
-- under a head each, a line each with why, at most PLACE_FAILED_MAX in all
-- (the dialog has no scroll), the rest by number.
model.PLACE_FAILED_MAX = 8
local PLACE_WHY = { nostreet = "BHP_PLACE_WHY_NOSTREET", taken = "BHP_HAND_TAKEN", street = "BHP_HAND_STREET",
	refused = "BHP_PLACE_WHY_REFUSED", stands = "BHP_PLACE_WHY_REFUSED", line = "BHP_PLACE_WHY_LINE",
	elsewhere = "BHP_PLACE_WHY_ELSEWHERE", split = "BHP_PLACE_WHY_SPLIT", building = "BHP_PLACE_WHY_BUILDING", unread = "BHP_PLACE_WHY_UNREAD",
	proposal = "BHP_PLACE_WHY_KEEP" }
-- The words for why f was not done. left: a move whose new stop is there,
-- so "nothing was changed" is not said of it.
function model.placeWhyKey(f, left)
	if f.why == "proposal" then
		if left then return "BHP_PLACE_WHY_LEFT" end
		-- (a stop to place whose proposal failed is an error as before)
		if f.op ~= "delete" and f.op ~= "move" then return "BHP_PLACE_WHY_ERROR" end
	end
	return PLACE_WHY[f.why] or "BHP_PLACE_WHY_ERROR"
end
local PLACE_HEADS = { { "delete", "BHP_DELETE_FAILED" }, { "move", "BHP_MOVE_FAILED" }, { "place", "BHP_PLACE_FAILED" } }
function model.placeFailedText(failed, left)
	failed, left = failed or {}, left or {}
	local lines, shown = {}, 0
	local function row(f, isLeft)
		if shown >= model.PLACE_FAILED_MAX then return end
		shown = shown + 1
		lines[#lines + 1] = T("BHP_PLACE_FAILED_ROW", { stop = f.name or f.id or "?", why = T(model.placeWhyKey(f, isLeft)) })
	end
	local function part(head, list, isLeft)
		if #list == 0 then return end
		lines[#lines + 1] = T(head, { n = #list })
		for _, f in ipairs(list) do row(f, isLeft) end
	end
	for _, h in ipairs(PLACE_HEADS) do
		local list = {}
		for _, f in ipairs(failed) do if (f.op or "place") == h[1] then list[#list + 1] = f end end
		part(h[2], list)
	end
	part("BHP_MOVE_BOTH", left, true)
	local more = #failed + #left - shown
	if more > 0 then lines[#lines + 1] = T("BHP_PLACE_FAILED_MORE", { n = more }) end
	return table.concat(lines, "\n")
end

-- The stops tab's button: deletes the stops marked, moves the ones moved,
-- places the plan's stops that are not in the game (game_build.placeAll);
-- no line is made, no vehicle bought. The window stays on the stops tab (the result is
-- said there); what was placed cannot be undone, so the history before it
-- goes, as after a build.
function model.placeStops(m, buildMod, refresh)
	if model.editBlocked(m) then return end
	local move, delete = model.toMoveCount(m), model.toDeleteCount(m)
	if model.toPlaceCount(m) + move + delete == 0 then return end
	-- the tram groups on 標準 before the placing (spec 11.52 1): one whose
	-- legs the stops placed change gets the mark, as after an edit
	local legKeys = standardLegKeys(m)
	-- the notice of a switch to カスタム goes with the press, an edit too
	-- (spec 11.52 5); a group the placing switches gets it again
	m.autoNote = nil
	model.handEnd(m, "place")
	model.clearNote(m)
	m.busy, model.running = true, true
	m.menu = nil
	model.say(m, T(move + delete > 0 and "BHP_APPLYING" or "BHP_PLACING"), "stops", "progress")
	buildMod.placeAll({
		state = m.state,
		hasLines = model.hasLines(m),
		progress = function(key, values)
			model.say(m, T(key, values), "stops", "progress")
			refresh()
		end,
		save = function() model.save(m) end,
	}, function(result)
		m.busy, model.running = false, false
		local placed, deleted, moved = result.placed or 0, result.deleted or 0, result.moved or 0
		local failed = type(result.failed) == "table" and #result.failed > 0
		local left = type(result.left) == "table" and #result.left > 0
		m.placeResult = { placed = placed, deleted = deleted, moved = moved, hubPlaced = result.hubPlaced == true,
			reason = result.reason, failed = result.failed, left = result.left }
		pcall(trace.add, "place.done", { placed = placed, deleted = deleted, moved = moved, hubPlaced = result.hubPlaced,
			reason = result.reason, failed = failed and #result.failed or 0, first = failed and result.failed[1] or nil,
			left = left and #result.left or nil }, { level = "info" })
		-- the stops the game has no more, or elsewhere: out of the list read
		-- at open, or the options would build on them
		local gone = {}
		for _, e in ipairs(result.gone or {}) do gone[e] = true end
		for i = #(m.snap.stops or {}), 1, -1 do
			if gone[m.snap.stops[i].entity] then table.remove(m.snap.stops, i) end
		end
		-- a stop found elsewhere has its new place in the plan (its mark is
		-- off): in that list too, and its people counted there
		local elsewhere = false
		for _, f in ipairs(result.failed or {}) do
			local s = f.why == "elsewhere" and planMod.stop(m.state, f.id)
			if s then
				elsewhere = true
				s.cap, s.visit = stopCounts(m, s)
				for _, e in ipairs(m.snap.stops or {}) do
					if e.entity == s.entity then
						for _, k in ipairs({ "x", "y", "cx", "cy", "areas", "boxes", "name" }) do e[k] = s[k] end
					end
				end
			end
		end
		local text = nil
		if deleted > 0 then text = T("BHP_DELETED", { n = deleted }) end
		if moved > 0 then text = join(text, T("BHP_MOVED", { n = moved })) end
		if placed > 0 or not text then text = join(text, T("BHP_PLACED", { n = placed })) end
		if result.reason then
			local why = result.reason:match("^[^:]+")
			text = join(text, T("BHP_WHY_" .. why:upper(), { n = 0 }))
		end
		-- the stops refused, each with why, after the rest went in
		if failed or left then text = text .. "\n" .. model.placeFailedText(result.failed, result.left) end
		local changed = placed + deleted + moved > 0 or result.hubPlaced == true
		-- each stop placed or taken off lays its street again as a new
		-- edge: the ways and the track are worked out from the streets as
		-- they are now
		if changed or elsewhere then model.reloadStreets(m, "placed") end
		if changed or elsewhere then markAutoCustom(m, legKeys, "place") end
		-- something went into the game (a stop, or the hub's stop): Undo
		-- stops here; also with a stop found elsewhere, which an Undo would
		-- put back to its old place
		if changed or elsewhere or not (result.reason or failed) then
			planMod.clearHistory(m.history)
			text = (failed or left) and (text .. "\n" .. T("BHP_BUILT_UNDO")) or join(text, T("BHP_BUILT_UNDO"))
		end
		-- a stop refused: partial when some went in, else failed
		local kind = "done"
		if result.reason or failed or left then kind = changed and "partial" or "fail" end
		model.say(m, text, "stops", kind)
		model.readStopLines(m)
		model.refreshOptions(m)
		model.save(m)
		refresh()
	end)
end

------------------------------------------------------------------------
-- the stops deleted in the game while the window is open (spec 11.88)
------------------------------------------------------------------------

-- What the window knows of them (state.goneWatch): seen, the station groups
-- read as gone and at how many reads one after the other; waiting, what
-- taking them off waits for; dropped, how many were; last { ids, stops, hub,
-- by } the last time; failed, the failures told last (goneFailed).
function model.goneState(m)
	if type(m.goneWatch) ~= "table" then m.goneWatch = { seen = {}, dropped = 0 } end
	return m.goneWatch
end

-- The station groups the plan has in the game (its stops', its hub's, the
-- groups' own first stops') that are not there: { [station group] = true }.
-- Main thread.
function model.readGone(m)
	local out, asked = {}, {}
	local function ask(e)
		if e == nil or asked[e] then return end
		asked[e] = true
		if not read.stands(e) then out[e] = true end
	end
	for _, s in ipairs(m.state.stops) do ask(planMod.groupInGame(s)) end
	local h = m.state.hub
	if h and h.kind == "cand" then ask(h.id) end
	for _, g in ipairs(m.state.groups) do
		if type(g.start) == "table" then ask(g.start.group) end
	end
	return out
end

-- Takes the stops gone (model.readGone's) off the plan (plan.dropGone) with
-- all that placeStops does after a deletion: the lists read at open, the
-- streets, the options' numbers, the 標準 trams' mark, the history (an Undo
-- would bring back a stop that is not there), the save. The options' stops
-- are not placed again: taking one stop off must not add or move others. Only
-- a stop to place added for the hub does that (model.chooseHub). A hub among
-- them is chosen again. by: "live", or "build" / "place" at the press.
-- Returns model.finishGone's answer, nil when the plan has none of them. One
-- that raises after the stops went leaves the rest to model.finishGone.
-- Main thread.
function model.dropGone(m, gone, by)
	local st = m.state
	local legKeys = standardLegKeys(m)
	-- where they stood, on their street: laid again without the stop, it has
	-- another number (frontStop finds it by the place)
	local at = {}
	for _, s in ipairs(st.stops) do
		local e = planMod.groupInGame(s)
		if e ~= nil and gone[e] then
			local f = s.from or s
			local x, y = f.cx or f.x, f.cy or f.y
			local streets = {}
			for _, b in ipairs(type(f.boxes) == "table" and f.boxes or {}) do
				local street = b.edge ~= nil and m.streetById and m.streetById[b.edge]
				if street then streets[#streets + 1] = street end
			end
			if #streets == 0 and not s.terminal then streets[1] = gameStreet(m, f) end
			at[#at + 1] = { px = x, py = y }
			for _, street in ipairs(streets) do
				local on = hand.foot(street, x, y, hand.END_M)
				if on then at[#at + 1] = { px = x, py = y, x = on.x, y = on.y } end
			end
		end
	end
	local out = givenKinds(m, "gone", function() return planMod.dropGone(st, gone) end)
	if not out then return nil end
	planMod.clearHistory(m.history)
	m.built = nil
	m.goneAt = m.goneAt or {}
	for _, a in ipairs(at) do m.goneAt[#m.goneAt + 1] = a end
	for i = #(m.snap.stops or {}), 1, -1 do
		if gone[m.snap.stops[i].entity] then table.remove(m.snap.stops, i) end
	end
	local ids, W = {}, model.goneState(m)
	for e in pairs(gone) do
		ids[#ids + 1] = e
		W.seen[e] = nil
	end
	table.sort(ids)
	m.goneRest = { step = 1, gone = gone, ids = ids, out = out, by = by, legKeys = legKeys }
	return model.finishGone(m)
end

-- What dropGone does once the stops are off the plan, in order. Each done
-- once. One that raises is what the next read goes on from (m.goneRest), as
-- the stops are not in the plan any more to be seen as gone again; one with
-- goesOn is told and left: it decides nothing of the lines sent, and the
-- buttons would do nothing for as long as it fails.
model.GONE_STEPS = {
	-- (choosing a hub, the stations too: one gone gives no place for it)
	{ name = "hubs", run = function(m, r)
		for i = #(m.snap.hubs or {}), 1, -1 do
			local id = m.snap.hubs[i].id
			if r.gone[id] or (r.out.hub and not read.stands(id)) then table.remove(m.snap.hubs, i) end
		end
	end },
	{ name = "streets", run = function(m) model.reloadStreets(m, "gone") end },
	-- (one there is: the player's, chosen since and seen; but for the one
	-- this step put in before it raised, r.chose, which nothing has shown)
	{ name = "hub", run = function(m, r)
		if not r.out.hub then return end
		local st, c = m.state, r.chose
		r.kept = st.hub ~= nil and not (c and c.kind == st.hub.kind and c.id == st.hub.id)
		if st.hub ~= nil then return end
		local n = #st.stops
		local ok, added = pcall(givenKinds, m, "gone", function() return model.chooseHub(m, "gone") end)
		r.chose = st.hub and { kind = st.hub.kind, id = st.hub.id }
		if not ok then
			r.added = #st.stops > n
			error(added, 0)
		end
		r.added = added
	end },
	{ name = "settle", goesOn = true, run = function(m, r)
		if r.added then givenKinds(m, "gone", function() model.settleOptions(m) end) end
	end },
	-- the groups that started at one of them start at the hub there is now
	{ name = "order", run = function(m) givenKinds(m, "gone", function() planMod.tidyOrders(m.state) end) end },
	{ name = "marks", run = function(m, r)
		nameNewGroups(m)
		markAutoCustom(m, r.legKeys, "gone")
		planMod.clearHistory(m.history)
		m.menu, m.wpMenu = nil, nil
		for _, id in ipairs(r.out.stops) do
			if model.handHeld(m) == id then model.handEnd(m, "gone") end
			if m.hover == id then m.hover, m.hoverKept, m.hoverRow = nil, nil, nil end
		end
	end },
	{ name = "stopLines", goesOn = true, run = function(m) model.readStopLines(m) end },
	{ name = "options", goesOn = true, run = function(m) model.refreshOptions(m) end },
	{ name = "save", goesOn = true, run = function(m) model.save(m) end },
}

-- The steps left (m.goneRest) done, then counted and drawn. Returns { hub }:
-- whether the hub is another one than the player saw; nil with none left.
-- Main thread.
function model.finishGone(m)
	local r = m.goneRest
	if not r then return nil end
	while model.GONE_STEPS[r.step] do
		local step = model.GONE_STEPS[r.step]
		if step.goesOn then
			local ok, err = pcall(step.run, m, r)
			if not ok then
				read.log("gone:" .. step.name, "after stops deleted in the game went off the plan, " .. step.name
					.. " not done: " .. tostring(err), "warn", { what = "model.GONE_STEPS " .. step.name, got = tostring(err) })
			end
		else
			step.run(m, r)
		end
		r.step = r.step + 1
	end
	m.goneRest = nil
	m.mapRev = (m.mapRev or 0) + 1
	local W, out, st = model.goneState(m), r.out, m.state
	local chosen = out.hub and not r.kept
	W.dropped = W.dropped + #r.ids
	W.last = { ids = r.ids, stops = out.stops, hub = out.hub, by = r.by }
	pcall(trace.add, "stops.gone", { ids = r.ids, stops = out.stops, groups = out.groups, hub = out.hub, by = r.by,
		newHub = out.hub and st.hub and st.hub.id or nil, rule = chosen and m.hubPick and m.hubPick.rule or nil },
		{ level = "info" })
	return { hub = chosen }
end

-- Tells of a failure of the two below, once each while it stays the same:
-- the read tries again every 2 s.
local function goneFailed(m, key, msg, what, err)
	local W = model.goneState(m)
	W.failed = W.failed or {}
	if W.failed[key] == tostring(err) then return end
	W.failed[key] = tostring(err)
	local step = m.goneRest and model.GONE_STEPS[m.goneRest.step]
	read.log(key, msg .. tostring(err), "warn", { what = what, got = tostring(err), step = step and step.name or nil })
end

-- The plan's stops looked for in the game, at the window's read every 2 s:
-- one gone at two reads one after the other goes off the plan
-- (model.dropGone), after what is left to do for the ones before. wait: what
-- the player or the game is in the middle of (controls.rereadWait): then at
-- the first read after it. Not read while a build or a purchase runs: its
-- stops come and go. Main thread.
function model.watchGone(m, wait)
	local W = model.goneState(m)
	if model.isBusy(m) then return model.goneWait(m, "busy") end
	W.waiting = nil
	local ok, err = pcall(function()
		if m.goneRest and not wait then model.finishGone(m) end
		local seen, due = {}, {}
		for e in pairs(model.readGone(m)) do
			seen[e] = (W.seen[e] or 0) + 1
			if seen[e] >= 2 then due[e] = true end
		end
		W.seen = seen
		if wait then
			if m.goneRest or next(due) ~= nil then W.waiting = wait end
		elseif next(due) ~= nil then
			model.dropGone(m, due, "live")
		end
		-- (left while something waits: it fails the same after it)
		if not m.goneRest then W.failed = nil end
	end)
	if not ok then
		goneFailed(m, "gone:live", "the stops deleted in the game not taken off the plan: ", "model.watchGone", err)
	end
end

-- Says what a stop seen as gone waits for, with no read.
function model.goneWait(m, why)
	local W = model.goneState(m)
	W.waiting = (m.goneRest or next(W.seen) ~= nil) and why or nil
end

-- The same at the press of Build lines or Place stops (by: "build",
-- "place"), before anything is sent: one read is enough, as a line sent to a
-- stop that is gone is refused. What is left to do from a read before is
-- done first. The ways are asked again for a build, on the streets as they
-- are now: without them a tram group on 標準 waits for its way and is left
-- out (model.buildBlock). Returns { hub (whether it is another one now),
-- failed (true: nothing is to be sent from a plan taken apart halfway) }, nil
-- when nothing was gone nor left. Main thread.
function model.pressGone(m, by)
	local found = m.goneRest ~= nil
	local ok, out = pcall(function()
		local before = model.finishGone(m)
		local gone = model.readGone(m)
		local now = nil
		if next(gone) ~= nil then
			found = true
			model.settleName(m)
			now = model.dropGone(m, gone, by)
		end
		if not before and not now then return nil end
		if by == "build" then model.prepareWays(m) end
		return { hub = ((before and before.hub) or (now and now.hub)) == true }
	end)
	if ok then return out end
	goneFailed(m, "gone:press", "the stops deleted in the game not taken off the plan at the press: ", "model.pressGone", out)
	return found and { hub = false, failed = true } or nil
end

-- What the build would buy (spec 3.5 4, 4.5, 11.11): per group
-- model.toBuyOf. { bus = n, tram = n }.
function model.toBuy(m)
	local out = { bus = 0, tram = 0 }
	for _, g in ipairs(m.state.groups) do
		local kind = planMod.mode(g)
		out[kind] = out[kind] + model.toBuyOf(m, g)
	end
	return out
end

-- The lines group g has in the game (its built lines), and the vehicles of
-- its kind on its first one (consist.buyCount's oldLines and first).
local function linesHad(m, g)
	if not g.built then return 0, 0 end
	local n = #(g.lines or {})
	local first = 0
	local kind = planMod.mode(g)
	for _, v in ipairs(model.liveVehicles(m, g)) do
		if v.k == 1 and (v.kind == "tram") == (kind == "tram") then first = first + 1 end
	end
	return n, first
end

-- What the build would buy for group g (model.toBuy's count of one group,
-- consist.buyCount per line; its buses and trams switched: as many as the
-- lines are short of the new kind, kindswitch.work): 0 for a group it does
-- not build, and when the kind's list is empty (it buys nothing then).
function model.toBuyOf(m, g)
	if not (planMod.buildable(m.state, g) and planMod.status(m.state, g) ~= "built") then return 0 end
	if not model.chosen(m, planMod.mode(g)) then return 0 end
	local short = model.switchShort(m, g)
	if short then return short end
	local old, first = linesHad(m, g)
	local n = 0
	for k = 1, planMod.lineCount(g.kind) do
		n = n + consistMod.buyCount(g.veh, old, k, first)
	end
	return n
end

-- How many vehicles of its kind g's lines are short of for the switch between
-- buses and trams (spec 11.87), by the live read as kindswitch.work counts
-- them at the press; nil when g has none to do. Pure Lua: the recipes ask it.
function model.switchShort(m, g)
	if not g.built then return nil end
	local mark = type(g.switch) == "table" and g.switch or nil
	local change = false
	for _, d in ipairs(planMod.builtDiff(m.state, g) or {}) do change = change or d == "mode" end
	if not mark and not change then return nil end
	local tram = planMod.mode(g) == "tram"
	local had, have, sells, added, olds = {}, {}, {}, {}, 0
	for k, n in pairs(mark and mark.added or {}) do added[k] = n end
	for k = 1, #(g.lines or {}) do had[k], have[k] = 0, 0 end
	for _, v in ipairs(model.liveVehicles(m, g)) do
		if had[v.k] then
			had[v.k] = had[v.k] + 1
			if (v.kind == "tram") == tram then have[v.k] = have[v.k] + 1 else
				olds = olds + 1
				-- (come since: one is bought for it too; not for one that was
				-- not to be sold when it stopped)
				if mark and (mark.counted[v.entity] or mark.left[v.entity] ~= "unsold") then
					sells[v.k] = (sells[v.k] or 0) + 1
					if not mark.counted[v.entity] then added[v.k] = (added[v.k] or 0) + 1 end
				end
			end
		end
	end
	if not mark and olds == 0 then return nil end
	local count, n = planMod.lineCount(g.kind), 0
	local numbers = { targets = mark and mark.targets or had, added = added }
	if count == 1 then have, sells = { (have[1] or 0) + (have[2] or 0) }, { (sells[1] or 0) + (sells[2] or 0) } end
	if mark then kindswitch.fill(numbers, count, have, sells) end
	for k = 1, count do n = n + math.max(0, kindswitch.target(numbers, k, count) - (have[k] or 0)) end
	return n
end

-- The values of a group's section that the build would change, shown in
-- orange (spec 3.6, 11.8: a changed number is orange),
-- in this order: "stops" (its number), "length" (the route: any change the
-- "changed" status counts), "veh" (the build buys vehicles for it: the kind
-- turned both ways while its first line runs some, 11.11), "mode", "kind",
-- "noHub" (the chosen button, the HUB button). Compared with what the
-- "changed" status compares with (g.built), so the list is empty right
-- after a build or an Undo back to it, and not empty exactly while the
-- status is "changed". {} for a group with no lines: its "new" says it.
function model.orange(m, g)
	local diff = planMod.builtDiff(m.state, g)
	-- a route set apart (spec 11.36) is a change of the way, the length's:
	-- not one to leave unmarked as the removed waypoints are
	if not diff or planMod.status(m.state, g) ~= "changed" then return {} end
	-- (as built but for its lines half way between buses and trams, spec
	-- 11.87: the vehicles are what the build changes)
	if planMod.routeBuilt(m.state, g) and not planMod.routeChanged(g) then return g.switch and { "veh" } or {} end
	local has = {}
	for _, k in ipairs(diff) do has[k] = true end
	local out = {}
	if has.stops then out[#out + 1] = "stops" end
	out[#out + 1] = "length"
	if g.switch or model.toBuyOf(m, g) > 0 then out[#out + 1] = "veh" end
	for _, k in ipairs({ "mode", "kind", "noHub" }) do
		if has[k] then out[#out + 1] = k end
	end
	return out
end

-- Whether g is a group with lines in the game (its section shows a row per
-- line, spec 3.6).
function model.hasLineRows(g)
	return type(g) == "table" and g.built ~= nil and #(g.lines or {}) > 0
end

-- The average occupancy (whole %) of line k's vehicles among a group's
-- (model.liveVehicles); nil with no share read.
function model.lineOcc(vs, k)
	local occs = {}
	for _, v in ipairs(vs) do
		if v.k == k then occs[#occs + 1] = v.occ end
	end
	return present.average(occs)
end

-- The text of a line row's record button (spec 11.66): the record's
-- average with its "%", or "–" (section.NO_VALUE) when the field shows
-- no values.
function model.lineRecText(avg)
	if avg == nil then return "\226\128\147" end
	return tostring(avg) .. "%"
end

-- The tooltip of a line row's vehicles' button (spec 11.66): what a press
-- does, under a first line with the average occupancy of the vehicles
-- running now (none with no share read). open: its list is open.
function model.lineVehTip(occNow, open)
	local press = T(open and "BHP_SEC_TIP_VEH_CLOSE" or "BHP_SEC_TIP_VEH_OPEN")
	if occNow == nil then return press end
	return T("BHP_SEC_TIP_VEH_OCC", { pct = tostring(occNow) }) .. "\n" .. press
end

-- Whether the window shows the lifespan (spec 11.67 1): Age of Mobility
-- with its ageing on, as model.refreshLive last read it (m.aom,
-- lifespan.read). Not known yet: no.
function model.lifespanOn(m)
	return type(m) == "table" and lifespan.on(m.aom)
end

-- The vehicles of line k among vs (model.liveVehicles) that have reached
-- their lifespan (read.vehicleLife), any kind.
function model.lifespanReached(vs, k)
	local n = 0
	for _, v in ipairs(type(vs) == "table" and vs or {}) do
		if v.k == k and type(v.life) == "table" and v.life.reached == true then n = n + 1 end
	end
	return n
end

-- A vehicle row's age as drawn (spec 11.67 2): { text, tip, reached }.
-- The lifespan shown: past it, base's "Lifetime Reached" and reached
-- (red); before it, base's "{total} of Lifetime ({age} Remaining)". A
-- vehicle with no lifespan, one whose lifespan was not read, or a game
-- that does not show it: base's "Age" (年数), as before. The text is v.age
-- ("-" when not read), which read.lineVehicles makes from the lifespan's
-- answer when it read it.
function model.vehAge(m, v)
	v = type(v) == "table" and v or {}
	local out = { text = (type(v.age) == "string" and v.age ~= "") and v.age or "-", tip = T("Age"), reached = false }
	local life = model.lifespanOn(m) and type(v.life) == "table" and v.life or nil
	if not life or type(life.lifespan) ~= "number" or life.lifespan <= 0 then return out end
	if life.reached == true then
		out.tip, out.reached = T("Lifetime Reached"), true
	elseif life.share and life.left then
		out.tip = T("{total} of Lifetime ({age} Remaining)", { total = life.share, age = life.left })
	end
	return out
end

-- The tooltip of a line row's record button (spec 11.66): with a number,
-- that it is the record's average over its last {n} passes (laps) and what
-- a press does; with "–", only what a press does. open: its field is open.
function model.lineRecTip(occRec, laps, open)
	if occRec == nil then return T(open and "BHP_SEC_TIP_REC_CLOSE" or "BHP_SEC_TIP_REC_OPEN") end
	return T(open and "BHP_SEC_TIP_REC_AVG_CLOSE" or "BHP_SEC_TIP_REC_AVG_OPEN", { n = tostring(laps or 0) })
end

-- The rows of a group with lines (spec 3.6, 3.7), one per line in the game:
--   { k, line, lane = "cw" | "ccw" | nil (two lines), vehicles (on the
--     line, any kind), frequencySec (the base line window's frequency in
--     seconds, model.lineFrequency; 0: "--"; nil: not read), frequency
--     (its text, "{n} 秒" or "--", spec 11.39 6), frequencyExact (its
--     tooltip, "運行頻度：{n} 秒"), occ = occNow (the average % of the
--     vehicles running now; nil with no share read), occRec, recLaps,
--     recBlank (model.recordAverage: the record's average, nil when its
--     field shows no values), vehText (the vehicles' button's text: the
--     count), recText (the record's button's text, spec 11.66),
--     lifespanSlot, lifespanReached, lifespanIcon, lifespanTip (spec
--     11.67: only while the game shows the lifespan), add = { disabled, why }, replace = {
--     disabled, why, n, label, cost, costKind } }
-- why: "busy" (a build or a purchase runs), "mode" (bus and tram switched,
-- not built yet), "empty" (the kind's list; for add also a line only a
-- monorail runs on, spec 11.59), "nowire" (a changed group
-- whose new route needs the catenary put up: the build puts it up, spec
-- 3.7, 11.12), and for replace "novehicles" (also when the consist chosen
-- is the quietest on sale: none the lists take runs, so what is on the line
-- is a monorail or freight, not to be replaced, spec 11.59), "same" (all run
-- the consist chosen, and with the lifespan shown none of them has reached
-- it). replace's other, aged: of n, those of another consist and those of
-- the consist chosen that have reached their lifespan. wire: the streets + and 入れ替え put the catenary on first
-- (model.wireStreets; 0 when the consist chosen runs without it). {} for
-- a group without lines.
function model.lineRows(m, g)
	local out = {}
	if not model.hasLineRows(g) then return out end
	local kind = planMod.mode(g)
	local row = model.chosen(m, kind)
	local diff = planMod.builtDiff(m.state, g) or {}
	local modeChanged = false
	for _, d in ipairs(diff) do if d == "mode" then modeChanged = true end end
	local busy = model.editBlocked(m)
	local vs = model.liveVehicles(m, g)
	local two = #g.lines > 1
	for k, line in ipairs(g.lines) do
		local mine, all = {}, 0
		for _, v in ipairs(vs) do
			if v.k == k then
				all = all + 1
				if v.kind == kind then mine[#mine + 1] = v end
			end
		end
		-- the base line window's frequency, as model.refreshLive last read
		-- it (spec 11.39): no estimate of BHP's own any more
		local sec = model.lineFrequency(m, line)
		local text = sec and (sec > 0 and T("BHP_SEC_FREQ", { n = tostring(sec) }) or "--") or nil
		local lane = two and model.lineTurn(m, g, k) or nil
		local r = { k = k, line = line, lane = lane, vehicles = all,
			frequencySec = sec, frequency = text, frequencyExact = text and T("BHP_SEC_TIP_HEADWAY", { count = text }) or nil,
			occ = model.lineOcc(vs, k), kind = kind }
		-- the two numbers of the row (spec 11.66): the vehicles running now
		-- (occNow, on the vehicles' button's tooltip) and the line's
		-- occupancy record (occRec, on the record's button: the same record
		-- its field shows, so the button and the field agree)
		r.occNow = r.occ
		local ra = model.recordAverage(m, g, k)
		r.occRec, r.recLaps, r.recBlank = ra.avg, ra.laps, ra.blank
		r.vehText = tostring(all)
		r.recText = model.lineRecText(r.occRec)
		-- the vehicles past their lifespan (spec 11.67 3): a place for the
		-- alert on every row while the game shows the lifespan (lifespanSlot,
		-- so the rows' buttons start in one column), the alert with its
		-- count where there are some
		if model.lifespanOn(m) then
			r.lifespanSlot = true
			r.lifespanReached = model.lifespanReached(vs, k)
			r.lifespanIcon = r.lifespanReached > 0
			-- (which ones, by entity, for the e2e: only with one or more)
			if r.lifespanIcon then
				r.lifespanVehicles = {}
				for _, v in ipairs(vs) do
					if v.k == k and type(v.life) == "table" and v.life.reached == true then
						r.lifespanVehicles[#r.lifespanVehicles + 1] = v.entity
					end
				end
			end
			if r.lifespanIcon then r.lifespanTip = T("BHP_SEC_TIP_LIFESPAN", { n = tostring(r.lifespanReached) }) end
		end
		-- the line's name in the game (spec 11.39 8: the direction's
		-- tooltip, "右回り：{路線名}"); nil when not read or empty
		local nm = model.lineName(m, line)
		r.name = type(nm) == "string" and nm or nil
		if lane then r.laneTip = model.laneTip(lane, r.name) end
		-- one round and the average speed under the frequency's tooltip
		-- (spec 11.39 10)
		local round = model.lineRound(m, g, k, sec, all)
		r.roundM, r.roundKm, r.avgKmh = round.metres, round.km, round.kmh
		r.frequencyTip = r.frequencyExact
		if r.frequencyTip and round.text then r.frequencyTip = r.frequencyTip .. "\n" .. round.text end
		if round.kmh and round.kmh > model.SPEED_WARN and not (m.speedWarned and m.speedWarned[line]) then
			-- past what a bus or tram runs: the length or the frequency is
			-- not the line's (logged once a line while the window is open)
			m.speedWarned = m.speedWarned or {}
			m.speedWarned[line] = true
			pcall(trace.add, "lineRows.speed", { group = g.id, k = k, line = line, metres = round.metres, sec = sec,
				vehicles = all, kmh = round.kmh, limit = model.SPEED_WARN }, { level = "warn" })
		end
		local common = busy and "busy" or (modeChanged and "mode") or (not row and "empty") or nil
		-- the streets the buttons put the catenary on before they buy (spec
		-- 3.7, 11.12: the catenary is put up unasked where it
		-- is needed and missing). A changed group counts its new route, not the
		-- line that runs (11.11): the buttons would pay for streets no tram
		-- runs on yet, so they wait for the build, which puts it up
		r.wire = (kind == "tram" and row) and #model.wireStreets(m, g, k) or 0
		local noWire = not common and r.wire > 0 and not planMod.routeBuilt(m.state, g)
		-- none the lists take runs (the quietest on sale or an added one is
		-- chosen) and vehicles on the line: a line only a monorail runs on;
		-- nothing is added beside it, as before spec 11.59. A line
		-- with no vehicle gets its first
		local none = model.noneRuns(m, kind)
		local addWhy = common or (none and all > 0 and "empty") or (noWire and "nowire") or nil
		r.add = { disabled = addWhy ~= nil, why = addWhy }
		local rep = { why = common }
		if row then
			-- with the lifespan shown, the consist's own vehicles past it too
			-- (painted red, the alert on this row): the same choice the
			-- dialog counts and replaceLine sends
			local olds, by = consistMod.toReplace(mine, kind, row.key, model.lifespanOn(m))
			local q = consistMod.quote(olds, row.price)
			rep.n, rep.label, rep.cost, rep.costKind, rep.consist = q.n, row.label, q.cost, q.costKind, row.key
			rep.mark = consistMod.mark(row)
			-- (for the e2e: another consist / the consist's own, reached)
			rep.other, rep.aged = by.other, by.aged
			-- the vehicles the dialog would replace (replaceLine takes these)
			rep.vehicles = {}
			for _, v in ipairs(olds) do rep.vehicles[#rep.vehicles + 1] = v.entity end
			if not rep.why then
				if #mine == 0 or none then rep.why = "novehicles"
				elseif q.n == 0 then rep.why = "same"
				elseif noWire then rep.why = "nowire" end
			end
		end
		rep.disabled = rep.why ~= nil
		r.replace = rep
		out[#out + 1] = r
	end
	return out
end

-- An average speed above this (km/h) is logged (model.lineRows): no bus
-- or tram of the game runs so fast, so the round's length or the
-- frequency read is not the line's.
model.SPEED_WARN = 150

-- A loop both ways' row's direction tooltip (spec 11.39 8): "右回り：{路線
-- 名}" / "Clockwise: {name}", the direction alone when the name is not
-- known (nil or empty).
function model.laneTip(lane, name)
	local cw = lane == "cw"
	if type(name) == "string" and name:match("%S") then
		return T(cw and "BHP_SEC_TIP_LANE_CW" or "BHP_SEC_TIP_LANE_CCW", { name = name })
	end
	return T(cw and "BHP_SEC_LANE_CW" or "BHP_SEC_LANE_CCW")
end

-- Line k's round and average speed (spec 11.39 10): { metres (one round,
-- routeInfo.lengths[k]), km (present.km's text), kmh (the average, whole
-- km/h: the round over the frequency times the vehicles on the line, the
-- stops and signals in it), text (the tooltip's line) }; each nil when not
-- known. The round is the group's route as worked out (routeInfo), so it
-- is the line's only while the group is built as it is planned (status
-- "built": a changed group, also one with waypoints removed, is not what
-- runs) and every leg has a way (none pending, none without a way). No speed with the frequency "--" (0) or not read,
-- or no vehicles.
function model.lineRound(m, g, k, sec, vehicles)
	local out = {}
	if planMod.status(m.state, g) ~= "built" then return out end
	local info = model.routeInfo(m, g)
	-- (a leg with no way counts the straight line times route.DETOUR: a
	-- guess, not the line's round)
	if info.pending or (info.noWayLegs or 0) > 0 or (info.waitLegs or 0) > 0 then return out end
	local L = info.lengths and info.lengths[k]
	if type(L) ~= "number" or L <= 0 or L ~= L or L == math.huge then return out end
	out.metres = L
	out.km = present.km(L)
	if type(sec) == "number" and sec > 0 and type(vehicles) == "number" and vehicles > 0 then
		out.kmh = math.floor(L / (sec * vehicles) * 3.6 + 0.5)
		out.text = T("BHP_SEC_TIP_ROUND_SPEED", { km = out.km, v = tostring(out.kmh) })
	else
		out.text = T("BHP_SEC_TIP_ROUND", { km = out.km })
	end
	return out
end

-- The names of a group's lines in the game for its name's tooltip (spec
-- 3.6, 11.39 9; model.nameTip puts a new or changed group's sentence over
-- them, a built group's are alone), one a line (a loop both ways two;
-- none for a group not built, a line whose name is not read or empty).
function model.groupNames(m, g)
	local out = {}
	if not model.hasLineRows(g) then return out end
	for _, line in ipairs(g.lines) do
		local name = model.lineName(m, line)
		if type(name) == "string" and name:match("%S") then out[#out + 1] = name end
	end
	return out
end
-- The group name's tooltip: new and changed, the state's sentence and the
-- names under it; built, the names alone ("作成済み"
-- read odd, the state is the frame's colour), and nil (no tooltip) when no
-- name is read. The group's own name whole on the first line when the row
-- has it cut (section.cardName).
function model.nameTip(m, g)
	local st = planMod.status(m.state, g)
	local parts = {}
	local whole = planMod.groupName(g)
	if section.cardName(whole, g.customName ~= nil, m.fontScale) ~= whole then parts[1] = whole end
	if st ~= "built" then parts[#parts + 1] = T("BHP_TIP_STATUS_" .. st:upper()) end
	for _, n in ipairs(model.groupNames(m, g)) do parts[#parts + 1] = n end
	if #parts == 0 then return nil end
	return table.concat(parts, "\n")
end

-- The tooltips of a line row's "1 編成増やす" and "入れ替え" (spec 3.7).
local WHY_TIP = { busy = "BHP_TIP_BUSY", mode = "BHP_TIP_BUILD_FIRST", same = "BHP_TIP_REPLACE_SAME",
	novehicles = "BHP_TIP_REPLACE_NONE" }
local function whyTip(m, g, kind, why)
	-- (not consistText: add's "empty" can have a row chosen, spec 11.59)
	if why == "empty" then return emptyText(kind) end
	if why == "nowire" then return T("BHP_TIP_NOWIRE") end
	return WHY_TIP[why] and T(WHY_TIP[why]) or nil
end
-- Why line k of g's 入れ替え is grey (model.lineRows' replace.why) and its
-- tooltip, for the vehicle row menu's "この車両を買い替え" (spec 11.72): the
-- same reasons, but "same" (one vehicle is replaced whatever its consist
-- and age). nil, nil when pressable; "noline" for no such line row.
function model.replaceRowWhy(m, g, k)
	for _, r in ipairs(model.lineRows(m, g)) do
		if r.k == k then
			local why = r.replace and r.replace.why or nil
			-- (lineRows tells "same" before "nowire": with "same" left out,
			-- the catenary still to be put up by the build is told as the row's)
			if why == "same" then
				why = (r.wire or 0) > 0 and not planMod.routeBuilt(m.state, g) and "nowire" or nil
			end
			return why, why and whyTip(m, g, r.kind, why) or nil
		end
	end
	return "noline", nil
end

-- (a line whose catenary is put up first says so on a line of its own:
-- spec 3.7, 11.12, BHP_TIP_WIRE_FIRST)
local function wireFirst(r, tip)
	if (r.wire or 0) > 0 then return tip .. "\n" .. T("BHP_TIP_WIRE_FIRST") end
	return tip
end
function model.addTip(m, g, r)
	if r.add.disabled then return whyTip(m, g, r.kind, r.add.why) end
	return wireFirst(r, withCars(m, r.kind, T("BHP_TIP_ADD", { consist = model.consistText(m, r.kind) })))
end
function model.replaceTip(m, g, r)
	if r.replace.disabled then return whyTip(m, g, r.kind, r.replace.why) end
	-- only vehicles of the consist chosen past their lifespan: "replaces
	-- the vehicles of this line" would read as all of them, so it says how
	-- many and that they are new ones of the same consist
	local rep = r.replace
	if rep.other == 0 and type(rep.aged) == "number" and rep.aged >= 1 then
		return wireFirst(r, withCars(m, r.kind, T("BHP_TIP_REPLACE_AGED", { n = rep.aged, consist = model.consistText(m, r.kind) })))
	end
	return wireFirst(r, withCars(m, r.kind, T("BHP_TIP_REPLACE", { consist = model.consistText(m, r.kind) })))
end

-- What the replace dialog says for line k of group g (spec 3.7): { title,
-- text, ok, cancel, n, label, cost, costKind, line, wire (the streets the
-- catenary is put up on first, lineRows[].wire) }, nil when the row's
-- replace cannot be pressed (and why).
function model.replaceDialog(m, g, k)
	local r = model.lineRows(m, g)[k]
	if not r then return nil, "noline" end
	local rep = r.replace
	if rep.disabled then return nil, rep.why end
	local name = model.lineName(m, r.line) or planMod.groupName(g)
	local cost = rep.cost ~= nil and present.money(rep.cost) or "?"
	local text = T(rep.costKind == "diff" and "BHP_REPLACE_BODY" or "BHP_REPLACE_BODY_NOSELL",
		{ line = name, n = rep.n, consist = rep.label, cost = cost })
	-- the catenary put up first is paid apart: not in the difference (no
	-- way to read its cost before), told by a line (spec 3.7, 11.12)
	if (r.wire or 0) > 0 then text = text .. "\n" .. T("BHP_REPLACE_WIRE") end
	return { title = T("BHP_REPLACE_TITLE"), text = text, ok = T("BHP_REPLACE_OK"), cancel = T("BHP_REPLACE_CANCEL"),
		n = rep.n, label = rep.label, cost = rep.cost, costKind = rep.costKind, line = r.line, group = g.id, k = k,
		consist = rep.consist, mark = rep.mark, vehicles = rep.vehicles, wire = r.wire or 0 }
end

-- One purchase or replacement as state.lastBuy keeps it: what was sent
-- (the models), what the game answered, why it failed.
function model.buyRecord(g, k, row, ok, why, info)
	info = type(info) == "table" and info or {}
	return { group = g and g.id, k = k, consist = row and row.key, ok = ok == true, why = why, depot = info.depot,
		depotM = info.depotM, far = info.far,
		vehicle = info.vehicle, line = info.line, sent = info.sent, error = info.error }
end

------------------------------------------------------------------------
-- a far depot asked about before the purchase (spec 11.83)
------------------------------------------------------------------------

-- m.farAsk, what waits for the player's answer: { from ("add", "build"),
-- items ({ {line, depot, depotM, group, name, n, depotName} }), go(yes), asked
-- (its dialog was opened), shownDepot (model.showFarDepot) }. The window (ui.lua askFar) puts it to the player
-- once no failure's dialog is up, and answers with model.farAnswer. While it
-- is there no other build or "1 編成増やす" starts (its question would take
-- this one's place) and the lines are not read again (what it holds would be
-- lost with the model). m.farOk: the pairs of a line and a depot said yes
-- to, until the planner closes (not saved).

function inner.farKey(line, depot) return tostring(line) .. ":" .. tostring(depot) end

function model.farOk(m, line, depot)
	return type(m.farOk) == "table" and m.farOk[inner.farKey(line, depot)] == true
end

function inner.farTrace(a, answer, level)
	local lines, depots, metres = {}, {}, {}
	for i, it in ipairs(a.items) do lines[i], depots[i], metres[i] = it.line, it.depot, it.depotM end
	pcall(trace.add, "buy.farDepot", { from = a.from, answer = answer, lines = lines, depots = depots, m = metres },
		{ level = level or "info" })
end

-- The depot's name in the game (what base's vehicle store has in its title),
-- else its building's; nil with neither. Kept in the item (false: none).
function inner.depotName(it)
	if it.depotName == nil then
		local function named(e)
			local n = read.name(e)
			return type(n) == "string" and n:find("%S") and n ~= "?" and n or nil
		end
		local name = named(it.depot)
		if not name then
			local __, ___, con = read.depotCenter(it.depot)
			name = type(con) == "number" and con >= 0 and named(con) or nil
		end
		it.depotName = name or false
	end
	return it.depotName or nil
end

-- closed(): run when the planner went with the question (nil: nothing).
function model.askFar(m, from, items, go, closed)
	for _, it in ipairs(items) do inner.depotName(it) end
	m.farAsk = { from = from, items = items, go = go, closed = closed }
	inner.farTrace(m.farAsk, "asked")
end

-- The answer: "yes", "no", "closed" (the planner went: nothing is bought
-- and nothing said), "nodialog" (it could not be put to the player: as no,
-- and told as a failure, err why). Once: false when nothing waits.
function model.farAnswer(m, answer, err)
	local a = type(m) == "table" and m.farAsk or nil
	if not a then return false end
	-- (something else runs already: only a caller past the window's dialog
	-- gets here. Bought beside it, the two would end each other's wait)
	if answer == "yes" and model.isBusy(m) then answer = "busy" end
	local d = answer == "nodialog" and model.farDialog(m) or nil
	-- (the failure's dialog has no rows: all of it in its text)
	if d then d.text = d.full end
	m.farAsk = nil
	inner.farTrace(a, answer)
	if answer == "nodialog" or answer == "busy" then
		read.log("fardepot:" .. answer .. ":" .. tostring(err), "the far depot was not agreed to, nothing bought there: "
			.. (answer == "busy" and "a build or a purchase runs" or ("the dialog was not shown: " .. tostring(err))), "warn",
			{ what = "asking about a far depot", from = a.from, n = #a.items, line = a.items[1] and a.items[1].line,
			depot = a.items[1] and a.items[1].depot, got = tostring(err or answer) })
	end
	if answer == "closed" then
		if a.closed then a.closed() end
		return true
	end
	if answer == "yes" then
		m.farOk = m.farOk or {}
		for _, it in ipairs(a.items) do m.farOk[inner.farKey(it.line, it.depot)] = true end
	end
	a.go(answer == "yes", d, answer)
	return true
end

-- What the dialog says: { title, rows, show, text, full, ok, cancel }. rows
-- ({ {text, index} }): a line each with its depot's name, over the text, each
-- with the button show (spec 11.91); FAR_ROWS at most, the rest counted in the
-- text. text: what is under the rows; last, that it is not bought yet. full:
-- the rows and the text in one, for where there are no rows (the failure's
-- dialog, the e2e's state).
model.FAR_ROWS = 5
function model.farDialog(m)
	local a = m.farAsk
	if not a then return nil end
	local function name(it)
		-- (a line just made is not in the live read yet)
		local n = model.lineName(m, it.line) or read.name(it.line)
		return (type(n) == "string" and n ~= "" and n ~= "?") and n or it.name
	end
	local function km(it) return string.format("%.1f", (it.depotM or 0) / 1000) end
	local rows, all = {}, {}
	for i = 1, math.min(#a.items, model.FAR_ROWS) do
		local it = a.items[i]
		local depot = inner.depotName(it)
		local text = T(depot and "BHP_FARDEPOT_NAMED" or #a.items > 1 and "BHP_FARDEPOT_ROW" or "BHP_FARDEPOT_BODY",
			{ line = name(it), km = km(it), depot = depot })
		-- (the single line's sentence without a name has the question, which is
		-- in the text under it, as its second line)
		if not depot then text = text:match("^[^\n]+") or text end
		rows[i] = { text = text, index = i }
		all[i] = text
	end
	local under = {}
	if #a.items > model.FAR_ROWS then under[1] = T("BHP_FARDEPOT_MORE", { n = #a.items - model.FAR_ROWS }) end
	under[#under + 1] = T("BHP_FARDEPOT_ASK")
	-- (a build's lines are made by now, and the failure's dialog may be all
	-- that shows this text: that they have no vehicles is said, of these
	-- lines only, as the near ones' are bought. A line that has vehicles
	-- gets one more: only that purchase was not made)
	under[#under + 1] = T(a.from == "build" and "BHP_FARDEPOT_NOTYET" or "BHP_FARDEPOT_NOTYET_ADD")
	local text = table.concat(under, "\n")
	return { title = T("BHP_FARDEPOT_TITLE"), rows = rows, show = T("BHP_FARDEPOT_SHOW"), scale = m.fontScale,
		text = text, full = table.concat(all, "\n") .. "\n" .. text,
		ok = T("BHP_FARDEPOT_OK"), cancel = T("BHP_REPLACE_CANCEL") }
end

-- How far the camera goes beside a depot, so the depot is not under the
-- planner (spec 11.91 3): the ground between the screen's middle and the free
-- point beside the planner (geometry.besideRect), read on the screen as it is
-- now, as the camera keeps its height and angles (on uneven ground it is a
-- little off). planner(): the planner's rectangle in screen px. nil and why:
-- the depot goes to the middle ("unread", with what the read said: a failure).
function inner.besidePlanner(m, planner)
	local rect, whyR = planner()
	if not rect then return nil, "unread", whyR end
	local view, whyV = read.cameraView()
	if not view then return nil, "unread", whyV end
	local to, why = geometry.besideRect(rect, view, type(m.resize) == "table" and m.resize.uiScale or nil)
	if not to then return nil, why end
	local x0, y0 = read.groundAt(view.w / 2, view.h / 2)
	local x1, y1 = nil, nil
	if x0 then x1, y1 = read.groundAt(to.x, to.y) else y1 = y0 end
	if not x1 then
		if y1 == "nohit" then return nil, "nohit" end
		return nil, "unread", y1
	end
	local dx, dy = x1 - x0, y1 - y0
	-- (near the horizon a few px are a long way: the depot would be out of
	-- sight)
	if dx * dx + dy * dy > (2 * view.z) ^ 2 then return nil, "toofar" end
	return { side = to.side, px = to.x, py = to.y, dx = dx, dy = dy }
end

-- "Show depot" of row index of the question about a far depot (spec 11.91):
-- the game's camera goes to that depot, once a press. The question, what
-- waits for its answer and the planner's map stay as they are.
-- m.farAsk.shownDepot keeps what was done for the e2e's state: { depot, at,
-- camera, shifted (besidePlanner's, false: none), why (none, for this) }.
-- Returns whether the camera was moved, and why not.
function model.showFarDepot(m, index, planner)
	local a = type(m) == "table" and m.farAsk or nil
	if not a then return false, "none" end
	local it = type(index) == "number" and index <= model.FAR_ROWS and a.items[index] or nil
	if not it then return false, "noitem" end
	local function warn(key, msg, got)
		read.log("fardepotshow:" .. key, msg, "warn", { what = "showing a far depot", depot = it.depot, line = it.line,
			got = tostring(got) })
	end
	if not read.isDepot(it.depot) then return false, "gone" end
	local x, y = read.depotCenter(it.depot)
	if not x then
		warn("place", "the far depot is not shown: its place does not read", x)
		return false, "noplace"
	end
	local ok, shift, why, got = pcall(inner.besidePlanner, m, planner)
	if not ok then shift, why, got = nil, "unread", shift end
	if why == "unread" then
		warn("shift", "the far depot is shown in the screen's middle, also under the planner: the screen does not read: "
			.. tostring(got), got)
	end
	local cam = read.moveCamera(x - (shift and shift.dx or 0), y - (shift and shift.dy or 0))
	if cam.error then warn("camera", "the camera did not go to the far depot: " .. tostring(cam.error), cam.error) end
	a.shownDepot = { depot = it.depot, at = { x = x, y = y }, camera = cam, shifted = shift or false, why = why }
	pcall(trace.add, "buy.farDepotShow", { depot = it.depot, line = it.line, shifted = shift ~= nil, why = why,
		error = cam.error }, { level = "info" })
	if cam.error then return false, "error" end
	return true
end

-- A question that could not be shown, in the failure's dialog: its own
-- title and text.
function inner.sayNoFarDialog(m, d)
	model.say(m, d.text, "lines", "fail")
	m.dialog.title = d.title
end

-- The vehicles a build held back (game_build's result.held) wait for the
-- player's answer; yes buys them all, at the depots found then.
-- plans: the planned ways of the groups among them whose switch between buses
-- and trams goes on with the answer (spec 11.87).
function model.holdBuild(m, buildMod, held, refresh, plans)
	local items, record = {}, {}
	for i, o in ipairs(held) do
		items[i] = { line = o.line, depot = o.at.depot, depotM = o.at.depotM, group = o.g.id, name = o.name, n = o.want }
		record[i] = { line = o.line, depot = o.at.depot, depotM = o.at.depotM, far = true, group = o.g.id, k = o.k, n = o.want }
	end
	m.lastBuy.held = record
	model.askFar(m, "build", items, function(yes, d, answer)
		if type(m.lastBuy) == "table" and m.lastBuy.held == record then m.lastBuy.heldAnswer = answer end
		if not yes then
			local text = model.dropHeld(m, buildMod, held)
			if d then
				d.text = text and d.text .. "\n" .. text or d.text
				inner.sayNoFarDialog(m, d)
			elseif text then
				model.say(m, text, "lines", "partial")
			end
			return refresh()
		end
		model.buyHeld(m, buildMod, held, refresh, plans)
	end, function() model.dropHeld(m, buildMod, held) end)
end

-- The held lines not bought for: the switches between buses and trams among
-- them stop where they are (spec 11.87 7, 9). Returns what to tell of them.
function model.dropHeld(m, buildMod, held)
	local waits = false
	for _, o in ipairs(held) do waits = waits or o.run ~= nil end
	if not waits then return nil end
	local text = nil
	buildMod.buyHeld(held, {}, function(result) text = model.switchText(m, result) end, true)
	return text
end

function model.buyHeld(m, buildMod, held, refresh, plans)
	m.busy, model.running = true, true
	-- (the build's own record, the new ones behind; another since: a new one)
	local rec = type(m.lastBuy) == "table" and m.lastBuy.action == "build" and m.lastBuy or { action = "build", items = {} }
	m.lastBuy = rec
	-- the cost goes on the build's button with the build's (until an edit
	-- took that away)
	local built, moneyBefore = m.built, read.balance()
	local function finish(result)
		m.busy, model.running = false, false
		if result.buyError then
			rec.items[#rec.items + 1] = model.buyRecord(nil, nil, nil, false, "error", { error = result.buyError })
		end
		local moneyAfter = read.balance()
		if built and m.built == built and built.cost and moneyBefore then
			built.cost = moneyAfter and built.cost + math.max(0, moneyBefore - moneyAfter) or nil
		end
		local trams = result.boughtTrams
		local buses = result.bought - trams
		local text, failed = nil, false
		if buses > 0 then text = join(text, T("BHP_BUILT_BUSES", { n = buses })) end
		if trams > 0 then text = join(text, T("BHP_BUILT_TRAMS", { n = trams })) end
		if result.reason then
			text = join(text, T("BHP_WHY_" .. result.reason:match("^[^:]+"):upper(), { n = result.missingBuses }))
			failed = true
		end
		if result.tramReason then
			text = join(text, T("BHP_WHY_" .. result.tramReason:upper(), { n = result.missingTrams }))
			failed = true
		end
		local switchText = model.switchText(m, result)
		if switchText then
			text = join(text, switchText)
			failed = true
		end
		if result.made then
			-- (with the ways the build's own end left to be set against)
			local all = {}
			for gid, p in pairs(type(m.wayCheck) == "table" and m.wayCheck.plans or {}) do all[gid] = p end
			for _, d in ipairs(result.made) do all[d.group] = plans and plans[d.group] or nil end
			model.afterMade(m, result.made, all, buildMod.renamed)
			-- (built now: no step back to a plan from before it)
			planMod.clearHistory(m.history)
			if m.live then m.live.lineStops = {} end
			model.save(m)
		end
		model.say(m, text, "lines", failed and (result.bought + (result.sold or 0) > 0 and "partial" or "fail") or "done")
		pcall(trace.add, "buy.held", { lines = #held, bought = result.bought, boughtTrams = trams,
			missingBuses = result.missingBuses, missingTrams = result.missingTrams, reason = result.reason,
			tramReason = result.tramReason, buyError = result.buyError }, { level = "info" })
		model.refreshConsists(m, true)
		refresh()
	end
	buildMod.buyHeld(held, {
		noteBuy = function(g, k, row, ok, why, info)
			rec.items[#rec.items + 1] = model.buyRecord(g, k, row, ok, why, info)
			model.ownVehicles(m, type(info) == "table" and info.line or nil)
		end,
		noteSell = function(line) model.ownVehicles(m, line) end,
		progress = function(key, values, g)
			model.say(m, T(key, values), "lines", "progress")
			if g and m.progress then m.progress.text = model.groupSentence(m, key, g, nil, true, "name") end
			refresh()
		end,
	}, finish)
end

------------------------------------------------------------------------
-- buses and trams switched on running lines: asked before the build (spec
-- 11.87; kindswitch.lua, game_build's settle)
------------------------------------------------------------------------

-- Whether a question waits for the player's answer: no build, no purchase and
-- no reading of the lines begins meanwhile (what it holds would be lost).
function model.asking(m)
	return m.farAsk ~= nil or m.switchAsk ~= nil
end

-- The groups the build would switch, in the list's order: { {g, w
-- (kindswitch.work's)} }. guard: kindswitch.guard's.
function model.switchWorks(m, guard)
	local out, protected = {}, guard()
	for _, g in ipairs(m.state.groups) do
		if planMod.buildable(m.state, g) and planMod.status(m.state, g) == "changed" and not model.buildBlock(m, g) then
			local w = kindswitch.work(m.state, g, protected)
			if w then out[#out + 1] = { g = g, w = w } end
		end
	end
	return out
end

-- What the question was asked about, as a text: the whole plan, the consists
-- and the vehicles. Another at the answer: not gone on with.
local function switchPrint(m, works)
	local parts = {}
	for _, g in ipairs(m.state.groups) do
		parts[#parts + 1] = table.concat({ tostring(g.id), planMod.status(m.state, g), planMod.signature(m.state, g),
			planMod.routeKey(g), tostring(planMod.groupName(g)) }, "|")
	end
	for _, kind in ipairs({ "bus", "tram" }) do
		local row = model.chosen(m, kind)
		parts[#parts + 1] = kind .. "=" .. tostring(consistMod.mark(row))
	end
	for _, x in ipairs(works) do parts[#parts + 1] = kindswitch.print(x.w) end
	return table.concat(parts, "\n")
end

-- Whether buses can run line as the game has it: nil, "stop" (a stop of it
-- takes no bus) or "leg" (no way between two stops through its waypoints).
-- What does not read is no refusal: the chain stops by itself where the game
-- does not take a bus, with the trams still there. Main thread.
function model.busesBlocked(line)
	local stops = read.lineStops and read.lineStops(line) or nil
	local nodes = read.lineNodes and read.lineNodes(line) or nil
	local unread = nil
	if type(stops) == "table" and #stops > 1 then
		local ents, legs = {}, {}
		for i, st in ipairs(stops) do
			ents[i], legs[i] = st.group, {}
			local ok, modes = pcall(read.stopModes, st.group, st.station, st.terminal)
			if ok and type(modes) == "table" and modes.bus == false then return "stop" end
		end
		local got = model.gameLineLegs({ legs = legs }, stops, nodes, ents, "BUS")
		unread = got.why
		for _, x in ipairs(got.missed) do
			if x.why == "noWay" then return "leg" end
			unread = unread or x.why
		end
	else
		unread = "noStops"
	end
	if unread then
		read.log("switch:buses:" .. tostring(line), "whether buses can run a tram line was not read (" .. tostring(unread)
			.. "), switched all the same", "warn", { what = "model.busesBlocked", line = line, got = tostring(unread) })
	end
	return nil
end

-- Whether 標準 could be built for a tram line as it is: the game's search has
-- a way on the track for each leg (as model.vanillaBlocked asks it).
function model.standardOn(m, line)
	if not m.vanillaOn then return false end
	local stops = read.lineStops(line)
	local ents = {}
	for i, st in ipairs(type(stops) == "table" and stops or {}) do ents[i] = st.group end
	if #ents < 2 then return false end
	for _, lg in ipairs(model.searchLine("tram", ents, #ents, line).legs) do
		if lg.source ~= "vanilla" then return false end
	end
	return true
end

-- Why group g cannot be switched (w: kindswitch.work's), as the dialog says
-- it; nil when it can. Asked before anything is changed. Main thread.
function model.switchRefusal(m, buildMod, g, w)
	if w.unread then return T("BHP_SWITCH_UNREAD") end
	if w.to == "tram" and not g.noHub then
		local hub = model.hub(m)
		if buildMod.hubRefusesTrams and buildMod.hubRefusesTrams(hub) then
			return model.hubTrackText(m, { ok = false, why = hub.tramNoRebuild and "norebuild" or "noparam" })
		end
	end
	-- (nothing to buy: what is left is to sell, or to write the line)
	if w.buy == 0 then return nil end
	if not model.chosen(m, w.to) then return emptyText(w.to) end
	local okD, depots = pcall(function()
		local x, y = model.addPlace(m)
		return read.nearestDepots(x, y)
	end)
	if okD and type(depots) == "table" and not depots[w.to] then
		return T(w.to == "tram" and "BHP_SWITCH_NODEPOT_TRAM" or "BHP_SWITCH_NODEPOT_BUS")
	end
	if w.to == "tram" then return nil end
	for _, it in ipairs(w.lines) do
		local why = it.line ~= nil and it.need > 0 and model.busesBlocked(it.line) or nil
		if why == "stop" then return T("BHP_SWITCH_STOP_TRAMONLY") end
		if why == "leg" then
			-- (its lines were the buses' when it stopped half way to trams)
			local halfway = g.switch ~= nil and not planMod.tramLines(g)
			if halfway or not model.standardOn(m, it.line) then return T("BHP_SWITCH_LEG_GOON") end
			return T("BHP_SWITCH_LEG_STD")
		end
	end
	return nil
end

-- Whether the buses still there cannot run g's line once it is the trams': a
-- tram-only stop comes in, or its way runs on a street with no lane for them.
function model.switchStrands(m, g)
	if planMod.hasTramOnly(m.state, g) then return true end
	for k = 1, planMod.lineCount(g.kind) do
		for _, lg in pairs(model.lineTramLegs(m, g, k)) do
			for _, id in ipairs(type(lg.w) == "table" and lg.w.edges or {}) do
				local e = m.streetById and m.streetById[id]
				if e and e.road == false then return true end
			end
		end
	end
	return false
end

-- Why g's lines cannot be written for trams yet, asked once the track is laid
-- (spec 11.87 5): "nowire", "notrack", "noway"; nil when they can. buys: trams
-- are to be bought.
function model.switchGate(m, g, buys)
	if buys and model.wireBlock(m, g) then return "nowire" end
	if model.standardTram(g) then return nil end
	local wire = model.consistWire(m)
	local failedBy = m.trackRun and m.trackRun.failedBy or {}
	local function bare(e)
		if not failedBy[track.pairKey(e.node0, e.node1)] then return false end
		-- (one that has track and was only to get the catenary stops no tram
		-- that runs without it)
		return wire or not track.satisfies(e.track or "none", "plain")
	end
	local tg = model.track(m).groups[g.id]
	for _, e in ipairs(tg and tg.streets or {}) do if bare(e) then return "notrack" end end
	local plan = m.vanillaOn and model.tramPlan(m, g) or nil
	for _, l in ipairs(plan and plan.lines or {}) do
		for _, lg in ipairs(l.vl.legs) do
			if lg.source == "none" then return "noway" end
			for _, id in ipairs(plan.streets(lg)) do
				local e = m.streetById and m.streetById[id]
				if e and bare(e) then return "notrack" end
			end
		end
	end
	return nil
end

-- Whether works buy trams in a town that has no tram depot now: true, false
-- (also when none are bought), nil when it is not known, told in one line. The
-- depots are read anew, as one may have been built or pulled down since the
-- last reading, and are not kept (m.depots goes by its own reading). Main
-- thread.
function model.noTownDepot(m, works)
	local buys = false
	for _, x in ipairs(works) do buys = buys or (x.w.to == "tram" and x.w.buy > 0) end
	if not buys then return false end
	local ok, has, why, depot = pcall(read.townHasTramDepot, m.snap and m.snap.shape)
	if ok and has ~= nil then return not has end
	why = tostring(ok and why or has)
	read.log("switchtowndepot", "whether the town has a tram depot was not read (" .. why
		.. "), the switch is asked about without a warning", "warn", { what = "model.noTownDepot", town = m.town, depot = depot,
		got = why })
	return nil
end

-- What the question says of works (model.switchWorks): { title, text, ok,
-- cancel, warn (nil: none), noTownDepot (model.noTownDepot's) }. A row a
-- group, SWITCH_ROWS at most, as the far depot's.
model.SWITCH_ROWS = 5
function model.switchDialog(m, works)
	local lines, more = {}, 0
	local buy, sold, strands = 0, 0, false
	local consists = {}
	for _, x in ipairs(works) do
		local g, w = x.g, x.w
		if w.buy + w.sell > 0 then
			if #lines < model.SWITCH_ROWS then
				local key = (w.buy == 0 and "SELL_" .. w.from) or (w.sell == 0 and "BUY_" .. w.to) or w.to
				lines[#lines + 1] = T("BHP_SWITCH_ROW_" .. key:upper(), { group = planMod.groupName(g), sell = w.sell,
					buy = w.buy })
			else
				more = more + 1
			end
			if w.buy > 0 then
				local row = model.chosen(m, w.to)
				consists[w.to] = row
				buy = buy and type(row.price) == "number" and buy + w.buy * row.price or nil
			end
			local values = {}
			for _, line in ipairs(w.sell > 0 and g.lines or {}) do
				for _, v in ipairs(read.lineVehicles(line)) do values[v.entity] = v.value end
			end
			for _, it in ipairs(w.lines) do
				for _, v in ipairs(it.sell) do sold = sold and values[v] and sold + values[v] or nil end
			end
			strands = strands or (w.to == "tram" and w.sell > 0 and model.switchStrands(m, g))
		end
	end
	if more > 0 then lines[#lines + 1] = T("BHP_SWITCH_MORE", { n = more }) end
	for _, kind in ipairs({ "bus", "tram" }) do
		if consists[kind] then lines[#lines + 1] = T("BHP_SWITCH_CONSIST", { consist = consists[kind].label }) end
	end
	-- (as the replace's: with a value not read, what is bought alone)
	if buy and sold then lines[#lines + 1] = T("BHP_SWITCH_DIFF", { cost = present.money(buy - sold) })
	elseif next(consists) ~= nil then
		lines[#lines + 1] = T("BHP_SWITCH_COST", { cost = buy and present.money(buy) or "?" })
	end
	if consists.tram then lines[#lines + 1] = T("BHP_SWITCH_TRACK") end
	if strands then lines[#lines + 1] = T("BHP_SWITCH_NORUN") end
	-- (the track is paid for before a tram is bought: spec 11.92)
	local noDepot = model.noTownDepot(m, works)
	return { title = T("BHP_SWITCH_TITLE"), text = table.concat(lines, "\n"), ok = T("BHP_SWITCH_OK"),
		cancel = T("BHP_REPLACE_CANCEL"), noTownDepot = noDepot, warn = noDepot and T("BHP_SWITCH_NOTOWNDEPOT") or nil }
end

-- d: the question's (model.switchDialog), nil when it was not asked.
local function switchTrace(answer, works, d)
	local groups, lines = {}, {}
	for i, x in ipairs(works) do
		groups[i] = x.g.id
		lines[i] = kindswitch.print(x.w)
	end
	pcall(trace.add, "build.switchAsk", { answer = answer, groups = groups, work = lines,
		noTownDepot = d and d.noTownDepot }, { level = "info" })
end

-- Before a build, the switch between buses and trams of its groups: "refused"
-- (one of them cannot be: nothing is built, base's dialog says why), "asked"
-- (m.switchAsk waits: ui.lua puts it to the player, model.switchAnswer), or
-- nil and what is agreed to of the groups to switch ({ [gid] = { sell = { [v] =
-- true }, guard } }), with nothing to buy or to sell in them.
function model.askSwitch(m, buildMod, refresh, opts)
	local guard = kindswitch.guard()
	local works = model.switchWorks(m, guard)
	local set, any, whys = {}, false, {}
	for _, x in ipairs(works) do
		local sell = {}
		for _, it in ipairs(x.w.lines) do for _, v in ipairs(it.sell) do sell[v] = true end end
		set[x.g.id] = { sell = sell, guard = guard }
		any = any or x.w.buy + x.w.sell > 0
		local why = model.switchRefusal(m, buildMod, x.g, x.w)
		if why then whys[#whys + 1] = T("BHP_SWITCH_WHY", { group = planMod.groupName(x.g), why = why }) end
	end
	if #whys > 0 then
		switchTrace("refused", works)
		local more = #whys - model.SWITCH_ROWS
		for i = #whys, model.SWITCH_ROWS + 1, -1 do whys[i] = nil end
		if more > 0 then whys[#whys + 1] = T("BHP_SWITCH_MORE", { n = more }) end
		model.say(m, table.concat(whys, "\n"), "lines", "fail")
		if refresh then refresh() end
		return "refused"
	end
	if not any then return nil, set end
	local print = switchPrint(m, works)
	local dialog = model.switchDialog(m, works)
	m.switchAsk = { works = works, dialog = dialog, go = function(yes, told)
		if yes then
			local now = model.switchWorks(m, guard)
			if switchPrint(m, now) == print then
				model.build(m, buildMod, refresh, { skipFirst = type(opts) == "table" and opts.skipFirst, switching = set })
			else
				switchTrace("changed", now, dialog)
				model.say(m, T("BHP_SWITCH_CHANGED"), "lines", "fail")
			end
		elseif told then
			model.say(m, told, "lines", "fail")
		end
		if refresh then refresh() end
	end }
	switchTrace("asked", works, dialog)
	if refresh then refresh() end
	return "asked"
end

-- The answer: as model.farAnswer's. Once: false when nothing waits.
function model.switchAnswer(m, answer, err)
	local a = type(m) == "table" and m.switchAsk or nil
	if not a then return false end
	if answer == "yes" and model.isBusy(m) then answer = "busy" end
	m.switchAsk = nil
	switchTrace(answer, a.works, a.dialog)
	if answer == "nodialog" or answer == "busy" then
		read.log("switchask:" .. answer .. ":" .. tostring(err), "the switch between buses and trams was not agreed to, nothing built: "
			.. (answer == "busy" and "a build or a purchase runs" or ("the dialog was not shown: " .. tostring(err))), "warn",
			{ what = "asking about a switch between buses and trams", n = #a.works, group = a.works[1] and a.works[1].g.id,
			got = tostring(err or answer) })
	end
	if answer == "closed" then return true end
	a.go(answer == "yes", answer == "nodialog" and T("BHP_SWITCH_NODIALOG") or nil)
	return true
end

-- What a build tells of its switches (game_build's result.switches), nil with
-- nothing to tell. The lines of the last build stay for the e2e (m.switchRun).
function model.switchText(m, result)
	local text, keep, unsold, stuck = nil, false, 0, 0
	m.switchRun = m.switchRun or {}
	for _, e in ipairs(result.switches or {}) do
		m.switchRun[#m.switchRun + 1] = e
		local why = { [e.why or ""] = true }
		for _, l in ipairs(e.lines) do why[l.why or ""] = true end
		if e.stopped and e.why ~= "unsold" then
			keep = true
			-- (not of a line whose vehicles never read, "0/0", nor where the ones
			-- told of below are all that is left)
			if e.n > 0 and e.why ~= "late" then
				text = join(text, T("BHP_SWITCH_STOPPED", { group = e.name, done = e.done, n = e.n }))
			end
		end
		if e.refused then text = join(text, T("BHP_VMENU_SELL_FAILED", { group = e.name })) end
		if why.nodepot then
			text = join(text, T(e.to == "tram" and "BHP_SWITCH_NOLINK_TRAM" or "BHP_SWITCH_NOLINK_BUS"))
		end
		if why.nowire then text = join(text, T("BHP_WHY_NOWIRE", { group = e.name })) end
		if why.noway then text = join(text, T("BHP_TRAM_NOPATH", { n = #e.lines })) end
		if why.move then text = join(text, T("BHP_VMENU_SEND_FAILED", { group = e.name })) end
		if why.changed then text = join(text, T("BHP_SWITCH_CHANGED")) end
		if why.last then text = join(text, T("BHP_SWITCH_LAST", { group = e.name })) end
		if why.unread then
			text = join(text, T("BHP_SWITCH_WHY", { group = e.name, why = T("BHP_SWITCH_UNREAD") }))
		end
		if e.stopped and e.late > 0 then text = join(text, T("BHP_SWITCH_LATE", { group = e.name, n = e.late })) end
		unsold, stuck = unsold + e.unsold, stuck + e.stuck
	end
	if stuck > 0 then text = join(text, T("BHP_SWITCH_INDEPOT", { n = stuck })) end
	if unsold > 0 then text = join(text, T("BHP_SWITCH_UNSOLD", { n = unsold })) end
	if keep then text = join(text, T("BHP_SWITCH_KEEP")) end
	return text
end

-- "1 編成増やす" on line k of a group with lines (spec 3.7): for a tram
-- group first its track (model.tramPrep: the hub's, the track to the
-- depot and to turn back, the catenary a consist needs), then one vehicle
-- of the consist chosen. No Undo.
function model.addConsist(m, buildMod, gid, k, refresh)
	model.settleName(m)
	local g = planMod.group(m.state, gid)
	if not g or model.isBusy(m) or model.asking(m) then return false end
	local r = model.lineRows(m, g)[k]
	if not r or r.add.disabled then return false end
	local kind = planMod.mode(g)
	if kind == "tram" then
		model.tramPrep(m, buildMod, g, k, "add", nil, refresh, function(before, wire, row, layFailed)
			model.buyOne(m, buildMod, g, k, refresh, before, wire, row, layFailed)
		end)
		return true
	end
	model.buyOne(m, buildMod, g, k, refresh, nil)
	return true
end

-- What + and 入れ替え do on a tram line before they buy (spec 3.7, 5.6,
-- 11.12), in this order: the hub's station gets tram track (a bus station
-- without it, game_build.hubTrack; with it but no catenary, for a consist
-- that needs the catenary: model.hubUpgrade); then the ways to the depot
-- and to turn back with no track are laid, and for such a consist the
-- catenary is put on line k's streets and those ways where track has none
-- (model.trackJobs' wireLine). When the hub cannot be given it (or keeps
-- its track without the catenary such a consist needs: model.hubNoWire),
-- or a street is left without the track or catenary such a consist needs,
-- or a leg of the line has no way the base game's TRAM search found (its
-- streets cannot be told), nothing is bought: what was laid is paid, the
-- streets left are red (model.trackDone) and a second press goes on from
-- there.
--   action: "add" or "replace" (state.lastBuy.action); dialog: what the
--   replace dialog showed (kept in lastBuy); cont(before, wire, row): goes
--   on with the sentences of what was laid (nil when none), for such a
--   consist { laid, failed, noWay } (state.lastBuy.wire), and the consist
--   chosen at the press: the one bought, also when a reading of the lists
--   while the track was laid chose another (the player cannot meanwhile):
--   the track was laid for that one
function model.tramPrep(m, buildMod, g, k, action, dialog, refresh, cont)
	m.year = read.year()
	local wire = model.consistWire(m)
	local row = model.chosen(m, "tram")
	-- not bought: the reason, and the purchase recorded (why "nowire", or
	-- "hubtrack" when the hub's track for a bus station without it failed)
	local function stop(text, w, why)
		m.busy, model.running = false, false
		m.lastBuy = { action = action, items = { model.buyRecord(g, k, row, false, why or "nowire",
			{ line = g.lines and g.lines[k] }) }, wire = w, dialog = dialog }
		model.say(m, text, "lines", "fail")
		return refresh()
	end
	-- an error while working the track out (not the game's refusal): not
	-- busy any more, the error in lastBuy (model.buyFailed)
	local function guarded(fn, ...)
		local ok, err = pcall(fn, ...)
		if not ok then
			model.buyFailed(m, g, k, row, action, err)
			pcall(refresh)
		end
	end
	local function lay(before)
		if model.refreshDepots(m) then model.reloadStreets(m, "depots") end
		-- with no consist that needs the catenary: nothing to lay is on at
		-- once (no read of the streets). With one, the jobs always tell:
		-- after the hub's rebuild or new depots the streets were read again
		-- and the line's ways are not asked yet (model.routeInfo pending),
		-- so model.wireStreets would count none
		local tg = model.track(m).groups[g.id]
		local need = wire or #(tg and tg.extra or {}) > 0
		if not (buildMod.layAll and need) then return cont(before, wire and { laid = 0, failed = 0, noWay = 0 } or nil, row) end
		m.busy, model.running = true, true
		local hub = model.hub(m)
		local last
		local function jobs()
			local ok, j = pcall(model.trackJobs, m, hub.group, { gid = g.id, extrasOnly = true, wireLine = wire and k or nil })
			if ok then
				last = j
				return j
			end
			read.log("addjobs:" .. tostring(j), "track for + not worked out: " .. tostring(j))
			-- (not known: as a leg with no way, nothing that needs it bought)
			last = { wireGap = 1 }
			return { want = model.trackWanted(m), lay = {}, laid = {}, noWay = 0 }
		end
		return buildMod.layAll(jobs,
			function(i, n)
				model.say(m, T("BHP_PROGRESS_TRACK", { i = i, n = n }), "lines", "progress")
				refresh()
			end, function(sum)
				m.busy, model.running = false, false
				guarded(function()
					model.trackDone(m, sum)
					local text = join(before, model.trackText(sum))
					local gap = wire and last and last.wireGap or 0
					local w = wire and { laid = sum.wired or 0, failed = #sum.failed, noWay = gap } or nil
					-- a street left without what the consist needs, or a leg
					-- whose streets are not known: not bought (money spent on
					-- trams that cannot run, 11.11)
					if wire and (#sum.failed > 0 or gap > 0) then
						return stop(join(text, T("BHP_WHY_NOWIRE", { group = planMod.groupName(g) })), w)
					end
					-- (laid with streets failed, bought all the same: the
					-- press's answer is partial, as a build's)
					cont(text, w, row, #sum.failed > 0)
				end)
			end)
	end
	-- (a group whose line starts at its own stop does not run from it,
	-- nor one that does not stop at the hub: BHP-28)
	local atHub = not g.start and not g.noHub
	-- a station that keeps its track without the catenary such a consist
	-- needs (cannot be rebuilt): not bought, as a failed rebuild
	local hubNow = model.hub(m)
	if atHub and wire and model.hubNoWire(m) and hubNow.tramUpgrade ~= true then
		return stop(T("BHP_HUB_NOWIRE", { name = hubNow.name }), { laid = 0, failed = 0, noWay = 0, hubFailed = true })
	end
	local hubWant = model.hubNoTram(m) and model.trackWanted(m) or model.hubUpgrade(m)
	if buildMod.hubTrack and hubWant and atHub then
		local upgrade = not model.hubNoTram(m)
		m.busy, model.running = true, true
		model.say(m, T("BHP_PROGRESS_HUBTRACK", { name = hubNow.name }), "lines", "progress")
		refresh()
		buildMod.hubTrack(hubNow.candId, hubWant, function(ok, why, cost)
			m.busy, model.running = false, false
			guarded(function()
				local res = { ok = ok, why = why, cost = cost, want = hubWant, upgrade = upgrade or nil }
				model.hubTrackDone(m, res)
				local text = model.hubTrackText(m, res)
				if not ok then
					-- the catenary a consist needs could not be added there:
					-- not bought, as a street left without it; a bus station
					-- left without track takes no trams (state.lastBuy tells
					-- it to the e2e as the press's own record)
					if upgrade then return stop(text, { laid = 0, failed = 0, noWay = 0, hubFailed = true }) end
					return stop(text, wire and { laid = 0, failed = 0, noWay = 0, hubFailed = true } or nil, "hubtrack")
				end
				-- the station's own streets are new ones now
				if why == nil then model.reloadStreets(m, "hubtrack") end
				lay(text)
			end)
		end)
		return
	end
	guarded(lay, nil)
end

-- The buying half of "1 編成増やす": one vehicle of the consist chosen on
-- line k, bought at the group's own first stop as the build buys them.
-- before is the track's sentence (nil when none was laid), put in front of
-- the message; wire: model.tramPrep's { laid, failed, noWay }
-- (state.lastBuy.wire); row: the consist chosen at the press (tramPrep's),
-- bought although a reading of the lists meanwhile chose another (the player
-- cannot while it runs): the track was laid for it (spec 3.7). nil: the one chosen now.
-- layFailed: the track before it left some street without (bought all
-- the same): a bought one is "partial", shown in the failures' dialog.
-- agreed: build.depotCheck's answer the player said yes to (spec 11.83);
-- nil: the depot is looked for here, after the track (which may have joined
-- a nearer one to the line), and a far one is asked about first.
function model.buyOne(m, buildMod, g, k, refresh, before, wire, row, layFailed, agreed)
	local function say(text, sayKind)
		model.say(m, join(before, text), "lines", sayKind)
	end
	local kind = planMod.mode(g)
	row = row or model.chosen(m, kind)
	local line = g.lines and g.lines[k]
	if not row or not line then
		say(model.consistText(m, kind), "fail")
		return refresh()
	end
	-- nothing is added to a line a monorail runs on (model.lineRows'
	-- "empty"), whoever asks. The line and the lists read
	-- now: one bought while the track was laid is one running, no reason
	if model.noneRuns(m, kind) and #read.lineVehicles(line) > 0 then
		model.refreshConsists(m, true)
		if model.noneRuns(m, kind) then
			say(emptyText(kind), "fail")
			return refresh()
		end
	end
	local at = model.lineStart(m, g)
	local depot = agreed or (buildMod.depotCheck and buildMod.depotCheck(kind, line, at.x, at.y)) or nil
	if depot and depot.far and not model.farOk(m, line, depot.depot) then
		-- not bought (yet): state.lastBuy says why ("asked", then the answer)
		local rec = model.buyRecord(g, k, row, false, "asked", { line = line, depot = depot.depot, depotM = depot.depotM, far = true })
		m.lastBuy = { action = "add", items = { rec }, wire = wire }
		-- (the track's progress is over; what was laid is told once)
		if m.messageKind == "progress" then model.say(m, before, "lines", "done") end
		model.askFar(m, "add", { { line = line, depot = depot.depot, depotM = depot.depotM, group = g.id,
			name = planMod.groupName(g), n = 1 } }, function(yes, d, answer)
			if yes then return model.buyOne(m, buildMod, g, k, refresh, before, wire, row, layFailed, depot) end
			rec.why = answer
			if d then
				inner.sayNoFarDialog(m, { title = d.title, text = join(before, d.text) })
			elseif before then
				model.say(m, before, "lines", layFailed and "partial" or "done")
			end
			refresh()
		end)
		return refresh()
	end
	m.busy, model.running = true, true
	-- answered: the game's answer came (also when it came at once, inside
	-- buyConsist), so an error after it is not the purchase's
	local answered = false
	local okB, errB = pcall(buildMod.buyConsist, kind, line, row, 0, at.x, at.y, function(ok, why, info)
		answered = true
		m.busy, model.running = false, false
		model.ownVehicles(m, line)
		local okCb, err = pcall(function()
			m.lastBuy = { action = "add", items = { model.buyRecord(g, k, row, ok, why, info) }, wire = wire }
			if ok then
				say(T(kind == "tram" and "BHP_DID_ADD_TRAM" or "BHP_DID_ADD_BUS", { group = planMod.groupName(g) }), layFailed and "partial" or "done")
			else
				say(T("BHP_WHY_" .. buildMod.buyReason(kind, why):upper(), { n = 1 }), "fail")
			end
			model.refreshConsists(m, true)
		end)
		if not okCb then model.buyFailed(m, g, k, row, "add", err) end
		pcall(refresh)
	end, nil, depot)
	if not okB and not answered then
		model.buyFailed(m, g, k, row, "add", errB)
		pcall(refresh)
	end
end

-- A purchase or replacement that stopped on an error (not the game's
-- refusal): not busy any more, the error in state.lastBuy, the message.
function model.buyFailed(m, g, k, row, action, err)
	m.busy, model.running = false, false
	read.log("buyfail:" .. tostring(err), action .. " stopped on an error: " .. tostring(err))
	local rec = model.buyRecord(g, k, row, false, "error", { error = tostring(err) })
	if type(m.lastBuy) == "table" and m.lastBuy.action == action and type(m.lastBuy.items) == "table" then
		table.insert(m.lastBuy.items, rec)
	else
		m.lastBuy = { action = action, items = { rec } }
	end
	model.say(m, T("BHP_BUY_ERROR"), "lines", "fail")
end

-- Whether the consist chosen (row) is another than the dialog told of.
local function changedSince(dialog, row)
	if type(dialog) ~= "table" or dialog.consist == nil then return false end
	return dialog.consist ~= (row and row.key) or (dialog.mark ~= nil and dialog.mark ~= consistMod.mark(row))
end

-- "入れ替える" in the replace dialog for line k (spec 3.7): each vehicle of
-- the line whose consist is not the one chosen (and, with the lifespan
-- shown, each of that consist past its lifespan: consist.toReplace, as
-- lineRows chose them), one after the other, with
-- the base game's replace; the first one the game refuses stops it
-- (BHP_REPLACE_PARTIAL). No Undo. dialog: what the dialog showed
-- (model.replaceDialog's, state.lastBuy.dialog): its consist and vehicles
-- are what is replaced, so the player gets what was asked. When the
-- consist chosen is no longer the one shown, nothing is replaced
-- (BHP_REPLACE_CHANGED); of the vehicles shown, those still on the line
-- and still to replace (not of that consist yet, or past its lifespan).
-- false when it cannot start.
function model.replaceLine(m, buildMod, gid, k, refresh, dialog)
	model.settleName(m)
	local g = planMod.group(m.state, gid)
	if not g or model.editBlocked(m) then return false end
	local kind = planMod.mode(g)
	local row = model.chosen(m, kind)
	-- (before the row's own checks: a consist chosen since that the line
	-- runs already, or that needs the catenary, is a change all the same)
	if changedSince(dialog, row) then
		m.lastBuy = { action = "replace", items = {}, dialog = dialog, why = "changed" }
		model.say(m, T("BHP_REPLACE_CHANGED", { group = planMod.groupName(g) }), "lines", "fail")
		return false
	end
	local r = model.lineRows(m, g)[k]
	if not r or r.replace.disabled then return false end
	-- the line's vehicles read now (a click: the main thread), with their
	-- lifespans while the game shows it, chosen as the row chose them
	local aged = model.lifespanOn(m)
	local olds = consistMod.toReplace(read.lineVehicles(r.line, aged), kind, row.key, aged)
	if type(dialog) == "table" and type(dialog.vehicles) == "table" then
		local shown = {}
		for _, e in ipairs(dialog.vehicles) do shown[e] = true end
		local keep = {}
		for _, v in ipairs(olds) do
			if shown[v.entity] then keep[#keep + 1] = v end
		end
		olds = keep
	end
	if #olds == 0 then
		-- the vehicles shown left the line (or run the consist now, and
		-- not past their lifespan)
		if type(dialog) == "table" then
			m.lastBuy = { action = "replace", items = {}, dialog = dialog, why = "none" }
			model.say(m, T("BHP_TIP_REPLACE_NONE"), "lines", "fail")
		end
		return false
	end
	-- a tram line whose consist needs the catenary: its track and the
	-- catenary first (model.tramPrep, as +); none replaced when what it
	-- needs is left. One that runs without it lays nothing, as before
	-- (spec 3.7)
	if kind == "tram" and model.consistWire(m) then
		model.tramPrep(m, buildMod, g, k, "replace", dialog, refresh, function(before, wire)
			model.replaceChain(m, buildMod, g, k, r, row, olds, dialog, refresh, before, wire)
		end)
		return true
	end
	model.replaceChain(m, buildMod, g, k, r, row, olds, dialog, refresh, nil, nil)
	return true
end

-- What the replace dialog of a vehicle row's "この車両を買い替え" says
-- (its right-click menu, spec 11.72): the line row's dialog
-- (model.replaceDialog) for that one vehicle, whatever its consist and
-- age: n 1, the difference its price less what selling it brings (its
-- value as last read), the catenary's line when the consist needs it put
-- up first. nil and why ("noline", "gone": not on line k as last read,
-- "empty": no consist to buy) when there is none.
function model.replaceOneDialog(m, g, k, entity)
	local r = model.lineRows(m, g)[k]
	if not r then return nil, "noline" end
	local v = nil
	for _, x in ipairs(model.liveVehicles(m, g)) do
		if x.entity == entity and x.k == k then v = x end
	end
	if not v then return nil, "gone" end
	local row = model.chosen(m, planMod.mode(g))
	if not row then return nil, "empty" end
	local q = consistMod.quote({ v }, row.price)
	local name = model.lineName(m, r.line) or planMod.groupName(g)
	local cost = q.cost ~= nil and present.money(q.cost) or "?"
	local text = T(q.costKind == "diff" and "BHP_REPLACE_BODY" or "BHP_REPLACE_BODY_NOSELL",
		{ line = name, n = 1, consist = row.label, cost = cost })
	if (r.wire or 0) > 0 then text = text .. "\n" .. T("BHP_REPLACE_WIRE") end
	return { title = T("BHP_REPLACE_TITLE"), text = text, ok = T("BHP_REPLACE_OK"), cancel = T("BHP_REPLACE_CANCEL"),
		n = 1, label = row.label, cost = q.cost, costKind = q.costKind, line = r.line, group = g.id, k = k,
		consist = row.key, mark = consistMod.mark(row), vehicles = { entity }, wire = r.wire or 0, one = true }
end

-- "入れ替える" in the dialog of a vehicle row's "この車両を買い替え" (spec
-- 11.72): that one vehicle replaced with the consist chosen, whatever its
-- consist and age (not consist.toReplace: the player chose this one), as
-- the line row's replace does it (a tram consist that needs the catenary:
-- model.tramPrep first; then model.replaceChain). No Undo, the group not
-- changed. dialog: what the dialog showed (model.replaceOneDialog's);
-- the consist chosen since: nothing replaced (BHP_REPLACE_CHANGED); the
-- vehicle no longer on the line (read now) or of another kind: nothing
-- (state.lastBuy.why "gone" / "kind"). false and why when nothing starts.
function model.replaceOne(m, buildMod, gid, k, entity, refresh, dialog)
	model.settleName(m)
	local g = planMod.group(m.state, gid)
	if not g then return false, "noGroup" end
	if model.editBlocked(m) then return false, "busy" end
	local kind = planMod.mode(g)
	local row = model.chosen(m, kind)
	if changedSince(dialog, row) then
		m.lastBuy = { action = "replace", items = {}, dialog = dialog, why = "changed" }
		model.say(m, T("BHP_REPLACE_CHANGED", { group = planMod.groupName(g) }), "lines", "fail")
		return false, "changed"
	end
	if not row then return false, "empty" end
	local r = model.lineRows(m, g)[k]
	if not r then return false, "noline" end
	local v = nil
	for _, x in ipairs(read.lineVehicles(r.line, model.lifespanOn(m))) do
		if x.entity == entity then v = x end
	end
	local why = (not v and "gone") or (v.kind ~= kind and "kind") or nil
	if why then
		m.lastBuy = { action = "replace", items = {}, dialog = dialog, why = why }
		return false, why
	end
	local failText = T("BHP_VMENU_REPLACE_FAILED", { group = planMod.groupName(g) })
	if kind == "tram" and model.consistWire(m) then
		model.tramPrep(m, buildMod, g, k, "replace", dialog, refresh, function(before, wire)
			model.replaceChain(m, buildMod, g, k, r, row, { v }, dialog, refresh, before, wire, failText)
		end)
		return true
	end
	model.replaceChain(m, buildMod, g, k, r, row, { v }, dialog, refresh, nil, nil, failText)
	return true
end

-- The replacing half of "入れ替える": olds one after the other (see
-- model.replaceLine); before and wire as model.buyOne's. failText: the
-- failure's sentence when none was replaced (nil: BHP_REPLACE_PARTIAL's
-- count, as the line row's; the vehicle row's menu has one vehicle).
function model.replaceChain(m, buildMod, g, k, r, row, olds, dialog, refresh, before, wire, failText)
	local items = {}
	-- targets: of olds, those of another consist and those of the consist
	-- chosen past their lifespan (the e2e reads which were sent)
	local by = consistMod.replaceCounts(olds, row and row.key)
	m.lastBuy = { action = "replace", items = items, dialog = dialog, wire = wire,
		targets = { other = by.other, aged = by.aged } }
	m.busy, model.running = true, true
	local done, i = 0, 0
	local function say(text, kind)
		model.say(m, join(before, text), "lines", kind)
	end
	local function finish(failed, why)
		m.busy, model.running = false, false
		if failed then
			-- none replaced: failed; some: partial
			if why == "nomotor" and done == 0 then
				say(T("BHP_WHY_TRAMNOMOTOR", { n = #olds }), "fail")
			elseif failText and done == 0 then
				say(failText, "fail")
			else
				say(T("BHP_REPLACE_PARTIAL", { group = planMod.groupName(g), done = done, n = #olds }), done > 0 and "partial" or "fail")
			end
		else
			say(T("BHP_DID_REPLACE", { group = planMod.groupName(g), n = done }), "done")
		end
		model.refreshConsists(m, true)
		refresh()
	end
	local nextOne
	-- an error in a step (not the game's refusal) ends the chain: not busy,
	-- the error in lastBuy
	local function guarded(fn, ...)
		local ok, err = pcall(fn, ...)
		if not ok then
			model.buyFailed(m, g, k, row, "replace", err)
			pcall(refresh)
		end
	end
	nextOne = function()
		i = i + 1
		local v = olds[i]
		if not v then return finish(false) end
		model.say(m, T("BHP_PROGRESS_REPLACE", { i = i, n = #olds }), "lines", "progress")
		refresh()
		buildMod.replaceVehicle(v.entity, row, function(ok, why, info)
			guarded(function()
				local rec = model.buyRecord(g, k, row, ok, why, info)
				rec.line = r.line
				items[#items + 1] = rec
				model.ownVehicles(m, r.line)
				if not ok then return finish(true, why) end
				done = done + 1
				nextOne()
			end)
		end, r.line)
	end
	guarded(nextOne)
end

-- Vehicles of a built group with their occupancy.
-- Second: { [line] = how many it has }, a line the game did not answer for
-- left out (read.lineVehicles: none and not read are not the same).
function model.vehicles(m, g)
	local out, counts = {}, {}
	if not g.built then return out, counts end
	for k, line in ipairs(g.lines or {}) do
		local list, known = read.lineVehicles(line, model.lifespanOn(m))
		if known == true then counts[line] = #list end
		for _, v in ipairs(list) do
			-- no direction word on the vehicle: each list is under its own
			-- line's row since 68e598b, which names the direction (the
			-- direction on every row had no use)
			-- the line's number in the group (model.toBuy counts per line)
			v.k = k
			-- the row prints these, so only numbers get there (BHP-2)
			v.passengers, v.capacity = present.num(v.passengers), present.num(v.capacity)
			v.occ = present.occupancy(v.passengers, v.capacity)
			out[#out + 1] = v
		end
	end
	return out, counts
end

-- The key of the hub's row in model.waiting's and model.waitRows' lists:
-- the stop the group's lines start at (model.groupHub: the plan's hub, or
-- the group's own first stop, g.start). No stop id is "hub" (they are
-- "g<entity>" and "n<k>"), and the e2e names the hub so too.
model.HUB_ROW = "hub"

-- People waiting at each stop of the group (stop id -> count, the hub's
-- row under model.HUB_ROW), for the stop list. Each line's people at a
-- stop are read where the game's line has that stop (read.lineStops: its
-- station group, its first place on the line; spec 3.6 11b 5, 9.2-2: the
-- list's i-th row is no longer the line's i-th stop once a list is
-- turned or changed), so a changed group's stops still on the game's
-- lines keep the game's numbers too. A loop
-- both ways runs two lines, one each way, and a stop has people waiting
-- on both, so the two are added; an out-and-back and a loop one way have
-- one line (an out-and-back's way back is the same stops: their first
-- place only). Only the people of the group's own lines: another line
-- stopping at the hub is not counted. When no line's stops can be read,
-- a built group's are read by their place on the line as the plan lists
-- them (route.lineStops: what the group was built with); a changed one
-- gets none. A group not in the game has none.
function model.waiting(m, g)
	local out = {}
	if not g.built or not (g.lines and g.lines[1]) then return out end
	local byGame = model.waitingByGame(m, g)
	if byGame then return byGame end
	if planMod.status(m.state, g) ~= "built" then return out end
	local orders = model.orders(m, g)
	if not orders[1] then return out end
	-- orders[k] is the stop order of g.lines[k] (the loop's second is the
	-- first reversed)
	local count = planMod.lineCount(g.kind)
	local hubMark = {}
	for k = 1, count do
		local line, order = g.lines[k], orders[k]
		if line and order then
			local seen = {}
			for i, s in ipairs(route.lineStops(g.kind, hubMark, order, g.noHub)) do
				local key = s == hubMark and model.HUB_ROW or s.id
				if not seen[key] then
					seen[key] = true
					-- (read.waiting's index is zero-based)
					local n = read.waiting(line, i - 1)
					if n then out[key] = (out[key] or 0) + n end
				end
			end
		end
	end
	return out
end

-- The waiting people of a group's stops by the game's own lines
-- (read.lineStops): each plan stop (by its station group, s.entity) and
-- the hub's row (the station group the group's lines start at,
-- model.groupHub; none for a group that does not stop at the hub) at its
-- first place on each line, summed over the lines. A stop on no game line
-- has none. nil when no line's stops can be read.
function model.waitingByGame(m, g)
	if not read.lineStops then return nil end
	local out, any = {}, false
	local byEntity = {}
	for _, s in ipairs(m.state.stops) do
		if s.entity ~= nil and s.phys then byEntity[s.entity] = s.id end
	end
	local hubGroup = not g.noHub and model.groupHub(m, g).group or nil
	for _, line in ipairs(g.lines or {}) do
		local stops = read.lineStops(line)
		if type(stops) == "table" then
			any = true
			local seen = {}
			for i, st in ipairs(stops) do
				local id = (hubGroup ~= nil and st.group == hubGroup) and model.HUB_ROW or byEntity[st.group]
				if id and not seen[id] then
					seen[id] = true
					-- (read.waiting's index is zero-based)
					local n = read.waiting(line, i - 1)
					if n then out[id] = (out[id] or 0) + n end
				end
			end
		end
	end
	if not any then return nil end
	return out
end

-- The stop list's waiting people, row by row as the list shows them
-- (spec 3.6 11b): { rows = { { stop (model.HUB_ROW for the hub's row,
-- else the stop's id), n (nil: not read), none (true: the row has no
-- number, the column left empty: the hub's row of a group that does not
-- stop at the hub) } }, total (every row with a number added; nil when
-- one of them is not read, or none has one) }. From the live read
-- (model.liveWaiting), so the recipes may call it.
function model.waitRows(m, g)
	local out = { rows = {} }
	local info = model.routeInfo(m, g)
	local order = info.orders and info.orders[1]
	if not order then return out end
	local w = model.liveWaiting(m, g)
	local rows = out.rows
	rows[1] = { stop = model.HUB_ROW, n = (not g.noHub) and w[model.HUB_ROW] or nil, none = g.noHub == true or nil }
	for _, s in ipairs(order) do
		rows[#rows + 1] = { stop = s.id, n = s.phys and w[s.id] or nil, none = (not s.phys) or nil }
	end
	local total, counted, missing = 0, 0, false
	for _, r in ipairs(rows) do
		if not r.none then
			if type(r.n) == "number" then
				total, counted = total + r.n, counted + 1
			else
				missing = true
			end
		end
	end
	if counted > 0 and not missing then out.total = total end
	return out
end

-- The station groups the build would send for each of the group's lines
-- (game_build's seq: the hub, or the group's own first stop, then
-- route.lineStops of each order; the orders hold placed stops only, a
-- stop with no entity read would be false, so the places below stay in
-- step): { [k] = { station groups } },
-- and the stops in the same places, { [k] = { stop id, false for the hub } }
-- (the stop list's numbers after the build, model.listNumbers: the order
-- the build sends is worked out here only, spec 3.3)
function model.buildSeqs(m, g)
	local out, ids = {}, {}
	local gh = model.groupHub(m, g)
	for k, order in ipairs(model.orders(m, g)) do
		local seq, at = {}, {}
		if not g.noHub then seq[1], at[1] = gh.group, false end
		for _, s in ipairs(route.lineStops(g.kind, gh, order, g.noHub)) do
			if s ~= gh then
				seq[#seq + 1] = s.entity or false
				at[#seq] = s.id
			end
		end
		out[k], ids[k] = seq, at
	end
	return out, ids
end

-- The stop list's rows' stops and keys: { { stop (model.HUB_ROW or the
-- stop's id), key (its station group as text; nil: on no game line) } },
-- nil when the group has no order.
function inner.waypointRowKeys(m, g)
	local info = model.routeInfo(m, g)
	local order = info.orders and info.orders[1]
	if not order then return nil end
	local keys = {}
	local head = (not g.noHub) and model.groupHub(m, g).group or nil
	keys[1] = { stop = model.HUB_ROW, key = head ~= nil and tostring(head) or nil }
	for _, s in ipairs(order) do
		keys[#keys + 1] = { stop = s.id, key = (s.phys and s.entity ~= nil) and tostring(s.entity) or nil }
	end
	return keys
end

-- What the next build does with the waypoints after each stop of each of
-- the group's game lines (model.refreshLive's lineStops): { [line k] =
-- { [stop j] = oneway.waypointFate's "keep" / "move" / "drop" /
-- "removed" } }, empty fates for a group not changed (nothing goes).
-- The stop list's waypoint rows and the map's marks (groupWaypoints,
-- model.waypointListRows, model.waypointMarks) say the same from it.
function inner.waypointFates(m, g, lines)
	local out = {}
	-- (a group the build skips, too few stops for its lines, loses none)
	local changed = planMod.status(m.state, g) ~= "built" and planMod.buildable(m.state, g)
	local seqs = changed and model.buildSeqs(m, g) or {}
	for k, stops in pairs(lines) do
		if type(stops) == "table" then
			local og = {}
			for j, st in ipairs(stops) do og[j] = type(st) == "table" and st.group or nil end
			local fate = {}
			if changed and (planMod.routeBackToVanilla(g) or model.bhpRoute(g)) then
				-- back from BHP to Vanilla (or a tram): the build takes every
				-- one off (spec 4.5 8); a BHP group's build puts BHP's in
				-- place of every one (4.5 1; spec 3.6 11.36: shown faded)
				for j = 1, #stops do fate[j] = "drop" end
			elseif changed then
				if seqs[k] then
					fate = oneway.waypointFate(og, #stops, seqs[k], nil)
				else
					-- a line the build destroys (a loop made an out-and-back)
					for j = 1, #stops do fate[j] = "drop" end
				end
			end
			out[k] = fate
		end
	end
	return out
end

-- The key of a waypoint as read (read.lineStops' wps) after the stop of
-- station group key (plan.waypointKey), nil when its edgePos was not read.
function inner.waypointKeyOf(key, w)
	if type(w) ~= "table" then return nil end
	return planMod.waypointKey(key, w.entity, w.index, w.param)
end

-- The stop list's numbers as the game's 3D view numbers the line's stops
-- (spec 3.3, 3.6, 11.29 1: the hub is 1, so the stops start at 2,
-- the hub stays H, waypoints counted, as in the 3D view):
-- stop id -> n for the stops of the list (model.orderIds), n = the stops
-- before its first stop on the line + the waypoints after them + 1, as
-- base's computeStopNumber (line_util.tl 309-325) counts them. The hub
-- (or a group's own first stop, g.start) is the line's first stop, so the
-- list's first stop is 2; a group not stopping at the hub (noHub) starts
-- at 1. Only the first line counts (an out-and-back's way out, a loop
-- both ways' first line). A group built and not changed: the game's line
-- as read (m.live.lineStops), so the numbers are the 3D ones now. A
-- changed group: the numbers after the next build ("作ったあとの番号"):
-- the list's order (model.buildSeqs, what the build sends) with the
-- waypoints the build keeps (oneway.waypointFate as model.waypointFates:
-- keep after their stop, move to the stop before it in the new order,
-- drop and removed none). A group not built, or one not read yet: the stops alone. A BHP group not built or
-- changed (model.bhpPlanned): the waypoints BHP plans for it
-- (model.bhpWaypoints), which the build puts in place of every other
-- (spec 4.5 10, 11.36); built, the game's as any group's.
function model.listNumbers(m, g)
	local out = {}
	local info = model.routeInfo(m, g)
	local order = info.orders and info.orders[1]
	if not order then return out end
	local lines = m.live and m.live.lineStops and m.live.lineStops[g.id]
	local live = g.built and type(lines) == "table" and type(lines[1]) == "table" and #lines[1] > 0 and lines[1] or nil
	local changed = planMod.status(m.state, g) ~= "built" and planMod.buildable(m.state, g)
	if live and not changed then
		-- the game's line now: a stop's first visit, by its station group
		local first, before = {}, 0
		for j, st in ipairs(live) do
			local key = type(st) == "table" and st.group ~= nil and tostring(st.group) or nil
			if key and first[key] == nil then first[key] = j + before end
			before = before + (type(st) == "table" and type(st.waypoints) == "number" and st.waypoints or 0)
		end
		local base = g.noHub and 0 or 1
		for k, s in ipairs(order) do
			local n = s.entity ~= nil and first[tostring(s.entity)] or nil
			-- (a stop not on the game's line: after the stops, as unread)
			out[s.id] = n or (k + base)
		end
		return out
	end
	-- the line the build sends (its first line)
	local seqs, idss = model.buildSeqs(m, g)
	local seq, ids = seqs[1] or {}, idss[1] or {}
	-- the waypoints each new stop has after the build
	local wp = {}
	if changed and model.bhpRoute(g) then
		-- a BHP group's: the build puts BHP's planned ones on every stop in
		-- place of the game's (spec 4.5 1・10, 11.36); none while they are
		-- not worked out yet (model.planWaypoints)
		local plan = model.bhpWaypoints(m, g, true)
		wp = plan and waypointsMod.counts(plan.lines[1]) or {}
	elseif changed and planMod.routeBackToVanilla(g) then
		-- back from BHP to Vanilla (or a tram): the build takes every one
		-- off (spec 4.5 8), none counted
		wp = {}
	elseif live and changed then
		local og, counts = {}, {}
		for j, st in ipairs(live) do
			og[j] = type(st) == "table" and st.group or nil
			counts[j] = type(st) == "table" and type(st.waypoints) == "number" and math.max(st.waypoints, 0) or 0
		end
		wp = oneway.newWaypointCounts(og, #live, seq, nil, counts)
	end
	local before = 0
	for i, id in ipairs(ids) do
		if id and out[id] == nil then out[id] = i + before end
		before = before + (wp[i] or 0)
	end
	return out
end

-- The visits of a group's first game line (live: read.lineStops' list)
-- whose waypoints the stop list shows (spec 3.6, 11.30 "出す通過点"): {
-- [visit j] = true } for the first visit of each station group, as the
-- numbers count them (11.29 1). Not an out-and-back's far end: its
-- waypoints are the way back (the way back's are not
-- listed); a second visit of a station group (a loop that stops there
-- twice, or an out-and-back's way back) is not its first. The kind is the
-- one the game's line was built as (g.built), the shape of the line read.
-- (firstVisits: the same on a list of station groups, for a game line
-- read (listedVisits) or the line a build sends (model.buildSeqs' seq))
function inner.firstVisits(groups, kind)
	local out = {}
	local seen, last = {}, nil
	for j, gr in ipairs(groups) do
		local key = gr ~= nil and gr ~= false and tostring(gr) or nil
		if key and not seen[key] then
			seen[key], out[j], last = true, true, j
		end
	end
	if last and not planMod.isLoop(kind) then out[last] = nil end
	return out
end

function inner.listedVisits(g, live)
	if type(live) ~= "table" then return {} end
	local groups = {}
	for j, st in ipairs(live) do groups[j] = type(st) == "table" and st.group or false end
	local parts = planMod.signatureParts(g.built)
	return inner.firstVisits(groups, parts and parts.kind or g.kind)
end

-- Whether the stop list's waypoint rows and the map's marks of group g are
-- BHP's planned waypoints, not the game line's (spec 3.6 11.36, the answer
-- A to 11.36's question 2): a BHP bus group not built or changed that the
-- build makes (the same test as model.listNumbers' numbers, so the rows
-- and the stops' numbers count the same waypoints). A built one shows the
-- game line's own.
function model.waypointsPlanned(m, g)
	return type(m) == "table" and type(g) == "table" and type(m.state) == "table" and model.bhpPlanned(m, g)
		and planMod.buildable(m.state, g) or false
end

-- A planned waypoint (waypoints.leg's: entity, lane, param, from and to
-- the lane graph's keys) in read.lineStops' form, so geometry.waypointAt
-- places it as a game one: the street's ends from the town's streets
-- (m.streetById); its lane's from or to only when it is one of the
-- street's ends (a lane starting at a platform on the street tells no
-- direction there). No street read: no place (a row, no mark).
function inner.plannedPlace(m, w)
	local s = m.streetById and m.streetById[w.entity] or nil
	local out = { entity = w.entity, index = w.lane, param = w.param }
	if type(s) ~= "table" then return out end
	out.node0, out.node1, out.x0, out.y0, out.x1, out.y1 = s.node0, s.node1, s.x0, s.y0, s.x1, s.y1
	local fromE, toE = lanesMod.nodeOf(w.from), lanesMod.nodeOf(w.to)
	if fromE ~= nil and (fromE == s.node0 or fromE == s.node1) then out.from = fromE end
	if toE ~= nil and (toE == s.node0 or toE == s.node1) then out.to = toE end
	return out
end

-- The planned waypoints of a group (model.bhpWaypoints: the first line's
-- legs, a loop both ways' second line's from its own BHP way) as groupWaypoints'
-- entries, planned = true: each after the stop of the build's line its
-- leg leaves (model.buildSeqs, as model.listNumbers counts them), stop the
-- list's row of that stop (model.HUB_ROW for the hub or the line's first
-- stop). Listed: the first line's after a first visit (firstVisits: not an
-- out-and-back's way back, not a loop's second stop at a station group);
-- those numbered as model.listNumbers: the visit + the planned ones before
-- + its place. None while they are not worked out (model.planWaypoints).
-- Pure Lua: the recipes ask it.
function inner.plannedEntries(m, g)
	local out = {}
	local plan = model.bhpWaypoints(m, g)
	if type(plan) ~= "table" or type(plan.lines) ~= "table" then return out end
	local seqs, idss = model.buildSeqs(m, g)
	for k, legs in ipairs(plan.lines) do
		local seq, ids = seqs[k] or {}, idss[k] or {}
		local listed = k == 1 and inner.firstVisits(seq, g.kind) or {}
		local before = 0
		for i = 1, #seq do
			local leg = type(legs) == "table" and legs[i] or nil
			local wps = type(leg) == "table" and type(leg.waypoints) == "table" and leg.waypoints or {}
			local key = seq[i] ~= nil and seq[i] ~= false and tostring(seq[i]) or nil
			for q, w in ipairs(wps) do
				local wk = key and type(w) == "table" and planMod.waypointKey(key, w.entity, w.lane, w.param) or nil
				if wk then
					local e = { group = g.id, key = key, wp = wk, w = inner.plannedPlace(m, w), line = k, visit = i, q = q,
						gone = false, planned = true, live = false, stop = ids[i] or model.HUB_ROW }
					if listed[i] then e.listed, e.n = true, i + before + q end
					out[#out + 1] = e
				end
			end
			before = before + #wps
		end
	end
	return out
end

-- Every waypoint of the group's game lines that has a key (read.lineStops'
-- wps whose edgePos was read), for the stop list's waypoint rows and the
-- map's marks alike, so the two say the same (spec 3.3, 3.6, 11.30): a
-- list of { group, key (the station group of the stop it follows, as
-- text), wp (plan.waypointKey), w (the read waypoint), line (k), visit (j),
-- q (its place among that visit's waypoints), name (that stop's, as read),
-- gone (the next build takes it off: oneway.waypointFate's drop or
-- removed), live (on the game's line now and no planned row: its row's ×
-- and its mark's menu take it off at once, spec 3.3, 3.6, 11.48), listed (a row of the stop
-- list: the first line, a listedVisits visit; for a changed group a
-- kept or moved one by the visit the build puts it after), n (a listed one the build
-- keeps: its number, the game's 3D view's as model.listNumbers counts
-- them; for a changed group the number after the build), stop (the list
-- row it is under or follows: model.HUB_ROW or a stop id; a kept one its
-- stop's, a moved one (spec 11.28) the new stop before it, the others the
-- stop they follow in the game now; nil: a stop not in the list), index
-- (its place among the waypoints of that stop: the list's rows first, in
-- the order drawn, then the marks of no row) } }. From the live read
-- (m.live.lineStops), so the recipes may call it.
-- A BHP group not built or changed (model.waypointsPlanned): BHP's planned
-- waypoints (plannedEntries, planned = true) in place of the game's,
-- numbered as model.listNumbers counts them; the game's ones the plan has
-- not are gone (faded, spec 3.6 11.36); a game one the plan has too (the
-- same key) is the plan's (live false: the next build puts it back, so
-- taking it off now would leave its row as it is, spec 11.48).
function inner.groupWaypoints(m, g)
	local out = {}
	if type(g) ~= "table" then return out end
	local planned = model.waypointsPlanned(m, g)
	local lines = g.built and m.live and m.live.lineStops and m.live.lineStops[g.id] or nil
	if type(lines) ~= "table" then
		if not planned then return out end
		lines = {}
	end
	local rowOf = {}
	for _, r in ipairs(inner.waypointRowKeys(m, g) or {}) do
		if r.key and rowOf[r.key] == nil then rowOf[r.key] = r.stop end
	end
	local fates = inner.waypointFates(m, g, lines)
	local builds = planMod.buildable(m.state, g)
	local changed = planMod.status(m.state, g) ~= "built" and builds
	local live = type(lines[1]) == "table" and #lines[1] > 0 and lines[1] or nil
	local listed = inner.listedVisits(g, live)
	local byVisit, firstLine = {}, {}
	local ks = {}
	for k in pairs(lines) do if type(k) == "number" then ks[#ks + 1] = k end end
	table.sort(ks)
	for _, k in ipairs(ks) do
		local stops = lines[k]
		if type(stops) == "table" then
			local fate = fates[k] or {}
			for j, st in ipairs(stops) do
				local key = type(st) == "table" and st.group ~= nil and tostring(st.group) or nil
				for q, w in ipairs(key and type(st.wps) == "table" and st.wps or {}) do
					local wk = inner.waypointKeyOf(key, w)
					if wk then
						local e = { group = g.id, key = key, wp = wk, w = w, line = k, visit = j, q = q, name = st.name,
							gone = fate[j] == "drop" or fate[j] == "removed", live = true, stop = rowOf[key] }
						out[#out + 1] = e
						if k == 1 then
							firstLine[j] = firstLine[j] or {}
							firstLine[j][q] = e
						end
						if k == 1 and listed[j] then
							e.listed = true
							byVisit[j] = byVisit[j] or {}
							byVisit[j][q] = e
						end
					end
				end
			end
		end
	end
	-- the numbers: the stops before and their waypoints, + 1 (the game's
	-- computeStopNumber, as model.listNumbers)
	if live and not changed then
		local before = 0
		for j, st in ipairs(live) do
			for q, e in pairs(byVisit[j] or {}) do e.n = j + before + q end
			before = before + (type(st) == "table" and type(st.waypoints) == "number" and st.waypoints or 0)
		end
	elseif live then
		-- a changed group: where the build puts each one, in its order
		-- (oneway.newWaypointPlaces, the same as makeLine's), on the line
		-- it sends (model.buildSeqs)
		local seqs, idss = model.buildSeqs(m, g)
		local seq, ids = seqs[1] or {}, idss[1] or {}
		local og, kept = {}, {}
		for j, st in ipairs(live) do
			og[j] = type(st) == "table" and st.group or nil
			local key = og[j] ~= nil and tostring(og[j]) or nil
			local wps = type(st) == "table" and type(st.wps) == "table" and st.wps or {}
			local items = {}
			for q = 1, type(st) == "table" and type(st.waypoints) == "number" and st.waypoints or 0 do items[#items + 1] = q end
			kept[j] = items
		end
		local places = oneway.newWaypointPlaces(og, #live, seq, nil, kept)
		-- (shown or not by the stop it follows on the line the build sends,
		-- not on the game's line now: a reordered out-and-back turns a leg
		-- out into the way back, or the way back into a leg out, spec 3.6,
		-- so the rows' numbers still go on one by one)
		local newListed = inner.firstVisits(seq, g.kind)
		local before = 0
		for i = 1, #seq do
			for p, pl in ipairs(places[i] or {}) do
				local e = firstLine[pl.j] and firstLine[pl.j][pl.item]
				if e and not e.gone then
					-- (the line's first stop, the hub or g.start: the list's first row)
					e.stop = ids[i] or model.HUB_ROW
					if byVisit[pl.j] then byVisit[pl.j][pl.item] = nil end
					if newListed[i] then
						e.n, e.listed = i + before + p, true
						byVisit[pl.j] = byVisit[pl.j] or {}
						byVisit[pl.j][pl.item] = e
					else
						e.listed = nil
					end
				end
			end
			before = before + #(places[i] or {})
		end
	end
	-- the rows' order under each stop (spec 11.30): the numbered ones by
	-- their number; last those the build takes off for its stop's leg
	-- (drop, removed: put after the ones that stay)
	local sortKey = {}
	for j = 1, live and #live or 0 do
		local qs = {}
		for q in pairs(byVisit[j] or {}) do qs[#qs + 1] = q end
		table.sort(qs)
		for _, q in ipairs(qs) do
			local e = byVisit[j][q]
			if e.n then
				sortKey[e] = e.n
			else
				sortKey[e] = 1e9 + j * 1000 + q
			end
		end
	end
	if planned then
		-- BHP's planned ones (spec 3.6 11.36): first under their stop, by
		-- their number; the game's left (all gone, 1e9 on) after them
		local mine, kept = {}, {}
		local pl = inner.plannedEntries(m, g)
		for _, e in ipairs(pl) do mine[e.wp] = true end
		for _, e in ipairs(out) do if not mine[e.wp] then kept[#kept + 1] = e end end
		out = kept
		for _, e in ipairs(pl) do
			out[#out + 1] = e
			sortKey[e] = e.n or 0
		end
	end
	local rows = {}
	for _, e in ipairs(out) do
		if e.listed and e.stop ~= nil then
			rows[e.stop] = rows[e.stop] or {}
			table.insert(rows[e.stop], e)
		end
	end
	local count = {}
	for stop, list in pairs(rows) do
		table.sort(list, function(a, b)
			if sortKey[a] ~= sortKey[b] then return sortKey[a] < sortKey[b] end
			if a.visit ~= b.visit then return a.visit < b.visit end
			return a.q < b.q
		end)
		for i, e in ipairs(list) do e.index = i end
		count[stop] = #list
	end
	-- (a waypoint of no row: after the rows' under the same stop, line by
	-- line, as the marks had them)
	for _, e in ipairs(out) do
		if not e.index then
			local rk = tostring(e.stop)
			count[rk] = (count[rk] or 0) + 1
			e.index = count[rk]
		end
	end
	return out, rows
end

-- The stop list's waypoint rows (spec 3.6, 11.30:
-- folding the waypoints up was harder to read than listing them, so one
-- numbered row each right under the stop before them): { [stop (model.HUB_ROW
-- or a stop id)] = { the groupWaypoints entries under that stop's row, in the
-- order drawn } }. Only the first line's (an out-and-back's way out, a loop
-- both ways' first line: not the others).
function model.waypointListRows(m, g)
	local _, rows = inner.groupWaypoints(m, g)
	return rows or {}
end

-- A waypoint of the group's game lines by the stop it is under or follows
-- (model.HUB_ROW or a stop id) and its index there (groupWaypoints: a
-- list row's index, the e2e's wpdeleteone and wprowhover), or nil.
function model.waypointAt(m, g, stop, index)
	for _, e in ipairs((inner.groupWaypoints(m, g))) do
		if e.stop == stop and e.index == index then return e end
	end
	return nil
end

-- The waypoints of the group's game lines as marks on the lines tab's map
-- (the waypoints in the stop list, to be deleted there;
-- and marks on the map too, removed one by one): the groupWaypoints entries whose place was read, with x, y
-- (geometry.waypointAt) and hot (its list row has the mouse: m.wpHover,
-- controls.wpRowHover). n: the number its list row has (spec 11.30; nil for
-- one of no row or one the build takes off), drawn in the mark whether the
-- group's list is open or not (spec 11.45). A mark and a list row of the
-- same waypoint have the same stop and index.
function model.waypointMarks(m, g)
	local out = {}
	local h = type(m.wpHover) == "table" and m.wpHover or nil
	for _, e in ipairs((inner.groupWaypoints(m, g))) do
		local x, y = geometry.waypointAt(e.w)
		if x then
			out[#out + 1] = { group = e.group, stop = e.stop, key = e.key, wp = e.wp, line = e.line, visit = e.visit,
				q = e.q, n = e.n, index = e.index, x = x, y = y, gone = e.gone == true, live = e.live == true, name = e.name,
				listed = e.listed == true, planned = e.planned or nil,
				hot = (h ~= nil and h.group == e.group and h.wp == e.wp) or nil }
		end
	end
	return out
end

-- The groups whose waypoints the lines tab's map marks: the current one
-- only, built (the marks are base's neutral grey, with no
-- group colour to tell whose they are, and the other groups' lines are
-- drawn darker as not the ones worked on), or a BHP group not built yet
-- whose marks are BHP's planned ones (model.waypointsPlanned, spec 3.6
-- 11.36).
function model.waypointMarkGroups(m)
	if type(m) ~= "table" or m.tab == "stops" or type(m.state) ~= "table" then return {} end
	local g = planMod.group(m.state, m.state.current)
	if not g or not (g.built or model.waypointsPlanned(m, g)) then return {} end
	return { g }
end

-- Whether e (a groupWaypoints entry, a mark or a row) is the waypoint sel
-- tells: { line (k), visit (j), q, wp (its key) }, all four (spec 11.48:
-- the same key at two visits of a station group, an out-and-back's way
-- back, are two waypoints; a planned one may have a game one's line,
-- visit and place with another key).
function inner.sameWaypoint(e, sel)
	return type(e) == "table" and type(sel) == "table" and sel.wp ~= nil and e.wp == sel.wp and e.line == sel.line
		and e.visit == sel.visit and e.q == sel.q
end

-- A mark of model.waypointMarks by its waypoint (sel: { line, visit, q,
-- wp }, a mark, a row or m.wpMenu), or nil.
function model.waypointMark(m, g, sel)
	if type(sel) ~= "table" then return nil end
	for _, mk in ipairs(model.waypointMarks(m, g)) do
		if inner.sameWaypoint(mk, sel) then return mk end
	end
	return nil
end

-- After a live read (model.refreshLive): a waypoint mark's menu whose mark
-- went, or is not live any more (its group changed so that the row is a
-- planned one), closes, as one of a group not the current one; the hover
-- of a waypoint row whose waypoint the group's lines have no more goes
-- (spec 11.48: taken off by the row's × or the mark's menu, or in the line
-- manager). A menu on a built BHP or tram group's mark stays open.
-- Returns whether either went.
function model.pruneWaypointMenu(m)
	local went = false
	local wm = m.wpMenu
	if type(wm) == "table" then
		local g = planMod.group(m.state, wm.group)
		local mk = g and g.id == m.state.current and model.waypointMark(m, g, wm) or nil
		if not mk or not mk.live then
			m.wpMenu = nil
			went = true
		end
	end
	local h = m.wpHover
	if type(h) == "table" then
		local g = planMod.group(m.state, h.group)
		local there = false
		for _, e in ipairs(g and (inner.groupWaypoints(m, g)) or {}) do
			if e.wp == h.wp then there = true end
		end
		if not there then
			m.wpHover = nil
			went = true
		end
	end
	return went
end

-- The name of the stop a waypoint follows, as its row's and mark's
-- tooltip say it (BHP_TIP_WPMARK): e, a groupWaypoints entry (a mark of
-- model.waypointMarks or a row of model.waypointListRows); the stop of
-- its list row (the hub's or g.start's for the first row), else the name
-- read with the line.
function model.waypointStopName(m, g, e)
	if type(e) ~= "table" then return nil end
	if e.stop == model.HUB_ROW then return model.groupHub(m, g).name end
	local s = e.stop ~= nil and planMod.stop(m.state, e.stop) or nil
	return s and s.name or e.name or e.key
end

-- One waypoint taken off the game's line at once (spec 3.3, 3.6, 11.48:
-- a deletion only planned has no use):
-- the stop list's waypoint row's × and the map mark's "この通過点を削除" (the
-- same function), any group's, Vanilla, BHP or tram, built or changed, the
-- current one or not. sel: the waypoint pressed, { line (k), visit (j), q,
-- wp } (the row's or the mark's entry, m.wpMenu): that one, not the first of
-- its key. Only a live one (groupWaypoints: on the game's line as read now,
-- no planned row). buildMod.editLine writes the line back with it left out;
-- the window is busy until the game answered (no change, Undo, build or other
-- edit meanwhile, model.running as rotateLoops), then the line is read again
-- (model.refreshLive: this runs on the main thread, a click or the
-- command's answer) and refresh() draws. The plan is not changed: no Undo
-- step, the status and g.built as they were (the line read again, as a
-- turn of the terminal: no Undo, no
-- confirmation). m.wpDelete: the last one sent or not sent, { group, line
-- (the entity), k, stop (j), q, wp, state ("sent", "done", "refused",
-- "error", "gone", "noLine"), at }. A failure but gone: one warn (read.log,
-- with diag and the record); each press, its answer and what went in the
-- record (trace "waypoint.delete"). Returns sent, why ("busy", "planned",
-- "gone", "noLine", "error"; or editLine's own when it answered at once,
-- before the command went: "gone", "noLine", "error", "refused").
function model.dropWaypoint(m, buildMod, gid, sel, refresh)
	m.wpMenu = nil
	local g = planMod.group(m.state, gid)
	if not g or type(sel) ~= "table" or sel.wp == nil then return false, "gone" end
	if model.editBlocked(m) then return false, "busy" end
	local e, planned = nil, false
	for _, x in ipairs((inner.groupWaypoints(m, g))) do
		if inner.sameWaypoint(x, sel) then
			if x.live then e = x else planned = true end
		end
	end
	local function record(state, extra)
		local data = { group = gid, line = m.wpDelete and m.wpDelete.line, k = sel.line, stop = sel.visit, q = sel.q,
			wp = sel.wp, state = state }
		for k, v in pairs(extra or {}) do data[k] = v end
		pcall(trace.add, "waypoint.delete", data)
	end
	-- the line as the game has it now, and the window drawn again: its row
	-- and mark go (or stay as they were when refused). With no refresh the
	-- read leaves m.liveSig as it was, so the window's periodic read still
	-- sees the change and draws (BHP-101: a row's × draws only on true)
	local function reread()
		pcall(function()
			local sig = model.refreshLive(m, buildMod)
			if refresh then m.liveSig = sig end
		end)
		m.mapRev = (m.mapRev or 0) + 1
		if refresh then pcall(refresh) end
	end
	if not e then
		if planned then return false, "planned" end
		m.wpDelete = { group = gid, k = sel.line, stop = sel.visit, q = sel.q, wp = sel.wp, state = "gone", at = model.now() }
		record("gone", { why = "not on the line as read" })
		reread()
		return false, "gone"
	end
	local line = type(g.lines) == "table" and g.lines[e.line] or nil
	local rec = { group = gid, line = line, k = e.line, stop = e.visit, q = e.q, wp = e.wp, state = "sent", at = model.now() }
	m.wpDelete = rec
	local function warn(why, info)
		pcall(read.log, "wpdelete:" .. tostring(why), "removing a waypoint of line " .. tostring(line) .. " failed: "
			.. tostring(why), "warn", { group = gid, line = line, k = e.line, stop = e.visit, q = e.q, wp = e.wp, why = why,
				err = type(info) == "table" and info.err or nil })
	end
	if line == nil or not (type(buildMod) == "table" and buildMod.editLine) then
		rec.state = "noLine"
		record("noLine", { line = line })
		warn("noLine")
		return false, "noLine"
	end
	-- the mode its lines were built as (the plan's may be another, not built yet)
	local parts = planMod.signatureParts(g.built)
	local kind = parts and parts.mode or planMod.mode(g)
	m.busy, model.running = true, true
	record("sent", { line = line })
	local finished = false
	local function done(ok, why, info)
		if finished then return end
		finished = true
		m.busy, model.running = false, false
		info = type(info) == "table" and info or {}
		rec.state = ok and "done" or (why or "refused")
		record(rec.state, { line = line, ok = ok == true, at = info.q, entity = info.entity, lane = info.lane,
			param = info.param, tag = info.tag, err = info.err })
		if ok then
			pcall(read.log, "wpdelete", "waypoint " .. tostring(e.wp) .. " taken off line " .. tostring(line) .. " (stop "
				.. tostring(e.visit) .. ")", "info", { group = gid, line = line, stop = e.visit, q = info.q, tag = info.tag })
		elseif rec.state ~= "gone" then
			warn(rec.state, info)
		end
		reread()
	end
	local okRun, err = pcall(buildMod.editLine, line, kind, { dropWaypoint = { stop = e.visit, q = e.q, key = e.wp } }, done)
	if not okRun then
		done(false, "error", { err = tostring(err) })
		return false, "error"
	end
	-- editLine answered before anything was sent (the line moved or not
	-- read, the command not made): not sent, and why (BHP-101; the e2e's
	-- wpdeleteone says sent false)
	if finished and rec.state ~= "done" then return false, rec.state end
	return true, nil
end

-- Whether model.refreshLive reads the streets again for a group
-- (BHP-109, BHP-111, spec 11.50): a built tram group (BHP's mark or not,
-- Custom or Standard: a Standard one's TRAM answers, m.vlines, are keyed
-- without the streets, so the old answer stayed until the planner was
-- opened again, BHP-111; a bus group never) whose game
-- problems (warns: model.readProblems') have a path problem (model.
-- CUT_PROBLEMS) that was not there at the last read. The window reads the
-- streets only at open and at a build, so a street whose track was taken
-- off with it open was still the one before (its old id, with track) and
-- no leg was cut. Remembers each group's problems (m.cutSeen); the first
-- read after open (first: model.refreshLive's, one answer a read for every
-- group, so a group after another is no first read of its own) only
-- remembers them (the streets were read at open), as do the reads while a
-- build runs (it reads them itself). Pure Lua.
function model.cutReadDue(m, g, warns, first)
	if type(m) ~= "table" or type(g) ~= "table" or type(m.state) ~= "table" then return false end
	local parts = {}
	if planMod.mode(g) == "tram" and planMod.status(m.state, g) == "built" then
		for _, w in ipairs(type(warns) == "table" and warns or {}) do
			for _, l in ipairs(type(w) == "table" and type(w.legs) == "table" and w.legs or {}) do
				if type(l) == "table" and model.CUT_PROBLEMS[l.problem] then
					parts[#parts + 1] = tostring(w.line) .. ":" .. tostring(l.stop) .. tostring(l.problem)
				end
			end
		end
	end
	local key = table.concat(parts, ",")
	m.cutSeen = type(m.cutSeen) == "table" and m.cutSeen or {}
	local before = m.cutSeen[g.id]
	m.cutSeen[g.id] = key
	if first or key == "" or key == before or model.isBusy(m) then return false end
	return true
end

-- What the window shows of the running game (vehicles and waiting people of
-- the built groups), read here and kept in m.live. The window's recipes
-- only read m.live: they also run on react's worker threads, where game
-- calls are not safe. Call this on the
-- main thread (react.enqueueJoin, a click, ui.open). Returns a short text
-- that changes when a built group or its number of vehicles changes, or a
-- line's warning or name changes (worth a redraw at once; a line row's frequency or
-- occupancy alone is not: model.liveDraw draws those every ROWS_EVERY).
-- buildMod (game_build, optional): no use now (the depot search went to
-- the purchases); the callers still hand it.
function model.refreshLive(m, buildMod)
	-- each step's ms (m.liveTimes: the reads of the groups summed over
	-- them by what is read, and each group's whole in groups; the info
	-- line of a slow read, model.timedLive)
	local laps = model.laps()
	local groupMs = {}
	-- what the slow steps did (the e2e's liveCounts): depotSearches, the
	-- game's depot searches (none since the read stopped asking: kept at 0
	-- for the e2e that reads it); routesBuilt, the groups whose ways
	-- drawn were worked out in the warnings (warnings: model.routeInfo had
	-- none of their key yet), trackBuilt, the track worked out there
	local counts = { depotSearches = 0, routesBuilt = 0, trackBuilt = false }
	m.liveTimes = { steps = laps.steps, order = laps.order, groups = groupMs, counts = counts }
	local year = m.year
	m.year = read.year()
	-- (a new year may have new prices)
	local newYear = year ~= nil and year ~= m.year
	if newYear then catalog.forget() end
	-- the font setting, changed in the game's options while the window is
	-- open: in sig below, so the rows are drawn again at the new sizes
	m.fontScale = read.fontScale and read.fontScale() or "small"
	-- the consists to buy, every CONSIST_EVERY seconds (spec 3.5 6)
	model.refreshConsists(m, newYear)
	-- and whether there is a depot to add one at (spec 11.85)
	model.refreshAddDepots(m)
	laps.lap("consists")
	-- the base game's ways of a line not asked yet (the window's refresh
	-- asks them in a join too; this catches what it missed)
	model.prepareWays(m)
	-- a tram group on 標準 an edit marked, switched to カスタム when its
	-- answer is noTrack (spec 11.52 2), its own ways then asked
	local okA, autoSwitched = pcall(model.applyAutoCustom, m)
	if not okA then
		read.log("model:autocustom", "the marked standard tram groups not judged: " .. tostring(autoSwitched), "warn",
			{ what = "applyAutoCustom (the marks kept for the next read)", got = tostring(autoSwitched) })
	elseif autoSwitched then
		model.prepareWays(m)
	end
	laps.lap("ways")
	-- the depots, while a group runs trams, every DEPOT_EVERY seconds: a
	-- depot built since brings its own streets, read again so the track to
	-- it is worked out on them
	local anyTram = false
	for _, g in ipairs(m.state.groups) do
		if planMod.mode(g) == "tram" then anyTram = true end
	end
	local now = model.now()
	if anyTram and (not m.depotsAt or not now or now - m.depotsAt >= model.DEPOT_EVERY) then
		m.depotsAt = now
		if not model.isBusy(m) and model.refreshDepots(m) then model.reloadStreets(m, "depots") end
	end
	laps.lap("depots")
	-- the stops to place whose street went (spec 3.3 2026-12-12): after a
	-- reading of the streets (also a build's, now it is done), or what else
	-- left one so (model.replanLost; at most one working out per streets
	-- and stops)
	local okP, errP = pcall(model.replanLost, m, m.replanDue or "live")
	if not okP then
		read.log("replan:live", "stops to place not looked at: " .. tostring(errP), "warn",
			{ what = "the stops to place whose street went (model.replanLost)", from = m.replanDue or "live",
			got = tostring(errP) })
	end
	laps.lap("replan")
	local live = { vehicles = {}, waiting = {}, warnings = {}, names = {}, wpStreets = {}, lineStops = {},
		freqs = {}, platforms = {}, relayFix = {}, lineCounts = {} }
	local sig = {}
	-- whether the window shows the lifespan (spec 11.67 1), read before
	-- the vehicles (model.vehicles reads it then); in sig, so the rows and
	-- lists are drawn again when it comes to be known
	local okL, cond = pcall(lifespan.read)
	m.aom = okL and cond or { why = tostring(cond) }
	sig[#sig + 1] = "A" .. tostring(m.aom.state)
	-- the stops tab: the lines that stop at each stop, for what can be moved
	-- and deleted (its tooltips, the line over the map)
	if m.tab == "stops" and not model.isBusy(m) and model.readStopLines(m) then m.linesRev = (m.linesRev or 0) + 1 end
	sig[#sig + 1] = "S" .. tostring(m.linesRev or 0)
	-- the groups whose cut legs want the streets read again (model.cutReadDue);
	-- the first read since open (no live read yet) only remembers, decided
	-- once for the read, not a group
	local cutDue, cutFirst = {}, m.live == nil
	-- the colours the game's lines have now (model.syncColors): one that
	-- changed there redraws the swatch and the map within this read
	local okC, errC = pcall(model.syncColors, m)
	if not okC then read.log("synccolors", "colour read failed: " .. tostring(errC)) end
	laps.lap("lifespan")
	for _, g in ipairs(m.state.groups) do
		if g.built then
			local startG = laps.at()
			local vs, lineCounts = model.vehicles(m, g)
			live.vehicles[g.id] = vs
			-- (each line's own number, in sig too: a line with none can be a
			-- cut one, model.trackCut, whatever the group's other line has)
			for _, line in ipairs(g.lines or {}) do
				live.lineCounts[line] = lineCounts[line]
				sig[#sig + 1] = "c" .. tostring(line) .. ":" .. tostring(lineCounts[line] or "?")
			end
			laps.lap("vehicles")
			live.waiting[g.id] = model.waiting(m, g)
			laps.lap("waiting")
			-- how many are trams: a bus sold and a tram bought keep the count,
			-- and what the build would buy must change all the same
			local trams = 0
			for _, v in ipairs(vs) do if v.kind == "tram" then trams = trams + 1 end end
			sig[#sig + 1] = g.id .. ":" .. #vs .. ":" .. trams
			-- the vehicles past their lifespan of each line (spec 11.67 4:
			-- the alert comes and goes at once)
			if model.lifespanOn(m) then
				local life = {}
				for k = 1, #(g.lines or {}) do life[k] = tostring(model.lifespanReached(vs, k)) end
				sig[#sig + 1] = "L" .. g.id .. ":" .. table.concat(life, "/")
			end
			-- the base game's problems of each line (getDetailedLineProblems),
			-- read again every time: a street changed by hand or a stop gone
			-- cuts a line at any time. Kept as values (spec 6.1, 11.50: the
			-- section's short rows and the cut legs are made from them, not
			-- the base game's long sentence)
			local warns, wsig = model.readProblems(g)
			for _, x in ipairs(wsig) do sig[#sig + 1] = x end
			live.warnings[g.id] = warns
			laps.lap("problems")
			-- a path problem new on a built tram line, BHP's mark or not
			-- (BHP-109, BHP-111): its track taken off with the window
			-- open, the streets read again below, so its cut legs and its
			-- TRAM answers (a Standard line's) are worked out on them
			if model.cutReadDue(m, g, warns, cutFirst) then cutDue[#cutDue + 1] = g.id end
			-- whether the build can rewrite a cut line on its platforms of now
			-- (model.relayFix; spec 4.5, 11.50: not when its stops are not
			-- the plan's or a platform's node does not read)
			if #warns > 0 then
				local okF, fix = pcall(model.relayFix, m, g, warns)
				if okF and fix then
					live.relayFix[g.id] = fix
					sig[#sig + 1] = "f" .. tostring(g.id) .. ":" .. tostring(fix.k) .. fix.why
				end
				model.noteRelayFix(m, g, okF and fix or nil)
			end
			laps.lap("relayFix")
			-- each line's stops with the waypoints after them (the stop
			-- list's waypoint rows, model.waypointListRows): the player may add or
			-- move one in the line manager at any time
			local ls = {}
			local ends = {}
			for k, line in ipairs(g.lines or {}) do
				local stops = read.lineStops and read.lineStops(line, ends) or nil
				if type(stops) == "table" then
					ls[k] = stops
					local c = {}
					-- (the stops' order too: the player may reorder the line in
					-- the line manager, and the map's numbers are drawn with no
					-- list open, spec 11.45, where only a change here draws)
					-- (and each stop's station, terminal and alternatives: a
					-- terminal changed in the line manager's "Select Terminals"
					-- draws again within this read, spec 11.47 R2)
					for j, st in ipairs(stops) do
						local alts = {}
						for a, x in ipairs(type(st.alternatives) == "table" and st.alternatives or {}) do
							alts[a] = tostring(type(x) == "table" and x.station) .. ":" .. tostring(type(x) == "table" and x.terminal)
						end
						c[j] = tostring(st.group) .. "+" .. tostring(st.waypoints) .. "@" .. tostring(st.station) .. ":"
							.. tostring(st.terminal) .. "/" .. table.concat(alts, "/")
					end
					sig[#sig + 1] = "W" .. g.id .. ":" .. k .. ":" .. table.concat(c, ";")
				end
			end
			live.lineStops[g.id] = ls
			laps.lap("lineStops")
			-- the platforms of each station group its lines stop at: a stop
			-- row's terminal button is not drawn for one with a single
			-- platform (spec 3.6, 11.47 stage 2, terminal.row). Read with
			-- the stops, once a station group a read
			if read.platforms then
				for _, stops in pairs(ls) do
					for _, st in ipairs(stops) do
						local sg = type(st) == "table" and st.group or nil
						if sg ~= nil and live.platforms[sg] == nil then
							local okN, n = pcall(read.platforms, sg)
							live.platforms[sg] = okN and type(n) == "number" and n or 0
							sig[#sig + 1] = "T" .. tostring(sg) .. ":" .. tostring(live.platforms[sg])
						end
					end
				end
			end
			laps.lap("platforms")
			-- the streets the first line's waypoints are on (spec 11.28:
			-- one of them one way keeps the loop both ways from being
			-- chosen), read with the warnings: the player may add one in
			-- the line manager at any time
			local wps = g.lines and g.lines[1] and read.lineWaypointStreets and read.lineWaypointStreets(g.lines[1]) or {}
			live.wpStreets[g.id] = wps
			local wsig = {}
			for i, e in ipairs(wps) do wsig[i] = tostring(e) end
			sig[#sig + 1] = "p" .. g.id .. ":" .. table.concat(wsig, ";")
			laps.lap("wpStreets")
			-- each line's name as the game has it now, for the Line Manager
			-- buttons' tooltips: read here with the warnings (main thread;
			-- the recipes cannot ask the game), not kept from the build, so
			-- a line renamed in the game shows its new name within one read
			-- (the name is in sig, which redraws). One name per line every
			-- 2 s, next to its problems read above, costs nothing more
			-- worth caching [推測]
			for _, line in ipairs(g.lines or {}) do
				local name = read.lineName(line)
				live.names[line] = name
				if name then sig[#sig + 1] = "n" .. line .. ":" .. name end
			end
			laps.lap("names")
			-- each line's frequency as its line window has it (spec 11.39,
			-- read.lineFrequency), once a read like the names, never in a
			-- recipe. Only whether there is one, "--" or none is in sig: a
			-- new number alone is drawn within ROWS_EVERY, as the occupancy
			-- (model.liveDraw: the numbers move at almost every read while
			-- the game runs, and each redraw is the whole window's)
			for _, line in ipairs(g.lines or {}) do
				local f = read.lineFrequency and read.lineFrequency(line) or nil
				live.freqs[line] = f
				sig[#sig + 1] = "q" .. line .. ":" .. (f and (f > 0 and "v" or "0") or "")
			end
			laps.lap("freqs")
			-- (whether a tram depot reaches a built line is not asked here:
			-- only buying a vehicle asks the game, and tells in its message
			-- when none does. Asked for every tram group every DEPOT_EVERY
			-- seconds, a large town's 19 groups took about 0.3 s each time
			-- [計測])
			-- (no clock: no group's ms, not a 0 for each)
			if laps.timed then groupMs[g.id] = laps.at() - startG end
		end
	end
	-- the lifespans not read in this read (spec 11.67 (d): those rows keep
	-- their age as before, with no colour): one count a read, the log line
	-- once (read.log)
	local fails = read.lifeFailures and read.lifeFailures() or nil
	if type(fails) == "table" and (fails.n or 0) > 0 then
		read.log("vehlife", "vehicle lifespans not read, ages shown without it: " .. tostring(fails.n), "warn",
			{ what = "base's " .. lifespan.FN .. " (spec 11.67)", n = fails.n,
			first = type(fails.first) == "table" and fails.first or nil })
	end
	laps.lap("lifeFailures")
	-- the streets and the ways on them read again for a cut new since the
	-- last read (BHP-109; spec 11.50): as at open, the streets, the
	-- lanes with them (model.reloadStreets) and the ways (model.prepareWays).
	-- Not while a build or a purchase runs: it reads them itself between
	-- its steps, and the next read with the same problem does not ask again
	if #cutDue > 0 and not model.isBusy(m) then
		local before = m.streetsRev
		model.reloadStreets(m, "cut")
		model.prepareWays(m)
		read.log("reload:cut", "streets read again for the cut track of group " .. table.concat(cutDue, ","), "info",
			{ what = "the streets read again (a path problem new on a built tram line)", groups = cutDue,
			read = m.streetsRev ~= before }, true)
	end
	laps.lap("cut")
	-- the waypoints' streets drawn on the map (the one-way streets of the
	-- current group): a change draws the map again
	local wpKey = {}
	for _, g in ipairs(m.state.groups) do
		local list = {}
		for i, e in ipairs(live.wpStreets[g.id] or {}) do list[i] = tostring(e) end
		-- and where its waypoints are (the map's marks, model.waypointMarks):
		-- one moved or added in the line manager draws the map again
		local ls = live.lineStops[g.id] or {}
		for k = 1, #(g.lines or {}) do
			local stops = ls[k]
			for j, st in ipairs(type(stops) == "table" and stops or {}) do
				for _, w in ipairs(type(st) == "table" and type(st.wps) == "table" and st.wps or {}) do
					list[#list + 1] = k .. "/" .. j .. "/" .. tostring(inner.waypointKeyOf(tostring(st.group), w))
				end
			end
		end
		wpKey[#wpKey + 1] = g.id .. ":" .. table.concat(list, ";")
	end
	wpKey = table.concat(wpKey, ",")
	-- the first read too: the map drawn at open had no waypoints
	local none = {}
	for _, g in ipairs(m.state.groups) do none[#none + 1] = g.id .. ":" end
	if (m.wpKey or table.concat(none, ",")) ~= wpKey then m.mapRev = (m.mapRev or 0) + 1 end
	m.wpKey = wpKey
	-- (in sig too: a waypoint moved in the line manager, its count the
	-- same, redraws the window, so its mark moves with no list open)
	sig[#sig + 1] = "P" .. wpKey
	m.live = live
	laps.lap("wpKey")
	-- whether the build can rewrite the lines cut with no vehicle on them
	-- (spec 11.98): told by m.live and the ways read above
	for _, x in ipairs(model.relayFixEmpty(m)) do sig[#sig + 1] = x end
	laps.lap("relayFix")
	-- (a cut read just now ends the notice too, model.routeUpdate)
	model.settleUpdateHover(m)
	laps.lap("wpKey")
	-- Select Terminals opened from a row whose line went (the plan §4.5);
	-- base's popover found once its file is read (terminal.available: the
	-- rows' button drawn from the next draw on)
	pcall(terminal.prune, m)
	-- a vehicle row's menu whose vehicle left the list (spec 11.72; required
	-- here: vehmenu.lua requires this file)
	pcall(function() require("hummer_bus_hub_planner::/gui/bus_hub_planner/vehmenu.lua").prune(m) end)
	local okA, avail = pcall(terminal.refresh)
	sig[#sig + 1] = "TA" .. tostring(okA and type(avail) == "table" and avail.ok)
	-- a waypoint mark's menu and a row's hover whose waypoint went
	if model.pruneWaypointMenu(m) then sig[#sig + 1] = "Q" end
	sig[#sig + 1] = "D" .. tostring(m.depotsRev or 0)
	sig[#sig + 1] = "V" .. tostring(m.vrev or 0)
	-- whether a depot reaches a group's lines (model.prepareDepots above):
	-- the card's streets to lay
	sig[#sig + 1] = "DA" .. tostring(m.depotAskRev or 0)
	-- a group switched to カスタム by itself (spec 11.52): its row and bar
	sig[#sig + 1] = "AC" .. tostring(m.autoCustomRev or 0)
	-- a BHP group's waypoints worked out (model.prepareWays above: its
	-- ways the same, the stop list's numbers not; stages 7 and 8)
	sig[#sig + 1] = "Y" .. tostring(m.wpPlanRev or 0)
	sig[#sig + 1] = "C" .. tostring(m.consistsRev or 0)
	-- the "+" beside them comes and goes with a depot
	local at = m.addDepots
	sig[#sig + 1] = "D" .. (at and (at.bus and "b" or "") or "?")
	-- the stops to place placed again (model.replanLost above): the map
	-- is drawn again with them
	sig[#sig + 1] = "Z" .. tostring(m.replanSeq or 0)
	-- the options worked out again (after a reading of the streets): the
	-- toolbar's three drawn again
	sig[#sig + 1] = "OP" .. tostring(m.optionsRev or 0)
	sig[#sig + 1] = "K" .. tostring(m.colorRev or 0)
	sig[#sig + 1] = "F" .. tostring(m.fontScale)
	sig[#sig + 1] = "R" .. tostring(m.rotateRev or 0)
	laps.lap("terminals")
	-- the occupancy record (spec 11.40 S11): read every REC_EVERY_S, at
	-- open and right after a field opened; an open field whose line's
	-- record changed draws again (its row's occupancy number with it)
	-- a field whose line left its group, or whose group is gone or no
	-- longer built, is closed (spec 11.66: a built line's row keeps its
	-- button, its vehicles sold or not), before the read, so its line
	-- leaves the sig with it
	local okC, errC = pcall(model.closeRecordsWithoutOcc, m)
	if not okC then read.log("occclose", "closing the occupancy fields failed: " .. tostring(errC)) end
	local okR, errR = pcall(model.readRecord, m)
	if not okR then read.log("occread", "occupancy record read failed: " .. tostring(errR)) end
	live.rec = m.recRead and m.recRead.lines or {}
	live.recOff = m.recRead and m.recRead.off or false
	local rsig = model.recordSig(m)
	if rsig then sig[#sig + 1] = rsig end
	-- the warnings that came or went since the last read, with why (the
	-- record only; the window draws them itself)
	laps.lap("record")
	local routesWere, trackWas = {}, m.track
	for _, g in ipairs(m.state.groups) do routesWere[g.id] = m.routes and m.routes[g.id] end
	pcall(model.noteWarnings, m)
	for _, g in ipairs(m.state.groups) do
		local r = m.routes and m.routes[g.id]
		if r ~= nil and r ~= routesWere[g.id] then counts.routesBuilt = counts.routesBuilt + 1 end
	end
	counts.trackBuilt = m.track ~= nil and m.track ~= trackWas
	laps.lap("warnings")
	return table.concat(sig, ",")
end

-- The line rows' numbers (the frequency, the two occupancies) are drawn again
-- for themselves at most this often (s, the application's time;
-- BHP-116). One redraw is the whole window's and the map's, about 20 ms
-- of Lua with 5 groups [計測].
model.ROWS_EVERY = 10

-- The numbers the line rows show of m.live and the record read, as one
-- text: each line's frequency (s), its vehicles' button (the count, and
-- the occupancy now on its tooltip) and its record's button (the record's
-- average or "–", and its passes) as
-- the row shows them (spec 11.66; the frequency's tooltip's speed comes
-- from the same). No game call: the window's body keeps what it drew with
-- it (m.rowsDrawn), model.liveDraw compares.
function model.rowNumbers(m)
	local parts = {}
	for _, g in ipairs(m.state.groups) do
		if model.hasLineRows(g) then
			local vs = model.liveVehicles(m, g)
			for k, line in ipairs(g.lines) do
				local n = 0
				for _, v in ipairs(vs) do if v.k == k then n = n + 1 end end
				-- (the share now: the vehicles' button's tooltip, so it
				-- is new every ROWS_EVERY too; the record's passes: its
				-- button's tooltip's "直近 {n} 回")
				local ra = model.recordAverage(m, g, k)
				parts[#parts + 1] = tostring(line) .. "=" .. tostring(model.lineFrequency(m, line) or "") .. "/"
					.. tostring(n) .. ":" .. tostring(model.lineOcc(vs, k) or "") .. "/"
					.. model.lineRecText(ra.avg) .. ":" .. tostring(ra.laps)
			end
		end
	end
	return table.concat(parts, ",")
end

-- Whether the window is drawn again after a read (model.refreshLive, its
-- answer in m.liveSig; before: the one before it), and why: "sig" (what is
-- drawn at once), "list" (an open list's numbers, every read), "rows" (only
-- the line rows' numbers are others than those drawn: at most every
-- ROWS_EVERY, not while a build or a purchase runs, and only while the rows
-- are on the window: m.rowsDrawn is nil on the stops tab); nil: no draw.
-- Any draw shows the numbers as read last, so the count starts again from
-- it: one asked elsewhere (m.drawAsked, ui.lua's liveRefresh, which may not
-- run on the main thread and so takes no time) from the read before it.
-- m.liveDraws counts them for the e2e (state.map.liveDraws). Main thread.
function model.liveDraw(m, before)
	local now = model.now()
	if m.drawAsked then
		m.drawAsked = nil
		m.rowsAt = m.rowsReadAt or now
	end
	m.rowsReadAt = now
	local why = nil
	if m.liveSig ~= before then
		why = "sig"
	elseif next(m.openVeh) or next(m.openStops) then
		why = "list"
	elseif m.rowsDrawn ~= nil and not model.isBusy(m) and now
		and (not m.rowsAt or now - m.rowsAt >= model.ROWS_EVERY) and model.rowNumbers(m) ~= m.rowsDrawn then
		why = "rows"
	end
	if why then
		m.rowsAt = now
		m.liveDraws = m.liveDraws or { sig = 0, list = 0, rows = 0 }
		m.liveDraws[why] = m.liveDraws[why] + 1
		m.liveDraws.last = why
	end
	return why
end

------------------------------------------------------------------------
-- the occupancy record, the window's side (spec 11.40 S11, S12)
------------------------------------------------------------------------

-- 【仮】 the window reads the record this often (s; spec 11.40 補った点
-- "ウィンドウが記録を読む時機": it changes every 10 s at most)
model.REC_EVERY_S_PROVISIONAL = 10

-- A row's field is open (spec 11.40 3: a row each, the two lines of a loop
-- both ways apart; the window's only, not saved, no Undo step).
local function recKey(g, k)
	return tostring(g and g.id) .. ":" .. tostring(k)
end

function model.recordOpen(m, g, k)
	return type(m.recOpen) == "table" and m.recOpen[recKey(g, k)] == true
end

-- Opens or closes a row's field; opened, the next refreshLive reads the
-- record (spec 11.40 S11). Returns whether it changed.
function model.setRecordOpen(m, g, k, on)
	m.recOpen = type(m.recOpen) == "table" and m.recOpen or {}
	local key = recKey(g, k)
	on = on == true
	if (m.recOpen[key] == true) == on then return false end
	m.recOpen[key] = on or nil
	if on then m.recDue = true end
	return true
end

-- Whether line row k of a built group has its record's button (spec
-- 11.66): every built line's row, with vehicles or not, so a field stays
-- open while the player sells and buys (before, spec 11.40 3: only with a
-- vehicle whose share was read).
function model.recordAvailable(m, g, k)
	return type(g) == "table" and g.built and type(g.lines) == "table" and g.lines[k] ~= nil or false
end

-- Closes the open fields whose row has no button any more
-- (model.recordAvailable false: the line left its group) and those of a
-- group gone or no longer built. Returns how many it closed. (The name is
-- the one before spec 11.66, when a row with no share read lost its button.)
function model.closeRecordsWithoutOcc(m)
	if type(m.recOpen) ~= "table" or next(m.recOpen) == nil then return 0 end
	local keep = {}
	for _, g in ipairs(m.state.groups) do
		if g.built then
			for k in ipairs(g.lines or {}) do
				local key = recKey(g, k)
				if m.recOpen[key] and model.recordAvailable(m, g, k) then keep[key] = true end
			end
		end
	end
	local n = 0
	for key in pairs(m.recOpen) do
		if not keep[key] then n = n + 1 end
	end
	if n > 0 then m.recOpen = keep end
	return n
end

-- The lines of the open fields (built groups' rows only).
local function openRecordLines(m)
	local out = {}
	if type(m.recOpen) ~= "table" then return out end
	for _, g in ipairs(m.state.groups) do
		if g.built then
			for k, line in ipairs(g.lines or {}) do
				if m.recOpen[recKey(g, k)] then out[#out + 1] = line end
			end
		end
	end
	return out
end

-- Reads the record (occlog.load) when it is due: at the first refresh, right
-- after a field opened (m.recDue), and REC_EVERY_S after the last read.
-- Only the lines of the town's built groups are decoded. Keeps m.recRead =
-- { at, ms, n (lines decoded), lines = { [line] = record }, hashes = {
-- [line] = its text's number }, unread (getGuiSaveData failed, or our v
-- with lines that cannot be read: "記録を読めません"), why, off (the meta's
-- off: "記録が止まっています"), offWhy, empty, reads }. Returns whether it
-- read.
function model.readRecord(m, force)
	local now = model.now()
	local R = m.recRead
	local due = force or m.recDue or R == nil
		or (now ~= nil and R.at ~= nil and now - R.at >= model.REC_EVERY_S_PROVISIONAL)
	if not due then return false end
	local want = {}
	for _, g in ipairs(m.state.groups) do
		if g.built then
			for _, line in ipairs(g.lines or {}) do
				local key = occlog.lineKey(line)
				if key then want[key] = true end
			end
		end
	end
	if next(want) == nil then
		-- no line to show: the save data is not read (it holds every line)
		m.recRead = { at = now, n = 0, lines = {}, hashes = {}, unread = false, off = false, empty = true,
			reads = R and R.reads or 0 }
		m.recDue = nil
		return false
	end
	local sw = read.stopwatch and read.stopwatch() or function() return nil end
	local r = occlog.load(nil, want)
	local ms = sw()
	local lines, hashes, n = {}, {}, 0
	for key, rec in pairs(r.st.lines) do
		local id = occlog.lineId(key)
		if id then
			lines[id], hashes[id] = rec, r.st.hashes[key]
			n = n + 1
		end
	end
	local unread = r.ok ~= true or r.broken == true
	local meta = type(r.meta) == "table" and r.meta or {}
	m.recRead = { at = now, ms = ms, n = n, lines = lines, hashes = hashes, unread = unread,
		why = r.why, off = meta.off == true, offWhy = meta.why, empty = r.empty == true,
		reads = (R and R.reads or 0) + 1 }
	m.recDue = nil
	-- the notes' values, once a window (the logging policy 4): why the
	-- field says it cannot read the record (a failure: a warn) or that the
	-- record stopped (the GUI script's why)
	if unread then
		read.log("occread unread", "occupancy record not read in the window: " .. tostring(r.why), "warn",
			{ what = "reading the occupancy record for the line rows", got = tostring(r.why) })
	end
	if meta.off == true and not m.recOffSaid then
		m.recOffSaid = true
		pcall(trace.add, "rec.off", { why = meta.why, failures = meta.failures }, { level = "info" })
	end
	return true
end

-- The part of refreshLive's sig for the open fields (spec 11.40 9): each
-- open field's line and its record's number, and the read's notes; nil
-- with no field open (a record that changed draws nothing then).
function model.recordSig(m)
	local lines = openRecordLines(m)
	if #lines == 0 then return nil end
	local R = m.recRead or {}
	local parts = {}
	for i, line in ipairs(lines) do
		parts[i] = tostring(line) .. "=" .. tostring(R.hashes and R.hashes[line] or "-")
	end
	return "O" .. table.concat(parts, ";") .. ":" .. (R.unread and "u" or "") .. (R.off and "o" or "")
end

-- 【仮】 a field's legs on one row at most, then the next row (spec 11.40 5).
-- 4, not 8: at 7 legs a row a leg's column was 25 UI px and its "100%" was
-- cut, small and large (BHP-83) [計測]; 4
-- leave some 65 (section.recordCellWidth), past "100%" at large (47
-- estimated) [ソース: tests "BHP-83"]
model.RECORD_LEGS_PER_ROW_PROVISIONAL = 4
-- How a field's bars take the row (the plan's S14: whether the game shares
-- a row between stretched parts is not on record [推測]; E3's stage 0
-- decides). The one switch: "share" = the bars share what the stop tags
-- leave (gravity -1 cells), RECORD_LEGS_PER_ROW_PROVISIONAL a row;
-- "fixed" = each bar section.REC_BAR_FIXED_W_PROVISIONAL wide, the plan's
-- way back, RECORD_LEGS_PER_ROW_FIXED_PROVISIONAL a row
model.RECORD_BARS_PROVISIONAL = "share"
model.RECORD_LEGS_PER_ROW_FIXED_PROVISIONAL = 6

-- "share" or "fixed" (anything else is "share")
function model.recordBars()
	return model.RECORD_BARS_PROVISIONAL == "fixed" and "fixed" or "share"
end

-- A field's legs on one row at most, by the switch above.
function model.recordLegsPerRow()
	if model.recordBars() == "fixed" then return model.RECORD_LEGS_PER_ROW_FIXED_PROVISIONAL end
	return model.RECORD_LEGS_PER_ROW_PROVISIONAL
end
-- 【仮】 the bands of a leg's rounded share (spec 11.40 補った点 "欄の帯の
-- 色"): from WARN yellow (Warning), from NEG red (Negative), else blue
-- (Positive)
model.RECORD_BAND_WARN_PROVISIONAL = 80
model.RECORD_BAND_NEG_PROVISIONAL = 95

function model.recordBand(pct)
	if type(pct) ~= "number" then return nil end
	if pct >= model.RECORD_BAND_NEG_PROVISIONAL then return "negative" end
	if pct >= model.RECORD_BAND_WARN_PROVISIONAL then return "warning" end
	return "positive"
end

-- A stop's label in the field: "H" for the group's hub (not for a group
-- that does not stop there), else its number in the lines tab's list
-- (model.listNumbers), else "–" (a stop not in the group's list: one the
-- game's line has only, spec 11.40 補った点 "番号の無い停留所の札"). The
-- second answer: the stop's name (the tag's tooltip, spec 11.40 5), nil
-- when the window has none.
local function recordLabeller(m, g)
	local nums = model.listNumbers(m, g)
	local info = model.routeInfo(m, g)
	local byGroup, names = {}, {}
	for _, order in ipairs(info.orders or {}) do
		for _, st in ipairs(order) do
			local key = st.entity ~= nil and tostring(st.entity) or nil
			if key and byGroup[key] == nil and nums[st.id] ~= nil then byGroup[key] = tostring(nums[st.id]) end
			if key and names[key] == nil and type(st.name) == "string" then names[key] = st.name end
		end
	end
	local hubGroup = nil
	if not g.noHub then
		local hub = model.groupHub(m, g)
		hubGroup = hub and hub.group ~= nil and tostring(hub.group) or nil
		if hubGroup and type(hub.name) == "string" then names[hubGroup] = hub.name end
	end
	return function(group)
		local key = group ~= nil and tostring(group) or nil
		if key == nil then return "–", nil end
		if hubGroup and key == hubGroup then return "H", names[key] end
		return byGroup[key] or "–", names[key]
	end
end

-- The line k's stops as the game has them now (station groups in order;
-- m.live.lineStops), nil when not read.
local function liveLineGroups(m, g, k)
	local ls = m.live and m.live.lineStops and m.live.lineStops[g.id]
	local stops = type(ls) == "table" and ls[k] or nil
	if type(stops) ~= "table" or #stops == 0 then return nil end
	local out = {}
	for j, st in ipairs(stops) do
		if type(st) ~= "table" or st.group == nil then return nil end
		out[j] = st.group
	end
	return out
end

-- The record a row's field shows and its note (spec 11.40 6-8, S12): the
-- record (turned to the line's stops when the hub was put first; nil when
-- stale, not read or none), whether a leg has no pass / a pass, the note,
-- blank, the stops (the game's line's now, else the record's) and the
-- line. nil for a row with no line. One place for model.recordRows and
-- model.recordAverage, so the record's button shows a number exactly when
-- the field shows values (spec 11.66).
local function recordShown(m, g, k)
	local line = type(g) == "table" and type(g.lines) == "table" and g.lines[k] or nil
	if line == nil then return nil end
	local R = m.recRead
	local rec = R and type(R.lines) == "table" and R.lines[line] or nil
	local stops = liveLineGroups(m, g, k)
	local shown, stale = rec, false
	if rec and stops then
		local how, by = occlog.sameSig(rec.stops, stops)
		if how == "rotated" then
			shown = occlog.rotate(rec, by)
		elseif how ~= "same" then
			shown, stale = nil, true
		end
	end
	if not stops and rec then stops = rec.stops end
	stops = stops or {}
	local unread = R ~= nil and R.unread == true
	if unread then shown = nil end
	-- anyPass: a leg has a pass. A line's row with none is fresh too (spec
	-- 11.40 f: "作った・作り直した直後"): the GUI script keeps an empty row
	-- for a line taken again (resets, laps 0), not none until a pass
	local anyEmpty, anyPass = false, false
	if shown then
		for i = 1, #shown.stops do
			if #(shown.legs[i] or {}) == 0 then anyEmpty = true else anyPass = true end
		end
	end
	local note
	if unread then note = "unread"
	elseif R and R.off then note = "off"
	elseif stale then note = "stale"
	elseif not rec or not anyPass then note = "fresh"
	elseif anyEmpty then note = "none" end
	-- (off with a record that is stale or not there: no values to keep)
	local blank = shown == nil or (note ~= nil and note ~= "off")
	return { line = line, shown = shown, note = note, blank = blank, stops = stops }
end

-- The number of a row's record button (spec 11.66): { avg (the legs'
-- averages, unrounded, averaged with each leg alike and rounded:
-- occlog.lineAvg; an out-and-back's both ways in one number; nil when the
-- field shows no values: model.recordRows' blank, or no leg with a pass),
-- laps (occlog.laps: the tooltip's "直近 {n} 回"), blank }. From the
-- record the window read last (model.readRecord); no game call.
function model.recordAverage(m, g, k)
	local s = recordShown(m, g, k)
	if not s then return { laps = 0, blank = true } end
	local avg = (not s.blank and s.shown) and occlog.lineAvg(s.shown) or nil
	return { avg = avg, laps = s.shown and occlog.laps(s.shown) or 0, blank = s.blank }
end

-- What a row's field shows (spec 11.40 5-9, S12): nil for a row with no
-- line, else
--   { line, k, note = nil | "unread" | "off" | "stale" | "fresh" | "none"
--     (the first that holds, in this order: 6-8), blank (the values are
--     drawn "–": every note but off, and off with no record shown), laps (the head's "記録 {n} 回": the
--     legs' least passes, KEEP at most), trip (an out-and-back drawn as
--     the way out over the way back), cols (the legs' columns), rows (on
--     how many rows they go, perRow = model.recordLegsPerRow() a row),
--     legs = { { leg (the line's, 1-based), col, dir "go" | "back", from,
--       to (station groups), num, toNum (their labels), pct (the average,
--       rounded; nil with no pass), band, full (full passes), n } } (an
--       out-and-back: its pairs, the way out then back, of one col),
--     stops = { { group, num, name (the tag's tooltip; nil none), wait (the average waiting, rounded; an
--       out-and-back's stop twice on the line: the two summed), col (the
--       stop before leg col), turn (the far end of an out-and-back),
--       again (a loop's first stop once more at its end) } } }.
-- The stops are the game's line's now (m.live.lineStops), else the
-- record's. A record turned against them (the hub put first: the GUI
-- script turns it at its next list) is shown turned; one of another order
-- is stale until the GUI script takes it again. The row's occupancy
-- number is model.recordAverage, of the same record (spec 11.66).
function model.recordRows(m, g, k)
	local s = recordShown(m, g, k)
	if not s then return nil end
	local shown, stops = s.shown, s.stops
	local out = { line = s.line, k = k, legs = {}, stops = {}, laps = shown and occlog.laps(shown) or 0, cols = 0, rows = 0,
		perRow = model.recordLegsPerRow(), note = s.note, blank = s.blank }
	local n = #stops
	if n == 0 then return out end
	local label = recordLabeller(m, g)
	local function leg(i, dir, col)
		local from, to = stops[i], stops[i % n + 1]
		local pct, cnt, full = nil, 0, 0
		if shown then
			pct, cnt = occlog.legAvg(shown, i)
			full = occlog.fullCount(shown, i)
		end
		return { leg = i, col = col, dir = dir, from = from, to = to, num = (label(from)), toNum = (label(to)), pct = pct,
			band = model.recordBand(pct), full = full, n = cnt }
	end
	local function wait(i)
		if not shown then return nil end
		return (occlog.waitAvg(shown, i))
	end
	local trip = g.kind == "p2p" and occlog.roundTrip(stops) or nil
	if trip then
		out.trip = true
		for c, p in ipairs(trip.pairs) do
			out.legs[#out.legs + 1] = leg(p.go, "go", c)
			out.legs[#out.legs + 1] = leg(p.back, "back", c)
		end
		out.cols = #trip.pairs
		for j = 1, trip.turn do
			local w = wait(j)
			if j > 1 and j < trip.turn then
				-- its two calls, the way out's and the way back's
				local w2 = wait(n + 2 - j)
				if w and w2 then w = w + w2 else w = w or w2 end
			end
			local num, name = label(stops[j])
			out.stops[j] = { group = stops[j], num = num, name = name, wait = w, col = j, turn = j == trip.turn or nil }
		end
	else
		for i = 1, n do out.legs[i] = leg(i, "go", i) end
		out.cols = n
		for i = 1, n do
			local num, name = label(stops[i])
			out.stops[i] = { group = stops[i], num = num, name = name, wait = wait(i), col = i }
		end
		-- the line runs back to its first stop: drawn once more at the end
		local num1, name1 = label(stops[1])
		out.stops[n + 1] = { group = stops[1], num = num1, name = name1, wait = wait(1), col = n + 1, again = true }
	end
	out.rows = math.ceil(out.cols / out.perRow)
	return out
end

------------------------------------------------------------------------
-- the warnings' record (the logging policy: when the player is warned,
-- the values the warning was judged on)
------------------------------------------------------------------------

-- What a group is warned of now, and the values the warnings come from:
-- { on = { names }, why = { values } } (why flat: the record keeps three
-- tables deep). The names, and their values in why:
--   noRoad: stops with a leg that has no way (stops; legs: the legs with no
--     way, line k, leg i, from, to, the search's source);
--   tooFar: the tram-only stops with such a leg whose streets were not
--     read (tooFar: their ids);
--   hubNoRoad: the hub has such a leg (hubOff: the hub is on no street);
--   noWayLegs: legs with no way (noWayLegs: how many; legs);
--   missing: the ends of an out-and-back with no place to turn back the
--     planner found (missing: key, the stop, why "nosnap" = on no street
--     of the tram's graph / "noturn" = no dead end or ring within reach,
--     the reach in m);
--   missingTurns: those of them the section warns of (model.turnWarnings;
--     missingTurns: their keys);
--   noDepot: no tram depot in the town; depotNoWay: none reaches the
--     lines' streets (depotTried: each depot's id, entries = the nodes it
--     was searched from, all = they were looked for among all its nodes
--     near it, its own streets giving none);
--   noPath: the lines the build found no way on (noPath: their k);
--   oneWay: the one-way streets the first line runs on (oneWay: their ids).
-- Pure Lua on what the window worked out (routeInfo, track: kept).
function model.warnState(m, g)
	local on, why = {}, {}
	local okI, info = pcall(model.routeInfo, m, g)
	if okI and type(info) == "table" then
		local noRoad = {}
		for id in pairs(info.noRoad or {}) do noRoad[#noRoad + 1] = id end
		table.sort(noRoad, function(a, b) return tostring(a) < tostring(b) end)
		local legs = {}
		for k, list in ipairs(info.legs or {}) do
			for i, lg in ipairs(list) do
				if not lg.w and lg.source ~= "pending" and not lg.waitHub then
					legs[#legs + 1] = { k = k, i = i, from = lg.from, to = lg.to, source = lg.source }
				end
			end
		end
		if #legs > 0 then why.legs = legs end
		if #noRoad > 0 then
			on[#on + 1] = "noRoad"
			why.stops = noRoad
		end
		local tooFar = {}
		for id in pairs(info.tooFar or {}) do tooFar[#tooFar + 1] = id end
		table.sort(tooFar, function(a, b) return tostring(a) < tostring(b) end)
		if #tooFar > 0 then
			on[#on + 1] = "tooFar"
			why.tooFar = tooFar
		end
		if info.hubNoRoad then
			on[#on + 1] = "hubNoRoad"
			why.hubOff = info.hubOff == true
		end
		if (info.noWayLegs or 0) > 0 then
			on[#on + 1] = "noWayLegs"
			why.noWayLegs = info.noWayLegs
		end
	end
	if planMod.mode(g) == "tram" then
		local okT, t = pcall(model.track, m)
		local tg = okT and t and t.groups and t.groups[g.id] or nil
		if tg then
			if #(tg.missingTurns or {}) > 0 then
				local list = {}
				for _, mt in ipairs(tg.missingTurns) do
					list[#list + 1] = { key = mt.key, stop = mt.name, why = mt.why, reach = roads.TURN_REACH }
				end
				on[#on + 1] = "missing"
				why.missing = list
				local okW, warned = pcall(model.turnWarnings, m, g)
				if okW and #warned > 0 then
					local keys = {}
					for _, mt in ipairs(warned) do keys[#keys + 1] = mt.key end
					on[#on + 1] = "missingTurns"
					why.missingTurns = keys
				end
			end
			if tg.noDepot then on[#on + 1] = "noDepot" end
			if tg.depotNoWay then
				on[#on + 1] = "depotNoWay"
				why.depotTried = tg.depotTried or {}
			end
		end
		local np = model.noPath(m, g)
		if #np > 0 then
			on[#on + 1] = "noPath"
			why.noPath = np
		end
		-- the legs whose track is cut (spec 3.3, 8.1, 11.50)
		local okC, cut = pcall(model.trackCut, m, g)
		if okC and cut then
			local list = {}
			for _, l in ipairs(cut.legs) do
				list[#list + 1] = { k = l.k, i = l.i, problem = l.problem, newTrack = #l.streets }
			end
			on[#on + 1] = "trackCut"
			why.trackCut = list
		end
		-- why its 標準 is grey (spec 3.9, 8, 11.51 補った点 18): the reason
		-- and how many legs, so a change of either is one entry. Not "new":
		-- every tram group with no tram lines is so, no judgement of the
		-- streets (an entry for each new tram group would say nothing)
		local okV, vb = pcall(model.vanillaBlocked, m, g)
		if okV and vb and vb.why ~= "new" then
			on[#on + 1] = "vanillaBlocked"
			why.vanillaBlocked = { why = vb.why, legs = #(vb.legs or {}) }
		end
	end
	local okO, ways = pcall(model.oneWay, m, g)
	if okO and #ways > 0 then
		on[#on + 1] = "oneWay"
		why.oneWay = ways
	end
	return { on = on, why = why }
end

-- one text of plain values, the keys sorted (to tell a change)
local function sigOf(v)
	if type(v) ~= "table" then return tostring(v) end
	local keys = {}
	for k in pairs(v) do keys[#keys + 1] = k end
	table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
	local parts = {}
	for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. "=" .. sigOf(v[k]) end
	return "{" .. table.concat(parts, ",") .. "}"
end

-- Records in the record (trace.lua) one entry "warn.change" for each group
-- whose warnings or their values changed since the last call: { group,
-- name, on (the names now), came, went (names), and warnState's why }. Nothing while they stay the same; a group seen first with none is
-- no change. m.refreshLive calls it (every 2 s while the window is open).
function model.noteWarnings(m)
	if type(m) ~= "table" or type(m.state) ~= "table" then return 0 end
	m.warnSeen = m.warnSeen or {}
	local n = 0
	for _, g in ipairs(m.state.groups or {}) do
		local okW, w = pcall(model.warnState, m, g)
		if not okW then
			read.log("model:warnstate", "a group's warnings not worked out: " .. tostring(w), "warn",
				{ what = "warnState (no warn.change for it)", group = g.id, got = tostring(w) })
			w = nil
		end
		if w then
		local sig = sigOf(w)
		local before = m.warnSeen[g.id]
		if (before and before.sig or sigOf({ on = {}, why = {} })) ~= sig then
			local was = {}
			for _, name in ipairs(before and before.on or {}) do was[name] = true end
			local now, came, went = {}, {}, {}
			for _, name in ipairs(w.on) do
				now[name] = true
				if not was[name] then came[#came + 1] = name end
			end
			for _, name in ipairs(before and before.on or {}) do
				if not now[name] then went[#went + 1] = name end
			end
			local data = { group = g.id, name = g.name, on = w.on, came = came, went = went }
			for k, v in pairs(w.why) do data[k] = v end
			pcall(trace.add, "warn.change", data, { level = "info" })
			n = n + 1
		end
		m.warnSeen[g.id] = { sig = sig, on = w.on }
		end
	end
	return n
end

function model.liveVehicles(m, g)
	return m.live and m.live.vehicles[g.id] or {}
end

model.DEPOT_EVERY = 10


-- The lines (k: 1, a loop both ways' second 2) of a tram group whose
-- stops the game found no way to at the group's last build, in order.
-- Only the build checks them (game_build's read.lineProblems), so they are
-- told until the group is built again: a build changes g.built, and the
-- answer kept is for the g.built it was found with. In memory only, as the
-- track's failures (model.trackFailed). A bus group is never checked.
function model.noPath(m, g)
	local p = m.noPath and m.noPath[g.id]
	if not p or p.sig == nil or p.sig ~= g.built or planMod.mode(g) ~= "tram" then return {} end
	local out = {}
	for _, k in ipairs(p.lines) do out[#out + 1] = k end
	table.sort(out)
	return out
end

-- The ends of a tram group's out-and-back with no place to turn back
-- (model.track's missingTurns, { {key, name} }) that its section warns
-- of. A built group whose lines have a path (no model.noPath) runs in the
-- game already: the trams turn back somewhere the planner did not find
-- (in a played game nothing was wrong with the line), so it is
-- not warned of (spec 5.6, 11.33). A group not built or changed is: the
-- warning says where the build lays no track to turn back. Nor is a built
-- one left out whose line BHP made by its own way (spec 5.6 11.44).
function model.turnWarnings(m, g)
	local tg = model.track(m).groups[g.id]
	local list = tg and tg.missingTurns or {}
	if #list == 0 then return {} end
	if planMod.status(m.state, g) == "built" and g.routeMark ~= true and #model.noPath(m, g) == 0 then return {} end
	return list
end

-- The game's problems of a built group's lines read now (read.
-- lineProblemInfo; model.refreshLive's every 2 s, and the build's press for
-- the groups whose track is cut, spec 4.5, 11.50): the rows model.
-- lineWarnings keeps, and the window's sig parts. Main thread.
function model.readProblems(g)
	local warns, sig = {}, {}
	for k, line in ipairs(type(g) == "table" and g.lines or {}) do
		local w = read.lineProblemInfo and read.lineProblemInfo(line) or nil
		if type(w) == "table" and type(w.legs) == "table" and #w.legs > 0 then
			local pl = type(w.problemLegs) == "table" and w.problemLegs or {}
			warns[#warns + 1] = { line = line, k = k, n = #pl, legs = w.legs, problemLegs = pl,
				stops = type(w.stops) == "table" and w.stops or {} }
			local parts = {}
			for _, l in ipairs(w.legs) do parts[#parts + 1] = tostring(l.stop) .. tostring(l.problem or l.kind) end
			sig[#sig + 1] = "w" .. line .. ":" .. table.concat(parts, ",")
		end
	end
	return warns, sig
end

-- The base game's problems of a built group's lines (model.refreshLive):
-- { {line, k, n (entries with a problem), legs (present.lineLegs),
-- problemLegs (present.problemLegs), stops ({ name, group })} }, a line
-- with none left out; empty when its lines have none.
function model.lineWarnings(m, g)
	return m.live and m.live.warnings and m.live.warnings[g.id] or {}
end

------------------------------------------------------------------------
-- spec 11.50 (BHP-107): the legs of a built tram line whose track is cut,
-- and the section's short rows of the lines' problems
------------------------------------------------------------------------

-- The game's problems that are a leg without a path (present.lineLegs'
-- problem): only these make a cut leg (spec 3.3; the alternatives' too,
-- 11.50 補った点 21).
model.CUT_PROBLEMS = { noPath = true, noPathFromAlternative = true, noPathToAlternative = true }

-- The BHP leg each leg of a game line is (spec 3.3, 11.50 補った点 6), by
-- the station groups at its two ends: the n-th leg of the game line from
-- A to B is the n-th leg of BHP's from A to B (an out-and-back's way back
-- has its own pair; a pair twice in a line, one to one in order).
--   lineGroups: the game line's stops' station groups in order (its last
--     leg back to its first)
--   bhpPairs: BHP's legs in order, { from, to } (station groups)
--   hubAlias: { [group] = true } read as one stop, the hub (the hub's
--     station and the bus stop its lines start at)
-- Returns { [game stop s] = BHP leg i } (nil: no such leg). Pure Lua; nil,
-- junk and userdata give {}.
function model.matchProblemLegs(lineGroups, bhpPairs, hubAlias)
	local out = {}
	if type(lineGroups) ~= "table" then return out end
	local function norm(x)
		if type(hubAlias) == "table" and x ~= nil and hubAlias[x] then return "hub" end
		return x
	end
	local idx, seen = {}, {}
	for i, p in ipairs(type(bhpPairs) == "table" and bhpPairs or {}) do
		if type(p) == "table" then
			local key = tostring(norm(p.from)) .. ">" .. tostring(norm(p.to))
			seen[key] = (seen[key] or 0) + 1
			idx[key .. "#" .. seen[key]] = i
		end
	end
	local groups = {}
	for _, x in ipairs(lineGroups) do groups[#groups + 1] = x end
	local n = #groups
	local at = {}
	for s = 1, n do
		local key = tostring(norm(groups[s])) .. ">" .. tostring(norm(groups[s % n + 1]))
		at[key] = (at[key] or 0) + 1
		out[s] = idx[key .. "#" .. at[key]]
	end
	return out
end

-- The game's problems of line k of a group as model.refreshLive read them
-- (model.lineWarnings' row), nil when it has none.
local function problemsOf(m, g, k)
	for _, w in ipairs(model.lineWarnings(m, g)) do
		if w.k == k then return w end
	end
	return nil
end

-- The hub's station groups as one stop (model.matchProblemLegs): the
-- hub's, and the first stop of a line that starts at the hub when it is no
-- stop of the plan (the hub's bus stop the build placed).
local function hubAliasOf(m, g, hub, groups)
	local alias = {}
	if hub and hub.group ~= nil then alias[hub.group] = true end
	if not g.noHub and type(groups) == "table" and groups[1] ~= nil then
		local isStop = false
		for _, s in ipairs(planMod.groupStops(m.state, g.id)) do
			if s.entity ~= nil and s.entity == groups[1] then isStop = true end
		end
		if not isStop then alias[groups[1]] = true end
	end
	return alias
end

-- The legs of a group's lines with a game problem, set against BHP's legs
-- of each line (model.matchProblemLegs): { [k] = { [game stop s] = BHP
-- leg i }, seq = { [k] = the line's stops (route.lineStops) } }.
local function matchedLegs(m, g)
	local info = model.routeInfo(m, g)
	local hub = model.groupHub(m, g)
	local out, seqs = {}, {}
	for k, order in ipairs(info.orders or {}) do
		local seq = route.lineStops(g.kind, hub, order, g.noHub)
		seqs[k] = seq
		local p = problemsOf(m, g, k)
		if p then
			local ents = seqEntities(seq, hub)
			local pairsK = {}
			for i = 1, #seq do pairsK[i] = { from = ents[i], to = ents[i % #seq + 1] } end
			local groups = {}
			for s, st in ipairs(p.stops or {}) do groups[s] = type(st) == "table" and st.group or nil end
			out[k] = model.matchProblemLegs(groups, pairsK, hubAliasOf(m, g, hub, groups))
		end
	end
	return out, seqs, info
end

-- Whether line k of a built group had no vehicle at the last read
-- (model.refreshLive): false while the number of any of its lines is not
-- known (no read yet, the game did not answer, a line gone: the build
-- writes every line of a group, so it would make that one again).
local function emptyLine(m, g, k)
	local lines = type(g.lines) == "table" and g.lines or {}
	local counts = type(m.live) == "table" and m.live.lineCounts or nil
	if type(counts) ~= "table" or lines[k] == nil then return false end
	for _, line in ipairs(lines) do if counts[line] == nil then return false end end
	return counts[lines[k]] == 0
end

-- The problem of a cut leg the game tells none of: its line has no
-- vehicle, and the TRAM search found no way (spec 3.3, 11.98). No name of
-- the game's problems.
model.CUT_NO_TRAM = "noTram"

-- A built tram group's legs whose track is cut (spec 3.3, 4.5, 11.50,
-- 11.98: show where the track is missing): a group
-- built and unchanged with BHP's mark (markedLine), a leg the game tells
-- a path problem of (model.CUT_PROBLEMS) or, on a line with no vehicle the
-- game tells no problem of (BHP-145: it may not check one), a leg
-- its TRAM search found no way for; that is a leg of BHP's own way
-- found ("bhp", or "lineBhp" between the game's terminals; not bhpMiss)
-- running on streets without track (newTrack). { legs = { {k, i, from, to
-- (the leg's stop ids, the hub "hub"), line, stop (the line's stop
-- the leg leaves), problem (the game's, or model.CUT_NO_TRAM), streets
-- (newTrack's ids: the red)} },
-- streets (how many, each once), emptyOnly (every leg model.CUT_NO_TRAM),
-- inBuild (the next 路線を作る takes it:
-- the group can be built, 4.5) }; nil for any other group or none cut.
-- Pure Lua: the recipes ask it.
function model.trackCut(m, g)
	if type(m) ~= "table" or type(g) ~= "table" or type(m.state) ~= "table" or not markedLine(m, g) then return nil end
	-- (most groups end here: this runs for each at every draw)
	local some = #model.lineWarnings(m, g) > 0
	for k = 1, #(g.lines or {}) do some = some or emptyLine(m, g, k) end
	if not some then return nil end
	local match, _, info = matchedLegs(m, g)
	local out = { legs = {}, streets = 0, emptyOnly = true }
	local seen = {}
	-- leg i of line k, leaving its stop, when BHP's way of it needs track
	local function add(k, i, stop, problem)
		local lg = i and info.legs and info.legs[k] and info.legs[k][i] or nil
		if type(lg) == "table" and (lg.source == "bhp" or lg.source == "lineBhp")
			and not lg.bhpMiss and type(lg.newTrack) == "table" and #lg.newTrack > 0 then
			local streets = {}
			for _, id in ipairs(lg.newTrack) do
				-- (a street of newTrack that has track in the streets read
				-- now is none: the build laid it, BHP-108; one not
				-- read stays, as the way said)
				local e = type(m.streetById) == "table" and m.streetById[id] or nil
				if not (type(e) == "table" and track.satisfies(e.track or "none", "plain")) then
					streets[#streets + 1] = id
					if not seen[id] then
						seen[id] = true
						out.streets = out.streets + 1
					end
				end
			end
			if #streets > 0 then
				if problem ~= model.CUT_NO_TRAM then out.emptyOnly = false end
				out.legs[#out.legs + 1] = { k = k, i = i, from = lg.from, to = lg.to, line = g.lines and g.lines[k] or nil,
					stop = stop, problem = problem, streets = streets }
			end
		end
	end
	for k = 1, #(info.orders or {}) do
		local p = problemsOf(m, g, k)
		if p then
			for _, pl in ipairs(p.legs or {}) do
				if model.CUT_PROBLEMS[pl.problem] then add(k, match[k] and match[k][pl.stop] or nil, pl.stop, pl.problem) end
			end
		elseif m.vanillaOn and emptyLine(m, g, k) then
			-- (a line with vehicles runs by the game's word alone: BHP's way
			-- may only be a nearer one that needs track)
			for i, lg in ipairs((model.tramAnswer(m, g, k))) do
				if type(lg) == "table" and lg.source == "none" then add(k, i, i, model.CUT_NO_TRAM) end
			end
		end
	end
	if #out.legs == 0 then return nil end
	-- (fixable: the build can rewrite it on the game line's platforms of
	-- now, model.relayFix; not: no 作り直し, the player lays the track)
	local fix = m.live and type(m.live.relayFix) == "table" and m.live.relayFix[g.id] or nil
	out.fixable = fix == nil
	out.why = fix and fix.why or nil
	out.inBuild = out.fixable and planMod.buildable(m.state, g)
	return out
end

-- Whether the build can rewrite a built marked tram group's lines on the
-- game line's platforms of now (spec 4.5, 11.50,
-- so a stop the player put in the line is not taken off and a way is not
-- written over platforms it does not meet): nil when it can, or { k, why
-- ("notSame": the line's stops are not the plan's; "noNode": a platform's
-- node does not read) } for the first line that cannot. A line not read
-- ("noLine") is no reason: the build searches the planned platforms then.
-- warns: the group's problems as just read (model.readProblems); none,
-- nil, but for a group cut with no vehicle (empty: model.relayFixEmpty).
-- Main thread (read.lineStops, read.lineNodes).
function model.relayFix(m, g, warns, empty)
	if type(m) ~= "table" or type(g) ~= "table" or not markedLine(m, g) then return nil end
	if not empty and (type(warns) ~= "table" or #warns == 0) then return nil end
	local info = model.routeInfo(m, g)
	local hub = model.groupHub(m, g)
	for k, order in ipairs(info.orders or {}) do
		local seq = route.lineStops(g.kind, hub, order, g.noHub)
		local _, why = model.lineFixed(g.lines and g.lines[k] or nil, seqEntities(seq, hub), g.noHub)
		if why == "notSame" or why == "noNode" then return { k = k, why = why } end
	end
	return nil
end

-- One record entry when a group's model.relayFix answer changes (info:
-- relay.fix { group, fixable, k, why }), none while it stays.
function model.noteRelayFix(m, g, fix)
	m.relayFixSeen = type(m.relayFixSeen) == "table" and m.relayFixSeen or {}
	local key = fix and (tostring(fix.k) .. ":" .. tostring(fix.why)) or "ok"
	local before = m.relayFixSeen[g.id]
	if before == key or (before == nil and key == "ok") then return end
	m.relayFixSeen[g.id] = key
	pcall(trace.add, "relay.fix", { group = g.id, fixable = fix == nil, k = fix and fix.k or nil,
		why = fix and fix.why or nil }, { level = "info" })
end

-- model.relayFix of the groups the game tells no problem of whose lines are
-- cut with no vehicle on them (spec 11.98), into m.live.relayFix; the
-- groups with a problem have theirs where the problems are read. Returns
-- the window's sig parts of those not fixable. Main thread.
function model.relayFixEmpty(m)
	local sig = {}
	if type(m.live) ~= "table" then return sig end
	m.live.relayFix = m.live.relayFix or {}
	for _, g in ipairs(m.state.groups) do
		if #model.lineWarnings(m, g) == 0 then
			local okC, cut = pcall(model.trackCut, m, g)
			if okC and cut then
				local okF, fix = pcall(model.relayFix, m, g, nil, true)
				fix = okF and fix or nil
				m.live.relayFix[g.id] = fix
				if fix then sig[#sig + 1] = "f" .. tostring(g.id) .. ":" .. tostring(fix.k) .. fix.why end
				model.noteRelayFix(m, g, fix)
			end
		end
	end
	return sig
end

-- The game's problem of each BHP leg of a built group's lines (paths'
-- problem, spec 8, 11.50): { [k] = { [i] = the problem (present.lineLegs'
-- problem, or its kind) } }, by model.matchProblemLegs; {} when none.
-- Pure Lua.
function model.legProblems(m, g)
	local out = {}
	if type(m) ~= "table" or type(g) ~= "table" or not g.built or #model.lineWarnings(m, g) == 0 then return out end
	local match = matchedLegs(m, g)
	for k, at in pairs(match) do
		local p = problemsOf(m, g, k)
		for _, pl in ipairs(p and p.legs or {}) do
			local i = at[pl.stop]
			if i ~= nil then
				out[k] = out[k] or {}
				out[k][i] = out[k][i] or pl.problem or pl.kind
			end
		end
	end
	return out
end

-- The groups the next 路線を作る rewrites for their cut track (spec 4.5,
-- 11.50): { [gid] = true } of the groups with model.trackCut that can be
-- built. Pure Lua.
function model.relayGroups(m)
	local out = {}
	for _, g in ipairs(type(m) == "table" and type(m.state) == "table" and m.state.groups or {}) do
		local okC, cut = pcall(model.trackCut, m, g)
		if okC and cut and cut.inBuild then out[g.id] = true end
	end
	return out
end

-- Whether the build makes or rewrites a group (spec 4.5 対象, 11.50: the
-- one judgement of the build side): new or changed, or built with its
-- track cut (relay: model.relayGroups' set; nil: none) or with a better way
-- (updates: model.routeUpdateGroups', spec 11.89), and buildable.
function model.inBuild(m, g, relay, updates)
	if not planMod.buildable(m.state, g) then return false end
	-- (a tram group on 標準 with a leg without track, or not asked: left
	-- out, spec 3.9 4.5 11.51)
	-- (while a build runs, its own set as judged at the press: the streets
	-- read again since drop the ways asked, m.buildSkip)
	if m.buildSkip then
		if m.buildSkip[g.id] then return false end
	elseif model.buildBlock(m, g) then
		return false
	end
	if planMod.status(m.state, g) ~= "built" then return true end
	return type(relay) == "table" and relay[g.id] == true or type(updates) == "table" and updates[g.id] == true
end

-- The groups the build leaves out though changed (model.buildBlock): {
-- [gid] = its buildBlock }. Pure Lua.
function model.buildBlocks(m)
	local out = {}
	for _, g in ipairs(type(m) == "table" and type(m.state) == "table" and m.state.groups or {}) do
		local okB, b = pcall(model.buildBlock, m, g)
		if okB and b and planMod.buildable(m.state, g) then out[g.id] = b end
	end
	return out
end

-- The build button's counts (plan.buildCounts with the cut groups as
-- rebuilt, spec 4.5, 11.50; the groups model.buildBlock leaves out not
-- counted, 11.51): new, rebuild, relay (the set), updates (the groups with a
-- better way, rebuilt too, 11.89; told: only those of this set, a press's).
-- toldRelay: a press's too, the groups the button told of as cut: one cut
-- with no vehicle (trackCut's emptyOnly) not in it is left out (spec 11.98).
function model.buildCounts(m, told, toldRelay)
	local relay = model.relayGroups(m)
	if type(toldRelay) == "table" then
		for _, g in ipairs(m.state.groups) do
			if relay[g.id] and not toldRelay[g.id] and model.trackCut(m, g).emptyOnly then relay[g.id] = nil end
		end
	end
	local skip = {}
	for gid in pairs(model.buildBlocks(m)) do skip[gid] = true end
	local updates = model.routeUpdateGroups(m)
	if type(told) == "table" then
		for gid in pairs(updates) do if not told[gid] then updates[gid] = nil end end
	end
	local again = {}
	for gid in pairs(relay) do again[gid] = true end
	for gid in pairs(updates) do again[gid] = true end
	local new, rebuild = planMod.buildCounts(m.state, again, skip)
	return new, rebuild, relay, updates
end

-- Why 標準 cannot be chosen for a tram group now (spec 3.9, 11.51; the
-- grey 標準): nil when it can, and for a bus group; else { why, legs }:
--   "new": its lines are no tram lines (none yet, or a bus group's it was
--     made a tram from, plan.tramLines): it is カスタム;
--   "noSearch": the game's search cannot be asked (m.vanillaOn false);
--   "wait": the TRAM search of its stops as they are now not asked yet
--     (model.prepareWays: the next working out of the ways);
--   "noTrack": a leg the TRAM search found no way for by the track there
--     is (not "vanilla": none, or a stop without a vehicle node), legs = {
--     {k, i, from, to} } (the leg's stop ids, the hub "hub"), the lines in
--     order.
-- The search is the one the map draws a 標準 group by (its lineKey) and,
-- on カスタム, the game's way of its lines (its gameKey, model.prepareWays):
-- from the line's terminals while its stops and order are as built, else
-- from the stops (補った点 1・3). Pure Lua: the recipes ask it.
function model.vanillaBlocked(m, g)
	if type(m) ~= "table" or type(g) ~= "table" or type(m.state) ~= "table" or planMod.mode(g) ~= "tram" then
		return nil
	end
	if not planMod.tramLines(g) then return { why = "new", legs = {} } end
	if not m.vanillaOn then return { why = "noSearch", legs = {} } end
	local info = model.routeInfo(m, g)
	local hub = model.groupHub(m, g)
	local own = model.ownWays(m, g)
	local out = { why = "noTrack", legs = {} }
	for k, order in ipairs(info.orders or {}) do
		local seq = route.lineStops(g.kind, hub, order, g.noHub)
		if #seq > 0 then
			local key = own and model.gameKey(m, g, k, seq, hub) or model.lineKey(m, g, k, seq, hub)
			local vl = type(m.vlines) == "table" and m.vlines[key] or nil
			if type(vl) ~= "table" or type(vl.legs) ~= "table" then return { why = "wait", legs = {} } end
			local function idOf(s)
				if s == nil then return nil end
				if s == hub or s.id == nil then return "hub" end
				return s.id
			end
			for i = 1, #seq do
				local lg = vl.legs[i]
				if type(lg) ~= "table" or lg.source ~= "vanilla" then
					out.legs[#out.legs + 1] = { k = k, i = i, from = idOf(seq[i]), to = idOf(seq[i % #seq + 1]) }
				end
			end
		end
	end
	if #out.legs == 0 then return nil end
	return out
end

-- The section's rows of a group's planned ways (spec 6.1, 11.52), in
-- order: { key, text, tip, warn (yellow; else grey) }:
--   BHP_HUB_NOROAD: the hub is on no street (hubOff, BHP-22);
--   BHP_NOROAD_N: stops with a leg off the roads (routeInfo's noRoad; a
--     tram group on 標準's legs without track not among them, 11.52 6);
--   BHP_STOP_TOOFAR: a tram-only stop too far from the town for its streets
--     to be read (routeInfo's tooFar), a row each;
--   BHP_NOTRACK_STD: a tram group on 標準 has a leg the TRAM search
--     found no track for (source "none"; not while it waits, 補った点 8);
--   BHP_ROUTE_AUTO_CUSTOM (grey): the group was switched to カスタム by
--     itself after an edit (model.applyAutoCustom), until the next edit;
--   BHP_ROUTE_UPDATE (grey): 路線を作る would give its lines a better way
--     (model.routeUpdate, spec 11.89); hover: the map draws it meanwhile.
-- The window draws them (ui.lua) and the e2e reads them
-- (state.groups[].routeNotes). Pure Lua.
function model.routeNotes(m, g)
	local out = {}
	if type(m) ~= "table" or type(g) ~= "table" or type(m.state) ~= "table" then return out end
	local info = model.routeInfo(m, g)
	if info.hubOff then
		out[#out + 1] = { key = "BHP_HUB_NOROAD", text = T("BHP_HUB_NOROAD"), tip = T("BHP_HUB_NOROAD_TIP"), warn = true }
	end
	local noRoad = 0
	for _ in pairs(info.noRoad or {}) do noRoad = noRoad + 1 end
	if noRoad > 0 then
		out[#out + 1] = { key = "BHP_NOROAD_N", text = T("BHP_NOROAD_N", { n = noRoad }), warn = true }
	end
	for _, s in ipairs(m.state.stops or {}) do
		if (info.tooFar or {})[s.id] then
			out[#out + 1] = { key = "BHP_STOP_TOOFAR", text = T("BHP_STOP_TOOFAR", { stop = s.name or "?" }), warn = true }
		end
	end
	if (info.noTrackLegs or 0) > 0 and standardTram(g) then
		out[#out + 1] = { key = "BHP_NOTRACK_STD", text = T("BHP_NOTRACK_STD"), warn = true }
	end
	if type(m.autoNote) == "table" and m.autoNote[g.id] then
		out[#out + 1] = { key = "BHP_ROUTE_AUTO_CUSTOM",
			text = T("BHP_ROUTE_AUTO_CUSTOM", { group = tostring(planMod.groupName(g) or g.id) }), warn = false }
	end
	local up = model.routeUpdate(m, g)
	if up then
		-- (the lengths: of the line the mouse draws, the first that differs)
		local tracks, wps = 0, false
		for _, l in ipairs(up.lines) do tracks = tracks + l.newTrack end
		-- the build writes every line of the group
		for _, line in ipairs(g.lines) do
			local t = type(m.lineTerms) == "table" and m.lineTerms[line] or nil
			if type(t) == "table" and type(t.wps) == "string" and t.wps:find("[^;]") then wps = true end
		end
		local tip = T("BHP_ROUTE_UPDATE_TIP", { old = present.km(up.lines[1].length.now),
			new = present.km(up.lines[1].length.calc) })
		if tracks > 0 then tip = tip .. "\n" .. T("BHP_ROUTE_UPDATE_TIP_TRACK", { n = tracks }) end
		if wps then tip = tip .. "\n" .. T("BHP_ROUTE_UPDATE_TIP_WP") end
		out[#out + 1] = { key = "BHP_ROUTE_UPDATE", text = T("BHP_ROUTE_UPDATE"), tip = tip, warn = false, hover = true }
	end
	return out
end

-- A tram group on 標準 whose legs a player's edit changed (g.autoCustom,
-- model.act; spec 3.9, 11.52) is switched to カスタム once the TRAM search
-- answers noTrack: its tramMode becomes bhp and the mark goes. Every leg
-- on the track (no answer of model.vanillaBlocked), noSearch or none on
-- 標準 any more: the mark goes, nothing switched. wait: the mark stays
-- for the next read. Not while a build or a purchase runs (補った点 7:
-- judged at the read after it). No Undo step (the edit's step brings back
-- 標準 with no mark), the last choice untouched (補った点 4). A switch
-- notes the group for the section's grey row (m.autoNote, until the next
-- edit, Undo, Redo, build or close: 5), one record entry route.set {
-- group, from, to, auto = true, op (the edit's name), legs (the noTrack
-- legs) } and saves the plan. Main thread: model.refreshLive and the
-- window's refresh after an edit (its join, before the draw). Returns
-- whether a group was switched.
function model.applyAutoCustom(m)
	if type(m) ~= "table" or type(m.state) ~= "table" or type(m.state.groups) ~= "table" then return false end
	if model.isBusy(m) then return false end
	local switched = false
	for _, g in ipairs(m.state.groups) do
		if type(g) == "table" and g.autoCustom then
			local vb = nil
			if planMod.mode(g) == "tram" and planMod.tramMode(g) == weights.VANILLA then
				local okB, r = pcall(model.vanillaBlocked, m, g)
				vb = okB and r or { why = "noSearch", legs = {} }
			end
			if vb and vb.why == "wait" then
				-- (the answer to come: the next read)
			elseif vb and vb.why == "noTrack" then
				local was = planMod.routeKey(g)
				local by = g.autoCustomBy
				g.tramMode = weights.BHP
				g.autoCustom, g.autoCustomBy = nil, nil
				m.autoNote = m.autoNote or {}
				m.autoNote[g.id] = true
				pcall(trace.add, "route.set", { group = g.id, from = was, to = planMod.routeKey(g), auto = true,
					op = by or "edit", legs = #(vb.legs or {}), status = planMod.status(m.state, g) }, { level = "info" })
				switched = true
			else
				g.autoCustom, g.autoCustomBy = nil, nil
			end
		end
	end
	if switched then
		m.autoCustomRev = (m.autoCustomRev or 0) + 1
		m.mapRev = (m.mapRev or 0) + 1
		model.save(m)
	end
	return switched
end

-- A stop id of model.vanillaBlocked's legs by the stop list's name (the
-- hub's for "hub").
local function blockedName(m, g, id)
	if id == "hub" then
		local okH, hub = pcall(model.groupHub, m, g)
		return okH and type(hub) == "table" and hub.name or "?"
	end
	local s = planMod.stop(m.state, id)
	return s and s.name or "?"
end

-- The grey 標準's reason (spec 6.2, 11.51): one line, of
-- model.vanillaBlocked's answer vb; nil for none.
function model.vanillaBlockedTip(m, g, vb)
	if type(vb) ~= "table" then return nil end
	if vb.why == "new" then return T("BHP_TIP_ROUTE_VANILLA_NEW") end
	if vb.why == "wait" then return T("BHP_TIP_ROUTE_VANILLA_WAIT") end
	if vb.why == "noSearch" then return T("BHP_TIP_ROUTE_VANILLA_NOSEARCH") end
	local first = type(vb.legs) == "table" and vb.legs[1] or {}
	local text = T("BHP_TIP_ROUTE_VANILLA_NOTRACK", { from = blockedName(m, g, first.from), to = blockedName(m, g, first.to) })
	if #(vb.legs or {}) > 1 then text = text .. T("BHP_LINE_MORE", { n = #vb.legs - 1 }) end
	return text
end

-- Why the build leaves a changed tram group on 標準 out (spec 3.9, 4.5,
-- 11.51 補った点 4・17): model.vanillaBlocked's { why ("noTrack", "wait",
-- "noSearch"), legs } for such a group, nil for any other (カスタム, a bus
-- group, built and unchanged). Pure Lua.
function model.buildBlock(m, g)
	if type(m) ~= "table" or type(g) ~= "table" or type(m.state) ~= "table" or not standardBuild(m, g) then
		return nil
	end
	local vb = model.vanillaBlocked(m, g)
	if not vb then return nil end
	return { why = vb.why, legs = vb.legs }
end

-- What the build button tells of the groups model.buildBlock leaves out
-- (spec 4.5, 6.2, 11.51 補った点 17; as model.needStops): label, the first
-- one's "{group}: 線路の無い区間があります" / "経路を調べています" / "ゲームの経路を
-- 調べられません", for when nothing else is to build; tip, every one's but a
-- "wait" on a line of its own, for the button's tooltip (nil: none).
-- nil, nil when none.
local BLOCK_TEXT = { noTrack = "BHP_BUILD_NOTRACK", wait = "BHP_BUILD_WAIT", noSearch = "BHP_BUILD_NOSEARCH" }
function model.buildBlockNote(m)
	if type(m) ~= "table" or type(m.state) ~= "table" then return nil, nil end
	local blocks = model.buildBlocks(m)
	local label, lines = nil, {}
	for _, g in ipairs(m.state.groups) do
		local b = blocks[g.id]
		if b and BLOCK_TEXT[b.why] then
			label = label or model.groupSentence(m, BLOCK_TEXT[b.why], g, nil, true)
			if b.why ~= "wait" then lines[#lines + 1] = model.groupSentence(m, BLOCK_TEXT[b.why], g) end
		end
	end
	return label, #lines > 0 and table.concat(lines, "\n") or nil
end

-- The TRAM search of a changed tram group on 標準 asked again now, at the
-- press (spec 4.5 11.51: "作る直前に…もう一度聞き"): each line's way under
-- the key the map and model.vanillaBlocked read (its lineKey). Main thread
-- (the game's search).
function model.askVanillaAgain(m, g)
	if not (m.vanillaOn and standardBuild(m, g)) then return end
	local info = model.routeInfo(m, g)
	local hub = model.groupHub(m, g)
	m.vlines = m.vlines or {}
	for k, order in ipairs(info.orders or {}) do
		local seq = route.lineStops(g.kind, hub, order, g.noHub)
		if #seq > 0 then
			m.vlines[model.lineKey(m, g, k, seq, hub)] = model.searchLine("tram", seqEntities(seq, hub), #seq,
				model.builtLine(m, g, k))
		end
	end
	m.vrev = (m.vrev or 0) + 1
end

-- The streets drawn red for cut track on the lines tab (spec 3.3, 11.50):
-- the street records of every group's model.trackCut, each once, in order.
function model.cutStreets(m)
	local out, seen = {}, {}
	for _, g in ipairs(type(m) == "table" and type(m.state) == "table" and m.state.groups or {}) do
		local okC, cut = pcall(model.trackCut, m, g)
		for _, l in ipairs(okC and cut and cut.legs or {}) do
			for _, id in ipairs(l.streets) do
				local e = m.streetById and m.streetById[id]
				if e and not seen[e] then
					seen[e] = true
					out[#out + 1] = e
				end
			end
		end
	end
	return out
end

-- The map lines' key of the red of cut track (BHP-108): the ids of
-- model.cutStreets in order, "" when none. The red comes from the live
-- read (m.live), which redraws no map by itself.
function model.cutKey(m)
	local ids = {}
	for i, e in ipairs(model.cutStreets(m)) do ids[i] = tostring(e.id) end
	return table.concat(ids, ",")
end

-- The section's rows of a group's lines' problems (spec 6.1, 11.50:
-- one kind of warning, BHP's own): a line at most
-- one row (present.lineNote), { k, kind, from, to, more, legs, text, tip }.
-- The legs: (a) the game's problems (model.refreshLive); a cut leg
-- (model.trackCut) "cut", first; (b) a built tram group's line the game
-- tells none of: the legs the TRAM search found no way for (model.
-- lineTramLegs' "none", BHP-69: a line with no tram, which the game does
-- not check), a cut one of them "cut" too (spec 11.98). The build's own
-- "no path" (model.noPath) is no row. The
-- names: the stop list's (the plan's stop, the hub's name), a stop not in
-- the plan the game's. Pure Lua: the recipes ask it.
function model.lineNotes(m, g)
	local out = {}
	if type(m) ~= "table" or type(g) ~= "table" or not g.built or type(m.state) ~= "table" then return out end
	local tram = planMod.mode(g) == "tram"
	-- (the hub not read, model.hub nil: its stops named "?", no error)
	local okH, hub = pcall(model.groupHub, m, g)
	if not okH or type(hub) ~= "table" then hub = {} end
	local byEntity = {}
	for _, s in ipairs(planMod.groupStops(m.state, g.id)) do
		if s.entity ~= nil then byEntity[s.entity] = s.name end
	end
	local cutAt = {}
	local okC, cut = pcall(model.trackCut, m, g)
	for _, l in ipairs(okC and cut and cut.legs or {}) do cutAt[l.k .. ":" .. l.stop] = true end
	local cutFixable = nil
	if okC and cut then cutFixable = cut.fixable end
	local okM, match, seqs = pcall(matchedLegs, m, g)
	if not okM then match, seqs = {}, {} end
	-- (the lines: the group's in the game, and for (b) its ways' lines)
	local nLines = math.max(#(g.lines or {}), #(seqs or {}))
	local two = nLines > 1
	local built = planMod.status(m.state, g) == "built"
	for k = 1, nLines do
		local legs, cuts = {}, {}
		local p = problemsOf(m, g, k)
		if p then
			local stops = p.stops or {}
			local alias = hubAliasOf(m, g, hub, (function()
				local gs = {}
				for s, st in ipairs(stops) do gs[s] = type(st) == "table" and st.group or nil end
				return gs
			end)())
			local function name(s)
				local st = stops[s]
				if type(st) ~= "table" then return "?" end
				if st.group ~= nil and alias[st.group] then return hub.name or "?" end
				return byEntity[st.group] or st.name or "?"
			end
			for _, pl in ipairs(p.legs or {}) do
				local kind = cutAt[k .. ":" .. pl.stop] and "cut" or pl.kind
				local row = { kind = kind, from = name(pl.stop), to = name(pl.stop % math.max(#stops, 1) + 1), src = "game" }
				if kind == "cut" then cuts[#cuts + 1] = row else legs[#legs + 1] = row end
			end
		elseif tram and built then
			local seq = seqs[k] or {}
			local function name(s)
				if s == nil then return "?" end
				if s.id == nil or s == hub then return hub.name or "?" end
				return s.name or "?"
			end
			-- (its ways not worked out, e.g. the hub not read: no legs)
			local okT, tl = pcall(model.lineTramLegs, m, g, k)
			for i, lg in ipairs(okT and type(tl) == "table" and tl or {}) do
				if type(lg) == "table" and lg.source == "none" then
					local row = { kind = cutAt[k .. ":" .. i] and "cut" or "noPath", from = name(seq[i]),
						to = name(seq[i % math.max(#seq, 1) + 1]), src = "tram" }
					if row.kind == "cut" then cuts[#cuts + 1] = row else legs[#legs + 1] = row end
				end
			end
		end
		for i = #cuts, 1, -1 do table.insert(legs, 1, cuts[i]) end
		local dir = two and (T(model.lineTurn(m, g, k) == "cw" and "BHP_DIR_CW" or "BHP_DIR_CCW") .. ": ") or ""
		-- (a tram group on 標準: カスタム lays the track, spec 6.1 11.51 補った点 12)
		local note = present.lineNote(legs, { T = T, dir = dir, tram = tram,
			cutTip = cutFixable == false and "BHP_LINE_CUT_TIP_TOOL" or nil,
			customTip = tram and standardTram(g) and "BHP_LINE_NOPATH_TIP_CUSTOM" or nil })
		if note then
			note.k = k
			out[#out + 1] = note
		end
	end
	return out
end

-- A built line's name in the game, as model.refreshLive last read it; nil
-- when it was not read (the line is gone, its name is empty).
function model.lineName(m, line)
	return m.live and m.live.names and m.live.names[line] or nil
end

-- A built line's frequency in seconds as model.refreshLive last read it
-- (read.lineFrequency; 0: the game's "--"); nil when not read (the line
-- is gone, a call failed, no read yet).
function model.lineFrequency(m, line)
	return m.live and m.live.freqs and m.live.freqs[line] or nil
end

function model.liveWaiting(m, g)
	return m.live and m.live.waiting[g.id] or {}
end

model.PALETTE = present.PALETTE

return model
