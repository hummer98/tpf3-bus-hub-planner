-- Bus Hub Planner: runs the recipe bodies and the callbacks (clicks, mouse,
-- steps) so that an error in them stays in the window.
--
-- Why: base react does not catch an error in a recipe body or a callback
-- (gui/main/react.lua calls the recipe function and the joins without
-- pcall). The engine then only logs "ReactFramework::Step() failed", reloads
-- the whole UI ("try auto-reload") and the error text and the traceback are
-- not written anywhere (e2e E-20261127-04). Here the error is caught, written
-- to the log once with its traceback, and the caller draws an error line.
--
-- Nothing is written while nothing fails. The line is printed right away:
-- a join queued for it would be lost with the rest of the step when the
-- step fails after all, which is when the line is needed most (base react
-- also logs from recipe bodies: react.lua collectMeta).
--
-- Each caught error also goes to diag.lua (the e2e's errors command reads
-- it from the GUI save data, in the player's game too), because no [BHP]
-- line came out in two e2e runs (BUG.md BHP-1).
-- The line goes out once, "[BHP] error <where> failed: ...", through
-- debugPrint (print where there is none): the mod's debugPrint lines reach
-- stdout.txt as "MESSAGE - Main Thread" [計測, bhp 2026-12-09], so the
-- second line through print only doubled each error (the logging policy,
-- D-20261209-14). The lines printed (MAX_LOGS, one per error) are counted
-- in diag.lua, kept in the save data: a UI reload, a new Lua state, no
-- longer starts the count again.
local diag = require "hummer_bus_hub_planner::/gui/bus_hub_planner/diag.lua"

local guard = {}

guard.MAX_LOGS = 30         -- log lines at most, across UI reloads (a broken render repeats every frame)

-- the log, replaceable for the unit tests
guard.env = {
	emit = function(line)
		if debugPrint then pcall(debugPrint, line) else pcall(print, line) end
	end,
}

function guard.reset()
	pcall(diag.resetLogs)
end

-- t[i], ..., t[j], nils included. Not table.unpack: in the game's GUI Lua
-- ("Lua 5.2") table.unpack(t, i, j) ignores i and j and gives the whole
-- table, and the global unpack is nil (BUG.md IWB-1, measured 2026-12-08).
-- guard.wrap then answered true (pcall's) first for every callback, so a
-- mouse handler's false reached the game as true (BHP-44).
local function unpackRange(t, i, j)
	if i > j then return end
	return t[i], unpackRange(t, i + 1, j)
end

local function pack(...)
	return { n = select("#", ...), ... }
end

local function firstLine(s)
	return (tostring(s):match("^[^\n]*") or "")
end

local function withTraceback(err)
	local ok, tb = pcall(function() return debug.traceback(tostring(err), 2) end)
	if ok and type(tb) == "string" then return tb end
	return tostring(err)
end

-- One log line per place and error (the first line of the error decides).
function guard.report(where, msg)
	pcall(diag.error, where, msg)
	local key = tostring(where) .. "\0" .. firstLine(msg)
	local okL, fresh = pcall(diag.logOnce, key, guard.MAX_LOGS)
	if not (okL and fresh) then return end
	pcall(guard.env.emit, "[BHP] error " .. tostring(where) .. " failed: " .. tostring(msg))
end

-- Calls fn(...). Returns true and its results, or false and the error's
-- first line (logged with the traceback).
function guard.call(where, fn, ...)
	local args = pack(...)
	local res = pack(xpcall(function() return fn(unpackRange(args, 1, args.n)) end, withTraceback))
	if res[1] then return unpackRange(res, 1, res.n) end
	guard.report(where, res[2])
	return false, firstLine(res[2])
end

-- fn wrapped for a callback: on an error it returns fallback (a mouse
-- handler must still answer false).
function guard.wrap(where, fn, fallback)
	if type(fn) ~= "function" then return fn end
	return function(...)
		local res = pack(guard.call(where, fn, ...))
		if res[1] then return unpackRange(res, 2, res.n) end
		return fallback
	end
end

-- A short text for the window: the error without the file path.
function guard.shortError(msg)
	local s = firstLine(msg):gsub("^[^:]*:%d+: ", "")
	if #s > 160 then s = s:sub(1, 157) .. "..." end
	return s
end

return guard
