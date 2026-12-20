-- Bus Hub Planner: the order of the groups kept in the savegame, per line.
--
-- The groups are not saved (the window makes them from the game's lines
-- at each open), and the line ids do not tell the order they were made in,
-- so each line keeps a number: the lines of a group the planner built get
-- the next one when the group is first built, a line the planner finds
-- without one (made in the Line Manager, or before the numbers were kept)
-- gets the next one when the window first reads it. A group is placed by
-- the lowest number among its lines (linegroups.read's order), so the
-- groups keep the order they were made in across saves; a group gone
-- leaves its number unused and the ones after it move up on the screen.
--
-- Its own GUI save data entry (KEY), as the routes' (routestore.lua): the
-- plan's key and the routes' key are not touched. The entry: { v = V,
-- next = "<n>", lines = { ["<line id>"] = "<n>" } }, string keys and
-- string values only, as the other entries. next only grows, so a number
-- is never given twice.
--
-- An entry of another v is dropped unread; a row whose key is no line id
-- or whose value is no number is left out; the rows of lines the game no
-- longer has are swept at the open. When the entry could not be read, or
-- only in part, nothing is written over it (the rows not read would be
-- lost for every town).
local read = require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_read.lua"
local trace = require "hummer_bus_hub_planner::/gui/bus_hub_planner/trace.lua"

local orderstore = {}

orderstore.KEY = "hummer_bus_hub_planner.order"
orderstore.V = "1"

-- the game's save data, replaceable for the unit tests: get returns ok and
-- the entry, set ok and the error
orderstore.env = {
	get = function() return pcall(function() return api.gui.game.getGuiSaveData(orderstore.KEY) end) end,
	set = function(t) return pcall(function() api.gui.game.setGuiSaveData(orderstore.KEY, t) end) end,
	-- a line of the game (as routestore's): nil when the game could not be
	-- asked, so the row is kept rather than swept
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

-- a whole number from 1 written as digits, or nil
local function number(s)
	if type(s) ~= "string" or not s:match("^%d+$") then return nil end
	local n = tonumber(s)
	if not n or n < 1 then return nil end
	return n
end

local function text(n) return string.format("%d", n) end

local function isId(id) return type(id) == "number" and id >= 0 and id % 1 == 0 end

-- An empty store: lines by line id (string) -> number, next the number the
-- next group gets.
function orderstore.empty()
	return { lines = {}, nextNo = 1 }
end

-- next is never at or below a number given, even when the saved next was
-- lost or damaged
local function fixNext(ost)
	local top = 0
	for _, n in pairs(ost.lines) do
		if n > top then top = n end
	end
	if type(ost.nextNo) ~= "number" or ost.nextNo <= top then ost.nextNo = top + 1 end
end

-- The store as read from the save data entry, why when what was there
-- could not all be taken ("not a table", "version 2", "lines unread"), and
-- how many rows were left out. nil, or a value with no v, next nor lines
-- (getGuiSaveData's answer for a key never written), is an empty store
-- with no why.
function orderstore.fromSave(data)
	local out = orderstore.empty()
	if data == nil then return out, nil, 0 end
	if type(data) ~= "table" and type(data) ~= "userdata" then return out, "not a table: " .. type(data), 0 end
	local okV, v = pcall(function() return data.v end)
	if okV and v == nil then
		local okE, none = pcall(function() return data.lines == nil and data.next == nil end)
		if okE and none then return out, nil, 0 end
	end
	if not okV then return out, "version unread: " .. tostring(v) .. " (" .. type(data) .. ")", 0 end
	if v ~= orderstore.V then return out, "version " .. (v == nil and "nil (" .. type(data) .. ")" or tostring(v)), 0 end
	local dropped = 0
	local okL = pcall(function()
		local lines = data.lines
		if lines == nil then return end
		for k, s in pairs(lines) do
			local n = number(s)
			if lineKey(k) and n then out.lines[k] = n else dropped = dropped + 1 end
		end
	end)
	local okN, nx = pcall(function() return data.next end)
	out.nextNo = okN and number(nx) or nil
	if not okN or (nx ~= nil and out.nextNo == nil) then dropped = dropped + 1 end
	fixNext(out)
	return out, (not okL) and "lines unread" or nil, dropped
end

-- What setGuiSaveData(KEY, ...) gets: a copy, string keys and values only.
function orderstore.toSave(ost)
	ost = type(ost) == "table" and ost or orderstore.empty()
	local out = { v = orderstore.V, lines = {} }
	local top = 0
	for k, n in pairs(type(ost.lines) == "table" and ost.lines or {}) do
		if lineKey(k) and type(n) == "number" and n >= 1 and n % 1 == 0 then
			out.lines[k] = text(n)
			if n > top then top = n end
		end
	end
	local nx = type(ost.nextNo) == "number" and ost.nextNo % 1 == 0 and ost.nextNo > top and ost.nextNo or top + 1
	out.next = text(nx)
	return out
end

-- Takes out the rows of lines the game does not have; a row the game could
-- not be asked about is kept. Returns how many went and how many could not
-- be asked.
function orderstore.sweep(ost, exists)
	local gone, unasked = {}, 0
	for k in pairs(ost.lines) do
		local ok, there = pcall(exists, tonumber(k))
		if ok and there == false then gone[#gone + 1] = k
		elseif not ok or there == nil then unasked = unasked + 1 end
	end
	for _, k in ipairs(gone) do ost.lines[k] = nil end
	return #gone, unasked
end

local function count(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

-- Reads the entry and sweeps the lines gone. before(ost), when given, sees
-- the rows read before the sweep (a line a build removed still has its
-- number there). Returns the store and whether it may be written over
-- (false: the save data could not be asked, or was read in part only). A
-- failure is a warn (read.log).
local function readNow(before)
	local ok, data = orderstore.env.get()
	if not ok then
		read.log("order:read", "the saved group order not read: " .. tostring(data), "warn",
			{ what = "reading the saved group order (" .. orderstore.KEY .. ")", got = tostring(data) })
		return orderstore.empty(), false, 0, 0
	end
	local ost, why, dropped = orderstore.fromSave(data)
	if why or dropped > 0 then
		read.log("order:form", "saved group order of another form: " .. tostring(why or (dropped .. " rows left out")), "warn",
			{ what = "reading the saved group order (" .. orderstore.KEY .. ")", got = tostring(why), dropped = dropped })
	end
	if why == "lines unread" then return ost, false, 0, dropped end
	if before then before(ost) end
	local swept, unasked = orderstore.sweep(ost, orderstore.env.lineExists)
	if unasked > 0 then
		read.log("order:exists", "lines of the saved group order not asked about: " .. unasked .. " kept", "warn",
			{ what = "asking whether the saved group order's lines are in the game (kept, not swept)", got = unasked })
	end
	return ost, true, swept, dropped
end

-- At the open: the store with the lines gone swept, and whether it may be
-- written (false: not read, the groups keep the order of their line ids).
-- One info entry in the record when the save had any.
function orderstore.load()
	local ost, ok, swept, dropped = readNow()
	local n = count(ost.lines)
	if n + swept + dropped > 0 then
		pcall(trace.add, "order.load", { read = ok, lines = n, swept = swept, dropped = dropped, nextNo = ost.nextNo },
			{ level = "info" })
	end
	return ost, ok
end

-- The number of a line (a line id), nil when it has none.
function orderstore.lineNo(ost, id)
	if type(ost) ~= "table" or type(ost.lines) ~= "table" or not isId(id) then return nil end
	return ost.lines[text(id)]
end

-- The groups as read (linegroups.read's, in its order: those with a number
-- first, then the others by their line ids), each given a number: a group
-- with none takes the next one, in that order, and each of its lines with
-- none takes the group's (a line of the Line Manager read into a group of
-- the planner's keeps its place with it). Sets g.orderNo. Returns how many
-- lines were given a number (0: nothing to write).
function orderstore.assign(ost, groups)
	local put = 0
	for _, g in ipairs(type(groups) == "table" and groups or {}) do
		if type(g) == "table" then
			if type(g.orderNo) ~= "number" then
				g.orderNo = ost.nextNo
				ost.nextNo = ost.nextNo + 1
			end
			for _, id in ipairs(type(g.lines) == "table" and g.lines or {}) do
				if isId(id) and ost.lines[text(id)] == nil then
					ost.lines[text(id)] = g.orderNo
					put = put + 1
				end
			end
		end
	end
	return put
end

local function setNow(ost, what)
	local okS, err = orderstore.env.set(orderstore.toSave(ost))
	if not okS then
		read.log("order:write", "the group order not saved: " .. tostring(err), "warn",
			{ what = "writing the group order (" .. orderstore.KEY .. ", " .. tostring(what) .. ")", got = tostring(err) })
		return false
	end
	return true
end

-- The open's write: the numbers assign gave, written at once (only this
-- key: the plan's key is written by its own changes). Returns whether it
-- was written.
function orderstore.save(ost, put)
	if not setNow(ost, "open") then return false end
	pcall(trace.add, "order.store", { what = "open", put = put, lines = count(ost.lines), nextNo = ost.nextNo },
		{ level = "info" })
	return true
end

-- The open's numbers (assign) and their write (save). When the write
-- fails, the numbers this open gave are taken back from the store and the
-- groups too: kept only in the window, a later build would read the save
-- again without them and give one of them a second time. The groups then
-- keep the order of before (those with no number by their line ids) and
-- the next open gives the numbers again. Returns how many lines were
-- given a number and whether they were written (nil: nothing to write).
function orderstore.assignSaved(ost, groups)
	local lines, nextNo, nos = {}, ost.nextNo, {}
	for k, n in pairs(ost.lines) do lines[k] = n end
	for i, g in ipairs(type(groups) == "table" and groups or {}) do
		if type(g) == "table" then nos[i] = { g = g, no = g.orderNo } end
	end
	local put = orderstore.assign(ost, groups)
	if put == 0 then return 0, nil end
	if orderstore.save(ost, put) then return put, true end
	ost.lines, ost.nextNo = lines, nextNo
	for _, x in pairs(nos) do x.g.orderNo = x.no end
	return put, false
end

-- After a build (made: game_build's result.made, { {group, lines} } in the
-- order the groups were built): a group with a number (groupNo(gid), the
-- one it has had since the open or its first build) gives it to each of its
-- lines, the new ones too. A group of the open with none takes the lowest
-- number the entry, read again, has for the lines it had at the open
-- (groupLines(gid): the open could not read the entry, its place is
-- there), else the next; a group made since the open takes the next (the
-- ids of the lines it made may be those of lines the build removed, whose
-- numbers are another group's). known: the groups of the open with no
-- number, { {group, lines} } in the window's order (the open's write
-- failed or the entry was not read): they take theirs first, so a group
-- made now goes behind them as on the screen. The entry is swept of the
-- lines gone after the look. Returns the store as written and the numbers
-- by group id; nil and why ("unread", "write failed") when it was not read
-- (not written over) or the write failed.
function orderstore.write(made, groupNo, groupLines, known)
	if type(made) ~= "table" or #made == 0 then return nil end
	known = type(known) == "table" and known or {}
	local function numbered(gid)
		return type(groupNo and groupNo(gid) or nil) == "number"
	end
	-- the lowest number the entry has for each group of the open with
	-- none, before the sweep takes the rows of the lines the build removed
	local saved = {}
	local ost, ok = readNow(function(o)
		local function lookUp(gid)
			if gid == nil or saved[gid] ~= nil or numbered(gid) then return end
			local low = nil
			local okL, ids = true, nil
			if groupLines then okL, ids = pcall(groupLines, gid) end
			for _, id in ipairs(okL and type(ids) == "table" and ids or {}) do
				local n = isId(id) and o.lines[text(id)] or nil
				if n and (low == nil or n < low) then low = n end
			end
			saved[gid] = low or false
		end
		for _, k in ipairs(known) do
			if type(k) == "table" then lookUp(k.group) end
		end
		for _, d in ipairs(made) do
			if type(d) == "table" then lookUp(d.group) end
		end
	end)
	if not ok then return nil, "unread" end
	local given, put = {}, 0
	local function numberOf(gid)
		local n = given[gid] or (groupNo and groupNo(gid)) or saved[gid] or nil
		if type(n) ~= "number" then
			n = ost.nextNo
			ost.nextNo = ost.nextNo + 1
		end
		given[gid] = n
		return n
	end
	local function putLines(ids, n)
		for _, id in ipairs(type(ids) == "table" and ids or {}) do
			if isId(id) then
				ost.lines[text(id)] = n
				put = put + 1
			end
		end
	end
	-- a group the build made lines for writes those below (its lines of
	-- the open may be gone)
	local built = {}
	for _, d in ipairs(made) do
		if type(d) == "table" and d.group ~= nil then built[d.group] = true end
	end
	for _, k in ipairs(known) do
		if type(k) == "table" and k.group ~= nil and not numbered(k.group) then
			local n = numberOf(k.group)
			if not built[k.group] then putLines(k.lines, n) end
		end
	end
	for _, d in ipairs(made) do
		if type(d) == "table" and d.group ~= nil then putLines(d.lines, numberOf(d.group)) end
	end
	fixNext(ost)
	if not setNow(ost, "build") then return nil, "write failed" end
	pcall(trace.add, "order.store", { what = "build", put = put, lines = count(ost.lines), nextNo = ost.nextNo },
		{ level = "info" })
	return ost, given
end

-- The store as the e2e reads it (state.orderStore): { lines = { ["<line
-- id>"] = n }, next }.
function orderstore.view(ost)
	if type(ost) ~= "table" then return nil end
	local lines = {}
	for k, n in pairs(type(ost.lines) == "table" and ost.lines or {}) do lines[k] = n end
	return { lines = lines, next = ost.nextNo }
end

return orderstore
