-- Bus Hub Planner: the record of what the player did in the planner and
-- what the planner asked of the game (BUG.md BHP-67; the user, 2026-12-09,
-- in a test play: what happened must be traceable, so the record is full,
-- with a setting to turn it off). The newest KEPT entries, always kept,
-- whatever the setting: the player's actions (controls.lua), each step of a
-- build (the ways it took, the track laid or refused, the lines made, the
-- vehicles bought, the warnings after), the stops placed, each command sent
-- and the game's answer, and the lines read.log writes once.
--
-- Read by the e2e's trace command (e2e_bridge, an ask: no log, no save
-- data), also in the player's own game with no changing command first
-- (D-20261130-15). With the mod setting "Write the record to the log" on
-- (trace.PARAM, off by default) each entry is also one line of the game's
-- log, "[BHP] <level> trace ..." (the debug log only when the player asked
-- for it).
--
-- Each entry has a level (the logging policy, D-20261209-14): "error",
-- "warn" (a failure; always one line of the log, whatever the setting, as
-- read.log writes its own), "info" (a main step done, with its counts),
-- "debug" (the rest, the default). info and debug reach the log only with
-- the setting on.
--
-- One record per Lua state: the react state's (the planner, the build)
-- and the GUI script's (bhp_residents.script.lua, the remote probe) are two.
--
-- Pure Lua; the game only through env. add() may run in a recipe body or a
-- callback; it touches the list and the clocks only, and prints only when
-- the setting is on.
local trace = {}

