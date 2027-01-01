-- The consist picker: what it reads of the game. The models of the trams, the
-- multiple units, the tags of the player's tram depots, and the consists
-- running. Main thread only.
--
-- A model is read once and kept until forget(): the host calls it when its
-- window opens and when the year changes, for a mod may change a model's
-- price while the game runs. One that does not read is kept as that too: a
-- window drawn many times must not ask for it each time.
local calc = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consist_picker/calc.lua"

local catalog = {}

-- What did not read (the host sets it): key, msg, level, data
catalog.log = function() end

local function enum(path)
	local ok, v = pcall(function()
		local t = api.type.enum
		for part in path:gmatch("[^.]+") do t = t[part] end
		return t
	end)
	return ok and v or nil
end

local function comp(e, name)
	local ok, c = pcall(function() return api.engine.getComponent(e, api.type.ComponentType[name]) end)
	return ok and c or nil
end

local function list(t, fn)
	local out = {}
	for i, x in ipairs(t) do out[i] = fn and fn(x) or x end
	return out
end

-- the game's side, replaceable for the unit tests
catalog.env = {
	enum = enum,
	each = function(fn) api.res.modelRep.forEachModelWithMetadata("transportVehicle", fn) end,
	find = function(file) return api.res.modelRep.find(file) end,
	file = function(id) return api.res.modelRep.getName(id) end,
	get = function(id) return api.res.modelRep.get(id) end,
	passenger = function() return api.res.cargoTypeRep.getPassengerCargoTypeId() end,
	cargoTypes = function(set, fn) api.res.cargoTypeRep.forEachCargoType(set, fn) end,
	-- { { file, name, tags, vehicles = { { name, forward } } } }
	units = function()
		local rep, out = api.res.multipleUnitRep, {}
		for id in pairs(rep.getAll()) do
			local mu = rep.get(id)
			out[#out + 1] = { file = rep.getName(id), name = mu.name, tags = list(mu.filterTags),
				vehicles = list(mu.vehicles, function(v) return { name = v.name, forward = v.forward } end) }
		end
		return out
	end,
	-- the player's tram depots: { { tags } }
	depots = function()
		local out, player = {}, api.engine.util.getPlayer()
		local trams = { enum("TransportMode.TRAM"), enum("TransportMode.ELECTRIC_TRAM") }
		local function owned(e)
			local c = e ~= nil and comp(e, "PLAYER_OWNED") or nil
			return c ~= nil and c.player == player
		end
		api.engine.forEachEntityWithComponent(function(e)
			local d = comp(e, "VEHICLE_DEPOT")
			if not d then return end
			local on = false
			for _, mode in pairs(trams) do on = on or d.transportModes[mode] == true or d.transportModes[mode] == 1 end
			if not on then return end
			local okC, con = pcall(function() return api.engine.system.streetConnectorSystem.getConstructionEntityForDepot(e) end)
			if owned(e) or (okC and owned(con)) then out[#out + 1] = { tags = list(d.filterTags) } end
		end, api.type.ComponentType.VEHICLE_DEPOT)
		return out
	end,
}

local cars, before = {}, {}
local models = nil

-- Everything read is read again at the next asking.
function catalog.forget()
	cars, before, models = {}, cars, nil
end

local function is(v, path)
	local name = path:match("[^.]+$")
	local value = catalog.env.enum(path)
	return v ~= nil and ((value ~= nil and v == value) or v == name or tostring(v) == name)
end

-- Seats and whether it carries goods: of each compartment the largest
-- passenger load (it carries one load at a time, as base's store adds it up).
-- seats nil: not read.
local function loads(tv)
	local seats, freight = 0, false
	local ok = pcall(function()
		local pax = catalog.env.passenger()
		for _, c in ipairs(tv.compartments) do
			local best = 0
			for _, lc in ipairs(c.loadConfigs) do
				local e = lc.cargoEntry
				if e and type(e.capacity) == "number" and e.capacity > 0 then
					local carries = false
					catalog.env.cargoTypes(e.cargoTypeSet, function(id)
						if tonumber(id) == pax then carries = true else freight = true end
					end)
					if carries then best = math.max(best, e.capacity) end
				end
			end
			seats = seats + best
		end
	end)
	return ok and seats or nil, freight
end

-- Whether it runs on a street's track (false: it does not; nil: not read),
-- and whether under the catenary alone. By the modes its engine drives on
-- (a horse car has both, an electric tram ELECTRIC_TRAM); a car with no engine
-- lists none there, so its own modes tell a street's trailer from a
-- monorail's.
local function modes(tv)
	local function look(t)
		local plain, wired, any = false, false, false
		local ok = pcall(function()
			for _, m in pairs(t) do
				any = true
				plain = plain or is(m, "TransportMode.TRAM")
				wired = wired or is(m, "TransportMode.ELECTRIC_TRAM")
			end
		end)
		return plain, wired, ok and any
	end
	local plain, wired, any = look(tv.engineTransportModes)
	if any then return plain or wired, wired and not plain end
	plain, wired, any = look(tv.transportModes)
	if any then return plain or wired, false end
	return nil, false
end

-- A model as read already, or as before the last forget(); {}: not read yet.
-- Asks the game nothing: for a recipe's body, which may run on another thread.
function catalog.known(id) return cars[id] or before[id] or {} end

-- A model as calc.lua takes it, {} when the game cannot give it.
function catalog.car(id)
	if type(id) ~= "number" then return {} end
	if cars[id] then return cars[id] end
	local ok, md = pcall(function() return catalog.env.get(id).metadata end)
	if not ok or md == nil then
		cars[id] = {}
		return cars[id]
	end
	local out = { id = id, tags = nil, from = 0, to = 0 }
	local function get(field, fn)
		local okF, v = pcall(fn)
		if okF and v ~= nil then out[field] = v end
	end
	local function number(field, fn)
		get(field, fn)
		if type(out[field]) ~= "number" then out[field] = nil end
	end
	get("file", function() return catalog.env.file(id) end)
	get("name", function() return md.description.name end)
	get("icon", function() return md.description.icon20 end)
	number("from", function() return md.availability.yearFrom end)
	number("to", function() return md.availability.yearTo end)
	number("price", function() return md.cost.price end)
	number("topSpeed", function() return md.landVehicle.topSpeed end)
	number("engines", function() return #md.landVehicle.engines end)
	-- (the model's own box is far larger than the car)
	number("length", function() return md.extent.bbMax.x - md.extent.bbMin.x end)
	local tv = nil
	pcall(function() tv = md.transportVehicle end)
	if tv then
		get("tram", function() return is(tv.carrier, "Carrier.TRAM") end)
		get("tags", function() return list(tv.filterTags) end)
		out.capacity, out.freight = loads(tv)
		local okM, road, wired = pcall(modes, tv)
		if okM then out.onRoad, out.electricOnly = road, wired end
	end
	if type(out.name) ~= "string" or out.name == "" then out.name = out.file or tostring(id) end
	cars[id] = out
	return out
end

-- the last year base's store starts a vehicle's from
local NO_END = 5000

-- Every tram model and multiple unit of the game as units: a car's fields and
-- what to buy (models, reversed, mu). Returns them, or nil and why when no
-- model could be read: an empty store is not the same.
local function all()
	if models then return models end
	local out, read, unread, first = {}, 0, 0, nil
	local function skip(what, err)
		unread = unread + 1
		first = first or (tostring(what) .. ": " .. tostring(err))
	end
	local ok, err = pcall(catalog.env.each, function(file)
		local okF, id = pcall(catalog.env.find, file)
		local car = okF and type(id) == "number" and id >= 0 and catalog.car(id) or {}
		if car.id == nil then return skip(file, id) end
		read = read + 1
		if not car.tram then return end
		local u = { models = { id }, reversed = { false }, mu = "" }
		for k, v in pairs(car) do u[k] = v end
		out[#out + 1] = u
	end)
	local why = nil
	if not ok then why = tostring(err) elseif read == 0 and unread > 0 then why = first end
	if why then
		catalog.log("picker:models", "the vehicles on sale not read: " .. why, "warn", { what = "reading the vehicles on sale", got = why })
		return nil, why
	end
	local okM, sets = pcall(catalog.env.units)
	if not okM then
		catalog.log("picker:units", "the multiple units not read, left out: " .. tostring(sets), "warn",
			{ what = "reading the multiple units", got = tostring(sets) })
		sets = {}
	end
	for _, mu in ipairs(sets) do
		local u = { mu = mu.file, name = mu.name, tags = mu.tags, models = {}, reversed = {}, from = 0, to = NO_END, engines = 0 }
		local tram = false
		for i, v in ipairs(mu.vehicles) do
			local okF, id = pcall(catalog.env.find, v.name)
			local car = okF and type(id) == "number" and id >= 0 and catalog.car(id) or {}
			if car.id == nil then
				u.unread = true
			else
				u.models[i], u.reversed[i] = id, not v.forward
				tram = tram or car.tram == true
				-- as base's store adds them up (vehicle_store_util.tl): a -1 says
				-- nothing, and the least of the last years is the whole's, so one
				-- car with a 0 (no end) leaves the whole without one
				u.from = math.max(u.from, car.from or 0)
				if car.to ~= nil and car.to ~= -1 then u.to = math.min(u.to, car.to) end
				if car.onRoad == false then u.onRoad = false end
				u.freight = u.freight or car.freight
				u.electricOnly = u.electricOnly or car.electricOnly
				u.engines = u.engines and car.engines and u.engines + car.engines or nil
			end
		end
		if not u.unread then
			for k, v in pairs(calc.totals(u.models, catalog.car)) do u[k] = v end
		end
		if tram then out[#out + 1] = u end
	end
	if unread > 0 then
		catalog.log("picker:somemodels", "some vehicle models not read", "info", { n = unread, got = first })
	end
	models = out
	return out
end

-- The units a tram is put together from in the year, and those turned down,
-- each a copy with why (calc.notOnSale's); third: why no model was read.
-- depots: catalog.depotTags'.
function catalog.sale(year, depots)
	local on, off = {}, {}
	local units, err = all()
	for _, u in ipairs(units or {}) do
		local why = calc.notOnSale(u, year, depots)
		if why then off[#off + 1] = { name = u.name, file = u.file or u.mu, why = why } else on[#on + 1] = u end
	end
	return on, off, err
end

-- The tags of each of the player's tram depots; nil with none, or not read.
function catalog.depotTags()
	local ok, ds = pcall(catalog.env.depots)
	if not ok then
		catalog.log("picker:depots", "the tram depots not read, taken for none: " .. tostring(ds), "warn",
			{ what = "reading the tram depots' tags", got = tostring(ds) })
		return nil
	end
	local out = {}
	for i, d in ipairs(ds) do out[i] = d.tags end
	return #out > 0 and out or nil
end

-- The vehicles on the player's lines, those kindOf(vehicle, its component)
-- calls "bus" or "tram": { entity, line, kind, models, reversed, groups, mu,
-- purchase (the newest part's) }; second { n, first }: how many were not read,
-- and the first error.
function catalog.running(player, kindOf)
	local out, errs = {}, { n = 0 }
	local function fail(msg)
		errs.n = errs.n + 1
		errs.first = errs.first or msg
	end
	local okL, lines = pcall(api.engine.system.lineSystem.getLinesForPlayer, player)
	if not okL or type(lines) ~= "table" then
		fail("getLinesForPlayer: " .. tostring(lines))
		return out, errs
	end
	for _, l in ipairs(lines) do
		local okV, vs = pcall(api.engine.system.transportVehicleSystem.getLineVehicles, l)
		if not okV or type(vs) ~= "table" then
			fail("getLineVehicles " .. tostring(l) .. ": " .. tostring(vs))
			vs = {}
		end
		for _, v in ipairs(vs) do
			local tv = comp(v, "TRANSPORT_VEHICLE")
			local kind = kindOf(v, tv)
			-- (trains, ships and aircraft: their consists are not read, as this
			-- runs every few seconds)
			if kind == "bus" or kind == "tram" then
				local rec = { entity = v, line = l, kind = kind, models = {}, reversed = {} }
				local ok, err = pcall(function()
					local cfg = tv.transportVehicleConfig
					for i, part in ipairs(cfg.vehicles) do
						rec.models[i] = part.part.modelId
						rec.reversed[i] = part.part.reversed == true
						local t = part.purchaseTime
						if type(t) == "number" and (rec.purchase == nil or t > rec.purchase) then rec.purchase = t end
					end
					local groups, mu = {}, {}
					pcall(function() for i, n in ipairs(cfg.vehicleGroups) do groups[i] = n end end)
					pcall(function() for i, f in ipairs(cfg.muFileNames) do mu[i] = f end end)
					rec.groups = #groups > 0 and groups or nil
					rec.mu = #mu > 0 and mu or nil
				end)
				if ok and #rec.models > 0 then
					out[#out + 1] = rec
				else
					fail("vehicle " .. tostring(v) .. ": " .. tostring(ok and "no parts" or err))
				end
			end
		end
	end
	return out, errs
end

return catalog
