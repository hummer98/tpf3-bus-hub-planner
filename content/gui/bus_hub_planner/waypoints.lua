-- Bus Hub Planner: the waypoints a line of BHP's own ways (a "BHP" bus
-- group's, a tram group's since spec 11.44) needs so the
-- game's vehicles run BHP's own way (spec 4.5 1・2・3・6・10, 11.36,
-- 11.37, D-20261208-08 and 追記 3・4; a loop's second line is worked out
-- from its own BHP way as the first, D-20261210-07). Pure Lua: the model hands in the lane graph
-- (lanes.build's), the streets' ends and a function that asks the game's
-- path search (read.findPath); this file only compares and places.
--
-- The user (2026-12-08): a route found with other weights can be run against
-- the engine's by setting waypoints.
--
-- A leg (one stop to the next) is compared street by street: BHP's way and
-- the game's way (findPathNodeToNode between the same two platforms) as
-- runs of street edges, each with its direction (node0 -> node1 or the
-- other way; never by the lanes' indices, spec 4.5 2). Where they part, a
-- waypoint goes on the first street edge of BHP's way from there that is
-- not one of the two stops' own streets, on the lane BHP's way drives
-- there, at param 0.5. The leg is cut there and each piece asked again,
-- until every piece runs as BHP's. More than CAP on a leg: none at all on
-- it (capped), the game's way stays (spec 4.5 3). No tag: -1 is sent and
-- the game fills them in (4.5 4, the build's, stage 10).
local waypoints = {}

local P = "hummer_bus_hub_planner::/gui/bus_hub_planner/"
local lanesMod = require(P .. "lanes.lua")

-- At most this many waypoints on one leg (spec 4.5 3: 8, 仮 = 9.4 15);
-- one more and the leg gets none.
waypoints.CAP = 8
-- At most this many asks of the game's search for one leg: each waypoint
-- cuts one piece into two, so CAP waypoints need 2 * CAP + 1; past it the
-- leg gets none (a guard: not reached by the cutting itself).
waypoints.MAX_ASKS = 2 * waypoints.CAP + 1
-- Where on its lane a waypoint goes (spec 4.5 2)
waypoints.PARAM = 0.5
local function list(v) return type(v) == "table" and v or {} end

-- The graph's lanes by EdgeId: { [entity] = { [index] = the edge's place in
-- g.edges } }, made once a graph (kept on it: the graph is made anew at
-- each reading of the lanes).
function waypoints.laneIndex(g)
	if type(g) ~= "table" then return {} end
	if type(g.byLane) == "table" then return g.byLane end
	local by = {}
	for i, e in ipairs(list(g.edges)) do
		if type(e) == "table" and e.entity ~= nil and e.index ~= nil then
			by[e.entity] = by[e.entity] or {}
			if by[e.entity][e.index] == nil then by[e.entity][e.index] = i end
		end
	end
	g.byLane = by
	return by
end

-- A way's lanes (steps: { {entity, index} }, read.findPath's or the BHP
-- leg's) as the street edges it runs, in order: { { id, dir (1: node0 ->
-- node1, -1: the other way, nil: not told; lanes.lua wayTo's rule on the
-- first lane's start and the last lane's end), lanes (the lanes of it in
-- order, g.edges' places) } }. A street's lanes one after another are one
-- run; a junction's or a station's lanes (in the graph, not "street") end
-- a run and are no run. A lane the graph does not have (the game's way off
-- the town's streets) is a run { id = its entity, other = true }: it never
-- matches a street of BHP's way. ends: { [street id] = { node0, node1 } }.
function waypoints.runs(g, ends, steps)
	local out = {}
	if type(g) ~= "table" or type(g.edges) ~= "table" then return out end
	local by = waypoints.laneIndex(g)
	ends = type(ends) == "table" and ends or {}
	local run = nil
	local function close()
		if run == nil then return end
		local e = ends[run.id]
		local first, last = g.edges[run.lanes[1]], g.edges[run.lanes[#run.lanes]]
		local fromE = lanesMod.nodeOf(first.from)
		local toE = lanesMod.nodeOf(last.to)
		if type(e) == "table" then
			if fromE == e[1] or toE == e[2] then
				run.dir = 1
			elseif fromE == e[2] or toE == e[1] then
				run.dir = -1
			end
		end
		out[#out + 1] = run
		run = nil
	end
	for _, st in ipairs(list(steps)) do
		local ent = type(st) == "table" and lanesMod.num(st.entity) or nil
		local idx = type(st) == "table" and lanesMod.num(st.index) or nil
		if ent ~= nil and idx ~= nil then
			local i = by[ent] and by[ent][idx]
			local e = i and g.edges[i]
			if e and e.kind == "street" then
				if run and run.id == ent then
					run.lanes[#run.lanes + 1] = i
				else
					close()
					run = { id = ent, lanes = { i } }
				end
			elseif e then
				close()
			else
				close()
				local prev = out[#out]
				if not (prev and prev.other and prev.id == ent) then out[#out + 1] = { id = ent, other = true } end
			end
		end
	end
	close()
	return out
end

-- Whether two runs are the same street the same way (a direction not told
-- on either side: the street alone, the carry-over of stage 4).
local function same(a, b)
	if a.id ~= b.id or (a.other == true) ~= (b.other == true) then return false end
	return a.dir == nil or b.dir == nil or a.dir == b.dir
end

-- The first place where two lists of runs differ, nil when they are the same
function waypoints.firstDiff(a, b)
	local n = math.max(#a, #b)
	for i = 1, n do
		if a[i] == nil or b[i] == nil or not same(a[i], b[i]) then return i end
	end
	return nil
end

-- The streets of the two stops of a leg: those of the lanes leaving from
-- and of those reaching to (a stop by the street: its platform is on its
-- street's lanes; a terminal: its station's, no street).
local function stopStreets(g, from, to)
	local set = {}
	local function add(listOf)
		for _, i in ipairs(list(listOf)) do
			local e = g.edges[i]
			if e and e.kind == "street" then set[e.entity] = true end
		end
	end
	add(g.out and g.out[from])
	add(g.into and g.into[to])
	return set
end

-- The waypoints of one leg: g (lanes.build's graph), ends (streets' ends),
-- leg = { steps (BHP's way: its lanes in order, entity and index), from,
-- to (node keys, lanes.nodeKey: the platforms it leaves and arrives at) },
-- ask(a, b): the game's way from node key a to node key b as steps ({
-- {entity, index} }), false when there is none, nil when the game cannot
-- be asked. Returns {
--   waypoints = { { entity, lane (the lane's index: EdgeId's), param,
--     street (the street edge it is on), from, to (its lane's node keys) } }
--     in the order the way passes them (none when capped or failed),
--   same = whether the game's way was BHP's at the first ask,
--   splits = how many times the ways parted (waypoints put, the one past
--     CAP too),
--   asks = how many times the game was asked,
--   capped = true past CAP,
--   why = nil, or why there are none: "capped", "noEngine" (not asked),
--     "noPath" (the game has no way for a piece), "noPlace" (they part
--     only on the stops' own streets), "asks" (MAX_ASKS), "noWay" (no
--     graph, no lanes, no ends) }.
function waypoints.leg(g, ends, leg, ask)
	local out = { waypoints = {}, same = false, splits = 0, asks = 0 }
	if type(g) ~= "table" or type(g.edges) ~= "table" or type(leg) ~= "table" or type(ask) ~= "function"
		or lanesMod.num(leg.from) == nil or lanesMod.num(leg.to) == nil then
		out.why = "noWay"
		return out
	end
	local mine = waypoints.runs(g, ends, leg.steps)
	-- a leg from a platform that is its end (no lane): nothing to put
	if #mine == 0 and leg.from == leg.to then
		out.same = true
		return out
	end
	local stops = stopStreets(g, leg.from, leg.to)
	local fail, count = nil, 0
	local function stop(why)
		if fail == nil then fail = why end
	end
	-- the waypoints between a and b, so the game's way runs the runs slice
	local function solve(a, b, slice, first)
		if fail then return {} end
		if a == b then return {} end
		if out.asks >= waypoints.MAX_ASKS then
			stop("asks")
			return {}
		end
		out.asks = out.asks + 1
		local ok, steps = pcall(ask, a, b)
		if not ok or steps == nil then
			stop("noEngine")
			return {}
		end
		if steps == false or type(steps) ~= "table" then
			stop("noPath")
			return {}
		end
		local theirs = waypoints.runs(g, ends, steps)
		local j = waypoints.firstDiff(slice, theirs)
		if j == nil then
			if first then out.same = true end
			return {}
		end
		-- the first street of BHP's way from where they part that is not a
		-- stop's own (spec 4.5 2: "区間の両端の停留所の辺は飛ばす")
		local k = nil
		for x = j, #slice do
			local r = slice[x]
			if not r.other and not stops[r.id] and #r.lanes > 0 then
				k = x
				break
			end
		end
		if k == nil then
			stop("noPlace")
			return {}
		end
		out.splits = out.splits + 1
		if count >= waypoints.CAP then
			stop("capped")
			return {}
		end
		count = count + 1
		local run = slice[k]
		local e = g.edges[run.lanes[1]]
		local wp = { entity = e.entity, lane = e.index, param = waypoints.PARAM, street = run.id, from = e.from, to = e.to }
		local left, right = {}, {}
		for x = 1, k - 1 do left[#left + 1] = slice[x] end
		-- the rest of the street after the waypoint's lane (a street cut
		-- at a stop's platform has more lanes one after another)
		if #run.lanes > 1 then
			local rest = { id = run.id, dir = run.dir, lanes = {} }
			for x = 2, #run.lanes do rest.lanes[#rest.lanes + 1] = run.lanes[x] end
			right[#right + 1] = rest
		end
		for x = k + 1, #slice do right[#right + 1] = slice[x] end
		local res = solve(a, e.from, left, false)
		res[#res + 1] = wp
		for _, w in ipairs(solve(e.to, b, right, false)) do res[#res + 1] = w end
		return res
	end
	local res = solve(leg.from, leg.to, mine, true)
	if fail then
		out.why = fail
		out.capped = fail == "capped" or nil
		return out
	end
	out.waypoints = res
	return out
end

-- The game's way of a leg with waypoints already on it, set against BHP's
-- (spec 4.5 9b, 11.44: a tram line read back after it was made, and what
-- would be sent before it is sent; waypoints.leg starts from none): leg = {
-- steps (BHP's way), from, to (node keys: the platforms the line has) },
-- wps = the waypoints in order ({ entity, lane } each), ask as
-- waypoints.leg's. The game is asked piece by piece: from the stop to the
-- start of the first waypoint's lane, from its end on to the next, the
-- last to the stop; the pieces and the waypoints' lanes one after another
-- are the way the vehicles drive. Returns { same = whether its streets are
-- BHP's, why = nil, or "off" (other streets), "noPath" (a piece has no
-- way), "noEngine" (not asked), "noLane" (a waypoint on no lane of the
-- graph: none of the kind drives it), "noWay" (no graph or no ends), asks }.
function waypoints.through(g, ends, leg, wps, ask)
	local out = { same = false, asks = 0 }
	if type(g) ~= "table" or type(g.edges) ~= "table" or type(leg) ~= "table" or type(ask) ~= "function"
		or lanesMod.num(leg.from) == nil or lanesMod.num(leg.to) == nil then
		out.why = "noWay"
		return out
	end
	local by = waypoints.laneIndex(g)
	local steps, at = {}, leg.from
	local function piece(to)
		if at == to then return true end
		out.asks = out.asks + 1
		local ok, got = pcall(ask, at, to)
		if not ok or got == nil then
			out.why = "noEngine"
		elseif type(got) ~= "table" then
			out.why = "noPath"
		else
			for _, st in ipairs(got) do steps[#steps + 1] = st end
			return true
		end
		return false
	end
	for _, w in ipairs(list(wps)) do
		local i = type(w) == "table" and by[w.entity] and by[w.entity][w.lane] or nil
		local e = i and g.edges[i] or nil
		if e == nil then
			out.why = "noLane"
			return out
		end
		if not piece(e.from) then return out end
		steps[#steps + 1] = { entity = e.entity, index = e.index }
		at = e.to
	end
	if not piece(leg.to) then return out end
	if waypoints.firstDiff(waypoints.runs(g, ends, leg.steps), waypoints.runs(g, ends, steps)) ~= nil then
		out.why = "off"
	else
		out.same = true
	end
	return out
end

-- How many waypoints each stop of a line has after the build: { [visit] =
-- n } of a line's legs (a leg's waypoints go after the stop it leaves:
-- engine.d.tl Line.Stop.waypoints), for the stop list's numbers (spec 4.5
-- 10, 11.29 1).
function waypoints.counts(legs)
	local out = {}
	for i, l in pairs(list(legs)) do
		if type(i) == "number" and type(l) == "table" then out[i] = #list(l.waypoints) end
	end
	return out
end

return waypoints
