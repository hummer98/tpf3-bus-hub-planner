-- Bus Hub Planner: the consists the player added to the lists from base's
-- vehicle store, kept in the savegame (spec 11.85): one list a game, for
-- every town's planner.
--
-- A model is kept by its file name: whether its number stays the same when
-- the mods change is not known. The numbers are looked up at each load; an
-- entry with a model the game does not have now has missing = true: no list
-- shows it, and its row stays in the save, so it is back with its mod.
--
-- Its own GUI save data entry (KEY), as the routes' (routestore.lua): { v =
-- V, list = { ["1"] = <text>, ["2"] = ... } }, the newest first, string keys
-- only. A text is lines: the kind; "0<file>" for each car in order ("1<file>":
-- turned); "g<n>:<multiple unit's file>" for each group. An entry of another
-- v, and one that could not be read, is not written over.
local read = require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_read.lua"
local trace = require "hummer_bus_hub_planner::/gui/bus_hub_planner/trace.lua"

local consiststore = {}

consiststore.KEY = "hummer_bus_hub_planner.consists"
consiststore.V = 1

-- the game's save data, replaceable for the unit tests (routestore.env's)
consiststore.env = {
	get = function() return pcall(function() return api.gui.game.getGuiSaveData(consiststore.KEY) end) end,
	set = function(t) return pcall(function() api.gui.game.setGuiSaveData(consiststore.KEY, t) end) end,
}

local function goodFile(s)
	return type(s) == "string" and s ~= "" and not s:find("[\n\r]")
end

