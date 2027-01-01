-- Bus Hub Planner: the consists the planner buys (spec 3.5 6, 3.7,
-- 11.11). Pure Lua: the game is read in game_read
-- (read.consistVehicles, read.modelInfo) and bought in game_build; what is
-- worked out between them is here, so the unit tests cover it.
--
-- The lists are the passenger consists running now,
-- buses and trams apart, and what is bought is the one chosen. A consist is
-- the models of one vehicle in order (car 1 first); the vehicles on the
-- player's lines that have the same models in the same order are one row of
-- the list. What the planner buys is the row chosen in the lines tab's foot.
-- It picks a model of the year by itself only while no consist of the kind
-- runs in the game: the quietest on sale, as the list's last row (spec
-- 11.59). The consists the player added from base's store are rows too (spec
-- 11.85, consist.merge).
--
-- A vehicle as game_read hands it (plain data):
--   { entity, line, kind = "bus" | "tram" | "other", models = { model ids },
--     reversed = { bool per part }, groups = { parts per group },
--     mu = { multiple unit file names per group }, purchase = game time }
-- A model's info (read.modelInfo): { id, name, capacity, topSpeed,
--   electricOnly, onRoad, price }; any field may be missing.
local calc = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consist_picker/calc.lua"

local consist = {}

-- The key of a consist: its model ids in order, "id,id,...". nil for no
-- models or one that is no whole number.
function consist.key(models)
	if type(models) ~= "table" or #models == 0 then return nil end
	local parts = {}
	for i, id in ipairs(models) do
		if type(id) ~= "number" or id ~= id or id % 1 ~= 0 then return nil end
		parts[i] = string.format("%d", id)
	end
	return table.concat(parts, ",")
end

