-- Bus Hub Planner: a group's route value, the way its stops are joined
-- (spec 3.9, 5.7, 11.36, D-20261208-08). Pure Lua.
--
-- The user (2026-12-08): the engine picks the routes without regard to many
-- problems, so the player gets weights to change and the route is optimised
-- by them, and for the switch the levels Off to High with Vanilla beside
-- them: per group, Vanilla (the engine picks the way, as before)
-- or BHP (BHP picks it by the weights), and for each of three items a level.
--
-- A route: { mode = "vanilla" | "bhp", turn, homes, hub } with each level
-- 0..3 (無視・弱・中・強): turn the corners, homes the residential streets,
-- hub the U-turn in the hub. Its text (the save's form, spec 4.3):
-- "<mode>:<turn>:<homes>:<hub>", e.g. "bhp:3:2:0".
--
-- A tram group has a fourth item, track (the streets without track, spec
-- 3.9, 5.7 2, 11.44, D-20261212-20). Its switch is the group's tramMode,
-- not r.mode (plan.tramMode, spec 11.51). r.track is nil until it is set (read as 0, 無視), and its text has
-- a fifth field, "<mode>:<turn>:<homes>:<hub>:<track>" (weights.encodeTram;
-- the mode the group keeps as a bus group's). In the save the fifth field
-- is also the mark that a line was built by BHP's own tram way (4.3).
local weights = {}

weights.VANILLA = "vanilla"
weights.BHP = "bhp"
weights.MODES = { vanilla = true, bhp = true }
-- the items, in the order of the weight rows and of the text
weights.ITEMS = { "turn", "homes", "hub" }
-- a tram group's (spec 3.9, 11.44)
weights.TRAM_ITEMS = { "turn", "homes", "hub", "track" }
weights.MAX_LEVEL = 3
-- a group with no value chosen yet (spec 3.9: Vanilla, each level 中)
weights.DEFAULT_MODE = "vanilla"
weights.DEFAULT_LEVEL = 2
-- the track item's (the user: Off by default, D-20261212-20)
weights.DEFAULT_TRACK = 0

-- The levels' table (spec 5.7 2, the bhp-2 proposal, 仮: changed after the
-- game is seen, so kept in this one place): LEVELS[level] for level 0..3
-- (index 0 too: the level is the index, no +1 to get wrong).
--   turn: W1, how many times the time lost slowing for a corner is added
--   homes: W2, seconds per 100 residents of a street driven along
--   hub: W3, seconds per pass through the hub's loop
--   track: W4, how many times the time driven on a street that has no
--     track yet is added (a tram group's; 11.44, 仮: 中 counts it twice)
weights.LEVELS = {
	[0] = { turn = 0, homes = 0, hub = 0, track = 0 },
	[1] = { turn = 1, homes = 2, hub = 30, track = 0.5 },
	[2] = { turn = 2, homes = 5, hub = 60, track = 1 },
	[3] = { turn = 4, homes = 10, hub = 120, track = 2 },
}

local ITEM = { turn = true, homes = true, hub = true, track = true }

-- A level as it is kept: an integer 0..3, else nil (a NaN, 1.5, "2", a
-- userdata are no level).
function weights.level(v)
	if type(v) ~= "number" or v ~= v or v % 1 ~= 0 then return nil end
	if v < 0 or v > weights.MAX_LEVEL then return nil end
	return v
end

function weights.default()
	local L = weights.DEFAULT_LEVEL
	return { mode = weights.DEFAULT_MODE, turn = L, homes = L, hub = L }
end

-- A full route of its own from r: each part that is no mode or level is
-- the default's. Never r itself, so a group's value is not shared with the
-- one it was taken from (the last choice, another group). nil, a junk
-- value, a cycle or a userdata give the default.
function weights.copy(r)
	local out = weights.default()
	if type(r) ~= "table" then return out end
	if weights.MODES[r.mode] then out.mode = r.mode end
	for _, k in ipairs(weights.ITEMS) do
		local l = weights.level(r[k])
		if l then out[k] = l end
	end
	-- (nil stays nil: not set yet, and a bus group's text has no such part)
	out.track = weights.level(r.track)
	return out
end

-- The track item's level of r (weights.TRAM_ITEMS): 0 when not set.
function weights.trackLevel(r)
	return weights.copy(r).track or weights.DEFAULT_TRACK
end

-- The text of a route (copy's reading of r): "<mode>:<turn>:<homes>:<hub>".
function weights.encode(r)
	local c = weights.copy(r)
	return string.format("%s:%d:%d:%d", c.mode, c.turn, c.homes, c.hub)
end

-- A tram group's text (copy's reading of r, five fields): the save's row of
-- a line built by BHP's own tram way (spec 4.3, 11.44).
function weights.encodeTram(r)
	return string.format("%s:%d", weights.encode(r), weights.trackLevel(r))
end

-- r's text with every part it has: five fields when its track item is set
-- (encodeTram's), else four (encode's).
function weights.encodeFull(r)
	if weights.copy(r).track == nil then return weights.encode(r) end
	return weights.encodeTram(r)
end

-- The route of a text (encode's or encodeTram's: track set); nil for what is
-- not one exactly: an unknown mode, a level out of 0..3, a part missing or one
-- more. A saved value that does not read is dropped, not half taken (spec
-- 4.3).
function weights.decode(s)
	if type(s) ~= "string" then return nil end
	local mode, t, h, u = s:match("^(%l+):(%d):(%d):(%d)$")
	local k4 = nil
	if not mode then mode, t, h, u, k4 = s:match("^(%l+):(%d):(%d):(%d):(%d)$") end
	if not mode or not weights.MODES[mode] then return nil end
	local r = { mode = mode, turn = tonumber(t), homes = tonumber(h), hub = tonumber(u) }
	for _, k in ipairs(weights.ITEMS) do
		if not weights.level(r[k]) then return nil end
	end
	if k4 ~= nil then
		r.track = weights.level(tonumber(k4))
		if r.track == nil then return nil end
	end
	return r
end

function weights.equal(a, b)
	return weights.encode(a) == weights.encode(b)
end

-- Whether two routes are one for a tram group: the four levels, never the
-- mode it keeps (spec 4.4, 11.44).
function weights.equalTram(a, b)
	a, b = weights.copy(a), weights.copy(b)
	for _, k in ipairs(weights.ITEMS) do
		if a[k] ~= b[k] then return false end
	end
	return weights.trackLevel(a) == weights.trackLevel(b)
end

-- r with change put in: change names the parts to set ({ mode = "bhp" },
-- { turn = 3 }, several at once). nil when change sets nothing or a part
-- of it is no mode or level (the whole change is refused: an e2e command
-- with a wrong level changes nothing), or names a part that is none.
function weights.apply(r, change)
	if type(change) ~= "table" then return nil end
	local out = weights.copy(r)
	local any = false
	for k, v in pairs(change) do
		if k == "mode" then
			if not weights.MODES[v] then return nil end
			out.mode = v
		elseif ITEM[k] then
			local l = weights.level(v)
			if not l then return nil end
			out[k] = l
		else
			return nil
		end
		any = true
	end
	return any and out or nil
end

-- The weight of item at r's level of it (LEVELS); nil for no item.
function weights.value(r, item)
	if not ITEM[item] then return nil end
	local level = item == "track" and weights.trackLevel(r) or weights.copy(r)[item]
	return weights.LEVELS[level][item]
end

return weights
