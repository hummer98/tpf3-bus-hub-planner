-- The consist picker: the consists the player saved, kept in the savegame.
-- The key has no mod's name in it: the mods that have the picker share the
-- list.
--
-- { v = V, next = the next id, list = { ["<id>"] = { name, cars } }, imported
-- = { ["<n>"] = a text taken over (import) } }: string keys only. cars is
-- lines: "0<file>" for each car in order ("1<file>": turned), "g<n>:<multiple
-- unit's file>" for each group. A car is kept by its file: its number changes
-- with the mods. A save data gives an empty table back as none, so v alone is
-- a list that was read.
--
-- Another mod may have written since: each change reads the whole again,
-- changes it and writes it, in one go. What is not understood (a row, a
-- field) is written back as it was; a later version is not touched.
local store = {}

store.KEY = "hummer_tram_consists"
store.V = 1
-- the longest name the field takes
store.NAME_MAX = 60

-- What failed (the host sets it): key, msg, level, data
store.log = function() end

-- the game's side, replaceable for the unit tests
store.env = {
	get = function() return pcall(function() return api.gui.game.getGuiSaveData(store.KEY) end) end,
	set = function(t) return pcall(function() api.gui.game.setGuiSaveData(store.KEY, t) end) end,
	-- a model's number by its file, its file by its number; nil: none
	find = function(file)
		local ok, id = pcall(function() return api.res.modelRep.find(file) end)
		return ok and type(id) == "number" and id >= 0 and id or nil
	end,
	file = function(id)
		local ok, name = pcall(function() return api.res.modelRep.getName(id) end)
		return ok and type(name) == "string" and name ~= "" and name or nil
	end,
}

local function goodFile(s)
	return type(s) == "string" and s ~= "" and not s:find("[\n\r]")
end

