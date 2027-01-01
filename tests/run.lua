-- Offline tests for Bus Hub Planner. Run from anywhere:
--   luajit tests/run.lua
-- Only the modules without game API are loaded here (content/gui/
-- bus_hub_planner/{codec,coverage,geometry,plan,present,route}.lua);
-- tests/run_game.lua checks the game-facing files against stubs.

local root = (arg and arg[0] or "tests/run.lua"):match("^(.*)/tests/[^/]*$") or "."

-- The game's GUI Lua ("Lua 5.2") has a table.unpack that ignores i and j
-- and gives the whole table, and no global unpack (IWB-1, measured
-- 2026-12-08). run.lua runs everything a second time with
-- BHP_GAME_UNPACK=1, which puts that unpack here, so the content cannot
-- lean on the range; the tests' own unpack is the real one.
local realUnpack = table.unpack or unpack
if os.getenv("BHP_GAME_UNPACK") == "1" then
	table.unpack = function(t) return realUnpack(t) end
	unpack = nil
end

local loaders = package.loaders or package.searchers
table.insert(loaders, 2, function(name)
	local rel = name:match("^hummer_bus_hub_planner::/(.*)$")
	if rel then return assert(loadfile(root .. "/content/" .. rel)) end
end)

local failures, passes = 0, 0
local function test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passes = passes + 1
		print("PASS " .. name)
	else
		failures = failures + 1
		print("FAIL " .. name .. "\n     " .. tostring(err))
	end
end
local function eq(a, b, msg)
	if a ~= b then error((msg or "values differ") .. ": " .. tostring(a) .. " ~= " .. tostring(b), 2) end
end
local function near(a, b, eps, msg)
	if type(a) ~= "number" or math.abs(a - b) > (eps or 1e-9) then
		error((msg or "not near") .. ": " .. tostring(a) .. " ~= " .. tostring(b), 2)
	end
end
local function truthy(v, msg)
	if not v then error(msg or "expected a true value", 2) end
end
local function ids(list)
	local out = {}
	for _, s in ipairs(list) do out[#out + 1] = tostring(s.id) end
	return table.concat(out, ",")
end

local P = "hummer_bus_hub_planner::/gui/bus_hub_planner/"
local codec = require(P .. "codec.lua")
local coverage = require(P .. "coverage.lua")
local geometry = require(P .. "geometry.lua")
local plan = require(P .. "plan.lua")
local present = require(P .. "present.lua")
local route = require(P .. "route.lua")
local occlog = require(P .. "occlog.lua")
local occrec = require(P .. "occrec.lua")
local roads = require(P .. "roads.lua")
local consist = require(P .. "consist.lua")
local weights = require(P .. "weights.lua")

-- a userdata like the game's vectors and entity handles
local function userdata() return newproxy(true) end

------------------------------------------------------------------------
-- coverage
------------------------------------------------------------------------

local function grid(n, spacing, cap)
	local out = {}
	for i = 0, n - 1 do
		for j = 0, n - 1 do out[#out + 1] = { x = i * spacing, y = j * spacing, cap = cap or 10 } end
	end
	return out
end

test("coverage: a stop reaches buildings within the radius, edge included", function()
	local b = { { x = 0, y = 0, cap = 5 }, { x = 160, y = 0, cap = 7 }, { x = 161, y = 0, cap = 100 } }
	eq(coverage.capacityAt(b, 0, 0, 160), 12)
	eq(coverage.capacityAt(b, 0, 0), 12, "default radius is 160")
end)

test("coverage: buildings reached by two stops count once", function()
	local b = { { x = 0, y = 0, cap = 5 }, { x = 100, y = 0, cap = 7 } }
	eq(coverage.capacityOf(b, { { x = 0, y = 0 }, { x = 100, y = 0 } }, 160), 12)
	-- the share by count (spec 11.16): 1 of the 2 buildings, whatever their capacity
	near(coverage.share(b, { { x = 0, y = 0 } }, 50), 1 / 2)
end)

test("coverage: share of an empty town is 0, not a division by zero", function()
	eq(coverage.share({}, { { x = 0, y = 0 } }), 0)
	eq(coverage.share(coverage.cleanBuildings(nil), {}), 0)
end)

-- spec 11.14 (8), 11.16: the numbers beside the tabs, counted once: the
-- percent by building count, the people of the homes only
test("spec 11.16: coverage.summary: pct by building count, people of the homes; no stops, no buildings, nil", function()
	-- a home and a works near the stop, a home far off
	local b = { { x = 0, y = 0, cap = 600, use = "R" }, { x = 100, y = 0, cap = 400, use = "I" },
		{ x = 5000, y = 0, cap = 1000, use = "R" } }
	local s = coverage.summary(b, { { x = 0, y = 0 } })
	eq(s.hit, 2)
	eq(s.n, 3)
	eq(s.pct, 67, "2 of 3 buildings")
	eq(s.people, 600, "the works' 400 are not people")
	eq(s.total, 1600, "the homes' capacity only")
	-- no stops: 0 % and 0 of the town
	s = coverage.summary(b, {})
	eq(s.people, 0)
	eq(s.total, 1600)
	eq(s.hit, 0)
	eq(s.pct, 0)
	s = coverage.summary(b, nil)
	eq(s.people, 0)
	eq(s.pct, 0)
	-- no buildings: 0 / 0 and 0 %, no division by zero
	s = coverage.summary({}, { { x = 0, y = 0 } })
	eq(s.people, 0)
	eq(s.total, 0)
	eq(s.n, 0)
	eq(s.pct, 0)
	s = coverage.summary(nil, nil)
	eq(s.people, 0)
	eq(s.total, 0)
	eq(s.pct, 0)
	-- buildings but no homes: a percent, people 0 / 0
	s = coverage.summary({ { x = 0, y = 0, cap = 50, use = "C" }, { x = 9000, y = 0, cap = 5, use = "I" } },
		{ { x = 0, y = 0 } })
	eq(s.pct, 50)
	eq(s.people, 0)
	eq(s.total, 0)
	-- a building of no known use: a building (counted), not a home
	s = coverage.summary({ { x = 0, y = 0, cap = 7 } }, { { x = 0, y = 0 } })
	eq(s.pct, 100)
	eq(s.people, 0)
	-- a building reached by two stops counts once; the same count as the share
	s = coverage.summary(b, { { x = 0, y = 0 }, { x = 50, y = 0 } })
	eq(s.hit, 2)
	eq(s.people, 600)
	near(s.hit / s.n, coverage.share(b, { { x = 0, y = 0 }, { x = 50, y = 0 } }))
end)

test("spec 11.16: the share counts a big building and a small one the same", function()
	-- a block of flats of 1000 near the stop, a cottage of 1 far off
	local b = { { x = 0, y = 0, cap = 1000, use = "R" }, { x = 3000, y = 0, cap = 1, use = "R" } }
	near(coverage.share(b, { { x = 0, y = 0 } }), 0.5)
	near(coverage.share(b, { { x = 3000, y = 0 } }), 0.5)
	eq(coverage.summary(b, { { x = 3000, y = 0 } }).pct, 50)
	eq(coverage.summary(b, { { x = 3000, y = 0 } }).people, 1)
	eq(coverage.countOf(b, { { x = 0, y = 0 }, { x = 3000, y = 0 } }), 2)
	eq(coverage.RATE, "count")
end)

test("spec 11.16: the share and the summary leave out the buildings the options leave out (no capacity, no position)", function()
	local b = { { x = 0, y = 0, cap = 5, use = "R" }, { x = 3000, y = 0, cap = 5, use = "R" },
		{ x = 10, y = 0, cap = 0, use = "R" }, { x = 0 / 0, y = 0, cap = 9, use = "C" }, userdata() }
	near(coverage.share(b, { { x = 0, y = 0 } }), 0.5)
	local s = coverage.summary(b, { { x = 0, y = 0 } })
	eq(s.n, 2)
	eq(s.hit, 1)
	eq(s.total, 10)
	near(coverage.options(b, {}, { { x = 0, y = 0 } })[1].share, coverage.share(b, { { x = 0, y = 0 } }))
end)

test("spec 11.16: a stop's people are its homes' capacity only; totalPeople the homes'", function()
	local b = { { x = 0, y = 0, cap = 30, use = "R" }, { x = 10, y = 0, cap = 200, use = "C" },
		{ x = 20, y = 0, cap = 500, use = "I" }, { x = 30, y = 0, cap = 4 } }
	eq(coverage.peopleOfStop(b, { x = 0, y = 0 }), 30)
	eq(coverage.capacityOfStop(b, { x = 0, y = 0 }), 734, "every use, as before")
	eq(coverage.peopleOf(b, { { x = 0, y = 0 } }), 30)
	eq(coverage.totalPeople(b), 30)
	eq(coverage.totalPeople(nil), 0)
	eq(coverage.peopleOfStop(b, { x = 9000, y = 0 }), 0)
	truthy(coverage.isHome({ use = "R" }) and not coverage.isHome({ use = "C" }) and not coverage.isHome(nil))
end)

test("spec 11.16: the options take the stop reaching more buildings, not more capacity", function()
	-- west: one works of 1000; east: five houses of 2 (10 in all)
	local b = { { x = -1000, y = 0, cap = 1000, use = "I" } }
	for k = 0, 4 do b[#b + 1] = { x = 1000 + k * 10, y = 0, cap = 2, use = "R" } end
	local west, east = { x = -1000, y = 0, name = "west" }, { x = 1020, y = 0, name = "east" }
	local opts = coverage.options(b, { west, east }, {}, { targets = { 0.5, 1.0 } })
	eq(opts[1].newCount, 1)
	eq(opts[1].stops[1], east, "five buildings before one big one")
	near(opts[1].share, 5 / 6)
	eq(opts[2].newCount, 2)
	eq(opts[2].stops[2], west)
	near(opts[2].share, 1)
	-- the same with the west one first in the list
	opts = coverage.options(b, { east, west }, {}, { targets = { 0.5 } })
	eq(opts[1].stops[1], east)
end)

test("spec 11.14: coverage.percent rounds, but no 100 while some are left out and no 0 while some are reached", function()
	eq(coverage.percent(932, 1000), 93)
	eq(coverage.percent(0/0, 1000), 0)
	eq(coverage.percent(10, 0/0), 0)
	eq(coverage.percent(935, 1000), 94)
	-- rounded 100, someone left out: 99
	eq(coverage.percent(999, 1000), 99)
	eq(coverage.percent(1748, 1749), 99)
	eq(coverage.percent(1749, 1749), 100)
	-- rounded 0, someone reached: 1
	eq(coverage.percent(1, 1000), 1)
	eq(coverage.percent(4, 1000), 1)
	eq(coverage.percent(0, 1000), 0)
	-- nothing to divide by, or odd input
	eq(coverage.percent(0, 0), 0)
	eq(coverage.percent(5, 0), 0)
	eq(coverage.percent(nil, nil), 0)
	eq(coverage.percent(-3, 10), 0)
	-- more than the town (should not come): no more than 100
	eq(coverage.percent(12, 10), 100)
end)

test("spec 11.14: present.thousands puts a comma every three digits", function()
	eq(present.thousands(0), "0")
	eq(present.thousands(7), "7")
	eq(present.thousands(999), "999")
	eq(present.thousands(1000), "1,000")
	eq(present.thousands(1632), "1,632")
	eq(present.thousands(99999), "99,999")
	eq(present.thousands(123456), "123,456")
	eq(present.thousands(1234567), "1,234,567")
	eq(present.thousands(1631.6), "1,632")
	eq(present.thousands(-1500), "-1,500")
	eq(present.thousands(nil), "0")
	eq(present.thousands(0 / 0), "0")
	eq(present.thousands("12"), "0")
end)

test("coverage: cleanBuildings drops nil, NaN, zero capacity and userdata", function()
	local b = coverage.cleanBuildings({ { x = 0, y = 0, cap = 1 }, { x = 0 / 0, y = 0, cap = 1 },
		{ x = 0, y = 0, cap = 0 }, { x = 1, y = 1 }, userdata(), "x", { x = userdata(), y = 0, cap = 3 } })
	eq(#b, 1)
end)

test("coverage: three options reach their targets with the fewest stops, nested", function()
	local b = grid(10, 100, 10) -- 1 km x 1 km, 100 buildings of 10
	local cands = grid(10, 100, 0)
	local opts = coverage.options(b, cands, {})
	eq(#opts, 3)
	for i, o in ipairs(opts) do
		truthy(o.share >= coverage.TARGETS[i], "option " .. i .. " reaches " .. o.share)
		truthy(o.reached)
		eq(o.count, o.newCount)
	end
	truthy(opts[1].newCount <= opts[2].newCount and opts[2].newCount <= opts[3].newCount)
	-- a smaller option is a prefix of the bigger one
	for i = 1, opts[1].newCount do eq(opts[1].stops[i], opts[3].stops[i]) end
	-- removing the last stop of an option drops it below its target (fewest)
	local o = opts[2]
	local fewer = {}
	for i = 1, o.newCount - 1 do fewer[i] = o.stops[i] end
	truthy(coverage.share(b, fewer) < 0.80)
end)

test("coverage: existing stops count and are built on", function()
	local b = grid(10, 100, 10)
	local cands = grid(10, 100, 0)
	local without = coverage.options(b, cands, {})
	local with = coverage.options(b, cands, { { x = 450, y = 450 } })
	truthy(with[1].newCount <= without[1].newCount)
	eq(with[1].count, with[1].newCount + 1)
	-- no new stop right next to the existing one
	for _, s in ipairs(with[3].stops) do
		truthy((s.x - 450) ^ 2 + (s.y - 450) ^ 2 >= (160 * coverage.MIN_SPACING) ^ 2)
	end
end)

test("coverage: options when the target cannot be reached", function()
	local b = { { x = 0, y = 0, cap = 10 }, { x = 5000, y = 0, cap = 10 } }
	local opts = coverage.options(b, { { x = 0, y = 0 } }, {})
	eq(opts[1].newCount, 1)
	near(opts[1].share, 0.5)
	eq(opts[1].reached, false)
end)

test("coverage: options with no buildings, no candidates, nil inputs", function()
	local opts = coverage.options(nil, nil, nil)
	eq(#opts, 3)
	eq(opts[1].newCount, 0)
	eq(opts[1].share, 0)
	opts = coverage.options({ { x = 0, y = 0, cap = 4 } }, {}, {})
	eq(opts[3].newCount, 0)
	eq(opts[3].share, 0)
end)

test("coverage: options ignore userdata candidates and existing stops", function()
	local opts = coverage.options({ { x = 0, y = 0, cap = 4 } }, { userdata(), { x = 0, y = 0 } }, { userdata() })
	eq(opts[1].newCount, 1)
	eq(opts[1].count, 1)
end)

test("coverage: the greedy run stops at the new stop limit", function()
	local b = grid(20, 400, 1)
	local opts = coverage.options(b, grid(20, 400, 0), {}, { maxNewStops = 5 })
	eq(opts[3].newCount, 5)
end)

-- spec 11.5: the game counts a building whose box touches the circle
-- [計測 2026-12-01]; a stop's range from its catchment areas' middle
local function boxed(x, y, hw, hh, cap, entity)
	return { x = x, y = y, x0 = x - hw, y0 = y - (hh or hw), x1 = x + hw, y1 = y + (hh or hw), cap = cap or 1,
		entity = entity }
end

test("spec 11.5 coverage: a building whose box touches the circle counts, its centre out; one whose box does not, not", function()
	-- centre 170 m off, its box 10 m each way: nearest point 160 m (touches)
	local touch = boxed(170, 0, 10, 10, 3)
	-- centre 175 m off, box 10 each way: nearest 165 m (not)
	local apart = boxed(175, 0, 10, 10, 5)
	-- a corner: centre (125, 125) (177 m off), box 10: nearest (115, 115), 162.6 m (not)
	local corner = boxed(125, 125, 10, 10, 7)
	-- the same corner with box 15: nearest (110, 110), 155.6 m (touches)
	local corner2 = boxed(125, 125, 15, 15, 11)
	local b = coverage.cleanBuildings({ touch, apart, corner, corner2 })
	eq(coverage.capacityAt(b, 0, 0), 3 + 11)
	truthy(coverage.touches(touch, 0, 0))
	truthy(not coverage.touches(apart, 0, 0))
	truthy(not coverage.touches(corner, 0, 0))
	truthy(coverage.touches(corner2, 0, 0))
	-- the box's edge exactly at the radius counts (as the centre's did)
	truthy(coverage.touches(boxed(170, 0, 10), 0, 0, 160))
	-- a stop inside a box: distance 0
	truthy(coverage.touches(boxed(0, 0, 50), 0, 0, 1))
	-- without a box: by its centre, as before
	eq(coverage.capacityAt(coverage.cleanBuildings({ { x = 170, y = 0, cap = 3 }, { x = 160, y = 0, cap = 4 } }), 0, 0), 4)
end)

test("spec 11.5 coverage: cleanBuildings leaves an odd box off a copy (the centre counts), the read table kept", function()
	local half = { x = 170, y = 0, x0 = 150, cap = 2 }
	local nan = { x = 170, y = 0, x0 = 150, y0 = -10, x1 = 0 / 0, y1 = 10, cap = 2 }
	local flipped = { x = 170, y = 0, x0 = 190, y0 = -10, x1 = 150, y1 = 10, cap = 2 }
	local ud = { x = 170, y = 0, x0 = userdata(), y0 = -10, x1 = 190, y1 = 10, cap = 2 }
	local good = boxed(170, 0, 20, 20, 2)
	local b = coverage.cleanBuildings({ half, nan, flipped, ud, good })
	eq(#b, 5)
	for i = 1, 4 do
		eq(b[i].x0, nil, "box left off " .. i)
		eq(b[i].x, 170)
		eq(b[i].cap, 2)
	end
	eq(b[5], good, "a whole box is the same table")
	eq(half.x0, 150, "the read table is not changed")
	-- only the good one touches from 0, 0 (its nearest point 150 m)
	eq(coverage.capacityAt(b, 0, 0), 2)
end)

test("spec 11.5 coverage: the grid misses no building whose box is large (a centre two radii off)", function()
	-- a long building, 700 m wide, its centre 500 m off, its near end 150 m off
	local long = boxed(500, 0, 350, 5, 9, 1)
	local b = coverage.cleanBuildings({ long, boxed(0, 0, 5, 5, 1, 2) })
	eq(coverage.capacityAt(b, 0, 0), 10)
	-- against walking every building, from many points, with boxes of many sizes
	local list, seed = {}, 7
	local function rnd()
		seed = (seed * 1103515245 + 12345) % 2147483648
		return seed / 2147483648
	end
	for i = 1, 400 do
		local hw = rnd() < 0.1 and 50 + rnd() * 400 or rnd() * 30
		list[i] = boxed(rnd() * 3000, rnd() * 3000, hw, rnd() * 40 + 1, 1, i)
		if rnd() < 0.2 then list[i].x0, list[i].y0, list[i].x1, list[i].y1 = nil, nil, nil, nil end
	end
	list = coverage.cleanBuildings(list)
	for k = 1, 60 do
		local x, y = rnd() * 3000, rnd() * 3000
		local want = {}
		for i, bd in ipairs(list) do if coverage.touches(bd, x, y) then want[#want + 1] = i end end
		local got = coverage.reached(list, x, y)
		table.sort(got)
		eq(table.concat(got, ","), table.concat(want, ","), "at " .. k)
	end
end)

test("spec 11.5 coverage.at: cx, cy when both are numbers, else x, y", function()
	local x, y = coverage.at({ x = 1, y = 2, cx = 7, cy = 8 })
	eq(x, 7)
	eq(y, 8)
	x, y = coverage.at({ x = 1, y = 2 })
	eq(x, 1)
	eq(y, 2)
	x, y = coverage.at({ x = 1, y = 2, cx = 0 / 0, cy = 8 })
	eq(x, 1)
	x, y = coverage.at({ x = 1, y = 2, cx = 5 })
	eq(x, 1)
	x, y = coverage.at({ x = 1, y = 2, cx = userdata(), cy = 3 })
	eq(x, 1)
	eq(coverage.at(nil), nil)
	eq(coverage.at("x"), nil)
end)

test("spec 11.5 coverage: the share and the options count a stop's buildings from cx, cy, keep new stops apart from x, y", function()
	-- a building 150 m east of x, y, 10 m east of the counting point (cx 140)
	local b = { { x = 150, y = 0, cap = 4 }, { x = -150, y = 0, cap = 6 } }
	local stop = { x = 0, y = 0, cx = 140, cy = 0 }
	eq(coverage.capacityOf(b, { stop }), 4, "from cx: the west one is 290 m off")
	near(coverage.share(b, { stop }), 0.5, nil, "1 of 2 buildings (spec 11.16)")
	eq(coverage.capacityOf(b, { { x = 0, y = 0 } }), 10, "from x, y both")
	-- the options: the existing stop's buildings from cx (the east one), so
	-- a new stop is wanted for the west one; a candidate within the spacing
	-- of x, y (but far from cx) is not taken, one past it is
	local spacing = coverage.RADIUS * coverage.MIN_SPACING
	local nearX = { x = -spacing + 1, y = 0, name = "near x" }
	local farX = { x = -spacing - 1, y = 0, name = "past x" }
	local opts = coverage.options(b, { nearX, farX }, { stop })
	eq(opts[1].newCount, 1)
	eq(opts[1].stops[1], farX)
	near(opts[1].share, 1)
	-- before any new stop: 0.5 (from cx: 1 of 2 buildings), not 1 (from x, y)
	local none = coverage.options(b, {}, { stop })
	near(none[1].share, 0.5)
end)

------------------------------------------------------------------------
-- coverstat: the cover share counted several ways (the e2e's coverstat)
------------------------------------------------------------------------
local coverstat = require(P .. "coverstat.lua")

-- a small town round (0, 0): homes at 0, 300 and 1000 m (the last with a
-- box 10 m wide), a shop at 100, a works at 500 up, and a home of no
-- capacity that does not count
local function statTown()
	return {
		{ entity = 1, x = 0, y = 0, cap = 10, use = "R", level = 1 },
		{ entity = 2, x = 100, y = 0, cap = 40, use = "C", level = 2 },
		{ entity = 3, x = 300, y = 0, cap = 2, use = "R", level = 1 },
		{ entity = 4, x = 0, y = 500, cap = 20, use = "I", level = 3 },
		{ entity = 5, x = 1000, y = 0, cap = 1, use = "R", level = 1, x0 = 995, y0 = -5, x1 = 1005, y1 = 5 },
		{ entity = 6, x = 50, y = 0, cap = 0, use = "R", level = 1 },
	}
end
-- a in the game at the middle; b still to place, 164 m above the far
-- home's centre: its box's edge is 159 m off, so b reaches it by the box
local STOP_A = { id = "a", x = 0, y = 0 }
local STOP_B = { id = "b", x = 1000, y = 164 }

test("coverstat: per use, the three rates and the window's share agree (box counts, cap 0 left out)", function()
	local r = coverstat.measure(statTown(), { plan = { STOP_A, STOP_B }, now = { STOP_A } }, {}, { x = 0, y = 0 })
	eq(r.centre.from, "town")
	eq(r.buildings.n, 5, "the home of no capacity is not counted")
	eq(r.buildings.cap, 73)
	eq(r.buildings.noBox, 4)
	local p = r.sets.plan
	eq(p.stops, 2)
	eq(p.byUse.all.n, 5); eq(p.byUse.all.hit, 3); eq(p.byUse.all.cap, 73); eq(p.byUse.all.hitCap, 51)
	eq(p.byUse.R.n, 3); eq(p.byUse.R.hit, 2); eq(p.byUse.R.cap, 13); eq(p.byUse.R.hitCap, 11)
	eq(p.byUse.C.n, 1); eq(p.byUse.C.hit, 1); eq(p.byUse.C.hitCap, 40)
	eq(p.byUse.I.n, 1); eq(p.byUse.I.hit, 0); eq(p.byUse.I.cap, 20)
	near(p.rates.cap, 51 / 73)
	near(p.rates.count, 3 / 5)
	near(p.rates.residential, 11 / 13)
	-- the window's share is the rate by count (spec 11.16), and coverstat says so
	near(p.rates.count, coverage.share(coverage.cleanBuildings(statTown()), { STOP_A, STOP_B }), 1e-12,
		"by count: the window's share")
	eq(r.windowRate, "count")
	eq(r.windowRate, coverage.RATE)
	local n = r.sets.now
	eq(n.stops, 1)
	eq(n.byUse.all.hit, 2)
	near(n.rates.cap, 50 / 73)
	near(n.rates.count, 2 / 5)
	near(n.rates.residential, 10 / 13)
end)

test("coverstat: distance bands of equal building count, per set", function()
	local r = coverstat.measure(statTown(), { plan = { STOP_A, STOP_B }, now = { STOP_A } }, {}, { x = 0, y = 0 })
	eq(r.bands.k, 5)
	eq(#r.bands.edges, 5)
	local want = { 0, 100, 300, 500, 1000 }
	for j, e in ipairs(r.bands.edges) do
		eq(e.n, 1)
		eq(e.from, want[j])
		eq(e.to, want[j])
	end
	local b5 = r.sets.plan.bands[5]
	eq(b5.n, 1); eq(b5.hit, 1); eq(b5.r, 1); eq(b5.rHit, 1); eq(b5.cap, 1); eq(b5.hitCap, 1)
	eq(r.sets.now.bands[5].hit, 0, "only b reaches the far home")
	local b3 = r.sets.plan.bands[3]
	eq(b3.r, 1); eq(b3.rHit, 0); eq(b3.rCap, 2); eq(b3.rHitCap, 0)
	-- two bands: floor((r - 1) * 2 / 5) + 1 puts the 1st to 3rd in band 1
	local two = coverstat.measure(statTown(), { plan = { STOP_A, STOP_B } }, {}, { x = 0, y = 0 }, { bands = 2 })
	eq(two.bands.edges[1].n, 3); eq(two.bands.edges[1].from, 0); eq(two.bands.edges[1].to, 300)
	eq(two.bands.edges[2].n, 2); eq(two.bands.edges[2].from, 500); eq(two.bands.edges[2].to, 1000)
	local b1 = two.sets.plan.bands[1]
	eq(b1.n, 3); eq(b1.hit, 2); eq(b1.r, 2); eq(b1.rHit, 1); eq(b1.cap, 52); eq(b1.hitCap, 50)
	-- more bands than buildings: the rest empty, no error
	local many = coverstat.measure(statTown(), { plan = {} }, {}, { x = 0, y = 0 }, { bands = 10 })
	eq(#many.bands.edges, 10)
	local sum = 0
	for _, e in ipairs(many.bands.edges) do sum = sum + e.n end
	eq(sum, 5)
	-- no town centre: the buildings' mean
	local mean = coverstat.measure(statTown(), {}, {}, nil)
	eq(mean.centre.from, "buildings")
	near(mean.centre.x, (0 + 100 + 300 + 0 + 1000) / 5, 0.05)
	near(mean.centre.y, 100, 0.05)
end)

test("coverstat: each option's stops counted the same three ways", function()
	local opt = { target = 0.6, newCount = 1, share = 52 / 73, stops = { STOP_A, { x = 300, y = 0 } } }
	local r = coverstat.measure(statTown(), { plan = { STOP_A } }, { opt }, { x = 0, y = 0 })
	eq(#r.options, 1)
	local o = r.options[1]
	eq(o.option, 1); eq(o.target, 0.6); eq(o.newCount, 1); eq(o.stops, 2)
	near(o.rates.cap, 52 / 73)
	near(o.rates.cap, o.optionShare)
	near(o.rates.count, 3 / 5)
	near(o.rates.residential, 12 / 13)
end)

test("coverstat: the buildings not reached, listed up to the limit in the order asked, with the nearest stop", function()
	local sets = { plan = { STOP_A, STOP_B }, now = { STOP_A } }
	local r = coverstat.measure(statTown(), sets, {}, { x = 0, y = 0 }, { list = 1 })
	eq(r.missed.of, "plan"); eq(r.missed.n, 2); eq(#r.missed.list, 1); eq(r.missed.sort, "centre")
	local e = r.missed.list[1]
	eq(e.entity, 3); eq(e.x, 300); eq(e.y, 0); eq(e.use, "R"); eq(e.level, 1); eq(e.cap, 2); eq(e.d, 300); eq(e.band, 3)
	eq(e.nearest.stop, "a"); eq(e.nearest.d, 300); eq(e.nearest.gap, 140)
	local far = coverstat.measure(statTown(), sets, {}, { x = 0, y = 0 }, { sort = "far" })
	eq(far.missed.list[1].entity, 4); eq(far.missed.list[2].entity, 3)
	local cap = coverstat.measure(statTown(), sets, {}, { x = 0, y = 0 }, { sort = "cap" })
	eq(cap.missed.list[1].entity, 4)
	local gap = coverstat.measure(statTown(), sets, {}, { x = 0, y = 0 }, { sort = "gap" })
	eq(gap.missed.list[1].entity, 3); eq(gap.missed.list[2].nearest.gap, 340)
	-- the stops in the game now: the far home is missed too
	local now = coverstat.measure(statTown(), sets, {}, { x = 0, y = 0 }, { missedOf = "now", sort = "far", list = 300 })
	eq(now.missed.of, "now"); eq(now.missed.n, 3); eq(now.missed.list[1].entity, 5)
	eq(now.missed.list[1].nearest.stop, "a")
	near(now.missed.list[1].nearest.gap, 995 - 160, 0.05, "to the box's near edge")
	-- the default limit is small; 0 lists none and still counts
	eq(coverstat.LIST, 10)
	local none = coverstat.measure(statTown(), sets, {}, { x = 0, y = 0 }, { list = 0 })
	eq(none.missed.n, 2); eq(#none.missed.list, 0)
end)

test("coverstat edge cases: no buildings, no stops, a box missing, no capacity; nothing divides by zero", function()
	local empty = coverstat.measure({}, { plan = { STOP_A }, now = {} }, {}, { x = 0, y = 0 })
	eq(empty.buildings.n, 0)
	eq(empty.sets.plan.rates.cap, 0); eq(empty.sets.plan.rates.count, 0); eq(empty.sets.plan.rates.residential, 0)
	eq(empty.missed.n, 0)
	for _, e in ipairs(empty.bands.edges) do eq(e.n, 0); eq(e.from, nil) end
	local noCentre = coverstat.measure(nil, nil, nil, nil)
	eq(noCentre.centre.from, "none"); eq(noCentre.buildings.n, 0); eq(noCentre.missed.n, 0)
	-- no stops (or all excluded: the plan's set is empty)
	local nostops = coverstat.measure(statTown(), { plan = {}, now = {} }, {}, { x = 0, y = 0 })
	eq(nostops.sets.plan.stops, 0)
	eq(nostops.sets.plan.rates.cap, 0)
	eq(nostops.missed.n, 5)
	eq(nostops.missed.list[1].nearest, nil, "no stop to be near")
	-- no homes: the homes' rate is 0, the others are not
	local shops = { { entity = 9, x = 0, y = 0, cap = 5, use = "C" } }
	local s = coverstat.measure(shops, { plan = { STOP_A } }, {}, nil)
	eq(s.sets.plan.rates.residential, 0); eq(s.sets.plan.rates.cap, 1)
	-- a box with an odd corner counts by the centre (cleanBuildings)
	local odd = { { entity = 7, x = 0, y = 200, cap = 4, use = "R", x0 = 0 / 0, y0 = 0, x1 = 1, y1 = 1 } }
	local o = coverstat.measure(odd, { plan = { STOP_A } }, {}, nil)
	eq(o.buildings.noBox, 1); eq(o.sets.plan.byUse.all.hit, 0)
	-- a use not R, C or I: in all only
	local other = coverstat.measure({ { x = 0, y = 0, cap = 3, use = "?" } }, { plan = { STOP_A } }, {}, nil)
	eq(other.sets.plan.byUse.all.n, 1); eq(other.sets.plan.byUse.R.n, 0)
	-- a stop with cx, cy but no x, y: coverage.hitSet leaves it out, so
	-- it is not counted, reaches nothing and is no one's nearest
	local half = { id = "h", cx = 0, cy = 0 }
	local h = coverstat.measure(statTown(), { plan = { half } }, {}, { x = 0, y = 0 })
	eq(h.sets.plan.stops, 0); eq(h.sets.plan.byUse.all.hit, 0); eq(h.missed.list[1].nearest, nil)
end)

test("coverage.hitSet: the buildings capacityOf adds up, each once", function()
	local b = { { x = 0, y = 0, cap = 5 }, { x = 100, y = 0, cap = 7 }, { x = 500, y = 0, cap = 1 } }
	local hit = coverage.hitSet(b, { { x = 0, y = 0 }, { x = 100, y = 0 }, { x = 0 / 0, y = 0 } })
	eq(hit[1], true); eq(hit[2], true); eq(hit[3], nil)
	eq(coverage.capacityOf(b, { { x = 0, y = 0 }, { x = 100, y = 0 } }), 12)
	eq(next(coverage.hitSet(b, nil)), nil)
end)

------------------------------------------------------------------------
-- spec 11.5 追記: a stop's catchment areas as the game has them
------------------------------------------------------------------------

test("spec 11.5 追記 coverage.areasOf: the stop's areas as read, else one of 160 m at its counting point; maxRadius", function()
	-- both sides of the street: two areas of 160 about 12 m apart
	local both = { x = 0, y = 0, cx = 6, cy = 0, areas = { { x = 0, y = 0, r = 160 }, { x = 12, y = 0, r = 160 } } }
	local a = coverage.areasOf(both)
	eq(#a, 2)
	eq(a[2].x, 12)
	eq(a[2].r, 160)
	truthy(a[1] ~= both.areas[1], "a copy")
	eq(coverage.maxRadius(both), 160)
	-- one side: one area
	eq(#coverage.areasOf({ x = 3, y = 4, areas = { { x = 3, y = 4, r = 160 } } }), 1)
	-- a bus station: two of 175, 50 m apart (St Mary Cray 77168)
	local term = { x = -3588, y = 2260, terminal = true,
		areas = { { x = -3588, y = 2260, r = 175 }, { x = -3542, y = 2241, r = 175 } } }
	a = coverage.areasOf(term)
	eq(#a, 2)
	eq(a[1].r, 175)
	eq(coverage.maxRadius(term), 175)
	-- areas of different radii: the widest
	eq(coverage.maxRadius({ x = 0, y = 0, areas = { { x = 0, y = 0, r = 50 }, { x = 1, y = 0, r = 150 } } }), 150)
	-- not read (none, empty, all broken): one of 160 at cx, cy, else x, y
	for _, p in ipairs({ { x = 1, y = 2, cx = 7, cy = 8 }, { x = 1, y = 2, cx = 7, cy = 8, areas = {} },
		{ x = 1, y = 2, cx = 7, cy = 8, areas = { { x = 0 / 0, y = 0, r = 160 }, { x = 0, y = 0, r = 0 },
			{ x = 0, y = 0 }, "x", userdata() } }, { x = 1, y = 2, cx = 7, cy = 8, areas = userdata() } }) do
		a = coverage.areasOf(p)
		eq(#a, 1)
		eq(a[1].x, 7)
		eq(a[1].y, 8)
		eq(a[1].r, coverage.RADIUS)
		eq(coverage.hasAreas(p), false)
		eq(coverage.maxRadius(p), 160)
	end
	-- a broken area among whole ones is left out
	a = coverage.areasOf({ x = 0, y = 0, areas = { { x = 0, y = 0, r = 160 }, { x = 0 / 0, y = 0, r = 160 } } })
	eq(#a, 1)
	-- a stop to place: one at x, y; opts' radius
	a = coverage.areasOf({ x = 5, y = 6 })
	eq(a[1].x, 5)
	eq(a[1].r, 160)
	eq(coverage.areasOf({ x = 5, y = 6 }, 100)[1].r, 100)
	eq(coverage.areasOf(nil), nil)
	eq(coverage.areasOf({}), nil)
	eq(coverage.areasOf({ x = 0 / 0, y = 1 }), nil)
	eq(coverage.maxRadius(nil), 160)
	-- a self-referencing areas list is no trouble (no recursion into it)
	local loop = { x = 0, y = 0 }
	loop.areas = { loop }
	eq(coverage.areasOf(loop)[1].r, 160, "the stop is no area (no r)")
end)

test("spec 11.5 追記 coverage: a building touching either circle is counted once; 175 m reaches; a stop to place 160", function()
	-- two areas 50 m apart, radius 175; boxes 1 m wide
	local function bld(x, y, cap) return { x = x, y = y, x0 = x - 1, y0 = y - 1, x1 = x + 1, y1 = y + 1, cap = cap } end
	local term = { x = 0, y = 0, cx = 25, cy = 0, areas = { { x = 0, y = 0, r = 175 }, { x = 50, y = 0, r = 175 } } }
	local b = {
		bld(-175, 0, 1),  -- touches the first only (its box's east edge at -174)
		bld(225, 0, 2),   -- touches the second only (its west edge at 224)
		bld(25, 100, 4),  -- in both: counted once
		bld(0, 170, 8),   -- past 160 but within 175 of the first
		bld(-180, 0, 16), -- past both
	}
	eq(coverage.capacityOfStop(b, term), 1 + 2 + 4 + 8)
	eq(#coverage.reachedBy(b, term), 4, "each building once")
	eq(coverage.capacityOf(b, { term }), 15)
	-- two stops sharing a building: still once
	eq(coverage.capacityOf(b, { term, { x = 25, y = 100, areas = { { x = 25, y = 100, r = 10 } } } }), 15)
	-- the old way (one circle of 160 at the mean) would miss the 175 ones
	eq(coverage.capacityAt(b, 25, 0, 160), 4)
	-- a stop to place: one circle of 160 at x, y
	eq(coverage.capacityOfStop(b, { x = 0, y = 0 }), 4, "the one at 170 m is out")
	eq(coverage.capacityOfStop(b, { x = 0, y = 165 }), 4 + 8, "0, 170 and 25, 100 (100 m off)")
	-- the options count the existing stop through its areas: 4 of the 5
	-- buildings (by count, spec 11.16)
	local none = coverage.options(b, {}, { term })
	near(none[1].share, 4 / 5)
	-- a candidate (no areas) is counted at x, y with 160: from -20 the
	-- box of the one past both (east edge -179) is 159 m off, reached
	local cand = { x = -20, y = 0 }
	-- (95 %: the existing stop's 4 of 5 are past the lower targets)
	local opts = coverage.options(b, { cand }, { term }, { minSpacing = 0, targets = { 0.95 } })
	eq(opts[1].newCount, 1)
	near(opts[1].share, 1)
	-- a building far past a 175 m circle's grid cells (the grid's cell is
	-- 160 + reach): a 400 m area looks at more cells and still finds it
	local wide = { x = 0, y = 0, areas = { { x = 0, y = 0, r = 400 } } }
	eq(coverage.capacityOfStop({ bld(395, 0, 3), bld(0, -398, 5), bld(0, 402, 7) }, wide), 8)
end)

test("spec 11.5 追記 coverage: the options for a town of single 160 m stops are as before the areas", function()
	-- a grid of buildings and candidates; existing stops once with areas
	-- (one of 160 at cx, cy) and once without (cx, cy only): the same run
	local b = {}
	for i = 0, 19 do
		for j = 0, 19 do
			b[#b + 1] = { x = i * 40, y = j * 40, x0 = i * 40 - 4, y0 = j * 40 - 4, x1 = i * 40 + 4, y1 = j * 40 + 4,
				cap = 1 + (i * 7 + j * 3) % 5 }
		end
	end
	local cands = {}
	for i = 0, 15 do
		for j = 0, 15 do cands[#cands + 1] = { x = i * 50 + 3, y = j * 50 + 7, edge = i * 100 + j } end
	end
	local plain = { { x = 100, y = 100, cx = 104, cy = 100 }, { x = 600, y = 650, cx = 600, cy = 644 } }
	local withAreas = {}
	for k, s in ipairs(plain) do
		withAreas[k] = { x = s.x, y = s.y, cx = s.cx, cy = s.cy, areas = { { x = s.cx, y = s.cy, r = 160 } } }
	end
	local a = coverage.options(b, cands, plain)
	local c = coverage.options(b, cands, withAreas)
	-- what the run chose for this town by building count (spec 11.16; by
	-- capacity, b6c5b25 had chosen 510,1203,604 / ...,1207,213,7 /
	-- ...,713,800,1511 at 0.61, 0.8475, 0.959167)
	local before = { { 3, 0.61, "409,1003,1207" }, { 6, 0.8175, "409,1003,1207,613,112,603" },
		{ 9, 0.95, "409,1003,1207,613,112,603,1401,808,6" } }
	for k = 1, 3 do
		local e = {}
		for _, s in ipairs(c[k].stops) do e[#e + 1] = s.edge end
		eq(c[k].newCount, before[k][1])
		near(c[k].share, before[k][2], 1e-6)
		eq(table.concat(e, ","), before[k][3])
	end
	for k = 1, 3 do
		eq(a[k].newCount, c[k].newCount)
		near(a[k].share, c[k].share)
		for j, s in ipairs(a[k].stops) do eq(s, c[k].stops[j]) end
	end
	truthy(a[3].newCount > 3, "a real run: " .. a[3].newCount)
	-- the share the same way
	near(coverage.share(b, plain), coverage.share(b, withAreas))
end)

test("spec 11.5 追記 coverage.discs: same radius within 30 m one disc at the mean; 50 m apart two; radii apart never", function()
	eq(coverage.MERGE_DISTANCE, 30)
	-- both sides of the street: one disc in the middle
	local d = coverage.discs({ x = 0, y = 0, areas = { { x = 0, y = 0, r = 160 }, { x = 12, y = 0, r = 160 } } })
	eq(#d, 1)
	eq(d[1].x, 6)
	eq(d[1].y, 0)
	eq(d[1].r, 160)
	eq(d[1].n, 2)
	eq(d[1].sx, nil, "no working sums left")
	-- radii read a hair apart are one radius
	eq(#coverage.discs({ areas = { { x = 0, y = 0, r = 160 }, { x = 12, y = 0, r = 160.0001 } } }), 1)
	-- exactly 30 m: one
	eq(#coverage.discs({ areas = { { x = 0, y = 0, r = 160 }, { x = 30, y = 0, r = 160 } } }), 1)
	-- the bus station (77168): 50 m apart, two of 175
	d = coverage.discs({ x = 0, y = 0, areas = { { x = -3588, y = 2260, r = 175 }, { x = -3542, y = 2241, r = 175 } } })
	eq(#d, 2)
	eq(d[1].r, 175)
	eq(d[2].x, -3542)
	eq(d[1].n, 1)
	-- radii apart (the train station's 50, 150, 50 in one place): not
	-- merged across radii, the two 50s are
	d = coverage.discs({ areas = { { x = 0, y = 0, r = 50 }, { x = 10, y = 0, r = 150 }, { x = 20, y = 0, r = 50 } } })
	eq(#d, 2)
	eq(d[1].r, 50)
	eq(d[1].n, 2)
	eq(d[1].x, 10)
	eq(d[2].r, 150)
	-- a stop to place / unread: one disc of 160 at the counting point
	d = coverage.discs({ x = 4, y = 5 })
	eq(#d, 1)
	eq(d[1].x, 4)
	eq(d[1].r, 160)
	eq(d[1].n, 1)
	eq(#coverage.discs(nil), 0)
	eq(#coverage.discs({}), 0)
end)

test("coverage: candidates are street midpoints of long enough streets", function()
	local c = coverage.candidatesFromEdges({ { id = 1, x0 = 0, y0 = 0, x1 = 100, y1 = 0 },
		{ id = 2, x0 = 0, y0 = 0, x1 = 10, y1 = 0 }, { id = 3, x0 = 0 / 0, y0 = 0, x1 = 1, y1 = 1 }, userdata() })
	eq(#c, 1)
	eq(c[1].x, 50)
	eq(c[1].edge, 1)
	eq(#coverage.candidatesFromEdges(nil), 0)
end)

------------------------------------------------------------------------
-- plan: groups
------------------------------------------------------------------------

local function sample()
	local placed = { { x = 100, y = 0, name = "A" }, { x = 200, y = 0, name = "B" },
		{ x = 0, y = 100, name = "C" }, { x = 0, y = 200, name = "D" } }
	local existing = { { id = "g900", x = -100, y = 0, name = "Old", entity = 900 } }
	local s = plan.fresh(7, 2, placed, existing, { kind = "cand", id = 55 })
	-- the town's stop in no group, as one placed by hand since (the tests
	-- below are about a stop of no group)
	plan.stop(s, "g900").group = nil
	-- a loop both ways: the tests below are about its two lines too; the
	-- player's kind (spec 11.64: no longer following its stops)
	s.groups[1].kind, s.groups[1].kindAuto = "loop", nil
	return s
end

test("plan: a fresh plan of a town without lines has one group with every stop, new and the town's", function()
	local s = plan.fresh(7, 2, { { x = 100, y = 0, name = "A" }, { x = 200, y = 0, name = "B" } },
		{ { id = "g900", x = -100, y = 0, name = "Old", entity = 900 } }, { kind = "cand", id = 55 })
	eq(#s.groups, 1)
	eq(s.current, 0)
	eq(ids(plan.groupStops(s, 0)), "n1,n2,g900")
	eq(plan.stop(s, "g900").phys, true)
	eq(plan.stop(s, "n1").phys, false)
end)

-- spec 11.64: the first group of a town with no lines is out-and-back while
-- its stops are too few for a loop (one besides the hub; two for a group
-- that does not stop at the hub), else a loop one way (spec 11.61)
test("spec 11.64: a town's first group starts out-and-back when its stops are too few for a loop, a loop one way when they are enough", function()
	local hub = { kind = "cand", id = 55 }
	local function stops(n)
		local out = {}
		for i = 1, n do out[i] = { x = 100 * i, y = 0, name = "S" .. i } end
		return out
	end
	for _, mode in ipairs({ "bus", "tram" }) do
		-- plan.fresh: with the hub 0, 1, 2 stops
		for n, kind in pairs({ [0] = "loop1", [1] = "p2p", [2] = "loop1", [3] = "loop1" }) do
			local s = plan.fresh(7, 2, stops(n), {}, hub, false, mode)
			local g = s.groups[1]
			eq(g.kind, kind, mode .. ", fresh, " .. n .. " stops")
			eq(g.kindAuto, true, mode .. ", fresh, " .. n .. " stops: the mark")
			eq(plan.mode(g) == "tram", mode == "tram")
			if n > 0 then truthy(plan.buildable(s, g), mode .. ", " .. n .. " stops: buildable") end
		end
		-- a group that does not stop at the hub: 0, 1 a loop one way (and
		-- the build's "停留所があと n つ要ります"), 2 out-and-back, 3 a loop
		for n, kind in pairs({ [0] = "loop1", [1] = "loop1", [2] = "p2p", [3] = "loop1" }) do
			local s = plan.fresh(7, 2, stops(n), {}, hub, false, mode)
			local g = s.groups[1]
			g.noHub = true
			plan.tidyOrders(s)
			eq(g.kind, kind, mode .. ", without the hub, " .. n .. " stops")
			if n == 1 then
				local short = plan.shortLoops(s)
				eq(#short, 1, mode .. ": the loop short of stops named")
				eq(short[1].need, 2)
			end
			if n == 2 then truthy(plan.buildable(s, g), mode .. ", without the hub, 2 stops: buildable") end
		end
		-- the #1 plan.pruneEmpty makes: marked only when the window says the
		-- town has no lines (state.firstAuto), as plan.fresh by hasLines
		local s = plan.fresh(7, 2, stops(1), {}, hub, false, mode)
		s.groups = {}
		s.firstAuto = true
		plan.pruneEmpty(s, mode)
		local g = s.groups[1]
		eq(g.kindAuto, true, mode .. ": pruneEmpty's #1 marked")
		eq(g.kind, "loop1", mode .. ": pruneEmpty's #1 with no stop")
		plan.stop(s, "n1").group = g.id
		plan.tidyOrders(s)
		eq(g.kind, "p2p", mode .. ": pruneEmpty's #1 with one stop")
		s.groups, s.firstAuto = {}, nil
		plan.pruneEmpty(s, mode)
		eq(s.groups[1].kindAuto, nil, mode .. ": pruneEmpty's #1 not told the town has no lines")
		plan.stop(s, "n1").group = s.groups[1].id
		plan.tidyOrders(s)
		eq(s.groups[1].kind, "loop1", mode .. ": unmarked, kept")
		-- a town with lines: no mark, a loop one way as before
		local withLines = plan.fresh(7, 2, stops(1), {}, hub, true, mode)
		eq(withLines.groups[1].kindAuto, nil)
		eq(withLines.groups[1].kind, "loop1")
	end
	-- nil and junk
	eq(#plan.autoKind(nil), 0)
	eq(#plan.autoKind({}), 0)
	eq(#plan.autoKind({ groups = { "x" }, stops = {} }), 0)
end)

test("plan: join puts a stop into the current group, also an existing one", function()
	local s = sample()
	plan.newGroupFrom(s, "n1")
	eq(s.current, 1)
	truthy(plan.join(s, "n2"))
	eq(plan.stop(s, "n2").group, 1)
	truthy(plan.join(s, "g900"))
	eq(plan.stop(s, "g900").group, 1)
	eq(plan.canJoin(s, "n2"), false, "already in the group")
	eq(plan.join(s, "n2"), false, "already in the group")
	eq(plan.join(s, "nope"), false)
	eq(plan.join(s, nil), false)
end)

test("spec 11.80 plan: share keeps the stop in its groups and adds the current one", function()
	local s = sample()
	plan.newGroupFrom(s, "n1") -- group 1 = {n1}
	plan.newGroupFrom(s, "n2") -- group 2 = {n2}
	plan.setCurrent(s, 1)
	for _, g in ipairs(s.groups) do g.kindAuto = true end
	-- (each group's kind settled by its stops before the press)
	plan.autoKind(s)
	local home, g1, g2 = plan.group(s, 0), plan.group(s, 1), plan.group(s, 2)
	local stops, sig, kind = ids(plan.groupStops(s, 0)), plan.signature(s, home), home.kind
	local before = plan.clone(s)
	truthy(plan.canShare(s, "n3"))
	truthy(plan.share(s, "n3"))
	local n3 = plan.stop(s, "n3")
	eq(n3.group, 0); eq(n3.alsoIn[1], true)
	eq(ids(plan.groupStops(s, 1)), "n1,n3")
	eq(ids(plan.groupStops(s, 0)), stops); eq(plan.signature(s, home), sig)
	eq(home.kind, kind); eq(home.kindAuto, true, "the group it was in keeps its own kind's mark")
	eq(g1.kindAuto, true, "also added: the mark stays (spec 11.86)"); eq(g1.kind, "loop1"); eq(g2.kindAuto, true)
	eq(plan.share(s, "n3"), false, "in it already")
	-- a third group
	plan.setCurrent(s, 2)
	truthy(plan.share(s, "n3"))
	eq(table.concat(plan.groupsOf(s, n3), ","), "0,1,2")
	eq(ids(plan.groupStops(s, 1)), "n1,n3"); eq(ids(plan.groupStops(s, 0)), stops)
	-- out of both again: as before
	truthy(plan.leave(s, "n3"))
	plan.setCurrent(s, 1)
	truthy(plan.leave(s, "n3"))
	eq(n3.group, 0); eq(n3.alsoIn, nil)
	for i, g in ipairs(before.groups) do
		eq(ids(plan.groupStops(s, g.id)), ids(plan.groupStops(before, g.id)))
		eq(plan.signature(s, s.groups[i]), plan.signature(before, g))
	end
end)

test("spec 11.80 plan: canShare", function()
	local function state()
		local s = sample()
		plan.newGroupFrom(s, "n1")
		return s
	end
	-- no, and share changes nothing
	local function refused(s, id, what)
		local before = plan.clone(s)
		eq(plan.canShare(s, id), false, what)
		eq(plan.share(s, id), false, what)
		eq(plan.stop(s, id) and plan.stop(s, id).group, plan.stop(before, id) and plan.stop(before, id).group, what)
		for i, g in ipairs(before.groups) do
			eq(plan.signature(s, s.groups[i]), plan.signature(before, g), what)
			eq(s.groups[i].kindAuto, g.kindAuto, what)
		end
	end
	local s = state()
	eq(plan.canShare(s, "n2"), true)
	refused(s, "n1", "in the current group")
	refused(s, nil, "nil")
	refused(s, "nope", "no such stop")
	plan.stop(s, "n1").alsoIn = { [0] = true }
	refused(s, "n1", "in the current group and another")
	s = state(); plan.stop(s, "n2").group = nil
	refused(s, "n2", "in no group")
	s = state(); plan.exclude(s, "n2")
	refused(s, "n2", "excluded")
	s = state(); plan.setHub(s, { kind = "stop", id = "n2" })
	refused(s, "n2", "the hub")
	s = state(); plan.group(s, 1).start = { stop = "n2", group = 5 }
	refused(s, "n2", "the current group's lines start there")
	s = state(); plan.group(s, 0).start = { stop = "n2", group = 5 }
	eq(plan.canShare(s, "n2"), true, "another group's start is no bar")
	s = state(); plan.stop(s, "n2").erase = { x = 0, y = 0 }
	refused(s, "n2", "marked to delete")
	s = state(); plan.stop(s, "n2").from = { entity = 1, x = 0, y = 0 }
	refused(s, "n2", "marked to move")
	s = state(); s.current = 99
	refused(s, "n2", "no current group")
	s = state(); plan.stop(s, "n2").tramOnly = true
	eq(plan.canShare(s, "n2"), true, "the entry stays, its press says why")
	eq(plan.share(s, "n2"), false, "a tram-only stop into a bus group")
	-- its first group is gone from the plan: one it is still in is its first
	s = state()
	plan.newGroupFrom(s, "n3")
	local n2 = plan.stop(s, "n2")
	n2.group, n2.alsoIn = 77, { [0] = true, [1] = true }
	truthy(plan.share(s, "n2"))
	eq(n2.group, 0); eq(n2.alsoIn[0], nil); eq(n2.alsoIn[1], true); eq(n2.alsoIn[2], true)
	s = state(); plan.stop(s, "n2").group = 77
	refused(s, "n2", "only in a group that is gone")
end)

-- X alone in a group not built, also added to the current group; out of the
-- plan (out), its first group goes with it; back in (back): the current group
-- alone, not the list's first one as a stop new to a town without lines
do
	local function shared(tail)
		local s = sample()
		plan.newGroupFrom(s, "n1")
		local a = s.current
		plan.newGroupFrom(s, "n2")
		local b = s.current
		truthy(plan.share(s, "n1"))
		if tail then
			plan.newGroupFrom(s, "n3")
			plan.setCurrent(s, s.current)
			truthy(plan.share(s, "n1"))
		end
		return s, plan.stop(s, "n1"), a, b
	end
	local WAYS = {
		["left out and put back"] = { function(s) truthy(plan.exclude(s, "n1")) end, function(s) truthy(plan.restore(s, "n1")) end },
		["to delete, taken back"] = { function(s) truthy(plan.eraseStop(s, "n1")) end, function(s) truthy(plan.unerase(s, "n1")) end },
		["cargo alone, then not"] = { function(s) eq(plan.excludeCargo(s, { [901] = true }, false), 1) end,
			function(s) eq(plan.excludeCargo(s, {}, false), 1) end },
	}
	for name, way in pairs(WAYS) do
		test("spec 11.80 plan: a shared stop " .. name .. " after its first group is gone: in the groups it was added to, no other", function()
			for _, three in ipairs({ false, true }) do
				local s, n1, a, b = shared(three)
				n1.entity, n1.phys = 901, true
				way[1](s)
				eq(plan.group(s, a), nil, "the first group stays")
				way[2](s)
				eq(n1.excluded, false)
				eq(table.concat(plan.groupsOf(s, n1), ","), three and b .. "," .. s.current or tostring(b))
				eq(n1.group, b)
				if three then eq(n1.alsoIn[s.current], true) else eq(n1.alsoIn, nil) end
				-- in no group that is left: as before, the first one
				plan.stop(s, "n1").group, plan.stop(s, "n1").alsoIn = 77, nil
				way[1](s); way[2](s)
				eq(n1.group, s.groups[1].id)
			end
		end)
	end
end

test("spec 11.80 plan: the place of a shared stop", function()
	local function state()
		local s = sample()
		plan.newGroupFrom(s, "n1")
		truthy(plan.join(s, "n2"))
		-- both groups built, their orders the game's
		for _, g in ipairs(s.groups) do
			plan.takeLineOrder(g, plan.groupStops(s, g.id))
			g.built = plan.signature(s, g)
		end
		-- (only stops that stand are asked about)
		for _, x in ipairs(s.stops) do x.phys = true end
		s.placeOf = function(g, others) return g.id == 1 and #others or nil end
		return s
	end
	local joined, shared = state(), state()
	local home = table.concat(plan.group(shared, 0).order, ",")
	truthy(plan.join(joined, "n3")); truthy(plan.share(shared, "n3"))
	eq(table.concat(plan.group(joined, 1).order, ","), "n1,n3,n2")
	eq(table.concat(plan.group(shared, 1).order, ","), "n1,n3,n2")
	eq(table.concat(plan.group(shared, 0).order, ","), home)
	eq(plan.status(shared, plan.group(shared, 0)), "built")
	eq(plan.status(shared, plan.group(shared, 1)), "changed")
end)

test("plan: double click makes a new group with the stop and makes it current", function()
	local s = sample()
	truthy(plan.newGroupFrom(s, "n3"))
	eq(#s.groups, 2)
	local g = plan.group(s, s.current)
	eq(plan.stop(s, "n3").group, g.id)
	eq(g.kind, "p2p")
	truthy(g.color >= 1 and g.color <= plan.COLORS)
	-- a second new group gets another colour
	plan.newGroupFrom(s, "n4")
	truthy(plan.group(s, s.current).color ~= g.color)
end)

test("plan: exclude and restore", function()
	local s = sample()
	truthy(plan.exclude(s, "n1"))
	eq(plan.stop(s, "n1").excluded, true)
	eq(#plan.groupStops(s, 0), 3)
	eq(plan.exclude(s, "n1"), false)
	plan.newGroupFrom(s, "n2")
	truthy(plan.restore(s, "n1"))
	eq(plan.stop(s, "n1").group, 0, "back into its group, not the current one")
	eq(plan.stop(s, "n1").excluded, false)
	eq(plan.restore(s, "n1"), false)
	-- join also brings an excluded stop back
	plan.exclude(s, "n3")
	truthy(plan.join(s, "n3"))
	eq(plan.stop(s, "n3").excluded, false)
end)

test("plan: an empty group goes away unless it is current or built", function()
	local s = sample()
	plan.newGroupFrom(s, "n1") -- group 1 = {n1}
	plan.setCurrent(s, 0)
	plan.join(s, "n1") -- group 1 empty, not current
	eq(plan.group(s, 1), nil)
	-- built groups stay even when empty
	plan.newGroupFrom(s, "n2")
	local gid = s.current
	plan.group(s, gid).built = "p2p:n2"
	plan.setCurrent(s, 0)
	plan.join(s, "n2")
	truthy(plan.group(s, gid))
	eq(plan.status(s, plan.group(s, gid)), "changed")
	eq(plan.buildable(s, plan.group(s, gid)), false)
end)

test("plan: excluding every stop leaves one fresh group", function()
	local s = plan.fresh(1, 1, { { x = 0, y = 0 } }, {}, nil)
	plan.newGroupFrom(s, "n1")
	plan.exclude(s, "n1")
	truthy(#s.groups >= 1)
	truthy(plan.group(s, s.current))
	s.groups = {}
	plan.pruneEmpty(s)
	eq(#s.groups, 1)
	eq(s.current, s.groups[1].id)
end)

test("plan: the hub can be a stop; it leaves its group's lines and cannot join a group", function()
	local s = sample()
	truthy(plan.setHub(s, { kind = "stop", id = "n1" }))
	eq(#plan.groupStops(s, 0), 3)
	eq(plan.canJoin(s, "n1"), false)
	eq(plan.join(s, "n1"), false)
	eq(plan.exclude(s, "n1"), false)
	eq(plan.newGroupFrom(s, "n1"), false)
	eq(plan.setHub(s, { kind = "stop", id = "n1" }), false, "same hub")
	eq(plan.setHub(s, { kind = "stop", id = "zzz" }), false)
	eq(plan.setHub(s, { kind = "bad" }), false)
	eq(plan.setHub(s, nil), false)
	truthy(plan.setHub(s, { kind = "cand", id = 56 }))
	eq(#plan.groupStops(s, 0), 4, "back in its group's lines")
end)

test("plan: kind and vehicles", function()
	local s = sample()
	truthy(plan.setKind(s, 0, "p2p"))
	eq(plan.setKind(s, 0, "p2p"), false)
	eq(plan.setKind(s, 0, "tram"), false)
	eq(plan.setKind(s, 99, "loop"), false)
	truthy(plan.setVehicles(s, 0, 5))
	eq(plan.group(s, 0).veh, 5)
	truthy(plan.setVehicles(s, 0, -3))
	eq(plan.group(s, 0).veh, 0, "never below 0")
	eq(plan.setVehicles(s, 0, "x"), false)
	eq(plan.setVehicles(s, 0, 1, 2) and plan.group(s, 0).veh, 2, "minimum")
end)

test("plan: status, signature and the build counts", function()
	local s = sample()
	local g = plan.group(s, 0)
	eq(plan.status(s, g), "new")
	eq(plan.buildCounts(s), 1)
	plan.markBuilt(s, { [0] = { lines = { 11, 12 } } })
	eq(plan.status(s, g), "built")
	eq(g.lines[2], 12)
	local n, m = plan.buildCounts(s)
	eq(n, 0)
	eq(m, 0)
	plan.exclude(s, "n4")
	eq(plan.status(s, g), "changed")
	n, m = plan.buildCounts(s)
	eq(n, 0)
	eq(m, 1)
	plan.join(s, "n4")
	eq(plan.status(s, g), "built", "back to what was built")
	plan.setKind(s, 0, "p2p")
	eq(plan.status(s, g), "changed", "kind is part of the signature")
	plan.newGroupFrom(s, "n1")
	n, m = plan.buildCounts(s)
	eq(n, 1)
	eq(m, 1)
end)

test("spec 11.8: signatureParts takes a signature apart; builtDiff names what differs from the built lines", function()
	-- every form plan.signature makes comes back as it went in
	local p = plan.signatureParts("tram:loop:cand200:hand:n2,g300,n1")
	eq(p.mode, "tram")
	eq(p.kind, "loop")
	eq(p.hub, "cand200")
	eq(p.hand, true)
	eq(table.concat(p.ids, ","), "n2,g300,n1")
	p = plan.signatureParts("p2p:nohub:")
	eq(p.mode, "bus")
	eq(p.hub, "nohub")
	eq(p.hand, false)
	eq(#p.ids, 0, "no stops")
	eq(plan.signatureParts(nil), nil)
	eq(plan.signatureParts("x"), nil, "no signature")
	eq(plan.signatureParts({}), nil)
	-- a group with no lines: nothing to compare with
	local s = sample()
	local g = plan.group(s, 0)
	eq(plan.builtDiff(s, g), nil, "new")
	eq(plan.builtDiff(s, nil), nil)
	plan.markBuilt(s, { [0] = { lines = { 11 } } })
	eq(#plan.builtDiff(s, g), 0, "as built")
	-- another set of stops
	plan.exclude(s, "n4")
	eq(table.concat(plan.builtDiff(s, g), ","), "stops")
	plan.join(s, "n4")
	eq(#plan.builtDiff(s, g), 0, "back")
	-- the order alone is no part of it (the route's: the status)
	g.order = { "n4", "n3", "n2", "n1" }
	plan.tidyOrders(s)
	eq(plan.status(s, g), "changed")
	eq(#plan.builtDiff(s, g), 0, "the order only")
	g.order = nil
	-- kind, mode, the toggle, together in the list's order
	plan.setKind(s, 0, g.kind == "loop" and "p2p" or "loop")
	plan.setMode(s, 0, "tram")
	plan.setNoHub(s, 0, true)
	eq(table.concat(plan.builtDiff(s, g), ","), "mode,kind,noHub")
	-- the hub's place: no part either
	plan.setNoHub(s, 0, false)
	plan.setMode(s, 0, "bus")
	plan.setKind(s, 0, plan.signatureParts(g.built).kind)
	eq(#plan.builtDiff(s, g), 0)
	s.hub = { kind = "cand", id = 999 }
	eq(plan.status(s, g), "changed", "the hub moved")
	eq(#plan.builtDiff(s, g), 0)
	-- an odd built value is no error
	g.built = "odd"
	eq(#plan.builtDiff(s, g), 0)
end)

test("plan: a loop with one stop is not built, an out-and-back is", function()
	local s = plan.fresh(1, 1, { { x = 0, y = 0 } }, {}, nil)
	-- (one stop: the first group starts out-and-back, spec 11.64)
	plan.setKind(s, 0, "loop1")
	eq(plan.buildable(s, s.groups[1]), false)
	plan.setKind(s, 0, "p2p")
	eq(plan.buildable(s, s.groups[1]), true)
end)

test("plan: changing the option replaces the new stops, keeps a station hub", function()
	local s = sample()
	plan.newGroupFrom(s, "n1")
	truthy(plan.changeOption(s, 3, { { x = 1, y = 1 } }, {}))
	eq(s.option, 3)
	-- the current group (left empty) stays; the new stop is in group 1
	eq(#s.groups, 2)
	eq(ids(s.stops), "n1,g900", "the option's stop and the town's stop")
	eq(plan.stop(s, "n1").x, 1, "a new stop, not the old n1")
	eq(plan.stop(s, "n1").group, s.groups[1].id, "a new stop of a town without lines joins group 1")
	eq(s.hub.id, 55)
	eq(plan.changeOption(s, 3, { { x = 1, y = 1 } }, {}), false, "same option, same stops")
	-- a stop hub that goes away with its stop is dropped
	plan.setHub(s, { kind = "stop", id = "n1" })
	plan.changeOption(s, 1, { { x = 2, y = 2 } }, {})
	eq(s.hub, nil)
	-- lines in the game do not stop a change of option:
	-- the stops in the game stay, the new ones join no group
	s.groups[1].built = "loop:"
	truthy(plan.changeOption(s, 2, { { x = 3, y = 3 } }, {}))
	eq(plan.stop(s, "n1").group, nil, "a new stop of a town with lines joins no group")
	eq(plan.stop(s, "g900").existing, true, "the town's stop stays")
end)

test("plan: clone copies deeply, keeps cycles and userdata", function()
	local u = userdata()
	local t = { a = { b = 1 }, u = u }
	t.self = t
	local c = plan.clone(t)
	truthy(c ~= t)
	truthy(c.a ~= t.a)
	eq(c.a.b, 1)
	eq(c.self, c, "the cycle points at the copy")
	eq(c.u, u)
	eq(plan.clone(nil), nil)
	eq(plan.clone(5), 5)
end)

------------------------------------------------------------------------
-- plan: Undo / Redo
------------------------------------------------------------------------

test("undo/redo: a change is undone and redone", function()
	local s, h = sample(), plan.history()
	truthy(plan.commit(h, s, "exclude n1", function(st) return plan.exclude(st, "n1") end))
	eq(plan.stop(s, "n1").excluded, true)
	eq(plan.undo(h, s), "exclude n1")
	eq(plan.stop(s, "n1").excluded, false)
	eq(plan.redo(h, s), "exclude n1")
	eq(plan.stop(s, "n1").excluded, true)
	eq(plan.redo(h, s), nil)
end)

test("undo/redo: a change that changes nothing makes no step", function()
	local s, h = sample(), plan.history()
	eq(plan.commit(h, s, "noop", function(st) return plan.join(st, "n1") end), false)
	eq(plan.canUndo(h), false)
end)

test("undo/redo: a join and a new group right after are two steps (no merge since spec 11.9)", function()
	local s, h = sample(), plan.history()
	plan.newGroupFrom(s, "n4")
	plan.commit(h, s, "a", function(st) return plan.join(st, "n1") end)
	plan.commit(h, s, "b", function(st) return plan.newGroupFrom(st, "n1") end)
	eq(#h.undo, 2)
	eq(plan.undoLabel(h), "b")
	plan.undo(h, s)
	eq(plan.stop(s, "n1").group, 1, "back in the group it joined")
	plan.undo(h, s)
	eq(plan.stop(s, "n1").group, 0)
end)

test("undo/redo: a new change clears redo; clearHistory forgets everything", function()
	local s, h = sample(), plan.history()
	plan.commit(h, s, "a", function(st) return plan.exclude(st, "n1") end)
	plan.undo(h, s)
	truthy(plan.canRedo(h))
	plan.commit(h, s, "b", function(st) return plan.exclude(st, "n2") end)
	eq(plan.canRedo(h), false)
	plan.clearHistory(h)
	eq(plan.canUndo(h), false)
	eq(plan.undo(h, s), nil)
end)

test("undo/redo: hub, kind, vehicles and option are undoable", function()
	local s, h = sample(), plan.history()
	plan.commit(h, s, "hub", function(st) return plan.setHub(st, { kind = "stop", id = "n2" }) end)
	plan.commit(h, s, "kind", function(st) return plan.setKind(st, 0, "p2p") end)
	plan.commit(h, s, "veh", function(st) return plan.setVehicles(st, 0, 7) end)
	plan.commit(h, s, "opt", function(st) return plan.changeOption(st, 1, { { x = 9, y = 9 } }, {}) end)
	eq(#s.stops, 2, "the option's stop and the town's")
	plan.undo(h, s)
	eq(#s.stops, 5)
	eq(plan.group(s, 0).veh, 7)
	plan.undo(h, s)
	plan.undo(h, s)
	eq(plan.group(s, 0).kind, "loop")
	plan.undo(h, s)
	eq(s.hub.id, 55)
end)

test("undo/redo: the state table stays the same object", function()
	local s, h = sample(), plan.history()
	local ref = s
	plan.commit(h, s, "a", function(st) return plan.exclude(st, "n1") end)
	plan.undo(h, s)
	eq(s, ref)
	eq(ref.stops[1].excluded, false)
end)

test("undo/redo: the history keeps at most MAX_UNDO steps", function()
	local s, h = sample(), plan.history()
	for i = 1, plan.MAX_UNDO + 5 do
		plan.commit(h, s, "v" .. i, function(st) return plan.setVehicles(st, 0, i + 10) end)
	end
	eq(#h.undo, plan.MAX_UNDO)
end)

------------------------------------------------------------------------
-- the option change keeps the groups and the excluded marks; excluded
-- places are avoided
------------------------------------------------------------------------

test("coverage: a candidate near an avoided place is not used; a street nearby takes its place", function()
	local b = grid(10, 100, 10)
	local cands = grid(10, 100, 0)
	local plain = coverage.options(b, cands, {})
	local first = plain[3].stops[1]
	local avoided = coverage.options(b, cands, {}, { avoid = { { x = first.x, y = first.y } } })
	local spacing = coverage.RADIUS * coverage.MIN_SPACING
	for i, o in ipairs(avoided) do
		for _, st in ipairs(o.stops) do
			truthy((st.x - first.x) ^ 2 + (st.y - first.y) ^ 2 >= spacing ^ 2, "option " .. i .. " uses the avoided place")
		end
	end
	truthy(#avoided[3].stops > 0, "nothing placed")
	-- the numbers are the avoided run's: its share is what its stops reach
	near(avoided[3].share, coverage.share(b, avoided[3].stops), 1e-9)
	eq(avoided[3].count, avoided[3].newCount)
	-- junk in avoid is ignored, an empty list is no avoid
	local same = coverage.options(b, cands, {}, { avoid = { userdata(), { x = 0 / 0, y = 1 }, "x" } })
	eq(same[3].newCount, plain[3].newCount)
	eq(coverage.options(b, cands, {}, { avoid = {} })[2].newCount, plain[2].newCount)
end)

local function optionSample()
	-- four new stops (A..D), two of the town's (g900 sorted into a group of
	-- its own, g901 excluded), one new stop excluded
	local placed = { { x = 100, y = 0, name = "A" }, { x = 200, y = 0, name = "B" },
		{ x = 0, y = 100, name = "C" }, { x = 0, y = 200, name = "D" } }
	local existing = { { id = "g900", x = -100, y = 0, name = "Old", entity = 900 },
		{ id = "g901", x = -200, y = 0, name = "Older", entity = 901 } }
	local s = plan.fresh(7, 2, placed, existing, { kind = "cand", id = 55 })
	plan.newGroupFrom(s, "g900")
	plan.setCurrent(s, 0)
	plan.exclude(s, "g901")
	plan.exclude(s, "n3")
	return s, placed, existing
end

test("plan: changing the option keeps the town's stops' groups and excluded marks", function()
	local s, placed, existing = optionSample()
	local g900 = plan.stop(s, "g900").group
	local bigger = { placed[1], placed[2], placed[4], { x = 300, y = 0, name = "E" }, { x = 0, y = 300, name = "F" } }
	truthy(plan.changeOption(s, 3, bigger, existing, function(k) return "Stop " .. k end))
	eq(s.option, 3)
	eq(plan.stop(s, "g900").group, g900, "the town's stop left its group")
	truthy(plan.group(s, g900), "the group of the town's stop went")
	eq(plan.stop(s, "g901").excluded, true, "the town's excluded stop came back")
	-- the option's stops at the plan's places are the plan's stops
	eq(plan.stop(s, "n1").name, "A")
	eq(plan.stop(s, "n2").name, "B")
	eq(plan.stop(s, "n4").name, "D")
	eq(plan.stop(s, "n1").group, 0)
	-- the new ones join the current group, with free ids and their names
	eq(plan.stop(s, "n5").name, "Stop 5")
	eq(plan.stop(s, "n5").group, s.current)
	eq(plan.stop(s, "n6").x, 0)
	eq(plan.stop(s, "n6").y, 300)
	-- the excluded new stop stays excluded, at its place
	eq(plan.stop(s, "n3").excluded, true)
	eq(plan.stop(s, "n3").y, 100)
	eq(#s.stops, 8, "5 of the option, the excluded n3, the town's 2")
end)

test("plan: going to a smaller option drops its other new stops, not the excluded ones", function()
	local s, placed, existing = optionSample()
	plan.moveStop(s, 0, { "n1", "n2", "n4" }, "n4", -1)
	eq(table.concat(s.groups[1].order, ","), "n1,n4,n2")
	truthy(plan.changeOption(s, 1, { placed[1] }, existing))
	eq(plan.stop(s, "n2"), nil)
	eq(plan.stop(s, "n4"), nil)
	eq(plan.stop(s, "n3").excluded, true)
	eq(plan.stop(s, "g900").group ~= nil, true)
	eq(table.concat(plan.group(s, 0).order or {}, ","), "n1", "the hand order keeps the stops that stayed")
	-- and back up: the dropped ids are free again, the hand order does not
	-- take the new stops in
	truthy(plan.changeOption(s, 2, { placed[1], placed[2], placed[4] }, existing))
	eq(plan.stop(s, "n2").name, "B")
	eq(table.concat(plan.group(s, 0).order or {}, ","), "n1,n2,n4", "new stops at the end of the hand order")
end)

test("plan: the excluded new stops are the avoided places; restoring one takes it off", function()
	local s = optionSample()
	local av = plan.avoidPlaces(s)
	eq(#av, 1, "only the new stop, not the town's")
	eq(av[1].x, 0)
	eq(av[1].y, 100)
	plan.restore(s, "n3")
	eq(#plan.avoidPlaces(s), 0)
	plan.exclude(s, "n3")
	plan.join(s, "n3")
	eq(#plan.avoidPlaces(s), 0, "a click puts it back too")
	eq(#plan.avoidPlaces({}), 0)
end)

test("plan BHP-56: the excluded stops in the game are excluded places; not one out for its cargo; back, off; nil and empty", function()
	local s = optionSample()
	-- g901 (the town's) excluded by hand; n3 excluded before it was placed
	local ex = plan.excludedPlaces(s)
	eq(#ex, 1, "the town's excluded stop only, the new one is avoidPlaces'")
	eq(ex[1].x, -200)
	eq(ex[1].y, 0)
	-- a placed stop excluded counts too
	local n1 = plan.stop(s, "n1")
	n1.phys, n1.entity = true, 77
	truthy(plan.exclude(s, "n1"))
	eq(#plan.excludedPlaces(s), 2)
	-- out for its cargo: no place the options keep away from
	plan.stop(s, "g901").cargoOut = true
	eq(#plan.excludedPlaces(s), 1)
	truthy(plan.restore(s, "n1"))
	eq(#plan.excludedPlaces(s), 0)
	eq(#plan.excludedPlaces({}), 0)
	eq(#plan.excludedPlaces({ stops = { { excluded = true, phys = true } } }), 0, "a stop without a place")
	eq(#plan.excludedPlaces({ stops = { { excluded = true, phys = true, x = userdata(), y = 1 } } }), 0)
end)

test("plan: the same option again places it when its stops changed, else nothing", function()
	local s, placed, existing = optionSample()
	eq(plan.changeOption(s, 2, { placed[1], placed[2], placed[4] }, existing), false, "nothing to change")
	-- the option without n3's place has another stop instead
	truthy(plan.changeOption(s, 2, { placed[1], placed[2], placed[4], { x = 50, y = 150 } }, existing))
	eq(plan.stop(s, "n5").x, 50)
	eq(plan.stop(s, "n3").excluded, true)
	-- a town stop the plan did not have joins group 1 (no lines), or no
	-- group (lines)
	local more = { existing[1], existing[2], { id = "g902", x = 9, y = 9, entity = 902 } }
	local s2 = plan.clone(s)
	truthy(plan.changeOption(s, 2, { placed[1], placed[2], placed[4], { x = 50, y = 150 } }, more))
	eq(plan.stop(s, "g902").group, s.groups[1].id)
	eq(plan.stop(s, "g902").existing, true)
	truthy(plan.changeOption(s2, 2, { placed[1], placed[2], placed[4], { x = 50, y = 150 } }, more, nil, true))
	eq(plan.stop(s2, "g902").group, nil)
end)

test("plan: an option stop at a kept stop's place is not added twice; nil and empty inputs", function()
	local s, placed, existing = optionSample()
	truthy(plan.changeOption(s, 3, { placed[1], placed[3], { x = -100, y = 0 } }, existing))
	local at = 0
	for _, st in ipairs(s.stops) do if st.x == 0 and st.y == 100 then at = at + 1 end end
	eq(at, 1, "the excluded place got a second stop")
	eq(plan.stop(s, "n3").excluded, true)
	local s2 = optionSample()
	truthy(plan.changeOption(s2, 1, nil, nil))
	eq(#plan.groupStops(s2, 0), 0)
	truthy(#s2.groups >= 1)
	eq(plan.stop(s2, "g900") ~= nil, true)
end)

test("undo/redo: an option change is undone with its groups and marks", function()
	local s, placed, existing = optionSample()
	local h = plan.history()
	local before = codec.planToText(s)
	truthy(plan.commit(h, s, "opt", function(st) return plan.changeOption(st, 1, { { x = 5, y = 5 } }, existing) end))
	plan.undo(h, s)
	eq(codec.planToText(s), before, "Undo gives the plan before the change")
	plan.redo(h, s)
	eq(s.option, 1)
	eq(plan.stop(s, "n3").excluded, true)
end)

-- the window's form of the plan (the e2e's): with the groups, which the
-- savegame form leaves out
local W = { window = true }

test("codec: the excluded places survive the save and are avoided after loading", function()
	local s = optionSample()
	local back = assert(codec.planFromText(assert(codec.planToText(s))))
	local a, b = plan.avoidPlaces(s), plan.avoidPlaces(back)
	eq(#b, #a)
	eq(b[1].x, a[1].x)
	eq(b[1].y, a[1].y)
	eq(plan.stop(back, "g901").excluded, true)
	eq(plan.stop(back, "g900").group, nil, "the groups are not saved")
	back = assert(codec.planFromText(assert(codec.planToText(s, W))))
	eq(plan.stop(back, "g900").group, plan.stop(s, "g900").group, "the window's form keeps them")
end)

test("wpdelete now: codec: no wpDrop is written; an old save's wpDrop is read and dropped (spec 11.48)", function()
	local s = optionSample()
	local g = s.groups[1]
	truthy(g, "a group in the sample")
	g.wpDrop = { ["311"] = true, [plan.waypointKey(311, 20407, 2, 0.5)] = true }
	local t = codec.toSaved(s, W)
	eq(t.groups[1].wpDrop, nil, "not written")
	-- a text of the version before: its keys read and left out
	t.groups[1].wpDrop = { "311", plan.waypointKey(311, 20407, 2, 0.5), 5, "x" }
	local back = assert(codec.planFromText(assert(codec.encode(t))))
	eq(back.groups[1].wpDrop, nil, "an old save's: dropped")
	g.wpDrop = nil
	back = assert(codec.planFromText(assert(codec.planToText(s, W))))
	eq(back.groups[1].wpDrop, nil)
	eq(plan.hasWaypointDrops, nil)
end)

------------------------------------------------------------------------
-- route
------------------------------------------------------------------------

local hub = { x = 0, y = 0, id = "H" }

test("spec 11.26 11b route.turnedTo: the same ring from first; first already first; a stop twice, first missing, nil, empty, userdata refused", function()
	local t, changed = route.turnedTo({ 312, 313, 310, 311 }, 310)
	eq(table.concat(t, ","), "310,311,312,313")
	eq(changed, true)
	t, changed = route.turnedTo({ 310, 311 }, 310)
	eq(table.concat(t, ","), "310,311")
	eq(changed, false)
	t, changed = route.turnedTo({ 311, 310 }, 310)
	eq(table.concat(t, ","), "310,311")
	local list = { 1, 2, 3 }
	route.turnedTo(list, 2)
	eq(table.concat(list, ","), "1,2,3", "the list given is not changed")
	local a, why = route.turnedTo({ 312, 310, 312 }, 310)
	eq(a, nil)
	eq(why, "twice")
	a, why = route.turnedTo({ 312, 313 }, 310)
	eq(a, nil)
	eq(why, "nofirst")
	for _, bad in ipairs({ {}, false }) do
		a, why = route.turnedTo(bad or nil, 310)
		eq(a, nil)
		eq(why, "empty")
	end
	a, why = route.turnedTo(newproxy and newproxy(true) or {}, 310)
	eq(a, nil)
	eq(why, "empty")
end)

test("route: out-and-back goes from the hub outwards and back", function()
	local stops = { { id = "c", x = 300, y = 0 }, { id = "a", x = 100, y = 0 }, { id = "b", x = 200, y = 0 } }
	local o = route.orders("p2p", hub, stops)
	eq(#o, 1)
	eq(ids(o[1]), "a,b,c")
	eq(ids(route.lineStops("p2p", hub, o[1])), "H,a,b,c,b,a")
	near(route.length("p2p", hub, o[1]), 600 * route.DETOUR, 1e-6)
end)

test("route: a one-stop out-and-back is hub and the stop", function()
	local o = route.orders("p2p", hub, { { id = "a", x = 5, y = 5 } })
	eq(ids(route.lineStops("p2p", hub, o[1])), "H,a")
end)

test("BHP-135: the way round of a loop as its stops are ordered: clockwise, the other way, or not told", function()
	local hub = { x = 0, y = 0 }
	local a, b, c = { id = "a", x = 0, y = 100 }, { id = "b", x = 100, y = 100 }, { id = "c", x = 100, y = 0 }
	eq(route.turn(hub, { a, b, c }), "cw")
	eq(route.turn(hub, { c, b, a }), "ccw")
	-- without the hub: round the stops alone
	eq(route.turn(hub, { a, b, c }, true), "cw")
	eq(route.turn({ x = 1e6, y = -1e6 }, { c, b, a }, true), "ccw", "the hub does not count")
	eq(route.turn(nil, { c, b, a }, true), "ccw")
	-- no round to tell it by
	eq(route.turn(hub, { a }), nil, "one stop")
	eq(route.turn(hub, { a, b }, true), nil, "two stops without the hub")
	eq(route.turn(hub, { a, { x = 0, y = 200 }, { x = 0, y = 300 } }), nil, "one line")
	eq(route.turn(hub, { { x = 0, y = 500 }, { x = 5, y = 1000 } }), nil, "nearly one line")
	eq(route.turn(hub, { hub, hub }), nil, "no length")
	eq(route.turn(hub, {}), nil); eq(route.turn(hub, {}, true), nil)
	eq(route.turn(hub, nil), nil); eq(route.turn(nil, { a, b, c }), nil)
	eq(route.turn(hub, { a, {}, c }), nil, "a stop with no place")
end)

test("route: loop goes round by angle, the first line clockwise, the second the other way", function()
	local stops = { { id = "n", x = 0, y = 100 }, { id = "e", x = 100, y = 0 },
		{ id = "s", x = 0, y = -100 }, { id = "w", x = -100, y = 0 } }
	local o = route.orders("loop", hub, stops)
	eq(#o, 2)
	-- y grows to the north: west, north, east, south is clockwise (the
	-- line the window names clockwise; the angle order alone ran the
	-- other way)
	eq(ids(o[1]), "w,n,e,s")
	eq(ids(o[2]), "s,e,n,w")
	truthy(route.signedArea(hub, o[1]) < 0)
	eq(ids(route.lineStops("loop", hub, o[1])), "H,w,n,e,s")
end)

test("route: a loop one way is the clockwise line alone; any start order gives it", function()
	local stops = { { id = "n", x = 0, y = 100 }, { id = "e", x = 100, y = 0 },
		{ id = "s", x = 0, y = -100 }, { id = "w", x = -100, y = 0 } }
	local o = route.orders("loop1", hub, stops)
	eq(#o, 1)
	eq(ids(o[1]), "w,n,e,s")
	eq(ids(route.lineStops("loop1", hub, o[1])), "H,w,n,e,s", "round, not out and back")
	local back = { stops[4], stops[3], stops[2], stops[1] }
	eq(ids(route.orders("loop1", hub, back)[1]), "w,n,e,s")
	-- a triangle off the hub, given anticlockwise: turned round
	local tri = { { id = "a", x = 100, y = 0 }, { id = "b", x = 100, y = 100 } }
	eq(ids(route.orders("loop1", hub, tri)[1]), "b,a")
	-- on one line (no area): kept as it is
	local flat = { { id = "a", x = 100, y = 0 }, { id = "b", x = 200, y = 0 } }
	eq(#route.orders("loop1", hub, flat)[1], 2)
	eq(route.roundLength("loop1", hub, o[1]), route.roundLength("loop", hub, o[1]))
	eq(#route.orders("loop1", hub, {}), 0)
end)

test("route: 2-opt never makes the loop longer than the angle order", function()
	local stops = {}
	local seed = 7
	local function rnd()
		seed = (seed * 16807) % 2147483647
		return seed / 2147483647
	end
	for i = 1, 9 do stops[i] = { id = "s" .. i, x = rnd() * 1000 - 500, y = rnd() * 1000 - 500 } end
	local atan2 = math.atan2 or math.atan
	local byAngle = {}
	for i, s in ipairs(stops) do byAngle[i] = s end
	table.sort(byAngle, function(a, b) return atan2(a.y, a.x) < atan2(b.y, b.x) end)
	local d = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end
	local opt = route.loop(hub, stops)
	eq(#opt, 9)
	truthy(route._tourLength(hub, opt, d) <= route._tourLength(hub, byAngle, d) + 1e-9)
end)

test("route: a custom distance function is used", function()
	local calls = 0
	local d = function(a, b)
		calls = calls + 1
		return math.abs(a.x - b.x) + math.abs(a.y - b.y)
	end
	route.orders("loop", hub, { { id = 1, x = 1, y = 0 }, { id = 2, x = 0, y = 1 }, { id = 3, x = -1, y = 0 },
		{ id = 4, x = 0, y = -1 }, { id = 5, x = 2, y = 2 } }, d)
	truthy(calls > 0)
end)

test("route: no stops, nil stops, nil hub give no lines", function()
	eq(#route.orders("loop", hub, {}), 0)
	eq(#route.orders("p2p", hub, nil), 0)
	eq(#route.orders("p2p", nil, { { x = 1, y = 1 } }), 0)
	eq(route.length("loop", hub, {}), 0)
end)

-- BHP-112: a loop's order by counting every order (3 to
-- route.ALL_MAX stops), the record of how it was chosen
do
	local function euclidD(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end
	-- the round hub -> order -> hub under dist
	local function round(h, order, dist)
		local L, p = 0, h
		for _, s in ipairs(order) do L = L + dist(p, s); p = s end
		return L + dist(p, h)
	end
	-- the cheapest round over every order, worked out here on its own
	local function bruteMin(h, stops, dist)
		local best = math.huge
		local n = #stops
		local used, cur = {}, {}
		local function go(k)
			if k > n then
				local L = round(h, cur, dist)
				if L < best then best = L end
				return
			end
			for i = 1, n do
				if not used[i] then
					used[i] = true; cur[k] = stops[i]
					go(k + 1)
					used[i] = false; cur[k] = nil
				end
			end
		end
		go(1)
		return best
	end
	-- the code before BHP-112 (angle, 2-opt from 4 stops, clockwise): what
	-- 1, 2 and 8 or more stops still get
	local atan2 = math.atan2 or math.atan
	local function oldLoop(h, stops, dist)
		dist = dist or euclidD
		local list = {}
		for _, s in ipairs(stops) do list[#list + 1] = s end
		local function ang(s) return atan2(s.y - h.y, s.x - h.x) end
		table.sort(list, function(a, b)
			local aa, ab = ang(a), ang(b)
			if aa ~= ab then return aa < ab end
			return tostring(a.id) < tostring(b.id)
		end)
		local n = #list
		if n >= 4 then
			local function at(i) if i == 0 or i == n + 1 then return h end return list[i] end
			local improved, rounds = true, 0
			while improved and rounds < 50 do
				improved, rounds = false, rounds + 1
				for i = 1, n - 1 do
					for k = i + 1, n do
						local a, b, c, d = at(i - 1), at(i), at(k), at(k + 1)
						if dist(a, c) + dist(b, d) - dist(a, b) - dist(c, d) < -1e-6 then
							local lo, hi = i, k
							while lo < hi do list[lo], list[hi] = list[hi], list[lo]; lo, hi = lo + 1, hi - 1 end
							improved = true
						end
					end
				end
			end
		end
		return route.clockwise(h, list)
	end
	-- Whittlesey group 4 (a played game: town Whittlesey, a
	-- tram loop one way, read with paths): the hub (the station's place)
	-- and stops n12, n5, n6, nearly on one line out from the hub
	local wHub = { x = -728.4, y = 5068.4 }
	local function wStops()
		return { { id = "n12", x = -131.198, y = 4725.798 }, { id = "n5", x = -305.859, y = 4803.746 },
			{ id = "n6", x = -603.307, y = 4993.683 } }
	end
	-- BHP's costs as read (paths' legs' cost.total, seconds) for the four
	-- legs the game's round ran; the two pairs not read (hub-n6, n12-n5)
	-- are as the window guesses a pair its table lacks: the straight line
	-- x DETOUR at 13.89 m/s (model's both), said guessed
	local function wTable()
		local read = { ["hub|n12"] = 97, ["n12|n6"] = 124.4, ["n6|n5"] = 54.5, ["n5|hub"] = 114.7 }
		return function(a, b)
			local ka, kb = a == wHub and "hub" or a.id, b == wHub and "hub" or b.id
			local v = read[ka .. "|" .. kb] or read[kb .. "|" .. ka]
			if v then return v end
			return euclidD(a, b) * route.DETOUR / 13.89, true
		end
	end
	local function middle(order) return order[2].id end
	-- the way a loop's order runs (BHP-112): nearly
	-- on one line from the stop nearer the hub, else clockwise
	-- (and only when one end, the first or the last stop, is clearly
	-- nearer the hub: route.NEAR_GAP)
	local function runsRight(h, order, what)
		local n = #order
		if n >= 2 and route.flatness(h, order) < route.FLAT then
			local a, b = euclidD(h, order[1]), euclidD(h, order[n])
			if math.abs(a - b) > route.NEAR_GAP * math.max(a, b) then
				truthy(a < b, what .. ": nearly on one line, not from the nearer stop")
				return "nearFirst"
			end
		end
		truthy(route.signedArea(h, order) <= 0, what .. ": clockwise")
		return "cw"
	end

	test("regression BHP-112 Whittlesey group 4: a tram loop of 3 stops is the shortest round, hub, n6, n5, n12 (straight line)", function()
		local stops = wStops()
		local o, ev = route.orders("loop1", wHub, stops)
		local best = bruteMin(wHub, stops, euclidD)
		-- the round the game ran was hub, n12, n6, n5 (2083 m straight)
		truthy(ids(o[1]) ~= "n12,n6,n5", "the order the game ran")
		truthy(middle(o[1]) ~= "n12", "n12 in the middle: " .. ids(o[1]))
		near(round(wHub, o[1], euclidD), best, best * route.TIE, "not the shortest round")
		-- n6, n5, n12 and n6, n12, n5 are 0.02 m apart: as long (route.TIE);
		-- run from its nearer end the first takes n5 (nearer the hub)
		-- before n12. Nearly on one line (flatness 0.003): from the stop
		-- nearer the hub, n6 (hub → 6 → 5 → 12 → hub), not
		-- clockwise (that started at n12)
		eq(ids(o[1]), "n6,n5,n12")
		truthy(route.flatness(wHub, o[1]) < route.FLAT, "nearly on one line")
		truthy(route.signedArea(wHub, o[1]) > 0, "not clockwise: the way the area's sign gives is not taken")
		eq(ev.method, "all"); eq(ev.n, 3); eq(ev.count, 3)
		eq(table.concat(ev.order, ","), "n6,n5,n12")
		eq(ev.dir, "nearFirst")
		-- both ways: the second the first turned round
		local both = route.orders("loop", wHub, wStops())
		eq(ids(both[1]), "n6,n5,n12"); eq(ids(both[2]), "n12,n5,n6")
	end)

	test("regression BHP-112 Whittlesey group 4: with BHP's costs as read (two pairs guessed) the cheapest round, hub, n6, n5, n12", function()
		local stops = wStops()
		local d = wTable()
		local o, ev = route.orders("loop1", wHub, stops, d)
		local best = bruteMin(wHub, stops, d)
		truthy(ids(o[1]) ~= "n12,n6,n5", "the order the game ran: 390.6 s")
		truthy(middle(o[1]) ~= "n12", "n12 in the middle: " .. ids(o[1]))
		near(round(wHub, o[1], d), best, 1e-9, "not the cheapest round")
		truthy(best < 390.6 / 2, "the round the game ran was more than twice the cheapest")
		eq(ids(o[1]), "n6,n5,n12")
		eq(ev.method, "all"); eq(ev.dir, "nearFirst")
		-- the record: every pair (hub and 3 stops: 6), the 2 guessed marked
		eq(#ev.pairs, 6); eq(ev.est, 2)
		local guessed = {}
		for _, pr in ipairs(ev.pairs) do
			if pr.est then
				local a, b = pr.from, pr.to
				if b < a then a, b = b, a end
				guessed[#guessed + 1] = a .. "-" .. b
			end
		end
		table.sort(guessed)
		eq(table.concat(guessed, " "), "hub-n6 n12-n5")
		-- the candidates best first, the first the one chosen
		truthy(#ev.top >= 2 and #ev.top <= route.TOP)
		eq(table.concat(ev.top[1].order, ","), table.concat(ev.order, ","))
		near(ev.top[1].cost, best, 1e-9)
		for k = 2, #ev.top do truthy(ev.top[k].cost >= ev.top[k - 1].cost - 1e-9, "top in order") end
		-- the order given does not matter
		local s = wStops()
		eq(ids(route.orders("loop1", wHub, { s[3], s[1], s[2] }, d)[1]), ids(o[1]))
		eq(ids(route.orders("loop1", wHub, { s[2], s[3], s[1] })[1]), "n6,n5,n12")
	end)

	-- BHP-115 (a new stop on a line was put where
	-- it made a long detour): a stop joined to a line that keeps its order
	local function byIds(list)
		local of, out = {}, {}
		for _, s in ipairs(wStops()) do of[s.id] = s end
		for i, id in ipairs(list) do out[i] = of[id] end
		return out
	end
	test("regression BHP-115 Whittlesey group 4: n12 joined to n6, n5 goes last, n5 joined to n6, n12 between them, by the straight line and by the costs as read", function()
		for _, kind in ipairs({ "loop1", "loop", "p2p" }) do
			for k, d in ipairs({ euclidD, wTable() }) do
				local what = kind .. " " .. k
				local at, ev = route.insertEval(kind, wHub, byIds({ "n6", "n5" }), byIds({ "n12" })[1], d)
				eq(at, 3, what); eq(ev.after, "n5", what); eq(ev.before, kind ~= "p2p" and "hub" or nil, what)
				at, ev = route.insertEval(kind, wHub, byIds({ "n6", "n12" }), byIds({ "n5" })[1], d)
				eq(at, 2, what); eq(ev.after, "n6", what); eq(ev.before, "n12", what)
				at = route.insertEval(kind, wHub, byIds({ "n5", "n12" }), byIds({ "n6" })[1], d)
				eq(at, 1, what)
			end
		end
		-- the record: every place, the guessed pairs
		local _, ev = route.insertEval("loop1", wHub, byIds({ "n6", "n12" }), byIds({ "n5" })[1], wTable())
		local r = route.insertRecord(ev)
		eq(r.at, 2); eq(r.n, 2); eq(#r.cands, 3); eq(r.add, -52); eq(r.cands[3].add, 35.6); eq(r.cands[3].before, "hub")
		eq(r.est, 2); eq(r.estPairs, "hub-n6 n5-n12")
		eq(r.cands[1].est, true)
		eq(route.insertRecord(nil), nil)
	end)

	test("BHP-115: the place chosen adds the least of all, the order kept, at random: every kind, with and without the hub, costs as the crow flies and with no shape; a place as cheap: the later, or the shorter way out", function()
		math.randomseed(115)
		for run = 1, 1500 do
			local kind = ({ "loop1", "loop", "p2p" })[run % 3 + 1]
			local noHub = run % 2 == 0
			local h = { x = math.random(-500, 500), y = math.random(-500, 500) }
			local order = {}
			for i = 1, math.random(0, 9) do order[i] = { id = "s" .. i, x = math.random(-900, 900), y = math.random(-900, 900) } end
			local s = { id = "new", x = math.random(-900, 900), y = math.random(-900, 900) }
			local d = euclidD
			if run % 5 < 2 then
				local cost = {}
				d = function(a, b)
					local ka, kb = a.id or "hub", b.id or "hub"
					if kb < ka then ka, kb = kb, ka end
					cost[ka .. kb] = cost[ka .. kb] or math.random(1, 1000)
					return cost[ka .. kb], run % 5 == 1
				end
			end
			-- the line as the game runs it, leg by leg
			local function cost(list)
				local seq, L = route.lineStops(kind, h, list, noHub), 0
				if #seq < 2 then return 0 end
				for i = 1, #seq do L = L + d(seq[i], seq[i % #seq + 1]) end
				return kind == "p2p" and L / 2 or L
			end
			local at, ev = route.insertEval(kind, h, order, s, d, noHub)
			local best, mine = math.huge, nil
			for i = 1, #order + 1 do
				local list = {}
				for k, x in ipairs(order) do list[k] = x end
				table.insert(list, i, s)
				local c = cost(list)
				best = math.min(best, c)
				if i == at then mine = c end
			end
			truthy(mine, "a place of the list: " .. tostring(at))
			near(mine, best, math.abs(best) * route.TIE + 1e-6, "run " .. run .. " " .. kind)
			if noHub and kind ~= "p2p" and #order > 0 then truthy(at > 1, "the line starts at its first stop") end
			near(ev.add, mine - cost(order), 1e-6, "what it adds")
		end
		-- on one line: called at on the way out
		local h = { x = 0, y = 0 }
		local a, b, c = { id = "a", x = 100, y = 0 }, { id = "b", x = 200, y = 0 }, { id = "c", x = 300, y = 0 }
		eq((route.insertEval("loop1", h, { a, c }, b)), 2)
		eq((route.insertEval("loop1", h, { a, b }, c)), 3)
		eq((route.insertEval("loop1", h, { b, c }, a)), 1)
		-- the same place as a stop: after it
		eq((route.insertEval("loop1", h, { a, b }, { id = "a2", x = 100, y = 0 })), 2)
		-- no stop, one stop
		eq((route.insertEval("loop1", h, {}, a)), 1); eq((route.insertEval("p2p", h, {}, a, nil, true)), 1)
		eq((route.insertEval("loop1", h, {}, a, nil, true)), 1)
		eq((route.insertEval("p2p", h, { b }, a)), 1); eq((route.insertEval("p2p", h, { a }, b)), 2)
		eq((route.insertEval("loop1", h, { a }, b, nil, true)), 2)
	end)

	test("BHP-112: stops on one line out from the hub, rounds as long both ways: the nearer stop first", function()
		-- ids against the distance: the angle's order (by id) would be c, b, a
		local h = { x = 0, y = 0 }
		local stops = { { id = "a", x = 300, y = 0 }, { id = "b", x = 200, y = 0 }, { id = "c", x = 100, y = 0 } }
		local o = route.orders("loop1", h, stops)
		eq(ids(o[1]), "c,b,a", "out stopping at each, straight back")
		-- the same with every id turned round
		local s2 = { { id = "c", x = 300, y = 0 }, { id = "b", x = 200, y = 0 }, { id = "a", x = 100, y = 0 } }
		eq(ids(route.orders("loop1", h, s2)[1]), "a,b,c")
		-- both ways of a loop: the second the reverse
		local both = route.orders("loop", h, s2)
		eq(ids(both[2]), "c,b,a")
	end)

	test("BHP-112 property: 3 to 7 stops (one line, packed, a circle, the hub at one end, random) give the cheapest round, clockwise or (nearly on one line) from the nearer stop, whatever the order given", function()
		local seed = 11
		local function rnd()
			seed = (seed * 16807) % 2147483647
			return seed / 2147483647
		end
		local function shuffled(list)
			local out = {}
			for i, s in ipairs(list) do out[i] = s end
			for i = #out, 2, -1 do
				local j = math.floor(rnd() * i) + 1
				out[i], out[j] = out[j], out[i]
			end
			return out
		end
		local manhattan = function(a, b) return math.abs(a.x - b.x) + math.abs(a.y - b.y) end
		local cases = {}
		for n = 3, 7 do
			local line, packed, circle, atEnd = {}, {}, {}, {}
			for i = 1, n do
				line[i] = { id = "l" .. i, x = 120 * i, y = 40 * i }
				packed[i] = { id = "p" .. i, x = 500 + rnd() * 30, y = 500 + rnd() * 30 }
				local a = 2 * math.pi * i / n
				circle[i] = { id = "c" .. i, x = 300 + 200 * math.cos(a), y = 200 * math.sin(a) }
				atEnd[i] = { id = "e" .. i, x = 100 + rnd() * 600, y = -300 + rnd() * 600 }
			end
			cases[#cases + 1] = { "line " .. n, line }
			cases[#cases + 1] = { "packed " .. n, packed }
			cases[#cases + 1] = { "circle " .. n, circle }
			cases[#cases + 1] = { "hub at the end " .. n, atEnd }
			for r = 1, 40 do
				local st = {}
				for i = 1, n do st[i] = { id = "r" .. i, x = rnd() * 1000 - 500, y = rnd() * 1000 - 500 } end
				cases[#cases + 1] = { "random " .. n .. "/" .. r, st }
			end
		end
		local h = { x = 0, y = 0 }
		local worseOld = 0
		for _, c in ipairs(cases) do
			for _, d in ipairs({ euclidD, manhattan }) do
				local o, ev = route.orders("loop1", h, c[2], d)
				local best = bruteMin(h, c[2], d)
				near(round(h, o[1], d), best, best * route.TIE + 1e-9, c[1] .. ": not the cheapest round")
				eq(runsRight(h, o[1], c[1]), ev.dir, c[1] .. ": the record's way")
				eq(ev.method, "all", c[1])
				eq(#o[1], #c[2], c[1])
				eq(ids(route.orders("loop1", h, shuffled(c[2]), d)[1]), ids(o[1]), c[1] .. ": the order given")
				if round(h, oldLoop(h, c[2], d), d) > best * (1 + route.TIE) then worseOld = worseOld + 1 end
			end
		end
		-- the cases are such that the code before missed the cheapest round
		-- with 4 stops and more too (not only 3)
		truthy(worseOld > 0, "no case the 2-opt got wrong")
	end)

	test("BHP-112: 1 and 2 stops, and 8 or more, are ordered as before (angle; angle and 2-opt)", function()
		local h = { x = 0, y = 0 }
		local seed = 5
		local function rnd()
			seed = (seed * 16807) % 2147483647
			return seed / 2147483647
		end
		for _, n in ipairs({ 1, 2, 8, 9, 12 }) do
			for r = 1, 10 do
				local st = {}
				for i = 1, n do st[i] = { id = "s" .. i, x = rnd() * 1000 - 500, y = rnd() * 1000 - 500 } end
				local o, ev = route.orders("loop1", h, st)
				-- the same round as before; its way by the rule (clockwise
				-- as before unless nearly on one line)
				local old = oldLoop(h, st)
				local back = {}
				for i = #old, 1, -1 do back[#back + 1] = old[i] end
				truthy(ids(o[1]) == ids(old) or ids(o[1]) == ids(back), n .. " stops: " .. ids(o[1]) .. " / " .. ids(old))
				eq(runsRight(h, o[1], n .. " stops"), ev.dir)
				if ev.dir == "cw" then eq(ids(o[1]), ids(old), n .. " stops") end
				eq(ev.method, n <= 2 and "angle" or "twoOpt", n .. " stops")
				eq(table.concat(ev.order, ","), ids(o[1]))
				-- the round's legs as the pairs
				eq(#ev.pairs, n + 1)
			end
		end
		-- an out-and-back has no record
		local o, ev = route.orders("p2p", h, { { id = "a", x = 1, y = 0 }, { id = "b", x = 2, y = 0 }, { id = "c", x = 3, y = 1 } })
		eq(#o, 1); eq(ev, nil)
	end)

	test("BHP-112: a round round the hub runs clockwise as before; nearly on one line from the nearer stop, either side of route.FLAT", function()
		local h = { x = 0, y = 0 }
		-- round the hub: clockwise, the far stop may come first
		local sq = { { id = "n", x = 0, y = 100 }, { id = "e", x = 100, y = 0 },
			{ id = "s", x = 0, y = -100 }, { id = "w", x = -100, y = 0 } }
		local o, ev = route.orders("loop1", h, sq)
		eq(ids(o[1]), "w,n,e,s"); eq(ev.dir, "cw")
		-- near (300, 0), mid (600, 0), far (900, y): the far stop off the
		-- line by y. Run near first it is anticlockwise for y > 0, so
		-- clockwise starts at the far stop
		local function tri(y)
			return { { id = "near", x = 300, y = 0 }, { id = "mid", x = 600, y = 0 }, { id = "far", x = 900, y = y } }
		end
		local function flatOf(y) return route.flatness(h, route.orders("loop1", h, tri(y))[1]) end
		-- the y where the round's flatness is route.FLAT (it grows with y)
		local lo, hi = 0, 2000
		for _ = 1, 60 do
			local mid = (lo + hi) / 2
			if flatOf(mid) < route.FLAT then lo = mid else hi = mid end
		end
		local yb = (lo + hi) / 2
		truthy(yb > 50 and yb < 400, "the border at y " .. yb)
		local below, evB = route.orders("loop1", h, tri(yb * 0.9))
		eq(ids(below[1]), "near,mid,far", "under route.FLAT: from the nearer stop")
		eq(evB.dir, "nearFirst")
		local above, evA = route.orders("loop1", h, tri(yb * 1.1))
		eq(evA.dir, "cw")
		truthy(route.signedArea(h, above[1]) <= 0, "over route.FLAT: clockwise")
		eq(above[1][1].id, "far", "clockwise starts at the far stop here")
		-- a stop moved a little does not turn Whittlesey group 4 (0.003)
		truthy(route.flatness(wHub, route.orders("loop1", wHub, wStops())[1]) < route.FLAT / 3)
		-- exactly on one line, given far first: near first
		local line = { { id = "c", x = 300, y = 0 }, { id = "a", x = 100, y = 0 }, { id = "b", x = 200, y = 0 } }
		eq(ids(route.orders("loop1", h, line)[1]), "a,b,c")
		-- flatness: 0 on a line and with no length, 1/(4 pi) at most
		eq(route.flatness(h, line), 0)
		eq(route.flatness(h, {}), 0)
		eq(route.flatness(h, { { x = 0, y = 0 } }), 0)
		truthy(route.flatness(h, sq) > route.FLAT)
		-- orient: a round given far first, nearly on one line, turned round
		local t, dir, turned = route.orient(h, { tri(10)[3], tri(10)[2], tri(10)[1] })
		eq(ids(t), "near,mid,far"); eq(dir, "nearFirst"); eq(turned, true)
		t, dir, turned = route.orient(h, sq)
		eq(dir, "cw")
	end)

	test("BHP-112: a thin long round with both ends about as near the hub stays clockwise, either side of route.NEAR_GAP; Whittlesey group 4 still from n6", function()
		-- out along y = 0 and back along y = 43 (1 km x 43 m), the hub by
		-- the start: the ends (a1, b1) both by the hub
		local h = { x = 0, y = 20 }
		local function rect(yEnd)
			return { { id = "a1", x = 100, y = 0 }, { id = "a2", x = 500, y = 0 }, { id = "a3", x = 1000, y = 0 },
				{ id = "b3", x = 1000, y = 43 }, { id = "b2", x = 500, y = 43 }, { id = "b1", x = 100, y = yEnd } }
		end
		local o, ev = route.orders("loop1", h, rect(43))
		truthy(route.flatness(h, o[1]) < route.FLAT, "thin")
		eq(ev.dir, "cw"); eq(ev.dirWhy, "even")
		truthy(route.signedArea(h, o[1]) <= 0, "clockwise")
		-- ends 0.1 % apart: the same (it ran anticlockwise before)
		local r2 = rect(43)
		r2[1].x = 100.1
		local o2, ev2 = route.orders("loop1", h, r2)
		eq(ev2.dir, "cw"); eq(ids(o2[1]), ids(o[1]))
		-- route.orient on its own, either side of the gap: ends 100 and
		-- 100 / (1 - gap) x (1 +- 5 %) from the hub at (0, 0)
		local h0 = { x = 0, y = 0 }
		local function line(far)
			return { { id = "p", x = 100, y = 0 }, { id = "q", x = 1000, y = 2 }, { id = "r", x = far, y = 1 } }
		end
		local edge = 100 / (1 - route.NEAR_GAP)
		local t, dir, _, why = route.orient(h0, line(edge * 1.05))
		eq(dir, "nearFirst"); eq(why, "near"); eq(t[1].id, "p")
		t, dir, _, why = route.orient(h0, line(edge * 0.95))
		eq(dir, "cw"); eq(why, "even")
		truthy(route.signedArea(h0, t) <= 0)
		-- round the hub: why round
		local _, d3, _, w3 = route.orient(h0, { { x = 0, y = 100 }, { x = 100, y = 0 }, { x = 0, y = -100 } })
		eq(d3, "cw"); eq(w3, "round")
		-- Whittlesey group 4: n6 at 146 m, n12 at 689 m: from n6 still
		local ow, evw = route.orders("loop1", wHub, wStops())
		eq(ids(ow[1]), "n6,n5,n12"); eq(evw.dir, "nearFirst"); eq(evw.dirWhy, "near")
		-- linegroups by the same rule: a built pair of such a thin round
		-- takes the clockwise one as line 1
		local linegroups = require(P .. "linegroups.lua")
		local pos = { [1] = h, [71] = { x = 100, y = 0 }, [72] = { x = 1000, y = 0 }, [73] = { x = 1000, y = 43 },
			[74] = { x = 100, y = 43 } }
		local function input(lines)
			return { lines = lines, town = { [1] = true, [71] = true, [72] = true, [73] = true, [74] = true }, hub = 1,
				stopId = function(sg) return (sg >= 71 and sg <= 74 or sg == 1) and ("g" .. sg) or nil end,
				canStart = function(sg) return pos[sg] ~= nil end, pos = function(sg) return pos[sg] end }
		end
		local B2 = { bus = 2, tram = 0, other = 0 }
		local r = linegroups.read(input({
			[760] = { groups = { 1, 71, 72, 73, 74 }, veh = B2 },
			[761] = { groups = { 1, 74, 73, 72, 71 }, veh = B2 },
		}))
		eq(#r.groups, 1)
		local pts = {}
		for _, sg in ipairs({ 71, 72, 73, 74 }) do pts[#pts + 1] = pos[sg] end
		local cwLine = route.signedArea(h, pts) <= 0 and 760 or 761
		eq(r.groups[1].lines[1], cwLine, "the clockwise line")
	end)

	test("spec 11.90 turn: way ccw gives a loop1's order the other way round, 1 to 9 stops; from the nearer end on one line either way; a loop both ways and no way given as before", function()
		local h = { x = 0, y = 0 }
		local function rev(l) local out = {} for i = #l, 1, -1 do out[#out + 1] = l[i] end return out end
		for n = 1, 9 do
			local stops = {}
			for i = 1, n do
				local a = 2.1 * i + 0.3
				stops[i] = { id = "s" .. i, x = math.cos(a) * (300 + 37 * i), y = math.sin(a) * (300 + 37 * i) }
			end
			local cw, e1 = route.orders("loop1", h, stops)
			local ccw, e2 = route.orders("loop1", h, stops, nil, "ccw")
			eq(ids(ccw[1]), ids(rev(cw[1])), n .. " stops"); eq(e2.dir, "ccw"); eq(e1.dir, "cw")
			eq(e2.method, e1.method); eq(e2.count, e1.count); near(e2.cost, e1.cost, 1e-6); eq(e2.dirWhy, e1.dirWhy)
			eq(ids(e2.order and ccw[1]), table.concat(e2.order, ","))
			if n > 1 then truthy(route.signedArea(h, ccw[1]) > 0) end
			eq(ids(route.orders("loop1", h, stops, nil, "cw")[1]), ids(cw[1]))
			local both, e3 = route.orders("loop", h, stops, nil, "ccw")
			eq(ids(both[1]), ids(cw[1])); eq(e3.dir, "cw")
		end
		-- nearly on one line: one end clearly nearer, then ends as near
		for _, n in ipairs({ 3, 9 }) do
			local near1, even = {}, {}
			for i = 1, n do
				near1[i] = { id = "s" .. i, x = 100 * i, y = (i % 2) * 3 }
				-- out on y = 0, back on y = 4
				even[i] = { id = "s" .. i, x = i * 100, y = 0 }
			end
			even[n] = { id = "s" .. n, x = 100, y = 4 }
			local a, ea = route.orders("loop1", h, near1)
			local b, eb = route.orders("loop1", h, near1, nil, "ccw")
			eq(ea.dir, "nearFirst"); eq(eb.dir, "nearFirst"); eq(ids(b[1]), ids(a[1])); eq(b[1][1].id, "s1")
			a, ea = route.orders("loop1", h, even)
			b, eb = route.orders("loop1", h, even, nil, "ccw")
			eq(ea.dirWhy, "even"); eq(ea.dir, "cw"); eq(eb.dirWhy, "even"); eq(eb.dir, "ccw")
			eq(ids(b[1]), ids(rev(a[1])))
		end
		-- exactly on one line through the hub, the ends as far
		local line = { { id = "w", x = -500, y = 0 }, { id = "e", x = 500, y = 0 } }
		local a, b = route.orders("loop1", h, line)[1], route.orders("loop1", h, line, nil, "ccw")[1]
		eq(ids(b), ids(rev(a)), "no area"); eq(#a, 2)
		-- a cost that differs by the way: the cheapest of the rounds run
		-- anticlockwise, as it runs
		local sq = { { id = "a", x = -300, y = 100 }, { id = "b", x = -100, y = 400 }, { id = "c", x = 200, y = 350 }, { id = "d", x = 320, y = 60 } }
		local d = function(p, q)
			local v = euclidD(p, q)
			if p.id == "d" and q.id == "c" then v = v + 900 end
			return v
		end
		local o, ev = route.orders("loop1", h, sq, d, "ccw")
		near(ev.cost, round(h, o[1], d), 1e-9); eq(ev.dir, "ccw")
		local best, cur, used = math.huge, {}, {}
		local function go(k)
			if k > #sq then
				local _, _, turned = route.orient(h, cur, "ccw")
				if not turned then best = math.min(best, round(h, cur, d)) end
				return
			end
			for i = 1, #sq do if not used[i] then used[i] = true; cur[k] = sq[i]; go(k + 1); used[i] = false end end
		end
		go(1)
		near(ev.cost, best, 1e-9)
		-- a stop alone, none, junk
		eq(#route.orders("loop1", h, {}, nil, "ccw"), 0); eq(#route.orders("loop1", nil, sq, nil, "ccw"), 0)
		eq(select(2, route.orient(h, nil, "ccw")), "ccw"); eq(select(2, route.orient(h, sq, "sideways")), "cw")
	end)

	test("spec 11.94 way: the other way round only when it costs less by more than 5 %; turned, the order and its record run the other way, the costs the order was chosen by stay", function()
		eq(route.WAY_GAP, 0.05)
		for _, c in ipairs({ { 1000, 949.9, true }, { 1000, 950, false }, { 1000, 951, false }, { 1000, 1000, false }, { 1000, 1200, false },
			{ 0, 0, false }, { 100, 0, true }, { nil, 1, false }, { 1, nil, false } }) do
			eq(route.shorterBack(c[1], c[2]), c[3], tostring(c[1]) .. " " .. tostring(c[2]))
		end
		-- (exactly 5 % in sums that do not come out even)
		for n = 3, 9 do
			local x, y = 0, 0
			for _ = 1, n do x, y = x + 1000 / n, y + 950 / n end
			eq(route.shorterBack(x, y), false, n .. " legs")
		end
		local h = { x = 0, y = 0 }
		local ring = { { id = "a", x = -300, y = 100 }, { id = "b", x = 0, y = 400 }, { id = "c", x = 300, y = 100 } }
		local flat = { { id = "a", x = 100, y = 0 }, { id = "b", x = 200, y = 3 }, { id = "c", x = 300, y = 0 } }
		for _, c in ipairs({ { ring, "cw", "cw", "ccw" }, { ring, "ccw", "ccw", "cw" }, { flat, "cw", "nearFirst", "farFirst" } }) do
			local o, ev = route.orders("loop1", h, c[1], nil, c[2])
			eq(ev.dir, c[3])
			local was, cost, topCost = ids(o[1]), ev.cost, ev.top[1].cost
			local back, e2 = route.turnBack(o[1], ev)
			eq(ids(back), was:reverse()); eq(table.concat(e2.order, ","), ids(back)); eq(table.concat(e2.top[1].order, ","), ids(back))
			eq(e2.dir, c[4]); eq(e2.dirWhy, "cost"); eq(e2.cost, cost); eq(e2.top[1].cost, topCost)
			eq(ids(o[1]), was, "the order given stays")
			e2.ways = { asked = 100.04, back = 80.26, unit = "s" }
			local r = route.evalRecord(e2)
			eq(r.dir, c[4]); eq(r.ways.asked, 100); eq(r.ways.back, 80.3); eq(r.ways.unit, "s"); eq(r.ways.why, nil)
			e2.ways = { why = "none" }
			eq(route.evalRecord(e2).ways.why, "none"); eq(route.evalRecord(e2).ways.asked, nil)
		end
	end)

	test("BHP-112: a cost that differs by the way: a round nearly on one line is weighed the way it runs", function()
		local h = { x = 0, y = 0 }
		local stops = { { id = "a", x = 300, y = 0 }, { id = "b", x = 600, y = -20 }, { id = "c", x = 900, y = 0 } }
		-- a -> b dear one way only
		local d = function(p, q)
			local v = euclidD(p, q)
			if p.id == "a" and q.id == "b" then v = v + 800 end
			return v
		end
		local o, ev = route.orders("loop1", h, stops, d)
		eq(ev.dir, "nearFirst")
		-- the record's cost is the round as it runs
		near(ev.cost, round(h, o[1], d), 1e-9, "the record's cost")
		-- the cheapest of the orders that run as they would (route.orient
		-- keeps them): every order counted here
		local best = math.huge
		local n = #stops
		local used, cur = {}, {}
		local function go(k)
			if k > n then
				local list = {}
				for i = 1, n do list[i] = cur[i] end
				local _, _, turned = route.orient(h, list)
				if not turned then best = math.min(best, round(h, list, d)) end
				return
			end
			for i = 1, n do
				if not used[i] then used[i] = true; cur[k] = stops[i]; go(k + 1); used[i] = false end
			end
		end
		go(1)
		near(round(h, o[1], d), best, 1e-9, "not the cheapest as it runs: " .. ids(o[1]))
		eq(ids(o[1]), "a,c,b")
		-- 8 stops and more (2-opt): the record's legs are the way it runs
		local line = {}
		for i = 1, 9 do line[i] = { id = "s" .. i, x = 100 * i, y = (i % 2) * 3 } end
		local o9, ev9 = route.orders("loop1", h, line)
		eq(ev9.method, "twoOpt"); eq(ev9.dir, "nearFirst")
		eq(o9[1][1].id, "s1")
		eq(ev9.pairs[1].from, "hub"); eq(ev9.pairs[1].to, o9[1][1].id)
		eq(ev9.pairs[2].from, o9[1][1].id)
		near(ev9.cost, round(h, o9[1], euclidD), 1e-9)
	end)

	test("BHP-112: linegroups reads a built loop both ways nearly on one line with the line run from the nearer stop as line 1", function()
		local pos = { [1] = { x = 0, y = 0 }, [61] = { x = 300, y = 0 }, [62] = { x = 600, y = 10 }, [63] = { x = 900, y = 30 } }
		local function input(lines)
			return { lines = lines, town = { [1] = true, [61] = true, [62] = true, [63] = true }, hub = 1,
				stopId = function(sg) return (sg >= 61 and sg <= 63 or sg == 1) and ("g" .. sg) or nil end,
				canStart = function(sg) return pos[sg] ~= nil end, pos = function(sg) return pos[sg] end }
		end
		local BUS2 = { bus = 2, tram = 0, other = 0 }
		local linegroups = require(P .. "linegroups.lua")
		-- far first (the clockwise one) has the lower id: the near-first one
		-- is still line 1, as the planner made it
		local r = linegroups.read(input({
			[740] = { groups = { 1, 63, 62, 61 }, veh = BUS2 },
			[741] = { groups = { 1, 61, 62, 63 }, veh = BUS2 },
		}))
		eq(#r.groups, 1); eq(r.groups[1].kind, "loop")
		eq(r.groups[1].lines[1], 741); eq(r.groups[1].lines[2], 740)
		eq(table.concat(r.groups[1].order, ","), "g61,g62,g63")
		-- lines that do not start at the hub (the hub one of their stops):
		-- measured from the hub all the same, the same line 1
		r = linegroups.read(input({
			[750] = { groups = { 62, 61, 1, 63 }, veh = BUS2 },
			[751] = { groups = { 62, 63, 1, 61 }, veh = BUS2 },
		}))
		eq(#r.groups, 1); eq(r.groups[1].kind, "loop")
		eq(r.groups[1].lines[1], 751, "from the hub: 61, 62, 63, the line through 61 after the hub")
		-- and the planner's order for these stops is the same
		local stops = { { id = "g61", x = 300, y = 0 }, { id = "g62", x = 600, y = 10 }, { id = "g63", x = 900, y = 30 } }
		eq(ids(route.orders("loop", pos[1], stops)[1]), "g61,g62,g63")
	end)

	test("BHP-112: evalRecord rounds to 0.1, orders as text; nil for nil", function()
		eq(route.evalRecord(nil), nil)
		local _, ev = route.orders("loop1", wHub, wStops(), wTable())
		local r = route.evalRecord(ev)
		eq(r.method, "all"); eq(r.n, 3); eq(r.count, 3); eq(r.est, 2)
		eq(r.dir, "nearFirst"); truthy(r.flat > 0 and r.flat < route.FLAT, "flat " .. tostring(r.flat))
		eq(r.dirWhy, "near")
		-- one stop: no way to choose
		local _, ev1 = route.orders("loop1", wHub, { wStops()[1] })
		eq(ev1.dir, "cw"); eq(ev1.dirWhy, "single"); eq(route.evalRecord(ev1).dirWhy, "single")
		eq(type(r.order), "string"); eq(r.order, table.concat(ev.order, ","))
		eq(r.cost, math.floor(ev.cost * 10 + 0.5) / 10)
		eq(type(r.top[1].order), "string")
		eq(#r.pairs, 6)
		for _, pr in ipairs(r.pairs) do
			eq(pr.cost, math.floor(pr.cost * 10 + 0.5) / 10)
			truthy(pr.est == nil or pr.est == true)
		end
	end)

	-- BHP-113: 7 stops took 26 to 54 ms in the game's Lua 5.2 (no jit,
	-- measured in the game), 10 to 11 ms here under luajit -joff; now 1.6 ms
	-- under -joff. The bound leaves room for a slow machine, not for the
	-- old way of counting (5 to 6 ms here with the jit)
	test("BHP-113: 7 stops (5040 orders) take under 3 ms (the best of 5 runs)", function()
		local h = { x = 0, y = 0 }
		local st = {}
		for i = 1, 7 do st[i] = { id = "s" .. i, x = math.cos(i) * 300 + i * 10, y = math.sin(i * 2) * 200 } end
		local ms, ev = math.huge, nil
		for _ = 1, 5 do
			local t0 = os.clock()
			_, ev = route.orders("loop", h, st)
			ms = math.min(ms, (os.clock() - t0) * 1000)
		end
		eq(ev.method, "all"); eq(ev.count, 2520, "half of 5040: the other way round is the same round")
		truthy(ms < 3, string.format("%.2f ms", ms))
	end)

	-- BHP-113: the quicker count gives what 253c41f's route.lua gave
	-- (tests/fixtures/route_253c41f.lua, as it was): the order, the
	-- record's candidates and costs, the way, how many orders were counted
	test("BHP-113: the quicker count chooses as 253c41f did, 3 to 7 stops, at random, on a line, on a grid, with costs that differ by the way", function()
		local old = assert(loadfile(root .. "/tests/fixtures/route_253c41f.lua"))()
		local function deep(a, b, path)
			if type(a) ~= type(b) then error(path .. ": " .. tostring(a) .. " vs " .. tostring(b)) end
			if type(a) ~= "table" then
				if a ~= b then error(path .. ": " .. tostring(a) .. " vs " .. tostring(b)) end
				return
			end
			for k, v in pairs(a) do deep(v, b[k], path .. "." .. tostring(k)) end
			for k in pairs(b) do if a[k] == nil then error(path .. "." .. tostring(k) .. " only in the new") end end
		end
		local function ids(o) local t = {} for i, s in ipairs(o) do t[i] = s.id end return table.concat(t, ",") end
		local function check(h, st, dist, what)
			for _, kind in ipairs({ "loop", "loop1" }) do
				local o1, e1 = old.orders(kind, h, st, dist)
				local o2, e2 = route.orders(kind, h, st, dist)
				eq(#o1, #o2, what)
				for k = 1, #o1 do eq(ids(o2[k]), ids(o1[k]), what .. " line " .. k) end
				deep(e1, e2, what)
			end
		end
		math.randomseed(113)
		local cases = 0
		for n = 3, 7 do
			for rep = 1, (n == 7 and 12 or 40) do
				local h = { x = math.random(-50, 50), y = math.random(-50, 50) }
				local st = {}
				local shape = rep % 4
				for i = 1, n do
					local x, y
					if shape == 0 then
						-- at random
						x, y = math.random(-800, 800), math.random(-800, 800)
					elseif shape == 1 then
						-- nearly on one line from the hub (flat, the near end)
						x, y = h.x + i * 100 + math.random(-5, 5), h.y + i * 60 + math.random(-3, 3)
					elseif shape == 2 then
						-- on a grid: many rounds exactly as long
						x, y = h.x + math.random(-2, 2) * 100, h.y + math.random(-2, 2) * 100
					else
						-- a thin round both ends by the hub (flat, "even")
						x, y = h.x + math.random(1, 10) * 100, h.y + (i % 2) * 40
					end
					st[i] = { id = "n" .. i, x = x, y = y }
				end
				-- straight lines
				check(h, st, nil, "n " .. n .. " shape " .. shape .. " straight")
				-- costs that differ by the way, some guessed (as model's both)
				local tab = {}
				local function d(a, b)
					local k = tostring(a.id or "hub") .. ">" .. tostring(b.id or "hub")
					if tab[k] == nil then
						local v = math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) * (1 + math.random(0, 30) / 100)
						tab[k] = { v, math.random(1, 5) == 1 }
					end
					return tab[k][1], tab[k][2]
				end
				check(h, st, d, "n " .. n .. " shape " .. shape .. " table")
				cases = cases + 1
			end
		end
		truthy(cases >= 170, cases)
		-- rounds as cheap as each other in numbers
		-- (integer costs, all the same, under 1, about the tie margin) and
		-- 1 to 9 stops (the angle's order and the 2-opt besides)
		math.randomseed(7)
		local ext = 0
		for n = 1, 9 do
			for rep = 1, (n >= 7 and 12 or 30) do
				local h = { x = 0, y = 0 }
				local st = {}
				local shape = rep % 6
				for i = 1, n do
					local x, y
					if shape == 0 then x, y = math.random(-3, 3) * 100, math.random(-3, 3) * 100
					elseif shape == 1 then x, y = i * 100, 0
					elseif shape == 2 then x, y = 0, 0
					elseif shape == 3 then x, y = math.random(-1, 1), math.random(-1, 1)
					elseif shape == 4 then x, y = math.random(-800, 800), math.random(-800, 800)
					else x, y = math.random(1, 3) * 100, (i % 2) * 100 end
					st[i] = { id = "e" .. i, x = x, y = y }
				end
				local what = "ext n " .. n .. " shape " .. shape
				check(h, st, nil, what .. " straight")
				local function table1(make)
					local tab = {}
					return function(a, b)
						local k = tostring(a.id or "hub") .. ">" .. tostring(b.id or "hub")
						if tab[k] == nil then tab[k] = { make() } end
						return tab[k][1], tab[k][2]
					end
				end
				check(h, st, table1(function() return math.random(1, 4) * 10, math.random(1, 6) == 1 end), what .. " integer")
				check(h, st, function() return 5 end, what .. " all the same")
				check(h, st, table1(function() return math.random(0, 3) * 0.0004 end), what .. " under 1")
				check(h, st, table1(function() return 1000 + math.random(0, 4) * 0.25 end), what .. " the tie margin")
				ext = ext + 1
			end
		end
		truthy(ext >= 200, ext)
		-- a round exactly at route.FLAT (integer legs: 41, 11, 9, 29; twice
		-- its area 162, 162 / 2 / 90^2 = 0.01), its nearer end clearly the
		-- last: not nearly on one line, so it is weighed clockwise as it is.
		-- Costs that differ by the way tell the two ways apart
		local edge = { x = 0, y = 0 }
		local at = { { id = "f1", x = -40, y = -9 }, { id = "f2", x = -29, y = -9 }, { id = "f3", x = -29, y = 0 } }
		eq(route.flatness(edge, at), route.FLAT, "exactly at the bound")
		check(edge, at, function(a, b)
			local v = math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
			return a.x < b.x and v or v * 2
		end, "at route.FLAT, by the way")
	end)

	-- rounds as cheap as each other in thousands (all
	-- costs the same; every stop at the hub) are not slower than 253c41f's
	-- count (the kept ones were walked over once for each, 100 and 480 ms
	-- under -joff)
	test("BHP-113: 7 stops with thousands of rounds as cheap take no longer than 253c41f's count", function()
		local old = assert(loadfile(root .. "/tests/fixtures/route_253c41f.lua"))()
		local function best(r, st, d)
			local ms = math.huge
			for _ = 1, 3 do
				local t0 = os.clock()
				r.orders("loop", { x = 0, y = 0 }, st, d)
				ms = math.min(ms, (os.clock() - t0) * 1000)
			end
			return ms
		end
		local round, atHub = {}, {}
		for i = 1, 7 do round[i] = { id = "s" .. i, x = math.cos(i) * 300, y = math.sin(i) * 300 } end
		for i = 1, 7 do atHub[i] = { id = "s" .. i, x = 0, y = 0 } end
		for _, c in ipairs({ { "all the same", round, function() return 5 end }, { "at the hub", atHub, nil } }) do
			local a, b = best(old, c[2], c[3]), best(route, c[2], c[3])
			truthy(b <= a * 1.5 + 2, string.format("%s: %.1f ms, 253c41f %.1f ms", c[1], b, a))
		end
	end)
end

------------------------------------------------------------------------
-- the first groups (no draft; the first group of a town
-- without lines takes every stop, later stops join no group)
------------------------------------------------------------------------

local function twoPlaced() return { { x = 100, y = 0, cap = 5 }, { x = 0, y = 100, cap = 5 } } end
local function twoExisting()
	return { { id = "g5", x = 10, y = 10, entity = 5 }, { id = "g6", x = -10, y = -10, entity = 6 } }
end

test("first groups: a town without lines: every stop, placed or existing, is in group 1, a loop one way", function()
	local s = plan.fresh(1, 2, twoPlaced(), twoExisting(), nil, false)
	eq(#s.groups, 1)
	eq(s.groups[1].kind, "loop1")
	for _, st in ipairs(s.stops) do eq(st.group, 0, st.id .. " not in group 1") end
	eq(#plan.unsorted(s), 0)
	-- hasLines left out is a town without lines
	local d = plan.fresh(1, 2, twoPlaced(), twoExisting(), nil)
	for _, st in ipairs(d.stops) do eq(st.group, 0, st.id) end
end)

test("first groups: a town without lines and without stops: the new stops are group 1; no new stop: an empty group 1", function()
	local s = plan.fresh(1, 2, twoPlaced(), {}, nil, false)
	eq(ids(plan.groupStops(s, 0)), "n1,n2")
	local e = plan.fresh(1, 2, {}, {}, nil, false)
	eq(#e.groups, 1)
	eq(#e.stops, 0)
	eq(#plan.unsorted(e), 0)
	eq(#plan.toPlace(e), 0)
	eq(plan.buildable(e, e.groups[1]), false, "an empty first group builds nothing")
end)

test("first groups: a town with lines: no stop joins a group; the placed ones count as unsorted", function()
	local s = plan.fresh(1, 2, twoPlaced(), twoExisting(), nil, true)
	for _, st in ipairs(s.stops) do eq(st.group, nil, st.id .. " joined a group") end
	eq(#s.groups, 1, "the empty first group stays (current)")
	-- the existing stops are in the game: unsorted; the new ones are not
	-- placed yet, the lines tab does not count them
	eq(ids(plan.unsorted(s)), "g5,g6")
	eq(ids(plan.toPlace(s)), "n1,n2")
end)

test("first groups: newStopGroup: the first group without lines, none with lines or a built group", function()
	local s = plan.fresh(1, 2, {}, {}, nil, false)
	eq(plan.newStopGroup(s, false), 0)
	eq(plan.newStopGroup(s, nil), 0)
	eq(plan.newStopGroup(s, true), nil)
	s.groups[1].built = "x"
	eq(plan.newStopGroup(s, false), nil, "a built group is a line")
	eq(plan.newStopGroup({ groups = {} }, false), nil, "no group at all")
end)

test("first groups: option change with a built group: allowed, the new stops join no group, the built one keeps its stops", function()
	local s = plan.fresh(1, 1, { { x = 100, y = 0 } }, {}, nil, false)
	s.stops[1].phys, s.stops[1].entity = true, 77
	local g = s.groups[1]
	s.groups[1].kind = "p2p"
	g.built = plan.signature(s, g)
	truthy(plan.changeOption(s, 2, { { x = 100, y = 0 }, { x = 500, y = 0 } }, {}, nil, false))
	eq(s.option, 2)
	eq(plan.stop(s, "n1").group, 0, "the placed stop keeps its built group")
	eq(plan.stop(s, "n2").group, nil, "the new stop joined a group")
	eq(plan.status(s, g), "built", "the built group changed")
	eq(#plan.unsorted(s), 0, "the new stop is not placed yet")
	eq(ids(plan.toPlace(s)), "n2")
	-- placed: now it is one to sort
	plan.stop(s, "n2").phys = true
	eq(ids(plan.unsorted(s)), "n2")
end)

test("first groups: option change in a town without lines: the new stops join group 1, also the town's new stops", function()
	local s = plan.fresh(1, 1, { { x = 100, y = 0 } }, {}, nil, false)
	plan.newGroupFrom(s, "n1")
	truthy(plan.changeOption(s, 2, { { x = 100, y = 0 }, { x = 500, y = 0 } }, { { id = "g9", x = 0, y = 900, entity = 9 } },
		nil, false))
	eq(plan.stop(s, "n2").group, s.groups[1].id, "not group 1")
	eq(plan.stop(s, "g9").group, s.groups[1].id, "the town's stop new to the plan")
	-- with lines: no group
	local t = plan.fresh(1, 1, {}, {}, nil, true)
	truthy(plan.changeOption(t, 2, { { x = 5, y = 5 } }, { { id = "g9", x = 0, y = 900, entity = 9 } }, nil, true))
	eq(plan.stop(t, "n1").group, nil)
	eq(plan.stop(t, "g9").group, nil)
end)

test("first groups: restore goes back to the stop's group, or as a stop new to the plan", function()
	local s = plan.fresh(1, 2, twoPlaced(), {}, nil, false)
	plan.newGroupFrom(s, "n2")
	local g2 = s.current
	plan.exclude(s, "n2")
	-- the stop's group went away with it (pruneEmpty keeps the current one)
	plan.setCurrent(s, 0)
	eq(plan.group(s, g2), nil)
	truthy(plan.restore(s, "n2", false))
	eq(plan.stop(s, "n2").group, s.groups[1].id, "a town without lines: group 1")
	plan.exclude(s, "n1")
	truthy(plan.restore(s, "n1", true))
	eq(plan.stop(s, "n1").group, 0, "its group is still there")
	local t = plan.fresh(1, 2, twoPlaced(), {}, nil, true)
	plan.exclude(t, "n1")
	truthy(plan.restore(t, "n1", true))
	eq(plan.stop(t, "n1").group, nil, "with lines and no group before: still none")
	eq(plan.restore(t, "n1", true), false, "not excluded")
	eq(plan.restore(t, "zz", true), false, "no such stop")
end)

test("first groups: unsorted leaves out the hub, the excluded and stops of a group that is gone; nil and empty plans", function()
	local s = plan.fresh(1, 2, {}, twoExisting(), nil, true)
	plan.setHub(s, { kind = "stop", id = "g5" })
	eq(ids(plan.unsorted(s)), "g6")
	plan.exclude(s, "g6")
	eq(#plan.unsorted(s), 0)
	local t = plan.fresh(1, 2, {}, twoExisting(), nil, true)
	t.stops[1].group = 42 -- a group not in the plan
	eq(ids(plan.unsorted(t)), "g5,g6")
	eq(#plan.unsorted({}), 0)
	eq(#plan.toPlace({}), 0)
	eq(plan.unplacedInBuild({}), 0)
end)

test("first groups: unsorted leaves out a stop a line of the player stops at (the yellow row is what can be acted on)", function()
	local s = plan.fresh(1, 2, {}, twoExisting(), nil, true)
	eq(ids(plan.unsorted(s)), "g5,g6")
	-- g5 is on a line made by hand: not counted; served by station group
	eq(ids(plan.unsorted(s, { [5] = true })), "g6")
	eq(#plan.unsorted(s, { [5] = true, [6] = true }), 0)
	eq(ids(plan.unsorted(s, {})), "g5,g6", "an empty set is none served")
	-- a stop with no entity is never served
	s.stops[1].entity = nil
	eq(ids(plan.unsorted(s, { [5] = true })), "g5,g6")
	eq(#plan.unsorted(nil), 0)
	eq(#plan.unsorted({}, { [5] = true }), 0)
end)

test("placedGroupStops: the group's stops in the game, without the hub and the excluded", function()
	local s = plan.fresh(1, 2, twoPlaced(), twoExisting(), nil, false)
	eq(ids(plan.groupStops(s, 0)), "n1,n2,g5,g6")
	eq(ids(plan.placedGroupStops(s, 0)), "g5,g6")
	plan.setHub(s, { kind = "stop", id = "g5" })
	eq(ids(plan.placedGroupStops(s, 0)), "g6")
	plan.stop(s, "n1").phys = true
	eq(ids(plan.placedGroupStops(s, 0)), "n1,g6")
	plan.exclude(s, "n1")
	eq(ids(plan.placedGroupStops(s, 0)), "g6")
	eq(#plan.placedGroupStops(s, 7), 0)
	eq(#plan.placedGroupStops({ stops = {} }, 0), 0)
end)

test("first groups: the build waits for unplaced stops of the groups it builds, not for others", function()
	local s = plan.fresh(1, 2, twoPlaced(), {}, nil, false)
	eq(plan.unplacedInBuild(s), 2)
	for _, st in ipairs(s.stops) do st.phys, st.entity = true, 1 end
	eq(plan.unplacedInBuild(s), 0)
	-- a stop to place in no group does not hold the build
	local t = plan.fresh(1, 2, twoPlaced(), twoExisting(), nil, true)
	plan.join(t, "g5")
	plan.join(t, "g6")
	eq(plan.unplacedInBuild(t), 0)
	eq(ids(plan.toPlace(t)), "n1,n2")
end)

test("first groups: the draft is gone: no suggest module, no command", function()
	eq(io.open(root .. "/content/gui/bus_hub_planner/suggest.lua"), nil, "suggest.lua is still there")
	local proto = require(P .. "e2e_proto.lua")
	eq(proto.COMMANDS.suggest, nil)
end)

------------------------------------------------------------------------
-- codec
------------------------------------------------------------------------

test("codec: encode and decode round trip", function()
	local v = { a = 1, b = "x\"y\\z\n", c = { 1, 2.5, -3 }, d = true, e = false, f = { g = {} } }
	local text = assert(codec.encode(v))
	local back = assert(codec.decode(text))
	eq(back.a, 1)
	eq(back.b, "x\"y\\z\n")
	eq(back.c[2], 2.5)
	eq(back.c[3], -3)
	eq(back.d, true)
	eq(back.e, false)
	eq(type(back.f.g), "table")
	eq(codec.encode(v), text, "the same value gives the same text")
end)

test("codec: utf-8 names survive", function()
	local back = codec.decode(codec.encode({ name = "中央バスターミナル" }))
	eq(back.name, "中央バスターミナル")
end)

test("codec: cycles, userdata, functions, NaN and number keys are refused", function()
	local t = {}
	t.t = t
	eq(codec.encode(t), nil)
	eq(codec.encode({ u = userdata() }), nil)
	eq(codec.encode({ f = print }), nil)
	eq(codec.encode({ n = 0 / 0 }), nil)
	eq(codec.encode({ [5] = 1 }), nil, "sparse arrays are not arrays")
	eq(codec.encode({ [true] = 1 }), nil)
end)

test("codec: damaged text gives nil and a reason", function()
	for _, bad in ipairs({ "", "{", "[1,", "{\"a\":}", "nul", "{\"a\":1}x", "\"\\q\"", "[1 2]" }) do
		local v, err = codec.decode(bad)
		eq(v, nil, "decode " .. bad)
		truthy(type(err) == "string")
	end
	eq(codec.decode(nil), nil)
	eq(codec.decode(userdata()), nil)
end)

test("codec: very deep text is refused, not a stack overflow", function()
	eq(codec.decode(string.rep("[", 100) .. string.rep("]", 100)), nil)
end)

test("codec: a plan survives the savegame form; the groups only the window's form", function()
	local s = sample()
	plan.newGroupFrom(s, "n2")
	plan.setHub(s, { kind = "stop", id = "n1" })
	plan.markBuilt(s, { [s.current] = { lines = { 101, 102 } } })
	plan.exclude(s, "n4")
	s.stops[1].vec = userdata() -- live-only fields do not go into the save
	local text = assert(codec.planToText(s))
	local back = assert(codec.planFromText(text))
	eq(back.town, 7)
	eq(back.option, 2)
	eq(back.hub.kind, "stop")
	eq(back.hub.id, "n1")
	eq(#back.stops, #s.stops)
	eq(plan.stop(back, "n4").excluded, true)
	eq(plan.stop(back, "g900").entity, 900)
	eq(plan.stop(back, "g900").existing, true)
	eq(back.nextStop, s.nextStop)
	-- the savegame keeps no group, no stop's group, no current group
	eq(#back.groups, 0)
	eq(back.current, nil)
	for _, st in ipairs(back.stops) do eq(st.group, nil) end
	truthy(not text:find("\"groups\"", 1, true), "groups in the save text")
	truthy(not text:find("\"group\"", 1, true), "a stop's group in the save text")
	-- the window's form keeps them
	back = assert(codec.planFromText(assert(codec.planToText(s, W))))
	eq(#back.groups, #s.groups)
	local g = plan.group(back, s.current)
	eq(g.lines[2], 102)
	eq(plan.status(back, g), "built", "the signature still matches")
	eq(back.current, s.current)
	eq(back.nextGroup, s.nextGroup)
	eq(plan.stop(back, "n2").group, s.current)
	-- what the window reads from the game: start, origin, the game colour,
	-- a stop in two groups
	g = plan.group(s, s.current)
	g.start = { group = 555, stop = "n3", junk = userdata() }
	g.origin = { lines = { 101, 102, "x" }, kind = "loop", mode = "bus", veh = 3, order = { "n2" }, hub = "start555",
		color = { 0.1, 0.2, 0.3 } }
	g.gameColor = { 0.1, 0.2, 0.3 }
	plan.stop(s, "n2").alsoIn = { [0] = true, [99] = true }
	back = assert(codec.planFromText(assert(codec.planToText(s, W))))
	g = plan.group(back, s.current)
	eq(g.start.group, 555)
	eq(g.start.stop, "n3")
	eq(table.concat(g.origin.lines, ","), "101,102")
	eq(g.origin.kind, "loop")
	eq(g.origin.veh, 3)
	eq(g.origin.hub, "start555")
	eq(g.origin.color[3], 0.3)
	eq(g.gameColor[2], 0.2)
	eq(plan.stop(back, "n2").alsoIn[0], true)
	eq(plan.stop(back, "n2").alsoIn[99], nil, "a group that is not there")
	-- none of it in the savegame
	back = assert(codec.planFromText(assert(codec.planToText(s))))
	eq(plan.stop(back, "n2").alsoIn, nil)
end)

test("codec: fromSaved repairs what it can and refuses the rest; an old save's groups are dropped unread", function()
	eq(codec.fromSaved(nil), nil)
	eq(codec.fromSaved({ v = 99 }), nil)
	local empty = assert(codec.fromSaved({ v = 1, groups = {} }), "a plan without groups is a plan now")
	eq(#empty.groups, 0)
	eq(empty.current, nil)
	-- a save before 2026-11-30 kept its groups: not read
	local old = codec.fromSaved({ v = 1, current = 3, groups = { { id = 3, kind = "p2p", lines = { 5 } } },
		stops = { { id = "a", x = 1, y = 2, group = 3 } } })
	eq(#old.groups, 0)
	eq(old.current, nil)
	eq(old.stops[1].group, nil)
	local p = codec.fromSaved({ v = 1, window = true, current = 42, nextGroup = 0,
		groups = { { id = 3, kind = "tram" }, { id = 3, kind = "p2p" }, "junk" },
		stops = { { id = "a", x = 1, y = 2, group = 9 }, { id = "a", x = 3, y = 4 }, { x = 1, y = 1 } },
		hub = { kind = "stop" } })
	eq(#p.groups, 1, "duplicate and junk groups dropped")
	eq(p.groups[1].kind, "loop", "unknown kind falls back to loop")
	eq(p.current, 3, "a missing current group falls back to the first")
	eq(p.nextGroup, 4, "never reuses an id")
	eq(#p.stops, 1)
	eq(p.stops[1].group, nil, "a stop of a missing group is unsorted")
	eq(p.hub, nil, "a hub without an id is dropped")
end)

test("plan: moving the hub makes a built group changed", function()
	local s = sample()
	local g = s.groups[1]
	plan.join(s, s.stops[1].id)
	g.built = plan.signature(s, g)
	eq(plan.status(s, g), "built")
	truthy(plan.setHub(s, { kind = "cand", id = 56 }))
	eq(plan.status(s, g), "changed")
	truthy(plan.setHub(s, { kind = "cand", id = 55 }))
	eq(plan.status(s, g), "built")
end)

test("plan and codec: the marks of a train station hub (before spec 11.84) are read, never written; a hub set has none", function()
	local s = sample()
	truthy(plan.setHub(s, { kind = "cand", id = 56, street = true, busStop = 9 }))
	eq(s.hub.street, nil)
	eq(s.hub.busStop, nil)
	truthy(plan.setHub(s, { kind = "stop", id = s.stops[1].id, street = true }))
	eq(s.hub.street, nil)
	-- a plan of that time: the window puts it right with what is read
	local old = assert(codec.fromSaved({ v = codec.VERSION, hub = { kind = "cand", id = 5, busStop = 9, street = true },
		hubStops = { { station = 6, stop = 10 }, { station = "x" }, "junk" } }))
	eq(old.hub.busStop, 9)
	eq(old.hub.street, true)
	eq(#old.hubStops, 1)
	eq(old.hubStops[1].station, 6)
	eq(old.hubStops[1].stop, 10)
	local saved = codec.toSaved(old)
	eq(saved.hub.id, 5)
	eq(saved.hub.busStop, nil)
	eq(saved.hub.street, nil)
	eq(saved.hubStops, nil)
	-- none, or a damaged one
	eq(codec.fromSaved({ v = codec.VERSION, hub = { kind = "cand", id = 5 } }).hub.street, nil)
	eq(codec.fromSaved({ v = codec.VERSION, hub = { kind = "cand", id = 5, street = "yes" } }).hub.street, nil)
	eq(codec.fromSaved({ v = codec.VERSION, hub = { kind = "stop", id = "a", street = true } }).hub.street, nil)
end)

test("codec: planToText of nil or non-tables", function()
	eq(codec.planToText(nil), nil)
	eq(#assert(codec.planFromText("{\"v\":1}")).groups, 0, "an empty plan: no stops, no groups")
	eq(codec.toSaved("x"), nil)
end)

------------------------------------------------------------------------
-- geometry
------------------------------------------------------------------------

test("geometry: project and unproject are inverse, north is up", function()
	local v = geometry.fit({ { x = 0, y = 0 }, { x = 1000, y = 800 } })
	local px, py = geometry.project(v, 500, 400)
	near(px, geometry.WIDTH / 2, 1e-9)
	near(py, geometry.HEIGHT / 2, 1e-9)
	local _, pyNorth = geometry.project(v, 500, 700)
	truthy(pyNorth < py, "a point further north is higher up")
	local x, y = geometry.unproject(v, 123, 45)
	local qx, qy = geometry.project(v, x, y)
	near(qx, 123, 1e-6)
	near(qy, 45, 1e-6)
end)

-- spec 11.26 2, 3b: the hovered stop's label is wider than a mark; it is
-- kept inside the map, not left out at an edge
test("geometry: labelBox centres the label, keeps it inside the map, needs its stop on the map", function()
	local v = geometry.fit({ { x = 0, y = 0 }, { x = 1000, y = 1000 } })
	local W, H = geometry.WIDTH, geometry.HEIGHT
	local x, y = geometry.unproject(v, W / 2, H / 2)
	local b = assert(geometry.labelBox(v, x, y, 100, 20))
	near(b.lx, W / 2, 1e-6)
	near(b.ly, H / 2, 1e-6)
	near(b.h, (W / 2 - 50) / (W - 100), 1e-9)
	near(b.v, (H / 2 - 10) / (H - 20), 1e-9)
	-- at the left and top edges: shifted in, h and v 0
	local lx, ty = geometry.unproject(v, 3, 2)
	b = assert(geometry.labelBox(v, lx, ty, 100, 20))
	eq(b.h, 0)
	eq(b.v, 0)
	near(b.lx, 50, 1e-6)
	-- right and bottom: 1
	local rx, by = geometry.unproject(v, W - 1, H - 1)
	b = assert(geometry.labelBox(v, rx, by, 100, 20))
	near(b.h, 1, 1e-9)
	near(b.v, 1, 1e-9)
	-- the label's point past the top but its stop on the map: kept at the top
	local sx, sy = geometry.unproject(v, W / 2, 10)
	local ox, oy = geometry.unproject(v, W / 2, -40)
	b = assert(geometry.labelBox(v, ox, oy, 100, 20, sx, sy))
	eq(b.v, 0)
	-- its stop off the map: none; the point itself off the map: none
	local fx, fy = geometry.unproject(v, -30, H / 2)
	eq(geometry.labelBox(v, x, y, 100, 20, fx, fy), nil)
	eq(geometry.labelBox(v, fx, fy, 100, 20), nil)
	-- wider or higher than the map, no size, junk: none
	eq(geometry.labelBox(v, x, y, W, 20), nil)
	eq(geometry.labelBox(v, x, y, 100, H), nil)
	eq(geometry.labelBox(v, x, y, 0, 20), nil)
	eq(geometry.labelBox(v, nil, y, 100, 20), nil)
	eq(geometry.labelBox(v, x, y, 0 / 0, 20), nil)
	eq(geometry.labelBox(v, x, y, 100, 20, nil, sy), nil)
	eq(geometry.labelBox(v, x, y, 100, 20, userdata(), sy), nil)
end)


-- the hovered stop's label right over
-- its mark, not over its range disc's top edge (about 95 px off)
test("geometry: labelAbove puts the label's bottom LABEL_LIFT over the mark's top, centred, kept inside", function()
	local v = geometry.fit({ { x = 0, y = 0 }, { x = 1000, y = 1000 } })
	local W, H = geometry.WIDTH, geometry.HEIGHT
	local x, y = geometry.unproject(v, W / 2, H / 2)
	eq(geometry.LABEL_LIFT, 2)
	local b = assert(geometry.labelAbove(v, x, y, 100, 28, 8))
	near(b.lx, W / 2, 1e-6)
	-- bottom = middle + 14 = H / 2 - 8 - 2
	near(b.ly + 14, H / 2 - 10, 1e-6)
	near(b.v, (b.ly - 14) / (H - 28), 1e-9)
	-- a taller mark (the HUB tag's 10): higher by as much
	local b2 = assert(geometry.labelAbove(v, x, y, 100, 28, 10))
	near(b.ly - b2.ly, 2, 1e-6)
	-- no top, junk top: right over the middle
	near(assert(geometry.labelAbove(v, x, y, 100, 28, nil)).ly, H / 2 - 2 - 14, 1e-6)
	near(assert(geometry.labelAbove(v, x, y, 100, 28, -5)).ly, H / 2 - 2 - 14, 1e-6)
	-- at the map's top: kept inside (v 0), its stop still on the map
	local tx, ty = geometry.unproject(v, W / 2, 5)
	b = assert(geometry.labelAbove(v, tx, ty, 100, 28, 8))
	eq(b.v, 0)
	-- the mark off the map: none; junk: none
	local fx, fy = geometry.unproject(v, -30, H / 2)
	eq(geometry.labelAbove(v, fx, fy, 100, 28, 8), nil)
	eq(geometry.labelAbove(v, x, y, 100, nil, 8), nil)
	eq(geometry.labelAbove(v, nil, y, 100, 28, 8), nil)
	eq(geometry.labelBox(v, x, y, 100, 28, nil, nil, 0 / 0), nil)
	-- labelBox without dy: as before
	near(assert(geometry.labelBox(v, x, y, 100, 28)).ly, H / 2, 1e-6)
	-- given the mark's half height down, a label
	-- that does not fit over the mark goes under it: its top LABEL_LIFT
	-- under the mark's bottom
	b = assert(geometry.labelAbove(v, tx, ty, 100, 28, 8, 8))
	eq(b.below, true)
	near(b.ly - 14, 5 + 8 + 2, 1e-6)
	-- one that fits: over it, no below
	b = assert(geometry.labelAbove(v, x, y, 100, 28, 8, 8))
	eq(b.below, nil)
	near(b.ly + 14, H / 2 - 10, 1e-6)
	-- fits (38 = 28 + 8 + 2 over the map's top): over; less: under
	local jx, jy = geometry.unproject(v, W / 2, 38.5)
	eq(assert(geometry.labelAbove(v, jx, jy, 100, 28, 8, 8)).below, nil)
	jx, jy = geometry.unproject(v, W / 2, 37.5)
	eq(assert(geometry.labelAbove(v, jx, jy, 100, 28, 8, 8)).below, true)
	-- without down: kept inside over the mark, as before
	eq(assert(geometry.labelAbove(v, tx, ty, 100, 28, 8)).below, nil)
	-- junk down: as without
	eq(assert(geometry.labelAbove(v, tx, ty, 100, 28, 8, 0 / 0)).below, nil)
end)

-- how far a stop's rectangles reach from its mark: the hovered stop's
-- label goes over them (ui.lua's reachUp)
test("geometry: rectsReach: how far a stop's rectangles reach right and up of its mark", function()
	local v = geometry.fit({ { x = 0, y = 0 }, { x = 1000, y = 1000 } })
	local W, H = geometry.WIDTH, geometry.HEIGHT
	local sc = geometry.scale(v)
	local x, y = geometry.unproject(v, W / 2, H / 2)
	-- none: 0, 0
	local r, u = geometry.rectsReach(v, x, y, {})
	eq(r, 0)
	eq(u, 0)
	r, u = geometry.rectsReach(v, x, y, nil)
	eq(r, 0)
	-- a rectangle along x, 9 px long, 3 wide, its middle 3.5 px above the
	-- mark: right 4.5, up 3.5 + 1.5
	local rect = { x0 = x - 4.5 * sc, y0 = y + 3.5 * sc, x1 = x + 4.5 * sc, y1 = y + 3.5 * sc, widthPx = 3 }
	r, u = geometry.rectsReach(v, x, y, { rect })
	near(r, 4.5, 1e-6)
	near(u, 5, 1e-6)
	-- along y, 6 px right of the mark: right 6 + 1.5; a border adds 1
	local tall = { x0 = x + 6 * sc, y0 = y - 4.5 * sc, x1 = x + 6 * sc, y1 = y + 4.5 * sc, widthPx = 3 }
	r, u = geometry.rectsReach(v, x, y, { rect, tall })
	near(r, 7.5, 1e-6)
	near(u, 5, 1e-6)
	tall.border = 1
	near((geometry.rectsReach(v, x, y, { tall })), 8.5, 1e-6)
	-- turned 45 degrees: its corner reaches further than its end
	local d = 4.5 * sc / math.sqrt(2)
	r = geometry.rectsReach(v, x, y, { { x0 = x + 10 * sc - d, y0 = y - d, x1 = x + 10 * sc + d, y1 = y + d, widthPx = 3 } })
	near(r, 10 + 4.5 / math.sqrt(2) + 1.5 / math.sqrt(2), 1e-6)
	-- junk parts are left out
	r, u = geometry.rectsReach(v, x, y, { { x0 = 0 / 0 }, "x", { x0 = x, y0 = y } })
	eq(r, 0)
	eq(u, 0)
	r = geometry.rectsReach(v, nil, y, { rect })
	eq(r, 0)
	-- spec 11.42: the stop info's count and its place are gone
	eq(geometry.countLeft, nil)
	eq(geometry.boxReachUp, nil)
	eq(geometry.INFO_COUNT_GAP, nil)
	eq(geometry.INFO_COUNT_OFF, nil)
end)

test("geometry: fit of nothing, nil and userdata points", function()
	local v = geometry.fit(nil)
	truthy(v.h > 0)
	v = geometry.fit({ userdata(), { x = 0 / 0, y = 1 } })
	truthy(v.h > 0)
end)

test("geometry: zoom keeps the point under the cursor, and is clamped", function()
	local v = geometry.fit({ { x = 0, y = 0 }, { x = 1000, y = 1000 } })
	local wx, wy = geometry.unproject(v, 0.25 * geometry.WIDTH, 0.75 * geometry.HEIGHT)
	local z = geometry.zoom(v, 2, 0.25, 0.75)
	local px, py = geometry.project(z, wx, wy)
	near(px, 0.25 * geometry.WIDTH, 1e-6)
	near(py, 0.75 * geometry.HEIGHT, 1e-6)
	-- the upper limit is the town's discZoom (BHP-33), MAX_ZOOM when a
	-- caller gives it (the e2e's fill force); the lower one MIN_ZOOM
	eq(geometry.zoom(v, 1000).zoom, geometry.discZoom(v.h))
	eq(geometry.zoom(v, 1000, nil, nil, geometry.MAX_ZOOM).zoom, geometry.MAX_ZOOM)
	eq(geometry.zoom(v, 0.0001).zoom, geometry.MIN_ZOOM)
	eq(geometry.zoom({ cx = 0, cy = 0, h = 1e5, zoom = 1 }, 1000).zoom, geometry.MAX_ZOOM)
	-- a view above the limit comes down to it, keeping its middle
	local over = geometry.zoom(v, 1.2, nil, nil, geometry.MAX_ZOOM)
	over = geometry.zoom(over, 6, nil, nil, geometry.MAX_ZOOM)
	local back = geometry.zoom(over, 1)
	eq(back.zoom, geometry.discZoom(v.h))
	near(back.cx, over.cx, 1e-9)
	near(back.cy, over.cy, 1e-9)
	-- a max below MIN_ZOOM is MIN_ZOOM: the lower limit first
	eq(geometry.zoom(v, 1000, nil, nil, 0.1).zoom, geometry.MIN_ZOOM)
end)

test("geometry: pan follows the mouse", function()
	local v = geometry.fit({ { x = 0, y = 0 }, { x = 1000, y = 1000 } })
	local px, py = geometry.project(v, 100, 100)
	local p = geometry.pan(v, 30, -20)
	local qx, qy = geometry.project(p, 100, 100)
	near(qx, px + 30, 1e-6)
	near(qy, py - 20, 1e-6)
end)

test("geometry: markers inside give h/v fractions, outside nil", function()
	local v = { cx = 0, cy = 0, h = geometry.HEIGHT, zoom = 1 } -- 1 m per pixel
	local m = geometry.marker(v, 0, 0, 20)
	near(m.h, (geometry.WIDTH / 2 - 10) / (geometry.WIDTH - 20), 1e-9)
	near(m.v, (geometry.HEIGHT / 2 - 10) / (geometry.HEIGHT - 20), 1e-9)
	eq(geometry.marker(v, 10000, 0, 20), nil)
	eq(geometry.marker(v, 0 / 0, 0, 20), nil)
	eq(geometry.marker(v, nil, 0, 20), nil)
end)

test("geometry: clipSegment and clipPolyline", function()
	local box = { minx = 0, maxx = 10, miny = 0, maxy = 10 }
	local x0, y0, x1, y1 = geometry.clipSegment(-5, 5, 15, 5, box)
	eq(x0, 0)
	eq(x1, 10)
	eq(y0, 5)
	eq(y1, 5)
	eq(geometry.clipSegment(-5, -5, -1, -1, box), nil)
	local parts = geometry.clipPolyline({ { x = -5, y = 5 }, { x = 5, y = 5 }, { x = 5, y = 20 }, { x = 8, y = 20 },
		{ x = 8, y = 5 } }, box)
	eq(#parts, 2, "leaves and enters again")
	eq(#geometry.clipPolyline({}, box), 0)
end)

test("geometry: shiftClip moves chart points and cuts them to 0..1", function()
	-- a line across the map, moved 0.5 right: its left half stays, cut at 0
	local parts = geometry.shiftClip({ 0.25, 0.75 }, { 0.5, 0.5 }, 0.5, 0)
	eq(#parts, 1)
	eq(parts[1].xs[1], 0)
	eq(parts[1].xs[2], 0.25)
	eq(parts[1].ys[1], 0.5)
	-- leaves the box and comes back: two pieces; all of it outside: none
	parts = geometry.shiftClip({ 0.2, 0.8, 0.8, 0.2 }, { 0.5, 0.5, 1.5, 1.5 }, 0, 0.3)
	eq(#parts, 1, "the top run is out")
	eq(#parts[1].xs, 3)
	eq(parts[1].ys[3], 1)
	parts = geometry.shiftClip({ 0.5, 0.5, 0.6, 0.6 }, { 0.5, 1.5, 1.5, 0.5 }, 0, 0)
	eq(#parts, 2, "leaves and enters again")
	eq(#geometry.shiftClip({ 2, 3 }, { 2, 3 }, 0, 0), 0)
	eq(#geometry.shiftClip({}, {}, 0, 0), 0)
	eq(#geometry.shiftClip({ 0.5 }, { 0.5 }, 0, 0), 0, "one point is no line")
	-- the input stays as it was (the map keeps it for the next drag)
	local xs = { 0.25, 0.75 }
	geometry.shiftClip(xs, { 0.5, 0.5 }, 0.5, 0)
	eq(xs[1], 0.25)
end)

test("geometry: dot keeps inside the map, free leaves the point where it is", function()
	local xs = geometry.dot(1.2, 0.5, 6)
	for _, x in ipairs(xs) do truthy(x <= 1 and x >= 0, "kept " .. x) end
	local fx = geometry.dot(1.2, 0.5, 6, nil, true)
	for _, x in ipairs(fx) do truthy(x > 1, "free " .. x) end
end)

test("geometry: buildingCells over a box past the view groups those buildings too", function()
	local v = { cx = 0, cy = 0, h = geometry.HEIGHT, zoom = 1 }
	local b0 = geometry.bounds(v)
	local W, H = b0.maxx - b0.minx, b0.maxy - b0.miny
	local box = { minx = b0.minx - W / 2, maxx = b0.maxx + W / 2, miny = b0.miny - H / 2, maxy = b0.maxy + H / 2 }
	-- one in the view, one left of it and one above it (negative pixels), one past the box
	local b = { { x = 0, y = 0, cap = 1 }, { x = b0.minx - 100, y = 0, cap = 1 }, { x = 0, y = b0.maxy + 100, cap = 1 },
		{ x = b0.maxx + W, y = 0, cap = 1 } }
	local inView, i1 = geometry.buildingCells(v, b, 8)
	eq(#inView, 1)
	eq(i1.inView, 1)
	local cells, i2 = geometry.buildingCells(v, b, 8, 350, nil, box)
	eq(#cells, 3, "the box's buildings, each in its cell")
	eq(i2.inView, 3)
	eq(i2.covered, 3)
	-- over the cap in the box: grown until every building of it is in a cell
	local many = {}
	for i = 0, 59 do
		for j = 0, 39 do many[#many + 1] = { x = box.minx + 5 + i * W * 2 / 60, y = box.miny + 5 + j * H * 2 / 40, cap = 1 } end
	end
	local capped, i3 = geometry.buildingCells(v, many, 8, 350, nil, box)
	truthy(#capped <= 350, "cells " .. #capped)
	eq(i3.covered, #many)
	-- a cap of 1: one cell for the whole box (the search reaches the box's size)
	local one, i4 = geometry.buildingCells(v, many, 8, 1, nil, box)
	eq(#one, 1)
	eq(i4.covered, #many)
end)

test("geometry: dashes cover about half the line and continue over bends", function()
	local d = geometry.dashes({ { x = 0, y = 0 }, { x = 100, y = 0 } }, 10, 10)
	eq(#d, 5)
	d = geometry.dashes({ { x = 0, y = 0 }, { x = 5, y = 0 }, { x = 5, y = 15 } }, 10, 10)
	eq(#d, 1, "the first dash bends with the line")
	eq(#d[1], 3)
	eq(#geometry.dashes({ { x = 0, y = 0 } }, 10, 10), 0)
	eq(#geometry.dashes({ { x = 0, y = 0 }, { x = 1, y = 0 } }, 0, 10), 0)
end)

test("geometry: chainEdges joins edges through plain nodes, stops at crossings", function()
	-- a - b - c straight, plus a branch c - d and c - e (c is a crossing)
	local e = {
		{ node0 = "a", node1 = "b", x0 = 0, y0 = 0, x1 = 1, y1 = 0 },
		{ node0 = "c", node1 = "b", x0 = 2, y0 = 0, x1 = 1, y1 = 0 },
		{ node0 = "c", node1 = "d", x0 = 2, y0 = 0, x1 = 3, y1 = 0 },
		{ node0 = "c", node1 = "e", x0 = 2, y0 = 0, x1 = 2, y1 = 1 },
	}
	local lines = geometry.chainEdges(e)
	eq(#lines, 3)
	eq(#lines[1], 3, "a-b-c in one line")
end)

test("geometry: chainEdges keeps each line's edge ids in its order", function()
	-- a - b - c - d with ids, entered in the middle; one edge without an id
	local e = {
		{ id = 2, node0 = "b", node1 = "c", x0 = 1, y0 = 0, x1 = 2, y1 = 0 },
		{ id = 1, node0 = "b", node1 = "a", x0 = 1, y0 = 0, x1 = 0, y1 = 0 },
		{ id = 3, node0 = "c", node1 = "d", x0 = 2, y0 = 0, x1 = 3, y1 = 0 },
		{ node0 = "x", node1 = "y", x0 = 5, y0 = 5, x1 = 6, y1 = 5 },
	}
	local lines = geometry.chainEdges(e)
	eq(#lines, 2)
	eq(#lines[1], 4)
	eq(table.concat(lines[1].edges, ","), "1,2,3", "the order of the points")
	eq(lines[1][1].x, 0)
	eq(#lines[2].edges, 0, "no id, no entry")
end)

test("geometry: chainEdges on a ring, nil and junk terminates", function()
	local ring = {
		{ node0 = 1, node1 = 2, x0 = 0, y0 = 0, x1 = 1, y1 = 0 },
		{ node0 = 2, node1 = 3, x0 = 1, y0 = 0, x1 = 1, y1 = 1 },
		{ node0 = 3, node1 = 1, x0 = 1, y0 = 1, x1 = 0, y1 = 0 },
	}
	local lines = geometry.chainEdges(ring)
	eq(#lines, 1)
	eq(#lines[1], 4)
	eq(#geometry.chainEdges(nil), 0)
	eq(#geometry.chainEdges({ userdata(), { node0 = 1, x0 = 0, y0 = 0, x1 = 1, y1 = 1 } }), 0)
end)

-- A made-up town of about 730 streets (BHP-90): a grid of w x h crossings
-- STEP m apart whose lines bend a little, some streets left out (crossings
-- of 2, 3 and 4 streets, dead ends) and some cut in two by a node between.
-- The same streets on every run.
local function gridTown(w, h)
	local seed = 7
	local function rnd(n)
		seed = (seed * 1103515245 % 2147483648 + 12345) % 2147483648
		return math.floor(seed / 65536) % n
	end
	local STEP, at, out, mid = 90, {}, {}, 0
	for i = 1, w do
		for j = 1, h do at[i * 1000 + j] = { x = i * STEP + rnd(20), y = j * STEP + rnd(20) } end
	end
	local function street(a, b)
		local p, q = at[a], at[b]
		local function edge(n0, n1, x0, y0, x1, y1)
			-- laid either way round, as the game's are
			if rnd(2) == 0 then n0, n1, x0, y0, x1, y1 = n1, n0, x1, y1, x0, y0 end
			out[#out + 1] = { id = 70000 + #out, node0 = n0, node1 = n1, x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
		end
		if rnd(100) < 22 then return end
		if rnd(100) < 25 then
			mid = mid + 1
			local mx, my = (p.x + q.x) / 2 + rnd(8), (p.y + q.y) / 2 + rnd(8)
			edge(a, -mid, p.x, p.y, mx, my)
			edge(-mid, b, mx, my, q.x, q.y)
		else
			edge(a, b, p.x, p.y, q.x, q.y)
		end
	end
	for i = 1, w do
		for j = 1, h do
			if i < w then street(i * 1000 + j, (i + 1) * 1000 + j) end
			if j < h then street(i * 1000 + j, i * 1000 + j + 1) end
		end
	end
	return out
end
-- Every street in exactly one trail, once, each trail's points its streets'
-- ends in their order. Returns the number of trails.
local function checkTrails(edges, trails)
	local byId, seen, n = {}, {}, 0
	for _, e in ipairs(edges) do
		if not byId[e.id] then n = n + 1 end
		byId[e.id] = e
	end
	for t, line in ipairs(trails) do
		eq(#line, #line.edges + 1, "points of trail " .. t)
		for k, id in ipairs(line.edges) do
			truthy(not seen[id], "street " .. tostring(id) .. " drawn twice")
			seen[id] = true
			n = n - 1
			local e, a, b = byId[id], line[k], line[k + 1]
			truthy((a.x == e.x0 and a.y == e.y0 and b.x == e.x1 and b.y == e.y1)
				or (a.x == e.x1 and a.y == e.y1 and b.x == e.x0 and b.y == e.y0), "street " .. tostring(id) .. " not where it lies")
		end
	end
	eq(n, 0, "streets in no trail")
	return #trails
end
-- The fewest trails there can be: half the nodes with an odd number of
-- street ends, one for a part of the town without such a node.
local function fewestTrails(edges)
	local up, deg = {}, {}
	local function top(n)
		while up[n] ~= n do n = up[n] end
		return n
	end
	for _, e in ipairs(edges) do
		for _, n in ipairs({ e.node0, e.node1 }) do
			up[n] = up[n] or n
			deg[n] = (deg[n] or 0) + 1
		end
		up[top(e.node0)] = top(e.node1)
	end
	local odd, sum = {}, 0
	for n, d in pairs(deg) do
		local r = top(n)
		odd[r] = (odd[r] or 0) + d % 2
	end
	for _, k in pairs(odd) do sum = sum + math.max(1, k / 2) end
	return sum
end

test("regression BHP-90: roadTrails draws a town of 730 streets in the fewest lines, each street once", function()
	local edges = gridTown(21, 19)
	truthy(#edges > 690 and #edges < 770, "streets " .. #edges)
	local before = #geometry.chainEdges(edges)
	local after = checkTrails(edges, geometry.roadTrails(edges))
	eq(after, fewestTrails(edges), "the fewest lines")
	truthy(before > 400, "the old lines past the cap " .. before)
	truthy(after < before / 2, "lines " .. before .. " -> " .. after)
	print(string.format("  BHP-90: %d streets, %d lines before, %d after", #edges, before, after))
	-- other towns: the count holds, and the same streets give the same lines
	for k = 2, 9 do
		local small = gridTown(k, 11 - k)
		local a, b = geometry.roadTrails(small), geometry.roadTrails(small)
		eq(checkTrails(small, a), fewestTrails(small), "town " .. k)
		for i = 1, #a do eq(table.concat(a[i].edges, ","), table.concat(b[i].edges, ",")) end
	end
end)

test("regression BHP-90: roadTrails on 600 made-up knots: each street once, the fewest lines", function()
	-- few nodes and many streets: rings that share nodes with other rings,
	-- doubled streets, loops, parts apart (a ring let into a line that was
	-- itself let into another)
	local seed = 11
	local function rnd(n)
		seed = (seed * 1103515245 % 2147483648 + 12345) % 2147483648
		return math.floor(seed / 65536) % n
	end
	for t = 1, 600 do
		local at, edges = {}, {}
		local nodes = 1 + rnd(9)
		for i = 1, nodes do at[i] = { x = rnd(50), y = rnd(50) } end
		for i = 1, 1 + rnd(20) do
			local a, b = 1 + rnd(nodes), 1 + rnd(nodes)
			edges[i] = { id = i, node0 = a, node1 = b, x0 = at[a].x, y0 = at[a].y, x1 = at[b].x, y1 = at[b].y }
		end
		eq(checkTrails(edges, geometry.roadTrails(edges)), fewestTrails(edges), "knot " .. t)
	end
end)

test("regression BHP-90: roadTrails goes straight on through a crossing", function()
	-- a cross whose arms bend by 10 m, entered in a mixed order, and a side
	-- street that ends at the long street
	local e = {
		{ id = 1, node0 = "w", node1 = "c", x0 = -100, y0 = 10, x1 = 0, y1 = 0 },
		{ id = 2, node0 = "c", node1 = "n", x0 = 0, y0 = 0, x1 = 10, y1 = 100 },
		{ id = 3, node0 = "c", node1 = "e", x0 = 0, y0 = 0, x1 = 100, y1 = 10 },
		{ id = 4, node0 = "s", node1 = "c", x0 = 0, y0 = -100, x1 = 0, y1 = 0 },
		{ id = 5, node0 = "e", node1 = "f", x0 = 100, y0 = 10, x1 = 200, y1 = 20 },
		{ id = 6, node0 = "e", node1 = "g", x0 = 100, y0 = 10, x1 = 90, y1 = 100 },
	}
	local t = geometry.roadTrails(e)
	eq(checkTrails(e, t), 3)
	local got = {}
	for _, l in ipairs(t) do
		local ids = {}
		for i, id in ipairs(l.edges) do ids[i] = id end
		table.sort(ids)
		got[#got + 1] = table.concat(ids, ",")
	end
	table.sort(got)
	eq(table.concat(got, " "), "1,3,5 2,4 6")
end)

test("regression BHP-90: roadTrails on dead ends, rings, doubled streets, loops, a lone street, junk", function()
	local function e(id, a, b, x0, y0, x1, y1)
		return { id = id, node0 = a, node1 = b, x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
	end
	local function n(edges) return checkTrails(edges, geometry.roadTrails(edges)) end
	eq(n({ e(1, "a", "b", 0, 0, 1, 0) }), 1, "a lone street")
	-- a ring alone; a ring with a tail
	local ring = { e(1, 1, 2, 0, 0, 1, 0), e(2, 2, 3, 1, 0, 1, 1), e(3, 3, 1, 1, 1, 0, 0) }
	eq(n(ring), 1)
	ring[4] = e(4, 3, 9, 1, 1, 5, 5)
	eq(n(ring), 1, "the ring and its tail in one line")
	-- two rings that meet at one node, straight pairs kept apart or not: one line
	eq(n({ e(1, 1, 2, 0, 0, 2, 1), e(2, 2, 3, 2, 1, 2, -1), e(3, 3, 1, 2, -1, 0, 0),
		e(4, 1, 4, 0, 0, -2, 1), e(5, 4, 5, -2, 1, -2, -1), e(6, 5, 1, -2, -1, 0, 0) }), 1)
	-- two streets between the same two nodes, a third
	eq(n({ e(1, 1, 2, 0, 0, 1, 0), e(2, 1, 2, 0, 0, 1, 0) }), 1)
	eq(n({ e(1, 1, 2, 0, 0, 1, 0), e(2, 2, 1, 1, 0, 0, 0), e(3, 1, 2, 0, 0, 1, 0) }), 1)
	-- a street from a node to itself: alone, and on a street
	eq(n({ e(1, 1, 1, 0, 0, 0, 0) }), 1)
	eq(n({ e(1, 1, 2, 0, 0, 1, 0), e(2, 2, 2, 1, 0, 1, 0), e(3, 2, 3, 1, 0, 2, 0) }), 1)
	-- the same street read twice: drawn once (see-through: twice is darker)
	local twice = { e(1, 1, 2, 0, 0, 1, 0), e(2, 2, 3, 1, 0, 2, 0), e(1, 1, 2, 0, 0, 1, 0) }
	eq(n(twice), 1)
	eq(#geometry.roadTrails(twice)[1].edges, 2)
	-- no ids: drawn, no entry in edges
	local bare = geometry.roadTrails({ { node0 = 1, node1 = 2, x0 = 0, y0 = 0, x1 = 1, y1 = 0 },
		{ node0 = 2, node1 = 3, x0 = 1, y0 = 0, x1 = 2, y1 = 0 } })
	eq(#bare, 1)
	eq(#bare[1], 3)
	eq(#bare[1].edges, 0)
	-- nothing and junk
	eq(#geometry.roadTrails(nil), 0)
	eq(#geometry.roadTrails({}), 0)
	eq(#geometry.roadTrails(userdata()), 0)
	eq(#geometry.roadTrails({ userdata(), false, { node0 = 1, x0 = 0, y0 = 0, x1 = 1, y1 = 1 },
		{ id = 3, node0 = 1, node1 = 2, x0 = 0 / 0, y0 = 0, x1 = 1, y1 = 1 } }), 0)
end)

test("regression BHP-90: roadTrails on 2,000 streets is quick", function()
	local edges = gridTown(34, 31)
	truthy(#edges > 1900, "streets " .. #edges)
	local function time(f)
		local best = math.huge
		for _ = 1, 5 do
			local t0 = os.clock()
			f(edges)
			best = math.min(best, (os.clock() - t0) * 1000)
		end
		return best
	end
	-- the interpreter alone (the game's Lua has no JIT [推測])
	local hasJit = type(jit) == "table"
	if hasJit then
		jit.off()
		jit.flush()
	end
	local before, after = time(geometry.chainEdges), time(geometry.roadTrails)
	if hasJit then jit.on() end
	checkTrails(edges, geometry.roadTrails(edges))
	print(string.format("  BHP-90: %d streets, chainEdges %.1f ms, roadTrails %.1f ms (no JIT); %d -> %d lines", #edges,
		before, after, #geometry.chainEdges(edges), #geometry.roadTrails(edges)))
	-- far over what it takes (a machine under load), far under a wait seen
	truthy(after < 200, "ms " .. after)
end)

test("regression BHP-90: nearestLines keeps the lines nearest the view's middle, in their order", function()
	local v = { minx = 0, maxx = 100, miny = 0, maxy = 50 }
	local function l(...)
		local p, out = { ... }, {}
		for i = 1, #p, 2 do out[#out + 1] = { x = p[i], y = p[i + 1] } end
		return out
	end
	local far, corner, through, above, middle = l(140, 0, 140, 50), l(99, 49, 130, 70), l(-50, 25, 150, 25),
		l(50, 56, 60, 56), l(50, 20, 60, 20)
	local all = { far, corner, through, above, middle }
	local function kept(n)
		local names, out = { [far] = "far", [corner] = "corner", [through] = "through", [above] = "above",
			[middle] = "middle" }, {}
		for _, x in ipairs(geometry.nearestLines(all, v, n)) do out[#out + 1] = names[x] end
		return table.concat(out, " ")
	end
	eq(kept(1), "through", "its ends are outside, it runs through the middle")
	eq(kept(2), "through middle")
	-- a line in the view before one past its edge, though nearer in metres
	eq(kept(3), "corner through middle")
	eq(kept(4), "corner through above middle")
	eq(kept(5), "far corner through above middle")
	eq(kept(9), "far corner through above middle")
	eq(kept(0), "")
	eq(#geometry.nearestLines({}, v, 3), 0)
	eq(#geometry.nearestLines(nil, v, 3), 0)
end)

test("geometry: building cells take the main use and the highest level, capped", function()
	local v = { cx = 0, cy = 0, h = geometry.HEIGHT, zoom = 1 }
	local b = { { x = 1, y = 1, cap = 5, use = "R", level = 1 }, { x = 2, y = 2, cap = 20, use = "C", level = 3 },
		{ x = 200, y = 0, cap = 1, use = "I", level = 9 }, { x = 99999, y = 0, cap = 1, use = "R" }, userdata() }
	local cells = geometry.buildingCells(v, b, 8)
	eq(#cells, 2)
	eq(cells[1].use, "C")
	eq(cells[1].level, 3)
	eq(cells[2].level, 4, "level clamped to 4")
	eq(#geometry.buildingCells(v, b, 8, 1), 1)
	eq(#geometry.buildingCells(v, nil, 8), 0)
end)

test("regression BHP-13: past the cell cap the cells grow and every building stays in a dot", function()
	local v = { cx = 0, cy = 0, h = geometry.HEIGHT, zoom = 1 }
	-- 40 x 30 buildings 12 px apart: 1200 cells of 8 px, over a cap of 350.
	-- The big ones are few; the small level-1 houses are the ones a cut lost.
	local b = {}
	for i = 0, 39 do
		for j = 0, 29 do
			local big = (i + j) % 10 == 0
			b[#b + 1] = { x = -240 + i * 12, y = -180 + j * 12, cap = big and 100 or 1, use = big and "C" or "R",
				level = big and 4 or 1 }
		end
	end
	local cells, info = geometry.buildingCells(v, b, 8, 350)
	truthy(#cells <= 350, "cells " .. #cells)
	-- the symptom first: before the fix 350 of the 1200 were in a dot
	local n = 0
	for _, c in ipairs(cells) do n = n + c.n end
	eq(n, #b, "buildings in no dot")
	truthy(info.cellPx > 8, "the cells did not grow: " .. tostring(info.cellPx))
	eq(info.inView, #b)
	eq(info.covered, #b, "buildings in no dot")
	-- each building is near a dot: within its cell's size
	for _, bd in ipairs(b) do
		local bx, by = geometry.project(v, bd.x, bd.y)
		local near = false
		for _, c in ipairs(cells) do
			local cx, cy = geometry.project(v, c.x, c.y)
			if math.abs(cx - bx) <= info.cellPx and math.abs(cy - by) <= info.cellPx then near = true break end
		end
		truthy(near, "no dot near " .. bd.x .. "," .. bd.y)
	end
	-- the small houses still give dots of their own use and level
	local r1 = 0
	for _, c in ipairs(cells) do if c.use == "R" and c.level == 1 then r1 = r1 + 1 end end
	truthy(r1 > 0, "no level-1 house dots")
end)

test("BHP-13: a town under the cell cap keeps the 8 px grid", function()
	local v = { cx = 0, cy = 0, h = geometry.HEIGHT, zoom = 1 }
	local b = {}
	for i = 0, 9 do b[#b + 1] = { x = i * 20, y = 0, cap = i, use = "R", level = 1 } end
	local all, info = geometry.buildingCells(v, b, 8)
	local capped, info2 = geometry.buildingCells(v, b, 8, 350)
	eq(#all, 10)
	eq(#capped, 10)
	eq(info.cellPx, 8)
	eq(info2.cellPx, 8)
	for i = 1, 10 do eq(capped[i].x, all[i].x) eq(capped[i].y, all[i].y) end
	-- edges: no buildings, a cap of 0, one cell for all
	local none, i0 = geometry.buildingCells(v, {}, 8, 350)
	eq(#none, 0)
	eq(i0.covered, 0)
	eq(#geometry.buildingCells(v, b, 8, 0), 0)
	local one, i1 = geometry.buildingCells(v, b, 8, 1)
	eq(#one, 1)
	eq(i1.covered, 10)
end)

test("BHP-13/BHP-20: a hint that fits is kept, one that does not is doubled until it fits", function()
	local v = { cx = 0, cy = 0, h = geometry.HEIGHT, zoom = 1 }
	local b = {}
	for i = 0, 39 do
		for j = 0, 29 do b[#b + 1] = { x = -240 + i * 12, y = -180 + j * 12, cap = 1, use = "R", level = 1 } end
	end
	local _, info = geometry.buildingCells(v, b, 8, 350)
	local kept, k = geometry.buildingCells(v, b, 8, 350, 40)
	eq(k.cellPx, 40)
	truthy(#kept <= 350)
	eq(k.covered, #b)
	-- too small a hint: doubled (whole cells joined), not searched again
	local d, s = geometry.buildingCells(v, b, 8, 350, 9)
	truthy(#d <= 350, "cells " .. #d)
	eq(s.covered, #b)
	local steps = math.log(s.cellPx / 9) / math.log(2)
	truthy(math.abs(steps - math.floor(steps + 0.5)) < 1e-9 and steps >= 1, "not 9 doubled: " .. s.cellPx)
	-- a town that fits keeps a hint over cellPx (the cells of before)
	local few = { { x = 0, y = 0, cap = 1 }, { x = 50, y = 0, cap = 1 } }
	local _, f = geometry.buildingCells(v, few, 8, 350, 12)
	eq(f.cellPx, 12)
	-- under cellPx, not a number: ignored
	local _, l = geometry.buildingCells(v, few, 8, 350, 5)
	eq(l.cellPx, 8)
	local _, u = geometry.buildingCells(v, b, 8, 350, userdata())
	eq(u.cellPx, info.cellPx)
end)

test("regression BHP-20: the cells are fixed in the world, not to the view", function()
	-- buildings 5 m apart: cells of 8 px (8 m at this scale) hold one or two
	local b = {}
	for i = 0, 59 do b[#b + 1] = { x = i * 5 + 0.5, y = 0.5, cap = 1 } end
	local function places(v, hint)
		local cells = geometry.buildingCells(v, b, 8, nil, hint)
		local out = {}
		for _, c in ipairs(cells) do out[string.format("%.3f", c.x)] = true end
		return out
	end
	local v1 = { cx = 150, cy = 0, h = geometry.HEIGHT, zoom = 1 }
	-- the same scale, the view moved by 3 m: the same cells in the world
	local v2 = { cx = 153, cy = 0, h = geometry.HEIGHT, zoom = 1 }
	local p1, p2 = places(v1), places(v2)
	for k in pairs(p2) do truthy(p1[k], "a dot moved with the view: " .. k) end
	for k in pairs(p1) do truthy(p2[k], "a dot moved with the view: " .. k) end
	-- zoomed in 1.2 about the middle with the cells of before in metres
	-- (ui.lua's hint): every dot where it was
	-- (past this 520 m view's disc limit: the cells, not the limit, are
	-- tested)
	local z = geometry.zoom(v1, 1.2, nil, nil, geometry.MAX_ZOOM)
	local hint = 8 * geometry.scale(v1) / geometry.scale(z)
	local p3 = places(z, hint)
	for k in pairs(p3) do truthy(p1[k], "a dot moved with the zoom: " .. k) end
	-- doubled: each cell of the new size is two whole cells of before
	local big = geometry.buildingCells(v1, b, 16)
	local small = geometry.buildingCells(v1, b, 8)
	local n = 0
	for _, c in ipairs(small) do n = n + c.n end
	eq(n, #b)
	-- each cell of 8 px lies inside one of 16 px (the grid from the
	-- buildings' corner, 0.5 here): the big cells' counts are the small
	-- cells' counts summed by the big cell their middle falls in
	local w = 16 * geometry.scale(v1)
	local want, got = {}, {}
	for _, c in ipairs(small) do
		local k = math.floor((c.x - 0.5) / w)
		want[k] = (want[k] or 0) + c.n
	end
	for _, c in ipairs(big) do
		local k = math.floor((c.x - 0.5) / w)
		eq(got[k], nil, "two big cells in one place")
		got[k] = c.n
	end
	for k, n in pairs(want) do eq(got[k], n, "big cell " .. k .. " is not two whole small cells") end
	for k in pairs(got) do truthy(want[k], "big cell " .. k .. " of no small cell") end
end)

test("geometry: circle", function()
	local c = geometry.circle(0, 0, 10, 4)
	eq(#c, 5)
	near(c[1].x, 10)
	-- no end bar any more: an out-and-back's way back is drawn (spec 11.7)
	eq(geometry.endBar, nil)
end)

-- the angle (degrees, 0..90) between the line a-b and c-d
local function angleBetween(ax, ay, bx, by, cx, cy, dx, dy)
	local ux, uy, vx, vy = bx - ax, by - ay, dx - cx, dy - cy
	local cos = math.abs(ux * vx + uy * vy) / math.sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy))
	return math.deg(math.acos(math.min(1, cos)))
end

test("spec 11.7: a platform's rectangle sits on its box's side of its street, along it, at least 3.5 px off the middle", function()
	-- a street from (0, 0) to (100, 0); scale 2 m per map px
	local box = { x = 40, y = 6, ex0 = 0, ey0 = 0, ex1 = 100, ey1 = 0 }
	local r = geometry.platformRect(box, 2, 9, nil, 3.5)
	-- 6 m off, under 3.5 px (7 m): moved out to 7 m
	near(r.x, 40)
	near(r.y, 7, 1e-9, "at least 3.5 px off the street's middle")
	near(r.x1 - r.x0, 18, 1e-9, "9 px long")
	near(r.y1 - r.y0, 0)
	eq(r.side, 1)
	-- the other side, farther off than the minimum: where the box is
	r = geometry.platformRect({ x = 70, y = -12, ex0 = 0, ey0 = 0, ex1 = 100, ey1 = 0 }, 2, 9, nil, 3.5)
	near(r.x, 70)
	near(r.y, -12)
	eq(r.side, -1)
	-- a piece on the route line: 5 px off on the box's side, whatever the box
	r = geometry.platformRect({ x = 70, y = -12, ex0 = 0, ey0 = 0, ex1 = 100, ey1 = 0 }, 2, 13, 5)
	near(r.y, -10)
	near(r.x1 - r.x0, 26)
	-- a slanted street: along it within 10 degrees, along it at the box's
	-- place within 0.5 m, across within the 3.5 px's metres
	local e = { ex0 = 10, ey0 = 20, ex1 = 110, ey1 = 95 }
	local len = math.sqrt(100 ^ 2 + 75 ^ 2)
	local ux, uy = 100 / len, 75 / len
	local bx, by = 10 + ux * 50 - uy * 4, 20 + uy * 50 + ux * 4
	r = geometry.platformRect({ x = bx, y = by, ex0 = e.ex0, ey0 = e.ey0, ex1 = e.ex1, ey1 = e.ey1 }, 1, 9, nil, 3.5)
	truthy(angleBetween(r.x0, r.y0, r.x1, r.y1, e.ex0, e.ey0, e.ex1, e.ey1) < 10, "along its street")
	local along = (r.x - bx) * ux + (r.y - by) * uy
	local across = math.abs((r.x - bx) * -uy + (r.y - by) * ux)
	truthy(math.abs(along) < 0.5, "along: " .. along)
	truthy(across <= 3.5 + 1e-9, "across: " .. across)
	-- not whole: nothing
	eq(geometry.platformRect({ x = 1, y = 1, ex0 = 0, ey0 = 0, ex1 = 0, ey1 = 0 }, 1, 9, nil, 3.5), nil)
	eq(geometry.platformRect({ x = 1, ey0 = 0 }, 1, 9, nil, 3.5), nil)
	eq(geometry.platformRect(nil, 1, 9, nil, 3.5), nil)
end)

test("spec 11.7: a stop's two platforms on one street go one each side, also where a curve puts both on one side of its ends' line", function()
	local function b(x, y) return { x = x, y = y, edge = 9, ex0 = 0, ey0 = 0, ex1 = 100, ey1 = 0 } end
	local s = geometry.platformSides({ b(50, 4), b(50, -4) })
	eq(s[1], 1)
	eq(s[2], -1)
	-- a curve: the street's middle 5 m left of the line, both boxes left of it
	s = geometry.platformSides({ b(50, 1), b(50, 9) })
	eq(s[1], -1)
	eq(s[2], 1)
	local r = geometry.platformRect(b(50, 1), 1, 9, nil, 3.5, s[1])
	truthy(r.y < 0, "put on the other side")
	-- a one-sided stop keeps its side; nothing read: none
	eq(geometry.platformSides({ b(50, 3) })[1], 1)
	eq(#geometry.platformSides(nil), 0)
	eq(geometry.platformSides({ { x = 1 } })[1], nil)
end)

test("spec 11.7: a stop to place is two rectangles, one each side of its point, along its street", function()
	local e = { x0 = 0, y0 = 0, x1 = 0, y1 = 100 }
	local rs = geometry.plannedRects(0, 50, e, 2, 9, 3.5)
	eq(#rs, 2)
	-- their middles' midpoint is the point; each 3.5 px off, on both sides
	near((rs[1].x + rs[2].x) / 2, 0)
	near((rs[1].y + rs[2].y) / 2, 50)
	near(math.abs(rs[1].x), 7)
	near(rs[1].x, -rs[2].x)
	truthy(angleBetween(rs[1].x0, rs[1].y0, rs[1].x1, rs[1].y1, 0, 0, 0, 100) < 10)
	near(math.abs(rs[1].y1 - rs[1].y0), 18)
	-- no street, or one of no length: none
	eq(#geometry.plannedRects(0, 50, nil, 2, 9, 3.5), 0)
	eq(#geometry.plannedRects(0, 50, { x0 = 1, y0 = 1, x1 = 1, y1 = 1 }, 2, 9, 3.5), 0)
	near(geometry.pointSegDist(5, 5, 0, 0, 10, 0), 5)
	near(geometry.pointSegDist(-3, 4, 0, 0, 10, 0), 5)
end)

-- one LINE as wide as the rectangle drew 2 to 3 px
-- whatever its lineWidth (BHP-5), so the rectangles are filled like dots
test("geometry: rectFrame goes once round a turned rectangle and past its first corner; its inside is clear at the line's thickness", function()
	local pts = assert(geometry.rectFrame(10, 20, 0, 3, 9, 4, 2))
	eq(#pts, 6, "the first corner is not joined")
	local function has(i, x, y) near(pts[i].x, x, 1e-9); near(pts[i].y, y, 1e-9) end
	-- along y: 9 px of 2 m long, 4 px across
	has(1, 14, 11); has(2, 14, 29); has(3, 6, 29); has(4, 6, 11); has(5, 14, 11); has(6, 14, 29)
	eq(geometry.rectFrame(0, 0, 0, 0, 9, 4, 1), nil); eq(geometry.rectFrame(0, 0, 1, 0, 9, 0, 1), nil)
	eq(geometry.rectFrame(nil, 0, 1, 0, 9, 4, 1), nil); eq(geometry.rectFrame(0, 0, 1, 0, 9, 4, 0), nil)
	-- (a line is up to 2 px thick whatever its lineWidth)
	truthy(geometry.STOP_RECT.frameWidth - 2 >= 2)
	-- the two sides of a street do not meet
	truthy(geometry.STOP_RECT.minOffset - geometry.STOP_RECT.frameWidth / 2 - 1 > 0)
end)

test("geometry: rectFill fills a turned rectangle, rows at most DOT_STEP apart across its whole width", function()
	local function check(x, y, ux, uy, lp, wp, scale, step)
		local pts = assert(geometry.rectFill(x, y, ux, uy, lp, wp, scale, step))
		local L = math.sqrt(ux * ux + uy * uy)
		local tx, ty, nx, ny = ux / L, uy / L, -uy / L, ux / L
		local across = {}
		for _, p in ipairs(pts) do
			local a = ((p.x - x) * tx + (p.y - y) * ty) / scale
			local w = ((p.x - x) * nx + (p.y - y) * ny) / scale
			truthy(math.abs(a) <= lp / 2 + 0.5, "along " .. a)
			truthy(math.abs(w) <= wp / 2 + 0.5, "across " .. w)
			across[#across + 1] = w
		end
		-- a zigzag: two points a row, the rows' ends at both ends
		eq(#pts % 2, 0)
		for i = 1, #pts, 2 do
			near(across[i], across[i + 1])
			local a1 = ((pts[i].x - x) * tx + (pts[i].y - y) * ty) / scale
			local a2 = ((pts[i + 1].x - x) * tx + (pts[i + 1].y - y) * ty) / scale
			near(math.abs(a1 - a2), lp)
		end
		-- rows from one long side to the other, at most DOT_STEP apart
		near(across[1], -wp / 2)
		near(across[#across], wp / 2)
		for i = 3, #pts, 2 do
			local gap = across[i] - across[i - 2]
			truthy(gap > 0 and gap <= (step or geometry.DOT_STEP) + 1e-9, "gap " .. gap)
		end
		return pts
	end
	-- 0 degrees, 90 degrees, slanting; a scale of 2 m a pixel
	local p0 = check(0, 0, 1, 0, 13, 6, 2)
	near(p0[1].x, -13)
	near(p0[1].y, -6)
	check(10, 20, 0, 1, 9, 4, 2)
	check(-5, 7, 3, 4, 9, 3, 0.5)
	check(100, -50, -1, -1, 15, 8, 1.7)
	-- the width is covered even when not a whole number of steps
	check(0, 0, 1, 0, 9, 3.5, 1, 1)
	-- another step: rows that far apart at most
	eq(#check(0, 0, 1, 0, 9, 6, 1, 2), 8)
	-- length 0, no width, no way, a missing number: nothing to fill
	eq(geometry.rectFill(0, 0, 1, 0, 0, 3, 1), nil)
	eq(geometry.rectFill(0, 0, 1, 0, 9, 0, 1), nil)
	eq(geometry.rectFill(0, 0, 0, 0, 9, 3, 1), nil)
	eq(geometry.rectFill(nil, 0, 1, 0, 9, 3, 1), nil)
	eq(geometry.rectFill(0, 0, 1, 0, 9, 3, nil), nil)
	eq(geometry.rectFill(0, 0, 1, 0, 0 / 0, 3, 1), nil)
end)

------------------------------------------------------------------------
-- present
------------------------------------------------------------------------

test("present: occupancy classes and percentages", function()
	eq(present.occClass(90), "hi")
	eq(present.occClass(29), "lo")
	eq(present.occClass(50), "")
	eq(present.occClass(nil), "")
	eq(present.occClass(0 / 0), "")
	eq(present.occupancy(20, 40), 50)
	eq(present.occupancy(20, 0), nil)
	eq(present.occupancy(nil, 40), nil)
	eq(present.average({ 10, 20, "x", 0 / 0 }), 15)
	eq(present.average({}), nil)
	eq(present.average(nil), nil)
end)

test("regression BHP-2: cargoCount reads a table per cargo type, a number, nil and odd values", function()
	local per = {}
	for i = 1, 37 do per[i] = 0 end
	per[1], per[4] = 15, 8
	eq(present.cargoCount(per, 0), 15, "cargo id 0 is element 1, as config.capacities")
	eq(present.cargoCount(per, 3), 8)
	eq(present.cargoCount(per, 40), nil, "no element for the cargo")
	eq(present.cargoCount({}, 0), nil, "empty table: unknown")
	eq(present.cargoCount(per, nil), nil)
	eq(present.cargoCount(12, 0), 12, "a plain number as the tealdef says")
	eq(present.cargoCount(0, 0), 0)
	eq(present.cargoCount(nil, 0), nil)
	eq(present.cargoCount(0 / 0, 0), nil)
	eq(present.cargoCount(math.huge, 0), nil)
	eq(present.cargoCount("12", 0), nil)
	eq(present.cargoCount({ "x" }, 0), nil)
	eq(present.cargoCount(userdata(), 0), nil)
	local loop = {}
	loop[1] = loop
	eq(present.cargoCount(loop, 0), nil, "a table in the element")
	local raising = setmetatable({}, { __index = function() error("no") end })
	eq(present.cargoCount(raising, 0), nil, "an index that raises")
end)

test("regression BHP-2: occupancy and average take tables, NaN and inf without an error", function()
	eq(present.occupancy({ 0, 0 }, 40), nil)
	eq(present.occupancy(20, { 40 }), nil)
	eq(present.occupancy(0 / 0, 40), nil)
	eq(present.occupancy(20, math.huge), nil)
	eq(present.occupancy(userdata(), 40), nil)
	eq(present.average({ 50, { 1 }, math.huge, -math.huge, userdata() }), 50)
	eq(present.num(3), 3)
	eq(present.num(nil), nil)
end)

-- spec 11.26 item 12: v2.html's 12 colours
test("present: building colours are the dark-ground table, four levels per use", function()
	local want = {
		R = { "#C3F8C5", "#8CE393", "#4DCC5E", "#14B03A" },
		C = { "#CEEDFF", "#98D2FE", "#6BB3FC", "#4C90FA" },
		I = { "#FEFB97", "#F2DF73", "#E6C24D", "#D9A51F" },
	}
	local function hexOf(rgb)
		return string.format("#%02X%02X%02X", math.floor(rgb[1] * 255 + 0.5), math.floor(rgb[2] * 255 + 0.5),
			math.floor(rgb[3] * 255 + 0.5))
	end
	for use, list in pairs(want) do
		for level = 1, 4 do eq(hexOf(present.buildingColor(use, level)), list[level], use .. level) end
		-- darker with the level (OKLab L falls; the sum of the channels does too)
		for level = 2, 4 do
			local a, b = present.buildingColor(use, level - 1), present.buildingColor(use, level)
			truthy(b[1] + b[2] + b[3] < a[1] + a[2] + a[3], use .. level .. " not darker")
		end
	end
	-- the edges as before the table: a level not read is 1, past 1..4 the
	-- nearest end, a use not known a home's
	eq(hexOf(present.buildingColor("R", nil)), "#C3F8C5")
	eq(hexOf(present.buildingColor("C", 0)), "#CEEDFF")
	eq(hexOf(present.buildingColor("I", 5)), "#D9A51F")
	eq(hexOf(present.buildingColor("I", 0 / 0)), "#FEFB97")
	eq(hexOf(present.buildingColor(nil, 3)), "#4DCC5E")
	eq(hexOf(present.buildingColor("X", 2)), "#8CE393")
	eq(hexOf(present.buildingColor("C", "3")), "#CEEDFF", "a string is no level")
	-- a new table each call: a caller may change it
	local a = present.buildingColor("R", 1)
	a[1] = 0
	eq(hexOf(present.buildingColor("R", 1)), "#C3F8C5")
end)

test("present: format, tr and km", function()
	eq(present.format("new {a} rebuild {b}", { a = 2, b = 0 }), "new 2 rebuild 0")
	eq(present.format("{a} {zz}", { a = 1 }), "1 {zz}")
	eq(present.format(nil, {}), "")
	-- BHP-85: no values (nil) leaves every placeholder, never "false"
	eq(present.format("記録 {n} 回", nil), "記録 {n} 回")
	eq(present.format("Recorded {n} times"), "Recorded {n} times")
	eq(present.format("{a} {b}", "junk"), "{a} {b}")
	eq(present.format("{a}", {}), "{a}")
	eq(present.format("{a}", { a = false }), "false", "a false value given is filled as before")
	eq(present.tr(function(k) return k end, "K", "fb"), "fb")
	eq(present.tr(function() return "訳" end, "K", "fb"), "訳")
	eq(present.tr(function() error("x") end, "K", "fb"), "fb")
	eq(present.tr(nil, "K"), "K")
	eq(present.km(1234), "1.2 km")
	eq(present.km(0), "")
	-- spec 11.15 (4): from 10 km on, whole km; the switch on the rounded value
	eq(present.km(9940), "9.9 km")
	eq(present.km(9960), "10 km")
	eq(present.km(10000), "10 km")
	eq(present.km(12345), "12 km")
	eq(present.km(12500), "13 km")
	eq(present.km(99400), "99 km")
	eq(present.km(9950), "10 km")
	eq(present.km(99500), "100 km")
	eq(present.km(math.huge), "")
	eq(present.km(-5), "")
	eq(present.km(0/0), "")
	eq(present.km(nil), "")
end)

test("coverage: grid and reachedOn: the same buildings as reachedBy, one grid for many stops; no point none", function()
	local b = { { entity = 1, x = 0, y = 0, cap = 1 }, { entity = 2, x = 150, y = 0, cap = 1 },
		{ entity = 3, x = 400, y = 0, cap = 1, x0 = 230, y0 = -5, x1 = 570, y1 = 5 } }
	local g = coverage.grid(b)
	for _, p in ipairs({ { x = 0, y = 0 }, { x = 300, y = 0 }, { x = 75, y = 0, areas = { { x = 0, y = 0, r = 10 }, { x = 400, y = 0, r = 10 } } } }) do
		local a, c = coverage.reachedOn(g, b, p), coverage.reachedBy(b, p)
		table.sort(a)
		table.sort(c)
		eq(table.concat(a, ","), table.concat(c, ","))
	end
	eq(#coverage.reachedOn(g, b, { x = 0 / 0, y = 0 }), 0)
	eq(#coverage.reachedOn(g, b, nil), 0)
	eq(#coverage.reachedOn(nil, b, { x = 0, y = 0 }), 0)
	eq(#coverage.reachedOn(coverage.grid(nil), {}, { x = 0, y = 0 }), 0)
end)

------------------------------------------------------------------------
-- e2e_proto: the remote probe's commands (argument checks, the hand-over
-- lists, the state answer)
------------------------------------------------------------------------
local proto = require(P .. "e2e_proto.lua")

local function errOf(name, args)
	local ok, err = proto.check(name, args)
	eq(ok, nil, "expected a refusal for " .. name)
	truthy(type(err) == "string" and #err > 0, "no reason")
	return err
end

test("proto: every command has a tag, a description and its argument specs", function()
	local reads = {}
	for name, c in pairs(proto.COMMANDS) do
		truthy(c.tag == "reads" or c.tag == "changes", name .. " tag")
		truthy(type(c.description) == "string" and #c.description > 0 and #c.description <= 500, name .. " description")
		truthy(type(c.args) == "table", name .. " args")
		truthy(name:match("^[%w_%.%-]+$") and #name <= 64, name .. " is not a name the probe takes")
		if c.tag == "reads" then reads[#reads + 1] = name end
	end
	table.sort(reads)
	eq(table.concat(reads, ","), "calibstate,coverstat,errors,fillstate,flowstate,gamebarstate,jumpshow,layoutrect,linestops,maprect,mousetrace,occ,paths,reach,result,series,state,trace,track,vanillaprobe",
		"only calibstate, coverstat, errors, fillstate, flowstate, gamebarstate, jumpshow, layoutrect, linestops, maprect, mousetrace, occ, paths, reach, result, series, state, trace, track and vanillaprobe only read")
	for _, n in ipairs({ "open", "close", "option", "click", "double", "menu", "hub", "tab", "place", "undo", "redo",
		"current", "kind", "veh", "toggle", "build", "manager", "mode", "laytrack" }) do
		truthy(proto.COMMANDS[n], "missing command " .. n)
	end
end)

test("proto: nil arguments are no arguments; missing required ones are named", function()
	local a = assert(proto.check("undo", nil))
	eq(next(a), nil)
	truthy(assert(proto.check("state", nil)))
	truthy(errOf("open", nil):find("town is missing", 1, true))
	truthy(errOf("click", {}):find("stop is missing", 1, true))
	truthy(errOf("kind", { group = 0 }):find("kind is missing", 1, true))
end)

test("proto: wrong types are refused with the argument's name", function()
	truthy(errOf("open", { town = "12" }):find("town must be", 1, true))
	errOf("open", { town = 1.5 })
	errOf("open", { town = -1 })
	errOf("open", { town = 0 / 0 })
	errOf("open", { town = true })
	errOf("open", { town = {} })
	errOf("open", { town = userdata() })
	truthy(errOf("click", { stop = 3 }):find("stop must be", 1, true))
	errOf("click", { stop = "x3" })
	errOf("click", { stop = "" })
	errOf("click", { stop = userdata() })
	errOf("option", { option = 4 })
	errOf("option", { option = "1" })
	errOf("kind", { group = 0, kind = "ring" })
	errOf("veh", { group = 0, delta = 2 })
	errOf("veh", { group = -1, delta = 1 })
	errOf("toggle", { group = 0, list = "lines" })
	errOf("menu", { stop = "n1", item = "delete" })
	errOf("result", { seq = 0 })
end)

test("proto: the arguments must be an object, and unknown keys are refused", function()
	truthy(errOf("click", "n1"):find("JSON object", 1, true))
	errOf("click", 5)
	errOf("click", userdata())
	truthy(errOf("click", { stop = "n1", stp = "n2" }):find("no argument stp", 1, true))
	truthy(errOf("undo", { x = 1 }):find("it takes: none", 1, true))
	truthy(errOf("nosuch", {}):find("no command", 1, true))
	errOf("click", { [1] = "n1" })
end)

test("proto: good arguments come back as given, whole floats as numbers", function()
	local a = assert(proto.check("open", { town = 12345.0 }))
	eq(a.town, 12345)
	a = assert(proto.check("menu", { stop = "g77", item = "exclude" }))
	eq(a.stop, "g77")
	eq(a.item, "exclude")
	a = assert(proto.check("menu", { stop = "n1" }))
	eq(a.item, nil)
	a = assert(proto.check("veh", { group = 0, delta = -1 }))
	eq(a.delta, -1)
	a = assert(proto.check("manager", { group = 2 }))
	eq(a.k, nil)
end)

test("proto: hub takes exactly one of candidate and index", function()
	truthy(assert(proto.check("hub", { candidate = 200 })))
	truthy(assert(proto.check("hub", { index = 1 })))
	truthy(errOf("hub", {}):find("exactly one", 1, true))
	errOf("hub", { candidate = 200, index = 1 })
	errOf("hub", { index = 0 })
end)

test("proto: the request list keeps the newest, oldest first, and skips junk", function()
	local d = nil
	for i = 1, proto.KEPT + 3 do d = proto.withRequest(d, { seq = 100 + i, op = "undo", args = {} }) end
	local r = proto.requests(d)
	eq(#r, proto.KEPT)
	eq(r[1].seq, 104)
	eq(r[#r].seq, 100 + proto.KEPT + 3)
	local junk = { reqs = { "x", { seq = 1.5 }, { op = "undo" }, { seq = 7, op = "undo" }, { seq = 3, op = "redo" } } }
	r = proto.requests(junk)
	eq(#r, 2)
	eq(r[1].seq, 3)
	eq(#proto.requests(nil), 0)
	eq(#proto.requests("text"), 0)
	eq(#proto.requests({ reqs = 5 }), 0)
	eq(#proto.requests(userdata()), 0)
	d = proto.withoutRequest(junk, 3)
	eq(#proto.requests(d), 1)
	eq(proto.requests(d)[1].seq, 7)
end)

test("proto: a report replaces the one of its seq, and is found by seq", function()
	local list = proto.addReport({}, { seq = 5, taken = true })
	list = proto.addReport(list, { seq = 4, changed = true })
	list = proto.addReport(list, { seq = 5, changed = false })
	eq(#list, 2)
	eq(list[1].seq, 4)
	eq(list[2].taken, nil)
	eq(proto.findReport({ reports = list }, 5).changed, false)
	eq(proto.findReport({ reports = list }, 6), nil)
	eq(proto.findReport(nil, 5), nil)
	for i = 10, 30 do list = proto.addReport(list, { seq = i }) end
	eq(#list, proto.KEPT)
end)

test("proto: a request from long ago (a loaded save) is stale; no clock means none is", function()
	eq(proto.stale({ wall = 1000 }, 1000 + proto.STALE_WALL + 1), true)
	eq(proto.stale({ wall = 1000 }, 1010), false)
	eq(proto.stale({ wall = 5000 }, 1000), true, "a clock set back")
	eq(proto.stale({ wall = 1000 }, nil), false)
	eq(proto.stale({}, 1000), false)
end)

test("proto: a test runs while the newest request is within ACTIVE seconds", function()
	local d = proto.withRequest(nil, { seq = 1, op = "undo", wall = 1000 })
	eq(proto.active(d, 1000 + proto.ACTIVE - 1), true)
	eq(proto.active(d, 1000 + proto.ACTIVE + 1), false)
	eq(proto.active(d, nil), true, "no clock: any request counts")
	eq(proto.active(nil, 1000), false)
	eq(proto.active({ reqs = {} }, 1000), false)
end)

test("proto: the window state is fresh only for UI_STALE seconds", function()
	eq(proto.uiFresh({ at = 100 }, 101), true)
	eq(proto.uiFresh({ at = 100 }, 100 + proto.UI_STALE + 0.1), false)
	eq(proto.uiFresh({ at = 500 }, 10), false, "written in an earlier run of the game")
	eq(proto.uiFresh(nil, 10), false)
	eq(proto.uiFresh({}, 10), false)
	eq(proto.uiFresh({ at = 1 }, nil), false)
end)

test("proto: a report answers its result, or its error", function()
	local r = assert(proto.answer({ seq = 3, op = "click", changed = true, message = "joined" }))
	eq(r.seq, 3)
	eq(r.command, "click")
	eq(r.changed, true)
	eq(r.message, "joined")
	eq(r.disabled, nil)
	local ok, err = proto.answer({ seq = 3, op = "click", error = "no stop n9" })
	eq(ok, nil)
	eq(err, "no stop n9")
	r = assert(proto.answer({ seq = 4, op = "undo", disabled = true }))
	eq(r.changed, false)
	eq(r.disabled, true)
end)

local function statePlan()
	local st = plan.fresh(42, 2, { { x = 0, y = 0, name = "A" }, { x = 100, y = 0, name = "B" },
		{ x = 200, y = 0, name = "C" } }, { { id = "g300", x = 50, y = 50, name = "Old", entity = 300 } },
		{ kind = "cand", id = 200 })
	-- the town's stop in no group, as one placed by hand since
	plan.stop(st, "g300").group = nil
	plan.exclude(st, "n3")
	return st
end

test("proto: state without a plan has empty lists, not nil", function()
	local marked = {}
	local s = proto.state({ town = 42, name = "Middleton", plan = nil, ui = nil,
		array = function(t) marked[t] = true; return t end })
	eq(s.plan, false)
	eq(s.windowOpen, false)
	eq(#s.groups, 0)
	truthy(marked[s.groups] and marked[s.excluded] and marked[s.lines] and marked[s.builtLines])
	eq(s.undo, 0)
end)

test("regression BHP-2: state with a table, a string or NaN as passengers does not raise", function()
	local st = statePlan()
	local g = st.groups[1]
	g.built, g.lines = plan.signature(st, g), { 700 }
	local per = {}
	for i = 1, 37 do per[i] = 0 end
	local info = { [700] = { exists = true, vehicles = {
		{ passengers = per, capacity = 40 }, { passengers = 10, capacity = 40 },
		{ passengers = "5", capacity = { 40 } }, { passengers = 0 / 0, capacity = 40 },
	} } }
	local ok, s = pcall(proto.state, { town = 42, name = "Middleton", plan = st, saved = true,
		lineInfo = function(l) return info[l] end })
	truthy(ok, tostring(s))
	eq(s.lines[1].vehicles, 4)
	eq(s.lines[1].passengers, 10)
	eq(s.lines[1].capacity, 120)
	eq(s.lines[1].occupancy, 25, "only the bus with a number counts in the average")
end)

test("proto: state of a plan: groups, excluded and loose stops, lines with occupancy", function()
	local st = statePlan()
	local g = st.groups[1]
	g.built, g.lines = plan.signature(st, g), { 700, 701 }
	local info = {
		[700] = { exists = true, vehicles = { { passengers = 20, capacity = 40 }, { passengers = 40, capacity = 40 } } },
		[701] = { exists = false, vehicles = {} },
	}
	local s = proto.state({ town = 42, name = "Middleton", plan = st, saved = true,
		lineInfo = function(l) return info[l] end })
	eq(s.plan, true)
	eq(s.planSaved, true)
	eq(s.hub.kind, "cand")
	eq(s.hub.id, 200)
	eq(s.option, 2)
	eq(s.options, nil, "the 3 options come from the window only")
	eq(#s.groups, 1)
	eq(s.groups[1].status, "built")
	eq(table.concat(s.groups[1].stops, ","), "n1,n2")
	eq(s.groups[1].veh, plan.DEFAULT_VEH)
	eq(s.groups[1].current, true)
	eq(table.concat(s.excluded, ","), "n3")
	eq(table.concat(s.loose, ","), "g300")
	eq(table.concat(s.builtLines, ","), "700,701")
	eq(s.lines[1].vehicles, 2)
	eq(s.lines[1].passengers, 60)
	eq(s.lines[1].capacity, 80)
	eq(s.lines[1].occupancy, 75)
	eq(s.lines[2].exists, false)
	eq(s.lines[2].occupancy, nil)
	eq(s.toBuild.new, 0)
	eq(#s.stops, 4)
	-- the lines tab's yellow row and the stops tab's button
	eq(table.concat(s.unsorted, ","), "g300")
	eq(table.concat(s.toPlace, ","), "n1,n2")
	eq(s.tab, nil, "the tab comes from the window only")
	-- the window's count (model.unsorted: no line of the player stops
	-- there) wins over the plan's own
	local w = proto.state({ town = 42, name = "Middleton", plan = st, ui = { town = 42, unsorted = {} },
		lineInfo = function(l) return info[l] end })
	eq(#w.unsorted, 0)
end)

test("proto: state's lines carry the line's name in the game; none when empty or not read", function()
	local st = statePlan()
	local g = st.groups[1]
	g.built, g.lines = plan.signature(st, g), { 700, 701, 702, 703 }
	local info = {
		[700] = { exists = true, vehicles = {}, name = "Middleton Group 1 CW" },
		[701] = { exists = true, vehicles = {}, name = "" },
		[702] = { exists = true, vehicles = {} },
		[703] = { exists = false, vehicles = {} },
	}
	local s = proto.state({ town = 42, name = "Middleton", plan = st, saved = true,
		lineInfo = function(l) return info[l] end })
	eq(s.lines[1].name, "Middleton Group 1 CW")
	eq(s.lines[2].name, nil, "empty")
	eq(s.lines[3].name, nil, "not read")
	eq(s.lines[4].name, nil, "gone")
end)

test("proto: zoom takes whole steps from -20 to 20, not 0; its answer has the zoom and the buildings drawn", function()
	truthy(proto.COMMANDS.zoom, "no zoom command")
	eq(proto.COMMANDS.zoom.tag, "changes")
	eq(proto.COMMANDS.zoom.planner, true)
	eq(proto.check("zoom", { steps = 3 }).steps, 3)
	eq(proto.check("zoom", { steps = -20 }).steps, -20)
	for _, bad in ipairs({ 0, 21, -21, 0.5, "2", true }) do
		eq(proto.check("zoom", { steps = bad }), nil, "steps " .. tostring(bad))
	end
	eq(proto.check("zoom", {}), nil, "steps is required")
	eq(proto.check("zoom", { steps = 1, dx = 2 }), nil)
	local a = proto.answer({ seq = 4, op = "zoom", changed = true, zoom = 1.69,
		buildings = { covered = 380, inView = 400, cellPx = 8 } })
	eq(a.changed, true)
	eq(a.zoom, 1.69)
	eq(a.buildings.covered, 380)
	eq(a.buildings.inView, 400)
	eq(a.buildings.cellPx, 8)
	-- no draw stats yet: the fields are nil, not an error
	a = proto.answer({ seq = 5, op = "zoom", changed = false, zoom = 8 })
	eq(a.changed, false)
	eq(a.buildings.covered, nil)
	-- another command does not get them
	eq(proto.answer({ seq = 6, op = "undo", zoom = 2 }).zoom, nil)
end)

test("proto: the window's state adds the options, Undo, the message, the menu and the route", function()
	local st = statePlan()
	plan.newGroupFrom(st, "n2")
	local ui = { open = true, town = 42, current = 0, options = { { target = 0.6, count = 3, share = 0.61 },
		{ target = 0.8, count = 5, share = 0.82 }, { target = 0.95, count = 9, share = 0.95 } },
		undo = 2, redo = 1, undoLabel = "x", message = "hello", busy = true, hubName = "Station",
		menu = { stop = "n1", items = { "exclude", "close" } }, openStops = { 1 }, openVeh = {},
		routes = { ["0"] = { "n1" }, ["1"] = { "n2" } } }
	local s = proto.state({ town = 42, plan = st, ui = ui })
	eq(s.windowOpen, true)
	eq(s.current, 0, "the window's current group, not the saved one")
	eq(#s.options, 3)
	eq(s.options[2].stops, 5)
	eq(s.options[2].chosen, true)
	eq(s.undo, 2)
	eq(s.redo, 1)
	eq(s.message, "hello")
	eq(s.busy, true)
	eq(s.hub.name, "Station")
	eq(s.menu.stop, "n1")
	eq(#s.menu.items, 2)
	eq(s.groups[2].stopsOpen, true)
	eq(s.groups[1].stopsOpen, false)
	eq(s.groups[2].route[1], "n2")
	-- (the first group too: out-and-back with the one stop left, spec 11.86)
	eq(s.toBuild.new, 2)
	local w = proto.state({ town = 42, plan = st, ui = { open = true, town = 42, tab = "lines", gone = 2 } })
	eq(w.tab, "lines")
	eq(w.gone, 2)
end)

test("proto: state survives a plan with a cycle and stray userdata", function()
	local st = statePlan()
	st.stops[1].self = st.stops[1]
	st.stops[2].handle = userdata()
	st.self = st
	local s = proto.state({ town = 42, plan = st })
	eq(#s.stops, 4)
	eq(s.stops[1].self, nil)
end)

------------------------------------------------------------------------
-- open's parts and the errors command (BHP-1)
------------------------------------------------------------------------
test("proto: open takes parts, one of the listed values; omitted is fine", function()
	for _, v in ipairs({ "window", "list", "map-empty", "map", "markers", "all" }) do
		local a = assert(proto.check("open", { town = 1, parts = v }))
		eq(a.parts, v)
	end
	local a = assert(proto.check("open", { town = 1 }))
	eq(a.parts, nil)
	for _, bad in ipairs({ "everything", "", 3, true, {} }) do
		local err = errOf("open", { town = 1, parts = bad })
		truthy(err:find("parts must be one of window", 1, true), err)
	end
	-- parts only belongs to open
	truthy(errOf("click", { stop = "n1", parts = "all" }):find("takes no argument parts", 1, true))
end)

test("proto: errors only reads and takes no arguments", function()
	eq(proto.COMMANDS.errors.tag, "reads")
	truthy(proto.check("errors", nil))
	truthy(proto.check("errors", {}))
	truthy(errOf("errors", { n = 3 }):find("takes no argument n", 1, true))
end)

local diag = require "hummer_bus_hub_planner::/gui/bus_hub_planner/diag.lua"

-- a fresh diag with a clock and a save data of its own
local function freshDiag()
	local data, writes, wall = {}, 0, 1000
	diag.env.getData = function(k) return data[k] end
	diag.env.setData = function(k, v)
		writes = writes + 1
		data[k] = v
		return true
	end
	diag.env.wallTime = function() return wall end
	diag.reset()
	return {
		data = data,
		writes = function() return writes end,
		tick = function(n) wall = wall + (n or 1) end,
	}
end

test("diag: nothing is written with nothing new; a failure with the remote probe at once", function()
	local d = freshDiag()
	diag.setActive(false, true)
	eq(diag.flush(), false)
	eq(d.writes(), 0)
	diag.error("render X", "x.lua:1: boom")
	eq(diag.flush(), true)
	eq(d.writes(), 1)
	eq(diag.flush(), false, "written again with nothing new")
	eq(d.writes(), 1)
	local r = diag.read(d.data[diag.KEY])
	eq(#r.errors, 1)
	eq(r.errors[1].where, "render X")
	eq(r.errors[1].error, "x.lua:1: boom")
	eq(r.errors[1].level, "error")
	eq(r.errors[1].count, 1)
	eq(r.errors[1].key, nil, "the inner key was written")
end)

-- the logging policy: on a
-- failure and at the end of a build only, the newest 50, in the player's game
-- (no remote probe) too
test("regression: with no remote probe a failure is written (only a new one; the rest at the build's end), the newest 50", function()
	local d = freshDiag()
	diag.setActive(false, false)
	-- a mark alone (loading ui.lua) is not written
	diag.mark("ui: load start", nil, true)
	eq(diag.flush(), false)
	eq(d.writes(), 0)
	-- a failure: written at once
	diag.error("render X", "x.lua:1: boom")
	eq(diag.flush(), true)
	eq(d.writes(), 1)
	-- the same failure in every frame: never written alone, also past REPEAT_GAP
	for _ = 1, 10 do
		diag.error("render X", "x.lua:1: boom")
		d.tick(diag.REPEAT_GAP)
		eq(diag.flush(), false)
	end
	eq(d.writes(), 1)
	-- the end of a build: what came since (the count)
	eq(diag.flush("build"), true)
	eq(d.writes(), 2)
	eq(diag.read(d.data[diag.KEY]).errors[1].count, 11)
	eq(diag.flush("build"), false, "nothing new at the next build's end")
	-- a warn (read.log's): its detail, no traceback
	diag.warn("build:assign", "getBestLineAssignment failed: no line", { what = "getBestLineAssignment", line = 7,
		got = "no line" })
	eq(diag.flush(), true)
	local r = diag.read(d.data[diag.KEY])
	local w = r.errors[#r.errors]
	eq(w.level, "warn")
	eq(w.where, "build:assign")
	eq(w.detail, "got=no line line=7 what=getBestLineAssignment")
	-- a map of counts (the streets' reasons) as k:v
	eq(diag.detailOf({ why = { Collision = 3, proposal = 1 }, n = 4 }), "n=4 why={Collision:3,proposal:1}")
	eq(w.traceback, nil)
	-- the newest 50
	eq(diag.ERRORS_KEPT, 50)
	for i = 1, 60 do diag.warn("k" .. i, "failed " .. i) end
	eq(diag.flush(), true)
	r = diag.read(d.data[diag.KEY])
	eq(#r.errors, 50)
	eq(r.errors[1].where, "k11")
	eq(r.errors[50].where, "k60")
end)

test("regression: guard's lines are counted in the save data: a UI reload (a new Lua state) does not start MAX_LOGS again", function()
	local guard = require "hummer_bus_hub_planner::/gui/bus_hub_planner/guard.lua"
	local d = freshDiag()
	local app = 100
	local savedApp = diag.env.appTime
	diag.env.appTime = function() return app end
	local lines = {}
	local savedEmit = guard.env.emit
	guard.env.emit = function(line) lines[#lines + 1] = line end
	local ok, err = pcall(function()
		guard.call("render A", function() error("same") end)
		for i = 1, guard.MAX_LOGS + 5 do guard.call("render " .. i, function() error("e") end) end
		eq(#lines, guard.MAX_LOGS)
		truthy(lines[1]:find("^%[BHP%] error render A failed: "), lines[1])
		diag.flush()
		-- the UI reloads: a new Lua state (diag's lists and guard's count
		-- in memory gone); the bridge's first poll loads what was written
		diag.reset()
		diag.load()
		guard.call("render new", function() error("new") end)
		eq(#lines, guard.MAX_LOGS, "printed again after the reload")
		-- under the cap, the same error after a reload is not printed again
		d.data[diag.KEY].logs.count = 1
		d.data[diag.KEY].logs.keys = { "render A\0" .. "x" }
		diag.reset()
		diag.load()
		guard.call("render A", function() error("x", 0) end)
		eq(#lines, guard.MAX_LOGS, "the same error printed again after a reload")
		guard.call("render B", function() error("y", 0) end)
		eq(#lines, guard.MAX_LOGS + 1, "another error under the cap")
		-- another run of the game (the application's clock went back): a new count
		diag.flush()
		d.data[diag.KEY].logs.count = guard.MAX_LOGS
		diag.reset()
		app = 5
		diag.load()
		guard.call("render C", function() error("z", 0) end)
		eq(#lines, guard.MAX_LOGS + 2, "the count of another run kept")
	end)
	guard.env.emit = savedEmit
	diag.env.appTime = savedApp
	diag.reset()
	truthy(ok, tostring(err))
end)

test("diag: errors keep where, the first line and the traceback; the same one counts up", function()
	local d = freshDiag()
	diag.setActive(false, true)
	local tb = "x.lua:1: boom\nstack traceback:\n\tx.lua:1: in f"
	diag.error("render X", tb)
	d.tick()
	diag.error("render X", tb)
	diag.error("render Y", tb)
	diag.flush()
	local r = diag.read(d.data[diag.KEY])
	eq(#r.errors, 2)
	eq(r.errors[1].count, 2)
	eq(r.errors[1].at, 1000)
	eq(r.errors[1].last, 1001)
	eq(r.errors[1].error, "x.lua:1: boom")
	truthy(r.errors[1].traceback:find("stack traceback", 1, true))
	-- the newest ERRORS_KEPT, a long text cut
	for i = 1, diag.ERRORS_KEPT + 3 do diag.error("p" .. i, string.rep("e", 1000)) end
	diag.flush()
	r = diag.read(d.data[diag.KEY])
	eq(#r.errors, diag.ERRORS_KEPT)
	eq(r.errors[#r.errors].where, "p" .. (diag.ERRORS_KEPT + 3))
	truthy(#r.errors[1].error <= diag.TEXT_MAX)
	truthy(#r.errors[1].traceback <= diag.TRACE_MAX)
	-- nil and odd values do not raise
	diag.error(nil, nil)
	diag.error({}, 12)
	truthy(diag.flush())
end)

test("diag: marks only while a test runs; the same step counts up, the last is kept", function()
	local d = freshDiag()
	eq(diag.mark("open: start"), nil, "a mark without a test")
	diag.setActive(true, true)
	diag.setContext("open 1 town 42 parts all")
	diag.mark("open: start", "town 42")
	diag.mark("body BhpWindow start")
	diag.mark("body BhpWindow start")
	diag.mark("body BhpWindow end")
	diag.flush()
	local r = diag.read(d.data[diag.KEY])
	eq(#r.marks, 3)
	eq(r.marks[1].detail, "town 42")
	eq(r.marks[1].context, "open 1 town 42 parts all")
	eq(r.marks[2].count, 2)
	eq(r.last.name, "body BhpWindow end")
	-- another open: the same names again, as new entries
	diag.setContext("open 2 town 42 parts list")
	diag.mark("body BhpWindow start")
	diag.flush()
	r = diag.read(d.data[diag.KEY])
	eq(#r.marks, 4)
	eq(r.last.context, "open 2 town 42 parts list")
	-- at most MARKS_KEPT
	for i = 1, diag.MARKS_KEPT + 5 do diag.mark("m" .. i) end
	diag.flush()
	eq(#diag.read(d.data[diag.KEY]).marks, diag.MARKS_KEPT)
	-- the test ended: no more marks
	diag.setActive(false, true)
	eq(diag.mark("late"), nil)
end)

test("diag: repeats are written at most every REPEAT_GAP seconds, a new entry at once", function()
	local d = freshDiag()
	diag.setActive(true, true)
	diag.mark("body A start")
	diag.mark("body A end")
	eq(diag.flush(), true)
	eq(d.writes(), 1)
	-- a redraw: the same two marks again, then again
	for _ = 1, 5 do
		diag.mark("body A start")
		diag.mark("body A end")
		eq(diag.flush(), false, "a repeat written within REPEAT_GAP")
	end
	-- a new error: at once
	diag.error("render A", "boom")
	eq(diag.flush(), true)
	eq(d.writes(), 2)
	diag.error("render A", "boom")
	eq(diag.flush(), false)
	d.tick(diag.REPEAT_GAP)
	eq(diag.flush(), true, "the repeats never written")
	local r = diag.read(d.data[diag.KEY])
	eq(r.marks[1].count, 6)
	eq(r.errors[1].count, 2)
	-- a new mark: at once
	diag.mark("body B start")
	eq(diag.flush(), true)
	eq(d.writes(), 4)
end)

test("diag: a mark with always is kept before any poll (loading ui.lua)", function()
	local d = freshDiag()
	eq(diag.mark("x"), nil)
	truthy(diag.mark("ui: load start", nil, true))
	diag.setActive(false, true)
	diag.flush()
	eq(diag.read(d.data[diag.KEY]).marks[1].name, "ui: load start")
end)

test("diag: after a UI reload (a new Lua state) the earlier state's entries stay first", function()
	local d = freshDiag()
	diag.setActive(true, true)
	diag.mark("open: window pushed")
	diag.error("render BhpPlanner", "boom")
	diag.flush()
	local firstBoot = diag.boot()
	-- the reload: a new state, nothing in memory
	diag.reset()
	truthy(diag.boot() ~= firstBoot, "the same boot id")
	diag.setActive(true, true)
	diag.mark("ui: load start")
	diag.flush()
	local r = diag.read(d.data[diag.KEY])
	eq(#r.marks, 2)
	eq(r.marks[1].name, "open: window pushed")
	eq(r.marks[1].boot, firstBoot)
	eq(r.marks[2].boot, diag.boot())
	eq(#r.errors, 1)
	eq(#r.boots, 2)
	eq(r.boots[2], diag.boot())
	eq(d.data[diag.KEY].boot, diag.boot())
end)

test("diag: read takes nil, junk, a cycle and stray userdata", function()
	local r = diag.read(nil)
	eq(#r.errors, 0) eq(#r.marks, 0) eq(#r.boots, 0) eq(r.last, nil)
	r = diag.read("x")
	eq(#r.errors, 0)
	local cyc = { errors = { { n = 1, boot = "b", where = "w", error = "e" }, "junk", { n = "x" } } }
	cyc.errors[1].self = cyc
	cyc.marks = cyc
	cyc.boots = { "b", 3, newproxy and newproxy() or {} }
	r = diag.read(cyc)
	eq(#r.errors, 1)
	eq(r.errors[1].count, 1)
	eq(r.errors[1].self, nil)
	eq(#r.boots, 1)
	-- a save data entry that raises on access
	local bad = setmetatable({}, { __index = function() error("restricted") end })
	r = diag.read(bad)
	eq(#r.errors, 0)
	-- a first flush over junk keeps working
	local d = freshDiag()
	d.data[diag.KEY] = bad
	diag.setActive(true, true)
	diag.mark("a")
	truthy(diag.flush())
	eq(#diag.read(d.data[diag.KEY]).marks, 1)
end)

------------------------------------------------------------------------
-- roads: the street graph and the ways on it
------------------------------------------------------------------------
-- loaded in pcall: without the module each test fails on its own
local okRoads, roads = pcall(require, P .. "roads.lua")
if not okRoads then
	local why = roads
	roads = setmetatable({}, { __index = function() error("roads.lua: " .. tostring(why), 2) end })
end

-- a street grid of n x n blocks, spacing apart; node id = i * 1000 + j
local function streetGrid(n, spacing, over)
	local edges, id = {}, 0
	local function nid(i, j) return i * 1000 + j end
	for i = 0, n do
		for j = 0, n do
			if i < n then
				id = id + 1
				edges[#edges + 1] = { id = id, node0 = nid(i, j), node1 = nid(i + 1, j), x0 = i * spacing, y0 = j * spacing,
					x1 = (i + 1) * spacing, y1 = j * spacing }
			end
			if j < n then
				id = id + 1
				edges[#edges + 1] = { id = id, node0 = nid(i, j), node1 = nid(i, j + 1), x0 = i * spacing, y0 = j * spacing,
					x1 = i * spacing, y1 = (j + 1) * spacing }
			end
		end
	end
	for _, e in ipairs(edges) do
		if over then over(e) end
	end
	return edges
end

test("roads: the shortest way on a grid goes along the streets, with its points", function()
	local g = roads.graph(streetGrid(4, 100))
	local a = roads.snap(g, 0, 0)
	local b = roads.snap(g, 300, 200)
	local w = roads.ways(g, a, { b })[1]
	truthy(w, "a way")
	near(w.d, 500, 1e-6, "manhattan distance on the grid")
	truthy(#w.points >= 3, "the way has its corners")
	near(w.points[1].x, 0)
	near(w.points[#w.points].x, 300)
	near(w.points[#w.points].y, 200)
	-- each step of the way is along a street (x or y stays)
	for i = 1, #w.points - 1 do
		local p, q = w.points[i], w.points[i + 1]
		truthy(p.x == q.x or p.y == q.y, "a step across a block")
	end
end)

test("roads: a point between two nodes is tied to its street; same street, no detour", function()
	local g = roads.graph(streetGrid(2, 100))
	local a = roads.snap(g, 30, 4)
	near(a.y, 0)
	near(a.x, 30)
	near(a.d, 4)
	local b = roads.snap(g, 80, -3)
	local w = roads.ways(g, a, { b })[1]
	near(w.d, 50, 1e-6)
	eq(#w.points, 2)
end)

test("roads: one-way streets are kept to, the way round is longer", function()
	-- the bottom row (y = 0) runs only to the east (node0 -> node1)
	local g = roads.graph(streetGrid(3, 100, function(e) if e.y0 == 0 and e.y1 == 0 then e.dir = 1 end end))
	local east = roads.ways(g, roads.snap(g, 0, 0), { roads.snap(g, 300, 0) })[1]
	near(east.d, 300, 1e-6)
	local west = roads.ways(g, roads.snap(g, 300, 0), { roads.snap(g, 0, 0) })[1]
	near(west.d, 500, 1e-6, "up, along y = 100 and down")
	-- dir -1 the other way round
	local g2 = roads.graph(streetGrid(3, 100, function(e) if e.y0 == 0 and e.y1 == 0 then e.dir = -1 end end))
	near(roads.ways(g2, roads.snap(g2, 300, 0), { roads.snap(g2, 0, 0) })[1].d, 300, 1e-6)
	-- on the same one-way street, backwards is not straight
	local a, b = roads.snap(g, 150, 0), roads.snap(g, 120, 0)
	truthy(roads.ways(g, a, { b })[1].d > 30, "no going back along a one-way street")
end)

test("roads: no way between parts that do not touch; footpaths left out", function()
	local edges = streetGrid(1, 100)
	edges[#edges + 1] = { id = 99, node0 = 7001, node1 = 7002, x0 = 1000, y0 = 0, x1 = 1100, y1 = 0 }
	edges[#edges + 1] = { id = 98, node0 = 0, node1 = 7001, x0 = 0, y0 = 0, x1 = 1000, y1 = 0, road = false }
	local g = roads.graph(edges)
	local w = roads.ways(g, roads.snap(g, 0, 50), { roads.snap(g, 1050, 0), roads.snap(g, 100, 50) })
	eq(w[1], false, "the far street is not reached (the footpath does not count)")
	truthy(w[2], "the near one is")
	-- nothing near enough: no snap, no way
	eq(roads.snap(g, 500, 500), nil)
	eq(roads.ways(g, nil, { roads.snap(g, 0, 0) })[1], false)
end)

test("roads: nil, empty, userdata and broken edges make an empty graph, not an error", function()
	for _, input in ipairs({ nil, {}, { userdata() }, { { node0 = 1, node1 = 2, x0 = 0 / 0, y0 = 0, x1 = 1, y1 = 1 } },
		{ { node0 = userdata(), node1 = 2, x0 = 0, y0 = 0, x1 = 1, y1 = 1 } }, { { node0 = 1, node1 = 1, x0 = 0, y0 = 0, x1 = 1, y1 = 1 } } }) do
		local g = roads.graph(input)
		eq(#g.edges, 0)
		eq(roads.snap(g, 0, 0), nil)
	end
	eq(roads.snap(nil, 0, 0), nil)
	eq(roads.snap(roads.graph(streetGrid(1, 100)), 0 / 0, 0), nil)
end)

test("roads: a ring of streets terminates and finds the short side", function()
	local edges = {}
	for i = 0, 7 do
		local a, b = i * math.pi / 4, (i + 1) * math.pi / 4
		edges[#edges + 1] = { id = i, node0 = i, node1 = (i + 1) % 8, x0 = math.cos(a) * 100, y0 = math.sin(a) * 100,
			x1 = math.cos(b) * 100, y1 = math.sin(b) * 100 }
	end
	local g = roads.graph(edges)
	local w = roads.ways(g, roads.snap(g, 100, 0), { roads.snap(g, math.cos(3 * math.pi / 4) * 100, math.sin(3 * math.pi / 4) * 100) })[1]
	local side = math.sqrt((edges[1].x1 - edges[1].x0) ^ 2 + (edges[1].y1 - edges[1].y0) ^ 2)
	near(w.d, 3 * side, 1e-6, "three sides, not five")
end)

test("roads: the router keeps what it found and searches once per point", function()
	local r = roads.router(roads.graph(streetGrid(4, 100)))
	local pts = { { x = 0, y = 0 }, { x = 200, y = 0 }, { x = 400, y = 400 } }
	r.prepare(pts)
	eq(r.searches, 3)
	r.prepare(pts)
	eq(r.searches, 3, "nothing new to search")
	near(r.way(pts[1], pts[3]).d, 800, 1e-6)
	eq(r.searches, 3)
	eq(r.way(pts[1], pts[1]).d, 0)
	eq(r.way(pts[1], { x = 5000, y = 5000 }), false, "a point off the roads")
	-- a hub away from its street is tied with a larger reach
	eq(r.way(pts[1], { x = 250, y = 150, snap = 40 }), false, "50 m from the streets, beyond 40")
	truthy(r.way(pts[1], { x = 250, y = 150, snap = 60 }), "50 m from a street, within 60")
end)

test("roads: a few thousand streets: ways for a group in well under a second", function()
	local g = roads.graph(streetGrid(40, 50))
	truthy(#g.edges > 3000, "edges " .. #g.edges)
	local r = roads.router(g)
	local pts = {}
	for i = 1, 12 do pts[i] = { x = (i * 137) % 2000, y = (i * 271) % 2000 } end
	local t0 = os.clock()
	r.prepare(pts)
	truthy(os.clock() - t0 < 0.2, "took " .. (os.clock() - t0) .. " s")
	eq(r.searches, 12)
end)

------------------------------------------------------------------------
-- route with road legs
------------------------------------------------------------------------

test("route: roundLength takes the legs given, back to the hub; straight legs are route.length", function()
	local hub = { id = "h", x = 0, y = 0 }
	local a, b = { id = "a", x = 100, y = 0 }, { id = "b", x = 200, y = 0 }
	near(route.roundLength("p2p", hub, { a, b }), route.length("p2p", hub, { a, b }), 1e-9)
	near(route.roundLength("loop", hub, { a, b }), route.length("loop", hub, { a, b }), 1e-9)
	local legs = {}
	near(route.roundLength("p2p", hub, { a, b }, function(x, y) legs[#legs + 1] = x.id .. y.id; return 10 end), 40)
	eq(table.concat(legs, " "), "ha ab ba ah")
	eq(route.roundLength("loop", hub, {}), 0)
	eq(route.roundLength("loop", hub, nil), 0)
end)

------------------------------------------------------------------------
-- the hand order of a group's stops
------------------------------------------------------------------------

local function orderOf(s, gid)
	local out = {}
	for _, x in ipairs(plan.handOrder(s, plan.group(s, gid)) or {}) do out[#out + 1] = x.id end
	return table.concat(out, ",")
end

test("plan: moving a stop up and down makes a hand order; the ends do not move further", function()
	local s = sample()
	local g = plan.group(s, 0)
	eq(plan.handOrder(s, g), nil, "automatic at first")
	local shown = { "n1", "n2", "n3", "n4" }
	truthy(plan.moveStop(s, 0, shown, "n3", -1))
	eq(orderOf(s, 0), "n1,n3,n2,n4")
	eq(plan.moveStop(s, 0, { "n1", "n3", "n2", "n4" }, "n1", -1), false, "the first cannot go up")
	eq(plan.moveStop(s, 0, { "n1", "n3", "n2", "n4" }, "n4", 1), false, "the last cannot go down")
	eq(plan.moveStop(s, 0, { "n1", "n3", "n2", "n4" }, "g900", 1), false, "a stop of no group")
	eq(plan.moveStop(s, 0, { "n1" }, "n1", 2), false, "only one step")
	eq(plan.moveStop(s, 0, nil, "n1", 1), false)
	eq(plan.moveStop(s, 99, shown, "n1", 1), false, "no group 99")
	truthy(plan.moveStop(s, 0, { "n1", "n3", "n2", "n4" }, "n1", 1))
	eq(orderOf(s, 0), "n3,n1,n2,n4")
	truthy(plan.autoOrder(s, 0))
	eq(plan.handOrder(s, g), nil)
	eq(plan.autoOrder(s, 0), false, "already automatic")
end)

test("plan: a hand order keeps its order when stops come and go; the hub is never in it", function()
	local s = sample()
	plan.moveStop(s, 0, { "n1", "n2", "n3", "n4" }, "n4", -1)
	eq(orderOf(s, 0), "n1,n2,n4,n3")
	plan.join(s, "g900")
	eq(orderOf(s, 0), "n1,n2,n4,n3,g900", "a new stop goes to the end")
	plan.exclude(s, "n2")
	eq(orderOf(s, 0), "n1,n4,n3,g900", "an excluded stop drops out of the lines")
	eq(table.concat(plan.group(s, 0).order, ","), "n1,n2,n4,n3,g900", "and keeps its place, unseen (spec 11.13)")
	plan.restore(s, "n2")
	eq(orderOf(s, 0), "n1,n2,n4,n3,g900", "put back, it comes back at its place (spec 11.13)")
	-- one that leaves the group goes, and comes back at the end
	plan.newGroupFrom(s, "n2")
	plan.setCurrent(s, 0)
	eq(orderOf(s, 0), "n1,n4,n3,g900", "a stop gone to another group drops out")
	plan.join(s, "n2")
	eq(orderOf(s, 0), "n1,n4,n3,g900,n2", "and joins again at the end")
	plan.setHub(s, { kind = "stop", id = "n4" })
	eq(orderOf(s, 0), "n1,n3,g900,n2", "the hub stop leaves the lines")
	eq(table.concat(plan.group(s, 0).order, ","), "n1,n4,n3,g900,n2", "its place kept, unseen")
	-- every stop gone from the group's lines: the hub stop's place is left,
	-- then no hand order
	for _, id in ipairs({ "n1", "n3", "g900", "n2" }) do plan.newGroupFrom(s, id) end
	eq(table.concat(plan.group(s, 0).order, ","), "n4")
	plan.setHub(s, { kind = "cand", id = 900 })
	plan.setCurrent(s, 0)
	truthy(plan.leave(s, "n4"))
	eq(plan.group(s, 0).order, nil, "an empty hand order is the automatic one")
end)

test("plan: a hand order is in the signature, the automatic one is not", function()
	local s = sample()
	local g = plan.group(s, 0)
	plan.markBuilt(s, { [0] = { lines = { 11, 12 } } })
	eq(plan.status(s, g), "built")
	plan.moveStop(s, 0, { "n1", "n2", "n3", "n4" }, "n2", 1)
	eq(plan.status(s, g), "changed", "a new order is a change to build")
	local _, rebuild = plan.buildCounts(s)
	eq(rebuild, 1)
	plan.markBuilt(s, { [0] = { lines = { 11, 12 } } })
	eq(plan.status(s, g), "built")
	plan.moveStop(s, 0, { "n1", "n3", "n2", "n4" }, "n3", -1)
	eq(plan.status(s, g), "changed")
	plan.moveStop(s, 0, { "n3", "n1", "n2", "n4" }, "n3", 1)
	eq(plan.status(s, g), "built", "back to the order built")
	plan.autoOrder(s, 0)
	eq(plan.status(s, g), "changed", "the automatic order may differ from the hand one built")
end)

-- spec 3.6: the order row names a read (or built) order the game's while
-- the stops both have keep their places
local function readGroup()
	local s = sample()
	local g = plan.group(s, 0)
	-- as model.readGroups leaves a group read from the game's line
	for _, x in ipairs(s.stops) do x.phys = true end
	g.order = { "n1", "n2", "n3", "n4" }
	g.builtOrder = { "n1", "n2", "n3", "n4" }
	g.built = plan.signature(s, g)
	return s, g
end

test("plan.orderKind: a read order is the game's; a move makes it hand, moving back or Undo the game's again", function()
	local s, g = readGroup()
	eq(plan.orderKind(s, g), "game")
	local h = plan.history()
	truthy(plan.commit(h, s, "move", function(st) return plan.moveStop(st, 0, { "n1", "n2", "n3", "n4" }, "n2", 1) end))
	g = plan.group(s, 0)
	eq(orderOf(s, 0), "n1,n3,n2,n4")
	eq(plan.orderKind(s, g), "hand")
	eq(plan.undo(h, s), "move")
	eq(plan.orderKind(s, plan.group(s, 0)), "game", "Undo")
	-- down, then up again: the same order, so the game's
	truthy(plan.moveStop(s, 0, { "n1", "n2", "n3", "n4" }, "n2", 1))
	eq(plan.orderKind(s, plan.group(s, 0)), "hand")
	truthy(plan.moveStop(s, 0, { "n1", "n3", "n2", "n4" }, "n2", -1))
	eq(orderOf(s, 0), "n1,n2,n3,n4")
	eq(plan.orderKind(s, plan.group(s, 0)), "game", "moved back")
	-- the automatic order: no row
	truthy(plan.autoOrder(s, 0))
	eq(plan.orderKind(s, plan.group(s, 0)), "auto")
end)

-- plan.join with placeOf given for the change (model.act's)
local function joinAt(s, id, place)
	s.placeOf = place
	local r = plan.join(s, id)
	s.placeOf = nil
	return r
end

-- as the window's place (model.act's placeOf): by the straight line from a
-- hub at 0, 0; asked: the groups it was asked for
local function placeBy(hub, asked, dist)
	return function(g, others, s)
		asked[#asked + 1] = g.id
		return (route.insertEval(g.kind, hub, others, s, dist, g.noHub))
	end
end

test("plan.join BHP-115: a stop joined to the game's order goes where it adds least, the line's stops in their order, still the game's; one left and joined again too; one excluded at its kept place", function()
	local hub, asked = { x = 0, y = 0 }, {}
	local place = placeBy(hub, asked)
	-- A 100,0  B 200,0  C 0,100  D 0,200, then back to the hub: Old at
	-- -100,0 is by the hub, between D and it
	local s, g = readGroup()
	plan.setKind(s, 0, "loop1")
	truthy(joinAt(s, "g900", place))
	eq(orderOf(s, 0), "n1,n2,n3,n4,g900", "between the last stop and the hub")
	eq(plan.orderKind(s, g), "game", "a stop joined")
	-- beside the way from A to B: between them, not at the end
	s, g = readGroup()
	plan.setKind(s, 0, "loop1")
	plan.stop(s, "g900").x, plan.stop(s, "g900").y = 150, 5
	truthy(joinAt(s, "g900", place))
	eq(orderOf(s, 0), "n1,g900,n2,n3,n4", "between A and B")
	eq(plan.orderKind(s, g), "game", "the line's own stops in their order")
	eq(table.concat(g.builtOrder, ","), "n1,n2,n3,n4")
	eq(#asked, 2)
	-- a stop left
	s, g = readGroup()
	plan.exclude(s, "n2")
	eq(orderOf(s, 0), "n1,n3,n4")
	eq(plan.orderKind(s, g), "game", "a stop left")
	-- a new stop beside the excluded one's place, then both
	plan.stop(s, "g900").x = 90
	truthy(joinAt(s, "g900", place))
	eq(table.concat(g.order, ","), "g900,n1,n2,n3,n4", "the excluded stop keeps its place, unseen")
	truthy(joinAt(s, "n2", place))
	eq(orderOf(s, 0), "g900,n1,n2,n3,n4", "put back by the join: at its place (spec 11.13)")
	eq(#asked, 3, "not asked for a stop that has its place")
	plan.exclude(s, "n2")
	plan.restore(s, "n2")
	eq(orderOf(s, 0), "g900,n1,n2,n3,n4")
	eq(plan.orderKind(s, g), "game", "excluded and put back: the game's order again")
	-- one that left for another group and joined again: as any new stop.
	-- B is as near on the way out after A: the line as it was
	s, g = readGroup()
	plan.setKind(s, 0, "loop1")
	plan.newGroupFrom(s, "n2")
	plan.setCurrent(s, 0)
	truthy(joinAt(s, "n2", place))
	eq(orderOf(s, 0), "n1,n2,n3,n4", "where it adds least")
	eq(plan.orderKind(s, g), "game", "back where the line had it")
	-- one the line had at a dear place comes back at the cheap one: the
	-- planner's place, no move of the player's, so the next one too is put
	-- where it adds least
	s, g = readGroup()
	g.order, g.builtOrder = { "n1", "n3", "n4", "n2" }, { "n1", "n3", "n4", "n2" }
	plan.setKind(s, 0, "loop1")
	plan.newGroupFrom(s, "n2")
	plan.setCurrent(s, 0)
	truthy(joinAt(s, "n2", place))
	truthy(orderOf(s, 0) ~= "n1,n3,n4,n2", orderOf(s, 0))
	eq(plan.orderKind(s, g), "hand", "another order than the line's")
	eq(plan.inserts(s, g), true, "but the player moved none")
	local n = #asked
	truthy(joinAt(s, "g900", place))
	eq(#asked, n + 1, "asked where, not put at the end")
	-- the same read back from the window's form (the e2e's state)
	local back = codec.fromSaved(codec.toSaved(s, { window = true }))
	eq(plan.inserts(back, plan.group(back, 0)), true, "read back")
	-- moved by the player since: theirs
	local at = nil
	for i, x in ipairs(plan.handOrder(s, g)) do if x.id == "n2" then at = i end end
	local cur = {}
	for i, x in ipairs(plan.handOrder(s, g)) do cur[i] = x.id end
	truthy(plan.moveStop(s, 0, cur, "n2", at > 1 and -1 or 1))
	eq(plan.orderKind(s, g), "hand"); eq(plan.inserts(s, g), false)
	for _, x in ipairs({ {}, { order = "x" }, { order = {}, builtOrder = "x", put = "x" } }) do
		eq(plan.inserts(s, x), false)
	end
	eq(plan.inserts(s, nil), false)
end)

test("plan.join BHP-115: an order set by hand takes the stop at its end, the automatic one has none; no place, a bad one, no other stop: the end", function()
	local asked = {}
	local place = function(g, others) asked[#asked + 1] = #others; return 1 end
	-- by hand
	local s, g = readGroup()
	truthy(plan.moveStop(s, 0, { "n1", "n2", "n3", "n4" }, "n2", 1))
	truthy(joinAt(s, "g900", place))
	eq(orderOf(s, 0), "n1,n3,n2,n4,g900"); eq(plan.orderKind(s, g), "hand")
	-- never built
	s = sample()
	plan.moveStop(s, 0, { "n1", "n2", "n3", "n4" }, "n2", 1)
	truthy(joinAt(s, "g900", place))
	eq(orderOf(s, 0), "n1,n3,n2,n4,g900")
	-- automatic, not built (a built one has its line's: plan.takeLineOrder)
	s = sample()
	plan.group(s, 0).builtOrder = { "n1", "n2", "n3", "n4" }
	truthy(joinAt(s, "g900", place))
	eq(plan.group(s, 0).order, nil); eq(plan.orderKind(s, plan.group(s, 0)), "auto")
	eq(#asked, 0, "none of them asked")
	-- nil, junk, past the end
	for _, v in ipairs({ false, "x", {}, 0, 99, 1.5, io.stdout }) do
		s = readGroup()
		truthy(joinAt(s, "g900", function() return v or nil end))
		eq(orderOf(s, 0), "n1,n2,n3,n4,g900", tostring(v))
	end
	s = readGroup()
	truthy(plan.join(s, "g900"))
	eq(orderOf(s, 0), "n1,n2,n3,n4,g900", "no place given")
	-- every stop of the line excluded: the only one
	s, g = readGroup()
	for _, id in ipairs({ "n1", "n2", "n3", "n4" }) do plan.exclude(s, id) end
	truthy(joinAt(s, "g900", placeBy({ x = 0, y = 0 }, {})))
	eq(orderOf(s, 0), "g900")
	-- refused: not asked, nothing changed
	s = readGroup()
	eq(joinAt(s, "n1", place), false); eq(joinAt(s, "nope", place), false); eq(joinAt(s, nil, place), false)
	eq(#asked, 0)
	eq(plan.putAt(nil, "a", {}, 1), false); eq(plan.putAt({ order = "x" }, "a", {}, 1), false)
end)

test("plan.tidyOrders BHP-115: two stops that come in with one change: each weighed among the line's and those put in before it, one not put in yet is none of them", function()
	local s, g = readGroup()
	for _, id in ipairs({ "n2", "n3" }) do plan.newGroupFrom(s, id) end
	plan.setCurrent(s, 0)
	eq(orderOf(s, 0), "n1,n4")
	plan.stop(s, "n2").group, plan.stop(s, "n3").group = 0, 0
	local asked = {}
	s.placeOf = function(_, others, x)
		asked[#asked + 1] = x.id .. ":" .. ids(others)
		return 2
	end
	plan.tidyOrders(s)
	s.placeOf = nil
	eq(table.concat(asked, " "), "n2:n1,n4 n3:n1,n2,n4")
	eq(orderOf(s, 0), "n1,n3,n2,n4")
	eq(plan.inserts(s, g), true)
	-- worked out again by the player's press: nothing put in by now
	eq(table.concat(g.put, ","), "n2,n3")
	truthy(plan.autoOrder(s, 0))
	eq(g.put, nil); eq(plan.inserts(s, g), false)
	-- a stop added to the line and dragged: the line's own keep their
	-- order, so the next is still put where it adds least
	s, g = readGroup()
	truthy(joinAt(s, "g900", function() return 2 end))
	truthy(plan.moveStop(s, 0, { "n1", "g900", "n2", "n3", "n4" }, "g900", 1))
	eq(orderOf(s, 0), "n1,n2,g900,n3,n4"); eq(plan.inserts(s, g), true)
	truthy(plan.moveStop(s, 0, { "n1", "n2", "g900", "n3", "n4" }, "n1", 1))
	eq(plan.inserts(s, g), false, "one of the line's dragged")
end)

test("plan.join BHP-115: a stop still to place is not counted among the line's, and keeps its place in the list", function()
	local s, g = readGroup()
	plan.stop(s, "n2").phys = false
	local seen = nil
	truthy(joinAt(s, "g900", function(_, others, x)
		seen = ids(others)
		eq(x.id, "g900")
		return 2
	end))
	eq(seen, "n1,n3,n4")
	eq(table.concat(g.order, ","), "n1,n2,g900,n3,n4")
end)

test("plan.orderKind: no builtOrder (never built) is hand; no order is auto; nil-safe", function()
	local s = sample()
	local g = plan.group(s, 0)
	eq(plan.orderKind(s, g), "auto", "the automatic order")
	truthy(plan.moveStop(s, 0, { "n1", "n2", "n3", "n4" }, "n2", 1))
	eq(plan.orderKind(s, g), "hand", "a group not built, ordered by hand")
	g.builtOrder = "junk"
	eq(plan.orderKind(s, g), "hand", "a builtOrder that is no list")
	g.builtOrder = {}
	eq(plan.orderKind(s, g), "game", "nothing shared: nothing out of place")
	eq(plan.orderKind(s, nil), "auto")
	eq(plan.orderKind(s, {}), "auto")
	-- the order alone is compared: another kind keeps the game's order
	-- (the group is "changed" for its kind, spec 3.6 names the order only)
	s, g = readGroup()
	plan.setKind(s, 0, "p2p")
	eq(plan.status(s, g), "changed")
	eq(plan.orderKind(s, g), "game", "kind changed, order kept")
	-- an order the build wrote (game_build keeps orders[1]) after moves
	s, g = readGroup()
	truthy(plan.moveStop(s, 0, { "n1", "n2", "n3", "n4" }, "n1", 1))
	eq(plan.orderKind(s, g), "hand")
	g.builtOrder = { "n2", "n1", "n3", "n4" }
	eq(plan.orderKind(s, g), "game", "the order just built")
end)

test("undo/redo: a move and the way back to the automatic order are undone and redone", function()
	local s = sample()
	local h = plan.history()
	truthy(plan.commit(h, s, "move", function(st) return plan.moveStop(st, 0, { "n1", "n2", "n3", "n4" }, "n2", 1) end))
	truthy(plan.commit(h, s, "auto", function(st) return plan.autoOrder(st, 0) end))
	eq(plan.handOrder(s, plan.group(s, 0)), nil)
	eq(plan.undo(h, s), "auto")
	eq(orderOf(s, 0), "n1,n3,n2,n4")
	eq(plan.undo(h, s), "move")
	eq(plan.handOrder(s, plan.group(s, 0)), nil)
	eq(plan.redo(h, s), "move")
	eq(orderOf(s, 0), "n1,n3,n2,n4")
	-- a move that cannot happen is no step
	eq(plan.commit(h, s, "no", function(st) return plan.moveStop(st, 0, { "n1", "n3", "n2", "n4" }, "n1", -1) end), false)
	eq(#h.undo, 1)
end)

test("codec: a hand order survives the savegame form; junk in it is dropped", function()
	local s = sample()
	plan.moveStop(s, 0, { "n1", "n2", "n3", "n4" }, "n4", -1)
	plan.markBuilt(s, { [0] = { lines = { 11 } } })
	local back = assert(codec.planFromText(assert(codec.planToText(s, W))))
	local g = plan.group(back, 0)
	eq(table.concat(g.order, ","), "n1,n2,n4,n3")
	eq(plan.status(back, g), "built", "the signature with the hand order matches")
	-- automatic: no order field at all
	plan.autoOrder(s, 0)
	back = assert(codec.planFromText(assert(codec.planToText(s, W))))
	eq(plan.group(back, 0).order, nil)
	-- junk: numbers, userdata, duplicates, an empty list
	local t = codec.toSaved(sample(), W)
	t.groups[1].order = { "n2", 5, "n2", true, "n1" }
	back = assert(codec.fromSaved(t))
	eq(table.concat(plan.group(back, 0).order, ","), "n2,n1")
	t.groups[1].order = {}
	eq(assert(codec.fromSaved(t)).groups[1].order, nil)
	t.groups[1].order = "n1"
	eq(assert(codec.fromSaved(t)).groups[1].order, nil)
	local live = sample()
	live.groups[1].order = { "n1", userdata() }
	back = assert(codec.planFromText(assert(codec.planToText(live, W))))
	eq(table.concat(back.groups[1].order, ","), "n1")
end)

------------------------------------------------------------------------
-- spec 11.13 (7 D): a stop excluded and put back comes back at its place
-- in the group's hand order or the order read from the game, so a group
-- left as it was is as it was (a stop excluded by
-- mistake came back last and the group read "changed")
------------------------------------------------------------------------

-- a group read from the game (readGroup) with what model.readGroups keeps
-- of the game too (origin), so originDiff names the changes
local function readGroupWithOrigin()
	local s, g = readGroup()
	g.origin = { kind = g.kind, mode = plan.mode(g), veh = g.veh, order = { "n1", "n2", "n3", "n4" },
		hub = plan.hubKey(s, g) }
	return s, g
end

local function changesOf(s, gid)
	return table.concat(plan.originDiff(s, plan.group(s, gid)) or { "no origin" }, ",")
end

test("plan: exclude then restore keeps the group's order", function()
	-- the order read from the game
	local s, g = readGroupWithOrigin()
	eq(changesOf(s, 0), "")
	eq(plan.orderKind(s, g), "game")
	truthy(plan.exclude(s, "n2"))
	eq(orderOf(s, 0), "n1,n3,n4")
	truthy(changesOf(s, 0) ~= "", "no change while it is out")
	eq(plan.status(s, g), "changed")
	truthy(plan.restore(s, "n2"))
	eq(orderOf(s, 0), "n1,n2,n3,n4")
	eq(plan.orderKind(s, g), "game")
	eq(changesOf(s, 0), "")
	eq(plan.status(s, g), "built")
	-- a hand order built (no order read from the game)
	s = sample()
	truthy(plan.moveStop(s, 0, { "n1", "n2", "n3", "n4" }, "n4", -1))
	plan.markBuilt(s, { [0] = { lines = { 11 } } })
	g = plan.group(s, 0)
	eq(orderOf(s, 0), "n1,n2,n4,n3")
	eq(plan.orderKind(s, g), "hand")
	truthy(plan.exclude(s, "n4"))
	eq(plan.status(s, g), "changed")
	truthy(plan.restore(s, "n4"))
	eq(orderOf(s, 0), "n1,n2,n4,n3")
	eq(plan.orderKind(s, g), "hand")
	eq(plan.status(s, g), "built")
	-- put back by the menu's join into its own group (current): its place too
	truthy(plan.exclude(s, "n2"))
	s.current = 0
	truthy(plan.join(s, "n2"))
	eq(orderOf(s, 0), "n1,n2,n4,n3")
	eq(plan.status(s, g), "built")
	-- the first and the last of the line too
	for _, id in ipairs({ "n1", "n3" }) do
		truthy(plan.exclude(s, id))
		truthy(plan.restore(s, id))
		eq(orderOf(s, 0), "n1,n2,n4,n3", id)
		eq(plan.status(s, g), "built", id)
	end
end)

test("plan: two stops excluded and restored in either order give the order back", function()
	for _, pair in ipairs({ { "n2", "n3" }, { "n1", "n4" }, { "n1", "n2" }, { "n3", "n4" } }) do
		for _, back in ipairs({ { pair[1], pair[2] }, { pair[2], pair[1] } }) do
			local s, g = readGroupWithOrigin()
			local why = table.concat(pair, "+") .. " back " .. table.concat(back, ",")
			truthy(plan.exclude(s, pair[1]), why)
			truthy(plan.exclude(s, pair[2]), why)
			truthy(plan.restore(s, back[1]), why)
			truthy(changesOf(s, 0) ~= "", why .. ": no change with one still out")
			truthy(plan.restore(s, back[2]), why)
			eq(orderOf(s, 0), "n1,n2,n3,n4", why)
			eq(changesOf(s, 0), "", why)
			eq(plan.status(s, g), "built", why)
		end
	end
	-- every stop of the group out (the group stays: it is built) and back
	local s, g = readGroupWithOrigin()
	for _, id in ipairs({ "n1", "n2", "n3", "n4" }) do truthy(plan.exclude(s, id)) end
	truthy(plan.group(s, 0), "the built group went")
	for _, id in ipairs({ "n3", "n1", "n4", "n2" }) do truthy(plan.restore(s, id)) end
	eq(orderOf(s, 0), "n1,n2,n3,n4")
	eq(plan.status(s, g), "built")
end)

test("plan: a stop excluded while others move keeps its neighbours", function()
	local s = readGroupWithOrigin()
	truthy(plan.exclude(s, "n3"))
	eq(orderOf(s, 0), "n1,n2,n4")
	-- a stop away from it moves: n3 stays between n2 and n4
	truthy(plan.moveStop(s, 0, { "n1", "n2", "n4" }, "n1", 1))
	eq(orderOf(s, 0), "n2,n1,n4")
	truthy(plan.restore(s, "n3"))
	eq(orderOf(s, 0), "n2,n1,n3,n4")
	-- one of its neighbours moves past another stop: still after n1 and
	-- before n4
	truthy(plan.exclude(s, "n3"))
	truthy(plan.moveStop(s, 0, { "n2", "n1", "n4" }, "n2", 1))
	eq(orderOf(s, 0), "n1,n2,n4")
	truthy(plan.restore(s, "n3"))
	eq(orderOf(s, 0), "n1,n2,n3,n4")
	-- moved there and back again: the order and the game's are as before
	truthy(plan.exclude(s, "n2"))
	truthy(plan.moveStop(s, 0, { "n1", "n3", "n4" }, "n4", -1))
	truthy(plan.moveStop(s, 0, { "n1", "n4", "n3" }, "n4", 1))
	truthy(plan.restore(s, "n2"))
	eq(orderOf(s, 0), "n1,n2,n3,n4")
	eq(changesOf(s, 0), "")
	-- its two neighbours swapped: both cannot keep their side of it; the
	-- place stays where it was in the line (the second of the four)
	truthy(plan.exclude(s, "n2"))
	truthy(plan.moveStop(s, 0, { "n1", "n3", "n4" }, "n1", 1))
	truthy(plan.restore(s, "n2"))
	eq(orderOf(s, 0), "n3,n2,n1,n4")
end)

test("plan: restore of a stop with no place in a hand order goes to the end", function()
	-- excluded while the group had the automatic order, then ordered by hand
	local s = sample()
	truthy(plan.exclude(s, "n2"))
	truthy(plan.moveStop(s, 0, { "n1", "n3", "n4" }, "n4", -1))
	eq(orderOf(s, 0), "n1,n4,n3")
	truthy(plan.restore(s, "n2"))
	eq(orderOf(s, 0), "n1,n4,n3,n2")
	-- taken out by the planner for its cargo (cargoOut): no place; put
	-- back by the player or by the planner, last (as before)
	for _, byPlayer in ipairs({ true, false }) do
		local s2 = readGroupWithOrigin()
		local st = plan.stop(s2, "n2")
		st.phys, st.entity = true, 902
		eq(plan.excludeCargo(s2, { [902] = true }), 1)
		eq(st.cargoOut, true)
		eq(table.concat(plan.group(s2, 0).order, ","), "n1,n3,n4", "a cargo stop keeps no place")
		if byPlayer then
			truthy(plan.restore(s2, "n2"))
		else
			eq(plan.excludeCargo(s2, {}), 1)
		end
		eq(orderOf(s2, 0), "n1,n3,n4,n2", byPlayer and "put back by the player" or "put back by the planner")
	end
	-- a stop excluded in a plan from before 11.13 (its id gone from the
	-- order): last
	local s3 = readGroupWithOrigin()
	truthy(plan.exclude(s3, "n2"))
	plan.group(s3, 0).order = { "n1", "n3", "n4" }
	truthy(plan.restore(s3, "n2"))
	eq(orderOf(s3, 0), "n1,n3,n4,n2")
end)

test("plan: restore into an automatic order stays automatic", function()
	local s = sample()
	local g = plan.group(s, 0)
	plan.markBuilt(s, { [0] = { lines = { 11 } } })
	truthy(plan.exclude(s, "n2"))
	eq(g.order, nil)
	truthy(plan.restore(s, "n2"))
	eq(plan.handOrder(s, g), nil, "the automatic order")
	eq(plan.orderKind(s, g), "auto")
	eq(plan.status(s, g), "built")
	-- a hand order put back to the automatic one while the stop was out
	local s2, g2 = readGroupWithOrigin()
	truthy(plan.exclude(s2, "n3"))
	truthy(plan.autoOrder(s2, 0))
	truthy(plan.restore(s2, "n3"))
	eq(plan.handOrder(s2, g2), nil)
	eq(plan.orderKind(s2, g2), "auto")
end)

test("plan: restore of a stop of two groups goes back in place in both", function()
	local s = readGroupWithOrigin()
	-- group 1: g900 and n2, n2 first (as a second game line read)
	truthy(plan.newGroupFrom(s, "g900"))
	local g1 = plan.group(s, s.current)
	plan.stop(s, "n2").alsoIn = { [g1.id] = true }
	g1.order = { "n2", "g900" }
	g1.builtOrder = { "n2", "g900" }
	g1.built = plan.signature(s, g1)
	plan.markKind(s, g1) -- (two stops besides the hub: it stays out-and-back)
	local g0 = plan.group(s, 0)
	eq(plan.status(s, g0), "built")
	eq(plan.status(s, g1), "built")
	truthy(plan.exclude(s, "n2"))
	eq(orderOf(s, 0), "n1,n3,n4")
	eq(orderOf(s, g1.id), "g900")
	truthy(plan.group(s, g1.id), "the group with g900 left went")
	truthy(plan.restore(s, "n2"))
	eq(orderOf(s, 0), "n1,n2,n3,n4")
	eq(orderOf(s, g1.id), "n2,g900")
	eq(plan.status(s, plan.group(s, 0)), "built")
	eq(plan.status(s, plan.group(s, g1.id)), "built")
	eq(changesOf(s, 0), "")
end)

test("undo/redo: exclude and restore are one step each, undo puts the order back", function()
	local s = readGroupWithOrigin()
	local h = plan.history()
	truthy(plan.commit(h, s, "exclude", function(st) return plan.exclude(st, "n2") end))
	truthy(plan.commit(h, s, "restore", function(st) return plan.restore(st, "n2") end))
	eq(#h.undo, 2)
	eq(orderOf(s, 0), "n1,n2,n3,n4")
	eq(plan.undo(h, s), "restore")
	eq(orderOf(s, 0), "n1,n3,n4")
	eq(plan.stop(s, "n2").excluded, true)
	eq(plan.undo(h, s), "exclude")
	eq(orderOf(s, 0), "n1,n2,n3,n4")
	eq(changesOf(s, 0), "")
	eq(plan.status(s, plan.group(s, 0)), "built")
	eq(plan.redo(h, s), "exclude")
	eq(orderOf(s, 0), "n1,n3,n4")
	-- the place survives the Undo copies: put back after a redo, in place
	eq(plan.redo(h, s), "restore")
	eq(orderOf(s, 0), "n1,n2,n3,n4")
	eq(plan.status(s, plan.group(s, 0)), "built")
	-- the restore undone and done again: still one step
	eq(plan.undo(h, s), "restore")
	truthy(plan.commit(h, s, "restore", function(st) return plan.restore(st, "n2") end))
	eq(orderOf(s, 0), "n1,n2,n3,n4")
	eq(#h.undo, 2)
	eq(#h.redo, 0)
end)

test("plan: the place of an excluded stop survives saving and reading the plan again", function()
	local s = readGroupWithOrigin()
	truthy(plan.exclude(s, "n2"))
	local back = assert(codec.planFromText(assert(codec.planToText(s, W))))
	eq(orderOf(back, 0), "n1,n3,n4")
	eq(plan.stop(back, "n2").excluded, true)
	truthy(plan.restore(back, "n2"))
	eq(orderOf(back, 0), "n1,n2,n3,n4")
	eq(plan.status(back, plan.group(back, 0)), "built")
	eq(changesOf(back, 0), "")
end)

------------------------------------------------------------------------
-- tram track (track.lua) and the streets of a way (roads.lua)
------------------------------------------------------------------------
local okTrack, track = pcall(require, P .. "track.lua")
if not okTrack then
	local why = track
	track = setmetatable({}, { __index = function() error("track.lua: " .. tostring(why), 2) end })
end

-- lanes as plain data: sidewalk, back road, fwd road, sidewalk (modes:
-- PERSON 0, BUS 2, CAR 3, TRAM 5, ELECTRIC_TRAM 6)
local function L(forward, modes)
	local set = {}
	for _, m in ipairs(modes) do set[m] = true end
	return { forward = forward, set = set }
end
local function setText(set)
	local out = {}
	for k in pairs(set) do out[#out + 1] = k end
	table.sort(out)
	return table.concat(out, "+")
end

test("track: the track wanted follows the year; electric track takes a horse tram too", function()
	eq(track.want(1900), "plain")
	eq(track.want(1909), "plain")
	eq(track.want(1910), "electric")
	eq(track.want(2000), "electric")
	eq(track.want(nil), "plain", "no year read: no catenary")
	eq(track.satisfies("electric", "plain"), true)
	eq(track.satisfies("plain", "plain"), true)
	eq(track.satisfies("plain", "electric"), false)
	eq(track.satisfies("none", "plain"), false)
	eq(track.satisfies(nil, "plain"), false)
	eq(track.pairKey(7, 3), track.pairKey(3, 7), "the same street both ways round")
end)

test("track: a street's track is the poorer of its two directions", function()
	local two = { L(false, { 0 }), L(false, { 2, 3 }), L(true, { 2, 3 }), L(true, { 0 }) }
	eq(track.kindOf(two), "none")
	eq(track.kindOf({ L(false, { 0 }), L(false, { 2, 3, 5 }), L(true, { 2, 3 }), L(true, { 0 }) }), "none",
		"track one way only is none for a tram that runs both ways")
	eq(track.kindOf({ L(false, { 0 }), L(false, { 2, 3, 5 }), L(true, { 2, 3, 5, 6 }), L(true, { 0 }) }), "plain")
	eq(track.kindOf({ L(false, { 2, 3, 5, 6 }), L(true, { 2, 3, 5, 6 }) }), "electric")
	eq(track.kindOf({ L(true, { 2, 3, 5 }), L(true, { 2, 3 }) }), "plain", "a one-way street: its one direction")
	eq(track.kindOf({ L(true, { 0 }), L(false, { 0 }) }), "none", "a footpath")
	eq(track.kindOf({}), "none")
	eq(track.kindOf(nil), "none")
end)

test("track: the kerb lane of each side", function()
	local four = { L(false, { 0 }), L(false, { 2, 3 }), L(false, { 2, 3 }), L(true, { 2, 3 }), L(true, { 2, 3 }), L(true, { 0 }) }
	local k = track.kerbLanes(four)
	eq(k.back, 2)
	eq(k.fwd, 5)
	k = track.kerbLanes({ L(true, { 0 }), L(true, { 2, 3 }), L(true, { 2, 3 }), L(true, { 0 }) })
	eq(k.fwd, 3, "one-way: the lane nearest the right kerb")
	eq(k.back, nil)
	k = track.kerbLanes({ L(true, { 0 }) })
	eq(k.fwd, nil)
	eq(k.back, nil)
	k = track.kerbLanes(nil)
	eq(k.fwd, nil)
end)

-- The lanes of a street as the Left Hand Traffic mod's new map gave them
-- (town_new_xsmall, read in a game 2026-12-23): the pavements as before,
-- the two road lanes the other way round. n: more road lanes a way, as the
-- mod turns each road lane's forward and nothing else.
local function leftStreet(n)
	local out = { L(false, { 0, 1 }) }
	for _ = 1, n do out[#out + 1] = L(true, { 2, 3, 4 }) end
	for _ = 1, n do out[#out + 1] = L(false, { 2, 3, 4 }) end
	out[#out + 1] = L(true, { 0, 1 })
	return out
end

test("regression BHP-134: with traffic on the left the track goes on the lane by the kerb each way, not by the middle", function()
	local function marks(lanes, want, left)
		local w, n = track.laneWants(lanes, want or "plain", nil, left)
		local got = {}
		for i, s in ipairs(w) do if s[5] then got[#got + 1] = i end end
		return table.concat(got, ","), n
	end
	eq(track.trafficLeft(leftStreet(1)), true)
	eq(marks(leftStreet(1)), "2,3", "one lane a way: as before")
	local k = track.kerbLanes(leftStreet(2))
	eq(k.fwd, 2); eq(k.back, 5)
	eq(marks(leftStreet(2)), "2,5", "two lanes a way: the outer ones")
	eq(marks(leftStreet(3)), "2,7", "three")
	eq(marks(leftStreet(2), "plain", false), "2,5", "the street's own lanes tell, not the town's")
	-- track there already stays the way's track: the inner lanes an earlier
	-- build laid get the catenary, no second lane
	local had = leftStreet(2)
	had[3].set[5], had[4].set[5] = true, true
	eq(marks(had), "3,4")
	local w, n = track.laneWants(had, "electric")
	eq(n, 2); eq(setText(w[3]), "2+3+4+5+6"); eq(setText(w[2]), "2+3+4")
	-- one way: the lanes alone do not tell the side, the town's two-way
	-- streets do (left); either way along the street
	local fwd = { L(false, { 0 }), L(true, { 2, 3 }), L(true, { 2, 3 }), L(true, { 2, 3 }), L(true, { 0 }) }
	local back = { L(false, { 0 }), L(false, { 2, 3 }), L(false, { 2, 3 }), L(false, { 2, 3 }), L(true, { 0 }) }
	eq(track.trafficLeft(fwd), nil); eq(track.trafficLeft(back), nil)
	eq(marks(fwd), "4"); eq(marks(fwd, "plain", false), "4"); eq(marks(fwd, "plain", true), "2")
	eq(marks(back), "2"); eq(marks(back, "plain", true), "4")
	-- the mod's one-way street, the modes changed over: the lane without cars
	-- (buses and trucks) at the left kerb
	eq(marks({ L(false, { 0 }), L(true, { 2, 4 }), L(true, { 2, 3, 4 }), L(true, { 0 }) }, "plain", true), "2")
	-- nothing to tell
	eq(track.trafficLeft(nil), nil); eq(track.trafficLeft({}), nil); eq(track.trafficLeft({ {} }), nil)
	eq(track.trafficLeft({ L(true, { 0 }), L(false, { 0 }) }), nil, "a footpath")
end)

test("BHP-134: with traffic on the right the track's lanes are those of before, on every order of up to six lanes", function()
	-- the rule of before, whole: the last forward lane, the first backward
	local function before(lanes)
		local f, b
		for i, l in ipairs(lanes) do
			if not l.set[0] then
				if l.forward then f = i elseif not b then b = i end
			end
		end
		return f, b
	end
	local kinds = { { false, { 0 } }, { true, { 0 } }, { true, { 2, 3 } }, { false, { 2, 3 } }, { true, { 5, 6 } }, { false, { 2, 4 } } }
	local seen, turned = 0, 0
	for n = 1, 6 do
		for code = 0, (#kinds) ^ n - 1 do
			local lanes, c = {}, code
			for i = 1, n do
				local kind = kinds[c % #kinds + 1]
				lanes[i] = L(kind[1], kind[2])
				c = math.floor(c / #kinds)
			end
			local f, b = before(lanes)
			local k = track.kerbLanes(lanes)
			if track.trafficLeft(lanes) then
				turned = turned + 1
				-- left only when every forward lane is left of every backward
				for i, l in ipairs(lanes) do
					if not l.set[0] then
						if l.forward then truthy(i <= f and i < b) else truthy(i >= b) end
					end
				end
			elseif k.fwd ~= f or k.back ~= b then
				error("changed: " .. n .. "/" .. code)
			end
			seen = seen + 1
		end
	end
	truthy(turned > 0 and turned < seen)
end)

test("BHP-134: the side a town drives on is that of most of its two-way streets", function()
	local function S(...)
		local out = {}
		for i, v in ipairs({ ... }) do
			out[i] = { id = i }
			if v ~= "one" then out[i].left = v end
		end
		return out
	end
	eq(track.townLeft(S(true, true, "one", false)), true)
	eq(track.townLeft(S(false, false, true)), false)
	eq(track.townLeft(S(true, false)), false, "as many: as with traffic on the right")
	eq(track.townLeft(S("one", "one")), false, "one-way streets alone")
	eq(track.townLeft({}), false); eq(track.townLeft(nil), false); eq(track.townLeft({ 1, "x" }), false)
end)

test("track: lanes get the track on both sides, the catenary from 1910, nothing else changes", function()
	local lanes = { L(false, { 0 }), L(false, { 2, 3 }), L(false, { 2, 3 }), L(true, { 2, 3 }), L(true, { 2, 3 }), L(true, { 0 }) }
	local w, n = track.laneWants(lanes, "plain")
	eq(n, 2)
	local got = {}
	for i, s in ipairs(w) do got[i] = setText(s) end
	eq(table.concat(got, " | "), "0 | 2+3+5 | 2+3 | 2+3 | 2+3+5 | 0", "the outer lane of each direction")
	eq(setText(lanes[2].set), "2+3", "the lanes read are not changed")
	w, n = track.laneWants(lanes, "electric")
	eq(n, 2)
	eq(setText(w[2]), "2+3+5+6")
	eq(setText(w[5]), "2+3+5+6")
	-- a direction with track already: left; a plain one gets the catenary on its own lane
	local half = { L(false, { 0 }), L(false, { 2, 3 }), L(false, { 2, 3, 5 }), L(true, { 2, 3 }), L(true, { 0 }) }
	w, n = track.laneWants(half, "plain")
	eq(n, 1, "only the direction without track")
	eq(setText(w[3]), "2+3+5")
	eq(setText(w[2]), "2+3", "not a second tram lane in that direction")
	eq(setText(w[4]), "2+3+5")
	w, n = track.laneWants(half, "electric")
	eq(n, 2)
	eq(setText(w[3]), "2+3+5+6", "the lane with track gets the catenary")
	eq(setText(w[2]), "2+3")
	-- enough already
	w, n = track.laneWants({ L(false, { 2, 3, 5, 6 }), L(true, { 2, 3, 5, 6 }) }, "plain")
	eq(n, 0)
	-- no driving lane
	local none, why = track.laneWants({ L(true, { 0 }) }, "plain")
	eq(none, nil)
	eq(why, "nolane")
end)

test("track: the tram lanes at a node and the ways through it", function()
	-- a street with track on both road lanes; at node0 the forward lane leaves the node
	local lanes = { L(false, { 0 }), L(false, { 2, 3, 5 }), L(true, { 2, 3, 5 }), L(true, { 0 }) }
	local arrive, leave = track.tramEnds(lanes, true)
	eq(leave, 2, "from node0 lane 2 (from the left) is the forward lane")
	eq(arrive, 1)
	arrive, leave = track.tramEnds(lanes, false)
	eq(leave, 2, "from node1 the backward lane leaves, counted from that side")
	eq(arrive, 1)
	arrive, leave = track.tramEnds({ L(false, { 2, 3 }), L(true, { 2, 3 }) }, true)
	eq(arrive, nil, "no track")
	eq(leave, nil)
	arrive, leave = track.tramEnds({ L(true, { 2, 3, 5 }), L(true, { 2, 3, 5 }) }, true)
	eq(leave, false, "two tram lanes leaving: not known which")
	eq(arrive, nil)
	-- the new piece -1 ends at the node (node1), street 8 starts there (node0), street 9 has no track
	local piece = { entity = -1, lanes = lanes, atNode0 = false }
	local others = {
		{ entity = 8, lanes = lanes, atNode0 = true },
		{ entity = 9, lanes = { L(false, { 2, 3 }), L(true, { 2, 3 }) }, atNode0 = true },
	}
	local joins, unsure = track.tramJoins(piece, others)
	eq(#joins, 2, "both ways between the two streets with track, none into street 9")
	eq(unsure, 0)
	local seen = {}
	for _, j in ipairs(joins) do seen[j.segment0 .. ">" .. j.segment1] = j end
	truthy(seen["-1>8"] and seen["8>-1"])
	eq(seen["-1>8"].lane0, 1)
	eq(seen["-1>8"].lane1, 2)
	eq(seen["8>-1"].lane0, 1)
	eq(seen["8>-1"].lane1, 2)
	-- the piece itself listed among the others is not a way
	joins = track.tramJoins(piece, { { entity = -1, lanes = lanes, atNode0 = true } })
	eq(#joins, 0)
	-- two tram lanes one way: skipped and counted
	local double = { L(true, { 2, 3, 5 }), L(true, { 2, 3, 5 }) }
	joins, unsure = track.tramJoins({ entity = -1, lanes = double, atNode0 = false }, { { entity = 8, lanes = lanes, atNode0 = true } })
	eq(unsure, 1, "the way out of the piece's two arriving lanes")
	eq(#joins, 0, "the piece has no lane leaving node1: no way back either")
	eq(#track.tramJoins(piece, nil), 0)
end)

test("regression BHP-68: a tram way gets withRoad true where one lane carries no road vehicle", function()
	local L = function(f, modes)
		local set = {}
		for _, m in ipairs(modes) do set[m] = true end
		return { forward = f, set = set }
	end
	-- both streets carry cars: the way stays withRoad false (no turn opened to cars)
	local lanes = { L(false, { 2, 3, 5 }), L(true, { 2, 3, 5 }) }
	local joins = track.tramJoins({ entity = -1, lanes = lanes, atNode0 = false },
		{ { entity = 8, lanes = lanes, atNode0 = true } })
	eq(#joins, 2)
	for _, j in ipairs(joins) do eq(j.withRoad, false, "car lanes both sides") end
	-- tram_new (TRAM and ELECTRIC_TRAM only): withRoad true both ways, as the
	-- game's own join (node 12446)
	local tramNew = { L(false, { 5, 6 }), L(true, { 5, 6 }) }
	joins = track.tramJoins({ entity = -1, lanes = lanes, atNode0 = false },
		{ { entity = 8, lanes = tramNew, atNode0 = true } })
	eq(#joins, 2)
	for _, j in ipairs(joins) do eq(j.withRoad, true, "one side is tram_new") end
	-- the piece itself is the tram-only one, the other a car street
	joins = track.tramJoins({ entity = -1, lanes = tramNew, atNode0 = true },
		{ { entity = 8, lanes = lanes, atNode0 = false } })
	eq(#joins, 2)
	for _, j in ipairs(joins) do eq(j.withRoad, true, "the piece is tram-only") end
	-- a truck-only lane is a road lane too
	local truck = { L(false, { 4, 5 }), L(true, { 4, 5 }) }
	joins = track.tramJoins({ entity = -1, lanes = lanes, atNode0 = false },
		{ { entity = 8, lanes = truck, atNode0 = true } })
	for _, j in ipairs(joins) do eq(j.withRoad, false, "trucks are road vehicles") end
	-- only the lanes joined count: a tram-only lane beside a car lane on the
	-- other street (lane 0 from node0 is the backward tram-only one)
	local mixed = { L(false, { 5, 6 }), L(true, { 2, 3, 5 }) }
	joins = track.tramJoins({ entity = -1, lanes = lanes, atNode0 = false },
		{ { entity = 8, lanes = mixed, atNode0 = true } })
	local seen = {}
	for _, j in ipairs(joins) do seen[j.segment0 .. ">" .. j.segment1] = j end
	eq(seen["-1>8"].withRoad, false, "into street 8's forward car-and-tram lane")
	eq(seen["8>-1"].withRoad, true, "out of street 8's tram-only lane")
end)

test("track: the trams bought follow the year: horse cars before 1910, the electric ones from then", function()
	local function V(id, o)
		local v = { id = id, name = "t" .. id, capacity = 6, from = 1890, to = 0, tram = true, engines = 1, horse = false,
			electricOnly = false }
		for k, x in pairs(o or {}) do v[k] = x end
		return v
	end
	local models = {
		V(1, { horse = true, from = 1890, to = 1915 }),                    -- 4312 鉄道馬車, 6 seats
		V(2, { horse = true, from = 1871, to = 1926, capacity = 6 }),      -- horse_trolley_car_v2
		V(3, { electricOnly = true, from = 1910, to = 1950, capacity = 44 }), -- halle
		V(4, { engines = 0, capacity = 32, from = 1896 }),                 -- a trailer: cannot run alone
		V(5, { from = 1900, to = 1930, capacity = 4 }),                    -- a steam tram
		V(6, { tram = false, horse = true }),                              -- not a tram
		V(7, { horse = true, capacity = 0 }),                              -- no seats (cargo)
		V(8, { electricOnly = true, from = 1890, capacity = 50 }),         -- electric, on sale early
	}
	local function idsOf(list)
		local out = {}
		for _, v in ipairs(list) do out[#out + 1] = tostring(v.id) end
		return table.concat(out, ",")
	end
	eq(idsOf(track.tramChoices(models, 1900)), "1,2", "the horse cars only, the newest first at equal seats")
	eq(idsOf(track.tramChoices(models, 1909)), "1,2")
	eq(idsOf(track.tramChoices(models, 1910)), "8,3,1,2,5", "from 1910 the electric ones too, most seats first")
	eq(idsOf(track.tramChoices(models, 1915)), "8,3,2,5", "the horse car 1 is off sale in 1915 (yearTo)")
	eq(idsOf(track.tramChoices(models, 1960)), "8", "")
	eq(#track.tramChoices(nil, 1900), 0)
	eq(#track.tramChoices(models, nil), 0, "no year: no catenary, and nothing on sale with a year from")
	eq(idsOf(track.tramChoices({ V(9, { horse = true, electricOnly = true }) }, 1900)), "", "an odd horse that needs the wire")
end)

test("regression: a tram that runs on its own track only (onRoad false) is no tram choice", function()
	-- a 1954 game: a suspended monorail mod, carrier TRAM and
	-- ELECTRIC_TRAM_TRACK only, 41 seats, came first over the base trams
	local function V(id, o)
		local v = { id = id, name = "t" .. id, capacity = 25, from = 1900, to = 0, tram = true, engines = 1, horse = false,
			electricOnly = true, onRoad = true }
		for k, x in pairs(o or {}) do v[k] = x end
		return v
	end
	local function idsOf(list)
		local out = {}
		for _, v in ipairs(list) do out[#out + 1] = tostring(v.id) end
		return table.concat(out, ",")
	end
	local models = {
		V(4931, { capacity = 41, electricOnly = false, onRoad = false }), -- the monorail
		V(4932, { capacity = 41, electricOnly = false, onRoad = false, from = 1950 }),
		V(1, { capacity = 25 }),                                            -- an electric tram
		V(2, { capacity = 6, horse = true, electricOnly = false, from = 1890 }), -- a horse car
	}
	local list = track.tramChoices(models, 1954)
	eq(idsOf(list), "1,2", "the base trams only, the most seats first")
	eq(track.pickTram(list, true).id, 1, "the tram bought")
	eq(track.pickTram(list, false).id, 2, "plain track: the horse car, never the monorail")
	eq(idsOf(track.tramChoices({ V(4931, { onRoad = false, horse = true, electricOnly = false }) }, 1900)), "",
		"before 1910 too")
	eq(idsOf(track.tramChoices({ V(4931, { capacity = 41, onRoad = false }) }, 1954)), "", "nothing left: no choice")
	-- onRoad nil (modes unread, or an old list without the field): kept, as before
	eq(idsOf(track.tramChoices({ V(5, { onRoad = nil, capacity = 30 }), V(1) }, 1954)), "5,1", "unknown stays")
	eq(#track.tramChoices({}, 1954), 0, "empty")
	eq(#track.tramChoices(nil, 1954), 0, "nil")
end)

test("track: a group without the catenary gets a tram that runs without it", function()
	local list = { { id = 3, electricOnly = true }, { id = 1, horse = true }, { id = 2 } }
	eq(track.pickTram(list, true).id, 3, "wired: the first")
	eq(track.pickTram(list, false).id, 1, "plain track: the first that needs no wire")
	eq(track.pickTram({ { id = 3, electricOnly = true } }, false), nil)
	eq(track.pickTram(nil, true), nil)
end)

test("track: the reservation holds each street once, those with enough track apart", function()
	local byId = { [1] = { id = 1, track = "none" }, [2] = { id = 2, track = "plain" }, [3] = { id = 3, track = "electric" },
		[4] = { id = 4 } }
	local r = track.reserve({ { 1, 2, 3 }, { 3, 2, 1, 4 }, { 99 } }, byId, "plain")
	eq(#r.lay, 2)
	eq(r.lay[1].id, 1)
	eq(r.lay[2].id, 4, "a street without a track field has none")
	eq(#r.laid, 2)
	r = track.reserve({ { 1, 2, 3 } }, byId, "electric")
	eq(#r.lay, 2, "plain track is to lay again in the electric years")
	eq(#r.laid, 1)
	eq(#track.reserve(nil, byId, "plain").lay, 0)
	eq(#track.reserve({ { 1 } }, nil, "plain").lay, 0)
end)

test("roads: a way names the streets it runs along, the first and the last too", function()
	local edges = streetGrid(3, 100)
	local byNodes = {}
	for _, e in ipairs(edges) do byNodes[e.node0 .. "-" .. e.node1] = e.id end
	local g = roads.graph(edges)
	-- from the middle of the street (0,0)-(100,0) to the middle of (200,100)-(300,100)
	local a = roads.snap(g, 50, 0)
	local b = roads.snap(g, 250, 100)
	local w = roads.ways(g, a, { b })[1]
	truthy(w and w.edges)
	eq(w.edges[1], byNodes["0-1000"], "starts on the street of the first point")
	eq(w.edges[#w.edges], byNodes["2001-3001"], "ends on the street of the second")
	-- every street of it is next to the one before (they share a node)
	local byId = {}
	for _, e in ipairs(edges) do byId[e.id] = e end
	for i = 2, #w.edges do
		local p, q = byId[w.edges[i - 1]], byId[w.edges[i]]
		truthy(p.node0 == q.node0 or p.node0 == q.node1 or p.node1 == q.node0 or p.node1 == q.node1, "a gap in the way")
	end
	local seen = {}
	for _, id in ipairs(w.edges) do
		truthy(not seen[id], "a street twice")
		seen[id] = true
	end
	-- along one street
	local c = roads.snap(g, 80, 0)
	local w2 = roads.ways(g, a, { c })[1]
	eq(#w2.edges, 1)
	eq(w2.edges[1], byNodes["0-1000"])
	-- the router keeps them; the same point is its own street
	local r = roads.router(g)
	local way = r.way({ x = 50, y = 0, snap = 80 }, { x = 250, y = 100, snap = 80 })
	eq(table.concat(way.edges, ","), table.concat(w.edges, ","))
	eq(#r.way({ x = 50, y = 0 }, { x = 50, y = 0 }).edges, 1)
end)

test("geometry: a polyline moved to its side keeps its bends joined", function()
	local out = geometry.offset({ { x = 0, y = 0 }, { x = 100, y = 0 }, { x = 100, y = 100 } }, 5)
	eq(#out, 3)
	near(out[1].x, 0); near(out[1].y, 5, 1e-9, "left of an eastward street is north")
	near(out[3].x, 95); near(out[3].y, 100)
	-- the corner where the two moved pieces meet (2026-12-12: before, the
	-- mean of the normals moved by d, 5 / sqrt 2 each way)
	near(out[2].x, 95, 1e-9)
	near(out[2].y, 5, 1e-9)
	local right = geometry.offset({ { x = 0, y = 0 }, { x = 100, y = 0 } }, -5)
	near(right[1].y, -5)
	-- repeated points and junk
	eq(#geometry.offset({ { x = 1, y = 1 }, { x = 1, y = 1 } }, 3), 0)
	eq(#geometry.offset({ { x = 0, y = 0 }, { x = 0 / 0, y = 1 }, { x = 10, y = 0 } }, 3), 2)
	eq(#geometry.offset(nil, 3), 0)
	-- a street that turns back on itself: a step across it at the turn
	local back = geometry.offset({ { x = 0, y = 0 }, { x = 10, y = 0 }, { x = 0, y = 0 } }, 2)
	eq(#back, 4)
	near(back[2].x, 10); near(back[2].y, 2); near(back[3].x, 10); near(back[3].y, -2)
	near(back[4].x, 0); near(back[4].y, -2)
end)

test("present: money as the build's button writes it (fix 6-4: the dialog said $311k, the button $311,210)", function()
	eq(present.money(950), "$950")
	eq(present.money(0), "$0")
	eq(present.money(12345), "$12,345")
	eq(present.money(311210), "$311,210")
	eq(present.money(1300000), "$1,300,000")
	eq(present.money(-5000), "-$5,000")
	eq(present.money(1631.6), "$1,632")
	eq(present.money(nil), "-")
	eq(present.money(0 / 0), "-")
end)

test("BHP-142: money through the game's own formatMoney, given a whole number; as before where it is not there, fails or gives no text", function()
	local keep = rawget(_G, "api")
	local given = {}
	local function with(format, fn)
		api = { util = { formatMoney = format } }
		local ok, err = pcall(fn)
		api = keep
		if not ok then error(err, 0) end
	end
	with(function(n) given[#given + 1] = n; return "<" .. tostring(n) .. ">" end, function()
		eq(present.money(579258), "<579258>"); eq(present.money(1631.6), "<1632>")
		eq(present.money(-5000), "<-5000>"); eq(present.money(-1631.6), "<-1632>"); eq(present.money(-0.5), "<-1>")
		eq(present.money(0), "<0>"); eq(present.money(-0.4), "<0>")
		eq(1 / given[#given], math.huge, "no negative zero")
		-- nil is "money without limit" to the game: never given
		local n = #given
		eq(present.money(nil), "-"); eq(present.money(0 / 0), "-"); eq(present.money(math.huge), "-"); eq(present.money("5"), "-")
		eq(#given, n)
	end)
	local function before()
		eq(present.money(579258), "$579,258"); eq(present.money(-5000), "-$5,000"); eq(present.money(-0.4), "$0")
	end
	with(nil, before)
	with(function() error("no") end, before)
	with(function() return nil end, before)
	with(function() return 5 end, before)
	with(function() return "" end, before)
	before()
end)

test("plan: bus or tram per group, bus by default; a built group becomes changed; Undo brings it back", function()
	local st = plan.fresh(1, 2, { { x = 0, y = 0, name = "A" }, { x = 100, y = 0, name = "B" } }, {}, nil)
	local g = st.groups[1]
	eq(plan.mode(g), "bus")
	eq(g.mode, nil)
	g.built = plan.signature(st, g)
	local h = plan.history()
	truthy(plan.commit(h, st, "tram", function(s) return plan.setMode(s, 0, "tram") end))
	eq(plan.mode(st.groups[1]), "tram")
	eq(plan.status(st, st.groups[1]), "changed", "a built bus group turned tram is a change to build")
	eq(plan.setMode(st, 0, "tram"), false, "the same mode: no change")
	eq(plan.setMode(st, 0, "boat"), false)
	eq(plan.setMode(st, 99, "bus"), false)
	plan.undo(h, st)
	eq(plan.mode(st.groups[1]), "bus")
	eq(plan.status(st, st.groups[1]), "built", "a bus group's signature is as before groups had a mode")
	plan.redo(h, st)
	eq(st.groups[1].mode, "tram")
	truthy(plan.setMode(st, 0, "bus"))
	eq(st.groups[1].mode, nil, "bus is kept as no mode")
end)

test("codec: a group's mode survives the savegame form; anything but tram is bus", function()
	local st = plan.fresh(1, 2, { { x = 0, y = 0, name = "A" } }, {}, nil)
	st.groups[1].mode = "tram"
	local back = assert(codec.planFromText(assert(codec.planToText(st, W))))
	eq(back.groups[1].mode, "tram")
	st.groups[1].mode = "boat"
	back = assert(codec.planFromText(assert(codec.planToText(st, W))))
	eq(back.groups[1].mode, nil)
	st.groups[1].mode = nil
	back = assert(codec.planFromText(assert(codec.planToText(st, W))))
	eq(back.groups[1].mode, nil)
end)

test("plan: three kinds; a loop one way runs one line, both ways two; Undo and Redo bring the kind back", function()
	local st = plan.fresh(1, 2, { { x = 0, y = 0, name = "A" }, { x = 10, y = 0, name = "B" } }, {}, nil)
	local g = st.groups[1]
	eq(g.kind, "loop1", "a fresh plan's group is a loop one way")
	g.kind = "loop"
	eq(plan.lineCount("p2p"), 1)
	eq(plan.lineCount("loop1"), 1)
	eq(plan.lineCount("loop"), 2)
	eq(plan.lineCount(nil), 1)
	truthy(plan.isLoop("loop1") and plan.isLoop("loop") and not plan.isLoop("p2p"))
	eq(plan.setKind(st, 0, "loop2"), false, "not a kind")
	local h = plan.history()
	truthy(plan.commit(h, st, "one way", function(s) return plan.setKind(s, 0, "loop1") end))
	eq(st.groups[1].kind, "loop1")
	truthy(plan.buildable(st, st.groups[1]), "a loop one way needs two stops, as a loop")
	eq(plan.commit(h, st, "again", function(s) return plan.setKind(s, 0, "loop1") end), false)
	plan.markBuilt(st, { [0] = { lines = { 11 } } })
	eq(plan.status(st, st.groups[1]), "built")
	truthy(plan.commit(h, st, "both", function(s) return plan.setKind(s, 0, "loop") end))
	eq(plan.status(st, st.groups[1]), "changed", "one way to both ways is a change to build")
	plan.undo(h, st)
	eq(st.groups[1].kind, "loop1")
	eq(plan.status(st, st.groups[1]), "built")
	plan.redo(h, st)
	eq(st.groups[1].kind, "loop")
	-- one stop: no loop of either kind
	local one = plan.fresh(1, 2, { { x = 0, y = 0, name = "A" } }, {}, nil)
	plan.setKind(one, 0, "loop1")
	eq(plan.buildable(one, one.groups[1]), false)
end)

test("codec: the three kinds survive the savegame form; an old save's loop is the loop both ways", function()
	local st = plan.fresh(1, 2, { { x = 0, y = 0, name = "A" } }, {}, nil)
	for _, k in ipairs({ "p2p", "loop1", "loop" }) do
		st.groups[1].kind = k
		local back = assert(codec.planFromText(assert(codec.planToText(st, W))))
		eq(back.groups[1].kind, k)
	end
	-- what a save from before the one-way loop holds
	local saved = codec.toSaved(st, W)
	saved.groups[1].kind = "loop"
	eq(codec.fromSaved(saved).groups[1].kind, "loop")
	eq(plan.lineCount(codec.fromSaved(saved).groups[1].kind), 2)
	saved.groups[1].kind = "zigzag"
	eq(codec.fromSaved(saved).groups[1].kind, "loop", "an unknown kind reads as the loop both ways")
	st.groups[1].kind = "zigzag"
	eq(codec.toSaved(st, W).groups[1].kind, "loop")
end)

------------------------------------------------------------------------
-- the tram's extra track: where it turns back, the way to the depot
------------------------------------------------------------------------

-- A street from node a to node b (positions in pa, pb).
local function st(id, a, pa, b, pb, more)
	local e = { id = id, node0 = a, node1 = b, x0 = pa[1], y0 = pa[2], x1 = pb[1], y1 = pb[2] }
	for k, v in pairs(more or {}) do e[k] = v end
	return e
end
-- The main street H - A - B - C - D along y = 0, a stop at x = 150 on B-C,
-- a block over B-C (B - E - F - C, one round 400 m) and D an end 300 m
-- from the stop; H is an end 550 m away, beyond the reach.
local P_ = { H = { -400, 0 }, A = { 0, 0 }, B = { 100, 0 }, C = { 200, 0 }, D = { 450, 0 },
	E = { 100, 100 }, F = { 200, 100 }, G = { 200, -30 } }
local function turnStreets(opts)
	opts = opts or {}
	local list = {
		st(1, "H", P_.H, "A", P_.A), st(2, "A", P_.A, "B", P_.B), st(3, "B", P_.B, "C", P_.C),
		st(4, "C", P_.C, "D", P_.D, opts.dCon and { con = true } or nil),
	}
	if not opts.noBlock then
		list[#list + 1] = st(5, "B", P_.B, "E", P_.E)
		list[#list + 1] = st(6, "E", P_.E, "F", P_.F)
		list[#list + 1] = st(7, "F", P_.F, "C", P_.C)
	end
	if opts.stub then list[#list + 1] = st(8, "C", P_.C, "G", P_.G) end
	return list
end
local function turnAt(streets, reach, inside)
	local g = roads.graph(streets)
	local from = roads.snap(g, 150, 0, 80)
	return roads.turnaround(g, from, reach, inside)
end
local function idsOf(list) return table.concat(list, ",") end

test("turnaround: an end very near wins over a near loop", function()
	local t = turnAt(turnStreets({ stub = true }), 300)
	eq(t.kind, "end")
	near(t.cost, 2 * (50 + 30), 1e-9, "twice the way to the end")
	eq(idsOf(t.edges), "3,8", "the stop's street, then the one that ends")
end)

test("turnaround: a near loop round the block wins over a far end", function()
	local t = turnAt(turnStreets(), 300)
	eq(t.kind, "loop")
	near(t.cost, 400, 1e-9, "one round")
	eq(t.edges[1], 3, "the stop's street first")
	local set = {}
	for _, id in ipairs(t.edges) do set[id] = true end
	truthy(set[5] and set[6] and set[7], "round the block")
	eq(#t.edges, 4)
end)

test("turnaround: with no loop, the far end", function()
	local t = turnAt(turnStreets({ noBlock = true }), 300)
	eq(t.kind, "end")
	near(t.cost, 600, 1e-9)
	eq(idsOf(t.edges), "3,4")
end)

test("turnaround: the reach is a limit; roads.TURN_REACH by default", function()
	eq(roads.TURN_REACH, 300)
	eq(turnAt(turnStreets({ noBlock = true }), 299), nil, "the end 300 m off is out of reach")
	-- the round is at most twice the reach: 300 m from C back to B
	eq(turnAt(turnStreets(), 149), nil)
	eq(turnAt(turnStreets(), 150).kind, "loop")
	local keep = roads.TURN_REACH
	roads.TURN_REACH = 100
	local ok, t = pcall(turnAt, turnStreets({ noBlock = true }), nil)
	roads.TURN_REACH = keep
	truthy(ok, tostring(t))
	eq(t, nil, "the default reach is read when the call is made")
end)

test("turnaround: no end at the rim of the read, none at a construction's street", function()
	local inside = function(x, y) return x < 400 end
	eq(turnAt(turnStreets({ noBlock = true }), 300, inside), nil, "D is outside what was read")
	eq(turnAt(turnStreets({ noBlock = true, dCon = true }), 300), nil, "D is the end of a depot's own street")
	-- the loop is still found with D a construction's
	eq(turnAt(turnStreets({ dCon = true }), 300).kind, "loop")
end)

test("turnaround: a one-way stop street goes round its way only; nil, empty and junk", function()
	local list = turnStreets({ noBlock = true })
	list[3].dir = 1 -- B -> C only: the way to D, not back to A
	local t = turnAt(list, 300)
	eq(t.kind, "end")
	eq(idsOf(t.edges), "3,4")
	eq(roads.turnaround(nil, nil), nil)
	eq(roads.turnaround(roads.graph({}), { edge = 1, t = 0 }), nil)
	eq(roads.turnaround(roads.graph(turnStreets()), { edge = 99, t = 0 }), nil)
end)

test("reachLine: the shortest way from a depot's way out to a line's street; entryNodes", function()
	local list = turnStreets()
	-- a depot below B: its own street Z - X (con), X - Y - B the town's
	list[#list + 1] = st(20, "Z", { 100, -260 }, "X", { 100, -200 }, { con = true })
	list[#list + 1] = st(21, "X", { 100, -200 }, "Y", { 100, -100 })
	list[#list + 1] = st(22, "Y", { 100, -100 }, "B", P_.B)
	local g = roads.graph(list)
	eq(idsOf(roads.entryNodes(g, { "Z", "X" })), "X", "Z is the depot's own")
	eq(idsOf(roads.entryNodes(g, { "nope" }, 100, -120, 80)), "Y", "the nearest node of a town street")
	eq(#roads.entryNodes(g, { "nope" }, 5000, 5000, 80), 0)
	local w = roads.reachLine(g, { "X" }, { [6] = true })
	-- X - Y - B - E (300) beats X - Y - B - C - F (400)
	near(w.d, 300, 1e-9)
	eq(idsOf(w.edges), "21,22,5", "to the line's street, that street not included")
	w = roads.reachLine(g, { "X" }, { [21] = true })
	eq(w.d, 0, "on the line already")
	eq(#w.edges, 0)
	eq(roads.reachLine(g, { "X" }, {}), nil)
	eq(roads.reachLine(g, {}, { [3] = true }), nil)
	eq(roads.reachLine(g, { "Z" }, { [3] = true }), nil, "only over the depot's own street: not taken")
	-- unconnected
	local lone = roads.graph({ st(1, "a", { 0, 0 }, "b", { 10, 0 }), st(2, "c", { 50, 0 }, "d", { 60, 0 }) })
	eq(roads.reachLine(lone, { "a" }, { [2] = true }), nil)
end)

------------------------------------------------------------------------
-- BHP-12: a construction's own streets (a bus station's, a depot's) are
-- no way to drive along and get no track; a hub inside one starts at its
-- way out (e2e: probe-bhp-shot-1, edge 44178 of construction 39005)
------------------------------------------------------------------------

-- The town's street W - K - N - E along y = 0, a street Q - R behind the
-- station (30 m from its centre, nearer than K), and a bus station whose
-- centre is (0, -50): its own streets F - K (44178, F its frozen node, K
-- where it meets the town) and F - G (44313).
local function terminalStreets(more)
	local list = {
		st(4601, "W", { -200, 0 }, "K", { 0, 0 }), st(4602, "K", { 0, 0 }, "N", { 300, 0 }),
		st(4603, "N", { 300, 0 }, "E", { 600, 0 }),
		st(4606, "Q", { -100, -80 }, "R", { 100, -80 }),
		st(44178, "F", { 0, -30 }, "K", { 0, 0 }, { con = true }),
		st(44313, "F", { 0, -30 }, "G", { 30, -60 }, { con = true }),
	}
	for _, e in ipairs(more or {}) do list[#list + 1] = e end
	return list
end

test("BHP-12 snap: a point nearest a construction's street is tied to the construction's way out", function()
	local g = roads.graph(terminalStreets())
	local s = roads.snap(g, 0, -50, roads.SNAP_HUB)
	eq(s.node, "K", "the node where the station's streets meet the town's")
	eq(s.x, 0)
	eq(s.y, 0)
	near(s.d, 50, 1e-9)
	local e = g.edges[s.edge]
	truthy(not e.con, "the point is on a town street")
	truthy(e.n0 == "K" or e.n1 == "K")
	eq(s.t, e.n0 == "K" and 0 or 1)
	-- a stop on a town street next to the station stays on its street
	local stop = roads.snap(g, 150, 0, roads.SNAP_STOP)
	eq(g.edges[stop.edge].id, 4602)
	eq(stop.node, nil)
	-- the street behind is nearer than any construction's street: taken
	local behind = roads.snap(g, 50, -90, roads.SNAP_STOP)
	eq(g.edges[behind.edge].id, 4606)
	-- a construction that meets no town street: the nearest town street
	local lone = roads.graph({ st(1, "a", { 0, 0 }, "b", { 0, 10 }, { con = true }),
		st(2, "c", { 100, 0 }, "d", { 100, 10 }) })
	eq(lone.edges[roads.snap(lone, 0, 5, 200).edge].id, 2)
	eq(roads.snap(lone, 0, 5, 50), nil, "and none within the reach")
end)

test("BHP-12 ways: a way from a station hub starts at its way out, never along its own streets", function()
	local g = roads.graph(terminalStreets())
	local r = roads.router(g)
	local w = r.way({ x = 0, y = -50, snap = roads.SNAP_HUB }, { x = 500, y = 0, snap = roads.SNAP_STOP })
	truthy(w, "a way")
	near(w.d, 500, 1e-9, "from K along the street")
	eq(idsOf(w.edges), "4602,4603")
	eq(w.points[1].x, 0)
	eq(w.points[1].y, 0, "the map's line leaves the station at K")
	-- and back
	local back = r.way({ x = 500, y = 0, snap = roads.SNAP_STOP }, { x = 0, y = -50, snap = roads.SNAP_HUB })
	eq(idsOf(back.edges), "4603,4602")
	near(back.d, 500, 1e-9)
	for _, way in ipairs({ w, back }) do
		for _, id in ipairs(way.edges) do truthy(id ~= 44178 and id ~= 44313, "never a station's street") end
	end
end)

test("BHP-12 ways: no way runs through a construction between two of its ways out", function()
	-- a station with two ways out, K1 and K2, joined only by its own street;
	-- the town's streets reach K2 the long way round
	local list = {
		st(1, "K1", { 0, 0 }, "K2", { 100, 0 }, { con = true }),
		st(2, "A", { -100, 0 }, "K1", { 0, 0 }), st(3, "K2", { 100, 0 }, "B", { 200, 0 }),
	}
	local g = roads.graph(list)
	local r = roads.router(g)
	eq(r.way({ x = -50, y = 0 }, { x = 150, y = 0 }), false, "through the station is no way")
	-- the buses' graph: a bus may drive through (nothing is laid on its ways)
	local bus = roads.router(roads.graph(list, nil, { throughCon = true }))
	local bw = bus.way({ x = -50, y = 0 }, { x = 150, y = 0 })
	truthy(bw, "a bus drives through the station")
	near(bw.d, 200, 1e-9)
	-- the same point tied to a way out: no street of its own
	local hubP = { x = 0, y = -50, snap = roads.SNAP_HUB }
	local same = roads.router(roads.graph(terminalStreets())).way(hubP, hubP)
	eq(same.d, 0)
	eq(#same.edges, 0)
	list[#list + 1] = st(4, "A", { -100, 0 }, "C", { -100, 200 })
	list[#list + 1] = st(5, "C", { -100, 200 }, "B", { 200, 0 })
	g = roads.graph(list)
	r = roads.router(g)
	local w = r.way({ x = -50, y = 0 }, { x = 150, y = 0 })
	truthy(w, "round by the town's streets")
	for _, id in ipairs(w.edges) do truthy(id ~= 1, "not the station's street") end
end)

test("BHP-12 track.reserve: a construction's street is never laid, even when a way names it", function()
	local trackMod = require(P .. "track.lua")
	local byId = {}
	for _, e in ipairs(terminalStreets()) do e.track = "none"; byId[e.id] = e end
	local r = trackMod.reserve({ { 44178, 4602 }, { 44313 } }, byId, "electric")
	eq(#r.lay, 1)
	eq(r.lay[1].id, 4602)
	eq(#r.laid, 0)
	byId[44178].track = "electric"
	eq(#trackMod.reserve({ { 44178 } }, byId, "electric").laid, 0, "nor counted as laid")
	-- nil and empty
	eq(#trackMod.reserve(nil, byId, "plain").lay, 0)
	eq(#trackMod.reserve({ {} }, nil, "plain").lay, 0)
end)

------------------------------------------------------------------------
-- cargo stops, the stop's tooltip, the ranges (2026-11-30)
------------------------------------------------------------------------

test("present: cargoOnly takes a stop of cargo lines only or a cargo station; mixed, none and unknown stay in", function()
	-- cargo lines only (trucks at a street stop)
	eq(present.cargoOnly({ passengers = 0, cargo = 2, unknown = 0 }), true)
	-- a cargo station, whatever stops there
	eq(present.cargoOnly({ station = true }), true)
	eq(present.cargoOnly({ station = true, passengers = 1 }), true)
	-- passengers and cargo: a bus stop trucks use too
	eq(present.cargoOnly({ passengers = 1, cargo = 3, unknown = 0 }), false)
	-- no lines at all
	eq(present.cargoOnly({ passengers = 0, cargo = 0, unknown = 0 }), false)
	-- a line with no vehicles yet may become a bus line
	eq(present.cargoOnly({ passengers = 0, cargo = 1, unknown = 1 }), false)
	-- nil, empty, junk
	eq(present.cargoOnly(nil), false)
	eq(present.cargoOnly({}), false)
	eq(present.cargoOnly({ cargo = 0 / 0 }), false)
	eq(present.cargoOnly({ cargo = userdata() }), false)
	eq(present.cargoOnly("cargo"), false)
end)

test("present: stationLabel is the name with its kind, the kind alone without a name", function()
	eq(present.stationLabel("Bromley South", "station"), "Bromley South (station)")
	eq(present.stationLabel("渋谷", "駅"), "渋谷 (駅)")
	-- no name the game gave (nil, empty, junk): the kind still says what it is
	eq(present.stationLabel(nil, "station"), "station")
	eq(present.stationLabel("", "station"), "station")
	eq(present.stationLabel(userdata(), "station"), "station")
	eq(present.stationLabel({}, "station"), "station")
	eq(present.stationLabel("A", nil), "A ()")
end)

test("present: stationName is the name alone, the kind without a name (the map's train station mark)", function()
	eq(present.stationName("Bewdley 貨物駅", "駅"), "Bewdley 貨物駅")
	eq(present.stationName(nil, "駅"), "駅")
	eq(present.stationName("", "駅"), "駅")
	eq(present.stationName(userdata(), "駅"), "駅")
	eq(present.stationName({}, "駅"), "駅")
	eq(present.stationName(nil, nil), "")
end)

test("present: stopTip lists the lines under the name and the reach, none for no lines", function()
	eq(present.stopTip("Old stop", "40 people", { "Bus 1", "Truck 2" }), "Old stop\n40 people\nBus 1\nTruck 2")
	eq(present.stopTip("Old stop", "40 people", {}), "Old stop\n40 people")
	eq(present.stopTip("Old stop", "40 people", nil), "Old stop\n40 people")
	-- junk in the list is left out
	eq(present.stopTip("A", "r", { "L", 5, "", userdata() }), "A\nr\nL")
	-- no reach text: no line of it (the stops tab)
	eq(present.stopTip(nil, nil, nil), "")
	eq(present.stopTip("A", nil, { "Bus 1" }, nil, "click"), "A\nBus 1\nclick")
end)

-- spec 11.26 5a: the legend's words of what the mouse does moved to the
-- end of the marks' tooltips, only what works on that mark
test("present: stopTip ends with the tab's actions line", function()
	local keys = {
		-- spec 11.42: the stops tab's click does nothing (the stop info is
		-- taken down): the menu for a stop and the ×, nothing on the hub;
		-- spec 11.95: the hub's menu on the lines tab
		{ "stops", "stop", "BHP_ACT_MENU" }, { "stops", "excluded", "BHP_ACT_MENU" }, { "stops", "hub", nil },
		{ "stops", "loose", nil },
		{ "lines", "stop", "BHP_ACT_LINES" }, { "lines", "loose", "BHP_ACT_LOOSE" }, { "lines", "hub", "BHP_ACT_MENU" },
		{ "lines", "excluded", nil }, { nil, "stop", "BHP_ACT_LINES" }, { "stops", nil, nil }, { "stops", "rail", nil },
	}
	for _, k in ipairs(keys) do
		eq(present.actionsKey(k[1], k[2]), k[3], tostring(k[1]) .. " " .. tostring(k[2]))
	end
	-- last, after the lines and the note
	eq(present.stopTip("A", "r", { "L1" }, "note", "act"), "A\nr\nL1\nnote\nact")
	eq(present.stopTip("A", "r", nil, nil, "act"), "A\nr\nact")
	eq(present.stopTip("A", "r", nil, "note", nil), "A\nr\nnote")
	-- junk or empty: left out
	eq(present.stopTip("A", "r", nil, "", userdata()), "A\nr")
	eq(present.stopTip("A", "r", nil, 5, ""), "A\nr")
end)

-- A plan of three town stops (entities 301..303) and one new stop.
local function cargoPlan(hasLines)
	return plan.fresh(7, 2, { { x = 0, y = 0, name = "N" } }, {
		{ id = "g301", x = 100, y = 0, name = "Trucks", entity = 301 },
		{ id = "g302", x = 200, y = 0, name = "Mixed", entity = 302 },
		{ id = "g303", x = 300, y = 0, name = "Empty", entity = 303 },
	}, { kind = "cand", id = 55 }, hasLines)
end

test("plan: excludeCargo takes the cargo-only stops out, not the mixed one, not one without lines", function()
	local s = cargoPlan(false)
	eq(plan.excludeCargo(s, { [301] = true }, false), 1)
	eq(plan.stop(s, "g301").excluded, true)
	eq(plan.stop(s, "g301").cargoOut, true)
	eq(plan.stop(s, "g302").excluded, false)
	eq(plan.stop(s, "g303").excluded, false)
	eq(plan.stop(s, "n1").excluded, false)
	-- read again: nothing more to do
	eq(plan.excludeCargo(s, { [301] = true }, false), 0)
	-- the saved plan keeps why it is out
	local back = assert(codec.fromSaved(codec.toSaved(s)))
	eq(plan.stop(back, "g301").cargoOut, true)
	eq(plan.stop(back, "g301").excluded, true)
	eq(plan.stop(back, "g302").cargoOut, nil)
end)

test("plan: a cargo stop the player put back is not excluded again when the plan is read again", function()
	for _, how in ipairs({ "restore", "click", "newgroup" }) do
		local s = cargoPlan(false)
		plan.excludeCargo(s, { [301] = true }, false)
		if how == "restore" then truthy(plan.restore(s, "g301", false))
		elseif how == "click" then truthy(plan.join(s, "g301"))
		else truthy(plan.newGroupFrom(s, "g301")) end
		local st = plan.stop(s, "g301")
		eq(st.excluded, false, how)
		eq(st.kept, true, how)
		eq(st.cargoOut, nil, how)
		-- the next open (through the save) reads it as cargo only again
		local back = assert(codec.fromSaved(codec.toSaved(s)))
		eq(plan.excludeCargo(back, { [301] = true }, false), 0, how)
		eq(plan.stop(back, "g301").excluded, false, how)
		eq(plan.stop(back, "g301").kept, true, how)
	end
	-- a stop the player excluded by hand and put back is kept too
	local s = cargoPlan(false)
	plan.exclude(s, "g302")
	plan.restore(s, "g302", false)
	eq(plan.stop(s, "g302").kept, true)
	-- a stop that was never out is not kept by joining a group
	local t = cargoPlan(false)
	truthy(plan.newGroupFrom(t, "g302"))
	eq(plan.stop(t, "g302").kept, nil)
end)

test("regression: a stop excluded by hand, then only cargo stops there, put back: it stays in at the next open", function()
	for _, how in ipairs({ "restore", "click", "newgroup" }) do
		local s = cargoPlan(false)
		truthy(plan.exclude(s, "g302"), how)
		-- trucks only stop there now: excludeCargo leaves it as the player's
		eq(plan.excludeCargo(s, { [302] = true }, false), 0, how)
		eq(plan.stop(s, "g302").cargoOut, nil, how)
		if how == "restore" then truthy(plan.restore(s, "g302", false))
		elseif how == "click" then truthy(plan.join(s, "g302"))
		else truthy(plan.newGroupFrom(s, "g302")) end
		eq(plan.stop(s, "g302").excluded, false, how)
		eq(plan.stop(s, "g302").kept, true, how)
		local back = assert(codec.fromSaved(codec.toSaved(s)))
		eq(plan.excludeCargo(back, { [302] = true }, false), 0, how)
		eq(plan.stop(back, "g302").excluded, false, how)
	end
	-- excluded by hand and not put back: it stays out, not kept
	local s = cargoPlan(false)
	plan.exclude(s, "g302")
	local back = assert(codec.fromSaved(codec.toSaved(s)))
	eq(plan.excludeCargo(back, { [302] = true }, false), 0)
	eq(plan.stop(back, "g302").excluded, true)
	eq(plan.stop(back, "g302").kept, nil)
	-- no stop, nil: nothing put back, nothing kept
	eq(plan.restore(s, nil, false), false)
	eq(plan.restore(s, "g999", false), false)
end)

test("plan: excludeCargo puts back a stop it took out once more than cargo stops there; not one the player excluded", function()
	local s = cargoPlan(false)
	plan.excludeCargo(s, { [301] = true }, false)
	-- a bus line stops there now
	eq(plan.excludeCargo(s, {}, false), 1)
	local st = plan.stop(s, "g301")
	eq(st.excluded, false)
	eq(st.cargoOut, nil)
	eq(st.group, s.groups[1].id, "back in the group it was in")
	-- excluded by the player: stays out when its cargo is gone
	plan.exclude(s, "g302")
	eq(plan.excludeCargo(s, {}, false), 0)
	eq(plan.stop(s, "g302").excluded, true)
end)

test("plan: excludeCargo leaves the hub's stop, and takes nil and empty", function()
	local s = cargoPlan(false)
	truthy(plan.setHub(s, { kind = "stop", id = "g301" }))
	eq(plan.excludeCargo(s, { [301] = true }, false), 0)
	eq(plan.stop(s, "g301").excluded, false)
	eq(plan.excludeCargo(nil, { [301] = true }), 0)
	eq(plan.excludeCargo({}, nil), 0)
	eq(plan.excludeCargo(cargoPlan(false), nil, false), 0)
	-- a stop not in the game (no entity) is never cargo
	local t = cargoPlan(false)
	eq(plan.excludeCargo(t, { [301] = true, [0] = true }, false), 1)
	eq(plan.stop(t, "n1").excluded, false)
end)

test("plan: excludeCargo of every stop keeps a group to put them back into", function()
	local s = plan.fresh(7, 2, {}, { { id = "g301", x = 0, y = 0, entity = 301 } }, nil, false)
	eq(plan.excludeCargo(s, { [301] = true }, false), 1)
	truthy(#s.groups >= 1)
	truthy(plan.restore(s, "g301", false))
	truthy(plan.group(s, plan.stop(s, "g301").group), "the stop is back in a group")
end)

test("proto: ranges takes show on / off or nothing, and its answer and the state carry the toggle", function()
	truthy(proto.COMMANDS.ranges, "no ranges command")
	eq(proto.COMMANDS.ranges.tag, "changes")
	eq(proto.COMMANDS.ranges.planner, true)
	eq(proto.check("ranges", { show = "on" }).show, "on")
	eq(proto.check("ranges", {}).show, nil)
	local bad, why = proto.check("ranges", { show = true })
	eq(bad, nil)
	truthy(tostring(why):find("on, off", 1, true), why)
	local a = proto.answer({ seq = 3, op = "ranges", changed = true, showRanges = false })
	eq(a.showRanges, false)
	eq(a.changed, true)
end)

test("proto: the state's stops carry their lines and cargo mark, the map its ranges and marks", function()
	local st = cargoPlan(false)
	plan.excludeCargo(st, { [301] = true }, false)
	local ui = { town = 7, open = true, unsorted = {}, showRanges = true,
		stopInfo = { g301 = { lines = { "Truck 1" }, cargo = true }, g302 = { lines = { "Bus 1", "Truck 1" }, cargo = false },
			g303 = { lines = {}, cargo = false } },
		map = { ranges = 4, rangesOn = true, planned = 1, toPlaceCount = 2 } }
	local s = proto.state({ town = 7, name = "T", plan = st, ui = ui })
	local by = {}
	for _, x in ipairs(s.stops) do by[x.id] = x end
	eq(by.g301.cargo, true)
	eq(by.g301.cargoOut, true)
	eq(by.g301.lines[1], "Truck 1")
	eq(by.g302.cargo, nil)
	eq(#by.g302.lines, 2)
	eq(#by.g303.lines, 0)
	-- a stop not in the game: nothing read
	eq(by.n1.lines, nil)
	eq(s.excluded[1], "g301")
	eq(s.map.ranges, 4)
	eq(s.map.rangesOn, true)
	eq(s.map.planned, 1)
	eq(s.map.toPlaceCount, 2)
	eq(s.showRanges, true)
	-- without the window: no lines, no cargo read
	local w = proto.state({ town = 7, name = "T", plan = st, ui = nil })
	eq(w.stops[1].lines, nil)
	eq(w.showRanges, nil)
end)

------------------------------------------------------------------------

------------------------------------------------------------------------
-- regression BHP-22: the streets around a hub off the town's circle
------------------------------------------------------------------------

-- Newent (2026-11-30 [計測]): the town's shape (-784, 2088) radius 337, the
-- hub, Newent Underground Station, at (-1457, 1788), 737 m from the centre:
-- outside the 537 m the town's streets are read to.
local NEWENT = { x = -784, y = 2088, radius = 337 }
local NEWENT_HUB = { id = 76679, x = -1457, y = 1788 }

test("regression BHP-22: readAreas adds a circle round a hub off the town's circle only", function()
	local a = roads.readAreas(NEWENT, { NEWENT_HUB }, 200)
	eq(#a, 2)
	near(a[1].r, 537)
	eq(a[2].hub, 76679)
	eq(a[2].x, -1457)
	eq(a[2].r, roads.HUB_READ)
	truthy(roads.HUB_READ >= roads.SNAP_HUB, "the hub's circle reaches its snap")
	-- a hub whose SNAP_HUB circle is inside the town's read adds nothing
	-- (it finds its street there); one whose snap circle crosses the rim does
	a = roads.readAreas(NEWENT, { { id = 1, x = -784, y = 2088 }, { id = 2, x = -784 + 400, y = 2088 },
		{ id = 3, x = -784 + 300, y = 2088 } }, 200)
	eq(#a, 2)
	eq(a[2].hub, 2)
	-- nil, empty, broken
	eq(#roads.readAreas(nil, { NEWENT_HUB }), 0)
	eq(#roads.readAreas({}, { NEWENT_HUB }), 0)
	eq(#roads.readAreas({ x = 0, y = 0, radius = 0 / 0 }, {}), 0)
	eq(#roads.readAreas(NEWENT, nil), 1)
	eq(#roads.readAreas(NEWENT, {}), 1)
	eq(#roads.readAreas(NEWENT, { {}, { x = "a", y = 1 }, { x = 0 / 0, y = 0 }, 5, userdata() }), 1)
end)

-- a town of radius 400 at (0, 0), read 600 m round its centre
local STOP_TOWN = { x = 0, y = 0, radius = 400 }
local function stopCircles(stops, hubs, depots, shape)
	local out = {}
	for _, a in ipairs(roads.readAreas(shape or STOP_TOWN, hubs or {}, 200, nil, depots or {}, stops)) do
		if a.stop then out[#out + 1] = a end
	end
	return out
end
local function tramStop(id, x, y) return { entity = id, x = x, y = y, tramOnly = true } end

test("spec 11.76: readAreas adds a circle reaching into the town's for a tram-only stop past its read, up to 900 m past it", function()
	for _, c in ipairs({ { 350 }, { 450 }, { 499 }, { 550, 300 }, { 700, 300 }, { 1000, 500 }, { 1500, 1000 }, { 1501 } }) do
		local got = stopCircles({ tramStop(610, 0, c[1]) })
		eq(#got, c[2] and 1 or 0, c[1] .. " m: circles")
		if c[2] then
			eq(got[1].stop, 610); eq(got[1].y, c[1]); near(got[1].r, c[2])
		end
	end
	-- a stop buses use too, none, junk: the town's circle alone, as before
	local all = roads.readAreas(STOP_TOWN, {}, 200, nil, {}, { { entity = 1, x = 0, y = 900 } })
	eq(#all, 1)
	for _, bad in ipairs({ {}, { {} }, { { tramOnly = true } }, { { tramOnly = true, x = 0 / 0, y = 1 } },
		{ { tramOnly = true, x = "a", y = 1 } }, { 5, userdata() } }) do
		eq(#stopCircles(bad), 0)
	end
	eq(#stopCircles(nil), 0); eq(#stopCircles(userdata()), 0)
	eq(#roads.readAreas(nil, {}, 200, nil, {}, { tramStop(1, 0, 900) }), 0)
end)

test("spec 11.76: the farthest stop's circle takes in the nearer ones the same way; those of other sides and beside a hub's circle get their own", function()
	local function read(stops, hubs)
		local all = roads.readAreas(STOP_TOWN, hubs or {}, 200, nil, {}, stops)
		for _, s in ipairs(stops) do truthy(roads.pointRead(all, s.x, s.y), "stop " .. s.entity .. " not read") end
	end
	-- three the same way: one
	local list = { tramStop(1, 0, 620), tramStop(2, 0, 800), tramStop(3, 30, 1000) }
	local got = stopCircles(list)
	eq(#got, 1); eq(got[1].stop, 3); read(list)
	-- three by the rim, one 700 m past it another way
	list = { tramStop(1, 0, 560), tramStop(2, -560, 0), tramStop(3, 0, -560), tramStop(4, 1300, 0) }
	read(list)
	eq(stopCircles(list)[1].stop, 4, "the farthest first")
	-- 500 m past the rim on every side: all four
	list = { tramStop(1, 0, 1100), tramStop(2, 0, -1100), tramStop(3, 1100, 0), tramStop(4, -1100, 0) }
	eq(#stopCircles(list), 4); read(list)
	-- beside a hub candidate 500 m past the rim: the hub's own circle does
	-- not reach the town, so it does not do for the stop
	list = { tramStop(1, 0, 1100) }
	got = stopCircles(list, { { id = 9, x = 20, y = 1100 } })
	eq(#got, 1); near(got[1].r, 600); read(list, { { id = 9, x = 20, y = 1100 } })
end)

test("spec 11.76: past the area all the stops' circles may read the largest goes, the nearer stops keep theirs", function()
	-- two 900 m past the rim, on both sides: 2 x 3.14 km2, over 6
	local list = { tramStop(1, 0, 1500), tramStop(2, 0, -1500), tramStop(3, 0, 700) }
	local got = stopCircles(list)
	eq(#got, 2); eq(got[1].stop, 2, "one of the two stays")
	eq(got[2].stop, 3, "the near one the lost circle took in gets its own")
	local all = roads.readAreas(STOP_TOWN, {}, 200, nil, {}, list)
	eq(roads.pointRead(all, 0, 1500), false); eq(roads.pointRead(all, 0, 700), true); eq(roads.pointRead(all, 0, -1500), true)
	local sum = 0
	for _, a in ipairs(got) do sum = sum + math.pi * a.r * a.r end
	truthy(sum <= roads.STOP_AREA_MAX)
	-- a circle that does not reach the town's says nothing
	eq(roads.pointRead({ { x = 0, y = 0, r = 600 }, { x = 0, y = 1100, r = 300, hub = 9 } }, 0, 1100), false)
	eq(roads.pointRead(nil, 0, 0), true); eq(roads.pointRead({}, 0, 0), true); eq(roads.pointRead(all, nil, 0), false)
end)

test("regression BHP-22: inAreas is inside any circle; nil, empty and NaN are outside", function()
	local a = roads.readAreas(NEWENT, { NEWENT_HUB }, 200)
	truthy(roads.inAreas(a, -784, 2088))
	truthy(roads.inAreas(a, -1457 + 250, 1788), "near the hub")
	truthy(not roads.inAreas(a, -1457 - 350, 1788), "past the hub's circle")
	truthy(not roads.inAreas(nil, 0, 0))
	truthy(not roads.inAreas({}, 0, 0))
	truthy(not roads.inAreas(a, 0 / 0, 0))
	truthy(not roads.inAreas(a, nil, nil))
end)

test("regression BHP-22: mergeStreets keeps each edge once, the town's first, marks the hub's", function()
	local town = { { id = 1, node0 = 1, node1 = 2, x0 = 0, y0 = 0, x1 = 100, y1 = 0, free = true },
		{ id = 2, node0 = 2, node1 = 3, x0 = 100, y0 = 0, x1 = 200, y1 = 0, free = true } }
	local hub = { { id = 2, node0 = 2, node1 = 3, x0 = 100, y0 = 0, x1 = 200, y1 = 0, free = false, con = true },
		{ id = 3, node0 = 3, node1 = 4, x0 = 200, y0 = 0, x1 = 300, y1 = 0, free = true } }
	local other = { { id = 3, node0 = 3, node1 = 4, x0 = 200, y0 = 0, x1 = 300, y1 = 0, free = true } }
	local out = roads.mergeStreets({ town, hub, other })
	eq(#out, 3, "the edge both reads have, once")
	eq(out[1].hubArea, nil)
	eq(out[2].id, 2)
	eq(out[2].hubArea, nil, "the town's edge stays the town's")
	eq(out[2].con, true, "a construction's street as the hub's read tells it")
	eq(out[2].free, false, "and takes no stop")
	eq(out[3].id, 3)
	eq(out[3].hubArea, true)
	-- nil, empty, junk
	eq(#roads.mergeStreets(nil), 0)
	eq(#roads.mergeStreets({}), 0)
	eq(#roads.mergeStreets({ {}, nil, {} }), 0)
	eq(#roads.mergeStreets({ { 5, "x", userdata() } }), 0)
	-- an edge with no id is kept (read.streets always gives one)
	eq(#roads.mergeStreets({ { { node0 = 1, node1 = 2 } }, { { node0 = 1, node1 = 2 } } }), 2)
end)

test("regression BHP-22: a hub 737 m off the centre is tied to the roads once its streets are read", function()
	-- a street of the town running out towards the hub, crossing the read's
	-- rim, and the hub's own street 73 m from it (as Newent's 85427)
	local function street(id, n0, n1, x0, y0, x1, y1)
		return { id = id, node0 = n0, node1 = n1, x0 = x0, y0 = y0, x1 = x1, y1 = y1, free = true }
	end
	local townRead = { street(1, 1, 2, -784, 2088, -1000, 1990), street(2, 2, 3, -1000, 1990, -1250, 1880) }
	local hubRead = { street(2, 2, 3, -1000, 1990, -1250, 1880), street(3, 3, 4, -1250, 1880, -1440, 1720) }
	local g = roads.graph(townRead)
	eq(roads.snap(g, NEWENT_HUB.x, NEWENT_HUB.y, roads.SNAP_HUB), nil, "the town's read alone: off the roads")
	local merged = roads.mergeStreets({ townRead, hubRead })
	eq(#merged, 3)
	g = roads.graph(merged)
	local sp = roads.snap(g, NEWENT_HUB.x, NEWENT_HUB.y, roads.SNAP_HUB)
	truthy(sp and sp.d < 80, "the hub on its street")
	local r = roads.router(g)
	local hubPt = { x = NEWENT_HUB.x, y = NEWENT_HUB.y, snap = roads.SNAP_HUB }
	local stop = { x = -900, y = 2040, snap = roads.SNAP_STOP }
	r.prepare({ hubPt, stop })
	truthy(r.way(hubPt, stop), "a way from the hub to a stop of the town")
	truthy(r.way(stop, hubPt), "and back")
end)

------------------------------------------------------------------------
-- e2e_proto: the read-only commands series, paths and linestops
------------------------------------------------------------------------
test("proto: series, paths and linestops check their arguments", function()
	truthy(proto.check("series", nil))
	local a = assert(proto.check("series", { kind = "route", group = 0, points = false, limit = 5 }))
	eq(a.points, false)
	truthy(errOf("series", { kind = "lines" }):find("kind must be", 1, true))
	truthy(errOf("series", { points = "yes" }):find("true or false", 1, true))
	errOf("series", { points = 1 })
	errOf("series", { limit = 0 })
	errOf("series", { town = 1 })
	truthy(proto.check("paths", { group = 1, k = 2, points = true }))
	errOf("paths", { k = 0 })
	truthy(proto.check("linestops", { town = 5, group = 0 }))
	errOf("linestops", { group = -1 })
	eq(proto.COMMANDS.series.tag, "reads")
	eq(proto.COMMANDS.paths.planner, true)
	eq(proto.DUMP_OPS.series and proto.DUMP_OPS.paths and not proto.DUMP_OPS.linestops, true)
	truthy(proto.ASK_KEY ~= proto.REQ_KEY and proto.DUMP_KEY ~= proto.REP_KEY and proto.ASK_KEY ~= proto.DUMP_KEY)
end)

test("proto: a line's stops from its order, as the game lists them", function()
	eq(table.concat(proto.lineOrder("p2p", { "a", "b", "c" }, 1), ","), "hub,a,b,c,b,a")
	eq(table.concat(proto.lineOrder("loop1", { "a", "b", "c" }, 1), ","), "hub,a,b,c")
	eq(table.concat(proto.lineOrder("loop", { "a", "b", "c" }, 2), ","), "hub,c,b,a")
	eq(table.concat(proto.lineOrder("p2p", { "a" }, 1), ","), "hub,a")
	eq(table.concat(proto.lineOrder("p2p", {}, 1), ","), "hub")
	eq(proto.lineOrder("p2p", nil, 1), nil)
end)

local function lsPlan()
	return {
		town = 1, option = 2, hub = { kind = "stop", id = "n9" }, current = 0,
		stops = { { id = "n1", entity = 11, x = 0, y = 0 }, { id = "n2", entity = 12, x = 0, y = 0 },
			{ id = "n9", entity = 19, x = 0, y = 0 }, { id = "n3", x = 0, y = 0 } },
		groups = {
			{ id = 0, name = "G", kind = "loop", lines = { 501, 502 }, builtOrder = { "n1", "n2" }, built = "x" },
			{ id = 1, name = "H", kind = "p2p", lines = { 503 } },
		},
	}
end

test("proto: linestops sets each line's game stops beside the built order, a stop hub too", function()
	local game = { [501] = { { group = 19 }, { group = 11 }, { group = 12 } },
		[502] = { { group = 19 }, { group = 11 }, { group = 12 } } }
	local r = assert(proto.linestops({ town = 1, plan = lsPlan(), lineStops = function(l) return game[l] end,
		mapRoutes = { ["0"] = { "n2", "n1" } } }))
	eq(r.plan, true)
	eq(r.windowOpen, true)
	local g = r.groups[1]
	eq(g.lines[1].same, true, "k = 1 clockwise")
	eq(g.lines[1].game[1].stop, "hub", "the stop that is the hub")
	eq(g.lines[2].same, false, "k = 2 runs the other way")
	eq(g.lines[2].firstDiff, 2)
	eq(g.lines[2].sameRound, false)
	eq(table.concat({ g.lines[2].planned[2].stop, g.lines[2].planned[3].stop }, ","), "n2,n1")
	eq(g.mapSame, false, "the map draws another order")
	eq(g.mapFirstDiff, 2)
	-- a group built before builtOrder was kept: nothing to compare with
	local h = r.groups[2]
	eq(h.lines[1].exists, false, "line 503 not in the game")
	eq(h.lines[1].planned, nil)
	eq(h.lines[1].same, nil)
	eq(h.mapOrder, nil)
	-- no window: no map order
	r = assert(proto.linestops({ town = 1, plan = lsPlan(), lineStops = function(l) return game[l] end }))
	eq(r.windowOpen, false)
	eq(r.groups[1].mapSame, nil)
end)

test("proto: linestops without a plan, of a group not there, and with odd lists", function()
	local r = assert(proto.linestops({ town = 1 }))
	eq(r.plan, false)
	eq(#r.groups, 0)
	local _, why = proto.linestops({ town = 1, plan = lsPlan(), group = 7 })
	truthy(why:find("no group 7 (groups: 0, 1)", 1, true), why)
	-- no lineStops reader, a plan with no groups and no hub
	local p = lsPlan()
	r = assert(proto.linestops({ town = 1, plan = p, group = 0 }))
	eq(#r.groups, 1)
	eq(r.groups[1].lines[1].exists, false)
	p.groups, p.hub = {}, nil
	r = assert(proto.linestops({ town = 1, plan = p }))
	eq(#r.groups, 0)
	-- a candidate hub: its station group
	p = lsPlan()
	p.hub = { kind = "cand", id = 71 }
	r = assert(proto.linestops({ town = 1, plan = p, group = 0,
		lineStops = function(l) return l == 501 and { { group = 71 }, { group = 11 }, { group = 12 } } or nil end }))
	eq(r.groups[1].lines[1].game[1].stop, "hub")
	eq(r.groups[1].lines[1].same, true)
end)

test("proto: arrays marks the lists, empty ones too, and stops at a cycle and userdata", function()
	local marked = {}
	local function array(t) marked[t] = true return t end
	local v = { a = {}, b = { 1, 2 }, c = { x = 1 }, d = { { e = {} } } }
	proto.arrays(v, array)
	truthy(marked[v.a] and marked[v.b] and marked[v.d] and marked[v.d[1].e], "lists")
	eq(marked[v.c], nil)
	eq(marked[v], nil)
	local cyc = { n = 1 }
	cyc.self = cyc
	proto.arrays(cyc, array) -- ends (depth bound)
	local u = userdata()
	eq(proto.arrays(u, array), u)
	eq(proto.arrays(nil, array), nil)
	-- an object named as one stays an object, also when empty
	local w = { counts = {}, entries = {} }
	marked = {}
	proto.arrays(w, array, 0, { counts = true })
	eq(marked[w.counts], nil)
	truthy(marked[w.entries])
end)

------------------------------------------------------------------------
-- the groups read from the game's lines (2026-11-30, linegroups.lua)
------------------------------------------------------------------------
local linegroups = require(P .. "linegroups.lua")

local function shapeOf(seq)
	local sh = linegroups.shape(seq)
	if not sh then return nil end
	return sh.kind .. ":" .. table.concat(sh.order, ",")
end

test("linegroups: out-and-back (goes out and comes back) or a loop one way by the line's stops; others none", function()
	eq(shapeOf({ "A", "B", "C", "B" }), "p2p:B,C", "A→B→C→B")
	eq(shapeOf({ "H", "A", "B", "C", "B", "A" }), "p2p:A,B,C", "as the planner writes one")
	eq(shapeOf({ "H", "A" }), "p2p:A", "two stops: out and back")
	eq(shapeOf({ "H" }), "p2p:", "one stop")
	eq(shapeOf({ "H", "A", "B", "C" }), "loop:A,B,C")
	eq(shapeOf({ "H", "A", "B" }), "loop:A,B")
	-- turned round: an out-and-back the game's list starts midway, from
	-- the end met first
	eq(shapeOf({ "H", "A", "H", "B" }), "p2p:H,B", "A → H → B → H: out and back, turning at A and B")
	eq(shapeOf({ "A", "B", "A", "C" }), "p2p:A,C", "B → A → C → A")
	eq(shapeOf({ "B", "C", "B", "A" }), "p2p:B,A", "out and back started midway: turns at C and A")
	eq(table.concat(linegroups.shape({ "B", "C", "B", "A" }).way, ","), "C,B,A")
	eq(table.concat(linegroups.shape({ "C", "D", "C", "B", "A", "B" }).way, ","), "D,C,B,A")
	eq(table.concat(linegroups.shape({ "H", "A", "B", "C", "B", "A" }).way, ","), "H,A,B,C", "from the first stop")
	eq(shapeOf({ "A", "A" }), nil)
	eq(shapeOf({ "A", "B", "C", "B", "C" }), nil)
	eq(shapeOf({ "A", "B", "C", "A", "C", "B" }), nil, "a stop twice, no turn")
	eq(shapeOf({}), nil)
	eq(shapeOf(nil), nil)
	eq(shapeOf("x"), nil)
end)

test("linegroups: the other way round is any turn of the reversed stops (A→B→C and B→A→C)", function()
	truthy(linegroups.reverseOf({ "A", "B", "C" }, { "B", "A", "C" }), "the example")
	truthy(linegroups.reverseOf({ "A", "B", "C" }, { "C", "B", "A" }))
	truthy(linegroups.reverseOf({ "A", "B", "C" }, { "A", "C", "B" }))
	truthy(not linegroups.reverseOf({ "A", "B", "C" }, { "B", "C", "A" }), "the same way round")
	truthy(not linegroups.reverseOf({ "A", "B", "C" }, { "A", "B", "C" }))
	truthy(not linegroups.reverseOf({ "A", "B", "C" }, { "C", "B", "D" }))
	truthy(not linegroups.reverseOf({ "A", "B" }, { "A", "B", "C" }))
	truthy(not linegroups.reverseOf({ "A" }, { "A" }), "one stop is no loop")
	truthy(not linegroups.reverseOf(nil, {}))
	truthy(not linegroups.reverseOf({}, {}))
end)

-- the town: hub 1 at (0, 0); stops 11..16 around it; 90 is not the town's
local LGPOS = { [1] = { x = 0, y = 0 }, [11] = { x = 100, y = 0 }, [12] = { x = 100, y = 100 },
	[13] = { x = 0, y = 100 }, [14] = { x = -100, y = 0 }, [15] = { x = -100, y = -100 }, [16] = { x = 0, y = -100 },
	[50] = { x = 200, y = 200 } }
local function lgInput(lines, opts)
	opts = opts or {}
	local town = { [1] = true, [50] = true }
	for i = 11, 16 do town[i] = true end
	return { lines = lines, town = town, hub = opts.hub == nil and 1 or opts.hub,
		stopId = function(sg) return (sg >= 11 and sg <= 16 or (opts.hubStop and sg == 1)) and ("g" .. sg) or nil end,
		canStart = function(sg) return sg == 1 or (sg >= 11 and sg <= 16) or sg == 50 end,
		pos = function(sg) return LGPOS[sg] end }
end
local BUS = { bus = 2, tram = 0, other = 0 }

test("linegroups: each line of the town a group: out-and-back, one way; both ways when the stops without the hub are the other turned round", function()
	local r = linegroups.read(lgInput({
		[701] = { groups = { 1, 11, 12, 11 }, veh = BUS, color = { 1, 0, 0 } },
		-- 702 anticlockwise round the hub (11 → 12 → 13), 703 the other way
		-- round, started elsewhere and without the hub (12, 11, 13)
		[702] = { groups = { 1, 11, 12, 13 }, veh = { bus = 1, tram = 0, other = 0 }, color = { 0, 1, 0 } },
		[703] = { groups = { 12, 11, 13 }, veh = { bus = 3, tram = 0, other = 0 }, color = { 0, 0, 1 } },
		[704] = { groups = { 1, 14, 15, 16 }, veh = BUS },
	}))
	eq(#r.groups, 3)
	local g1, g2, g3 = r.groups[1], r.groups[2], r.groups[3]
	eq(g1.kind, "p2p")
	eq(table.concat(g1.order, ","), "g11,g12")
	eq(g1.start, 1)
	eq(g1.veh, 2)
	eq(g1.color[1], 1)
	eq(g2.kind, "loop", "702 and 703 are one group both ways")
	-- 702 runs anticlockwise (route.signedArea > 0): 703 is line 1
	eq(g2.lines[1], 703)
	eq(g2.lines[2], 702)
	eq(g2.start, 12, "line 1's first stop, as the game has it")
	eq(table.concat(g2.order, ","), "g11,g13", "line 1's stops after it")
	eq(g2.veh, 1, "the fewer of its two lines: a build buys none on its own")
	eq(g2.color[3], 1, "line 1's colour")
	eq(g3.kind, "loop1")
	eq(g3.lines[1], 704)
	eq(next(r.skipped), nil)
end)

test("linegroups: mates: two stops without the hub are told by the whole lines; two stops in all are never a pair", function()
	-- the hub's place tells the way round when only two stops are left
	eq(linegroups.mates({ 1, 11, 12 }, { 1, 12, 11 }, 1), true)
	eq(linegroups.mates({ 1, 11, 12 }, { 1, 11, 12 }, 1), false, "the same line twice is no pair")
	eq(linegroups.mates({ 1, 11, 12 }, { 11, 12, 1 }, 1), false, "the same way round, started elsewhere")
	eq(linegroups.mates({ 11, 12 }, { 12, 11 }, 1), false)
	eq(linegroups.mates({ 1, 11, 12, 13 }, { 12, 11, 13 }, 1), true, "three stops without the hub as before")
	local r = linegroups.read(lgInput({
		[730] = { groups = { 1, 11, 12 }, veh = BUS },
		[731] = { groups = { 1, 11, 12 }, veh = BUS },
	}))
	eq(#r.groups, 2, "two lines the same way are two groups")
	eq(r.groups[1].kind, "loop1")
	eq(r.groups[2].kind, "loop1")
end)

test("linegroups: a pair runs one mode; a line with a stop not the town's, another vehicle, an odd form, a start or a stop the plan cannot hold is no group", function()
	local TRAM = { bus = 0, tram = 2, other = 0 }
	local r = linegroups.read(lgInput({
		[710] = { groups = { 1, 11, 12, 13 }, veh = BUS },
		[711] = { groups = { 1, 13, 12, 11 }, veh = TRAM },
		[720] = { groups = { 1, 11, 90 }, veh = BUS },
		[721] = { groups = { 1, 11, 12 }, veh = { bus = 1, tram = 0, other = 1 } },
		[722] = { groups = { 1, 11, 12, 11, 1, 12 }, veh = BUS },
		[723] = { groups = { 99, 11 }, veh = BUS },
		[724] = { groups = { 11, 1, 12 }, veh = BUS },
		[725] = { groups = {}, veh = BUS },
	}))
	eq(#r.groups, 2, "710 and 711 each a loop one way")
	eq(r.groups[1].kind, "loop1")
	eq(r.groups[1].mode, "bus")
	eq(r.groups[2].mode, "tram")
	eq(r.groups[1].noHub, nil, "through the hub")
	eq(r.skipped[720], "outside")
	eq(r.skipped[721], "notroad")
	eq(r.skipped[722], "shape", "11 twice, not out and back")
	eq(r.skipped[723], "outside", "99 is not the town's")
	eq(r.skipped[724], "stop", "the hub (a station, not a stop of the plan) midway")
	eq(r.skipped[725], "nostops")
	-- the hub midway is fine when the hub is a stop of the plan
	r = linegroups.read(lgInput({ [724] = { groups = { 11, 1, 12 }, veh = BUS } }, { hubStop = true }))
	eq(#r.groups, 1)
	eq(r.groups[1].start, 11)
	eq(table.concat(r.groups[1].order, ","), "g1,g12")
	-- a line through the hub that starts where the plan cannot start one
	local inp = lgInput({ [726] = { groups = { 50, 1, 11 }, veh = BUS }, [727] = { groups = { 50, 11 }, veh = BUS } })
	inp.canStart = function(sg) return sg ~= 50 end
	eq(linegroups.read(inp).skipped[726], "start")
	-- without the hub the line needs every stop in the plan: 50 is none
	eq(linegroups.read(inp).skipped[727], "stop")
end)

test("linegroups: bus or tram by the vehicles, by the stops without; one stop's line; nil and empty", function()
	local r = linegroups.read(lgInput({
		[730] = { groups = { 1, 11 }, veh = { bus = 1, tram = 3, other = 0 } },
		[731] = { groups = { 1, 12 }, veh = { bus = 0, tram = 0, other = 0 },
			stops = { { bus = false, tram = true }, { bus = true, tram = true } } },
		[732] = { groups = { 1, 13 }, veh = { bus = 0, tram = 0, other = 0 },
			stops = { { bus = true, tram = true }, { bus = true, tram = true } } },
		[733] = { groups = { 14 }, veh = BUS },
	}))
	eq(r.groups[1].mode, "tram", "more trams than buses")
	-- no vehicles: a bus, the tram only
	-- by emptyMode (a depot that reaches the stops), below
	eq(r.groups[2].mode, "bus", "no vehicles: every stop takes trams, one no buses: still a bus")
	eq(r.groups[2].pick.mode, "bus", "no emptyMode: the bus, said")
	eq(r.groups[3].mode, "bus", "no vehicles, every stop takes both: bus")
	eq(r.groups[1].pick, nil, "vehicles run: no pick")
	eq(r.groups[4].kind, "p2p", "a line of one stop")
	eq(r.groups[4].start, 14)
	eq(r.groups[4].noHub, true, "without the hub")
	eq(table.concat(r.groups[4].order, ","), "g14", "its one stop")
	eq(r.groups[4].veh, 2)
	eq(#linegroups.read(nil).groups, 0)
	eq(#linegroups.read({}).groups, 0)
	eq(#linegroups.read(lgInput({})).groups, 0, "a town without lines")
	eq(#linegroups.read(lgInput({ [1] = "junk", x = {} })).groups, 0)
end)

-- the list of 2026-11-30 (A-D): terminals as stops,
-- the "does not stop at the hub" toggle, the remaining lines as groups,
-- bus or tram for a line with no vehicles
test("list 2026-11-30 B/C: a line without the hub does not stop at the hub; its order every stop, from its first", function()
	local r = linegroups.read(lgInput({
		-- an out-and-back with no hub, as the game lists it (11 → 12 → 13 → 12)
		[740] = { groups = { 11, 12, 13, 12 }, veh = BUS },
		-- the same, the game's list started midway (12 → 13 → 12 → 11): turns at 13 and 11
		[741] = { groups = { 12, 13, 12, 11 }, veh = BUS },
		-- a loop one way with no hub
		[742] = { groups = { 14, 15, 16 }, veh = BUS },
	}))
	eq(#r.groups, 3)
	local a, b, c = r.groups[1], r.groups[2], r.groups[3]
	eq(a.noHub, true)
	eq(a.kind, "p2p")
	eq(table.concat(a.order, ","), "g11,g12,g13", "every stop, the way out")
	eq(a.start, 11)
	eq(b.noHub, true)
	eq(table.concat(b.order, ","), "g13,g12,g11", "turned round: from the end met first")
	eq(b.start, 13)
	eq(c.kind, "loop1")
	eq(c.noHub, true)
	eq(table.concat(c.order, ","), "g14,g15,g16", "the loop in the game's order")
	eq(next(r.skipped), nil)
end)

test("list 2026-11-30 C: an out-and-back through the hub turned round starts at the hub or at its own end", function()
	local r = linegroups.read(lgInput({
		-- the hub is an end, the game's list starts midway (11 → 1 → 11 → 12)
		[750] = { groups = { 11, 1, 11, 12 }, veh = BUS },
		-- the hub is the far end met second (12 → 11 → 1 → 11): the way out from the hub
		[751] = { groups = { 12, 11, 1, 11 }, veh = BUS },
	}))
	eq(#r.groups, 2)
	eq(r.groups[1].noHub, nil, "through the hub")
	eq(r.groups[1].start, 1, "from the hub")
	eq(table.concat(r.groups[1].order, ","), "g11,g12")
	eq(r.groups[2].start, 1)
	eq(table.concat(r.groups[2].order, ","), "g11,g12")
	-- the hub midway on an out-and-back (11 → 1 → 12 → 1): its own end
	-- first, the hub one of its stops when the plan holds it
	r = linegroups.read(lgInput({ [752] = { groups = { 11, 1, 12, 1 }, veh = BUS } }, { hubStop = true }))
	eq(#r.groups, 1)
	eq(r.groups[1].start, 11)
	eq(r.groups[1].noHub, nil)
	eq(table.concat(r.groups[1].order, ","), "g1,g12")
	-- without the hub as a stop of the plan: no group, as a loop through it
	r = linegroups.read(lgInput({ [752] = { groups = { 11, 1, 12, 1 }, veh = BUS } }))
	eq(r.skipped[752], "stop")
end)

test("list 2026-11-30 B 9: both ways told the same with the toggle on; a pair through the hub on one line keeps the hub", function()
	-- 760 / 761: 11 → 12 → 13 and its reverse, started elsewhere, both without the hub
	local r = linegroups.read(lgInput({
		[760] = { groups = { 11, 12, 13 }, veh = BUS },
		[761] = { groups = { 12, 11, 13 }, veh = { bus = 1, tram = 0, other = 0 } },
	}))
	eq(#r.groups, 1, "one group both ways")
	local g = r.groups[1]
	eq(g.kind, "loop")
	eq(g.noHub, true, "neither line stops at the hub")
	eq(#g.lines, 2)
	eq(g.veh, 1, "the fewer")
	eq(#g.order, 3, "every stop of line 1")
	eq(g.order[1], "g" .. g.start, "starting at line 1's first stop")
	-- one of the two through the hub: the group is the hub's, line 1's
	-- first stop its own start (as before the list)
	r = linegroups.read(lgInput({
		[702] = { groups = { 1, 11, 12, 13 }, veh = BUS },
		[703] = { groups = { 12, 11, 13 }, veh = BUS },
	}))
	eq(#r.groups, 1)
	eq(r.groups[1].noHub, nil)
	eq(r.groups[1].start, 12)
	eq(table.concat(r.groups[1].order, ","), "g11,g13")
	-- two lines of other modes are no pair, with or without the hub
	r = linegroups.read(lgInput({
		[762] = { groups = { 11, 12, 13 }, veh = BUS },
		[763] = { groups = { 13, 12, 11 }, veh = { bus = 0, tram = 2, other = 0 } },
	}))
	eq(#r.groups, 2)
end)

test("list 2026-11-30 D: a line with no vehicles takes emptyMode's bus or tram and keeps its why", function()
	local NONE = { bus = 0, tram = 0, other = 0 }
	local inp = lgInput({
		[770] = { groups = { 1, 11 }, veh = NONE, nodes = { "a" } },
		[771] = { groups = { 1, 12 }, veh = NONE, nodes = { "b" } },
		[772] = { groups = { 1, 13 }, veh = { bus = 2, tram = 0, other = 0 } },
		[773] = { groups = { 1, 14 }, veh = NONE, stops = { { bus = false, tram = false }, {} } },
	})
	local asked = {}
	inp.emptyMode = function(line, info)
		asked[#asked + 1] = line
		if info.nodes[1] == "a" then return { mode = "tram", why = "path", depots = 1 } end
		return { mode = "bus", why = "nopath", depots = 1 }
	end
	local r = linegroups.read(inp)
	eq(r.groups[1].mode, "tram", "a depot reaches it")
	eq(r.groups[1].pick.why, "path")
	eq(r.groups[1].veh, 0)
	eq(r.groups[2].mode, "bus")
	eq(r.groups[2].pick.why, "nopath")
	eq(r.groups[3].mode, "bus")
	eq(r.groups[3].pick, nil, "vehicles run: not asked")
	eq(r.skipped[773], "notroad", "a stop that takes neither: no group, not asked")
	eq(table.concat(asked, ","), "770,771")
	-- an odd answer: a bus
	inp.emptyMode = function() return "junk" end
	eq(linegroups.read(inp).groups[1].mode, "bus")
end)

test("route: a group that does not stop at the hub runs its stops alone; one stop, none", function()
	local H, A, B, C = { x = 0, y = 0, id = "H" }, { x = 100, y = 0, id = "A" }, { x = 200, y = 0, id = "B" },
		{ x = 300, y = 0, id = "C" }
	local function ids(seq)
		local out = {}
		for _, s in ipairs(seq) do out[#out + 1] = s.id end
		return table.concat(out, ",")
	end
	eq(ids(route.lineStops("p2p", H, { A, B, C }, true)), "A,B,C,B", "turns at its first and last stop")
	eq(ids(route.lineStops("p2p", H, { A, B, C })), "H,A,B,C,B,A", "with the hub as before")
	eq(ids(route.lineStops("loop", H, { A, B, C }, true)), "A,B,C", "from the last back to the first")
	eq(ids(route.lineStops("p2p", H, { A, B }, true)), "A,B")
	eq(ids(route.lineStops("p2p", H, { A }, true)), "A")
	eq(ids(route.lineStops("p2p", H, {}, true)), "")
	-- the round: A-B-C-B-A, 600 m straight, times DETOUR
	local legs = function(a, b) return math.abs(a.x - b.x) end
	eq(route.roundLength("p2p", H, { A, B, C }, legs, true), 400)
	eq(route.roundLength("loop", H, { A, B, C }, legs, true), 400, "C back to A")
	eq(route.roundLength("p2p", H, { A, B, C }, legs), 600)
	truthy(math.abs(route.length("p2p", H, { A, B, C }, nil, true) - 400 * route.DETOUR) < 1e-9)
end)

test("plan: the toggle (setNoHub) moves a group's own first stop into its order; signature, status, changes, buildable", function()
	local s = plan.fresh(1, 2, {}, { { id = "g1", x = 0, y = 0, entity = 1 }, { id = "g2", x = 1, y = 0, entity = 2 },
		{ id = "g3", x = 2, y = 0, entity = 3 } }, { kind = "cand", id = 99 }, true)
	local g = plan.newGroupRecord(s, "p2p")
	plan.stop(s, "g1").group = g.id
	plan.stop(s, "g2").group = g.id
	plan.stop(s, "g3").group = g.id
	g.start = { group = 3, stop = "g3" }
	g.order = { "g1", "g2" }
	g.origin = { kind = "p2p", mode = "bus", veh = g.veh, order = { "g1", "g2" }, hub = plan.hubKey(s, g) }
	g.built = plan.signature(s, g)
	eq(#plan.originDiff(s, g), 0)
	truthy(plan.setNoHub(s, g.id, true))
	eq(g.noHub, true)
	eq(g.start, nil)
	eq(table.concat(g.order, ","), "g3,g1,g2", "its own first stop first: the line still starts there")
	eq(plan.status(s, g), "changed")
	eq(table.concat(plan.originDiff(s, g), ","), "noHub,stops", "named once as noHub (not hub too)")
	eq(plan.hubKey(s, g), "nohub")
	eq(plan.setNoHub(s, g.id, true), false, "already on")
	-- off: the lines start at the plan's hub again
	truthy(plan.setNoHub(s, g.id, false))
	eq(g.noHub, nil)
	eq(plan.hubKey(s, g), "cand99")
	-- moving the plan's hub leaves a group with the toggle on as it is
	local h = plan.newGroupRecord(s, "loop1")
	plan.stop(s, "g1").alsoIn = { [h.id] = true }
	plan.stop(s, "g2").alsoIn = { [h.id] = true }
	truthy(plan.setNoHub(s, h.id, true))
	h.built = plan.signature(s, h)
	truthy(plan.setHub(s, { kind = "cand", id = 98 }))
	eq(plan.status(s, h), "built")
	-- buildable: a loop needs three stops without the hub, an out-and-back two
	eq(plan.buildable(s, h), false, "a loop of two stops without the hub")
	plan.stop(s, "g3").alsoIn = { [h.id] = true }
	eq(plan.buildable(s, h), true)
	h.kind = "p2p"
	plan.stop(s, "g3").alsoIn, plan.stop(s, "g2").alsoIn = nil, nil
	eq(plan.buildable(s, h), false, "an out-and-back of one stop without the hub")
	-- nil and odd
	eq(plan.setNoHub(s, 999, true), false)
	eq(plan.setNoHub(s, nil, true), false)
end)

test("plan: the hub's stop is a station hub's terminal too; an excluded stop of a game line counts in its group", function()
	local s = plan.fresh(1, 2, {}, { { id = "g5", x = 0, y = 0, entity = 5, terminal = true, mx = 3, my = 4 },
		{ id = "g6", x = 1, y = 0, entity = 6 }, { id = "g7", x = 2, y = 0, entity = 7 } }, { kind = "cand", id = 5 }, true)
	eq(plan.stop(s, "g5").terminal, true, "fresh keeps the terminal")
	eq(plan.stop(s, "g5").mx, 3)
	eq(plan.hubStopId(s), "g5", "the terminal that is the hub")
	eq(plan.exclude(s, "g5"), false, "the hub's stop is not excluded")
	s.hub = { kind = "cand", id = 200 }
	eq(plan.hubStopId(s), nil, "a station that is no stop of the plan")
	s.hub = nil
	eq(plan.hubStopId(s), nil)
	eq(plan.hubStopId(nil), nil)
	-- lineIn: excluded but read into a game line's group
	local g = plan.newGroupRecord(s, "p2p")
	local s6 = plan.stop(s, "g6")
	s6.group, s6.excluded = g.id, true
	eq(#plan.groupStops(s, g.id), 0, "excluded: out of its group")
	s6.lineIn = true
	eq(#plan.groupStops(s, g.id), 1, "excluded but on the game's line: in")
	eq(plan.counts(s6), true)
	eq(plan.counts(nil), false)
	-- put back and excluded again in the window: out of its lines
	truthy(plan.restore(s, "g6"))
	truthy(plan.exclude(s, "g6"))
	eq(s6.lineIn, nil)
	eq(#plan.groupStops(s, g.id), 0, "excluded in the window: out of its group's lines")
	s6.lineIn = true
	for _, u in ipairs(plan.unsorted(s)) do truthy(u.id ~= "g6", "the excluded stop is not one to sort") end
end)

test("present: lineMode and nearestColor", function()
	eq(present.lineMode({ bus = 2, tram = 2 }), "bus", "a tie goes to the bus")
	eq(present.lineMode({ tram = 1 }), "tram")
	eq(present.lineMode({ bus = 1, other = 1 }), nil, "a train among them")
	eq(present.lineMode(nil, nil), "bus", "nothing known: bus")
	eq(present.lineMode({}, { {}, {} }), "bus", "stops not read")
	eq(present.lineMode({}, { { bus = false, tram = false } }), nil, "a stop that takes neither (a train station)")
	eq(present.lineMode({}, { { bus = false, tram = true }, {} }), "bus", "one stop not read: not all known trams")
	-- the list of 2026-11-30, 12: no vehicles is a bus whatever the stops
	-- take (a depot that reaches them makes it a tram, model.emptyMode)
	eq(present.lineMode({}, { { bus = false, tram = true }, { bus = true, tram = true } }), "bus",
		"every stop takes trams, one no buses: a bus all the same")
	eq(present.nearestColor(present.PALETTE[3]), 3)
	eq(present.nearestColor({ 0.36, 0.65, 0.99 }), 1)
	eq(present.nearestColor(nil), nil)
	eq(present.nearestColor({ 1, "x", 0 }), nil)
end)

test("spec 11.18 present (BHP-74: nearestColor counts the neutral 0): a line in 0's own grey is 0, a near one too; the others as before", function()
	eq(present.nearestColor(present.PALETTE[0]), 0)
	eq(present.nearestColor({ 0.81, 0.84, 0.89 }), 0, "the e2e's line grey, 9 before")
	eq(present.nearestColor({ 0.80, 0.83, 0.90 }), 0, "near 0")
	eq(present.nearestColor(present.PALETTE[9]), 9)
	for i = 1, #present.PALETTE do eq(present.nearestColor(present.PALETTE[i]), i) end
	eq(present.nearestColor({}), nil)
end)

test("present: stop numbers: a group's list's numbers, the first row of a stop met twice, none for the hub; broken lists none", function()
	-- spec 3.3, 11.24, 11.45: the current group's list alone
	local list = { group = 1, ids = { "n4", "n2", "n3" } }
	local nums = present.stopNumbers(list, nil)
	eq(nums.n4.n, 1)
	eq(nums.n2.n, 2)
	eq(nums.n3.n, 3)
	for _, e in pairs(nums) do eq(e.group, 1) end
	-- nums: the list's own numbers (the game's 3D ones); one without: its place
	nums = present.stopNumbers({ group = 0, ids = { "n1", "n2" }, nums = { n1 = 4 } }, nil)
	eq(nums.n1.n, 4)
	eq(nums.n2.n, 2)
	eq(nums.n1.group, 0, "group 0")
	-- a stop met twice: its first row
	nums = present.stopNumbers({ group = 1, ids = { "a", "b", "a" } }, nil)
	eq(nums.a.n, 1)
	-- the hub's own stop has no number (its row is H); the rows after keep
	-- the list's numbers
	nums = present.stopNumbers({ group = 0, ids = { "n1", "n2" } }, "n1")
	eq(nums.n1, nil)
	eq(nums.n2.n, 2)
	-- no list, no stops, broken ones: none, no error
	eq(next(present.stopNumbers(nil)), nil)
	eq(next(present.stopNumbers({ group = 0, ids = {} })), nil)
	eq(next(present.stopNumbers({ group = 0 })), nil)
	eq(next(present.stopNumbers("x")), nil)
	-- the key: the same numbers give the same text; a moved stop, another
	-- group with the same stops another
	local k1 = present.stopNumbersKey(present.stopNumbers(list))
	eq(k1, present.stopNumbersKey(present.stopNumbers(list)))
	truthy(k1 ~= present.stopNumbersKey(present.stopNumbers({ group = 1, ids = { "n2", "n4", "n3" } })))
	truthy(k1 ~= present.stopNumbersKey(present.stopNumbers({ group = 2, ids = list.ids })))
	eq(present.stopNumbersKey(nil), "")
end)

test("present: badgeInk is base's choice: dark ink on a light ground, light on a dark one", function()
	eq(present.badgeInk({ 1, 1, 1 }), "dark")
	eq(present.badgeInk({ 0.1, 0.2, 0.3 }), "light")
	-- the mean of the channels over 0.5 (gui_react_util.tl:434)
	eq(present.badgeInk({ 0.9, 0.9, 0 }), "dark", "mean 0.6")
	eq(present.badgeInk({ 0.5, 0.5, 0.5 }), "light", "mean 0.5: not over it")
	eq(present.badgeInk(nil), "light")
	eq(present.badgeInk({ "x" }), "light")
	eq(present.BADGE.SIZE, 20, "the list's number column and the current group's mark")
end)

test("present: rgbOf and sameRGB (the swatch's colour chooser)", function()
	local c = present.rgbOf({ 0.1, 0.2, 0.3 })
	eq(c[1], 0.1)
	eq(c[3], 0.3)
	c = present.rgbOf({ x = 0.5, y = 2, z = -1 })
	eq(c[1], 0.5)
	eq(c[2], 1, "clamped")
	eq(c[3], 0, "clamped")
	eq(#present.rgbOf({ 1, 0, 0, 0.5 }), 3, "a .gres colour's alpha dropped")
	eq(present.rgbOf(nil), nil)
	eq(present.rgbOf("red"), nil)
	eq(present.rgbOf({}), nil)
	eq(present.rgbOf({ 1, "x", 0 }), nil)
	eq(present.rgbOf({ 0 / 0, 0, 0 }), nil)
	eq(present.rgbOf({ x = 1, y = 1 }), nil)
	-- a userdata colour read by index (newproxy: LuaJIT's userdata)
	if newproxy then
		local u = newproxy(true)
		getmetatable(u).__index = function(_, k)
			if k == 1 then return 0.25 elseif k == 2 then return 0.5 elseif k == 3 then return 1 end
			error("no field " .. tostring(k))
		end
		local cu = present.rgbOf(u)
		eq(cu[1], 0.25)
		eq(cu[3], 1)
	end
	-- a userdata-like value whose field raises
	eq(present.rgbOf(setmetatable({}, { __index = function() error("no field") end })), nil)
	-- float of a COLOR component
	truthy(present.sameRGB({ 0.35, 0.66, 1 }, { 0.3499999940395, 0.6600000262260, 1 }))
	truthy(not present.sameRGB({ 0.35, 0.66, 1 }, { 0.36, 0.66, 1 }))
	truthy(present.sameRGB(nil, nil))
	truthy(not present.sameRGB({ 0, 0, 0 }, nil))
end)

test("plan.setColor: gameColor and the palette index; origin only in the game; no change of the signature", function()
	local s = plan.fresh(1, 2, {}, {}, nil, {})
	local g = s.groups[1]
	g.origin = { color = { 1, 1, 1 } }
	local sig = plan.signature(s, g)
	truthy(plan.setColor(s, g.id, { 0.1, 0.2, 0.3 }, 4, false))
	eq(g.gameColor[2], 0.2)
	eq(g.color, 4)
	eq(g.origin.color[1], 1, "not in the game: origin as it was")
	truthy(plan.setColor(s, g.id, { 0.4, 0.5, 0.6 }, nil, true))
	eq(g.color, 4, "no index: kept")
	eq(g.origin.color[1], 0.4)
	eq(plan.signature(s, g), sig)
	local rgb = { 0.7, 0.7, 0.7 }
	plan.setColor(s, g.id, rgb, 1, false)
	rgb[1] = 0
	eq(g.gameColor[1], 0.7, "a copy")
	eq(plan.setColor(s, 999, rgb, 1, false), false)
	eq(plan.setColor(s, g.id, nil, 1, false), false)
end)

test("plan: a stop of two groups (alsoIn) is in both lists; a group's own first stop is not in its list; join moves it", function()
	local s = plan.fresh(1, 2, {}, { { id = "g1", x = 0, y = 0, entity = 1 }, { id = "g2", x = 1, y = 0, entity = 2 },
		{ id = "g3", x = 2, y = 0, entity = 3 } }, { kind = "cand", id = 99 }, true)
	local a = plan.newGroupRecord(s, "p2p")
	local b = plan.newGroupRecord(s, "p2p")
	plan.stop(s, "g1").group = a.id
	plan.stop(s, "g2").group = a.id
	plan.stop(s, "g2").alsoIn = { [b.id] = true }
	plan.stop(s, "g3").group = b.id
	b.start = { group = 3, stop = "g3" }
	eq(ids(plan.groupStops(s, a.id)), "g1,g2")
	eq(ids(plan.groupStops(s, b.id)), "g2", "its first stop g3 is its hub")
	eq(plan.groupHubId(s, b), "g3")
	eq(plan.groupHubId(s, a), nil, "a station hub")
	truthy(plan.inAnyGroup(s, plan.stop(s, "g3")))
	eq(#plan.unsorted(s), 0)
	-- the hub key: the group's own first stop, not the plan's hub
	eq(plan.hubKey(s, b), "start3")
	eq(plan.hubKey(s, a), "cand99")
	b.built = plan.signature(s, b)
	truthy(plan.setHub(s, { kind = "cand", id = 98 }))
	eq(plan.status(s, b), "built", "moving the plan's hub does not change a group with its own first stop")
	-- a click into a moves g2 out of b
	s.current = a.id
	eq(plan.join(s, "g1"), false, "already in it")
	plan.stop(s, "g3").group = nil
	truthy(plan.join(s, "g2"), "a stop of two groups joins one")
	eq(plan.stop(s, "g2").alsoIn, nil)
	eq(#plan.groupStops(s, b.id), 0)
	eq(plan.status(s, b), "changed")
	-- nil and odd input
	eq(plan.inGroup(nil, 0), false)
	eq(plan.inGroup({ group = 0 }, nil), false)
	eq(#plan.groupStops({ stops = {} }, 0), 0)
end)

test("plan: originDiff names what changed since the game's state, nothing right after reading it", function()
	local s = plan.fresh(1, 2, {}, { { id = "g1", x = 0, y = 0, entity = 1 }, { id = "g2", x = 1, y = 0, entity = 2 } },
		{ kind = "cand", id = 99 }, true)
	local g = plan.newGroupRecord(s, "p2p")
	plan.stop(s, "g1").group = g.id
	plan.stop(s, "g2").group = g.id
	g.order, g.veh = { "g2", "g1" }, 2
	g.origin = { kind = "p2p", mode = "bus", veh = 2, order = { "g2", "g1" }, hub = plan.hubKey(s, g) }
	g.built = plan.signature(s, g)
	eq(#plan.originDiff(s, g), 0)
	plan.moveStop(s, g.id, { "g2", "g1" }, "g1", -1)
	eq(table.concat(plan.originDiff(s, g), ","), "order")
	eq(plan.status(s, g), "changed")
	plan.moveStop(s, g.id, { "g1", "g2" }, "g1", 1)
	eq(#plan.originDiff(s, g), 0, "moved back")
	eq(plan.status(s, g), "built")
	plan.setKind(s, g.id, "loop")
	plan.setMode(s, g.id, "tram")
	plan.setVehicles(s, g.id, 1)
	plan.exclude(s, "g1")
	plan.setHub(s, { kind = "cand", id = 98 })
	-- (the loop is out-and-back again with one stop, as the game has it: spec 11.96)
	eq(table.concat(plan.originDiff(s, g), ","), "mode,stops,hub,veh")
	eq(plan.originDiff(s, { id = 5 }), nil, "made in the window")
	eq(plan.originDiff(s, nil), nil)
end)

test("geometry.centroid (2026-11-30): the mean of the points; one point, several, nil, empty, bad points", function()
	local x, y = geometry.centroid({ { x = 4, y = -2 } })
	eq(x, 4)
	eq(y, -2)
	-- St Mary Cray's train station 84227: its three catchment points
	x, y = geometry.centroid({ { x = -3589, y = 2225 }, { x = -3575, y = 2219 }, { x = -3561, y = 2213 } })
	near(x, -3575)
	near(y, 2219)
	eq(geometry.centroid(nil), nil)
	eq(geometry.centroid({}), nil)
	eq(geometry.centroid("x"), nil)
	-- points without finite x and y are left out, not counted as 0
	x, y = geometry.centroid({ { x = 2, y = 2 }, { x = 0 / 0, y = 1 }, { y = 5 }, "p", { x = 4, y = math.huge }, { x = 6, y = 4 } })
	eq(x, 4)
	eq(y, 3)
	eq(geometry.centroid({ { x = 0 / 0, y = 0 } }), nil)
end)

test("geometry.markAt (2026-11-30): the mark point when there is one, else the working point; nil", function()
	local x, y = geometry.markAt({ x = 1, y = 2, mx = 5, my = 6 })
	eq(x, 5)
	eq(y, 6)
	x, y = geometry.markAt({ x = 1, y = 2 })
	eq(x, 1)
	eq(y, 2)
	-- half a mark point, or one not finite: the working point
	x, y = geometry.markAt({ x = 1, y = 2, mx = 5 })
	eq(x, 1)
	x, y = geometry.markAt({ x = 1, y = 2, mx = 0 / 0, my = 3 })
	eq(x, 1)
	eq(geometry.markAt(nil), nil)
	-- the place itself is not changed
	local p = { x = 1, y = 2, mx = 5, my = 6 }
	geometry.markAt(p)
	eq(p.x, 1)
	eq(p.y, 2)
end)

------------------------------------------------------------------------
-- roads.stepsWay / turnsBack: the base game's ways (list 2026-11-30, 1)
------------------------------------------------------------------------
local function sw(id, n0, n1, x0, y0, x1, y1) return { id = id, node0 = n0, node1 = n1, x0 = x0, y0 = y0, x1 = x1, y1 = y1 } end
local SW = { [1] = sw(1, 10, 11, 0, 0, 100, 0), [2] = sw(2, 11, 12, 100, 0, 200, 0),
	[3] = sw(3, 13, 12, 200, 100, 200, 0), [4] = sw(4, 20, 21, 300, 0, 400, 0) }
local function steps(list)
	local out = {}
	for _, e in ipairs(list) do out[#out + 1] = { entity = e, index = 0, dir = true } end
	return out
end

test("roads.stepsWay: from the stop's place on its street along the nodes to the next stop's place", function()
	local w = roads.stepsWay(SW, steps({ 1, 1, 2, 3 }), { x = 50, y = 10 }, { x = 210, y = 50 })
	eq(table.concat(w.edges, ","), "1,2,3", "a street split by a stop's node counts once")
	local xs = {}
	for _, p in ipairs(w.points) do xs[#xs + 1] = p.x .. ":" .. p.y end
	eq(table.concat(xs, " "), "50:0 100:0 200:0 200:50", "the stops' places on the streets, the nodes between")
	near(w.d, 50 + 100 + 50, 1e-9)
	eq(w.enter.edge, 3); eq(w.enter.node, 12, "street 3 entered at node 12")
	eq(w.leave.edge, 1); eq(w.leave.node, 11, "street 1 left by node 11")
end)

test("roads.stepsWay: a station's own edges and a street not read are joined by a straight line", function()
	-- 900 is no street read (inside a station): the way comes onto
	-- street 1 at its node 10, and leaves street 2 for 4 across a gap
	local w = roads.stepsWay(SW, steps({ 900, 1, 2, 901, 4 }), { x = -50, y = 0 }, { x = 350, y = 5 })
	eq(table.concat(w.edges, ","), "1,2,4")
	local xs = {}
	for _, p in ipairs(w.points) do xs[#xs + 1] = p.x .. ":" .. p.y end
	eq(table.concat(xs, " "), "0:0 100:0 200:0 300:0 350:0")
	eq(w.leave, nil, "the way does not start on a street: no street left back on")
	-- nothing read at all: the two places, still a way (the game found one)
	w = roads.stepsWay(SW, steps({ 900 }), { x = 1, y = 2 }, { x = 4, y = 6 })
	eq(#w.points, 2); near(w.d, 5, 1e-9); eq(#w.edges, 0)
	-- nil, empty, junk
	eq(roads.stepsWay(SW, nil, { x = 0, y = 0 }, { x = 1, y = 1 }), nil)
	eq(#roads.stepsWay(nil, {}, { x = 0, y = 0 }, { x = 1, y = 1 }).edges, 0)
	eq(#roads.stepsWay(SW, { "x", 5, { entity = "?" } }, { x = 0, y = 0 }, { x = 1, y = 1 }).edges, 0)
end)

test("roads.turnsBack: the same street left by the node it was entered by", function()
	local inA = roads.stepsWay(SW, steps({ 1, 2 }), { x = 50, y = 0 }, { x = 150, y = 0 })
	local back = roads.stepsWay(SW, steps({ 2, 1 }), { x = 150, y = 0 }, { x = 20, y = 0 })
	local on = roads.stepsWay(SW, steps({ 2, 3 }), { x = 150, y = 0 }, { x = 200, y = 80 })
	eq(roads.turnsBack(inA, back), true, "in on 2 by node 11, out on 2 by node 11")
	eq(roads.turnsBack(inA, on), false, "on through node 12")
	eq(roads.turnsBack(nil, on), false)
	eq(roads.turnsBack(inA, {}), false)
end)

test("roads.turnKnown: only two ways that carry their nodes can tell a U-turn", function()
	local inA = roads.stepsWay(SW, steps({ 1, 2 }), { x = 50, y = 0 }, { x = 150, y = 0 })
	local back = roads.stepsWay(SW, steps({ 2, 1 }), { x = 150, y = 0 }, { x = 20, y = 0 })
	eq(roads.turnKnown(inA, back), true)
	-- the own search's ways: edges and points, no enter / leave
	local own = { d = 100, edges = { 2 }, points = {} }
	eq(roads.turnKnown(own, back), false)
	eq(roads.turnKnown(inA, own), false)
	eq(roads.turnKnown(inA, { leave = { edge = 2 } }), false, "a leave without its node")
	eq(roads.turnKnown(nil, back), false)
	eq(roads.turnKnown(inA, 5), false)
end)

------------------------------------------------------------------------
-- the routes beside the street's middle, on their lanes' side
------------------------------------------------------------------------
-- a step on street id with its lane as read.findPath reads it: off metres
-- to the left of the lane's own direction ax, ay (the game's street lanes
-- read -2: 2 m right of their direction [計測 2026-11-30])
local function laneStep(id, off, ax, ay) return { entity = id, index = 0, dir = true, off = off, ax = ax, ay = ay } end

test("roads.laneSide: the lane's side of the middle against the way's direction; either rule of the road", function()
	local e = SW[1] -- node 10 (0,0) -> node 11 (100,0)
	-- right-hand traffic: the lane along node0 -> node1 is 2 m right of it
	eq(roads.laneSide({ laneStep(1, -2, 100, 0) }, SW, e, 10, 11), -1, "east along its own lane: right")
	-- the other way, on the other lane (its own direction west, also -2)
	eq(roads.laneSide({ laneStep(1, -2, -100, 0) }, SW, e, 11, 10), -1, "west on the west lane: right")
	-- left-hand traffic: the lanes read +2
	eq(roads.laneSide({ laneStep(1, 2, 100, 0) }, SW, e, 10, 11), 1, "left-hand traffic: left")
	eq(roads.laneSide({ laneStep(1, 2, -100, 0) }, SW, e, 11, 10), 1)
	-- the lane read against the way (its direction the other way round)
	eq(roads.laneSide({ laneStep(1, -2, -100, 0) }, SW, e, 10, 11), 1)
	-- no lane read, a lane on the middle, a lane of another street, junk
	eq(roads.laneSide({ { entity = 1, index = 0, dir = true } }, SW, e, 10, 11), nil)
	eq(roads.laneSide({ laneStep(1, 0.05, 100, 0) }, SW, e, 10, 11), nil, "under LANE_SIDE_MIN")
	eq(roads.laneSide({ laneStep(2, -2, 100, 0) }, SW, e, 10, 11), nil, "another street's lane")
	eq(roads.laneSide({ laneStep(1, -2, 0, 100) }, SW, e, 10, 11), nil, "a direction across the street")
	eq(roads.laneSide({ laneStep(1, 0 / 0, 100, 0) }, SW, e, 10, 11), nil)
	eq(roads.laneSide(nil, SW, e, 10, 11), nil)
	eq(roads.laneSide({ "x", 5 }, SW, e, 10, 11), nil)
end)

test("roads.stepsWay: each piece's side; the pieces between streets not read have none", function()
	-- along 1, 2 (east) then 3 (north, its own node0 13 at the top)
	local w = roads.stepsWay(SW, { laneStep(1, -2, 100, 0), laneStep(2, -2, 100, 0), laneStep(3, -2, 0, 100) },
		{ x = 50, y = 10 }, { x = 210, y = 50 })
	eq(#w.points, 4)
	eq(w.sides[1], -1); eq(w.sides[2], -1)
	-- street 3's lane runs north (0, 100), the way runs north too: right
	eq(w.sides[3], -1)
	-- a gap between street 2 and street 4 (inside a station): no side
	w = roads.stepsWay(SW, { laneStep(1, -2, 100, 0), laneStep(2, -2, 100, 0), { entity = 901, index = 0 },
		laneStep(4, -2, 100, 0) }, { x = 50, y = 0 }, { x = 350, y = 5 })
	local xs = {}
	for _, p in ipairs(w.points) do xs[#xs + 1] = p.x .. ":" .. p.y end
	eq(table.concat(xs, " "), "50:0 100:0 200:0 300:0 350:0")
	eq(w.sides[1], -1); eq(w.sides[2], -1); eq(w.sides[3], nil, "the gap"); eq(w.sides[4], -1)
	-- a street passed twice in one leg, the other way the second time (on
	-- its other lane): each pass by its own lane, right both times
	w = roads.stepsWay(SW, { laneStep(1, -2, 100, 0), laneStep(2, -2, 100, 0), laneStep(1, -2, -100, 0) },
		{ x = 50, y = 0 }, { x = 20, y = 0 })
	eq(#w.edges, 3)
	eq(w.sides[1], -1); eq(w.sides[2], -1); eq(w.sides[#w.points - 1], -1, "the second pass along 1")
	-- steps without their lanes (the e2e's stand-in, an older answer): none
	w = roads.stepsWay(SW, steps({ 1, 2 }), { x = 50, y = 0 }, { x = 150, y = 0 })
	eq(next(w.sides), nil)
end)

test("geometry.sideOffset: to the lane's side of the way's direction; there and back on opposite sides", function()
	local east = { { x = 0, y = 0 }, { x = 100, y = 0 }, { x = 100, y = 100 } }
	-- right of east is south (y down), right of north is east
	local out, side = geometry.sideOffset(east, { -1, -1 }, 4)
	eq(side, "right")
	near(out[1].x, 0); near(out[1].y, -4)
	near(out[3].x, 104); near(out[3].y, 100)
	-- the corner where the two moved pieces meet
	near(out[2].x, 104, 1e-9); near(out[2].y, -4, 1e-9)
	out, side = geometry.sideOffset(east, { 1, 1 }, 4)
	eq(side, "left")
	near(out[1].y, 4); near(out[3].x, 96)
	-- there and back on the same street, each on its right: apart by 2 d
	local there = geometry.sideOffset({ { x = 0, y = 0 }, { x = 100, y = 0 } }, { -1 }, 4)
	local back = geometry.sideOffset({ { x = 100, y = 0 }, { x = 0, y = 0 } }, { -1 }, 4)
	near(there[1].y, -4); near(back[1].y, 4)
	near(there[2].y - back[2].y, -8, 1e-9, "the two ways on opposite sides")
	-- from roads.stepsWay: the same street both ways, on its two lanes
	local w1 = roads.stepsWay(SW, { laneStep(1, -2, 100, 0) }, { x = 10, y = 0 }, { x = 90, y = 0 })
	local w2 = roads.stepsWay(SW, { laneStep(1, -2, -100, 0) }, { x = 90, y = 0 }, { x = 10, y = 0 })
	local p1 = geometry.sideOffset(w1.points, w1.sides, 4)
	local p2 = geometry.sideOffset(w2.points, w2.sides, 4)
	truthy(p1[1].y < 0 and p2[1].y > 0, "east below, west above: " .. p1[1].y .. " " .. p2[1].y)
end)

test("geometry.sideOffset: a piece with no side takes the one before, the first ones the first known; none: not moved", function()
	local line = { { x = 0, y = 0 }, { x = 10, y = 0 }, { x = 20, y = 0 }, { x = 30, y = 0 }, { x = 40, y = 0 } }
	-- the mark's piece first (nil), then a street (right), a gap (nil), a
	-- street (right), the piece to the next mark (nil)
	local out, side = geometry.sideOffset(line, { nil, -1, nil, -1 }, 3)
	eq(side, "right")
	for i = 1, 5 do near(out[i].y, -3, 1e-9, "point " .. i); near(out[i].x, line[i].x, 1e-9) end
	-- sides that change on a straight street: "mixed", a step across it at
	-- the point where it changes (each piece stays at d)
	out, side = geometry.sideOffset({ { x = 0, y = 0 }, { x = 10, y = 0 }, { x = 20, y = 0 } }, { -1, 1 }, 3)
	eq(side, "mixed")
	eq(#out, 4)
	near(out[1].y, -3); near(out[2].x, 10); near(out[2].y, -3)
	near(out[3].x, 10); near(out[3].y, 3); near(out[4].y, 3)
	-- no side known: the points as they are
	out, side = geometry.sideOffset(line, {}, 3)
	eq(side, "none")
	for i = 1, 5 do eq(out[i].x, line[i].x); eq(out[i].y, line[i].y) end
	eq(select(2, geometry.sideOffset(line, nil, 3)), "none")
	eq(select(2, geometry.sideOffset(line, { -1, -1, -1, -1 }, 0)), "none", "d 0")
	eq(select(2, geometry.sideOffset(line, { -1, -1, -1, -1 }, 0 / 0)), "none")
	eq(select(2, geometry.sideOffset(nil, { -1 }, 3)), "none")
	eq(#geometry.sideOffset({ { x = 1, y = 1 } }, { -1 }, 3), 1)
	-- a repeated point drops its piece of no length; the kept piece keeps
	-- its side
	out, side = geometry.sideOffset({ { x = 0, y = 0 }, { x = 0, y = 0 }, { x = 10, y = 0 } }, { nil, -1 }, 2)
	eq(#out, 2); eq(side, "right"); near(out[1].y, -2); near(out[2].y, -2)
	-- a point that is no point is skipped
	out = geometry.sideOffset({ { x = 0, y = 0 }, { x = 0 / 0, y = 1 }, { x = 10, y = 0 } }, { -1, -1 }, 2)
	eq(#out, 2); near(out[2].y, -2)
end)

-- the distance from point q to the line through a and b, and whether the
-- piece q1 -> q2 runs parallel to a -> b (sin of the angle between them)
local function lineDist(q, a, b)
	local dx, dy = b.x - a.x, b.y - a.y
	return math.abs((q.x - a.x) * dy - (q.y - a.y) * dx) / math.sqrt(dx * dx + dy * dy)
end
local function sinBetween(q1, q2, a, b)
	local ux, uy = q2.x - q1.x, q2.y - q1.y
	local vx, vy = b.x - a.x, b.y - a.y
	return math.abs(ux * vy - uy * vx) / math.sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy))
end

test("geometry.sideOffset (2026-12-12): at a 90 degree bend both moved pieces run parallel to their street at d, on either side", function()
	-- before: left of its way a line bulged a little at a corner, right of it
	-- the corner cut in
	local line = { { x = 0, y = 0 }, { x = 100, y = 0 }, { x = 100, y = 100 } }
	for _, s in ipairs({ 1, -1 }) do
		local out, side = geometry.sideOffset(line, { s, s }, 4)
		eq(#out, 3, "one point at the bend")
		eq(side, s == 1 and "left" or "right")
		for k = 1, 2 do
			near(sinBetween(out[k], out[k + 1], line[k], line[k + 1]), 0, 1e-9, "piece " .. k .. " parallel, side " .. s)
			near(lineDist(out[k], line[k], line[k + 1]), 4, 1e-9, "piece " .. k .. " start at d")
			near(lineDist(out[k + 1], line[k], line[k + 1]), 4, 1e-9, "piece " .. k .. " end at d")
		end
		-- the corner d / cos 45 from the street's corner
		near(math.sqrt((out[2].x - 100) ^ 2 + out[2].y ^ 2), 4 * math.sqrt(2), 1e-9)
	end
	-- left of the way is the bend's inner side here: the corner inside
	local left = geometry.sideOffset(line, { 1, 1 }, 4)
	near(left[2].x, 96, 1e-9); near(left[2].y, 4, 1e-9)
	-- a 60 degree bend: parallel too, its corner d / cos 30 off
	local c, s60 = math.cos(math.pi / 3), math.sin(math.pi / 3)
	local bend = { { x = 0, y = 0 }, { x = 50, y = 0 }, { x = 50 + 50 * c, y = 50 * s60 } }
	local out = geometry.sideOffset(bend, { -1, -1 }, 3)
	eq(#out, 3)
	for k = 1, 2 do
		near(sinBetween(out[k], out[k + 1], bend[k], bend[k + 1]), 0, 1e-9)
		near(lineDist(out[k + 1], bend[k], bend[k + 1]), 3, 1e-9)
	end
	near(math.sqrt((out[2].x - 50) ^ 2 + out[2].y ^ 2), 3 / math.cos(math.pi / 6), 1e-9)
end)

test("geometry.sideOffset (2026-12-12): a slight bend moves its point about as before (the mean of the normals), parallel all the same", function()
	local t = math.rad(10)
	local line = { { x = 0, y = 0 }, { x = 100, y = 0 }, { x = 100 + 100 * math.cos(t), y = 100 * math.sin(t) } }
	local out = geometry.sideOffset(line, { -1, -1 }, 5)
	eq(#out, 3)
	-- before: the mean of the normals moved by 5; now 5 / cos 5 degrees
	local nx, ny = 0 + math.sin(t), -1 - math.cos(t)
	local l = math.sqrt(nx * nx + ny * ny)
	local bx, by = 100 + nx / l * 5, ny / l * 5
	local moved = math.sqrt((out[2].x - bx) ^ 2 + (out[2].y - by) ^ 2)
	truthy(moved < 0.02, "within 0.02 m of before: " .. moved)
	near(math.sqrt((out[2].x - 100) ^ 2 + out[2].y ^ 2), 5 / math.cos(t / 2), 1e-9)
	near(sinBetween(out[2], out[3], line[2], line[3]), 0, 1e-9)
end)

test("geometry.sideOffset (2026-12-12): past MITER_LIMIT a bend stays near its street: two points on the outer side, the limit on the inner, finite at a turn back", function()
	local Lm = geometry.MITER_LIMIT
	eq(Lm, 2)
	local d = 3
	local function allFinite(pts)
		for i, p in ipairs(pts) do
			if not (p.x == p.x and p.y == p.y and math.abs(p.x) < 1e6 and math.abs(p.y) < 1e6) then return false, i end
		end
		return true
	end
	local function within(pts, P, r)
		for _, p in ipairs(pts) do
			if math.sqrt((p.x - P.x) ^ 2 + (p.y - P.y) ^ 2) > r + 1e-9 then return false end
		end
		return true
	end
	-- the limit is a turn of 120 degrees (d / cos 60 = 2 d); just below it
	-- one point
	local function turned(deg)
		local t = math.rad(deg)
		-- east, then turning left (anticlockwise) by deg
		return { { x = -100, y = 0 }, { x = 0, y = 0 }, { x = 100 * math.cos(t), y = 100 * math.sin(t) } }
	end
	local out = geometry.sideOffset(turned(119), { 1, 1 }, d)
	eq(#out, 3, "below the limit: one point")
	for _, deg in ipairs({ 150, 170, 179, 179.999, 180 }) do
		local line = turned(deg)
		-- right of a left turn: the outer side, two points, each piece at d
		local o = geometry.sideOffset(line, { -1, -1 }, d)
		truthy(allFinite(o), "finite outer " .. deg)
		eq(#o, 4, "outer " .. deg .. ": the corner cut")
		near(lineDist(o[2], line[1], line[2]), d, 1e-9); near(lineDist(o[3], line[2], line[3]), d, 1e-9)
		near(sinBetween(o[1], o[2], line[1], line[2]), 0, 1e-9)
		near(sinBetween(o[3], o[4], line[2], line[3]), 0, 1e-9)
		truthy(within({ o[2], o[3] }, line[2], d), "outer " .. deg .. " within d of the bend")
		-- left of a left turn: the inner side, one point at the limit (a
		-- turn back has no inner side: the two points)
		local i = geometry.sideOffset(line, { 1, 1 }, d)
		truthy(allFinite(i), "finite inner " .. deg)
		truthy(within({ i[2], i[#i - 1] }, line[2], Lm * d), "inner " .. deg .. " within the limit")
		if deg < 179.99 then
			eq(#i, 3, "inner " .. deg)
			near(math.sqrt(i[2].x ^ 2 + i[2].y ^ 2), Lm * d, 1e-9)
		end
	end
	-- the exact turn back (there and back on one street): a step across it
	local back = geometry.sideOffset({ { x = 0, y = 0 }, { x = 50, y = 0 }, { x = 0, y = 0 } }, { -1, -1 }, d)
	eq(#back, 4)
	near(back[1].y, -d); near(back[2].x, 50); near(back[2].y, -d); near(back[3].x, 50); near(back[3].y, d); near(back[4].y, d)
	-- the same through geometry.offset, and its d below 0
	local o = geometry.offset(turned(170), -d)
	truthy(allFinite(o)); eq(#o, 4, "offset: right of a left turn, the corner cut")
	o = geometry.offset(turned(170), d)
	truthy(allFinite(o)); eq(#o, 3, "offset: left of a left turn, the limit")
	near(math.sqrt(o[2].x ^ 2 + o[2].y ^ 2), Lm * d, 1e-9)
	-- a short zigzag of hairpins: finite everywhere
	local zig = {}
	for k = 0, 20 do zig[#zig + 1] = { x = (k % 2) * 30, y = k * 0.5 } end
	local sides = {}
	for k = 1, 20 do sides[k] = -1 end
	truthy(allFinite((geometry.sideOffset(zig, sides, d))), "zigzag")
end)

test("geometry.sideOffset (2026-12-12): where the side changes the moved pieces meet at a turn past 60 degrees, a step across the street at a slighter one, each piece at d", function()
	-- east on its left (north), then north on its right (east)
	local line = { { x = 0, y = 0 }, { x = 100, y = 0 }, { x = 100, y = 100 }, { x = 200, y = 100 } }
	local out, side = geometry.sideOffset(line, { 1, -1, -1 }, 4)
	eq(side, "mixed")
	eq(#out, 4)
	near(out[1].y, 4)
	near(out[2].x, 104, 1e-9); near(out[2].y, 4, 1e-9)
	for k = 1, 3 do
		near(sinBetween(out[k], out[k + 1], line[k], line[k + 1]), 0, 1e-9, "piece " .. k)
		near(lineDist(out[k + 1], line[k], line[k + 1]), 4, 1e-9, "piece " .. k)
	end
	-- a change back to the left at the next bend (north on its right, then
	-- east on its left): a right angle, the pieces meet (no limit)
	out, side = geometry.sideOffset(line, { 1, -1, 1 }, 4)
	eq(side, "mixed")
	eq(#out, 4)
	near(out[3].x, 104, 1e-9); near(out[3].y, 104, 1e-9)
	for k = 1, 3 do
		near(sinBetween(out[k], out[k + 1], line[k], line[k + 1]), 0, 1e-9, "back to the left, piece " .. k)
		near(lineDist(out[k + 1], line[k], line[k + 1]), 4, 1e-9)
	end
	-- a change of side at a slight turn (10, 30 degrees, either way, either
	-- change): a step across the street at the bend, each piece at d and
	-- parallel (the inner limit sent one point 2 d back
	-- along the street, both pieces across it)
	for _, deg in ipairs({ 10, -10, 30, -30 }) do
		local t = math.rad(deg)
		local bend = { { x = -100, y = 0 }, { x = 0, y = 0 }, { x = 100 * math.cos(t), y = 100 * math.sin(t) } }
		for _, sd in ipairs({ { 1, -1 }, { -1, 1 } }) do
			local o, sdd = geometry.sideOffset(bend, sd, 5)
			eq(sdd, "mixed")
			eq(#o, 4, deg .. " " .. sd[1])
			for k, seg in ipairs({ { 1, 2, 1 }, { 3, 4, 2 } }) do
				local q1, q2, j = o[seg[1]], o[seg[2]], seg[3]
				near(sinBetween(q1, q2, bend[j], bend[j + 1]), 0, 1e-9, deg .. " piece " .. k)
				near(lineDist(q1, bend[j], bend[j + 1]), 5, 1e-9); near(lineDist(q2, bend[j], bend[j + 1]), 5, 1e-9)
			end
			near(math.sqrt(o[2].x ^ 2 + o[2].y ^ 2), 5, 1e-9, "the step at the bend")
			near(math.sqrt(o[3].x ^ 2 + o[3].y ^ 2), 5, 1e-9)
		end
	end
	-- either side of the 60 degree limit and up to 119 degrees, both turns
	-- and both changes: each piece parallel at d, every point within 2 d of
	-- the bend; one point past 60 degrees, the step at or below it
	for _, deg in ipairs({ 59, 61, -61, 90, -90, 119, -119 }) do
		local t = math.rad(deg)
		local bend = { { x = -100, y = 0 }, { x = 0, y = 0 }, { x = 100 * math.cos(t), y = 100 * math.sin(t) } }
		for _, sd in ipairs({ { 1, -1 }, { -1, 1 } }) do
			local o = geometry.sideOffset(bend, sd, 5)
			eq(#o, math.abs(deg) > 60 and 3 or 4, deg .. " " .. sd[1])
			near(sinBetween(o[1], o[2], bend[1], bend[2]), 0, 1e-9, deg .. " piece 1")
			near(sinBetween(o[#o - 1], o[#o], bend[2], bend[3]), 0, 1e-9, deg .. " piece 2")
			near(lineDist(o[2], bend[1], bend[2]), 5, 1e-9); near(lineDist(o[#o - 1], bend[2], bend[3]), 5, 1e-9)
			for k = 2, #o - 1 do
				truthy(math.sqrt(o[k].x ^ 2 + o[k].y ^ 2) <= 10 + 1e-9, deg .. " point " .. k .. " past 2 d")
			end
		end
	end
	-- the change with the sides unknown on the pieces between: still mixed
	out, side = geometry.sideOffset({ { x = 0, y = 0 }, { x = 10, y = 0 }, { x = 20, y = 0 }, { x = 30, y = 0 } }, { -1, nil, 1 }, 2)
	eq(side, "mixed"); eq(#out, 5)
	near(out[3].x, 20); near(out[3].y, -2); near(out[4].x, 20); near(out[4].y, 2)
end)

test("geometry.flowCut on a line moved by sideOffset: the pieces join with no gap and cover it all", function()
	local line = { { x = 0, y = 0 }, { x = 37, y = 0 }, { x = 37, y = 52 }, { x = 80, y = 60 } }
	local moved = geometry.sideOffset(line, { -1, -1, -1 }, 3)
	local L = 0
	for i = 1, #moved - 1 do L = L + math.sqrt((moved[i + 1].x - moved[i].x) ^ 2 + (moved[i + 1].y - moved[i].y) ^ 2) end
	local pieces, s = geometry.flowCut(moved, 7, 3, 0)
	near(s, L, 1e-9, "where it ends")
	truthy(#pieces > 3)
	local sum = 0
	for i, p in ipairs(pieces) do
		for j = 1, #p.points - 1 do
			sum = sum + math.sqrt((p.points[j + 1].x - p.points[j].x) ^ 2 + (p.points[j + 1].y - p.points[j].y) ^ 2)
		end
		if i > 1 then
			local a, b = pieces[i - 1].points, p.points
			near(a[#a].x, b[1].x, 1e-9, "a gap before piece " .. i); near(a[#a].y, b[1].y, 1e-9)
			truthy(pieces[i - 1].k ~= p.k, "two pieces of one set in a row")
		end
	end
	near(sum, L, 1e-6, "the pieces cover the moved line")
	near(pieces[1].points[1].x, moved[1].x); near(pieces[1].points[1].y, moved[1].y)
end)

------------------------------------------------------------------------
-- the current group's line, blinking (spike, 2026-11-30)
------------------------------------------------------------------------

local function pieceLen(pts)
	local l = 0
	for i = 1, #pts - 1 do l = l + math.sqrt((pts[i + 1].x - pts[i].x) ^ 2 + (pts[i + 1].y - pts[i].y) ^ 2) end
	return l
end

test("flow: a line is cut along its way into sets 1, 2, 3, 1 ..., set 1 at its start", function()
	local line = { { x = 0, y = 0 }, { x = 100, y = 0 } }
	local pieces, s = geometry.flowCut(line, 10, 3, 0)
	eq(#pieces, 10)
	near(s, 100)
	for j, p in ipairs(pieces) do
		eq(p.k, (j - 1) % 3 + 1, "set of piece " .. j)
		near(p.points[1].x, (j - 1) * 10, 1e-6, "start of piece " .. j)
		near(pieceLen(p.points), 10, 1e-6)
	end
	-- the other way round: set 1 is again at the start (x = 100)
	pieces = geometry.flowCut({ line[2], line[1] }, 10, 3, 0)
	eq(pieces[1].k, 1)
	near(pieces[1].points[1].x, 100)
end)

test("flow: the sets go on over a bend and over the next leg (s0), a piece may bend", function()
	-- an L of 15 + 15: pieces of 10 -> 0..10, 10..20 (over the bend), 20..30
	local pieces, s = geometry.flowCut({ { x = 0, y = 0 }, { x = 15, y = 0 }, { x = 15, y = 15 } }, 10, 3, 0)
	eq(#pieces, 3)
	near(s, 30)
	eq(#pieces[2].points, 3, "the piece over the bend keeps the corner")
	near(pieceLen(pieces[2].points), 10, 1e-6)
	-- the next leg starts at 30: in the middle of set 1's piece 30..40
	local next = geometry.flowCut({ { x = 15, y = 15 }, { x = 15, y = 40 } }, 10, 3, s)
	eq(next[1].k, 1)
	near(pieceLen(next[1].points), 10, 1e-6)
	eq(next[2].k, 2)
	eq(next[3].k, 3)
	near(pieceLen(next[3].points), 5, 1e-6)
	-- a leg that starts mid-piece: the first piece is the rest of it
	local mid = geometry.flowCut({ { x = 0, y = 0 }, { x = 20, y = 0 } }, 10, 3, 25)
	eq(mid[1].k, 3)
	near(pieceLen(mid[1].points), 5, 1e-6)
	eq(mid[2].k, 1)
end)

test("flow: a dashed leg keeps its dashes, cut where a set ends; one set (blink) joins its pieces", function()
	-- dashes of 6 and gaps of 4: on 0..6, 10..16, 20..26; pieces of 5
	local pieces = geometry.flowCut({ { x = 0, y = 0 }, { x = 26, y = 0 } }, 5, 3, 0, 6, 4)
	local got = {}
	for _, p in ipairs(pieces) do got[#got + 1] = string.format("%g-%g:%d", p.points[1].x, p.points[#p.points].x, p.k) end
	eq(table.concat(got, " "), "0-5:1 5-6:2 10-15:3 15-16:1 20-25:2 25-26:3")
	-- the dashes as geometry.dashes cuts them (no set boundary inside one)
	local same = geometry.dashes({ { x = 0, y = 0 }, { x = 26, y = 0 } }, 6, 4)
	eq(#same, 3)
	-- the dash pattern starts at the leg, the sets at s0
	pieces = geometry.flowCut({ { x = 0, y = 0 }, { x = 6, y = 0 } }, 5, 3, 3, 6, 4)
	eq(pieces[1].k, 1)
	near(pieceLen(pieces[1].points), 2, 1e-6)
	eq(pieces[2].k, 2)
	-- n = 1: one piece per dash, one per solid leg
	eq(#geometry.flowCut({ { x = 0, y = 0 }, { x = 26, y = 0 } }, 5, 1, 0, 6, 4), 3)
	local one = geometry.flowCut({ { x = 0, y = 0 }, { x = 50, y = 0 }, { x = 50, y = 50 } }, 5, 1, 0)
	eq(#one, 1)
	eq(#one[1].points, 21, "the start and the end of each cut step stay as points")
	near(pieceLen(one[1].points), 100, 1e-6)
end)

test("flow (merge): with no dashes, the legs one after another are cut with no gap, the sets in the line's order", function()
	-- three legs as the map hands them (s carried on), a solid one and two
	-- thin ones alike: no dash or gap given
	local legs = { { { x = 0, y = 0 }, { x = 25, y = 0 } }, { { x = 25, y = 0 }, { x = 25, y = 17 } },
		{ { x = 25, y = 17 }, { x = 0, y = 17 }, { x = 0, y = 40 } } }
	local all, s, total = {}, 0, 0
	for _, leg in ipairs(legs) do
		local pieces
		pieces, s = geometry.flowCut(leg, 6, 3, s)
		for _, p in ipairs(pieces) do all[#all + 1] = p; total = total + pieceLen(p.points) end
	end
	near(s, 25 + 17 + 25 + 23, 1e-9)
	near(total, s, 1e-6, "no gap: the pieces cover the whole line")
	-- by where each piece starts on the line: set floor(start / 6) % 3 + 1,
	-- each starting where the one before ended
	local at = 0
	for j, p in ipairs(all) do
		local idx = math.floor((at + 1e-6) / 6)
		eq(p.k, idx % 3 + 1, "set of piece " .. j .. " at " .. at)
		if j > 1 then
			local q = all[j - 1].points[#all[j - 1].points]
			near(p.points[1].x, q.x, 1e-6)
			near(p.points[1].y, q.y, 1e-6)
		end
		at = at + pieceLen(p.points)
	end
end)

test("flow: nil, empty, one point, odd lengths and points make no pieces and keep s0", function()
	for _, case in ipairs({ { nil }, { {} }, { { { x = 1, y = 1 } } } }) do
		local pieces, s = geometry.flowCut(case[1], 10, 3, 7)
		eq(#pieces, 0)
		eq(s, 7)
	end
	eq(#geometry.flowCut({ { x = 0, y = 0 }, { x = 10, y = 0 } }, 0, 3), 0)
	eq(#geometry.flowCut({ { x = 0, y = 0 }, { x = 10, y = 0 } }, 0 / 0, 3), 0)
	eq(#geometry.flowCut({ { x = 0, y = 0 }, { x = 10, y = 0 } }, 5, 0), 0)
	eq(#geometry.flowCut({ { x = 0, y = 0 }, { x = 10, y = 0 } }, 5, 1.5), 0)
	local _, s = geometry.flowCut({ { x = 0, y = 0 }, { x = 10, y = 0 } }, 5, 3, nil)
	near(s, 10)
	-- two points in one place: no length, no piece
	eq(#geometry.flowCut({ { x = 3, y = 3 }, { x = 3, y = 3 } }, 5, 3), 0)
	-- a point that is not one breaks the line (its pieces add no length),
	-- a userdata does not raise
	local pieces = geometry.flowCut({ { x = 0, y = 0 }, { x = 0 / 0, y = 0 }, { x = 10, y = 0 }, { x = 20, y = 0 } }, 4, 2)
	eq(#pieces, 3)
	near(pieces[1].points[1].x, 10)
	near(pieceLen(pieces[1].points), 4, 1e-6)
	eq(#geometry.flowCut({ userdata(), { x = 1, y = 1 } }, 5, 3), 0)
	-- a long line ends (no endless loop at boundaries met within rounding)
	local long = geometry.flowCut({ { x = 0, y = 0 }, { x = 1e4, y = 0 } }, 0.1, 3)
	eq(#long, 1e5)
end)

test("flow: set i of n is bright at (i - 1) / n of the period and low when the next one is bright", function()
	for _, n in ipairs({ 2, 3, 4 }) do
		for i = 1, n do
			local c = (i - 1) / n
			near(present.flowAlpha(n, i, 0.4, 1.0, c), 1.0, 1e-9)
			-- the next set's bright moment: this one is low (n >= 2)
			near(present.flowAlpha(n, i, 0.4, 1.0, (c + 1 / n) % 1), 0.4, 1e-9)
			-- the keyframes are the same line: 0 and 1 alike, the peak at c
			local k = present.flowKeyframes(n, i, 0.4, 1.0)
			near(k[0].alphaScale, k[1].alphaScale, 1e-9, "0 and 1")
			local peak = math.floor(c * 1e6 + 0.5) / 1e6
			near(k[peak].alphaScale, 1.0, 1e-9, "peak of set " .. i .. " of " .. n)
			for t, f in pairs(k) do
				truthy(t >= 0 and t <= 1, "key " .. t)
				near(f.alphaScale, present.flowAlpha(n, i, 0.4, 1.0, t), 1e-6, "key " .. t)
			end
		end
	end
	-- n = 3: "o-- / -o- / --o" at the three bright moments
	local function at(t)
		local out = {}
		for i = 1, 3 do out[i] = present.flowAlpha(3, i, 0, 1, t) > 0.99 and "o" or "-" end
		return table.concat(out)
	end
	eq(at(0) .. " " .. at(1 / 3) .. " " .. at(2 / 3), "o-- -o- --o")
	-- halfway between: two sets half up, the third low
	near(present.flowAlpha(3, 1, 0, 1, 1 / 6), 0.5, 1e-9)
	near(present.flowAlpha(3, 2, 0, 1, 1 / 6), 0.5, 1e-9)
	near(present.flowAlpha(3, 3, 0, 1, 1 / 6), 0, 1e-9)
	-- the blink (n = 1): high at 0 and 1, low at the half
	local b = present.flowKeyframes(1, 1, 0.4, 1.0)
	near(b[0].alphaScale, 1)
	near(b[0.5].alphaScale, 0.4)
	near(b[1].alphaScale, 1)
end)

test("flow: one class per period, alphas, set count and set; the layers of the settings", function()
	local all = present.flowAnimations()
	local F = present.FLOW
	-- the sets of flow and the blink's one, for every period and low < high,
	-- and flow's sets again in shape tail (2026-12-12; blink has no tail):
	-- 64 x 10 = 640 tri, 64 x 9 = 576 tail
	eq(#all, #F.PERIODS * #F.LOWS * #F.HIGHS * ((1 + 2 + 3 + 4) + (2 + 3 + 4)))
	eq(#all, 1216)
	local names, tails = {}, 0
	for _, a in ipairs(all) do
		truthy(not names[a.name], "twice: " .. a.name)
		names[a.name] = true
		truthy(a.name:match("^bhp%-flow%-p%d+%-l%d+%-h%d+%-n%d%-i%d$") or a.name:match("^bhp%-flow%-p%d+%-l%d+%-h%d+%-n[234]%-i%d%-tail$"), a.name)
		if a.name:find("-tail", 1, true) then tails = tails + 1 end
	end
	eq(tails, 576)
	local L = present.flowLayers(present.FLOW_DEFAULT)
	eq(present.FLOW_DEFAULT.mode, "flow")
	-- the defaults (on tail in 4 sets at 1.5 s: chosen): 4
	-- layers of tail
	eq(present.FLOW_DEFAULT.period, 1.5)
	eq(present.FLOW_DEFAULT.groups, 4)
	eq(L.n, 4)
	-- low 0 (0.4 was hard to see, 0 somewhat better)
	eq(present.FLOW_DEFAULT.low, 0)
	eq(table.concat(L.classes, ","), "bhp-flow-p15-l0-h100-n4-i1-tail,bhp-flow-p15-l0-h100-n4-i2-tail,"
		.. "bhp-flow-p15-l0-h100-n4-i3-tail,bhp-flow-p15-l0-h100-n4-i4-tail")
	for _, c in ipairs(L.classes) do truthy(names[c], "no animation " .. c) end
	local B = present.flowLayers({ mode = "blink", period = 0.6, low = 0, high = 0.8, length = 12, groups = 4 })
	eq(B.n, 1)
	eq(B.classes[1], "bhp-flow-p6-l0-h80-n1-i1")
	truthy(names[B.classes[1]])
	-- off, nil, values with no class: drawn as before
	eq(present.flowLayers({ mode = "off", period = 1.5, low = 0.4, high = 1, groups = 3 }), nil)
	eq(present.flowLayers(nil), nil)
	eq(present.flowLayers({ mode = "flow", period = 1.7, low = 0.4, high = 1, groups = 3 }), nil)
	eq(present.flowLayers({ mode = "flow", period = 1.5, low = 0.4, high = 1, groups = 5 }), nil)
	eq(present.flowLayers({ mode = "flow", period = 1.5, low = 0.6, high = 0.6, groups = 3 }), nil)
	-- the shape: tail by default, tri its own with the classes it had
	-- (the default before 2026-12-12: 3 sets of tri); blink is tri
	-- whatever the shape; a shape not in the list: nil
	eq(present.FLOW_DEFAULT.shape, "tail")
	eq(L.shape, "tail")
	local function with(over)
		local f = {}
		for k, v in pairs(present.FLOW_DEFAULT) do f[k] = v end
		for k, v in pairs(over) do f[k] = v end
		return f
	end
	local TR = present.flowLayers(with({ shape = "tri", groups = 3 }))
	eq(TR.shape, "tri"); eq(TR.n, 3)
	eq(table.concat(TR.classes, ","), "bhp-flow-p15-l0-h100-n3-i1,bhp-flow-p15-l0-h100-n3-i2,bhp-flow-p15-l0-h100-n3-i3")
	for _, c in ipairs(TR.classes) do truthy(names[c], "no animation " .. c) end
	local TR4 = present.flowLayers(with({ shape = "tri" }))
	eq(TR4.shape, "tri"); eq(TR4.n, 4)
	eq(TR4.classes[4], "bhp-flow-p15-l0-h100-n4-i4")
	for _, c in ipairs(TR4.classes) do truthy(names[c], "no animation " .. c) end
	local TL = present.flowLayers(with({ groups = 3 }))
	eq(TL.shape, "tail"); eq(TL.n, 3)
	eq(TL.classes[1], "bhp-flow-p15-l0-h100-n3-i1-tail")
	for _, c in ipairs(TL.classes) do truthy(names[c], "no animation " .. c) end
	-- no shape given: the default's (as a missing width is)
	local NS = present.flowLayers({ mode = "flow", period = 1.5, low = 0, high = 1, groups = 4 })
	eq(NS.shape, "tail"); eq(NS.classes[1], "bhp-flow-p15-l0-h100-n4-i1-tail")
	local BT = present.flowLayers({ mode = "blink", period = 0.6, low = 0, high = 0.8, groups = 4, shape = "tail" })
	eq(BT.classes[1], "bhp-flow-p6-l0-h80-n1-i1"); eq(BT.shape, "tri")
	eq(present.flowLayers({ mode = "flow", period = 1.5, low = 0, high = 1, groups = 3, shape = "saw" }), nil)
end)

-- 2026-12-12: a moving 1, 0.5, 0; then on the first tail (up at
-- once): an odd, sudden move, so others were made to compare in the game and
-- that one dropped
test("flow tail: fades in over 1/max(n, 3) of the period to its peak at (i - 1) / n, down over twice that; n = 3 and 4 read 0, 0.5, 1, 0 along the way; the keyframes are that line", function()
	eq(present.FLOW.TAIL_RISE, nil, "the tail that rose at once is gone")
	eq(present.FLOW.TAIL_SETS, 3)
	local function key(t) return math.floor(t * 1e6 + 0.5) / 1e6 end
	local function count(t) local c = 0 for _ in pairs(t) do c = c + 1 end return c end
	-- the spans: n = 2 and 3 a third up, two thirds down; n = 4 a quarter, a half
	local r2, f2 = present.flowTailSpan(2)
	near(r2, 1 / 3, 1e-12); near(f2, 2 / 3, 1e-12)
	local r3, f3 = present.flowTailSpan(3)
	near(r3, 1 / 3, 1e-12); near(f3, 2 / 3, 1e-12)
	local r4, f4 = present.flowTailSpan(4)
	near(r4, 1 / 4, 1e-12); near(f4, 1 / 2, 1e-12)
	-- n = 3: each set's peak at (i - 1) / 3 (high), its rise starts 1/3
	-- before it (low), its fall ends 2/3 after it (low): the same moment,
	-- so a set is low only at that instant
	for i = 1, 3 do
		local c = (i - 1) / 3
		local k = present.flowKeyframes(3, i, 0, 1, "tail")
		near(k[key(c)].alphaScale, 1, 1e-9, "peak " .. i)
		near(k[key((c - 1 / 3) % 1)].alphaScale, 0, 1e-9, "rise start " .. i)
		near(k[key((c + 2 / 3) % 1)].alphaScale, 0, 1e-9, "fall end " .. i)
		-- halfway up and halfway down
		near(present.flowTailAlpha(3, i, 0, 1, (c - 1 / 6) % 1), 0.5, 1e-9, "half up " .. i)
		near(present.flowTailAlpha(3, i, 0, 1, (c + 1 / 3) % 1), 0.5, 1e-9, "half down " .. i)
	end
	-- set 1 of 3 exactly: 0=1 (peak) 2/3=0 (the fall's end and the rise's
	-- start) 1=1
	local k1 = present.flowKeyframes(3, 1, 0, 1, "tail")
	eq(count(k1), 3, "0, 2/3, 1")
	near(k1[0].alphaScale, 1); near(k1[1].alphaScale, 1); near(k1[key(2 / 3)].alphaScale, 0)
	-- n = 4: the peak at (i - 1) / 4, the rise from 1/4 before, the fall to
	-- 1/2 after, low the quarter between
	for i = 1, 4 do
		local c = (i - 1) / 4
		local k = present.flowKeyframes(4, i, 0, 1, "tail")
		near(k[key(c)].alphaScale, 1, 1e-9, "peak " .. i .. " of 4")
		near(k[key((c - 1 / 4) % 1)].alphaScale, 0, 1e-9, "rise start " .. i .. " of 4")
		near(k[key((c + 1 / 2) % 1)].alphaScale, 0, 1e-9, "fall end " .. i .. " of 4")
		near(present.flowTailAlpha(4, i, 0, 1, (c + 5 / 8) % 1), 0, 1e-9, "low between " .. i .. " of 4")
		near(present.flowTailAlpha(4, i, 0, 1, (c - 1 / 8) % 1), 0.5, 1e-9, "half up " .. i .. " of 4")
	end
	-- n = 4, set 2 exactly: 0=0 0.25=1 0.75=0 1=0 (0 is the rise's start)
	local k42 = present.flowKeyframes(4, 2, 0, 1, "tail")
	local ts = {}
	for t in pairs(k42) do ts[#ts + 1] = t end
	table.sort(ts)
	local out = {}
	for _, t in ipairs(ts) do out[#out + 1] = string.format("%g=%g", t, k42[t].alphaScale) end
	eq(table.concat(out, " "), "0=0 0.25=1 0.75=0 1=0")
	-- along the way at each bright moment (behind is the set before, which
	-- the bright part has left): two behind 0, behind 0.5, bright 1, ahead
	-- 0, for n = 3 and 4; it moves on, the tail behind it
	for _, n in ipairs({ 3, 4 }) do
		for j = 1, n do
			local t = (j - 1) / n
			local function at(off) return present.flowTailAlpha(n, (j - 1 + off) % n + 1, 0, 1, t) end
			near(at(0), 1, 1e-9, n .. " bright " .. j)
			near(at(-1), 0.5, 1e-9, n .. " behind " .. j)
			near(at(1), 0, 1e-9, n .. " ahead " .. j)
			if n == 4 then near(at(2), 0, 1e-9, n .. " two behind " .. j) end
		end
	end
	-- 2 to 4 sets: right after a bright moment the set behind is brighter
	-- than the one ahead, a tail on the side it came from (n = 2: the other
	-- set is both; it is falling, not rising, so the light moves on)
	for _, n in ipairs({ 2, 3, 4 }) do
		for j = 1, n do
			local t = ((j - 1) / n + 0.05 / n) % 1
			local behind = present.flowTailAlpha(n, (j - 2) % n + 1, 0, 1, t)
			local ahead = present.flowTailAlpha(n, j % n + 1, 0, 1, t)
			if n > 2 then truthy(behind > ahead, n .. "/" .. j .. ": behind " .. behind .. " ahead " .. ahead) end
			truthy(present.flowTailAlpha(n, j, 0, 1, t) > math.max(behind, ahead), n .. "/" .. j .. " the brightest")
		end
	end
	-- with low and high: the same line between them, and every key on it
	for _, nn in ipairs({ 2, 3, 4 }) do
		for i = 1, nn do
			local kk = present.flowKeyframes(nn, i, 0.2, 0.8, "tail")
			near(kk[0].alphaScale, kk[1].alphaScale, 1e-9, "0 and 1")
			for t, f in pairs(kk) do
				truthy(t >= 0 and t <= 1, "key " .. t)
				near(f.alphaScale, present.flowTailAlpha(nn, i, 0.2, 0.8, t), 1e-4, "key " .. t)
				truthy(f.alphaScale >= 0.2 - 1e-9 and f.alphaScale <= 0.8 + 1e-9)
			end
			-- between the keys, the engine's straight line is the tail: a
			-- point halfway between neighbouring keys
			local ks = {}
			for t in pairs(kk) do ks[#ks + 1] = t end
			table.sort(ks)
			for x = 1, #ks - 1 do
				local a, b = ks[x], ks[x + 1]
				local mid = (kk[a].alphaScale + kk[b].alphaScale) / 2
				near(present.flowTailAlpha(nn, i, 0.2, 0.8, (a + b) / 2), mid, 1e-4, nn .. "/" .. i .. " between " .. a .. " and " .. b)
			end
			-- no step steeper than the rise (the first tail rose in 0.01)
			for x = 1, #ks - 1 do
				local a, b = ks[x], ks[x + 1]
				local slope = math.abs(kk[b].alphaScale - kk[a].alphaScale) / (b - a)
				truthy(slope <= 0.6 / present.flowTailSpan(nn) + 1e-3, nn .. "/" .. i .. " steep " .. slope)
			end
		end
	end
end)

test("flow tri: the keyframes as before the shapes (n = 3 set 1, n = 1), tri given or not", function()
	local k = present.flowKeyframes(3, 1, 0, 1)
	local kt = present.flowKeyframes(3, 1, 0, 1, "tri")
	local function list(t)
		local ts = {}
		for x in pairs(t) do ts[#ts + 1] = x end
		table.sort(ts)
		local out = {}
		for _, x in ipairs(ts) do out[#out + 1] = string.format("%g=%g", x, t[x].alphaScale) end
		return table.concat(out, " ")
	end
	eq(list(k), "0=1 0.333333=0 0.666667=0 1=1")
	eq(list(kt), list(k))
	eq(list(present.flowKeyframes(1, 1, 0.4, 1.0)), "0=1 0.5=0.4 1=1")
	eq(present.flowName(1.5, 0, 1, 3, 2), "bhp-flow-p15-l0-h100-n3-i2")
	eq(present.flowName(1.5, 0, 1, 3, 2, "tri"), "bhp-flow-p15-l0-h100-n3-i2")
	eq(present.flowName(1.5, 0, 1, 3, 2, "tail"), "bhp-flow-p15-l0-h100-n3-i2-tail")
	-- more of them as they were before the tail faded in (2026-12-12)
	eq(list(present.flowKeyframes(2, 2, 0, 1)), "0=0 0.5=1 1=0")
	eq(list(present.flowKeyframes(4, 2, 0, 1)), "0=0 0.25=1 0.5=0 1=0")
	eq(list(present.flowKeyframes(4, 4, 0.2, 0.8)), "0=0.2 0.5=0.2 0.75=0.8 1=0.2")
	eq(list(present.flowKeyframes(3, 3, 0.4, 1)), "0=0.4 0.333333=0.4 0.666667=1 1=0.4")
	-- every tri animation, its name, period and keyframes, as before the
	-- tail faded in: 640 of them, one digest of their text (made on c7ace18)
	local parts = {}
	for _, a in ipairs(present.flowAnimations()) do
		if not a.name:find("-tail", 1, true) then parts[#parts + 1] = a.name .. ":" .. a.period .. ":" .. list(a.keyframes) end
	end
	local text = table.concat(parts, "\n")
	local h = 0
	for x = 1, #text do h = (h * 31 + text:byte(x)) % 2147483647 end
	eq(#parts, 640)
	eq(#text, 36895)
	eq(h, 623036880, "a tri animation changed")
end)

test("proto: flow takes only the listed values and a length in its range; flowstate only reads", function()
	eq(proto.COMMANDS.flow.tag, "changes")
	eq(proto.COMMANDS.flowstate.tag, "reads")
	eq(proto.COMMANDS.flow.planner, nil, "the settings change with no planner open too")
	local a = assert(proto.check("flow", { mode = "blink", period = 2, high = 0.8, low = 0.2, length = 7.5, groups = 4 }))
	eq(a.mode, "blink")
	eq(a.length, 7.5)
	eq(next(assert(proto.check("flow", nil))), nil)
	eq(assert(proto.check("flow", { shape = "tail" })).shape, "tail")
	eq(assert(proto.check("flow", { shape = "tri" })).shape, "tri")
	for _, bad in ipairs({ { mode = "dots" }, { period = 1.7 }, { period = "1.5" }, { high = 0.9 }, { low = 0.1 },
		{ groups = 5 }, { groups = 1 }, { length = 3 }, { length = 81 }, { length = 0 / 0 }, { speed = 1 },
		{ shape = "saw" }, { shape = 1 } }) do
		local r, err = proto.check("flow", bad)
		eq(r, nil)
		truthy(type(err) == "string" and #err > 0)
	end
	eq(proto.answer({ seq = 3, op = "flow", changed = true, flow = { mode = "off" } }).flow.mode, "off")
end)

-- a thicker line
test("proto and present: flow's width takes 2 to 10 map px; the thin legs half of it; 6 by default", function()
	local F = present.FLOW
	eq(F.MIN_WIDTH, 2)
	eq(F.MAX_WIDTH, 10)
	eq(present.FLOW_DEFAULT.width, 6)
	for _, w in ipairs({ 2, 2.5, 6, 10 }) do
		eq(assert(proto.check("flow", { width = w })).width, w)
	end
	for _, bad in ipairs({ 1.9, 10.1, 0, -6, 0 / 0, "6", true }) do
		local r, err = proto.check("flow", { width = bad })
		eq(r, nil, "width " .. tostring(bad))
		truthy(type(err) == "string" and err:find("2", 1, true), tostring(err))
	end
	local w = present.flowWidths({ width = 8 })
	eq(w.solid, 8)
	eq(w.faint, 4)
	w = present.flowWidths(present.FLOW_DEFAULT)
	eq(w.solid, 6)
	eq(w.faint, 3)
	-- no width (nil, an old table): the default's
	eq(present.flowWidths(nil).solid, 6)
	eq(present.flowWidths({ mode = "flow" }).faint, 3)
	-- the width is drawn in Lua: no CSS class depends on it
	eq(present.flowLayers({ mode = "flow", period = 1.5, low = 0, high = 1, groups = 3, width = 10 }).classes[1],
		present.flowLayers({ mode = "flow", period = 1.5, low = 0, high = 1, groups = 3, width = 2 }).classes[1])
end)

------------------------------------------------------------------------
-- the calibration and the measure (geometry.calibPoints, rect, rectUnit,
-- rectPx, onRect; the e2e's calib, calibstate, maprect)
------------------------------------------------------------------------

test("calib: five points, the four corners CALIB_INSET in and the middle, crosses and marks centred on each", function()
	local W, H, M, s, a = geometry.WIDTH, geometry.HEIGHT, geometry.CALIB_INSET, geometry.CALIB_MARK, geometry.CALIB_ARM
	local pts = geometry.calibPoints()
	eq(#pts, 5)
	local want = { topLeft = { M, M }, topRight = { W - M, M }, bottomLeft = { M, H - M },
		bottomRight = { W - M, H - M }, middle = { W / 2, H / 2 } }
	for _, p in ipairs(pts) do
		local w = want[p.name]
		truthy(w, "a point " .. tostring(p.name))
		eq(p.px, w[1])
		eq(p.py, w[2])
		want[p.name] = nil
		-- the Chart's 0..1 (t up), as geometry.chartPoint gives it
		near(p.u, p.px / W)
		near(p.t, 1 - p.py / H)
		-- the mark: placed as geometry.marker places a child of size s
		-- centred there (any view: a view whose bounds are the panel's pixels)
		local v = { cx = W / 2, cy = H / 2, h = H, zoom = 1 }
		local mk = assert(geometry.marker(v, p.px, H - p.py, s))
		near(p.h, mk.h)
		near(p.v, mk.v)
		-- and its centre in pixels at h * (W - s) + s / 2
		near(p.h * (W - s) + s / 2, p.px)
		near(p.v * (H - s) + s / 2, p.py)
		-- the cross: a horizontal and a vertical arm of 2 * CALIB_ARM px through it
		local hz, vt = p.arm[1], p.arm[2]
		near((hz.xs[1] + hz.xs[2]) / 2, p.u)
		near(hz.ys[1], p.t)
		near(hz.ys[2], p.t)
		near((hz.xs[2] - hz.xs[1]) * W, 2 * a)
		near((vt.ys[1] + vt.ys[2]) / 2, p.t)
		near(vt.xs[1], p.u)
		near((vt.ys[1] - vt.ys[2]) * H, 2 * a)
		-- inside the Chart's 0..1
		for _, arm in ipairs(p.arm) do
			for i = 1, 2 do truthy(arm.xs[i] >= 0 and arm.xs[i] <= 1 and arm.ys[i] >= 0 and arm.ys[i] <= 1) end
		end
	end
	eq(next(want), nil, "a point missing")
	eq(pts[5].name, "middle")
	near(pts[5].h, 0.5)
	near(pts[5].v, 0.5)
end)

test("geometry.rect, rectUnit, rectPx, onRect: corners to a rectangle, its unit, pixels, a map point on it; nil and odd input", function()
	local r = assert(geometry.rect(10, 20, 650, 510))
	eq(r.w, 640)
	eq(r.h, 490)
	eq(r.cx, 330)
	eq(r.cy, 265)
	eq(geometry.rect(nil, 1, 2, 3), nil)
	eq(geometry.rect(0 / 0, 1, 2, 3), nil)
	eq(geometry.rect(1, 2, math.huge, 3), nil)
	eq(geometry.rect("1", 2, 3, 4), nil)
	-- the unit: pixels when any corner is past -0.5..1.5
	eq(geometry.rectUnit({ a = r }), "px")
	eq(geometry.rectUnit({ a = geometry.rect(0.1, 0.2, 0.5, 0.7), b = false }), "fraction")
	eq(geometry.rectUnit({}), "none")
	eq(geometry.rectUnit({ a = false, b = "x" }), "none")
	-- pixels: as they are, or times the viewport
	local f = geometry.rect(0.1, 0.2, 0.5, 0.7)
	local p = assert(geometry.rectPx(f, "fraction", { w = 1000, h = 800 }))
	near(p.x0, 100)
	near(p.y1, 560)
	near(p.h, 400)
	eq(geometry.rectPx(f, "fraction", nil), nil)
	eq(geometry.rectPx(f, "fraction", { w = 0 / 0, h = 1 }), nil)
	eq(geometry.rectPx(r, "px").w, 640)
	eq(geometry.rectPx(nil, "px"), nil)
	eq(geometry.rectPx(false, "px"), nil)
	eq(geometry.rectPx(r, "none", { w = 1, h = 1 }), nil)
	-- a map point on a rectangle that spans WIDTH x HEIGHT
	local x, y = geometry.onRect(r, geometry.WIDTH / 2, geometry.HEIGHT)
	near(x, 330)
	near(y, 510)
	eq(geometry.onRect(nil, 1, 1), nil)
	eq(geometry.onRect(false, 1, 1), nil)
end)

test("proto: calib takes show on / off or nothing and changes; maprect and calibstate only read, with no arguments", function()
	eq(proto.COMMANDS.calib.tag, "changes")
	eq(proto.COMMANDS.calib.planner, nil, "the switch is set with no planner open too")
	eq(proto.COMMANDS.maprect.tag, "reads")
	eq(proto.COMMANDS.calibstate.tag, "reads")
	eq(assert(proto.check("calib", { show = "on" })).show, "on")
	eq(assert(proto.check("calib", { show = "off" })).show, "off")
	eq(next(assert(proto.check("calib", nil))), nil)
	for _, bad in ipairs({ { show = true }, { show = "yes" }, { on = "on" } }) do
		local r, err = proto.check("calib", bad)
		eq(r, nil)
		truthy(type(err) == "string" and #err > 0)
	end
	eq(proto.check("maprect", { x = 1 }), nil)
	eq(proto.check("calibstate", { x = 1 }), nil)
	eq(proto.answer({ seq = 4, op = "calib", changed = true, calib = true }).calib, true)
	eq(proto.answer({ seq = 5, op = "calib", changed = false, calib = false }).calib, false)
	eq(proto.answer({ seq = 6, op = "undo", changed = false }).calib, nil)
end)

------------------------------------------------------------------------
-- the map's Chart fitted to its box (BHP-31: the gaps the Chart keeps
-- inside it made up for by its axis range)
------------------------------------------------------------------------

test("geometry.chartInsets: the engine's formula, halves cut to whole pixels, the bottom never below 0", function()
	-- fontSize 1 at UI scale 2: H 4 (BHP-31)
	local r = assert(geometry.chartInsets(4, 0, 0))
	eq(r.left, 8)
	eq(r.right, 2)
	eq(r.top, 4)
	eq(r.bottom, 0)
	-- the inherited font 14 (top 38, bottom 53 measured)
	r = assert(geometry.chartInsets(39, 0, 0))
	eq(r.top, 39)
	eq(r.bottom, 53)
	-- an even H: (H + 1) / 2 cut down; the labels' widths move left and right only
	r = assert(geometry.chartInsets(38, 30, 9))
	eq(r.left, 38)
	eq(r.right, 7)
	eq(r.bottom, 38 + 19 - 6)
	-- a negative bottom (H 2: 2 + 1 - 6) is 0
	eq(geometry.chartInsets(2, 0, 0).bottom, 0)
	eq(geometry.chartInsets(0, 0, 0).bottom, 0)
	eq(geometry.chartInsets(nil, 0, 0), nil)
	eq(geometry.chartInsets(4, 0 / 0, 0), nil)
	eq(geometry.chartInsets(4, 0, math.huge), nil)
	eq(geometry.chartInsets("4", 0, 0), nil)
end)

test("geometry.chartFontH: fontSize 1 is 4 screen px at UI scale 2; the font's pixels rounded, doubled", function()
	eq(geometry.CHART_FONT, 1)
	eq(geometry.CHART_SCALE, 2)
	eq(geometry.chartFontH(1, 2), 4)
	eq(geometry.chartFontH(1, 1), 2)
	eq(geometry.chartFontH(1, 1.5), 4)
	eq(geometry.chartFontH(1, 1.25), 2)
	eq(geometry.chartFontH(14, 2), 56)
end)

test("geometry.chartFit: the box measured gives the scale; none or an odd one assumes scale 2", function()
	-- not measured: scale 2, 1280 x 1040, the gaps of H 4
	local f = geometry.chartFit(nil)
	eq(f.measured, false)
	eq(f.scale, 2)
	eq(f.wpx, 1280)
	eq(f.hpx, 1040)
	eq(f.fontSize, 1)
	eq(f.H, 4)
	eq(f.insets.left, 8)
	eq(f.insets.right, 2)
	eq(f.insets.top, 4)
	eq(f.insets.bottom, 0)
	-- the game's own (BHP-31: 1280 x 1040 screen px at UI scale 2)
	f = geometry.chartFit({ w = 1280.2, h = 1039.8 })
	eq(f.measured, true)
	eq(f.wpx, 1280)
	eq(f.hpx, 1040)
	eq(f.scale, 2)
	eq(f.insets.top, 4)
	-- UI scale 1: H 2, the top gap 2, the bottom 0 (2 + 1 - 6 below 0)
	f = geometry.chartFit({ w = 640, h = 520 })
	eq(f.measured, true)
	eq(f.scale, 1)
	eq(f.H, 2)
	eq(f.insets.top, 2)
	eq(f.insets.bottom, 0)
	eq(f.insets.left, 8)
	-- UI scale 1.5: the font 2 px, H 4
	f = geometry.chartFit({ w = 960, h = 780 })
	eq(f.scale, 1.5)
	eq(f.H, 4)
	-- no layout of the map: assumed
	for _, bad in ipairs({ { w = 0, h = 0 }, { w = 0.5, h = 0.4 }, { w = 1280 }, { w = 0 / 0, h = 1040 },
		{ w = 1280, h = 10 }, { w = 99999, h = 1040 }, "1280", false }) do
		f = geometry.chartFit(bad)
		eq(f.measured, false, "measured from " .. tostring(bad))
		eq(f.scale, 2)
		eq(f.wpx, 1280)
	end
end)

test("geometry.chartAxes: the range narrowed by the gaps puts the data's 0..1 on the whole box, y up", function()
	local f = geometry.chartFit({ w = 1280, h = 1040 })
	local xMin, xMax, yMin, yMax = geometry.chartAxes(0, 0, f)
	near(xMin, 8 / 1280)
	near(xMax, 1 - 2 / 1280)
	-- y up: the bottom gap (0) on yMin, the top one (4) on yMax
	near(yMin, 0)
	near(yMax, 1 - 4 / 1040)
	-- where the Chart puts a value: from left to wpx - right over the range
	-- (screen px from the box's left), and from top down (from the box's top)
	local function sx(u) return 8 + (u - xMin) / (xMax - xMin) * (1280 - 8 - 2) end
	local function sy(t) return 4 + (yMax - t) / (yMax - yMin) * (1040 - 4 - 0) end
	for _, u in ipairs({ 0, 0.25, 0.5, 1 }) do near(sx(u), u * 1280, 1e-9, "x of " .. u) end
	for _, t in ipairs({ 0, 0.3, 1 }) do near(sy(t), (1 - t) * 1040, 1e-9, "y of " .. t) end
	-- a drag of mode "axis" (x0, y0): the same narrowing, moved
	local a, b, c, d = geometry.chartAxes(-0.1, 0.25, f)
	near(a, -0.1 + 8 / 1280)
	near(b, 0.9 - 2 / 1280)
	near(c, 0.25)
	near(d, 1.25 - 4 / 1040)
	-- the box: the same gaps off 0..1
	local box = geometry.chartBox(f)
	near(box.minx, 8 / 1280)
	near(box.maxx, 1 - 2 / 1280)
	near(box.miny, 0)
	near(box.maxy, 1 - 4 / 1040)
	-- scale 1: the gaps are twice the fraction
	xMin, xMax, yMin, yMax = geometry.chartAxes(0, 0, geometry.chartFit({ w = 640, h = 520 }))
	near(xMin, 8 / 640)
	near(yMax, 1 - 2 / 520)
end)

test("geometry.shiftClip: cut to a given box (the Chart's axis range) instead of 0..1", function()
	local box = { minx = 0.1, maxx = 0.9, miny = 0, maxy = 0.8 }
	local parts = geometry.shiftClip({ 0, 1 }, { 0.5, 0.5 }, 0, 0, box)
	eq(#parts, 1)
	near(parts[1].xs[1], 0.1)
	near(parts[1].xs[2], 0.9)
	parts = geometry.shiftClip({ 0.5, 0.5 }, { 0.5, 1 }, 0, 0, box)
	near(parts[1].ys[2], 0.8)
	-- without a box: 0..1 as before
	parts = geometry.shiftClip({ 0, 1 }, { 0.5, 0.5 }, 0, 0)
	near(parts[1].xs[1], 0)
	near(parts[1].xs[2], 1)
end)

------------------------------------------------------------------------
-- the stops' range discs (spec 11.5, present.FILL)
------------------------------------------------------------------------

test("spec 11.5 fill: by size class at first; the size classes 8 to 268 px by 2 (BHP-33); the class names", function()
	eq(present.FILL_DEFAULT.mode, "class")
	-- white at 0.10, the hovered 0.3 (spec 11.26 item 1, 0.22 before)
	eq(present.FILL_DEFAULT.alpha, 0.1)
	eq(present.FILL_DEFAULT.order, "under")
	eq(present.FILL.HOVER_ALPHA, 0.3)
	-- both alphas have a class
	local alphas = {}
	for _, a in ipairs(present.FILL.ALPHAS) do alphas[a] = true end
	truthy(alphas[present.FILL_DEFAULT.alpha] and alphas[present.FILL.HOVER_ALPHA])
	local sizes = present.fillSizes()
	eq(#sizes, 131)
	eq(sizes[1], 8)
	eq(sizes[2], 10)
	eq(sizes[#sizes], 268)
	for i = 2, #sizes do eq(sizes[i] - sizes[i - 1], 2) end
	eq(present.fillSizeClass(96), "bhp-fill-s96")
	eq(present.fillAlphaClass(0.05), "bhp-fill-a5")
	eq(present.fillAlphaClass(0.2), "bhp-fill-a20")
	eq(present.fillAlphaClass(0.4), "bhp-fill-a40")
	eq(present.fillAlphaClass(0.1), "bhp-fill-a10")
	eq(present.fillAlphaClass(0.22), "bhp-fill-a22")
	eq(present.fillAlphaClass(0.7), "bhp-fill-a70")
	-- one class per alpha, no two alike
	local seen = {}
	for _, a in ipairs(present.FILL.ALPHAS) do
		local c = present.fillAlphaClass(a)
		truthy(not seen[c], "twice: " .. c)
		seen[c] = true
	end
	-- white (spec 11.26 item 1; the blue of the range line before)
	eq(table.concat(present.FILL.RGB, ","), "1,1,1")
end)

test("zoom: stops where the range discs reach the measured size (BHP-33): + and the wheel stop at the town's discZoom, a town opens within it, the lower limit first", function()
	local F = present.FILL
	-- the widest area a stop has: a bus station's 175 m (spec 11.5 追記),
	-- wider than a street stop's; its frame decides for every disc
	eq(F.RADIUS, 175)
	truthy(F.RADIUS > coverage.RADIUS)
	-- the widest frame measured to draw right (-15)
	eq(F.MAX_SIZE, 268)
	local function frameAt(v, r)
		return present.fillFrame(2 * (r or F.RADIUS) / geometry.scale(v))
	end
	-- towns of several heights on the map (geometry.fit: at least 220 m)
	for _, half in ipairs({ 60, 150, 200, 300, 450, 900, 1600, 2500 }) do
		local pts = { { x = -half, y = -half }, { x = half, y = half } }
		local v = geometry.fit(pts)
		truthy(v.zoom >= geometry.MIN_ZOOM and v.zoom <= 1, "opened at " .. v.zoom)
		if v.zoom > geometry.MIN_ZOOM then
			-- opened with its discs: the 175 m frame within 268
			truthy(frameAt(v) <= F.MAX_SIZE + 1e-6, "opened at " .. frameAt(v) .. " px, h " .. v.h)
			local _, c0 = present.fillClassSize(frameAt(v))
			eq(c0, false)
		else
			-- a town too small for that: the lower limit first, as planned
			truthy(geometry.discZoom(v.h) == geometry.MIN_ZOOM, "h " .. v.h)
		end
		-- a large town opens at 1 (the whole town), a small one below it,
		-- just where its 175 m frame is 268
		if geometry.discZoom(v.h) >= 1 then
			eq(v.zoom, 1)
		elseif v.zoom > geometry.MIN_ZOOM then
			near(frameAt(v), F.MAX_SIZE, 1e-6)
		end
		-- the + button's 1.3 (controls.ZOOM_STEP) 20 times and the wheel's
		-- 1.2 as many: they stop where the 175 m frame is 268 (the lower
		-- limit 0.5 first, so a small town stays there), and go no further
		local cap = geometry.discZoom(v.h)
		local z = v
		for _ = 1, 20 do z = geometry.zoom(z, 1.3) end
		eq(z.zoom, cap)
		truthy(frameAt(z) <= F.MAX_SIZE + 1e-6 or cap == geometry.MIN_ZOOM, "h " .. v.h .. ": " .. frameAt(z))
		eq(geometry.zoom(z, 1.3).zoom, z.zoom)
		local w = v
		for _ = 1, 20 do w = geometry.zoom(w, 1.2) end
		eq(w.zoom, cap)
		-- at the limit the frame is 268 itself (the nearest the discs go)
		if cap > geometry.MIN_ZOOM and cap < geometry.MAX_ZOOM then near(frameAt(z), F.MAX_SIZE, 1e-6) end
	end
	-- a town about 900 m high on the map: up to about 1.29 times; 2000 m
	-- about 2.88; 300 m the lower limit 0.5 (its discs not shown)
	near(geometry.discZoom(900), 900 / (2 * 175 * 256 / 250 * 520 / 268), 1e-9)
	truthy(math.abs(geometry.discZoom(900) - 1.294) < 0.001, tostring(geometry.discZoom(900)))
	truthy(math.abs(geometry.discZoom(2000) - 2.876) < 0.001, tostring(geometry.discZoom(2000)))
	eq(geometry.discZoom(300), geometry.MIN_ZOOM)
	-- the largest towns: 8
	eq(geometry.discZoom(1e5), geometry.MAX_ZOOM)
	-- below about 348 m the lower limit wins
	eq(geometry.discZoom(220), geometry.MIN_ZOOM)
	truthy(geometry.discZoom(360) > geometry.MIN_ZOOM)
	-- the smallest view geometry.fit makes opens at the lower limit
	local small = geometry.fit({ { x = 0, y = 0 } })
	near(small.h, 220, 1e-9)
	eq(small.zoom, geometry.MIN_ZOOM)
	-- nil-safe
	eq(geometry.discZoom(nil), geometry.MAX_ZOOM)
	eq(geometry.discZoom(0 / 0), geometry.MAX_ZOOM)
	eq(geometry.discZoom(-5), geometry.MAX_ZOOM)
	eq(geometry.limit, nil, "no view is held to a cap any more")
end)

test("spec 11.5 fill: a frame's width rounds to the nearest size class (within 1 px), clamped at both ends", function()
	local function cs(d) local s, c = present.fillClassSize(d); return s, c end
	local cases = {
		{ 96, 96, false }, { 96.99, 96, false }, { 97, 98, false }, { 97.01, 98, false },
		{ 98.99, 98, false }, { 137, 138, false }, { 136.9, 136, false }, { 9, 10, false }, { 8.99, 8, false },
		{ 8, 8, false }, { 7, 8, false }, { 6.99, 8, true }, { 0, 8, true }, { -5, 8, true },
		{ 200, 200, false }, { 200.99, 200, false }, { 201, 202, false }, { 203.9, 204, false },
		{ 267, 268, false }, { 268, 268, false }, { 268.99, 268, false },
		-- past the widest class (ui.lua places no disc there, BHP-33)
		{ 269, 268, true }, { 348, 268, true }, { 438, 268, true }, { 683, 268, true },
	}
	for _, c in ipairs(cases) do
		local s, clamped = cs(c[1])
		eq(s, c[2], "size of " .. c[1])
		eq(clamped, c[3], "clamped of " .. c[1])
	end
	-- every width rounds to a class that exists
	local exists = {}
	for _, s in ipairs(present.fillSizes()) do exists[s] = true end
	for d = 0, 700, 0.73 do
		local s = cs(d)
		truthy(exists[s], "no class " .. s .. " for " .. d)
	end
	for _, bad in ipairs({ 0 / 0, math.huge, -math.huge, "96", {} }) do
		eq(present.fillClassSize(bad), nil, tostring(bad))
	end
end)

test("fill: the frame is the circle's width x 256 / 250 (the picture's disc), its class within 1 px of it", function()
	eq(present.FILL.DISC_PX, 256)
	eq(present.FILL.DISC_D, 250)
	near(present.fillFrame(250), 256)
	near(present.fillFrame(125), 128)
	-- the circle measured in the player's game (BHP-31: about 137 px
	-- at the map's scale, drawn 136 by the 8 px classes)
	local f = present.fillFrame(137)
	near(f, 137 * 256 / 250)
	local s = present.fillClassSize(f)
	eq(s, 140)
	truthy(math.abs(s - f) <= 1, "the class " .. s .. " more than 1 px off " .. f)
	-- the disc drawn in that frame is the circle's width within 1 px x 250 / 256
	truthy(math.abs(s * 250 / 256 - 137) <= 1, "the disc " .. s * 250 / 256)
	-- every width from 8 to 261 (a frame up to 267.3, within the widest
	-- class 268): the class within 1 px of the frame (a half step rounds
	-- up: exactly 1 at a half)
	for d = 8, 261, 0.37 do
		local fr = present.fillFrame(d)
		local cls, clamped = present.fillClassSize(fr)
		eq(clamped, false, "clamped at " .. d)
		truthy(math.abs(cls - fr) <= 1 + 1e-9, "off by more than 1 at " .. d)
		eq(cls % 2, 0)
	end
	for _, bad in ipairs({ 0 / 0, math.huge, "96", {} }) do eq(present.fillFrame(bad), nil, tostring(bad)) end
end)

test("fill: fillBox puts the square's middle at the place's pixel; h, v as marker's, past 0..1 at the edge", function()
	local v = { cx = 0, cy = 0, h = 520, zoom = 1 }
	-- 1 m a pixel: the middle of the map is (320, 260)
	local b = geometry.fillBox(v, 0, 0, 100)
	eq(b.px, 320)
	eq(b.py, 260)
	eq(b.size, 100)
	eq(b.h, (320 - 50) / (640 - 100))
	eq(b.v, (260 - 50) / (520 - 100))
	eq(b.clipped, false)
	eq(b.visible, true)
	-- a mark-sized square: the same place as geometry.marker
	local mk = geometry.marker(v, 30, -40, 16)
	local fb = geometry.fillBox(v, 30, -40, 16)
	truthy(math.abs(mk.h - fb.h) < 1e-12 and math.abs(mk.v - fb.v) < 1e-12)
	-- over the left edge: h below 0, clipped, still visible
	b = geometry.fillBox(v, -300, 0, 100)
	truthy(b.h < 0, tostring(b.h))
	eq(b.clipped, true)
	eq(b.visible, true)
	-- the engine's alignment formula puts its left side where the circle's is
	near(b.h * (640 - 100), (-300 + 320) - 50)
	-- wholly off the map: not visible
	b = geometry.fillBox(v, -400, 0, 100)
	eq(b.visible, false)
	-- wider than the map: its own width less the map's in the denominator
	b = geometry.fillBox(v, 0, 0, 800)
	eq(b.clipped, true)
	eq(b.visible, true)
	near(b.h * (640 - 800), 320 - 400)
	-- exactly as wide as the map: 0
	eq(geometry.fillBox(v, 0, 0, 640).h, 0)
	eq(geometry.fillBox(v, 0 / 0, 0, 10), nil)
	eq(geometry.fillBox(v, 0, 0, 0), nil)
	eq(geometry.fillBox(v, 0, 0, -1), nil)
	eq(geometry.fillBox(v, 0, 0, nil), nil)
end)

test("spec 11.5 fill: a disc wider and higher than the map is placed by the same rule, its middle at the stop, h and v past 0..1", function()
	local W, H = geometry.WIDTH, geometry.HEIGHT
	local v = { cx = 0, cy = 0, h = 520, zoom = 1 }
	-- the widest class, its middle in the map, near a corner, past a corner
	for _, at in ipairs({ { 0, 0 }, { -250, 200 }, { 400, -320 } }) do
		local b = assert(geometry.fillBox(v, at[1], at[2], 2072))
		-- where the layout's rule (h * (W - size), its left side) puts it
		near(b.h * (W - 2072) + 2072 / 2, b.px, 1e-6)
		near(b.v * (H - 2072) + 2072 / 2, b.py, 1e-6)
		eq(b.clipped, true)
		eq(b.visible, true, "a disc over the map is seen")
	end
	-- in the middle: h = v = 0.5 (its middle on the map's)
	local b = geometry.fillBox(v, 0, 0, 2072)
	near(b.h, 0.5)
	near(b.v, 0.5)
	-- a disc between the map's height and width (600): h as below it, v past it
	b = geometry.fillBox(v, 100, 0, 600)
	near(b.h * (W - 600) + 300, b.px, 1e-6)
	near(b.v * (H - 600) + 300, b.py, 1e-6)
	-- far off: not seen
	eq(geometry.fillBox(v, 5000, 0, 2072).visible, false)
end)

test("proto: fill takes only the listed values; fillstate only reads", function()
	eq(proto.COMMANDS.fill.tag, "changes")
	eq(proto.COMMANDS.fillstate.tag, "reads")
	eq(proto.COMMANDS.fill.planner, nil, "the settings change with no planner open too")
	local a = assert(proto.check("fill", { mode = "class", alpha = 0.3, order = "over", overflow = "overflow" }))
	eq(a.mode, "class")
	eq(a.alpha, 0.3)
	eq(a.order, "over")
	eq(a.overflow, "overflow")
	for _, m in ipairs({ "off", "style", "class" }) do eq(assert(proto.check("fill", { mode = m })).mode, m) end
	for _, al in ipairs(present.FILL.ALPHAS) do eq(assert(proto.check("fill", { alpha = al })).alpha, al) end
	eq(next(assert(proto.check("fill", nil))), nil)
	for _, bad in ipairs({ { mode = "on" }, { mode = "STYLE" }, { alpha = 0.25 }, { alpha = 0 }, { alpha = 1 },
		{ alpha = "0.2" }, { alpha = 0 / 0 }, { order = "top" }, { overflow = "clip" }, { size = 96 }, { mode = true } }) do
		local r, err = proto.check("fill", bad)
		eq(r, nil)
		truthy(type(err) == "string" and #err > 0)
	end
	eq(next(assert(proto.check("fillstate", nil))), nil)
	eq(proto.check("fillstate", { mode = "class" }), nil)
	eq(proto.answer({ seq = 4, op = "fill", changed = true, fill = { mode = "class" } }).fill.mode, "class")
end)

test("proto: fill takes BHP-33's switches (force, chart, image, measure as true or false, only as a stop id or all)", function()
	local a = assert(proto.check("fill", { force = true, chart = false, image = false, measure = true, only = "g12345" }))
	eq(a.force, true)
	eq(a.chart, false)
	eq(a.image, false)
	eq(a.measure, true)
	eq(a.only, "g12345")
	eq(assert(proto.check("fill", { only = "n3" })).only, "n3")
	eq(assert(proto.check("fill", { only = "all" })).only, "all")
	for _, bad in ipairs({ { force = "true" }, { force = 1 }, { chart = "off" }, { image = 0 }, { measure = "on" },
		{ only = 12345 }, { only = "x1" }, { only = "" }, { only = true } }) do
		local r, err = proto.check("fill", bad)
		eq(r, nil)
		truthy(type(err) == "string" and #err > 0)
	end
	eq(proto.answer({ seq = 5, op = "fill", changed = true, fill = { force = true } }).fill.force, true)
end)

test("fill force (BHP-33): classes 270..518 by 2 past the play's, the nearest of all with force, the play's alone without", function()
	local sizes = present.fillForceSizes()
	eq(#sizes, 125)
	eq(sizes[1], 270)
	eq(sizes[#sizes], 518)
	eq(present.FILL.FORCE_MAX_SIZE, 518)
	local s, c = present.fillClassSize(348)
	eq(s, 268)
	eq(c, true)
	s, c = present.fillClassSize(348, true)
	eq(s, 348)
	eq(c, false)
	s, c = present.fillClassSize(437.3, true)
	eq(s, 438)
	eq(c, false)
	s, c = present.fillClassSize(700, true)
	eq(s, 518)
	eq(c, true)
	-- below 268 force picks what play picks
	for d = 8, 268, 3.7 do eq(present.fillClassSize(d, true), present.fillClassSize(d)) end
	-- every width rounds to a class that exists
	local exists = {}
	for _, x in ipairs(present.fillSizes()) do exists[x] = true end
	for _, x in ipairs(sizes) do exists[x] = true end
	for d = 0, 700, 0.73 do truthy(exists[(present.fillClassSize(d, true))], "no class for " .. d) end
	-- the defaults: every BHP-33 switch off
	local D = present.FILL_DEFAULT
	eq(D.force, false)
	eq(D.chart, true)
	eq(D.image, true)
	eq(D.measure, false)
	eq(D.only, nil)
end)

------------------------------------------------------------------------
-- spec 11.9: a click on the map chooses a group; the menu's join puts a
-- stop in; a click on a line
------------------------------------------------------------------------

test("plan: cycleGroup goes round the groups after the current one; groupsOf lists a stop's groups in order", function()
	local s = sample()
	plan.newGroupFrom(s, "n1") -- group 1
	plan.newGroupFrom(s, "n2") -- group 2, current
	eq(s.current, 2)
	-- the current group among them: the next in the list's order, round
	eq(plan.cycleGroup(s, { 0, 1, 2 }), 0, "after the last, the first")
	plan.setCurrent(s, 0)
	eq(plan.cycleGroup(s, { 2, 0 }), 2, "in the list's order, not the given one")
	-- the current group not among them: the first of them
	eq(plan.cycleGroup(s, { 2, 1 }), 1)
	eq(plan.cycleGroup(s, { 0 }), 0, "the current group alone stays")
	eq(plan.cycleGroup(s, {}), nil)
	eq(plan.cycleGroup(s, { 99 }), nil, "no such group")
	eq(plan.cycleGroup(s, nil), nil)
	-- a stop of two groups (alsoIn): both, in the list's order
	local st = plan.stop(s, "n3")
	st.group, st.alsoIn = 2, { [1] = true }
	eq(table.concat(plan.groupsOf(s, st), ","), "1,2")
	eq(#plan.groupsOf(s, plan.stop(s, "g900")), 0, "in no group")
	eq(#plan.groupsOf(s, nil), 0)
end)

test("plan: canJoin is true unless the stop is in the current group alone, or the hub's", function()
	local s = sample()
	plan.newGroupFrom(s, "n1") -- group 1, current
	eq(plan.canJoin(s, "n1"), false, "in the current group alone")
	eq(plan.canJoin(s, "n2"), true, "in another group")
	eq(plan.canJoin(s, "g900"), true, "in no group")
	-- in the current group and another (alsoIn): join takes it out of the other
	local st = plan.stop(s, "n1")
	st.alsoIn = { [0] = true }
	eq(plan.canJoin(s, "n1"), true)
	truthy(plan.join(s, "n1"))
	eq(st.group, 1)
	eq(st.alsoIn, nil)
	eq(plan.canJoin(s, "n1"), false)
	-- an excluded stop of the current group comes back by join
	plan.exclude(s, "n1")
	eq(plan.canJoin(s, "n1"), true)
	eq(plan.canJoin(s, "nope"), false)
	eq(plan.canJoin(s, nil), false)
	plan.setHub(s, { kind = "stop", id = "n2" })
	eq(plan.canJoin(s, "n2"), false, "the hub's stop")
end)

test("geometry: the nearest route within 6 px, a tie goes round the tied groups", function()
	eq(geometry.PICK.TOL_PX, 6)
	eq(geometry.PICK.TIE_PX, 1)
	eq(geometry.PICK.SLOP_PX, 4)
	-- three groups' lines along y = 0, 10 and 10.5 m; 1 screen px per metre
	local lines = {
		{ group = 7, points = { { x = 0, y = 0 }, { x = 100, y = 0 } } },
		{ group = 3, points = { { x = 0, y = 10 }, { x = 100, y = 10 } } },
		{ group = 3, points = { { x = 50, y = 4 }, { x = 50, y = 5 } } }, -- a second leg of group 3
		{ group = 5, points = { { x = 0, y = 10.5 }, { x = 100, y = 10.5 } } },
		{ group = 9, points = { { x = 0, y = 500 } } },                     -- one point only
		{ points = { { x = 0, y = 0 }, { x = 1, y = 0 } } },                -- no group: left out
	}
	local hits = geometry.routeHits(lines, 20, 2, 1)
	eq(hits[1].group, 7)
	near(hits[1].d, 2)
	eq(hits[2].group, 3, "group 3 at its nearest leg")
	near(hits[2].d, 8)
	eq(#hits, 4, "each group once")
	local groups, d = geometry.pickGroups(hits)
	eq(table.concat(groups, ","), "7")
	near(d, 2)
	-- the screen px per metre scale the distances
	near(geometry.routeHits(lines, 20, 2, 2)[1].d, 4)
	eq(#geometry.pickGroups(geometry.routeHits(lines, 20, 2, 4)), 0, "8 px: past 6")
	-- 0.5 px apart (under 1 px): both groups, in the hits' order
	groups = geometry.pickGroups(geometry.routeHits(lines, 20, 14, 1))
	eq(table.concat(groups, ","), "5,3")
	-- the tied groups go round, as a stop of two groups does
	local s = sample()
	plan.newGroupFrom(s, "n1") -- 1
	plan.newGroupFrom(s, "n2") -- 2
	plan.newGroupFrom(s, "n3") -- 3, current
	plan.newGroupFrom(s, "n4") -- 4
	s.groups[#s.groups + 1] = { id = 5, name = "#6", color = 5, kind = "p2p", veh = 2 }
	plan.stop(s, "g900").group = 5 -- not empty, so not pruned
	plan.setCurrent(s, 1)
	eq(plan.cycleGroup(s, groups), 3, "the first of them in the list's order")
	plan.setCurrent(s, 3)
	eq(plan.cycleGroup(s, groups), 5)
	plan.setCurrent(s, 5)
	eq(plan.cycleGroup(s, groups), 3)
	-- 1.6 px apart (4.2 and 5.8): the nearest alone
	eq(table.concat(geometry.pickGroups(geometry.routeHits(lines, 20, 4.2, 1)), ","), "7")
	-- 0.8 px apart (4.6 and 5.4): both
	eq(table.concat(geometry.pickGroups(geometry.routeHits(lines, 20, 4.6, 1)), ","), "7,3")
	-- exactly 6 px is in, far is none, no lines is none
	eq(table.concat(geometry.pickGroups(geometry.routeHits(lines, 20, -6, 1)), ","), "7")
	local none, nd = geometry.pickGroups(geometry.routeHits(lines, 20, 300, 1))
	eq(#none, 0)
	truthy(nd > 6)
	none, nd = geometry.pickGroups(geometry.routeHits({}, 0, 0, 1))
	eq(#none, 0)
	eq(nd, nil)
end)

test("geometry: screenToMap from the Chart's measured rectangle (screen px, 2 per map px); none without one", function()
	local chart = { x0 = 100, y0 = 50, w = 1280, h = 1040 }
	local px, py, k = geometry.screenToMap(chart, 100 + 640, 50 + 520)
	near(px, 320)
	near(py, 260)
	near(k, 2)
	px, py = geometry.screenToMap(chart, 100, 50)
	near(px, 0)
	near(py, 0)
	-- the nudge is added to the mouse before (one place for a correction)
	geometry.PICK.NUDGE.x, geometry.PICK.NUDGE.y = 4, -2
	px, py = geometry.screenToMap(chart, 100, 50)
	geometry.PICK.NUDGE.x, geometry.PICK.NUDGE.y = 0, 0
	near(px, 2)
	near(py, -1)
	local no, why = geometry.screenToMap(nil, 1, 1)
	eq(no, nil)
	truthy(why:find("not measured", 1, true))
	eq(geometry.screenToMap({ x0 = 0, y0 = 0, w = 0, h = 10 }, 1, 1), nil)
	eq(geometry.screenToMap(chart, nil, 1), nil)
	eq(geometry.screenToMap(chart, 0 / 0, 1), nil)
	-- onMark: a mark's box in map px
	local marks = { { px = 100, py = 100, w = 36, h = 20, key = "hub" } }
	eq(geometry.onMark(marks, 117, 109).key, "hub")
	eq(geometry.onMark(marks, 119, 100), nil)
	eq(geometry.onMark(marks, 100, 111), nil)
	eq(geometry.onMark(nil, 0, 0), nil)
end)

test("spec 11.10: the streets and the other lines are dark, a group not current at 0.55 of its colour", function()
	local C = present.MAP_COLORS
	truthy(present.luminance(C.ROAD) <= 0.12, "the street's " .. present.luminance(C.ROAD))
	truthy(present.luminance(C.ROAD) >= 0.08)
	truthy(present.luminance(C.ROAD) > present.luminance({ 0.18, 0.29, 0.17 }), "over the map's ground (bhp.css.lua bhp-map)")
	truthy(present.luminance(C.OTHER_LINE) > present.luminance(C.ROAD), "the other lines over the street")
	eq(C.DIM_OTHER, 0.55)
	for i = 1, #present.PALETTE do
		local c = present.PALETTE[i]
		local d = present.dim(c, C.DIM_OTHER)
		for k = 1, 3 do near(d[k], c[k] * 0.55, 1e-12) end
		truthy(present.luminance(d) > present.luminance(C.OTHER_LINE), "colour " .. i .. " dimmed under the grey lines")
	end
	-- the luminance as the spec measured the old street (0.48)
	near(present.luminance({ 0.74, 0.72, 0.66 }), 0.477, 0.002)
	near(present.luminance({ 0, 0, 0 }), 0)
	near(present.luminance({ 1, 1, 1 }), 1, 1e-9)
end)

------------------------------------------------------------------------
-- consist (spec 3.5 6, 3.7, 11.11)
------------------------------------------------------------------------

local CT = function(key, p)
	if key == "BHP_CONSIST_RUN" then return p.name .. " x" .. p.n end
	if key == "BHP_CONSIST" then return p.names .. " (" .. p.cap .. ")" end
	return key
end
local CINFO = {
	[1] = { name = "Bus A", capacity = 30, topSpeed = 20, price = 100 },
	[2] = { name = "Bus B", capacity = 40, topSpeed = 25, price = 150 },
	[10] = { name = "Tram M", capacity = 50, topSpeed = 15, electricOnly = true, onRoad = true, price = 300 },
	[11] = { name = "Tram T", capacity = 60, topSpeed = 12, electricOnly = false, onRoad = true, price = 200 },
	[12] = { name = "Horse", capacity = 20, topSpeed = 5, onRoad = true, price = 50 },
	[20] = { name = "Mono", capacity = 80, topSpeed = 30, onRoad = false, price = 900 },
	[30] = { name = "Freight", capacity = 0, price = 10 },
	[40] = { capacity = 10 },
}

test("spec 11.11 consist.key/models: ids in order; nil, empty, NaN and fractions are no key", function()
	eq(consist.key({ 10, 11, 10 }), "10,11,10")
	eq(consist.key({ 10, 10 }) ~= consist.key({ 10 }), true)
	eq(consist.key(nil), nil)
	eq(consist.key({}), nil)
	eq(consist.key({ 0 / 0 }), nil)
	eq(consist.key({ 1.5 }), nil)
	eq(consist.key({ userdata() }), nil)
	eq(table.concat(consist.models("10,11,10"), ","), "10,11,10")
	eq(consist.models(""), nil)
	eq(consist.models(nil), nil)
	eq(consist.models("a,b"), nil)
end)

test("spec 11.11 consist.label: names joined, a run as x n, the seats; an unnamed model shows its id", function()
	eq(consist.label({ 10 }, CINFO, CT), "Tram M (50)")
	eq(consist.label({ 10, 10, 10 }, CINFO, CT), "Tram M x3 (150)")
	eq(consist.label({ 10, 10 }, CINFO, CT), "Tram M x2 (100)")
	eq(consist.label({ 10, 11, 10 }, CINFO, CT), "Tram M + Tram T + Tram M (160)")
	eq(consist.label({ 10, 10, 11 }, CINFO, CT), "Tram M x2 + Tram T (160)")
	eq(consist.label({ 40 }, CINFO, CT), "40 (10)")
	eq(consist.label({ 99 }, CINFO, CT), "99 (0)", "unreadable model")
	eq(consist.label({ 10 }, nil, CT), "10 (0)", "no info at all")
	-- info as a function
	eq(consist.label({ 1 }, function(id) return CINFO[id] end, CT), "Bus A (30)")
end)

test("spec 11.11 consist: capacity, wire, top speed (slowest), price (nil if one unknown), on road", function()
	eq(consist.capacity({ 10, 11 }, CINFO), 110)
	eq(consist.capacity(nil, CINFO), 0)
	eq(consist.needsWire({ 11, 10 }, CINFO), true)
	eq(consist.needsWire({ 11, 12 }, CINFO), false)
	eq(consist.needsWire({ 99 }, CINFO), false)
	eq(consist.topSpeed({ 10, 11 }, CINFO), 12)
	eq(consist.topSpeed({ 99 }, CINFO), nil)
	eq(consist.price({ 10, 11 }, CINFO), 500)
	eq(consist.price({ 10, 99 }, CINFO), nil)
	eq(consist.price({}, CINFO), nil)
	eq(consist.onRoad({ 10, 20 }, CINFO), false)
	eq(consist.onRoad({ 10, 99 }, CINFO), true)
end)

test("spec 11.11 consist.newer: purchase time first, else the larger entity id; nil", function()
	eq(consist.newer({ entity = 1, purchase = 20 }, { entity = 9, purchase = 10 }), true)
	eq(consist.newer({ entity = 1, purchase = 10 }, { entity = 9, purchase = 20 }), false)
	-- a time read before none, whatever the ids: one order (table.sort)
	eq(consist.newer({ entity = 9 }, { entity = 1, purchase = 20 }), false, "a time missing: after one with a time")
	eq(consist.newer({ entity = 1, purchase = 20 }, { entity = 9 }), true)
	eq(consist.newer({ entity = 9 }, { entity = 1 }), true, "both missing: ids")
	-- sorting a mix: no "invalid order function", times first
	local mix = {}
	for i = 1, 40 do mix[i] = { entity = i, purchase = (i % 3 == 0) and i * 10 or nil } end
	local okS, errS = pcall(table.sort, mix, consist.newer)
	truthy(okS, tostring(errS))
	eq(mix[1].entity, 39)
	eq(mix[#mix].entity, 1)
	eq(consist.newer({ entity = 9, purchase = 5 }, { entity = 1, purchase = 5 }), true, "same time: ids")
	eq(consist.newer({ entity = 1 }, nil), true)
	eq(consist.newer(nil, { entity = 1 }), false)
end)

local function cveh(entity, line, kind, models, purchase, extra)
	local v = { entity = entity, line = line, kind = kind, models = models, purchase = purchase }
	for k, x in pairs(extra or {}) do v[k] = x end
	return v
end

test("spec 11.11 consist.collect: one row per consist, counted, newest first; buses and trams apart", function()
	local vs = {
		cveh(100, 1, "tram", { 10 }, 10),
		cveh(101, 1, "tram", { 10, 10 }, 30),
		cveh(102, 2, "tram", { 10 }, 20),
		cveh(103, 3, "bus", { 1 }, 5),
		cveh(104, 3, "bus", { 2 }, 6),
	}
	local c = consist.collect(vs, CINFO, CT)
	eq(#c.tram, 2)
	eq(c.tram[1].key, "10,10")
	eq(c.tram[2].key, "10")
	eq(c.tram[2].count, 2)
	eq(c.tram[2].newest, 20)
	eq(c.tram[2].sample.entity, 102, "the newest vehicle is the sample")
	eq(c.tram[1].label, "Tram M x2 (100)")
	eq(c.tram[1].needsWire, true)
	eq(#c.bus, 2)
	eq(c.bus[1].key, "2")
	eq(c.bus[1].topSpeed, 25)
end)

test("spec 11.11 consist.collect: off a line, other carriers, no models, freight, monorail trams and junk left out", function()
	local vs = {
		cveh(1, nil, "tram", { 10 }, 1),
		cveh(2, -1, "tram", { 10 }, 1),
		cveh(3, 1, "other", { 10 }, 1),
		cveh(4, 1, "tram", {}, 1),
		cveh(5, 1, "bus", { 30 }, 1),
		cveh(6, 1, "tram", { 10, 20 }, 1),
		cveh(7, 1, "tram", nil, 1),
		"junk", userdata(), 42,
		cveh(8, 1, "tram", { 11 }, 1),
	}
	local c = consist.collect(vs, CINFO, CT)
	eq(#c.tram, 1)
	eq(c.tram[1].key, "11")
	eq(#c.bus, 0)
	local e = consist.collect(nil, CINFO, CT)
	eq(#e.bus + #e.tram, 0)
	local u = consist.collect({}, nil, CT)
	eq(#u.tram, 0)
end)

test("spec 11.11 consist.collect: a purchase time not read orders by entity id", function()
	local c = consist.collect({ cveh(5, 1, "bus", { 1 }), cveh(9, 1, "bus", { 2 }) }, CINFO, CT)
	eq(c.bus[1].key, "2")
	eq(c.bus[1].newest, nil)
end)

test("spec 11.11 consist.choose: the kept choice while listed, else the first group with a vehicle, else the game's newest, else none", function()
	local list = { { key = "10,10" }, { key = "10" }, { key = "11" } }
	local groups = {
		{ id = 0, vehicles = {} },
		{ id = 1, vehicles = { cveh(1, 1, "tram", { 11 }, 5), cveh(2, 1, "tram", { 10 }, 8), cveh(3, 1, "tram", { 99 }, 99) } },
		{ id = 2, vehicles = { cveh(4, 2, "tram", { 10, 10 }, 50) } },
	}
	local c = consist.choose(list, groups, nil)
	eq(c.key, "10")
	eq(c.why, "group")
	eq(c.group, 1)
	-- kept while listed
	local k = consist.choose(list, groups, { key = "11", why = "user" })
	eq(k.key, "11")
	eq(k.why, "user")
	-- a kept one gone: chosen again
	eq(consist.choose(list, groups, { key = "12", why = "user" }).key, "10")
	-- no group has one: the newest of the game
	local g = consist.choose(list, { { id = 0, vehicles = {} } }, nil)
	eq(g.key, "10,10")
	eq(g.why, "game")
	eq(consist.choose(list, nil, nil).why, "game")
	-- empty
	local e = consist.choose({}, groups, { key = "10" })
	eq(e.key, nil)
	eq(e.why, "empty")
	eq(consist.choose(nil, nil, nil).why, "empty")
end)

test("spec 11.59 consist.quietest: the least noise first; the same: most seats, the newest, the smaller id; no or a negative noise last; nil and none", function()
	local function ids(list)
		local out = {}
		for i, v in ipairs(list) do out[i] = tostring(v.id) end
		return table.concat(out, ",")
	end
	local models = {
		{ id = 9, noise = 5, capacity = 10, from = 1900 },
		{ id = 1, noise = nil, capacity = 99, from = 1990 },
		{ id = 2, noise = -1, capacity = 98, from = 1990 },
		{ id = 8, noise = 5, capacity = 10, from = 1900 },
		{ id = 7, noise = 5, capacity = 10, from = 1920 },
		{ id = 6, noise = 5, capacity = 20, from = 1850 },
		{ id = 5, noise = 0, capacity = 1, from = 1850 },
		{ id = 3, noise = 0 / 0, capacity = 97, from = 1990 },
		{ id = 4, noise = 30, capacity = 100, from = 1990 },
	}
	eq(ids(consist.quietest(models)), "5,6,7,8,9,4,1,2,3")
	eq(models[1].id, 9, "the list given is left as it was")
	eq(#consist.quietest({}), 0)
	eq(#consist.quietest(nil), 0)
	eq(ids(consist.quietest({ "junk", userdata(), { id = 3 }, { noise = 1 } })), "3", "no id: no model to buy")
end)

test("spec 11.59 consist.saleRow: the row of a model on sale: none running, its noise; needsWire; bought as one car, side front, one group", function()
	local row = consist.saleRow({ id = 10, noise = 12, capacity = 50, from = 1915 }, CINFO, CT)
	eq(row.key, "10")
	eq(row.models[1], 10)
	eq(row.count, 0)
	eq(row.newest, nil)
	eq(row.noise, 12)
	eq(row.quietest, true)
	eq(row.capacity, 50)
	eq(row.label, "Tram M (50)")
	eq(row.needsWire, true)
	eq(consist.saleRow({ id = 1, noise = 1 }, CINFO, CT).needsWire, false)
	local b = consist.buyParts(row, 1234)
	eq(#b.parts, 1)
	eq(b.parts[1].modelId, 10)
	eq(b.parts[1].reversed, false)
	eq(#b.groups, 1)
	eq(b.groups[1], 1)
	eq(b.mu, nil)
	eq(b.purchaseTime, 1234)
	eq(consist.saleRow(nil, CINFO, CT), nil)
	eq(consist.saleRow({}, CINFO, CT), nil)
end)

test("spec 11.59 consist.choose: the row on sale is chosen as quietest; once vehicles run the choice is made anew, not kept", function()
	local sale = { { key = "10", quietest = true } }
	local c = consist.choose(sale, {}, nil)
	eq(c.key, "10")
	eq(c.why, "quietest")
	c = consist.choose(sale, {}, { key = "10", why = "user" })
	eq(c.why, "quietest", "nothing runs any more: not the player's choice")
	eq(consist.choose(sale, {}, { key = "10", why = "quietest" }).why, "quietest")
	-- bought: the same key, now of the group
	local list = { { key = "11" }, { key = "10" } }
	local groups = { { id = 3, vehicles = { cveh(1, 1, "tram", { 10 }, 5) } } }
	local r = consist.choose(list, groups, { key = "10", why = "quietest" })
	eq(r.key, "10")
	eq(r.why, "group")
	eq(r.group, 3)
	r = consist.choose(list, {}, { key = "10", why = "quietest" })
	eq(r.key, "11", "no group's: the game's newest, not the one that was quietest")
	eq(r.why, "game")
end)

test("spec 11.59 consist.unread: a bus or tram on a line whose model was not read; a freight one, a train, one off the lines is none", function()
	local function info(id) return id == 666 and {} or CINFO[id] end
	eq(consist.unread({ cveh(1, 1, "bus", { 30 }), cveh(2, 1, "tram", { 10, 20 }), cveh(3, 1, "other", { 666 }),
		cveh(4, nil, "bus", { 666 }), "junk" }, info), nil)
	local u = consist.unread({ cveh(1, 1, "bus", { 1 }), cveh(7, 1, "bus", { 1, 666 }), cveh(8, 1, "tram", { 666 }) }, info)
	eq(u.n, 2)
	truthy(u.first:find("7", 1, true) and u.first:find("666", 1, true), u.first)
	eq(consist.unread(nil, info), nil)
end)

test("spec 11.11 consist.buyParts: parts in order with their sides; groups and mu kept when they add up", function()
	local row = { models = { 10, 11, 10 }, sample = { models = { 10, 11, 10 }, reversed = { false, false, true }, groups = { 2, 1 }, mu = { "a.mdl", "b.mdl" } } }
	local b = consist.buyParts(row, 1000)
	eq(#b.parts, 3)
	eq(b.parts[3].modelId, 10)
	eq(b.parts[3].reversed, true)
	eq(b.parts[1].reversed, false)
	eq(table.concat(b.groups, ","), "2,1")
	eq(table.concat(b.mu, ","), "a.mdl,b.mdl")
	eq(b.purchaseTime, 1000)
end)

test("spec 11.11 consist.buyParts: groups not adding up become one per part; mu of another length dropped; no time refused", function()
	local row = { models = { 10, 11 }, sample = { models = { 10, 11 }, groups = { 3 }, mu = { "x" } } }
	local b = consist.buyParts(row, 5)
	eq(table.concat(b.groups, ","), "1,1")
	eq(b.mu, nil)
	local r2 = { models = { 10, 11 }, sample = { models = { 10, 11 }, groups = { 2 }, mu = { "x", "y" } } }
	local b2 = consist.buyParts(r2, 5)
	eq(table.concat(b2.groups, ","), "2")
	eq(b2.mu, nil)
	local r3 = { models = { 10, 11 }, sample = { models = { 10, 11 }, groups = { 1, 0.5 } } }
	eq(table.concat(consist.buyParts(r3, 5).groups, ","), "1,1")
	-- no sample: one group per part, not reversed
	local b4 = consist.buyParts({ models = { 1 } }, 5)
	eq(b4.parts[1].reversed, false)
	eq(table.concat(b4.groups, ","), "1")
	local none, why = consist.buyParts({ models = { 1 } }, 0)
	eq(none, nil)
	eq(why, "notime")
	eq(consist.buyParts({ models = { 1 } }, nil), nil)
	eq(consist.buyParts(nil, 5), nil)
	eq(consist.buyParts({ models = {} }, 5), nil)
end)

test("spec 11.11 consist.toReplace/quote: others of the kind; the difference when every value read, else the buy sum", function()
	local vs = {
		{ entity = 1, kind = "tram", models = { 10 }, value = 120 },
		{ entity = 2, kind = "tram", models = { 11 }, value = 80 },
		{ entity = 3, kind = "tram", models = { 10, 10 } },
		{ entity = 4, kind = "bus", models = { 1 }, value = 10 },
	}
	local olds = consist.toReplace(vs, "tram", "10,10")
	eq(#olds, 2)
	local q = consist.quote(olds, 500)
	eq(q.n, 2)
	eq(q.costKind, "diff")
	eq(q.cost, 1000 - 200)
	local olds2 = consist.toReplace(vs, "tram", "10")
	local q2 = consist.quote(olds2, 300)
	eq(q2.n, 2)
	eq(q2.costKind, "buy", "a value not read")
	eq(q2.cost, 600)
	local q3 = consist.quote(olds, nil)
	eq(q3.cost, nil)
	eq(q3.costKind, "buy")
	local q4 = consist.quote({}, 300)
	eq(q4.n, 0)
	eq(q4.cost, 0)
	eq(#consist.toReplace(nil, "tram", "10"), 0)
end)

test("consist.toReplace with the lifespan shown: the row's own consist past its lifespan too, counted apart from the others; without it as before", function()
	local vs = {
		{ entity = 1, kind = "tram", models = { 10, 10 }, life = { reached = true } },
		{ entity = 2, kind = "tram", models = { 10, 10 }, life = { reached = false } },
		{ entity = 3, kind = "tram", models = { 10, 10 } },
		{ entity = 4, kind = "tram", models = { 11 }, life = { reached = false } },
		{ entity = 5, kind = "bus", models = { 10, 10 }, life = { reached = true } },
		{ entity = 6, kind = "tram", models = { 10, 10 }, life = "junk" },
	}
	local function ents(list)
		local out = {}
		for _, v in ipairs(list) do out[#out + 1] = tostring(v.entity) end
		return table.concat(out, ",")
	end
	local olds, by = consist.toReplace(vs, "tram", "10,10", true)
	eq(ents(olds), "1,4")
	eq(by.other, 1)
	eq(by.aged, 1)
	olds, by = consist.toReplace(vs, "tram", "10,10", false)
	eq(ents(olds), "4")
	eq(by.other, 1)
	eq(by.aged, 0)
	olds, by = consist.toReplace(vs, "tram", "10,10")
	eq(ents(olds), "4")
	olds, by = consist.toReplace(nil, "tram", "10", true)
	eq(#olds, 0)
	eq(by.aged, 0)
	eq(consist.replaceCounts(nil, "10").other, 0)
end)

test("spec 4.5 11.11 consist.buyCount: a new group the plan on each line; old lines none; an added line its first line's", function()
	eq(consist.buyCount(3, 0, 1, nil), 3)
	eq(consist.buyCount(3, 0, 2, nil), 3)
	eq(consist.buyCount(3, nil, 1, nil), 3)
	eq(consist.buyCount(nil, 0, 1, nil), 0)
	eq(consist.buyCount(3, 1, 1, 4), 0, "the line it had")
	eq(consist.buyCount(3, 1, 2, 4), 4, "the line added")
	eq(consist.buyCount(3, 1, 2, 0), 0, "the first line runs none")
	eq(consist.buyCount(3, 1, 2, nil), 0)
	eq(consist.buyCount(3, 2, 2, 4), 0)
end)

------------------------------------------------------------------------
-- trace.lua: the record of actions and builds (BHP-67)
------------------------------------------------------------------------
local traceMod = require(P .. "trace.lua")

-- trace with a clock, a log and the game's setting of the test's own;
-- fn(lines, data, setParams) gets the lines written, the GUI save data,
-- and a setter for what getModParams answers (nil: no getModParams)
local function withRecord(fn)
	local saved = traceMod.env
	local lines, data, params = {}, {}, nil
	local t = 0
	traceMod.env = {
		appTime = function() t = t + 1; return t end,
		wallTime = function() return 7000 end,
		print = function(line) lines[#lines + 1] = line end,
		modParams = function()
			if params == nil then return false, "no getModParams here" end
			return true, params
		end,
		getData = function(k) return data[k] end,
		setData = function(k, v) data[k] = v; return true end,
	}
	traceMod.reset()
	local ok, err = pcall(fn, lines, data, function(p) params = p end)
	traceMod.env = saved
	traceMod.reset()
	if not ok then error(err, 0) end
end

test("trace: the newest 500 kept, the oldest dropped first; read newest first, n, kind, after", function()
	withRecord(function()
		for i = 1, 520 do traceMod.add(i % 2 == 0 and "ui.setTab" or "build.line", { i = i }) end
		local r = traceMod.read({ n = 500 })
		eq(#r.entries, 500)
		eq(r.seq, 520)
		eq(r.kept, 500)
		eq(r.dropped, 20)
		eq(r.entries[1].n, 520, "newest first")
		eq(r.entries[1].data.i, 520)
		eq(r.entries[500].n, 21, "the oldest 20 gone")
		-- the default 100
		eq(#traceMod.read().entries, 100)
		-- a kind and its prefix: "ui" takes "ui.setTab", not "build.line"
		local ui = traceMod.read({ kind = "ui", n = 500 })
		eq(#ui.entries, 250)
		for _, e in ipairs(ui.entries) do eq(e.kind, "ui.setTab") end
		eq(#traceMod.read({ kind = "build.line,ui.setTab", n = 500 }).entries, 500)
		eq(#traceMod.read({ kind = "buil", n = 500 }).entries, 0, "a part of a name is no kind")
		-- after: only past that seq
		local after = traceMod.read({ after = 515 })
		eq(#after.entries, 5)
		eq(after.entries[5].n, 516)
		eq(after.more, false)
		-- more: entries asked for left out past n (not told by the kind's
		-- others)
		local cut = traceMod.read({ after = 510, n = 3 })
		eq(#cut.entries, 3)
		eq(cut.more, true)
		eq(traceMod.read({ after = 510, n = 10 }).more, false)
		eq(traceMod.read({ after = 516, kind = "ui", n = 2 }).more, false, "2 of ui past 516: all given")
		eq(traceMod.read({ after = 515, kind = "ui", n = 2 }).more, true)
		-- an answer is a copy: changing it leaves the record alone
		after.entries[1].data.i = "x"
		eq(traceMod.read({ n = 1 }).entries[1].data.i, 520)
	end)
end)

test("trace: entries keep plain values only, clipped; a repeat within the newest merges into a count", function()
	withRecord(function()
		local long = string.rep("a", 1000)
		local list = {}
		for i = 1, 100 do list[i] = i end
		traceMod.add("x", { fn = function() end, s = long, list = list, deep = { a = { b = { c = { d = 1 } } } } })
		local e = traceMod.read().entries[1]
		eq(e.data.fn, nil, "a function")
		eq(#e.data.s, traceMod.TEXT_MAX)
		eq(e.data.list.more, true, "a long list cut")
		eq(e.data.list[traceMod.LIST_MAX], traceMod.LIST_MAX)
		eq(e.data.deep.a.b, "{...}", "too deep")
		-- merged: the same key within MERGE_BACK counts, no new entry
		traceMod.add("log", { key = "k" }, { merge = "k" })
		traceMod.add("ui.tab", {})
		traceMod.add("log", { key = "k" }, { merge = "k" })
		local r = traceMod.read()
		eq(r.seq, 3)
		eq(r.entries[2].count, 2)
		truthy(r.entries[2].last ~= nil, "the repeat's time")
		-- past MERGE_BACK a new entry
		for _ = 1, traceMod.MERGE_BACK do traceMod.add("ui.tab", {}) end
		traceMod.add("log", { key = "k" }, { merge = "k" })
		eq(traceMod.read().entries[1].kind, "log")
		eq(traceMod.read().entries[1].count, nil)
	end)
end)

test("trace: a list of ids (a way's edges) kept whole to IDS_MAX past LIST_MAX and DEPTH, then its first and last halves; short in a log line", function()
	withRecord(function(lines)
		-- nil, empty, exactly IDS_MAX, one past
		local ids, n, cut = traceMod.ids(nil)
		eq(#ids, 0); eq(n, 0); eq(cut, false)
		ids, n, cut = traceMod.ids({})
		eq(#ids, 0); eq(n, 0); eq(cut, false)
		local list = {}
		for i = 1, traceMod.IDS_MAX do list[i] = i end
		ids, n, cut = traceMod.ids(list)
		eq(#ids, traceMod.IDS_MAX); eq(n, traceMod.IDS_MAX); eq(cut, false)
		list[#list + 1] = traceMod.IDS_MAX + 1
		ids, n, cut = traceMod.ids(list)
		eq(#ids, traceMod.IDS_MAX); eq(n, traceMod.IDS_MAX + 1); eq(cut, true)
		eq(ids[1], 1); eq(ids[100], 100); eq(ids[101], 102, "the one in the middle left out"); eq(ids[200], 201)
		-- in an entry three tables deep (data, legs, a leg): kept, not "{...}"
		traceMod.setEcho(true)
		traceMod.add("build.legs", { legs = { { edges = ids, edgeN = n, truncated = true } } })
		local e = traceMod.read().entries[1]
		eq(#e.data.legs[1].edges, traceMod.IDS_MAX)
		eq(e.data.legs[1].edges[200], 201)
		-- the log line: the first and last IDS_SHOWN only
		truthy(lines[1]:find("edges=[1, 2, 3, ..194.., 199, 200, 201]", 1, true), lines[1])
		truthy(#lines[1] < 200, lines[1])
		-- a short list whole
		traceMod.add("x", { edges = (traceMod.ids({ 5, 6 })) })
		truthy(lines[2]:find("edges=[5, 6]", 1, true), lines[2])
	end)
end)

test("trace: the setting off writes no line; on writes each entry once as [BHP] trace, those kept before first", function()
	withRecord(function(lines)
		traceMod.add("ui.setTab", { args = { "lines" } })
		traceMod.add("log", { key = "a", msg = "m" }, { printed = true })
		eq(#lines, 0, "the setting not known: nothing written")
		traceMod.setEcho(false)
		traceMod.add("build.start", { groups = { 1 } })
		eq(#lines, 0, "off: nothing written")
		eq(traceMod.read().echo, "off")
		traceMod.setEcho(true)
		-- the ones kept, in order, not read.log's (written by itself)
		eq(#lines, 2)
		truthy(lines[1]:match("^%[BHP%] debug trace #1 t=[%d%.]+ ui%.setTab args=%[lines%]$"), lines[1])
		truthy(lines[2]:match("^%[BHP%] debug trace #3 .* build%.start groups=%[1%]$"), lines[2])
		traceMod.add("build.noWay", { line = 5, legs = { { from = "Hub", to = "Mill Lane" } } })
		eq(#lines, 3)
		truthy(lines[3]:find("legs=[{from=Hub to=\"Mill Lane\"}]", 1, true), lines[3])
		-- turned on again: nothing twice
		traceMod.setEcho(true)
		eq(#lines, 3)
		traceMod.setEcho(false)
		traceMod.add("x", {})
		eq(#lines, 3)
		eq(traceMod.read().echo, "off")
	end)
end)

-- the logging policy: each entry has a level; a failure
-- (error, warn) reaches the log whatever the setting, info and debug only
-- with it on
test("regression: trace's levels: warn and error written with the setting off, once; info and debug only with it on", function()
	withRecord(function(lines)
		traceMod.setEcho(false)
		traceMod.add("warn.change", { group = 1 }, { level = "info" })
		traceMod.add("ui.setTab", {})
		eq(#lines, 0, "info and debug with the setting off")
		traceMod.add("x.failed", { id = 7 }, { level = "warn" })
		eq(#lines, 1)
		truthy(lines[1]:match("^%[BHP%] warn trace #3 .* x%.failed id=7$"), lines[1])
		traceMod.add("y", {}, { level = "error" })
		truthy(lines[2]:match("^%[BHP%] error trace #4 "), lines[2])
		-- turned on: the info and debug kept go out, the failures not twice
		traceMod.setEcho(true)
		eq(#lines, 4)
		truthy(lines[3]:match("^%[BHP%] info trace #1 .* warn%.change group=1$"), lines[3])
		truthy(lines[4]:match("^%[BHP%] debug trace #2 "), lines[4])
		local r = traceMod.read()
		eq(r.entries[1].level, "error")
		eq(r.entries[4].level, "info")
		-- a level not known: debug
		traceMod.add("z", {}, { level = "loud" })
		eq(traceMod.read().entries[1].level, "debug")
	end)
end)

test("trace: the setting read from getModParams (the GUI script's state, which leaves it for the other) or from that entry", function()
	-- the ComboBox's value: the 1-based place in mod.json's values
	eq(traceMod.wanted({ hummer_bus_hub_planner = { trace_log = 2 } }), true)
	eq(traceMod.wanted({ hummer_bus_hub_planner = { trace_log = 1 } }), false)
	eq(traceMod.wanted({ hummer_bus_hub_planner = {} }), false)
	eq(traceMod.wanted({}), false)
	eq(traceMod.wanted(nil), false)
	local ud = setmetatable({}, { __index = function(_, k)
		if k == "hummer_bus_hub_planner" then return setmetatable({}, { __index = function() return 2 end }) end
	end })
	eq(traceMod.wanted(ud), true, "the game's userdata, read by field")
	-- the GUI script's state: getModParams there; the entry written once
	withRecord(function(lines, data, setParams)
		setParams({ hummer_bus_hub_planner = { trace_log = 2 } })
		eq(traceMod.pollSetting(true), true)
		eq(data[traceMod.SETTING_KEY].on, true)
		data[traceMod.SETTING_KEY] = nil
		eq(traceMod.pollSetting(true), true, "settled: not asked again")
		eq(data[traceMod.SETTING_KEY], nil)
	end)
	withRecord(function(lines, data, setParams)
		setParams({ hummer_bus_hub_planner = { trace_log = 1 } })
		data[traceMod.SETTING_KEY] = { on = true } -- a save made with it on
		eq(traceMod.pollSetting(true), false)
		eq(data[traceMod.SETTING_KEY].on, false, "the entry follows this load's setting")
	end)
	-- the react state: no getModParams; the entry, each call until there
	withRecord(function(lines, data)
		traceMod.add("ui.setTab", {})
		eq(traceMod.pollSetting(false), nil)
		eq(#lines, 0)
		data[traceMod.SETTING_KEY] = { on = true }
		eq(traceMod.pollSetting(false), true)
		eq(#lines, 1, "the entry kept before goes out")
		data[traceMod.SETTING_KEY] = { on = false }
		eq(traceMod.pollSetting(false), false)
	end)
end)

test("trace: withSource marks the entries made inside, and gives fn's answers or its error", function()
	withRecord(function()
		local a, b = traceMod.withSource("e2e", function(x)
			traceMod.add("ui.setTab", {})
			return x, "two"
		end, "one")
		eq(a, "one")
		eq(b, "two")
		traceMod.add("ui.setTab", {})
		local r = traceMod.read()
		eq(r.entries[2].src, "e2e")
		eq(r.entries[1].src, nil, "after it: the player's")
		local ok, err = pcall(traceMod.withSource, "e2e", function() error("boom", 0) end)
		eq(ok, false)
		eq(err, "boom")
		traceMod.add("ui.setTab", {})
		eq(traceMod.read().entries[1].src, nil, "an error leaves no source behind")
		-- setSource: set and given back by the caller (bridge.run, around
		-- guard.call)
		local before = traceMod.setSource("e2e")
		eq(before, nil)
		traceMod.add("ui.setTab", {})
		eq(traceMod.setSource(before), "e2e")
		traceMod.add("ui.setTab", {})
		local r2 = traceMod.read()
		eq(r2.entries[2].src, "e2e")
		eq(r2.entries[1].src, nil)
	end)
end)

test("present.problemLegs: each leg with a problem from which stop to which, waypoints and the wrap round", function()
	local stops = { { name = "Hub", terminal = 2, waypoints = 1 }, { name = "Mill", terminal = 0, waypoints = 0 } }
	-- per stop: the stop's own entry, then its waypoints'
	local problems = { { { noPath = false }, { noPath = true } }, { { noPathToAlternative = { 1 } } } }
	local legs = present.problemLegs(problems, stops)
	eq(#legs, 2)
	eq(legs[1].from, "Waypoint")
	eq(legs[1].to, "Mill")
	eq(legs[1].terminalFrom, nil)
	eq(legs[1].terminalTo, 1)
	eq(legs[1].why, "noPath")
	eq(legs[2].from, "Mill")
	eq(legs[2].to, "Hub", "the last stop's leg goes back to the first")
	eq(legs[2].terminalTo, 3)
	eq(legs[2].why, "noPathToAlternative")
	-- the line's stop each leg leaves (spec 11.50: the leg of BHP's it is)
	eq(legs[1].stop, 1); eq(legs[2].stop, 2)
	eq(#present.problemLegs({ { { noPath = false } } }, stops), 0)
	eq(#present.problemLegs(nil, stops), 0)
end)

------------------------------------------------------------------------
-- mousetrace.lua: the group list's mouse events (BHP-44)
------------------------------------------------------------------------
local mousetrace = require(P .. "mousetrace.lua")

-- base's enum as the engine has it: one value per name (here numbers)
local MT = { Pressed = 1, Released = 2, Clicked = 3, Entered = 4, Exited = 5, Moved = 6, Wheel = 7, DoubleClicked = 8,
	PressedOutside = 9 }
local function withTrace(fn)
	local saved = mousetrace.env
	local clock = 1000
	mousetrace.env = { types = function() return MT end, wallTime = function() clock = clock + 1; return clock end }
	mousetrace.reset()
	local ok, err = pcall(fn)
	mousetrace.env = saved
	mousetrace.reset()
	if not ok then error(err, 0) end
end

test("mousetrace: past KEPT entries the oldest go first, dropped counts them, counts stay whole", function()
	withTrace(function()
		local kept = mousetrace.KEPT
		truthy(kept >= 10 and kept <= 200, "KEPT not a small bound")
		for i = 1, kept + 5 do
			mousetrace.mouse("card", 3, { type = MT.Wheel, button = 0, x = i, y = 2, yrel = 1, handled = false }, false)
		end
		local r = mousetrace.read()
		eq(#r.events, kept)
		eq(r.dropped, 5)
		eq(r.seq, kept + 5)
		eq(r.events[1].seq, 6, "the oldest kept")
		eq(r.events[1].x, 6)
		eq(r.events[#r.events].seq, kept + 5)
		eq(r.events[#r.events].type, "Wheel")
		eq(r.events[#r.events].handled, false)
		eq(r.events[#r.events].took, false)
		eq(r.events[#r.events].group, 3)
		eq(r.events[#r.events].yrel, 1)
		eq(r.counts.card.Wheel, kept + 5, "the counts keep what the list dropped")
		eq(r.kept, kept)
	end)
end)

test("mousetrace: Moved, Entered and Exited only count; the last Moved's place is kept, no entry", function()
	withTrace(function()
		mousetrace.mouse("head", 2, { type = MT.Wheel, button = 0, x = 1, y = 1 }, false)
		for i = 1, 500 do mousetrace.mouse("card", 2, { type = MT.Moved, x = i, y = 7 }, false) end
		mousetrace.mouse("card", 2, { type = MT.Entered }, false)
		mousetrace.mouse("card", 2, { type = MT.Exited }, false)
		local r = mousetrace.read()
		eq(#r.events, 1, "a Moved, Entered or Exited made an entry")
		eq(r.events[1].part, "head")
		eq(r.dropped, 0)
		eq(r.seq, 1, "a move took a seq")
		eq(r.counts.card.Moved, 500)
		eq(r.counts.card.Entered, 1)
		eq(r.counts.card.Exited, 1)
		eq(r.moved.card.x, 500)
		eq(r.moved.card.y, 7)
		eq(r.moved.card.group, 2)
		eq(r.moved.card.seq, 1, "the last entry before the move")
		eq(r.moved.head, nil)
	end)
end)

test("mousetrace: the type by name; a press taken; onScroll as an entry with its count and time; after", function()
	withTrace(function()
		mousetrace.mouse("card", 4, { type = MT.Pressed, button = 0, x = 5, y = 6, handled = true }, true)
		local w = mousetrace.mouse("card", 4, { type = MT.Wheel, button = 0, yrel = -1 }, false)
		eq(w.type, "Wheel")
		local e = mousetrace.scroll("lines", { x = 0, y = 30 }, nil)
		eq(e.part, "scroll")
		eq(e.type, "Scroll")
		mousetrace.scroll("lines", nil, nil)
		local r = mousetrace.read()
		eq(r.events[1].type, "Pressed")
		eq(r.events[1].took, true)
		eq(r.events[1].handled, true)
		eq(r.events[3].a.y, 30)
		eq(r.scroll.n, 2)
		eq(r.scroll.seq, 4)
		eq(r.scroll.tab, "lines")
		truthy(type(r.scroll.at) == "number", "no time")
		eq(r.counts.scroll.Scroll, 2)
		-- only what came since a seq
		r = mousetrace.read(2)
		eq(#r.events, 2)
		eq(r.events[1].seq, 3)
		eq(r.after, 2)
		eq(#mousetrace.read(4).events, 0)
		-- the answer is a copy: the trace going on does not change it
		r = mousetrace.read()
		mousetrace.scroll("lines")
		eq(r.scroll.n, 2)
		eq(#r.events, 4)
	end)
end)

-- regression BHP-44 2026-12-05: before the list scrolled, the answer had
-- no scroll field at all (S.scroll was nil), so a read could not tell
-- "no scroll yet" from "not traced"
test("regression BHP-44: mousetrace answers scroll = { n = 0 } before any scroll, also after other events", function()
	withTrace(function()
		local r = mousetrace.read()
		truthy(type(r.scroll) == "table", "no scroll in the answer")
		eq(r.scroll.n, 0)
		eq(r.scroll.seq, nil)
		mousetrace.mouse("card", 2, { type = MT.Wheel, button = 0, yrel = -1 }, false)
		r = mousetrace.read()
		eq(r.scroll.n, 0)
		-- a fresh trace (the UI reloaded) is back at 0
		mousetrace.scroll("lines")
		eq(mousetrace.read().scroll.n, 1)
		mousetrace.reset()
		eq(mousetrace.read().scroll.n, 0)
	end)
end)

test("mousetrace: takes nil, junk and an event whose fields raise; a type not in the enum or no enum", function()
	withTrace(function()
		eq(mousetrace.mouse("card", nil, nil, false).type, "?nil")
		local bad = setmetatable({}, { __index = function() error("no field") end })
		local e = mousetrace.mouse("card", 1, bad, false)
		eq(e.type, "?nil")
		eq(e.x, nil)
		eq(e.handled, nil)
		e = mousetrace.mouse("card", 1, { type = 99, x = 0 / 0, handled = "yes" }, false)
		eq(e.type, "?99")
		eq(e.x, nil, "NaN kept")
		eq(e.handled, nil, "a handled that is no boolean kept")
		mousetrace.env.types = function() return nil end
		eq(mousetrace.mouse("head", 1, { type = MT.Wheel }, false).type, "?7")
		-- never raises: it runs in the card's handler, after the card's answer
		mousetrace.env.types = function() error("no api") end
		eq(mousetrace.mouse("head", 1, { type = MT.Wheel }, false).type, "?7")
	end)
end)

------------------------------------------------------------------------
-- the window's size: the content follows it (the map
-- grows, the tabs keep their width, the list takes the height, the header
-- and the foot keep theirs, no smaller than now)
------------------------------------------------------------------------
do
	local section = require(P .. "section.lua")
	local resize = require(P .. "resize.lua")
	local BW, BH = geometry.BASE_WIDTH, geometry.BASE_HEIGHT

	test("resize: the base layout is the window as it opened (640 x 520, the side 588, 1144 wide)", function()
		eq(BW, 640)
		eq(BH, 520)
		local L = section.resizeLayout(0, 0, BW, BH)
		eq(L.dw, 0)
		eq(L.dh, 0)
		eq(L.mapW, 640)
		eq(L.mapH, 520)
		eq(L.sideH, section.sideHeight(520))
		-- the map and the bars over and under it (spec 11.26 5a: 30 + 4
		-- each; the three rows under the map took 109 before)
		eq(section.UNDER_HEIGHT, 68)
		eq(L.sideH, 588)
		eq(L.underW, 640)
		eq(L.windowW, 1144)
		eq(L.windowW, BW + section.SIDE + 24)
	end)

	test("resize: a wider window widens the map only; the side keeps its width and its height", function()
		local L = section.resizeLayout(203, 0, BW, BH)
		-- down to the step: 200
		eq(L.dw, 200)
		eq(L.mapW, 840)
		eq(L.underW, 840, "the rows under the map follow the map")
		eq(L.mapH, 520)
		eq(L.sideH, 588, "the side's height does not change with the width")
		-- the window's width less the map's is the side's and the margins', as before
		eq(L.windowW - L.mapW, 1144 - 640)
	end)

	test("resize: a higher window: the map and the side as high again, the header and the foot keep theirs", function()
		local L = section.resizeLayout(0, 150, BW, BH)
		eq(L.dh, 148)
		eq(L.mapH, 668)
		eq(L.mapW, 640)
		-- the side is the left column (the map and the fixed rows under it),
		-- so all the height goes to the side, whose list stretches in it:
		-- the side less the map stays the rows under the map
		eq(L.sideH, 588 + 148)
		eq(L.sideH - L.mapH, section.UNDER_HEIGHT)
	end)

	test("resize: never smaller than the base; the widest 1800, the highest past the base RESIZE_MAX_DH; junk is 0", function()
		for _, d in ipairs({ { -50, -10 }, { 0, -1 }, { 3, 3 }, { 0 / 0, 0 / 0 } }) do
			local L = section.resizeLayout(d[1], d[2], BW, BH)
			eq(L.mapW, 640, "w " .. tostring(d[1]))
			eq(L.mapH, 520, "h " .. tostring(d[2]))
		end
		local L = section.resizeLayout(nil, "x", BW, BH)
		eq(L.dw, 0)
		eq(L.dh, 0)
		L = section.resizeLayout(5000, 5000, BW, BH)
		eq(L.windowW, section.WINDOW_MAX_W)
		eq(L.windowW, 1800)
		eq(L.mapW, 1800 - 504)
		eq(L.dh, section.RESIZE_MAX_DH)
		eq(L.dw % section.RESIZE_STEP, 0)
		eq(L.dh % section.RESIZE_STEP, 0)
		-- every step's class names are whole numbers
		eq(section.sideHClass(588), "bhp-sideh-588")
		eq(section.tabsHClass(736), "bhp-tabsh-736")
		eq(section.barWClass(840), "bhp-barw-840")
		eq(section.underWClass, nil, "the rows under the map's class went with them")
		eq(section.legendWClass, nil)
	end)

	test("resize: geometry.setSize moves the map's size; junk is the base; resizeView keeps metres per pixel and the middle", function()
		eq(geometry.setSize(900, 700), true)
		eq(geometry.WIDTH, 900)
		eq(geometry.HEIGHT, 700)
		eq(geometry.setSize(900, 700), false)
		-- the panel's corners follow (project, marker)
		local v = { cx = 0, cy = 0, h = 1000, zoom = 1 }
		local px, py = geometry.project(v, v.cx, v.cy)
		eq(px, 450)
		eq(py, 350)
		geometry.setSize(-1, nil)
		eq(geometry.WIDTH, BW)
		eq(geometry.HEIGHT, BH)
		-- the base map at 1000 m high; then 668 px high: the same m / px
		local v0 = { cx = 100, cy = -50, h = 1000, zoom = 1.25 }
		local s0, z0 = geometry.scale(v0), geometry.discZoom(v0.h)
		local b0 = geometry.bounds(v0)
		local v1 = geometry.resizeView(v0, 520, 668)
		geometry.setSize(840, 668)
		near(geometry.scale(v1), s0, 1e-9, "metres per pixel")
		near(geometry.discZoom(v1.h), z0, 1e-9, "the zoom's limit")
		eq(v1.cx, 100)
		eq(v1.cy, -50)
		eq(v1.zoom, 1.25)
		local b1 = geometry.bounds(v1)
		truthy(b1.maxx - b1.minx > b0.maxx - b0.minx and b1.maxy - b1.miny > b0.maxy - b0.miny, "no more shown")
		near((b1.maxx - b1.minx) / (b0.maxx - b0.minx), 840 / 640, 1e-9)
		-- not a copy for junk; the original is left
		eq(geometry.resizeView(v0, 0, 600), v0)
		eq(v0.h, 1000)
		geometry.setSize(BW, BH)
	end)

	test("resize: windowPx takes fractions of the screen (a top-level window's) or pixels", function()
		local w = resize.windowPx({ w = 0.25, h = 0.5 }, { w = 5120, h = 2160 })
		eq(w.w, 1280)
		eq(w.h, 1080)
		w = resize.windowPx({ w = 2288, h = 1386 }, nil)
		eq(w.w, 2288)
		eq(resize.windowPx({ w = 0.25, h = 0.5 }, nil), nil)
		eq(resize.windowPx(nil, { w = 1, h = 1 }), nil)
		eq(resize.windowPx({ w = 0 / 0, h = 1 }, nil), nil)
		eq(resize.windowPx({ w = 0, h = 0 }, nil), nil)
	end)

	test("resize: observe takes the opening size with the scale, then lays out what the window has over it once it holds", function()
		geometry.setSize(BW, BH)
		local st = resize.new()
		eq(resize.enlarged(st), false)
		-- no scale yet: no base
		local L, why = resize.observe(st, { w = 2288, h = 1386 }, nil)
		eq(L, nil)
		eq(why, "no scale")
		-- the window still settling: the opening size once two reads agree
		L, why = resize.observe(st, { w = 2280, h = 1386 }, 2)
		eq(why, "settling")
		L, why = resize.observe(st, { w = 2288, h = 1386 }, 2)
		eq(why, "settling")
		eq(st.base, nil)
		L, why = resize.observe(st, { w = 2288, h = 1386 }, 2)
		eq(why, "base")
		eq(st.base.w, 2288)
		eq(st.scale, 2)
		-- the same size: nothing
		L, why = resize.observe(st, { w = 2288, h = 1386 }, 2)
		eq(L, nil)
		eq(why, "same")
		-- dragged 400 px wider and 300 higher (200 x 150 UI px): once
		-- seen it may still be moving, the second read lays it out
		L, why = resize.observe(st, { w = 2688, h = 1686 }, 2)
		eq(L, nil)
		eq(why, "moving")
		L, why = resize.observe(st, { w = 2688, h = 1686 }, 2)
		eq(why, "changed")
		eq(L.dw, 200)
		eq(L.dh, 148)
		resize.apply(st, L)
		eq(st.layout.mapW, 840)
		eq(st.layout.mapH, 668)
		-- the map's own size waits for the draw (resize.mapSize, BHP-48)
		eq(geometry.WIDTH, BW, "apply set the map's size")
		eq(st.applies, 1)
		eq(resize.enlarged(st), true)
		-- the window that fits its content grew with it: the same layout
		L, why = resize.observe(st, { w = 2688, h = 1686 }, 2)
		eq(why, "same")
		-- a drag that keeps moving lays nothing out
		eq(select(2, resize.observe(st, { w = 2700, h = 1686 }, 2)), "moving")
		eq(select(2, resize.observe(st, { w = 2760, h = 1686 }, 2)), "moving")
		-- back to the opening size and smaller: the base, never less
		resize.observe(st, { w = 2000, h = 1200 }, 2)
		L = resize.observe(st, { w = 2000, h = 1200 }, 2)
		eq(L.dw, 0)
		eq(L.dh, 0)
		eq(L.mapW, 640)
		resize.apply(st, L)
		eq(resize.enlarged(st), false)
		-- no window size: nothing
		eq(select(2, resize.observe(st, nil, 2)), "no window size")
		eq(st.reads, 13)
		geometry.setSize(BW, BH)
	end)

	-- a planner's model as far as resize reads it: the last draw n measured
	-- (frames) with the Chart w x h screen px
	local function measuredModel(n, frames, w, h, extra)
		return { resize = resize.new(), view = { cx = 0, cy = 0, h = 520, zoom = 1 }, mapDraws = n,
			legendExtraDrawn = extra or 0, mapRects = { draws = n, frames = frames, px = { chart = { x0 = 10, y0 = 20, w = w, h = h } } } }
	end

	test("regression BHP-48: the UI scale is taken once, from a settled base draw whose Chart's width and height agree", function()
		-- one frame: not settled
		local m = measuredModel(1, 1, 1280, 1040)
		eq(resize.noteScale(m), nil)
		-- two frames at 640 x 520 UI: scale 2
		m.mapRects.frames = 2
		eq(resize.noteScale(m), 2)
		eq(m.resize.uiScale, 2)
		eq(m.resize.uiScaleAt.w, 1280)
		eq(m.resize.uiScaleAt.draw, 1)
		-- once a window: a later stretched Chart does not move it
		m.mapDraws, m.mapRects = 2, { draws = 2, frames = 2, px = { chart = { w = 2532, h = 882 } } }
		eq(resize.noteScale(m), 2)
		-- the legend's second line: the base is 640 x 496
		m = measuredModel(1, 2, 1280, 992, 24)
		eq(resize.noteScale(m), 2)
		-- a Chart stretched at the base classes (the testplay's 2532 x 882,
		-- BHP-48): the two ways disagree, no scale, counted once a draw
		m = measuredModel(3, 2, 2532, 882)
		eq(resize.noteScale(m), nil)
		eq(resize.noteScale(m), nil)
		eq(m.resize.uiScale, nil)
		eq(m.resize.scaleSkipped, 1)
		eq(m.resize.scaleSkip.w, 2532)
		-- a measure of another draw than the last, an enlarged layout, junk
		m = measuredModel(4, 2, 1280, 1040)
		m.mapDraws = 5
		eq(resize.noteScale(m), nil)
		m = measuredModel(4, 2, 1280, 1040)
		resize.apply(m.resize, section.resizeLayout(200, 0, BW, BH))
		eq(resize.noteScale(m), nil, "taken at an enlarged layout")
		m = measuredModel(4, 2, 0 / 0, 1040)
		eq(resize.noteScale(m), nil)
		m = measuredModel(4, 2, 64000, 52000)
		eq(resize.noteScale(m), nil, "past 8 is no scale")
		eq(resize.noteScale({}), nil)
		eq(resize.noteScale(nil), nil)
	end)

	test("regression BHP-48: the map is drawn at its Chart's measured size over the UI scale, the size asked until then", function()
		-- no scale: the size asked
		local m = measuredModel(1, 2, 2532, 882)
		local w, h, from = resize.mapSize(m, 640, 520)
		eq(w, 640)
		eq(h, 520)
		eq(from, "no scale")
		-- the testplay's Chart (2532 x 882 screen px at scale 2) drawn at
		-- the base classes: 1266 x 441 UI, not 640 x 520 (the aspect kept)
		m.resize.uiScale = 2
		w, h, from = resize.mapSize(m, 640, 520)
		eq(w, 1266)
		eq(h, 441)
		eq(from, "measured")
		-- one map px is as many screen px across as down (a drag's px move
		-- the map as far both ways; the testplay's 3.96 against 1.70 at 640 x 520)
		near(2532 / w, 882 / h, 0.01)
		truthy(math.abs(2532 / 640 - 882 / 520) > 2, "the old size's ratios")
		-- whole UI px
		m.mapRects.px.chart = { w = 1563, h = 1041 }
		w, h = resize.mapSize(m, 640, 520)
		eq(w, 782)
		eq(h, 521)
		-- measured: 940 x 720 asked, the Chart 1560 x 1040: drawn 780 x 520
		m.mapRects.px.chart = { w = 1560, h = 1040 }
		w, h, from = resize.mapSize(m, 940, 720)
		eq(w, 780)
		eq(h, 520)
		eq(from, "measured")
		-- no measure, junk, a measure four times off: the size asked
		m.mapRects = nil
		w, h, from = resize.mapSize(m, 940, 720)
		eq(w, 940)
		eq(from, "asked")
		m.mapRects = { draws = 1, px = { chart = { w = 0, h = 1040 } } }
		eq(select(3, resize.mapSize(m, 940, 720)), "asked")
		m.mapRects = { draws = 1, px = { chart = { w = 20, h = 10 } } }
		eq(select(3, resize.mapSize(m, 640, 520)), "asked")
		m.mapRects = { draws = 1, errors = { measure = "x" } }
		eq(select(3, resize.mapSize(m, 640, 520)), "asked")
	end)

	test("regression BHP-48: the map's step draws again when the measure gives another size, once a draw, and holds after REFIT_RUN in a row", function()
		geometry.setSize(BW, BH)
		local m = measuredModel(1, 2, 1280, 1040)
		-- drawn at the base, assumed CHART_SCALE: the measure agrees
		m.mapPx = { w = 640, h = 520, from = "no scale", askedW = 640, askedH = 520 }
		m.mapFit = geometry.chartFit(nil)
		eq(resize.wantsRefit(m), false)
		eq(m.resize.uiScale, 2, "the scale is taken by the step")
		eq(m.mapFit.measured, true)
		-- the window's edge dragged: the Chart 2532 x 882 with no new layout
		m.mapRects.px.chart = { w = 2532, h = 882 }
		eq(resize.wantsRefit(m), true)
		eq(resize.wantsRefit(m), false, "twice for one draw")
		eq(m.mapRefitRun, 1)
		-- drawn at the measured size (as ui.lua does): agrees, the run ends
		m.mapDraws = 2
		m.mapRects = { draws = 2, frames = 1, px = { chart = { w = 2532, h = 882 } } }
		geometry.setSize(1266, 441)
		m.mapPx = { w = 1266, h = 441, from = "measured", askedW = 640, askedH = 520 }
		m.mapFit = geometry.chartFit(m.mapRects.px.chart)
		eq(resize.wantsRefit(m), false)
		eq(m.mapRefitRun, 0)
		-- a size that never settles at one window size: REFIT_RUN draws
		-- again, then held
		m.resize.window = { w = 2600, h = 1386 }
		local sizes = { 2600, 2700, 2800, 2900, 3000 }
		local again = 0
		for i, w in ipairs(sizes) do
			m.mapDraws = 2 + i
			m.mapRects = { draws = m.mapDraws, frames = 1, px = { chart = { w = w, h = 882 } } }
			if resize.wantsRefit(m) then again = again + 1 end
		end
		eq(again, resize.REFIT_RUN)
		truthy(m.mapRefitHeld, "not held")
		eq(m.mapRefitHolds, 1)
		-- held while the window keeps its size, another Chart size or not
		m.mapDraws = 20
		m.mapRects = { draws = 20, frames = 1, px = { chart = { w = 2000, h = 882 } } }
		eq(resize.wantsRefit(m), false)
		-- the window read another size (the player drags): a new run
		m.resize.window = { w = 2400, h = 1386 }
		eq(resize.wantsRefit(m), true)
		eq(m.mapRefitHeld, nil)
		eq(m.mapRefitRun, 1)
		-- a new layout starts over too
		m.mapRefitRun, m.mapRefitHeld = resize.REFIT_RUN, { w = 1, h = 1 }
		resize.applyTo(m, section.resizeLayout(100, 0, BW, BH))
		eq(m.mapRefitRun, 0)
		eq(m.mapRefitHeld, nil)
		-- no measure of the last draw, no fit: nothing
		m.mapDraws = 22
		eq(resize.wantsRefit(m), false)
		eq(resize.wantsRefit({}), false)
		eq(resize.wantsRefit(nil), false)
		geometry.setSize(BW, BH)
	end)

	test("regression BHP-48: follow lays out with the UI scale and never goes back to the base for a Chart off the size asked", function()
		geometry.setSize(BW, BH)
		local logged = {}
		local function log(msg) logged[#logged + 1] = msg end
		local m = measuredModel(5, 2, 1280, 1040)
		m.mapRev = 3
		eq(resize.follow(m, { w = 2288, h = 1386 }, log), false)
		eq(m.resize.uiScale, 2)
		eq(resize.follow(m, { w = 2288, h = 1386 }, log), false)
		eq(m.resize.base.w, 2288)
		eq(m.resize.scale, 2)
		eq(resize.follow(m, { w = 2688, h = 1386 }, log), false)
		eq(resize.follow(m, { w = 2688, h = 1386 }, log), true)
		eq(m.resize.layout.mapW, 840)
		eq(m.mapRects, nil, "measured again at the new size")
		eq(m.mapRev, 4, "the lines worked out again")
		-- the draw comes out at the base size (the Chart did not take the
		-- size asked): kept as it is, no failure, still followed
		m.mapDraws = 6
		m.mapRects = { draws = 6, frames = 2, px = { chart = { w = 1280, h = 1040 } } }
		eq(resize.follow(m, { w = 2688, h = 1386 }, log), false)
		eq(m.resize.failed, nil)
		eq(#logged, 0)
		eq(resize.enlarged(m.resize), true)
		resize.follow(m, { w = 2688, h = 1586 }, log)
		eq(resize.follow(m, { w = 2688, h = 1586 }, log), true)
		eq(m.resize.layout.mapH, 620)
		-- read: the scale, no failure's fields
		local r = resize.read(m.resize, m)
		eq(r.uiScale, 2)
		eq(r.failedAt, nil)
		eq(r.refits, 0)
		-- no state: nothing
		eq(resize.follow({}, { w = 1, h = 1 }), false)
		geometry.setSize(BW, BH)
	end)

	test("regression BHP-48: the poll measures the Chart again when it changed size with no draw (the window's edge dragged)", function()
		local m = measuredModel(5, 2, 1280, 1040)
		m.resize.uiScale = 2
		local now = { w = 1280.5, h = 1040 }
		local measured = 0
		local function chartNow() return now end
		local function remeasure()
			measured = measured + 1
			m.mapRects = { draws = m.mapDraws, frames = 3, px = { chart = { w = now.w, h = now.h } } }
		end
		resize.follow(m, nil, nil, chartNow, remeasure)
		eq(measured, 0, "within REMEASURE_PX")
		now = { w = 2532, h = 882 }
		resize.follow(m, nil, nil, chartNow, remeasure)
		eq(measured, 0, "measured while it may still move (STABLE)")
		-- a drag that keeps moving is not measured
		now = { w = 2600, h = 882 }
		resize.follow(m, nil, nil, chartNow, remeasure)
		eq(measured, 0)
		resize.follow(m, nil, nil, chartNow, remeasure)
		eq(measured, 1)
		eq(m.resize.remeasures, 1)
		resize.follow(m, nil, nil, chartNow, remeasure)
		eq(measured, 1, "the same size measured again")
		-- not while a draw is still to be measured, nor without a measure
		m.mapDraws = 6
		now = { w = 3000, h = 882 }
		resize.follow(m, nil, nil, chartNow, remeasure)
		eq(measured, 1)
		m.mapRects = nil
		resize.follow(m, nil, nil, chartNow, remeasure)
		eq(measured, 1)
		-- a chartNow that raises or reads nothing
		m.mapRects = { draws = 6, frames = 2, px = { chart = { w = 1280, h = 1040 } } }
		resize.follow(m, nil, nil, function() error("no node") end, remeasure)
		resize.follow(m, nil, nil, function() return nil end, remeasure)
		resize.follow(m, nil, nil, function() return nil end, remeasure)
		eq(measured, 1)
	end)

	test("regression BHP-48: a held size is let go when the window changes, also while the follow is failed or forced", function()
		for _, how in ipairs({ "failed", "forced" }) do
			local m = measuredModel(5, 2, 1280, 1040)
			m.resize.uiScale = 2
			if how == "failed" then m.resize.failed = "test" else m.resize.forced = { dw = 0, dh = 0 } end
			resize.follow(m, { w = 2600, h = 1386 })
			eq(m.resize.window.w, 2600, how .. ": the window not read")
			m.mapPx = { w = 640, h = 520, from = "measured", askedW = 640, askedH = 520 }
			m.mapFit = geometry.chartFit(m.mapRects.px.chart)
			m.mapRects.px.chart = { w = 1500, h = 1040 }
			resize.wantsRefit(m)
			m.mapRefitRun, m.mapRefitHeld = resize.REFIT_RUN, { w = 1500, h = 1040 }
			m.mapDraws = 6
			m.mapRects = { draws = 6, frames = 1, px = { chart = { w = 1700, h = 1040 } } }
			eq(resize.wantsRefit(m), false, how .. ": held")
			-- the player drags the edge on: the window read changes
			resize.follow(m, { w = 2800, h = 1386 })
			eq(resize.wantsRefit(m), true, how .. ": still held after the window changed")
			eq(m.mapRefitHeld, nil)
		end
	end)

	test("regression BHP-48: no UI scale from the opening's draw is logged once", function()
		local m = measuredModel(3, 2, 2532, 882)
		local logged = {}
		local function log(msg) logged[#logged + 1] = msg end
		resize.follow(m, { w = 2288, h = 1386 }, log)
		resize.follow(m, { w = 2288, h = 1386 }, log)
		m.mapDraws = 4
		m.mapRects = { draws = 4, frames = 2, px = { chart = { w = 2500, h = 882 } } }
		resize.follow(m, { w = 2288, h = 1386 }, log)
		eq(#logged, 1)
		truthy(logged[1]:find("no UI scale", 1, true), logged[1])
		eq(m.resize.scaleSkipped, 2)
		eq(m.resize.base, nil, "a base taken without a scale")
	end)

	test("resize: the e2e's force lays out without the window and stops following it until off", function()
		geometry.setSize(BW, BH)
		local m = measuredModel(1, 2, 1280, 1040)
		eq(resize.applyTo(m, resize.force(m.resize, 101, 50, false)), true)
		eq(m.resize.forced.dw, 100)
		eq(m.resize.forced.dh, 48)
		eq(m.resize.layout.mapW, 740)
		-- forced: the window is not read
		eq(resize.follow(m, { w = 2288, h = 1386 }), false)
		eq(m.resize.base, nil)
		-- the same again: no change
		eq(resize.applyTo(m, resize.force(m.resize, 100, 48, false)), false)
		local r = resize.read(m.resize)
		eq(r.mapW, 740)
		eq(r.forced.dw, 100)
		-- off: the base, then the window followed again
		eq(resize.applyTo(m, resize.force(m.resize, nil, nil, true)), true)
		eq(m.resize.forced, nil)
		eq(m.resize.layout.mapW, BW)
		m.mapRects = { draws = 1, frames = 2, px = { chart = { w = 1280, h = 1040 } } }
		resize.follow(m, { w = 2288, h = 1386 })
		resize.follow(m, { w = 2288, h = 1386 })
		eq(m.resize.base.w, 2288)
		geometry.setSize(BW, BH)
	end)

	test("resize: a window that grows with its content after each layout (an opening size read too small) stops after ECHOES", function()
		geometry.setSize(BW, BH)
		local logged = {}
		local m = measuredModel(1, 2, 1280, 1040)
		-- the opening size read 20 UI px narrower than the window as it fits
		local trueW, h = 2288, 1386
		resize.follow(m, { w = trueW - 40, h = h })
		resize.follow(m, { w = trueW - 40, h = h })
		eq(m.resize.base.w, trueW - 40)
		-- the window fits its content: the opening width plus the layout's
		local function fitting() return { w = trueW + 2 * m.resize.layout.dw, h = h } end
		local applies = 0
		for _ = 1, 30 do
			if resize.follow(m, fitting(), function(msg) logged[#logged + 1] = msg end) then applies = applies + 1 end
			if m.resize.failed then break end
		end
		truthy(type(m.resize.failed) == "string" and m.resize.failed:find("grew with its content", 1, true),
			tostring(m.resize.failed))
		eq(#logged, 1)
		eq(m.resize.layout.dw, 0, "back to the base")
		truthy(applies <= resize.ECHOES + 2, "laid out " .. applies .. " times")
		-- a drag that lands on another size each time is no echo
		local m2 = measuredModel(1, 2, 1280, 1040)
		resize.follow(m2, { w = 2288, h = h })
		resize.follow(m2, { w = 2288, h = h })
		for _, w in ipairs({ 2388, 2588, 2488, 2988, 2688 }) do
			resize.follow(m2, { w = w, h = h })
			resize.follow(m2, { w = w, h = h })
		end
		eq(m2.resize.failed, nil)
		eq(m2.resize.layout.dw, 200)
		geometry.setSize(BW, BH)
	end)

	test("spike onMovedChange: each call kept with its value and the window's size, newest first, at most KEPT; logged once", function()
		local wm = require(P .. "windowmove.lua")
		wm.reset()
		local r = wm.read()
		eq(r.n, 0)
		eq(#r.entries, 0)
		eq(r.kept, 20)
		local logged = {}
		local function log(msg) logged[#logged + 1] = msg end
		local e = wm.note({ x = 120, y = 340 })
		eq(e.sizeWhy, "not read yet")
		eq(#logged, 0)
		wm.fill(e, { w = 0.45, h = 0.64 }, nil, { w = 2304, h = 1382.4 }, 12.5, log)
		eq(e.n, 1)
		eq(e.x, 120)
		eq(e.y, 340)
		eq(e.size.w, 0.45)
		eq(e.sizeWhy, nil)
		eq(e.px.w, 2304)
		eq(e.at, 12.5)
		eq(#logged, 1)
		truthy(logged[1]:find("120, 340", 1, true), logged[1])
		-- a userdata-like value: read by its fields; one that has none is named
		e = wm.note(setmetatable({}, { __index = function(_, k) return ({ x = 7, y = 8 })[k] end }))
		wm.fill(e, nil, "no window", nil, nil, log)
		e = wm.note(42)
		wm.fill(e, nil, nil, nil, nil, log)
		wm.fill(nil)
		eq(#logged, 1, "logged again")
		r = wm.read()
		eq(r.n, 3)
		eq(r.entries[1].n, 3, "not newest first")
		truthy(r.entries[1].raw:find("number", 1, true), tostring(r.entries[1].raw))
		eq(r.entries[1].sizeWhy, "not read")
		eq(r.entries[2].x, 7)
		eq(r.entries[2].sizeWhy, "no window")
		eq(r.entries[3].x, 120)
		-- a copy: the read cannot change the record
		r.entries[3].size.w = 99
		eq(wm.read().entries[3].size.w, 0.45)
		-- more than KEPT: the oldest dropped, n counts all
		for i = 1, 30 do wm.fill(wm.note({ x = i, y = -i }), { w = 1, h = 1 }) end
		r = wm.read()
		eq(r.n, 33)
		eq(#r.entries, wm.KEPT)
		eq(r.entries[1].x, 30)
		eq(r.entries[wm.KEPT].x, 11)
		wm.reset()
	end)

	-- BHP-99: build 40444's WindowParam has no resizable and no
	-- onMovedChange; assigning one fails the whole window (react.lua's
	-- makeUserdata). The planner asks base's own param class once a Lua
	-- state whether it takes each field.
	test("BHP-99 window caps: each field tried on a fresh WindowParam, once a Lua state; a refused or missing class is named and logged once", function()
		local wm = require(P .. "windowmove.lua")
		local function classOf(refuse)
			local made = 0
			local class = { new = function()
				made = made + 1
				return setmetatable({}, { __newindex = function(t, k, v)
					if refuse[k] then error("no member named '" .. k .. "'", 0) end
					rawset(t, k, v)
				end })
			end }
			return class, function() return made end
		end
		local logged = {}
		local function log(msg) logged[#logged + 1] = msg end
		-- 40456 and later: both taken, nothing logged
		wm.reset()
		local new, made = classOf({})
		local c = wm.caps(function() return new end, log)
		eq(c.resizable, true)
		eq(c.onMovedChange, true)
		eq(#logged, 0)
		truthy(made() >= 1)
		local n = made()
		eq(wm.caps(function() error("asked again") end, log), c, "not kept for the Lua state")
		eq(made(), n)
		eq(wm.read().caps.resizable, true)
		-- 40444: both refused, one line names them
		wm.reset()
		local old = classOf({ resizable = true, onMovedChange = true })
		c = wm.caps(function() return old end, log)
		eq(c.resizable, false)
		eq(c.onMovedChange, false)
		truthy(tostring(c.why.resizable):find("resizable", 1, true), tostring(c.why.resizable))
		eq(#logged, 1)
		truthy(logged[1]:find("resizable", 1, true) and logged[1]:find("onMovedChange", 1, true), logged[1])
		wm.caps(function() return old end, log)
		eq(#logged, 1, "logged again")
		local r = wm.read()
		eq(r.caps.resizable, false)
		eq(r.caps.onMovedChange, false)
		-- a copy: the read cannot change the record
		r.caps.resizable = true
		eq(wm.read().caps.resizable, false)
		-- one taken, one refused
		wm.reset()
		local half = classOf({ onMovedChange = true })
		c = wm.caps(function() return half end, log)
		eq(c.resizable, true)
		eq(c.onMovedChange, false)
		-- no class, a class without new, new giving nil, the getter
		-- failing: none taken (the window opens without them), no error
		for _, get in ipairs({
			function() return nil end,
			function() return {} end,
			function() return { new = function() return nil end } end,
			function() error("no params") end,
		}) do
			wm.reset()
			logged = {}
			c = wm.caps(get, log)
			eq(c.resizable, false)
			eq(c.onMovedChange, false)
			truthy(c.why.resizable ~= nil)
			eq(#logged, 1)
		end
		-- no log function: no error
		wm.reset()
		eq(wm.caps(function() return old end).resizable, false)
		-- not read yet: the e2e's read says so
		wm.reset()
		eq(wm.read().caps, nil)
		wm.reset()
	end)
end

------------------------------------------------------------------------
-- a town on a line for the coverage's tests (made for the stop info's,
-- spec 11.19, which spec 11.42 took down)
------------------------------------------------------------------------

-- A town on a line: buildings every 100 m along x (entity 100 + i, a box
-- of 10 m), the stops at x given (160 m circles: a stop reaches its own
-- building and the next one or two each side)
local function siTown(n)
	local out = {}
	for i = 0, n - 1 do
		out[#out + 1] = { entity = 100 + i, x = i * 100, y = 0, x0 = i * 100 - 5, y0 = -5, x1 = i * 100 + 5, y1 = 5,
			cap = 10, use = "R" }
	end
	return out
end
local function siStop(id, x, extra)
	local s = { id = id, x = x, y = 0, name = "S" .. id, phys = true }
	for k, v in pairs(extra or {}) do s[k] = v end
	return s
end

test("coverage.reachedEach: per stop the buildings reachedBy gives, on one grid; {} for a stop with no point", function()
	local b = siTown(10)
	local stops = { siStop("a", 0), { id = "x" }, siStop("c", 500, { areas = { { x = 500, y = 0, r = 60 }, { x = 800, y = 0, r = 160 } } }) }
	local each = coverage.reachedEach(b, stops)
	eq(#each, 3)
	local function sorted(l) table.sort(l) return table.concat(l, ",") end
	eq(sorted(each[1]), sorted(coverage.reachedBy(b, stops[1])))
	eq(#each[2], 0)
	eq(sorted(each[3]), sorted(coverage.reachedBy(b, stops[3])))
	eq(#coverage.reachedEach(b, nil), 0)
end)

------------------------------------------------------------------------
-- the people are those living in the homes (spec 11.19)
------------------------------------------------------------------------

test("coverage.applyResidents: the people of a stop, the summary and the town's total count residents, not capacity", function()
	-- homes 100 (cap 10, 3 living), 101 (cap 10, none in the map: 0), a
	-- shop 102 (cap 50), a home far off 109 (cap 10, 7 living)
	local b = siTown(10)
	b[3].use = "C"
	b[3].cap = 50
	local by = coverage.applyResidents(b, { [100] = 3, [102] = 40, [109] = 7 })
	eq(by, "residents")
	eq(b[1].people, 3)
	eq(b[2].people, 0, "a home missing from the map: no one lives there")
	eq(b[3].people, nil, "a shop's people are not counted")
	eq(coverage.peopleIn(b[3]), 0)
	eq(coverage.peopleIn(b[1]), 3)
	-- stop a at 0 reaches 100 and 101 (and the shop 102 at 200? no: 160 m)
	eq(coverage.peopleOfStop(b, siStop("a", 0)), 3, "3 + 0, not the capacity 20")
	eq(coverage.peopleOf(b, { siStop("a", 0) }), 3)
	local s = coverage.summary(b, { siStop("a", 0) })
	eq(s.people, 3)
	-- the denominator: every home's residents (3 + 0 + 7), not their capacity (90)
	eq(s.total, 10)
	eq(coverage.totalPeople(b), 10)
	-- the share stays by building count (spec 11.16): 2 of 10, as before
	eq(s.hit, 2)
	eq(s.pct, 20)
	near(coverage.share(b, { siStop("a", 0) }), 0.2)
	-- the options are by count too: the same with and without residents
	local withRes = coverage.options(b, { { x = 900, y = 0 } }, { siStop("a", 0) })
	coverage.applyResidents(b, nil)
	local withCap = coverage.options(b, { { x = 900, y = 0 } }, { siStop("a", 0) })
	eq(withRes[1].newCount, withCap[1].newCount)
	near(withRes[1].share, withCap[1].share)
end)

test("coverage.applyResidents: not read (nil, a string, userdata) puts every home back to its capacity", function()
	local b = siTown(3)
	eq(coverage.applyResidents(b, { [100] = 1, [101] = 2, [102] = 3 }), "residents")
	eq(coverage.totalPeople(b), 6)
	for _, counts in ipairs({ false, "boom", userdata() }) do
		eq(coverage.applyResidents(b, counts), "capacity")
		eq(b[1].people, nil)
		eq(coverage.totalPeople(b), 30, "capacity again")
		eq(coverage.peopleOfStop(b, siStop("a", 0)), 20)
	end
	eq(coverage.applyResidents(b, nil), "capacity")
	eq(coverage.summary(b, { siStop("a", 0) }).total, 30)
end)

test("coverage.applyResidents edge cases: empty map, nil and userdata buildings, odd counts, a home with no entity", function()
	-- an empty map (or one of none of the town's homes): its keys are not
	-- the buildings, so the capacity, not every home at 0
	local b = siTown(2)
	local by, why = coverage.applyResidents(b, {})
	eq(by, "capacity")
	truthy(tostring(why):find("2 homes", 1, true), tostring(why))
	eq(coverage.totalPeople(b), 20)
	eq(select(1, coverage.applyResidents(b, { [999] = 4 })), "capacity")
	eq(b[1].people, nil)
	-- one home in the map: read; the other has no one
	eq(coverage.applyResidents(b, { [100] = 0 }), "residents")
	eq(coverage.totalPeople(b), 0)
	eq(coverage.summary(b, { siStop("a", 0) }).people, 0)
	eq(coverage.summary(b, { siStop("a", 0) }).pct, 100, "the share is the buildings'")
	-- a town of no homes: an empty map is read (nothing to miss)
	eq(coverage.applyResidents({ { entity = 1, x = 0, y = 0, cap = 5, use = "C" } }, {}), "residents")
	-- no buildings at all, nil, userdata in the list
	eq(coverage.applyResidents(nil, { [1] = 2 }), "residents")
	eq(coverage.applyResidents({}, nil), "capacity")
	local list = { userdata(), { entity = 7, x = 0, y = 0, cap = 4, use = "R" }, { x = 0, y = 0, cap = 5, use = "R" } }
	coverage.applyResidents(list, { [7] = 2 })
	eq(list[2].people, 2)
	eq(list[3].people, nil, "a home with no entity keeps its capacity")
	eq(coverage.peopleIn(list[3]), 5)
	-- counts that are not a number of people (NaN, negative, a string): 0
	local c = siTown(3)
	coverage.applyResidents(c, { [100] = 0 / 0, [101] = -2, [102] = "x" })
	eq(c[1].people, 0)
	eq(c[2].people, 0)
	eq(c[3].people, 0)
	-- peopleIn: nil, userdata, a non-home, a home of odd people
	eq(coverage.peopleIn(nil), 0)
	eq(coverage.peopleIn(userdata()), 0)
	eq(coverage.peopleIn({ use = "I", cap = 9, people = 9 }), 0)
	eq(coverage.peopleIn({ use = "R", cap = 9, people = 0 / 0 }), 9, "an odd people: the capacity")
	-- cleanBuildings' copy of a building with an odd box keeps its people
	local odd = { { entity = 1, x = 0, y = 0, x0 = 1, cap = 10, use = "R" } }
	coverage.applyResidents(odd, { [1] = 4 })
	eq(coverage.summary(odd, { siStop("a", 0) }).people, 4)
end)

test("spec 11.41 coverage.applyResidents: a shop's and a work's visitors from the same map; homes keep their people", function()
	-- homes 100, 101 (R); a shop 102 (C, 40 going there), a work 103 (I, not
	-- in the map: 0), a home 104 far off
	local b = siTown(5)
	b[3].use = "C"
	b[4].use = "I"
	eq(coverage.applyResidents(b, { [100] = 3, [101] = 2, [102] = 40, [104] = 1 }), "residents")
	eq(b[1].people, 3)
	eq(b[1].visitors, nil, "a home has no visitors")
	eq(b[3].visitors, 40)
	eq(b[3].people, nil)
	eq(b[4].visitors, 0, "a work missing from the map: no one goes there")
	truthy(coverage.isVisited(b[3]) and coverage.isVisited(b[4]))
	truthy(not coverage.isVisited(b[1]) and not coverage.isVisited(nil) and not coverage.isVisited(userdata()))
	-- stop a at 200 reaches 101, 102, 103 (160 m): homes 2, visitors 40 + 0
	eq(coverage.peopleOfStop(b, siStop("a", 200)), 2)
	eq(coverage.visitorsOfStop(b, siStop("a", 200)), 40)
	local people, visit = coverage.numbersOfStop(b, siStop("a", 200))
	eq(people, 2)
	eq(visit, 40)
	-- a stop of homes only: 0 visitors; one that reaches nothing: 0, 0
	eq(coverage.visitorsOfStop(b, siStop("h", 0)), 0)
	eq(coverage.visitorsOfStop(b, siStop("far", 9000)), 0)
	-- two stops whose ranges overlap both count the shop
	eq(coverage.visitorsOfStop(b, siStop("b", 300)), 40)
	eq(coverage.visitorsOfStop(b, siStop("a", 200)) + coverage.visitorsOfStop(b, siStop("b", 300)), 80)
end)

test("spec 11.41 coverage.visitorsOfStop: not read, an empty map, no entity, odd counts, userdata counts", function()
	local b = siTown(3)
	b[2].use = "C"
	-- not read (nil, a string, userdata): the visitors are taken off, nil
	coverage.applyResidents(b, { [100] = 1, [101] = 7 })
	eq(coverage.visitorsOfStop(b, siStop("a", 100)), 7)
	for _, counts in ipairs({ false, "boom", userdata() }) do
		coverage.applyResidents(b, counts)
		eq(b[2].visitors, nil)
		eq(coverage.visitorsOfStop(b, siStop("a", 100)), nil, "not read: nil, not 0")
	end
	coverage.applyResidents(b, nil)
	eq(coverage.visitorsOfStop(b, siStop("a", 100)), nil)
	-- an empty map while the town has homes: taken as not read
	eq(coverage.applyResidents(b, {}), "capacity")
	eq(b[2].visitors, nil)
	-- a shop with no entity: nil, so the stop's number is nil
	local c = siTown(3)
	c[2].use = "I"
	c[2].entity = nil
	coverage.applyResidents(c, { [100] = 1 })
	eq(c[2].visitors, nil)
	eq(coverage.visitorsOfStop(c, siStop("a", 100)), nil)
	eq(coverage.visitorsOfStop(c, siStop("h", -100)), 0, "a stop not reaching it: 0")
	-- odd counts (NaN, negative, a string): 0
	local d = siTown(4)
	d[2].use, d[3].use, d[4].use = "C", "C", "I"
	coverage.applyResidents(d, { [100] = 1, [101] = 0 / 0, [102] = -3, [103] = "x" })
	eq(d[2].visitors, 0); eq(d[3].visitors, 0); eq(d[4].visitors, 0)
	-- counts behind a metatable's __index (as an engine map is read)
	local e = siTown(2)
	e[2].use = "C"
	local mt = setmetatable({}, { __index = function(_, k) if k == 100 then return 2 elseif k == 101 then return 9 end end })
	eq(coverage.applyResidents(e, mt), "residents")
	eq(e[2].visitors, 9)
	eq(coverage.visitorsOfStop(e, siStop("a", 100)), 9)
	-- nil and userdata in the list, nil buildings
	eq(coverage.visitorsOfStop(nil, siStop("a", 0)), nil)
	local list = { userdata(), { entity = 7, x = 0, y = 0, cap = 4, use = "C" }, { entity = 8, x = 0, y = 0, cap = 4, use = "R" } }
	coverage.applyResidents(list, { [7] = 5, [8] = 1 })
	eq(list[2].visitors, 5)
	eq(list[3].visitors, nil)
	-- (a stop's reach is counted on cleanBuildings' list, no userdata in it)
	eq(coverage.visitorsOfStop({ list[2], list[3] }, siStop("a", 0)), 5)
	local p0, v0 = coverage.numbersOfStop(nil, siStop("a", 0))
	eq(p0, 0); eq(v0, nil)
end)

test("coverstat: byUse counts the people as the window does; peopleIn residents, cap kept", function()
	local b = siTown(4)
	coverage.applyResidents(b, { [100] = 6, [101] = 1 })
	local m = coverstat.measure(b, { plan = { siStop("a", 0) }, now = {} }, {}, nil, {})
	local u = m.sets.plan.byUse
	eq(u.R.people, 7)
	eq(u.R.hitPeople, 7, "100 and 101 are a's")
	eq(u.R.cap, 40, "the capacity is still there")
	eq(u.R.hitCap, 20)
	eq(u.R.hitPeople, coverage.summary(b, { siStop("a", 0) }).people)
	eq(u.R.people, coverage.summary(b, { siStop("a", 0) }).total)
	eq(u.C.people, 0)
end)

------------------------------------------------------------------------
-- spec 3.6, 11.23: a stop row dragged onto another stop's row
------------------------------------------------------------------------
do
	-- the group's order as a text (the hand order's own list, places of
	-- excluded stops and stops still to place included)
	local function orderList(s, gid)
		return table.concat(plan.group(s, gid).order or {}, ",")
	end

	test("plan: a drop puts the stop in the row's place: before it going up, after it going down", function()
		local s = sample()
		truthy(plan.dropStop(s, 0, { "n1", "n2", "n3", "n4" }, "n4", "n1"))
		eq(orderOf(s, 0), "n4,n1,n2,n3", "4th onto the 1st: before it")
		s = sample()
		truthy(plan.dropStop(s, 0, { "n1", "n2", "n3", "n4" }, "n1", "n3"))
		eq(orderOf(s, 0), "n2,n3,n1,n4", "1st onto the 3rd: after it")
		-- next to each other: one move of ↑ ↓
		s = sample()
		truthy(plan.dropStop(s, 0, { "n1", "n2", "n3", "n4" }, "n2", "n3"))
		eq(orderOf(s, 0), "n1,n3,n2,n4")
		-- from a hand order already there: the list shown is the one given
		s = sample()
		truthy(plan.dropStop(s, 0, { "n1", "n2", "n3", "n4" }, "n4", "n1"))
		truthy(plan.dropStop(s, 0, { "n4", "n1", "n2", "n3" }, "n4", "n3"))
		eq(orderOf(s, 0), "n1,n2,n3,n4", "dragged back")
	end)

	test("plan: a drop from k to j is the same as |j-k| moves of one; an excluded stop keeps its place", function()
		-- a group of 5 with a hand order, n3 excluded (it keeps its place,
		-- 11.13 (10)): 4 rows shown
		local function base()
			local s = sample()
			truthy(plan.join(s, "g900"))
			plan.group(s, 0).order = { "n1", "n2", "n3", "n4", "g900" }
			truthy(plan.exclude(s, "n3"))
			return s
		end
		local function shown(s)
			local out = {}
			for _, x in ipairs(plan.handOrder(s, plan.group(s, 0))) do out[#out + 1] = x.id end
			return out
		end
		local rows = shown(base())
		eq(table.concat(rows, ","), "n1,n2,n4,g900")
		local cases = 0
		for k = 1, #rows do
			for j = 1, #rows do
				if j ~= k then
					local a = base()
					truthy(plan.dropStop(a, 0, shown(a), rows[k], rows[j]), k .. "->" .. j)
					-- the same with ↑ ↓, the list read again before each press
					-- as the window does (model.orderIds)
					local b = base()
					local delta = j > k and 1 or -1
					for _ = 1, math.abs(j - k) do truthy(plan.moveStop(b, 0, shown(b), rows[k], delta)) end
					eq(orderList(a, 0), orderList(b, 0), k .. "->" .. j)
					eq(table.concat(shown(a), ","), table.concat(shown(b), ","), k .. "->" .. j)
					-- n3 is still in the order, between the stops it was
					-- between unless they were the ones moved past it
					truthy(orderList(a, 0):find("n3", 1, true), "n3 kept its place " .. k .. "->" .. j)
					cases = cases + 1
				end
			end
		end
		eq(cases, 12)
		-- put back after a drop: where it was in the order
		local s = base()
		truthy(plan.dropStop(s, 0, shown(s), "g900", "n1"))
		eq(orderList(s, 0), "g900,n1,n3,n2,n4")
		truthy(plan.restore(s, "n3"))
		eq(orderOf(s, 0), "g900,n1,n3,n2,n4")
	end)

	test("plan: a drop keeps a stop still to place where it is in the order, unseen", function()
		-- the list shows the placed stops only (model.routeInfo): n2 is not
		-- placed, so not in the list given, and keeps its place (11.13 (12))
		local s = sample()
		plan.group(s, 0).order = { "n1", "n2", "n3", "n4" }
		truthy(plan.dropStop(s, 0, { "n1", "n3", "n4" }, "n4", "n1"))
		eq(orderList(s, 0), "n4,n2,n1,n3")
		truthy(plan.dropStop(s, 0, { "n4", "n1", "n3" }, "n4", "n3"))
		eq(orderList(s, 0), "n1,n2,n3,n4", "dragged back: as it was")
		-- n2 is no row to drop onto
		eq(plan.dropStop(s, 0, { "n1", "n3", "n4" }, "n1", "n2"), false)
	end)

	test("plan: a drop onto itself, onto another group's stop or onto a stop not in the group changes nothing", function()
		local s = sample()
		truthy(plan.newGroupFrom(s, "n4"))
		plan.setCurrent(s, 0)
		local h = plan.history()
		local before = plan.clone(s)
		local function none(stop, onto, current, why)
			eq(plan.commit(h, s, "drop", function(st) return plan.dropStop(st, 0, current or { "n1", "n2", "n3" }, stop, onto) end),
				false, why)
		end
		none("n1", "n1", nil, "itself")
		none("n1", "n4", { "n1", "n2", "n3", "n4" }, "another group's stop, even in the list given")
		none("n1", "g900", { "n1", "n2", "n3", "g900" }, "a stop of no group")
		none("n1", "hub", nil, "the hub")
		none("n4", "n1", nil, "the stop dragged is another group's")
		none("n1", nil, nil, "nil")
		eq(plan.dropStop(s, 99, { "n1", "n2" }, "n1", "n2"), false, "no group 99")
		eq(plan.dropStop(s, 0, nil, "n1", "n2"), false, "no list")
		eq(#h.undo, 0, "no Undo step")
		eq(plan.group(s, 0).order, nil, "still the automatic order")
		eq(codec.planToText(s, W), codec.planToText(before, W), "the plan as it was")
	end)

	test("plan: a drop back to the line's order shows the game's order again", function()
		local s, g = readGroupWithOrigin()
		truthy(plan.dropStop(s, 0, { "n1", "n2", "n3", "n4" }, "n1", "n3"))
		eq(orderOf(s, 0), "n2,n3,n1,n4")
		eq(plan.orderKind(s, plan.group(s, 0)), "hand")
		truthy(changesOf(s, 0) ~= "", "a change while moved")
		eq(plan.status(s, plan.group(s, 0)), "changed")
		truthy(plan.dropStop(s, 0, { "n2", "n3", "n1", "n4" }, "n1", "n2"))
		eq(orderOf(s, 0), "n1,n2,n3,n4")
		g = plan.group(s, 0)
		eq(plan.orderKind(s, g), "game")
		eq(changesOf(s, 0), "")
		eq(plan.status(s, g), "built")
	end)

	test("undo/redo: a drop is one step", function()
		local s = sample()
		local h = plan.history()
		truthy(plan.commit(h, s, "drop", function(st) return plan.dropStop(st, 0, { "n1", "n2", "n3", "n4" }, "n4", "n1") end))
		eq(#h.undo, 1, "three places, one step")
		eq(orderOf(s, 0), "n4,n1,n2,n3")
		eq(plan.undo(h, s), "drop")
		eq(plan.group(s, 0).order, nil, "the automatic order again")
		eq(plan.redo(h, s), "drop")
		eq(orderOf(s, 0), "n4,n1,n2,n3")
	end)
end

------------------------------------------------------------------------
-- spike: base's platform choice seen from the window's Lua state
------------------------------------------------------------------------
do
	local spike = require(P .. "spike_terminal.lua")
	-- a react as base's react.lua keeps its names (a local table that
	-- GetRecipeName reads), with recipes as functions
	local function fakeReact(names)
		local recipeFnToRecipeName, recipeFnToRecipeId = {}, {}
		for i, n in ipairs(names) do
			local fn = function() end
			recipeFnToRecipeName[fn] = n
			recipeFnToRecipeId[fn] = 100 + i
		end
		return {
			GetRecipeName = function(f) return recipeFnToRecipeName[f] end,
			GetRecipeId = function(f) return recipeFnToRecipeId[f] end,
		}, recipeFnToRecipeName
	end
	-- an api whose every call raises: the probe must call none
	local calls = 0
	local trap = setmetatable({}, { __index = function(t, k) return t end,
		__call = function() calls = calls + 1; error("called") end })

	test("spike vanillaprobe: finds base's recipes by name through react's names table, calling nothing", function()
		calls = 0
		local react, names = fakeReact({ "LineManagerPanel", "TerminalSelection", "SelectTerminalButton", "BhpStopRow" })
		local panel
		for f, n in pairs(names) do if n == "LineManagerPanel" then panel = f end end
		local loaded = { ["/gui/line_vehicle_mgmt/line_manager_panel.tl"] = panel, ["other.lua"] = {} }
		-- require as a trap: the probe must load no file
		local requires = 0
		local savedRequire = require
		require = function(...) requires = requires + 1; return savedRequire(...) end
		local pkg = { loaded = loaded, searchers = {} }
		local okP, out = pcall(spike.probe, { react = react, debug = debug, package = pkg, api = trap,
			global = function(n)
				if n == "_react" then return { recipes = { [101] = function() end, [102] = function() end } } end
				return nil
			end })
		require = savedRequire
		truthy(okP, tostring(out))
		eq(calls, 0, "a call into the api")
		eq(requires, 0, "a require")
		eq(out.types.getupvalue, "function")
		eq(out.recipeIds, 2)
		eq(out.namesCount, 4)
		eq(out.names.TerminalSelection.found, true)
		eq(out.names.TerminalSelection.kind, "function")
		eq(out.names.TerminalSelection.id, "102")
		eq(out.names.SelectTerminalButton.found, true)
		eq(out.names.LineStopItem.found, false)
		eq(out.names.BhpStopRow.found, true, "the control")
		eq(#out.loaded, 1)
		eq(out.loaded[1].key, "/gui/line_vehicle_mgmt/line_manager_panel.tl")
		eq(out.loaded[1].recipe, "LineManagerPanel")
		truthy(out.verdict:find("^in names table"), out.verdict)
	end)

	test("spike vanillaprobe: without debug.getupvalue, a name missing, globals raising: it says so", function()
		local react = fakeReact({ "BhpStopRow" })
		local out = spike.probe({ react = react, debug = nil, package = nil, api = nil,
			global = function() error("strict globals") end })
		eq(out.types.getupvalue, "nil")
		eq(next(out.names), nil)
		truthy(out.verdict:find("^unknown"), out.verdict)
		truthy(out.types.reactGlobal:find("^error"), out.types.reactGlobal)
		truthy(#out.notes >= 2)
		eq(#out.loaded, 0)
		-- the table there, TerminalSelection not in it (the line manager's
		-- file not loaded in this state)
		out = spike.probe({ react = react, debug = debug, package = { loaded = {} }, global = function() return nil end })
		eq(out.names.TerminalSelection.found, false)
		eq(out.names.BhpStopRow.found, true)
		truthy(out.verdict:find("^not registered"), out.verdict)
		-- nil env and junk: no error
		truthy(spike.probe(nil).verdict)
		truthy(spike.probe({ react = {}, debug = { getupvalue = function() error("no") end } }).verdict)
	end)
end

------------------------------------------------------------------------
-- spec 11.47 stage 2: a built group's stop row opens base's Select
-- Terminals (terminal.lua; made from the spike of step 0)
------------------------------------------------------------------------
do
	local terminal = require(P .. "terminal.lua")
	local keepEnv = terminal.env
	local function withEnv(env, fn)
		terminal.reset()
		local logs = {}
		local e = { log = function(key, msg, level) logs[#logs + 1] = { key = key, level = level } end,
			trace = function() end }
		for k, v in pairs(env) do e[k] = v end
		terminal.env = e
		-- (ui.lua's host recipe out: the windows get base's recipe itself)
		local keepHost = terminal.hostRecipe
		terminal.hostRecipe = nil
		local ok, err = pcall(fn, logs)
		terminal.hostRecipe = keepHost
		terminal.env = keepEnv
		terminal.reset()
		if not ok then error(err, 0) end
	end
	local function warnsOf(logs, key)
		local n = 0
		for _, l in ipairs(logs) do if l.key == key and l.level == "warn" then n = n + 1 end end
		return n
	end
	-- base's recipes as the e2e found them: LineManagerPanel's id 300 in
	-- package.loaded, the six at 295..300
	local panel = function() end
	local function recipesEnv(build)
		local fns = {}
		for d = -5, 0 do fns[300 + d] = function() end end
		return { build = function() return build end,
			loaded = function() return { ["::/gui/line_vehicle_mgmt/line_manager_panel.tl"] = panel } end,
			react = function() return { GetRecipeId = function(f) return f == panel and 300 or nil end } end,
			reactGlobal = function() return { originalRecipeFn = fns } end }, fns
	end

	test("terminal: the commands' arguments are checked", function()
		truthy(assert(proto.check("termopen", { group = 0, stop = "hub" })))
		truthy(assert(proto.check("termopen", { group = 3, stop = "n4", visit = 2, x = 0, y = 1 })))
		truthy(assert(proto.check("termset", { group = 3, stop = "g31660", station = 1, terminal = 2 })))
		truthy(assert(proto.check("termalt", { group = 3, stop = "n4", station = 1, terminal = 2, add = false })))
		truthy(assert(proto.check("termclose", nil)))
		truthy(assert(proto.check("termpick", { item = 2 })))
		errOf("termpick", {})
		errOf("termpick", { item = 0 })
		errOf("termopen", { stop = "hub" })
		errOf("termopen", { group = 0 })
		errOf("termopen", { group = 0, stop = 5 })
		errOf("termopen", { group = 0, stop = "hub", visit = 0 })
		errOf("termopen", { group = 0, stop = "hub", x = 1.2 })
		errOf("termset", { group = 0, stop = "hub", station = 1 })
		errOf("termset", { group = 0, stop = "hub", station = 0, terminal = 1 })
		errOf("termalt", { group = 0, stop = "hub", station = 1, terminal = 1 })
		errOf("termclose", { group = 0 })
		for _, n in ipairs({ "termopen", "termset", "termalt", "termclose", "termpick" }) do
			eq(proto.COMMANDS[n].tag, "changes", n)
		end
		eq(proto.COMMANDS.termclose.planner, nil, "termclose without the planner too")
	end)

	test("BHP-110: build 40461 draws the terminal button on a row (the same line_manager_panel.tl as 40460)", function()
		withEnv(recipesEnv(40461), function(logs)
			terminal.refresh()
			local a = terminal.available()
			eq(a.ok, true, "40461 available")
			eq(warnsOf(logs, "terminal:build"), 0, "no build warn on 40461")
			eq(terminal.read().buildOk, true)
		end)
	end)

	test("BHP-114: build 40462 draws the terminal button on a row (the same line_manager_panel.tl as 40460, 40461)", function()
		withEnv(recipesEnv(40462), function(logs)
			terminal.refresh()
			local a = terminal.available()
			eq(a.ok, true, "40462 available")
			eq(warnsOf(logs, "terminal:build"), 0, "no build warn on 40462")
			eq(terminal.read().buildOk, true)
		end)
	end)

	test("BHP-118: build 40464 draws the terminal button on a row (the same gui files as 40462)", function()
		withEnv(recipesEnv(40464), function(logs)
			terminal.refresh()
			local a = terminal.available()
			eq(a.ok, true, "40464 available")
			eq(warnsOf(logs, "terminal:build"), 0, "no build warn on 40464")
			eq(terminal.read().buildOk, true)
		end)
	end)

	test("terminal: a build not in the list gives no button and one warn line", function()
		-- BHP-110: 40461 (the same line_manager_panel.tl as 40460) draws it;
		-- BHP-114: 40462 too; BHP-118: 40464 too
		for _, b in ipairs({ 40444, 40460, 40461, 40462, 40464 }) do
			withEnv(recipesEnv(b), function(logs)
				local a = terminal.available()
				eq(a.ok, true, tostring(b))
				eq(#logs, 0)
			end)
		end
		for _, case in ipairs({ { 40456 }, { 40459 }, { 40463 }, { 40465 }, { nil }, { "40460" }, { "err" } }) do
			local env = recipesEnv(nil)
			local asked = false
			env.build = case[1] == "err" and function() error("no api") end or function() return case[1] end
			env.loaded = function() asked = true return {} end
			withEnv(env, function(logs)
				local a = terminal.available()
				eq(a.ok, false, tostring(case[1]))
				eq(a.why, "build")
				terminal.refresh()
				terminal.available()
				-- the row: no button, why build
				local g = { id = 0, built = "sig", lines = { 700 } }
				local m = { state = { hub = { kind = "cand", id = 100 }, stops = {} },
					live = { lineStops = { [0] = { { { group = 100, waypoints = 0 } } } }, platforms = {} } }
				local r = terminal.row(m, g, "hub")
				eq(r.shown, false)
				eq(r.why, "build")
				eq(warnsOf(logs, "terminal:build"), 1, "one warn for " .. tostring(case[1]))
				eq(asked, false, "nothing of base's looked at on another build")
				eq(terminal.read().buildOk, false)
			end)
		end
		-- base's popover not found on a known build: no button, one warn
		local env = recipesEnv(40460)
		env.reactGlobal = function() return { originalRecipeFn = {} } end
		withEnv(env, function(logs)
			eq(terminal.available().why, "noRecipe")
			terminal.refresh()
			eq(warnsOf(logs, "terminal:norecipe"), 1)
			eq(terminal.read().availWhy, "noRecipe")
		end)
	end)

	test("terminal: findRecipe takes LineManagerPanel from package.loaded and TerminalSelection at its id - 4; missing parts say why", function()
		local env, fns = recipesEnv(40460)
		withEnv(env, function()
			local r, why = terminal.findRecipe()
			truthy(r, why)
			eq(r.id, 300)
			eq(r.recipe, fns[296])
			eq(#r.present, 6)
		end)
		local function why(over)
			local e = recipesEnv(40460)
			for k, v in pairs(over) do e[k] = v end
			local out
			withEnv(e, function() local r, w = terminal.findRecipe() eq(r, nil) out = w end)
			return out
		end
		local some = {}
		for d = -5, 0 do if d ~= -3 then some[300 + d] = function() end end end
		eq(why({ reactGlobal = function() return { originalRecipeFn = some } end }), "noRecipe")
		eq(why({ reactGlobal = function() return nil end }), "noRecipe")
		eq(why({ reactGlobal = function() error("strict") end }), "noRecipe")
		eq(why({ loaded = function() return {} end }), "notLoaded")
		eq(why({ loaded = function() return newproxy(true) end }), "notLoaded")
		eq(why({ react = function() return { GetRecipeId = function() error("x") end } end }), "noId")
	end)

	test("terminal: stopNumber, stopIndex and stopCount count the waypoints as base's line manager does", function()
		-- A (2 waypoints), B, C (1), A: numbers 1, 4, 5, 7 of 7 (base's 3D
		-- view and its popover's title, measured: 停留所5
		-- after a stop with one waypoint)
		local stops = { { group = 1, waypoints = 2 }, { group = 2, waypoints = 0 }, { group = 3, waypoints = 1 },
			{ group = 1, waypoints = 0 } }
		local v = terminal.visitsOf(stops, { [1] = true })
		eq(#v, 2)
		eq(v[1].stopIndex, 0) eq(v[1].stopNumber, 1) eq(v[1].stopCount, 7)
		eq(v[2].stopIndex, 3) eq(v[2].stopNumber, 7) eq(v[2].stationGroup, 1)
		v = terminal.visitsOf(stops, { [3] = true })
		eq(v[1].stopIndex, 2) eq(v[1].stopNumber, 5)
		eq(#terminal.visitsOf(stops, { [9] = true }), 0)
		eq(#terminal.visitsOf({}, { [1] = true }), 0)
		eq(#terminal.visitsOf(nil, { [1] = true }), 0)
		eq(#terminal.visitsOf(stops, nil), 0)
		eq(#terminal.visitsOf(newproxy(true), { [1] = true }), 0)
		-- waypoints not read: counted as none, said
		v = terminal.visitsOf({ { group = 1 }, { group = 2, waypoints = 1 }, "junk" }, { [2] = true })
		eq(v[1].stopNumber, 2) eq(v[1].stopCount, 4) eq(v[1].unread, true)
		-- the stop index after waypoints in base's react line's path
		local path = { { stop = {} }, { waypoint = {} }, { waypoint = {} }, { stop = {} }, { stop = {} } }
		eq(terminal.stopIndexOf(path, 1), 0)
		eq(terminal.stopIndexOf(path, 4), 1)
		eq(terminal.stopIndexOf(path, 5), 2)
		eq(terminal.stopIndexOf(path, 2), nil, "a waypoint")
		eq(terminal.stopIndexOf(path, 6), nil)
		eq(terminal.stopIndexOf(nil, 1), nil)
		eq(terminal.stopIndexOf(newproxy(true), 1), nil)
	end)

	test("terminal: the row stop's station groups (hub kinds, a group's own first stop, a stop)", function()
		local p = { hub = { kind = "cand", id = 31573 },
			stops = { { id = "n1", entity = 31660 }, { id = "n2" } } }
		local g = { id = 0 }
		local set = assert(terminal.stationGroups(p, g, "hub"))
		eq(set[31573], true)
		eq(terminal.stationGroups(p, { start = { group = 777 } }, "hub")[31573], nil, "the group's own first stop only")
		eq(terminal.stationGroups({ hub = { kind = "stop", id = "n1" }, stops = p.stops }, g, "hub")[31660], true)
		eq(select(2, terminal.stationGroups({ stops = {} }, g, "hub")), "noHub")
		eq(select(2, terminal.stationGroups(p, g, "n2")), "notPlaced")
		eq(select(2, terminal.stationGroups(p, g, "n9")), "noStop")
		eq(select(2, terminal.stationGroups(nil, g, "n1")), "noStop")
	end)

	test("terminal: a row's visits and menu words: both ways two (one a line, the hub's too), out-and-back two but the hub and the turn, a loop one, twice two", function()
		withEnv(recipesEnv(40460), function()
			local hub, a, b, c = 100, 200, 300, 400
			local p = { hub = { kind = "cand", id = hub },
				stops = { { id = "n1", entity = a }, { id = "n2", entity = b }, { id = "n3", entity = c } } }
			local function S(list)
				local out = {}
				for i, x in ipairs(list) do out[i] = { group = x, waypoints = 0 } end
				return out
			end
			local function mOf(g, stops) return { state = p, live = { lineStops = { [g.id] = stops }, platforms = {} } } end
			local function row(g, stops, stop) return terminal.row(mOf(g, stops), g, stop) end
			-- a loop both ways: two lines, each stopping once
			local g = { id = 1, kind = "loop", built = "sig", lines = { 701, 702 } }
			local ls = { S({ hub, a, b, c }), S({ hub, c, b, a }) }
			for _, st in ipairs({ "hub", "n1", "n2" }) do
				local r = row(g, ls, st)
				eq(r.shown, true, st)
				eq(#r.visits, 2, st)
				eq(r.visits[1].line, 701) eq(r.visits[2].line, 702)
				eq(r.visits[1].k, 1) eq(r.visits[2].k, 2)
			end
			local items = terminal.menuItems(mOf(g, ls), g, row(g, ls, "n1").visits,
				function(_, _, k) return k == 1 and "ccw" or "cw" end)
			eq(items[1].dir, "BHP_SEC_DIR_CCW") eq(items[2].dir, "BHP_SEC_DIR_CW", "the way each runs, not its place")
			eq(items[1].n, 2) eq(items[2].n, 4, "the second line's own number")
			-- an out-and-back: hub, a, b (the turn), a: a twice, the hub and
			-- the turn once
			g = { id = 2, kind = "p2p", built = "sig", lines = { 703 } }
			ls = { S({ hub, a, b, a }) }
			eq(#row(g, ls, "hub").visits, 1, "the hub")
			eq(#row(g, ls, "n2").visits, 1, "the turn")
			local r = row(g, ls, "n1")
			eq(#r.visits, 2, "on the way out and back")
			items = terminal.menuItems(mOf(g, ls), g, r.visits)
			eq(items[1].dir, "BHP_REC_GO") eq(items[2].dir, "BHP_REC_BACK")
			eq(items[1].n, 2) eq(items[2].n, 4)
			-- a loop one way: once
			g = { id = 3, kind = "loop1", built = "sig", lines = { 704 } }
			ls = { S({ hub, a, b, c }) }
			eq(#row(g, ls, "n2").visits, 1)
			-- a loop stopping at a twice: two, no direction word
			ls = { S({ hub, a, b, a, c }) }
			r = row(g, ls, "n1")
			eq(#r.visits, 2)
			items = terminal.menuItems(mOf(g, ls), g, r.visits)
			eq(items[1].dir, nil) eq(items[2].dir, nil)
			eq(items[1].n, 2) eq(items[2].n, 4)
			eq(#terminal.menuItems(mOf(g, ls), g, nil), 0)
		end)
	end)

	test("terminal: the menu's words come from the game lines' shape, not the plan's kind: both ways CW / CCW as each runs; an out-and-back Out / Back from its hub, the line turned round too; else none", function()
		withEnv(recipesEnv(40460), function()
			local hub, a, b, c = 100, 200, 300, 400
			local p = { hub = { kind = "cand", id = hub },
				stops = { { id = "n1", entity = a }, { id = "n2", entity = b }, { id = "n3", entity = c } } }
			local function S(list)
				local out = {}
				for i, x in ipairs(list) do out[i] = { group = x, waypoints = 0 } end
				return out
			end
			local function turnOf(_, _, k) return k == 1 and "cw" or "ccw" end
			local function words(g, ls, stop)
				local m = { state = p, live = { lineStops = { [g.id] = ls }, platforms = {} } }
				local r = terminal.row(m, g, stop)
				local out = {}
				for i, it in ipairs(terminal.menuItems(m, g, r.visits, turnOf)) do out[i] = tostring(it.dir) .. "@" .. it.n end
				return table.concat(out, ",")
			end
			-- built both ways, then made an out-and-back in the plan
			-- (changed): the game's two lines are still both ways
			local g = { id = 1, kind = "p2p", built = "sig", lines = { 701, 702 } }
			eq(words(g, { S({ hub, a, b, c }), S({ hub, c, b, a }) }, "n1"), "BHP_SEC_DIR_CW@2,BHP_SEC_DIR_CCW@4")
			-- (the second line turned round: still the reverse)
			eq(words(g, { S({ hub, a, b, c }), S({ b, a, hub, c }) }, "n1"), "BHP_SEC_DIR_CW@2,BHP_SEC_DIR_CCW@2")
			-- an out-and-back whose line was turned round: its first stop
			-- is not the hub; out is from the hub towards the turn
			g = { id = 2, kind = "p2p", built = "sig", lines = { 703 } }
			eq(words(g, { S({ b, a, hub, a }) }, "n1"), "BHP_REC_BACK@2,BHP_REC_GO@4")
			eq(words(g, { S({ a, b, a, hub }) }, "n1"), "BHP_REC_GO@1,BHP_REC_BACK@3")
			eq(words(g, { S({ hub, a, b, c, b, a }) }, "n2"), "BHP_REC_GO@3,BHP_REC_BACK@5")
			-- built as an out-and-back, the plan made a loop since: the game
			-- line is still an out-and-back
			g = { id = 3, kind = "loop", built = "sig", lines = { 704 } }
			eq(words(g, { S({ hub, a, b, a }) }, "n1"), "BHP_REC_GO@2,BHP_REC_BACK@4")
			-- a loop stopping twice, two lines not the reverse of each other,
			-- an out-and-back shape whose ends are not the hub: no words
			g = { id = 4, kind = "loop", built = "sig", lines = { 705 } }
			eq(words(g, { S({ hub, a, b, a, c }) }, "n1"), "nil@2,nil@4")
			g = { id = 5, kind = "loop", built = "sig", lines = { 706, 707 } }
			eq(words(g, { S({ hub, a, b, c }), S({ hub, a, c, b }) }, "n1"), "nil@2,nil@2")
			g = { id = 6, kind = "p2p", built = "sig", lines = { 708 }, start = { group = c } }
			eq(words(g, { S({ hub, a, b, a }) }, "n1"), "nil@2,nil@4", "the group's own first stop is not on it")
			-- lines not read, junk
			local m = { state = p, live = { lineStops = { [6] = { "x" } } } }
			eq(#terminal.menuItems(m, g, { { line = 708, k = 1, stopIndex = 1, stopNumber = 2 } }), 1)
			eq(terminal.menuItems(nil, g, { { line = 708, k = 1, stopIndex = 1, stopNumber = 2 } })[1].dir, nil)
			eq(#terminal.menuItems(m, nil, nil), 0)
		end)
	end)

	test("terminal: the button only on a row of a group with lines whose stop its game line stops at now, with two terminals or more; why otherwise", function()
		withEnv(recipesEnv(40460), function()
			local p = { hub = { kind = "cand", id = 100 },
				stops = { { id = "n1", entity = 200 }, { id = "n2", entity = 300 }, { id = "n3" } } }
			local g = { id = 1, kind = "loop1", built = "sig", lines = { 701 } }
			local live = { lineStops = { [1] = { { { group = 100, waypoints = 0 }, { group = 200, waypoints = 1 } } } },
				platforms = { [100] = 4, [200] = 2, [300] = 2 } }
			local m = { state = p, live = live }
			local r = terminal.row(m, g, "n1")
			eq(r.shown, true) eq(r.visits[1].stopNumber, 2)
			eq(terminal.row(m, g, "hub").shown, true)
			-- placed but not on the line now (a changed group's stop added)
			r = terminal.row(m, g, "n2")
			eq(r.shown, false) eq(r.why, "notOnLine")
			eq(terminal.row(m, g, "n3").why, "notPlaced")
			-- one platform
			live.platforms[200] = 1
			eq(terminal.row(m, g, "n1").why, "oneTerminal")
			-- a count not read: kept
			live.platforms[200] = 0
			eq(terminal.row(m, g, "n1").shown, true)
			live.platforms[200] = nil
			eq(terminal.row(m, g, "n1").shown, true)
			-- no game line, not built
			eq(terminal.row(m, { id = 1, lines = { 701 } }, "n1").why, "notBuilt")
			eq(terminal.row(m, { id = 1, built = "sig", lines = {} }, "n1").why, "notBuilt")
			eq(terminal.row(m, nil, "n1").why, "notBuilt")
			-- the line not read: no button
			eq(terminal.row({ state = p, live = {} }, g, "n1").why, "noLine")
			eq(terminal.row({ state = p }, g, "n1").why, "noLine")
			eq(terminal.row(nil, g, "n1").shown, false)
		end)
	end)

	test("BHP-100: the popover's line is read again when the line is rewritten (Revision num[3] moved, num[1] kept) and right after its own change went through", function()
		local reads, num, now = 0, { 3, 6, 6468 }, 10
		withEnv({ reactLine = function() reads = reads + 1 return { path = {}, n = reads } end,
			-- the game's Revision: a new table each read, num as measured on
			-- 40460 (measured)
			revision = function() return num and { num = { num[1], num[2], num[3] } } or nil end,
			now = function() return now end }, function()
			local ls = terminal.lineState(29454)
			eq(ls.old().n, 1)
			eq(ls.old().n, 1, "the same revision: not read again")
			-- a rewrite: num[1] the same, num[3] + 3
			num = { 3, 6, 6471 }
			eq(ls.old().n, 2, "rewritten: read again")
			eq(ls.old().n, 2)
			-- its own change answered: read again at once
			ls.stale()
			eq(ls.old().n, 3)
			-- no revision: kept LINE_KEEP s
			num = nil
			eq(ls.old().n, 4)
			now = now + terminal.LINE_KEEP / 2
			eq(ls.old().n, 4)
			now = now + terminal.LINE_KEEP
			eq(ls.old().n, 5)
			eq(terminal.read().lineReads, 5)
			eq(terminal.revisionKey({ num = { 3, 6, 6471 } }), "3:6:6471")
			eq(terminal.revisionKey({ num = {} }), nil)
			eq(terminal.revisionKey(9), nil)
			eq(terminal.revisionKey(newproxy(true)), nil)
			eq(terminal.revisionKey(nil), nil)
		end)
		-- the change the popover sends marks its line stale when the game
		-- says yes, not when it says no
		local done
		withEnv({ send = function(line, idx, change, kind, d) done = d end }, function()
			local stale = 0
			local ls = { old = function() return { path = { { stop = {} } } } end, stale = function() stale = stale + 1 end }
			local ctx = { line = 700, stopIndex = 0, stopNumber = 1 }
			terminal.change(ctx, ls, "main", 1, { station = 1, terminal = 2 })
			done(false, "refused")
			eq(stale, 0)
			terminal.change(ctx, ls, "main", 1, { station = 1, terminal = 2 })
			done(true, nil, {})
			eq(stale, 1)
		end)
		withEnv({ reactLine = function() error("no line") end, revision = function() error("x") end,
			now = function() return nil end }, function()
			eq(terminal.lineState(700).old(), nil)
		end)
	end)

	test("terminal: validTerminal against the station group's platforms", function()
		withEnv({ terminals = function(g) if g == 5 then return { 2, 1 } end error("no group") end }, function()
			eq(terminal.validTerminal(5, 1, 2), true)
			eq(terminal.validTerminal(5, 2, 1), true)
			eq(select(2, terminal.validTerminal(5, 2, 2)), "badTerminal")
			eq(select(2, terminal.validTerminal(5, 1, 0)), "badTerminal")
			eq(select(2, terminal.validTerminal(5, 3, 1)), "badStation")
			eq(select(2, terminal.validTerminal(6, 1, 1)), "unread")
			eq(select(2, terminal.validTerminal(nil, 1, 1)), "unread")
		end)
	end)

	test("terminal: change sends the stop's index and the game's 0-based platform; alternatives on its own; busy, a waypoint's number, another stop, unread alternatives: nothing sent", function()
		local sends, pending = {}, nil
		local path = { { stop = {} }, { waypoint = {} }, { stop = { alternativeTerminals = { { station = 0, terminal = 3 } } } } }
		withEnv({ send = function(line, idx, change, kind, done) sends[#sends + 1] = { line = line, idx = idx, change = change, kind = kind } pending = done end },
			function(logs)
				local busy = false
				local ctx = { line = 700, stopIndex = 1, stopNumber = 3, stopCount = 3, kind = "tram",
					busy = function() return busy end }
				local ls = { old = function() return { path = path } end }
				local e = terminal.change(ctx, ls, "main", 3, { station = 2, terminal = 1 })
				eq(sends[1].idx, 1)
				eq(sends[1].change.station, 1) eq(sends[1].change.terminal, 0)
				eq(sends[1].kind, "tram")
				eq(e.ok, nil, "not answered yet")
				pending(true, nil, { before = { station = 0, terminal = 0 }, after = { station = 1, terminal = 0 } })
				eq(e.ok, true) eq(e.after.station, 1)
				-- one alternative added or taken off: the line's list is read
				-- when it is sent (build.setStopPlatform), not the popover's
				terminal.change(ctx, ls, "alt", 3, { station = 1, terminal = 1, add = true })
				eq(sends[2].change.alternatives, nil)
				eq(sends[2].change.altAdd.station, 0) eq(sends[2].change.altAdd.terminal, 0)
				terminal.change(ctx, ls, "alt", 3, { station = 1, terminal = 4, add = false })
				eq(sends[3].change.altRemove.terminal, 3)
				pending(false, "refused", nil)
				eq(terminal.read().sent[3].ok, false)
				eq(warnsOf(logs, "terminal:send"), 1)
				-- while a build runs: not sent, no warn
				busy = true
				e = terminal.change(ctx, ls, "main", 3, { station = 1, terminal = 1 })
				eq(e.why, "busy") eq(#sends, 3)
				eq(warnsOf(logs, "terminal:busy"), 0)
				busy = false
				e = terminal.change(ctx, ls, "main", 2, { station = 1, terminal = 1 })
				eq(e.why, "noStop") eq(#sends, 3)
				e = terminal.change({ line = 700, stopIndex = 2, stopNumber = 3 }, ls, "main", 3, { station = 1, terminal = 1 })
				eq(e.why, "mismatch")
				-- the popover's line not read: the stop the row picked
				e = terminal.change(ctx, nil, "alt", 3, { station = 1, terminal = 1, add = true })
				eq(e.why, nil) eq(#sends, 4) eq(sends[4].idx, 1)
				pending(true, nil, {})
				for _ = 1, terminal.SENT_KEPT + 3 do terminal.change(ctx, nil, "main", 3, { station = 1, terminal = 1 }) end
				eq(#terminal.read().sent, terminal.SENT_KEPT)
			end)
		withEnv({ send = function() error("no api") end }, function(logs)
			local e = terminal.change({ line = 700, stopIndex = 0, stopNumber = 1 }, nil, "main", 1, { station = 1, terminal = 1 })
			eq(e.ok, false) eq(e.why, "error")
			eq(warnsOf(logs, "terminal:send"), 1)
		end)
	end)

	test("terminal: open and the menu under their own keys; a menu line opens its stop in the menu's place; prune when the line goes; read is plain values", function()
		local env = recipesEnv(40460)
		local added, removed = {}, {}
		env.windows = function() return { addWindow = function(r, k, p) added[#added + 1] = { r = r, key = k, p = p } end,
			removeWindow = function(r, k) removed[#removed + 1] = k end } end
		env.popover = function() return "P" end
		env.reactLine = function() return nil end
		env.revision = function() return { num = { 1, 1, 1 } } end
		env.title = function() return "Select Terminals" end
		withEnv(env, function()
			local ctx = { line = 700, k = 1, stopIndex = 0, stopNumber = 1, stopCount = 2, group = 0, row = "hub", visit = 1 }
			eq(terminal.open(ctx, 0.2, 0.9), true)
			eq(added[1].p.x, 0.2) eq(added[1].p.y, 0.9)
			eq(added[1].p.windowClass, "select-terminal, management")
			eq(added[1].p.params.stopNumber, 1)
			eq(next(added[1].p.params.index2problems), nil)
			truthy(added[1].key:find("^hummer_bus_hub_planner%.terminal%."), added[1].key)
			-- no place read: the default
			eq(terminal.open(ctx), true)
			eq(added[2].p.x, terminal.X)
			eq(removed[1], added[1].key, "the first closed by its key")
			-- the menu: BHP's recipe in base's popover; a line opens its stop
			terminal.menuRecipe = function() end
			local ctx2 = { line = 701, k = 2, stopIndex = 3, stopNumber = 4, stopCount = 5 }
			eq(terminal.openMenu({ { text = "CW", ctx = ctx }, { text = "CCW", ctx = ctx2 } }, 0.4, 0.5), true)
			local menu = added[#added]
			eq(menu.p.recipe, terminal.menuRecipe)
			eq(#menu.p.params.items, 2)
			local rd = terminal.read()
			eq(rd.open, true) eq(rd.kind, "menu") eq(#rd.menu, 2) eq(rd.menu[2].stopNumber, 4)
			menu.p.params.items[2].pick()
			eq(removed[#removed], menu.key, "the menu closed")
			eq(added[#added].p.params.lineEntity, 701)
			eq(added[#added].p.x, 0.4) eq(added[#added].p.y, 0.5)
			eq(terminal.read().kind, "terminal")
			-- base's own close
			added[#added].p.onClose()
			eq(terminal.read().open, false)
			-- prune: the line in a built group stays, gone closes
			terminal.open(ctx)
			eq(terminal.prune({ state = { groups = { { built = "s", lines = { 700 } } } } }), false)
			eq(terminal.read().open, true)
			eq(terminal.prune({ state = { groups = { { built = nil, lines = { 700 } }, { built = "s", lines = { 9 } } } } }), true)
			eq(terminal.read().open, false)
			eq(terminal.prune(nil), false)
			-- plain values only
			terminal.open(ctx)
			local function plainOnly(t, path)
				for k, v in pairs(t) do
					local tv = type(v)
					truthy(tv ~= "function" and tv ~= "userdata" and tv ~= "thread", path .. "." .. tostring(k) .. " is " .. tv)
					if tv == "table" then plainOnly(v, path .. "." .. tostring(k)) end
				end
			end
			plainOnly(terminal.read(), "termPopover")
			eq(terminal.close("test"), true)
			eq(terminal.close("test"), false)
			-- no menu recipe: not opened, why
			terminal.menuRecipe = nil
			eq(select(2, terminal.openMenu({ { text = "x", ctx = ctx } })), "noMenu")
		end)
		-- addWindow failing, no window api
		local env2 = recipesEnv(40460)
		env2.windows = function() return { addWindow = function() error("bad window") end, removeWindow = function() end } end
		env2.popover = function() return "P" end
		withEnv(env2, function(logs)
			local ok, why = terminal.open({ line = 700, stopIndex = 0, stopNumber = 1 })
			eq(ok, false)
			truthy(why:find("^pcall:"), why)
			eq(terminal.read().open, false)
			truthy(#logs >= 1)
		end)
		env2.windows = function() return nil end
		withEnv(env2, function()
			eq(select(2, terminal.open({ line = 700 })), "noWindow")
		end)
		local env3 = recipesEnv(1)
		local tried = false
		env3.windows = function() tried = true end
		withEnv(env3, function()
			eq(select(2, terminal.open({ line = 700 })), "build")
			eq(tried, false, "nothing asked on another build")
		end)
	end)
end

------------------------------------------------------------------------
-- spec 11.28: one-way streets, lines turned round
------------------------------------------------------------------------
do
	local oneway = require(P .. "oneway.lua")
	local streets = { [1] = { dir = 0 }, [2] = { dir = 1 }, [3] = { dir = -1 }, [4] = { dir = 0 }, [5] = {} }

	test("spec 11.28 oneway.blockers: the legs' and the waypoints' streets that run one way, each once, sorted", function()
		local legs = { { w = { edges = { 1, 3, 2 } } }, { w = false }, { w = { edges = { 4, 2 } } } }
		eq(table.concat(oneway.blockers(legs, streets, nil), ","), "2,3")
		-- none on the legs: a waypoint's street alone is enough
		eq(table.concat(oneway.blockers({ { w = { edges = { 1, 4 } } } }, streets, { 4, 2 }), ","), "2")
		eq(#oneway.blockers({ { w = { edges = { 1, 4, 5 } } } }, streets, { 1 }), 0, "two-way and unknown streets only")
		-- a leg with no way (no road, the base game found none), pending:
		-- nothing from it
		eq(#oneway.blockers({ { w = false, source = "none" }, { source = "pending" } }, streets, {}), 0)
		-- a street not read (not in streetById): not counted
		eq(#oneway.blockers({ { w = { edges = { 99 } } } }, streets, { 98 }), 0)
		-- nil, empty, junk
		eq(#oneway.blockers(nil, nil, nil), 0)
		eq(#oneway.blockers({}, {}, {}), 0)
		eq(#oneway.blockers({ 1, "x", { w = "x" }, { w = { edges = "x" } } }, streets, "x"), 0)
		eq(#oneway.blockers({ { w = { edges = { 2 } } } }, userdata(), nil), 0)
		eq(#oneway.blockers(userdata(), streets, userdata()), 0)
	end)

	test("spec 11.28 oneway.turnedLegs: a leg the new order runs only the other way, to the stop before it", function()
		-- 1 -> 2 -> 3 -> 1 the other way round: 1 -> 3 -> 2 -> 1
		local t = oneway.turnedLegs({ 1, 2, 3 }, 3, { 1, 3, 2 })
		eq(t[1], 3, "1 -> 2 is 2 -> 1 now: the new stop 2 (index 3)")
		eq(t[2], 2, "2 -> 3 is 3 -> 2: the new 3 (index 2)")
		eq(t[3], 1, "3 -> 1 is 1 -> 3: the new 1")
		-- the same way round, another first stop: none
		eq(next(oneway.turnedLegs({ 1, 2, 3 }, 3, { 2, 3, 1 })), nil)
		-- an out-and-back 1, 2, 3, 2: every leg both ways; to a loop 1, 3, 2:
		-- 1 -> 2 and 2 -> 1 ran both ways, not turned; nor 2 -> 3 / 3 -> 2
		eq(next(oneway.turnedLegs({ 1, 2, 3, 2 }, 4, { 1, 3, 2 })), nil)
		-- a loop to an out-and-back: its legs both ways now, not turned
		eq(next(oneway.turnedLegs({ 1, 2, 3 }, 3, { 1, 2, 3, 2 })), nil)
		-- two stops (1 <-> 2): never turned
		eq(next(oneway.turnedLegs({ 1, 2 }, 2, { 2, 1 })), nil)
		-- a leg gone either way stays (no new stop takes it)
		local g = oneway.turnedLegs({ 1, 2, 3, 4 }, 4, { 1, 3, 2, 4 })
		eq(g[2], 2, "2 -> 3 turned to 3 -> 2")
		eq(g[1], nil, "1 -> 2: neither way now")
		eq(g[3], nil)
		-- a hole (a group not read), nil, short, junk
		eq(next(oneway.turnedLegs({ 1, nil, 3 }, 3, { 1, 3 })), nil)
		eq(next(oneway.turnedLegs(nil, 3, { 1, 2 })), nil)
		eq(next(oneway.turnedLegs({ 1 }, 1, { 1 })), nil)
		eq(next(oneway.turnedLegs({ 1, 2 }, nil, { 2, 1 })), nil)
		eq(next(oneway.turnedLegs({ 1, 2, 3 }, 3, userdata())), nil)
		-- the stops passed the other way
		eq(oneway.turnedStop(t, 1, 3), true)
		eq(oneway.turnedStop(g, 2, 4), true, "its leg out turned")
		eq(oneway.turnedStop(g, 3, 4), true, "its leg in turned")
		eq(oneway.turnedStop(g, 1, 4), false)
		eq(oneway.turnedStop(g, 4, 4), false)
		eq(oneway.turnedStop(nil, 1, 3), false)
		eq(oneway.turnedStop({}, nil, 3), false)
	end)

	test("spec 11.28 oneway.oppositeLane: the same street's lane back, by its ends, modes and offset", function()
		local BUS, TRAM, ET = 3, 5, 6
		-- as measured: 0, 3 walkways, 1 node 2 -> 1,
		-- 2 node 1 -> 2
		local two = {
			{ index = 0, from = 1, to = 2, modes = {}, offset = -6.65 },
			{ index = 1, from = 2, to = 1, modes = { [BUS] = true }, offset = -2 },
			{ index = 2, from = 1, to = 2, modes = { [BUS] = true }, offset = -2 },
			{ index = 3, from = 2, to = 1, modes = {}, offset = -6.65 },
		}
		eq(oneway.oppositeLane(two, 2, { BUS }), 1)
		eq(oneway.oppositeLane(two, 1, { BUS }), 2)
		-- one way: both lanes node 1 -> 2
		local one = { { index = 0, from = 1, to = 2, modes = { [BUS] = true }, offset = -2 },
			{ index = 1, from = 1, to = 2, modes = { [BUS] = true }, offset = 2 } }
		eq(oneway.oppositeLane(one, 0, { BUS }), nil)
		eq(oneway.oppositeLane(one, 1, { BUS }), nil)
		-- a wide street: the lane back with the nearest offset
		local wide = {
			{ index = 0, from = 2, to = 1, modes = { [BUS] = true }, offset = -2 },
			{ index = 1, from = 2, to = 1, modes = { [BUS] = true }, offset = -5.5 },
			{ index = 2, from = 1, to = 2, modes = { [BUS] = true }, offset = -2 },
			{ index = 3, from = 1, to = 2, modes = { [BUS] = true }, offset = -5.5 },
		}
		eq(oneway.oppositeLane(wide, 3, { BUS }), 1)
		eq(oneway.oppositeLane(wide, 2, { BUS }), 0)
		-- a tram: a lane with one of the tram modes
		local tram = {
			{ index = 0, from = 2, to = 1, modes = { [BUS] = true }, offset = -1 },
			{ index = 1, from = 1, to = 2, modes = { [TRAM] = true }, offset = -1 },
			{ index = 2, from = 2, to = 1, modes = { [ET] = true }, offset = -1 },
		}
		eq(oneway.oppositeLane(tram, 1, { TRAM, ET }), 2)
		eq(oneway.oppositeLane(tram, 1, { BUS }), 0)
		eq(oneway.oppositeLane(tram, 1, {}), nil, "no mode wanted")
		-- the lane not there, ends not read, nil, junk
		eq(oneway.oppositeLane(two, 9, { BUS }), nil)
		eq(oneway.oppositeLane({ { index = 0, modes = { [BUS] = true } }, { index = 1, from = 1, to = 2, modes = { [BUS] = true } } }, 0, { BUS }), nil)
		eq(oneway.oppositeLane(nil, 0, { BUS }), nil)
		eq(oneway.oppositeLane({ "x", { index = 1, from = 2, to = 1, modes = "x" } }, 1, { BUS }), nil)
		eq(oneway.oppositeLane(two, 2, nil), nil)
	end)

	test("spec 11.28 oneway.flipParam and reverseWaypoints: the last first, flipped where it can be, none dropped", function()
		eq(oneway.flipParam(0.3), 0.7)
		eq(oneway.flipParam(0), 1)
		eq(oneway.flipParam(1.2), 0)
		eq(oneway.flipParam(-1), 1)
		eq(oneway.flipParam(nil), 0.5)
		eq(oneway.flipParam(0 / 0), 0.5)
		local a, b, c = { t = 1 }, { t = 2 }, { t = 3 }
		local out = oneway.reverseWaypoints({ a, b, c }, function(w) if w == b then return nil end return { t = -w.t } end)
		eq(#out, 3)
		eq(out[1].t, -3)
		eq(out[2], b, "no lane back: as it was")
		eq(out[3].t, -1)
		local plain = oneway.reverseWaypoints({ a, b }, nil)
		eq(plain[1], b)
		eq(plain[2], a)
		eq(#oneway.reverseWaypoints(nil, nil), 0)
		eq(#oneway.reverseWaypoints({}, nil), 0)
		eq(#oneway.reverseWaypoints(userdata(), nil), 0)
	end)

	-- 2026-12-09 (a reorder makes the route anew, only the waypoints of a stop whose next stop changed go): what a
	-- rewrite does with each old stop's waypoints
	local function fateOf(og, ng, drop)
		local f = oneway.waypointFate(og, #og, ng, drop)
		local out = {}
		for j = 1, #og do out[j] = f[j] or "-" end
		return table.concat(out, ",")
	end
	test("2026-12-09 oneway.waypointFate: the same next stop keeps, another next stop drops, a turned leg moves", function()
		-- the same ring: all kept
		eq(fateOf({ 1, 2, 3 }, { 1, 2, 3 }), "keep,keep,keep")
		-- turned to start elsewhere (spec 11.26 11b): the same legs, all kept
		eq(fateOf({ 1, 2, 3, 4 }, { 3, 4, 1, 2 }), "keep,keep,keep,keep")
		-- 2 and 3 swapped in 1 -> 2 -> 3 -> 4: 1 goes to 3 now (drop), 2 -> 3
		-- is run the other way (move), 3 goes to 2 (drop), 4 -> 1 stays
		eq(fateOf({ 1, 2, 3, 4 }, { 1, 3, 2, 4 }), "drop,move,drop,keep")
		-- a stop put between: the stop before it drops, the rest keep
		eq(fateOf({ 1, 2, 3 }, { 1, 5, 2, 3 }), "drop,keep,keep")
		-- a stop taken off: the one before it drops, the one taken off too
		eq(fateOf({ 1, 2, 3 }, { 1, 3 }), "drop,drop,keep")
		-- the whole loop the other way (spec 11.28): every leg moves
		eq(fateOf({ 1, 2, 3 }, { 1, 3, 2 }), "move,move,move")
		-- an out-and-back as the game runs it (hub, A, B, A): unchanged
		eq(fateOf({ 1, 2, 3, 2 }, { 1, 2, 3, 2 }), "keep,keep,keep,keep")
		-- B dropped from the far end: A -> B and B -> A go, A -> hub stays
		eq(fateOf({ 1, 2, 3, 2 }, { 1, 2 }), "keep,drop,drop,keep")
	end)
	test("2026-12-09 oneway.waypointFate: the player's removed ones; nil, empty, holes", function()
		-- removed (the stop list's 通過点を削除) by station group, on every
		-- visit, over keep and move
		eq(fateOf({ 1, 2, 3 }, { 1, 2, 3 }, { ["2"] = true }), "keep,removed,keep")
		eq(fateOf({ 1, 2, 3 }, { 1, 3, 2 }, { ["1"] = true }), "removed,move,move")
		eq(fateOf({ 1, 2, 3, 2 }, { 1, 2, 3, 2 }, { ["2"] = true }), "keep,removed,keep,removed")
		-- a hole (a stop not read): its own drop, the one before it too (its
		-- next is not known)
		local f = oneway.waypointFate({ 1, nil, 3 }, 3, { 1, 2, 3 })
		eq(f[1], "drop")
		eq(f[2], "drop")
		eq(f[3], "keep")
		-- nothing old, nothing new, junk
		eq(next((oneway.waypointFate({}, 0, { 1 }))), nil)
		eq(next((oneway.waypointFate(nil, 3, { 1 }))), nil)
		eq(fateOf({ 1, 2 }, {}), "drop,drop")
		eq(fateOf({ 1, 2 }, nil), "drop,drop")
		-- matchStops alone: the same leg first, then by group
		local m = oneway.matchStops({ 1, 2, 3, 2 }, 4, { 1, 2, 5, 2 })
		eq(m[1], 1)
		eq(m[2], 2)
		eq(m[3], nil)
		eq(m[4], 4, "2 -> 1: the old second visit")
		eq(next(oneway.matchStops(nil, 0, { 1 })), nil)
		eq(next(oneway.matchStops({ 1 }, 1, {})), nil)
	end)
end

------------------------------------------------------------------------
-- 2026-12-09: the waypoints as marks on the lines tab's map, removed one
-- by one (the waypoints are also in the stop list, to be deleted there)
------------------------------------------------------------------------
test("2026-12-09 geometry.waypointAt: param 0, 0.5, 1 along the lane's own way; a lane node1 -> node0 counts from node1; junk", function()
	-- a street from (0, 0) (node 1) to (100, 50) (node 2)
	local function wp(param, from, to)
		return { param = param, x0 = 0, y0 = 0, x1 = 100, y1 = 50, node0 = 1, node1 = 2, from = from, to = to }
	end
	local function at(w)
		local x, y = geometry.waypointAt(w)
		return string.format("%.1f,%.1f", x, y)
	end
	eq(at(wp(0, 1, 2)), "0.0,0.0", "node0 -> node1: param 0 at node0")
	eq(at(wp(0.5, 1, 2)), "50.0,25.0")
	eq(at(wp(1, 1, 2)), "100.0,50.0")
	eq(at(wp(0, 2, 1)), "100.0,50.0", "node1 -> node0: param 0 at node1")
	eq(at(wp(0.25, 2, 1)), "75.0,37.5")
	eq(at(wp(1, 2, 1)), "0.0,0.0")
	-- only to read: to node0 is the way back too; neither: node0 -> node1
	eq(at(wp(0.25, nil, 1)), "75.0,37.5")
	eq(at(wp(0.25, nil, nil)), "25.0,12.5", "no lane read: from node0")
	eq(at(wp(0.25, 7, 8)), "25.0,12.5", "a lane of other nodes: from node0")
	-- kept at the ends
	eq(at(wp(-0.5, 1, 2)), "0.0,0.0")
	eq(at(wp(3, 1, 2)), "100.0,50.0")
	-- a closed street (node0 == node1): from node0
	local loop = wp(0.25, 1, 1)
	loop.node1 = 1
	eq(at(loop), "25.0,12.5")
	-- nil, junk, no ends, NaN, userdata
	local function none(w, why)
		local x, msg = geometry.waypointAt(w)
		eq(x, nil, why)
		truthy(type(msg) == "string", "why")
	end
	none(nil, "nil")
	none("x", "a string")
	none({}, "empty")
	none(newproxy(true), "userdata")
	none({ param = 0.5, x0 = 0, y0 = 0 }, "one end")
	none({ x0 = 0, y0 = 0, x1 = 1, y1 = 1 }, "no param")
	none({ param = 0 / 0, x0 = 0, y0 = 0, x1 = 1, y1 = 1 }, "NaN")
	none({ param = "0.5", x0 = 0, y0 = 0, x1 = 1, y1 = 1 }, "a text param")
end)

test("2026-12-09 plan.waypointKey: one waypoint's key; wpdelete now: no plan.dropWaypoint, a leftover wpDrop changes neither the status nor the changes", function()
	eq(plan.waypointKey(311, 20407, 2, 0.5), "311|20407:2:0.5000")
	eq(plan.waypointKey("311", 20407, 2, 1 / 3), "311|20407:2:0.3333")
	eq(plan.waypointKey(nil, 1, 2, 0.5), nil)
	eq(plan.waypointKey(311, nil, 2, 0.5), nil)
	eq(plan.waypointKey(311, 1, "2", 0.5), nil)
	eq(plan.waypointKey(311, 1, 2, 0 / 0), nil)
	eq(plan.waypointKeyStop("311|20407:2:0.5000"), "311")
	eq(plan.waypointKeyStop("311"), nil, "a stop's key")
	eq(plan.waypointKeyStop(nil), nil)
	eq(plan.waypointKeyStop({}), nil)
	-- the plan keeps no waypoint to take off (spec 11.48): the game's line
	-- is changed at once (model.dropWaypoint, build.editLine)
	eq(plan.dropWaypoint, nil)
	eq(plan.waypointDrops, nil)
	eq(plan.hasWaypointDrops, nil)
	local s = optionSample()
	local g1 = s.groups[1]
	g1.built = plan.signature(s, g1)
	g1.wpDrop = { [plan.waypointKey(311, 20407, 2, 0.5)] = true }
	eq(plan.status(s, g1), "built")
	eq(table.concat(plan.originDiff(s, g1) or {}, ","):find("waypoints", 1, true), nil)
end)

------------------------------------------------------------------------
-- spec 11.36: a group's route value (weights.lua) and
-- what it does to the plan's status
------------------------------------------------------------------------

test("spec 11.36 route: the value's form: weights.LEVELS, the text <mode>:<t>:<h>:<u> and back; nil, empty, junk, a cycle and a userdata", function()
	-- the levels' table, spec 5.7 2 (W1 0 1 2 4, W2 0 2 5 10, W3 0 30 60 120)
	local want = { turn = { 0, 1, 2, 4 }, homes = { 0, 2, 5, 10 }, hub = { 0, 30, 60, 120 } }
	for item, list in pairs(want) do
		for l = 0, 3 do
			eq(weights.LEVELS[l][item], list[l + 1], item .. " at " .. l)
			eq(weights.value({ mode = "bhp", [item] = l }, item), list[l + 1])
		end
	end
	eq(weights.LEVELS[4], nil, "four levels")
	eq(weights.value({}, "noise"), nil, "no such item")
	-- none chosen: Vanilla, each level 中
	eq(weights.encode(weights.default()), "vanilla:2:2:2")
	eq(weights.encode(nil), "vanilla:2:2:2")
	-- every value goes to its text and back
	local n = 0
	for _, mode in ipairs({ "vanilla", "bhp" }) do
		for t = 0, 3 do
			for h = 0, 3 do
				for u = 0, 3 do
					local text = weights.encode({ mode = mode, turn = t, homes = h, hub = u })
					eq(text, string.format("%s:%d:%d:%d", mode, t, h, u))
					local back = assert(weights.decode(text), text)
					eq(back.mode, mode)
					eq(back.turn, t)
					eq(back.homes, h)
					eq(back.hub, u)
					eq(weights.encode(back), text)
					n = n + 1
				end
			end
		end
	end
	eq(n, 128)
	-- a text that is not one exactly reads as none, not half
	for _, bad in ipairs({ "", "bhp", "bhp:1:2", "bhp:1:2:3:4", "bhp:1:2:3:0:0", "BHP:1:2:3", "auto:1:2:3", "bhp:4:0:0",
		"bhp:-1:2:3", "bhp:1.5:2:3", " bhp:1:2:3", "bhp:1:2:3 ", "bhp:a:2:3" }) do
		eq(weights.decode(bad), nil, "'" .. bad .. "'")
	end
	eq(weights.decode(nil), nil)
	eq(weights.decode(12), nil)
	eq(weights.decode({}), nil)
	eq(weights.decode(userdata()), nil)
	-- copy: a full value of its own; the parts that are none, the default's
	local r = { mode = "bhp", turn = 3, homes = 0, hub = 1 }
	local c = weights.copy(r)
	truthy(c ~= r, "a table of its own")
	eq(weights.encode(c), "bhp:3:0:1")
	eq(weights.encode(weights.copy({})), "vanilla:2:2:2", "empty")
	eq(weights.encode(weights.copy(userdata())), "vanilla:2:2:2", "a userdata")
	eq(weights.encode(weights.copy("bhp:3:3:3")), "vanilla:2:2:2", "a text is not read as a value")
	eq(weights.encode(weights.copy({ mode = userdata(), turn = 0 / 0, homes = 1.5, hub = "3" })), "vanilla:2:2:2",
		"a userdata mode, a NaN, a fraction and a text level")
	eq(weights.encode(weights.copy({ mode = "bhp", turn = 1 / 0, homes = -1, hub = 3 })), "bhp:2:2:3", "inf and -1")
	local loop = { mode = "bhp", turn = 0 }
	loop.self = loop
	loop.hub = loop
	eq(weights.encode(weights.copy(loop)), "bhp:0:2:2", "a cycle")
	eq(weights.equal(nil, { mode = "vanilla", turn = 2, homes = 2, hub = 2 }), true)
	eq(weights.equal({ mode = "bhp" }, { mode = "vanilla" }), false)
	-- apply: the parts named, or nothing at all when one is wrong
	eq(weights.encode(weights.apply(nil, { mode = "bhp" })), "bhp:2:2:2")
	eq(weights.encode(weights.apply(r, { turn = 0, hub = 3 })), "bhp:0:0:3", "two parts at once")
	eq(weights.encode(r), "bhp:3:0:1", "the value applied to is not changed")
	eq(weights.apply(r, { turn = 4 }), nil)
	eq(weights.apply(r, { turn = 0 / 0 }), nil)
	eq(weights.apply(r, { mode = "auto" }), nil)
	eq(weights.apply(r, { mode = "bhp", homes = 9 }), nil, "one part wrong: none taken")
	eq(weights.apply(r, { noise = 1 }), nil, "no such part")
	eq(weights.apply(r, {}), nil, "nothing to set")
	eq(weights.apply(r, nil), nil)
	eq(weights.apply(r, userdata()), nil)
end)

-- the parts of a group's origin, as model.readGroups makes it at open
local function originOf(s, g)
	local order = {}
	for _, st in ipairs(plan.groupStops(s, g.id)) do order[#order + 1] = st.id end
	g.order = order
	return { lines = { 11 }, kind = g.kind, mode = plan.mode(g), veh = g.veh, order = order,
		hub = plan.hubKey(s, g), route = plan.routeKey(g) }
end

test("spec 11.36 plan: the route makes a built group changed, the same way or not; undo back is built; opening is built (the plan)", function()
	local s = sample()
	local g = plan.group(s, 0)
	eq(plan.routeKey(g), "vanilla:2:2:2", "a fresh plan's group: none chosen yet")
	eq(plan.status(s, g), "new")
	truthy(plan.setRoute(s, 0, { mode = "bhp" }))
	eq(plan.status(s, g), "new", "a group with no lines is new whatever its route")
	truthy(plan.setRoute(s, 0, { mode = "vanilla" }))
	-- as read at open: built, nothing changed
	plan.markBuilt(s, { [0] = { lines = { 11 } } })
	g.origin = originOf(s, g)
	g.built = plan.signature(s, g)
	eq(g.routeBase, "vanilla:2:2:2")
	eq(plan.status(s, g), "built")
	eq(#plan.originDiff(s, g), 0)
	local sig = plan.signature(s, g)
	local h = plan.history()
	-- BHP: changed, though the way may come out the same
	truthy(plan.commit(h, s, "route", function(st) return plan.setRoute(st, 0, { mode = "bhp" }) end))
	g = plan.group(s, 0)
	eq(plan.status(s, g), "changed")
	eq(table.concat(plan.originDiff(s, g), ","), "route")
	eq(plan.signature(s, g), sig, "the route is outside the signature")
	eq(#plan.builtDiff(s, g), 0, "nor in the stops, kind, mode or toggle")
	eq(plan.routeBuilt(s, g), true, "the lines' stops and order are as built (as with waypoints removed)")
	-- a level only, BHP kept: changed too
	truthy(plan.commit(h, s, "route", function(st) return plan.setRoute(st, 0, { turn = 3 }) end))
	eq(plan.status(s, plan.group(s, 0)), "changed")
	-- Undo back to the value it was built with: built
	plan.undo(h, s)
	plan.undo(h, s)
	g = plan.group(s, 0)
	eq(plan.routeKey(g), "vanilla:2:2:2")
	eq(plan.status(s, g), "built")
	eq(#plan.originDiff(s, g), 0)
	-- a level changed while Vanilla: a change still (the value, not the way)
	truthy(plan.setRoute(s, 0, { homes = 0 }))
	eq(plan.status(s, g), "changed")
	-- set back by hand: built again
	truthy(plan.setRoute(s, 0, { homes = 2 }))
	eq(plan.status(s, g), "built")
	-- built with BHP: built; the changes stay against the open (spec 4.4)
	truthy(plan.setRoute(s, 0, { mode = "bhp", hub = 0 }))
	plan.markBuilt(s, { [0] = { lines = { 11 } } })
	eq(g.routeBase, "bhp:2:2:0")
	eq(plan.status(s, g), "built")
	eq(table.concat(plan.originDiff(s, g), ","), "route")
	-- back to Vanilla after that build: changed against the build
	truthy(plan.setRoute(s, 0, { mode = "vanilla" }))
	eq(plan.status(s, g), "changed")
	-- an origin from before the route, and a base none: read as Vanilla
	g.origin.route, g.routeBase = nil, nil
	eq(plan.status(s, g), "changed", "vanilla:2:2:0 is not the default")
	truthy(plan.setRoute(s, 0, { hub = 2 }))
	eq(plan.status(s, g), "built")
	eq(#plan.originDiff(s, g), 0)
	-- the same value again: no change, no step
	eq(plan.setRoute(s, 0, { hub = 2 }), false)
	eq(plan.commit(h, s, "route", function(st) return plan.setRoute(st, 0, { mode = "vanilla" }) end), false)
	-- nil, junk: nothing
	eq(plan.setRoute(s, 99, { mode = "bhp" }), false, "no group")
	eq(plan.setRoute(s, 0, nil), false)
	eq(plan.setRoute(s, 0, { turn = 7 }), false)
	eq(plan.setRoute(s, 0, userdata()), false)
	eq(plan.routeChanged(nil), false)
	eq(plan.routeChanged({}), false, "no lines")
	-- a group whose route is junk reads as the default
	g.route = { mode = userdata(), turn = "x" }
	eq(plan.routeKey(g), "vanilla:2:2:2")
	eq(plan.status(s, g), "built")
end)

test("spec 11.44 tram: a BHP bus group made tram keeps its values and is カスタム (11.51, the plan: its lines no tram lines, 標準 refused, read as BHP's with a fourth level); back to bus restores the values", function()
	local s = sample()
	local g = plan.group(s, 0)
	truthy(plan.setRoute(s, 0, { mode = "bhp", turn = 3, homes = 1, hub = 0 }))
	plan.markBuilt(s, { [0] = { lines = { 11 } } })
	eq(plan.status(s, g), "built")
	truthy(plan.setMode(s, 0, "tram"))
	eq(plan.routeKey(g), "bhp:3:1:0:0", "a tram group's lines are made by BHP's own way")
	eq(weights.encode(plan.route(g)), "bhp:3:1:0", "its own value is kept")
	eq(plan.setRoute(s, 0, { mode = "vanilla" }), false, "a bus group's lines made tram: no 標準 (11.51)")
	eq(plan.setRoute(s, 0, { mode = "vanilla", turn = 0 }), false, "refused whole")
	eq(g.tramMode, nil)
	eq(weights.encode(g.route), "bhp:3:1:0")
	truthy(plan.setMode(s, 0, "bus"))
	eq(plan.routeKey(g), "bhp:3:1:0", "back to bus: the values it had")
	eq(plan.status(s, g), "built")
	-- built as a tram: the route it is made by is Vanilla; a bus again, BHP: changed
	truthy(plan.setMode(s, 0, "tram"))
	plan.markBuilt(s, { [0] = { lines = { 11 } } })
	eq(g.routeBase, "bhp:3:1:0:0")
	eq(plan.status(s, g), "built")
	-- a bus again: changed by its kind; the route's levels are the same
	truthy(plan.setMode(s, 0, "bus"))
	eq(plan.status(s, g), "changed")
	eq(plan.routeChanged(g), false, "the levels the same: the kind's change only")
	eq(plan.setRoute(s, 0, { track = 2 }), false, "a bus group has no track row")
end)

test("spec 11.36 route: per group, the last choice for a new group, undo and redo (the plan)", function()
	-- none chosen: a fresh plan's group and a new one, Vanilla with 中
	local s = sample()
	eq(plan.routeKey(plan.group(s, 0)), "vanilla:2:2:2")
	plan.newGroupFrom(s, "n1")
	eq(plan.routeKey(plan.group(s, 1)), "vanilla:2:2:2")
	-- the window gives the last choice for the change (model.act)
	s.routeLast = { mode = "bhp", turn = 3, homes = 0, hub = 1 }
	plan.newGroupFrom(s, "n2")
	local g2 = plan.group(s, 2)
	eq(plan.routeKey(g2), "bhp:3:0:1", "a new group starts with the last choice")
	truthy(g2.route ~= s.routeLast, "its own value, not the last choice's table")
	-- per group: one changed, the others not
	truthy(plan.setRoute(s, 2, { turn = 0 }))
	eq(plan.routeKey(plan.group(s, 2)), "bhp:0:0:1")
	eq(plan.routeKey(plan.group(s, 1)), "vanilla:2:2:2")
	eq(weights.encode(s.routeLast), "bhp:3:0:1", "the last choice is the window's to set")
	-- the first group pruneEmpty makes when none is left takes it too
	local e = plan.fresh(8, 2, {}, {}, nil)
	e.routeLast = { mode = "bhp", turn = 1, homes = 1, hub = 1 }
	e.groups = {}
	plan.pruneEmpty(e)
	eq(plan.routeKey(e.groups[1]), "bhp:1:1:1")
	-- a last choice that is junk or a cycle: the default
	local loop = {}
	loop.self = loop
	for _, junk in ipairs({ loop, userdata(), "bhp:1:1:1", { mode = "boat", turn = 9 } }) do
		s.routeLast = junk
		eq(weights.encode(plan.newRoute(s)), "vanilla:2:2:2")
	end
	eq(weights.encode(plan.newRoute(nil)), "vanilla:2:2:2")
	-- Undo and Redo put the group's value back and forth
	s.routeLast = nil
	local h = plan.history()
	truthy(plan.commit(h, s, "route", function(st) return plan.setRoute(st, 1, { mode = "bhp" }) end))
	truthy(plan.commit(h, s, "route", function(st) return plan.setRoute(st, 1, { homes = 3 }) end))
	eq(plan.routeKey(plan.group(s, 1)), "bhp:2:3:2")
	plan.undo(h, s)
	eq(plan.routeKey(plan.group(s, 1)), "bhp:2:2:2")
	plan.undo(h, s)
	eq(plan.routeKey(plan.group(s, 1)), "vanilla:2:2:2")
	plan.redo(h, s)
	eq(plan.routeKey(plan.group(s, 1)), "bhp:2:2:2")
	plan.redo(h, s)
	eq(plan.routeKey(plan.group(s, 1)), "bhp:2:3:2")
end)

test("spec 11.36 route (proto): the route command changes the plan (no reads tag, so it never reads into REQ_KEY's reads); its levels 0..3, its modes vanilla and bhp; nil is no part", function()
	local c = proto.COMMANDS.route
	truthy(c, "no route command")
	eq(c.tag, "changes")
	eq(c.planner, true)
	local a = assert(proto.check("route", { group = 0, mode = "bhp", turn = 3, homes = 0, hub = 1 }))
	eq(a.mode, "bhp")
	eq(a.turn, 3)
	a = assert(proto.check("route", { group = 0, hub = 0 }))
	eq(a.hub, 0)
	eq(a.mode, nil)
	for _, bad in ipairs({ { group = 0, turn = 4 }, { group = 0, turn = -1 }, { group = 0, homes = 1.5 },
		{ group = 0, hub = "2" }, { group = 0, turn = 0 / 0 }, { group = 0, mode = "bus" }, { group = 0, mode = io.stdout },
		{ mode = "bhp" } }) do
		local ok, err = proto.check("route", bad)
		eq(ok, nil)
		truthy(type(err) == "string" and #err > 0, "a reason")
	end
	-- the answer carries the value after it and why not
	local out = proto.answer({ seq = 3, op = "route", changed = false, why = "tram",
		route = { mode = "bhp", turn = 1, homes = 2, hub = 3 } })
	eq(out.why, "tram")
	eq(out.route.hub, 3)
	eq(out.changed, false)
end)

-- spec 11.36 stage 3 (spec 5.7 1): the lane graph (lanes.lua) of what
-- game_read.readLanes read. Pure: the graph only; the reading and its
-- times are in run_game.lua
do
	local lanes = require(P .. "lanes.lua")
	local function lane(index, fe, fi, te, ti, extra)
		local l = { index = index, fromE = fe, fromI = fi, toE = te, toI = ti, length = 10, speed = 13.89,
			curve = 13.89, offset = -2, forward = true }
		for k, v in pairs(extra or {}) do l[k] = v end
		return l
	end

	test("spec 11.36 lanes: nil, empty, loop, userdata (the graph: no lane, a junk read, a ring of conns, a lane to its own node, numbers as keys)", function()
		-- nothing read, a junk read, a town of no lane: an empty graph
		for _, r in ipairs({ false, "x", {}, { entities = "x" }, { entities = {} },
			{ entities = { { entity = 5, kind = "street", lanes = {} } } } }) do
			local g = lanes.build(r)
			eq(#g.edges, 0)
			eq(g.nodes, 0)
			eq(next(g.out), nil)
		end
		eq(#lanes.build(nil).edges, 0)
		local s = lanes.summary(nil)
		eq(s.edges, 0); eq(s.nodes, 0); eq(s.streets, 0); eq(s.parts, 0)
		-- a ring: street 10's two lanes between the junctions 1 and 2 (one
		-- each way), junction 2's turn back to 10, and a lane from a node
		-- to itself; the ring walks, the graph is made once
		local r = { entities = {
			{ entity = 10, kind = "street", lanes = { lane(1, 1, 0, 2, 0), lane(2, 2, 1, 1, 1) } },
			{ entity = 2, kind = "node", lanes = { lane(0, 2, 0, 2, 1) } },
			{ entity = 1, kind = "node", lanes = { lane(0, 1, 1, 1, 0), lane(1, 1, 0, 1, 0) } },
		} }
		local g = lanes.build(r)
		eq(#g.edges, 5)
		eq(g.nodes, 4)
		eq(g.loops, 1, "the lane from a node to itself")
		eq(g.entities.street, 1); eq(g.entities.node, 2)
		-- the ring: from 1:0 along the lanes back to 1:0, by the out lists
		local start = lanes.nodeKey(1, 0)
		local at, steps = start, 0
		local path = { [lanes.nodeKey(1, 0)] = 1, [lanes.nodeKey(2, 0)] = 1, [lanes.nodeKey(2, 1)] = 1,
			[lanes.nodeKey(1, 1)] = 1 }
		repeat
			local nxt = nil
			for _, i in ipairs(g.out[at]) do
				if g.edges[i].to ~= at then nxt = g.edges[i].to end
			end
			truthy(path[nxt], "a step off the ring")
			at, steps = nxt, steps + 1
		until at == start or steps > 10
		eq(steps, 4, "the ring of conns")
		-- every key a number, the lane's own values kept
		for k in pairs(g.out) do eq(type(k), "number") end
		for k in pairs(g.into) do eq(type(k), "number") end
		local e1 = g.edges[1]
		eq(e1.entity, 10); eq(e1.index, 1); eq(e1.kind, "street")
		eq(e1.from, lanes.nodeKey(1, 0)); eq(e1.to, lanes.nodeKey(2, 0))
		eq(e1.length, 10); eq(e1.speed, 13.89); eq(e1.curve, 13.89); eq(e1.offset, -2); eq(e1.forward, true)
		local en, ix = lanes.nodeOf(e1.to)
		eq(en, 2); eq(ix, 0)
		-- a userdata or a junk value is no node: the lane is left out
		-- (bad), never keyed by it; a NaN, a text or a userdata value is nil
		local u = newproxy and newproxy(true) or {}
		eq(lanes.nodeKey(u, 0), nil)
		eq(lanes.nodeKey(1, u), nil)
		eq(lanes.nodeKey(1.5, 0), nil)
		eq(lanes.nodeKey(-1, 0), nil)
		eq(lanes.nodeKey(1, lanes.INDEX_SPAN), nil)
		eq(lanes.nodeKey(0 / 0, 0), nil)
		local loopT = {}
		loopT.self = loopT
		local g2 = lanes.build({ entities = {
			{ entity = 20, kind = "street", lanes = { lane(0, u, 0, 2, 0), lane(1, 1, 0, 2, 0, { length = 0 / 0,
				speed = "fast", curve = u, offset = loopT }), loopT, "x", lane(u, 1, 0, 2, 0) } },
			{ entity = 20, kind = "street", lanes = { lane(5, 3, 0, 4, 0) } },
			{ entity = u, kind = "street", lanes = { lane(0, 5, 0, 6, 0) } },
			{ entity = 21, kind = "tree", lanes = { lane(0, 5, 0, 6, 0) } },
			loopT,
		} })
		eq(#g2.edges, 1, "the one lane that reads")
		eq(g2.bad, 4)
		local e = g2.edges[1]
		eq(e.length, nil); eq(e.speed, nil); eq(e.curve, nil); eq(e.offset, nil)
		eq(g2.entities.street, 1, "an entity read twice is taken once")
		for k in pairs(g2.out) do eq(type(k), "number") end
		local s2 = lanes.summary(g2)
		eq(s2.edges, 1); eq(s2.nodes, 2); eq(s2.bad, 4)
	end)
end

-- spec 11.36 stage 4 (spec 5.7 2・3): the costs of the lanes and the
-- search on the lane graph (lanes.costs, lanes.homes, lanes.search). Pure:
-- nothing calls them yet (stage 6)
do
	local lanes = require(P .. "lanes.lua")
	local roads = require(P .. "roads.lua")
	-- a lane from node (fe, 0) to (te, 0)
	local function L(index, fe, te, length, speed, extra)
		local l = { index = index, fromE = fe, fromI = 0, toE = te, toI = 0, length = length, speed = speed,
			curve = speed, offset = 2 }
		for k, v in pairs(extra or {}) do l[k] = v end
		return l
	end
	local function E(entity, kind, list) return { entity = entity, kind = kind, lanes = list } end
	local function K(e, i) return lanes.nodeKey(e, i or 0) end
	local function R(turn, homes) return { mode = "bhp", turn = turn or 0, homes = homes or 0, hub = 0 } end
	local function way(res)
		local out = {}
		for _, e in ipairs(res and res.edges or {}) do out[#out + 1] = tostring(e.id) end
		return table.concat(out, ",")
	end
	local function finiteNum(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end

	test("roads: the heap handed out gives the nodes cheapest first (lanes' search uses it)", function()
		local h = {}
		for _, d in ipairs({ 5, 1, 4, 1.5, 3, 0, 2 }) do roads.heapPush(h, d, "n" .. d) end
		local got = {}
		while #h > 0 do got[#got + 1] = roads.heapPop(h)[1] end
		eq(table.concat(got, ","), "0,1,1.5,2,3,4,5")
	end)

	-- the speed e2e's pair 2: a slow street of 600 m at 8.33 m/s
	-- (entity 1) and a fast way of 1140 m at 22.22 m/s (2, 3) from A to B
	local A, B, C = 1000, 1001, 1002
	local speedG = lanes.build({ entities = {
		E(1, "street", { L(0, A, B, 600, 8.33) }),
		E(2, "street", { L(0, A, C, 570, 22.22) }),
		E(3, "street", { L(0, C, B, 570, 22.22) }),
	} })
	local speedStreets = { { id = 1, node0 = A, node1 = B }, { id = 2, node0 = C, node1 = A }, { id = 3, node0 = C, node1 = B } }

	test("spec 11.36 cost: time (the fast way when every level is 無視; the short one under a slow bus; no cap with no consist)", function()
		local c = lanes.costs(speedG, { route = R(), streets = speedStreets })
		local res = lanes.search(speedG, c, K(A), K(B))
		eq(way(res), "2,3", "the fast way")
		near(res.cost.time, 1140 / 22.22, 1e-6)
		near(res.cost.total, 1140 / 22.22, 1e-6)
		eq(res.cost.turn, 0); eq(res.cost.homes, 0); eq(res.cost.hub, 0)
		eq(res.edges[1].dir, -1, "2 is driven node1 -> node0")
		eq(res.edges[2].dir, 1, "3 node0 -> node1")
		eq(#res.lanes, 2)
		eq(res.lanes[1].entity, 2); eq(res.lanes[1].index, 0); eq(res.lanes[1].kind, "street")
		eq(res.from, K(A)); eq(res.to, K(B))
		-- a bus of 8.33 m/s (or slower): the short way
		for _, v in ipairs({ 8.33, 6 }) do
			local cs = lanes.costs(speedG, { route = R(), maxSpeed = v })
			eq(way(lanes.search(speedG, cs, K(A), K(B))), "1", "max " .. v)
		end
		-- a bus faster than both: as no cap; the list of consists empty: no cap
		eq(way(lanes.search(speedG, lanes.costs(speedG, { route = R(), maxSpeed = 30 }), K(A), K(B))), "2,3")
		eq(way(lanes.search(speedG, lanes.costs(speedG, { route = R(), maxSpeed = nil }), K(A), K(B))), "2,3")
		-- the curve's limit counts as the speed limit does
		local curved = lanes.build({ entities = {
			E(1, "street", { L(0, A, B, 600, 8.33) }),
			E(2, "street", { L(0, A, C, 570, 22.22, { curve = 5 }) }),
			E(3, "street", { L(0, C, B, 570, 22.22) }),
		} })
		eq(way(lanes.search(curved, lanes.costs(curved, { route = R() }), K(A), K(B))), "1")
	end)

	test("spec 11.36 cost: time (a stop with platforms on both sides: the cheaper is arrived at; a leg leaves from any of its start's)", function()
		-- B's other platform (B, 1) only by a long lane
		local g = lanes.build({ entities = {
			E(1, "street", { L(0, A, B, 100, 10) }),
			E(4, "street", { { index = 0, fromE = A, fromI = 0, toE = B, toI = 1, length = 900, speed = 10 } }),
			E(5, "street", { { index = 0, fromE = A, fromI = 1, toE = B, toI = 1, length = 50, speed = 10 } }),
		} })
		local c = lanes.costs(g, { route = R() })
		local res = lanes.search(g, c, K(A), { K(B, 0), K(B, 1) })
		eq(res.to, K(B, 0)); eq(way(res), "1")
		-- from either platform of A: A's second is nearer to B's second
		res = lanes.search(g, c, { K(A, 0), { entity = A, index = 1 } }, { K(B, 0), K(B, 1) })
		eq(res.from, K(A, 1)); eq(res.to, K(B, 1)); eq(way(res), "5")
		-- no way: nil
		eq(lanes.search(g, c, K(B), K(A)), nil)
	end)

	test("spec 11.36 cost: guards (speed 0, nil, NaN; length that does not read; junk route, bus and residents; nothing divided by 0)", function()
		local nan = 0 / 0
		local g = lanes.build({ entities = {
			E(1, "street", {
				L(0, 1, 2, 100, 0, { curve = 0 }),
				L(1, 2, 3, 100, nil, { curve = nil }),
				L(2, 3, 4, 100, nan, { curve = nan }),
				L(3, 4, 5, 100, 0, { curve = 10 }),
				L(4, 5, 6, 100, nan, { curve = 20 }),
				L(5, 6, 7, 100, math.huge, { curve = math.huge }),
				L(6, 7, 8, 100, -5, { curve = nil }),
			}),
			E(2, "street", { L(0, 1, 8, nil, 10), L(1, 1, 8, nan, 10), L(2, 1, 8, -1, 10), L(3, 1, 8, math.huge, 10) }),
			E(3, "node", { L(0, 8, 9, 10, 0, { curve = nan }) }),
			E(4, "street", { L(0, 9, 10, 50, nan) }),
		} })
		for _, opts in ipairs({
			{ route = R(3, 3), maxSpeed = 0, homes = { [1] = nan, [4] = 300 } },
			{ route = R(3, 3), maxSpeed = nan, homes = { [1] = -5, [4] = math.huge } },
			{ route = "x", maxSpeed = -1, homes = "x" },
			{ route = { mode = "bhp", turn = 99, homes = nan }, maxSpeed = math.huge },
			{},
		}) do
			local c = lanes.costs(g, opts)
			eq(c.noLength, 4, "the four lanes of no length are left out")
			for i = 1, #g.edges do
				if c.total[i] ~= nil then
					truthy(finiteNum(c.total[i]) and c.total[i] >= 0, "lane " .. i .. ": " .. tostring(c.total[i]))
					truthy(finiteNum(c.time[i]) and finiteNum(c.turn[i]) and finiteNum(c.homes[i]))
				end
			end
			local res = lanes.search(g, c, K(1), K(10))
			truthy(res, "the way through the lanes that read")
			truthy(finiteNum(res.cost.total))
			eq(#res.lanes, 9, "not the lanes of entity 2")
		end
		local c = lanes.costs(g, {})
		near(c.time[1], 100 / lanes.FALLBACK_SPEED, 1e-9, "0 and 0: 50 km/h")
		near(c.time[2], 100 / lanes.FALLBACK_SPEED, 1e-9, "nil and nil")
		near(c.time[3], 100 / lanes.FALLBACK_SPEED, 1e-9, "NaN and NaN")
		near(c.time[4], 100 / 10, 1e-9, "the limit that reads")
		near(c.time[5], 100 / 20, 1e-9)
		near(c.time[6], 100 / lanes.FALLBACK_SPEED, 1e-9, "infinite: as not read")
		near(c.time[7], 100 / lanes.FALLBACK_SPEED, 1e-9, "below 0: as not read")
		-- the pieces one by one
		eq(lanes.speedOf(nil), lanes.FALLBACK_SPEED)
		eq(lanes.speedOf({ speed = 20, curve = 15 }, 0), 15)
		eq(lanes.speedOf({ speed = 20, curve = 15 }, nan), 15)
		eq(lanes.speedOf({ speed = 20, curve = 15 }, 8), 8)
		eq(lanes.turnLoss(0, 5), 0); eq(lanes.turnLoss(nan, 5), 0); eq(lanes.turnLoss(10, nan), 0)
		eq(lanes.turnLoss(10, 5, 0), lanes.turnLoss(10, 5, lanes.ACCEL), "a of 0 is the default a")
		eq(lanes.turnLoss(10, -5), 0, "vc below 0 does not read")
		-- nothing, junk and userdata in
		local u = newproxy and newproxy(true) or nil
		for _, gj in ipairs({ nil, "x", {}, { edges = "x" } }) do
			local cj = lanes.costs(gj, { route = R(3, 3) })
			eq(cj.noLength, 0)
			eq(lanes.search(gj, cj, K(1), K(2)), nil)
		end
		local c0 = lanes.costs(g, {})
		eq(lanes.search(g, c0, nil, K(10)), nil)
		eq(lanes.search(g, c0, K(1), {}), nil)
		eq(lanes.search(g, c0, "x", K(10)), nil)
		eq(lanes.search(g, c0, nan, K(10)), nil)
		if u then eq(lanes.search(g, c0, u, K(10)), nil); eq(lanes.search(g, c0, { u }, K(10)), nil) end
		-- the game's NodeId: userdata with entity and index; keyed by number
		if newproxy then
			local function nodeId(e, i)
				local p = newproxy(true)
				getmetatable(p).__index = { entity = e, index = i }
				return p
			end
			local r = lanes.search(g, c0, { nodeId(1, 0) }, nodeId(10, 0))
			truthy(r, "a userdata NodeId reads")
			eq(r.from, K(1)); eq(r.to, K(10)); eq(type(r.to), "number")
			eq(lanes.keyOf(nodeId(1, 0)), lanes.keyOf(nodeId(1, 0)), "two reads of one node: one key")
			eq(lanes.keyOf(nodeId("x", 0)), nil)
			local bad = newproxy(true)
			getmetatable(bad).__index = function() error("no field") end
			eq(lanes.keyOf(bad), nil, "a NodeId that throws")
		end
		eq(lanes.costs(g, {}).noSpeed, 7, "the lanes driven at 50 km/h for want of a limit (5 of 1, the corner, 4)")
		eq(lanes.search(g, nil, K(1), K(10)), nil, "no costs: no lane to drive")
		-- both ends one stop: no lane, cost 0
		local same = lanes.search(g, c0, { K(1), K(2) }, K(2))
		eq(#same.lanes, 0); eq(same.cost.total, 0); eq(same.to, K(2))
		-- a ring of lanes and a lane to its own node: the search ends
		local ring = lanes.build({ entities = { E(1, "street", {
			L(0, 1, 2, 10, 10), L(1, 2, 3, 10, 10), L(2, 3, 1, 10, 10), L(3, 2, 2, 0, 10) }) } })
		local cr = lanes.costs(ring, {})
		eq(lanes.search(ring, cr, K(1), K(99)), nil)
		eq(#lanes.search(ring, cr, K(1), K(3)).lanes, 2)
		-- the homes: junk in, {} out
		for _, j in ipairs({ { nil, nil }, { "x", "x" }, { {}, {} }, { { { id = nan, x0 = 0, y0 = 0, x1 = 1, y1 = 0 } },
			{ { use = "R", cap = 10, x = 0, y = 0 } } }, { { { id = 1, x0 = nan, y0 = 0, x1 = 1, y1 = 0 } },
			{ { use = "R", cap = 10, x = 0, y = 0 }, { use = "R", cap = 10, x = nan, y = 0 }, "x" } } }) do
			eq(next((lanes.homes(j[1], j[2]))), nil)
		end
	end)

	test("spec 11.36 cost: corners (a short way of 4 corners and a longer one of none: 無視 the short, 強 the straight; v <= vc adds 0)", function()
		-- S -11- -j21- -12- -j22- -13- -j23- -14- -j24- -15- T: 500 m of
		-- street at 13.89 m/s and 4 corners of 10 m at 5 m/s; 31: 700 m
		local S, T = 2000, 2009
		local ents, n = {}, S
		for k = 1, 5 do
			ents[#ents + 1] = E(10 + k, "street", { L(0, n, n + 1, 100, 13.89) })
			n = n + 1
			if k < 5 then
				ents[#ents + 1] = E(20 + k, "node", { L(0, n, n + 1, 10, 5) })
				n = n + 1
			end
		end
		eq(n, T)
		ents[#ents + 1] = E(31, "street", { L(0, S, T, 700, 13.89) })
		local g = lanes.build({ entities = ents })
		local c0 = lanes.costs(g, { route = R(0) })
		local res = lanes.search(g, c0, K(S), K(T))
		eq(way(res), "11,12,13,14,15", "無視: the short way")
		near(res.cost.time, 500 / 13.89 + 8, 1e-6)
		eq(res.cost.turn, 0)
		local c3 = lanes.costs(g, { route = R(3) })
		res = lanes.search(g, c3, K(S), K(T))
		eq(way(res), "31", "強: the way of no corner")
		-- a corner's cost: W1 (強 4) x (v - vc)^2 / (a v)
		local loss = (13.89 - 5) ^ 2 / (1 * 13.89)
		local j = nil
		for i, e in ipairs(g.edges) do if e.entity == 21 then j = i end end
		near(c3.turn[j], 4 * loss, 1e-9)
		near(lanes.costs(g, { route = R(1) }).turn[j], loss, 1e-9, "弱 1")
		near(lanes.costs(g, { route = R(2) }).turn[j], 2 * loss, 1e-9, "中 2")
		-- a bus no faster than the corner: v <= vc adds 0
		eq(lanes.costs(g, { route = R(3), maxSpeed = 5 }).turn[j], 0)
		eq(lanes.costs(g, { route = R(3), maxSpeed = 4 }).turn[j], 0)
		-- a straight lane through a junction, as fast as the streets: 0
		local straight = lanes.build({ entities = {
			E(1, "street", { L(0, 1, 2, 100, 13.89) }),
			E(2, "node", { L(0, 2, 3, 10, 20) }),
			E(3, "street", { L(0, 3, 4, 100, 13.89) }),
		} })
		eq(lanes.costs(straight, { route = R(3) }).turn[2], 0)
		-- v is the slowest street lane at either end (more than one each)
		local fork = lanes.build({ entities = {
			E(1, "street", { L(0, 1, 2, 100, 20) }),
			E(4, "street", { L(0, 5, 2, 100, 10) }),
			E(2, "node", { L(0, 2, 3, 10, 5) }),
			E(3, "street", { L(0, 3, 4, 100, 20) }),
		} })
		near(lanes.costs(fork, { route = R(1) }).turn[3], (10 - 5) ^ 2 / 10, 1e-9)
		-- vc is the corner's slower limit (its curve's here)
		local curveG = lanes.build({ entities = {
			E(1, "street", { L(0, 1, 2, 100, 13.89) }),
			E(2, "node", { L(0, 2, 3, 10, 20, { curve = 5 }) }),
			E(3, "street", { L(0, 3, 4, 100, 13.89) }),
		} })
		near(lanes.costs(curveG, { route = R(1) }).turn[2], loss, 1e-9)
		-- a station's slow lane at its end is no street: v stays the street's
		local inStation = lanes.build({ entities = {
			E(1, "street", { L(0, 1, 2, 100, 13.89) }),
			E(2, "node", { L(0, 2, 3, 10, 5) }),
			E(3, "station", { L(0, 3, 4, 20, 4) }),
		} })
		near(lanes.costs(inStation, { route = R(1) }).turn[2], loss, 1e-9)
		-- a junction lane with no street at its ends: 0
		local lone = lanes.build({ entities = { E(2, "node", { L(0, 2, 3, 10, 5) }) } })
		eq(lanes.costs(lone, { route = R(3) }).turn[1], 0)
	end)

	test("spec 11.36 cost: homes (the street of many residents and one of few: 無視 the short, 強 the few; a street cut in two costs the same; the people, not the buildings)", function()
		-- 41: A -> B 300 m; 42 + 43: A -> C -> B 400 m
		local A2, B2, C2 = 5000, 5001, 5002
		local g = lanes.build({ entities = {
			E(41, "street", { L(0, A2, B2, 300, 13.89, { offset = 2 }), L(1, B2, A2, 300, 13.89, { offset = -2 }) }),
			E(42, "street", { L(0, A2, C2, 200, 13.89) }),
			E(43, "street", { L(0, C2, B2, 200, 13.89) }),
		} })
		local streets = {
			{ id = 41, node0 = A2, node1 = B2, x0 = 0, y0 = 0, x1 = 300, y1 = 0 },
			{ id = 42, node0 = A2, node1 = C2, x0 = 0, y0 = 500, x1 = 0, y1 = 700 },
			{ id = 43, node0 = C2, node1 = B2, x0 = 1000, y0 = 0, x1 = 1100, y1 = 0 },
			{ id = 44, x0 = 0, y0 = 60, x1 = 300, y1 = 60, road = false },
		}
		local buildings = {}
		for k = 1, 10 do buildings[#buildings + 1] = { use = "R", cap = 120, people = 100, x = k * 25, y = 20 } end
		buildings[#buildings + 1] = { use = "R", cap = 10, x = 1050, y = 10 }   -- residents not read: its capacity
		buildings[#buildings + 1] = { use = "C", cap = 500, x = 150, y = 5 }    -- no home
		buildings[#buildings + 1] = { use = "R", cap = 99, people = 99, x = 150, y = 61 } -- 61 m off 41, by the footpath
		buildings[#buildings + 1] = { use = "R", cap = 50, people = 50, x = 2000, y = 2000 } -- no street near
		local homes = lanes.homes(streets, buildings)
		eq(homes[41], 1000); eq(homes[43], 10); eq(homes[42], nil); eq(homes[44], nil)
		local res = lanes.search(g, lanes.costs(g, { route = R(0, 0), homes = homes }), K(A2), K(B2))
		eq(way(res), "41", "無視: the short way")
		eq(res.cost.homes, 0)
		local c3 = lanes.costs(g, { route = R(0, 3), homes = homes })
		res = lanes.search(g, c3, K(A2), K(B2))
		eq(way(res), "42,43", "強: the street of few residents")
		near(res.cost.homes, 10 * 10 / 100, 1e-9)
		-- a whole drive along 41 either way is W2 x residents / 100 (the
		-- two ways' lanes are two lines, not halves of one)
		near(c3.homes[1], 10 * 1000 / 100, 1e-9)
		near(lanes.costs(g, { route = R(0, 1), homes = homes }).homes[1], 2 * 1000 / 100, 1e-9, "弱 2")
		near(lanes.costs(g, { route = R(0, 2), homes = homes }).homes[1], 5 * 1000 / 100, 1e-9, "中 5")
		local _, stats = lanes.homes(streets, buildings)
		eq(stats.placed, 11); eq(stats.missed, 2, "the one by the footpath only and the one far off")
		near(c3.homes[2], 10 * 1000 / 100, 1e-9)
		-- a home between two streets counts on the nearer only (a tie: the first)
		local two = lanes.homes({ { id = 1, x0 = 0, y0 = 0, x1 = 100, y1 = 0 }, { id = 2, x0 = 0, y0 = 40, x1 = 100, y1 = 40 } },
			{ { use = "R", people = 7, x = 50, y = 10 }, { use = "R", people = 5, x = 50, y = 20 } })
		eq(two[1], 12); eq(two[2], nil)
		-- the same street cut in two at a junction: the same cost
		local whole = { { id = 41, node0 = A2, node1 = B2, x0 = 0, y0 = 0, x1 = 300, y1 = 0 } }
		local cut = { { id = 45, x0 = 0, y0 = 0, x1 = 140, y1 = 0 }, { id = 46, x0 = 140, y0 = 0, x1 = 300, y1 = 0 } }
		local gWhole = lanes.build({ entities = { E(41, "street", { L(0, A2, B2, 300, 13.89) }) } })
		local J = 5003
		local gCut = lanes.build({ entities = {
			E(45, "street", { L(0, A2, J, 140, 13.89) }),
			E(9, "node", { L(0, J, J + 1, 0, 13.89) }),
			E(46, "street", { L(0, J + 1, B2, 160, 13.89) }),
		} })
		local hw = lanes.homes(whole, buildings)
		local hc = lanes.homes(cut, buildings)
		eq(hc[45] + hc[46], hw[41])
		local rw = lanes.search(gWhole, lanes.costs(gWhole, { route = R(0, 3), homes = hw }), K(A2), K(B2))
		local rc = lanes.search(gCut, lanes.costs(gCut, { route = R(0, 3), homes = hc }), K(A2), K(B2))
		near(rc.cost.homes, rw.cost.homes, 1e-9)
		-- a lane cut at a stop (one line, two pieces): each its share
		local S2 = 5010
		local gStop = lanes.build({ entities = { E(41, "street", { L(0, A2, S2, 100, 13.89), L(1, S2, B2, 200, 13.89) }) } })
		local cs = lanes.costs(gStop, { route = R(0, 3), homes = { [41] = 300 } })
		near(cs.homes[1], 10 * 3 / 3, 1e-9)
		near(cs.homes[2], 10 * 3 * 2 / 3, 1e-9)
		near(lanes.search(gStop, cs, K(A2), K(B2)).cost.homes, 10 * 3, 1e-9)
		-- the same people in one building or in three: the same
		local one = lanes.homes(whole, { { use = "R", people = 300, x = 100, y = 10 } })
		local three = lanes.homes(whole, { { use = "R", people = 100, x = 50, y = 10 },
			{ use = "R", people = 100, x = 150, y = 10 }, { use = "R", people = 100, x = 250, y = 10 } })
		eq(one[41], 300); eq(three[41], 300)
		-- the junction's lane has no homes cost; nor has a station's
		local gj = lanes.build({ entities = { E(41, "node", { L(0, 1, 2, 10, 5) }), E(47, "station", { L(0, 2, 3, 10, 5) }) } })
		local cj = lanes.costs(gj, { route = R(0, 3), homes = { [41] = 1000, [47] = 1000 } })
		eq(cj.homes[1], 0); eq(cj.homes[2], 0)
	end)
end

-- spec 11.36 stage 5 (spec 5.7 4): the hub (lanes.hub, lanes.hubCosts,
-- lanes.hubLegs) and the walk from one place to many (lanes.searchAll).
-- Pure: nothing calls them yet (stage 6). The hub is an e2e's
-- modular_terminal as measured (data/i1-stationtn.json, i1-conn.json,
-- i1-hub.json): station 6022 (4 rows one way, platforms 0..3 at 6022:3,
-- :10, :72, :77), the part 31567 (the mouths to the rows and the loop round
-- the rim), the mouths' streets 30088 (-x, nodes 27789 / 31580) and 30089
-- (+x, 30532 / 31339)
do
	local lanes = require(P .. "lanes.lua")
	local weights = require(P .. "weights.lua")
	local measured = dofile(root .. "/tests/hubterminal.lua")
	local STATION, PART = measured.STATION, measured.PART
	-- the station's lanes run at 5.56 m/s [計測]; the part's speed was not
	-- read: the same here
	local SLOW, ROAD = 5.5555558204651, 13.89
	-- the hub's entities moved by off (a second terminal of the same shape)
	local function shift(e, off) return (e == 6022 or e == 31567 or e == 31580 or e == 31339
		or e == 27789 or e == 30532) and e + off or e end
	local function lanesOf(list, off, speed)
		local out = {}
		for _, l in ipairs(list) do
			out[#out + 1] = { index = l[1], fromE = shift(l[2], off), fromI = l[3], toE = shift(l[4], off), toI = l[5],
				length = l[6], speed = speed, curve = speed, offset = 0 }
		end
		return out
	end
	local function hubEntities(off)
		return {
			{ entity = 6022 + off, kind = "station", lanes = lanesOf(STATION, off, SLOW) },
			{ entity = 31567 + off, kind = "part", lanes = lanesOf(PART, off, SLOW) },
			{ entity = 30088 + off, kind = "street", lanes = lanesOf({ { 1, 27789, 6, 31580, 2, 8.9 },
				{ 2, 31580, 3, 27789, 7, 8.9 } }, off, ROAD) },
			{ entity = 30089 + off, kind = "street", lanes = lanesOf({ { 1, 30532, 3, 31339, 2, 13.7 },
				{ 2, 31339, 3, 30532, 0, 13.7 } }, off, ROAD) },
		}
	end
	local function K(e, i) return lanes.nodeKey(e, i or 0) end
	local PLATFORMS = { K(6022, 3), K(6022, 10), K(6022, 72), K(6022, 77) }
	local function platformsOf(off)
		return { { terminal = 0, node = K(6022 + off, 3) }, { terminal = 1, node = K(6022 + off, 10) },
			{ terminal = 2, node = K(6022 + off, 72) }, { terminal = 3, node = K(6022 + off, 77) } }
	end
	local function street(e, fe, fi, te, ti, length)
		return { entity = e, kind = "street", lanes = { { index = 0, fromE = fe, fromI = fi, toE = te, toI = ti,
			length = length, speed = ROAD, curve = ROAD, offset = 2 } } }
	end
	-- the town round it: stops A and B east of the hub (A -> the +x mouth,
	-- the +x mouth -> B, 100 m each), the bypass 905: a one-way street of
	-- 700 m from A to the -x mouth (no way back east but through the hub),
	-- and stop C west of it (the -x mouth -> C, 100 m)
	local A, B, C = K(9001), K(9002), K(9004)
	local function town(extra)
		local ents = hubEntities(0)
		ents[#ents + 1] = street(901, 9001, 0, 30532, 3, 100)
		ents[#ents + 1] = street(902, 30532, 0, 9002, 0, 100)
		ents[#ents + 1] = street(905, 9001, 0, 27789, 20, 700)
		ents[#ents + 1] = street(904, 27789, 21, 9004, 0, 100)
		-- the junction at the -x mouth: the bypass into the hub or on to
		-- C, and out of the hub to C
		ents[#ents + 1] = { entity = 27789, kind = "node", lanes = {
			{ index = 0, fromE = 27789, fromI = 20, toE = 27789, toI = 6, length = 5, speed = ROAD, curve = ROAD },
			{ index = 1, fromE = 27789, fromI = 20, toE = 27789, toI = 21, length = 5, speed = ROAD, curve = ROAD },
			{ index = 2, fromE = 27789, fromI = 7, toE = 27789, toI = 21, length = 5, speed = ROAD, curve = ROAD } } }
		for _, e in ipairs(extra or {}) do ents[#ents + 1] = e end
		return lanes.build({ entities = ents })
	end
	local function R(hub) return { mode = "bhp", turn = 0, homes = 0, hub = hub } end
	local function laneSet(g, set)
		local out = {}
		for i in pairs(set) do
			local e = g.edges[i]
			out[#out + 1] = e.entity .. ":" .. e.index
		end
		table.sort(out, function(a, b)
			local ea, ia = a:match("(%d+):(%d+)")
			local eb, ib = b:match("(%d+):(%d+)")
			if ea ~= eb then return tonumber(ea) < tonumber(eb) end
			return tonumber(ia) < tonumber(ib)
		end)
		return table.concat(out, ",")
	end
	local function partLanes(res)
		local out = {}
		for _, l in ipairs(res and res.lanes or {}) do
			if l.entity == 31567 then out[#out + 1] = tostring(l.index) end
		end
		return table.concat(out, ",")
	end
	local function streets(res)
		local out = {}
		for _, e in ipairs(res and res.edges or {}) do out[#out + 1] = tostring(e.id) end
		return table.concat(out, ",")
	end

	test("spec 11.36 hub: loop (the measured terminal: its inside, 2 mouths each way, the loop's lanes and where a way enters them)", function()
		local g = town()
		local info = lanes.hub(g, { terminal = true, stations = 6022, platforms = platformsOf(0) })
		eq(info.kind, "terminal"); eq(info.unknown, nil)
		eq(#info.platforms, 4)
		for k, p in ipairs(info.platforms) do eq(p.terminal, k - 1); eq(p.key, PLATFORMS[k]) end
		local inside = 0
		for _ in pairs(info.inside) do inside = inside + 1 end
		eq(inside, #STATION + #PART, "the station's and the part's lanes; no street")
		eq(info.mouthsIn, 2); eq(info.mouthsOut, 2)
		-- the loop round the rim (31567's 0..3 and 4..7 [計測]) and the
		-- lanes joining the rows to it, none on a mouth's shortest way to a
		-- platform or a platform's to a mouth
		eq(laneSet(g, info.loop), "31567:0,31567:1,31567:2,31567:3,31567:4,31567:5,31567:6,31567:7,31567:8,"
			.. "31567:9,31567:10,31567:11,31567:13,31567:14,31567:16,31567:17,31567:18,31567:19,31567:20,"
			.. "31567:23,31567:24,31567:25,31567:73,31567:75,31567:77,31567:79")
		eq(info.loops, 26)
		-- entered from a mouth (75, 79) or from a row's end (9, 13, 19, 23)
		eq(laneSet(g, info.entry), "31567:9,31567:13,31567:19,31567:23,31567:75,31567:79")
		eq(info.entries, 6); eq(info.mixed, 0)
		-- the measured ways: from the -x mouth platform 2 is direct, platform
		-- 1 drives the loop (i1-graph.json, 46.4 m and 100.3 m)
		local c = lanes.hubCosts(lanes.costs(g, { route = R(0) }), info, { route = R(0) })
		local d = lanes.search(g, c, K(31580, 2), PLATFORMS[3])
		eq(partLanes(d), "27"); eq(d.hubLoops, 0)
		near(d.cost.time, 46.4 / SLOW, 1e-6)
		d = lanes.search(g, c, K(31580, 2), PLATFORMS[2])
		eq(partLanes(d), "75,0,1,2,3,11,10"); eq(d.hubLoops, 1)
		near(d.cost.time, 100.3 / SLOW, 1e-6)
		-- W3 of 無視: counted, nothing added
		eq(d.cost.hub, 0)
	end)

	test("spec 11.36 hub: loop (the far way when the detour costs less than W3, the loop when more; a loop of 4 lanes or more is one W3; 2 legs picked together)", function()
		local g = town()
		local info = lanes.hub(g, { terminal = true, stations = { 6022 }, platforms = platformsOf(0) })
		-- A -> the hub -> B, both east: in at +x and out at +x drives the
		-- loop once (platform 1: 46.4 m + 70.3 m; or 2: 100.3 + 16.4); the
		-- far way takes the bypass to the -x mouth (platform 2, 46.4 + 16.4)
		local base = lanes.costs(g, { route = R(0) })
		local loopSum = 100 / ROAD + 13.7 / ROAD + (46.4 + 70.3) / SLOW + 13.7 / ROAD + 100 / ROAD
		local farSum = 700 / ROAD + 5 / ROAD + 8.9 / ROAD + (46.4 + 16.4) / SLOW + 13.7 / ROAD + 100 / ROAD
		local detour = farSum - loopSum
		truthy(detour > weights.LEVELS[1].hub and detour < weights.LEVELS[2].hub,
			"the detour (" .. detour .. " s) between 弱 and 中")
		for level = 0, 3 do
			local w3 = weights.LEVELS[level].hub
			local c = lanes.hubCosts(base, info, { route = R(level) })
			local res = lanes.hubLegs(g, c, info, A, B)
			truthy(res, "level " .. level)
			eq(res.tried, 4)
			if w3 < detour then
				eq(res.hubLoops, 1, "level " .. level .. ": the loop")
				truthy(res.hubTerminal == 1 or res.hubTerminal == 2, "a platform that drives the loop once")
				eq(streets(res.arrive) .. "|" .. streets(res.depart), "901,30089|30089,902")
				near(res.cost.total, loopSum + w3, 1e-6)
				-- 7 lanes of the loop (75 or 9, 0..3, …): one W3
				eq(res.cost.hub, w3)
				local loopLanes = 0
				for _, leg in ipairs({ res.arrive, res.depart }) do
					for _, l in ipairs(leg.lanes) do
						if l.entity == 31567 and info.loop[(function()
							for i, e in ipairs(g.edges) do if e.entity == 31567 and e.index == l.index then return i end end
						end)()] then loopLanes = loopLanes + 1 end
					end
				end
				truthy(loopLanes >= 4, "the loop's lanes driven: " .. loopLanes)
			else
				eq(res.hubLoops, 0, "level " .. level .. ": the far way")
				eq(res.hubTerminal, 2)
				eq(streets(res.arrive) .. "|" .. streets(res.depart), "905,30088|30089,902")
				near(res.cost.total, farSum, 1e-6)
				eq(res.cost.hub, 0)
			end
			-- each leg says the platform and its own loops
			eq(res.arrive.hubTerminal, res.hubTerminal); eq(res.depart.hubTerminal, res.hubTerminal)
			eq(res.arrive.hubLoops + res.depart.hubLoops, res.hubLoops)
			eq(res.arrive.hubLoopUnknown, nil); eq(res.hubLoopUnknown, nil)
			eq(res.cost.total, res.arrive.cost.total + res.depart.cost.total)
		end
		-- picking each leg alone at 強: the cheapest platform to arrive at
		-- is 1 (in at +x), and leaving it for B drives the loop; together,
		-- platform 2 and no loop
		local c3 = lanes.hubCosts(base, info, { route = R(3) })
		local alone = lanes.search(g, c3, A, PLATFORMS)
		eq(alone.to, PLATFORMS[2], "alone: platform 1")
		local out = lanes.search(g, c3, alone.to, B)
		eq(out.hubLoops, 1, "alone: the loop to leave")
		eq(out.cost.hub, weights.LEVELS[3].hub)
		local both = lanes.hubLegs(g, c3, info, A, B)
		eq(both.hubLoops, 0); eq(both.hubTerminal, 2)
		truthy(both.cost.total < alone.cost.total + out.cost.total)
		-- the costs given are left as they were
		eq(base.hub, nil); eq(base.hubEntry, nil)
	end)

	-- spec 11.36 stage 11 (spec 4.5 5, 5.7 4): each platform's mouths in and
	-- out without going round, and the platforms of the same way as the
	-- one picked (the hub stop's alternativeTerminals)
	test("spec 11.36 build: the hub stop of a BHP group takes the chosen platform and the same-direction alternatives only; a two-sided stop is put by 5b, a missed one the game's (lanes: each platform's mouths without going round; the same way's platforms by the line's mouths, else by those)", function()
		local g = town()
		local info = lanes.hub(g, { terminal = true, stations = 6022, platforms = platformsOf(0) })
		local W, E = { inn = K(31580, 2), out = K(31580, 3) }, { inn = K(31339, 2), out = K(31339, 3) }
		local ways = assert(lanes.hubWays(g, info))
		truthy(lanes.hubWays(g, info) == ways, "worked out once an info")
		-- rows one way [計測]: 0 and 1 in from +x, out to
		-- -x; 2 and 3 in from -x, out to +x; the other mouth of each side
		-- drives the loop once
		local function straight(set)
			local out = {}
			for mth, l in pairs(set) do if l == 0 then out[#out + 1] = mth end end
			table.sort(out)
			return table.concat(out, ",")
		end
		for t, p in ipairs(PLATFORMS) do
			local w = ways[p]
			local east = t <= 2
			eq(straight(w.ins), tostring(east and E.inn or W.inn), "platform " .. (t - 1) .. " in")
			eq(straight(w.outs), tostring(east and W.out or E.out), "platform " .. (t - 1) .. " out")
			eq(w.ins[east and W.inn or E.inn], 1, "platform " .. (t - 1) .. ": in from the other mouth, the loop once")
			eq(w.outs[east and E.out or W.out], 1)
		end
		-- 強: in at -x (the bypass), out at +x: platform 2, and 3 of the same
		-- way; 0 and 1 would drive the loop twice
		local base = lanes.costs(g, { route = R(0) })
		local res = lanes.hubLegs(g, lanes.hubCosts(base, info, { route = R(3) }), info, A, B)
		eq(res.hubTerminal, 2)
		eq(res.mouthIn, W.inn); eq(res.mouthOut, E.out)
		eq(res.sameHow, "mouths")
		eq(#res.same, 1); eq(res.same[1].terminal, 3); eq(res.same[1].key, PLATFORMS[4])
		-- 無視: in and out at +x, the loop once at any platform: only the
		-- picked one's row direction (the rows the
		-- other way are not taken though they loop as often)
		res = lanes.hubLegs(g, lanes.hubCosts(base, info, { route = R(0) }), info, A, B)
		eq(res.hubLoops, 1)
		eq(res.mouthIn, E.inn); eq(res.mouthOut, E.out)
		eq(#res.same, 1)
		local pair = { [0] = 1, [1] = 0, [2] = 3, [3] = 2 }
		eq(res.same[1].terminal, pair[res.hubTerminal], "the other platform of the picked one's direction")
		-- without the line's mouths: those entered and left by the same
		-- mouths without going round
		local same, how = lanes.sameWay(g, info, PLATFORMS[3])
		eq(how, "sides"); eq(#same, 1); eq(same[1].terminal, 3)
		same, how = lanes.sameWay(g, info, PLATFORMS[1], E.inn)
		eq(how, "sides", "one mouth alone is not the line's way"); eq(#same, 1); eq(same[1].terminal, 1)
		-- a mouth no way reaches the picked one from: by the sides too
		same, how = lanes.sameWay(g, info, PLATFORMS[1], K(1, 1), W.out)
		eq(how, "sides")
		-- the mouths of a way: a platform reached from outside straight is
		-- its own mouth; a leg of no lane has none
		local stayed = lanes.search(g, base, PLATFORMS[1], PLATFORMS[1])
		eq(lanes.hubMouths(g, info, stayed, stayed), nil)
		local fake = { lanes = { { edge = -1 } }, to = PLATFORMS[1], from = PLATFORMS[1] }
		local mi, mo = lanes.hubMouths(g, info, fake, fake)
		eq(mi, PLATFORMS[1]); eq(mo, PLATFORMS[1])
	end)

	test("spec 11.36 build: the hub stop of a BHP group takes the chosen platform and the same-direction alternatives only; a two-sided stop is put by 5b, a missed one the game's (lanes: a hub by the street, a loop not found, a platform not of the hub; nil, empty, a cycle, userdata)", function()
		local g = town()
		local function fresh() return lanes.hub(g, { terminal = true, stations = 6022, platforms = platformsOf(0) }) end
		-- a hub whose loop is not found: not told
		local unknownInfo = lanes.hub(lanes.build({ entities = {} }), { terminal = true, platforms = platformsOf(0) })
		eq(unknownInfo.unknown, true)
		eq(lanes.hubWays(g, unknownInfo), nil)
		local same, why = lanes.sameWay(g, unknownInfo, PLATFORMS[1])
		eq(same, nil); eq(why, "noWays")
		-- a key that is none of its platforms
		same, why = lanes.sameWay(g, fresh(), K(1, 1))
		eq(same, nil); eq(why, "noPick")
		-- a hub by the street: picked as any stop, the same way not told
		local street = lanes.hub(g, { terminal = false, platforms = platformsOf(0) })
		local res = lanes.hubLegs(g, lanes.costs(g, { route = R(3) }), street, A, B)
		truthy(res, "a way")
		eq(res.same, nil); eq(res.sameHow, "street"); eq(res.mouthIn, nil)
		eq(lanes.hubWays(g, street), nil)
		-- nil, empty, a cycle, userdata
		local cyc = {}
		cyc.self, cyc.kind, cyc.inside, cyc.platforms, cyc.ins = cyc, "terminal", cyc, cyc, cyc
		local ud = newproxy(false)
		for _, x in ipairs({ false, {}, cyc, ud, "x" }) do
			eq(lanes.hubWays(x, fresh()), nil, "a junk graph")
			local w = lanes.hubWays(g, x)
			truthy(w == nil or next(w) == nil, "a junk info: no platform")
			local s1, w1 = lanes.sameWay(g, x, PLATFORMS[1])
			eq(s1, nil); truthy(w1 == "noWays" or w1 == "noPick")
			local a, b = lanes.hubMouths(x, fresh(), x, x)
			eq(a, nil); eq(b, nil)
			a, b = lanes.hubMouths(g, fresh(), x, x)
			eq(a, nil); eq(b, nil)
		end
		eq(lanes.hubWays(nil, nil), nil); eq(lanes.hubMouths(nil, nil, nil, nil), nil)
	end)

	test("spec 11.36 hub: loop (a hub by the street: no W3; a terminal not the hub: its loop costs nothing; a group not stopping at the hub keeps out of it)", function()
		-- a second terminal of the same shape (entities + 100000) reached
		-- from A over the street 906 to its +x mouth
		local off = 100000
		local ents = hubEntities(off)
		ents[#ents + 1] = street(906, 9001, 0, 30532 + off, 3, 100)
		local g = town(ents)
		local info = lanes.hub(g, { terminal = true, stations = 6022, platforms = platformsOf(0) })
		for i in pairs(info.inside) do eq(g.edges[i].entity == 6022 or g.edges[i].entity == 31567, true) end
		local c = lanes.hubCosts(lanes.costs(g, { route = R(3) }), info, { route = R(3) })
		-- the other terminal's platform 2 from its +x mouth: its loop, no W3
		local other = lanes.search(g, c, A, K(6022 + off, 72))
		truthy(other, "the other terminal reached")
		local loopOther = false
		for _, l in ipairs(other.lanes) do if l.entity == 31567 + off and l.index <= 7 then loopOther = true end end
		truthy(loopOther, "it drives the other terminal's loop")
		eq(other.cost.hub, 0); eq(other.hubLoops, 0)
		-- with the costs of lanes.costs alone: no hub field at all (stage 4's answer)
		local plain = lanes.search(g, lanes.costs(g, { route = R(3) }), A, K(6022 + off, 72))
		eq(plain.hubLoops, nil); eq(plain.cost.hub, 0)
		near(plain.cost.total, other.cost.total, 1e-9)
		-- the hub by the street (terminal not true): no loop, no W3 on any lane
		local street = lanes.hub(g, { terminal = false, platforms = platformsOf(0) })
		eq(street.kind, "street"); eq(street.unknown, nil); eq(next(street.loop), nil)
		local cs = lanes.hubCosts(lanes.costs(g, { route = R(3) }), street, { route = R(3) })
		eq(cs.hubLoopUnknown, nil)
		local res = lanes.hubLegs(g, cs, street, A, B)
		eq(res.hubLoops, 0); eq(res.cost.hub, 0); eq(res.hubLoopUnknown, nil)
		-- not picked together (spec 5.7 3): the cheaper platform to arrive
		-- at (1, in at +x), and the next leg from it
		eq(res.together, nil)
		eq(res.hubNode, PLATFORMS[2]); eq(res.hubTerminal, 1)
		local first = lanes.search(g, cs, A, PLATFORMS)
		eq(res.arrive.to, first.to)
		near(res.depart.cost.total, lanes.search(g, cs, first.to, B).cost.total, 1e-9)
		eq(streets(res.arrive) .. "|" .. streets(res.depart), "901,30089|30089,902")
		-- the terminal's: picked together
		eq(lanes.hubLegs(g, c, info, A, B).together, true)
		-- costs of hubCosts again: W3 not added twice
		eq(lanes.hubCosts(c, info, { route = R(3) }), c)
		-- a group that does not stop at the hub: A -> C drives through the
		-- hub (in +x, out -x) when it may, the bypass when it skips it
		local cAll = lanes.costs(g, { route = R(0) })
		local through = lanes.search(g, lanes.hubCosts(cAll, info, { route = R(0) }), A, C)
		eq(streets(through), "901,30089,30088,904")
		local skip = lanes.hubCosts(cAll, info, { route = R(0), skip = true })
		local around = lanes.search(g, skip, A, C)
		eq(streets(around), "905,904")
		for i in pairs(info.inside) do eq(skip.total[i], nil) end
		-- the other terminal's lanes are left to drive
		truthy(lanes.search(g, skip, A, K(6022 + off, 72)), "the other terminal still reached")
		eq(lanes.hubLegs(g, skip, info, A, B), nil, "skipping the hub: no platform reached")
	end)

	test("spec 11.36 hub: loop (a hub whose loop is not found: W3 0, hubLoopUnknown; nil, empty, a cycle, userdata)", function()
		-- rows both ways (a platform each way, parts straight from the
		-- mouths): no loop lane
		local g = lanes.build({ entities = {
			street(1, 1, 0, 2, 0, 100), street(2, 2, 1, 1, 1, 100),
			{ entity = 50, kind = "part", lanes = {
				{ index = 0, fromE = 2, fromI = 0, toE = 60, toI = 0, length = 10, speed = SLOW },
				{ index = 1, fromE = 60, fromI = 1, toE = 2, toI = 1, length = 10, speed = SLOW },
				{ index = 2, fromE = 60, fromI = 3, toE = 2, toI = 1, length = 10, speed = SLOW },
				{ index = 3, fromE = 2, fromI = 0, toE = 60, toI = 2, length = 10, speed = SLOW } } },
			{ entity = 60, kind = "station", lanes = {
				{ index = 0, fromE = 60, fromI = 0, toE = 60, toI = 1, length = 20, speed = SLOW },
				{ index = 1, fromE = 60, fromI = 2, toE = 60, toI = 3, length = 20, speed = SLOW } } },
		} })
		local h = { terminal = true, stations = { 60 }, platforms = { K(60, 1), K(60, 3) } }
		local info = lanes.hub(g, h)
		eq(info.unknown, true); eq(info.why, "no loop lane")
		eq(info.platforms[1].terminal, 0); eq(info.platforms[2].terminal, 1, "the place in the list")
		local c = lanes.hubCosts(lanes.costs(g, { route = R(3) }), info, { route = R(3) })
		eq(c.hubLoopUnknown, true); eq(next(c.hubEntry), nil)
		local res = lanes.hubLegs(g, c, info, K(1, 0), K(1, 1))
		eq(res.hubLoopUnknown, true); eq(res.arrive.hubLoopUnknown, true); eq(res.depart.hubLoopUnknown, true)
		eq(res.hubLoops, 0); eq(res.cost.hub, 0)
		eq(res.hubWhy, "no loop lane")
		-- not stopping at a hub whose loop is not found: still kept out of it
		local sk = lanes.hubCosts(lanes.costs(g, { route = R(3) }), info, { route = R(3), skip = true })
		for i in pairs(info.inside) do eq(sk.total[i], nil) end
		eq(lanes.hubLegs(g, sk, info, K(1, 0), K(1, 1)), nil)
		-- junk platforms in a hand-made info: left out, no error
		eq(lanes.hubLegs(g, c, { kind = "terminal", platforms = { 1, "x", { key = "y" } } }, K(1, 0), K(1, 1)), nil)
		-- a platform whose terminal does not read (-1, junk): left out
		local bad = lanes.hub(g, { terminal = true, stations = 60, platforms = { { terminal = -1, node = K(60, 1) },
			{ terminal = "x", node = K(60, 3) }, { terminal = 4, node = K(60, 3) } } })
		eq(#bad.platforms, 1); eq(bad.platforms[1].terminal, 4)
		-- two ways of one length from the mouth to a platform: both are
		-- direct, whichever a walk settles first (no loop either way)
		local tie = lanes.build({ entities = {
			street(1, 1, 0, 2, 0, 100), street(2, 2, 1, 1, 1, 100),
			{ entity = 50, kind = "part", lanes = {
				{ index = 0, fromE = 2, fromI = 0, toE = 60, toI = 7, length = 5 },
				{ index = 1, fromE = 60, fromI = 7, toE = 60, toI = 0, length = 5 },
				{ index = 2, fromE = 2, fromI = 0, toE = 60, toI = 8, length = 5 },
				{ index = 3, fromE = 60, fromI = 8, toE = 60, toI = 0, length = 5 },
				{ index = 4, fromE = 60, fromI = 1, toE = 2, toI = 1, length = 10 } } },
			{ entity = 60, kind = "station", lanes = { { index = 0, fromE = 60, fromI = 0, toE = 60, toI = 1, length = 20 } } },
		} })
		local ti = lanes.hub(tie, { terminal = true, platforms = { K(60, 1) } })
		eq(ti.loops, 0); eq(ti.why, "no loop lane")
		-- no mouth: the station alone
		local lone = lanes.build({ entities = { { entity = 60, kind = "station", lanes = {
			{ index = 0, fromE = 60, fromI = 0, toE = 60, toI = 1, length = 20 } } } } })
		eq(lanes.hub(lone, h).why, "no mouth in or out")
		-- no platform in the graph
		eq(lanes.hub(g, { terminal = true, platforms = { K(70, 1), "x", 0 / 0 } }).why, "no platform in the graph")
		-- nil and junk
		eq(lanes.hub(nil, nil).kind, "none")
		eq(lanes.hub(g, "x").kind, "none")
		local j = lanes.hub(nil, h)
		eq(j.unknown, true); eq(#j.platforms, 0)
		eq(lanes.hub({ edges = "x" }, h).unknown, true)
		local cj = lanes.hubCosts(nil, nil, nil)
		eq(next(cj.total), nil); eq(cj.hubLoopUnknown, nil)
		eq(lanes.hubLegs(nil, nil, nil, K(1), K(1)), nil)
		eq(lanes.hubLegs(g, c, info, nil, K(1)), nil)
		eq(lanes.hubLegs(g, c, { platforms = "x" }, K(1), K(1)), nil)
		eq(lanes.hubLegs(g, c, info, K(1), K(999)), nil, "no way on: nil (the leg falls back, stage 6)")
		-- a cycle in the hub (the measured loop is one) and a lane to its
		-- own node: the inside is walked once
		local ring = lanes.build({ entities = {
			street(1, 1, 0, 2, 0, 100), street(2, 2, 1, 1, 1, 100),
			{ entity = 50, kind = "part", lanes = {
				{ index = 0, fromE = 2, fromI = 0, toE = 60, toI = 0, length = 10 },
				{ index = 1, fromE = 60, fromI = 1, toE = 60, toI = 5, length = 10 },
				{ index = 2, fromE = 60, fromI = 5, toE = 60, toI = 6, length = 10 },
				{ index = 3, fromE = 60, fromI = 6, toE = 60, toI = 5, length = 10 },
				{ index = 4, fromE = 60, fromI = 6, toE = 60, toI = 6, length = 0 },
				{ index = 5, fromE = 60, fromI = 1, toE = 2, toI = 1, length = 10 } } },
			{ entity = 60, kind = "station", lanes = { { index = 0, fromE = 60, fromI = 0, toE = 60, toI = 1, length = 20 } } },
		} })
		local ri = lanes.hub(ring, { terminal = true, stations = 60, platforms = { K(60, 1) } })
		eq(ri.unknown, nil); eq(ri.loops, 4, "50:1..4: on no shortest way")
		eq(ri.entries, 1, "50:1 alone: the others are reached from the loop only")
		eq(ri.mixed, 0)
		-- an entry also reached from the loop (mixed): 50:2 is entered from
		-- the station (60:2 -> 60:5) and from the loop's 50:3
		local mixedG = lanes.build({ entities = {
			street(1, 1, 0, 2, 0, 100), street(2, 2, 1, 1, 1, 100),
			{ entity = 50, kind = "part", lanes = {
				{ index = 0, fromE = 2, fromI = 0, toE = 60, toI = 0, length = 10 },
				{ index = 1, fromE = 60, fromI = 1, toE = 60, toI = 5, length = 10 },
				{ index = 2, fromE = 60, fromI = 5, toE = 60, toI = 6, length = 10 },
				{ index = 3, fromE = 60, fromI = 6, toE = 60, toI = 5, length = 10 },
				{ index = 5, fromE = 60, fromI = 1, toE = 2, toI = 1, length = 10 } } },
			{ entity = 60, kind = "station", lanes = { { index = 0, fromE = 60, fromI = 0, toE = 60, toI = 1, length = 20 },
				{ index = 1, fromE = 60, fromI = 1, toE = 60, toI = 2, length = 5 },
				{ index = 2, fromE = 60, fromI = 2, toE = 60, toI = 5, length = 5 } } },
		} })
		local mi = lanes.hub(mixedG, { terminal = true, stations = 60, platforms = { K(60, 1) } })
		eq(mi.mixed, 1, "50:2: from the station and from the loop")
		-- a NodeId as the game hands it (userdata) and as a table
		if newproxy then
			local u = newproxy(true)
			getmetatable(u).__index = { entity = 6022, index = 10 }
			local gm = town()
			local hu = lanes.hub(gm, { terminal = true, platforms = { { terminal = 1, node = u },
				{ terminal = 2, node = { entity = 6022, index = 72 } } } })
			eq(#hu.platforms, 2); eq(hu.platforms[1].key, PLATFORMS[2]); eq(hu.platforms[2].key, PLATFORMS[3])
			eq(type(hu.platforms[1].key), "number")
			eq(hu.unknown, nil, "the station from the platforms' entity")
		end
	end)

	test("spec 11.36 hub: loop (one walk to many: each way as the search gives it alone; a start that is one; nil and junk)", function()
		local g = town()
		local c = lanes.costs(g, { route = R(0) })
		local all = lanes.searchAll(g, c, A, { PLATFORMS[1], PLATFORMS[2], PLATFORMS[3], PLATFORMS[4], B, C, K(77777) })
		for _, k in ipairs({ PLATFORMS[1], PLATFORMS[2], PLATFORMS[3], PLATFORMS[4], B, C }) do
			local one = lanes.search(g, c, A, k)
			truthy(all[k], "reached " .. k)
			near(all[k].cost.total, one.cost.total, 1e-9)
			eq(#all[k].lanes, #one.lanes)
			eq(streets(all[k]), streets(one))
			eq(all[k].from, A); eq(all[k].to, k)
		end
		eq(all[K(77777)], nil, "a node not in the graph: none")
		-- a start that is one of to: no lane, cost 0; the rest walked
		local mixed = lanes.searchAll(g, c, { A, B }, { A, C })
		eq(#mixed[A].lanes, 0); eq(mixed[A].cost.total, 0)
		truthy(mixed[C])
		eq(mixed[A].hubLoops, nil)
		-- hub costs: hubLoops on each
		local info = lanes.hub(g, { terminal = true, stations = 6022, platforms = platformsOf(0) })
		local ch = lanes.hubCosts(c, info, { route = R(2) })
		local hall = lanes.searchAll(g, ch, A, PLATFORMS)
		eq(hall[PLATFORMS[2]].hubLoops, 0); eq(hall[PLATFORMS[3]].hubLoops, 0, "platform 2 by the bypass at 中")
		eq(lanes.searchAll(g, ch, PLATFORMS[2], PLATFORMS[2])[PLATFORMS[2]].hubLoops, 0)
		-- nil and junk
		eq(lanes.searchAll(g, c, nil, B), nil)
		eq(lanes.searchAll(g, c, A, {}), nil)
		eq(next(lanes.searchAll(nil, c, A, B)), nil)
		eq(next(lanes.searchAll(g, nil, A, B)), nil, "no costs: no lane to drive")
		eq(next(lanes.searchAll(g, c, B, A)), nil, "no way back to A")
	end)
end

-- spec 11.36 stage 8 (spec 4.5 1・2・3・6・10): a BHP group's waypoints
-- (waypoints.lua): BHP's way against the game's, street by street, a
-- waypoint where they part, the pieces asked again; the cap; the second
-- line of a loop both ways. Pure: the game's search is a stand-in here (the
-- cheapest way by length on the same lane graph, some streets dearer)
do
	local lanes = require(P .. "lanes.lua")
	local wpMod = require(P .. "waypoints.lua")
	local ROAD = 13.89
	-- The lanes of streets as game_read.readLanes reads them (tests/
	-- run_game.lua's laneRead): a lane each way a street, cut at the
	-- platform of each stop on it (terms: { entity, edge, t }: { stop, 0 }
	-- forward = node0 -> node1, { stop, 1 } backward); at a junction a
	-- lane of the street ends at { node, 2k } and the next starts at
	-- { node, 2k + 1 }, the junction's turning lanes (kind "node", 10 m)
	-- from every street in to every other out (back only at a dead end).
	-- oneWay: { [street id] = true } has its forward lane only.
	local function laneRead(streets, terms, oneWay)
		local at, order = {}, {}
		for _, e in ipairs(streets) do
			for _, n in ipairs({ e.node0, e.node1 }) do
				if not at[n] then at[n] = {}; order[#order + 1] = n end
				table.insert(at[n], e.id)
			end
		end
		local function place(n, id)
			for k, x in ipairs(at[n]) do if x == id then return k - 1 end end
		end
		local ents = {}
		for _, e in ipairs(streets) do
			local len = math.sqrt((e.x1 - e.x0) ^ 2 + (e.y1 - e.y0) ^ 2)
			local list = {}
			for _, fwd in ipairs({ true, false }) do
				if fwd or not (oneWay and oneWay[e.id]) then
					local a, b = fwd and e.node0 or e.node1, fwd and e.node1 or e.node0
					local pts = { { E = a, I = place(a, e.id) * 2 + 1, at = 0 } }
					local on = {}
					for _, t in ipairs(terms) do
						if t.edge == e.id then on[#on + 1] = { E = t.entity, I = fwd and 0 or 1, at = fwd and t.t or 1 - t.t } end
					end
					table.sort(on, function(x, y) return x.at < y.at end)
					for _, o in ipairs(on) do pts[#pts + 1] = o end
					pts[#pts + 1] = { E = b, I = place(b, e.id) * 2, at = 1 }
					for i = 1, #pts - 1 do
						list[#list + 1] = { index = #list, fromE = pts[i].E, fromI = pts[i].I, toE = pts[i + 1].E,
							toI = pts[i + 1].I, length = (pts[i + 1].at - pts[i].at) * len, speed = ROAD, curve = ROAD,
							offset = fwd and -2 or 2, forward = true }
					end
				end
			end
			ents[#ents + 1] = { entity = e.id, kind = "street", lanes = list }
		end
		for _, n in ipairs(order) do
			local list, here = {}, at[n]
			for ki, a in ipairs(here) do
				for ko, b in ipairs(here) do
					if a ~= b or #here == 1 then
						list[#list + 1] = { index = #list, fromE = n, fromI = (ki - 1) * 2, toE = n, toI = (ko - 1) * 2 + 1,
							length = 10, speed = ROAD, curve = 8, offset = 0, forward = true }
					end
				end
			end
			ents[#ents + 1] = { entity = n, kind = "node", lanes = list }
		end
		return lanes.build({ entities = ents })
	end
	local function endsOf(streets)
		local out = {}
		for _, e in ipairs(streets) do out[e.id] = { e.node0, e.node1 } end
		return out
	end
	-- the cheapest way by length from node key a to b on g, a street's
	-- lanes times pen[its id] (the game's search's stand-in): its steps
	-- ({ entity, index }), false when there is none
	local function wayOn(g, a, b, pen)
		pen = pen or {}
		local dist, via, done = { [a] = 0 }, {}, {}
		while true do
			local cur, cd = nil, math.huge
			for k, d in pairs(dist) do
				if not done[k] and d < cd then cur, cd = k, d end
			end
			if cur == nil then return false end
			done[cur] = true
			if cur == b then break end
			for _, i in ipairs(g.out[cur] or {}) do
				local e = g.edges[i]
				local nd = cd + e.length * (pen[e.entity] or 1)
				if dist[e.to] == nil or nd < dist[e.to] then dist[e.to], via[e.to] = nd, i end
			end
		end
		local steps, n = {}, b
		while n ~= a do
			local e = g.edges[via[n]]
			table.insert(steps, 1, { entity = e.entity, index = e.index })
			n = e.from
		end
		return steps
	end
	local function asker(g, pen, log)
		return function(a, b)
			if log then log[#log + 1] = { a, b } end
			return wayOn(g, a, b, pen)
		end
	end
	local function ids(runs)
		local out = {}
		for _, r in ipairs(runs) do out[#out + 1] = tostring(r.id) .. (r.dir == 1 and "+" or r.dir == -1 and "-" or "?") end
		return table.concat(out, ",")
	end
	-- the game's way with the waypoints: piece by piece to each waypoint's
	-- lane, along it, then on to the end (the vehicle must drive the lane)
	local function through(g, from, to, wps, pen)
		local steps, at = {}, from
		for _, w in ipairs(wps) do
			if at ~= w.from then for _, s in ipairs(assert(wayOn(g, at, w.from, pen))) do steps[#steps + 1] = s end end
			steps[#steps + 1] = { entity = w.entity, index = w.lane }
			at = w.to
		end
		if at ~= to then for _, s in ipairs(assert(wayOn(g, at, to, pen))) do steps[#steps + 1] = s end end
		return steps
	end

	-- Town: 3 x 3 junctions 200 m apart (J(r, c) = 100 + 10 r + c at x =
	-- 200 c, y = 200 r); h(r, c) = 1000 + 10 r + c joins J(r, c) and
	-- J(r, c + 1), v(r, c) = 2000 + 10 r + c joins J(r, c) and J(r + 1, c).
	-- Stop A (901) mid h(2, 0), stop B (902) mid h(0, 1).
	local function J(r, c) return 100 + 10 * r + c end
	local grid = {}
	for r = 0, 2 do
		for c = 0, 1 do
			grid[#grid + 1] = { id = 1000 + 10 * r + c, node0 = J(r, c), node1 = J(r, c + 1), x0 = 200 * c, y0 = 200 * r,
				x1 = 200 * c + 200, y1 = 200 * r }
		end
	end
	for r = 0, 1 do
		for c = 0, 2 do
			grid[#grid + 1] = { id = 2000 + 10 * r + c, node0 = J(r, c), node1 = J(r + 1, c), x0 = 200 * c, y0 = 200 * r,
				x1 = 200 * c, y1 = 200 * r + 200 }
		end
	end
	local gridTerms = { { entity = 901, edge = 1020, t = 0.5 }, { entity = 902, edge = 1001, t = 0.5 } }
	local G = laneRead(grid, gridTerms)
	local ends = endsOf(grid)
	local A, B = lanes.nodeKey(901, 0), lanes.nodeKey(902, 0)
	-- BHP's way A -> B: up the middle column (v(1,1), v(0,1)), 600 m
	local bhpAB = wayOn(G, A, B)
	local leg = { steps = bhpAB, from = A, to = B }

	test("spec 11.36 waypoints: none when the engine's way is the same; one at each split on a street edge in the BHP way's direction; never on the stops' own edges; capped legs none; tag −1 (the same way: none, one ask; the runs of a way)", function()
		eq(ids(wpMod.runs(G, ends, bhpAB)), "1020+,2011-,2001-,1001+", "BHP's way: up the middle")
		local log = {}
		local r = wpMod.leg(G, ends, leg, asker(G, nil, log))
		eq(#r.waypoints, 0); eq(r.same, true); eq(r.splits, 0); eq(r.asks, 1); eq(r.why, nil); eq(r.capped, nil)
		eq(log[1][1], A); eq(log[1][2], B)
	end)

	test("spec 11.36 waypoints: none when the engine's way is the same; one at each split on a street edge in the BHP way's direction; never on the stops' own edges; capped legs none; tag −1 (one split: one waypoint on BHP's street and lane, param 0.5, no tag; asked again piece by piece)", function()
		-- the game finds v(0,1) dear: round by the west column
		local pen = { [2001] = 10 }
		eq(ids(wpMod.runs(G, ends, wayOn(G, A, B, pen))), "1020+,2011-,1010-,2000-,1000+,1001+")
		local log = {}
		local r = wpMod.leg(G, ends, leg, asker(G, pen, log))
		eq(r.same, false); eq(r.splits, 1); eq(r.why, nil)
		eq(#r.waypoints, 1)
		local w = r.waypoints[1]
		eq(w.street, 2001); eq(w.entity, 2001); eq(w.param, 0.5); eq(w.tag, nil, "no tag: -1 is sent")
		-- the lane BHP's way drives there (up: node1 -> node0)
		local own = nil
		for _, s in ipairs(bhpAB) do if s.entity == 2001 then own = own or s.index end end
		eq(w.lane, own)
		local e = G.edges[wpMod.laneIndex(G)[2001][w.lane]]
		eq(lanes.nodeOf(e.from), J(1, 1)); eq(lanes.nodeOf(e.to), J(0, 1))
		eq(w.from, e.from); eq(w.to, e.to)
		-- the whole, then the piece before it, then the piece after it
		eq(r.asks, 3); eq(#log, 3)
		eq(log[2][1], A); eq(log[2][2], w.from)
		eq(log[3][1], w.to); eq(log[3][2], B)
		-- with it the game runs BHP's way
		eq(ids(wpMod.runs(G, ends, through(G, A, B, r.waypoints, pen))), ids(wpMod.runs(G, ends, bhpAB)))
	end)

	test("spec 11.36 waypoints: none when the engine's way is the same; one at each split on a street edge in the BHP way's direction; never on the stops' own edges; capped legs none; tag −1 (two splits: two waypoints in the way's order, the game then runs BHP's way)", function()
		local pen = { [2001] = 10, [2011] = 10 }
		local r = wpMod.leg(G, ends, leg, asker(G, pen))
		eq(#r.waypoints, 2); eq(r.splits, 2); eq(r.why, nil)
		eq(r.waypoints[1].street, 2011); eq(r.waypoints[2].street, 2001)
		eq(r.asks, 5)
		eq(ids(wpMod.runs(G, ends, through(G, A, B, r.waypoints, pen))), "1020+,2011-,2001-,1001+")
	end)

	test("spec 11.36 waypoints: none when the engine's way is the same; one at each split on a street edge in the BHP way's direction; never on the stops' own edges; capped legs none; tag −1 (the stops' own streets skipped: the next street; parting on them alone: none)", function()
		local mine = wpMod.runs(G, ends, bhpAB)
		-- a stand-in that, asked for the whole leg, answers a way along
		-- A's street the other way first (parts on a stop's street)
		local backFirst = {}
		for _, l in ipairs(G.edges) do
			if l.entity == 1020 and l.offset == 2 then backFirst[#backFirst + 1] = { entity = l.entity, index = l.index } end
		end
		for i = 2, #bhpAB do backFirst[#backFirst + 1] = bhpAB[i] end
		local function ask(a, b)
			if a == A and b == B then return backFirst end
			return wayOn(G, a, b)
		end
		local r = wpMod.leg(G, ends, leg, ask)
		eq(#r.waypoints, 1)
		eq(r.waypoints[1].street, 2011, "not on A's street 1020: the next of BHP's way")
		-- parting only on B's street at the end (the other way along it):
		-- nowhere to put one, none
		local lastOther = {}
		for i = 1, #bhpAB do
			local s = bhpAB[i]
			if s.entity ~= 1001 then lastOther[#lastOther + 1] = s end
		end
		for _, l in ipairs(G.edges) do
			if l.entity == 1001 and l.offset == 2 then lastOther[#lastOther + 1] = { entity = l.entity, index = l.index } end
		end
		eq(ids(wpMod.runs(G, ends, lastOther)):sub(-5), "1001-")
		local r2 = wpMod.leg(G, ends, leg, function() return lastOther end)
		eq(#r2.waypoints, 0); eq(r2.why, "noPlace"); eq(r2.splits, 0)
		eq(#mine, 4)
	end)

	-- A corridor of n streets (3000 + i: K(i) -> K(i + 1), K(i) = 300 + i,
	-- 100 m) with a way round each beside it (a junction 400 + i and two
	-- streets 3100 + i, 3200 + i of 60 m): the game finds the corridor's
	-- middle streets dear (each one way round), BHP its rounds. Stops on
	-- the first (911) and last (912) corridor streets.
	local function corridor(n)
		local streets = {}
		for i = 0, n - 1 do
			streets[#streets + 1] = { id = 3000 + i, node0 = 300 + i, node1 = 301 + i, x0 = 100 * i, y0 = 0, x1 = 100 * i + 100, y1 = 0 }
			streets[#streets + 1] = { id = 3100 + i, node0 = 300 + i, node1 = 400 + i, x0 = 100 * i, y0 = 0, x1 = 100 * i + 50, y1 = 33 }
			streets[#streets + 1] = { id = 3200 + i, node0 = 400 + i, node1 = 301 + i, x0 = 100 * i + 50, y0 = 33, x1 = 100 * i + 100, y1 = 0 }
		end
		local terms = { { entity = 911, edge = 3000, t = 0.5 }, { entity = 912, edge = 3000 + n - 1, t = 0.5 } }
		local g = laneRead(streets, terms)
		local penGame, penBhp = {}, {}
		for i = 0, n - 1 do
			if i > 0 and i < n - 1 then penGame[3000 + i] = 10 end
			penBhp[3100 + i], penBhp[3200 + i] = 10, 10
		end
		local a, b = lanes.nodeKey(911, 0), lanes.nodeKey(912, 0)
		return g, endsOf(streets), { steps = wayOn(g, a, b, penBhp), from = a, to = b }, penGame
	end

	test("spec 11.36 waypoints: none when the engine's way is the same; one at each split on a street edge in the BHP way's direction; never on the stops' own edges; capped legs none; tag −1 (the cap: 8 kept; 9 none at all, capped, the game's way)", function()
		eq(wpMod.CAP, 8)
		-- 8 middle streets: 8 waypoints, one on each, in order
		local g, e, lg, pen = corridor(10)
		local r = wpMod.leg(g, e, lg, asker(g, pen))
		eq(#r.waypoints, 8); eq(r.capped, nil); eq(r.why, nil); eq(r.splits, 8)
		for i, w in ipairs(r.waypoints) do eq(w.street, 3000 + i, "waypoint " .. i) end
		eq(ids(wpMod.runs(g, e, through(g, lg.from, lg.to, r.waypoints, pen))), ids(wpMod.runs(g, e, lg.steps)))
		truthy(r.asks <= wpMod.MAX_ASKS, "asks " .. r.asks)
		-- 9: none, capped; the asks stop at the 9th split
		g, e, lg, pen = corridor(11)
		local log = {}
		r = wpMod.leg(g, e, lg, asker(g, pen, log))
		eq(#r.waypoints, 0); eq(r.capped, true); eq(r.why, "capped"); eq(r.splits, 9)
		truthy(r.asks <= wpMod.MAX_ASKS, "asks " .. r.asks)
		eq(r.asks, #log)
	end)

	test("spec 11.36 waypoints: nil, empty, a cycle and a userdata (no graph, no leg, no ask; the game not asked, no way, an error; a lane not in the graph; junk steps)", function()
		for _, args in ipairs({ { nil, ends, leg }, { G, ends, nil }, { G, ends, { steps = bhpAB } },
			{ G, ends, { steps = bhpAB, from = A, to = 0 / 0 } }, { {}, ends, leg } }) do
			local r = wpMod.leg(args[1], args[2], args[3], function() return {} end)
			eq(r.why, "noWay"); eq(#r.waypoints, 0); eq(r.asks, 0)
		end
		eq(wpMod.leg(G, ends, leg, nil).why, "noWay")
		-- a leg from a platform that is its end: none, nothing asked
		local r = wpMod.leg(G, ends, { steps = {}, from = A, to = A }, function() error("asked") end)
		eq(#r.waypoints, 0); eq(r.same, true); eq(r.asks, 0)
		-- the game: not asked (nil), no way (false), an error, junk
		eq(wpMod.leg(G, ends, leg, function() return nil end).why, "noEngine")
		eq(wpMod.leg(G, ends, leg, function() error("boom") end).why, "noEngine")
		eq(wpMod.leg(G, ends, leg, function() return false end).why, "noPath")
		eq(wpMod.leg(G, ends, leg, function() return "x" end).why, "noPath")
		-- the game's way off the graph (an entity it has not: a street
		-- outside the town): parted there, never the same
		local off = { bhpAB[1], { entity = 777777, index = 0 } }
		local runs = wpMod.runs(G, ends, off)
		eq(runs[#runs].other, true); eq(runs[#runs].id, 777777)
		eq(wpMod.firstDiff(wpMod.runs(G, ends, bhpAB), runs), 2)
		-- junk steps: a userdata, a cycle, a step of NaN, nil ends: left out
		local cyc = {}
		cyc[1] = cyc
		local ud = newproxy and newproxy(false) or io.stdout
		local junk = { ud, cyc, { entity = 0 / 0, index = 0 }, { entity = "1020", index = 0 }, bhpAB[1] }
		eq(#wpMod.runs(G, nil, junk), 1)
		eq(wpMod.runs(G, nil, junk)[1].dir, nil, "no ends: the direction not told")
		eq(#wpMod.runs(nil, ends, bhpAB), 0)
		eq(#wpMod.runs(G, ends, cyc), 0)
		-- the steps of BHP's way given as a cycle: no run, the game's way
		-- differs at once, the stops' streets only: none
		local rc = wpMod.leg(G, ends, { steps = cyc, from = A, to = B }, asker(G))
		eq(#rc.waypoints, 0)
		-- the asks' guard: a game that answers ever another way
		local n = 0
		local r3 = wpMod.leg(G, ends, leg, function(a, b)
			n = n + 1
			return { { entity = 777777, index = n } }
		end)
		eq(#r3.waypoints, 0); truthy(r3.why == "noPlace" or r3.why == "asks" or r3.why == "capped", tostring(r3.why))
		truthy(r3.asks <= wpMod.MAX_ASKS)
		-- the lane index is made once a graph, a junk graph none
		eq(wpMod.laneIndex(G), wpMod.laneIndex(G))
		eq(next(wpMod.laneIndex(nil)), nil)
		eq(next(wpMod.counts(nil)), nil)
	end)

	test("spec 11.36 waypoints: none when the engine's way is the same; one at each split on a street edge in the BHP way's direction; never on the stops' own edges; capped legs none; tag −1 (a street whose direction is not told: the same street either way counts as the same, none put; the carry-over of stage 4)", function()
		-- no ends for v(0, 1): its runs have no direction
		local noEnds = {}
		for k, v in pairs(ends) do if k ~= 2001 then noEnds[k] = v end end
		local mine = wpMod.runs(G, noEnds, bhpAB)
		eq(mine[3].id, 2001); eq(mine[3].dir, nil)
		-- the game's way up the middle too, but v(0, 1) given the other way
		-- (its down lane): told only by the direction, which is not told
		local down = {}
		for _, s in ipairs(bhpAB) do
			if s.entity == 2001 then
				for _, l in ipairs(G.edges) do
					if l.entity == 2001 and l.index ~= s.index then down[#down + 1] = { entity = 2001, index = l.index } end
				end
			else
				down[#down + 1] = s
			end
		end
		eq(ids(wpMod.runs(G, ends, down)), "1020+,2011-,2001+,1001+", "with its ends: the other way")
		local r = wpMod.leg(G, noEnds, leg, function() return down end)
		eq(#r.waypoints, 0); eq(r.same, true)
		-- with its ends the same answer parts there: one on it
		local r2 = wpMod.leg(G, ends, leg, function(a, b) if a == A and b == B then return down end return wayOn(G, a, b) end)
		eq(#r2.waypoints, 1); eq(r2.waypoints[1].street, 2001)
		-- the counts each stop has after the build
		local c = wpMod.counts({ r2, { waypoints = {} }, { capped = true } })
		eq(c[1], 1); eq(c[2], 0); eq(c[3], 0)
	end)
end


------------------------------------------------------------------------
-- spec 11.40 S7: the occupancy record's form (occlog.lua)
------------------------------------------------------------------------

test("spec 11.40 occlog: addPass keeps the newest 10 per leg and stop; 100 is full; averages round half up", function()
	local rec = assert(occlog.newRec({ 11, 12, 13 }))
	eq(rec.sig, "11;12;13")
	eq(#rec.legs, 3); eq(#rec.waits, 3)
	eq(occlog.laps(rec), 0)
	eq(occlog.legAvg(rec, 1), nil)
	-- leg 1 (11 -> 12): its waiting people go to stop 2; leg 3 wraps to stop 1
	truthy(occlog.addPass(rec, 1, 50, 4))
	truthy(occlog.addPass(rec, 1, 51, 5))
	eq(occlog.legAvg(rec, 1), 51, "50.5 rounds up")
	eq(table.concat(rec.waits[2], ","), "4,5")
	truthy(occlog.addPass(rec, 3, 100, 7))
	eq(table.concat(rec.waits[1], ","), "7")
	eq(occlog.fullCount(rec, 3), 1)
	-- clamped and floored; a wait not read keeps no value
	truthy(occlog.addPass(rec, 2, 140.7, nil))
	truthy(occlog.addPass(rec, 2, -3, 0 / 0))
	eq(table.concat(rec.legs[2], ","), "100,0")
	eq(#rec.waits[3], 0)
	-- refused: no such leg, no pct
	eq(occlog.addPass(rec, 4, 10, 1), false)
	eq(occlog.addPass(rec, 0, 10, 1), false)
	eq(occlog.addPass(rec, 1.5, 10, 1), false)
	eq(occlog.addPass(rec, 1, nil, 1), false)
	eq(occlog.addPass(rec, 1, 0 / 0, 1), false)
	-- the 11th pass drops the oldest
	local r2 = occlog.newRec({ 1, 2 })
	for i = 1, 11 do occlog.addPass(r2, 1, i, i) end
	eq(#r2.legs[1], occlog.KEEP_PROVISIONAL)
	eq(r2.legs[1][1], 2, "the first pass went")
	eq(r2.legs[1][10], 11)
	eq(#r2.waits[2], 10)
	eq(occlog.laps(r2), 0, "leg 2 has none")
	for _ = 1, 3 do occlog.addPass(r2, 2, 30, 1) end
	eq(occlog.laps(r2), 3, "the least of the legs")
	for _ = 1, 20 do occlog.addPass(r2, 2, 30, 1) end
	eq(occlog.laps(r2), 10, "at most KEEP")
	eq(occlog.waitAvg(r2, 1), 1)
	eq(occlog.waitAvg(occlog.newRec({ 1 }), 1), nil)
	-- the line's average: the legs' averages averaged
	local r3 = occlog.newRec({ 1, 2 })
	occlog.addPass(r3, 1, 10); occlog.addPass(r3, 1, 20); occlog.addPass(r3, 2, 81)
	eq(occlog.lineAvg(r3), 48, "(15 + 81) / 2")
	eq(occlog.lineAvg(occlog.newRec({ 1, 2 })), nil)
	-- one stop: its leg goes back to itself
	local r1 = occlog.newRec({ 5 })
	truthy(occlog.addPass(r1, 1, 40, 2))
	eq(r1.waits[1][1], 2)
	-- no stops, odd stops
	eq(occlog.newRec({}), nil)
	eq(occlog.newRec({ 1, -2 }), nil)
	eq(occlog.newRec({ 1, 2.5 }), nil)
	eq(occlog.newRec(nil), nil)
	eq(occlog.newRec(userdata()), nil)
	eq(occlog.laps(nil), 0)
end)

test("spec 11.40 occlog: encode and decode give the same record; the checksum is the same after encode, decode, encode", function()
	local rec = occlog.newRec({ 77, 78, 79, 78 })
	for i = 1, 12 do occlog.addPass(rec, (i % 4) + 1, i * 9, i) end
	local text = occlog.encode(rec)
	truthy(text:match("^77;78;79;78|"), text)
	local back, dropped = occlog.decode(text)
	eq(dropped, 0)
	eq(occlog.encode(back), text)
	eq(back.sig, rec.sig)
	-- the same stop twice (a figure eight, an out-and-back): legs by position
	eq(#back.legs, 4)
	-- empty legs and stops keep their places
	local e = occlog.newRec({ 1, 2, 3 })
	eq(occlog.encode(e), "1;2;3|;;|;;")
	local d = assert(occlog.decode("1;2;3|;;|;;"))
	eq(#d.legs, 3); eq(#d.legs[2], 0)
	local one = assert(occlog.decode("5||"))
	eq(#one.stops, 1); eq(#one.legs[1], 0)
	-- the checksum of a state through the save form and back
	local st = occlog.newState()
	occlog.set(st, "100", rec)
	occlog.set(st, "200", e)
	local data, bytes, sum = occlog.toSave(st, { token = "a" })
	truthy(bytes > 0)
	local st2, info = occlog.fromSave(data)
	eq(info.empty, false); eq(info.why, nil); eq(info.dropped, 0)
	eq(occlog.checksum(st2), sum)
	local data2, bytes2, sum2 = occlog.toSave(st2, {})
	eq(sum2, sum); eq(bytes2, bytes)
	eq(data2.lines["100"], data.lines["100"])
	-- the same text under another line: another checksum
	local st3 = occlog.newState()
	occlog.set(st3, "300", rec)
	occlog.set(st3, "200", e)
	truthy(occlog.checksum(st3) ~= sum, "moved to another line")
	-- a cyclic table or junk as a record stops and gives what it can
	local cyc = { stops = { 1, 2 }, legs = {}, waits = {} }
	cyc.legs[1] = cyc.legs
	cyc.legs[2] = { cyc, 5, "x", 7 }
	cyc.waits[1] = cyc
	eq(occlog.encode(cyc), "1;2|;5,7|;")
	eq(occlog.encode(nil), nil)
	eq(occlog.encode({ stops = {} }), nil)
	eq(occlog.encode(userdata()), nil)
	-- a fake line's key comes back the same
	local sf = occlog.newState()
	occlog.set(sf, occlog.FAKE .. "12", occlog.newRec({ 1, 2 }))
	local df = occlog.toSave(sf, {})
	local sf2 = occlog.fromSave(df)
	truthy(occlog.get(sf2, "fake:12"), "the fake line's key")
	truthy(occlog.isFake("fake:12") and not occlog.isFake("12") and not occlog.isFake("fake:"))
	eq(occlog.lineId("fake:12"), nil)
	eq(occlog.lineId("12"), 12)
	eq(occlog.lineKey(12), "12")
	eq(occlog.lineKey("fake:3"), "fake:3")
	eq(occlog.lineKey(-1), nil)
	eq(occlog.lineKey("x"), nil)
end)

test("spec 11.40 occlog: fromSave: nil, no v, no lines are empty with no why; another v is dropped; broken lines are unread; bad parts dropped alone", function()
	local st, info = occlog.fromSave(nil)
	eq(info.empty, true); eq(info.why, nil); eq(occlog.count(st), 0)
	-- a key never written: a table with nothing in it, or no v, or no lines
	for _, data in ipairs({ {}, { lines = { ["1"] = "1|;|;" } }, { v = occlog.V }, { meta = { off = true } } }) do
		st, info = occlog.fromSave(data)
		eq(info.empty, true); eq(info.why, nil); eq(info.broken, false); eq(occlog.count(st), 0)
	end
	-- another v: dropped unread, a why for the warn
	st, info = occlog.fromSave({ v = "2", lines = { ["1"] = "1|50|3" } })
	eq(info.empty, true); truthy(tostring(info.why):find("version 2", 1, true)); eq(occlog.count(st), 0)
	eq(info.broken, false)
	-- ours, but lines not a table: broken (the window's unread)
	st, info = occlog.fromSave({ v = occlog.V, lines = "x" })
	eq(info.broken, true); truthy(info.why)
	-- not a table at all
	st, info = occlog.fromSave("x")
	eq(info.broken, true)
	-- userdata whose fields cannot be read: empty (as a key never written)
	st, info = occlog.fromSave(userdata())
	eq(info.empty, true); eq(info.why, nil)
	-- lines that fail to iterate: broken
	local bad = setmetatable({}, { __index = function(_, k) if k == "v" then return occlog.V end if k == "lines" then return userdata() end end })
	st, info = occlog.fromSave(bad)
	eq(info.broken, true); eq(occlog.count(st), 0)
	-- the parts: a line whose legs or stops are not as many as its stops
	-- is dropped whole; a value out of range alone; more than 10 the newest
	local eleven = {}
	for i = 1, 12 do eleven[i] = tostring(i) end
	st, info = occlog.fromSave({ v = occlog.V, meta = { token = "t", writes = 3, junk = {} }, lines = {
		["1"] = "1;2|10,20;30|1;2",
		["2"] = "1;2;3|10;20|1;2;3", -- 2 legs for 3 stops
		["3"] = "1;2|10;20|1", -- 1 stop's waits for 2 stops
		["4"] = "1;2|101,x,-1,50,7.5;|;",
		["5"] = "1;2|" .. table.concat(eleven, ",") .. ";|;",
		["6"] = "no stops|;|;",
		["7"] = 42,
		["x9"] = "1;2|;|;", -- no line key
		[8] = "1;2|;|;", -- a number key
		["fake:1"] = "1|5|",
	} })
	eq(info.empty, false); eq(info.broken, false)
	eq(info.dropped, 6, "2, 3, 6, 7, x9 and the number key")
	truthy(occlog.get(st, "1") and occlog.get(st, "4") and occlog.get(st, "5") and occlog.get(st, "fake:1"))
	eq(table.concat(occlog.get(st, "4").legs[1], ","), "50")
	eq(table.concat(occlog.get(st, "5").legs[1], ","), "3,4,5,6,7,8,9,10,11,12")
	eq(info.droppedValues, 4 + 2)
	eq(info.meta.token, "t"); eq(info.meta.writes, 3); eq(info.meta.junk, nil)
	-- a state read: its texts are not made again until a line changes
	eq(st.encodes, 0)
	occlog.toSave(st, {})
	eq(st.encodes, 0, "unchanged lines keep their texts")
	occlog.addPass(occlog.get(st, "1"), 1, 40, 2)
	occlog.touch(st, "1")
	occlog.toSave(st, {})
	eq(st.encodes, 1, "only the changed line")
	occlog.toSave(st, {})
	eq(st.encodes, 1)
end)

test("spec 11.40 occlog: sameSig and adopt: the same, turned (kept, the same averages), changed (taken again)", function()
	eq(occlog.sameSig({ 1, 2, 3 }, "1;2;3"), "same")
	local how, k = occlog.sameSig({ 1, 2, 3, 4 }, { 3, 4, 1, 2 })
	eq(how, "rotated"); eq(k, 2)
	eq(occlog.sameSig({ 1, 2, 3 }, { 1, 3, 2 }), "different")
	eq(occlog.sameSig({ 1, 2, 3 }, { 1, 2, 3, 4 }), "different")
	eq(occlog.sameSig(nil, { 1 }), "different")
	-- an out-and-back turned to start at its far end
	how, k = occlog.sameSig({ 9, 2, 3, 2 }, { 3, 2, 9, 2 })
	eq(how, "rotated"); eq(k, 2)
	-- a record turned: each leg keeps its values, by its stops
	local rec = occlog.newRec({ 1, 2, 3 })
	occlog.addPass(rec, 1, 10, 5) -- 1 -> 2, waits at 2
	occlog.addPass(rec, 2, 20, 6) -- 2 -> 3, waits at 3
	occlog.addPass(rec, 3, 30, 7) -- 3 -> 1, waits at 1
	local r2, what = occlog.adopt(rec, { 2, 3, 1 })
	eq(what, "rotated")
	eq(r2.sig, "2;3;1")
	eq(occlog.legAvg(r2, 1), 20, "2 -> 3")
	eq(occlog.legAvg(r2, 3), 10, "1 -> 2")
	eq(occlog.waitAvg(r2, 1), 5, "stop 2")
	eq(occlog.waitAvg(r2, 3), 7, "stop 1")
	eq(occlog.lineAvg(r2), occlog.lineAvg(rec))
	eq(rec.sig, "1;2;3", "the old record is not changed")
	-- the same: the same record; changed: a new empty one
	local r3, w3 = occlog.adopt(rec, { 1, 2, 3 })
	eq(w3, "same"); eq(r3, rec)
	local r4, w4 = occlog.adopt(rec, { 1, 2, 4 })
	eq(w4, "reset"); eq(occlog.laps(r4), 0); eq(r4.sig, "1;2;4")
	local r5, w5 = occlog.adopt(nil, { 1 })
	eq(w5, "new"); eq(r5.sig, "1")
	eq(select(2, occlog.adopt(rec, {})), "none")
end)

test("spec 11.40 occlog: roundTrip pairs an out-and-back's legs (i and N+1-i) and its far end; none for a loop, a figure eight, odd stops", function()
	local rt = assert(occlog.roundTrip({ 1, 2, 3, 4, 3, 2 }))
	eq(#rt.pairs, 3)
	eq(rt.pairs[1].go, 1); eq(rt.pairs[1].back, 6)
	eq(rt.pairs[3].go, 3); eq(rt.pairs[3].back, 4)
	eq(rt.turn, 4)
	local two = assert(occlog.roundTrip({ 1, 2 }))
	eq(two.turn, 2); eq(two.pairs[1].back, 2)
	eq(occlog.roundTrip({ 1, 2, 3, 4 }), nil, "a loop")
	eq(occlog.roundTrip({ 1, 2, 3, 2, 4, 2 }), nil, "not mirrored")
	eq(occlog.roundTrip({ 1, 2, 1 }), nil, "odd")
	eq(occlog.roundTrip({ 1 }), nil)
	eq(occlog.roundTrip(nil), nil)
end)

test("spec 11.40 occlog: load, store and readMeta through a made-up gui: failing, nil, an empty table, ours", function()
	local saved = {}
	local fails = false
	local gui = {
		getGuiSaveData = function(k) if fails then error("boom") end return saved[k] end,
		setGuiSaveData = function(k, v) if fails then error("no") end saved[k] = v end,
	}
	-- nothing there yet
	local r = occlog.load(gui)
	eq(r.ok, true); eq(r.empty, true); eq(r.why, nil)
	local okM, meta = occlog.readMeta(gui)
	eq(okM, true); eq(meta, nil)
	-- an empty table (a key never written)
	saved[occlog.KEY] = {}
	r = occlog.load(gui)
	eq(r.ok, true); eq(r.empty, true); eq(r.broken, false)
	okM, meta = occlog.readMeta(gui)
	eq(okM, true); eq(meta, nil)
	-- written and read back
	local st = occlog.newState()
	local rec = occlog.newRec({ 4, 5 })
	occlog.addPass(rec, 1, 60, 3)
	occlog.set(st, "44", rec)
	local ok, err, bytes, sum = occlog.store(gui, st, { token = "tk", writes = 1 })
	eq(ok, true); eq(err, nil)
	eq(saved[occlog.KEY].v, occlog.V)
	eq(saved[occlog.KEY].meta.bytes, bytes)
	eq(saved[occlog.KEY].meta.checksum, sum)
	eq(saved[occlog.KEY].meta.lines, 1)
	r = occlog.load(gui)
	eq(r.ok, true); eq(r.empty, false)
	eq(occlog.legAvg(occlog.get(r.st, "44"), 1), 60)
	eq(occlog.checksum(r.st), sum)
	eq(r.meta.token, "tk")
	okM, meta = occlog.readMeta(gui)
	eq(okM, true); eq(meta.token, "tk"); eq(meta.writes, 1)
	-- getGuiSaveData failing: not ok (nothing may be written over)
	fails = true
	r = occlog.load(gui)
	eq(r.ok, false); truthy(tostring(r.why):find("boom", 1, true))
	okM = occlog.readMeta(gui)
	eq(okM, false)
	ok, err = occlog.store(gui, st, {})
	eq(ok, false); truthy(tostring(err):find("no", 1, true))
	-- no gui at all (no api in the tests): not ok, no error raised
	eq(occlog.load(nil).ok, false)
	eq((occlog.store(nil, st, {})), false)
end)

test("spec 11.40 occlog: the size: a full line's estimate is at least its text; bytes grow with the lines", function()
	local rec = occlog.newRec({ 1234567890, 1234567891, 1234567892 })
	for leg = 1, 3 do for _ = 1, 10 do occlog.addPass(rec, leg, 100, 999) end end
	local st = occlog.newState()
	occlog.set(st, "1234567", rec)
	local b1 = occlog.bytes(st)
	truthy(occlog.fullLineBytes(3) >= #occlog.encode(rec), "the estimate under the text")
	occlog.set(st, "1234568", occlog.newRec({ 1 }))
	truthy(occlog.bytes(st) > b1)
	occlog.remove(st, "1234568")
	eq(occlog.bytes(st), b1)
	eq(occlog.count(st), 1)
	truthy(occlog.MAX_BYTES_PROVISIONAL == 768 * 1024)
end)

test("spec 11.40 S11 occlog: fromSave and load with want decode the wanted lines only; the rest are passed, not dropped", function()
	local st = occlog.newState()
	for _, k in ipairs({ "1", "2", "3" }) do
		local rec = occlog.newRec({ 10, 20 })
		occlog.addPass(rec, 1, 40, 2)
		occlog.set(st, k, rec)
	end
	local data = occlog.toSave(st, { token = "T" })
	local got, info = occlog.fromSave(data, { ["2"] = true, ["9"] = true })
	eq(occlog.count(got), 1)
	truthy(got.lines["2"])
	eq(info.passed, 2)
	eq(info.dropped, 0)
	eq(info.meta.token, "T")
	got, info = occlog.fromSave(data)
	eq(occlog.count(got), 3)
	eq(info.passed, 0)
	local gui = { getGuiSaveData = function() return data end }
	local r = occlog.load(gui, { ["3"] = true })
	eq(r.ok, true)
	eq(occlog.count(r.st), 1)
	eq(r.passed, 2)
	-- not a table: every line read, as before
	got = occlog.fromSave(data, "x")
	eq(occlog.count(got), 3)
end)

test("spec 11.40 S9 occlog: fromSave keeps a whole line's text as read (not made again), makes a line with dropped values again; peek counts and sums the texts with no decode", function()
	local st = occlog.newState()
	for _, k in ipairs({ "1", "2" }) do
		local rec = occlog.newRec({ 10, 20 })
		occlog.addPass(rec, 1, 40, 2)
		occlog.set(st, k, rec)
	end
	local data, bytes, sum = occlog.toSave(st, { token = "T" })
	local encodes, keep = 0, occlog.encode
	occlog.encode = function(...) encodes = encodes + 1 return keep(...) end
	local got = occlog.fromSave(data)
	occlog.encode = keep
	eq(encodes, 0)
	eq(next(got.dirty), nil)
	eq(got.texts["1"], data.lines["1"])
	eq(occlog.bytes(got), bytes)
	eq(occlog.checksum(got), sum)
	eq(occlog.changed(got), false)
	-- a value out of range: dropped, the line's text made again
	data.lines["2"] = data.lines["2"]:gsub("40", "400")
	local got2, info = occlog.fromSave(data)
	eq(info.droppedValues, 1)
	truthy(got2.texts["2"] ~= data.lines["2"])
	eq(occlog.decode(got2.texts["2"]).legs[1][1], nil)
	-- peek: the lines as they are; another v, a failing read
	data.lines["2"] = keep(st.lines["2"])
	local gui = { getGuiSaveData = function() return data end }
	local decodes, keepD = 0, occlog.decode
	occlog.decode = function(...) decodes = decodes + 1 return keepD(...) end
	local p = occlog.peek(gui)
	occlog.decode = keepD
	eq(decodes, 0)
	eq(p.ok, true)
	eq(p.lines, 2)
	eq(p.checksum, sum)
	eq(p.meta.token, "T")
	p = occlog.peek({ getGuiSaveData = function() return { v = "0", lines = {} } end })
	eq(p.lines, 0)
	eq(p.why, "version 0")
	eq(occlog.peek({ getGuiSaveData = function() error("x") end }).ok, false)
	eq(occlog.peek({ getGuiSaveData = function() return nil end }).lines, 0)
end)

test("spec 11.40 10: no content file but occlog.lua names the occupancy key or reads or writes it", function()
	local fh = assert(io.popen('find "' .. root .. '/content" -name "*.lua"'))
	local n, found = 0, false
	for path in fh:lines() do
		local f = assert(io.open(path))
		local src = f:read("*a")
		f:close()
		n = n + 1
		if path:match("/occlog%.lua$") then
			found = true
			truthy(src:find('"hummer_bus_hub_planner.occupancy"', 1, true), "occlog.lua's key")
		else
			eq(src:find("hummer_bus_hub_planner.occupancy", 1, true), nil, path .. " names the key")
			eq(src:find("occlog.KEY", 1, true), nil, path .. " uses occlog.KEY")
			for call in src:gmatch("[gs]etGuiSaveData%b()") do
				truthy(not call:lower():find("occ", 1, true), path .. ": " .. call)
			end
		end
	end
	fh:close()
	truthy(n > 5 and found, "occlog.lua not found")
end)


------------------------------------------------------------------------
-- spec 11.40 S8: the occupancy record's round (occrec.lua)
------------------------------------------------------------------------

-- A made-up game for the round: lines (id -> { stops, vehicles }), the
-- vehicles' reads (id -> { state, stopIndex, dep, cap, pax, carrier }),
-- the waiting people (line:idx -> n) and a clock that goes on step µs at
-- each read (the work a read takes).
local function occGame(opts)
	opts = opts or {}
	local g = { t = 0, step = opts.step or 10, lines = {}, veh = {}, wait = {}, reads = 0, listFails = false,
		listEmpty = false, logs = {}, clockOff = false, paxReads = 0 }
	g.env = {
		now = function()
			if g.clockOff then return nil end
			g.t = g.t + g.step
			return g.t
		end,
		lines = function()
			if g.listFails then error("list boom") end
			if g.listEmpty then return {} end
			local out = {}
			for id in pairs(g.lines) do out[#out + 1] = id end
			table.sort(out)
			return out
		end,
		lineInfo = function(id)
			local l = g.lines[id]
			if not l then return nil end
			return { stops = l.stops }
		end,
		lineVehicles = function(id)
			local l = g.lines[id]
			return l and l.vehicles or nil
		end,
		vehicle = function(v)
			g.reads = g.reads + 1
			local x = g.veh[v]
			if not x then return nil end
			return { state = x.state, stopIndex = x.stopIndex, dep = x.dep, cap = x.cap, carrier = x.carrier or "road" }
		end,
		pax = function(v) g.paxReads = g.paxReads + 1 return g.veh[v] and g.veh[v].pax end,
		waiting = function(line, idx) return g.wait[line .. ":" .. idx] or 0 end,
		gameTime = function() return 1234 end,
		log = function(key, msg, level) g.logs[#g.logs + 1] = { key = key, msg = msg, level = level } end,
	}
	return g
end

-- frames until the round has read the list and every vehicle once (time
-- moves on past the rest between frames)
local function occFrames(S, g, k, gap)
	for _ = 1, k or 1 do
		occrec.frame(S, g.env)
		g.t = g.t + (gap or 2e6)
	end
end

-- a departure: the vehicle left the stop before stopIndex and runs on
local function depart(g, v, stopIndex, pax)
	local x = g.veh[v]
	x.dep, x.stopIndex, x.state = x.dep + 100, stopIndex, occrec.STATE_MOVING
	if pax then x.pax = pax end
end

test("spec 11.40 occrec: a departure seen moving counts its leg once with the occupancy and the next stop's waiting", function()
	local g = occGame()
	g.lines[500] = { stops = { 11, 12, 13 }, vehicles = { 1 } }
	g.veh[1] = { state = 2, stopIndex = 0, dep = 1000, cap = 40, pax = 0 }
	g.wait["500:1"] = 6
	local S = occrec.new()
	occFrames(S, g, 3)
	eq(S.counts.passes, 0, "first seen: nothing counted")
	eq(occlog.get(S.st, "500"), nil, "no record before a pass")
	-- leaves stop 0 (11) with 30 of 40 on board: leg 1, waiting at stop 12
	depart(g, 1, 1, 30)
	occFrames(S, g, 1)
	eq(S.counts.passes, 1)
	local rec = assert(occlog.get(S.st, "500"))
	eq(table.concat(rec.legs[1], ","), "75")
	eq(table.concat(rec.waits[2], ","), "6")
	local lp = S.lastPass["500"]
	eq(lp.vehicle, 1); eq(lp.leg, 1); eq(lp.pct, 75); eq(lp.pax, 30); eq(lp.cap, 40)
	eq(lp.dep, g.veh[1].dep); eq(lp.stopIndex, 1); eq(lp.waitStop, 12); eq(lp.wait, 6); eq(lp.gameTime, 1234)
	truthy(occlog.changed(S.st), "marked for the next write")
	-- read again with no departure since: no second count
	occFrames(S, g, 3)
	eq(S.counts.passes, 1)
	-- full: 50 of 40 is 100; the last leg (13 -> 11) wraps to stop 11
	depart(g, 1, 2, 50)
	occFrames(S, g, 1)
	depart(g, 1, 0, 10)
	occFrames(S, g, 1)
	eq(table.concat(rec.legs[2], ","), "100")
	eq(occlog.fullCount(rec, 2), 1)
	eq(table.concat(rec.legs[3], ","), "25")
	eq(#rec.waits[1], 1, "leg 3 leads to stop 1")
	eq(S.counts.skipped, 0)
end)

test("spec 11.40 occrec: found at a stop after a departure is skipped; departures beyond one are skipped; no seats is noSeat", function()
	local g = occGame()
	g.lines[500] = { stops = { 11, 12, 13, 14 }, vehicles = { 1, 2 } }
	g.veh[1] = { state = 2, stopIndex = 0, dep = 1000, cap = 40, pax = 0 }
	g.veh[2] = { state = 2, stopIndex = 0, dep = 1000, cap = 0, pax = 0, carrier = "road" }
	local S = occrec.new()
	occFrames(S, g, 2)
	-- vehicle 1 left stop 0 and is at stop 1 already: one skipped
	g.veh[1].dep, g.veh[1].stopIndex, g.veh[1].state = 1100, 1, 2
	occFrames(S, g, 1)
	eq(S.counts.skipped, 1); eq(S.counts.passes, 0)
	-- then three stops on, moving: two skipped and the leg it is on counted
	g.veh[1].dep, g.veh[1].stopIndex, g.veh[1].state = 1200, 0, occrec.STATE_MOVING
	occFrames(S, g, 1)
	eq(S.counts.skipped, 3); eq(S.counts.passes, 1)
	eq(#occlog.get(S.st, "500").legs[4], 1, "3 -> 0 is leg 4")
	-- a truck (no seats): not a pass, no record from it, its people not read
	g.paxReads = 0
	depart(g, 2, 1, 0)
	occFrames(S, g, 1)
	eq(S.counts.noSeat, 1)
	eq(g.paxReads, 0, "no people read for a vehicle with no seats")
	eq(S.counts.passes, 1)
	-- the window counts them too
	g.t = g.t + 11e6
	occFrames(S, g, 1)
	eq(S.last.passes, 1); eq(S.last.skipped, 3)
	-- 3 skipped of 4: one warn, not one each window
	local warns = 0
	for _, l in ipairs(g.logs) do if l.key == "occ:skipped" then warns = warns + 1 end end
	eq(warns, 1)
end)

test("spec 11.40 occrec: a vehicle whose last departure is not read is counted apart (departures) and said once; nothing counted (BHP-84)", function()
	local g = occGame()
	g.lines[500] = { stops = { 11, 12, 13 }, vehicles = { 1, 2 } }
	g.veh[1] = { state = 1, stopIndex = 1, dep = nil, cap = 40, pax = 10 }
	g.veh[2] = { state = 1, stopIndex = 2, dep = nil, cap = 40, pax = 10 }
	local S = occrec.new()
	occFrames(S, g, 4)
	truthy((S.counts.failures.departures or 0) >= 2, "not counted apart")
	eq(S.counts.failures.vehicle, nil, "mixed with the vehicles not read")
	eq(S.counts.passes, 0)
	local warns = 0
	for _, l in ipairs(g.logs) do if l.key == "occ:departures" then warns = warns + 1 end end
	eq(warns, 1, "said once")
end)

test("spec 11.40 occrec: a vehicle moved to another line, a stopIndex past the stops, a vehicle not read: not counted", function()
	local g = occGame()
	g.lines[500] = { stops = { 11, 12 }, vehicles = { 1 } }
	g.lines[600] = { stops = { 21, 22, 23 }, vehicles = {} }
	g.veh[1] = { state = 2, stopIndex = 0, dep = 1000, cap = 40, pax = 4 }
	local S = occrec.new()
	occFrames(S, g, 2)
	-- moved to line 600 (the list read again) and left a stop: seen anew
	g.lines[500].vehicles, g.lines[600].vehicles = {}, { 1 }
	g.t = g.t + 11e6
	depart(g, 1, 1)
	occFrames(S, g, 3)
	eq(S.counts.passes, 0, "moved: not counted")
	depart(g, 1, 2)
	occFrames(S, g, 1)
	eq(S.counts.passes, 1, "counted from its next departure on")
	-- a stopIndex the list's stops do not have
	g.veh[1].dep, g.veh[1].stopIndex = g.veh[1].dep + 100, 7
	occFrames(S, g, 1)
	eq(S.counts.passes, 1)
	eq(S.counts.failures.stopIndex, 1)
	eq(S.prev[1], nil, "seen anew")
	-- not read
	g.veh[1] = nil
	occFrames(S, g, 1)
	truthy((S.counts.failures.vehicle or 0) >= 1)
end)

test("spec 11.40 occrec: the budget stops a frame; the rest holds the next round; no clock reads one unit a frame", function()
	local g = occGame({ step = 100 })
	local vs = {}
	for v = 1, 30 do
		vs[#vs + 1] = v
		g.veh[v] = { state = 2, stopIndex = 0, dep = 1000, cap = 40, pax = 0 }
	end
	g.lines[500] = { stops = { 11, 12 }, vehicles = vs }
	local S = occrec.new()
	-- the list: the lines, then the one line (2 units)
	occrec.frame(S, g.env)
	eq(#S.veh, 30)
	-- each read takes 100 µs on this clock: within 300 µs, a few reads
	g.reads = 0
	occrec.frame(S, g.env)
	truthy(g.reads >= 1 and g.reads <= 3, "reads in one frame: " .. g.reads)
	-- round to the end
	for _ = 1, 40 do occrec.frame(S, g.env) end
	eq(S.counts.rounds, 1)
	-- within 1 s of the round's start: no new round
	local before = g.reads
	occrec.frame(S, g.env)
	eq(g.reads, before, "resting")
	truthy(S.lastRoundAt ~= nil, "the round's start kept for the rest")
	g.t = g.t + occrec.REST_S_PROVISIONAL * 1e6
	occrec.frame(S, g.env)
	truthy(g.reads > before, "a new round after the rest")
	-- busy counts the frames that read; the resting ones are not busy
	local w = S.win
	truthy(#w.busy < w.frames, "a frame that read nothing is not busy")
	truthy(#w.busy >= 1)
	-- no clock: one unit a frame, a warn once
	local g2 = occGame()
	g2.lines[1] = { stops = { 1, 2 }, vehicles = { 1, 2, 3 } }
	for v = 1, 3 do g2.veh[v] = { state = 2, stopIndex = 0, dep = 1, cap = 4, pax = 0 } end
	g2.clockOff = true
	local S2 = occrec.new()
	eq(occrec.frame(S2, g2.env), 1)
	eq(occrec.frame(S2, g2.env), 1)
	g2.reads = 0
	eq(occrec.frame(S2, g2.env), 1)
	eq(g2.reads, 1)
	occrec.frame(S2, g2.env)
	local warns = 0
	for _, l in ipairs(g2.logs) do if l.key == "occ:clock" then warns = warns + 1 end end
	eq(warns, 1)
	-- a clock that does not move: at most STALL_UNITS units
	local g3 = occGame({ step = 0 })
	local many = {}
	for v = 1, 200 do many[v] = v; g3.veh[v] = { state = 2, stopIndex = 0, dep = 1, cap = 4, pax = 0 } end
	g3.lines[1] = { stops = { 1, 2 }, vehicles = many }
	local S3 = occrec.new()
	occrec.frame(S3, g3.env)
	g3.reads = 0
	occrec.frame(S3, g3.env)
	eq(g3.reads, occrec.STALL_UNITS)
end)

test("spec 11.40 occrec: a list not read or empty takes nothing out; a line whose LINE is gone goes; a fake line stays; 0 vehicles keep the record", function()
	local g = occGame()
	g.lines[500] = { stops = { 11, 12 }, vehicles = { 1 } }
	g.lines[600] = { stops = { 21, 22 }, vehicles = {} }
	g.veh[1] = { state = 2, stopIndex = 0, dep = 1000, cap = 40, pax = 8 }
	local S = occrec.new()
	occlog.set(S.st, "fake:1", occlog.newRec({ 1, 2 }))
	occlog.set(S.st, "600", occlog.newRec({ 21, 22 }))
	occFrames(S, g, 2)
	depart(g, 1, 1)
	occFrames(S, g, 1)
	truthy(occlog.get(S.st, "500"))
	-- the list fails, then is empty: nothing goes
	g.lines[500] = nil
	g.listFails = true
	g.t = g.t + 11e6
	occFrames(S, g, 2)
	truthy(occlog.get(S.st, "500"), "the list not read")
	eq(S.counts.failures.lines, 1)
	g.listFails, g.listEmpty = false, true
	g.t = g.t + 11e6
	occFrames(S, g, 2)
	truthy(occlog.get(S.st, "500"), "an empty list")
	eq(S.counts.failures["lines empty"], 1)
	-- read, 500 not in it and its LINE not there: it goes; the fake stays;
	-- 600 (0 vehicles) stays
	g.listEmpty = false
	g.t = g.t + 11e6
	occFrames(S, g, 3)
	eq(occlog.get(S.st, "500"), nil, "gone")
	truthy(occlog.get(S.st, "fake:1"), "the fake line stays")
	truthy(occlog.get(S.st, "600"), "0 vehicles: kept")
	eq(S.counts.removed, 1)
	-- a line missing from the list but whose LINE still reads: kept
	occlog.set(S.st, "700", occlog.newRec({ 1, 2 }))
	local keepInfo = g.env.lineInfo
	g.env.lineInfo = function(id) if id == 700 then return { stops = { 1, 2 } } end return keepInfo(id) end
	g.t = g.t + 11e6
	occFrames(S, g, 3)
	truthy(occlog.get(S.st, "700"))
	g.env.lineInfo = keepInfo
end)

test("spec 11.40 occrec: a line of another carrier is out until the next list; past the cap no new line; paused reads nothing", function()
	local g = occGame()
	g.lines[500] = { stops = { 11, 12 }, vehicles = { 1, 2 } }
	g.veh[1] = { state = 2, stopIndex = 0, dep = 1000, cap = 40, pax = 8, carrier = "rail" }
	g.veh[2] = { state = 2, stopIndex = 0, dep = 1000, cap = 40, pax = 8, carrier = "rail" }
	local S = occrec.new()
	occFrames(S, g, 3)
	depart(g, 1, 1); depart(g, 2, 1)
	occFrames(S, g, 2)
	eq(S.counts.passes, 0)
	eq(occlog.get(S.st, "500"), nil)
	truthy(S.counts.notRunning >= 1)
	g.reads = 0
	S.listAt = g.t -- (as if the list was just read: no new list in these frames)
	occFrames(S, g, 2, 1.1e6)
	eq(g.reads, 0, "the line's vehicles are not read until the list is read again")
	g.t = g.t + 11e6
	occFrames(S, g, 1)
	truthy(g.reads > 0, "read again after the next list")
	-- the cap: a state as big as the cap takes no new line
	local g2 = occGame()
	g2.lines[500] = { stops = { 11, 12 }, vehicles = { 1 } }
	g2.veh[1] = { state = 2, stopIndex = 0, dep = 1000, cap = 40, pax = 8 }
	local S2 = occrec.new()
	local big = occlog.newRec({ 1 })
	big.stops = {}
	for i = 1, 70000 do big.stops[i] = 1000000000 + i end
	big.legs, big.waits = {}, {}
	for i = 1, #big.stops do big.legs[i], big.waits[i] = {}, {} end
	occlog.set(S2.st, "fake:big", big) -- (fake: the list read does not take it out)
	truthy(occlog.bytes(S2.st) > occlog.MAX_BYTES_PROVISIONAL - 200)
	occFrames(S2, g2, 2)
	depart(g2, 1, 1)
	occFrames(S2, g2, 1)
	eq(occlog.get(S2.st, "500"), nil, "no new line past the cap")
	eq(S2.counts.capped, 1)
	-- paused: nothing read, the interval still counted; started again, the
	-- departures while paused are not counted
	local g3 = occGame()
	g3.lines[500] = { stops = { 11, 12 }, vehicles = { 1 } }
	g3.veh[1] = { state = 2, stopIndex = 0, dep = 1000, cap = 40, pax = 8 }
	local S3 = occrec.new()
	occFrames(S3, g3, 2)
	truthy(occrec.setPaused(S3, true))
	eq(occrec.setPaused(S3, true), false, "already")
	depart(g3, 1, 1)
	g3.reads = 0
	local frames0, ints, busy0 = S3.win.frames, #S3.win.int, #S3.win.busy
	occFrames(S3, g3, 3, 1e5) -- (within one window)
	eq(g3.reads, 0)
	eq(S3.win.frames, frames0 + 3)
	eq(#S3.win.int, ints + 3, "the interval counted while paused")
	eq(#S3.win.busy, busy0, "no work while paused")
	truthy(occrec.setPaused(S3, false))
	occFrames(S3, g3, 2)
	eq(S3.counts.passes, 0, "the departure while paused")
	depart(g3, 1, 0)
	occFrames(S3, g3, 1)
	eq(S3.counts.passes, 1, "counted from the next one")
end)

test("spec 11.40 occrec: a line's stops turned keep its record turned, changed take it again; its vehicles' next departure is not counted", function()
	local g = occGame()
	g.lines[500] = { stops = { 11, 12, 13 }, vehicles = { 1 } }
	g.veh[1] = { state = 2, stopIndex = 0, dep = 1000, cap = 40, pax = 20 }
	local S = occrec.new()
	occFrames(S, g, 2)
	depart(g, 1, 1)
	occFrames(S, g, 1)
	local rec = occlog.get(S.st, "500")
	eq(table.concat(rec.legs[1], ","), "50")
	-- turned to start at 12 (the hub put first): kept, turned. The line
	-- written back, the vehicle departs before the round reads it: that
	-- departure is not counted (its stopIndex is of the new order)
	g.lines[500].stops = { 12, 13, 11 }
	depart(g, 1, 1)
	g.t = g.t + 11e6
	occFrames(S, g, 2)
	eq(S.counts.rotations, 1)
	rec = occlog.get(S.st, "500")
	eq(rec.sig, "12;13;11")
	eq(table.concat(rec.legs[3], ","), "50", "11 -> 12 is leg 3 now")
	eq(S.counts.passes, 1, "the departure across the turn: seen anew")
	depart(g, 1, 2)
	occFrames(S, g, 1)
	eq(S.counts.passes, 2, "the next one is counted")
	eq(#rec.legs[2], 1, "13 -> 11 is leg 2")
	-- changed (a stop added): taken again, empty; the departure across it
	-- not counted either
	g.lines[500].stops = { 12, 13, 14, 11 }
	depart(g, 1, 3)
	g.t = g.t + 11e6
	occFrames(S, g, 2)
	eq(S.counts.resets.n, 1); eq(S.counts.resets.last, 500)
	eq(occlog.laps(occlog.get(S.st, "500")), 0)
	eq(occlog.get(S.st, "500").sig, "12;13;14;11")
	eq(S.lastPass["500"], nil)
	eq(S.counts.passes, 2, "seen anew after the reset")
	depart(g, 1, 0)
	occFrames(S, g, 1)
	eq(S.counts.passes, 3)
	-- info lines, not warns
	local infos = 0
	for _, l in ipairs(g.logs) do if l.level == "info" then infos = infos + 1 end end
	eq(infos, 2)
	-- view: the e2e's numbers
	local v = occrec.view(S)
	eq(v.rotations, 1); eq(v.resets.n, 1); eq(v.passes, 3); eq(v.budgetUs, 300); eq(v.restS, occrec.REST_S_PROVISIONAL)
	eq(v.lines, 1)
end)

test("spec 11.40 occlog: changed stays until a write goes through; reading bytes or checksum does not clear it; estimateBytes makes no text", function()
	local st = occlog.newState()
	eq(occlog.changed(st), false)
	local rec = occlog.newRec({ 1, 2 })
	occlog.set(st, "1", rec)
	truthy(occlog.changed(st))
	occlog.bytes(st); occlog.checksum(st); occlog.toSave(st, {})
	truthy(occlog.changed(st), "a read is no write")
	local fails = true
	local gui = { getGuiSaveData = function() return nil end,
		setGuiSaveData = function() if fails then error("no") end end }
	eq((occlog.store(gui, st, {})), false)
	truthy(occlog.changed(st), "a failed write")
	fails = false
	eq((occlog.store(gui, st, {})), true)
	eq(occlog.changed(st), false)
	occlog.addPass(rec, 1, 50, 1)
	occlog.touch(st, "1")
	truthy(occlog.changed(st))
	occlog.store(gui, st, {})
	occlog.remove(st, "1")
	truthy(occlog.changed(st), "a line gone is a change")
	occlog.remove(st, "nothing")
	-- read from the save: not changed
	local st2 = occlog.fromSave({ v = occlog.V, lines = { ["5"] = "1;2|;|;" } })
	eq(occlog.changed(st2), false)
	-- estimateBytes: a new line at its full size, no text made
	local e0 = st2.encodes
	local before = occlog.estimateBytes(st2)
	eq(before, occlog.bytes(st2))
	occlog.set(st2, "6", occlog.newRec({ 1, 2, 3 }))
	eq(occlog.estimateBytes(st2), before + occlog.fullLineBytes(3))
	eq(st2.encodes, e0, "no text made")
	-- the running total follows removes and remakes
	occlog.remove(st2, "5")
	eq(occlog.bytes(st2), 64 + #occlog.encode(occlog.get(st2, "6")) + #"6" + 8)
end)

test("spec 11.40 occrec: past the cap a pass makes no text and warns once; the list is read a unit at a time, not again mid-round", function()
	local g = occGame()
	g.lines[500] = { stops = { 11, 12 }, vehicles = { 1 } }
	g.lines[600] = { stops = { 21, 22 }, vehicles = { 2 } }
	g.veh[1] = { state = 2, stopIndex = 0, dep = 1000, cap = 40, pax = 8 }
	g.veh[2] = { state = 2, stopIndex = 0, dep = 1000, cap = 40, pax = 8 }
	local S = occrec.new()
	local big = { stops = {}, legs = {}, waits = {} }
	for i = 1, 70000 do big.stops[i] = 1000000000 + i; big.legs[i] = {}; big.waits[i] = {} end
	occlog.set(S.st, "fake:big", big)
	occlog.bytes(S.st) -- (its text made once, as a write would)
	occFrames(S, g, 2)
	local enc = S.st.encodes
	for k = 1, 3 do
		depart(g, 1, k % 2)
		occFrames(S, g, 1)
	end
	eq(S.counts.capped, 3)
	eq(S.st.encodes, enc, "no text made in the round")
	local warns = 0
	for _, l in ipairs(g.logs) do if l.key == "occ:cap" then warns = warns + 1 end end
	eq(warns, 1)
	-- many lines, reads of 100 µs: the list takes several frames, and the
	-- round goes on with the old list until it is done
	local g2 = occGame({ step = 100 })
	for id = 1, 40 do g2.lines[id] = { stops = { id, id + 1 }, vehicles = { id } }; g2.veh[id] = { state = 2, stopIndex = 0, dep = 1, cap = 4, pax = 0 } end
	local S2 = occrec.new()
	occrec.frame(S2, g2.env)
	truthy(S2.build ~= nil, "not all of the list in one frame")
	eq(#S2.veh, 0, "the new list taken only when done")
	for _ = 1, 40 do occrec.frame(S2, g2.env) end
	eq(S2.build, nil)
	eq(#S2.veh, 40)
	eq(S2.counts.lists, 1)
	-- mid-round, past the list's time: the list is not read again
	g2.t = g2.t + 2e6
	occrec.frame(S2, g2.env) -- a round starts
	truthy(S2.cursor > 1, "mid-round")
	g2.t = g2.t + 11e6
	occrec.frame(S2, g2.env)
	eq(S2.counts.lists, 1, "not mid-round")
	eq(S2.build, nil)
	-- the round ends: the list is read again right then, before the next
	for _ = 1, 40 do occrec.frame(S2, g2.env) end
	eq(S2.counts.lists, 2, "read again between two rounds")
	-- a record of a line gone is asked about a unit of its own
	local g3 = occGame()
	g3.lines[1] = { stops = { 1, 2 }, vehicles = {} }
	local S3 = occrec.new()
	occlog.set(S3.st, "77", occlog.newRec({ 1, 2 }))
	occlog.set(S3.st, "78", occlog.newRec({ 1, 2 }))
	occFrames(S3, g3, 1)
	eq(occlog.get(S3.st, "77"), nil)
	eq(occlog.get(S3.st, "78"), nil)
	eq(S3.counts.removed, 2)
end)

test("spec 11.40 occrec: the window's numbers: work, int, busy, over2ms; quantiles", function()
	eq(occrec.quantile({ 5, 1, 3 }, 0.5), 3)
	eq(occrec.quantile({}, 0.5), nil)
	eq(occrec.quantile({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20 }, 0.95), 19)
	local sm = occrec.summary({ frames = 3, work = { 100, 3000, 50 }, int = { 14000, 15000 }, busy = { 100, 3000 },
		over = 1, passes = 2, skipped = 0, sweeps = 2, sweepUs = 2e5 })
	eq(sm.max, 3000); eq(sm.over2ms, 1); eq(sm.over2msWindow, true)
	eq(sm.busy.frames, 2); eq(sm.int.p50, 14000); eq(sm.sweepS, 0.1)
	eq(occrec.summary(nil), nil)
end)

-- spec 11.44 (5.7 7): the trams' graph and its costs (lanes.tramGraph),
-- on towns of the forms measured 2026-12-13 (tests/tramtown.lua)
do
	local lanes = require(P .. "lanes.lua")
	local town = dofile(root .. "/tests/tramtown.lua")
	local function key(p) return lanes.nodeKey(p.entity, p.index) end
	local function both(p) return { key(p.fwd), key(p.back) } end
	local function ids(w)
		local out = {}
		for _, e in ipairs(w and w.edges or {}) do out[#out + 1] = e.id end
		return table.concat(out, ",")
	end
	local function way(r, streets, a, b, opts)
		opts = opts or {}
		local g = lanes.tramGraph(r, { streets = streets, predict = opts.predict })
		local c = lanes.costs(g, { route = opts.route or { turn = 0, homes = 0, hub = 0, track = 0 }, streets = streets,
			maxSpeed = opts.maxSpeed })
		return lanes.search(g, c, a, b), g, c
	end

	test("spec 11.44 tram graph: lanes with TRAM; a street to lay by its kerb lanes (one side when one-way); none on a construction's street or one with two tram lanes one way; junction turns only where a road join or a tram-only street is, never back; a U-turn only at a dead end; nil, empty, loop, userdata", function()
		-- a cross at 1: 10 with track, 20 without (2 lanes a way), 30 one
		-- way without, 40 trams only; 50 a construction's, 60 two tram
		-- lanes a way, off 20's end
		local nodes = { [1] = { 0, 0 }, [2] = { -100, 0 }, [3] = { 100, 0 }, [4] = { 0, 100 }, [5] = { 0, -100 },
			[6] = { 200, 0 }, [7] = { 100, 100 } }
		local r, streets = town.make(nodes, {
			{ id = 10, node0 = 2, node1 = 1, tram = "both" },
			{ id = 20, node0 = 1, node1 = 3, lanes = 2 },
			{ id = 30, node0 = 1, node1 = 4, oneway = true, lanes = 2 },
			{ id = 40, node0 = 5, node1 = 1, tram = "only" },
			{ id = 50, node0 = 3, node1 = 6, con = true },
			{ id = 60, node0 = 3, node1 = 7, tram = "fwd", lanes = 2 },
		})
		-- 60: two tram lanes one way, none back
		for _, e in ipairs(r.entities) do
			if e.entity == 60 then for _, l in ipairs(e.lanes) do l.tram = l.fromE == 3 end end
		end
		local g = lanes.tramGraph(r, { streets = streets })
		local by = {}
		for _, e in ipairs(g.edges) do
			by[e.entity] = by[e.entity] or {}
			table.insert(by[e.entity], e)
		end
		eq(#by[10], 2); eq(by[10][1].lay, nil)
		eq(#by[20], 2, "the kerb lane each way, not the two inner ones")
		for _, e in ipairs(by[20]) do eq(e.lay, true); eq(e.offset, -6, "the outermost") end
		eq(#by[30], 1, "one way: one side")
		eq(by[30][1].lay, true); eq(by[30][1].offset, -2, "the right kerb of a one-way street")
		eq(#by[40], 2, "trams alone: its lanes are there")
		eq(by[50], nil, "a construction's street")
		eq(#by[60], 2, "two tram lanes one way: its own lanes only, nothing laid the other way")
		for _, e in ipairs(by[60]) do eq(e.lay, nil) end
		-- the turns at 1: 10 <-> 40 are there; 20 and 30 with each other,
		-- with 10 (road lanes) and with 40 (trams only): predicted
		local function turns(n)
			local real, made = 0, 0
			for _, e in ipairs(by[n] or {}) do
				eq(e.back, nil, "never back at a junction")
				if e.lay then made = made + 1 else real = real + 1 end
			end
			return real, made
		end
		local real, made = turns(1)
		eq(real, 2, "10 <-> 40")
		-- into 20 from 10 and 40, out of 20 to 10 and 40, into 30 from 10, 20, 40
		eq(made, 7)
		-- no turn back on any street at 1: every way out of 10's end goes on
		for _, e in ipairs(by[1]) do
			truthy(e.index ~= nil)
		end
		-- at 3 the street 20 meets 60 (two lanes: not told) and 50: none
		eq(by[3], nil)
		eq(g.tram.lay, 3); eq(g.tram.turns, 7); eq(g.tram.hubPredicted, 0)
		-- a dead end: 10's (track there) and 2 only; 5 (trams only) has none
		eq(#by[2], 1); eq(by[2][1].back, true); eq(by[2][1].lay, nil)
		eq(by[5], nil)
		eq(g.tram.deadEnds, 1)
		-- two streets no road vehicle turns between (noJoin): no turn, as
		-- the game makes none there (withRoad false)
		local r2, s2 = town.make({ [1] = { 0, 0 }, [2] = { 100, 0 }, [3] = { 200, 0 } }, {
			{ id = 10, node0 = 1, node1 = 2, tram = "both", noJoin = true }, { id = 20, node0 = 2, node1 = 3 } })
		for _, e in ipairs(lanes.tramGraph(r2, { streets = s2 }).edges) do truthy(e.entity ~= 2, "a turn no road vehicle makes") end
		-- a street the window did not read (none of opts.streets): not laid
		eq(lanes.tramGraph(r2, {}).tram.lay, 0)
		-- a junction whose lanes go on to a street not read is no dead end
		local r3, s3 = town.make({ [1] = { 0, 0 }, [2] = { 100, 0 } }, { { id = 10, node0 = 1, node1 = 2 } })
		for _, e in ipairs(r3.entities) do
			if e.entity == 2 then
				table.insert(e.lanes, { index = 1, fromE = 2, fromI = 0, toE = 2, toI = 77, length = 10, bus = true, road = true,
					tram = false })
			end
		end
		eq(lanes.tramGraph(r3, { streets = s3 }).tram.deadEnds, 1, "1 only")
		-- the bus graph of the same read has the BUS lanes alone
		local b = lanes.build(r)
		for _, e in ipairs(b.edges) do truthy(e.entity ~= 40, "a trams-only street is in no bus's graph") end
		eq(b.entities.street, 5)
		-- with traffic on the left: the lane laneWants takes, the kerb's (the
		-- test below sets the two side by side)
		local r4, s4 = town.make({ [1] = { 0, 0 }, [2] = { 100, 0 } }, { { id = 10, node0 = 1, node1 = 2, lanes = 2 } })
		for _, e in ipairs(r4.entities) do for _, l in ipairs(e.lanes) do l.offset = -l.offset end end
		for _, e in ipairs(lanes.tramGraph(r4, { streets = s4 }).edges) do
			if e.kind == "street" then eq(e.offset, 6) end
		end
		-- nil, empty, junk, a lane to its own node, a cycle, userdata
		local ud = newproxy and newproxy(false) or io.stdout
		local cyc = {}
		cyc.entities, cyc.trams, cyc[1] = cyc, true, cyc
		for _, bad in ipairs({ false, "x", {}, { entities = {} }, { entities = { ud }, trams = true }, cyc,
			{ trams = true, entities = { { entity = 1, kind = "street", lanes = { ud, cyc, { index = 0 } } } } } }) do
			eq(#lanes.tramGraph(bad, { streets = cyc, predict = ud }).edges, 0)
		end
		eq(#lanes.tramGraph(nil).edges, 0)
		eq(#lanes.tramGraph({ entities = r.entities }, { streets = streets }).edges, 0, "a read without the trams' lanes")
		local ring = { trams = true, entities = { { entity = 9, kind = "street", lanes = {
			{ index = 0, fromE = 1, fromI = 0, toE = 1, toI = 0, length = 5, road = true, bus = true, tram = true },
			{ index = 1, fromE = 9, fromI = 0, toE = 9, toI = 0, length = 5, road = true, bus = true } } } } }
		local g5 = lanes.tramGraph(ring, { streets = { { id = 9, node0 = 1, node1 = 1 } } })
		eq(#g5.edges, 1); eq(g5.loops, 1)
	end)

	test("spec 11.44 tram graph: the lane of a street to lay is the one the build lays the track on (track.laneWants), each way, one way and both, one to three lanes a way, with traffic on the right and on the left", function()
		-- A street's laneConfigs from the left kerb to the right one, looking
		-- from node0 (track.lua), 4 m apart: with traffic on the right the
		-- way back is on the left. The lanes' offset is to the left of their
		-- own way [計測: -2 each way on the right; on the left +, and the
		-- configs from the left kerb too, the two ways changed over]. A
		-- one-way street's side is the town's (opts.left, laneWants' left)
		local M = track.MODES
		local function set(m) return { [m] = true, [M.CAR] = true } end
		for _, leftTraffic in ipairs({ false, true }) do
			for _, c in ipairs({ { 1, 1 }, { 2, 2 }, { 3, 3 }, { 1, 2 }, { 2, 1 }, { 1, 0 }, { 2, 0 }, { 3, 0 }, { 0, 2 } }) do
				local configs = {}
				local function add(n, fwd) for _ = 1, n do configs[#configs + 1] = { forward = fwd, set = set(M.BUS) } end end
				if leftTraffic then add(c[1], true); add(c[2], false) else add(c[2], false); add(c[1], true) end
				local n = #configs
				local list = {}
				for i, l in ipairs(configs) do
					local pos = ((n + 1) / 2 - i) * 4
					list[i] = { index = i - 1, fromE = l.forward and 1 or 2, fromI = i, toE = l.forward and 2 or 1, toI = i,
						length = 100, offset = l.forward and pos or -pos, bus = true, road = true, tram = false }
				end
				-- a street beside it that tells the side driven on
				local side = leftTraffic and 2 or -2
				local r = { trams = true, entities = { { entity = 10, kind = "street", lanes = list },
					{ entity = 11, kind = "street", lanes = {
						{ index = 0, fromE = 5, fromI = 1, toE = 6, toI = 1, length = 50, offset = side, bus = true, road = true, tram = false },
						{ index = 1, fromE = 6, fromI = 2, toE = 5, toI = 2, length = 50, offset = side, bus = true, road = true, tram = false } } } } }
				local g = lanes.tramGraph(r, { streets = { { id = 10, node0 = 1, node1 = 2 } }, left = leftTraffic })
				local got, want = {}, {}
				for _, e in ipairs(g.edges) do if e.lay and e.entity == 10 then got[#got + 1] = e.index end end
				for i, s in ipairs((track.laneWants(configs, "plain", nil, leftTraffic))) do if s[M.TRAM] then want[#want + 1] = i - 1 end end
				table.sort(got)
				eq(table.concat(got, ","), table.concat(want, ","), string.format("%s, %d there %d back",
					leftTraffic and "on the left" or "on the right", c[1], c[2]))
				-- and it is the lane at the street's edge
				local edge = {}
				if c[1] > 0 then edge[#edge + 1] = leftTraffic and 0 or n - 1 end
				if c[2] > 0 then edge[#edge + 1] = leftTraffic and n - 1 or 0 end
				table.sort(edge)
				eq(table.concat(got, ","), table.concat(edge, ","), "the kerb's")
			end
		end
	end)

	test("spec 11.44 tram cost: W4 off takes the shorter street without track, high the longer one with track; the tram consist's top speed caps", function()
		-- A at the west, B at the east: straight on 10 and 11 (no track) or
		-- round by 20 (track); 400 m against 560
		local nodes = { [1] = { 0, 0 }, [2] = { 100, 0 }, [3] = { 500, 0 }, [4] = { 600, 0 } }
		local r, streets, pf = town.make(nodes, {
			{ id = 101, node0 = 1, node1 = 2, tram = "both" }, { id = 10, node0 = 2, node1 = 3 },
			{ id = 20, node0 = 2, node1 = 3, length = 560, tram = "both" }, { id = 102, node0 = 3, node1 = 4, tram = "both" },
		}, { { entity = 901, edge = 101, t = 0.5, sides = "fwd" }, { entity = 902, edge = 102, t = 0.5, sides = "fwd" } })
		local a, b = key(pf[901].fwd), key(pf[902].fwd)
		local w = way(r, streets, a, b)
		eq(ids(w), "101,10,102"); eq(w.cost.track, 0); eq(w.turnBack, nil)
		w = way(r, streets, a, b, { route = { turn = 0, homes = 0, hub = 0, track = 3 } })
		eq(ids(w), "101,20,102"); eq(w.cost.track, 0)
		-- 弱: half as long again: the street without track still, and what it adds
		w = way(r, streets, a, b, { route = { turn = 0, homes = 0, hub = 0, track = 1 } })
		eq(ids(w), "101,20,102", "400 x 1.5 = 600 against 560")
		local r2, s2, p2 = town.make(nodes, { { id = 101, node0 = 1, node1 = 2, tram = "both" }, { id = 10, node0 = 2, node1 = 3 },
			{ id = 102, node0 = 3, node1 = 4, tram = "both" } },
			{ { entity = 901, edge = 101, t = 0.5, sides = "fwd" }, { entity = 902, edge = 102, t = 0.5, sides = "fwd" } })
		w = way(r2, s2, key(p2[901].fwd), key(p2[902].fwd), { route = { turn = 0, homes = 0, hub = 0, track = 2 } })
		-- the street and its two turns, once more each
		near(w.cost.track, 400 / 13.89 + 2 * 10 / 8, 1e-6)
		near(w.cost.total, w.cost.time + w.cost.track, 1e-6)
		-- the consist's top speed: every lane at 4 m/s
		w = way(r2, s2, key(p2[901].fwd), key(p2[902].fwd), { maxSpeed = 4 })
		near(w.cost.time, (50 + 400 + 50 + 20) / 4, 1e-6)
		-- the bus's costs have no such part
		eq(lanes.costs(lanes.build(r2), { route = { track = 3 }, streets = s2 }).track, nil)
	end)

	test("spec 11.44 paths: turnBack names every node where a leg turns back, none where it does not (the search)", function()
		-- a line of three streets, a dead end at each end; from the middle
		-- east to the same platform's other side: back at 4 (laid there)
		local nodes = { [1] = { 0, 0 }, [2] = { 100, 0 }, [3] = { 200, 0 }, [4] = { 300, 0 } }
		local list = { { id = 10, node0 = 1, node1 = 2 }, { id = 11, node0 = 2, node1 = 3, tram = "both" },
			{ id = 12, node0 = 3, node1 = 4 } }
		local stops = { { entity = 901, edge = 11, t = 0.5 } }
		local r, streets, pf = town.make(nodes, list, stops)
		local w = way(r, streets, key(pf[901].fwd), key(pf[901].back))
		eq(ids(w), "11,12,12,11"); eq(table.concat(w.turnBack, ","), "4")
		w = way(r, streets, key(pf[901].back), key(pf[901].fwd))
		eq(table.concat(w.turnBack, ","), "1")
		-- a street of trams alone at the end: its dead end has no lane, so
		-- no way back there (measured M1)
		list[3].tram = "only"
		r, streets, pf = town.make(nodes, list, stops)
		eq(way(r, streets, key(pf[901].fwd), key(pf[901].back)), nil)
		-- no turn: none named
		local r2, s2, p2 = town.make(nodes, list, { { entity = 901, edge = 10, t = 0.5 }, { entity = 902, edge = 11, t = 0.5 } })
		eq(way(r2, s2, key(p2[901].fwd), key(p2[902].fwd)).turnBack, nil)
	end)

	test("spec 11.44 build: a way planned before its streets were laid again, by the lanes of the new ones (lanes.along): the streets in order and their way round, no other; a street left out, the wrong way round or not there: none; nil, empty and userdata", function()
		-- 1 -10- 2 -11- 3, and 20 from 2 to 3 the shorter
		local nodes = { [1] = { 0, 0 }, [2] = { 100, 0 }, [3] = { 400, 0 }, [4] = { 500, 0 } }
		local r, streets, pf = town.make(nodes, { { id = 10, node0 = 1, node1 = 2, tram = "both" },
			{ id = 11, node0 = 2, node1 = 3, tram = "both" }, { id = 20, node0 = 2, node1 = 3, length = 50, tram = "both" },
			{ id = 12, node0 = 3, node1 = 4, tram = "both" } },
			{ { entity = 901, edge = 10, t = 0.5 }, { entity = 902, edge = 12, t = 0.5 } })
		local g = lanes.tramGraph(r, { streets = streets })
		local ends = {}
		for _, s in ipairs(streets) do ends[s.id] = { s.node0, s.node1 } end
		local a, b = key(pf[901].fwd), key(pf[902].fwd)
		local function along(list) return lanes.along(g, ends, list, a, b) end
		local w = along({ { id = 10, dir = 1 }, { id = 11, dir = 1 }, { id = 12, dir = 1 } })
		eq(ids(w), "10,11,12", "not by 20, the shorter")
		eq(w.from, a); eq(w.to, b)
		-- one lane after another from a to b
		local at = a
		for _, l in ipairs(w.lanes) do
			local e = g.edges[l.edge]
			eq(e.from, at)
			at = e.to
		end
		eq(at, b)
		eq(ids(along({ { id = 10 }, { id = 11 }, { id = 12 } })), "10,11,12", "a way round not told")
		-- back at the dead end 4 to the other side: the node named
		local t = lanes.along(g, ends, { { id = 10, dir = 1 }, { id = 11, dir = 1 }, { id = 12, dir = 1 }, { id = 12, dir = -1 } }, a, key(pf[902].back))
		eq(ids(t), "10,11,12,12"); eq(table.concat(t.turnBack, ","), "4")
		eq(along({ { id = 10, dir = 1 }, { id = 12, dir = 1 } }), nil)
		eq(along({ { id = 10, dir = 1 }, { id = 11, dir = -1 }, { id = 12, dir = 1 } }), nil)
		eq(along({ { id = 10, dir = 1 }, { id = 99, dir = 1 }, { id = 12, dir = 1 } }), nil)
		-- nil, empty, junk
		local ud = newproxy(true)
		local cyc = {}
		cyc[1], cyc.id = cyc, cyc
		eq(lanes.along(nil, ends, {}, a, b), nil); eq(lanes.along(g, ends, nil, a, b), nil); eq(lanes.along(g, ends, {}, a, b), nil)
		eq(#lanes.along(g, ends, {}, a, a).lanes, 0, "no street: there already")
		eq(lanes.along(g, ends, { { id = 10 } }, nil, b), nil); eq(lanes.along(g, ud, { { id = 10 } }, a, b), nil)
		eq(along({ ud, cyc, 5 }), nil)
	end)

	test("spec 11.44 waypoints: the game's way through waypoints already put, piece by piece, set against the plan: the same, parted, a piece with none, none put, nil and userdata", function()
		local wpMod = require(P .. "waypoints.lua")
		local nodes = { [1] = { 0, 0 }, [2] = { 100, 0 }, [3] = { 400, 0 }, [4] = { 500, 0 } }
		local r, streets, pf = town.make(nodes, { { id = 10, node0 = 1, node1 = 2, tram = "both" },
			{ id = 11, node0 = 2, node1 = 3, tram = "both" }, { id = 20, node0 = 2, node1 = 3, length = 50, tram = "both" },
			{ id = 12, node0 = 3, node1 = 4, tram = "both" } },
			{ { entity = 901, edge = 10, t = 0.5 }, { entity = 902, edge = 12, t = 0.5 } })
		local g = lanes.tramGraph(r, { streets = streets })
		local ends = {}
		for _, s in ipairs(streets) do ends[s.id] = { s.node0, s.node1 } end
		local a, b = key(pf[901].fwd), key(pf[902].fwd)
		local function steps(w)
			local out = {}
			for _, l in ipairs(w.lanes) do out[#out + 1] = { entity = l.entity, index = l.index } end
			return out
		end
		-- the game takes the shortest way
		local c = lanes.costs(g, { route = { turn = 0, homes = 0, hub = 0, track = 0 }, streets = streets })
		local asked = {}
		local function ask(x, y)
			asked[#asked + 1] = { x, y }
			local w = lanes.search(g, c, { x }, { y })
			return w and steps(w) or false
		end
		local plan = lanes.along(g, ends, { { id = 10, dir = 1 }, { id = 11, dir = 1 }, { id = 12, dir = 1 } }, a, b)
		local leg = { steps = steps(plan), from = a, to = b }
		-- none put: the game's own way, parted from the plan
		local t = wpMod.through(g, ends, leg, {}, ask)
		eq(t.same, false); eq(t.why, "off"); eq(t.asks, 1); eq(wpMod.through(g, ends, leg, nil, ask).why, "off")
		-- the plan's waypoint on 11: two pieces, the same streets
		local put = wpMod.leg(g, ends, leg, ask).waypoints
		eq(#put, 1); eq(put[1].entity, 11)
		asked = {}
		t = wpMod.through(g, ends, leg, put, ask)
		eq(t.same, true); eq(t.why, nil); eq(t.asks, 2)
		eq(asked[1][1], a); eq(asked[1][2], put[1].from); eq(asked[2][1], put[1].to); eq(asked[2][2], b)
		-- one on 20: parted; a leg that is the game's way: the same, none put
		local e20 = nil
		for _, e in ipairs(g.edges) do if e.entity == 20 and lanes.nodeOf(e.from) == 2 then e20 = e end end
		eq(wpMod.through(g, ends, leg, { { entity = 20, lane = e20.index } }, ask).why, "off")
		local near20 = { steps = ask(a, b), from = a, to = b }
		eq(wpMod.through(g, ends, near20, {}, ask).same, true)
		-- a piece with no way; not asked; a lane no tram drives
		eq(wpMod.through(g, ends, leg, put, function(x) if x == a then return false end return ask(x, b) end).why, "noPath")
		eq(wpMod.through(g, ends, leg, put, function() return nil end).why, "noEngine")
		eq(wpMod.through(g, ends, leg, put, function() error("x") end).why, "noEngine")
		eq(wpMod.through(g, ends, leg, { { entity = 11, lane = 99 } }, ask).why, "noLane")
		-- nil, empty, junk
		local ud = newproxy(true)
		local cyc = {}
		cyc[1], cyc.steps, cyc.from = cyc, cyc, cyc
		eq(wpMod.through(nil, ends, leg, put, ask).why, "noWay"); eq(wpMod.through(g, ends, nil, put, ask).why, "noWay")
		eq(wpMod.through(g, ends, cyc, put, ask).why, "noWay"); eq(wpMod.through(g, ends, leg, put, nil).why, "noWay")
		eq(wpMod.through(g, ends, leg, ud, ask).why, "off", "a list that does not read: none put")
		eq(wpMod.through(g, ends, leg, { ud }, ask).why, "noLane"); eq(wpMod.through(g, ends, leg, cyc, ask).why, "noLane")
	end)

	test("spec 11.44 tram hub: a terminal whose TRAM lanes have two mouths, one-way platforms and a loop: W3 off takes the near way through the loop, high the far way without it; the two legs picked together; W3 once a pass; no loop told: W3 0 and hubLoopUnknown; a roadside hub: no W3", function()
		-- station 7000: one row one way (7000:0 -> platform 7000:1 -> 7000:2);
		-- the part 7100 ties it to the east mouth (junction 91) and the west
		-- one (92): in from the east and out to the west straight, the other
		-- way round the loop. Stop A 9500:0, B 9600:0
		local function L(i, fe, fi, te, ti, len, t)
			return { index = i, fromE = fe, fromI = fi, toE = te, toI = ti, length = len, speed = 13.89, curve = 13.89,
				offset = 0, bus = not t, road = not t, tram = t }
		end
		local function read(t, noLoop)
			local part = { L(0, 7100, 0, 7000, 0, 10, t), L(1, 7000, 2, 7100, 3, 10, t) }
			if not noLoop then
				part[3], part[4] = L(2, 7100, 2, 7100, 4, 30, t), L(3, 7100, 4, 7000, 0, 30, t)
				part[5], part[6] = L(4, 7000, 2, 7100, 5, 30, t), L(5, 7100, 5, 7100, 1, 30, t)
			end
			return { trams = true, failed = {}, searches = 0, entities = {
				{ entity = 7000, kind = "station", group = 77, lanes = { L(0, 7000, 0, 7000, 1, 10, t), L(1, 7000, 1, 7000, 2, 10, t) } },
				{ entity = 7100, kind = "part", group = 77, lanes = part },
				{ entity = 8001, kind = "street", lanes = { L(0, 9100, 0, 7100, 0, 10, true), L(1, 7100, 1, 9100, 1, 10, true) } },
				{ entity = 8002, kind = "street", lanes = { L(0, 9200, 0, 7100, 2, 10, true), L(1, 7100, 3, 9200, 1, 10, true) } },
				{ entity = 8003, kind = "street", lanes = { L(0, 9500, 0, 9100, 0, 100, true) } },
				{ entity = 8004, kind = "street", lanes = { L(0, 9100, 1, 9600, 0, 100, true) } },
				{ entity = 8005, kind = "street", lanes = { L(0, 9500, 0, 9200, 0, 700, true) } },
				{ entity = 8006, kind = "street", lanes = { L(0, 9200, 1, 9600, 0, 700, true) } },
			} }
		end
		local A, B, plat = lanes.nodeKey(9500, 0), lanes.nodeKey(9600, 0), lanes.nodeKey(7000, 1)
		local function legs(r, level, opts)
			local g = lanes.tramGraph(r, opts)
			local route = { turn = 0, homes = 0, hub = level, track = 0 }
			local info = lanes.hub(g, { terminal = true, stations = 7000, platforms = { { terminal = 0, node = plat } } })
			local c = lanes.hubCosts(lanes.costs(g, { route = route }), info, { route = route })
			return lanes.hubLegs(g, c, info, A, B), info, g
		end
		local h, info = legs(read(true), 0)
		eq(info.unknown, nil); eq(h.hubTerminal, 0)
		eq(h.hubLoops, 1, "out to the near east round the loop"); eq(h.cost.hub, 0)
		eq(h.together, true)
		eq(h.cost.track, 0, "the two legs' track summed")
		eq(h.arrive.edges[1].id, 8003); eq(h.depart.edges[#h.depart.edges].id, 8004)
		-- 強: 120 s is more than the 600 m longer way saves
		h = legs(read(true), 3)
		eq(h.hubLoops, 0); eq(h.cost.hub, 0); eq(h.depart.edges[#h.depart.edges].id, 8006)
		-- 弱 (30 s) is less: the loop, W3 once for its two lanes
		h = legs(read(true), 1)
		eq(h.hubLoops, 1); eq(h.cost.hub, 30)
		-- no loop told
		h, info = legs(read(true, true), 3)
		eq(info.unknown, true); eq(h.hubLoopUnknown, true); eq(h.cost.hub, 0)
		-- a hub by the street: no W3
		local g = lanes.tramGraph(read(true), {})
		local st = lanes.hub(g, { terminal = false, platforms = { plat } })
		eq(next(lanes.hubCosts(lanes.costs(g, {}), st, { route = { hub = 3 } }).hub), nil)
		-- a hub trams cannot stop at yet: its road lanes in their place, only
		-- when the build gives it the track (predict)
		eq(legs(read(false), 0), nil)
		h, info, g = legs(read(false), 0, { predict = { [77] = true } })
		eq(h.hubTerminal, 0); eq(g.tram.hubPredicted, 8)
		for _, e in ipairs(g.edges) do eq(e.lay, nil, "the hub's own lanes are no street without track") end
	end)
end

-- spec 11.44 stage "rows and save": the fourth item and the fifth field
test("spec 11.44 store: a tram line is kept with its fifth field and the mode the group had; four fields or no row read as no mark and track 0 (Off); a bus group read from five fields takes the first four and keeps the mark till it is built as a bus group; the last choice stays four fields; a bus line's value unchanged (the text)", function()
	for l, v in pairs({ [0] = 0, [1] = 0.5, [2] = 1, [3] = 2 }) do
		eq(weights.LEVELS[l].track, v)
		eq(weights.value({ track = l }, "track"), v)
	end
	eq(weights.value({}, "track"), 0, "not set: 無視")
	local r = assert(weights.decode("bhp:3:0:1:2"))
	eq(r.mode, "bhp"); eq(r.turn, 3); eq(r.track, 2)
	eq(weights.encodeTram(r), "bhp:3:0:1:2"); eq(weights.encodeFull(r), "bhp:3:0:1:2")
	eq(weights.encode(r), "bhp:3:0:1", "a bus group's text takes the first four")
	local four = assert(weights.decode("vanilla:1:2:3"))
	eq(four.track, nil, "four fields: no mark"); eq(weights.trackLevel(four), 0)
	eq(weights.encodeFull(four), "vanilla:1:2:3"); eq(weights.encodeTram(four), "vanilla:1:2:3:0")
	eq(weights.decode("bhp:1:2:3:9"), nil); eq(weights.decode("bhp:1:2:3:"), nil)
	eq(weights.encodeTram(nil), "vanilla:2:2:2:0")
	eq(weights.equalTram({ mode = "bhp" }, { mode = "vanilla", track = 0 }), true, "never the mode")
	eq(weights.equalTram({ track = 1 }, {}), false)
	eq(weights.encodeTram(weights.apply(nil, { track = 3 })), "vanilla:2:2:2:3")
	eq(weights.apply(nil, { track = 4 }), nil)
end)

------------------------------------------------------------------------
-- platforms (spec 5.8, 11.49): the platform each stop takes, picked over
-- the whole round
------------------------------------------------------------------------
;(function()
local okPf, platforms = pcall(require, P .. "platforms.lua")
-- every combination of a small table, its least sum (the check of R1)
local function brute(prep, t, dead)
	local n, C = prep.n, prep.cands
	local best, at = math.huge, {}
	local function go(i, s)
		if i > n then
			local v = platforms.sum(t, at, n, dead or {})
			if v and v < best then best = v end
			return
		end
		for j = 1, #C[i] do
			at[i] = j
			go(i + 1)
		end
		at[i] = nil
	end
	go(1)
	return best
end
-- a table from a function of leg i and the candidates' keys
local function tableOf(prep, f)
	local t = {}
	for i = 1, prep.n do
		t[i] = {}
		local A, B = prep.cands[i], prep.cands[i % prep.n + 1]
		for a = 1, #A do
			t[i][a] = {}
			for b = 1, #B do t[i][a][b] = f(i, A[a], B[b]) end
		end
	end
	return t
end

test("platform round: A->B->C->A where the cheapest platform at B for A->B makes B->C long: round takes the other one; the sum is the least of all combinations (checked by trying every one on a small table)", function()
	truthy(okPf, "no platforms.lua: " .. tostring(platforms))
	-- A one platform a1; B two: b1 (A->B 10, B->C 100), b2 (A->B 12, B->C 20);
	-- C one c1; C->A 30. Greedy: A->B arrives at b1 (10 < 12), B->C from b1.
	local costs = { ["a1>b1"] = 10, ["a1>b2"] = 12, ["b1>c1"] = 100, ["b2>c1"] = 20, ["c1>a1"] = 30 }
	local greedy = { "a1", "b1", "c1" }
	local prep = platforms.prepare({ { "a1" }, { "b1", "b2" }, { "c1" } }, greedy, 3, "starts")
	eq(prep.why, nil); eq(prep.searches, 4); eq(prep.capped, 0)
	local t = tableOf(prep, function(_, x, y) return costs[x .. ">" .. y] end)
	local r = platforms.solve(prep, t, greedy)
	eq(r.why, nil)
	eq(r.pick[2], "b2", "B's other platform"); eq(r.pick[1], "a1"); eq(r.pick[3], "c1")
	eq(r.round, 62); eq(r.greedy, 140); eq(r.changed, 1)
	eq(r.round, brute(prep, t))
	-- random small tables: always the least of all combinations, never more
	-- than greedy's
	local seed = 12345
	local function rnd(k)
		seed = (seed * 1103515245 + 12345) % 2147483648
		return seed % k
	end
	for case = 1, 200 do
		local n = 2 + rnd(4)
		local cands, g = {}, {}
		for i = 1, n do
			cands[i] = {}
			for j = 1, 1 + rnd(3) do cands[i][j] = i * 10 + j end
			g[i] = cands[i][1 + rnd(#cands[i])]
		end
		local p = platforms.prepare(cands, g, n, "pairs")
		if p.why == nil then
			local tt = tableOf(p, function() return rnd(5) == 0 and nil or rnd(50) end)
			local rr = platforms.solve(p, tt, g)
			local dead = {}
			for _, i in ipairs(rr.dead) do dead[i] = true end
			local b = brute(p, tt, dead)
			if rr.why == nil then
				eq(rr.round, b, "case " .. case)
				truthy(rr.greedy == nil or rr.round <= rr.greedy, "case " .. case .. ": round more than greedy")
				eq(platforms.sum(tt, rr.at, n, dead), rr.round, "case " .. case .. ": at sums to round")
			else
				-- (noRound only when no combination has a way, or a leg has none)
				truthy(rr.why == "noRound", rr.why)
				eq(b, math.huge, "case " .. case .. ": noRound with a way round")
			end
		end
	end
end)

test("platform round: out-and-back visits a middle stop twice and picks each visit apart; a loop with no hub fixes stop 1; a ring of one-platform stops is as greedy; ties keep greedy's pick", function()
	truthy(okPf, "no platforms.lua")
	-- out-and-back H, M, E, M (route.lineStops: M twice): M's way out on m1
	-- (H->M cheap to m1, m1->E cheap), back on m2 (E->M cheap to m2, m2->H)
	local costs = { ["h>m1"] = 5, ["h>m2"] = 50, ["m1>e"] = 5, ["m2>e"] = 50,
		["e>m1"] = 50, ["e>m2"] = 5, ["m1>h"] = 50, ["m2>h"] = 5 }
	local cands = { { "h" }, { "m1", "m2" }, { "e" }, { "m1", "m2" } }
	local g = { "h", "m1", "e", "m1" }
	local p = platforms.prepare(cands, g, 4, "pairs")
	local t = tableOf(p, function(_, x, y) return costs[x .. ">" .. y] end)
	local r = platforms.solve(p, t, g)
	eq(r.pick[2], "m1", "the way out"); eq(r.pick[4], "m2", "the way back, apart")
	eq(r.round, 20); eq(r.changed, 1)
	-- a loop with no hub: stop 1 is a stop with two platforms, fixed one by
	-- one: the leg back to it closes on the same platform
	costs = { ["a1>b"] = 1, ["a2>b"] = 9, ["b>c"] = 1, ["c>a1"] = 20, ["c>a2"] = 2 }
	p = platforms.prepare({ { "a1", "a2" }, { "b" }, { "c" } }, { "a1", "b", "c" }, 3, "starts")
	t = tableOf(p, function(_, x, y) return costs[x .. ">" .. y] end)
	r = platforms.solve(p, t, { "a1", "b", "c" })
	eq(r.pick[1], "a2", "the round 9+1+2 = 12 < 1+1+20"); eq(r.round, 12); eq(r.greedy, 22)
	-- one platform a stop: nothing to pick, no search
	p = platforms.prepare({ { "a" }, { "b" }, { "c" } }, { "a", "b", "c" }, 3, "pairs")
	eq(p.why, "single"); eq(p.searches, 0)
	-- a tie: greedy's picks stay
	costs = { ["a>b1"] = 5, ["a>b2"] = 5, ["b1>a"] = 5, ["b2>a"] = 5 }
	p = platforms.prepare({ { "a" }, { "b1", "b2" } }, { "a", "b2" }, 2, "pairs")
	t = tableOf(p, function(_, x, y) return costs[x .. ">" .. y] end)
	r = platforms.solve(p, t, { "a", "b2" })
	eq(r.pick[2], "b2", "greedy's on a tie"); eq(r.changed, 0); eq(r.round, r.greedy)
	-- greedy's not among them (none): the first in the candidates' order on a tie
	r = platforms.solve(p, t, { "a" })
	eq(r.pick[2], "b1"); eq(r.greedy, nil)
	-- the choice: round by default, greedy settable, junk refused
	eq(platforms.DEFAULT, "round")
	local was = platforms.choice()
	eq(platforms.setChoice("greedy"), was ~= "greedy"); eq(platforms.choice(), "greedy")
	eq(platforms.setChoice("greedy"), false, "the same")
	eq(platforms.setChoice("best"), false); eq(platforms.setChoice(nil), false); eq(platforms.choice(), "greedy")
	platforms.setChoice(was)
end)

test("platform round: a leg with no way at all counts 0; a pair with no way is not taken; no combination: greedy, why noRound; greedy first, then more than 8 platforms cut to greedy's one (capped), then more than 256 searches: greedy, why tooMany; nil, empty, userdata keys", function()
	truthy(okPf, "no platforms.lua")
	-- leg 2 (B->C) has no way for any pair: 0, the others decide
	local costs = { ["a>b1"] = 3, ["a>b2"] = 1, ["c>a"] = 1 }
	local p = platforms.prepare({ { "a" }, { "b1", "b2" }, { "c" } }, { "a", "b1", "c" }, 3, "pairs")
	local t = tableOf(p, function(_, x, y) return costs[x .. ">" .. y] end)
	local r = platforms.solve(p, t, { "a", "b1", "c" })
	eq(#r.dead, 1); eq(r.dead[1], 2); eq(r.pick[2], "b2"); eq(r.round, 2); eq(r.greedy, 4)
	-- a pair with no way is not taken: b2 cheap in, no way out from it
	costs = { ["a>b1"] = 9, ["a>b2"] = 1, ["b1>a"] = 1 }
	p = platforms.prepare({ { "a" }, { "b1", "b2" } }, { "a", "b2" }, 2, "pairs")
	t = tableOf(p, function(_, x, y) return costs[x .. ">" .. y] end)
	r = platforms.solve(p, t, { "a", "b2" })
	eq(r.pick[2], "b1"); eq(r.round, 10); eq(r.greedy, nil, "greedy's way back has none")
	-- no combination: every leg has some way, none joins round
	costs = { ["a>b1"] = 1, ["b2>a"] = 1 }
	t = tableOf(p, function(_, x, y) return costs[x .. ">" .. y] end)
	r = platforms.solve(p, t, { "a", "b1" })
	eq(r.why, "noRound"); eq(r.pick[2], "b1", "greedy's kept"); eq(r.changed, 0)
	-- more than 8: cut to greedy's one, capped; else the first 8
	local many = {}
	for j = 1, 9 do many[j] = "x" .. j end
	p = platforms.prepare({ { "a", "a2" }, many }, { "a", "x7" }, 2, "pairs")
	eq(p.capped, 1); eq(#p.cands[2], 1); eq(p.cands[2][1], "x7"); eq(p.searches, 4)
	p = platforms.prepare({ { "a", "a2" }, many }, { "a" }, 2, "pairs")
	eq(p.capped, 1); eq(#p.cands[2], 8); eq(p.cands[2][1], "x1")
	-- 8 is not cut
	many[9] = nil
	p = platforms.prepare({ { "a" }, many }, { "a", "x1" }, 2, "pairs")
	eq(p.capped, 0); eq(#p.cands[2], 8); eq(p.searches, 16); eq(p.why, nil)
	-- more than 256 searches: tooMany (greedy's then)
	local ring = {}
	for i = 1, 5 do ring[i] = many end
	p = platforms.prepare(ring, {}, 5, "pairs")
	eq(p.searches, 320); eq(p.why, "tooMany")
	p = platforms.prepare(ring, {}, 5, "starts")
	eq(p.searches, 40); eq(p.why, nil)
	-- nil, empty, junk, userdata keys
	eq(platforms.prepare(nil, nil, nil).why, "short")
	eq(platforms.prepare({}, {}, 1).why, "short")
	eq(platforms.prepare({ {}, { "b" } }, {}, 2).why, "noNode")
	eq(platforms.prepare({ "junk", { "b" } }, {}, 2).why, "noNode")
	local u1, u2, u3 = newproxy(false), newproxy(false), newproxy(false)
	p = platforms.prepare({ { u1, u1 }, { u2, u3 } }, { u1, u2 }, 2, "pairs")
	eq(#p.cands[1], 1, "a key twice kept once"); eq(p.why, nil)
	t = tableOf(p, function(_, x, y) return (x == u1 and y == u3) and 1 or (y == u1 and 1 or 5) end)
	r = platforms.solve(p, t, { u1, u2 })
	eq(r.pick[2], u3); eq(r.changed, 1)
	r = platforms.solve(nil, nil, nil)
	eq(r.why, "short"); eq(r.changed, 0)
	r = platforms.solve({ n = 2, cands = { { "a" } } }, {}, {})
	eq(r.why, "noNode")
	-- junk costs: no way
	t = { { { "x" } }, "junk" }
	p = platforms.prepare({ { "a" }, { "b1", "b2" } }, { "a", "b1" }, 2, "pairs")
	r = platforms.solve(p, t, { "a", "b1" })
	eq(r.why, nil); eq(#r.dead, 2, "no number anywhere: both legs dead, the sum 0")
	eq(r.pick[2], "b1"); eq(r.round, 0)
	eq(platforms.sum(nil, nil, 2), nil); eq(platforms.r1(1 / 0), nil); eq(platforms.r1(1.26), 1.3)
end)
end)()

------------------------------------------------------------------------
-- stops placed by hand: handstop.lua, plan.lua, codec.lua
------------------------------------------------------------------------
;(function()
local hand = require(P .. "handstop.lua")
-- a straight street of 200 m
local function street(o)
	local e = { id = 1, x0 = 0, y0 = 0, x1 = 200, y1 = 0, free = true }
	for k, v in pairs(o or {}) do e[k] = v end
	return e
end
-- a quarter circle of radius 100 (tangents of its length, as the game's)
local L = math.pi * 50
local function bend() return street({ x1 = 100, y1 = 100, tx0 = L, ty0 = 0, tx1 = 0, ty1 = L }) end

test("hand: the foot is at the share pointed at; near an end it is 12 m off it", function()
	local e = street()
	local f = hand.foot(e, 60, 20, hand.END_M)
	near(f.x, 60, 1e-6); near(f.y, 0, 1e-6); near(f.param, 0.3, 1e-6); near(f.d, 20, 1e-6)
	for _, x in ipairs({ -10, 0, 5, 11.9 }) do near(hand.foot(e, x, 3, hand.END_M).x, 12, 1e-6, "from " .. x) end
	for _, x in ipairs({ 189, 200, 230 }) do near(hand.foot(e, x, 3, hand.END_M).x, 188, 1e-6, "from " .. x) end
	near(hand.foot(e, 12.5, 3, hand.END_M).x, 12.5, 1e-6)
end)

test("hand: on a curved street the place is on the curve, not on the line between its ends", function()
	local e = bend()
	near(hand.lengthOf(e), L, 2)
	local mx, my = hand.pointAt(e, 0.5)
	-- (the arc's middle: 100 sin 45, 100 - 100 cos 45)
	near(mx, 70.7, 1.5); near(my, 29.3, 1.5)
	local f = hand.foot(e, 80, 20, hand.END_M)
	near(math.sqrt(f.x ^ 2 + (f.y - 100) ^ 2), 100, 2, "off the arc")
	near(f.param, 0.5, 0.02)
	truthy(hand.nearest({ e }, mx, my, 1), "the curve is nearest")
	eq(hand.nearest({ e }, 50, 50, 10), nil, "the chord is no street")
end)

test("hand: the nearest street within reach; none past it", function()
	local a, b = street(), street({ id = 2, y0 = 60, y1 = 60 })
	eq(hand.nearest({ a, b }, 50, 25, 40).id, 1)
	eq(hand.nearest({ a, b }, 50, 35, 40).id, 2)
	eq(hand.nearest({ a, b }, 50, 110, 40), nil)
	eq(hand.nearest(nil, 50, 110, 40), nil)
	eq(hand.nearest({}, 0, 0, 40), nil)
	eq(hand.nearest({ { id = 3 } }, 0, 0, 40), nil, "a street with no ends")
end)

test("hand: why a place is refused, each reason; free otherwise", function()
	local function why(e, x, taken, stops) return hand.why(e, hand.foot(e, x, 0, hand.END_M), taken, stops) end
	eq(why(street(), 60, {}, {}), nil)
	eq(why(street({ objects = "stop", free = false }), 60, {}, {}), "taken", "a stop in the game")
	eq(why(street(), 60, { [1] = true }, {}), "taken", "a planned one")
	eq(why(street(), 60, {}, { { x = 60, y = 19 } }), "near")
	eq(why(street(), 60, {}, { { x = 60, y = 21 } }), nil)
	for name, o in pairs({ bridge = { free = false }, building = { free = false, con = true }, short = { x1 = 29 },
		tramonly = { road = false }, hub = { hubArea = true } }) do
		eq(why(street(o), 14, {}, {}), "street", name)
	end
	eq(why(street({ x1 = 31 }), 14, {}, {}), nil, "31 m is long enough")
end)

test("hand.resolve: the street chosen, else the nearest within 5 m with the share taken anew, else none", function()
	local a, b = street(), street({ id = 2, y0 = 4, y1 = 4 })
	local s = { x = 60, y = 0, edge = 1, param = 0.3 }
	local e, t = hand.resolve({ b, a }, s, 5)
	eq(e.id, 1); eq(t, 0.3)
	-- laid again as another id, the other way round
	local again = street({ id = 9, x0 = 200, x1 = 0 })
	e, t = hand.resolve({ again }, s, 5)
	eq(e.id, 9); near(t, 0.7, 1e-6)
	-- the same id somewhere else
	e = hand.resolve({ street({ y0 = 500, y1 = 500 }) }, s, 5)
	eq(e, nil)
	eq(hand.resolve({ street({ id = 3, y0 = 6, y1 = 6 }) }, s, 5), nil, "6 m off is another street")
	eq(hand.resolve({}, s, 5), nil)
	eq(hand.resolve({ a }, nil, 5), nil)
end)

local function state()
	return { town = 1, option = 2, current = 1, nextGroup = 2, nextStop = 3,
		stops = { { id = "g1", x = 0, y = 0, name = "G", phys = true, existing = true, entity = 5, group = 1 },
			{ id = "n1", x = 300, y = 0, name = "One", group = 1, phys = false, excluded = false },
			{ id = "n2", x = 600, y = 0, name = "Two", group = 1, phys = false, excluded = false } },
		groups = { { id = 1, name = "A", color = 1, kind = "loop1", loopKind = "loop1", mode = "bus", order = { "n2", "g1", "n1" } } },
		hub = { kind = "stop", id = "n2" } }
end

test("plan: a stop added by hand takes the lowest free number and is not the options'", function()
	local st = state()
	local ok, id = plan.addStop(st, { x = 900, y = 0, edge = 7, param = 0.25, cap = 11, visit = 3 }, function(k) return "S" .. k end, false)
	eq(ok, true); eq(id, "n3")
	local s = plan.stop(st, "n3")
	eq(s.name, "S3"); eq(s.hand, true); eq(s.edge, 7); eq(s.param, 0.25); eq(s.phys, false); eq(s.cap, 11)
	eq((plan.addStop(st, {}, nil, false)), false, "no place")
	-- an option's press leaves it, the options' own goes
	st.hub = nil
	plan.changeOption(st, 1, { { x = 1200, y = 0 } }, {}, function(k) return "S" .. k end, false)
	truthy(plan.stop(st, "n3") and plan.stop(st, "n3").hand)
	eq(#plan.toPlace(st), 2, "the hand stop and the option's new one")
end)

test("plan: a stop moved keeps its id, name, group, order and the hub; the place it left is not avoided", function()
	local st = state()
	eq(plan.relocateStop(st, "n2", { x = 700, y = 10, edge = 4, param = 0.5, cap = 1 }), true)
	local s = plan.stop(st, "n2")
	eq(s.x, 700); eq(s.name, "Two"); eq(s.group, 1); eq(s.hand, true)
	eq(plan.hubStopId(st), "n2")
	eq(table.concat(st.groups[1].order, ","), "n2,g1,n1")
	eq(#plan.avoidPlaces(st), 0)
	eq(plan.relocateStop(st, "n2", { x = 700, y = 10 }), false, "the same place")
	eq(plan.relocateStop(st, "nope", { x = 1, y = 1 }), false)
	plan.exclude(st, "n1")
	eq(plan.canRelocate(st, "n1"), false, "an excluded one")
end)

test("plan: a stop deleted: its place is avoided until one is added within 30 m; the hub's stays", function()
	local st = state()
	eq(plan.eraseRefused(st, "n2"), "hub"); eq(plan.eraseStop(st, "n2"), false)
	eq(plan.eraseRefused(st, "nope"), "none")
	eq(plan.eraseStop(st, "n1"), true)
	eq(plan.stop(st, "n1"), nil)
	eq(table.concat(st.groups[1].order, ","), "n2,g1")
	local a = plan.avoidPlaces(st)
	eq(#a, 1); eq(a[1].x, 300)
	plan.addStop(st, { x = 331, y = 0 }, nil, false)
	eq(#plan.avoidPlaces(st), 1, "31 m off")
	plan.addStop(st, { x = 300, y = 29 }, nil, false)
	eq(#plan.avoidPlaces(st), 0)
	-- an excluded one can be deleted too: its place stays avoided
	plan.exclude(st, "n1")
	eq(plan.eraseStop(st, "n1"), true)
	eq(#plan.avoidPlaces(st), 1)
end)

test("codec: the hand stops and the deleted places are saved in the same version; a save without them is read", function()
	local st = state()
	plan.addStop(st, { x = 900, y = 5, edge = 7, param = 0.25, cap = 1 }, nil, false)
	plan.eraseStop(st, "n1")
	local saved = codec.toSaved(st)
	eq(saved.v, 1)
	local back = codec.fromSaved(saved)
	local s = plan.stop(back, "n1") or plan.stop(back, "n3")
	eq(s.hand, true); eq(s.edge, 7); eq(s.param, 0.25)
	eq(plan.stop(back, "n2").hand, nil)
	eq(#back.erased, 1); eq(back.erased[1].x, 300)
	-- 1.5.0's: no such field
	for _, x in ipairs(saved.stops) do x.hand, x.edge, x.param = nil, nil, nil end
	saved.erased = nil
	back = codec.fromSaved(saved)
	eq(#back.stops, 3); eq(back.erased, nil); eq(plan.stop(back, "n3").hand, nil)
	-- broken fields are left out, not raised
	saved.erased = { 1, { x = "a" }, { x = 1, y = 2 } }
	saved.stops[1].hand, saved.stops[1].param = "yes", {}
	back = codec.fromSaved(saved)
	eq(#back.erased, 1)
end)

-- the game's stop g1 with its platforms on street 40
local function withPlaced()
	local st = state()
	local s = plan.stop(st, "g1")
	s.cx, s.cy, s.cap, s.visit, s.excluded = 1, 2, 50, 6, false
	s.areas = { { x = 1, y = 2, r = 160 } }
	s.boxes = { { station = 51, x = 1, y = 7, edge = 40 }, { station = 52, x = 1, y = -3, edge = 40 } }
	return st, s
end
local function same(a, b, at)
	at = at or "state"
	if type(a) ~= "table" or type(b) ~= "table" then return eq(a, b, at) end
	for k, v in pairs(a) do same(v, b[k], at .. "." .. tostring(k)) end
	for k in pairs(b) do if a[k] == nil then error(at .. "." .. tostring(k) .. " is new", 2) end end
end

test("plan: one in the game marked for deletion: counted nowhere, its place avoided; taken back as it was, in the group and the order", function()
	local st, s = withPlaced()
	local was = plan.clone(st)
	eq(plan.eraseRefused(st, "g1"), nil)
	eq(plan.eraseStop(st, "g1"), true)
	truthy(plan.stop(st, "g1"), "it is in the game still")
	eq(plan.stop(st, "g1").erase.x, 1); eq(plan.stop(st, "g1").erase.y, 2)
	eq(#plan.toErase(st), 1); eq(#plan.toMove(st), 0)
	for _, x in ipairs(plan.groupStops(st, 1)) do truthy(x.id ~= "g1", "in the group's stops") end
	eq(#plan.unsorted(st), 0)
	eq(#plan.excludedPlaces(st), 1)
	eq(plan.eraseStop(st, "g1"), false, "twice")
	-- nothing else takes the mark off
	eq(plan.restore(st, "g1"), false); eq(plan.exclude(st, "g1"), false); eq(plan.join(st, "g1"), false)
	eq(plan.newGroupFrom(st, "g1"), false); eq(plan.setHub(st, { kind = "stop", id = "g1" }), false)
	eq(plan.canRelocate(st, "g1"), false)
	plan.excludeCargo(st, {}, false)
	truthy(s.erase)
	eq(plan.unerase(st, "g1"), true)
	same(st, was)
	eq(plan.unerase(st, "g1"), false)
	-- excluded before: excluded again
	plan.exclude(st, "g1")
	was = plan.clone(st)
	eq(plan.eraseStop(st, "g1"), true)
	eq(plan.unerase(st, "g1"), true)
	same(st, was)
end)

test("plan: why one in the game cannot be deleted or moved: the hub, a building's, platforms on two streets", function()
	local st, s = withPlaced()
	eq(plan.relocateRefused(st, "g1"), nil)
	s.boxes[2].edge = 41
	eq(plan.eraseRefused(st, "g1"), "split"); eq(plan.eraseStop(st, "g1"), false)
	eq(plan.relocateRefused(st, "g1"), "split"); eq(plan.canRelocate(st, "g1"), false)
	s.boxes[2].edge = 40
	s.terminal = true
	eq(plan.eraseRefused(st, "g1"), "building"); eq(plan.relocateRefused(st, "g1"), "building")
	s.terminal = nil
	st.hub = { kind = "stop", id = "g1" }
	eq(plan.eraseRefused(st, "g1"), "hub"); eq(plan.relocateRefused(st, "g1"), "hub")
	st.hub = { kind = "cand", id = 5 }
	eq(plan.relocateRefused(st, "g1"), "hub", "a station's street stop")
end)

test("plan: one in the game moved: the same stop, to place there and to delete here; taken back whole; moved again keeps the first place", function()
	local st = withPlaced()
	local was = plan.clone(st)
	eq(plan.relocateStop(st, "g1", { x = 500, y = 9, edge = 44, param = 0.25, cap = 7, visit = 1 }), true)
	local s = plan.stop(st, "g1")
	eq(#st.stops, 3, "no stop of its own for the new place")
	eq(s.x, 500); eq(s.edge, 44); eq(s.param, 0.25); eq(s.cap, 7); eq(s.phys, false); eq(s.entity, nil)
	eq(s.name, "G"); eq(s.group, 1); eq(s.cx, nil); eq(s.boxes, nil); eq(s.areas, nil)
	eq(table.concat(st.groups[1].order, ","), "n2,g1,n1")
	eq(s.from.entity, 5); eq(s.from.x, 0)
	eq(#plan.toMove(st), 1); eq(#plan.toErase(st), 0); eq(#plan.toPlace(st), 3)
	eq(#plan.avoidPlaces(st), 0, "the place it left is not avoided")
	eq(plan.eraseRefused(st, "g1"), "moved"); eq(plan.exclude(st, "g1"), false)
	eq(plan.setHub(st, { kind = "stop", id = "g1" }), false)
	eq(plan.relocateStop(st, "g1", { x = 600, y = 9, edge = 45, param = 0.5, cap = 3 }), true)
	eq(plan.stop(st, "g1").from.x, 0); eq(plan.stop(st, "g1").x, 600)
	eq(plan.unmove(st, "g1"), true)
	same(st, was)
	eq(plan.unmove(st, "g1"), false)
	-- put back where the game has it: no move
	plan.relocateStop(st, "g1", { x = 600, y = 9, edge = 45, param = 0.5, cap = 3 })
	eq(plan.relocateStop(st, "g1", { x = 1.5, y = 2, edge = 40, param = 0.5, cap = 3 }), true)
	same(st, was)
	-- an option's press leaves it and does not list the game's twice
	plan.relocateStop(st, "g1", { x = 600, y = 9, edge = 45, param = 0.5, cap = 3 })
	st.hub = nil
	plan.changeOption(st, 1, {}, { { id = "g5", x = 0, y = 0, name = "G", entity = 5 } }, nil, false)
	eq(#st.stops, 1); truthy(st.stops[1].from)
end)

test("plan: an excluded stop of the game moved stays excluded and is still to place", function()
	local st = withPlaced()
	plan.exclude(st, "g1")
	eq(plan.relocateStop(st, "g1", { x = 500, y = 9, edge = 44, param = 0.25, cap = 7 }), true)
	eq(plan.stop(st, "g1").excluded, true)
	local n = 0
	for _, s in ipairs(plan.toPlace(st)) do if s.id == "g1" then n = n + 1 end end
	eq(n, 1)
	eq(#plan.avoidPlaces(st), 0); eq(plan.restore(st, "g1"), false)
	eq(plan.canRelocate(st, "g1"), true, "its new place again")
	eq(plan.unmove(st, "g1"), true); eq(plan.stop(st, "g1").excluded, true)
end)

test("plan: a mark is not taken back when its street has got another stop; the marks are Undo steps", function()
	local st = withPlaced()
	local h = plan.history()
	local function on(x) return { id = x.phys and 40 or x.edge or x.id } end
	local states = { plan.clone(st) }
	plan.commit(h, st, "a", function(s) return plan.eraseStop(s, "g1") end)
	states[2] = plan.clone(st)
	plan.commit(h, st, "b", function(s) return plan.unerase(s, "g1", false, on) end)
	states[3] = plan.clone(st)
	plan.commit(h, st, "c", function(s) return plan.relocateStop(s, "g1", { x = 500, y = 9, edge = 44, param = 0.25 }) end)
	states[4] = plan.clone(st)
	plan.commit(h, st, "d", function(s) return plan.unmove(s, "g1", on) end)
	states[5] = plan.clone(st)
	eq(#h.undo, 4)
	for i = 4, 1, -1 do plan.undo(h, st); same(st, states[i]) end
	for i = 2, 5 do plan.redo(h, st); same(st, states[i]) end
	for _, how in ipairs({ "erase", "move" }) do
		st = withPlaced()
		if how == "erase" then plan.eraseStop(st, "g1")
		else plan.relocateStop(st, "g1", { x = 500, y = 9, edge = 44, param = 0.25 }) end
		plan.addStop(st, { x = 3, y = 0, edge = 40, param = 0.2 }, nil, false)
		eq(plan.unmarkRefused(st, "g1", on), "taken", how)
		eq(plan.unerase(st, "g1", false, on), false); eq(plan.unmove(st, "g1", on), false)
	end
end)

test("plan: a deletion done takes the stop off and remembers its place; a stop put near it by hand forgets it", function()
	local st = withPlaced()
	plan.eraseStop(st, "g1")
	eq(plan.eraseDone(st, "g1"), true)
	eq(plan.stop(st, "g1"), nil)
	eq(table.concat(st.groups[1].order, ","), "n2,n1")
	local a = plan.avoidPlaces(st)
	eq(#a, 1); eq(a[1].x, 1, "the middle of its platforms")
	plan.addStop(st, { x = 10, y = 0 }, nil, false)
	eq(#plan.avoidPlaces(st), 0)
end)

test("codec: the marks of deletion and move are saved in the same version, with what they were before", function()
	local st = withPlaced()
	plan.stop(st, "g1").kept = true
	plan.relocateStop(st, "g1", { x = 500, y = 9, edge = 44, param = 0.25, cap = 7 })
	st.stops[#st.stops + 1] = { id = "g6", x = 80, y = 0, name = "H", phys = true, existing = true, entity = 6, excluded = false }
	plan.exclude(st, "g6"); plan.eraseStop(st, "g6")
	local saved = codec.toSaved(st)
	eq(saved.v, 1)
	local back = codec.fromSaved(saved)
	local s = plan.stop(back, "g1")
	eq(s.from.entity, 5); eq(s.from.existing, true); eq(s.from.x, 0); eq(s.edge, 44); eq(s.kept, true); eq(s.phys, false)
	eq(#plan.toMove(back), 1); eq(#plan.toErase(back), 1)
	eq(plan.stop(back, "g6").erase.x, 80); eq(plan.stop(back, "g6").erase.y, 0); eq(s.from.cx, 1); eq(s.from.cy, 2)
	eq(plan.unerase(back, "g6"), true); eq(plan.stop(back, "g6").excluded, true)
	eq(plan.unmove(back, "g1"), true); eq(plan.stop(back, "g1").entity, 5); eq(plan.stop(back, "g1").phys, true)
	-- broken marks are left out, not raised
	for _, x in ipairs(saved.stops) do if x.from then x.from = { entity = "x" } elseif x.erase then x.erase = 7 end end
	back = codec.fromSaved(saved)
	eq(#plan.toMove(back), 0); eq(#plan.toErase(back), 0)
end)

test("hand.why: a street whose stop goes takes another; one whose stop stays does not", function()
	local e = street({ id = 40, objects = "stop", free = false })
	local f = hand.foot(e, 60, 0, hand.END_M)
	eq(hand.why(e, f, {}, {}), "taken")
	eq(hand.why(e, f, {}, {}, { [40] = { 5 } }), nil)
	eq(hand.why(e, f, { [40] = true }, {}, { [40] = { 5 } }), "taken", "another planned there")
end)

test("hand.people: the stop's own range, and what no other stop reaches", function()
	-- (the first is out of reach: the numbers are of the buildings reached,
	-- not of the first ones listed)
	local b = { { x = 900, y = 0, cap = 10, use = "R", people = 7 }, { x = 0, y = 0, cap = 10, use = "R", people = 6 },
		{ x = 120, y = 0, cap = 9, use = "C", visitors = 4 }, { x = 100, y = 0, cap = 10, use = "R", people = 5 } }
	local grid = coverage.grid(b)
	local all = hand.people(grid, b, nil, { x = 60, y = 0 })
	eq(all.cap, 11); eq(all.visit, 4); eq(all.newCap, 11); eq(all.newVisit, 4)
	local hits = coverage.hitSet(b, { { x = -100, y = 0 } })
	local n = hand.people(grid, b, hits, { x = 60, y = 0 })
	eq(n.cap, all.cap); eq(n.visit, 4)
	eq(n.newCap, 5); eq(n.newVisit, 4)
end)
end)()

print(string.format("\n%d passed, %d failed", passes, failures))

-- The game-facing files run against stubs in their own process (they set
-- globals such as api and ug_require), so one command covers both.
-- flushed first: written to a file, these lines would come after the child's
io.stdout:flush()
local game = os.execute("luajit '" .. root .. "/tests/run_game.lua'")
local function passed(code) return code == 0 or code == true end
-- the consist picker by itself, as another mod would have it
local picker = os.execute("luajit '" .. root .. "/tests/consist_picker.lua'")
-- R4 of spec 11.49: every game-facing test again with the platforms picked
-- leg by leg (greedy), as before 11.49 (once: not in the unpack pass)
local greedyGame = true
if os.getenv("BHP_GAME_UNPACK") ~= "1" then
	print("\n== the game-facing files again with platformChoice greedy (spec 11.49 R4) ==")
	io.stdout:flush()
	greedyGame = os.execute("BHP_PLATFORM_CHOICE=greedy luajit '" .. root .. "/tests/run_game.lua'")
end
-- the second pass, with the game's table.unpack (above): both files again
local gameUnpack = true
if os.getenv("BHP_GAME_UNPACK") ~= "1" then
	print("\n== again with the game's table.unpack (no range) ==")
	io.stdout:flush()
	gameUnpack = os.execute("BHP_GAME_UNPACK=1 luajit '" .. root .. "/tests/run.lua'")
end
if failures > 0 or not passed(picker) or not passed(game) or not passed(gameUnpack) or not passed(greedyGame) then os.exit(1) end