-- The model ids of a key (consist.key's), nil for what is no key.
function consist.models(key)
	if type(key) ~= "string" or key == "" then return nil end
	local out = {}
	for part in key:gmatch("[^,]+") do
		local n = tonumber(part)
		if not n or n % 1 ~= 0 then return nil end
		out[#out + 1] = n
	end
	return #out > 0 and out or nil
end

local function infoOf(info, id)
	local i = type(info) == "function" and info(id) or (type(info) == "table" and info[id]) or nil
	return type(i) == "table" and i or {}
end

local function num(v)
	return type(v) == "number" and v == v and v > -math.huge and v < math.huge
end

-- The seats of a consist: its models' passenger capacities added up (the
-- unknown ones count nothing).
function consist.capacity(models, info)
	local n = 0
	for _, id in ipairs(type(models) == "table" and models or {}) do
		local c = infoOf(info, id).capacity
		if num(c) and c > 0 then n = n + c end
	end
	return n
end

-- Whether a model of the consist carries passengers ("旅客", spec 3.5 6).
function consist.passenger(models, info)
	return consist.capacity(models, info) > 0
end

-- false when a model of the consist cannot run on a street's tram lane
-- (a monorail mod: read.tramModels' onRoad false: no monorail is
-- bought); unknown counts as on the road, as the tram
-- list had it before.
function consist.onRoad(models, info)
	for _, id in ipairs(type(models) == "table" and models or {}) do
		if infoOf(info, id).onRoad == false then return false end
	end
	return true
end

-- Whether the consist needs the catenary: a model that runs on
-- ELECTRIC_TRAM alone (spec 5.6, 3.7).
function consist.needsWire(models, info)
	for _, id in ipairs(type(models) == "table" and models or {}) do
		if infoOf(info, id).electricOnly == true then return true end
	end
	return false
end

-- The consist's top speed: its slowest model's (m/s); nil when none is known.
function consist.topSpeed(models, info)
	local best = nil
	for _, id in ipairs(type(models) == "table" and models or {}) do
		local s = infoOf(info, id).topSpeed
		if num(s) and s > 0 and (best == nil or s < best) then best = s end
	end
	return best
end

-- What the consist costs new: its models' prices added up; nil when one
-- of them cannot be read.
function consist.price(models, info)
	if type(models) ~= "table" or #models == 0 then return nil end
	local sum = 0
	for _, id in ipairs(models) do
		local p = infoOf(info, id).price
		if not num(p) or p < 0 then return nil end
		sum = sum + p
	end
	return sum
end

-- The models' names joined by " + ", a run of one model as "{name} ×{n} 両"
-- (BHP_CONSIST_RUN). A model without a name shows its id. T: the strings
-- (model.T).
function consist.names(models, info, T)
	local parts = {}
	local list = type(models) == "table" and models or {}
	local i = 1
	while i <= #list do
		local id = list[i]
		local n = 1
		while list[i + n] == id do n = n + 1 end
		local name = infoOf(info, id).name
		if type(name) ~= "string" or name == "" then name = tostring(id) end
		if n > 1 then
			parts[#parts + 1] = T("BHP_CONSIST_RUN", { name = name, n = n })
		else
			parts[#parts + 1] = name
		end
		i = i + n
	end
	return table.concat(parts, " + ")
end

-- The row's text (spec 3.5 6: the multiplier with its unit): the names
-- (consist.names), then the seats (BHP_CONSIST: "{names}（{cap}人）").
function consist.label(models, info, T)
	return T("BHP_CONSIST", { names = consist.names(models, info, T), cap = consist.capacity(models, info) })
end

-- Whether vehicle a was bought after vehicle b: by the purchase time when
-- both have one, else by the larger entity id (the spec's 11.11: "購入の
-- 時刻を読めなければ、車両の id の大きい方を新しいとみなす").
function consist.newer(a, b)
	if b == nil then return a ~= nil end
	if a == nil then return false end
	-- one strict order (table.sort needs it): a purchase time read before
	-- none, the later time first, then the larger entity
	local ta, tb = num(a.purchase) and a.purchase or nil, num(b.purchase) and b.purchase or nil
	if ta ~= nil and tb == nil then return true end
	if ta == nil and tb ~= nil then return false end
	if ta ~= nil and ta ~= tb then return ta > tb end
	return (tonumber(a.entity) or -1) > (tonumber(b.entity) or -1)
end

-- Whether a vehicle record is one the lists take: on a line, a bus or a
-- tram, models read, carrying passengers, a tram all of whose models run
-- on the street (spec 3.5 6).
function consist.takes(v, info)
	if type(v) ~= "table" then return false end
	if not (num(v.line) and v.line >= 0) then return false end
	if v.kind ~= "bus" and v.kind ~= "tram" then return false end
	if not consist.key(v.models) then return false end
	if not consist.passenger(v.models, info) then return false end
	if v.kind == "tram" and not consist.onRoad(v.models, info) then return false end
	return true
end

-- The two lists from the vehicles on the lines: { bus = rows, tram = rows },
-- a row per consist, newest first (its newest vehicle's purchase):
--   { key, models, label, capacity, count, newest (purchase time or nil),
--     sample = { entity, models, reversed, groups, mu } (the newest
--     vehicle: its parts' sides and groups are bought as they are),
--     needsWire, topSpeed }
function consist.collect(vehicles, info, T)
	local out = { bus = {}, tram = {} }
	local byKey = { bus = {}, tram = {} }
	for _, v in ipairs(type(vehicles) == "table" and vehicles or {}) do
		if consist.takes(v, info) then
			local key = consist.key(v.models)
			local row = byKey[v.kind][key]
			if not row then
				row = { key = key, models = v.models, count = 0, label = consist.label(v.models, info, T),
					capacity = consist.capacity(v.models, info), needsWire = consist.needsWire(v.models, info),
					topSpeed = consist.topSpeed(v.models, info) }
				byKey[v.kind][key] = row
				local list = out[v.kind]
				list[#list + 1] = row
			end
			row.count = row.count + 1
			if consist.newer(v, row.newestVehicle) then row.newestVehicle = v end
		end
	end
	for _, kind in ipairs({ "bus", "tram" }) do
		local list = out[kind]
		table.sort(list, function(a, b)
			if consist.newer(a.newestVehicle, b.newestVehicle) then return true end
			if consist.newer(b.newestVehicle, a.newestVehicle) then return false end
			return a.key < b.key
		end)
		for _, row in ipairs(list) do
			local v = row.newestVehicle
			row.newest = num(v.purchase) and v.purchase or nil
			row.sample = { entity = v.entity, models = v.models, reversed = v.reversed, groups = v.groups, mu = v.mu }
			row.newestVehicle = nil
		end
	end
	return out
end

-- How many buses and trams on the lines have a model whose info could not
-- be read, and the first: { n, first }, nil when none (spec 11.59). Such a
-- vehicle is in no list (its seats are unknown), which is not "none
-- running": the planner then picks no model by itself.
function consist.unread(vehicles, info)
	local out = { n = 0 }
	for _, v in ipairs(type(vehicles) == "table" and vehicles or {}) do
		if type(v) == "table" and num(v.line) and v.line >= 0 and (v.kind == "bus" or v.kind == "tram") then
			for _, id in ipairs(type(v.models) == "table" and v.models or {}) do
				if infoOf(info, id).capacity == nil then
					out.n = out.n + 1
					out.first = out.first or ("vehicle " .. tostring(v.entity) .. ": model " .. tostring(id) .. " not read")
					break
				end
			end
		end
	end
	return out.n > 0 and out or nil
end

-- The models on sale, the quietest first (spec 11.59; as Industry Worker
-- Bus's pick.quietest): the least noise score; the same: the most seats,
-- the newest, the smaller id. No score, or a negative one, comes last: not
-- known to be quiet. models: read.buses' or read.trams' ({ id, noise,
-- capacity, from }); a new list, one with no id left out.
function consist.quietest(models)
	local out = {}
	for _, v in ipairs(type(models) == "table" and models or {}) do
		if type(v) == "table" and num(v.id) then out[#out + 1] = v end
	end
	local function noise(v) return num(v.noise) and v.noise >= 0 and v.noise or math.huge end
	table.sort(out, function(a, b)
		local na, nb = noise(a), noise(b)
		if na ~= nb then return na < nb end
		if (a.capacity or 0) ~= (b.capacity or 0) then return (a.capacity or 0) > (b.capacity or 0) end
		if (a.from or 0) ~= (b.from or 0) then return (a.from or 0) > (b.from or 0) end
		return a.id < b.id
	end)
	return out
end

-- The list's last row while no consist of the kind runs (spec 11.59): the
-- model on sale (consist.quietest's first) as one car, a row like
-- consist.collect's with count 0, no newest and no sample (consist.buyParts
-- then buys it side front, one group), its noise, and quietest = true
-- (consist.choose, the replace button). nil without a model.
function consist.saleRow(model, info, T)
	if type(model) ~= "table" or not num(model.id) then return nil end
	local models = { model.id }
	return { key = consist.key(models), models = models, count = 0, label = consist.label(models, info, T),
		capacity = consist.capacity(models, info), needsWire = consist.needsWire(models, info),
		topSpeed = consist.topSpeed(models, info), noise = model.noise, quietest = true }
end

-- The row of a consist the player added (spec 11.85; e: consiststore's
-- entry with the models' numbers), one like consist.collect's with count 0
-- and added = true: bought with the sides and the groups it was added with.
-- nil when a model of it is not in the game or was not read, or it is no
-- longer one for the kind's list.
function consist.addedRow(e, info, T)
	local models = type(e) == "table" and e.models or nil
	local key = consist.key(models)
	if not key then return nil end
	for _, id in ipairs(models) do
		if infoOf(info, id).capacity == nil then return nil end
	end
	if not consist.passenger(models, info) or not consist.onRoad(models, info) then return nil end
	return { key = key, models = models, count = 0, label = consist.label(models, info, T),
		capacity = consist.capacity(models, info), needsWire = consist.needsWire(models, info),
		topSpeed = consist.topSpeed(models, info), added = true,
		sample = { models = models, reversed = e.reversed, groups = e.groups, mu = e.mu } }
end

-- The row of a tram consist the player put together in the consist window:
-- one saved (e: consist_picker/store.lua's entry, pick "saved:<id>") or one
-- chosen for now only (pick "once"). pick is what the choice is known by: two
-- saved ones, or one saved and one running, may have the same cars, and key
-- stays the cars', by which a line's vehicles are told from it. A model that
-- was not read does not keep it out of the list (its seats are then not
-- told). nil when it cannot be bought for a street: a car the game lacks, one
-- off the street, no engine, no seats.
function consist.pickRow(e, pick, info, T)
	local models = type(e) == "table" and e.models or nil
	local key = consist.key(models)
	if not key or not consist.onRoad(models, info) or calc.blocked(models, info) then return nil end
	local names = consist.names(models, info, T)
	local cap = calc.totals(models, info).capacity
	return { key = key, pick = pick, name = e.name, models = models, count = 0, cars = e.name and names or nil,
		label = T("BHP_CONSIST", { names = e.name or names, cap = cap or "–" }), capacity = cap or 0,
		needsWire = consist.needsWire(models, info), topSpeed = consist.topSpeed(models, info),
		sample = { models = models, reversed = e.reversed, groups = e.groups, mu = e.mu } }
end

-- What a row buys, as a text: its cars, and for one put together in the
-- consist window their sides and sets too, which the player can change under
-- the same choice. Another text: another purchase than the one asked about.
function consist.mark(row)
	if type(row) ~= "table" then return nil end
	return row.pick and row.pick .. "|" .. calc.print(row.sample) or row.key
end

-- A kind's list (spec 11.85): the consists running (consist.collect's), then
-- those added (newest first), then the quietest on sale (consist.saleRow's;
-- nil: none, or some run). One row a consist: an added one that runs is the
-- running row, marked added too; an added one that is the quietest is the
-- added row.
function consist.merge(running, added, sale)
	local out = {}
	for _, row in ipairs(running) do out[#out + 1] = row end
	for _, row in ipairs(added) do
		local there = consist.find(out, row.key)
		if there then there.added = true else out[#out + 1] = row end
	end
	if sale and not consist.find(out, sale.key) then out[#out + 1] = sale end
	return out
end

-- The row of a choice in a list (its pick, else its key), nil when none.
function consist.find(list, key)
	if key == nil then return nil end
	for _, row in ipairs(type(list) == "table" and list or {}) do
		if (row.pick or row.key) == key then return row end
	end
	return nil
end

-- What a list has chosen (spec 3.5 6 "開いたときの選択"): the choice kept
-- (prev = { key, why, group }) while its consist is still in the list;
-- else, the groups in their order (the lower number first), the
-- first one with a vehicle of the list on its lines: its newest such
-- vehicle's consist (why "group", group = its id); else the newest of the
-- whole game (the list's first, why "game"); an empty list chooses none (why
-- "empty"). With none running: the newest one added (why "added"), else the
-- row of a model on sale (consist.saleRow), why "quietest"; that choice is
-- kept while its consist is listed and does not run (one added while a build
-- runs must not change what it buys, spec 11.85), and not once vehicles of it
-- run: it was the planner's, so the groups' own consist comes first again.
-- One of the consist window (row.pick) is kept as long as it is listed; the
-- newest saved one is chosen with none running (why "saved").
--   groups: { { id, vehicles = { vehicle records on its lines } } } in order
-- Returns { key, why, group }.
function consist.choose(list, groups, prev)
	list = type(list) == "table" and list or {}
	if #list == 0 then return { key = nil, why = "empty" } end
	local before = type(prev) == "table" and consist.find(list, prev.key) or nil
	if before and before.pick then return { key = prev.key, why = prev.why } end
	if list[1].quietest then return { key = list[1].key, why = "quietest" } end
	if before and (prev.why ~= "quietest" or before.quietest or (before.added and before.count == 0)) then
		return { key = prev.key, why = prev.why, group = prev.group }
	end
	for _, g in ipairs(type(groups) == "table" and groups or {}) do
		local best = nil
		for _, v in ipairs(type(g.vehicles) == "table" and g.vehicles or {}) do
			local key = consist.key(v.models)
			if key and consist.find(list, key) and consist.newer(v, best) then best = v end
		end
		if best then return { key = consist.key(best.models), why = "group", group = g.id } end
	end
	return { key = list[1].pick or list[1].key,
		why = list[1].pick and "saved" or (list[1].added and list[1].count == 0) and "added" or "game" }
end

-- The parts of one vehicle of the row to buy at game time t (spec 3.7:
-- the models in order, one part each, the purchase time now, never 0):
-- { parts = { { modelId, reversed } }, groups = { n per group }, mu =
-- { file names } or nil, purchaseTime = t }, or nil and why. The groups
-- and the multiple units' file names are the sample's when they add up to
-- the parts (TransportVehicleConfig: "The sum of all entries must be the
-- total of vehicles", type.d.tl:1563-1568 [ソース]); else one group per part.
function consist.buyParts(row, t)
	if type(row) ~= "table" then return nil, "no consist" end
	local models = row.models
	if not consist.key(models) then return nil, "no models" end
	if not num(t) or t <= 0 then return nil, "notime" end
	local sample = type(row.sample) == "table" and row.sample or {}
	local sameModels = consist.key(sample.models) == consist.key(models)
	local parts = {}
	for i, id in ipairs(models) do
		local rev = sameModels and type(sample.reversed) == "table" and sample.reversed[i] == true or false
		parts[i] = { modelId = id, reversed = rev }
	end
	local groups, sum = nil, 0
	if sameModels and type(sample.groups) == "table" and #sample.groups > 0 then
		groups = {}
		for i, n in ipairs(sample.groups) do
			if not num(n) or n < 1 or n % 1 ~= 0 then groups = nil; break end
			groups[i] = n
			sum = sum + n
		end
		if groups and sum ~= #models then groups = nil end
	end
	local mu = nil
	if groups then
		local m = sample.mu
		if type(m) == "table" and #m == #groups then
			mu = {}
			for i, s in ipairs(m) do mu[i] = type(s) == "string" and s or "" end
		end
	else
		groups = {}
		for i = 1, #models do groups[i] = 1 end
	end
	return { parts = parts, groups = groups, mu = mu, purchaseTime = t }
end

-- The vehicles of a line to replace with the row (spec 3.7): those of the
-- kind whose consist is another; with aged (Age of Mobility's ageing on,
-- the game shows the lifespan) also those of the row's consist that have
-- reached their lifespan (v.life.reached, as the vehicle list paints them
-- red): past it they cost more to run, and a new one of the same consist
-- starts its lifespan again. vehicles: the line's, as the live read has
-- them ({ entity, kind, models, value, life }). Second: how many of them
-- are another consist (other) and how many are the row's and reached
-- (aged), consist.replaceCounts.
function consist.toReplace(vehicles, kind, key, aged)
	local out = {}
	for _, v in ipairs(type(vehicles) == "table" and vehicles or {}) do
		if v.kind == kind then
			if consist.key(v.models) ~= key then
				out[#out + 1] = v
			elseif aged and type(v.life) == "table" and v.life.reached == true then
				out[#out + 1] = v
			end
		end
	end
	return out, consist.replaceCounts(out, key)
end

-- Of the vehicles to replace (consist.toReplace's), { other (another
-- consist than key), aged (key's own: there only for their lifespan) }.
function consist.replaceCounts(olds, key)
	local out = { other = 0, aged = 0 }
	for _, v in ipairs(type(olds) == "table" and olds or {}) do
		if consist.key(v.models) == key then out.aged = out.aged + 1 else out.other = out.other + 1 end
	end
	return out
end

-- What the replace dialog tells (spec 3.7): n = how many to replace; with
-- the row's price (consist.price) and every old vehicle's value read
-- (its value: what selling it brings now) costKind "diff" and cost =
-- n x price - the values; with a value missing costKind "buy" and cost =
-- n x price; with the price unknown cost nil (costKind "buy").
function consist.quote(olds, price)
	local n = type(olds) == "table" and #olds or 0
	local out = { n = n, costKind = "diff" }
	local sell = 0
	for _, v in ipairs(type(olds) == "table" and olds or {}) do
		if num(v.value) then sell = sell + v.value else out.costKind = "buy" end
	end
	if not num(price) then
		out.costKind, out.cost = "buy", nil
		return out
	end
	out.buy = n * price
	if out.costKind == "diff" then
		out.sell = sell
		out.cost = out.buy - sell
	else
		out.cost = out.buy
	end
	return out
end

-- How many vehicles "路線を作る" buys on line k of a group (spec 4.5,
-- 11.11): plan, the planned number (- +), on every line of a group that
-- had no line in the game (oldLines 0); none on the lines it had; on a line
-- the build adds (an out-and-back or a loop one way turned both ways) as
-- many as run on its first line (first: that number before the build:
-- the same number after a change of kind).
function consist.buyCount(plan, oldLines, k, first)
	oldLines = type(oldLines) == "number" and oldLines or 0
	if oldLines <= 0 then return math.max(type(plan) == "number" and plan or 0, 0) end
	if type(k) == "number" and k > oldLines then return math.max(type(first) == "number" and first or 0, 0) end
	return 0
end

return consist
