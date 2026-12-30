-- Bus Hub Planner: the order of the stops on a group's lines (pure Lua).
--
-- Out-and-back (p2p): hub, then the group's stops from the nearest to the
-- hub out to the farthest, and back the same way. The game runs a line as a
-- cycle (after the last stop the vehicle heads for the first one), so the
-- way back is written out: hub, A, B, C, B, A. Without it the buses would
-- run back to the hub without stopping.
--
-- Loop: the order whose round (hub, stops, back to the hub) costs least,
-- turned clockwise (seen from above: with traffic on the right, the turns
-- round a block are right turns), or, a round nearly on one line, from the
-- stop nearer the hub (route.orient); a loop one way the other way round
-- when that is clearly shorter on the lanes (route.WAY_GAP). With up to
-- route.ALL_MAX stops every
-- order is counted (BHP-112); with more, the stops by their angle
-- around the hub, shortened by 2-opt on the distance function. A loop both
-- ways ("loop") also runs the same stops in reverse, so a stop is never
-- more than half a loop from the hub; a loop one way ("loop1") runs the
-- clockwise line alone.
local route = {}

route.DETOUR = 1.3        -- roads are this much longer than the straight line
-- Up to this many stops a loop's order is chosen by counting every order
-- (BHP-112: three stops skipped the 2-opt and ran in the angle's
-- order, a round 2.6 times the shortest). 7 stops are 5040 orders, half of
-- them the other way round, each a sum of 8 numbers from a table worked
-- out once (56 calls of the distance). In the game's Lua (5.2, no jit)
-- that took 26 to 54 ms until BHP-113 weighed each
-- order on plain numbers: 1.6 ms under luajit -joff (10 to 11 ms before),
-- about 5 ms in the game by the same ratio [推測]. 8 would be 40320
-- orders, eight times that, for a group the 2-opt rarely gets wrong.
route.ALL_MAX = 7
-- Two rounds are as long as each other when they differ by less than this
-- part of the longer (0.1 %: 1.4 m of a 1.4 km round, 0.4 s of 390 s).
-- The costs are estimates (road metres, BHP's seconds, the straight line
-- times DETOUR for a pair with no way), so a smaller difference says
-- nothing; stops nearly on one line from the hub give two rounds that
-- differ by 0.02 m (Whittlesey group 4, BHP-112), and without the
-- margin that decided which ran. A wider one would let a round that is
-- really longer win, against BHP_TIP_REORDER_LOOP ("1 周の道のりが短く
-- なるように").
route.TIE = 1e-3
route.TOP = 5             -- the candidates the order's record keeps
-- A round is nearly on one line when its area is under this part of its
-- length squared (route.flatness). Then it runs from the stop nearer the
-- hub, not clockwise (BHP-112: only
-- when the stops are nearly on one line does the round start at the stop
-- nearer the hub; any other shape runs clockwise as before): with no area to
-- go round, clockwise is a sign the stops' last metres set, and it sent
-- Whittlesey group 4 to its farthest stop first. 0.01 is a thin triangle, its
-- height 8 % of its length (area / length^2 = height / 8 x length).
-- Whittlesey group 4 is 0.003 (its height 2.5 %), a square round the hub
-- 0.04, a circle 0.08: a stop moved a few metres on a round of a kilometre
-- moves the value by thousandths, so no shape that runs either way is near
-- the line.
route.FLAT = 0.01
-- A round nearly on one line runs from its nearer end only when one end
-- (its first or last stop) is clearly nearer the hub: the nearer at most
-- this part short of the other's straight line from the hub. Else it
-- stays clockwise: a thin long round, out
-- along one street and back along the next, has both ends by the hub, and
-- with ends 0.1 % apart it ran anticlockwise; the rule is "from the
-- stop nearer the hub", which such a round does not have. 20 %: a stop
-- of such a round is moved some tens of metres when it is placed again,
-- 10 to 30 % of an end 100 to 300 m from the hub, so ends within 20 %
-- are no nearer one than the other; Whittlesey group 4's ends are n6 at
-- 146 m and n12 at 689 m (79 % short).
route.NEAR_GAP = 0.2
-- A loop one way runs the other way round than route.orient set it when
-- that round costs less by more than this part of it. The order is weighed
-- by the mean of a leg's two ways, which hides what only one way round has:
-- a hub whose platforms run one way is entered from the wrong side, and the
-- line crosses itself to come round. Such a detour is tens of seconds or
-- hundreds of metres; the same streets the other way round differ by the
-- turns' lanes, about 2 % [推測], which must not turn a line each time the
-- residents or the vehicle change a little.
route.WAY_GAP = 0.05

local function euclid(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end

local atan2 = math.atan2 or math.atan

-- Out-and-back: stops from the hub outwards.
function route.outward(hub, stops, dist)
	dist = dist or euclid
	local list = {}
	for _, s in ipairs(stops) do list[#list + 1] = s end
	table.sort(list, function(a, b)
		local da, db = dist(hub, a), dist(hub, b)
		if da ~= db then return da < db end
		return tostring(a.id) < tostring(b.id)
	end)
	return list
end

local function tourLength(hub, order, dist)
	local L, p = 0, hub
	for _, s in ipairs(order) do
		L = L + dist(p, s)
		p = s
	end
	return L + dist(p, hub)
end

-- The stops by their angle around the hub (an id breaks a tie): the 2-opt's
-- start, and the order every order is counted from.
local function byAngle(hub, stops)
	local list = {}
	for _, s in ipairs(stops) do list[#list + 1] = s end
	local function ang(s) return atan2(s.y - hub.y, s.x - hub.x) end
	table.sort(list, function(a, b)
		local aa, ab = ang(a), ang(b)
		if aa ~= ab then return aa < ab end
		return tostring(a.id) < tostring(b.id)
	end)
	return list
end

local function idOf(hub, s)
	if s == hub then return "hub" end
	return s.id
end

local function idsOf(order)
	local out = {}
	for i, s in ipairs(order) do out[i] = s.id end
	return out
end

local function same(a, b)
	return math.abs(a - b) <= route.TIE * math.max(1, math.abs(a), math.abs(b))
end

local function reversed(order)
	local back = {}
	for i = #order, 1, -1 do back[#back + 1] = order[i] end
	return back
end

-- How flat the round hub -> order -> hub is: its area over its length
-- squared (straight lines). 0 on one line (or with no length), 1/(4 pi)
-- for a circle.
function route.flatness(hub, order)
	local L, p = 0, hub
	for _, s in ipairs(order or {}) do
		L = L + euclid(p, s)
		p = s
	end
	L = L + euclid(p, hub)
	if L <= 0 then return 0 end
	return math.abs(route.signedArea(hub, order)) / 2 / (L * L)
end

-- The order run the way given: route.clockwise, or its other way round for
-- "ccw" (one with no area: as it is for either).
local function wound(hub, order, way)
	if way ~= "ccw" then return route.clockwise(hub, order) end
	return route.signedArea(hub, order) >= 0 and order or reversed(order)
end

-- The way a round runs: nearly on one line (route.flatness under
-- route.FLAT) with one end clearly nearer the hub (route.NEAR_GAP, the
-- straight line from the hub to its first and its last stop), from that
-- end; else clockwise (route.clockwise). Returns the order, how its way
-- was set ("nearFirst" or "cw"), whether it was turned round and why:
-- "near" (nearFirst), "round" (not nearly on one line), "even" (nearly on
-- one line, no end clearly nearer: clockwise), "single" (one stop or none:
-- no way to choose, as given). linegroups reads a built loop's two lines
-- by the same rule.
-- way "ccw" (spec 11.90, the player's setting for the automatic order of a
-- loop one way; those who read the game's lines give none): anticlockwise
-- (its way "ccw") where it is clockwise else; an end clearly nearer goes
-- first all the same.
function route.orient(hub, order, way)
	way = way == "ccw" and "ccw" or "cw"
	order = order or {}
	local n = #order
	if n < 2 then return order, way, false, "single" end
	if route.flatness(hub, order) < route.FLAT then
		local a, b = euclid(hub, order[1]), euclid(hub, order[n])
		local far = math.max(a, b)
		if far > 0 and math.abs(a - b) > route.NEAR_GAP * far then
			if b < a then return reversed(order), "nearFirst", true, "near" end
			return order, "nearFirst", false, "near"
		end
		local to = wound(hub, order, way)
		return to, way, to ~= order, "even"
	end
	local to = wound(hub, order, way)
	return to, way, to ~= order, "round"
end

-- 2-opt with the hub fixed at both ends, on list in place.
local function twoOpt(hub, list, dist)
	local n = #list
	-- nodes 0 and n+1 are the hub
	local function at(i)
		if i == 0 or i == n + 1 then return hub end
		return list[i]
	end
	local improved, rounds = true, 0
	while improved and rounds < 50 do
		improved, rounds = false, rounds + 1
		for i = 1, n - 1 do
			for k = i + 1, n do
				local a, b, c, d = at(i - 1), at(i), at(k), at(k + 1)
				local delta = dist(a, c) + dist(b, d) - dist(a, b) - dist(c, d)
				if delta < -1e-6 then
					-- reverse list[i..k]
					local lo, hi = i, k
					while lo < hi do
						list[lo], list[hi] = list[hi], list[lo]
						lo, hi = lo + 1, hi - 1
					end
					improved = true
				end
			end
		end
	end
	return list
end

-- The order the choice starts from: the angle's turned clockwise, for "ccw"
-- its reverse (also when it has no area, so the two settings give each
-- other's reverse there too).
local function startOrder(hub, list, way)
	local cw = route.clockwise(hub, list)
	return way == "ccw" and reversed(cw) or cw
end

-- Every order of the n stops of list (3 <= n <= route.ALL_MAX). An order
-- that runs anticlockwise is left out: route.clockwise turns it into its
-- reverse, which is counted itself (one with no area, the stops on one
-- line, is counted both ways). The best is the cheapest round; rounds as
-- cheap (route.TIE) go to the one that, run from its nearer end, takes the
-- stops nearer the hub (by dist from the hub) first: the first stop, then
-- the second, and so on (the stop nearer the hub
-- first). Stops on one line from the hub give two rounds as long: out to
-- the far end stopping at each and straight back, or out to the far end
-- and stopping on the way back; the first is the one a player reads as
-- "outwards" (BHP-112). Each way of a round is weighed, not the way
-- it runs (route.orient sets that after: clockwise, or from the nearer stop
-- when nearly on one line), so the way does not undo the choice. Then the
-- way it runs, the nearer first (one with no area only has both). When that ties too, the order found
-- first (the angle's order comes first) stays, so the answer does not
-- hang on the order of the stops given. Returns the best order, its
-- record's candidates (route.TOP, best first), the pairs' costs and how
-- many orders were counted. way "ccw" (route.orient): the orders that run
-- anticlockwise are the ones counted, each as it runs.
local function allOrders(hub, list, dist, way)
	local sign = way == "ccw" and -1 or 1
	-- counted from the angle's order turned clockwise: the first order
	-- counted is the one the code before BHP-112 gave without 2-opt (a
	-- square of stops round the hub keeps its order)
	list = startOrder(hub, list, way)
	local n = #list
	-- the costs once: node 0 the hub, i the stop list[i]; est[i][j]: dist
	-- said it guessed (a pair its table does not have)
	local node, D, est = { [0] = hub }, {}, {}
	for i = 1, n do node[i] = list[i] end
	for i = 0, n do
		D[i], est[i] = {}, {}
		for j = 0, n do
			if i ~= j then
				local v, guess = dist(node[i], node[j])
				D[i][j], est[i][j] = v, guess == true
			end
		end
	end
	-- the hub's cost to each stop of p in order (back: from the last)
	local function seqOf(p, back)
		local out = {}
		for i = 1, n do out[i] = D[0][p[back and n + 1 - i or i]] end
		return out
	end
	-- -1: x takes nearer stops first, 1: y does, 0: as near
	local function cmp(x, y)
		for i = 1, n do
			if not same(x[i], y[i]) then return x[i] < y[i] and -1 or 1 end
		end
		return 0
	end
	-- the round's seq from its nearer end
	local function nearEnd(c)
		local fwd, back = seqOf(c.p), seqOf(c.p, true)
		return cmp(back, fwd) < 0 and back or fwd
	end
	-- (as cheap: next to the cheapest, not to each other, so a row of
	-- rounds each a little longer than the one before cannot carry the
	-- choice past the margin)
	local function better(a, b)
		local r = cmp(nearEnd(a), nearEnd(b))
		if r ~= 0 then return r < 0 end
		return cmp(seqOf(a.p), seqOf(b.p)) < 0
	end
	-- BHP-113 (an e2e: 7 stops took 26 to 54 ms in
	-- the game's Lua): each order is weighed on plain numbers here, with
	-- no table made for it, and only the rounds that can still be the
	-- record's are kept. The numbers are the same sums in the same order
	-- as route.signedArea, route.flatness, route.orient and the round's
	-- cost, so every choice is as before (the test against 253c41f's
	-- route.lua). X, Y: the nodes' places; E: the straight lines
	-- (euclid(a, b) as route.flatness and route.orient take them)
	local X, Y, E = {}, {}, {}
	for i = 0, n do X[i], Y[i] = node[i].x, node[i].y end
	for i = 0, n do
		E[i] = {}
		for j = 0, n do
			if i ~= j then E[i][j] = euclid(node[i], node[j]) end
		end
	end
	local FLAT, GAP, TIE, TOP = route.FLAT, route.NEAR_GAP, route.TIE, route.TOP
	local abs, max = math.abs, math.max
	-- the rounds kept: any as cheap as the cheapest (same()) or among the
	-- TOP cheapest can be the record's. Both bounds only fall as more
	-- orders are counted, so a round over the bound when it is counted is
	-- over it at the end too; the choice below is made on the kept ones
	-- alone, by the same rules as before. least5: the TOP cheapest costs
	-- so far, cheapest first
	local kept, nKept = {}, 0
	local PRUNE = 64
	local pruneAt = PRUNE
	local least5, n5 = {}, 0
	local cands, count, least = nil, 0, math.huge
	local bound = math.huge
	-- the highest cost same() can take as cheap as least (costs >= 0),
	-- a little over, so rounding keeps a round rather than drops it (one
	-- kept too many is dropped by the choice below)
	local function tieTop(l)
		if l == math.huge then return math.huge end
		local t = max(l + TIE, l / (1 - TIE))
		return t + abs(t) * 1e-9 + 1e-12
	end
	local function newBound()
		if n5 < TOP then return math.huge end
		local b = tieTop(least)
		if least5[TOP] > b then b = least5[TOP] end
		return b
	end
	local p = {}
	for i = 1, n do p[i] = i end
	while true do
		-- twice the signed area of hub, the stops in p, hub
		-- (route.signedArea's sum, in its order)
		local area, px, py = 0, X[0], Y[0]
		for i = 1, n do
			local q = p[i]
			local qx, qy = X[q], Y[q]
			area = area + px * qy - qx * py
			px, py = qx, qy
		end
		area = (area + px * Y[0] - X[0] * py) * sign
		-- clockwise or no area only (route.clockwise keeps those)
		if area <= 0 then
			-- the way it runs (route.orient: nearly on one line from the
			-- nearer stop): a cost may differ by the way, so the round is
			-- weighed as it runs. One with no area
			-- turned is the other way's twin, counted itself: left out
			local turned = false
			if n >= 2 then
				local L, prev = 0, 0
				for i = 1, n do
					L = L + E[prev][p[i]]
					prev = p[i]
				end
				L = L + E[prev][0]
				local flat = 0
				if L > 0 then flat = abs(area) / 2 / (L * L) end
				if flat < FLAT then
					local a, b = E[0][p[1]], E[0][p[n]]
					local far = max(a, b)
					if far > 0 and abs(a - b) > GAP * far and b < a then turned = true end
				end
			end
			if not (turned and area == 0) then
				count = count + 1
				local cost, prev = 0, 0
				if turned then
					for i = n, 1, -1 do
						cost = cost + D[prev][p[i]]
						prev = p[i]
					end
				else
					for i = 1, n do
						cost = cost + D[prev][p[i]]
						prev = p[i]
					end
				end
				cost = cost + D[prev][0]
				if cost < least then
					least = cost
					bound = newBound()
				end
				if cost <= bound then
					-- the TOP cheapest so far
					if n5 < TOP or cost < least5[n5] then
						local at = n5 < TOP and n5 + 1 or n5
						while at > 1 and least5[at - 1] > cost do
							least5[at] = least5[at - 1]
							at = at - 1
						end
						least5[at] = cost
						if n5 < TOP then n5 = n5 + 1 end
						bound = newBound()
					end
					local c = { p = {}, k = count, cost = cost }
					for i = 1, n do c.p[i] = turned and p[n + 1 - i] or p[i] end
					nKept = nKept + 1
					kept[nKept] = c
					-- (drop the ones the bound has passed, now and then: when
					-- the kept ones are twice as many as after the last
					-- drop, so rounds as cheap as each other in thousands
					-- are walked over a few times, not once for each)
					if nKept >= pruneAt then
						local still = {}
						for _, x in ipairs(kept) do if x.cost <= bound then still[#still + 1] = x end end
						kept, nKept = still, #still
						pruneAt = max(PRUNE, 2 * nKept)
					end
				end
			end
		end
		-- the next order (lexicographic over the places in list)
		local i = n - 1
		while i >= 1 and p[i] > p[i + 1] do i = i - 1 end
		if i < 1 then break end
		local j = n
		while p[j] < p[i] do j = j - 1 end
		p[i], p[j] = p[j], p[i]
		local lo, hi = i + 1, n
		while lo < hi do
			p[lo], p[hi] = p[hi], p[lo]
			lo, hi = lo + 1, hi - 1
		end
	end
	cands = kept
	-- the best: of the rounds as cheap as the cheapest, by the stops' nearness
	-- (the first counted when as near)
	local pick = nil
	for _, c in ipairs(cands) do
		if same(c.cost, least) and (pick == nil or better(c, pick)) then pick = c end
	end
	-- the record's: the best, then the others by their cost (the first
	-- counted first when as cheap)
	local rest = {}
	for _, c in ipairs(cands) do if c ~= pick then rest[#rest + 1] = c end end
	table.sort(rest, function(a, b)
		if a.cost ~= b.cost then return a.cost < b.cost end
		return a.k < b.k
	end)
	local top = { pick }
	for i = 1, math.min(#rest, route.TOP - 1) do top[#top + 1] = rest[i] end
	local best = {}
	for i = 1, n do best[i] = list[pick.p[i]] end
	local out = {}
	for k, c in ipairs(top) do
		local o = {}
		for i = 1, n do o[i] = list[c.p[i]] end
		out[k] = { order = o, cost = c.cost }
	end
	local pairsOut = {}
	for i = 0, n - 1 do
		for j = i + 1, n do
			local pr = { from = idOf(hub, node[i]), to = idOf(hub, node[j]), cost = D[i][j] }
			if not same(D[i][j], D[j][i]) then pr.back = D[j][i] end
			if est[i][j] or est[j][i] then pr.est = true end
			pairsOut[#pairsOut + 1] = pr
		end
	end
	return best, out, pairsOut, count
end

-- A round's legs as the record's pairs: from, to, cost, est (dist guessed).
local function legPairs(hub, order, dist)
	local out, p = {}, hub
	local seq = {}
	for _, s in ipairs(order) do seq[#seq + 1] = s end
	seq[#seq + 1] = hub
	for _, s in ipairs(seq) do
		local v, guess = dist(p, s)
		out[#out + 1] = { from = idOf(hub, p), to = idOf(hub, s), cost = v, est = guess == true or nil }
		p = s
	end
	return out
end

-- Loop: the order of the stops, clockwise, and the record of how it was
-- chosen: { method = "all" (every order counted, 3 to route.ALL_MAX stops),
-- "twoOpt" (more: by angle, then 2-opt), "angle" (1 or 2 stops: no other
-- round), n, count (the orders counted), order (the ids chosen), cost (its
-- round), top = { {order = ids, cost} } (best first; "twoOpt": the result
-- and the angle's order it started from), pairs = { {from, to (ids, "hub"),
-- cost, back (the other way, when it differs), est (dist guessed: a pair
-- its table does not have)} } (every pair for "all", the round's legs
-- otherwise), est (how many pairs are guessed), dir (how the way it runs
-- was set, route.orient: "cw" clockwise, "ccw" anticlockwise, "nearFirst" nearly on one line,
-- from the stop nearer the hub), dirWhy (route.orient's why: near, round,
-- even), flat (route.flatness of the round) }. A loop one way turned for
-- its cost since: route.turnBack.
-- dist(a, b) may give a second value, true when it guessed the cost.
-- way: route.orient's, nil clockwise.
function route.loopEval(hub, stops, dist, way)
	dist = dist or euclid
	local list = byAngle(hub, stops)
	local n = #list
	local ev = { n = n }
	local order
	if n >= 3 and n <= route.ALL_MAX then
		local cands, pairsOut, count
		order, cands, pairsOut, count = allOrders(hub, list, dist, way)
		ev.method, ev.count, ev.pairs = "all", count, pairsOut
		ev.top = {}
		for k, c in ipairs(cands) do ev.top[k] = { order = idsOf((route.orient(hub, c.order, way))), cost = c.cost } end
	else
		local start = startOrder(hub, list, way)
		local startIds = idsOf(start)
		local startCost = tourLength(hub, start, dist)
		if n >= 3 then
			local shortened = {}
			for i, s in ipairs(list) do shortened[i] = s end
			order = startOrder(hub, twoOpt(hub, shortened, dist), way)
			ev.method, ev.count = "twoOpt", nil
		else
			order = start
			ev.method, ev.count = "angle", 1
		end
		ev.top = { { order = idsOf(order), cost = tourLength(hub, order, dist) } }
		if ev.method == "twoOpt" and table.concat(startIds, ",") ~= table.concat(ev.top[1].order, ",") then
			ev.top[2] = { order = startIds, cost = startCost, start = true }
		end
	end
	-- the way it runs (route.orient): the candidates were weighed as rounds,
	-- the way is set here; the record's first is the order as it runs
	local dir, _, why = nil, nil, nil
	order, dir, _, why = route.orient(hub, order, way)
	ev.dir, ev.dirWhy = dir, why
	ev.flat = route.flatness(hub, order)
	ev.order = idsOf(order)
	ev.top[1].order = ev.order
	if ev.method ~= "all" then
		-- (counted as it runs: the legs and the round of the way it runs)
		ev.top[1].cost = tourLength(hub, order, dist)
		ev.pairs = legPairs(hub, order, dist)
	end
	ev.cost = ev.top[1].cost
	local guessed = 0
	for _, pr in ipairs(ev.pairs) do if pr.est then guessed = guessed + 1 end end
	ev.est = guessed
	return order, ev
end

-- Loop: the order of the stops (route.loopEval's), clockwise.
function route.loop(hub, stops, dist)
	return (route.loopEval(hub, stops, dist))
end

-- Where stop s goes into a line's order that keeps its own (BHP-115:
-- put it where the round grows least, the
-- order kept): the place that adds least to the round of line 1 (a
-- loop, back to its start) or to the way out (an out-and-back, which may
-- get a new end). order: the line's stops without s and the hub; dist: as
-- loopEval's, its second value true for a guessed pair.
-- Places as cheap as the cheapest (within route.TIE of the round): on a
-- loop the one whose way from the start to its last stop is shortest, then
-- the later. Stops nearly on one line make every round the same (out and
-- straight back, Whittlesey group 4), and the way out is what tells hub,
-- n6, n5, n12 from hub, n6, n12, n5: a stop is called at on the way out,
-- where it is passed first, as the recommended order does (route.orient).
-- A loop that does not stop at the hub has no place before its first stop:
-- it is the same round as the end, and would change where the line starts.
-- Returns the place (1 .. #order + 1: s comes before order[place]) and
-- { n, at, after, before (ids, "hub", nil at an open end), add, cands = {
-- {at, after, before, add, est} } (every place), est (the guessed pairs
-- among those weighed, "n5-n12") }.
function route.insertEval(kind, hub, order, s, dist, noHub)
	dist = dist or euclid
	local n, loop = #order, kind ~= "p2p"
	local start = not noHub and hub or nil
	local ev = { n = n, cands = {}, est = {} }
	local known, guessed = {}, {}
	-- each pair asked once (a search of the streets behind it), 0 for an
	-- open end or a stop to itself
	local function d(a, b)
		if a == nil or b == nil or a == b then return 0 end
		local v = known[a] and known[a][b]
		if v == nil then
			local guess
			v, guess = dist(a, b)
			known[a] = known[a] or {}
			known[a][b] = v
			if guess == true then
				guessed[a] = guessed[a] or {}
				guessed[a][b] = true
				-- (a pair asked both ways is named once)
				if not (guessed[b] and guessed[b][a]) then
					ev.est[#ev.est + 1] = idOf(hub, a) .. "-" .. idOf(hub, b)
				end
			end
		end
		return v
	end
	local function est(a, b) return a ~= nil and b ~= nil and guessed[a] ~= nil and guessed[a][b] == true end
	-- what a loop goes back to: the hub, or the first stop
	local back = nil
	if loop then back = start or order[1] end
	local round, p = 0, start
	for _, x in ipairs(order) do
		round = round + d(p, x)
		p = x
	end
	round = round + d(p, back)
	local best = nil
	for at = (loop and noHub and n > 0) and 2 or 1, n + 1 do
		local a = order[at - 1] or start
		local b = order[at] or back
		local add = d(a, s) + d(s, b) - d(a, b)
		-- (the way out: the round without its last leg)
		local out = loop and round + add - d(order[at] and order[n] or s, back) or 0
		ev.cands[#ev.cands + 1] = { at = at, after = a and idOf(hub, a) or nil, before = b and idOf(hub, b) or nil,
			add = add, out = out, est = (est(a, s) or est(s, b) or est(a, b)) or nil }
		if best == nil or add < best then best = add end
	end
	local tie = route.TIE * math.abs(round + best)
	local least = nil
	for _, c in ipairs(ev.cands) do
		if c.add <= best + tie and (least == nil or c.out < least) then least = c.out end
	end
	local pick = nil
	for _, c in ipairs(ev.cands) do
		if c.add <= best + tie and c.out <= least + tie then pick = c end
	end
	ev.at, ev.after, ev.before, ev.add = pick.at, pick.after, pick.before, pick.add
	return pick.at, ev
end

-- route.insertEval's as the log and the e2e read it: the costs to 0.1,
-- the guessed pairs as one text. nil for nil.
function route.insertRecord(ev)
	if type(ev) ~= "table" then return nil end
	local function r1(v) return type(v) == "number" and math.floor(v * 10 + 0.5) / 10 or nil end
	local cands = {}
	for k, c in ipairs(ev.cands or {}) do
		cands[k] = { at = c.at, after = c.after, before = c.before, add = r1(c.add), est = c.est }
	end
	return { n = ev.n, at = ev.at, after = ev.after, before = ev.before, add = r1(ev.add), cands = cands,
		est = #(ev.est or {}), estPairs = table.concat(ev.est or {}, " ") }
end

-- A loop's record (route.loopEval) as the log and the e2e read it: the
-- costs to 0.1, an order as one text ("n6,n5,n12"). nil for nil.
function route.evalRecord(ev)
	if type(ev) ~= "table" then return nil end
	local function r1(v)
		if type(v) ~= "number" then return nil end
		return math.floor(v * 10 + 0.5) / 10
	end
	local function text(ids)
		local out = {}
		for i, id in ipairs(ids or {}) do out[i] = tostring(id) end
		return table.concat(out, ",")
	end
	local top = {}
	for k, c in ipairs(ev.top or {}) do top[k] = { order = text(c.order), cost = r1(c.cost), start = c.start } end
	local pairsOut = {}
	for k, pr in ipairs(ev.pairs or {}) do
		pairsOut[k] = { from = pr.from, to = pr.to, cost = r1(pr.cost), back = r1(pr.back), est = pr.est }
	end
	local flat = type(ev.flat) == "number" and math.floor(ev.flat * 10000 + 0.5) / 10000 or nil
	return { method = ev.method, n = ev.n, count = ev.count, order = text(ev.order), cost = r1(ev.cost),
		dir = ev.dir, dirWhy = ev.dirWhy, flat = flat, top = top, pairs = pairsOut, est = ev.est,
		-- (the two ways round of a loop one way, route.turnBack)
		ways = type(ev.ways) == "table" and { asked = r1(ev.ways.asked), back = r1(ev.ways.back), unit = ev.ways.unit,
			why = ev.ways.why } or nil }
end

-- Whether a loop one way runs back, the other way round than asked: its
-- round costs less by more than route.WAY_GAP of the one asked (exactly
-- that part, up to the sums' rounding, is not more).
function route.shorterBack(asked, back)
	if type(asked) ~= "number" or type(back) ~= "number" then return false end
	return asked - back > route.WAY_GAP * asked + 1e-9 * math.abs(asked)
end

-- A loop one way's order and record (route.loopEval's, changed) the other
-- way round, for its cost: dir the way it runs now ("farFirst": a round
-- nearly on one line from the end farther from the hub), dirWhy "cost". The
-- costs stay those the order was chosen by, the same round's.
function route.turnBack(order, ev)
	local back = reversed(order)
	ev.order = idsOf(back)
	if ev.top and ev.top[1] then ev.top[1].order = ev.order end
	ev.dir = ({ cw = "ccw", ccw = "cw", nearFirst = "farFirst" })[ev.dir] or ev.dir
	ev.dirWhy = "cost"
	return back, ev
end

-- Twice the signed area of the round hub -> stops -> hub: below 0 when it
-- runs clockwise (world y grows to the north), 0 when it has no area.
function route.signedArea(hub, order)
	local pts = { hub }
	for _, s in ipairs(order or {}) do pts[#pts + 1] = s end
	local a = 0
	for i = 1, #pts do
		local p, q = pts[i], pts[i % #pts + 1]
		a = a + p.x * q.y - q.x * p.y
	end
	return a
end

-- The order the other way round when it runs anticlockwise.
function route.clockwise(hub, order)
	if route.signedArea(hub, order) <= 0 then return order end
	local back = {}
	for i = #order, 1, -1 do back[#back + 1] = order[i] end
	return back
end

-- The way round a loop runs as its stops are ordered (at: where it starts
-- and ends, not a stop of it with noHub: route.lineStops): "cw", "ccw", or
-- nil when they do not tell: fewer than three places, one not read, or
-- nearly on one line (route.FLAT: the area's sign is then set by the
-- stops' last metres, as for route.orient).
function route.turn(at, order, noHub)
	local pts = {}
	if not noHub then pts[1] = at or false end
	for _, s in ipairs(order or {}) do pts[#pts + 1] = s end
	if #pts < 3 then return nil end
	for _, p in ipairs(pts) do
		if type(p) ~= "table" or type(p.x) ~= "number" or type(p.y) ~= "number" then return nil end
	end
	local first = table.remove(pts, 1)
	if route.flatness(first, pts) < route.FLAT then return nil end
	return route.signedArea(first, pts) < 0 and "cw" or "ccw"
end

-- The stop orders of a group (stops = the group's stops without the hub).
-- Returns { order } for p2p and loop1 and { clockwise, anticlockwise } for
-- a loop both ways; each order lists the stops after the hub. Empty when
-- the group has no stops. The second value, for a loop: how its order was
-- chosen (route.loopEval's record). way: a loop1's (route.orient); a loop
-- both ways always has the clockwise one first.
function route.orders(kind, hub, stops, dist, way)
	if type(stops) ~= "table" or #stops == 0 or type(hub) ~= "table" then return {} end
	if kind == "p2p" then return { route.outward(hub, stops, dist) } end
	local loop, ev = route.loopEval(hub, stops, dist, kind == "loop1" and way or nil)
	-- (loopEval's order runs as it should already: clockwise, or from the
	-- nearer stop when nearly on one line, route.orient)
	local fwd = loop
	if kind == "loop1" then return { fwd }, ev end
	local back = {}
	for i = #fwd, 1, -1 do back[#back + 1] = fwd[i] end
	return { fwd, back }, ev
end

-- The stops of one line, hub first, as the game's line lists them.
-- noHub: a group that does not stop at the hub: the line starts at the
-- first stop of order, a loop goes
-- from the last back to the first, an out-and-back turns at the first and
-- the last (A, B, C, B); the hub is not in it.
function route.lineStops(kind, hub, order, noHub)
	local out = {}
	if not noHub then out[1] = hub end
	for _, s in ipairs(order) do out[#out + 1] = s end
	if kind == "p2p" then
		for i = #order - 1, noHub and 2 or 1, -1 do out[#out + 1] = order[i] end
	end
	return out
end

-- Length of one round in metres (estimate). noHub: as route.lineStops.
function route.length(kind, hub, order, dist, noHub)
	dist = dist or euclid
	if #order == 0 then return 0 end
	if noHub then
		local seq = route.lineStops(kind, hub, order, true)
		local L = 0
		for i = 1, #seq do L = L + dist(seq[i], seq[i % #seq + 1]) end
		return L * route.DETOUR
	end
	local L, p = 0, hub
	for _, s in ipairs(order) do
		L = L + dist(p, s)
		p = s
	end
	if kind == "p2p" then L = L * 2 else L = L + dist(p, hub) end
	return L * route.DETOUR
end

-- Length of one round in metres, leg by leg: legLength(a, b) gives the
-- metres from a to b (the window's road ways, route.DETOUR times the
-- straight line where there is none). The round is the line's stops as a
-- cycle, back to the hub at the end (noHub: back to its first stop,
-- route.lineStops); with the straight line times DETOUR for
-- each leg it is route.length.
function route.roundLength(kind, hub, order, legLength, noHub)
	if type(order) ~= "table" or #order == 0 then return 0 end
	legLength = legLength or function(a, b) return euclid(a, b) * route.DETOUR end
	local seq = route.lineStops(kind, hub, order, noHub)
	local L = 0
	for i = 1, #seq do
		L = L + legLength(seq[i], seq[i % #seq + 1])
	end
	return L
end

-- A loop's stops turned round so that first comes first (spec 11.26 11b:
-- the hub at the head of a loop's list; a loop's order may be
-- turned): the same stops in the same order, another first. list: station
-- groups (or stops), compared with ==. nil and why: "empty" (none), "nofirst"
-- (first is not in it), "twice" (one is in it twice: which visit is the head
-- would be a guess, and the e2e of the turn did not cover it). The
-- second value: whether it changed (false when
-- first is first already).
function route.turnedTo(list, first)
	if type(list) ~= "table" or #list == 0 then return nil, "empty" end
	local seen, at = {}, nil
	for i = 1, #list do
		local g = list[i]
		if g == nil or seen[g] then return nil, "twice" end
		seen[g] = true
		if g == first then at = i end
	end
	if not at then return nil, "nofirst" end
	local out = {}
	for i = at, #list do out[#out + 1] = list[i] end
	for i = 1, at - 1 do out[#out + 1] = list[i] end
	return out, at ~= 1
end

-- Exposed for the tests.
route._tourLength = tourLength

return route
