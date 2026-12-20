-- Bus Hub Planner: commands for the remote probe (hummer_remote_probe), for
-- the automated in-game tests. Only the remote probe requires this file (as
-- hummer_bus_hub_planner::/remote_probe_ext.lua); without it nothing here
-- runs, and the file makes no globals and does nothing when it is loaded.
--
--   tf3ctl.py mod hummer_bus_hub_planner state '{"town": 12345}' --read-only
--   tf3ctl.py --owner me mod hummer_bus_hub_planner open '{"town": 12345}'
--   tf3ctl.py --owner me mod hummer_bus_hub_planner double '{"stop": "n3"}'
--   tf3ctl.py mod hummer_bus_hub_planner paths '{"group": 1}' --read-only
--
-- The commands and the e2e scripts: docs/e2e.md.
--
-- The probe runs these in the GUI script's Lua state, where the planner
-- window does not live (react recipes do not load there). So:
--   state reads the plan from the save data (store.lua) and the lines from
--     the engine here, and what only the window knows (the 3 options, Undo,
--     the message) from what the window last wrote (e2e_proto.REP_KEY);
--   linestops reads the plan as state does and the lines' stops from the
--     engine here;
--   series and paths need what only the window has (the map's lines, the
--     ways it worked out): they leave one ask (e2e_proto.ASK_KEY) that an
--     open window answers once (DUMP_KEY), at any time, also in the player's
--     own game with no changing command first; state and
--     linestops ask the same way for the window state when the window is
--     not writing it (no test running);
--   every other command leaves a request in the GUI save data, which the
--     window's side (e2e_bridge.lua) runs through the same functions the
--     buttons call, and answers from its report. Between frames the answer
--     is waited for with an engine command that does nothing (a script event
--     no script takes): its callback is the only later call this state gets.
local P = "hummer_bus_hub_planner::/gui/bus_hub_planner/"
-- pure Lua (plan.lua and present.lua under it): the command list comes from it
local proto = require(P .. "e2e_proto.lua")

local MOD = "hummer_bus_hub_planner"
local TICK_EVENT = "e2e.tick"

-- the modules with game API, loaded on the first command (not when the
-- probe lists the commands)
local L = nil
local function mods()
	if not L then
		L = {
			proto = proto,
			codec = require(P .. "codec.lua"),
			store = require(P .. "store.lua"),
			read = require(P .. "game_read.lua"),
			diag = require(P .. "diag.lua"),
			trace = require(P .. "trace.lua"),
		}
	end
	return L
end

-- the occupancy record of this Lua state (the GUI script's, where
-- guiUpdate runs it: the same module), loaded by the occ commands only: a
-- fault of its own stops those, not every command
local function occgui()
	local M = mods()
	if not M.occgui then M.occgui = require(P .. "occgui.lua") end
	return M.occgui
end

-- the game, replaceable for the unit tests
local env = {
	getData = function(key)
		local ok, d = pcall(function() return api.gui.game.getGuiSaveData(key) end)
		if ok then return d end
		return nil
	end,
	setData = function(key, value)
		return pcall(function() api.gui.game.setGuiSaveData(key, value) end)
	end,
	wallTime = function()
		local ok, t = pcall(function() return os.time() end)
		return ok and t or nil
	end,
	tickCmd = function()
		return api.cmd.makeScriptingSendEventCmd("", MOD, TICK_EVENT, {})
	end,
}

-- Plain Lua tables out of what the GUI save data hands back (only strings,
-- numbers, booleans and tables of them; 12 deep at most).
local function plain(v, depth)
	depth = depth or 0
	local t = type(v)
	if t == "string" or t == "number" or t == "boolean" then return v end
	if t ~= "table" or depth > 12 then return nil end
	local out = {}
	local ok = pcall(function()
		for k, x in pairs(v) do
			if type(k) == "string" or type(k) == "number" then out[k] = plain(x, depth + 1) end
		end
	end)
	return ok and out or nil
end

local seqBase = nil
local seqN = 0
local function nextSeq()
	if not seqBase then
		-- grows across loads (os.time based), so a request of a later game is
		-- never taken for one the window already answered
		seqBase = (env.wallTime() or 0) * 1000
	end
	seqN = seqN + 1
	return seqBase + seqN
end

