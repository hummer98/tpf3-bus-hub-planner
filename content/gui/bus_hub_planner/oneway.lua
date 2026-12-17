-- Bus Hub Planner: one-way streets and lines that run the other way round
-- (spec 11.28, D-20261208-10). Pure Lua: the model and game_build call it
-- with what they read from the game.
--
-- The user (2026-12-08): on a loop run the other way round a waypoint can go
-- on the opposite lane, but a group with a one-way street should not offer
-- the loop both ways: its button disabled with the reason in the tooltip,
-- best with the one-way streets lit on the map. So a group whose first line
-- runs on a one-way street (its legs' streets or a street one of its
-- waypoints is on) cannot be made a loop both ways.
local oneway = {}

local function list(v) return type(v) == "table" and v or {} end

local function idLess(a, b)
	if type(a) == "number" and type(b) == "number" then return a < b end
	return tostring(a) < tostring(b)
end

-- The one-way streets of a group's first line: the streets of its legs
-- (model.routeInfo's legs[1], each leg's w.edges) and the streets its
-- waypoints are on (wpStreets, read from the game line), those whose dir
-- (game_read lanesOf: 1 or -1 = one way) is not 0. streetById: id ->
-- street. A leg with no way (w false) gives none. Sorted ids, each once.
function oneway.blockers(legs, streetById, wpStreets)
	local seen, out = {}, {}
	local function take(id)
		if id == nil or seen[id] then return end
		local s = type(streetById) == "table" and streetById[id] or nil
		if type(s) == "table" and (s.dir == 1 or s.dir == -1) then
			seen[id] = true
			out[#out + 1] = id
		end
	end
	for _, lg in ipairs(list(legs)) do
		local w = type(lg) == "table" and lg.w or nil
		if type(w) == "table" then
			for _, id in ipairs(list(w.edges)) do take(id) end
		end
	end
	for _, id in ipairs(list(wpStreets)) do take(id) end
	table.sort(out, idLess)
	return out
end

-- The legs of an old line that the new order runs the other way only:
-- { [old index j] = new index i }, the leg og[j] -> og[j+1] (the round
-- goes back to the first) whose reverse og[j+1] -> og[j] is the leg of new
-- stop i, while no leg of the new order goes og[j] -> og[j+1]. A leg the
-- new or the old order runs both ways (an out-and-back) is not turned, nor
-- one the new order no longer runs either way. og: the old stops' station groups (n of them,
-- a hole where one was not read), ng: the new ones'. Each new stop takes
-- one old leg at most.
function oneway.turnedLegs(og, n, ng)
	local out, used = {}, {}
	local m = #list(ng)
	if type(og) ~= "table" or type(n) ~= "number" or n < 2 or m < 2 then return out end
	local function runs(a, b)
		for i = 1, m do
			if ng[i] == a and ng[i % m + 1] == b then return true end
		end
		return false
	end
	local function ran(a, b)
		for k = 1, n do
			if og[k] == a and og[k % n + 1] == b then return true end
		end
		return false
	end
	for j = 1, n do
		local a, b = og[j], og[j % n + 1]
		-- a leg the old line ran both ways (an out-and-back, a line of two
		-- stops) is not turned either: its way back is there already
		if a ~= nil and b ~= nil and a ~= b and not runs(a, b) and not ran(b, a) then
			for i = 1, m do
				if not used[i] and ng[i] == b and ng[i % m + 1] == a then
					out[j], used[i] = i, true
					break
				end
			end
		end
	end
	return out
end

