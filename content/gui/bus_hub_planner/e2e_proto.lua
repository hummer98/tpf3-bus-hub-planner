-- Bus Hub Planner: the hand-over between the remote probe's commands
-- (content/remote_probe_ext.lua, in the probe's guiUpdate Lua state) and the
-- planner window (e2e_bridge.lua, in the react Lua state). Pure Lua: the
-- argument checks, the request and report lists and the shape of the state
-- answer, so the unit tests cover them without the game.
--
-- Why a hand-over at all: the probe runs a mod's commands in the GUI script's
-- Lua state, and react recipes cannot load there
-- (react.RegisterRecipe fails in that state); the window, its
-- model and the Undo history live only in the react state. The two states
-- share the game's GUI save data, which the probe's own speed control uses
-- the same way (one key written by each side).
local plan = require "hummer_bus_hub_planner::/gui/bus_hub_planner/plan.lua"
local present = require "hummer_bus_hub_planner::/gui/bus_hub_planner/present.lua"
local weights = require "hummer_bus_hub_planner::/gui/bus_hub_planner/weights.lua"

local proto = {}

-- written by the probe's side (requests) and by the window's side (reports
-- and what the window shows); never the same key from both
proto.REQ_KEY = "hummer_bus_hub_planner.e2e.req"
proto.REP_KEY = "hummer_bus_hub_planner.e2e.rep"
proto.VERSION = 1
proto.KEPT = 10              -- requests and reports kept in each list
proto.STALE_WALL = 30        -- seconds (os.time) after which a request is not run (a save loaded later)
proto.HEARTBEAT = 1          -- seconds between two writes of an unchanged window state
proto.UI_STALE = 5           -- seconds without a write after which the window state is taken as gone
proto.PICKUP = 5             -- seconds the probe's side waits for the window side to take a request
proto.ACTIVE = 600           -- seconds (os.time) after the newest request during which the window state is written
-- The read-only commands and what only the window has (series, paths, and
-- the window state for state and linestops when the window is not writing
-- it): the probe's side leaves one ask (ASK_KEY), and the window's side
-- answers it once in DUMP_KEY, also when no test runs, so they work in the
-- player's own game without a changing command first.
-- Neither key is a request: an ask does not make the window write for
-- ACTIVE seconds, and the heartbeat never carries the dump. The probe's
-- side marks its ask done once read; after DUMP_KEEP seconds the window
-- puts a stub in place of the dump, so the save keeps neither's content.
proto.ASK_KEY = "hummer_bus_hub_planner.e2e.ask"
proto.DUMP_KEY = "hummer_bus_hub_planner.e2e.dump"
proto.DUMP_KEEP = 30         -- seconds (application time) a dump stays in the GUI save data
proto.DUMP_OPS = { series = true, paths = true, reach = true, coverstat = true }
-- seconds the probe's side waits for the window state asked by state and
-- linestops: the window polls every 0.25 s, and without a window open no
-- answer comes, so state answers from the plan alone soon after
proto.ASK_PICKUP = 2

------------------------------------------------------------------------
-- argument checks
------------------------------------------------------------------------

local function whole(v)
	return type(v) == "number" and v == v and v % 1 == 0 and v > -2 ^ 53 and v < 2 ^ 53
end

-- one argument kind: returns the value (normalised) or nil and why
local KINDS = {}
function KINDS.entity(v)
	if not whole(v) or v < 0 then return nil, "a whole number from 0 (an entity id)" end
	return v
end
function KINDS.stop(v)
	if type(v) ~= "string" or not (v:match("^n%d+$") or v:match("^g%d+$")) then
		return nil, 'a stop id as the state answer lists it ("n3", "g12345")'
	end
	return v
end
-- where a dragged stop is dropped (drop): a stop id, or "hub" (the hub's
-- row, which takes no drop)
function KINDS.onto(v)
	if v == "hub" then return v end
	if KINDS.stop(v) then return v end
	return nil, 'a stop id as the state answer lists it ("n3", "g12345"), or "hub"'
end
-- a drop's target row: a stop's (KINDS.onto), or a waypoint row's wp
-- (plan.waypointKey, groups[].rows[] kind "waypoint"; spec 11.30: no place
-- to drop a stop, the answer's why says so)
function KINDS.droponto(v)
	if KINDS.onto(v) then return v end
	if type(v) == "string" and v:find("|", 1, true) then return v end
	return nil, 'a stop id as the state answer lists it ("n3", "g12345"), "hub", or a waypoint row\'s wp'
end
-- a group's name as typed: any text, "" too (its number's name again)
function KINDS.text(v)
	if type(v) ~= "string" then return nil, "a text" end
	return v
end
function KINDS.group(v)
	if not whole(v) or v < 0 then return nil, "a group id from 0, as the state answer lists it" end
	return v
end
function KINDS.positive(v)
	if not whole(v) or v < 1 then return nil, "a whole number from 1" end
	return v
end
local function enum(values)
	local set, text = {}, {}
	for _, x in ipairs(values) do
		set[x] = true
		text[#text + 1] = tostring(x)
	end
	return function(v)
		if set[v] == nil then return nil, "one of " .. table.concat(text, ", ") end
		return v
	end
end
-- a part of a colour (r, g, b of setcolor), 0..1 as the game's
function KINDS.unit(v)
	if type(v) ~= "number" or v ~= v or v < 0 or v > 1 then return nil, "a number from 0 to 1" end
	return v
end
-- a drag's pixels on the map (either way; a few views at most)
function KINDS.pixels(v)
	if type(v) ~= "number" or v ~= v or v < -5000 or v > 5000 then return nil, "a number of pixels from -5000 to 5000" end
	return v
end
-- presses of the map's + (from 1) or - (to -1); 20 either way spans more
-- than geometry's MIN_ZOOM..MAX_ZOOM
function KINDS.steps(v)
	if not whole(v) or v == 0 or v < -20 or v > 20 then
		return nil, "a whole number from -20 to 20, not 0 (+ zooms in, - out)"
	end
	return v
end
-- a seq of the mouse trace's (mousetrace's after): from 0
function KINDS.seq(v)
	if not whole(v) or v < 0 then return nil, "a whole number from 0 (a seq the mousetrace answer gave)" end
	return v
end
KINDS.option = enum({ 1, 2, 3 })
-- coverstat: the bands (coverstat.MAX_BANDS), the buildings listed
-- (coverstat.MAX_LIST), their order and which stops they are missed by
function KINDS.bands(v)
	if not whole(v) or v < 1 or v > 10 then return nil, "a whole number from 1 to 10" end
	return v
end
-- trace: how many entries (trace.KEPT), which kinds ("build,ui": kind
-- names and their prefixes, trace.lua)
function KINDS.tracen(v)
	if not whole(v) or v < 1 or v > 500 then return nil, "a whole number from 1 to 500" end
	return v
end
function KINDS.tracekinds(v)
	if type(v) ~= "string" or #v > 200 or not v:match("^[%w%._,]+$") then
		return nil, "kind names joined by commas (letters, digits, . and _)"
	end
	return v
end
function KINDS.listn(v)
	if not whole(v) or v < 0 or v > 300 then return nil, "a whole number from 0 to 300" end
	return v
end
KINDS.missedsort = enum({ "centre", "far", "cap", "gap" })
KINDS.coverset = enum({ "plan", "now" })
KINDS.item = enum({ "join", "share", "leave", "exclude", "restore", "erase", "unerase", "unmove", "newgroup", "hub",
	"hubskip", "hubcall", "close" })
-- a place on the map in metres (the town's own coordinates)
function KINDS.metres(v)
	if type(v) ~= "number" or v ~= v or v < -1e6 or v > 1e6 then return nil, "a number of metres" end
	return v
end
-- the button that drags the map (controls.BUTTONS)
KINDS.button = enum({ "right", "left" })
KINDS.kind = enum({ "p2p", "loop1", "loop" })
KINDS.mode = enum({ "bus", "tram" })
KINDS.segname = enum({ "mode", "kind" })
-- the planner's settings (settings.lua ITEMS; "all" with "default": put back)
KINDS.settingkey = enum({ "fardepot", "grow", "turn", "all" })
KINDS.settingvalue = enum({ "1", "2", "5", "none", "loop1", "p2p", "cw", "ccw", "default" })
-- the lines tab's Buttons the e2e presses through the click's function
-- (buttonpress, BHP-88)
KINDS.pressbutton = enum({ "add", "replace", "build" })
-- the vehicle row menu's lines (spec 11.72, vehmenu.ITEMS)
KINDS.vmenuitem = enum({ "sell", "replace", "sendCurrent", "sendLast" })
-- a group's route (spec 3.9, 11.36, weights.lua): Vanilla or BHP, and a
-- weight's level 0..3 (無視・弱・中・強)
KINDS.routemode = enum({ "vanilla", "bhp" })
KINDS.level = enum({ 0, 1, 2, 3 })
KINDS.delta = enum({ 1, -1 })
KINDS.list = enum({ "stops", "vehicles" })
-- the consists' lists (spec 3.5 6) and a line row of a group both ways
KINDS.vkind = enum({ "bus", "tram" })
KINDS.lane = enum({ "cw", "ccw" })
-- what the consist window's e2e command does (consist_picker/window.lua act)
KINDS.consistwhat = enum({ "new", "edit", "copy", "delete", "answer", "show", "sort", "add", "more", "less", "flip", "move", "name",
	"save", "use", "back" })
KINDS.consistcol = enum({ "capacity", "topSpeed", "length", "price" })
KINDS.rowplace = enum({ "before", "after" })
-- a consist's key as state.consists lists it: model ids in order, "id,id"; a
-- tram's saved one "saved:<id>", the one not saved "once"
function KINDS.consistkey(v)
	if v == "once" or type(v) == "string" and v:match("^saved:%d+$") then return v end
	if type(v) ~= "string" or not v:match("^%d+[%d,]*$") or v:match(",,") or v:match(",$") then
		return nil, 'a consist key as state.consists lists it ("1234" or "1234,1234,1240")'
	end
	return v
end
-- the right side's tabs (model.TABS)
KINDS.tab = enum({ "stops", "lines" })
-- what the open command draws (a development switch to find which part of
-- the window makes the UI reload, BHP-1): the window with one text;
-- the group list only; the map's parts without lines or markers; the map
-- with the lines; the map with the markers; everything (as the button)
proto.PARTS = { "window", "list", "map-empty", "map", "markers", "all" }
KINDS.parts = enum(proto.PARTS)
-- how a drag moves the map's lines (ui.lua PAN_MODE)
KINDS.panmode = enum({ "shift", "axis" })
-- the stops tab's range toggle
KINDS.onoff = enum({ "on", "off" })
-- the base windows with the planner button (jump.lua KINDS)
KINDS.jumpkind = enum({ "line", "vehicle", "station" })
KINDS.platformchoice = enum({ "round", "greedy" })
-- what a line on the map is (ui.lua workOutLines' descs, e2e_dump.lua);
-- range stays a kind to ask for (no line has it since spec 11.5: the
-- ranges are discs, fillstate)
proto.SERIES_KINDS = { "building", "road", "otherLine", "route", "stopRect", "track", "range", "endBar", "hover",
	"stopNumber", "marker", "oneway", "onewayEdge" }
KINDS.serieskind = enum(proto.SERIES_KINDS)
function KINDS.flag(v)
	if type(v) ~= "boolean" then return nil, "true or false" end
	return v
end
-- the occupancy record's e2e (spec 11.40, occgui.lua): a line as occ
-- takes it (a line id, or a made-up line's key "fake:<n>"), occfill's
-- made-up lines (0 takes them out; 1000 is twice the plan's 500) and their
-- stops
function KINDS.occline(v)
	if whole(v) and v >= 0 then return v end
	if type(v) == "string" and v:match("^fake:%d+$") then return v end
	return nil, 'a line id (a whole number from 0) or a made-up line\'s key ("fake:3")'
end
function KINDS.occn(v)
	if not whole(v) or v < 0 or v > 1000 then return nil, "a whole number from 0 to 1000" end
	return v
end
function KINDS.occstops(v)
	if not whole(v) or v < 2 or v > 60 then return nil, "a whole number from 2 to 60" end
	return v
end
-- the side column's layout (BHP-34, BHP-35; the same list as
-- section.LAYOUT_SIDES, a test holds them together) and its heights in UI
-- px (0: back to the guess); a window is a few hundred high
KINDS.layoutside = enum({ "cap", "grow", "fixed" })
function KINDS.layoutpx(v)
	if not whole(v) or (v ~= 0 and (v < 40 or v > 2000)) then
		return nil, "a whole number of UI px from 40 to 2000, or 0 for the guess"
	end
	return v
end
-- the e2e's resize: what the window has over its opening size, UI px
-- (section.resizeLayout takes it down to its steps and limits)
function KINDS.resizepx(v)
	if not whole(v) or v < 0 or v > 2000 then return nil, "a whole number of UI px from 0 to 2000" end
	return v
end
-- the current group's blink (spike, present.FLOW): only the values a CSS
-- class exists for, and the piece length in map pixels
KINDS.flowmode = enum(present.FLOW.MODES)
KINDS.flowperiod = enum(present.FLOW.PERIODS)
KINDS.flowlow = enum(present.FLOW.LOWS)
KINDS.flowhigh = enum(present.FLOW.HIGHS)
KINDS.flowgroups = enum(present.FLOW.GROUPS)
KINDS.flowshape = enum(present.FLOW.SHAPES)
function KINDS.flowlength(v)
	local F = present.FLOW
	if type(v) ~= "number" or v ~= v or v < F.MIN_LENGTH or v > F.MAX_LENGTH then
		return nil, string.format("a number of map pixels from %g to %g", F.MIN_LENGTH, F.MAX_LENGTH)
	end
	return v
end
-- the range discs (spec 11.5, present.FILL): only the listed values, as a CSS
-- class exists for each alpha
KINDS.fillmode = enum(present.FILL.MODES)
KINDS.fillalpha = enum(present.FILL.ALPHAS)
KINDS.fillorder = enum(present.FILL.ORDERS)
KINDS.filloverflow = enum(present.FILL.OVERFLOWS)
-- fill only (BHP-33): a stop's id as state lists it, or "all" for every disc
function KINDS.fillonly(v)
	if v == "all" then return v end
	return KINDS.stop(v)
end
-- the layers' line width in map pixels (present.flowWidths)
function KINDS.flowwidth(v)
	local F = present.FLOW
	if type(v) ~= "number" or v ~= v or v < F.MIN_WIDTH or v > F.MAX_WIDTH then
		return nil, string.format("a number of map pixels from %g to %g", F.MIN_WIDTH, F.MAX_WIDTH)
	end
	return v
end

-- The commands. args: name -> { kind, required }. oneOf: exactly one of
-- these. planner: needs the planner window open. tag: as the probe's ext
-- file takes it ("reads" only reads; the others change the game).
proto.COMMANDS = {
	state = { tag = "reads", args = { town = { kind = "entity" } },
		description = "the plan of a town (or of the open planner): hub, 3 options, groups (from the game's lines at open, planner open: origin, changes, start, lineRows; skipped lines), excluded stops, Undo/Redo, lines with vehicles, models and occupancy, consists (bus and tram lists, chosen, why, readErr), lastBuy, the lines' warnings, last message, window open, the path search seen at open (pathProbe); coverage (pct, hit, n, people, total of the tabs' row and by: residents or capacity, window open)" },
	result = { tag = "reads", args = { seq = { kind = "positive", required = true } },
		description = "the report of an earlier command by its seq (when its answer came back queued)" },
	open = { tag = "changes", args = { town = { kind = "entity", required = true }, parts = { kind = "parts" } },
		description = "open the planner for a town, as the town window section's button (a town window or the planner must be open); parts (development): window, list, map-empty, map, markers, all (the default)" },
	errors = { tag = "reads", args = {},
		description = "what the window side caught and how far opening the window came: the newest 10 errors (where, error, traceback) and the steps passed (marks), also from before a UI reload" },
	close = { tag = "changes", planner = true, args = {}, description = "close the planner, as its close button" },
	option = { tag = "changes", planner = true, args = { option = { kind = "option", required = true } },
		description = "pick placement option 1-3 (60/80/95 %), as the stops tab's buttons" },
	click = { tag = "changes", planner = true, args = { stop = { kind = "stop", required = true } },
		description = "a click on a stop on the map: on the stops tab it takes up a stop still to place or one in the game no line stops at (handhold; else hand.note says why not), while adding or with one held it is a click on the map under it (handclick), else nothing but lastPick (why \"the stops tab\"), on the lines tab it makes the stop's group the current one (a stop of two groups goes round them; no plan change, no Undo step); on either tab with the menu open it only closes it (lastPick why \"menu closed\")" },
	double = { tag = "changes", planner = true, args = { stop = { kind = "stop", required = true } },
		description = "a double click on a stop: its first click (as click), then on the lines tab the double click's new group (one Undo step); on the stops tab nothing (spec 11.42)" },
	menu = { tag = "changes", planner = true,
		args = { stop = { kind = "stop", required = true }, item = { kind = "item" } },
		description = "a right click on a stop (opens its menu), and with item the entry. Stops tab: exclude / restore, erase (refused for the hub's and one lines stop at), for a marked stop only unerase or unmove. Lines tab: join (into the current group alone, unless it is that already), share (into the current group too, a stop of other groups only), leave (out of the current group only), newgroup, hub. close: the menu's x, on either tab (not in menu.items). state menu: docs/e2e.md" },
	handmode = { tag = "changes", planner = true, args = { on = { kind = "onoff", required = true } },
		description = "the stops tab's Add stops toggle on or off (the mouse's function). Answers changed and hand (state.hand)" },
	handhold = { tag = "changes", planner = true, args = { stop = { kind = "stop", required = true } },
		description = "takes up a stop still to place, or one in the game no line stops at, as a click on its mark (stops tab, not while adding); else changed false and hand.note { stop, why (line, unread, hub, building, split, marked, excluded), lines }. Answers changed and hand" },
	handaim = { tag = "changes", planner = true,
		args = { x = { kind = "metres", required = true }, y = { kind = "metres", required = true } },
		description = "while adding or with a stop held: the mouse at x, y (metres), as its move on the map; the stop to be goes to the nearest street within 40 screen px, or none. The plan stays. Answers changed (what is drawn over the map) and hand (its ghost: edge, param, x, y, why, cap, visit, newCap, newVisit)" },
	handclick = { tag = "changes", planner = true, args = { x = { kind = "metres" }, y = { kind = "metres" } },
		description = "a left click on the map while adding or with a stop held (x, y both: aimed there first; none: where last aimed): one Undo step, the game asked once whether a stop can go there. Answers changed and hand (last: ok, what = added, moved, same, or why not: taken, near, street, game, nostreet)" },
	handcancel = { tag = "changes", planner = true, args = {},
		description = "a right click on nothing: a stop held is let go where it was, adding ends; the plan stays. Answers changed and hand" },
	erase = { tag = "changes", planner = true, args = { stop = { kind = "stop", required = true } },
		description = "the stop menu's delete, one Undo step: a stop still to place goes off the plan, one in the game is marked (stops[].erase) till place deletes it; else changed false and why (hub, line with lines, unread, building, split, marked, moved). Answers changed, why, lines and hand" },
	unerase = { tag = "changes", planner = true, args = { stop = { kind = "stop", required = true } },
		description = "the menu's \"do not delete\" of a stop marked to delete, one Undo step; why \"taken\" when its street has got another stop since. Answers changed, why and hand" },
	unmove = { tag = "changes", planner = true, args = { stop = { kind = "stop", required = true } },
		description = "the menu's \"do not move\" of a stop of the game that was moved, one Undo step; why as unerase's. Answers changed, why and hand" },
	pick = { tag = "changes", planner = true,
		args = { x = { kind = "metres", required = true }, y = { kind = "metres", required = true } },
		description = "a click on the map at x, y (metres) away from the stops: on the lines tab the group of the nearest line within 6 screen px becomes current (lines as near go round), as the mouse's left click; answers changed, current and lastPick (screen px from the map's measure, or 2 per map px before one)" },
	panbutton = { tag = "changes", args = { button = { kind = "button", required = true } },
		description = "the mouse button that drags the map: right (the default, as base's map) or left (a fallback should the right button's moves not reach the map; a left press released in place is still a line click). In no save. Answers changed and panButton" },
	scrollto = { tag = "changes", planner = true, args = {},
		description = "the group list's scroll to the current group's section, as after a click on the map (the same call on the map's next frame; no plan change). Read what it did with layoutrect's card.tried (BHP-40). Answers group and n (the ask's number)" },
	platformchoice = { tag = "changes", args = { choice = { kind = "platformchoice", required = true } },
		description = "spec 5.8, 11.49 (e2e only, test maps): how every line's platforms are picked, round (the whole round's least, the default) or greedy (leg by leg, as before 11.49). Every planner of this Lua state, in no save: round again when the UI is read again. The open planner's ways are asked again. Answers changed and platformChoice" },
	swatchchooser = { tag = "changes", args = { chooser = { kind = "onoff", required = true } },
		description = "on (the default): each group's swatch is base's colour chooser; off: the plain square of before (the palette's nearest), to tell a fault of the chooser from one of the rest. Every planner of this Lua state, in no save; on again when the UI is read again. Answers changed and chooser" },
	scrollretry = { tag = "changes", args = { retry = { kind = "onoff", required = true } },
		description = "on (the default): the list's scroll to a section the map made current is called again on the next frames until the section lies within the list (3 calls at most); off: one call, as before BHP-40's fix. In no save. Answers changed and scrollRetry" },
	hub = { tag = "changes", planner = true,
		args = { candidate = { kind = "entity" }, index = { kind = "positive" } }, oneOf = { "candidate", "index" },
		description = "pick the hub: candidate = a station group's square on the map, index = the lines tab's hub list's entry (1 = first)" },
	segpress = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, segment = { kind = "segname", required = true },
			index = { kind = "positive", required = true } },
		description = "a press of button index (1 = left) of a group's first-row segment (mode, kind) through the click's own function as last drawn (BHP-61: a grey button keeps its tooltip and does nothing). Answers pressed, blocked (that button grey), changed (the plan's mode or kind), value and selected (the button shown after)" },
	buttonpress = { tag = "changes", planner = true,
		args = { button = { kind = "pressbutton", required = true }, group = { kind = "group" }, lane = { kind = "lane" } },
		description = "a press of a lines tab's button through the click's own function as last drawn (BHP-88): add (a line row's 1 編成増やす), replace (its 入れ替え: opens the dialog as the click does) or build (Build lines); group (add, replace) and lane cw / ccw for a loop both ways. A grey one (state.refusedButtons: the reason in its tooltip) does nothing; a pressable one does what the click does (buys, builds). Answers pressed, refused, changed, busy and key" },
	vehwindow = { tag = "changes", planner = true, args = { vehicle = { kind = "entity", required = true } },
		description = "a press of a vehicle row's name in an open vehicle list (2026-12-12) through the click's own function as last drawn: the vehicle's window opens (selectEntity with stack true: the planner stays). The plan does not change. Answers pressed, sent (the event went out), why, fireType (the type of the fireEvent it was given) and pressSeq (state.lastVehWindow's seq)" },
	vehmenu = { tag = "changes", planner = true,
		args = { vehicle = { kind = "entity", required = true }, item = { kind = "vmenuitem" }, confirm = { kind = "flag" },
			x = { kind = "unit" }, y = { kind = "unit" } },
		description = "spec 11.72: a vehicle row's right-click menu, as its right press (at the name's bottom left; x, y: there). item: that line's press: sell, replace (its dialog for that one vehicle; confirm: 入れ替える too), sendCurrent, sendLast. sell and sends change the game (test maps only); a grey or hidden line sends nothing. Answers once the game did: changed, opened, why, picked, dialog, confirmed, vehMenu" },
	vehmenuclose = { tag = "changes", args = {},
		description = "spec 11.72: closes the vehicle row's menu (its own key only). Answers changed (one was open), vehMenu" },
	dialogclose = { tag = "changes", args = {},
		description = "closes the planner's failure dialog (a press that failed or did only part), as its Close button: the e2e cannot click it. Answers changed (false when none was open). state.dialog.open says whether one is up" },
	fardepot = { tag = "changes", planner = true, args = { ok = { kind = "flag", required = true } },
		description = "spec 11.83: the answer to the question about a far depot (state.farDepot with shown true), as its buttons: ok true Buy from there (the vehicles are bought: busy in state until it ends, then state.lastBuy), false Cancel. Answers changed (false when it is not up), started" },
	fardepotshow = { tag = "changes", planner = true, args = { index = { kind = "positive", required = true } },
		description = "spec 11.91: Show depot of row index of the question about a far depot, as its button: the game's camera goes to that depot, the question stays up and nothing is bought. Answers changed, why (none, waiting, noitem, gone, noplace, error), shownDepot (state.farDepot.shownDepot)" },
	tab = { tag = "changes", planner = true, args = { tab = { kind = "tab", required = true } },
		description = "a click on a tab of the right side: stops (the placement options, the excluded stops, Place stops) or lines (the hub, the groups, Build lines); the map's clicks and menu follow the tab" },
	ranges = { tag = "changes", planner = true, args = { show = { kind = "onoff" } },
		description = "the stops tab's Ranges toggle under the map: show = on (the range disc of every stop not excluded on the stops tab's map) or off (only the hovered stop's); without show, a press (switches it). Answers changed and showRanges" },
	hover = { tag = "changes", planner = true, args = { stop = { kind = "stop" }, hub = { kind = "onoff" } },
		description = "the mouse over a stop's mark on the map (its range disc drawn white at 0.3, fillstate); without stop, the mouse leaves. hub = on: over the hub's HUB tag or H instead, as the mark's own hover (its stop's range and name; a hub with no stop of its own: its name only, hoverHub). Not the game's own zone circle. Answers changed, hover and hoverHub" },
	place = { tag = "changes", planner = true, args = {},
		description = "the stops tab's Place stops button: places the plan's stops not in the game (and the hub's stop), no line, no vehicle (answers once started; busy in state until it ends)" },
	undo = { tag = "changes", planner = true, args = {}, description = "the Undo button" },
	linesreread = { tag = "changes", planner = true, args = {},
		description = "spec 11.82: the lines tab's Reload button (beside \"Lines have changed\"), also when it is not shown: the town and its lines read again under the open window, as closing and opening it would; what is not built yet is lost, the Undo history too. Answers changed, why; disabled while a build or a purchase runs. state lineWatch" },
	redo = { tag = "changes", planner = true, args = {}, description = "the Redo button" },
	current = { tag = "changes", planner = true, args = { group = { kind = "group", required = true } },
		description = "a click on a group's name: it becomes the current group" },
	kind = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, kind = { kind = "kind", required = true } },
		description = "a group's out-and-back / loop one way (loop1) / loop both ways (loop) buttons" },
	veh = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, delta = { kind = "delta", required = true } },
		description = "a group's + (delta 1) or - (delta -1) of the planned number; only a group with no lines in the game has them (a group with lines: addconsist)" },
	toggle = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, list = { kind = "list", required = true },
			lane = { kind = "lane" } },
		description = "open or close a group's stop list or vehicle list; a group with lines has a vehicle list per line: lane cw / ccw for a loop both ways (none: its one line). Opening a stop list asks the list's scroll to its section, as scrollto: scroll answers the ask's number (layoutrect card.tried.n)" },
	rectoggle = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, k = { kind = "positive" }, lane = { kind = "lane" } },
		description = "spec 11.40 3, test maps only: a press of a built line row's occupancy, its occupancy record's button, by the click's function: opens the field under the row or closes it. k: the row (2: a loop both ways' anticlockwise) or lane cw / ccw; none: 1. Every built line's row has the button, with vehicles or not (spec 11.66). Window only, no Undo. Answers changed, open and why (group, line); state lineRows[].recOpen" },
	consist = { tag = "changes", planner = true,
		args = { kind = { kind = "vkind", required = true }, key = { kind = "consistkey", required = true } },
		description = "choose the consist to buy in the lines tab's bus or tram list (key as state.consists lists it: a tram's pick where it has one, saved:<id> or once). Buys nothing, no Undo step, the plan unchanged. Answers changed and chosen" },
	consistadd = { tag = "changes", planner = true, args = { kind = { kind = "vkind", required = true } },
		description = "spec 11.85: the + beside the bus list: base's vehicle store at the player's depot nearest the hub, some frames later (state.consistAdd.open). Answers changed, why (nodepot, busy, farDepot, unread, error; tram has none: kind)" },
	consistwin = { tag = "changes", planner = true, args = { open = { kind = "onoff" } },
		description = "the trams' consist window: on (the default) opens it by its button's function, off closes it by its x's. Answers changed, open (state.consistWin)" },
	consistedit = { tag = "changes", planner = true, args = { what = { kind = "consistwhat", required = true }, key = { kind = "text" },
			i = { kind = "positive" }, to = { kind = "positive" }, place = { kind = "rowplace" }, col = { kind = "consistcol" },
			text = { kind = "text" }, yes = { kind = "onoff" } },
		description = "a press in the open consist window, by the buttons' own functions. The list: show (key), sort (col), new, edit, copy, delete (asks), answer (yes on, off), use (chooses it and closes). The editor: add (key: a row of state.consistWin.lists), more, less, flip (i), move (i, to, place before or after: a drag's), name (text), sort, save, use, back. Buys nothing; save and delete change the save's list (test maps only). Answers changed, why, open; the window in state.consistWin" },
	consistgot = { tag = "changes", planner = true, args = { vehicle = { kind = "entity", required = true } },
		description = "spec 11.85: a vehicle just bought in a depot, handed over as the store opened by consistadd hands it: a bus's consist goes to the list and is chosen, and the vehicle (a tram too) is SOLD, only when it is the player's, on no line, in its depot and bought within a day. Test maps only. Answers changed (listed), key, sold (the game answered already), why; state.consistAdd" },
	settings = { tag = "changes", planner = true, args = { open = { kind = "onoff" } },
		description = "spec 11.90: the planner's settings window: on (the default) opens it by the gear's function, off closes it by its x's. Answers changed, open (state.settings.window)" },
	setting = { tag = "changes", planner = true, args = { key = { kind = "settingkey", required = true },
			value = { kind = "settingvalue", required = true } },
		description = "spec 11.90: one of the planner's settings changed by its window's function, kept in the save (test maps only): fardepot 1, 2, 5 (km), none; grow loop1, p2p; turn cw, ccw; all default puts all back. Answers changed, values, why (busy: a build, a purchase or a question is up)" },
	addconsist = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, lane = { kind = "lane" } },
		description = "a line row's 1 編成増やす (lane cw / ccw for a loop both ways): a tram group's hub track and extras first, then one vehicle of the consist chosen on that line (answers once started; busy in state until it ends; state.lastBuy then)" },
	replace = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, lane = { kind = "lane" }, confirm = { kind = "flag" } },
		description = "a line row's 入れ替え: without confirm, what its dialog says (n, label, cost, costKind) and nothing changes; with confirm true, as 入れ替える in the dialog: each vehicle of another consist replaced by the one chosen, and with the lifespan shown each of the consist chosen past it (answers once started). The same values are in state.groups[].lineRows[].replace with --read-only, with other and aged: of n, another consist's and the consist's own past their lifespan" },
	build = { tag = "changes", planner = true, args = { skipFirst = { kind = "flag" }, switch = { kind = "flag" } },
		description = "the Build lines button (answers once started; busy in state until it ends). skipFirst true (tests only): the tram lines are made without the waypoints worked out before (built.lines[].refix puts them). switch: the answer to the question before buses and trams are switched (true: vehicles are bought and SOLD), of the one up, else of the one this press asks; without it asked: true, nothing started (state.switch.dialog). refused: a group cannot be switched (state.message)" },
	move = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, stop = { kind = "stop", required = true },
			delta = { kind = "delta", required = true } },
		description = "a stop row's ↑ (delta -1, one earlier on the line) or ↓ (delta 1) in a group's stop list; the group keeps that hand order" },
	drop = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, stop = { kind = "stop", required = true },
			onto = { kind = "droponto", required = true } },
		description = "a stop row of a group's stop list dragged onto another stop's row (spec 11.23), through the same function as the mouse's drop: the stop takes that row's place, before it going up, after it going down; the same as that many presses of up or down. Answers changed, place (before, after) and why when nothing changed (onto itself, the hub, a waypoint row's wp (11.30), a stop not in the list: another group's, excluded or to place); one Undo step. state.dnd counts it (last.via e2e)" },
	rowhover = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, stop = { kind = "stop" } },
		description = "the mouse over a stop's row in a group's open stop list (spec 11.24), through the row's own function (controls.rowHover): the stop's range disc on the map, white at 0.3 (fillstate, state hover) and the game's ground circle, the map not moved; without stop, the mouse leaves the row it is over. A stop not in the group's list is refused (the hub, turn-back and order rows hover nothing). state.rowHover counts it. Answers changed and hover" },
	kindhover = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, on = { kind = "onoff", required = true } },
		description = "mouse on/off a group's 両回りループ via the handler it was last drawn with (meta.onMouseOver, controls.kindHover; spec 11.28): the map draws that group's one-way streets (series oneway, onewayEdge) and the legend its One-way entry only while on; off is held to the next step, which the command runs at once. Answers changed and onewayHover" },
	wpdeleteone = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, stop = { kind = "onto", required = true },
			index = { kind = "positive", required = true } },
		description = "CHANGES THE GAME (test maps; a player's game only when asked): a waypoint row's × and the map mark's Remove this waypoint (spec 11.48, model.dropWaypoint): that waypoint (its line, visit, place) off the game's line at once, the rest kept; no Undo step, status as it was; any group. stop, index: groups[].rows[] / waypointMarks[]. Not sent (why): busy, planned, gone, noLine, error, refused. Answers sent, why, line, k, stop, q, wp; the game's answer in state wpDelete" },
	wpmenu = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, stop = { kind = "onto", required = true },
			index = { kind = "positive", required = true } },
		description = "a waypoint mark's right click on the lines tab's map (spec 3.3, 11.48), the same function (controls.openWpMenu): its menu opens on a live mark of the current group (stop, index as wpdeleteone's). Window only, no Undo. Answers changed, opened; state wpMenu = { group, wp, line, visit, q, items }" },
	wprowhover = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, stop = { kind = "onto" }, index = { kind = "positive" } },
		description = "the mouse on a waypoint row of a stop list (spec 11.30), through the row's own function (controls.wpRowHover): its map mark lit (waypointMarks[].hot), state hover and the map unchanged. stop, index: the row's (groups[].rows[] kind waypoint); no index: the mouse leaves. A group not the current one lights nothing. Answers changed, hot (the lit wp) and hover" },
	rowlocate = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, stop = { kind = "stop", required = true },
			row = { kind = "positive" } },
		description = "a stop row's locate button (o) in a group's stop list, the same function (controls.rowLocate): the map goes to the stop and its range disc stays after the mouse leaves the row, until another stop or row is hovered; no ground circle. The game's 3D camera goes there too, its height and angles kept (spec 11.29 3). row: the row's place in the group's list (groups[].rows), for the row mark (a stop listed twice); none: the stop's first row. Answers changed, hover and locate (state.locate)" },
	exlocate = { tag = "changes", planner = true,
		args = { stop = { kind = "stop", required = true } },
		description = "an excluded stop's locate button (o) in the stops tab's excluded list (spec 3.4 4, 11.29 3), the same function (controls.exLocate): the map and the game's 3D camera go to the stop (x and y only: its height and angles kept); its range shown. A stop not excluded is refused. Answers changed, hover and locate (state.locate)" },
	numberbadge = { tag = "changes", args = { image = { kind = "onoff", required = true } },
		description = "on (the default): the stops' number badges (spec 11.24: the open stop lists' rows, the current group's stops on the lines tab's map) are base's line editor pictures tinted the group's colour; off: a plain square of the colour (the fallback), to tell from a frame whether the pictures draw. series stopNumber's look says which was drawn. Every planner of this Lua state, in no save; on again when the UI is read again. Answers changed and image" },
	mode = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, mode = { kind = "mode", required = true },
			switch = { kind = "flag" } },
		description = "a group's bus / tram buttons, also while its lines run vehicles (a tram group's streets are reserved for track, laid by build; build asks before it switches the vehicles, spec 11.87). switch: answers that question if it is up (answered)" },
	route = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, mode = { kind = "routemode" }, turn = { kind = "level" },
			homes = { kind = "level" }, hub = { kind = "level" }, track = { kind = "level" } },
		description = "a group's route in the lines tab (spec 3.9, 11.36, 11.44, 11.51), as model.setRoute, one Undo step, the plan only: mode (vanilla / bhp; a tram group's vanilla only while its 標準 is not grey, state.routeBar.vanillaBlocked) and the levels (turn, homes, hub: 0..3; track: a tram group only). A grey 標準, a bus group's track, busy, the value it has: changed false. Answers changed, route (the one its lines are made by), blocked and why (blocked, bus, busy, same)" },
	setcolor = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, r = { kind = "unit", required = true },
			g = { kind = "unit", required = true }, b = { kind = "unit", required = true } },
		description = "a colour chosen in a group's swatch (base's colour chooser at the left of the section's first row): the same function as the chooser (controls.setColor). A built group's lines get it in the game at once (one command per line); a group with no lines keeps it for the build. No Undo step, the status unchanged. Answers changed, rgb (the group's colour after it) and sent (lines the command went to); disabled while a build runs. Game-changing: test saves only" },
	groupname = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, name = { kind = "text", required = true } },
		description = "a group's name, as typed in the field of the bar over the map and Enter pressed (model.setGroupName): the spaces at its ends dropped, 50 characters at most, \"\" or its own \"Group n\": its number's name again. No Undo step, the status unchanged. The group's lines keep it in the save (state.nameStore); no line in the game is renamed. A field left open is taken first. Answers changed, name (as shown) and customName; disabled while a build runs" },
	groupedit = { tag = "changes", planner = true, args = { on = { kind = "onoff", required = true } },
		description = "the field a group's name is typed in: on, the pencil in the bar over the map (the lines tab, the current group); off, Esc in the field (the name stays as it was). Answers changed and nameEdit { group, text }; disabled while a build runs and on the stops tab" },
	nohub = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, on = { kind = "onoff" } },
		description = "a group's \"does not stop at the hub\" toggle: on (the lines start at the group's first stop and leave the hub out), off (they start at the hub); without on, a press (switches it). Answers changed and noHub" },
	track = { tag = "reads", args = {},
		description = "the open planner's tram track: the track wanted this year, the streets to lay and those laid on the tram groups' ways (edge, nodes, track), per group (with the tram depots read, the nearest depot's way to the lines, where an out-and-back turns back and the ends with nowhere to), and the last build's result (laid, failed streets with why, cost, line problems)" },
	autoorder = { tag = "changes", planner = true, args = { group = { kind = "group", required = true } },
		description = "a group's Automatic order button (only a group with a hand order has it)" },
	laytrack = { tag = "changes", args = { edge = { kind = "entity", required = true } },
		description = "lay this year's tram track on one street, any street (e2e only: a tram depot's access road); answers ok, the new edge's id, why not" },
	pan = { tag = "changes", planner = true,
		args = { dx = { kind = "pixels" }, dy = { kind = "pixels" }, mode = { kind = "panmode" } },
		description = "drag the map by dx, dy pixels (right and down move the map that way), as the mouse's drag: the map draws on the next frame; mode (development) sets how a drag moves the lines for the open window: shift (the default) or axis. Answers once the map drew: kind (full: the lines were worked out, pan: only moved), ms (the map's Lua time), series, full (draws that worked the lines out since the open), mode" },
	zoom = { tag = "changes", planner = true, args = { steps = { kind = "steps", required = true } },
		description = "the map's + (steps > 0, that many presses) or - (steps < 0) at the top right, through the same function as the buttons. Answers once the map drew: changed (false at the zoom's limit: 0.5, and where the 175 m disc's frame is 268 px, 8 with fill force; BHP-33), zoom (the view's zoom after it), buildings = { covered, inView, cellPx } of that draw" },
	manager = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, k = { kind = "positive" } },
		description = "a built group's line manager icon (k = 1, or 2 for a loop's second direction)" },
	series = { tag = "reads", planner = true,
		args = { kind = { kind = "serieskind" }, group = { kind = "group" }, points = { kind = "flag" },
			limit = { kind = "positive" } },
		description = "the open planner's map as drawn, bottom up: kind building, road, otherLine, route (each leg), track, stopRect (a platform: stop, station, x, y, ends, lengthPx, widthPx, planned, colourFrom, outline), stopNumber (the current group's number badge: stop, group, n), hover; ids, colour, width, style, source, points in metres; and the marks (target: no picture; colourFrom: why its colour). kind, group narrow it; points (default: not roads, buildings), limit (300). Also in the player's game" },
	paths = { tag = "reads", planner = true,
		args = { group = { kind = "group" }, k = { kind = "positive" }, points = { kind = "flag" } },
		description = "the open planner's ways of each group's lines: stops in order, each leg's ends, road points, edges, length and whether the streets join them, where the hub and the stops meet the streets, the graph (bus or tram), and per street the track the window read, the track now and whether the tram groups lay it. Also in the player's own game" },
	flow = { tag = "changes",
		args = { mode = { kind = "flowmode" }, period = { kind = "flowperiod" }, high = { kind = "flowhigh" },
			low = { kind = "flowlow" }, length = { kind = "flowlength" }, groups = { kind = "flowgroups" },
			width = { kind = "flowwidth" }, shape = { kind = "flowshape" } },
		description = "spike: the current group's line blinking on the map: mode flow (pieces in sets running along the line), blink (the whole line), off (as before); period (s), high and low (alpha), length (map px), groups (sets), width (the layers' solid line in map px, 2 to 10; a thin see-through leg half of it), shape (flow's bright moment: tail fading in over 1/max(n,3) of the period, down over twice that, the default; tri up and down); only the values given change, in no save. Answers changed and flow" },
	flowstate = { tag = "reads", args = {},
		description = "spike: the blink's settings (mode, period, high, low, length, groups, width, shape), the values each takes, and the planner map's last draw of it (layers, classes, pieces, the length and the widths drawn). Also in the player's own game" },
	maprect = { tag = "reads", args = {},
		description = "the open planner's map as laid out, now and after its last draw: the window's size, the planner, map, FloatingLayout and Chart (corners raw and in screen px), viewport, unit, scale against the map's size (640 x 520 at the base), the Chart's edges off the layout's, the APIs tried; fit: the Chart's gaps made up for by its axis range (screen px), UI scale, box, measured or assumed, redraws to fit. Also in the player's own game" },
	layoutrect = { tag = "reads", args = {},
		description = "BHP-34/35/46: the planner as laid out (screen, UI px): window, columns, bars round the map, side, tabs, the shown tab's column, scroll, content, foot, heading, cover, tab texts; gaps; windowSize, limits; scroll: the list's scrolls since open; the layout drawn; card; row1: the top group section's first row part by part beside section.lua's estimate (diff, gaps, pastInner); rec: the first open occupancy field (spec 11.40 S14). Also in the player's own game" },
	vanillaprobe = { tag = "reads", args = {},
		description = "spike: whether base's platform choice (the line manager's TerminalSelection, SelectTerminalButton) can be reached from the planner's own Lua state: the types there, react's recipe names table read through debug.getupvalue (found, id; found says only that the function is in this state), base's line manager files in package.loaded, verdict. Reads only: no require, no recipe made or drawn. Also in the player's own game" },
	-- spec 11.47 stage 2 (terminal.lua): a built group's stop row's terminal
	-- button, base's Select Terminals
	termopen = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, stop = { kind = "onto", required = true },
			visit = { kind = "positive" }, x = { kind = "unit" }, y = { kind = "unit" } },
		description = "spec 11.47: a stop row's terminal button, as its click (controls.terminalPress): base's Select Terminals for the row's stop (a stop id or hub) on the group's game line, or with two stops there and no visit the small menu; visit (1-based) opens that one; x, y (screen shares; else 0.5, 0.3). Only on builds 40444, 40460, 40461, 40462, 40464. Changes the window only. Answers changed, why, menu, visit, visits, termPopover" },
	termset = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, stop = { kind = "onto", required = true },
			visit = { kind = "positive" }, station = { kind = "positive", required = true },
			terminal = { kind = "positive", required = true } },
		description = "spec 11.47, test maps only (changes the game's line): the popover's changeMainTerminal for that row's stop: its preferred platform to station, terminal (1-based, as the popover passes them; checked against the stop's station group), the line made again as BHP's rotate makes it. Answers once the game did: changed, why, sent (before, after), termPopover" },
	termalt = { tag = "changes", planner = true,
		args = { group = { kind = "group", required = true }, stop = { kind = "onto", required = true },
			visit = { kind = "positive" }, station = { kind = "positive", required = true },
			terminal = { kind = "positive", required = true }, add = { kind = "flag", required = true } },
		description = "spec 11.47, test maps only (changes the game's line): the popover's selectAlternativeTerminal for that row's stop: station, terminal (1-based) added to (add true) or taken from its alternatives. Answers as termset" },
	termpick = { tag = "changes", args = { item = { kind = "positive", required = true } },
		description = "spec 11.47: press line item (1-based) of the menu termopen or a row's button opened: that stop's Select Terminals opens at the menu's place. Changes the window only. Answers changed, why (noMenu, noItem), termPopover" },
	termclose = { tag = "changes", args = {},
		description = "spec 11.47: close the popover or menu termopen or a row's button opened (its own key only). Answers changed (one was open), termPopover" },
	trace = { tag = "reads", args = { n = { kind = "tracen" }, kind = { kind = "tracekinds" }, after = { kind = "seq" } },
		description = "BHP-67: the record, newest first (500 kept): the player's actions (ui.*; src e2e: this probe's commands), each build's legs, track, lines, purchases and warnings (build.*), stops placed, commands and answers (cmd), window.open/close, read.log's lines (log). n (100), kind (e.g. build,cmd), after (a seq). echo: whether the mod setting writes them to the log; script: this GUI script state's own. No log, no save. Also in the player's own game" },
	mousetrace = { tag = "reads", args = { after = { kind = "seq" } },
		description = "BHP-44: the mouse events the lines tab's group sections got (part card, or head = the hub section's heading as a control without a group: type, button, handled, took, x, y, xrel, yrel, group) and the list's onScroll calls (part scroll), the newest 60 by seq; Moved, Entered, Exited only counted; after: only entries past that seq; scroll: onScroll's count and last os.time; plannerScroll: as layoutrect's. No log, no save. Also in the player's own game" },
	layout = { tag = "changes",
		args = { side = { kind = "layoutside" }, scroll = { kind = "layoutpx" }, max = { kind = "layoutpx" } },
		description = "the side column's layout (BHP-34/35): side cap (the default: as tall as the left column, the group list scrolls in it), grow (no height: it stretches, and grows with the groups) or fixed (heights in UI px: max for the side and the tabs, scroll for the group list; 0 or none takes a guess). Only the values given change, in no save; an open planner draws again. Answers changed and layout" },
	resize = { tag = "changes", planner = true,
		args = { dw = { kind = "resizepx" }, dh = { kind = "resizepx" }, off = { kind = "flag" } },
		description = "the planner laid out as if its window were dw wider and dh higher than it opened (UI px, down to 4 px steps; the map takes it all, the side's group list the height), as no drag can be sent; the window is not followed until off = true (back to following it, from the base size). Answers changed and resize (as layoutrect's)" },
	calib = { tag = "changes", args = { show = { kind = "onoff" } },
		description = "the calibration marks: show = on draws a Chart cross (magenta) and a FloatingLayout mark (cyan) at the map's four corners and middle, off draws the map as before; without show, a press (switches it). In no save, off by default. Answers changed and calib" },
	gamebar = { tag = "changes", args = {},
		description = "a press of the game bar's BHP button, the same function (gamebar.press): the town whose centre is nearest the camera's x, y; the planner closed: opens on it, open on it: closes, open on another town: opens on it. Answers changed, gamebar (as gamebarstate's) once the window came or went. Needs a town window or the planner open (the request's pickup)" },
	jump = { tag = "changes", args = { kind = { kind = "jumpkind", required = true },
			entity = { kind = "entity", required = true } },
		description = "spec 11.68: a press of the planner button of base's line, vehicle or station window (kind; jump.press), for entity (line, vehicle, station group; its window need not be open): its town's planner on the lines tab, its group chosen, a vehicle's line list or a stop's list open; the same town open: not read again unless it does not know it. Answers changed, jump (as state.jump; the row marked: state.mark). Needs a town window or the planner open (the line, vehicle and station windows do not answer)" },
	lmjump = { tag = "changes", args = {},
		description = "spec 11.74: a press of the line manager's planner button (lmbutton.press, the button's own function) for the line the line manager has chosen now, alone (its name row): as jump's for that line, via linemanager; none chosen: action none. Answers changed, jump. Needs a town window or the planner open (the line manager does not answer)" },
	jumpshow = { tag = "reads", args = { kind = { kind = "jumpkind" }, entity = { kind = "entity" } },
		description = "the planner button of base's line, vehicle and station windows: with kind and entity, whether it is shown for that entity now (jump.shows: show, town, line, why); drawn, the buttons drawn and what each read last (kind, entity, show, town, why, reads), newest first; last, the last press; bar, the windows' action bar; lm, the line manager's button (installed, selected, drawn, last). No log, no save. Also in the player's own game" },
	gamebarstate = { tag = "reads", args = {},
		description = "the game bar button's last press (the player's or the e2e's): seq, at, action (open, close, switch, none, failed), camera {x, y}, town, townName, dist (m), from (the town the planner was open on), towns, skipped (no centre), why; none before the first press. Also in the player's own game" },
	calibstate = { tag = "reads", args = {},
		description = "the calibration: on or off, the five points (map pixels, the Chart's 0..1, the marks' h and v), each mark's measured rectangle and centre, where the point falls on the layout's and on the Chart's rectangle, and the maprect answer. Also in the player's own game" },
	fill = { tag = "changes",
		args = { mode = { kind = "fillmode" }, alpha = { kind = "fillalpha" }, order = { kind = "fillorder" },
			overflow = { kind = "filloverflow" }, force = { kind = "flag" }, chart = { kind = "flag" },
			image = { kind = "flag" }, measure = { kind = "flag" }, only = { kind = "fillonly" } },
		description = "the range discs (stops tab, Ranges on): mode class (8..268 px; none past 268), style, off; alpha (0.05..0.7, default 0.2); order under/over; overflow none/overflow/keepinside. BHP-33, off by default and on close: force (zoom to 8, past 268, classes to 518), chart false (no Chart), image false (no picture), only (one stop's first disc; all), measure (node refs: fillstate gives rects). Only the values given change, in no save. Answers changed and fill (docs/e2e.md)" },
	fillstate = { tag = "reads", args = {},
		description = "the range discs' settings, values, classes made, and the map's last draw of them (each disc: stop, px, py, d, size, class or StyleSheet, h, v, clipped, alpha, hover; StyleSheet fields taken). With fill measure: each disc's rect now and lastDraw (screen px; ratio w, h to size x UI scale; off from its mark) or why. Also in the player's own game" },
	reach = { tag = "reads", planner = true, args = { stop = { kind = "stop", required = true } },
		description = "the buildings the open planner counts in one stop's range: its areas as counted ({x, y, r}; one of 160 m for a stop to place), cx, cy, x, y, the widest radius, the building entities whose box touches a circle (or centre is in one, without a box), each once, sorted, their capacity, the homes' capacity of them (people), how many have their centre in a circle. To set beside getStationCatchables of all the group's stations. Also in the player's own game" },
	coverstat = { tag = "reads", planner = true,
		args = { list = { kind = "listn" }, bands = { kind = "bands" }, sort = { kind = "missedsort" }, set = { kind = "coverset" } },
		description = "the open planner's cover counted several ways: sets plan (the share's stops) and now (stops in the game), each option's stops; per use R/C/I/all n, hit, cap, hitCap; rates cap, count, residential, and windowRate (the one the window shows: count); distance bands from the centre (bands, 5); buildings not reached (list, 10; sort centre/far/cap/gap; set plan/now); the game's population and getLandUsePersonCapacities. Also in the player's own game" },
	occ = { tag = "reads", args = { line = { kind = "occline" } },
		description = "spec 11.40: the occupancy record the GUI script keeps all game long, no window needed: on, off, why, paused; work (the last 10 s window); vehicles, passes, skipped, noSeat, failures, resets, rotations, capped, reloads; token, writes, writeMs, bytes, checksum; readBack (the save data now against the memory); residentsKey (the old key's lastTime); lines and lineCount. line: its sig, legs, stops and lastPass (docs/e2e.md)" },
	occpause = { tag = "changes", args = { on = { kind = "flag", required = true } },
		description = "spec 11.40, test maps only: stops (on true) or starts (false) the occupancy record's round; started again, every vehicle is seen anew (the departures while stopped not counted). The save data is not changed. Answers changed and paused" },
	occfill = { tag = "changes", args = { n = { kind = "occn", required = true }, stops = { kind = "occstops" } },
		description = "spec 11.40, test maps only: puts n made-up lines (keys fake:1..n, stops stops each, 12 if not given) into the occupancy record, every leg and stop full, to measure its size and its write; they go into the save data with the next write and stay through a save; n 0 takes them all out. Answers fake (how many there are)" },
	linestops = { tag = "reads", args = { town = { kind = "entity" }, group = { kind = "group" } },
		description = "the built groups' lines next to the game's: per line the game's stops now (station group, name, plan stop) and the plan's order it was built with (builtOrder; a group read from the game, its order at open), the map's order, and where they first differ; the groups are not saved, so only with the planner open" },
}

