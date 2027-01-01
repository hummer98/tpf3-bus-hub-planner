-- Offline tests for the consist picker (content/gui/bus_hub_planner/
-- consist_picker/): what it reads, works out and keeps. Run from anywhere:
--   luajit tests/consist_picker.lua
-- (tests/run.lua runs it too). The folder is made to be copied into another
-- mod with this file, so nothing of the planner is loaded here.
local root = (arg and arg[0] or "tests/consist_picker.lua"):match("^(.*)/tests/[^/]*$") or "."
local P = "hummer_bus_hub_planner::/gui/bus_hub_planner/consist_picker/"

-- (run.lua's second run: the game's unpack, which ignores a range)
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
	if ok then passes = passes + 1 else failures = failures + 1 end
	print((ok and "PASS " or "FAIL ") .. name .. (ok and "" or "\n     " .. tostring(err)))
end
local function eq(a, b, msg)
	if a ~= b then error((msg or "values differ") .. ": " .. tostring(a) .. " ~= " .. tostring(b), 2) end
end
local function near(a, b, msg)
	if type(a) ~= "number" or math.abs(a - b) > 1e-6 then error((msg or "not near") .. ": " .. tostring(a) .. " ~= " .. tostring(b), 2) end
end
local function truthy(v, msg) if not v then error(msg or "expected a true value", 2) end end

local calc = require(P .. "calc.lua")
local catalog = require(P .. "catalog.lua")
local store = require(P .. "store.lua")

------------------------------------------------------------------------
-- a game with models, multiple units and depots
------------------------------------------------------------------------
local TRAM, ETRAM, MONO = "TRAM", "ELECTRIC_TRAM", "ELECTRIC_TRAM_TRACK"
local PAX = 0
-- a model's metadata; o: what is different
local function model(o)
	local loads = {}
	for i, c in ipairs(o.loads or { { cap = o.seats or 20, cargo = PAX } }) do
		loads[i] = { loadConfigs = { { cargoEntry = { capacity = c.cap, cargoTypeSet = { c.cargo } } } } }
	end
	if o.loads == false then loads = {} end
	local engines = {}
	for i = 1, o.engines or 1 do engines[i] = { type = "ELECTRIC" } end
	return { metadata = { description = { name = o.name, icon20 = o.icon },
		availability = { yearFrom = o.from or 1900, yearTo = o.to or 0 },
		cost = { price = o.price or 1000 }, landVehicle = { topSpeed = o.speed or 10, engines = engines },
		extent = o.extent ~= false and { bbMax = { x = (o.len or 10) / 2 }, bbMin = { x = -(o.len or 10) / 2 } } or nil,
		transportVehicle = { carrier = o.carrier or "TRAM", compartments = loads, filterTags = o.tags or { "default" },
			engineTransportModes = o.emodes or ((o.engines or 1) > 0 and { TRAM, ETRAM } or {}),
			transportModes = o.modes or { TRAM, ETRAM } } } }
