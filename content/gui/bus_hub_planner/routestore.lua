-- Bus Hub Planner: the groups' routes kept in the savegame, per line (spec
-- 3.9, 4.3, 11.36, D-20261208-08).
--
-- The groups are not saved (D-20261130-20: the window makes them from the
-- game's lines at each open), so a route chosen for a group is kept by the
-- ids of the lines the build made with it, and a group read at the next
-- open takes the value of its first line. The last value the player chose
-- (spec 3.9: a new group starts with it) is kept beside them.
--
-- Its own GUI save data entry (KEY), not the plan's: store.save writes the
-- plan's key whole, and neither touches the other's. The entry: { v = V, lines = { ["<line
-- id>"] = "<mode>:<turn>:<homes>:<hub>" }, last = "<the same form>" }, the
-- texts weights.encode's; string keys only, as the plan's entry. A line
-- built as a tram group's by BHP's own way has a fifth field,
-- ":<track>" (weights.encodeTram, spec 4.3, 11.44): its level and the mark
-- that the line is BHP's. last never has it.
--
-- An entry of another v is dropped unread; a line's row whose text is no
-- route is left out; the rows of lines the game no longer has are swept
-- at the open (and so gone from the save at the next write, spec 4.3).
local weights = require "hummer_bus_hub_planner::/gui/bus_hub_planner/weights.lua"
local read = require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_read.lua"
local trace = require "hummer_bus_hub_planner::/gui/bus_hub_planner/trace.lua"

local routestore = {}

routestore.KEY = "hummer_bus_hub_planner.routes"
routestore.V = 1

-- the game's save data, replaceable for the unit tests: get returns ok and
-- the entry, set ok and the error
routestore.env = {
	get = function() return pcall(function() return api.gui.game.getGuiSaveData(routestore.KEY) end) end,
	set = function(t) return pcall(function() api.gui.game.setGuiSaveData(routestore.KEY, t) end) end,
	-- a line of the game: an entity with a LINE component (an id the
	-- game gave to something else after the line went is no line); nil
	-- when the game could not be asked (read.exists gives false then, and
	-- every row would be swept: the save's routes of every town lost)
	lineExists = function(id)
		local okE, there = pcall(function() return api.engine.entityExists(id) end)
		if not okE or type(there) ~= "boolean" then return nil end
		if not there then return false end
		return read.comp(id, "LINE") ~= nil
	end,
}

local function lineKey(k)
	return type(k) == "string" and k:match("^%d+$") ~= nil
end

-- An empty store.
function routestore.empty()
	return { lines = {}, last = nil }
end

-- The store as read from the save data entry: { lines, last }, and why
-- when what was there could not all be taken ("not a table", "version
-- 2", "lines unread"), and how many rows were left out (a key that is no
-- line id, a text that is no route). nil, or a value with no v, lines
-- nor last (no entry yet), gives an empty store with no why.
function routestore.fromSave(data)
	local out = routestore.empty()
	if data == nil then return out, nil, 0 end
	if type(data) ~= "table" and type(data) ~= "userdata" then return out, "not a table: " .. type(data), 0 end
	local okV, v = pcall(function() return data.v end)
	-- getGuiSaveData gives a non-nil value for a key never written
	-- (BHP-73, the 2026-12-10 e2e): one with no v, lines nor last is that,
	-- an empty store with no why (a warn at each open of a new game would
	-- hide a real routes:form one); a value that cannot be read is no such
	if okV and v == nil then
		local okE, none = pcall(function() return data.lines == nil and data.last == nil end)
		if okE and none then return out, nil, 0 end
	end
	-- why tells a v that could not be read (its error) from one not there
	-- (the value's type), for the warn to say what came back
	if not okV then return out, "version unread: " .. tostring(v) .. " (" .. type(data) .. ")", 0 end
	if v ~= routestore.V then return out, "version " .. (v == nil and "nil (" .. type(data) .. ")" or tostring(v)), 0 end
	local dropped = 0
	local okL = pcall(function()
		local lines = data.lines
		if lines == nil then return end
		for k, s in pairs(lines) do
			if lineKey(k) and weights.decode(s) then out.lines[k] = s else dropped = dropped + 1 end
		end
	end)
	local okT, last = pcall(function() return data.last end)
	if okT and weights.decode(last) then out.last = last
	elseif not okT or last ~= nil then dropped = dropped + 1 end
	return out, (not okL) and "lines unread" or nil, dropped
end

-- What setGuiSaveData(KEY, ...) gets: a copy, string keys and routes only.
function routestore.toSave(rs)
	rs = type(rs) == "table" and rs or routestore.empty()
	local out = { v = routestore.V, lines = {} }
	for k, s in pairs(type(rs.lines) == "table" and rs.lines or {}) do
		if lineKey(k) and weights.decode(s) then out.lines[k] = s end
	end
	if weights.decode(rs.last) then out.last = rs.last end
	return out
end

-- Takes out the rows of lines the game does not have (exists(id) false);
-- a row the game could not be asked about (exists failed or gave nil) is
-- kept. Returns how many went and how many could not be asked.
function routestore.sweep(rs, exists)
	local gone, unasked = {}, 0
	for k in pairs(rs.lines) do
		local ok, there = pcall(exists, tonumber(k))
		if ok and there == false then gone[#gone + 1] = k
		elseif not ok or there == nil then unasked = unasked + 1 end
	end
	for _, k in ipairs(gone) do rs.lines[k] = nil end
	return #gone, unasked
end

local function count(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

-- Reads the entry and sweeps the lines gone. Returns the store, and
-- whether it was read (false: the save data could not be asked; the store
-- is empty then and must not be written over the entry). A failure is a
-- warn (read.log: once a key in the log, each in the record and the save
-- data's diag).
local function readNow()
	local ok, data = routestore.env.get()
	if not ok then
		read.log("routes:read", "the saved routes not read: " .. tostring(data), "warn",
			{ what = "reading the saved routes (" .. routestore.KEY .. ")", got = tostring(data) })
		return routestore.empty(), false, 0, 0
	end
	local rs, why, dropped = routestore.fromSave(data)
	if why or dropped > 0 then
		read.log("routes:form", "saved routes of another form: " .. tostring(why or (dropped .. " rows left out")), "warn",
			{ what = "reading the saved routes (" .. routestore.KEY .. ")", got = tostring(why), dropped = dropped })
	end
	-- read in part only: not written over either (the rows not read would go)
	if why == "lines unread" then return rs, false, 0, dropped end
	local swept, unasked = routestore.sweep(rs, routestore.env.lineExists)
	if unasked > 0 then
		read.log("routes:exists", "lines of the saved routes not asked about: " .. unasked .. " kept", "warn",
			{ what = "asking whether the saved routes' lines are in the game (kept, not swept)", got = unasked })
	end
	return rs, true, swept, dropped
end

-- At the open: the store with the lines gone swept (written at the next
-- write, spec 4.3). One info entry in the record when the save had any
-- (none for a save with no route kept: nothing was read).
function routestore.load()
	local rs, ok, swept, dropped = readNow()
	local n = count(rs.lines)
	if n + swept + dropped > 0 or rs.last ~= nil then
		pcall(trace.add, "route.load", { read = ok, lines = n, swept = swept, dropped = dropped, last = rs.last },
			{ level = "info" })
	end
	return rs
end

-- The last choice kept (a route), or nil when none.
function routestore.last(rs)
	local r = type(rs) == "table" and weights.decode(rs.last) or nil
	if r then r.track = nil end
	return r
end

-- The value of a group read from the game (spec 4.3): its first line's
-- row, and true; none, the default (Vanilla, each level 中) and nil. The
-- route has a track level only when the row has its fifth field.
function routestore.valueFor(rs, lines)
	local first = type(lines) == "table" and lines[1] or nil
	local s = type(rs) == "table" and type(rs.lines) == "table" and type(first) == "number"
		and rs.lines[string.format("%d", first)] or nil
	local r = weights.decode(s)
	if r then return r, true end
	return weights.default(), nil
end

-- Writes rows (made: { {lines = {ids}, route} }, each line of a group the
-- route its group was built with) and the last choice (last: a route, nil
-- keeps the one saved). The entry is read again first (another window's
-- write is kept) and swept; what reads wrong in it is dropped. Returns the
-- store as written, or nil when it was not (a warn: not read, so not
-- written over; or setGuiSaveData failed). what: "build" or "last", for
-- the record's one info entry.
function routestore.write(made, last, what)
	local rs, ok = readNow()
	if not ok then return nil end
	local n = 0
	for _, m in ipairs(type(made) == "table" and made or {}) do
		local text = type(m) == "table" and type(m.route) == "table" and weights.encodeFull(m.route) or nil
		for _, id in ipairs(text and type(m.lines) == "table" and m.lines or {}) do
			if type(id) == "number" and id >= 0 and id % 1 == 0 then
				rs.lines[string.format("%d", id)] = text
				n = n + 1
			end
		end
	end
	if type(last) == "table" then rs.last = weights.encode(last) end
	local okS, err = routestore.env.set(routestore.toSave(rs))
	if not okS then
		read.log("routes:write", "the routes not saved: " .. tostring(err), "warn",
			{ what = "writing the routes (" .. routestore.KEY .. ", " .. tostring(what) .. ")", got = tostring(err) })
		return nil
	end
	pcall(trace.add, "route.store", { what = what, put = n, lines = count(rs.lines), last = rs.last }, { level = "info" })
	return rs
end

-- The store as the e2e reads it (state.routeStore): { lines, last }.
function routestore.view(rs)
	if type(rs) ~= "table" then return nil end
	local lines = {}
	for k, s in pairs(type(rs.lines) == "table" and rs.lines or {}) do lines[k] = s end
	return { lines = lines, last = rs.last }
end

return routestore
