-- Bus Hub Planner: turns a town's plan into one string for the savegame and
-- back (pure Lua, no game API).
--
-- Why a string: the plan goes into the game's GUI save data
-- (api.gui.game.getGuiSaveData / setGuiSaveData, see store.lua). The game's
-- own entries there are nested tables of strings, numbers and booleans with
-- string keys (gui/layers/layer_hud_filter.tl); whether number keys or long
-- arrays survive a save is not known. One string per town survives either
-- way, and a damaged string only loses that town's plan.
--
-- The text is a small JSON subset (objects, arrays, strings, finite numbers,
-- booleans, null). It is written and read here: TF3's Lua has no loadfile
-- and running saved text as code would trust the savegame.
local weights = require "hummer_bus_hub_planner::/gui/bus_hub_planner/weights.lua"

local codec = {}

codec.VERSION = 1
-- deeper than any plan; stops runaway recursion on damaged input
local MAX_DEPTH = 16

local function isArray(t)
	local n = 0
	for k in pairs(t) do
		if type(k) ~= "number" or k < 1 or k % 1 ~= 0 then return false end
		n = n + 1
	end
	for i = 1, n do
		if t[i] == nil then return false end
	end
	return true, n
end

local ESC = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function encodeString(s)
	return '"' .. s:gsub('[%c"\\]', function(c)
		return ESC[c] or string.format("\\u%04x", c:byte())
	end) .. '"'
end