end
-- g.models[i] = { file, metadata's options }, the id is i; g.mus, g.depots
local function game(g, fn)
	local keep = {}
	for k, v in pairs(catalog.env) do keep[k] = v end
	local byFile, objs = {}, {}
	g.reads = 0
	for i, m in ipairs(g.models) do byFile[m[1]], objs[i] = i, model(m[2]) end
	g.objs = objs
	catalog.env.each = function(f) for _, m in ipairs(g.models) do f(m[1]) end end
	catalog.env.find = function(f) return byFile[f] or -1 end
	catalog.env.file = function(id) return g.models[id] and g.models[id][1] end
	catalog.env.get = function(id)
		g.reads = g.reads + 1
		if g.broken and g.broken[id] then error("not read") end
		return objs[id]
	end
	catalog.env.passenger = function() return PAX end
	catalog.env.cargoTypes = function(set, f) for _, c in ipairs(set) do f(c) end end
	catalog.env.enum = function() return nil end
	catalog.env.units = function() return g.mus or {} end
	catalog.env.depots = function() return g.depots or {} end
	local logs = {}
	local keepLog = catalog.log
	catalog.log = function(key, _, level) logs[#logs + 1] = key .. ":" .. tostring(level) end
	g.logs = logs
	catalog.forget()
	local ok, err = pcall(fn, g)
	for k in pairs(catalog.env) do catalog.env[k] = keep[k] end
	catalog.log = keepLog
	catalog.forget()
	if not ok then error(err, 0) end
end
local function names(list)
	local out = {}
	for i, u in ipairs(list) do out[i] = u.name .. (u.why and ":" .. u.why or "") end
	table.sort(out)
	return table.concat(out, " ")
end

------------------------------------------------------------------------
-- what is on sale
------------------------------------------------------------------------
test("sale: the year's ends: from its first year, not in its last; 0 and below is no end", function()
	game({ models = { { "a", { name = "first", from = 1950 } }, { "b", { name = "next", from = 1951 } },
		{ "c", { name = "last", to = 1950 } }, { "d", { name = "until", to = 1951 } }, { "e", { name = "never", to = -1 } } } }, function()
		local on, off = catalog.sale(1950)
		eq(names(on), "first never until")
		eq(names(off), "last:year next:year")
	end)
end)

test("sale: the tags: default with no depot; a depot's own, all of them; no tags of its own: never by itself", function()
	local g = { models = { { "a", { name = "plain" } }, { "b", { name = "other", tags = { "x" } } },
		{ "c", { name = "both", tags = { "x", "y" } } }, { "d", { name = "hidden", tags = {} } } } }
	game(g, function()
		eq(names((catalog.sale(1950))), "plain")
		eq(names((catalog.sale(1950, { { "default" } }))), "plain")
		eq(names((catalog.sale(1950, { { "x", "y" } }))), "both")
		eq(names((catalog.sale(1950, { { "x" } }))), "both other")
		-- two depots: what either of them sells
		eq(names((catalog.sale(1950, { { "default" }, { "x", "y" } }))), "both plain")
		eq(names((catalog.sale(1950, { {} }))), "both other plain", "base's case of a depot with no tag")
		local _, off = catalog.sale(1950)
		eq(names(off), "both:tags hidden:tags other:tags")
		g.depots = { { tags = { "x" } }, { tags = { "default" } } }
		eq(#catalog.depotTags(), 2)
		g.depots = {}
		eq(catalog.depotTags(), nil)
	end)
end)

test("sale: a monorail and its trailer are out, a trailer of the street's trams in; freight alone out, a locomotive in; other carriers out", function()
	game({ models = { { "a", { name = "mono", emodes = { MONO }, modes = { MONO } } },
		{ "b", { name = "monotrailer", engines = 0, modes = { MONO } } },
		{ "c", { name = "trailer", engines = 0 } }, { "d", { name = "freight", loads = { { cap = 9, cargo = 3 } } } },
		{ "e", { name = "steam", loads = false } }, { "f", { name = "mixed", loads = { { cap = 9, cargo = 3 }, { cap = 5, cargo = PAX } } } },
		{ "g", { name = "bus", carrier = "ROAD" } } } }, function()
		local on, off = catalog.sale(1950)
		eq(names(on), "mixed steam trailer")
		eq(names(off), "freight:freight mono:road monotrailer:road", "a bus is no tram turned down")
		for _, u in ipairs(on) do
			if u.name == "mixed" then eq(u.capacity, 5) end
			if u.name == "trailer" then eq(u.engines, 0) end
			if u.name == "steam" then eq(u.capacity, 0); eq(u.engines, 1) end
		end
	end)
end)

test("sale: one that needs the catenary is there before 1910 too", function()
	game({ models = { { "a", { name = "wired", emodes = { ETRAM } } } } }, function()
		local on = catalog.sale(1901)
		eq(names(on), "wired"); eq(on[1].electricOnly, true); eq(on[1].from, 1900)
	end)
end)

test("sale: a multiple unit is one row: its parts' sums, the latest first year, the earliest last, its own tags, its turned cars", function()
	local mus = { { file = "u.mu", name = "Set", tags = { "default" },
		vehicles = { { name = "h", forward = true }, { name = "m", forward = true }, { name = "h", forward = false } } } }
	local g = { models = { { "h", { name = "head", tags = {}, seats = 10, len = 12, price = 500, speed = 20, from = 1940, to = 1980 } },
		{ "m", { name = "middle", tags = {}, engines = 0, seats = 30, len = 10, price = 300, speed = 15, from = 1945, to = -1 } } }, mus = mus }
	game(g, function()
		local on = catalog.sale(1950)
		eq(names(on), "Set")
		local u = on[1]
		eq(table.concat(u.models, ","), "1,2,1"); eq(u.reversed[1], false); eq(u.reversed[3], true); eq(u.mu, "u.mu")
		eq(u.capacity, 50); near(u.length, 34); eq(u.price, 1300); eq(u.topSpeed, 15); eq(u.engines, 2)
		eq(u.from, 1945); eq(u.to, 1980)
		eq(names((catalog.sale(1944))), ""); eq(names((catalog.sale(1980))), "")
		mus[1].vehicles[2].name = "gone"
		catalog.forget()
		local now, off = catalog.sale(1950)
		eq(#now, 0); eq(names(off), "Set:unread head:tags middle:tags")
	end)
end)

test("sale: a multiple unit's last year, as base's store adds it up: a part's -1 says nothing, a part's 0 or less is no end for the whole", function()
	-- the parts' last years, and the years it is sold in of 1979, 1980 and 4000
	for _, c in ipairs({ { { 1980, 1990 }, "1979" }, { { 1990, 1980 }, "1979" }, { { 1980, -1 }, "1979" }, { { -1, 1980 }, "1979" },
		{ { 1980, 0 }, "1979 1980 4000" }, { { 0, 1980 }, "1979 1980 4000" }, { { 1980, -2 }, "1979 1980 4000" },
		{ { 0, -1 }, "1979 1980 4000" }, { { -1, -1 }, "1979 1980 4000" } }) do
		game({ models = { { "h", { name = "head", tags = {}, to = c[1][1] } }, { "m", { name = "middle", tags = {}, to = c[1][2] } } },
			mus = { { file = "u.mu", name = "Set", tags = { "default" }, vehicles = { { name = "h", forward = true }, { name = "m", forward = true } } } } }, function()
			local sold = {}
			for _, y in ipairs({ 1979, 1980, 4000 }) do
				if names((catalog.sale(y))) == "Set" then sold[#sold + 1] = y end
			end
			eq(table.concat(sold, " "), c[2], table.concat(c[1], ","))
		end)
	end
end)

test("sale: a model that does not read is left out and told once; nothing read at all is an error, not an empty store", function()
	local g = { models = { { "a", { name = "good" } }, { "b", { name = "bad" } } }, broken = { [2] = true } }
	game(g, function()
		local on, _, err = catalog.sale(1950)
		eq(names(on), "good"); eq(err, nil)
		g.broken[1] = true
		catalog.forget()
		on, _, err = catalog.sale(1950)
		eq(#on, 0); truthy(err)
		catalog.forget()
		catalog.env.each = function() error("no list") end
		on, _, err = catalog.sale(1950)
		eq(#on, 0); truthy(tostring(err):find("no list", 1, true)); eq(g.logs[#g.logs], "picker:models:warn")
	end)
end)

test("sale: the order: the most seats, then the newest; by a column either way, what does not read last", function()
	local list = { { name = "a", capacity = 10, from = 1900, price = 5 }, { name = "b", capacity = 30, from = 1900 },
		{ name = "c", capacity = 30, from = 1950, price = 9 }, { name = "d", from = 1990, price = 1 } }
	local function order(l)
		local out = {}
		for i, x in ipairs(l) do out[i] = x.name end
		return table.concat(out)
	end
	eq(order(calc.sorted(list)), "cbad"); eq(order(calc.sorted(list, "price")), "cadb")
	eq(order(calc.sorted(list, "price", true)), "dacb"); eq(order(calc.sorted(list, "capacity", true)), "acbd")
	eq(order(list), "abcd", "the list itself stays")
end)

------------------------------------------------------------------------
-- values
------------------------------------------------------------------------
local INFO = { [1] = { id = 1, capacity = 14, topSpeed = 16, length = 10.4, price = 300, engines = 1, onRoad = true, to = 0 },
	[2] = { id = 2, capacity = 14, topSpeed = 12, length = 9.6, price = 180, engines = 0, onRoad = true, to = 1950 },
	[3] = { id = 3, capacity = 0, topSpeed = 9, length = 5, price = 90, engines = 1, electricOnly = true, onRoad = true },
	[4] = {} }
local function info(id) return INFO[id] end

test("values: seats, the slowest top speed, length and price added up; one that does not read makes its sum unknown, not wrong", function()
	local t = calc.totals({ 1, 2, 2 }, info)
	eq(t.capacity, 42); eq(t.topSpeed, 12); near(t.length, 29.6); eq(t.price, 660)
	t = calc.totals({ 1, 4 }, info)
	eq(t.capacity, nil); eq(t.topSpeed, nil); eq(t.length, nil); eq(t.price, nil)
	t = calc.totals({}, info)
	eq(t.capacity, 0); eq(t.topSpeed, nil); eq(t.price, 0)
	eq(calc.wire({ 1, 2 }, info), false); eq(calc.wire({ 1, 3 }, info), true)
end)

test("values: a model is read once until forgotten; the price read again is the new one", function()
	local g = { models = { { "a", { name = "A", price = 100 } } } }
	game(g, function()
		eq(catalog.car(1).price, 100); eq(catalog.car(1).price, 100); eq(g.reads, 1)
		g.objs[1].metadata.cost.price = 250
		eq(catalog.car(1).price, 100)
		catalog.forget()
		eq(catalog.car(1).price, 250); eq(g.reads, 2)
		eq(next(catalog.car(9)), nil, "a model that is not there"); eq(next(catalog.car(nil)), nil)
	end)
end)

test("values: a model whose seats or whole entry do not read is asked for once, and again after forget", function()
	local g = { models = { { "a", { name = "A" } }, { "b", { name = "B" } } }, broken = { [2] = true } }
	game(g, function()
		g.objs[1].metadata.transportVehicle.compartments = nil
		local n = g.reads
		for _ = 1, 3 do eq(catalog.car(1).capacity, nil); eq(catalog.car(1).name, "A"); eq(next(catalog.car(2)), nil) end
		eq(g.reads - n, 2)
		g.broken = nil
		catalog.forget(); eq(catalog.car(2).name, "B")
	end)
end)

test("values: a model with no extent or price tells no length and no price", function()
	game({ models = { { "a", { name = "A", extent = false } } } }, function(g)
		g.objs[1].metadata.cost = nil
		local c = catalog.car(1)
		eq(c.length, nil); eq(c.price, nil); eq(c.capacity, 20); eq(c.name, "A")
	end)
end)

------------------------------------------------------------------------
-- putting a consist together
------------------------------------------------------------------------
local function car(id, rev) return { models = { id }, reversed = { rev == true }, mu = "" } end
local SET = { models = { 1, 2, 3 }, reversed = { false, false, true }, mu = "s.mu" }
-- rows as text: "1x2 2r [s.mu 1 2 3r]"
local function show(rows)
	local out = {}
	for i, r in ipairs(rows) do
		local cars = {}
		for k, id in ipairs(r.models) do cars[k] = id .. (r.reversed[k] and "r" or "") end
		out[i] = (r.mu ~= "" and "[" .. r.mu .. " " .. table.concat(cars, " ") .. "]" or table.concat(cars, " ")) .. (r.n > 1 and "x" .. r.n or "")
	end
	return table.concat(out, " ")
end

test("editor: added at the end, a run of one is one row; more, less, and the last taken off takes its row", function()
	local rows = {}
	calc.add(rows, car(1)); calc.add(rows, car(2)); calc.add(rows, car(2))
	eq(show(rows), "1 2x2")
	eq(calc.more(rows, 1), true); eq(show(rows), "1x2 2x2")
	eq(calc.less(rows, 1), true); eq(calc.less(rows, 1), true); eq(show(rows), "2x2")
	eq(calc.less(rows, 1), true); eq(calc.less(rows, 1), true); eq(#rows, 0)
	eq(calc.less(rows, 1), false); eq(calc.more(rows, 1), false); eq(calc.flip(rows, 1), false)
	calc.add(rows, car(1)); calc.add(rows, car(2)); calc.add(rows, car(1))
	calc.less(rows, 2)
	eq(show(rows), "1x2", "the rows that meet are one")
end)

test("editor: a row moved before or after another; onto itself nothing", function()
	local rows = calc.rows({ models = { 1, 2, 3, 3 }, reversed = {} })
	eq(show(rows), "1 2 3x2")
	eq(calc.move(rows, 3, 1, true), true); eq(show(rows), "3x2 1 2")
	eq(calc.move(rows, 1, 3, false), true); eq(show(rows), "1 2 3x2")
	eq(calc.move(rows, 2, 2, true), false); eq(calc.move(rows, 1, 2, true), false, "where it is")
	eq(calc.move(rows, 2, 1, false), false); eq(calc.move(rows, 9, 1, true), false); eq(calc.move(rows, 1, 9, true), false)
	rows = calc.rows({ models = { 1, 2, 1 } })
	eq(calc.move(rows, 2, 3, false), true); eq(show(rows), "1x2 2")
end)

test("editor: a car turned is a row of its own; turned back it joins; a whole set is turned end for end", function()
	local rows = calc.rows({ models = { 1, 1 } })
	calc.add(rows, car(1, true))
	eq(show(rows), "1x2 1r")
	eq(calc.flip(rows, 2), true); eq(show(rows), "1x3")
	eq(calc.flip(rows, 1), true); eq(show(rows), "1rx3")
	rows = {}
	calc.add(rows, SET); calc.add(rows, SET)
	eq(show(rows), "[s.mu 1 2 3r]x2")
	eq(calc.flip(rows, 1), true); eq(show(rows), "[s.mu 3 2r 1r]x2")
	eq(SET.models[1], 1, "the set of the list is as it was")
	calc.flip(rows, 1); eq(show(rows), "[s.mu 1 2 3r]x2")
end)

test("editor: the content to buy and back: groups, files and sides; a set is counted as a set", function()
	local rows = {}
	calc.add(rows, car(1)); calc.add(rows, SET); calc.add(rows, SET); calc.add(rows, car(2, true))
	local c = calc.content(rows)
	eq(table.concat(c.models, ","), "1,1,2,3,1,2,3,2"); eq(table.concat(c.groups, ","), "1,3,3,1")
	eq(table.concat(c.mu, "|"), "|s.mu|s.mu|"); eq(c.reversed[4], true); eq(c.reversed[5], false); eq(c.reversed[8], true)
	eq(show(calc.rows(c)), "1 [s.mu 1 2 3r]x2 2r")
	calc.more(rows, 2); eq(#calc.content(rows).models, 11)
	-- groups that do not add up: car by car
	eq(show(calc.rows({ models = { 1, 2 }, groups = { 3 }, mu = { "x" } })), "1 2")
	eq(show(calc.rows({ models = { 1, 1 }, groups = { 2 } })), "1 1", "a group with no set's name stays one")
	eq(calc.content({}).models[1], nil); eq(#calc.rows(nil), 0)
end)

test("editor: two contents are the same by models, sides and sets; not by how nothing turned is written", function()
	local a = { models = { 1, 2 } }
	eq(calc.print(a), calc.print({ models = { 1, 2 }, reversed = { false, false }, groups = { 1, 1 }, mu = { "", "" } }))
	truthy(calc.print(a) ~= calc.print({ models = { 1, 2 }, reversed = { false, true } }))
	truthy(calc.print(a) ~= calc.print({ models = { 1, 2 }, groups = { 2 }, mu = { "s.mu" } }))
	truthy(calc.print(a) ~= calc.print({ models = { 2, 1 } }))
end)

test("editor: one past its sale stays, and can be moved and taken off, not added to; on sale it can", function()
	eq(calc.retired({ 2 }, info, 1950), true); eq(calc.retired({ 2 }, info, 1949), false)
	eq(calc.retired({ 1, 3 }, info, 2100), false); eq(calc.retired({ 1, 2 }, info, 1960), true); eq(calc.retired({ 4 }, info, 1960), false)
	local rows = calc.rows({ models = { 1, 2, 2 } })
	eq(calc.canMore(rows[2], info, 1960), false); eq(calc.canMore(rows[2], info, 1940), true); eq(calc.canMore(rows[1], info, 1960), true)
	eq(calc.less(rows, 2), true); eq(calc.move(rows, 2, 1, true), true); eq(show(rows), "2 1")
end)

test("editor: no engine, no seats: not chosen, not saved; no name: not saved; a model that does not read stops neither", function()
	eq(calc.blocked({ 2, 2 }, info), "motor"); eq(calc.blocked({}, info), "motor"); eq(calc.blocked({ 3 }, info), "seats")
	eq(calc.blocked({ 3, 2 }, info), nil); eq(calc.blocked({ 1 }, info), nil)
	eq(calc.blocked({ 2, 4 }, info), nil); eq(calc.blocked({ 3, 4 }, info), nil)
	eq(calc.saveBlocked({ 1 }, info, ""), "name"); eq(calc.saveBlocked({ 1 }, info, "  \t"), "name"); eq(calc.saveBlocked({ 1 }, info, "x"), nil)
	eq(calc.saveBlocked({ 2 }, info, ""), "motor"); eq(calc.saveBlocked({ 3 }, info, "x"), "seats")
end)

------------------------------------------------------------------------
-- the store
------------------------------------------------------------------------
local data
local FILES = { ["a.mdl"] = 1, ["b.mdl"] = 2, ["c.mdl"] = 3 }
local function kept(fn, start)
	data = start
	local keep, keepLog = {}, store.log
	for k, v in pairs(store.env) do keep[k] = v end
	local L = {}
	store.env.get = function() return true, data end
	store.env.set = function(t) data = t; L.writes = (L.writes or 0) + 1; return true end
	store.env.find = function(f) return FILES[f] end
	store.env.file = function(id) for f, i in pairs(FILES) do if i == id then return f end end end
	store.log = function(key, _, level) L[#L + 1] = key .. ":" .. tostring(level) end
	local ok, err = pcall(fn, L)
	for k in pairs(store.env) do store.env[k] = keep[k] end
	store.log = keepLog
	if not ok then error(err, 0) end
end
local function listed(st)
	local out = {}
	for i, e in ipairs(st.list) do out[i] = e.id .. "=" .. e.name end
	return table.concat(out, " ")
end
local ONE = { models = { 1, 2 }, reversed = { false, true }, groups = { 1, 1 } }

test("store: kept, written over, copied, removed and read back; the newest first; the same content twice is two", function()
	kept(function()
		eq(store.KEY, "hummer_tram_consists")
		eq(#store.load().list, 0)
		local a = store.save("First", ONE)
		local b = store.save("Second", { models = { 1, 2, 3 }, groups = { 1, 2 }, mu = { "", "s.mu" } })
		local c = store.save("First", ONE)
		eq(a, "1"); eq(b, "2"); eq(c, "3")
		local st = store.load()
		eq(listed(st), "3=First 2=Second 1=First"); eq(st.read, true)
		eq(table.concat(st.list[1].models, ","), "1,2"); eq(st.list[1].reversed[2], true); eq(st.list[1].reversed[1], false)
		eq(st.list[2].groups[2], 2); eq(st.list[2].mu[2], "s.mu"); eq(st.list[2].mu[1], "")
		eq(store.save("Renamed", { models = { 3 } }, a), "1")
		st = store.load()
		eq(listed(st), "3=First 2=Second 1=Renamed"); eq(table.concat(st.list[3].models, ","), "3")
		eq(store.remove(b), true); eq(listed(store.load()), "3=First 1=Renamed")
		eq(store.remove(b), false)
		-- a removed one's number is not given again
		store.remove(c); eq(store.save("Next", ONE), "4")
		eq(data.v, 1)
	end)
end)

test("store: what goes to the save is tables with string keys, strings and numbers", function()
	kept(function()
		store.save("Name\nwith a break", ONE)
		local function plain(t)
			for k, v in pairs(t) do
				eq(type(k), "string")
				if type(v) == "table" then plain(v) else truthy(type(v) == "string" or type(v) == "number", type(v)) end
			end
		end
		plain(data)
		eq(store.load().list[1].name, "Name with a break")
	end)
end)

test("store: all removed, it can be written again", function()
	kept(function()
		store.remove(store.save("Only", ONE))
		eq(next(data.list), nil)
		local st = store.load()
		eq(st.read, true); eq(#st.list, 0)
		eq(store.save("Again", ONE), "2")
		-- a save data gives no empty table back: v alone is a list read
		data = { v = 1, next = 3 }
		eq(store.load().read, true); eq(store.save("Third", ONE), "3"); eq(listed(store.load()), "3=Third")
	end)
end)

test("store: a later version is neither read nor written; nor is one that does not read", function()
	kept(function(L)
		data = { v = 2, list = { ["1"] = { name = "x", cars = "0a.mdl" } } }
		local before = data
		local st = store.load()
		eq(#st.list, 0); eq(st.read, false); eq(st.why, "version")
		local id, why = store.save("No", ONE)
		eq(id, nil); eq(why, "version"); eq(store.remove("1"), false); eq(L.writes, nil); eq(data, before); eq(data.v, 2)
		data = "junk"
		eq(store.load().read, false); id, why = store.save("No", ONE); eq(id, nil); eq(why, "unread"); eq(data, "junk")
		store.env.get = function() return false, "no save" end
		eq(store.load().why, "unread"); eq(store.save("No", ONE), nil); eq(L.writes, nil)
	end)
end)

test("store: a broken row is left out and stays in the save; the rest is read", function()
	kept(function(L)
		data = { v = 1, next = 9, list = { ["1"] = { name = "good", cars = "0a.mdl\n1b.mdl" }, ["2"] = 7, ["3"] = { name = "x" },
			["4"] = { name = "x", cars = "zz" }, ["5"] = { cars = "0a.mdl" }, x = { name = "x", cars = "0a.mdl" } } }
		eq(listed(store.load()), "1=good"); eq(L[1], "picker:rows:warn")
		eq(store.save("new", ONE), "9")
		eq(data.list["2"], 7); eq(data.list["4"].cars, "zz"); eq(data.list.x.name, "x"); eq(data.next, 10)
		-- the next number lost: past the largest there
		data.next = nil
		eq(store.save("more", ONE), "10")
	end)
end)

test("store: a consist with a model the game has no more is listed as missing, and comes back with it", function()
	kept(function()
		store.save("Lost", ONE)
		FILES["b.mdl"] = nil
		local ok, err = pcall(function()
			local e = store.load().list[1]
			eq(e.missing, true); eq(e.models, nil); eq(e.name, "Lost"); eq(#e.files, 2)
			eq(store.save("Bad", { models = { 2 } }), nil, "a model with no file is not kept")
			FILES["b.mdl"] = 12
			eq(table.concat(store.load().list[1].models, ","), "1,12")
			eq(store.remove("1"), true)
		end)
		FILES["b.mdl"] = 2
		truthy(ok, err)
	end)
end)

test("store: a write refused tells so, one warn", function()
	kept(function(L)
		store.env.set = function() return false, "refused" end
		local id, why = store.save("No", ONE)
		eq(id, nil); eq(why, "write"); eq(L[1], "picker:write:warn")
	end)
end)

test("store: rows of before taken over: oldest first, so the newest stays first; once; a removed one does not come back; the same again after a change does", function()
	kept(function()
		local rows = { { text = "tram\n0a.mdl", name = "A", files = { "a.mdl" }, reversed = { false } },
			{ text = "tram\n1b.mdl\n0gone.mdl", name = "b.mdl", files = { "b.mdl", "gone.mdl" }, reversed = { true, false } } }
		eq(store.import(rows), 2)
		eq(listed(store.load()), "2=b.mdl 1=A"); eq(store.load().list[1].missing, true)
		eq(data.imported["1"], "tram\n0a.mdl"); eq(data.imported["2"], rows[2].text)
		for k in pairs(data.imported) do eq(type(k), "string") end
		local before = data
		eq(store.import(rows), 0); eq(data, before, "written again")
		store.remove("1"); eq(store.import(rows), 0); eq(listed(store.load()), "2=b.mdl")
		rows[3] = { text = "tram\n1a.mdl", name = "A", files = { "a.mdl" }, reversed = { true } }
		eq(store.import(rows), 1); eq(listed(store.load()), "3=A 2=b.mdl"); eq(data.imported["3"], "tram\n1a.mdl")
		eq(store.import({}), 0); eq(store.import(nil), 0)
	end)
	kept(function(L)
		data = { v = 2 }
		eq(store.import({ { text = "t", name = "A", files = { "a.mdl" } } }), 0); eq(L.writes, nil)
	end)
end)

------------------------------------------------------------------------
-- the sizes
------------------------------------------------------------------------
local layout = require(P .. "layout.lua")
test("layout: a row's parts add up to the list's width at every money and font: what is left is the name's; the widths are ones with a class", function()
	local function width(px) return function(s) return #s * px end end
	for _, screen in ipairs({ "pick", "edit" }) do
		for _, px in ipairs({ 7, 9, 11 }) do
			local cols, room = layout.columns(screen, { { "184", "60", "31 m", "$12,345" }, { "20", "40", "112 m", "$12,345,678" } }, width(px))
			local sum = layout.STRIP[screen] + layout.GAP + room
			for i, w in ipairs(cols) do
				eq(w % layout.STEP, 0); truthy(w >= layout.COL_MIN[screen][i]); sum = sum + layout.GAP + w
			end
			truthy(cols[4] >= 11 * px)
			if screen == "edit" then sum = sum + layout.GAP + layout.SMALL end
			truthy(sum <= layout.rowWidth(screen) and sum > layout.rowWidth(screen) - layout.STEP, screen .. " " .. sum)
			eq(room % layout.STEP, 0)
		end
	end
	eq(layout.LEFT.pick + layout.GAP + layout.right("pick"), layout.WIDTH); eq(layout.LEFT.edit + layout.GAP + layout.right("edit"), layout.WIDTH)
end)

test("layout: a picture is as wide as the car is long, no wider than its room, a length not read takes the room", function()
	eq(layout.picture(15, 22, 100), 55); eq(layout.picture(60, 22, 100), 100); eq(layout.picture(nil, 22, 68), 68); eq(layout.picture(0.1, 22, 68), 8)
end)

------------------------------------------------------------------------
-- the window
------------------------------------------------------------------------
-- builtin's and react's parts as plain nodes: { widget, params }, a recipe's
-- call { recipe, params, out }
local function stand()
	local builtin = setmetatable({ type = { Orientation = { Vertical = "v", Horizontal = "h" }, ImageViewScaling = { AutoFit = "fit" },
		ScrollBarPolicy = { AlwaysOff = "off" } } }, { __index = function(_, k)
		return function(a, b) return { widget = k, params = b or a } end
	end })
	local R = { hooks = {}, joins = {} }
	function R.run()
		local fs = R.joins
		R.joins, R.joining = {}, "join"
		for _, f in ipairs(fs) do f() end
		R.joining = nil
	end
	local function state(v) local s = { v = v }; function s:old() return self.v end; function s:set(x) self.v = x end; return s end
	local react = { useState = state, useNodeRef = function() return {} end, ref = function(r) return r end,
		enqueueJoin = function(f) R.joins[#R.joins + 1] = f; if not R.hold then R.run() end end,
		onStep = function(f) R.hooks.step = f end, onStepTimer = function(f) R.hooks.timer = f end, onUnmount = function(f) R.hooks.unmount = f end,
		onDragAndDrop = function(t) R.hooks.drags = R.hooks.drags or {}; table.insert(R.hooks.drags, t) end }
	function react.RegisterRecipe(name, fn) return function(p) return { recipe = name, params = p, out = fn(p) } end end
	function react.RegisterWrapperRecipe(name, _, fn) return react.RegisterRecipe(name, fn) end
	return react, builtin, R
end
local function all(node, pred, out)
	out = out or {}
	if pred(node) then out[#out + 1] = node end
	for _, v in pairs(node) do if type(v) == "table" then all(v, pred, out) end end
	return out
end
local function has(class)
	return function(n) return n.widget and type(n.params.meta) == "table" and (", " .. tostring(n.params.meta.class) .. ","):find(", " .. class .. ",", 1, true) ~= nil end
end
local window = require(P .. "window.lua")
local confirm = require(P .. "confirm.lua")

-- A window over a made-up host. w.h: what the host says; w.calls: what it was
-- asked to do; w.draw(): the window's tree
local function picker(fn, g)
	local GAME = { models = { { "a.mdl", { name = "Head", seats = 20, price = 100, speed = 20, len = 10, icon = "head.tga" } },
		{ "b.mdl", { name = "Car", engines = 0, seats = 30, price = 50, speed = 15, len = 8, icon = "car.tga" } },
		{ "c.mdl", { name = "Old", seats = 10, price = 40, to = 1950, icon = "old.tga" } } } }
	game(g or GAME, function()
		kept(function(L)
			window._reset()
			local react, builtin, R = stand()
			local w = { R = R, up = nil, logs = L, calls = {}, asked = {}, n = 0 }
			w.h = { running = { { key = "1,2", models = { 1, 2 } }, { key = "3", models = { 3 } } }, onSale = false, note = "EMPTY", chosen = "1,2",
				blocked = false, year = 1950, scale = "small" }
			local saved = store.load()
			local function held(id) return w.h.blocked and id ~= nil and w.h.chosen == "saved:" .. id end
			local host = { print = function() return tostring(w.n) end, changed = function() w.changed = (w.changed or 0) + 1 end,
				view = function()
					w.views = (w.views or 0) + 1
					if w.none then return nil end
					local h = { saved = saved.list, savedRead = saved.read, can = function(k) return k ~= w.cannot end }
					for k, v in pairs(w.h) do h[k] = v end
					return h
				end,
				choose = function(k)
					w.calls[#w.calls + 1] = "choose " .. k
					if w.h.blocked or w.h.chosen == k then return false end
					w.h.chosen = k
					return true
				end,
				chooseOnce = function(c) w.calls[#w.calls + 1] = "once " .. calc.print(c); w.h.once, w.h.chosen = c, "once"; return true end,
				save = function(name, c, id)
					if held(id) then return nil, "busy" end
					local got, why = store.save(name, c, id)
					saved = store.load()
					return got, why
				end,
				remove = function(id)
					if held(id) then return false, "busy" end
					local ok, why = store.remove(id)
					saved = store.load()
					return ok, why
				end,
				held = held, reread = function() saved = store.load() end }
			local windows = { removeAllWindows = function() w.up = nil end, addSingletonWindow = function(r, p) w.up = { r, p }; w.opens = (w.opens or 0) + 1 end,
				moveSingletonWindowToFront = function() w.front = (w.front or 0) + 1 end,
				addWindow = function(_, key, p) w.asked[#w.asked + 1] = p; eq(key, "hummer_consist_picker.delete") end,
				removeWindow = function(_, key) w.removed = (w.removed or 0) + 1; eq(key, "hummer_consist_picker.delete") end }
			local errors = {}
			w.errors = errors
			local guard = { shortError = tostring, call = function(name, f, ...)
				local r = { pcall(f, ...) }
				if not r[1] then errors[#errors + 1] = name .. ": " .. tostring(r[2]) end
				return r[1], r[2]
			end }
			function guard.wrap(name, f, none) return function(...) local ok, v = guard.call(name, f, ...); if ok then return v end return none end end
			local S = window.make({ react = react, builtin = builtin, guard = guard, T = function(k, p) return k .. (p and p.name and "(" .. p.name .. ")" or "") end,
				text = { width = function(s, px) return #s * px / 2 end, fit = function(s, px, max)
					if #s * px / 2 <= max then return s end
					return s:sub(1, math.max(0, math.floor(max / px * 2) - 3)) .. "..."
				end, fonts = function(scale) local n = scale == "large" and 21 or 16; return { headline = n, body = n - 2, annotation = n - 4 } end },
				money = function(n) return "$" .. string.format("%d", n) end, windows = function() return windows end,
				log = function(k) L[#L + 1] = k end, host = host })
			w.S = S
			function w.draw() R.hooks = {}; return S.Window({ serial = w.up[2].serial }).out end
			function w.button(tip) return all(w.draw(), function(n) return n.widget == "Button" and n.params.meta.tooltip == tip end)[1] end
			function w.texts(s) return all(w.draw(), function(n) return n.widget == "TextView" and n.params.text == s end) end
			local keepReq = ug_require
			ug_require = function(path) eq(path, "::/gui/menu/dialog_react_util.tl"); return { DialogWindow = "dialog" } end
			local ok, err = pcall(fn, w, S)
			ug_require = keepReq
			pcall(S.close)
			if not ok then error(err, 0) end
			eq(table.concat(errors, "\n"), "", "an error was caught")
		end)
	end)
end
local function keys(l) local out = {}; for i, r in ipairs(l.rows) do out[i] = r.key end; return table.concat(out, " ") end

test("window: opens on the list, what is chosen shown; pressed again it comes to the front as it is; closed and opened it starts anew", function()
	picker(function(w, S)
		eq(S.look().open, false); eq(S.run("new"), false)
		eq(S.open(), true); eq(w.opens, 1)
		local l = S.look()
		eq(l.screen, "pick"); eq(l.sel, "1,2"); eq(l.chosen, "1,2"); eq(#l.lists, 2)
		eq(l.lists[1].kind, "saved"); eq(l.lists[1].note, "PICK_NONE"); eq(l.lists[2].kind, "running"); eq(keys(l.lists[2]), "1,2 3")
		eq(l.lists[2].rows[1].name, "Head"); eq(l.lists[2].rows[1].under, "+ Car"); eq(l.lists[2].rows[1].cells, "50 | 54 | 18 m | $150")
		eq(l.lists[2].rows[2].note, "PICK_ENDED"); eq(l.sums, "50 | 54 km/h | 18 m | $150")
		local win = w.draw()
		eq(win.params.title, "PICK_TITLE"); eq(win.params.id, window.WINDOW_ID)
		truthy(S.run("new")); eq(S.open(), true); eq(w.opens, 1); eq(S.look().screen, "edit")
		w.draw().params.onClose()
		eq(w.up, nil); eq(S.isOpen(), false); S.open(); eq(S.look().screen, "pick"); eq(w.opens, 2)
	end)
end)

test("window: put together, saved, chosen: the saved one is listed and shown, and chosen only by its button, which closes the window", function()
	picker(function(w, S)
		S.open()
		w.texts("PICK_NEW"); S.run("new")
		local l = S.look()
		eq(l.lists[1].kind, "motors"); eq(keys(l.lists[1]), "a.mdl"); eq(l.lists[2].kind, "trailers"); eq(keys(l.lists[2]), "b.mdl")
		eq(l.onSale, 2); eq(#l.left, 1); eq(l.left[1].why, "year")
		eq(l.can.use, "PICK_NEED_MOTOR"); eq(l.can.save, "PICK_NEED_MOTOR"); eq(l.edit.warn, "PICK_NEED_MOTOR")
		S.run("add", "b.mdl"); eq(S.look().edit.warn, "PICK_NEED_MOTOR")
		S.run("add", "a.mdl"); eq(S.look().edit.warn, nil); eq(S.look().can.use, "yes"); eq(S.look().can.save, "PICK_NEED_NAME")
		S.run("move", 2, 1, true); S.run("more", 2); S.run("flip", 1); eq(S.look().edit.print, ":1r;:2;:2")
		eq(S.look().sums, "80 | 54 km/h | 26 m | $200")
		S.run("name", "City"); eq(S.look().can.save, "yes")
		eq(S.run("save"), true)
		l = S.look()
		eq(l.screen, "pick"); eq(l.sel, "saved:1"); eq(l.chosen, "1,2", "saving chooses nothing"); eq(l.saved, 1)
		eq(l.lists[1].rows[1].name, "City"); eq(l.lists[1].rows[1].under, "Head + Car ×2"); eq(l.lists[1].note, nil)
		eq(store.load().list[1].reversed[1], true); eq(#w.calls, 0)
		eq(S.run("use"), true); eq(w.calls[1], "choose saved:1"); eq(S.isOpen(), false); eq(w.up, nil)
		-- chosen already: the window closes all the same
		S.open(); eq(S.look().sel, "saved:1"); eq(S.run("use"), true); eq(S.isOpen(), false)
	end)
end)

test("window: the editor's own choice: a saved one not changed is that one, else it is for now only; going back drops what was put together", function()
	picker(function(w, S)
		store.save("Mine", { models = { 1, 2 } })
		S.open(); S.run("show", "saved:1"); S.run("edit")
		eq(S.look().edit.id, "1"); eq(S.look().edit.name, "Mine")
		S.run("use"); eq(w.calls[1], "choose saved:1")
		S.open(); S.run("edit"); S.run("more", 2); S.run("use"); eq(w.calls[2], "once :1;:2;:2"); eq(w.h.chosen, "once")
		-- shown, in no list; it can be copied, not edited or deleted
		S.open(); local l = S.look()
		eq(l.sel, "once"); eq(l.once, true); eq(l.can.copy, "yes"); eq(l.can.edit, "PICK_EDIT_NO"); eq(l.can.delete, "PICK_DELETE_NO"); eq(l.sums, "80 | 54 km/h | 26 m | $200")
		S.run("copy"); eq(S.look().edit.id, nil); eq(S.look().edit.name, ""); S.run("less", 1); S.run("back")
		eq(S.look().sel, "once"); eq(#store.load().list, 1); eq(store.load().list[1].name, "Mine")
		-- the name alone changed: not what is saved
		S.run("show", "saved:1"); S.run("edit"); S.run("name", "Yours"); S.run("use"); eq(w.calls[3], "once :1;:2")
	end)
end)

test("window: edit, copy, delete: written over, a second one, asked about first; cancel keeps it", function()
	picker(function(w, S)
		store.save("Mine", { models = { 1 } })
		S.open(); S.run("show", "saved:1"); S.run("edit"); S.run("add", "b.mdl"); S.run("name", "Ours"); S.run("save")
		eq(listed(store.load()), "1=Ours"); eq(#store.load().list[1].models, 2)
		S.run("copy"); eq(S.look().edit.name, "Ours"); S.run("save"); eq(listed(store.load()), "2=Ours 1=Ours"); eq(S.look().sel, "saved:2")
		eq(S.run("delete"), true); eq(w.asked[1].displayText, "PICK_ASK_TEXT(Ours)"); eq(S.look().ask, true); eq(#store.load().list, 2)
		eq(w.asked[1].choices[1].text, "PICK_CANCEL"); eq(w.asked[1].choices[1].isSecondary, true); eq(w.asked[1].choices[2].text, "PICK_DELETE")
		S.run("answer", false); eq(S.look().ask, false); eq(#store.load().list, 2)
		S.run("delete"); S.run("answer", true); eq(listed(store.load()), "1=Ours"); eq(S.look().ask, false); eq(S.look().sel, "1,2", "the one chosen is shown")
		eq(S.run("edit"), false); eq(S.run("delete"), false)
		-- the window goes, its question too
		S.run("show", "saved:1"); S.run("delete"); S.close(); eq(#store.load().list, 1)
		w.asked[#w.asked].choices[2].onClick(); eq(#store.load().list, 1, "answered after the window was gone")
	end)
end)

test("window: while something is bought: not chosen, the chosen saved one not saved over nor deleted, the others can be", function()
	picker(function(w, S)
		store.save("A", { models = { 1 } }); store.save("B", { models = { 1, 2 } })
		w.h.chosen = "saved:1"
		S.open(); w.h.blocked, w.n = true, 1; w.draw(); w.R.hooks.timer()
		local l = S.look()
		eq(l.sel, "saved:1"); eq(l.can.use, "TIP_BUSY"); eq(l.can.delete, "TIP_BUSY"); eq(S.run("delete"), false); eq(S.run("use"), false); eq(#w.calls, 0)
		S.run("edit"); eq(S.look().can.save, "TIP_BUSY"); eq(S.look().can.use, "TIP_BUSY"); local ok, why = S.run("save"); eq(ok, false); eq(why, "busy")
		S.run("back"); S.run("show", "saved:2"); eq(S.look().can.delete, "yes"); S.run("edit"); S.run("name", "B2"); eq(S.run("save"), true); eq(listed(store.load()), "2=B2 1=A")
		-- it begins while the question is up
		w.h.blocked = false; S.run("show", "saved:1"); S.run("delete"); w.h.blocked = true; S.run("answer", true)
		eq(#store.load().list, 2); eq(S.look().msg, "TIP_BUSY"); eq(#w.texts("TIP_BUSY"), 1)
	end)
end)

test("window: a car gone: grey, deleted only; no longer on sale: chosen and edited, one more of it refused; off the street: no reason given", function()
	picker(function(w, S)
		store.save("Old", { models = { 3, 1 } }); store.save("Lost", { models = { 2 } })
		FILES["b.mdl"] = nil
		local ok, err = pcall(function()
			S.open(); S.run("show", "saved:2")
			local l = S.look()
			eq(l.lists[1].rows[2].note, "PICK_MISSING"); eq(l.lists[1].rows[2].cells, "– | – | – | –"); eq(l.sums, "– | – | – | –")
			eq(l.can.use, "PICK_MISSING"); eq(l.can.edit, "PICK_MISSING"); eq(l.can.copy, "PICK_MISSING"); eq(l.can.delete, "yes"); eq(S.run("edit"), false); w.draw()
			S.run("show", "saved:1"); l = S.look()
			eq(l.lists[1].rows[1].note, "PICK_ENDED"); eq(l.can.use, "yes")
			S.run("edit"); eq(S.look().edit.rows[1].more, false); eq(S.look().edit.rows[2].more, true)
			eq(S.run("more", 1), false); eq(S.run("more", 2), true)
			local more = all(w.draw(), function(n) return n.widget == "Button" and n.params.meta.tooltip == "PICK_ENDED" end)
			eq(#more, 1); truthy(more[1].params.meta.class:find("disabled", 1, true)); more[1].params.onClick(); eq(S.look().edit.print, ":3;:1;:1")
			S.run("back"); w.cannot = "saved:1"; S.run("show", "1,2"); S.run("show", "saved:1"); eq(S.look().can.use, "no")
			local use = all(w.draw(), has("primary"))[1]
			eq(use.params.meta.enabled, false); eq(use.params.meta.tooltip, nil)
		end)
		FILES["b.mdl"] = 2
		truthy(ok, err)
	end)
end)

test("window: none in service: the quietest under the other head; nothing at all: the sentence; the saved ones not read: told, nothing saved, still chosen for now", function()
	picker(function(w, S)
		w.h.running, w.h.onSale, w.h.chosen = { { key = "1", models = { 1 } } }, true, "1"
		S.open(); eq(S.look().lists[2].kind, "onsale"); eq(#w.texts("PICK_ONSALE"), 1); S.close()
		w.h.running, w.h.onSale, w.h.chosen = {}, false, nil
		S.open(); local l = S.look(); eq(l.lists[2].kind, "running"); eq(l.lists[2].note, "EMPTY"); eq(l.sel, nil); eq(l.can, nil); eq(S.run("use"), false); w.draw(); S.close()
		data = { v = 2 }
		S.open(); l = S.look(); eq(l.savedRead, false); eq(l.lists[1].note, "PICK_UNREAD")
		S.run("new"); S.run("add", "a.mdl"); S.run("name", "x"); eq(S.look().can.save, "PICK_UNREAD"); eq(S.look().can.use, "yes")
		eq(S.run("save"), false); eq(S.look().msg, "PICK_UNREAD"); eq(data.v, 2); eq(S.look().screen, "edit")
	end)
end)

test("window: a write refused: its text, the editor stays as it was; the next try takes the text away", function()
	picker(function(w, S)
		S.open(); S.run("new"); S.run("add", "a.mdl"); S.run("name", "x")
		local set = store.env.set
		store.env.set = function() return false, "refused" end
		eq(S.run("save"), false); eq(S.look().screen, "edit"); eq(S.look().msg, "PICK_SAVE_FAILED"); eq(#w.texts("PICK_SAVE_FAILED"), 1); eq(S.look().edit.name, "x")
		eq(w.logs[#w.logs], "picker:write:warn")
		store.env.set = set
		eq(S.run("save"), true); eq(S.look().msg, nil)
	end)
end)

test("window: the heads sort, again the other way round; a screen keeps its own; a head's tooltip is its name, the speed's with its unit", function()
	picker(function(w, S)
		store.save("A", { models = { 1 } }); store.save("B", { models = { 1, 2, 2 } })
		S.open(); eq(keys(S.look().lists[1]), "saved:2 saved:1")
		local heads = all(w.draw(), has("bhp-pick-head"))
		eq(#heads, 8); eq(heads[1].params.meta.tooltip ~= nil, true)
		local t = {}; for _, h in ipairs(heads) do t[h.params.meta.tooltip] = h.params.onClick end
		truthy(t["PICK_SPEED (km/h)"]); t.PICK_PRICE(); eq(S.look().sort, "price"); eq(S.look().asc, false)
		w.draw(); S.run("sort", "price"); eq(S.look().asc, true); eq(keys(S.look().lists[1]), "saved:1 saved:2"); eq(keys(S.look().lists[2]), "3 1,2")
		S.run("new"); eq(S.look().sort, "capacity"); S.run("sort", "length"); S.run("back"); eq(S.look().sort, "price"); eq(S.run("sort", "noise"), false)
	end)
end)

test("window: the name is kept at each key: the save button wakes with the first, and a key drawn later than its editor changes nothing", function()
	picker(function(w, S)
		S.open(); S.run("new"); S.run("add", "a.mdl")
		local field = all(w.draw(), function(n) return n.widget == "TextInputField" end)[1].params
		eq(field.value, ""); eq(field.placeholderText, "PICK_NAME"); eq(field.maxLength, store.NAME_MAX)
		field.onTyping("N"); eq(S.look().can.save, "yes"); field.onTyping("Ne"); eq(S.look().edit.name, "Ne")
		eq(all(w.draw(), function(n) return n.widget == "TextInputField" end)[1].params.value, "", "the field is not written over while typed in")
		field.onCancel(); eq(S.look().edit.name, ""); field.onValueChange("New"); eq(S.look().edit.name, "New")
		S.run("back"); S.run("new"); field.onTyping("late"); field.onValueChange("late"); eq(S.look().edit.name, "")
		S.close(); field.onTyping("gone"); field.onValueChange("gone")
	end)
end)

test("window: a row dragged onto another goes there, from above after it, from below before it; another's drag is not taken", function()
	picker(function(w, S)
		local keep = api
		api = { gui = { DataTransferItem = { new = function(res, d) return { res = res, data = d } end }, dnd = { getAllTransferData = function() return {} end } } }
		local ok, err = pcall(function()
			S.open(); S.run("new"); S.run("add", "a.mdl"); S.run("add", "b.mdl"); S.run("flip", 2); S.run("add", "b.mdl")
			w.draw()
			local d = w.R.hooks.drags
			eq(#d, 3)
			local function with(items) return { getAllItems = function() return items end } end
			local items = d[1].grab()
			eq(items[1].res, window.DND_RES); eq(d[3].filter(nil, items[1].data), true); eq(d[3].filter(nil, {}), false)
			d[3].enter(with(items)); eq(d[3].drop(with(items)), true); eq(S.look().edit.print, ":2r;:2;:1")
			w.draw(); d = w.R.hooks.drags; d[1].drop(with(d[3].grab())); eq(S.look().edit.print, ":1;:2r;:2")
			eq(d[1].drop(with({ { data = { other = true } } })), false)
			api.gui.DataTransferItem.new = function() error("no res") end
			eq(d[1].grab(), nil); eq(w.logs[#w.logs], "picker:drag")
		end)
		api = keep
		truthy(ok, err)
	end)
end)

test("window: a multiple unit is one row, one more or less of it a whole one", function()
	picker(function(w, S)
		S.open(); S.run("new"); local l = S.look()
		local key
		for _, x in ipairs(l.lists) do for _, r in ipairs(x.rows) do if r.name == "Pair" then key = r.key end end end
		eq(key, "p.mu"); S.run("add", key); S.run("more", 1)
		local r = S.look().edit.rows[1]
		eq(r.name, "Pair"); eq(r.n, 2); eq(#r.models, 2); S.run("less", 1); eq(S.look().edit.print, "p.mu:1,2"); eq(#all(w.draw(), function(n) return n.params and n.params.meta and n.params.meta.tooltip == "PICK_DROP" end), 1)
	end, { models = { { "a.mdl", { name = "Head" } }, { "b.mdl", { name = "Car", engines = 0 } } },
		mus = { { file = "p.mu", name = "Pair", tags = { "default" }, vehicles = { { name = "a.mdl", forward = true }, { name = "b.mdl", forward = true } } } } })
end)

-- the pictures in a part: their widths, and the room they take
local function pics(node)
	local out, w = {}, 0
	for _, n in ipairs(all(node, function(x) return x.widget == "ImageView" and tostring(x.params.meta.class):find("bhp-pick-pic,", 1, true) ~= nil end)) do
		out[#out + 1] = tonumber(n.params.meta.class:match("pic(%d+)"))
		w = w + out[#out] + (#out > 1 and layout.PIC_GAP or 0)
	end
	return out, w
end
-- each strip of a screen has a picture, within its width; the wide ones at
-- least as wide as least (by the strip's own width)
local function strips(w, least)
	local n = 0
	for _, s in ipairs(all(w.draw(), has("bhp-pick-strip"))) do
		local got, used = pics(s)
		local width = tonumber(s.params.meta.class:match("bhp%-pick%-w(%d+)"))
		truthy(#got >= 1, "a row with no picture, " .. width .. " wide")
		truthy(used <= width, used .. " in " .. width)
		if least[width] then truthy(got[1] >= least[width], got[1] .. " in " .. width); n = n + 1 end
	end
	return n
end

test("window: a car of any length has its picture in every list and on the right, and so has a set with a long head; at every font", function()
	for _, scale in ipairs({ "small", "large" }) do
		picker(function(w, S)
			w.h.scale = scale
			w.h.running = { { key = "1", models = { 1 } }, { key = "2,3,3", models = { 2, 3, 3 } }, { key = "2,2", models = { 2, 2 } } }
			w.h.chosen = "2,3,3"
			S.open()
			-- (widths in the mock: 148 and 68; the editor's 88)
			eq(strips(w, { [148] = 60, [68] = 68 }), 5)
			S.run("show", "2,2"); strips(w, {})
			S.run("new"); eq(strips(w, { [88] = 50 }), 4)
			for _, l in ipairs(S.look().lists) do for _, r in ipairs(l.rows) do S.run("add", r.key) end end
			S.run("more", 1); S.run("more", 2); strips(w, {})
			-- for the host's button
			for _, models in ipairs({ { 1 }, { 2, 3 }, { 2, 2, 2 } }) do
				local list, used = S.pictures({ models = models }, 18, "x", 150, scale)
				truthy(#list >= 1 and list[1].widget == "ImageView"); truthy(used <= 150)
			end
		end, { models = { { "a.mdl", { name = "24 m", len = 24.2, icon = "a.tga" } }, { "b.mdl", { name = "59 m", len = 58.7, icon = "b.tga" } },
			{ "c.mdl", { name = "29 m", len = 28.6, icon = "c.tga", engines = 0 } } },
			mus = { { file = "p.mu", name = "Set", tags = { "default" }, vehicles = { { name = "b.mdl", forward = true }, { name = "c.mdl", forward = true } } } } })
	end
end)

test("window: the watch itself asks the game nothing and logs nothing: what changed is read in a join; the vehicles on sale are read for the editor alone", function()
	picker(function(w, S)
		local sale, tags, at = catalog.sale, catalog.depotTags, {}
		catalog.sale = function(...) at[#at + 1] = w.R.joining or "here"; return sale(...) end
		local ok, err = pcall(function()
			S.open(); w.draw(); eq(#at, 0, "read for the list")
			w.h.year, w.n = 1951, 1
			w.R.hold = true; local views = w.views
			w.R.hooks.timer(); eq(w.views, views, "read in the step"); eq(#w.R.joins, 1)
			w.R.run(); eq(w.views, views + 1); eq(#at, 0)
			S.run("new"); eq(#at, 1); eq(S.look().onSale, 2)
			w.draw(); w.h.year, w.n = 1952, 2; w.R.hooks.timer(); eq(#at, 1); w.R.run(); eq(#at, 2); eq(at[2], "join")
			-- two steps before the join runs: read once; gone meanwhile: nothing
			w.h.year, w.n = 1953, 3; w.R.hooks.timer(); w.R.hooks.timer(); w.R.run(); eq(#at, 3)
			w.n = 4; w.R.hooks.timer(); S.close(); w.R.run(); eq(#at, 3)
			-- nothing of the game is touched, whatever does not read
			S.open(); S.run("new"); w.draw()
			local env = catalog.env
			catalog.env = setmetatable({}, { __index = function() error("the game asked in the step", 0) end })
			local L = #w.logs
			w.h.year, w.n = 1954, 5; w.R.hooks.timer()
			catalog.env = env
			eq(#w.logs, L)
			w.R.hold = false; w.R.run()
		end)
		catalog.sale, catalog.depotTags = sale, tags
		truthy(ok, err)
	end)
end)

test("window: a car off the street: its reason, as the others' under the editor and on the button; saved all the same", function()
	picker(function(w, S)
		store.save("Mono", { models = { 1, 2 } })
		S.open(); S.run("show", "saved:1"); eq(S.look().can.use, "PICK_OFF_ROAD"); eq(S.run("use"), false)
		truthy(w.button("PICK_OFF_ROAD"))
		S.run("edit"); eq(S.look().edit.warn, "PICK_OFF_ROAD"); eq(S.look().can.use, "PICK_OFF_ROAD"); eq(S.look().can.save, "yes")
		S.run("less", 1); eq(S.look().edit.warn, nil); eq(S.look().can.use, "yes")
	end, { models = { { "a.mdl", { name = "Mono", modes = { MONO }, emodes = { MONO } } }, { "b.mdl", { name = "Head" } } } })
end)

test("window: a name longer than the field takes: shown whole, saved whole, changed by a press elsewhere only when it is typed in", function()
	picker(function(w, S)
		local long = string.rep("Duewag GT6 Großraumtriebwagen + ", 6) .. "終"
		store.import({ { text = "t", name = long, files = { "a.mdl" }, reversed = { false } } })
		S.open(); S.run("show", "saved:1"); S.run("edit")
		local field = all(w.draw(), function(n) return n.widget == "TextInputField" end)[1].params
		eq(field.value, long); truthy(field.maxLength >= #long, "the field would cut it")
		S.run("add", "b.mdl"); eq(S.look().edit.name, long); eq(S.run("save"), true); eq(store.load().list[1].name, long)
		S.run("edit"); S.run("back"); S.run("new")
		eq(all(w.draw(), function(n) return n.widget == "TextInputField" end)[1].params.maxLength, store.NAME_MAX)
	end)
end)

test("window: nothing changed: no reading, no drawing, no line in the log over a minute; a change of the host's is read once", function()
	picker(function(w, S)
		S.open(); w.draw()
		local reads, view = 0, catalog.env.get
		local L = #w.logs
		catalog.env.get = function(id) reads = reads + 1; return view(id) end
		local views = w.views
		for _ = 1, 240 do w.R.hooks.timer() end
		eq(reads, 0); eq(w.views, views); eq(#w.logs, L)
		w.h.chosen, w.n = "3", 1; w.R.hooks.timer(); eq(S.look().chosen, "3"); eq(S.look().sel, "1,2", "what is looked at stays")
		w.h.running, w.h.chosen, w.n = { { key = "3", models = { 3 } } }, "3", 2; w.R.hooks.timer(); eq(S.look().sel, "3")
		-- the planner went: an empty window, no error
		w.none, w.n = true, 3; w.R.hooks.timer(); w.draw(); eq(S.look().screen, nil)
		w.R.hooks.unmount(); eq(S.isOpen(), false)
	end)
end)

test("window: taken away from outside with the question up: the question goes too, in a join and not before", function()
	picker(function(w, S)
		store.save("A", { models = { 1 } })
		S.open(); S.run("show", "saved:1"); w.draw(); S.run("delete")
		eq(S.look().ask, true); eq(w.removed, nil)
		w.R.hold = true
		w.R.hooks.unmount()
		eq(S.isOpen(), false); eq(S.look().ask or confirm.shown() ~= nil, true, "closed in the unmount itself"); eq(w.removed, nil)
		w.R.hold = false; w.R.run()
		eq(confirm.shown(), nil, "the question stays with no window"); eq(w.removed, 1)
		eq(#store.load().list, 1)
	end)
end)

test("window: every class it gives has a style, at the font large too", function()
	local css = {}
	package.loaded["::/gui/main/stylesheetutil.lua"] = { makeAdder = function() return function(sel, st) css[sel] = st end end }
	local f = assert(loadfile(root .. "/content/gui/bus_hub_planner/consist_picker/consist_picker.css.lua"))
	setfenv(f, setmetatable({}, { __index = _G })); f(); getfenv(f).data()
	local text = {}
	for sel in pairs(css) do for c in sel:gmatch("!([%w%-]+)") do text[c] = true end end
	picker(function(w, S)
		w.h.scale = "large"
		store.save("A name that is long enough to be cut where it stands", { models = { 1, 2, 2, 2, 1, 3 } })
		S.open(); S.run("show", "saved:1")
		local n, seen = 0, {}
		local function check()
			for _, x in ipairs(all(w.draw(), function(n2) return n2.widget and type(n2.params.meta) == "table" and n2.params.meta.class end)) do
				for c in x.params.meta.class:gmatch("[^, ]+") do
					if c:sub(1, 9) == "bhp-pick-" then n = n + 1; seen[c] = true; truthy(text[c], "no style: " .. c) end
				end
			end
		end
		check(); S.run("edit"); check(); truthy(n > 100)
		S.run("back"); eq(S.look().lists[1].rows[1].cut, true)
		-- nothing saved: the empty list's sentence in the rows' place
		S.run("delete"); S.run("answer", true); eq(S.look().lists[1].note, "PICK_NONE")
		eq(seen["bhp-pick-empty"], nil); check(); eq(seen["bhp-pick-empty"], true, "the empty list is drawn")
	end)
end)

------------------------------------------------------------------------
-- the folder
------------------------------------------------------------------------
test("the folder loads nothing of the planner: only its own files and the game's", function()
	local n = 0
	for _, f in ipairs({ "calc.lua", "catalog.lua", "store.lua", "layout.lua", "confirm.lua", "window.lua", "consist_picker.css.lua", "dnd_consist_car.res.lua" }) do
		local h = assert(io.open(root .. "/content/gui/bus_hub_planner/consist_picker/" .. f))
		local s = h:read("*a")
		h:close()
		for path in s:gmatch("require%s*%(?%s*\"([^\"]+)\"") do
			n = n + 1
			truthy(path:sub(1, #P) == P or path:sub(1, 3) == "::/", f .. ": " .. path)
		end
	end
	truthy(n >= 1, "no require found")
end)

print(string.format("%d passed, %d failed", passes, failures))
os.exit(failures == 0 and 0 or 1)
