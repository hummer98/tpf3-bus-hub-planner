-- Bus Hub Planner: the button in the game bar at the bottom of the screen
-- (bhp_gamebar.script.lua), which opens the planner for the town nearest
-- the screen's centre. The user (2026-12-11): opening the planner took the
-- town's label, a click, and a scroll to the end of the town window; a button
-- at the bottom of the main screen opens the planner of the town round the
-- camera's middle. The town window's own open button stays.
--
-- One press (gamebar.press), the button's and the e2e's gamebar command's
-- alike:
--   the town whose centre (read.center, as the planner reads a town) is
--   nearest the camera's x, y (api.gui.camera.getCameraData);
--   the planner closed: it opens on that town;
--   open on that town: it closes;
--   open on another town: it opens again on that town (ui.open replaces
--   the window, as an open from another town's window does).
--   No town at all: nothing.
-- What the press found and did is kept (gamebar.last, the e2e's
-- gamebarstate) and is one debug entry of the record (trace kind
-- "gamebar.press"); a failure is a read.log line as well.
--
-- The plugin gets no gameCtx (GameBarInfoDisplayExtension is a
-- RegisterExtensionPoint0, TF3 notes/gui): ui.open is given a table with
-- base's default window container (game_react_globals), the one ref the
-- town window's gameCtx.windowContainer holds too [ソース: main/game.tl,
-- game_react_globals.tl]. ui.lua reads nothing else of a gameCtx.
local trace = require "hummer_bus_hub_planner::/gui/bus_hub_planner/trace.lua"

local gamebar = {}

gamebar.BUTTON_ID = "hummer_bus_hub_planner.gamebar_button"
-- base's bus and tram (hud/icons; base/_content.json has the @2x file
-- only, called without @2x as base calls its icons). Not the game bar's
-- vehicle_bus_30: base's road construction button in the same bar has it
-- (game_bar.tl 856-865), two buses would tell apart by the tooltip only
gamebar.ICON = "::/gui/hud/icons/relation_bus_tram_32.tga"

local function read()
	return require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_read.lua"
end