trace.KEPT = 500
trace.TEXT_MAX = 300        -- characters of a text in an entry
trace.LIST_MAX = 40         -- items of a list in an entry
trace.DEPTH = 3             -- tables in tables in an entry
trace.LINE_MAX = 2000       -- characters of a log line
-- the mod setting (mod.json params): a ComboBox off / on, whose value
-- getModParams gives as the 1-based place in its values (hummer_construction
-- _altitude_tooltip's edge_line read so in a game: TF3 notes/script)
trace.MOD = "hummer_bus_hub_planner"
trace.PARAM = "trace_log"
trace.ON = 2
-- the GUI save data entry the GUI script's state leaves the setting in for
-- the react state, which has no getModParams (TF3 notes/script, measured
-- 2026-11-18)
trace.SETTING_KEY = "hummer_bus_hub_planner.setting"

-- the game, replaceable for the unit tests
trace.env = {
	-- base's api.util.getApplicationTime, the window's clock (model.now);
	-- nil when not there (os.clock is the process's CPU time on Linux)
	appTime = function()
		local ok, t = pcall(function() return api.util.getApplicationTime() end)
		if ok and type(t) == "number" then return t end
		return nil
	end,
	wallTime = function()
		local ok, t = pcall(function() return os.time() end)
		return ok and t or nil
	end,
	print = function(line)
		if debugPrint then pcall(debugPrint, line) else pcall(print, line) end
	end,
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

local S

-- A fresh record: as a new Lua state's.
function trace.reset()
	-- slots: the entries by seq % KEPT; echo: the setting as known here
	-- (nil: not known yet); echoed: the last seq written to the log
	S = { seq = 0, slots = {}, echo = nil, echoed = 0, source = nil, settled = false, tries = 0 }
end
trace.reset()

-- A list of ids (the edges a way runs on, model.stepEdges): kept whole up
-- to IDS_MAX, past the LIST_MAX and DEPTH of the rest (a leg's way runs
-- on 20 to 100 streets [推測]; LIST_MAX would cut it before its end, where
-- the planned and the made way part). Over IDS_MAX the first and the last
-- halves are kept. In a log line only the first and last IDS_SHOWN with
-- the number left out between (a build's legs on one line).
trace.IDS_MAX = 200
trace.IDS_SHOWN = 3
local IDS = {}

-- list as a list of ids for an entry: (ids, how many list had, whether
-- some in the middle were left out).
function trace.ids(list)
	local out, n = {}, type(list) == "table" and #list or 0
	local max = trace.IDS_MAX
	if n <= max then
		for i = 1, n do out[i] = list[i] end
	else
		local head = math.ceil(max / 2)
		for i = 1, head do out[i] = list[i] end
		for i = n - (max - head) + 1, n do out[#out + 1] = list[i] end
	end
	return setmetatable(out, IDS), n, n > max
end

local function isIds(v)
	return type(v) == "table" and getmetatable(v) == IDS
end

local function clip(s)
	s = tostring(s)
	if #s > trace.TEXT_MAX then s = s:sub(1, trace.TEXT_MAX - 3) .. "..." end
	return s
end

-- Plain values only: a number, a boolean, a text (clipped), a table of them
-- (LIST_MAX items, DEPTH deep); anything else as its text. A userdata the
-- game hands is not kept (it may not outlive the call).
local function plain(v, depth)
	local t = type(v)
	if t == "number" then
		if v ~= v then return "nan" end
		return v
	end
	if t == "boolean" then return v end
	if t == "string" then return clip(v) end
	if t == "table" then
		if isIds(v) then
			local out = {}
			for i = 1, math.min(#v, trace.IDS_MAX) do
				local x = v[i]
				out[i] = type(x) == "number" and x or clip(x)
			end
			return setmetatable(out, IDS)
		end
		if depth >= trace.DEPTH then return "{...}" end
		local out, n = {}, 0
		for k, x in pairs(v) do
			if type(x) ~= "function" then
				n = n + 1
				if n > trace.LIST_MAX then
					out.more = true
					break
				end
				local key = (type(k) == "number" or type(k) == "string") and k or tostring(k)
				out[key] = plain(x, depth + 1)
			end
		end
		return out
	end
	if v == nil then return nil end
	return clip(t)
end
trace.plain = function(v) return plain(v, 0) end

-- One entry as one line of the log: "[BHP] trace #seq t=... kind k=v ...",
-- the keys sorted.
local function value(v, depth)
	if isIds(v) then
		local k, n = trace.IDS_SHOWN, #v
		if n <= 2 * k + 1 then
			local parts = {}
			for i = 1, n do parts[i] = tostring(v[i]) end
			return "[" .. table.concat(parts, ", ") .. "]"
		end
		local parts = {}
		for i = 1, k do parts[#parts + 1] = tostring(v[i]) end
		parts[#parts + 1] = ".." .. (n - 2 * k) .. ".."
		for i = n - k + 1, n do parts[#parts + 1] = tostring(v[i]) end
		return "[" .. table.concat(parts, ", ") .. "]"
	end
	if type(v) == "table" then
		if depth > trace.DEPTH then return "{...}" end
		local keys = {}
		for k in pairs(v) do keys[#keys + 1] = k end
		table.sort(keys, function(a, b)
			if type(a) == type(b) then return a < b end
			return type(a) == "number"
		end)
		local parts = {}
		local array = true
		for i, k in ipairs(keys) do
			if k ~= i then array = false end
		end
		for _, k in ipairs(keys) do
			local s = value(v[k], depth + 1)
			parts[#parts + 1] = array and s or (tostring(k) .. "=" .. s)
		end
		return (array and "[" or "{") .. table.concat(parts, array and ", " or " ") .. (array and "]" or "}")
	end
	if type(v) == "string" then
		if v:find("[%s=,{}%[%]\"]") or v == "" then return (string.format("%q", v):gsub("\\\n", "\\n")) end
		return v
	end
	if type(v) == "number" and v % 1 ~= 0 then return string.format("%.3f", v) end
	return tostring(v)
end

trace.LEVELS = { error = true, warn = true, info = true, debug = true }

function trace.line(e)
	local head = "[BHP] " .. tostring(e.level or "debug") .. " trace #" .. tostring(e.n) .. (e.t and string.format(" t=%.3f", e.t) or "")
		.. (e.src and (" src=" .. e.src) or "") .. " " .. tostring(e.kind)
	local body = type(e.data) == "table" and value(e.data, 1) or ""
	if body ~= "" and body ~= "{}" then
		-- the outer braces dropped: the line reads key=value ...
		head = head .. " " .. body:gsub("^{", ""):gsub("}$", "")
	end
	if (e.count or 1) > 1 then head = head .. " (x" .. e.count .. ")" end
	if #head > trace.LINE_MAX then head = head:sub(1, trace.LINE_MAX - 3) .. "..." end
	return head
end

local function emit(e)
	if e.printed then return end
	pcall(trace.env.print, trace.line(e))
end

-- Records one entry: kind (a short name, "ui.setCurrent", "build.leg",
-- "cmd", ...), data (a table of plain values, copied). opts.merge: a key;
-- when one of the newest MERGE_BACK entries has the same, it is counted
-- (count, last: its newest time) instead of a new entry (a read failing on
-- every refresh must not push the rest out). opts.printed: written to the
-- log by its caller (read.log), never again by the setting. opts.level:
-- the entry's level (trace.LEVELS; "debug" when not one): an "error" or a
-- "warn" not printed by its caller is written to the log at once, with
-- the setting off too. Returns the entry.
trace.MERGE_BACK = 20
function trace.add(kind, data, opts)
	opts = opts or {}
	local level = trace.LEVELS[opts.level] and opts.level or "debug"
	if opts.merge ~= nil then
		for n = S.seq, math.max(1, S.seq - trace.MERGE_BACK + 1), -1 do
			local e = S.slots[n % trace.KEPT]
			if e and e.n == n and e.merge == opts.merge then
				e.count = (e.count or 1) + 1
				e.last = trace.env.appTime()
				return e
			end
		end
	end
	S.seq = S.seq + 1
	local e = { n = S.seq, t = trace.env.appTime(), wall = trace.env.wallTime(), kind = tostring(kind),
		data = plain(data or {}, 0), src = S.source, merge = opts.merge, printed = opts.printed or nil, level = level }
	S.slots[S.seq % trace.KEPT] = e
	if S.echo then
		emit(e)
		S.echoed = S.seq
	elseif level == "error" or level == "warn" then
		-- a failure: in the log whatever the setting (and not again when
		-- the setting is turned on)
		emit(e)
		e.printed = true
	end
	return e
end

-- Marks the entries recorded from now on src (nil: the player's); returns
-- the mark before, to give back afterwards. bridge.run marks the e2e's
-- requests this way around guard.call, so that guard's traceback is still
-- the error's own (withSource's pcall would cut it).
function trace.setSource(src)
	local before = S.source
	S.source = src
	return before
end

-- fn(...) with every entry it records marked src (the e2e's requests run
-- the buttons' own functions: "e2e" tells them from the player's).
function trace.withSource(src, fn, ...)
	local before = S.source
	S.source = src
	local res = { pcall(fn, ...) }
	S.source = before
	if not res[1] then error(res[2], 0) end
	return res[2], res[3], res[4]
end

-- The setting as known here: true (on), false, nil (not known yet).
function trace.echo() return S.echo end

-- Turns the log lines on or off. Turned on, the entries kept and not
-- written yet go to the log first, in order (the setting is known a little
-- after the first entries of a load).
function trace.setEcho(on)
	on = on == true
	if on and not S.echo then
		local from = math.max(S.echoed + 1, S.seq - trace.KEPT + 1, 1)
		for n = from, S.seq do
			local e = S.slots[n % trace.KEPT]
			if e and e.n == n then emit(e) end
		end
		S.echoed = S.seq
	end
	S.echo = on
end

-- Whether the setting is on in getModParams()'s answer (a table, or the
-- game's userdata: read by field).
function trace.wanted(params)
	local v = nil
	pcall(function() v = params[trace.MOD][trace.PARAM] end)
	return tonumber(v) == trace.ON
end

-- Reads the setting once it can (each call until then, cheap): from
-- getModParams where this state has it, else from the entry the GUI
-- script's state left (react state: read on every call, it may come after
-- the first). relay: this state writes the entry for the other (the GUI
-- script's, every frame until known). Returns the setting as known.
trace.SETTLE_TRIES = 600    -- calls with no getModParams before this state stops asking it
function trace.pollSetting(relay)
	if S.settled then return S.echo end
	if S.tries < trace.SETTLE_TRIES then
		S.tries = S.tries + 1
		local ok, params = trace.env.modParams()
		if ok and params ~= nil then
			local on = trace.wanted(params)
			S.settled = true
			trace.setEcho(on)
			if relay then
				local d = trace.env.getData(trace.SETTING_KEY)
				if not (type(d) == "table" and d.on == on) then trace.env.setData(trace.SETTING_KEY, { on = on }) end
			end
			return on
		end
	end
	if not relay then
		local d = trace.env.getData(trace.SETTING_KEY)
		if type(d) == "table" and type(d.on) == "boolean" then trace.setEcho(d.on) end
	end
	return S.echo
end

-- kinds: "a,b": entries whose kind is one of them or starts with one and a
-- dot ("build" takes "build.leg")
local function kindMatch(kinds, kind)
	if kinds == nil then return true end
	for k in tostring(kinds):gmatch("[^,%s]+") do
		if kind == k or kind:sub(1, #k + 1) == k .. "." then return true end
	end
	return false
end

-- a copy (an answer is changed by whoever reads it: the probe's arrays)
local function copy(v)
	if type(v) ~= "table" then return v end
	local out = {}
	for k, x in pairs(v) do out[k] = copy(x) end
	return out
end

-- The record, newest first: { entries = { {n, t, wall, kind, src, count,
-- last, data} }, seq (the newest seq), kept, max (KEPT), dropped (entries gone
-- past KEPT), echo (the setting as known: on, off, unknown) }.
-- a.n: at most that many (default 100, at most KEPT); a.kind: those kinds
-- (kindMatch); a.after: only entries past that seq. more: true when
-- entries asked for (kind, after) were left out past n: read again with a
-- larger n, or after the newest seq read, so no entry is missed unseen.
function trace.read(a)
	a = a or {}
	local limit = math.min(tonumber(a.n) or 100, trace.KEPT)
	local after = tonumber(a.after) or 0
	local out, more = {}, false
	local first = math.max(1, S.seq - trace.KEPT + 1)
	for n = S.seq, first, -1 do
		if n <= after then break end
		local e = S.slots[n % trace.KEPT]
		if e and e.n == n and kindMatch(a.kind, e.kind) then
			if #out >= limit then
				more = true
				break
			end
			out[#out + 1] = { n = e.n, t = e.t, wall = e.wall, kind = e.kind, level = e.level, src = e.src,
				count = e.count, last = e.last, data = copy(e.data) }
		end
	end
	local echo = "unknown"
	if S.echo == true then echo = "on" elseif S.echo == false then echo = "off" end
	return { entries = out, more = more, seq = S.seq, kept = math.min(S.seq, trace.KEPT), max = trace.KEPT,
		dropped = math.max(0, S.seq - trace.KEPT), echo = echo }
end

return trace
