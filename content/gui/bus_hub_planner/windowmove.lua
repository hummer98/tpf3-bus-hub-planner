-- Bus Hub Planner: spike, what the planner window's onMovedChange hands
-- over. Build 40456 added onMovedChange : function(Vec2i) and resizable to
-- base's WindowParam (scripts/builtin.d.tl 1200-1225) [ソース]; base uses
-- it to keep a window where the player moved it (gui/statistics/
-- statistics.tl 682, entity_window/view_manager.tl 318). Not on record:
-- whether a drag of the window's edge calls it too, and what the Vec2i is
-- (its place, its size, in which unit). Each call is kept here with the
-- window's api.gui.byId.getSize of that moment, to be read with the e2e's
-- state (windowMoved), also in the player's own game with no changing
-- command first (D-20261130-15). It changes nothing in the game or the
-- window: the follow of the window's size (resize.lua) does not use it.
--
-- One record per Lua state (the react state's, where the window lives): it
-- outlives a closed planner, so the moves of an earlier window still show.
-- The newest KEPT calls, newest first; n counts every call. Pure Lua: the
-- game only through the arguments.
local wm = {}

wm.KEPT = 20

local S

-- A fresh record: as after the UI reloaded.
function wm.reset()
	S = { n = 0, entries = {}, logged = false, caps = nil }
end
wm.reset()

-- The fields the planner window passes that build 40444's WindowParam does
-- not have (BUG.md BHP-99): stable's 40444 refused resizable [計測
-- E-20261213-bhp-termspike: "Could not assign value to userdata
-- 'resizable'"], both came in 40456 [ソース: scripts/builtin.d.tl of
-- 40444 and 40456]. The value each is tried with.
wm.CAPS = { resizable = true, onMovedChange = function() end }

-- Whether base's WindowParam takes each field of wm.CAPS: { resizable,
-- onMovedChange = true|false, why = { [field] = why not } }. Asked of the
-- param class itself, as base's react.lua makeUserdata builds a Window
-- (class.new(), then field by field; an unknown field fails the
-- assignment [ソース: 40444 gui/main/react.lua 154-205]): this tells the
-- field, not a build number, so a build that drops or adds it later is
-- read as it is. It has to be known before the Window is made: the
-- failed assignment fails builtin.Window{} as a whole, so the planner's
-- guard could only put up its error window, with the planner's content
-- already made and never attached (the "Preserved props ... BhpPlanner"
-- warning on every frame, about 290 lines a second [計測, BHP-99]). A
-- field that cannot be tried (no class, new failing) is not passed: the
-- window then opens without it, it does not fail.
--
-- getClass(): base's class (api.gui.react.params.builtin.Window), called
-- under pcall. Once a Lua state (kept until wm.reset), so asked at the
-- first draw, never while the mod loads. log(msg): one line when a field
-- is not taken (the logging policy's warn: the window goes on without it).
function wm.caps(getClass, log)
	if S.caps then return S.caps end
	local c = { why = {} }
	local okC, class = pcall(getClass)
	local noClass = nil
	if not okC then
		noClass = "the param class: " .. tostring(class)
	elseif class == nil then
		noClass = "no param class"
	end
	local names = {}
	for k in pairs(wm.CAPS) do names[#names + 1] = k end
	table.sort(names)
	local missing = {}
	for _, k in ipairs(names) do
		local why = noClass
		if not why then
			local okN, ud = pcall(function() return class.new() end)
			if not okN then
				why = "new: " .. tostring(ud)
			elseif ud == nil then
				why = "new gave nil"
			else
				local okA, err = pcall(function() ud[k] = wm.CAPS[k] end)
				if not okA then why = tostring(err) end
			end
		end
		c[k] = why == nil
		if why then
			c.why[k] = why
			missing[#missing + 1] = k
		end
	end
	S.caps = c
	if #missing > 0 and log then
		pcall(log, "window: WindowParam does not take " .. table.concat(missing, ", ")
			.. ", the planner window opens without it: "
			.. tostring(c.why[missing[1]]))
	end
	return c
end

local function num(v)
	if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return nil end
	return v
end

-- One call of onMovedChange: pos, the Vec2i as the game gave it (read as
-- pos.x, pos.y, guarded: a userdata). Only the value: the window's size
-- and the time are read later on the main thread (wm.fill), as the call's
-- thread is not on record and a game call from a recipe's thread crashed
-- the game (TF3 notes/gui, getApplicationTime). Returns the entry kept.
function wm.note(pos)
	S.n = S.n + 1
	local e = { n = S.n }
	local okP, x, y = pcall(function() return pos.x, pos.y end)
	if okP then
		e.x, e.y = num(x), num(y)
	end
	if e.x == nil or e.y == nil then
		-- what came instead, to tell an unknown type from a missing call
		e.raw = type(pos) .. ": " .. tostring(pos)
	end
	e.sizeWhy = "not read yet"
	table.insert(S.entries, 1, e)
	while #S.entries > wm.KEPT do table.remove(S.entries) end
	return e
end

-- The entry e (wm.note's) filled on the main thread: size, what
-- api.gui.byId.getSize of the window gave ({ w, h } as
-- e2e_bridge.env.sizeById makes it, or nil) and sizeWhy when not read;
-- px, that size in screen px (resize.windowPx) or nil; at, the
-- application time or nil. log(msg): written on the first fill only (one
-- line a Lua state).
function wm.fill(e, size, sizeWhy, px, at, log)
	if type(e) ~= "table" then return end
	if type(size) == "table" then
		e.size = { w = num(size.w), h = num(size.h) }
		e.sizeWhy = nil
	else
		e.sizeWhy = sizeWhy and tostring(sizeWhy) or "not read"
	end
	if type(px) == "table" then e.px = { w = num(px.w), h = num(px.h) } end
	e.at = num(at)
	if not S.logged and log then
		S.logged = true
		pcall(log, string.format("window onMovedChange: first call (%s, %s), byId.getSize %s x %s",
			tostring(e.x), tostring(e.y), tostring(e.size and e.size.w), tostring(e.size and e.size.h)))
	end
end

-- What the e2e reads: { n (every call), kept (KEPT), entries (newest
-- first, copies), caps (wm.caps', a copy; nil until a window was drawn) }.
function wm.read()
	local out = {}
	for i, e in ipairs(S.entries) do
		local c = {}
		for k, v in pairs(e) do
			if type(v) == "table" then
				local t = {}
				for k2, v2 in pairs(v) do t[k2] = v2 end
				c[k] = t
			else
				c[k] = v
			end
		end
		out[i] = c
	end
	local caps = nil
	if S.caps then
		caps = { why = {} }
		for k, v in pairs(S.caps) do
			if k ~= "why" then caps[k] = v end
		end
		for k, v in pairs(S.caps.why) do caps.why[k] = v end
	end
	return { n = S.n, kept = wm.KEPT, entries = out, caps = caps }
end

return wm
