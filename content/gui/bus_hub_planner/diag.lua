-- Bus Hub Planner: what the e2e reads when the UI reloads before any log
-- line comes out (BHP-1), and the failures of the player's own game (the
-- logging policy, D-20261209-14: a failure is kept in the save data, as a
-- failed recipe takes the Lua state and its record with it). Two lists,
-- kept in this Lua state and written to the GUI save data (DIAG_KEY) from
-- the main thread:
--   errors: the failures: what guard.lua caught (level "error": where, the
--           error's first line, the traceback) and what read.log was told
--           failed and went on (level "warn": its key as where, its text,
--           detail = the values it named), the newest ERRORS_KEPT, one
--           entry per place and text with a count;
--   marks:  the steps of opening the window that were passed (prepare,
--           the window pushed, each recipe body's start and end), only
--           while a test runs (e2e_proto.ACTIVE), the newest MARKS_KEPT.
-- The remote probe's errors command reads them (content/remote_probe_ext.lua).
-- Besides, logs: how many lines guard.lua printed and for which errors, so
-- that its MAX_LOGS holds past a UI reload too (a reload starts a new Lua
-- state, and the count kept in guard.lua alone went back to 0).
--
-- When it is written (the user's choice A, 2026-12-09: on a failure and at
-- the end of a build only, the newest 50): with no remote probe (the player's
-- game) only when a new failure came (the next poll of the bridge, a
-- quarter second) and at the end of a build (flush("build")); never for a
-- repeat or a mark alone, so a failure in every frame writes once. With
-- the remote probe as before (the marks, the repeats every REPEAT_GAP).
--
-- Why not print alone: a failed react step reloads the UI, and no [BHP]
-- line reached stdout.txt in two e2e runs (BUG.md BHP-1); whether print
-- from the react state reaches the log at all is not known.
--
-- Pure Lua; no game calls here. mark() and error() may run in a recipe
-- body (a worker thread, where api.gui crashes the game: remote probe
-- KNOWN_BEHAVIOR.md), so they only touch the lists and os.time. flush()
-- calls env.setData and runs only on the main thread (the bridge's poll, a
-- join, ui.open). What a failed step recorded in a body is lost when the
-- step takes the Lua state with it; the marks written before (ui.open)
-- show how far it came.
local diag = {}

diag.KEY = "hummer_bus_hub_planner.e2e.diag"
diag.VERSION = 1
diag.ERRORS_KEPT = 50       -- failures (errors and warns), the user's 50
diag.MARKS_KEPT = 40
diag.BOOTS_KEPT = 5
diag.TEXT_MAX = 300          -- characters of an error's first line or a mark's detail
diag.TRACE_MAX = 2000        -- characters of a traceback
diag.REPEAT_GAP = 2          -- seconds (os.time) between two writes for repeats only (counts, the last mark)
diag.LOG_KEYS = 30           -- guard's printed errors kept (guard.MAX_LOGS)
-- guard's count is forgotten when the last write is older than this
-- (os.time), or when the application's clock went back (another run of
-- the game, which loaded a save that holds it)
diag.LOGS_FORGET = 3600

-- the game, replaceable for the unit tests (set by e2e_bridge)
diag.env = {
	getData = function() return nil end,
	setData = function() return false, "no game" end,
	wallTime = function()
		local ok, t = pcall(function() return os.time() end)
		return ok and t or nil
	end,
	appTime = function()
		local ok, t = pcall(function() return api.util.getApplicationTime() end)
		if ok and type(t) == "number" then return t end
		return nil
	end,
}

local function newBoot()
	local addr = tostring({}):match("0x%x+") or tostring(math.random(1, 1e9))
	return tostring(diag.env.wallTime() or 0) .. "-" .. addr
end

local S

-- A fresh state: as after the UI reloaded.
function diag.reset()
	-- fresh: a new entry (written on the next flush); dirty: only counts or
	-- the last mark moved (written at most every REPEAT_GAP seconds)
	-- failed: a new failure came since the last write (written with no
	-- remote probe too); logs: guard's printed lines ({ count, keys })
	S = { errors = {}, marks = {}, boots = nil, n = 0, dirty = false, fresh = false, failed = false, loaded = false,
		lastWrite = nil, active = false, probe = false, context = nil, boot = newBoot(),
		logs = { count = 0, keys = {} } }
end
diag.reset()

local function clip(s, max)
	s = tostring(s == nil and "" or s)
	if #s > max then s = s:sub(1, max - 3) .. "..." end
	return s
end

local function firstLine(s)
	return (tostring(s):match("^[^\n]*") or "")
end

function diag.boot() return S.boot end

-- Set by the bridge's poll (main thread): whether a test runs now (marks
-- are recorded) and whether the remote probe ever sent a request in this
-- game (the lists are written at all).
function diag.setActive(active, probe)
	S.active = active == true
	S.probe = probe == true