-- The game, replaceable for the unit tests.
gamebar.env = {
	-- x, y of the camera's target (the screen's centre on the ground)
	camera = function()
		local cd = api.gui.camera.getCameraData()
		return cd.x, cd.y
	end,
	-- every town entity
	towns = function()
		local list = {}
		api.engine.forEachEntityWithComponent(function(e) list[#list + 1] = e end, api.type.ComponentType.TOWN)
		return list
	end,
	center = function(town) return read().center(town) end,
	name = function(town) return read().name(town) end,
	log = function(key, msg, level, data) return read().log(key, msg, level, data) end,
	ui = function() return require("hummer_bus_hub_planner::/gui/bus_hub_planner/ui.lua").get() end,
	-- the planner the bridge knows as drawn ({ token = the open's serial,
	-- town }), nil once its recipe unmounted (ui.lua's Planner onUnmount)
	planner = function() return require("hummer_bus_hub_planner::/gui/bus_hub_planner/e2e_bridge.lua").planner end,
	-- base's window container ref, nil when there is none (or expired)
	windowContainer = function()
		local globals = ug_require "::/gui/main/game_react_globals.tl"
		local wc = globals.getDefaultWindowContainer()
		if wc == nil or wc:hasExpired() then return nil end
		return wc
	end,
	-- fn run later on the main thread, in base's join queue (react.lua
	-- enqueueJoin): the planner's render and unmount call sync, and the
	-- button's state is set from the queue, as the planner's own joins set
	-- its rev (ui.lua liveRefresh)
	defer = function(fn)
		local react = ug_require "::/gui/main/react.lua"
		react.enqueueJoin(fn, "BhpGameBar:shown")
	end,
	isMapEditor = function()
		local ok, r = pcall(function() return api.gui.game.isMapEditor() end)
		return ok and r == true
	end,
	wallTime = function()
		local ok, t = pcall(os.time)
		return ok and t or nil
	end,
}

-- The town in towns (a list of ids) whose centre is nearest x, y: town,
-- its distance (m), and how many had no centre to read. A tie goes to the
-- lower id. nil when no town has a centre.
function gamebar.nearest(towns, center, x, y)
	local best, bestD2, skipped = nil, nil, 0
	for _, t in ipairs(towns or {}) do
		local ok, cx, cy = pcall(center, t)
		if ok and type(cx) == "number" and type(cy) == "number" then
			local d2 = (cx - x) ^ 2 + (cy - y) ^ 2
			if bestD2 == nil or d2 < bestD2 or (d2 == bestD2 and t < best) then
				best, bestD2 = t, d2
			end
		else
			skipped = skipped + 1
		end
	end
	return best, bestD2 and math.sqrt(bestD2) or nil, skipped
end

-- What a press does with the planner's open town (nil: closed):
-- "open", "close" or "switch".
function gamebar.decide(openTown, town)
	if openTown == nil then return "open" end
	if openTown == town then return "close" end
	return "switch"
end

-- The last press's result (gamebarstate), nil before the first.
gamebar.last = nil
local seq = 0

------------------------------------------------------------------------
-- The highlight (the user, 2026-12-12): the button is drawn checked while the
-- planner is shown.
--
-- Shown is what a press takes as open (shownOf below): ui's current, while
-- the window it opened is drawn (the bridge's planner has its serial).
-- Every way the planner comes or goes passes the bridge's setPlanner (the
-- planner's render) or clearPlanner (its window's onClose: x, the button,
-- ui.close; the planner's unmount: a window taken away without onClose),
-- and both call sync. An open from the town window or the button is a
-- render of the new planner; a switch renders it with the new serial. So
-- nothing is read each frame: sync runs on those calls only, compares, and
-- only a change wakes the button (one join, one draw of the button).
--
-- gamebar.shown: the town the planner is shown on (nil: not shown), as
-- last synced. gamebar.drawn: what the button last drew ({ checked, seq,
-- town }), for the e2e's gamebarstate.
------------------------------------------------------------------------
gamebar.shown = nil
gamebar.drawn = nil
local shownSeq = 0
local listeners = {}

-- The open the planner is shown on, given ui: current ({ serial, town })
-- while its window is drawn, else nil; and the town of a current whose
-- window is gone (stale), else nil. ui.current is cleared by the window's
-- onClose only; a window taken away without it (whether base's close-all
-- calls onClose is not on record) leaves it set (the review of 1257559).
local function shownOf(env, ui)
	local okCur, cur = pcall(ui.current)
	if not okCur or type(cur) ~= "table" then return nil, nil end
	local okP, p = pcall(env.planner)
	if okP and type(p) == "table" and p.token == cur.serial then return cur, nil end
	return nil, cur.town
end

-- The button's recipe: fn is called (from the join queue) when shown
-- changes. key: one per mounted button (it draws again on each call).
function gamebar.listen(key, fn)
	if key ~= nil then listeners[key] = fn end
end
function gamebar.unlisten(key)
	if key ~= nil then listeners[key] = nil end
end

-- Reads shown again (why: what called it, for the record). A change is
-- kept and handed to the listeners through env.defer, where it is
-- recorded too (trace kind gamebar.shown, debug): sync runs in the
-- planner's recipe body, which calls no game function (the record reads
-- the game's clock). Returns whether it changed.
function gamebar.sync(why)
	local env = gamebar.env
	local okU, ui = pcall(env.ui)
	local town = nil
	if okU and type(ui) == "table" then
		local cur = shownOf(env, ui)
		town = cur and cur.town or nil
	elseif not okU then
		pcall(env.log, "gamebar.sync", "game bar button: the planner did not load: " .. tostring(ui), "warn",
			{ what = "the game bar button's highlight", got = tostring(ui) })
	end
	if town == gamebar.shown then return false end
	gamebar.shown = town
	shownSeq = shownSeq + 1
	local entry = { town = town, why = why, seq = shownSeq }
	local okD, err = pcall(env.defer, function()
		pcall(trace.add, "gamebar.shown", entry)
		for _, fn in pairs(listeners) do pcall(fn) end
	end)
	if not okD then
		pcall(env.log, "gamebar.defer", "game bar button: the highlight's draw was not queued: " .. tostring(err), "warn",
			{ what = "the game bar button's highlight", town = town, got = tostring(err) })
	end
	return true
end

-- The button's class for shown (the CSS in bhp.css.lua): bhp-gamebar, and
-- bhp-gamebar-checked while the planner is shown. Not base's "checked":
-- that is what base's ToolButton and ToggleButton set themselves, and the
-- button is a plain Button (its onClick is the press).
gamebar.CLASS = "bhp-gamebar"
gamebar.CLASS_CHECKED = "bhp-gamebar-checked"
function gamebar.classFor(shown)
	if shown ~= nil then return gamebar.CLASS .. ", " .. gamebar.CLASS_CHECKED end
	return gamebar.CLASS
end

-- What the button drew (its recipe calls it on each draw).
function gamebar.noteDrawn(checked)
	local d = gamebar.drawn or { draws = 0 }
	gamebar.drawn = { checked = checked == true, town = gamebar.shown, draws = d.draws + 1, shownSeq = shownSeq }
end

local function round(v)
	if type(v) ~= "number" then return nil end
	return math.floor(v * 10 + 0.5) / 10
end

-- One press. Returns { seq, at, action ("open", "close", "switch", "none",
-- "failed"), camera = { x, y }, town, townName, dist, from (the town the
-- planner was open on), towns (how many), skipped (no centre), why }.
-- Main thread (a button's onClick, the bridge's poll).
function gamebar.press()
	local env = gamebar.env
	seq = seq + 1
	local r = { seq = seq, at = env.wallTime(), action = "none" }
	local function fail(key, why, level)
		r.action, r.why = "failed", why
		pcall(env.log, key, "game bar button: " .. why, level or "error",
			{ what = "the game bar button", town = r.town, camera = r.camera, got = why })
	end
	local okC, x, y = pcall(env.camera)
	if not okC or type(x) ~= "number" or type(y) ~= "number" then
		fail("gamebar.camera", "camera not read: " .. tostring(okC and "no x, y" or x))
	else
		r.camera = { x = round(x), y = round(y) }
		local okT, towns = pcall(env.towns)
		if not okT or type(towns) ~= "table" then
			fail("gamebar.towns", "towns not read: " .. tostring(towns))
		else
			r.towns = #towns
			local town, dist, skipped = gamebar.nearest(towns, env.center, x, y)
			r.skipped = skipped > 0 and skipped or nil
			if not town then
				-- a map with no town: nothing to open (not a failure)
				r.why = #towns == 0 and "no towns" or "no town centre read"
			else
				r.town, r.dist = town, round(dist)
				local okN, name = pcall(env.name, town)
				r.townName = okN and name or nil
				local okU, ui = pcall(env.ui)
				if not okU then
					fail("gamebar.ui", "the planner did not load: " .. tostring(ui))
				else
					-- the town the planner is open on (shownOf, the
					-- highlight's too): a current whose window is gone is
					-- taken as closed, or the press would close nothing
					local cur, stale = shownOf(env, ui)
					r.stale = stale
					r.from = cur and cur.town or nil
					local action = gamebar.decide(r.from, town)
					if action == "close" then
						local okX, closed = pcall(ui.close)
						if not okX then
							fail("gamebar.close", "close failed: " .. tostring(closed))
						elseif closed then
							r.action = "close"
						else
							r.why = "no window to close"
						end
					else
						local wc = env.windowContainer()
						if wc == nil then
							fail("gamebar.window", "no window container to open the planner in")
						else
							-- ui.open raises; the error is this press's
							local okO, err = pcall(ui.open, { windowContainer = wc }, town)
							if okO then
								r.action = action
							else
								fail("gamebar.open", "open failed: " .. tostring(err))
							end
						end
					end
				end
			end
		end
	end
	gamebar.last = r
	pcall(trace.add, "gamebar.press", r)
	return r
end

-- For the unit tests: a fresh state.
function gamebar.reset()
	gamebar.last = nil
	seq = 0
	gamebar.shown = nil
	gamebar.drawn = nil
	shownSeq = 0
	listeners = {}
end

return gamebar
