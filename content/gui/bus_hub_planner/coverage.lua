-- Bus Hub Planner: how much of a town bus stops reach, and the three
-- placement options (pure Lua, no game API).
--
-- What is counted (spec 11.16): the share
-- (the percent beside the tabs, the options' targets and their percent) is
-- the town's buildings reached by count, homes, shops and works each 1
-- whatever their size; the people beside it are the homes' only, reached
-- over all. Since spec 11.19 a home's people are those
-- living in it (coverage.applyResidents), its capacity only when they
-- were not read; before, its capacity, which was the town window's
-- population [計測 2026-12-05]. Counted by capacity over all uses before, the big
-- works and shops near the middle made the share high while the outskirts'
-- houses were left out [計測, same e2e: 93 % by capacity, 88 % by count].
--
-- A stop reaches through its catchment areas (areas: {x, y, r} each, as
-- the game has them; read.stations). A building counts as reached when its
-- box (its BOUNDING_VOLUME's bbox, x and y; read.buildings) touches one of
-- those circles: the nearest point of the box lies within the radius of
-- the circle's middle; a building is counted once however many circles it
-- touches. A building read without a box counts by its centre. The game
-- counts the same way [計測 2026-12-01, spec 11.5: the buildings
-- catchmentAreaSystem.getStationCatchables lists for a station were every
-- building whose centre is within 160 m and every one whose box touches
-- the circle and none farther, but for two touching ones at one of the two
-- stations read], not by a walk along the person network as this note
-- said before. The areas are kept as read, not as one circle round their
-- mean: a bus station had two areas 50 m apart of radius 175 [計測
-- 2026-12-01, spec 11.5 追記: St Mary Cray 77168], a street stop with a
-- platform on each side two of 160 about 12 m apart. A stop still to place
-- (and one whose areas were not read) has one circle of RADIUS at its
-- counting point (coverage.at).
--
-- The options: the fewest new stops (greedy, most uncovered buildings
-- first) on top of the stops the town already has, until 60 %, 80 % and
-- 95 % of the buildings are reached. The greedy run is made once up to the
-- highest target; each option is a prefix of it, so a bigger option always
-- keeps the stops of a smaller one.
local coverage = {}

-- the base game's small street stops (stations/street/small_stops/*.con.lua
-- catchmentAreaRadius; catchmentAreas[].radius read 160 in a game): a stop
-- still to place, and a stop whose areas were not read
coverage.RADIUS = 160
-- Areas of the same radius whose middles are this close are drawn as one
-- disc at their mean (coverage.discs): a street stop's two platforms face
-- each other about 12 m apart [計測 2026-12-01, spec 11.5], and two
-- see-through discs on top of each other would show darker than any other
-- stop's. A bus station's two areas 50 m apart (spec 11.5 追記) stay two.
-- Drawing only; the count keeps every area.
coverage.MERGE_DISTANCE = 30
-- radii this close are the same radius for that (a float read as 160.0001)
coverage.SAME_RADIUS = 0.5
-- at most this many areas are taken from one stop (a station's list is
-- read by index up to 64, read.groupAreas; a plan's are a copy of those)
coverage.MAX_AREAS = 64
coverage.TARGETS = { 0.60, 0.80, 0.95 }
-- the way the share counts, as coverstat names its rates ("cap", "count",
-- "residential"): told in coverstat's answer, so a reading says which of
-- its rates the window shows
coverage.RATE = "count"
-- new stops keep this far apart (and from the stops already there), as a
-- share of the radius: closer stops would mostly share their buildings
coverage.MIN_SPACING = 1.1
-- a town never gets more new stops than this from one option
coverage.MAX_NEW_STOPS = 80

local function finite(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function validPoint(p)
	return type(p) == "table" and finite(p.x) and finite(p.y)
end

-- Whether a building's box is there: four finite numbers, min below max.
local function hasBox(b)
	return finite(b.x0) and finite(b.y0) and finite(b.x1) and finite(b.y1) and b.x0 <= b.x1 and b.y0 <= b.y1
end

-- Buildings with a position and a positive capacity; the rest are dropped.
-- A box that is not whole (a missing or odd corner) is left off a copy, so
-- the building counts by its centre.
function coverage.cleanBuildings(buildings)
	local out = {}
	for _, b in ipairs(type(buildings) == "table" and buildings or {}) do
		if validPoint(b) and finite(b.cap) and b.cap > 0 then
			if (b.x0 ~= nil or b.y0 ~= nil or b.x1 ~= nil or b.y1 ~= nil) and not hasBox(b) then
				local c = {}
				for k, v in pairs(b) do c[k] = v end
				c.x0, c.y0, c.x1, c.y1 = nil, nil, nil, nil
				b = c
			end
			out[#out + 1] = b
		end
	end
	return out
end

function coverage.totalCapacity(buildings)
	local n = 0
	for _, b in ipairs(buildings) do n = n + b.cap end
	return n
end

-- Whether a building is a home (read.buildings' use "R"): the people
-- count homes only. A building of no known use is not one.
function coverage.isHome(b)
	return type(b) == "table" and b.use == "R"
end

-- Whether a building's people come to it rather than live in it: a shop
-- or a work (read.buildings' use "C" or "I"), what the stops tab's second
-- number counts (spec 11.41). Town buildings only: the industries (works
-- that are not a TOWN_BUILDING) are not in the list read.
function coverage.isVisited(b)
	return type(b) == "table" and (b.use == "C" or b.use == "I")
end

-- The people of one building (spec 11.19): a home's
-- residents (b.people, coverage.applyResidents) when they were read, else
-- its capacity; 0 for a building that is not a home (spec 11.16: the
-- people count homes only).
function coverage.peopleIn(b)
	if not coverage.isHome(b) then return 0 end
	if finite(b.people) and b.people >= 0 then return b.people end
	return finite(b.cap) and b.cap or 0
end

-- Puts the people living in each home on the buildings (b.people), so
-- every count of people (a stop's tooltip and "範囲 {n} 人", the people
-- beside the tabs and the town's total) is of residents, not of what the
-- homes hold (spec 11.19). counts: { [building entity] =
-- residents } (read.residents); a home missing from it has no one living
-- there (0); a home with no entity keeps its capacity. counts not a table (not read): every home back to its
-- capacity (b.people taken off). A map that has none of the town's homes
-- (with an entity) while the town has some is taken as not read too: its
-- keys are then not the buildings read [推測 that they are: system.d.tl
-- types the key an Entity only], and every home at 0 would be wrong.
-- Returns "residents" or "capacity", the way the people are counted now
-- (the e2e's peopleBy), and why when capacity.
function coverage.applyResidents(buildings, counts)
	local read = type(counts) == "table"
	local why = (not read) and "not read" or nil
	if read then
		local homes, found = 0, 0
		for _, b in ipairs(type(buildings) == "table" and buildings or {}) do
			if coverage.isHome(b) and b.entity ~= nil then
				homes = homes + 1
				if counts[b.entity] ~= nil then found = found + 1 end
			end
		end
		if homes > 0 and found == 0 then
			read, why = false, "none of the town's " .. homes .. " homes is in the map"
		end
	end
	for _, b in ipairs(type(buildings) == "table" and buildings or {}) do
		if type(b) == "table" then
			if read and coverage.isHome(b) and b.entity ~= nil then
				local n = counts[b.entity]
				b.people = (finite(n) and n >= 0) and n or 0
			else
				b.people = nil
			end
			-- the people whose destination a shop or a work is (spec 11.41:
			-- the stops tab's "demand" beside the residents),
			-- from the same map: a key per destination, so one person with
			-- a shop and a work both reached counts twice. Missing from the
			-- map: no one goes there (0); not read, or no entity: nil (the
			-- label's "–", not a 0)
			if read and coverage.isVisited(b) and b.entity ~= nil then
				local n = counts[b.entity]
				b.visitors = (finite(n) and n >= 0) and n or 0
			else
				b.visitors = nil
			end
		end
	end
	if read then return "residents" end
	return "capacity", why
end

-- The people of the town: its homes' residents (capacity where they were
-- not read, coverage.peopleIn).
function coverage.totalPeople(buildings)
	local n = 0
	for _, b in ipairs(type(buildings) == "table" and buildings or {}) do
		n = n + coverage.peopleIn(b)
	end
	return n
end

-- Where a stop's mark and ground circle go, and where its one circle is
-- when it has no areas of its own (coverage.areasOf): its catchment areas'
-- middle (cx, cy, read.stations) when it has one, else the point the
-- window works with (x, y: a stop still to place).
function coverage.at(p)
	if type(p) ~= "table" then return nil end
	if finite(p.cx) and finite(p.cy) then return p.cx, p.cy end
	return p.x, p.y
end

local function validArea(a)
	return type(a) == "table" and finite(a.x) and finite(a.y) and finite(a.r) and a.r > 0
end

-- Whether a stop has catchment areas of its own (at least one whole one),
-- not the one circle coverage.areasOf makes for it.
function coverage.hasAreas(p)
	if type(p) ~= "table" or type(p.areas) ~= "table" then return false end
	for _, a in ipairs(p.areas) do
		if validArea(a) then return true end
	end
	return false
end

-- The circles a stop reaches through, { {x, y, r}, ... } (new tables): its
-- catchment areas (p.areas, read.stations) when at least one of them is
-- whole, else one circle of radius (RADIUS by default) at its counting
-- point (coverage.at). nil for a stop with no point.
function coverage.areasOf(p, radius)
	if type(p) ~= "table" then return nil end
	local out = {}
	if type(p.areas) == "table" then
		for _, a in ipairs(p.areas) do
			if #out >= coverage.MAX_AREAS then break end
			if validArea(a) then out[#out + 1] = { x = a.x, y = a.y, r = a.r } end
		end
	end
	if #out > 0 then return out end
	local x, y = coverage.at(p)
	if not (finite(x) and finite(y)) then return nil end
	return { { x = x, y = y, r = radius or coverage.RADIUS } }
end

-- The widest of a stop's circles (coverage.areasOf): the radius of its
-- ground circle and of its label's "範囲 {m} m". RADIUS for a stop with
-- no point.
function coverage.maxRadius(p, radius)
	local best = nil
	for _, a in ipairs(coverage.areasOf(p, radius) or {}) do
		if not best or a.r > best then best = a.r end
	end
	return best or radius or coverage.RADIUS
end

-- The discs the map draws for a stop: one per circle (coverage.areasOf),
-- but circles of the same radius whose middles are within MERGE_DISTANCE
-- of a disc's middle join it (greedy, in the areas' order), the disc moving
-- to their mean. { {x, y, r, n = the circles in it}, ... }, {} for a stop
-- with no point.
function coverage.discs(p, radius)
	local out = {}
	local d2 = coverage.MERGE_DISTANCE * coverage.MERGE_DISTANCE
	for _, a in ipairs(coverage.areasOf(p, radius) or {}) do
		local into = nil
		for _, d in ipairs(out) do
			local dx, dy = d.x - a.x, d.y - a.y
			if math.abs(d.r - a.r) <= coverage.SAME_RADIUS and dx * dx + dy * dy <= d2 then
				into = d
				break
			end
		end
		if into then
			into.sx, into.sy, into.n = into.sx + a.x, into.sy + a.y, into.n + 1
			into.x, into.y = into.sx / into.n, into.sy / into.n
		else
			out[#out + 1] = { x = a.x, y = a.y, r = a.r, n = 1, sx = a.x, sy = a.y }
		end
	end
	for _, d in ipairs(out) do d.sx, d.sy = nil, nil end
	return out
end

-- The distance squared from (x, y) to the nearest point of building b: its
-- box's, or its centre's when it has none (cleanBuildings).
local function dist2(b, x, y)
	if b.x0 ~= nil then
		local dx = math.max(b.x0 - x, 0, x - b.x1)
		local dy = math.max(b.y0 - y, 0, y - b.y1)
		return dx * dx + dy * dy
	end
	local dx, dy = b.x - x, b.y - y
	return dx * dx + dy * dy
end

-- Whether building b counts as reached from a stop at (x, y).
function coverage.touches(b, x, y, radius)
	radius = radius or coverage.RADIUS
	return dist2(b, x, y) <= radius * radius
end

-- How far a building's box reaches past its centre (its widest half), 0
-- without a box.
local function reachOf(b)
	if b.x0 == nil then return 0 end
	return math.max(b.x - b.x0, b.x1 - b.x, b.y - b.y0, b.y1 - b.y)
end

-- A grid of cells keyed by the buildings' centres, so the buildings near a
-- point are found without walking the whole town. A box reaches past its
-- centre by up to its widest half, so a cell is the radius plus the widest
-- such half: every building whose box touches a circle has its centre
-- within one cell of the circle's middle, and the 3 x 3 cells around it
-- hold them all (a wider circle, a bus station's 175 m, looks at as many
-- cells round it as it takes, near). A building reaching farther than half
-- the radius is kept in a list of its own, looked at for every circle, so
-- one very large box does not make every cell large (and every look slow).
-- (coverage.gridsMade counts them: the tests of how often an open makes
-- one)
coverage.gridsMade = 0
local function makeGrid(buildings, radius)
	coverage.gridsMade = coverage.gridsMade + 1
	local reach, large = 0, {}
	for i, b in ipairs(buildings) do
		local r = reachOf(b)
		if r > radius / 2 then large[#large + 1] = i else reach = math.max(reach, r) end
	end
	local cell = math.max(radius + reach, 1)
	local grid = { cell = cell, cells = {}, large = large, reach = reach }
	for i, b in ipairs(buildings) do
		if reachOf(b) <= radius / 2 then
			local key = math.floor(b.x / cell) .. ":" .. math.floor(b.y / cell)
			local list = grid.cells[key]
			if not list then
				list = {}
				grid.cells[key] = list
			end
			list[#list + 1] = i
		end
	end
	return grid
end

local function near(grid, buildings, x, y, r)
	local out = {}
	local cell = grid.cell
	local cx, cy = math.floor(x / cell), math.floor(y / cell)
	local r2 = r * r
	-- 1 for a circle no wider than the grid's (3 x 3 cells, as before)
	local span = math.max(1, math.ceil((r + grid.reach) / cell))
	for gx = cx - span, cx + span do
		for gy = cy - span, cy + span do
			for _, i in ipairs(grid.cells[gx .. ":" .. gy] or {}) do
				if dist2(buildings[i], x, y) <= r2 then out[#out + 1] = i end
			end
		end
	end
	for _, i in ipairs(grid.large) do
		if dist2(buildings[i], x, y) <= r2 then out[#out + 1] = i end
	end
	return out
end

-- Indexes of the buildings one circle at (x, y) reaches.
function coverage.reached(buildings, x, y, radius)
	radius = radius or coverage.RADIUS
	return near(makeGrid(buildings, radius), buildings, x, y, radius)
end

-- Indexes of the buildings stop p reaches through any of its circles
-- (coverage.areasOf), each once.
local function reachedBy(grid, buildings, p, radius)
	local areas = coverage.areasOf(p, radius) or {}
	-- one circle (every candidate of the options): near's list as it is,
	-- no second pass to drop twice-counted ones
	if #areas == 1 then return near(grid, buildings, areas[1].x, areas[1].y, areas[1].r) end
	local out, seen = {}, {}
	for _, a in ipairs(areas) do
		for _, i in ipairs(near(grid, buildings, a.x, a.y, a.r)) do
			if not seen[i] then
				seen[i] = true
				out[#out + 1] = i
			end
		end
	end
	return out
end

-- Indexes of the buildings stop p reaches (coverage.areasOf: its catchment
-- areas, or one circle of radius at its counting point), each once.
function coverage.reachedBy(buildings, p, radius)
	radius = radius or coverage.RADIUS
	return reachedBy(makeGrid(buildings, radius), buildings, p, radius)
end

-- The grid of a town's buildings for coverage.reachedOn, made once and
-- used for many stops one at a time (the residents' record counted one
-- stop a unit, across frames, until spec 11.42 took it down; no caller in
-- the game now), where a grid per stop (coverage.reachedBy) would make it
-- again for every stop.
function coverage.grid(buildings, radius)
	return makeGrid(type(buildings) == "table" and buildings or {}, radius or coverage.RADIUS)
end

-- Indexes of the buildings stop p reaches on a grid of coverage.grid (the
-- same buildings and radius): the same test as reachedBy and hitSet. {}
-- for a stop with no point.
function coverage.reachedOn(grid, buildings, p, radius)
	if type(grid) ~= "table" or type(buildings) ~= "table" or not validPoint(p) then return {} end
	return reachedBy(grid, buildings, p, radius or coverage.RADIUS)
end

-- Capacity reached by one circle.
function coverage.capacityAt(buildings, x, y, radius)
	local n = 0
	for _, i in ipairs(coverage.reached(buildings, x, y, radius)) do n = n + buildings[i].cap end
	return n
end

-- Capacity reached by one stop through its circles, every use (the e2e's
-- reach and coverstat set it beside the game's; not what the window shows).
function coverage.capacityOfStop(buildings, p, radius)
	local n = 0
	for _, i in ipairs(coverage.reachedBy(buildings, p, radius)) do n = n + buildings[i].cap end
	return n
end

-- People reached by one stop through its circles: its homes' residents
-- (coverage.peopleIn; the stop's tooltip and its hover label "範囲 {n}
-- 人", as the people beside the tabs count).
function coverage.peopleOfStop(buildings, p, radius)
	local n = 0
	for _, i in ipairs(coverage.reachedBy(buildings, p, radius)) do
		n = n + coverage.peopleIn(buildings[i])
	end
	return n
end

-- The people whose destination is a shop or a work stop p reaches (spec
-- 11.41: the stops tab's label's second number, by the industry icon):
-- the sum of the reached shops' and works' b.visitors
-- (coverage.applyResidents). nil when one of those was not read (no
-- entity, or the map not read): the label shows "–", not a number too
-- low. 0 for a stop that reaches no shop nor work. The caller tells a map
-- not read at all apart (model: peopleBy), as a stop of homes only has
-- nothing here to say so.
local function visitorsOf(buildings, reached)
	local n = 0
	for _, i in ipairs(reached) do
		local b = buildings[i]
		if coverage.isVisited(b) then
			if not finite(b.visitors) then return nil end
			n = n + b.visitors
		end
	end
	return n
end

function coverage.visitorsOfStop(buildings, p, radius)
	if type(buildings) ~= "table" then return nil end
	return visitorsOf(buildings, coverage.reachedBy(buildings, p, radius))
end

-- Both numbers of a stop's label at one reach (the model's stops: one
-- grid per stop, not two): coverage.peopleOfStop's and
-- coverage.visitorsOfStop's.
function coverage.numbersOfStop(buildings, p, radius)
	if type(buildings) ~= "table" then return 0, nil end
	return coverage.numbersOfStopOn(nil, buildings, p, radius)
end

-- The same on a grid of coverage.grid of these buildings at this radius,
-- made once for many stops (model.open's: a grid per stop was made of
-- every building of a large town again for each of its stops, several
-- times an open [ソース]); nil: one made here, as numbersOfStop.
function coverage.numbersOfStopOn(grid, buildings, p, radius)
	if type(buildings) ~= "table" then return 0, nil end
	radius = radius or coverage.RADIUS
	local reached = reachedBy(grid or makeGrid(buildings, radius), buildings, p, radius)
	local people = 0
	for _, i in ipairs(reached) do people = people + coverage.peopleIn(buildings[i]) end
	return people, visitorsOf(buildings, reached)
end

-- The buildings a set of stops reaches together, each through its circles
-- (coverage.areasOf): a set of indexes into buildings (i -> true). One
-- place for the share, the people (countOf, peopleOf, summary) and the
-- e2e's coverstat, so they all count the same buildings.
function coverage.hitSet(buildings, stops, radius)
	radius = radius or coverage.RADIUS
	local grid = makeGrid(buildings, radius)
	local hit = {}
	for _, s in ipairs(type(stops) == "table" and stops or {}) do
		if validPoint(s) then
			for _, i in ipairs(reachedBy(grid, buildings, s, radius)) do hit[i] = true end
		end
	end
	return hit
end

-- The buildings each of a list of stops reaches, on one grid: { [k] =
-- indexes into buildings (each once) }, {} for a stop with no point. The
-- same test as hitSet (the stop info counted the ranges the share counts,
-- spec 11.19, until spec 11.42 took it down; no caller in the game now)
-- without a grid per stop.
function coverage.reachedEach(buildings, stops, radius)
	radius = radius or coverage.RADIUS
	local grid = makeGrid(buildings, radius)
	local out = {}
	for k, s in ipairs(type(stops) == "table" and stops or {}) do
		out[k] = validPoint(s) and reachedBy(grid, buildings, s, radius) or {}
	end
	return out
end

-- Capacity reached by a set of stops together (each building once), each
-- through its circles (coverage.areasOf).
function coverage.capacityOf(buildings, stops, radius)
	local n = 0
	for i in pairs(coverage.hitSet(buildings, stops, radius)) do n = n + buildings[i].cap end
	return n
end

-- Buildings reached by a set of stops together (each once), by count.
function coverage.countOf(buildings, stops, radius)
	local n = 0
	for _ in pairs(coverage.hitSet(buildings, stops, radius)) do n = n + 1 end
	return n
end

-- People reached by a set of stops together: the homes' residents
-- (coverage.peopleIn).
function coverage.peopleOf(buildings, stops, radius)
	local n = 0
	for i in pairs(coverage.hitSet(buildings, stops, radius)) do
		n = n + coverage.peopleIn(buildings[i])
	end
	return n
end

-- The share of the town's buildings a set of stops reaches, by count (each
-- building 1). 0 for a town of no buildings.
function coverage.share(buildings, stops, radius)
	-- cleaned as the options clean them, so a building of no capacity or no
	-- position is not 1 of the count here and 0 there
	buildings = coverage.cleanBuildings(buildings)
	if #buildings == 0 then return 0 end
	return coverage.countOf(buildings, stops, radius) / #buildings
end

-- The percent shown beside the tabs (spec 11.14 (8), 11.16): reached /
-- all (buildings) rounded, but never 100 while one is left out and never 0
-- while one is reached (a rounded 100 % would tell the player the town is
-- all reached when it is not). 0 when total is 0 or less.
function coverage.percent(people, total)
	people, total = tonumber(people) or 0, tonumber(total) or 0
	-- NaN fails every comparison, so it would pass the guards below and
	-- come out as "nan%" in the tabs' row
	if people ~= people or total ~= total then return 0 end
	if total <= 0 or people <= 0 then return 0 end
	local pct = math.floor(people / total * 100 + 0.5)
	if people < total and pct > 99 then pct = 99 end
	if pct < 1 then pct = 1 end
	if pct > 100 then pct = 100 end
	return pct
end

-- What the tabs' row shows, counted once (spec 11.14 (8), 11.16):
-- { pct, hit, n, people, total }. pct is the share by count (hit of the n
-- buildings, as the placement options count them); people and total the
-- homes' residents reached and all of them (coverage.peopleIn: their
-- capacity where the residents were not read).
function coverage.summary(buildings, stops, radius)
	buildings = coverage.cleanBuildings(buildings)
	local hit, people = 0, 0
	if #buildings > 0 then
		for i in pairs(coverage.hitSet(buildings, stops, radius)) do
			hit = hit + 1
			people = people + coverage.peopleIn(buildings[i])
		end
	end
	return { pct = coverage.percent(hit, #buildings), hit = hit, n = #buildings,
		people = people, total = coverage.totalPeople(buildings) }
end

-- The three placement options.
--   buildings: { {x, y, cap}, ... }
--   candidates: places a new stop can go, { {x, y, ...}, ... } (street
--     midpoints; any extra fields come along in the result)
--   existing: stops the town already has, { {x, y, cx, cy, areas}, ... }:
--     their buildings counted through their catchment areas
--     (coverage.areasOf), the new stops kept apart from x, y
--   opts.avoid: places the player took out of a plan, { {x, y}, ... }: no
--     candidate within the spacing of one is used, so the run puts the stop
--     on another street nearby instead
-- Returns { {target, stops = {candidate, ...}, newCount, count, share}, ... }
-- in the order of opts.targets; count includes the existing stops.
function coverage.options(buildings, candidates, existing, opts)
	opts = opts or {}
	local radius = opts.radius or coverage.RADIUS
	local targets = opts.targets or coverage.TARGETS
	local spacing = radius * (opts.minSpacing or coverage.MIN_SPACING)
	local maxNew = opts.maxNewStops or coverage.MAX_NEW_STOPS
	buildings = coverage.cleanBuildings(buildings)
	-- by count (spec 11.16): each building 1
	local total = #buildings
	local grid = makeGrid(buildings, radius)

	local covered, n = {}, 0
	local placed = {}
	local nExisting = 0
	for _, s in ipairs(type(existing) == "table" and existing or {}) do
		if validPoint(s) then
			nExisting = nExisting + 1
			placed[#placed + 1] = s
			for _, i in ipairs(reachedBy(grid, buildings, s, radius)) do
				if not covered[i] then
					covered[i] = true
					n = n + 1
				end
			end
		end
	end

	local avoid = {}
	for _, a in ipairs(type(opts.avoid) == "table" and opts.avoid or {}) do
		if validPoint(a) then avoid[#avoid + 1] = a end
	end
	local function avoided(c)
		local s2 = spacing * spacing
		for _, a in ipairs(avoid) do
			local dx, dy = a.x - c.x, a.y - c.y
			if dx * dx + dy * dy < s2 then return true end
		end
		return false
	end

	local cands = {}
	for _, c in ipairs(type(candidates) == "table" and candidates or {}) do
		if validPoint(c) and not avoided(c) then
			-- a candidate has no areas: one circle of radius at x, y
			cands[#cands + 1] = { c = c, reach = reachedBy(grid, buildings, c, radius) }
		end
	end

	local function farEnough(c)
		local s2 = spacing * spacing
		for _, p in ipairs(placed) do
			local dx, dy = p.x - c.x, p.y - c.y
			if dx * dx + dy * dy < s2 then return false end
		end
		return true
	end

	local highest = 0
	for _, t in ipairs(targets) do highest = math.max(highest, t) end

	-- shareAfter[k] = share with the first k new stops
	local chosen, shareAfter = {}, { [0] = total > 0 and n / total or 0 }
	while total > 0 and n / total < highest and #chosen < maxNew do
		local best, bestGain = nil, 0
		for _, entry in ipairs(cands) do
			if not entry.used and farEnough(entry.c) then
				local gain = 0
				for _, i in ipairs(entry.reach) do
					if not covered[i] then gain = gain + 1 end
				end
				if gain > bestGain then best, bestGain = entry, gain end
			end
		end
		if not best then break end
		best.used = true
		chosen[#chosen + 1] = best.c
		placed[#placed + 1] = best.c
		for _, i in ipairs(best.reach) do
			if not covered[i] then
				covered[i] = true
				n = n + 1
			end
		end
		shareAfter[#chosen] = n / total
	end

	local out = {}
	for _, t in ipairs(targets) do
		local k = #chosen
		for j = 0, #chosen do
			if shareAfter[j] >= t then
				k = j
				break
			end
		end
		local stops = {}
		for j = 1, k do stops[j] = chosen[j] end
		out[#out + 1] = { target = t, stops = stops, newCount = k, count = k + nExisting,
			share = shareAfter[k] or 0, reached = shareAfter[k] ~= nil and shareAfter[k] >= t }
	end
	return out
end

-- Street midpoints a stop can go on: streets at least minLength long (the
-- base stop keeps 10 m from crossings on each side, small_stops/*.con.lua
-- minDistToCrossing).
--   edges: { {id, x0, y0, x1, y1}, ... }
function coverage.candidatesFromEdges(edges, minLength)
	minLength = minLength or 30
	local out = {}
	for _, e in ipairs(type(edges) == "table" and edges or {}) do
		if type(e) == "table" and finite(e.x0) and finite(e.y0) and finite(e.x1) and finite(e.y1) then
			local dx, dy = e.x1 - e.x0, e.y1 - e.y0
			local len = math.sqrt(dx * dx + dy * dy)
			if len >= minLength then
				out[#out + 1] = { x = (e.x0 + e.x1) / 2, y = (e.y0 + e.y1) / 2, edge = e.id, length = len }
			end
		end
	end
	return out
end

return coverage
