-- Bus Hub Planner: whether the game's lines changed since the window read
-- them (spec 11.82).
--
-- The groups are made from the game's lines at the open only
-- (model.readGroups). A stop added in the line manager, or a line made or
-- deleted there while the planner is open, left the groups as they were
-- until the window was closed and opened again. This tells when to read
-- them again; the reading is model.reread's.
--
-- A line's form is its stops (the station groups in the line's order) and
-- its kind: what runs on it (present.lineMode by its vehicles' carriers) or
-- "empty" with no vehicle, whose kind is a guess of the open's
-- (model.emptyMode) until a vehicle says it. Its platforms, waypoints, name,
-- colour and number of vehicles are no part of it: model.refreshLive shows
-- those as they are.
--
-- The base (what the forms are set against) is what the groups were made
-- from (snap.lines), never a read of the game made later for it: a change
-- made between the two would be lost.
--
-- Pure Lua; the game through env (linewatch.read), so the tests drive it.
local present = require "hummer_bus_hub_planner::/gui/bus_hub_planner/present.lua"

local linewatch = {}

-- the reads after the planner's own purchase, sale or move in which the
-- line's kind is taken as it is: a vehicle may be on its line only some
-- frames after the game's answer
linewatch.OWN_READS = 3
-- the reads a line whose delete was sent may still be there; one there after
-- them was not deleted, whatever the game answered
linewatch.GONE_READS = 15
-- the reads a line told to be no passenger line is not asked again, and
-- those the carriers of a line's vehicles are kept while the same vehicles
-- run on it (a vehicle replaced may keep its id [推測])
linewatch.CARGO_READS = 5
linewatch.KIND_READS = 5

local function seqKey(groups)
	local out = {}
	for i, g in ipairs(type(groups) == "table" and groups or {}) do out[i] = tostring(g) end
	return table.concat(out, ">")
end
linewatch.seqKey = seqKey

local function copyList(list)
	local out = {}
	for i, x in ipairs(type(list) == "table" and list or {}) do out[i] = x end
	return out
end

-- What runs on a line by its vehicles' carriers (veh = { bus, tram, other }):
-- "empty", "bus", "tram" or "other". An empty line's stops are not asked
-- what they take, as the open does: another platform would change that.
function linewatch.kindOf(veh)
	veh = type(veh) == "table" and veh or {}
	local n = (present.num(veh.bus) or 0) + (present.num(veh.tram) or 0) + (present.num(veh.other) or 0)
	if n <= 0 then return "empty" end
	return present.lineMode(veh) or "other"
end

-- A watch on lines, read.lines' table (every passenger line of the player,
-- the other towns' too). Fields the window reads: changed (the ids of the
-- lines that differ, sorted), key (their forms in one text, "" for none),
-- ready (the same key at two reads one after the other), shown (it was
-- ready, and something differs still), reads, unread.
function linewatch.new(lines)
	local W = { base = {}, late = {}, asked = {}, own = {}, gone = {}, cargo = {}, kinds = {}, verdict = {},
		changed = {}, key = "", lastKey = nil, ready = false, shown = false, reads = 0, unread = 0 }
	for line, info in pairs(type(lines) == "table" and lines or {}) do
		if type(info) == "table" and type(info.groups) == "table" then
			W.base[line] = { groups = copyList(info.groups), key = seqKey(info.groups), kind = linewatch.kindOf(info.veh) }
		end
	end
	return W
end

-- The watch in use now: an answer of the game may come to the model the
-- window had before it read the lines again, whose watch went to the new
-- one (linewatch.follow), so what the planner did is not taken for a change.
function linewatch.live(W)
	local n = 0
	while type(W) == "table" and type(W.next) == "table" and n < 1000 do W, n = W.next, n + 1 end
	return W
end

-- to takes over from the watch from: what the planner did last to the
-- vehicles stays its own.
function linewatch.follow(from, to)
	for line, n in pairs(from.own) do to.own[line] = n end
	from.next = to
end

------------------------------------------------------------------------
-- what the planner itself writes
------------------------------------------------------------------------

