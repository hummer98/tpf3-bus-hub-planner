-- Bus Hub Planner: the names the player gave to groups, kept in the
-- savegame, per line.
--
-- The groups are not saved (the window makes them from the game's lines
-- at each open), so a group's name is kept on each of its lines: a group
-- read again takes the first name found among them. A group with no line
-- in the game yet has its name in the window only, till its build.
--
-- Its own GUI save data entry (KEY), as the groups' order (orderstore.lua):
-- the plan's key, the routes' and the order's are not touched. The entry:
-- { v = V, lines = { ["<line id>"] = "<name>" } }, string keys and string
-- values only, as the other entries.
--
-- An entry of another v is dropped unread; a row whose key is no line id
-- or whose value is no name is left out; the rows of lines the game no
-- longer has are swept at the open. When the entry could not be read, or
-- only in part, nothing is written over it (the rows not read would be
-- lost for every town).
local read = require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_read.lua"
local trace = require "hummer_bus_hub_planner::/gui/bus_hub_planner/trace.lua"

local namestore = {}

namestore.KEY = "hummer_bus_hub_planner.names"
namestore.V = "1"
-- the longest name, in characters (base's line names take as many)
namestore.MAX = 50

-- the game's save data, replaceable for the unit tests: get returns ok and
-- the entry, set ok and the error
namestore.env = {
	get = function() return pcall(function() return api.gui.game.getGuiSaveData(namestore.KEY) end) end,
	set = function(t) return pcall(function() api.gui.game.setGuiSaveData(namestore.KEY, t) end) end,
	-- a line of the game (as orderstore's): nil when the game could not be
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

local function text(n) return string.format("%d", n) end

local function isId(id) return type(id) == "number" and id >= 0 and id % 1 == 0 end

-- one UTF-8 character (the control characters are gone by then)
local UTF8 = "[\1-\127\194-\244][\128-\191]*"
-- the spaces wider than ASCII a name may be typed with: the ideographic
-- one, the no-break one
local WIDE = { "\227\128\128", "\194\160" }

local function trim(s)
	local again = true
	while again do
		again = false
		local t = s:gsub("^ +", ""):gsub(" +$", "")
		for _, w in ipairs(WIDE) do
			if t:sub(1, #w) == w then t = t:sub(#w + 1) end
			if t ~= "" and t:sub(-#w) == w then t = t:sub(1, -#w - 1) end
		end
		if t ~= s then s, again = t, true end
	end
	return s
end

-- A typed text as a name: the control characters (a new line, a tab) as
-- spaces, none at its ends, at most MAX characters (counted here too:
-- whether the field counts characters or bytes is not known). nil when
-- nothing is left. Everything else is kept as it is typed, % and {n} too.
function namestore.clean(s)
	if type(s) ~= "string" then return nil end
	s = trim((s:gsub("%c", " "):gsub("\194[\128-\159]", " ")))
	local chars = {}
	for ch in s:gmatch(UTF8) do
		if #chars == namestore.MAX then break end
		chars[#chars + 1] = ch
	end
	s = trim(table.concat(chars))
	return s ~= "" and s or nil
end

-- An empty store: lines by line id (string) -> name.
function namestore.empty()
	return { lines = {} }
end

-- The store as read from the save data entry, why when what was there
-- could not all be taken ("not a table", "version 2", "lines unread"), and
-- how many rows were left out. nil, or a value with no v nor lines
-- (getGuiSaveData's answer for a key never written), is an empty store
-- with no why.
function namestore.fromSave(data)
	local out = namestore.empty()
	if data == nil then return out, nil, 0 end
	if type(data) ~= "table" and type(data) ~= "userdata" then return out, "not a table: " .. type(data), 0 end
	local okV, v = pcall(function() return data.v end)
	if okV and v == nil then
		local okE, none = pcall(function() return data.lines == nil end)
		if okE and none then return out, nil, 0 end
	end
	if not okV then return out, "version unread: " .. tostring(v) .. " (" .. type(data) .. ")", 0 end
	if v ~= namestore.V then return out, "version " .. (v == nil and "nil (" .. type(data) .. ")" or tostring(v)), 0 end
	local dropped = 0
	local okL = pcall(function()
		local lines = data.lines
		if lines == nil then return end
		for k, s in pairs(lines) do
			local name = namestore.clean(s)
			if lineKey(k) and name then out.lines[k] = name else dropped = dropped + 1 end
		end
	end)
	return out, (not okL) and "lines unread" or nil, dropped
end

-- What setGuiSaveData(KEY, ...) gets: a copy, string keys and values only.
function namestore.toSave(nst)
	nst = type(nst) == "table" and nst or namestore.empty()
	local out = { v = namestore.V, lines = {} }
	for k, s in pairs(type(nst.lines) == "table" and nst.lines or {}) do
		local name = namestore.clean(s)
		if lineKey(k) and name then out.lines[k] = name end
	end
	return out
end

-- Takes out the rows of lines the game does not have; a row the game could
-- not be asked about is kept. Returns how many went and how many could not
-- be asked.
function namestore.sweep(nst, exists)
	local gone, unasked = {}, 0
	for k in pairs(nst.lines) do
		local ok, there = pcall(exists, tonumber(k))
		if ok and there == false then gone[#gone + 1] = k
		elseif not ok or there == nil then unasked = unasked + 1 end
	end
	for _, k in ipairs(gone) do nst.lines[k] = nil end
	return #gone, unasked
end

local function count(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

-- Reads the entry and sweeps the lines gone. Returns the store and whether
-- it may be written over (false: the save data could not be asked, or was
-- read in part only). A failure is a warn (read.log).
local function readNow()
	local ok, data = namestore.env.get()
	if not ok then
		read.log("name:read", "the saved group names not read: " .. tostring(data), "warn",
			{ what = "reading the saved group names (" .. namestore.KEY .. ")", got = tostring(data) })
		return namestore.empty(), false, 0, 0
	end
	local nst, why, dropped = namestore.fromSave(data)
	if why or dropped > 0 then
		read.log("name:form", "saved group names of another form: " .. tostring(why or (dropped .. " rows left out")), "warn",
			{ what = "reading the saved group names (" .. namestore.KEY .. ")", got = tostring(why), dropped = dropped })
	end
	if why == "lines unread" then return nst, false, 0, dropped end
	local swept, unasked = namestore.sweep(nst, namestore.env.lineExists)
	if unasked > 0 then
		read.log("name:exists", "lines of the saved group names not asked about: " .. unasked .. " kept", "warn",
			{ what = "asking whether the saved group names' lines are in the game (kept, not swept)", got = unasked })
	end
	return nst, true, swept, dropped
end

-- At the open: the store with the lines gone swept, and whether it was
-- read (false: every group shows its number, and a build leaves the rows
-- of the groups with no name alone). One info entry in the record when the
-- save had any.
function namestore.load()
	local nst, ok, swept, dropped = readNow()
	local n = count(nst.lines)
	if n + swept + dropped > 0 then
		pcall(trace.add, "name.load", { read = ok, lines = n, swept = swept, dropped = dropped }, { level = "info" })
	end
	return nst, ok
end

-- The name of a group with these lines (ids, in the group's order): the
-- first one found; nil when none has one.
function namestore.nameFor(nst, ids)
	if type(nst) ~= "table" or type(nst.lines) ~= "table" then return nil end
	for _, id in ipairs(type(ids) == "table" and ids or {}) do
		local name = isId(id) and nst.lines[text(id)] or nil
		if name then return name end
	end
	return nil
end

-- Puts the rows of these groups right: rows = { { lines = ids, name =
-- text | nil } }, each line of a group with a name gets it, and of one
-- with none loses its row (erase false: it is left as it is, for the
-- open could not read the entry and the window does not know its name).
-- The entry is read again first, and swept of the lines gone. what: for
-- the record ("name": the player named a group, "build"). Returns the
-- store as written; nil and why ("unread", "write failed") when it was not
-- read (not written over) or the write failed. With nothing to change
-- nothing is written.
function namestore.write(rows, what, erase)
	local nst, ok, swept = readNow()
	if not ok then return nil, "unread" end
	local put, gone = 0, 0
	for _, r in ipairs(type(rows) == "table" and rows or {}) do
		local name = namestore.clean(r.name)
		for _, id in ipairs(type(r.lines) == "table" and r.lines or {}) do
			if isId(id) then
				local k = text(id)
				if name and nst.lines[k] ~= name then
					nst.lines[k] = name
					put = put + 1
				elseif not name and erase ~= false and nst.lines[k] ~= nil then
					nst.lines[k] = nil
					gone = gone + 1
				end
			end
		end
	end
	if put + gone + swept == 0 then return nst end
	local okS, err = namestore.env.set(namestore.toSave(nst))
	if not okS then
		read.log("name:write", "the group names not saved: " .. tostring(err), "warn",
			{ what = "writing the group names (" .. namestore.KEY .. ", " .. tostring(what) .. ")", got = tostring(err) })
		return nil, "write failed"
	end
	pcall(trace.add, "name.store", { what = what, put = put, erased = gone, swept = swept, lines = count(nst.lines) },
		{ level = "info" })
	return nst
end

-- The store as the e2e reads it (state.nameStore): { lines = { ["<line
-- id>"] = "<name>" } }.
function namestore.view(nst)
	if type(nst) ~= "table" then return nil end
	local lines = {}
	for k, s in pairs(type(nst.lines) == "table" and nst.lines or {}) do lines[k] = s end
	return { lines = lines }
end

return namestore
