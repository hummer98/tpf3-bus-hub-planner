-- Bus Hub Planner: what the cover share is made of, for the e2e's coverstat
-- (pure Lua, no game API). The share the window shows (model.coverageShare)
-- counts the town's buildings, each 1 (spec 11.16, coverage.RATE "count";
-- by capacity over all uses before 2026-12-05); these numbers set it beside
-- the other ways of counting (by capacity, the homes' people only), to see
-- which matches what the player sees of a town. Nothing here changes how
-- the share or the options are worked out: it counts the same buildings
-- (coverage.hitSet) every way.
local coverage = require "hummer_bus_hub_planner::/gui/bus_hub_planner/coverage.lua"

local coverstat = {}

coverstat.USES = { "R", "C", "I" }
-- distance bands from the town's centre: this many, by building count
coverstat.BANDS = 5
coverstat.MAX_BANDS = 10
-- buildings listed as not reached, unless asked for more (and at most MAX)
coverstat.LIST = 10
coverstat.MAX_LIST = 300
coverstat.SORTS = { "centre", "far", "cap", "gap" }

local function finite(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function r1(v)
	if not finite(v) then return nil end
	return math.floor(v * 10 + 0.5) / 10
end

local function ratio(a, b)
	if not finite(b) or b <= 0 then return 0 end
	return a / b
end

local function tally()
	return { n = 0, hit = 0, cap = 0, hitCap = 0, people = 0, hitPeople = 0 }
end

-- Per use (R, C, I) and all: the buildings, those reached, their capacity
-- and the capacity reached, their people and the people reached (the
-- homes' residents, coverage.peopleIn: the people beside the tabs; 0 in C
-- and I). A building of no known use counts in all only.
function coverstat.byUse(buildings, hit)
	local out = { all = tally() }
	for _, u in ipairs(coverstat.USES) do out[u] = tally() end
	for i, b in ipairs(buildings) do
		local rows = { out.all, out[b.use] }
		for _, t in ipairs(rows) do
			t.n = t.n + 1
			t.cap = t.cap + b.cap
			t.people = t.people + coverage.peopleIn(b)
			if hit[i] then
				t.hit = t.hit + 1
				t.hitCap = t.hitCap + b.cap
				t.hitPeople = t.hitPeople + coverage.peopleIn(b)
			end
		end
	end
	return out
end

-- The three shares from byUse: by capacity, by building count (the
-- window's since spec 11.16, coverage.RATE), by the homes' capacity only
-- (the people beside the tabs). 0 where there is nothing to divide by.
function coverstat.rates(u)
	return { cap = ratio(u.all.hitCap, u.all.cap), count = ratio(u.all.hit, u.all.n),
		residential = ratio(u.R.hitCap, u.R.cap) }
end

-- One stop set: { stops = how many had a point, byUse, rates }.
function coverstat.set(buildings, stops, hit)
	-- the stops coverage.hitSet counts: those with x and y
	local n = 0
	for _, s in ipairs(type(stops) == "table" and stops or {}) do
		if type(s) == "table" and finite(s.x) and finite(s.y) then n = n + 1 end
	end
	local u = coverstat.byUse(buildings, hit)
	return { stops = n, byUse = u, rates = coverstat.rates(u) }
end

-- The centre the bands are measured from: (cx, cy) when given (the town's
-- own position), else the buildings' mean. Returns x, y, from ("town",
-- "buildings" or nil when there is neither).
function coverstat.centre(buildings, cx, cy)
	if finite(cx) and finite(cy) then return cx, cy, "town" end
	local sx, sy, n = 0, 0, 0
	for _, b in ipairs(buildings) do sx, sy, n = sx + b.x, sy + b.y, n + 1 end
	if n == 0 then return nil, nil, nil end
	return sx / n, sy / n, "buildings"
end

-- The band of each building: the buildings sorted by distance from (cx, cy)
-- (ties by their order in the list) and cut into k runs of equal count (as
-- near as whole numbers go: band of the r-th = floor((r - 1) k / n) + 1),
-- so band k is the farthest fifth with k = 5. Returns band (i -> band),
-- dist (i -> m), edges ({band, from, to, n}; from, to the nearest and the
-- farthest building's distance, nil in a band with none).
function coverstat.bands(buildings, cx, cy, k)
	local order, dist, band = {}, {}, {}
	for i, b in ipairs(buildings) do
		dist[i] = math.sqrt((b.x - cx) ^ 2 + (b.y - cy) ^ 2)
		order[#order + 1] = i
	end
	table.sort(order, function(a, b)
		if dist[a] ~= dist[b] then return dist[a] < dist[b] end
		return a < b
	end)
	local n = #order
	local edges = {}
	for j = 1, k do edges[j] = { band = j, n = 0 } end
	for r, i in ipairs(order) do
		local j = math.floor((r - 1) * k / n) + 1
		band[i] = j
		local e = edges[j]
		e.n = e.n + 1
		if e.from == nil then e.from = dist[i] end
		e.to = dist[i]
	end
	return band, dist, edges
end

-- Per band, for one set: { band, from, to, n, hit, r, rHit, cap, hitCap,
-- rCap, rHitCap } (r: homes).
function coverstat.bandRows(buildings, hit, band, edges)
	local rows = {}
	for j, e in ipairs(edges) do
		rows[j] = { band = j, from = r1(e.from), to = r1(e.to), n = 0, hit = 0, r = 0, rHit = 0, cap = 0, hitCap = 0,
			rCap = 0, rHitCap = 0 }
	end
	for i, b in ipairs(buildings) do
		local t = rows[band[i]]
		if t then
			local home = b.use == "R"
			t.n = t.n + 1
			t.cap = t.cap + b.cap
			if home then
				t.r = t.r + 1
				t.rCap = t.rCap + b.cap
			end
			if hit[i] then
				t.hit = t.hit + 1
				t.hitCap = t.hitCap + b.cap
				if home then
					t.rHit = t.rHit + 1
					t.rHitCap = t.rHitCap + b.cap
				end
			end
		end
	end
	return rows
end

-- The distance from building b (its box's nearest point, its centre without
-- one) to (x, y).
local function boxDist(b, x, y)
	if b.x0 ~= nil then
		local dx = math.max(b.x0 - x, 0, x - b.x1)
		local dy = math.max(b.y0 - y, 0, y - b.y1)
		return math.sqrt(dx * dx + dy * dy)
	end
	return math.sqrt((b.x - x) ^ 2 + (b.y - y) ^ 2)
end

-- The stop nearest building b: { stop (its id), d (b's centre to the
-- stop's point, coverage.at), gap (b's box to the nearest of the stop's
-- circles' edge: how much farther its range would have to reach; the
-- smallest over all stops, and that stop is the one named) }, or nil with
-- no stops.
function coverstat.nearest(b, stops)
	local best = nil
	for _, s in ipairs(type(stops) == "table" and stops or {}) do
		-- as coverage.hitSet: a stop counts with x and y
		local x, y = coverage.at(s)
		if type(s) == "table" and finite(s.x) and finite(s.y) and finite(x) and finite(y) then
			local gap = nil
			for _, a in ipairs(coverage.areasOf(s) or {}) do
				local g = boxDist(b, a.x, a.y) - a.r
				if gap == nil or g < gap then gap = g end
			end
			if gap ~= nil and (best == nil or gap < best.gap) then
				best = { stop = s.id, gap = gap, d = math.sqrt((b.x - x) ^ 2 + (b.y - y) ^ 2) }
			end
		end
	end
	if best then best.gap, best.d = r1(best.gap), r1(best.d) end
	return best
end

-- The buildings one set does not reach, listed up to limit: { n (all of
-- them), sort, list = { {entity, x, y, use, level, cap, d, band, nearest}
-- } }. sort: centre (nearest the centre first, the default), far (farthest
-- first), cap (largest capacity first), gap (nearest a range first); ties
-- by entity, then by their order.
function coverstat.missed(buildings, hit, stops, dist, band, limit, sort)
	local out = {}
	for i in ipairs(buildings) do
		if not hit[i] then out[#out + 1] = i end
	end
	sort = sort or "centre"
	-- gap needs every missed building's nearest stop; kept for the list
	local gaps, nearOf = {}, {}
	if sort == "gap" then
		for _, i in ipairs(out) do
			local nb = coverstat.nearest(buildings[i], stops)
			nearOf[i] = nb or false
			gaps[i] = nb and nb.gap or math.huge
		end
	end
	local function key(i)
		if sort == "far" then return -dist[i] end
		if sort == "cap" then return -buildings[i].cap end
		if sort == "gap" then return gaps[i] end
		return dist[i]
	end
	table.sort(out, function(a, b)
		local ka, kb = key(a), key(b)
		if ka ~= kb then return ka < kb end
		local ea, eb = buildings[a].entity, buildings[b].entity
		if type(ea) == "number" and type(eb) == "number" and ea ~= eb then return ea < eb end
		return a < b
	end)
	local list = {}
	for k = 1, math.min(#out, limit) do
		local i = out[k]
		local b = buildings[i]
		local nb = nearOf[i]
		if nb == nil then nb = coverstat.nearest(b, stops) end
		list[k] = { entity = b.entity, x = r1(b.x), y = r1(b.y), use = b.use, level = b.level, cap = b.cap,
			d = r1(dist[i]), band = band[i], nearest = nb or nil }
	end
	return { n = #out, sort = sort, list = list }
end

-- Everything coverstat answers that is worked out of the plan, pure.
--   buildings: as the window counts them (coverage.cleanBuildings is
--     applied again; a building of no capacity is dropped)
--   sets: { plan = stops, now = stops } (the stops of each, any order)
--   options: { {target, stops, share}, ... }: each option's stops all
--     together (the town's and the new ones), share the option's own
--   centre: { x, y } of the town, or nil (the buildings' mean then)
--   opts: bands (count), list (count), sort, missedOf ("plan" or "now")
-- Returns { centre = {x, y, from}, windowRate (which of the rates the
-- window shows: coverage.RATE), buildings, bands = {how, k, edges},
-- sets = { plan, now } (each: stops, byUse, rates, bands), options,
-- missed = { of, n, sort, list } }.
function coverstat.measure(buildings, sets, options, centre, opts)
	opts = opts or {}
	buildings = coverage.cleanBuildings(buildings)
	local k = math.max(1, math.min(coverstat.MAX_BANDS, opts.bands or coverstat.BANDS))
	local limit = math.max(0, math.min(coverstat.MAX_LIST, opts.list or coverstat.LIST))
	local cx, cy, from = coverstat.centre(buildings, centre and centre.x, centre and centre.y)
	local band, dist, edges = {}, {}, {}
	if from then band, dist, edges = coverstat.bands(buildings, cx, cy, k) end
	local noBox = 0
	for _, b in ipairs(buildings) do if b.x0 == nil then noBox = noBox + 1 end end
	local out = {
		centre = { x = r1(cx), y = r1(cy), from = from or "none" },
		windowRate = coverage.RATE,
		buildings = { n = #buildings, cap = coverage.totalCapacity(buildings), noBox = noBox },
		bands = { how = "distance from the centre, cut into runs of equal building count", k = k, edges = {} },
		sets = {}, options = {},
	}
	for j, e in ipairs(edges) do out.bands.edges[j] = { band = j, from = r1(e.from), to = r1(e.to), n = e.n } end
	local hits = {}
	for _, name in ipairs({ "plan", "now" }) do
		local stops = sets and sets[name] or {}
		local hit = coverage.hitSet(buildings, stops)
		hits[name] = hit
		local s = coverstat.set(buildings, stops, hit)
		s.bands = coverstat.bandRows(buildings, hit, band, edges)
		out.sets[name] = s
	end
	for i, o in ipairs(type(options) == "table" and options or {}) do
		local hit = coverage.hitSet(buildings, o.stops)
		local s = coverstat.set(buildings, o.stops, hit)
		s.option, s.target, s.newCount, s.optionShare = i, o.target, o.newCount, o.share
		out.options[i] = s
	end
	local of = opts.missedOf == "now" and "now" or "plan"
	local m = coverstat.missed(buildings, hits[of], sets and sets[of] or {}, dist, band, limit, opts.sort)
	m.of = of
	out.missed = m
	return out
end

return coverstat