end

function diag.isActive() return S.active end

-- What the marks are about (the open request, the parts), as one short text.
function diag.setContext(text)
	S.context = text ~= nil and clip(text, 80) or nil
end

local function keepNewest(list, max)
	while #list > max do table.remove(list, 1) end
end

-- data as one short text, "k=v k=v", the keys sorted (a table one level
-- deep; the save data keeps plain values only)
local function detailOf(data)
	if type(data) ~= "table" then return nil end
	local keys = {}
	for k in pairs(data) do keys[#keys + 1] = tostring(k) end
	table.sort(keys)
	local parts = {}
	for _, k in ipairs(keys) do
		local v = data[k]
		if v == nil then v = data[tonumber(k)] end
		if type(v) == "table" and v[1] == nil and next(v) ~= nil then
			-- a map (counts by reason): k:v, the keys sorted
			local ks = {}
			for kk in pairs(v) do ks[#ks + 1] = tostring(kk) end
			table.sort(ks)
			local items = {}
			for i, kk in ipairs(ks) do
				if i > 10 then
					items[#items + 1] = "..."
					break
				end
				local x = v[kk]
				if x == nil then x = v[tonumber(kk)] end
				items[#items + 1] = kk .. ":" .. (type(x) == "table" and "{...}" or tostring(x))
			end
			v = "{" .. table.concat(items, ",") .. "}"
		elseif type(v) == "table" then
			local items = {}
			for i, x in ipairs(v) do
				if i > 10 then
					items[#items + 1] = "..."
					break
				end
				items[#items + 1] = type(x) == "table" and "{...}" or tostring(x)
			end
			v = "[" .. table.concat(items, ",") .. "]"
		end
		parts[#parts + 1] = k .. "=" .. tostring(v)
	end
	if #parts == 0 then return nil end
	return clip(table.concat(parts, " "), diag.TEXT_MAX)
end
diag.detailOf = detailOf

local function record(level, where, msg, data)
	local text = clip(firstLine(msg), diag.TEXT_MAX)
	local key = tostring(where) .. "\0" .. text
	local now = diag.env.wallTime()
	for _, e in ipairs(S.errors) do
		if e.key == key and e.boot == S.boot then
			-- a broken render repeats every frame: written at REPEAT_GAP
			-- (with no remote probe: with the next new failure or build)
			e.count = e.count + 1
			e.last = now
			S.dirty = true
			return e
		end
	end
	S.n = S.n + 1
	local e = { n = S.n, boot = S.boot, key = key, level = level, where = clip(where, 120), error = text,
		traceback = level == "error" and clip(msg, diag.TRACE_MAX) or nil, detail = detailOf(data), at = now,
		last = now, count = 1, context = S.context }
	S.errors[#S.errors + 1] = e
	keepNewest(S.errors, diag.ERRORS_KEPT)
	S.fresh = true
	S.failed = true
	return e
end

-- Records an error. where: the place (as guard names it); msg: the error
-- with or without the traceback.
function diag.error(where, msg)
	return record("error", where, msg)
end

-- Records a failure read.log was told of: key, the text, data (the values
-- it named: what it did, the ids, what came back); level "warn" (it went
-- on another way, the default) or "error".
function diag.warn(key, msg, data, level)
	return record(level == "error" and "error" or "warn", key, msg, data)
end

-- Records that a step was passed (only while a test runs; always: also
-- before the first poll, as loading ui.lua). The same name in the same
-- context counts up the entry already there: a recipe draws every frame,
-- and the list must still show the first time each step came.
function diag.mark(name, detail, always)
	if not S.active and not always then return nil end
	name = clip(name, 80)
	local now = diag.env.wallTime()
	for i = #S.marks, 1, -1 do
		local k = S.marks[i]
		if k.name == name and k.context == S.context and k.boot == S.boot then
			k.count = k.count + 1
			k.last = now
			if detail ~= nil then k.detail = clip(detail, diag.TEXT_MAX) end
			-- a recipe draws on every refresh: written at REPEAT_GAP
			S.dirty = true
			S.last = k
			return k
		end
	end
	S.n = S.n + 1
	local k = { n = S.n, boot = S.boot, name = name, detail = detail ~= nil and clip(detail, diag.TEXT_MAX) or nil,
		at = now, last = now, count = 1, context = S.context }
	S.marks[#S.marks + 1] = k
	keepNewest(S.marks, diag.MARKS_KEPT)
	S.last = k
	S.fresh = true
	return k
end

-- plain copies of what the GUI save data handed back
local function copyEntry(x)
	if type(x) ~= "table" then return nil end
	local out = {}
	local ok = pcall(function()
		for _, f in ipairs({ "n", "boot", "key", "level", "where", "error", "traceback", "at", "last", "count",
			"context", "name", "detail" }) do
			local v = x[f]
			local t = type(v)
			if t == "string" or t == "number" or t == "boolean" then out[f] = v end
		end
	end)
	if not ok or type(out.n) ~= "number" or type(out.boot) ~= "string" then return nil end
	if type(out.count) ~= "number" then out.count = 1 end
	return out
end

local function listOf(data, field)
	local out = {}
	if type(data) ~= "table" then return out end
	pcall(function()
		for _, x in ipairs(data[field] or {}) do
			local e = copyEntry(x)
			if e then out[#out + 1] = e end
		end
	end)
	return out
end

-- The lists of a DIAG_KEY entry (for the probe's side and the first flush).
function diag.read(data)
	local out = { errors = listOf(data, "errors"), marks = listOf(data, "marks"), boots = {}, last = nil, at = nil,
		logs = { count = 0, keys = {} } }
	if type(data) ~= "table" then return out end
	pcall(function()
		for _, b in ipairs(data.boots or {}) do
			if type(b) == "string" then out.boots[#out.boots + 1] = b end
		end
	end)
	pcall(function() out.last = copyEntry(data.last) end)
	pcall(function()
		if type(data.at) == "number" then out.at = data.at end
	end)
	-- guard's printed lines: { count, keys, at (os.time), app (the
	-- application's clock) }
	pcall(function()
		local l = data.logs
		if type(l) ~= "table" then return end
		if type(l.count) == "number" then out.logs.count = l.count end
		for _, k in ipairs(l.keys or {}) do
			if type(k) == "string" then out.logs.keys[#out.logs.keys + 1] = k end
		end
		if type(l.at) == "number" then out.logs.at = l.at end
		if type(l.app) == "number" then out.logs.app = l.app end
	end)
	return out
end

-- The first flush of this Lua state keeps what an earlier state (before a
-- UI reload) wrote: its entries come first, this state's after them.
local function loadOnce()
	if S.loaded then return end
	S.loaded = true
	local old = diag.read(diag.env.getData(diag.KEY))
	local function merge(mine, theirs, max)
		local out = {}
		for _, e in ipairs(theirs) do
			if e.boot ~= S.boot then out[#out + 1] = e end
		end
		for _, e in ipairs(mine) do out[#out + 1] = e end
		keepNewest(out, max)
		return out
	end
	S.errors = merge(S.errors, old.errors, diag.ERRORS_KEPT)
	S.marks = merge(S.marks, old.marks, diag.MARKS_KEPT)
	local boots = {}
	for _, b in ipairs(old.boots) do
		if b ~= S.boot then boots[#boots + 1] = b end
	end
	boots[#boots + 1] = S.boot
	keepNewest(boots, diag.BOOTS_KEPT)
	S.boots = boots
	if not S.last and old.last then S.last = old.last end
	-- guard's lines printed by the Lua states before (a UI reload), unless
	-- they are from another run of the game or long ago
	local ol = old.logs
	local wall, app = diag.env.wallTime(), diag.env.appTime()
	local stale = (type(ol.at) == "number" and type(wall) == "number" and wall - ol.at > diag.LOGS_FORGET)
		or (type(ol.app) == "number" and type(app) == "number" and app < ol.app)
	if not stale and ol.count > 0 then
		local keys, seen = {}, {}
		for _, k in ipairs(ol.keys) do
			if not seen[k] then
				seen[k] = true
				keys[#keys + 1] = k
			end
		end
		for _, k in ipairs(S.logs.keys) do
			if not seen[k] then
				seen[k] = true
				keys[#keys + 1] = k
			end
		end
		keepNewest(keys, diag.LOG_KEYS)
		S.logs = { count = ol.count + S.logs.count, keys = keys }
	end
end

-- Reads what the Lua states before left (main thread: the bridge's poll
-- calls it first, so guard's count holds from the first poll of a new Lua
-- state on). Once a state.
function diag.load()
	loadOnce()
end

-- Whether guard may print the line of key (an error's place and first
-- line): not printed before, here or (once diag.load ran) in the Lua
-- states before, and fewer than max lines so far. Counts it when so. May
-- run in a recipe body: the lists only.
function diag.logOnce(key, max)
	key = clip(key, 200)
	for _, k in ipairs(S.logs.keys) do
		if k == key then return false end
	end
	if S.logs.count >= max then return false end
	S.logs.count = S.logs.count + 1
	S.logs.keys[#S.logs.keys + 1] = key
	keepNewest(S.logs.keys, diag.LOG_KEYS)
	-- (written with the failure that came with it)
	return true
end

-- guard.reset's: no line printed yet (the unit tests)
function diag.resetLogs()
	S.logs = { count = 0, keys = {} }
end

-- Writes the lists (main thread only; the bridge polls 4 times a second
-- and a window redraws on every refresh). With the remote probe: when a
-- new entry came, or when only repeats came and REPEAT_GAP seconds passed
-- since the last write. With none (the player's game): only when a new
-- failure came. force true: also when nothing is new; "build": the end of
-- a build, when anything came since the last write (a repeat counted, a
-- mark), with or without the probe. Returns true when written.
function diag.flush(force)
	if force ~= true then
		local changed = S.fresh or S.dirty
		if force == "build" then
			if not changed then return false end
		elseif not S.probe then
			if not S.failed then return false end
		elseif not S.fresh then
			if not S.dirty then return false end
			local now = diag.env.wallTime()
			if S.lastWrite and type(now) == "number" and now - S.lastWrite >= 0 and now - S.lastWrite < diag.REPEAT_GAP then
				return false
			end
		end
	end
	loadOnce()
	local function plainList(list)
		local out = {}
		for i, e in ipairs(list) do
			local c = {}
			for k, v in pairs(e) do
				if k ~= "key" then c[k] = v end
			end
			out[i] = c
		end
		return out
	end
	local last = nil
	if S.last then
		last = { n = S.last.n, boot = S.last.boot, name = S.last.name, detail = S.last.detail, at = S.last.at,
			last = S.last.last, count = S.last.count, context = S.last.context }
	end
	local boots = {}
	for i, b in ipairs(S.boots or { S.boot }) do boots[i] = b end
	local logKeys = {}
	for i, k in ipairs(S.logs.keys) do logKeys[i] = k end
	local wall = diag.env.wallTime()
	local ok = diag.env.setData(diag.KEY, { v = diag.VERSION, boot = S.boot, boots = boots, at = wall,
		errors = plainList(S.errors), marks = plainList(S.marks), last = last,
		logs = { count = S.logs.count, keys = logKeys, at = wall, app = diag.env.appTime() } })
	if ok then
		S.dirty, S.fresh, S.failed = false, false, false
		S.lastWrite = diag.env.wallTime()
	end
	return ok == true
end

-- for the unit tests
function diag._state() return S end

return diag
