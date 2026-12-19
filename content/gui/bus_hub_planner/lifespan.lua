-- Bus Hub Planner: vehicles that have reached their lifespan (spec 11.67).
-- Base has a lifespan in each vehicle's data but nothing happens when it
-- is reached, so the window says nothing of it in a game without Age of
-- Mobility. With Age of Mobility's ageing on, a vehicle past its lifespan
-- costs more to run, so the planner shows it: the vehicle row's age red
-- (base's class negative, as UI Overhaul's line manager) and an alert on
-- its line's row.
--
-- Whether that game is one of them: Age of Mobility's mod params (its
-- modId, its key vehicle_aging and the values' places only; nothing of its
-- Lua). The react state may have no getModParams, so the GUI script's
-- state reads them and leaves what it read in the GUI save data (relay),
-- as trace.lua does for BHP's own setting.
--
-- Whether a vehicle has reached it: base's
-- vehicle_util.getMinPurchaseTimeAndLifespan, looked up in its table at
-- each call, so a mod that wraps it (Age of Mobility counts the powered
-- vehicles) is asked too. Its answer is checked here: a wrapper may let an
-- error of the original through.
--
-- Pure Lua; the game only through env and the arguments.
local lifespan = {}

lifespan.MOD = "hummer_age_of_mobility"
lifespan.PARAM = "vehicle_aging"
-- the Button's values as getModParams gives them, their 1-based place
-- (trace.lua reads BHP's own setting so): off, on
lifespan.OFF = 1
lifespan.ON = 2
-- the GUI save data entry the GUI script's state leaves its read in
lifespan.KEY = "hummer_bus_hub_planner.aom"
lifespan.UTIL = "::/gui/line_vehicle_mgmt/vehicle_util.tl"
lifespan.FN = "getMinPurchaseTimeAndLifespan"
-- frames the GUI script asks getModParams before it stops (as trace.lua)
lifespan.RELAY_TRIES = 600

lifespan.env = {
	modParams = function()
		return pcall(function() return api.engine.config.getModParams() end)
	end,
	getData = function(key)
		local ok, d = pcall(function() return api.gui.game.getGuiSaveData(key) end)
		if ok then return d end
		return nil
	end,
	setData = function(key, value)
		return pcall(function() api.gui.game.setGuiSaveData(key, value) end)
	end,
}

local function num(v)
	if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return nil end
	return v
end

local function field(t, k)
	local ok, v = pcall(function() return t[k] end)
	if ok then return v end
	return nil
end

-- The state read from getModParams' answer: "on", "off", "none" (no Age
-- of Mobility), or nil when the answer tells nothing (not a table, an
-- empty one, or Age of Mobility's entry empty: not the player's settings,
-- Age of Mobility reads such an entry as not read too). With it the raw
-- value of vehicle_aging (nil: no such key, its default on). A value that
-- is neither place is on too: Age of Mobility falls back to the default
-- of a switch whose value it does not know, so such a game ages.
function lifespan.fromParams(params)
	if type(params) ~= "table" or next(params) == nil then return nil end
	local e = params[lifespan.MOD]
	if e == nil then return "none" end
	if type(e) ~= "table" and type(e) ~= "userdata" then return nil end
	if type(e) == "table" and next(e) == nil then return nil end
	local raw = field(e, lifespan.PARAM)
	if raw == nil then return "on", nil end
	local v = tonumber(raw)
	if v == lifespan.OFF then return "off", v end
	return "on", v ~= nil and v or tostring(raw)
end

-- The state the GUI script left in the save data ({ state, raw }), nil when
-- none or not one of the three.
function lifespan.fromSave(d)
	if type(d) ~= "table" then return nil end
	local s = d.state
	if s == "on" or s == "off" or s == "none" then return s, d.raw end
	return nil
end