-- Checks a command's arguments. Returns the arguments (a new table) or nil
-- and why. args nil is no arguments.
function proto.check(name, args)
	local spec = proto.COMMANDS[name]
	if not spec then return nil, "no command " .. tostring(name) end
	if args == nil then args = {} end
	if type(args) ~= "table" then return nil, "the arguments must be a JSON object, not " .. type(args) end
	local out = {}
	for k, v in pairs(args) do
		local a = spec.args[k]
		if not a then
			local names = {}
			for n in pairs(spec.args) do names[#names + 1] = n end
			table.sort(names)
			return nil, string.format("%s takes no argument %s (it takes: %s)", name, tostring(k),
				#names > 0 and table.concat(names, ", ") or "none")
		end
		local value, why = KINDS[a.kind](v)
		if value == nil then return nil, string.format("%s: %s must be %s (got %s)", name, k, why, tostring(v)) end
		out[k] = value
	end
	for k, a in pairs(spec.args) do
		if a.required and out[k] == nil then return nil, name .. ": " .. k .. " is missing" end
	end
	if spec.oneOf then
		local n = 0
		for _, k in ipairs(spec.oneOf) do
			if out[k] ~= nil then n = n + 1 end
		end
		if n ~= 1 then return nil, name .. ": give exactly one of " .. table.concat(spec.oneOf, ", ") end
	end
	return out
end

------------------------------------------------------------------------
-- the request and report lists
------------------------------------------------------------------------

local function list(t, field)
	local out = {}
	if type(t) ~= "table" then return out end
	local ok = pcall(function()
		for _, x in ipairs(t[field] or {}) do
			if type(x) == "table" and whole(x.seq) then out[#out + 1] = x end
		end
	end)
	if not ok then return {} end
	table.sort(out, function(a, b) return a.seq < b.seq end)
	return out
end

-- the requests in a REQ_KEY entry, oldest first
function proto.requests(data) return list(data, "reqs") end
-- the reports in a REP_KEY entry, oldest first
function proto.reports(data) return list(data, "reports") end

local function trimmed(items)
	while #items > proto.KEPT do table.remove(items, 1) end
	return items
end

-- A REQ_KEY entry with one more request (the oldest dropped past KEPT).
function proto.withRequest(data, req)
	local reqs = proto.requests(data)
	reqs[#reqs + 1] = req
	return { v = proto.VERSION, reqs = trimmed(reqs) }
end

-- A REQ_KEY entry without the request seq (one nobody took).
function proto.withoutRequest(data, seq)
	local keep = {}
	for _, r in ipairs(proto.requests(data)) do
		if r.seq ~= seq then keep[#keep + 1] = r end
	end
	return { v = proto.VERSION, reqs = keep }
end

function proto.findReport(data, seq)
	for _, r in ipairs(proto.reports(data)) do
		if r.seq == seq then return r end
	end
	return nil
end

-- The reports with one more (or the one of the same seq replaced).
function proto.addReport(reports, rep)
	local out = {}
	for _, r in ipairs(reports) do
		if r.seq ~= rep.seq then out[#out + 1] = r end
	end
	out[#out + 1] = rep
	table.sort(out, function(a, b) return a.seq < b.seq end)
	return trimmed(out)
end

-- Whether a request is too old to run (it came back with a loaded save).
-- now: os.time() of the window side, nil when it has none (then nothing is
-- too old).
function proto.stale(req, now)
	if type(now) ~= "number" or type(req.wall) ~= "number" then return false end
	return now - req.wall > proto.STALE_WALL or req.wall - now > proto.STALE_WALL
end

-- Whether a test is running: a request within ACTIVE seconds of now
-- (os.time). Without a clock any request counts.
function proto.active(data, now)
	local reqs = proto.requests(data)
	if #reqs == 0 then return false end
	local newest = reqs[#reqs].wall
	if type(now) ~= "number" or type(newest) ~= "number" then return true end
	return now - newest <= proto.ACTIVE and newest - now <= proto.STALE_WALL
end

-- What the probe's command answers for a report: the result, or nil and the
-- error.
function proto.answer(rep)
	if rep.error ~= nil then return nil, tostring(rep.error) end
	local out = {
		seq = rep.seq, command = rep.op, changed = rep.changed == true, disabled = rep.disabled == true or nil,
		started = rep.started == true or nil, busy = rep.busy == true or nil, message = rep.message,
	}
	-- ranges': the toggle after it
	if rep.op == "ranges" then out.showRanges = rep.showRanges == true end
	-- the commands of the stops placed by hand: state.hand after them
	if type(rep.hand) == "table" then out.hand = rep.hand end
	if rep.op == "erase" or rep.op == "unerase" or rep.op == "unmove" then out.why, out.lines = rep.why, rep.lines end
	-- groupname's: the name shown after it and the player's (nil none);
	-- groupedit's: the field it opened
	if rep.op == "groupname" then out.name, out.customName = rep.name, rep.customName end
	if rep.op == "groupedit" and type(rep.nameEdit) == "table" then
		out.nameEdit = { group = rep.nameEdit.group, text = rep.nameEdit.text }
	end
	if rep.op == "linesreread" then out.why = rep.why end
	-- hover's: the stop under the "mouse" after it (nil: none)
	if rep.op == "hover" then out.hover, out.hoverHub = rep.hover, rep.hoverHub end
	-- nohub's: the group's toggle after it
	if rep.op == "nohub" then out.noHub = rep.noHub == true end
	-- setcolor's: the group's colour after it, the lines the command went to
	if rep.op == "setcolor" then out.rgb, out.sent = rep.rgb, rep.sent end
	-- mode's: the bus refused for a tram-only stop in it (spec 11.75), and
	-- whether a switch's question was up and answered (11.87); build's: it
	-- asked, or a group could not be switched
	if rep.op == "mode" then out.blocked, out.answered = rep.blocked == true or nil, rep.answered end
	if rep.op == "build" then out.asked, out.refused = rep.asked, rep.refused end
	-- kind's: true when the group's first line runs on a one-way street,
	-- why "loop" changed nothing (spec 11.28)
	if rep.op == "kind" then out.blocked = rep.blocked == true or nil end
	-- route's: the group's route after it ({ mode, turn, homes, hub }) and
	-- why nothing changed ("blocked", "bus", "busy", "same"; spec 3.9);
	-- blocked true for a tram group's grey 標準 (11.51)
	if rep.op == "route" then out.route, out.why, out.blocked = rep.route, rep.why, rep.blocked == true or nil end
	-- hub's: rail true for a train station, which is shown but no hub to
	-- choose (e2e_bridge RUN.hub; it was dropped here, so the answer
	-- docs/e2e.md asks for never reached the probe)
	if rep.op == "hub" then out.rail = rep.rail == true or nil end
	-- resize's: the follow state after it (resize.read; it was dropped
	-- here, so the answer docs/e2e.md asks for never reached the probe)
	if rep.op == "resize" then out.resize = rep.resize end
	-- the terminal button's (spec 11.47 stage 2): why nothing opened or
	-- changed, the menu, the stop opened, the row's stops, the change sent
	if rep.op == "termopen" or rep.op == "termset" or rep.op == "termalt" or rep.op == "termclose"
		or rep.op == "termpick" then
		out.why, out.menu, out.visit, out.visits, out.sent, out.termPopover = rep.why, rep.menu, rep.visit, rep.visits,
			rep.sent, rep.termPopover
		out.closed, out.picked = rep.closed, rep.picked
	end
	-- the vehicle row menu's (spec 11.72)
	if rep.op == "vehmenu" or rep.op == "vehmenuclose" then
		out.why, out.opened, out.picked, out.dialog, out.confirmed, out.vehMenu = rep.why, rep.opened, rep.picked,
			rep.dialog, rep.confirmed, rep.vehMenu
	end
	-- flow's: the settings after it
	if rep.op == "flow" then out.flow = rep.flow end
	-- calib's: on or off after it
	if rep.op == "calib" then out.calib = rep.calib == true end
	-- gamebar's: the press (gamebar.press: action, town, camera, from)
	if rep.op == "gamebar" then out.gamebar = rep.gamebar end
	-- jump's: the press (jump.press: action, town, group, list, k, why)
	if rep.op == "jump" or rep.op == "lmjump" then out.jump = rep.jump end
	-- fill's: the settings after it
	if rep.op == "fill" then out.fill = rep.fill end
	-- pick's: the group current after it and the record of the click
	if rep.op == "pick" then out.current, out.lastPick = rep.current, rep.lastPick end
	-- panbutton's: the button after it
	if rep.op == "panbutton" then out.panButton = rep.panButton end
	-- swatchchooser's: on or off after it
	if rep.op == "swatchchooser" then out.chooser = rep.chooser end
	-- platformchoice's: the choice after it (spec 5.8)
	if rep.op == "platformchoice" then out.platformChoice = rep.platformChoice end
	-- scrollto's: the group and the ask's number; scrollretry's: on or off
	if rep.op == "scrollto" then out.group, out.n = rep.group, rep.n end
	if rep.op == "scrollretry" then out.scrollRetry = rep.scrollRetry end
	-- toggle's: the scroll's ask number when it opened a stop list
	if rep.op == "toggle" then out.scroll = rep.scroll end
	-- rectoggle's: the field open after it, why nothing changed (spec
	-- 11.40 3)
	if rep.op == "rectoggle" then out.open, out.why = rep.open == true, rep.why end
	-- layout's: the side's layout after it (BHP-34)
	if rep.op == "layout" then out.layout = rep.layout end
	-- consist's: the key chosen after it; addconsist's and replace's: why
	-- a line row's button cannot be pressed; replace's: what its dialog
	-- says (spec 3.7 11.11)
	if rep.op == "consist" then out.chosen = rep.chosen end
	if rep.op == "addconsist" or rep.op == "replace" or rep.op == "fardepot" or rep.op == "consistadd" then out.why = rep.why end
	if rep.op == "consistwin" or rep.op == "consistedit" then out.open, out.why = rep.open == true, rep.why end
	if rep.op == "fardepotshow" then out.why, out.shownDepot = rep.why, rep.shownDepot end
	if rep.op == "settings" then out.open = rep.open == true end
	if rep.op == "setting" then out.values = rep.values end
	if rep.op == "consistgot" then out.key, out.sold, out.why = rep.key, rep.sold, rep.why end
	-- drop's: where the stop went (before, after the row) and why nothing
	-- moved (spec 11.23)
	if rep.op == "drop" then out.place, out.why = rep.place, rep.why end
	-- the stop hovered after a row's hover or locate (spec 11.24), and the
	-- badges' look
	if rep.op == "rowhover" or rep.op == "rowlocate" or rep.op == "exlocate" then out.hover = rep.hover end
	-- what the game's camera did on a locate (spec 11.29 3, state.locate)
	if rep.op == "rowlocate" or rep.op == "exlocate" then out.locate = rep.locate end
	-- wpdeleteone's: why nothing changed, the waypoint's mark and list row
	-- after it; wprowhover's: the waypoint lit (spec 11.30)
	if rep.op == "wpdeleteone" then
		out.sent, out.why, out.line, out.k, out.stop, out.q, out.wp = rep.sent == true, rep.why, rep.line, rep.k, rep.stop,
			rep.q, rep.wp
	end
	-- wpmenu's: whether the mark's menu opened (spec 11.48)
	if rep.op == "wpmenu" then out.opened = rep.opened == true end
	if rep.op == "wprowhover" then out.hot, out.hover = rep.hot, rep.hover end
	if rep.op == "kindhover" then out.onewayHover = rep.onewayHover end
	if rep.op == "numberbadge" then out.image = rep.image end
	-- segpress's: whether the handler was there, the button grey, the
	-- plan's value and the button shown after it (BHP-61)
	-- buttonpress's: the button grey, whether anything changed, busy after
	-- it (BHP-88)
	-- vehwindow's: whether selectEntity went out, its error, the press's seq
	if rep.op == "vehwindow" then out.pressed, out.sent, out.why, out.fireType, out.pressSeq = rep.pressed == true, rep.sent == true, rep.why, rep.fireType, rep.pressSeq end
	if rep.op == "buttonpress" then
		out.pressed, out.refused, out.busy, out.key = rep.pressed == true, rep.refused == true, rep.busy == true, rep.key
	end
	if rep.op == "segpress" then
		out.pressed, out.blocked, out.value, out.selected = rep.pressed == true, rep.blocked == true, rep.value, rep.selected
	end
	if rep.op == "replace" then
		for _, k in ipairs({ "n", "label", "cost", "costKind", "text" }) do out[k] = rep[k] end
	end
	-- laytrack's own answer: ok, the street's id now (edge) and before
	-- (from), why not (reason), cost, the track it has and the one wanted
	if rep.op == "laytrack" then
		out.ok = rep.ok == true
		for _, k in ipairs({ "edge", "from", "reason", "cost", "track", "want" }) do out[k] = rep[k] end
	end
	-- pan's own answer: how the map drew after it
	if rep.op == "pan" then
		for _, k in ipairs({ "kind", "ms", "series", "flowSeries", "full", "mode", "buildings" }) do out[k] = rep[k] end
	end
	-- zoom's: the zoom after it and the buildings of the map's draw
	if rep.op == "zoom" then
		out.zoom = rep.zoom
		local b = type(rep.buildings) == "table" and rep.buildings or {}
		out.buildings = { covered = b.covered, inView = b.inView, cellPx = b.cellPx }
	end
	return out
end

-- Whether the window state (REP_KEY .ui) is the window's now: written within
-- UI_STALE seconds of now (the application time, the same clock in both Lua
-- states [推測]). A state that came back with a loaded save is older.
function proto.uiFresh(ui, now)
	if type(ui) ~= "table" or type(ui.at) ~= "number" or type(now) ~= "number" then return false end
	local age = now - ui.at
	return age >= -0.5 and age <= proto.UI_STALE
end

------------------------------------------------------------------------
-- the state answer
------------------------------------------------------------------------

-- a group's colour as model.groupRGB has it (the state cannot load the
-- model): its gameColor, else its palette colour
local function groupRGB(g)
	local rgb = present.rgbOf(g.gameColor)
	if rgb then return rgb end
	local p = present.PALETTE[g.color] or present.PALETTE[0]
	return { p[1], p[2], p[3] }
end

local function idsOf(stops)
	local out = {}
	for _, s in ipairs(stops) do out[#out + 1] = s.id end
	return out
end

local function set(listOfIds)
	local out = {}
	for _, v in ipairs(type(listOfIds) == "table" and listOfIds or {}) do out[v] = true end
	return out
end

-- in:
--   town, name: the town asked for
--   plan: its plan (plan.lua's form) or nil
--   ui: the window state (bridge.snapshot) when it is fresh and of this town, else nil
--   lineInfo(line): { exists, vehicles = { {passengers, capacity} }, name } of a line
--     (a line's passengers sum only the numbers, its capacity every bus, so
--     their ratio can be low when a count is unknown; occupancy is the
--     average over the buses with both numbers)
--   array(t): marks a table to be written as a JSON list (the probe's ctx.array); identity by default
-- Returns the answer (plain tables).
function proto.state(input)
	local array = input.array or function(t) return t end
	-- a right-click menu of the map (e2e_bridge menuState), its lists
	-- marked
	local function mapMenu(menu)
		local copy = {}
		for k, v in pairs(menu) do copy[k] = v end
		local function list(l)
			for _, x in ipairs(l or {}) do
				if type(x) == "table" and x.rgb then x.rgb = array(x.rgb) end
			end
			return array(l or {})
		end
		copy.items = list(menu.items)
		if type(copy.head) == "table" then copy.head.groups = list(copy.head.groups) end
		return copy
	end
	local p, ui = input.plan, input.ui
	local out = { town = input.town, name = input.name, windowOpen = ui ~= nil and ui.open == true,
		planSaved = input.saved == true }
	if ui and ui.error then out.error = ui.error end
	-- the planner's settings (spec 11.90): values, stored (whether the save's
	-- entry was read), defaults, window (whether its window is up)
	if ui and type(ui.settings) == "table" then out.settings = ui.settings end
	-- the last press of a line, vehicle or station window's planner button
	-- (jump.press): kind, entity, line, town, action, group, list, k, why
	if ui and type(ui.jump) == "table" then out.jump = ui.jump end
	-- the row that press marked (controls.markRow): kind, group, stop or
	-- vehicle, vehK, n, drawn (the last draw made its row), gone (what took
	-- the last mark away), scroll (the scroll to it: target, rowWhy, tries,
	-- ok, reached, why); nil with no planner open
	if ui and type(ui.mark) == "table" then out.mark = ui.mark end
	-- the stops placed by hand: what the mouse does with them, the last
	-- click, the line over the map, the last placing (docs/e2e.md hand)
	if ui and type(ui.hand) == "table" then out.hand = ui.hand end
	-- the places the options keep away from: excluded stops' and deleted ones'
	out.avoid = array(p and plan.avoidPlaces(p) or {})
	-- the window's buildings: { read, drawn, series, cellPx, inView, covered,
	-- mode, sample } (BHP-3, BHP-13)
	if ui and type(ui.buildings) == "table" then
		local b = ui.buildings
		out.buildings = { read = b.read, drawn = b.drawn, series = b.series, cellPx = b.cellPx,
			inView = b.inView, covered = b.covered, mode = b.mode,
			sample = array(type(b.sample) == "table" and b.sample or {}) }
	end
	-- the map's last draw: { kind = full|pan, ms, series, full, draws, mode,
	-- plannerMs, plannerDraws, liveDraws, rowsDrawn } (ui.lua PAN_MODE)
	if ui and type(ui.map) == "table" then
		local mp = ui.map
		out.map = { kind = mp.kind, ms = mp.ms, series = mp.series, flowSeries = mp.flowSeries, full = mp.full,
			draws = mp.draws, mode = mp.mode, roads = mp.roads,
			plannerMs = mp.plannerMs, plannerDraws = mp.plannerDraws,
			-- the 2 s read's draws by why, the line rows' numbers as drawn (BHP-116)
			liveDraws = mp.liveDraws, rowsDrawn = mp.rowsDrawn,
			-- what the open took and its first draw, the last live read's
			-- ms and steps (the bridge's map; left out here before, so the
			-- state had none of them though the record did)
			openTimes = mp.openTimes, firstDraw = mp.firstDraw, liveMs = mp.liveMs, liveSteps = mp.liveSteps,
			liveGroups = mp.liveGroups, liveCounts = mp.liveCounts,
			-- the range discs of the toggle placed and the toggle; the marks of stops to
			-- place and Place stops' number
			ranges = mp.ranges, rangesOn = mp.rangesOn, planned = mp.planned, toPlaceCount = mp.toPlaceCount,
			-- the stops' rectangles' series and their Charts (spec 11.8: 1
			-- while there is one to draw, 0 when none; no blinking second)
			rectSeries = mp.rectSeries, rectCharts = mp.rectCharts,
			-- the map's layers bottom up: { name, n: what each holds }
			layers = mp.layers,
			-- the circles whose streets were read, the town's first: { r,
			-- hub, depot or stop (what one past it was read for) }
			readAreas = array(type(mp.readAreas) == "table" and mp.readAreas or {}) }
	end
	if ui then out.showRanges = ui.showRanges == true end
	-- the game's lines against the plan's (e2e_bridge lineWatchState)
	if ui and type(ui.lineWatch) == "table" then
		local w = ui.lineWatch
		out.lineWatch = { changed = array(type(w.changed) == "table" and w.changed or {}), pending = w.pending == true,
			pendingWhy = w.pendingWhy, waiting = w.waiting, rereads = w.rereads, lastMs = w.lastMs, last = w.last,
			shown = w.shown == true, reads = w.reads, unread = w.unread }
	end
	-- the plan's stops deleted in the game (e2e_bridge goneWatchState)
	if ui and type(ui.goneWatch) == "table" then
		local w, l = ui.goneWatch, ui.goneWatch.last
		out.goneWatch = { waiting = w.waiting, seen = array(type(w.seen) == "table" and w.seen or {}), dropped = w.dropped,
			rest = type(w.rest) == "table" and array(w.rest) or nil,
			last = type(l) == "table" and { ids = array(l.ids or {}), stops = array(l.stops or {}), hub = l.hub == true,
				by = l.by } or nil }
	end
	-- the stops tab's excluded list's rows as last drawn (no
	-- "...", the tag under the name when the whole name
	-- does not fit beside it): [{ stop, room, width, beside, lines,
	-- tagBelow, fontPx, text }]; window only, after that tab drew one
	if ui and type(ui.excludedRows) == "table" then out.excludedRows = array(ui.excludedRows) end
	-- the bars over and under the map as last drawn (spec 11.26 4, 5a;
	-- ui.lua topBar, bottomBar, written by e2e_bridge as bars): top {
	-- ranges (the stops tab only), zoom }, legend (its keys in order), undo
	-- and redo { enabled, tooltip, icon }. Window only, after the first draw
	-- (BHP-57: the bridge wrote it, the answer left it out)
	if ui and type(ui.bars) == "table" then
		local b = ui.bars
		local function button(x)
			if type(x) ~= "table" then return nil end
			return { enabled = x.enabled == true, tooltip = x.tooltip, icon = x.icon }
		end
		local top = type(b.top) == "table" and b.top or nil
		out.bars = {
			top = top and { ranges = top.ranges, zoom = array(type(top.zoom) == "table" and top.zoom or {}) } or nil,
			legend = array(type(b.legend) == "table" and b.legend or {}),
			undo = button(b.undo), redo = button(b.redo),
			-- the legend's lines (spec 3.3 and 11.28 14
			-- (c): 2 when its entries did not fit beside Undo / Redo), the
			-- keys on the second line in order (empty on one line), its
			-- width on one line and the first line's room (UI px), and how
			-- much higher the bar and lower the map are (section.LEGEND_ROW2)
			legendRows = b.legendRows,
			legendRow2 = array(type(b.legendRow2) == "table" and b.legendRow2 or {}),
			legendWidth = b.legendWidth, legendRoom = b.legendRoom, legendExtra = b.legendExtra,
			-- the entries whose room the lines keep but not drawn now (the
			-- one-way's while the mouse is off the 両回りループ, spec 11.28)
			legendHidden = array(type(b.legendHidden) == "table" and b.legendHidden or {}),
		}
		-- what a swatch has on it, by the entry's key: { icon (the path),
		-- class }; the excluded stop's × is base's window close icon
		if type(b.legendMarks) == "table" then
			local marks = {}
			for k, x in pairs(b.legendMarks) do
				if type(x) == "table" then marks[tostring(k)] = { icon = x.icon, class = x.class } end
			end
			out.bars.legendMarks = marks
		end
	end
	-- the lines tab's route bar as last drawn (spec 3.9, 11.36; ui.lua
	-- routeBar, controls.routeBar): shown (the current group's square and
	-- name: the lines tab with a group), switch ("経路" and "標準｜カスタム": a bus
	-- group), rowsShown (the weight rows over the map: "BHP", or a tram
	-- group's four, 11.44), group (its id), mode, enabled (pressable: no build
	-- running), name { text, lines, room, fontPx }; rows: the weight rows
	-- drawn, { item, level, icon, tooltip }; swatch { look, color, rgb, why }.
	-- Window only, after the first draw
	if ui and type(ui.routeBar) == "table" then
		local rb = ui.routeBar
		local rows = {}
		for _, r in ipairs(type(ui.weightRows) == "table" and ui.weightRows or {}) do
			if type(r) == "table" then
				rows[#rows + 1] = { item = r.item, level = r.level, icon = r.icon, tooltip = r.tooltip }
			end
		end
		-- vanillaBlocked (spec 3.9, 11.51): why a tram group's 標準 is grey
		-- { why ("new", "noTrack", "wait", "noSearch"), legs = { {k, i, from,
		-- to} } }, nil when it can be pressed and for a bus group
		local vb = type(rb.vanillaBlocked) == "table" and rb.vanillaBlocked or nil
		local vbLegs = {}
		for _, l in ipairs(vb and type(vb.legs) == "table" and vb.legs or {}) do
			if type(l) == "table" then vbLegs[#vbLegs + 1] = { k = l.k, i = l.i, from = l.from, to = l.to } end
		end
		out.routeBar = { shown = rb.shown == true, switch = rb.switch == true, rowsShown = rb.rowsShown == true,
			group = rb.group, mode = rb.mode, enabled = rb.enabled == true, tram = rb.tram == true or nil,
			vanillaBlocked = vb and { why = vb.why, legs = array(vbLegs), tip = vb.tip } or nil,
			name = type(rb.name) == "table" and { text = rb.name.text, lines = rb.name.lines, room = rb.name.room,
				fontPx = rb.name.fontPx } or nil,
			rows = array(rows),
			-- the colour square (BHP-74): sheet (the section's chooser colour,
			-- rgb) or class (the palette's bhp-c<color>; why: no StyleSheet)
			swatch = type(rb.swatch) == "table" and { look = rb.swatch.look, color = rb.swatch.color,
				rgb = type(rb.swatch.rgb) == "table" and { rb.swatch.rgb[1], rb.swatch.rgb[2], rb.swatch.rgb[3] } or nil,
				why = rb.swatch.why } or nil }
	end
	-- the base game's path search as the window saw it (window only;
	-- model.pathProbe): { fnType, mtType, bus, tram, canFindPath, lastCall =
	-- { ok, mode, error } }
	-- the stops the view the window opened at left out ({ cargo, far },
	-- model.viewPoints, spec 11.22) and bus or tram for a group the planner
	-- makes now (model.firstMode); window only
	if ui and type(ui.viewLeft) == "table" then
		out.viewLeft = { cargo = ui.viewLeft.cargo or 0, far = ui.viewLeft.far or 0 }
	end
	if ui and (ui.firstMode == "tram" or ui.firstMode == "bus") then out.firstMode = ui.firstMode end
	if ui and type(ui.pathProbe) == "table" then
		local pp = ui.pathProbe
		local last = type(pp.lastCall) == "table" and pp.lastCall or nil
		out.pathProbe = { fnType = pp.fnType, mtType = pp.mtType, bus = pp.bus, tram = pp.tram,
			canFindPath = pp.canFindPath == true,
			lastCall = last and { ok = last.ok == true, mode = last.mode, error = last.error } or nil }
	end
	if not p then
		out.plan = false
		out.groups, out.excluded, out.loose, out.stops, out.builtLines, out.lines =
			array({}), array({}), array({}), array({}), array({}), array({})
		out.undo, out.redo = ui and ui.undo or 0, ui and ui.redo or 0
		out.message = ui and ui.message or nil
		return out
	end
	out.plan = true
	-- the tab the window shows, the stops dropped at its open because the
	-- game no longer has them (window only); the stops in the game in no
	-- group (the lines tab's yellow row) and the stops to place; the stops
	-- saved twice and made one at that open (BHP-36, only when some were)
	if ui then out.tab, out.gone, out.merged = ui.tab, ui.gone, ui.merged end
	-- the saved option placed again at that open (BHP-55,
	-- model.reapplyOption): { option, applied, why, before, after, kept,
	-- replaced, added }; window only, a saved plan only
	if ui and type(ui.reopen) == "table" then
		local r = ui.reopen
		out.reopen = { option = r.option, applied = r.applied == true, why = r.why, before = r.before,
			after = r.after, kept = r.kept, replaced = r.replaced, added = r.added }
	end
	-- the stops to place whose street went while the window was open,
	-- placed again (spec 3.3 2026-12-12, model.replanLost): the last time
	-- { seq, from, lost, stops, option, applied, why, before, after, kept,
	-- replaced, added, left }; window only, none until it has been
	if ui and type(ui.replan) == "table" then
		local r = ui.replan
		local ids = {}
		for i, id in ipairs(type(r.stops) == "table" and r.stops or {}) do ids[i] = tostring(id) end
		out.replan = { seq = r.seq, from = r.from, lost = r.lost, stops = array(ids), option = r.option,
			applied = r.applied == true, why = r.why, before = r.before, after = r.after, kept = r.kept,
			replaced = r.replaced, added = r.added, left = r.left }
	end
	-- the coverage and the people beside the tabs, { pct, hit, n, people,
	-- total, by } (spec 11.14, 11.16: pct of the n buildings by count, hit
	-- of them reached; people of the homes; window only). by: how the
	-- people were counted, "residents" or "capacity" (spec 11.19,
	-- model.coverage); it was dropped here, so the answer docs/e2e.md asks
	-- for never reached the probe (BHP-49). Capacity
	-- when the window left it out, as the window counts then.
	if ui and type(ui.coverage) == "table" then
		local c = ui.coverage
		out.coverage = { pct = c.pct, hit = c.hit, n = c.n, people = c.people, total = c.total,
			by = c.by == "residents" and "residents" or "capacity" }
	end
	-- the window's count leaves out the stops a line of the player stops
	-- at (model.unsorted); without the window, the plan's alone
	out.unsorted = array(ui and type(ui.unsorted) == "table" and ui.unsorted or idsOf(plan.unsorted(p)))
	out.toPlace = array(idsOf(plan.toPlace(p)))
	out.option = p.option
	out.current = (ui and ui.current ~= nil) and ui.current or p.current
	-- entity: the station group its lines start at, nil while its stop is to
	-- place
	if p.hub then
		local s = p.hub.kind == "stop" and plan.stop(p, p.hub.id) or nil
		local entity = nil
		if p.hub.kind == "cand" then entity = p.hub.id elseif s then entity = s.entity end
		out.hub = { kind = p.hub.kind, id = p.hub.id, entity = entity, name = ui and ui.hubName or nil }
	end
	-- how the window chose the hub (window only; e2e_bridge's hubPick)
	if ui and type(ui.hubPick) == "table" then
		local hp = ui.hubPick
		out.hubPick = { rule = hp.rule, from = hp.from, hub = hp.hub, station = hp.station, stop = hp.stop,
			stationDist = hp.stationDist, nearestStop = hp.nearestStop, noStreet = hp.noStreet,
			terminals = array(type(hp.terminals) == "table" and hp.terminals or {}),
			stations = array(type(hp.stations) == "table" and hp.stations or {}),
			apart = array(type(hp.apart) == "table" and hp.apart or {}) }
	end
	if ui and type(ui.options) == "table" then
		local opts = {}
		for i, o in ipairs(ui.options) do
			opts[#opts + 1] = { option = i, target = o.target, stops = o.count, coverage = o.share,
				chosen = i == p.option }
		end
		out.options = array(opts)
	end
	-- the stops
	local hubStop = plan.hubStopId(p)
	local stops, excluded, loose = {}, {}, {}
	-- lines: the names of the lines that stop there, cargo: only cargo
	-- stops there (both as the window read them at open; window only);
	-- cargoOut: the planner excluded it for that, kept: the player put
	-- such a stop back
	local info = ui and type(ui.stopInfo) == "table" and ui.stopInfo or {}
	for _, s in ipairs(p.stops or {}) do
		local si = type(info[s.id]) == "table" and info[s.id] or nil
		-- alsoIn: the other groups of a stop two game lines share
		local also = nil
		if type(s.alsoIn) == "table" then
			also = {}
			for gid in pairs(s.alsoIn) do also[#also + 1] = gid end
			table.sort(also)
			also = array(also)
		end
		stops[#stops + 1] = { id = s.id, name = s.name, x = s.x, y = s.y, group = s.group, alsoIn = also,
			excluded = s.excluded == true,
			-- put there by hand, on which street and where along it
			hand = s.hand == true or nil, edge = s.hand and s.edge or nil, param = s.hand and s.param or nil,
			erase = s.erase ~= nil or nil,
			from = s.from and { entity = s.from.entity, x = s.from.x, y = s.from.y, cx = s.from.cx, cy = s.from.cy } or nil,
			exists = s.phys == true, existing = s.existing == true, entity = s.entity, hub = s.id == hubStop or nil,
			lines = si and array(type(si.lines) == "table" and si.lines or {}) or nil,
			cargo = si and si.cargo == true or nil,
			cargoOut = s.cargoOut == true or nil, kept = s.kept == true or nil,
			-- a terminal among the stops,
			-- a stop excluded but in a game line's group; window only
			terminal = s.terminal == true or nil, lineIn = s.lineIn == true or nil,
			-- only trams stop there (spec 11.75); window only
			tramOnly = s.tramOnly == true or nil,
			-- where its mark and ground circle are drawn (spec 11.5,
			-- coverage.at), and the circles its range is counted through
			-- and its discs drawn ({x, y, r}, coverage.areasOf: read from
			-- the game; nil for a stop still to place, one of 160 m at
			-- x, y); window only
			cx = s.cx, cy = s.cy, areas = type(s.areas) == "table" and array(s.areas) or nil }
		if s.excluded then excluded[#excluded + 1] = s.id
		elseif not plan.inAnyGroup(p, s) and s.id ~= hubStop then loose[#loose + 1] = s.id end
	end
	out.stops, out.excluded, out.loose = array(stops), array(excluded), array(loose)
	-- the groups and their lines
	local openStops, openVeh = set(ui and ui.openStops), set(ui and ui.openVeh)
	local cardsDrawn, cardsCurrent = set(ui and ui.cardsDrawn), set(ui and ui.cardsCurrent)
	local routes = ui and type(ui.routes) == "table" and ui.routes or {}
	local paths = ui and type(ui.paths) == "table" and ui.paths or {}
	local plannedWaypoints = ui and type(ui.plannedWaypoints) == "table" and ui.plannedWaypoints or {}
	local lineWaypoints = ui and type(ui.lineWaypoints) == "table" and ui.lineWaypoints or {}
	local expectWaypoints = ui and type(ui.expectWaypoints) == "table" and ui.expectWaypoints or {}
	local blockedButtons = ui and type(ui.blockedButtons) == "table" and ui.blockedButtons or nil
	local oneWays = ui and type(ui.oneWays) == "table" and ui.oneWays or nil
	local kindAutos = ui and type(ui.kindAutos) == "table" and ui.kindAutos or {}
	local loopKinds = ui and type(ui.loopKinds) == "table" and ui.loopKinds or {}
	-- true / false with the window's read, nil without it
	local function blockedOf(list, gid)
		if not list then return nil end
		local l = list[tostring(gid)]
		return type(l) == "table" and #l > 0
	end
	local oranges = ui and type(ui.oranges) == "table" and ui.oranges or nil
	local lineRows = ui and type(ui.lineRows) == "table" and ui.lineRows or {}
	local nameTips = ui and type(ui.nameTips) == "table" and ui.nameTips or nil
	-- (spec 8, 11.50: the cut legs and the lines' short rows, by group)
	local trackCuts = ui and type(ui.trackCuts) == "table" and ui.trackCuts or {}
	local lineNotes = ui and type(ui.lineNotes) == "table" and ui.lineNotes or {}
	-- (spec 8, 11.51: why the build leaves a tram group on 標準 out, by group)
	local buildBlocks = ui and type(ui.buildBlocks) == "table" and ui.buildBlocks or {}
	-- (spec 8, 11.52: the rows of its planned ways, by group)
	local routeNotes = ui and type(ui.routeNotes) == "table" and ui.routeNotes or {}
	-- (spec 11.89: a better way for a built group, by group)
	local routeUpdates = ui and type(ui.routeUpdates) == "table" and ui.routeUpdates or {}
	local function routeUpdateOf(gid)
		local u = routeUpdates[tostring(gid)]
		u = type(u) == "table" and u or {}
		local update, same = nil, nil
		if type(u.update) == "table" then
			update = { lines = {} }
			for i, l in ipairs(u.update.lines or {}) do
				update.lines[i] = { k = l.k, line = l.line, legs = array(l.legs or {}),
					cost = { now = l.cost.now, calc = l.cost.calc }, length = { now = l.length.now, calc = l.length.calc },
					newTrack = l.newTrack }
			end
			array(update.lines)
		elseif type(u.same) == "table" then
			same = { why = u.same.why }
			if type(u.same.legs) == "table" then
				same.legs = {}
				for i, l in ipairs(u.same.legs) do same.legs[i] = { k = l.k, i = l.i, why = l.why } end
				array(same.legs)
			end
		end
		return update, same
	end
	local groups, built, lines = {}, {}, {}
	for _, g in ipairs(p.groups or {}) do
		local routeUpdate, routeSame = routeUpdateOf(g.id)
		local route = routes[tostring(g.id)]
		local path = paths[tostring(g.id)]
		local gl = {}
		for k, line in ipairs(g.lines or {}) do
			gl[#gl + 1] = line
			built[#built + 1] = line
			local info = input.lineInfo and input.lineInfo(line) or {}
			local occs, pax, cap, models, seen, consists = {}, 0, 0, {}, {}, {}
			for _, v in ipairs(info.vehicles or {}) do
				local mid = present.num(v.model)
				if mid and not seen[mid] then seen[mid] = true; models[#models + 1] = mid end
				-- the vehicle's consist as state.consists keys it: every part's
				-- model in order (nil when its parts were not read)
				local parts = {}
				for i, id in ipairs(type(v.models) == "table" and v.models or {}) do
					local n = present.num(id)
					if not n or n % 1 ~= 0 then parts = {}; break end
					parts[i] = string.format("%d", n)
				end
				consists[#consists + 1] = #parts > 0 and table.concat(parts, ",") or false
				-- only finite numbers: one odd value must not end the state (BHP-2)
				pax = pax + (present.num(v.passengers) or 0)
				cap = cap + (present.num(v.capacity) or 0)
				occs[#occs + 1] = present.occupancy(v.passengers, v.capacity)
			end
			lines[#lines + 1] = { line = line, group = g.id, k = k, exists = info.exists == true,
				vehicles = #(info.vehicles or {}), passengers = pax, capacity = cap,
				-- the models of its vehicles, once each, in order (which tram was bought)
				models = array(models),
				-- each vehicle's consist key, in the line's order (false: not read):
				-- what a purchase or a replacement put on the line (spec 3.7)
				consists = array(consists),
				-- its name in the game now, as the Line Manager button's tooltip has it
				-- (nil when empty or not read)
				name = type(info.name) == "string" and info.name ~= "" and info.name or nil,
				-- its colour in the game now ({r, g, b}, its COLOR component;
				-- nil when not read): the group's rgb follows it within 2 s
				color = type(info.color) == "table" and array(info.color) or nil,
				-- the average of each bus's occupancy, as the group shows it
				occupancy = present.average(occs) }
		end
		groups[#groups + 1] = {
			id = g.id, name = g.name, kind = g.kind, color = g.color, status = plan.status(p, g),
			-- the name the player gave it, shown in name's place; nil none
			customName = g.customName,
			-- its number in the save's order of the groups (orderstore.lua; the
			-- groups are listed by it), nil none yet
			orderNo = g.orderNo,
			-- its kind follows its stops (spec 11.64, 11.86: plan.lua's
			-- kindAuto); nil none
			kindAuto = kindAutos[tostring(g.id)] == true or nil,
			-- the loop it is with enough stops, "loop1" / "loop" (spec 11.96:
			-- plan.lua's loopKind); nil none
			loopKind = loopKinds[tostring(g.id)],
			buildable = plan.buildable(p, g), stops = array(idsOf(plan.groupStops(p, g.id))),
			route = type(route) == "table" and array(route) or nil, veh = g.veh, lines = array(gl),
			mode = plan.mode(g),
			-- its route (spec 3.9, 11.36: plan.route, the group's own value,
			-- kept on a tram group, which is built as Vanilla): { mode
			-- ("vanilla" / "bhp"), turn, homes, hub (0..3), stored (the save
			-- keeps a value for its lines: read at the open or written by a
			-- build, spec 4.3), plannedWaypoints (the waypoints the next build
			-- sends a BHP group not built as it is, every line's: spec 4.5,
			-- 11.36; window only, nil for the others), lineWaypoints (the
			-- waypoints its game lines have now, every line's, as last read;
			-- window only), expectWaypoints (those the last build in this
			-- window sent its lines that got BHP's or had them taken off:
			-- spec 4.4, 4.5 9; window only) }. Not "route", which is the
			-- order the map draws (window only)
			routeValue = (function()
				local r = plan.route(g)
				-- (a tram group's mode: its 標準｜カスタム as used, plan.tramMode;
				-- カスタム with no tram lines whatever it keeps, spec 8 11.51)
				local mode = plan.mode(g) == "tram" and plan.routeUsed(g).mode or r.mode
				return { mode = mode, turn = r.turn, homes = r.homes, hub = r.hub,
					-- (a tram group's fourth level, 11.44)
					track = plan.mode(g) == "tram" and weights.trackLevel(r) or nil,
					stored = g.routeStored == true,
					plannedWaypoints = plannedWaypoints[tostring(g.id)], lineWaypoints = lineWaypoints[tostring(g.id)],
					expectWaypoints = expectWaypoints[tostring(g.id)] }
			end)(),
			-- a tram-only stop is among its stops (spec 11.75,
			-- plan.hasTramOnly), and why its bus button is grey:
			-- "tramonly"; window only
			tramOnly = plan.hasTramOnly(p, g) or nil,
			busBlocked = plan.mode(g) == "tram" and plan.hasTramOnly(p, g) and "tramonly" or nil,
			-- the one-way streets of its first line (spec 11.28, model.oneWay:
			-- its legs' and its waypoints' streets; [] none) and whether they
			-- keep "両回りループ" from being chosen; window only
			oneWay = oneWays and array(type(oneWays[tostring(g.id)]) == "table" and oneWays[tostring(g.id)] or {}) or nil,
			kindBlocked = blockedOf(oneWays, g.id),
			-- the first row's buttons drawn grey with their reason as the
			-- tooltip (BHP-61: enabled, class disabled, a press does
			-- nothing): { { segment (mode, kind), value, tooltip, class } };
			-- window only, as last drawn
			blockedButtons = blockedButtons and array(type(blockedButtons[tostring(g.id)]) == "table"
				and blockedButtons[tostring(g.id)] or {}) or nil,
			-- the section's values in orange (spec 3.6, 11.8, model.orange:
			-- stops, length, veh, mode, kind, noHub; [] none); window only
			orange = oranges and array(type(oranges[tostring(g.id)]) == "table" and oranges[tostring(g.id)] or {}) or nil,
			-- a row per line in the game (spec 3.6, 3.7, model.lineRows: line,
			-- lane, vehicles, frequencySec and frequency (the base line
			-- window's, spec 11.39), name, laneTip, roundM, roundKm, avgKmh,
			-- frequencyTip (11.39 8, 10), occ (= occNow), occNow, occRec,
			-- recLaps, recBlank, vehText, recText (spec 11.66), recOpen,
			-- rec, wire (the streets + and 入れ替え
			-- put the catenary on first, spec 11.12), add and replace with
			-- disabled and why; [] for a group with no lines); window only
			lineRows = ui and array(type(lineRows[tostring(g.id)]) == "table" and lineRows[tostring(g.id)] or {}) or nil,
			-- the name's tooltip (spec 3.6, 11.39 9: its state's sentence,
			-- then its lines' names in the game a line each); window only
			nameTip = nameTips and nameTips[tostring(g.id)] or nil,
			-- its legs whose track is cut ({ legs = { {k, i, from, to, line,
			-- stop, problem, streets} }, streets, inBuild }, nil: none) and its
			-- lines' short rows of their problems ({ {k, kind, from, to, more,
			-- legs, text} }, [] none) (spec 3.3, 6.1, 8, 11.50); window only
			trackCut = trackCuts[tostring(g.id)],
			-- 路線を作る would give its built lines a better way ({ lines = {
			-- {k, line, legs, cost = { now, calc } (s), length = { now, calc }
			-- (m), newTrack} } }), else why not (routeSame { why, legs };
			-- neither: not built, or on 標準) (spec 11.89); window only
			routeUpdate = routeUpdate, routeSame = routeSame,
			-- why the build leaves it out ({ why = "noTrack" | "wait" |
			-- "noSearch", legs = { {k, i, from, to} } }, nil: it does not; a
			-- tram group on 標準, spec 4.5 8 11.51); window only
			buildBlock = (function()
				local b = buildBlocks[tostring(g.id)]
				if type(b) ~= "table" then return nil end
				return { why = b.why, legs = array(type(b.legs) == "table" and b.legs or {}) }
			end)(),
			-- the rows of its planned ways its section drew ({ {key, text,
			-- warn} }, [] none: BHP_HUB_NOROAD, BHP_NOROAD_N, BHP_NOTRACK_STD,
			-- BHP_ROUTE_AUTO_CUSTOM; spec 6.1, 8, 11.52); window only
			routeNotes = ui and array(type(routeNotes[tostring(g.id)]) == "table" and routeNotes[tostring(g.id)] or {}) or nil,
			-- a tram group on 標準 an edit marked, not judged yet (spec 11.52
			-- 1, 2: true until the TRAM search's answer; nil none)
			autoCustom = g.autoCustom == true or nil,
			lineNotes = ui and array((function()
				local list = type(lineNotes[tostring(g.id)]) == "table" and lineNotes[tostring(g.id)] or {}
				for _, r in ipairs(list) do if type(r.legs) == "table" then r.legs = array(r.legs) end end
				return list
			end)()) or nil,
			hand = type(g.order) == "table" or nil,
			-- the order row's words (spec 3.6): "game", "hand" or "auto"
			orderKind = plan.orderKind(p, g),
			-- whether a stop that comes in is put where it adds least, not at
			-- the end (BHP-115): also for "hand" made by no drag
			inserts = plan.inserts(p, g),
			-- read from the game at open (2026-11-30): what the game had
			-- (origin: its lines, kind, mode, vehicles, order, colour) and
			-- what the window changed since (changes: plan.originDiff); a
			-- group made in the window has neither. start: its own first
			-- stop when the game's line starts there, not at the plan's hub
			-- noHub: the group does not stop at the hub (its toggle); origin's
			-- noHub what it was read as, pick why a line with no vehicles
			-- was read as bus or tram ({mode, why, depots}, model.emptyMode)
			noHub = g.noHub == true,
			origin = type(g.origin) == "table" and {
				lines = array(type(g.origin.lines) == "table" and g.origin.lines or {}), kind = g.origin.kind,
				mode = g.origin.mode, veh = g.origin.veh,
				order = array(type(g.origin.order) == "table" and g.origin.order or {}),
				color = type(g.origin.color) == "table" and array(g.origin.color) or nil,
				noHub = g.origin.noHub == true,
				pick = type(g.origin.pick) == "table" and { mode = g.origin.pick.mode, why = g.origin.pick.why,
					depots = g.origin.pick.depots } or nil } or nil,
			changes = type(g.origin) == "table" and array(plan.originDiff(p, g) or {}) or nil,
			start = type(g.start) == "table" and { group = g.start.group, stop = g.start.stop } or nil,
			gameColor = type(g.gameColor) == "table" and array(g.gameColor) or nil,
			-- the colour the swatch and the map draw the group in
			-- (model.groupRGB: gameColor, else the palette's colour), and
			-- what the swatch was drawn as: "chooser" (base's colour
			-- chooser) or "plain" (the square of before; window only)
			rgb = array(groupRGB(g)),
			swatch = ui and type(ui.swatchesDrawn) == "table" and ui.swatchesDrawn[tostring(g.id)] or nil,
			-- the way on the streets the map draws (window only): legs, of
			-- them on the streets, points drawn, stops not linked by road,
			-- the hub on no street (BHP-22)
			path = type(path) == "table" and { legs = path.legs, roadLegs = path.roadLegs, points = path.points,
				length = path.length, hubNoRoad = path.hubNoRoad == true or nil, hubOff = path.hubOff == true or nil,
				noRoad = array(type(path.noRoad) == "table" and path.noRoad or {}),
				-- the tram-only stops too far for their streets to be read
				tooFar = array(type(path.tooFar) == "table" and path.tooFar or {}) } or nil,
			current = g.id == out.current, stopsOpen = openStops[g.id] == true, vehiclesOpen = openVeh[g.id] == true,
			-- which of them: the line rows' k (0: the button of a group with no lines)
			vehiclesOpenLines = ui and openVeh[g.id] and type(ui.openVehLines) == "table"
				and array(ui.openVehLines[tostring(g.id)] or {}) or nil,
			-- the card as the lines tab last drew it: "current" (its own
			-- ground), "plain", nil when not drawn
			card = cardsDrawn[g.id] and (cardsCurrent[g.id] and "current" or "plain") or nil,
			-- the frame its section was drawn with (spec 11.15): "new",
			-- "built" or "changed" (the class, not the status); the last
			-- drawn, kept like card after the tab or the group goes; nil
			-- when never drawn
			frame = ui and type(ui.framesDrawn) == "table" and ui.framesDrawn[tostring(g.id)] or nil,
			-- its line rows' length, frequency and occupancy drawn on a line
			-- of their own under the buttons (section.lineValuesWrap: a
			-- row's estimate past the card's inside, 432, at the font
			-- setting's sizes; both rows of a loop both ways together):
			-- true, false (one line), nil when the lines tab drew no line
			-- rows for it; valuesWidth: the widest row's estimate on one
			-- line (UI px)
			valuesBelow = (function()
				if not ui or type(ui.valuesBelowDrawn) ~= "table" then return nil end
				return ui.valuesBelowDrawn[tostring(g.id)]
			end)(),
			valuesWidth = (function()
				if not ui or type(ui.valuesWidthDrawn) ~= "table" then return nil end
				return ui.valuesWidthDrawn[tostring(g.id)]
			end)(),
			-- its open stop list's rows as the window last drew them (spec
			-- 3.6, 11.26 11a and the excluded word): [{kind ("stop", "hub",
			-- "waypoint", "turn", "order"), stop, n, grip, excl,
			-- (a waypoint row, spec 11.30: stop (the row it is under: "hub"
			-- or a stop id), wp, n (none when gone), gone, live, index,
			-- line, visit, q, removable and x (its × drawn: a live row's,
			-- spec 11.48), planned (BHP's planned waypoint, not the game
			-- line's), tooltip), name ({ room, min,
			-- lines, tagsBelow, tagLines, fontPx }: the name's room and
			-- lines, whether its tags went under it), tag ({ text, noValue }:
			-- the tags drawn, noValue when they begin with the grey dash of
			-- waiting people not read)}]; window
			-- only, while the list is open
			rows = ui and openStops[g.id] and type(ui.listRows) == "table"
				and type(ui.listRows[tostring(g.id)]) == "table" and array(ui.listRows[tostring(g.id)]) or nil,
			-- the open's turn of its loop to start at the hub (spec 11.26
			-- 11b): { state ("done", "pending",
			-- "refused", "skipped"), why, lines = [{ line, k, state, why,
			-- from (the station group it started at), to (the hub's) }] };
			-- nil when its lines started at the hub; window only
			rotated = (function()
				local r = ui and type(ui.rotated) == "table" and ui.rotated[tostring(g.id)] or nil
				if type(r) ~= "table" then return nil end
				return { state = r.state, why = r.why, lines = array(type(r.lines) == "table" and r.lines or {}) }
			end)(),
			-- the stop list's waiting people (spec 3.6 11b, model.waitRows):
			-- stopsWaiting [{ stop ("hub" for the hub's row), n (nil: not
			-- read), none (no number: the hub of a group that does not stop
			-- there) }] in the list's order, waitTotal (nil when a row is not
			-- read), waitColumn { digits, width, total, totalText, fontPx }
			-- as last drawn (nil while the list was not drawn); window only
			stopsWaiting = (function()
				local w = ui and type(ui.waits) == "table" and ui.waits[tostring(g.id)] or nil
				return w and array(w.rows or {}) or nil
			end)(),
			waitTotal = ui and type(ui.waits) == "table" and ui.waits[tostring(g.id)]
				and ui.waits[tostring(g.id)].total or nil,
			waitColumn = ui and type(ui.waits) == "table" and ui.waits[tostring(g.id)]
				and ui.waits[tostring(g.id)].column or nil,
		}
	end
	out.groups, out.builtLines, out.lines = array(groups), array(built), array(lines)
	-- the routes kept in the save (spec 4.3, 11.36, routestore.lua) as the
	-- window has them: swept of the lines gone at the open, then as last
	-- written: { lines = { ["<line id>"] = "<mode>:<turn>:<homes>:<hub>" },
	-- last }; window only
	if ui and type(ui.routeStore) == "table" then
		local rs = ui.routeStore
		local lines = {}
		for k, v in pairs(type(rs.lines) == "table" and rs.lines or {}) do
			if type(k) == "string" and type(v) == "string" then lines[k] = v end
		end
		out.routeStore = { lines = lines, last = type(rs.last) == "string" and rs.last or nil }
	end
	-- the groups' order kept in the save (orderstore.lua) as the window has
	-- it: { lines = { ["<line id>"] = n }, next, read }; read false: the open
	-- could not read it; window only
	if ui and type(ui.orderStore) == "table" then
		local ost = ui.orderStore
		local lines = {}
		for k, v in pairs(type(ost.lines) == "table" and ost.lines or {}) do
			if type(k) == "string" and type(v) == "number" then lines[k] = v end
		end
		out.orderStore = { lines = lines, next = type(ost.next) == "number" and ost.next or nil, read = ui.orderRead == true }
		-- the last write of it (nil: none since the open, nothing to write)
		local wr = ui.orderWrite
		if type(wr) == "table" then
			out.orderStore.write = { what = type(wr.what) == "string" and wr.what or nil, ok = wr.ok == true,
				put = type(wr.put) == "number" and wr.put or nil, why = type(wr.why) == "string" and wr.why or nil }
		end
	end
	-- the names the player gave the groups, kept in the save per line
	-- (namestore.lua), as the window has them: { lines = { ["<line id>"] =
	-- name }, read (false: the open could not read them), write (the last
	-- one: { what, ok, why }) }; window only
	if ui and type(ui.nameStore) == "table" then
		local lines = {}
		for k, v in pairs(type(ui.nameStore.lines) == "table" and ui.nameStore.lines or {}) do
			if type(k) == "string" and type(v) == "string" then lines[k] = v end
		end
		out.nameStore = { lines = lines, read = ui.nameRead == true }
		local wr = ui.nameWrite
		if type(wr) == "table" then
			out.nameStore.write = { what = type(wr.what) == "string" and wr.what or nil, ok = wr.ok == true,
				why = type(wr.why) == "string" and wr.why or nil }
		end
	end
	-- the field a group's name is typed in, while it is open: { group, text
	-- (as typed so far) }; window only
	if ui and type(ui.nameEdit) == "table" then
		out.nameEdit = { group = ui.nameEdit.group, text = ui.nameEdit.text }
	end
	-- how the lines' platforms are picked now (spec 5.8, 11.49: "round" or
	-- "greedy", the e2e's platformchoice); window only
	if ui and (ui.platformChoice == "round" or ui.platformChoice == "greedy") then
		out.platformChoice = ui.platformChoice
	end
	-- the window's last read of the occupancy record (spec 11.40 S11,
	-- docs/e2e.md; e2e_bridge's recRead): at, ms, lines (decoded), why, off,
	-- offWhy, unread, empty, reads; window only, none before the first read
	-- (BHP-86: the bridge had it, this state did not copy it)
	if ui and type(ui.recRead) == "table" then
		local R = ui.recRead
		out.recRead = { at = R.at, ms = R.ms, lines = R.lines, why = R.why, off = R.off, offWhy = R.offWhy,
			unread = R.unread, empty = R.empty, reads = R.reads }
	end
	-- the last build's waypoints (spec 4.5 9, 8, 11.36: model.builtState):
	-- { waypointsSent, mismatchLegs, lines = { { group, k, line, mode
	-- ("replace" / "clear"; a loop's second line: "replace", its own BHP
	-- way's, spec 4.5 6, 11.37), why, op, ok, sent (per stop),
	-- sentTotal, capped, mismatchLegs ({ leg, why, sent, got }), back (per
	-- stop as read after), unread, hub ({ station, terminal, alternatives,
	-- how, why }), platformMismatch, plan, refix, relaid (a tram line's,
	-- 11.44),
	-- platformFallback ({ "stop:why" }: the stops left on the game's
	-- platform, spec 4.5 5b) } }, platforms = { { group, k, line, unread,
	-- stops = { { sent, read = { station, terminal, alternativeTerminals
	-- = { {station, terminal} } } } } } } (spec 4.5 9, 11.37: per stop as
	-- sent and as the line holds it after), platformMismatch (the stops
	-- whose station or terminal read is not the one sent, every line's) };
	-- window only, nil before a build
	if ui and type(ui.built) == "table" then
		local b = ui.built
		local lines = {}
		for i, l in ipairs(type(b.lines) == "table" and b.lines or {}) do
			local mis = {}
			for j, x in ipairs(type(l.mismatchLegs) == "table" and l.mismatchLegs or {}) do
				mis[j] = { leg = x.leg, why = x.why, sent = x.sent, got = x.got }
			end
			-- the hub stop as sent (spec 4.5 5: station, terminal and the
			-- alternatives of the same way, how they were told; why when the
			-- game's platform was left)
			local hub = nil
			if type(l.hub) == "table" then
				local alts = {}
				for j, x in ipairs(type(l.hub.alternatives) == "table" and l.hub.alternatives or {}) do
					if type(x) == "table" then alts[j] = { station = x.station, terminal = x.terminal } end
				end
				hub = { station = l.hub.station, terminal = l.hub.terminal, alternatives = array(alts), how = l.hub.how,
					why = l.hub.why }
			end
			-- a tram line's (spec 4.5 9b, 8, 11.44): the way it was made on,
			-- per leg { edges, turnBack, waypoints }, and the one rewrite
			-- after it was made
			local planned, refix = nil, nil
			if type(l.plan) == "table" then
				planned = {}
				for j, x in ipairs(l.plan) do
					local wps = {}
					for n, w in ipairs(type(x.waypoints) == "table" and x.waypoints or {}) do
						wps[n] = { entity = w.entity, lane = w.lane, param = w.param }
					end
					planned[j] = { edges = array(x.edges or {}), turnBack = x.turnBack and array(x.turnBack) or nil,
						waypoints = array(wps) }
				end
				planned = array(planned)
			end
			if type(l.refix) == "table" then
				local x, legs = l.refix, {}
				for j, o in ipairs(type(x.legs) == "table" and x.legs or {}) do legs[j] = { leg = o.leg, why = o.why } end
				refix = { sent = x.sent == true, legs = array(legs), added = x.added,
					left = array(type(x.left) == "table" and x.left or {}), worse = x.worse, why = x.why }
			end
			lines[i] = { group = l.group, k = l.k, line = l.line, mode = l.mode, why = l.why, op = l.op, ok = l.ok,
				sent = array(type(l.sent) == "table" and l.sent or {}), sentTotal = l.sentTotal, capped = l.capped,
				mismatchLegs = array(mis), back = type(l.back) == "table" and array(l.back) or nil, unread = l.unread,
				hub = hub, platformMismatch = l.platformMismatch, plan = planned, refix = refix, relaid = l.relaid,
				platformFallback = type(l.platformFallback) == "table" and array(l.platformFallback) or nil,
				-- a standard line's stops keeping hand waypoints (spec 5.8): {
				-- stops, legs }
				keptWaypoints = type(l.keptWaypoints) == "table" and { stops = l.keptWaypoints.stops,
					legs = array(type(l.keptWaypoints.legs) == "table" and l.keptWaypoints.legs or {}) } or nil }
		end
		local function plat(x)
			if type(x) ~= "table" then return nil end
			local alts = {}
			for j, a in ipairs(type(x.alternativeTerminals) == "table" and x.alternativeTerminals or {}) do
				if type(a) == "table" then alts[j] = { station = a.station, terminal = a.terminal } end
			end
			return { station = x.station, terminal = x.terminal, alternativeTerminals = array(alts) }
		end
		local platforms = {}
		for i, l in ipairs(type(b.platforms) == "table" and b.platforms or {}) do
			local stops = {}
			for j, x in ipairs(type(l.stops) == "table" and l.stops or {}) do
				stops[j] = { sent = plat(type(x) == "table" and x.sent), read = plat(type(x) == "table" and x.read) }
			end
			platforms[i] = { group = l.group, k = l.k, line = l.line, unread = l.unread, stops = array(stops) }
		end
		out.built = { waypointsSent = b.waypointsSent, mismatchLegs = b.mismatchLegs, lines = array(lines),
			platforms = array(platforms), platformMismatch = b.platformMismatch }
	end
	-- the game's lines of the town the window read at open and did not
	-- make groups of, with why (window only; model.readGroups)
	if ui and type(ui.skipped) == "table" then out.skipped = array(ui.skipped) end
	-- (the built groups rewritten for their cut track count as rebuild, as
	-- the button's {new}・{rebuild}, spec 4.5, 11.50; ui.relay: their ids)
	local relay = nil
	if ui and type(ui.relay) == "table" then
		relay = {}
		for _, gid in ipairs(ui.relay) do relay[gid] = true end
	end
	-- (and those rewritten for a better way, spec 11.89; ui.updates)
	if ui and type(ui.updates) == "table" then
		relay = relay or {}
		for _, gid in ipairs(ui.updates) do relay[gid] = true end
	end
	-- (the tram groups on 標準 the build leaves out are not counted, as the
	-- button, spec 4.5 11.51; ui.buildBlocks: their ids)
	local skip = nil
	if ui and type(ui.buildBlocks) == "table" then
		skip = {}
		for gid in pairs(ui.buildBlocks) do skip[tonumber(gid) or gid] = true end
	end
	local new, rebuild = plan.buildCounts(p, relay, skip)
	out.toBuild = { new = new, rebuild = rebuild }
	out.undo, out.redo = ui and ui.undo or 0, ui and ui.redo or 0
	out.undoLabel, out.redoLabel = ui and ui.undoLabel or nil, ui and ui.redoLabel or nil
	out.message = ui and ui.message or nil
	-- the last sentence's kind (edit, progress, done, fail, partial), the
	-- failure's dialog and the main buttons as drawn
	out.messageKind = ui and ui.messageKind or nil
	if ui and type(ui.dialog) == "table" then
		local d = ui.dialog
		out.dialog = { kind = d.kind, text = d.text, seq = d.seq, shown = d.shown, why = d.why, open = d.open == true }
	end
	-- the question about a far depot (e2e_bridge farDepotState)
	if ui and type(ui.farDepot) == "table" then
		local f = ui.farDepot
		out.farDepot = { from = f.from, shown = f.shown == true, text = f.text, items = array(f.items or {}),
			shownDepot = f.shownDepot }
	end
	-- buses and trams switched on running lines (e2e_bridge switchState)
	if ui and type(ui.switch) == "table" then
		local s = ui.switch
		out.switch = { groups = array(s.groups), lines = array(s.lines), dialog = s.dialog }
		for _, l in ipairs(s.lines) do l.sell = array(l.sell) end
	end
	if ui and type(ui.sideScroll) == "table" then
		local sc = ui.sideScroll
		out.sideScroll = { whole = sc.whole == true, need = sc.need, room = sc.room, rows = sc.rows }
	end
	if ui and type(ui.buttons) == "table" then
		out.buttons = {}
		for k, b in pairs(ui.buttons) do
			-- tooltip: the build's loops short of stops (spec 11.38); the
			-- game shows none while the button cannot be pressed, unless
			-- refused (drawn grey but enabled, BHP-88)
			out.buttons[k] = { label = b.label, enabled = b.enabled ~= false, progress = b.progress == true or nil,
				tooltip = type(b.tooltip) == "string" and b.tooltip or nil, refused = b.refused == true or nil }
		end
	end
	-- the open vehicle lists' rows (ui.lua vehicleList), by "<group>:<k>":
	-- { nameRoom, width, rows = { { entity, name, occ, age, band, ... } } }
	if ui and type(ui.vehicleRows) == "table" then
		out.vehicleRows = {}
		for key, l in pairs(ui.vehicleRows) do
			if type(l) == "table" then
				local rows = {}
				for i, r in ipairs(type(l.rows) == "table" and l.rows or {}) do
					local nb = type(r.nameButton) == "table" and r.nameButton or nil
					rows[i] = { entity = r.entity, name = r.name, occ = r.occ, age = r.age, band = r.band,
						nameButton = nb and { class = nb.class, tooltip = nb.tooltip } or nil,
						-- (spec 11.67: past its lifespan, the age's class and
						-- tooltip as drawn)
						reached = r.reached, ageClass = r.ageClass, ageTip = r.ageTip, purchase = r.purchase,
						lifespan = r.lifespan,
						-- the row a vehicle window's button marked
						mark = r.mark }
				end
				out.vehicleRows[tostring(key)] = { nameRoom = l.nameRoom, width = l.width, rows = array(rows) }
			end
		end
	end
	-- the last press of a vehicle row's name (controls.openVehicleWindow)
	if ui and type(ui.lastVehWindow) == "table" then
		local w = ui.lastVehWindow
		out.lastVehWindow = { entity = w.entity, ok = w.ok == true, why = w.why, seq = w.seq, fireType = w.fireType }
	end
	-- the right button on a vehicle row (controls.vehRowRight, spec
	-- 11.72): how many taken, the last one and the last press (where)
	if ui and type(ui.vehMenu) == "table" then
		local v = ui.vehMenu
		local function one(e, press)
			if type(e) ~= "table" then return nil end
			local o = { vehicle = e.vehicle, group = e.group, k = e.k, seq = e.seq, at = e.at }
			if press then o.x, o.y = e.x, e.y else o.type = e.type end
			return o
		end
		out.vehMenu = { n = v.n, last = one(v.last), lastPress = one(v.lastPress, true) }
		-- the menu itself (vehmenu.read, docs/e2e.md): open, the menu open
		-- (vehicle, group, k, at, items: key, shown, disabled, why, text,
		-- tip, dest), the last line pressed and the game's answer, why the
		-- last one did not open, the last close, opens
		-- (plain values, vehmenu.lua's own: as vehmenu.read has them)
		local menu = nil
		if type(v.menu) == "table" then
			menu = {}
			for key, x in pairs(v.menu) do menu[key] = x end
			if type(menu.items) == "table" then menu.items = array(menu.items) end
		end
		out.vehMenu.open, out.vehMenu.menu, out.vehMenu.lastSent = v.menu ~= nil, menu, v.lastSent
		out.vehMenu.notOpened, out.vehMenu.closed, out.vehMenu.opens = v.notOpened, v.closed, v.opens
	end
	-- the lines tab's Buttons drawn grey with their reason as the tooltip
	-- (ui.lua partsButton, BHP-88): { key, tooltip, class }
	if ui and type(ui.refusedButtons) == "table" then
		local list = {}
		for _, b in ipairs(ui.refusedButtons) do
			if type(b) == "table" then list[#list + 1] = { key = b.key, tooltip = b.tooltip, class = b.class } end
		end
		out.refusedButtons = array(list)
	end
	-- the last colour a group took (window only; model.setColor,
	-- model.syncColors): { group, rgb, from = "window" (the chooser,
	-- setcolor; sent: lines the command went to) or "game" (read from its
	-- lines, changed in the game) }
	if ui and type(ui.lastColor) == "table" then
		local c = ui.lastColor
		out.lastColor = { group = c.group, rgb = type(c.rgb) == "table" and array(c.rgb) or nil, from = c.from,
			sent = c.sent }
	end
	out.busy = ui and ui.busy == true or false
	-- the player's font setting the window works its rows out for
	-- (read.fontScale; window only)
	out.fontScale = ui and ui.fontScale or nil
	-- whether the window shows the lifespan (spec 11.67; window only):
	-- { state ("on", "off", "none"; nil: not known), source, raw, present,
	-- aging, why }
	if ui and type(ui.aom) == "table" then
		local a = ui.aom
		out.aom = { state = a.state, source = a.source, raw = a.raw, present = a.present, aging = a.aging, why = a.why }
	end
	-- the tram track in short (the track command has the streets)
	if ui and type(ui.track) == "table" then
		local t = ui.track
		out.track = { want = t.want, year = t.year, lay = #(t.lay or {}), laid = #(t.laid or {}), noWay = t.noWay,
			hubNoTram = t.hubNoTram == true or nil, hubUpgrade = t.hubUpgrade,
			hubTramWired = t.hubTramWired, hubNoWire = t.hubNoWire == true or nil,
			lastRun = type(t.lastRun) == "table" and { laid = t.lastRun.laid, total = t.lastRun.total,
				failed = #(t.lastRun.failed or {}), cost = t.lastRun.cost } or nil }
	end
	-- the consists the planner buys (spec 3.5 6: bus and tram, each list
	-- { key, pick, name, models, label, capacity, count, newest, noise, added }, chosen,
	-- why, group, none (no passenger consist of the kind runs), current (lit:
	-- the current group buys it), candidates {
	-- id, noise, capacity, from } when none runs;
	-- readErr { n, first }) and the last purchase or replacement (spec 3.7:
	-- action, items { group, k, consist, ok, why, depot, vehicle, line,
	-- sent, error }, dialog); window only
	if ui and type(ui.consists) == "table" then
		local c = ui.consists
		out.consists = { readErr = c.readErr }
		for _, kind in ipairs({ "bus", "tram" }) do
			local k = type(c[kind]) == "table" and c[kind] or {}
			out.consists[kind] = { list = array(type(k.list) == "table" and k.list or {}), chosen = k.chosen, why = k.why,
				group = k.group, none = k.none, current = k.current, candidates = type(k.candidates) == "table" and array(k.candidates) or nil }
		end
	end
	-- the trams' consist window (consist_picker/window.lua look): open; up:
	-- screen (pick, edit), sel, chosen, once, saved (how many), savedRead,
	-- sort, asc, msg, ask, lists { kind (saved, running, onsale; motors,
	-- trailers), note, rows }, can { why not, or "yes" }, sums, and in the
	-- editor edit { id, name, print, rows, warn }, onSale, left { file, name,
	-- why } (not on sale), saleErr
	if ui and type(ui.consistWin) == "table" then
		local w = ui.consistWin
		local copy = {}
		for k, v in pairs(w) do copy[k] = v end
		if w.lists then
			copy.lists = array({})
			for i, l in ipairs(w.lists) do copy.lists[i] = { kind = l.kind, note = l.note, rows = array(l.rows) } end
		end
		if w.left then copy.left = array(w.left) end
		if w.edit then
			copy.edit = { id = w.edit.id, name = w.edit.name, print = w.edit.print, warn = w.edit.warn, rows = array(w.edit.rows) }
		end
		out.consistWin = copy
	end
	-- base's store opened to add a consist (spec 11.85): { open, phase, why,
	-- kind, depot, depots (found now, by kind), got (remembered), sold, kept
	-- (not sold, why), replay (base's replace store that came over mine,
	-- asked for again: { phase, why, sent }) }, the vehicles { vehicle, kind, key, by, listed, value,
	-- why }, the newest last
	if ui and type(ui.consistAdd) == "table" then
		local c = ui.consistAdd
		out.consistAdd = { open = c.open == true, phase = c.phase, why = c.why, kind = c.kind, depot = c.depot,
			depots = c.depots, replay = c.replay, got = array(c.got or {}), sold = array(c.sold or {}), kept = array(c.kept or {}) }
	end
	if ui and type(ui.lastBuy) == "table" then out.lastBuy = ui.lastBuy end
	-- the stop rows' drags while the window is open (spec 11.23,
	-- controls.dndRead): grabs, drops, refused, held, res, err, grab, last;
	-- window only, not saved
	if ui and type(ui.dnd) == "table" then out.dnd = ui.dnd end
	-- the mouse over the stop rows (spec 11.24, controls.rowHoverRead):
	-- enter, leave, held, over, last; window only, not saved
	if ui and type(ui.rowHover) == "table" then out.rowHover = ui.rowHover end
	-- the other lines' ways (spec 11.29 2, model.prepareOtherWays): lines,
	-- legs, found, none, ms, at, asked; window only, not saved
	if ui and type(ui.otherWays) == "table" then out.otherWays = ui.otherWays end
	-- the lane graph (spec 5.7 1, 11.36, model.lanesState): reads, ms,
	-- town, why, edges, nodes, streets, junctions, stations, parts, bad,
	-- loops, failed, firstFailed, searches, capped, skipped, current;
	-- window only,
	-- not saved
	if ui and type(ui.lanes) == "table" then out.lanes = ui.lanes end
	-- the last locate button's press (spec 11.29 3, model.locate): stop,
	-- at, camera { sent, read, kept { before, after }, error }; window only
	if ui and type(ui.locate) == "table" then out.locate = ui.locate end
	-- the mouse over a group's 両回りループ (spec 11.28,
	-- controls.kindHoverRead): group, shown, streets, enter, leave; window
	-- only, not saved
	if ui and type(ui.onewayHover) == "table" then out.onewayHover = ui.onewayHover end
	-- the base game's warnings of the built lines, as the groups show them
	if ui and type(ui.warnings) == "table" then out.warnings = array(ui.warnings) end
	if ui and type(ui.menu) == "table" then out.menu = mapMenu(ui.menu) end
	-- the waypoint marks the lines tab's map drew last
	-- (model.waypointMarks; window only): { group, stop (the
	-- list's row it is under or follows), index (wpdeleteone's and
	-- wprowhover's, as its list row's), wp, line, visit, q, n (the number
	-- drawn in it, spec 11.30: its list row's, the list open or not), x, y, gone,
	-- live (on the game's line now, no planned one, spec 11.48), hot (its
	-- list row has the mouse), shown, sizePx, tooltip, look, planned (BHP's
	-- planned waypoint, spec 3.6 11.36), menu (a right click opens its
	-- menu: the live ones) }; a mark's open menu wpMenu = { group, wp,
	-- line, visit, q } and what menu has (docs/e2e.md); the waypoint row the mouse is on wpRowHover
	-- = { group, wp }; the last waypoint taken off wpDelete = { group,
	-- line, k, stop, q, wp, state, at }
	if ui and type(ui.waypointMarks) == "table" then out.waypointMarks = array(ui.waypointMarks) end
	if ui and type(ui.wpRowHover) == "table" then out.wpRowHover = { group = ui.wpRowHover.group, wp = ui.wpRowHover.wp } end
	if ui and type(ui.wpMenu) == "table" then out.wpMenu = mapMenu(ui.wpMenu) end
	if ui and type(ui.wpDelete) == "table" then
		local d = ui.wpDelete
		out.wpDelete = { group = d.group, line = d.line, k = d.k, stop = d.stop, q = d.q, wp = d.wp, state = d.state, at = d.at }
	end
	-- the last click on the map and the map's mouse (window only, spec
	-- 11.9): lastPick = { n, via, tab, stop, screen, map, world, group,
	-- why, distPx, nearest, tied, chart ("press": the Chart read at the
	-- press, "draw": the measure after the last draw), chartWhy };
	-- mouse = { panButton, lastPan, counts }
	if ui and type(ui.lastPick) == "table" then
		local lp = ui.lastPick
		out.lastPick = { n = lp.n, via = lp.via, tab = lp.tab, stop = lp.stop, screen = lp.screen, map = lp.map,
			world = lp.world, group = lp.group, why = lp.why, distPx = lp.distPx, nearest = lp.nearest,
			tied = type(lp.tied) == "table" and array(lp.tied) or nil, chart = lp.chart, chartWhy = lp.chartWhy }
	end
	-- the stop hovered (the map's mark or a stop row, spec 11.24); kept: a
	-- row's locate keeps it after the mouse leaves
	if ui and ui.hover ~= nil then out.hover = ui.hover end
	if ui and ui.hoverKept ~= nil then out.hoverKept = ui.hoverKept end
	-- the mouse over the hub's tag when the hub has no stop of its own (its
	-- name only, no range; ui.lua hoverHub)
	if ui and ui.hoverHub == true then out.hoverHub = true end
	if ui and type(ui.mouse) == "table" then
		local mo = ui.mouse
		out.mouse = { panButton = mo.panButton, lastPan = mo.lastPan,
			counts = type(mo.counts) == "table" and mo.counts or {} }
	end
	-- base's Select Terminals opened from a stop row (spec 11.47 stage 2,
	-- terminal.read): open, kind (terminal / menu), key, stop, menu (its
	-- lines), why (the last refusal), build, buildOk, builds, id, present,
	-- available, availWhy, sent (oldest first), lineReads, opens
	if ui and type(ui.termPopover) == "table" then
		local tp = {}
		for k, v in pairs(ui.termPopover) do tp[k] = v end
		tp.sent = array(type(tp.sent) == "table" and tp.sent or {})
		tp.builds = array(type(tp.builds) == "table" and tp.builds or {})
		if type(tp.present) == "table" then tp.present = array(tp.present) end
		if type(tp.menu) == "table" then tp.menu = array(tp.menu) end
		out.termPopover = tp
	end
	-- spike: the planner window's onMovedChange calls (windowmove.lua): n
	-- (every call), kept, entries (newest first: n, x, y, size, sizeWhy,
	-- px, at, raw); caps: which WindowParam fields this build takes
	-- (resizable, onMovedChange, why; BHP-99)
	if ui and type(ui.windowMoved) == "table" then
		local wm = ui.windowMoved
		out.windowMoved = { n = wm.n, kept = wm.kept, entries = array(type(wm.entries) == "table" and wm.entries or {}),
			caps = type(wm.caps) == "table" and wm.caps or nil }
	end
	return out
end

------------------------------------------------------------------------
-- the linestops answer
------------------------------------------------------------------------

local function reversed(t)
	local out = {}
	for i = #t, 1, -1 do out[#out + 1] = t[i] end
	return out
end

-- The stop ids of one line as the game lists them (route.lineStops' form,
-- with "hub" first) from the order of the out-and-back's way out or the
-- loop's first line; k = 2 is the loop's other way. noHub: a group
-- that does not stop at the hub, from its first stop (no "hub").
function proto.lineOrder(kind, order, k, noHub)
	if type(order) ~= "table" then return nil end
	local o = order
	if k == 2 then o = reversed(order) end
	local out = noHub and {} or { "hub" }
	for _, id in ipairs(o) do out[#out + 1] = id end
	if kind == "p2p" then
		for i = #o - 1, noHub and 2 or 1, -1 do out[#out + 1] = o[i] end
	end
	return out
end

-- where two lists of ids first differ (1 from), nil when the same
local function firstDiff(a, b)
	for i = 1, math.max(#a, #b) do
		if a[i] ~= b[i] then return i end
	end
	return nil
end

-- the same as a round (a loop the game lists from another stop)
local function sameRound(a, b)
	if #a ~= #b or #a == 0 then return false end
	for shift = 0, #a - 1 do
		local ok = true
		for i = 1, #a do
			if a[i] ~= b[(i + shift - 1) % #b + 1] then ok = false break end
		end
		if ok then return true end
	end
	return false
end

-- in:
--   town, name, plan (plan.lua's form) or nil, group (only that one) or nil
--   mapRoutes: { [tostring(gid)] = {stop ids} } the window's order of the
--     first line (the state's route; nil without the window)
--   lineStops(line): the game's stops of a line { {group, name, waypoints,
--     station, terminal, alternatives} } or nil
--   lineName(line): its name or nil
--   array(t)
-- Returns the answer, or nil and why.
function proto.linestops(input)
	local array = input.array or function(t) return t end
	local p = input.plan
	local out = { town = input.town, name = input.name, windowOpen = input.mapRoutes ~= nil }
	if not p then
		out.plan = false
		out.groups = array({})
		return out
	end
	out.plan = true
	if input.group ~= nil and not plan.group(p, input.group) then
		local ids = {}
		for _, g in ipairs(p.groups or {}) do ids[#ids + 1] = tostring(g.id) end
		return nil, "no group " .. tostring(input.group) .. " (groups: " .. table.concat(ids, ", ") .. ")"
	end
	-- the station groups the plan's ids stand for: the hub (a candidate's
	-- station group, or the stop that is the hub)
	-- and the plan's stops in the game
	local hubGroups = {}
	if p.hub and p.hub.kind == "cand" then
		if p.hub.id ~= nil then hubGroups[p.hub.id] = true end
	elseif p.hub and p.hub.kind == "stop" then
		local s = plan.stop(p, p.hub.id)
		if s and s.entity ~= nil then hubGroups[s.entity] = true end
	end
	local byEntity = {}
	for _, s in ipairs(p.stops or {}) do
		if s.entity ~= nil then byEntity[s.entity] = s.id end
	end
	local entityOf = {}
	for _, s in ipairs(p.stops or {}) do entityOf[s.id] = s.entity end
	local routes = input.mapRoutes or {}
	local groups = {}
	for _, g in ipairs(p.groups or {}) do
		if input.group == nil or g.id == input.group then
			local built = type(g.builtOrder) == "table" and g.builtOrder or nil
			-- the group's own first stop stands as "hub" in its lines
			local own = type(g.start) == "table" and g.start.group or nil
			local mapOrder = type(routes[tostring(g.id)]) == "table" and routes[tostring(g.id)] or nil
			local lines = {}
			for k, line in ipairs(g.lines or {}) do
				local want = proto.lineOrder(g.kind, built, k, g.noHub)
				local game = input.lineStops and input.lineStops(line) or nil
				local entry = { k = k, line = line, name = input.lineName and input.lineName(line) or nil,
					exists = game ~= nil }
				if want then
					local planned = {}
					for _, id in ipairs(want) do
						planned[#planned + 1] = { stop = id, group = id ~= "hub" and entityOf[id] or nil }
					end
					entry.planned = array(planned)
				end
				if game then
					local labels, stops = {}, {}
					for i, st in ipairs(game) do
						local label = nil
						if g.noHub then
							-- no hub in its lines: every stop by its id
							label = byEntity[st.group]
						elseif own ~= nil then
							if st.group == own then label = "hub" else label = byEntity[st.group] end
						elseif hubGroups[st.group] then
							label = "hub"
						else
							label = byEntity[st.group]
						end
						labels[i] = label or ("?" .. tostring(st.group))
						-- (its station, terminal and alternatives as the game has
						-- them now, spec 11.47 R1)
						local alts = nil
						if type(st.alternatives) == "table" then
							alts = {}
							for a, x in ipairs(st.alternatives) do
								alts[a] = { station = type(x) == "table" and x.station or nil,
									terminal = type(x) == "table" and x.terminal or nil }
							end
							alts = array(alts)
						end
						stops[#stops + 1] = { group = st.group, name = st.name, stop = label, waypoints = st.waypoints,
							station = st.station, terminal = st.terminal, alternatives = alts }
					end
					entry.game = array(stops)
					if want then
						local d = firstDiff(labels, want)
						entry.same = d == nil
						entry.firstDiff = d
						-- when they differ: the same stops in the same round,
						-- listed from another one
						if d ~= nil then entry.sameRound = sameRound(labels, want) end
					end
				end
				lines[#lines + 1] = entry
			end
			local mapLine = proto.lineOrder(g.kind, mapOrder, 1, g.noHub)
			local builtLine = proto.lineOrder(g.kind, built, 1, g.noHub)
			local mapDiff, mapSame = nil, nil
			if mapLine and builtLine then
				mapDiff = firstDiff(mapLine, builtLine)
				mapSame = mapDiff == nil
			end
			groups[#groups + 1] = { id = g.id, name = g.name, customName = g.customName, kind = g.kind, mode = plan.mode(g),
				status = plan.status(p, g), hand = type(g.order) == "table" or nil,
				-- read from the game at open: its lines then, and what changed
				-- since (state's origin and changes)
				originLines = type(g.origin) == "table" and array(type(g.origin.lines) == "table" and g.origin.lines or {}) or nil,
				changes = type(g.origin) == "table" and array(plan.originDiff(p, g) or {}) or nil,
				start = own, noHub = g.noHub == true,
				builtOrder = built and array(built) or nil, mapOrder = mapOrder and array(mapOrder) or nil,
				-- the map draws another order than the lines were built with
				-- (a changed group: its new automatic order)
				mapSame = mapSame, mapFirstDiff = mapDiff,
				lines = array(lines) }
		end
	end
	out.groups = array(groups)
	return out
end

-- Marks every list in v as a JSON list (the probe's ctx.array): an empty
-- table or one with only 1..n keys. objects: the field names whose table is
-- an object even when empty (a dump's counts).
function proto.arrays(v, array, depth, objects)
	depth = depth or 0
	if type(v) ~= "table" or depth > 16 then return v end
	local n, count = #v, 0
	for k, x in pairs(v) do
		count = count + 1
		if type(x) == "table" then
			if objects and objects[k] then
				for k2, y in pairs(x) do x[k2] = proto.arrays(y, array, depth + 2, objects) end
			else
				v[k] = proto.arrays(x, array, depth + 1, objects)
			end
		end
	end
	if count == n then return array(v) end
	return v
end

return proto
