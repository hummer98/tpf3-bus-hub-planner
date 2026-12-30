-- Bus Hub Planner: the planner's settings and their values in the savegame
-- (spec 11.90). One set a game, the same in every town's planner. No game
-- calls but env's: get and the readers below may be called while a window
-- draws; load, set and reset on the main thread.
--
-- The entry (KEY, a GUI save data key of its own): { v = 1, <item> =
-- "<value>" }, only the items that are not at their default, so a default
-- changed in a later version reaches the saves that never chose one. The
-- values are kept here, not in the planner's model, which is replaced when
-- the lines are read again.
local read = require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_read.lua"
local trace = require "hummer_bus_hub_planner::/gui/bus_hub_planner/trace.lua"

local settings = {}

settings.KEY = "hummer_bus_hub_planner.settings"
settings.V = 1

-- the items, in the order they are written and shown: key, values, default
--   fardepot: from how many km a depot is far (the question before a
--     purchase there, spec 11.83); "none": never asked
--   grow: what an out-and-back whose kind follows its stops becomes with
--     enough of them for a loop (spec 11.86)
--   turn: the way a loop in the automatic order runs
settings.ITEMS = {
	{ key = "fardepot", values = { "1", "2", "5", "none" }, default = "2" },
	{ key = "grow", values = { "loop1", "p2p" }, default = "loop1" },
	{ key = "turn", values = { "cw", "ccw" }, default = "cw" },
}

-- the game's save data, replaceable for the unit tests
settings.env = {
	get = function() return pcall(function() return api.gui.game.getGuiSaveData(settings.KEY) end) end,
	set = function(t) return pcall(function() api.gui.game.setGuiSaveData(settings.KEY, t) end) end,
}

local BY_KEY = {}
for _, it in ipairs(settings.ITEMS) do BY_KEY[it.key] = it end

local function valid(key, value)
	for _, v in ipairs(BY_KEY[key] and BY_KEY[key].values or {}) do
		if v == value then return true end
	end
	return false
end
settings.valid = valid

function settings.defaults()
	local out = {}
	for _, it in ipairs(settings.ITEMS) do out[it.key] = it.default end
	return out
end

local values = settings.defaults()
-- whether the entry was read (state.settings.stored; nil: not asked yet), and
-- whether what is here could not be put in the save: it holds then, for the
-- game that is open
local stored, unsaved = nil, false

function settings._reset()
	values, stored, unsaved = settings.defaults(), nil, false
end

-- The values of an entry; why when it is of a form not known here (it is
-- not written over then); whether it is one (a key never written gives nil,
-- or something with nothing in it [計測]); the items whose value is none of
-- theirs (each at its default).
function settings.fromSave(data)
	local out = settings.defaults()
	if data == nil then return out, nil, false, 0 end
	if type(data) ~= "table" and type(data) ~= "userdata" then return out, "not a table: " .. type(data), true, 0 end
	local got = {}
	local ok, v = pcall(function()
		for _, it in ipairs(settings.ITEMS) do got[it.key] = data[it.key] end
		return data.v
	end)
	if not ok then return out, "unread: " .. tostring(v), true, 0 end
	if v == nil and next(got) == nil then return out, nil, false, 0 end
	if v ~= settings.V then return out, "version " .. tostring(v), true, 0 end
	local odd = 0
	for key, value in pairs(got) do
		if valid(key, value) then out[key] = value else odd = odd + 1 end
	end
	return out, nil, true, odd
end

function settings.toSave(from)
	local out = { v = settings.V }
	for _, it in ipairs(settings.ITEMS) do
		if valid(it.key, from[it.key]) and from[it.key] ~= it.default then out[it.key] = from[it.key] end
	end
	return out
end

-- the entry: its values, whether it was read, whether there is one
local function readNow()
	local what = "reading the planner's settings (" .. settings.KEY .. ")"
	local ok, data = settings.env.get()
	if not ok then
		read.log("settings:read", "the planner's settings not read: " .. tostring(data), "warn", { what = what, got = tostring(data) })
		return settings.defaults(), false, false
	end
	local out, why, there, odd = settings.fromSave(data)
	if why or odd > 0 then
		read.log("settings:form", "saved planner's settings of another form: " .. tostring(why or (odd .. " values not known")),
			"warn", { what = what, got = tostring(why), dropped = odd })
	end
	return out, why == nil, there
end

-- At each open of the planner: the save's values. Those that could not be
-- saved stay.
function settings.load()
	if unsaved then return end
	values, stored = readNow()
end

local function write()
	local _, ok, there = readNow()
	local out = settings.toSave(values)
	local why = nil
	if not ok then why = "the entry there was not read, so not written over"
	elseif there or next(out, next(out)) ~= nil then
		local okS, err = settings.env.set(out)
		if not okS then why = tostring(err) end
	end
	stored, unsaved = ok, why ~= nil
	if why then
		read.log("settings:write", "the planner's settings not saved, kept while the game is open: " .. why, "warn",
			{ what = "writing the planner's settings (" .. settings.KEY .. ")", got = why })
	end
end

local function change(to, how)
	local parts = {}
	for _, it in ipairs(settings.ITEMS) do
		if values[it.key] ~= to[it.key] then
			parts[#parts + 1] = { key = it.key, from = values[it.key], to = to[it.key] }
		end
	end
	if #parts == 0 then return false end
	values = to
	write()
	for _, p in ipairs(parts) do
		pcall(trace.add, "settings.change", { key = p.key, from = p.from, to = p.to, by = how, saved = not unsaved },
			{ level = "info" })
	end
	return true
end

-- Sets one item. false: no such item or value, or it has that value.
function settings.set(key, value)
	if not valid(key, value) then return false end
	local to = {}
	for k, v in pairs(values) do to[k] = v end
	to[key] = value
	return change(to, "set")
end

function settings.reset() return change(settings.defaults(), "reset") end

function settings.get(key) return values[key] end

-- For state.settings.
function settings.view()
	local out = {}
	for k, v in pairs(values) do out[k] = v end
	return { values = out, stored = stored == true, defaults = settings.defaults() }
end

-- The readers of the three.
-- m from which a depot is far; nil: none is
function settings.farDepotM()
	local km = tonumber(values.fardepot)
	return km and km * 1000 or nil
end
function settings.staysP2p() return values.grow == "p2p" end
function settings.turn() return values.turn end

return settings