-- The condition as known now: { state = "on" | "off" | "none" | nil (not
-- known: no colour), source = "params" | "save" | nil, raw (vehicle_aging's
-- value as read), present (Age of Mobility is there: true, false, nil),
-- aging (its ageing on: true, false, nil), why (the params' answer when
-- they were not used) }. getModParams first, then the save data.
function lifespan.read()
	local out = {}
	local ok, params = lifespan.env.modParams()
	local s, raw = nil, nil
	if ok then s, raw = lifespan.fromParams(params) end
	if s then
		out.state, out.source, out.raw = s, "params", raw
	else
		if not ok then
			out.why = "params: " .. tostring(params)
		elseif type(params) ~= "table" then
			out.why = "params: " .. type(params)
		elseif next(params) == nil then
			out.why = "params: empty"
		else
			out.why = "params: the entry of " .. lifespan.MOD .. " not readable"
		end
		s, raw = lifespan.fromSave(lifespan.env.getData(lifespan.KEY))
		if s then out.state, out.source, out.raw = s, "save", raw end
	end
	if out.state == "on" then out.present, out.aging = true, true
	elseif out.state == "off" then out.present, out.aging = true, false
	elseif out.state == "none" then out.present, out.aging = false, false end
	return out
end

-- Whether the window shows the lifespan: Age of Mobility with its ageing
-- on (cond: lifespan.read's answer).
function lifespan.on(cond)
	return type(cond) == "table" and cond.state == "on"
end

-- The GUI script's part (every frame until it has written once): reads
-- getModParams where this state has it and leaves the state in the save
-- data for the planner's state. Returns the state written, or nil. A
-- write that fails is tried again on the next frame (up to RELAY_TRIES);
-- why it failed stays in lifespan.relayState().why.
local R = { done = false, tries = 0 }
function lifespan.resetRelay() R = { done = false, tries = 0 } end
function lifespan.relay()
	if R.done or R.tries >= lifespan.RELAY_TRIES then return R.state end
	R.tries = R.tries + 1
	local ok, params = lifespan.env.modParams()
	if not ok then return nil end
	local s, raw = lifespan.fromParams(params)
	if not s then return nil end
	local d = lifespan.env.getData(lifespan.KEY)
	if not (type(d) == "table" and d.state == s and d.raw == raw) then
		local okW, err = lifespan.env.setData(lifespan.KEY, { state = s, raw = raw })
		if not okW then
			R.why = "save data not written: " .. tostring(err)
			return nil
		end
	end
	R.done, R.state, R.why = true, s, nil
	return s
end
-- What the relay did in this Lua state: { done, tries, state, why }.
function lifespan.relayState()
	return { done = R.done, tries = R.tries, state = R.state, why = R.why }
end

-- The purchase time and lifespan (ms) base's function gives for a
-- vehicle (tv: its TRANSPORT_VEHICLE), or nil and why: no function, an
-- error, an answer that is not a table of two numbers.
function lifespan.answer(util, tv)
	local fn = type(util) == "table" and field(util, lifespan.FN) or nil
	if type(fn) ~= "function" then return nil, "no " .. lifespan.FN end
	local ok, a = pcall(fn, tv)
	if not ok then return nil, "error: " .. tostring(a) end
	if type(a) ~= "table" then return nil, "answer: " .. type(a) end
	local buy, life = num(a[1]), num(a[2])
	if not buy or not life then return nil, "answer: not two numbers" end
	return buy, life
end

-- Whether a vehicle bought at buy with lifespan life has reached it at now
-- (all ms): never with no lifespan (nil, 0 or less: base and UI Overhaul
-- take 0 as reached, Age of Mobility does not age such a vehicle).
function lifespan.reached(buy, life, now)
	buy, life, now = num(buy), num(life), num(now)
	if not buy or not life or not now or life <= 0 then return false end
	return now >= buy + life
end

-- The share of its lifespan a vehicle has run (0.5 at half), as UI
-- Overhaul's tooltip counts it: not base's line window's, whose whole
-- number is 0 until the end. nil with no lifespan.
function lifespan.share(buy, life, now)
	buy, life, now = num(buy), num(life), num(now)
	if not buy or not life or not now or life <= 0 then return nil end
	return math.max(0, (now - buy) / life)
end

return lifespan