local function encodeValue(v, out, seen, depth)
	local tv = type(v)
	if tv == "nil" then
		out[#out + 1] = "null"
	elseif tv == "boolean" then
		out[#out + 1] = v and "true" or "false"
	elseif tv == "number" then
		if v ~= v or v == math.huge or v == -math.huge then
			error("codec: number is not finite")
		end
		if v % 1 == 0 and math.abs(v) < 2 ^ 53 then
			out[#out + 1] = string.format("%d", v)
		else
			out[#out + 1] = string.format("%.17g", v)
		end
	elseif tv == "string" then
		out[#out + 1] = encodeString(v)
	elseif tv == "table" then
		if seen[v] then error("codec: table refers to itself") end
		if depth > MAX_DEPTH then error("codec: too deep") end
		seen[v] = true
		local arr, n = isArray(v)
		if arr and n > 0 then
			out[#out + 1] = "["
			for i = 1, n do
				if i > 1 then out[#out + 1] = "," end
				encodeValue(v[i], out, seen, depth + 1)
			end
			out[#out + 1] = "]"
		else
			local keys = {}
			for k in pairs(v) do
				if type(k) ~= "string" then error("codec: object key is not a string") end
				keys[#keys + 1] = k
			end
			-- sorted, so the same plan always gives the same text
			table.sort(keys)
			out[#out + 1] = "{"
			for i, k in ipairs(keys) do
				if i > 1 then out[#out + 1] = "," end
				out[#out + 1] = encodeString(k)
				out[#out + 1] = ":"
				encodeValue(v[k], out, seen, depth + 1)
			end
			out[#out + 1] = "}"
		end
		seen[v] = nil
	else
		-- functions, userdata (game vectors, entity handles) and threads
		error("codec: cannot store a " .. tv)
	end
end

-- Returns the text, or nil and the reason.
function codec.encode(v)
	local out = {}
	local ok, err = pcall(encodeValue, v, out, {}, 0)
	if not ok then return nil, tostring(err) end
	return table.concat(out)
end

local function decodeError(pos, what)
	error({ pos = pos, what = what }, 0)
end

local function skip(s, i)
	local _, e = s:find("^[ \t\r\n]*", i)
	return e + 1
end

local decodeValue

local function decodeString(s, i)
	-- s:sub(i, i) == '"'
	local parts = {}
	local j = i + 1
	while true do
		local c = s:sub(j, j)
		if c == "" then decodeError(j, "unterminated string") end
		if c == '"' then return table.concat(parts), j + 1 end
		if c == "\\" then
			local e = s:sub(j + 1, j + 1)
			local map = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", n = "\n", r = "\r", t = "\t", b = "\b", f = "\f" }
			if map[e] then
				parts[#parts + 1] = map[e]
				j = j + 2
			elseif e == "u" then
				local hex = s:sub(j + 2, j + 5)
				if not hex:match("^%x%x%x%x$") then decodeError(j, "bad \\u escape") end
				local code = tonumber(hex, 16)
				-- only what encode writes (control characters) plus ASCII
				if code > 127 then decodeError(j, "\\u above ASCII") end
				parts[#parts + 1] = string.char(code)
				j = j + 6
			else
				decodeError(j, "bad escape")
			end
		else
			parts[#parts + 1] = c
			j = j + 1
		end
	end
end

decodeValue = function(s, i, depth)
	if depth > MAX_DEPTH then decodeError(i, "too deep") end
	i = skip(s, i)
	local c = s:sub(i, i)
	if c == "{" then
		local obj = {}
		i = skip(s, i + 1)
		if s:sub(i, i) == "}" then return obj, i + 1 end
		while true do
			if s:sub(i, i) ~= '"' then decodeError(i, "object key expected") end
			local k
			k, i = decodeString(s, i)
			i = skip(s, i)
			if s:sub(i, i) ~= ":" then decodeError(i, "':' expected") end
			local v
			v, i = decodeValue(s, i + 1, depth + 1)
			obj[k] = v
			i = skip(s, i)
			local d = s:sub(i, i)
			if d == "}" then return obj, i + 1 end
			if d ~= "," then decodeError(i, "',' or '}' expected") end
			i = skip(s, i + 1)
		end
	elseif c == "[" then
		local arr = {}
		i = skip(s, i + 1)
		if s:sub(i, i) == "]" then return arr, i + 1 end
		while true do
			local v
			v, i = decodeValue(s, i, depth + 1)
			arr[#arr + 1] = v
			i = skip(s, i)
			local d = s:sub(i, i)
			if d == "]" then return arr, i + 1 end
			if d ~= "," then decodeError(i, "',' or ']' expected") end
			i = i + 1
		end
	elseif c == '"' then
		return decodeString(s, i)
	elseif s:sub(i, i + 3) == "true" then
		return true, i + 4
	elseif s:sub(i, i + 4) == "false" then
		return false, i + 5
	elseif s:sub(i, i + 3) == "null" then
		return nil, i + 4
	else
		local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", i)
		local n = num and tonumber(num)
		if not n then decodeError(i, "value expected") end
		return n, i + #num
	end
end

-- Returns the value, or nil and the reason.
function codec.decode(s)
	if type(s) ~= "string" then return nil, "codec: not a string" end
	local ok, v, i = pcall(decodeValue, s, 1, 0)
	if not ok then
		local e = type(v) == "table" and v or { pos = 0, what = tostring(v) }
		return nil, "codec: " .. tostring(e.what) .. " at " .. tostring(e.pos)
	end
	if skip(s, i) <= #s then return nil, "codec: text after the value" end
	return v
end

------------------------------------------------------------------------
-- The plan's saved form
------------------------------------------------------------------------

local function num(v)
	if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then return v end
	return nil
end
local function int(v)
	v = num(v)
	if v and v % 1 == 0 then return v end
	return nil
end
local function str(v, maxLen)
	if type(v) ~= "string" then return nil end
	if maxLen and #v > maxLen then return v:sub(1, maxLen) end
	return v
end

local function rgb(c)
	if type(c) ~= "table" or not (num(c[1]) and num(c[2]) and num(c[3])) then return nil end
	return { c[1], c[2], c[3] }
end

-- A stop's catchment areas ({x, y, r} each, read.stations), the whole
-- ones only, at most 64 (read.groupAreas' bound); nil when none is whole.
local function areasOf(list)
	if type(list) ~= "table" then return nil end
	local out = {}
	for _, a in ipairs(list) do
		if #out >= 64 then break end
		if type(a) == "table" and num(a.x) and num(a.y) and num(a.r) and a.r > 0 then
			out[#out + 1] = { x = a.x, y = a.y, r = a.r }
		end
	end
	return #out > 0 and out or nil
end

-- The places of the stops deleted ({x, y} each, plan.eraseStop), the whole
-- ones only; nil when none.
local function pointsOf(list)
	if type(list) ~= "table" then return nil end
	local out = {}
	for _, p in ipairs(list) do
		if type(p) == "table" and num(p.x) and num(p.y) then out[#out + 1] = { x = p.x, y = p.y } end
	end
	return #out > 0 and out or nil
end

-- A stop's mark of deletion (plan.eraseStop): what it was before
local function eraseOf(t)
	if type(t) ~= "table" then return nil end
	return { excluded = t.excluded == true, kept = t.kept == true or nil, cargoOut = t.cargoOut == true or nil,
		lineIn = t.lineIn == true or nil, x = num(t.x), y = num(t.y) }
end

-- What a moved stop is in the game (plan.relocateStop): the rest of it is
-- read again at each open (model's sync). The middle of its platforms stays,
-- for a stop put back where it was.
local function fromOf(t)
	if type(t) ~= "table" or not (int(t.entity) and num(t.x) and num(t.y)) then return nil end
	return { entity = t.entity, x = t.x, y = t.y, cx = num(t.cx), cy = num(t.cy), existing = t.existing == true,
		cap = int(t.cap), visit = num(t.visit) }
end

local function ints(list)
	local out = {}
	for _, l in ipairs(type(list) == "table" and list or {}) do
		if int(l) then out[#out + 1] = l end
	end
	return out
end

-- Only what the plan needs comes along: fields are picked one by one, so a
-- stray userdata or function in the live state never reaches the save.
-- The savegame keeps, per town, the hub, the stops taken out by hand and
-- the coverage plan (the option and its stops to add); not the groups
-- (a plan may be lost with the window; the window reads
-- them from the game's lines at open). opts.window:
-- the window's own form for the e2e (e2e_bridge.snapshot), with the groups,
-- each stop's groups and the current group, marked window = true;
-- fromSaved reads groups only from that form, so the groups an older save
-- kept are dropped unread.
-- why a line with no vehicles was read as bus or tram (model.emptyMode):
-- { mode, why, depots }, nil when not one
local function pickOf(p)
	if type(p) ~= "table" then return nil end
	return { mode = str(p.mode), why = str(p.why), depots = int(p.depots) }
end

-- a route's text (weights.encode's, a tram group's encodeTram's) when s is one
-- exactly, else nil: the window's form keeps a group's route (spec 11.36) as
-- weights writes it
local function routeText(s)
	if weights.decode(s) then return s end
	return nil
end

function codec.toSaved(plan, opts)
	if type(plan) ~= "table" then return nil end
	local window = type(opts) == "table" and opts.window == true
	local stops = {}
	for _, s in ipairs(plan.stops or {}) do
		if type(s) == "table" and str(s.id) then
			local also = nil
			if window and type(s.alsoIn) == "table" then
				local list = {}
				for gid, on in pairs(s.alsoIn) do
					if on == true and int(gid) then list[#list + 1] = gid end
				end
				table.sort(list)
				also = #list > 0 and list or nil
			end
			stops[#stops + 1] = {
				id = s.id, x = num(s.x), y = num(s.y), name = str(s.name, 200),
				group = window and int(s.group) or nil, alsoIn = also, excluded = s.excluded == true or nil,
				phys = s.phys == true or nil, existing = s.existing == true or nil,
				cargoOut = s.cargoOut == true or nil, kept = s.kept == true or nil,
				entity = int(s.entity), cap = int(s.cap),
				-- put there by hand (plan.addStop, relocateStop), and where on
				-- which street; a version before reads the stop without them,
				-- so codec.VERSION stays
				hand = s.hand == true and not s.phys or nil,
				edge = s.hand == true and not s.phys and int(s.edge) or nil,
				param = s.hand == true and not s.phys and num(s.param) or nil,
				-- to delete, and moved (the same: such a stop reads as a
				-- town's excluded one, or as one to place, before)
				erase = s.phys == true and eraseOf(s.erase) or nil,
				from = not s.phys and fromOf(s.from) or nil,
				-- the window's form only: a terminal among the stops, a stop
				-- excluded but in a game line's group (both read at open)
				terminal = window and s.terminal == true or nil, lineIn = window and s.lineIn == true or nil,
				-- the window's form only: only trams stop there (read at open)
				tramOnly = window and s.tramOnly == true or nil,
				-- the window's form only: where its range is counted from
				-- and its disc and mark drawn (coverage.at: x, y for a stop
				-- still to place); read again at each open, not saved
				cx = window and (num(s.cx) and num(s.cy) and s.cx or num(s.x)) or nil,
				cy = window and (num(s.cx) and num(s.cy) and s.cy or num(s.y)) or nil,
				-- the window's form only: the circles its range is counted
				-- through (coverage.areasOf); read again at each open
				areas = window and areasOf(s.areas) or nil,
			}
		end
	end
	local groups = {}
	for _, g in ipairs(window and plan.groups or {}) do
		if type(g) == "table" and int(g.id) then
			local lines = {}
			for _, l in ipairs(type(g.lines) == "table" and g.lines or {}) do
				if int(l) then lines[#lines + 1] = l end
			end
			-- the hand order of the stops (stop ids), nil for the automatic one
			local function ids(list)
				local out = {}
				for _, id in ipairs(type(list) == "table" and list or {}) do
					if str(id) then out[#out + 1] = id end
				end
				return #out > 0 and out or nil
			end
			local order, builtOrder = ids(g.order), ids(g.builtOrder)
			local start = nil
			if type(g.start) == "table" and int(g.start.group) then
				start = { group = g.start.group, stop = str(g.start.stop) }
			end
			local origin = nil
			local o = g.origin
			if type(o) == "table" then
				local ol = ints(o.lines)
				origin = { lines = #ol > 0 and ol or nil, kind = str(o.kind), mode = str(o.mode), veh = int(o.veh),
					order = ids(o.order), hub = str(o.hub), color = rgb(o.color), noHub = o.noHub == true or nil,
					pick = pickOf(o.pick), route = routeText(o.route) }
			end
			groups[#groups + 1] = {
				id = g.id, name = str(g.name, 200), color = int(g.color),
				-- the player's name (namestore.lua: 50 characters at most, so
				-- 200 bytes), nil none
				customName = str(g.customName, 200),
				kind = (g.kind == "p2p" or g.kind == "loop1" or g.kind == "loop") and g.kind or "loop",
				mode = g.mode == "tram" and "tram" or nil,
				veh = int(g.veh), built = str(g.built), lines = #lines > 0 and lines or nil,
				order = order, builtOrder = builtOrder, put = ids(g.put), start = start, origin = origin, gameColor = rgb(g.gameColor),
				noHub = g.noHub == true or nil,
				-- its route (spec 3.9, 11.36: weights.encodeFull's text), the
				-- route its lines were opened or built with (plan.routeBase,
				-- which the status counts from) and whether the save keeps a
				-- value for its lines (routestore.lua): the e2e's state reads
				-- the status and the route from this form
				route = type(g.route) == "table" and weights.encodeFull(g.route) or nil,
				routeMark = g.routeMark == true or nil,
				routeBase = routeText(g.routeBase), routeStored = g.routeStored == true or nil,
				-- a tram group's 標準｜カスタム (plan.tramMode, spec 3.9 11.51)
				tramMode = (g.tramMode == "vanilla" or g.tramMode == "bhp") and g.tramMode or nil,
				-- its number in the save's order of the groups (orderstore.lua),
				-- nil none: the e2e's state reads it from this form
				orderNo = int(g.orderNo),
			}
		end
	end
	local hub = nil
	if type(plan.hub) == "table" and (plan.hub.kind == "cand" or plan.hub.kind == "stop") then
		hub = { kind = plan.hub.kind, id = plan.hub.kind == "cand" and int(plan.hub.id) or str(plan.hub.id),
			busStop = int(plan.hub.busStop), street = plan.hub.kind == "cand" and plan.hub.street == true or nil }
	end
	local hubStops = {}
	for _, r in ipairs(type(plan.hubStops) == "table" and plan.hubStops or {}) do
		if type(r) == "table" and int(r.station) and int(r.stop) then
			hubStops[#hubStops + 1] = { station = r.station, stop = r.stop }
		end
	end
	return {
		v = codec.VERSION, window = window or nil, town = int(plan.town), option = int(plan.option),
		hub = hub, hubStops = #hubStops > 0 and hubStops or nil, stops = #stops > 0 and stops or nil, groups = #groups > 0 and groups or nil,
		current = window and int(plan.current) or nil, nextGroup = window and int(plan.nextGroup) or nil,
		nextStop = int(plan.nextStop), erased = pointsOf(plan.erased),
	}
end

-- Reads a saved plan back. Anything missing or damaged gives nil and the
-- reason; the window then starts a fresh plan for the town. The groups
-- come back only from the window's form (toSaved's opts.window): a plan
-- from the savegame has none (the window reads them from the game), and
-- the groups an older save kept are not read.
function codec.fromSaved(t)
	if type(t) ~= "table" then return nil, "not a table" end
	if t.v ~= codec.VERSION then return nil, "unknown version " .. tostring(t.v) end
	local window = t.window == true
	local plan = {
		town = int(t.town), option = int(t.option) or 2,
		current = int(t.current), nextGroup = int(t.nextGroup) or 1,
		nextStop = int(t.nextStop) or 1, stops = {}, groups = {}, erased = pointsOf(t.erased),
	}
	local ids = {}
	for _, s in ipairs(type(t.stops) == "table" and t.stops or {}) do
		if type(s) == "table" and str(s.id) and num(s.x) and num(s.y) and not ids[s.id] then
			ids[s.id] = true
			plan.stops[#plan.stops + 1] = {
				id = s.id, x = s.x, y = s.y, name = str(s.name) or s.id,
				group = window and int(s.group) or nil, excluded = s.excluded == true,
				phys = s.phys == true, existing = s.existing == true,
				cargoOut = s.cargoOut == true or nil, kept = s.kept == true or nil,
				entity = int(s.entity), cap = int(s.cap) or 0,
				hand = s.hand == true and s.phys ~= true or nil,
				edge = s.hand == true and s.phys ~= true and int(s.edge) or nil,
				param = s.hand == true and s.phys ~= true and num(s.param) or nil,
				erase = s.phys == true and eraseOf(s.erase) or nil,
				from = s.phys ~= true and fromOf(s.from) or nil,
				terminal = window and s.terminal == true or nil, lineIn = window and s.lineIn == true or nil,
				tramOnly = window and s.tramOnly == true or nil,
				cx = window and num(s.cx) or nil, cy = window and num(s.cy) or nil,
				areas = window and areasOf(s.areas) or nil,
			}
			if window and type(s.alsoIn) == "table" then
				local also = {}
				for _, gid in ipairs(s.alsoIn) do
					if int(gid) then also[gid] = true end
				end
				if next(also) then plan.stops[#plan.stops].alsoIn = also end
			end
		end
	end
	local gids = {}
	for _, g in ipairs(window and type(t.groups) == "table" and t.groups or {}) do
		if type(g) == "table" and int(g.id) and not gids[g.id] then
			gids[g.id] = true
			local lines = {}
			for _, l in ipairs(type(g.lines) == "table" and g.lines or {}) do
				if int(l) then lines[#lines + 1] = l end
			end
			local function ids(list)
				local out, seenIds = {}, {}
				for _, id in ipairs(type(list) == "table" and list or {}) do
					if str(id) and not seenIds[id] then
						seenIds[id] = true
						out[#out + 1] = id
					end
				end
				return #out > 0 and out or nil
			end
			local start = nil
			if type(g.start) == "table" and int(g.start.group) then
				start = { group = g.start.group, stop = str(g.start.stop) }
			end
			local origin = nil
			if type(g.origin) == "table" then
				local o = g.origin
				origin = { lines = ints(o.lines), kind = str(o.kind), mode = str(o.mode), veh = int(o.veh),
					order = ids(o.order) or {}, hub = str(o.hub), color = rgb(o.color), noHub = o.noHub == true or nil,
					pick = pickOf(o.pick), route = routeText(o.route) }
			end
			plan.groups[#plan.groups + 1] = {
				id = g.id, name = str(g.name) or ("#" .. g.id), color = int(g.color) or 1,
				customName = str(g.customName),
				-- "loop" (also from a save before the one-way loop) runs both ways
				kind = (g.kind == "p2p" or g.kind == "loop1") and g.kind or "loop", mode = g.mode == "tram" and "tram" or nil,
				veh = math.max(0, int(g.veh) or 0),
				built = str(g.built), lines = lines, order = ids(g.order), builtOrder = ids(g.builtOrder), put = ids(g.put),
				start = start, origin = origin, gameColor = rgb(g.gameColor), noHub = g.noHub == true or nil,
				route = weights.decode(g.route), routeBase = routeText(g.routeBase),
				routeStored = g.routeStored == true or nil, routeMark = g.routeMark == true or nil,
				tramMode = (g.tramMode == "vanilla" or g.tramMode == "bhp") and g.tramMode or nil,
				orderNo = int(g.orderNo),
				-- (wpDrop: the waypoints a version before spec 11.48 kept to
				-- take off at the next build; read and left out: a waypoint is
				-- taken off the game's line at once now)
			}
		end
	end
	-- a stop of a group that is gone falls back to no group
	for _, s in ipairs(plan.stops) do
		if s.group and not gids[s.group] then s.group = nil end
		if s.alsoIn then
			for gid in pairs(s.alsoIn) do
				if not gids[gid] then s.alsoIn[gid] = nil end
			end
			if next(s.alsoIn) == nil then s.alsoIn = nil end
		end
	end
	-- no group (the savegame's form): the window reads them at open
	if not plan.current or not gids[plan.current] then plan.current = plan.groups[1] and plan.groups[1].id or nil end
	local maxId = 0
	for id in pairs(gids) do maxId = math.max(maxId, id) end
	plan.nextGroup = math.max(plan.nextGroup, maxId + 1)
	if type(t.hub) == "table" and (t.hub.kind == "cand" and int(t.hub.id) or t.hub.kind == "stop" and str(t.hub.id)) then
		plan.hub = { kind = t.hub.kind, id = t.hub.id, busStop = int(t.hub.busStop),
			street = t.hub.kind == "cand" and t.hub.street == true or nil }
	end
	plan.hubStops = {}
	for _, r in ipairs(type(t.hubStops) == "table" and t.hubStops or {}) do
		if type(r) == "table" and int(r.station) and int(r.stop) then
			plan.hubStops[#plan.hubStops + 1] = { station = r.station, stop = r.stop }
		end
	end
	return plan
end

-- One town's plan to text and back (opts as toSaved's).
function codec.planToText(plan, opts)
	local saved = codec.toSaved(plan, opts)
	if not saved then return nil, "no plan" end
	return codec.encode(saved)
end

function codec.planFromText(text)
	local t, err = codec.decode(text)
	if t == nil then return nil, err end
	return codec.fromSaved(t)
end

return codec