-- { files, reversed, groups, mu } as its text, nil when it is none
local function encode(e)
	if type(e.files) ~= "table" or #e.files == 0 then return nil end
	local out = {}
	for i, f in ipairs(e.files) do
		if not goodFile(f) then return nil end
		out[i] = (type(e.reversed) == "table" and e.reversed[i] == true and "1" or "0") .. f
	end
	for i, n in ipairs(e.groups or {}) do
		local mu = type(e.mu) == "table" and e.mu[i] or nil
		out[#out + 1] = string.format("g%d:%s", n, goodFile(mu) and mu or "")
	end
	return table.concat(out, "\n")
end

local function decode(s)
	if type(s) ~= "string" or s == "" then return nil end
	local e = { files = {}, reversed = {} }
	for line in (s .. "\n"):gmatch("([^\n]*)\n") do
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
	return #e.files > 0 and e or nil
end

-- A copy as plain tables (what the game hands over may be its own kind)
local function plain(t)
	local out = {}
	for k, v in pairs(t) do
		if type(v) == "table" or type(v) == "userdata" then out[k] = plain(v) else out[k] = v end
	end
	return out
end

-- The save data as plain tables, and why not: "unread", "version" (a later
-- one). A key never written is an empty list.
local function readNow()
	local ok, data = store.env.get()
	local why, t = nil, nil
	if not ok then
		why = tostring(data)
	elseif data ~= nil then
		local okP, res = pcall(function()
			if type(data) ~= "table" and type(data) ~= "userdata" then error("a " .. type(data), 0) end
			-- (a key never written gives something with no fields)
			if data.v == nil and data.list == nil then return nil end
			return { v = data.v, next = data.next, list = plain(data.list or {}), imported = plain(data.imported or {}) }
		end)
		if okP then t = res else why = tostring(res) end
	end
	if t and type(t.v) == "number" and t.v > store.V then
		store.log("picker:version", "the saved consists are a later version's, not read: " .. tostring(t.v), "warn",
			{ what = "reading " .. store.KEY, got = tostring(t.v) })
		return nil, "version"
	end
	if t and t.v ~= store.V then why = "version " .. tostring(t.v) end
	if why then
		store.log("picker:read", "the saved consists not read: " .. why, "warn", { what = "reading " .. store.KEY, got = why })
		return nil, "unread"
	end
	return t or { v = store.V, next = 1, list = {}, imported = {} }
end

local function idOf(k) return type(k) == "string" and tonumber(k:match("^%d+$")) or nil end

local function write(t)
	local ok, err = store.env.set(t)
	if ok then return true end
	store.log("picker:write", "the consists not saved: " .. tostring(err), "warn", { what = "writing " .. store.KEY, got = tostring(err) })
	return false
end

local function entryOf(row)
	local e = type(row) == "table" and type(row.name) == "string" and row.name ~= "" and decode(row.cars) or nil
	if not e then return nil end
	e.name, e.models = row.name, {}
	for i, f in ipairs(e.files) do
		local id = store.env.find(f)
		if id == nil then
			e.models, e.missing = nil, true
			break
		end
		e.models[i] = id
	end
	return e
end

local function takeNext(t)
	local n = type(t.next) == "number" and t.next or 1
	for k in pairs(t.list) do n = math.max(n, (idOf(k) or 0) + 1) end
	t.next = n + 1
	return string.format("%d", n)
end

-- The saved consists, the newest first: { list = { { id, name, files,
-- reversed, groups, mu, models, or missing = true: the game has not all its
-- cars now } }, read, why (readNow's): nothing can be written then }.
function store.load()
	local t, why = readNow()
	if not t then return { list = {}, read = false, why = why } end
	local out, dropped = {}, 0
	for k, row in pairs(t.list) do
		local n, e = idOf(k), entryOf(row)
		if n and e then
			e.id, e.n = k, n
			out[#out + 1] = e
		else
			dropped = dropped + 1
		end
	end
	table.sort(out, function(a, b) return a.n > b.n end)
	if dropped > 0 then
		store.log("picker:rows", "saved consists of another form left out: " .. dropped, "warn", { what = "reading " .. store.KEY, dropped = dropped })
	end
	return { list = out, read = true }
end

-- Keeps a content (calc.lua's) under a name: over the one of id, or as a new
-- one. Returns its id; nil and why: readNow's, "car" (a car's file is not
-- known), "write".
function store.save(name, content, id)
	local t, why = readNow()
	if not t then return nil, why end
	local e = { files = {}, reversed = content.reversed, groups = content.groups, mu = content.mu }
	for i, m in ipairs(content.models) do
		e.files[i] = store.env.file(m)
		if e.files[i] == nil then return nil, "car" end
	end
	local cars = encode(e)
	if not cars then return nil, "car" end
	id = id or takeNext(t)
	t.list[id] = { name = (tostring(name):gsub("[\n\r]+", " ")), cars = cars }
	if not write(t) then return nil, "write" end
	return id
end

-- Returns whether it went, and why not.
function store.remove(id)
	local t, why = readNow()
	if not t then return false, why end
	if t.list[id] == nil then return false, "gone" end
	t.list[id] = nil
	if not write(t) then return false, "write" end
	return true
end

-- Consists the host kept another way before, taken over once: rows, the
-- oldest first, each { text (what it was kept as), name, files, reversed,
-- groups, mu }. The text is remembered, so one the player removed here does
-- not come back while it stays there. Returns how many were taken.
function store.import(rows)
	if type(rows) ~= "table" or #rows == 0 then return 0 end
	local t = readNow()
	if not t then return 0 end
	local seen, last, n = {}, 0, 0
	for k, text in pairs(t.imported) do
		seen[text] = true
		last = math.max(last, idOf(k) or 0)
	end
	for _, r in ipairs(rows) do
		local cars = not seen[r.text] and encode(r) or nil
		if cars then
			seen[r.text] = true
			n = n + 1
			t.imported[string.format("%d", last + n)] = r.text
			t.list[takeNext(t)] = { name = r.name, cars = cars }
		end
	end
	if n == 0 or not write(t) then return 0 end
	return n
end

return store