-- A town id that exists and is a town, or nil and why.
local function checkTown(ctx, town)
	if not ctx.exists(town) then return nil, "no entity " .. tostring(town) .. " (tf3ctl entities --kind town)" end
	if ctx.component(town, "TOWN") == nil then return nil, "entity " .. tostring(town) .. " is not a town" end
	return town
end

-- what the window last wrote, when it is the window's now (a test runs)
local function windowState(ctx)
	local d = plain(env.getData(mods().proto.REP_KEY))
	local ui = d and d.ui
	if mods().proto.uiFresh(ui, ctx.appTime()) then return ui end
	return nil
end

-- defined below (they use ask, which comes after the commands that send requests)
local stateOf, withUi, lineStopsOf, trackOf

local function lineInfo(ctx, line)
	local R = mods().read
	if not R.exists(line) then return { exists = false, vehicles = {} } end
	local vs = {}
	for _, v in ipairs(R.lineVehicles(line)) do
		-- models: every part (the consist it runs, state.lines[].consists)
		local models = {}
		for i, id in ipairs(type(v.models) == "table" and v.models or {}) do models[i] = id end
		vs[#vs + 1] = { passengers = v.passengers, capacity = v.capacity, model = v.model, models = models }
	end
	-- the name the Line Manager button's tooltip shows (read.lineName; nil
	-- when empty or not read)
	-- its colour in the game now (read.lineColor; the group's rgb follows it)
	return { exists = true, vehicles = vs, name = R.lineName(line), color = R.lineColor and R.lineColor(line) or nil }
end

local function savedTowns()
	local d = plain(env.getData(mods().store.MOD_ID))
	local out = {}
	for k, v in pairs(d and type(d.towns) == "table" and d.towns or {}) do
		local n = tonumber(k)
		if n and type(v) == "string" then out[#out + 1] = n end
	end
	table.sort(out)
	return out
end

local function runState(args, ctx)
	local M = mods()
	local a, err = M.proto.check("state", args)
	if not a then return nil, err end
	if a.town ~= nil then
		local okT, why = checkTown(ctx, a.town)
		if not okT then return nil, why end
	end
	return withUi(ctx, function(ui, asked) return stateOf(a, ctx, ui, asked) end)
end

-- the state answer from the window state ui (nil: no window); asked: ui
-- came from an ask, not from the window's own writes
stateOf = function(a, ctx, ui, asked)
	local M = mods()
	local any = ui -- the window's, of whichever town it shows
	local town = a.town
	if town == nil then
		if ui and ui.open and ui.town then
			town = ui.town
		else
			return { windowOpen = false, towns = ctx.array(savedTowns()), windowRead = ui and (asked and "asked" or "written") or "none",
				note = "no planner open: give town (one of towns has a saved plan)" }
		end
	end
	local okT, why = checkTown(ctx, town)
	if not okT then return nil, why end
	if ui and ui.town ~= town then ui = nil end -- the window shows another town
	local stored = M.store.load(town)
	local p = nil
	if ui and type(ui.plan) == "string" then
		-- the window's plan: newer than the save while a fresh plan is not
		-- yet saved (the save comes with the first change), and it holds the
		-- current group, which is not saved on its own
		p = M.codec.planFromText(ui.plan)
	end
	p = p or stored
	local out = M.proto.state({ town = town, name = ctx.name(town), plan = p, ui = ui, saved = stored ~= nil,
		array = ctx.array, lineInfo = function(line) return lineInfo(ctx, line) end })
	if not ui then
		out.windowTown = any and any.open and any.town or nil
	else
		out.windowTown = town
	end
	if not p and not ui then out.note = "no saved plan for this town and its planner is not open" end
	-- how the window's values were read: written by the window during a
	-- test (written), asked for once (asked), or not at all (none)
	out.windowRead = (ui and (asked and "asked" or "written")) or "none"
	return out
end

local function runResult(args)
	local M = mods()
	local a, err = M.proto.check("result", args)
	if not a then return nil, err end
	local rep = M.proto.findReport(plain(env.getData(M.proto.REP_KEY)), a.seq)
	if not rep then
		local queued = false
		for _, r in ipairs(M.proto.requests(plain(env.getData(M.proto.REQ_KEY)))) do
			if r.seq == a.seq then queued = true end
		end
		if not queued then
			return nil, "no request " .. string.format("%d", a.seq) .. " (or older than the last " .. M.proto.KEPT .. ")"
		end
		return { seq = a.seq, pending = true, note = "not taken yet: a town window or the planner must be open" }
	end
	if rep.taken then return { seq = a.seq, pending = true, note = "taken, not finished yet" } end
	local res, why = M.proto.answer(rep)
	if not res then return nil, why end
	return res
end

-- What the window side caught and how far opening the window came
-- (diag.lua): written from the react Lua state, so it is there after a UI
-- reload too. boot tells the Lua states apart (a new one after each reload).
local function runErrors(args, ctx)
	local M = mods()
	local a, err = M.proto.check("errors", args)
	if not a then return nil, err end
	local raw = plain(env.getData(M.diag.KEY))
	local d = M.diag.read(raw)
	local out = { errors = ctx.array(d.errors), marks = ctx.array(d.marks), boots = ctx.array(d.boots),
		last = d.last, at = d.at, boot = raw and type(raw.boot) == "string" and raw.boot or nil,
		now = env.wallTime() }
	if raw == nil then
		out.note = "nothing written yet: the window side writes a failure (or, after the first request, the marks) while a town window or the planner is open, and at the end of a build"
	end
	return out
end

-- The open planner's tram track, as the window last wrote it (the
-- reservation and the last build's result: e2e_bridge.snapshot's track).
local function runTrack(args, ctx)
	local M = mods()
	local a, err = M.proto.check("track", args)
	if not a then return nil, err end
	-- the window state as written during a test, or asked for once
	return withUi(ctx, function(ui) return trackOf(ctx, ui) end)
end

trackOf = function(ctx, ui)
	if not (ui and ui.open and type(ui.track) == "table") then
		return nil, "no planner open (a town window or the planner must be open)"
	end
	local t = ui.track
	local function list(v) return ctx.array(type(v) == "table" and v or {}) end
	local run = type(t.lastRun) == "table" and t.lastRun or nil
	return { town = ui.town, want = t.want, year = t.year, lay = list(t.lay), laid = list(t.laid), noWay = t.noWay,
		groups = type(t.groups) == "table" and t.groups or {}, problems = list(t.problems),
		-- the tram depots read ({id, x, y, nodes, past, read}): docs/e2e.md
		-- has named them since the depots came, but they were left out
		-- here (spec 11.22's e2e reads them)
		depots = list(t.depots),
		lastRun = run and { want = run.want, total = run.total, laid = run.laid, cost = run.cost, noWay = run.noWay,
			failed = list(run.failed) } or nil }
end

-- The plan's built lines next to the game's (e2e_proto.linestops): the
-- plan as state reads it, the lines' stops from the engine now.
local function runLineStops(args, ctx)
	local M = mods()
	local a, err = M.proto.check("linestops", args)
	if not a then return nil, err end
	if a.town ~= nil then
		local okT, why = checkTown(ctx, a.town)
		if not okT then return nil, why end
	end
	return withUi(ctx, function(ui) return lineStopsOf(a, ctx, ui) end)
end

-- the linestops answer from the window state ui (nil: no window)
lineStopsOf = function(a, ctx, ui)
	local M = mods()
	local town = a.town
	if town == nil then
		if ui and ui.open and ui.town then
			town = ui.town
		else
			return { windowOpen = false, towns = ctx.array(savedTowns()),
				note = "no planner open: give town (one of towns has a saved plan)" }
		end
	end
	local okT, why = checkTown(ctx, town)
	if not okT then return nil, why end
	if ui and ui.town ~= town then ui = nil end
	if ui and not ui.open then ui = nil end
	local p = nil
	if ui and type(ui.plan) == "string" then p = M.codec.planFromText(ui.plan) end
	p = p or M.store.load(town)
	local R = M.read
	return M.proto.linestops({ town = town, name = ctx.name(town), plan = p, group = a.group,
		mapRoutes = ui and type(ui.routes) == "table" and ui.routes or nil, array = ctx.array,
		lineStops = function(line) return R.exists(line) and R.lineStops(line) or nil end,
		lineName = function(line) return R.lineName(line) end })
end

-- Leaves one ask for the window and waits for its answer in DUMP_KEY:
-- done(entry) or done(nil, why). Works at any time, also in the player's
-- own game with no test running: a window that is open
-- answers it once (e2e_bridge takeAsk), and nothing starts writing every
-- second. Waits with the engine command that does nothing (e2e.tick), the
-- only way to a later call in this state; the probe does not hold a reads
-- command back from ctx.sendCommand (remote_modext.lua). Once read, the ask
-- is marked done, so the window never answers it again.
-- There is one ask: while another read waits on its own, this one returns
-- done(nil, why, true) at once, rather than taking its place (the earlier
-- read then waited for an answer that was never coming and ran out with a
-- wrong reason). An ask left not done for longer than any read waits (a
-- read cut off, a save loaded) is no longer in the way, nor is one with no
-- time of its own: without it nothing tells whether it still waits, and
-- blocking on it could block every read for good.
local ASK_BUSY_WALL = 10     -- seconds (os.time): more than PICKUP and a tick's lag
local function ask(ctx, op, a, pickup, done)
	local M = mods()
	local other = plain(env.getData(M.proto.ASK_KEY))
	local now = env.wallTime()
	if type(other) == "table" and type(other.seq) == "number" and other.done ~= true
		and type(other.wall) == "number"
		and not (type(now) == "number" and math.abs(now - other.wall) > ASK_BUSY_WALL) then
		return done(nil, string.format("another read (%s) is in progress: send this one again when it has "
			.. "finished", tostring(other.op)), true)
	end
	local seq = nextSeq()
	local okW, errW = env.setData(M.proto.ASK_KEY, { v = M.proto.VERSION, seq = seq, op = op, args = a,
		wall = env.wallTime() })
	if not okW then return done(nil, "could not write the ask: " .. tostring(errW)) end
	local started = ctx.appTime()
	local inSend, over = false, false
	local function finish(d, why)
		if over then return end
		over = true
		-- only this read's own ask: a later one in its place stays for the
		-- window to answer
		local cur = plain(env.getData(M.proto.ASK_KEY))
		if type(cur) == "table" and cur.seq == seq then
			env.setData(M.proto.ASK_KEY, { v = M.proto.VERSION, seq = seq, done = true })
		end
		return done(d, why)
	end
	local function check()
		if over then return end
		local d = plain(env.getData(M.proto.DUMP_KEY))
		if d and d.seq == seq then
			-- the answer goes from the save data at once (the window's
			-- DUMP_KEEP stub stays as the fallback): a player who saves
			-- right after a read, with the window closed, keeps none of it.
			-- The one write to the window's key from this side; the window
			-- writes a seq once only, so the two never cross
			env.setData(M.proto.DUMP_KEY, { v = M.proto.VERSION, seq = seq, cleared = true })
			return finish(d)
		end
		if ctx.appTime() - started > pickup then
			return finish(nil, string.format("no answer from the planner in %g s (a town window or the planner "
				.. "must be open)", pickup))
		end
		if inSend then return finish(nil, "the engine answered at once: nothing to wait with, send it again") end
		inSend = true
		local okC, cmd = pcall(env.tickCmd)
		local sent = okC and ctx.sendCommand(cmd, function() check() end)
		inSend = false
		if not sent then return finish(nil, "nothing to wait for the window's answer with") end
	end
	check()
end

-- series and paths: the window's answer, with the track of each street now
-- (paths) read here from the engine.
local function askAndWait(ctx, name, a)
	local M = mods()
	local ui = windowState(ctx)
	if ui and not ui.open then
		return nil, "the planner is not open (a town window is): open it first"
	end
	local finish = ctx.defer()
	local pickup = math.min(M.proto.PICKUP, math.max(1, (ctx.timeout or 20) - 2))
	ask(ctx, name, a, pickup, function(d, why)
		if not d then return finish(nil, why) end
		if d.error ~= nil then return finish(nil, tostring(d.error)) end
		if type(d.result) ~= "table" then return finish(nil, "the window's answer is not there (cleared)") end
		local res = d.result
		if name == "paths" then
			local R = M.read
			local now = {}
			for _, g in ipairs(res.groups or {}) do
				for _, st in ipairs(g.streets or {}) do
					if now[st.edge] == nil then now[st.edge] = R.edgeTrack(st.edge) or "gone" end
					st.now = now[st.edge]
				end
			end
		end
		-- counts is an object, also when empty
		return finish(M.proto.arrays(res, ctx.array, 0, { counts = true }))
	end)
end

-- flowstate: the blink's settings and the planner map's last draw of it
-- (spike, e2e_bridge.flowState); maprect and calibstate: the map's widgets
-- as laid out and the calibration (e2e_bridge.mapRect, calibState);
-- layoutrect: the window's columns (e2e_bridge.layoutRect, BHP-34);
-- fillstate: the range fill (e2e_bridge.fillState); mousetrace: the group
-- list's mouse events (e2e_bridge.mouseTrace, BHP-44). Asked for once as
-- series is, but also with no planner open: a town window answers with the
-- settings alone.
-- objects: the fields whose table is an object even when empty (proto.arrays;
-- mousetrace's counts and moved, read by part name)
local function windowReading(name, objects)
	return function(args, ctx)
		local M = mods()
		local a, err = M.proto.check(name, args)
		if not a then return nil, err end
		local finish = ctx.defer()
		local pickup = math.min(M.proto.PICKUP, math.max(1, (ctx.timeout or 20) - 2))
		ask(ctx, name, a, pickup, function(d, why)
			if not d then return finish(nil, why) end
			if d.error ~= nil then return finish(nil, tostring(d.error)) end
			if type(d.result) ~= "table" then return finish(nil, "the window's answer is not there (cleared)") end
			return finish(M.proto.arrays(plain(d.result), ctx.array, 0, objects))
		end)
	end
end

-- trace: the record of the planner's own Lua state (trace.lua, BHP-67),
-- asked for once as mousetrace is (a town window or the planner answers),
-- and this state's own record beside it (script: what read.log wrote here,
-- the GUI script's). Answers also with no window open: window is
-- then nil and windowWhy says why.
local function runTrace(args, ctx)
	local M = mods()
	local a, err = M.proto.check("trace", args)
	if not a then return nil, err end
	local finish = ctx.defer()
	local pickup = math.min(M.proto.PICKUP, math.max(1, (ctx.timeout or 20) - 2))
	ask(ctx, "trace", a, pickup, function(d, why)
		local out = { script = M.trace.read(a) }
		if not d then
			out.windowWhy = why
		elseif d.error ~= nil then
			out.windowWhy = tostring(d.error)
		elseif type(d.result) ~= "table" then
			out.windowWhy = "the window's answer is not there (cleared)"
		else
			out.window = plain(d.result)
		end
		return finish(M.proto.arrays(out, ctx.array, 0, {}))
	end)
end

-- The window state for state and linestops: the one the window writes
-- while a test runs, or else asked for once (an open window answers it
-- within a poll; with none open, after ASK_PICKUP, nil). fn(ui) returns the
-- answer (res, err); returns that at once or defers it.
withUi = function(ctx, fn)
	local ui = windowState(ctx)
	if ui then return fn(ui, false) end
	local M = mods()
	local finish = ctx.defer()
	-- within the probe's own timeout, so the plan's answer still comes
	local pickup = math.min(M.proto.ASK_PICKUP, math.max(0.5, (ctx.timeout or 20) - 1))
	ask(ctx, "ui", {}, pickup, function(d, why, busy)
		-- another read waiting: not an answer from the plan alone, which
		-- would say no window is open
		if busy then return finish(nil, why) end
		local u = d and type(d.result) == "table" and plain(d.result) or nil
		local okF, res, err = pcall(fn, u, true)
		if not okF then return finish(nil, "the command raised an error: " .. tostring(res)) end
		return finish(res, err)
	end)
end

local function reading(name)
	return function(args, ctx)
		local M = mods()
		local a, err = M.proto.check(name, args)
		if not a then return nil, err end
		return askAndWait(ctx, name, a)
	end
end

-- Leaves the request, then waits for its report. finish(result) or
-- finish(nil, message).
local function sendAndWait(ctx, name, a)
	local M = mods()
	local seq = nextSeq()
	local okW, errW = env.setData(M.proto.REQ_KEY,
		M.proto.withRequest(plain(env.getData(M.proto.REQ_KEY)), { seq = seq, op = name, args = a, wall = env.wallTime() }))
	if not okW then return nil, "could not write the request: " .. tostring(errW) end
	local finish = ctx.defer()
	local started = ctx.appTime()
	local pickup = math.min(M.proto.PICKUP, math.max(1, (ctx.timeout or 20) - 2))
	-- a request the window took but answers later (open, close: the window
	-- comes or goes on a later frame)
	local limit = math.max(pickup, (ctx.timeout or 20) - 2)
	local inSend = false
	local function queued(why)
		return finish({ seq = seq, command = name, queued = true,
			note = why .. "; read its report with: mod " .. MOD .. " result '{\"seq\": " .. string.format("%d", seq) .. "}'" })
	end
	local function check()
		local rep = M.proto.findReport(plain(env.getData(M.proto.REP_KEY)), seq)
		if rep and not rep.taken then
			local res, why = M.proto.answer(rep)
			return finish(res, why)
		end
		if rep and ctx.appTime() - started > limit then return queued("taken, not finished yet") end
		if not rep and ctx.appTime() - started > pickup then
			-- nobody took it: taken back, so it does not run later by surprise
			env.setData(M.proto.REQ_KEY, M.proto.withoutRequest(plain(env.getData(M.proto.REQ_KEY)), seq))
			return finish(nil, string.format("no answer from the planner in %g s: a town window or the planner "
				.. "must be open to take the command (tf3ctl window --town ...)", pickup))
		end
		-- the engine answered within sendCommand: no later frame to wait for
		if inSend then return queued("sent") end
		inSend = true
		local okC, cmd = pcall(env.tickCmd)
		local sent = okC and ctx.sendCommand(cmd, function() check() end)
		inSend = false
		if not sent then return queued("sent, but nothing to wait with") end
	end
	check()
end

local function changing(name)
	return function(args, ctx)
		local M = mods()
		local a, err = M.proto.check(name, args)
		if not a then return nil, err end
		if a.town ~= nil then
			local okT, why = checkTown(ctx, a.town)
			if not okT then return nil, why end
		end
		return sendAndWait(ctx, name, a)
	end
end

-- The occupancy record (spec 11.40): kept by the GUI script, whose Lua
-- state this runs in, so read here with no window (in the
-- player's own game too). The old residents' key (spec 11.42) is read for
-- its lastTime only: the record that wrote it is gone, so it must not move.
local RESIDENTS_KEY = "hummer_bus_hub_planner.residents"
local function runOcc(args, ctx)
	local M = mods()
	local a, err = M.proto.check("occ", args)
	if not a then return nil, err end
	local out = occgui().view(a)
	local old = plain(env.getData(RESIDENTS_KEY))
	out.residentsKey = { there = old ~= nil,
		lastTime = type(old) == "table" and type(old.meta) == "table" and old.meta.lastTime or nil }
	return M.proto.arrays(out, ctx.array, 0, { failures = true, meta = true })
end

-- occpause, occfill: the test maps' (tagged changes); they change the
-- record of this Lua state only, not through the window
local function runOccPause(args)
	local M = mods()
	local a, err = M.proto.check("occpause", args)
	if not a then return nil, err end
	local changed = occgui().setPaused(a.on)
	return { changed = changed, paused = a.on }
end

local function runOccFill(args)
	local M = mods()
	local a, err = M.proto.check("occfill", args)
	if not a then return nil, err end
	local n, why = occgui().fill(a.n, a.stops or 12)
	if not n then return nil, why end
	return { fake = n, stops = a.stops or 12 }
end

-- The command table: e2e_proto.COMMANDS, with what runs each.
local RUNS = { state = runState, result = runResult, errors = runErrors, track = runTrack, linestops = runLineStops,
	series = reading("series"), paths = reading("paths"), reach = reading("reach"), coverstat = reading("coverstat"), flowstate = windowReading("flowstate"),
	maprect = windowReading("maprect"), calibstate = windowReading("calibstate"), gamebarstate = windowReading("gamebarstate"), jumpshow = windowReading("jumpshow"), layoutrect = windowReading("layoutrect"),
	fillstate = windowReading("fillstate"), trace = runTrace, mousetrace = windowReading("mousetrace", { counts = true, moved = true }),
	vanillaprobe = windowReading("vanillaprobe", { names = true, types = true }),
	occ = runOcc, occpause = runOccPause, occfill = runOccFill }
local commands = {}
for name, spec in pairs(proto.COMMANDS) do
	commands[name] = { tag = spec.tag, description = spec.description, run = RUNS[name] or changing(name) }
end

return {
	api = 1,
	commands = commands,
	-- for the unit tests only
	_test = { env = env, plain = plain, reset = function() L = nil; seqBase = nil; seqN = 0 end },
}
