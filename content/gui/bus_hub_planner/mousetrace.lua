-- Bus Hub Planner: which part of the lines tab's group list took which mouse
-- event, kept to be read after the player turned the wheel (BHP-44:
-- the wheel does not scroll the list over a group's section, and the wheel
-- cannot be sent from tf3ctl). The e2e's mousetrace reads it
-- (e2e_bridge.mouseTrace), also in the player's own game with no changing
-- command first.
--
-- Kept light, as it runs on every mouse event over the list:
--   - the newest KEPT entries, the oldest dropped (dropped counts them);
--   - Moved, Entered and Exited only count (per part and type, and the
--     last Moved's place): they come on every move of the mouse and would
--     push the wheel's few entries out;
--   - no log line, no save data: the read asks for it (DUMP_KEY).
-- One trace per Lua state (the react state's, where the window lives): it
-- outlives a closed planner, so a read after the window was opened again
-- still shows what came before; seq orders the entries and the list's
-- scrolls (part "scroll") against each other.
--
-- Pure Lua; the game only through env (the event types, the wall clock).
-- A recipe body may run on a worker thread, but the mouse callbacks and
-- onScroll are the engine's calls, as an onClick; os.time is safe in either.
local trace = {}

trace.KEPT = 60
-- the types that only count (see above)
trace.COUNT_ONLY = { Moved = true, Entered = true, Exited = true }
-- base's api.gui.mouse.Event.Type (gui.d.tl 231-241), in its order
trace.TYPES = { "Pressed", "Released", "Clicked", "Entered", "Exited", "Moved", "Wheel", "DoubleClicked", "PressedOutside" }

-- the game, replaceable for the unit tests
trace.env = {
	types = function()
		local ok, t = pcall(function() return api.gui.mouse.Event.Type end)
		if ok then return t end
		return nil
	end,
	wallTime = function()
		local ok, t = pcall(function() return os.time() end)
		return ok and t or nil
	end,
}

local S

-- A fresh trace: as after the UI reloaded. scroll starts at n = 0, not
-- nil: a read before any scroll must still answer scroll (a missing field
-- read as "not traced" rather than "no scroll yet", BHP-44)
function trace.reset()
	S = { seq = 0, events = {}, dropped = 0, counts = {}, moved = {}, scroll = { n = 0 } }
end
trace.reset()

-- The type's name (Wheel, Moved, ...) out of base's enum: the engine hands
-- a userdata or a number, which tells nothing in a read; one not in the
-- enum is "?" and its text.
function trace.typeName(t)
	local okT, Type = pcall(trace.env.types)
	if not okT then Type = nil end
	if type(Type) == "table" or type(Type) == "userdata" then
		for _, name in ipairs(trace.TYPES) do
			local ok, v = pcall(function() return Type[name] end)
			if ok and v ~= nil and v == t then return name end
		end
	end
	return "?" .. tostring(t)
end

local function num(v)
	if type(v) == "number" and v == v then return v end
	return nil
end

local function count(part, name)
	local c = S.counts[part]
	if not c then
		c = {}
		S.counts[part] = c
	end
	c[name] = (c[name] or 0) + 1
end

local function push(e)
	S.seq = S.seq + 1
	e.seq = S.seq
	e.at = trace.env.wallTime()
	S.events[#S.events + 1] = e
	while #S.events > trace.KEPT do
		table.remove(S.events, 1)
		S.dropped = S.dropped + 1
	end
	return e
end

-- A mouse event a part got. part: "card" (BhpCard), "head" (a group's
-- heading); group: the group's id; evt: the engine's event; took: what the
-- part's handler answered (true: it took the event); extra: a flat table of
-- plain values the part adds to the entry (the card's release: click, and
-- noClick, why it was none, spec 11.63), or nil. Never raises: a field the
-- engine does not give stays out.
function trace.mouse(part, group, evt, took, extra)
	part = tostring(part)
	local ok, t = pcall(function() return evt.type end)
	local name = trace.typeName(ok and t or nil)
	count(part, name)
	local function field(k)
		local okF, v = pcall(function() return evt[k] end)
		if okF then return v end
		return nil
	end
	if trace.COUNT_ONLY[name] then
		if name == "Moved" then
			-- where the mouse was last over this part (no entry)
			S.moved[part] = { x = num(field("x")), y = num(field("y")), group = group, seq = S.seq,
				at = trace.env.wallTime() }
		end
		return nil
	end
	local handled = field("handled")
	if type(handled) ~= "boolean" then handled = nil end
	-- a release that ends a drag (spec 11.23: the stop rows' drag; the
	-- card takes it as no click)
	local ends = field("endsDragAndDrop")
	if ends ~= true then ends = nil end
	local e = { part = part, group = group, type = name, button = num(field("button")),
		handled = handled, took = took == true, endsDnd = ends,
		x = num(field("x")), y = num(field("y")), xrel = num(field("xrel")), yrel = num(field("yrel")) }
	if type(extra) == "table" then
		for k, v in pairs(extra) do
			if e[k] == nil and (type(v) == "string" or type(v) == "number" or type(v) == "boolean") then e[k] = v end
		end
	end
	return push(e)
end

-- A drag-and-drop event a stop row got (spec 11.23: ui.lua StopRow).
-- what: "grab", "enter", "drop" (an exit is not kept: it follows each enter);
-- info: a flat table of plain values (stop, from, ok). Entered and dropped
-- as entries, so the trace shows whether the drag reached the row at all
-- and in which order next to the mouse's press and release.
function trace.dnd(part, group, what, info)
	part = tostring(part)
	local name = "dnd " .. tostring(what)
	count(part, name)
	local e = { part = part, group = group, type = name }
	for k, v in pairs(type(info) == "table" and info or {}) do
		if type(v) == "string" or type(v) == "number" or type(v) == "boolean" then e[k] = v end
	end
	return push(e)
end

-- The list's ScrollArea called onScroll (ui.lua tabBody). tab: whose list;
-- a, b: its two vectors as plain { x, y } (or nil). An entry too, so a
-- scroll shows after the wheel entry that moved it.
function trace.scroll(tab, a, b)
	count("scroll", "Scroll")
	local e = push({ part = "scroll", type = "Scroll", tab = tab, a = a, b = b })
	local s = S.scroll
	s.n = s.n + 1
	s.at, s.seq, s.tab = e.at, e.seq, tab
	S.scroll = s
	return e
end

local function copy(v)
	if type(v) ~= "table" then return v end
	local out = {}
	for k, x in pairs(v) do out[k] = copy(x) end
	return out
end

-- What the read answers (copies: the answer is written to the save data
-- while the trace goes on). after: only the entries with a greater seq (a
-- read after the last one's seq shows what came since).
function trace.read(after)
	local events = {}
	for _, e in ipairs(S.events) do
		if after == nil or e.seq > after then events[#events + 1] = copy(e) end
	end
	return { seq = S.seq, kept = trace.KEPT, dropped = S.dropped, after = after, events = events,
		counts = copy(S.counts), moved = copy(S.moved), scroll = copy(S.scroll), now = trace.env.wallTime() }
end

return trace