-- The planner made the line (made) or wrote its stops: from now on it is
-- set against the stops sent, not against a later read, which may have a
-- change of the player's in it already. The other lines' changes stay.
function linewatch.sent(W, line, groups, made)
	W = linewatch.live(W)
	if type(W) ~= "table" or line == nil or type(groups) ~= "table" then return end
	local was = W.base[line]
	W.base[line] = { groups = copyList(groups), key = seqKey(groups), kind = (not made and was and was.kind) or "empty" }
	W.gone[line] = nil
	if made or not was then W.own[line] = linewatch.OWN_READS end
end

-- The planner asked the game to delete the line: it may be there for some
-- reads more, which is no change.
function linewatch.sentGone(W, line)
	W = linewatch.live(W)
	if type(W) ~= "table" or line == nil then return end
	W.gone[line] = linewatch.GONE_READS
end

-- The game refused to: the line stays, and is set against the base again.
function linewatch.goneRefused(W, line)
	W = linewatch.live(W)
	if type(W) == "table" and line ~= nil then W.gone[line] = nil end
end

-- The planner bought, sold, replaced or moved a vehicle of the line: only
-- its kind is taken from the next reads. Its stops are not: a change of them
-- the player made before would be lost.
function linewatch.ownVehicles(W, line)
	W = linewatch.live(W)
	if type(W) == "table" and line ~= nil then W.own[line] = linewatch.OWN_READS end
end

------------------------------------------------------------------------
-- the read
------------------------------------------------------------------------

local function touches(groups, known)
	for _, g in ipairs(groups or {}) do
		if known(g) then return true end
	end
	return false
end