-- Which old stop each stop of a new order stands for (BHP-58): { [new
-- index i] = old index j }, one old stop for at most one new one. og: the
-- old stops' station groups (n of them, a hole where one was not read), ng:
-- the new ones'. A stop's waypoints are the way after it to the next stop
-- (engine.d.tl Line.Stop), so a stop is first matched where both it and
-- the stop after it are the same (a turned loop, an out-and-back that got
-- a stop at its far end: each visit of a stop the line passes twice keeps
-- its own way); the stops left are matched by station group in the order
-- they come. A new stop matches nothing.
function oneway.matchStops(og, n, ng)
	local match, used = {}, {}
	local m = #list(ng)
	if type(og) ~= "table" or type(n) ~= "number" or n == 0 or m == 0 then return match end
	for i = 1, m do
		local nextG = ng[i % m + 1]
		for j = 1, n do
			if not used[j] and og[j] ~= nil and og[j] == ng[i] and og[j % n + 1] == nextG then
				match[i], used[j] = j, true
				break
			end
		end
	end
	for i = 1, m do
		if not match[i] then
			for j = 1, n do
				if not used[j] and og[j] ~= nil and og[j] == ng[i] then
					match[i], used[j] = j, true
					break
				end
			end
		end
	end
	return match
end

-- What a rewrite to the new order ng does with the waypoints after each
-- old stop (the user, 2026-12-09: a reorder should make the route anew, only
-- the waypoints of a stop whose next stop changed go): { [old index j] =
-- "keep" | "move" | "drop" | "removed" }.
-- keep: the stop stays and the stop after it too (the same leg), so its
-- waypoints stay with it; move: the new order runs its leg the other way
-- only (oneway.turnedLegs), so they go, turned, to the stop before it in
-- the new order (spec 11.28); drop: its leg is not run any more (another
-- stop after it, or the stop gone), so they go; removed: the player
-- removed them all (dropKeys: { [tostring(station group)] = true }, the
-- stop list's "通過点を削除" of before spec 11.30, still in a saved plan).
-- Also returns the match
-- (oneway.matchStops) and the turned legs, which game_build.makeLine uses.
function oneway.waypointFate(og, n, ng, dropKeys)
	local fate = {}
	local match = oneway.matchStops(og, n, ng)
	local turned = oneway.turnedLegs(og, n, ng)
	if type(og) ~= "table" or type(n) ~= "number" or n == 0 then return fate, match, turned end
	local m = #list(ng)
	local at = {}
	for i, j in pairs(match) do at[j] = i end
	for j = 1, n do
		local i = at[j]
		if og[j] ~= nil and type(dropKeys) == "table" and dropKeys[tostring(og[j])] then
			fate[j] = "removed"
		elseif turned[j] ~= nil then
			fate[j] = "move"
		elseif i ~= nil and m > 0 and og[j % n + 1] == ng[i % m + 1] then
			fate[j] = "keep"
		else
			fate[j] = "drop"
		end
	end
	return fate, match, turned
end

-- Where the waypoints after each old stop go at a rewrite to the new order
-- ng, in the order game_build.makeLine puts them (spec 11.30: the stop
-- list's waypoint rows and their numbers after the build, so the list and
-- the build cannot say two things): { [new index i] = { { j (the old
-- stop), item (kept[j]'s), moved (true: a leg run the other way) } } }.
-- kept[j]: the waypoints after old stop j that a build would carry, in
-- the line's order, any values (those removed one by one on the map left
-- out already). A kept one stays on the new stop matched to j; a moved
-- one goes to the new stop turned[j], the last first; a new stop's own
-- kept ones come first, then the moved ones (makeLine). drop and removed
-- give none.
function oneway.newWaypointPlaces(og, n, ng, dropKeys, kept)
	local out = {}
	kept = type(kept) == "table" and kept or {}
	local fate, match, turned = oneway.waypointFate(og, n, ng, dropKeys)
	local function put(i, j, item, moved)
		out[i] = out[i] or {}
		out[i][#out[i] + 1] = { j = j, item = item, moved = moved }
	end
	-- (pairs gives no order: the new stops and the old ones sorted, so a
	-- stop's kept ones come before its moved ones whatever the tables)
	local is, js = {}, {}
	for i in pairs(match) do is[#is + 1] = i end
	for j in pairs(turned) do js[#js + 1] = j end
	table.sort(is)
	table.sort(js)
	for _, i in ipairs(is) do
		local j = match[i]
		if fate[j] == "keep" then
			for _, item in ipairs(list(kept[j])) do put(i, j, item, false) end
		end
	end
	for _, j in ipairs(js) do
		if fate[j] ~= "removed" then
			local items = list(kept[j])
			for k = #items, 1, -1 do put(turned[j], j, items[k], true) end
		end
	end
	return out
end

-- How many waypoints each stop of the new order ng has after a rewrite
-- (game_build.makeLine, as oneway.newWaypointPlaces puts them): { [new
-- index i] = n }. counts[j]: the waypoints after old stop j that a build
-- would carry (those removed one by one on the map left out already).
-- What the stop list's numbers after the build count (spec 11.29 1).
function oneway.newWaypointCounts(og, n, ng, dropKeys, counts)
	local out = {}
	counts = type(counts) == "table" and counts or {}
	local kept = {}
	for j, c in pairs(counts) do
		c = math.floor(tonumber(c) or 0)
		if c > 0 then
			local items = {}
			for q = 1, c do items[q] = q end
			kept[j] = items
		end
	end
	for i, items in pairs(oneway.newWaypointPlaces(og, n, ng, dropKeys, kept)) do out[i] = #items end
	return out
end

-- Whether a stop matched to old stop j (game_build.matchStops) is passed
-- the other way now: the old leg out of it or the one into it is turned
-- (turned: oneway.turnedLegs). Such a stop takes the game's platform, not
-- the old one (a bus station's platforms run one way: E-20261208-route-hub).
function oneway.turnedStop(turned, j, n)
	if type(turned) ~= "table" or type(j) ~= "number" or type(n) ~= "number" or n < 2 then return false end
	return turned[j] ~= nil or turned[(j - 2) % n + 1] ~= nil
end

local function hasAny(set, want)
	if type(set) ~= "table" then return false end
	for _, m in ipairs(list(want)) do
		if set[m] then return true end
	end
	return false
end

-- The lane of the same street the other way: lanes = { {index (0-based,
-- the TN edge's), from, to (its conns' node entities, conns[1] ->
-- conns[2]), modes = set of the enum's values, offset} }, index: the
-- waypoint's lane, want: the modes the line's vehicles take one of (BUS;
-- TRAM, ELECTRIC_TRAM). The lane that goes to -> from with one of want,
-- its offset (TN geometry.params.offset, + to the left of the lane's own
-- way) nearest the lane's own: a two-way street's car lanes are both -2
-- [計測, spec 11.2], so its mirror lane. nil when there is none: a one-way street, or a lane not read.
function oneway.oppositeLane(lanes, index, want)
	local own = nil
	for _, l in ipairs(list(lanes)) do
		if type(l) == "table" and l.index == index then own = l end
	end
	if not own or own.from == nil or own.to == nil or own.from == own.to then return nil end
	local best, bestD = nil, nil
	for _, l in ipairs(list(lanes)) do
		if type(l) == "table" and l.index ~= index and l.from == own.to and l.to == own.from and hasAny(l.modes, want) then
			local d = 0
			if type(l.offset) == "number" and type(own.offset) == "number" then d = math.abs(l.offset - own.offset) end
			if bestD == nil or d < bestD then best, bestD = l.index, d end
		end
	end
	return best
end

-- The place on the lane the other way: its param runs from its own start,
-- so the same spot is 1 - param [推測: the lanes of a street are the same
-- length; not measured]. Kept within 0..1.
function oneway.flipParam(p)
	if type(p) ~= "number" or p ~= p then return 0.5 end
	local q = 1 - p
	if q < 0 then q = 0 elseif q > 1 then q = 1 end
	return q
end

-- A list of waypoints the other way round: the last first, each through
-- flip (its lane the other way, nil: kept as it is, a one-way street's,
-- bhp's choice). nil and junk entries are left out.
function oneway.reverseWaypoints(wps, flip)
	local out = {}
	local items = list(wps)
	for k = #items, 1, -1 do
		local w = items[k]
		if w ~= nil then
			local f = nil
			if type(flip) == "function" then f = flip(w) end
			out[#out + 1] = f ~= nil and f or w
		end
	end
	return out
end

return oneway
