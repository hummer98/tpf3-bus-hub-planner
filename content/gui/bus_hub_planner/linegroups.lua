-- Bus Hub Planner: the groups the window reads from the game's lines at
-- open (pure Lua; model.readGroups gives it what game_read found).
--
-- Why: the plan kept the groups it built (their order, vehicles and hub)
-- and showed those, so a line reordered in the Line Manager or given
-- vehicles elsewhere was shown as it had been built (Newent: group 2's
-- order was not the game's, its vehicles 0 against 2 [計測]). Since
-- 2026-11-30 the state at open is what there is, only what changes after
-- it is a change, and a line is a group. So the groups are the town's bus and
-- tram lines as the game has them when the window opens, and nothing of them
-- is saved.
local present = require "hummer_bus_hub_planner::/gui/bus_hub_planner/present.lua"
local route = require "hummer_bus_hub_planner::/gui/bus_hub_planner/route.lua"

local linegroups = {}

local function distinct(seq, from, to)
	local seen = {}
	for i = from, to do
		if seen[seq[i]] then return false end
		seen[seq[i]] = true
	end
	return true
end

local function slice(seq, from, to)
	local out = {}
	for i = from, to do out[#out + 1] = seq[i] end
	return out
end

-- The form of a line's stops (station groups in the game's order):
--   { kind = "p2p", way, order } when they go out and come back the same
--   way, from wherever the game's list starts: A, B, C, B as the planner
--   writes one (route.lineStops), and B, C, B, A too, turned round (an
--   out-and-back that turns elsewhere than
--   at its start is a group too, its start only moved along); also a line of
--   one or
--   two stops. way: the stops from one end to the other, from the end met
--   first in the game's list; order: way after its first stop.
--   { kind = "loop", order } when no stop comes twice (order: the stops
--   after the first).
--   nil for any other (a stop met twice another way).
function linegroups.shape(seq)
	if type(seq) ~= "table" then return nil end
	local L = #seq
	if L == 0 or not distinct(seq, 1, math.min(L, 2)) then return nil end
	if L <= 2 then return { kind = "p2p", way = slice(seq, 1, L), order = slice(seq, 2, L) } end
	if distinct(seq, 1, L) then return { kind = "loop", order = slice(seq, 2, L) } end
	if L % 2 == 0 then
		for r = 0, L - 1 do
			local q = {}
			for i = 1, L do q[i] = seq[(i - 1 + r) % L + 1] end
			local back = true
			for i = 2, L / 2 do
				if q[L + 2 - i] ~= q[i] then back = false end
			end
			if back and distinct(q, 1, L / 2 + 1) then
				return { kind = "p2p", way = slice(q, 1, L / 2 + 1), order = slice(q, 2, L / 2 + 1) }
			end
		end
	end
	return nil
end

-- Whether b is a turned round, started anywhere (compared turned
-- round, A→B→C and B→A→C run opposite ways). Two stops or more.
function linegroups.reverseOf(a, b)
	if type(a) ~= "table" or type(b) ~= "table" or #a ~= #b or #a < 2 then return false end
	local n = #a
	for shift = 0, n - 1 do
		local same = true
		for i = 1, n do
			if a[n + 1 - i] ~= b[(i + shift - 1) % n + 1] then
				same = false
				break
			end
		end
		if same then return true end
	end
	return false
end

local function without(seq, hub)
	local out = {}
	for _, g in ipairs(seq) do
		if g ~= hub then out[#out + 1] = g end
	end
	return out
end

-- Whether two loops are one loop both ways: their stops without the hub
-- the other way round. Two or fewer stops read the same both ways, so
-- then the whole sequences (the hub's place tells the way) are compared,
-- and lines of two stops in all are never a pair (the same line twice
-- would be taken for both ways).
function linegroups.mates(a, b, hub)
	local wa, wb = without(a, hub), without(b, hub)
	if #wa >= 3 then return linegroups.reverseOf(wa, wb) end
	if #a >= 3 then return linegroups.reverseOf(a, b) end
	return false
end

-- The groups of the town's bus and tram lines.
--   lines: game_read's { [line] = { groups, points, color, veh, stops } }
--   town: { [station group] = true } the town's (read.stations' own): a
--     line with a stop that is not the town's is no group (lines outside the
--     town are not the planner's)
--   hub: the station group of the plan's hub (model.hub's group), nil
--   stopId(sg): the plan's stop id for a stop of the line (nil: none the
--     plan can hold there; then the line is no group)
--   canStart(sg): whether a line through the hub may start at sg (its own
--     first stop, g.start)
--   pos(sg): { x, y } or nil, for the direction of a loop
--   emptyMode(line, info): for a line with no vehicles, { mode = "bus" |
--     "tram", why, ... } (model.readGroups: bus, a tram when a tram depot
--     of the town reaches its stops);
--     nil or none: bus
--   orderOf(line): the number the save keeps for a line (orderstore.lua),
--     nil for one with none; not given: the groups keep the order of their
--     first line's id
-- Returns groups = { { lines = {line 1[, line 2]}, kind = "p2p" | "loop1"
-- | "loop", mode = "bus" | "tram", start = where line 1 starts (its first
-- station group; an out-and-back's end met first), order = stop ids after
-- it, noHub = true for a group whose lines do not stop at the hub (then
-- order holds every stop, start the first of them), color = line 1's {r, g,
-- b} or nil, veh = the vehicles of the mode on its line, the fewer of a
-- loop's two: a build and + buy each line up to veh, so the fewer is the
-- number that buys nothing on its own, pick = emptyMode's answer for a
-- line 1 with no vehicles, orderNo = the lowest number orderOf gave its
-- lines, nil none } } in the order of their first line's id; with orderOf,
-- by orderNo first (a group whose lines were split or joined takes the
-- lowest), those with none after them in that order, and
-- skipped = { [line] = why } for the lines of the list that are no group:
-- "nostops", "outside", "notroad", "shape", "start", "stop".
--   A line without the hub is a group that does not stop at the hub (a
-- game line without the hub is read as a
-- group with the toggle on): it starts at its first stop, an
-- out-and-back turns at its two ends. A line through the hub starts
-- there when the hub is its first stop (an out-and-back's end), else at its
-- own first stop (start; the hub is then one of its stops).
--   A loop's two lines are one group both ways when their stops without
-- the hub are the other's turned round (linegroups.reverseOf; the
-- platforms are not looked at) and they run the same mode, with the hub
-- or without (9); line 1 is the one that runs clockwise round its first
-- stop (route.signedArea), or, nearly on one line with one end clearly
-- nearer, the one that runs from that end (nearly on one line with both
-- ends about as near: clockwise; route.orient, as the planner turns its
-- loops, measured from the hub when the line stops there: BHP-112),
-- the lower id when that does not tell. Such a pair does not stop at the
-- hub only when neither line does; one of them through the hub keeps the
-- group a group of the hub, line 1's first stop its own start (as before
-- the list). Any other loop is a loop one way.
function linegroups.read(input)
	input = type(input) == "table" and input or {}
	local lines = type(input.lines) == "table" and input.lines or {}
	local town = type(input.town) == "table" and input.town or {}
	local stopId = input.stopId or function() return nil end
	local canStart = input.canStart or function() return false end
	local pos = input.pos or function() return nil end
	local hub = input.hub
	local ids = {}
	for line in pairs(lines) do
		if type(line) == "number" then ids[#ids + 1] = line end
	end
	table.sort(ids)
	-- the plan's stop ids of a list of station groups, nil when one has none
	local function idsOf(list)
		local out = {}
		for _, g in ipairs(list) do
			local id = stopId(g)
			if id == nil then return nil end
			out[#out + 1] = id
		end
		return out
	end
	local groups, skipped, loops = {}, {}, {}
	for _, line in ipairs(ids) do
		local info = type(lines[line]) == "table" and lines[line] or {}
		local seq = type(info.groups) == "table" and info.groups or {}
		local why, sh, mode, pick = nil, nil, nil, nil
		if #seq == 0 then
			why = "nostops"
		else
			for _, g in ipairs(seq) do
				if not town[g] then why = "outside" end
			end
		end
		if not why then
			mode = present.lineMode(info.veh, info.stops)
			if not mode then why = "notroad" end
		end
		if not why then
			local v = type(info.veh) == "table" and info.veh or {}
			if (present.num(v.bus) or 0) + (present.num(v.tram) or 0) + (present.num(v.other) or 0) == 0 then
				pick = input.emptyMode and input.emptyMode(line, info) or nil
				if type(pick) ~= "table" then pick = { mode = "bus" } end
				mode = pick.mode == "tram" and "tram" or "bus"
			end
			sh = linegroups.shape(seq)
			if not sh then why = "shape" end
		end
		local hasHub = false
		if not why and hub ~= nil then
			for _, g in ipairs(seq) do
				if g == hub then hasHub = true end
			end
		end
		local start, order = nil, nil
		if not why then
			if not hasHub then
				-- every stop, from the first: the way out of an out-and-back,
				-- the loop in the game's order
				start = sh.kind == "p2p" and sh.way[1] or seq[1]
				order = idsOf(sh.kind == "p2p" and sh.way or seq)
				if not order then why = "stop" end
			else
				local list = sh.kind == "p2p" and sh.way or seq
				if sh.kind == "p2p" and list[#list] == hub and list[1] ~= hub then
					-- the hub is the other end: the way out from it
					local back = {}
					for i = #list, 1, -1 do back[#back + 1] = list[i] end
					list = back
				end
				start = list[1]
				if start ~= hub and not canStart(start) then
					why = "start"
				else
					order = idsOf(slice(list, 2, #list))
					if not order then why = "stop" end
				end
			end
		end
		if why then
			skipped[line] = why
		else
			local veh = type(info.veh) == "table" and present.num(info.veh[mode]) or 0
			local rec = { line = line, seq = seq, order = order, start = start, noHub = not hasHub or nil,
				mode = mode, color = info.color, veh = veh or 0, pick = pick }
			if sh.kind == "p2p" then
				groups[#groups + 1] = { lines = { line }, kind = "p2p", mode = mode, start = start, order = order,
					noHub = rec.noHub, color = info.color, veh = rec.veh, pick = pick, first = line }
			else
				loops[#loops + 1] = rec
			end
		end
	end
	local paired = {}
	for i, a in ipairs(loops) do
		if not paired[a] then
			local mate = nil
			for k = i + 1, #loops do
				local b = loops[k]
				if not paired[b] and b.mode == a.mode and linegroups.mates(a.seq, b.seq, hub) then
					mate = b
					break
				end
			end
			if mate then
				paired[a], paired[mate] = true, true
				local first, second = a, mate
				-- measured from the hub when the line stops there, as the
				-- planner measures its loops (route.orient's nearer stop
				-- hangs on where it is measured from; the sign of the area
				-- does not): else from its first stop
				local h0 = 1
				for k = 1, #a.seq do
					if hub ~= nil and a.seq[k] == hub then h0 = k; break end
				end
				local at = pos(a.seq[h0])
				local pts, ok = {}, at ~= nil
				for k = 1, #a.seq - 1 do
					local p = pos(a.seq[(h0 - 1 + k) % #a.seq + 1])
					if p then pts[#pts + 1] = p else ok = false end
				end
				if ok and select(3, route.orient(at, pts)) then first, second = mate, a end
				local noHub = (first.noHub and second.noHub) or nil
				local order = first.order
				if not noHub and first.noHub then
					-- line 1 does not stop at the hub, line 2 does: the group
					-- is the hub's, line 1's first stop its own start
					order = slice(first.order, 2, #first.order)
				end
				groups[#groups + 1] = { lines = { first.line, second.line }, kind = "loop", mode = a.mode,
					start = first.seq[1], order = order, noHub = noHub, color = first.color,
					veh = math.min(first.veh, second.veh), pick = first.pick, first = a.line }
			else
				groups[#groups + 1] = { lines = { a.line }, kind = "loop1", mode = a.mode, start = a.start,
					order = a.order, noHub = a.noHub, color = a.color, veh = a.veh, pick = a.pick, first = a.line }
			end
		end
	end
	table.sort(groups, function(x, y) return x.first < y.first end)
	if input.orderOf then
		-- the numbers kept in the save tell the order the groups were made
		-- in, which the line ids do not; the same number (or none) keeps the
		-- order of the ids, as a sort by place does
		for i, g in ipairs(groups) do
			g.place = i
			for _, l in ipairs(g.lines) do
				local n = input.orderOf(l)
				if type(n) == "number" and (g.orderNo == nil or n < g.orderNo) then g.orderNo = n end
			end
		end
		table.sort(groups, function(x, y)
			if x.orderNo ~= y.orderNo then
				if x.orderNo == nil then return false end
				if y.orderNo == nil then return true end
				return x.orderNo < y.orderNo
			end
			return x.place < y.place
		end)
		for _, g in ipairs(groups) do g.place = nil end
	end
	for _, g in ipairs(groups) do g.first = nil end
	return { groups = groups, skipped = skipped }
end

return linegroups