-- The line's kind now; raises when its vehicles cannot be read.
local function kindNow(W, env, line, fresh)
	local ids = env.vehicles(line)
	if #ids == 0 then
		W.kinds[line] = nil
		return "empty"
	end
	local key = table.concat(ids, ",")
	local c = W.kinds[line]
	if c and c.key == key and c.left > 0 and not fresh then
		c.left = c.left - 1
		return c.kind
	end
	local veh = { bus = 0, tram = 0, other = 0 }
	for _, v in ipairs(ids) do
		local by = env.carrier(v)
		veh[by] = (veh[by] or 0) + 1
	end
	-- (the first time fewer reads for some lines than for others, so not
	-- every line's vehicles are read again at the same read)
	local left = linewatch.KIND_READS
	if not c and type(line) == "number" then left = line % (linewatch.KIND_READS + 1) end
	W.kinds[line] = { key = key, kind = linewatch.kindOf(veh), left = left }
	return W.kinds[line].kind
end

-- Whether read.lines would list the line now (a passenger line with a stop
-- whose place is read). "No" is kept for some reads: a goods line that
-- stops in the town differs from the base at every read.
local function listed(W, env, line, form)
	local c = W.cargo[line]
	if c and c.form == form and c.left > 0 then
		c.left = c.left - 1
		return false
	end
	W.cargo[line] = nil
	if env.listed(line) then return true end
	W.cargo[line] = { form = form, left = linewatch.CARGO_READS }
	return false
end

-- The town's own stops as they are now (env.townGroups), read when a new or
-- changed line stops at none known: they may have been built since the
-- open. Once a read of the lines at most, and once for the same line with
-- the same stops.
local function townNow(W, env, T)
	if T.read == nil then
		local ok, set = pcall(env.townGroups)
		T.read = ok and type(set) == "table" and set or false
		if not T.read then T.why = tostring(set) end
	end
	return T.read
end

-- How line l differs from its base: nil (it does not, or is none of the
-- town's), or its form as a text. Raises when it could not be read.
-- groups: its stops now, nil when it is gone.
local function judge(W, env, T, l, groups)
	local b = W.base[l]
	if groups == nil then
		if W.gone[l] then
			W.gone[l], W.base[l] = nil, nil
			return nil
		end
		if b and (env.inGroup(l) or touches(b.groups, T.known)) then return "-" end
		return nil
	end
	-- (its delete sent by the planner, the game not there yet)
	if W.gone[l] then
		W.gone[l] = W.gone[l] > 1 and W.gone[l] - 1 or nil
		return nil
	end
	local key = seqKey(groups)
	local mine = env.inGroup(l) or touches(groups, T.known) or (b ~= nil and touches(b.groups, T.known))
	if not mine then
		if (b and b.key == key) or W.asked[l] == key then return nil end
		local set = townNow(W, env, T)
		if not set then error("the town's stops: " .. tostring(T.why), 0) end
		W.asked[l] = key
		for _, g in ipairs(groups) do
			if set[g] then W.late[g], mine = true, true end
		end
		if not mine then return nil end
	end
	local own = W.own[l]
	local kind = kindNow(W, env, l, own ~= nil)
	if own and b then
		b.kind = kind
		W.own[l] = own > 1 and own - 1 or nil
	end
	if b and b.key == key and b.kind == kind then return nil end
	local form = key .. "/" .. kind
	if b == nil or b.key ~= key or (b.kind == "empty") ~= (kind == "empty") then
		if not listed(W, env, l, form) then
			-- (a line of the plan's that carries goods only by now leaves
			-- the plan; one that never was in it is no change)
			return b and ("x" .. form) or nil
		end
	end
	return form
end

-- One read of the game's lines. env:
--   lines()       the player's line ids; raises when not read
--   stops(line)   its station groups in order, nil when it is gone; raises
--   vehicles(line) its vehicle ids; raises
--   carrier(v)    "bus", "tram" or "other"
--   listed(line)  whether read.lines would have it
--   townGroups()  { [station group] = true } of the town now, or nil and why
--   known(sg)     whether the station group is the town's or the plan's
--   inGroup(line) whether a group of the plan has the line
-- Returns whether the lines were read; false and why when not: nothing is
-- set against the base then (a list not read is not a list of no lines). A
-- line that could not be read alone counts as at the read before; the
-- first one's error is the second answer (true, why).
function linewatch.read(W, env)
	local ok, list = pcall(env.lines)
	if not ok or type(list) ~= "table" then
		W.unread, W.ready = W.unread + 1, false
		return false, ok and ("the lines are " .. type(list)) or tostring(list)
	end
	W.reads = W.reads + 1
	local T = { known = function(g) return W.late[g] == true or env.known(g) == true end }
	local parts, here, changed, verdict, failed = {}, {}, {}, {}, nil
	local function one(l, there)
		local okJ, form = pcall(function() return judge(W, env, T, l, there and env.stops(l) or nil) end)
		if not okJ then
			failed = failed or ("line " .. tostring(l) .. ": " .. tostring(form))
			form = W.verdict[l]
		end
		verdict[l] = form
		if form then
			changed[#changed + 1] = l
			parts[#parts + 1] = tostring(l) .. "=" .. form
		end
	end
	for _, l in ipairs(list) do
		here[l] = true
		one(l, true)
	end
	local away = {}
	for l in pairs(W.base) do
		if not here[l] then away[#away + 1] = l end
	end
	for _, l in ipairs(away) do one(l, false) end
	for l in pairs(W.gone) do
		if not here[l] then W.gone[l] = nil end
	end
	table.sort(changed, function(a, b) return tostring(a) < tostring(b) end)
	table.sort(parts)
	W.verdict, W.changed = verdict, changed
	W.key = table.concat(parts, ";")
	W.ready = W.key ~= "" and W.key == W.lastKey
	W.shown = W.key ~= "" and (W.ready or W.shown)
	W.lastKey = W.key
	-- (back as the base: the next change is a new one)
	if W.key == "" then W.doneKey, W.failedKey = nil, nil end
	return true, failed
end

-- Whether the lines are to be read again by themselves: the change is the
-- same at two reads, and is not the one the window was read again for (it
-- would be read again for ever) nor the one whose reading failed.
function linewatch.due(W)
	return W.ready and W.key ~= W.doneKey and W.key ~= W.failedKey
end

return linewatch
