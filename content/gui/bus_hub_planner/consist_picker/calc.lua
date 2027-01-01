-- The consist picker: what is worked out of a consist and of the cars it is
-- put together from. Pure Lua: no game call, and nothing of the mod it is in
-- (the folder is made to be copied into another mod).
--
-- A car (catalog.car): { id, name, capacity (seats; nil: not read), freight
-- (it carries goods), topSpeed (m/s), length (m), price, engines (how many;
-- nil: not read), onRoad (false: not on a street's track), electricOnly,
-- from, to (its years on sale; to 0 or less: no end), tags, icon }. info(id)
-- gives one, or nil.
-- A content, what is bought: { models = { ids }, reversed = { bool a car },
-- groups = { cars a group }, mu = { a multiple unit's file a group, "" for
-- none } }; all but models may be missing.
-- A row of the editor: { models, reversed, mu, n }, n times the same unit
-- (one car, or a multiple unit) one after the other.
local calc = {}

local function num(v)
	return type(v) == "number" and v == v and v > -math.huge and v < math.huge
end

local function carOf(info, id)
	local c = info(id)
	return type(c) == "table" and c or {}
end

------------------------------------------------------------------------
-- values
------------------------------------------------------------------------

-- A consist's { capacity, topSpeed, length, price }: added up, the slowest
-- car's speed. One car that does not read leaves the value nil: a sum short of
-- it would look like a real one.
function calc.totals(models, info)
	local out = { capacity = 0, length = 0, price = 0 }
	local slowest, all = nil, true
	for _, id in ipairs(models) do
		local c = carOf(info, id)
		for _, k in ipairs({ "capacity", "length", "price" }) do
			out[k] = out[k] ~= nil and num(c[k]) and out[k] + c[k] or nil
		end
		if not num(c.topSpeed) then all = false
		elseif c.topSpeed > 0 and (slowest == nil or c.topSpeed < slowest) then slowest = c.topSpeed end
	end
	out.topSpeed = all and slowest or nil
	return out
end

-- Why a consist cannot be chosen: "motor" (no car of it has an engine, the
-- game refuses to buy it), "seats" (no passenger gets on); nil: it can. A car
-- that does not read stops neither: it may be the one.
function calc.blocked(models, info)
	local engines, seats, unknownE, unknownS = 0, 0, false, false
	for _, id in ipairs(models) do
		local c = carOf(info, id)
		if num(c.engines) then engines = engines + c.engines else unknownE = true end
		if num(c.capacity) then seats = seats + c.capacity else unknownS = true end
	end
	if engines == 0 and not unknownE then return "motor" end
	if seats == 0 and not unknownS then return "seats" end
	return nil
end

-- Whether a car of it does not run on a street's track: saved all the same,
-- but no line can have it.
function calc.offRoad(models, info)
	for _, id in ipairs(models) do
		if carOf(info, id).onRoad == false then return true end
	end
	return false
end

function calc.saveBlocked(models, info, name)
	local why = calc.blocked(models, info)
	if why then return why end
	if not tostring(name or ""):find("%S") then return "name" end
	return nil
end

-- Whether a car of it is no longer on sale in the year.
function calc.retired(models, info, year)
	for _, id in ipairs(models) do
		local to = carOf(info, id).to
		if num(to) and to > 0 and year >= to then return true end
	end
	return false
end

-- Whether a car of it runs under the catenary alone.
function calc.wire(models, info)
	for _, id in ipairs(models) do
		if carOf(info, id).electricOnly == true then return true end
	end
	return false
end

------------------------------------------------------------------------
-- what is on sale
------------------------------------------------------------------------

-- Base's depotMatchesVehicleFilterTags (vehicle_store_util.tl, the same in
-- builds 40444 and 40464): a vehicle needs every tag of the depot, and one of
-- its own; with a depot of no tags any tagged vehicle will do. tags nil: not
-- read, the vehicle is kept.
function calc.tagsMatch(tags, depot)
	if tags == nil then return true end
	if #tags == 0 then return false end
	local has = {}
	for _, t in ipairs(tags) do has[t] = true end
	for _, t in ipairs(depot) do if not has[t] then return false end end
	return true
end

-- Why a unit (a car or a multiple unit, with the fields of a car) is not one
-- to put a tram together from in the year: "unread", "year", "road", "tags",
-- "freight"; nil: it is. depots: the tags of each depot it may be bought at;
-- nil: there is none, a unit with base's own tag will do.
function calc.notOnSale(u, year, depots)
	if u.unread then return "unread" end
	if (u.from or 0) > year or ((u.to or 0) > 0 and year >= u.to) then return "year" end
	if u.onRoad == false then return "road" end
	local sold = false
	for _, tags in ipairs(depots or { { "default" } }) do sold = sold or calc.tagsMatch(u.tags, tags) end
	if not sold then return "tags" end
	if u.freight and u.capacity == 0 then return "freight" end
	return nil
end