-- An entry { kind, files, reversed, groups, mu } as its text; nil when it is
-- none (no kind, no file, a name with a line break).
function consiststore.encode(e)
	if type(e) ~= "table" or (e.kind ~= "bus" and e.kind ~= "tram") then return nil end
	if type(e.files) ~= "table" or #e.files == 0 then return nil end
	local out = { e.kind }
	for i, f in ipairs(e.files) do
		if not goodFile(f) then return nil end
		out[#out + 1] = (type(e.reversed) == "table" and e.reversed[i] == true and "1" or "0") .. f
	end
	for i, n in ipairs(type(e.groups) == "table" and e.groups or {}) do
		local mu = type(e.mu) == "table" and e.mu[i] or nil
		if type(n) ~= "number" or n < 1 or n % 1 ~= 0 then return nil end
		out[#out + 1] = string.format("g%d:%s", n, goodFile(mu) and mu or "")
	end
	return table.concat(out, "\n")
end

-- The entry of a text, nil when it is none. The groups' sum is not looked
-- at here: consist.buyParts leaves out groups that do not add up.
function consiststore.decode(s)
	if type(s) ~= "string" then return nil end
	local e = nil
	for line in (s .. "\n"):gmatch("([^\n]*)\n") do
		if not e then
			if line ~= "bus" and line ~= "tram" then return nil end
			e = { kind = line, files = {}, reversed = {} }
		else
			local n, mu = line:match("^g(%d+):(.*)$")
			local turned, file = line:match("^([01])(.+)$")
			if n and tonumber(n) >= 1 then
				e.groups, e.mu = e.groups or {}, e.mu or {}
				e.groups[#e.groups + 1], e.mu[#e.mu + 1] = tonumber(n), mu
			elseif file and not e.groups then
				e.files[#e.files + 1] = file
				e.reversed[#e.files] = turned == "1"
			else
				return nil
			end
		end
	end
	return e and #e.files > 0 and e or nil
end

-- The entry of a vehicle as read.boughtVehicle has it; nil and why when the
-- file of one of its models is not known.
function consiststore.entryOf(rec)
	local e = { kind = rec.kind, files = {}, reversed = {}, groups = rec.groups, mu = rec.mu }
	for i, id in ipairs(rec.models) do
		local f = read.modelFile(id)
		if not goodFile(f) then return nil, "the file of model " .. tostring(id) .. " not read" end
		e.files[i], e.reversed[i] = f, type(rec.reversed) == "table" and rec.reversed[i] == true
	end
	if not consiststore.encode(e) then return nil, "not a consist that can be kept" end
	return e
end

-- the models' numbers now; missing when the game lacks one
local function numbered(e)
	e.models, e.missing = {}, nil
	for i, f in ipairs(e.files) do
		local id = read.modelId(f)
		if id == nil then
			e.models, e.missing = nil, true
			return e
		end
		e.models[i] = id
	end
	return e
end

-- The same consist: the kind and the models in order (consist.key's), as
-- the lists know one row; the sides and the groups are not in it.
local function same(a, b)
	return a.kind == b.kind and table.concat(a.files, "\n") == table.concat(b.files, "\n")
end

-- The list as read from the save data entry, the newest first; why when it
-- could not be taken; how many rows were left out. nil, or a value with
-- neither v nor list (a key never written gives a non-nil one), is an empty
-- list with no why.
function consiststore.fromSave(data)
	if data == nil then return {}, nil, 0 end
	if type(data) ~= "table" and type(data) ~= "userdata" then return {}, "not a table: " .. type(data), 0 end
	local okV, v, rows = pcall(function() return data.v, data.list end)
	if not okV then return {}, "version unread: " .. tostring(v), 0 end
	if v == nil and rows == nil then return {}, nil, 0 end
	if v ~= consiststore.V then return {}, "version " .. tostring(v), 0 end
	local texts, order, dropped = {}, {}, 0
	local okL, err = pcall(function()
		for k, s in pairs(rows) do
			local n = type(k) == "string" and tonumber(k:match("^%d+$")) or nil
			if n and consiststore.decode(s) then
				texts[n] = s
				order[#order + 1] = n
			else
				dropped = dropped + 1
			end
		end
	end)
	if not okL then return {}, "list unread: " .. tostring(err), 0 end
	table.sort(order)
	local out = {}
	for _, n in ipairs(order) do
		local e = consiststore.decode(texts[n])
		e.text = texts[n]
		out[#out + 1] = e
	end
	return out, nil, dropped
end

-- The trams of the list (load's) as the consist picker's store takes them
-- over (consist_picker/store.lua import), the oldest first. nameOf(models):
-- what the player saw them as; one with a model the game lacks now goes by
-- its files' names.
function consiststore.tramRows(list, nameOf)
	local out = {}
	for i = #list, 1, -1 do
		local e = list[i]
		if e.kind == "tram" and e.text then
			local files = {}
			for k, f in ipairs(e.files) do files[k] = f:match("([^/]+)%.mdl$") or f end
			out[#out + 1] = { text = e.text, files = e.files, reversed = e.reversed, groups = e.groups, mu = e.mu,
				name = e.models and nameOf(e.models) or table.concat(files, " + ") }
		end
	end
	return out
end

-- What setGuiSaveData(KEY, ...) gets.
function consiststore.toSave(list)
	local out, n = { v = consiststore.V, list = {} }, 0
	for _, e in ipairs(list) do
		local s = consiststore.encode(e)
		if s then
			n = n + 1
			out.list[tostring(n)] = s
		end
	end
	return out
end

local function readNow()
	local what = "reading the added consists (" .. consiststore.KEY .. ")"
	local ok, data = consiststore.env.get()
	if not ok then
		read.log("consists:read", "the added consists not read: " .. tostring(data), "warn", { what = what, got = tostring(data) })
		return {}, false
	end
	local list, why, dropped = consiststore.fromSave(data)
	if why or dropped > 0 then
		read.log("consists:form", "saved added consists of another form: " .. tostring(why or (dropped .. " rows left out")), "warn",
			{ what = what, got = tostring(why), dropped = dropped })
	end
	return list, why == nil
end

-- The added consists, the newest first: { list = { { kind, files, reversed,
-- groups, mu, models (their numbers now) or missing = true } }, read = false
-- when the save data could not be read (then nothing is written over it) }.
-- Main thread.
function consiststore.load()
	local list, ok = readNow()
	local missing = 0
	for _, e in ipairs(list) do
		if numbered(e).missing then missing = missing + 1 end
	end
	if #list > 0 then
		pcall(trace.add, "consist.load", { n = #list, missing = missing, read = ok }, { level = "info" })
	end
	return { list = list, read = ok }
end

-- Puts an entry first (the same consist added before gives way to it) and
-- writes the list, read again so what another window wrote is kept. base: the
-- list the caller has, for when the save data cannot be read: the consist is
-- then in the store given back all the same, not in the save (one warn).
function consiststore.add(e, base)
	local list, ok = readNow()
	if not ok and type(base) == "table" and type(base.list) == "table" then list = base.list end
	local out = { e }
	for _, x in ipairs(list) do
		if not same(x, e) then out[#out + 1] = x end
	end
	for _, x in ipairs(out) do numbered(x) end
	if ok then
		local okS, err = consiststore.env.set(consiststore.toSave(out))
		if not okS then
			read.log("consists:write", "the added consist not saved: " .. tostring(err), "warn",
				{ what = "writing the added consists (" .. consiststore.KEY .. ")", got = tostring(err) })
		end
	end
	return { list = out, read = ok }
end

return consiststore