-- A new list by col ("capacity" when nil), the most first, with asc the least;
-- a value that does not read is last either way. The same: the newest first,
-- then as they were.
function calc.sorted(list, col, asc)
	col = col or "capacity"
	local at, out = {}, {}
	for i, x in ipairs(list) do at[x], out[i] = i, x end
	table.sort(out, function(a, b)
		local va, vb = a[col], b[col]
		if va ~= vb then
			if va == nil or vb == nil then return vb == nil end
			if asc then return va < vb end
			return va > vb
		end
		local fa, fb = a.from or 0, b.from or 0
		if fa ~= fb then return fa > fb end
		return at[a] < at[b]
	end)
	return out
end

------------------------------------------------------------------------
-- the editor
------------------------------------------------------------------------

-- A content's units in order. Groups that do not add up to its cars are not
-- gone by: car by car then.
local function units(c)
	local models = type(c) == "table" and c.models or {}
	local groups, sum = type(c) == "table" and c.groups or nil, 0
	for _, n in ipairs(groups or {}) do sum = sum + (num(n) and n >= 1 and n or math.huge) end
	if not groups or sum ~= #models then groups = nil end
	local out, at = {}, 0
	local function take(n, mu)
		local u = { models = {}, reversed = {}, mu = type(mu) == "string" and mu or "" }
		for i = 1, n do
			u.models[i] = models[at + i]
			u.reversed[i] = type(c.reversed) == "table" and c.reversed[at + i] == true
		end
		at = at + n
		out[#out + 1] = u
	end
	if groups then
		for i, n in ipairs(groups) do take(n, type(c.mu) == "table" and c.mu[i] or nil) end
	else
		for _ = 1, #models do take(1) end
	end
	return out
end

local function unitPrint(u)
	local cars = {}
	for i, id in ipairs(u.models) do cars[i] = string.format("%d", id) .. (u.reversed[i] and "r" or "") end
	return u.mu .. ":" .. table.concat(cars, ",")
end

local function copyUnit(u, n)
	local out = { models = {}, reversed = {}, mu = u.mu or "", n = n }
	for i, id in ipairs(u.models) do out.models[i], out.reversed[i] = id, u.reversed[i] == true end
	return out
end

-- Rows that meet and are the same unit are one: a row is what stands together
local function join(rows)
	local i = 1
	while rows[i + 1] do
		if unitPrint(rows[i]) == unitPrint(rows[i + 1]) then
			rows[i].n = rows[i].n + rows[i + 1].n
			table.remove(rows, i + 1)
		else
			i = i + 1
		end
	end
end

function calc.rows(content)
	local out = {}
	for _, u in ipairs(units(content)) do out[#out + 1] = copyUnit(u, 1) end
	join(out)
	return out
end

function calc.content(rows)
	local out = { models = {}, reversed = {}, groups = {}, mu = {} }
	for _, r in ipairs(rows) do
		for _ = 1, r.n do
			for i, id in ipairs(r.models) do
				out.models[#out.models + 1] = id
				out.reversed[#out.models] = r.reversed[i] == true
			end
			out.groups[#out.groups + 1] = #r.models
			out.mu[#out.groups] = r.mu
		end
	end
	return out
end

-- What tells two contents apart: the models in order, each one's side, the
-- multiple units.
function calc.print(content)
	local out = {}
	for i, u in ipairs(units(content)) do out[i] = unitPrint(u) end
	return table.concat(out, ";")
end

-- The changes: each changes rows and returns whether it did. i, to: rows'
-- places.
function calc.add(rows, unit)
	rows[#rows + 1] = copyUnit(unit, 1)
	join(rows)
	return true
end

function calc.more(rows, i)
	if not rows[i] then return false end
	rows[i].n = rows[i].n + 1
	return true
end

-- One unit less; the last one takes its row with it.
function calc.less(rows, i)
	if not rows[i] then return false end
	rows[i].n = rows[i].n - 1
	if rows[i].n < 1 then table.remove(rows, i) end
	join(rows)
	return true
end

-- The row turned round: a multiple unit as a whole (its cars end for end, as
-- base's store turns one).
function calc.flip(rows, i)
	local r = rows[i]
	if not r then return false end
	local models, reversed, last = {}, {}, #r.models
	for k = 1, last do models[k], reversed[k] = r.models[last + 1 - k], not r.reversed[last + 1 - k] end
	r.models, r.reversed = models, reversed
	join(rows)
	return true
end

-- Row i put before row to (before), or after it.
function calc.move(rows, i, to, before)
	if not rows[i] or not rows[to] or i == to then return false end
	local at = before and to or to + 1
	if i < at then at = at - 1 end
	if at == i then return false end
	table.insert(rows, at, table.remove(rows, i))
	join(rows)
	return true
end

-- Whether one more of the row can be bought: not past its sale.
function calc.canMore(row, info, year)
	return not calc.retired(row.models, info, year)
end

return calc
