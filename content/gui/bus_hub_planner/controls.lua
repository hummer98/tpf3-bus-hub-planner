-- Bus Hub Planner: what each button and map gesture of the window does.
-- ui.lua's handlers call these, and so does e2e_bridge.lua for the remote
-- probe's commands, so a test drives the same code as a click: only the
-- mouse in front of it is different. Each returns true when the window
-- should be drawn again. The can* functions are the buttons' enabled state;
-- a disabled button does nothing, and so does its function here.
local model = require "hummer_bus_hub_planner::/gui/bus_hub_planner/model.lua"
local planMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/plan.lua"
local hand = require "hummer_bus_hub_planner::/gui/bus_hub_planner/handstop.lua"
local consistadd = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consistadd.lua"
local geometry = require "hummer_bus_hub_planner::/gui/bus_hub_planner/geometry.lua"
local present = require "hummer_bus_hub_planner::/gui/bus_hub_planner/present.lua"
local section = require "hummer_bus_hub_planner::/gui/bus_hub_planner/section.lua"
local trace = require "hummer_bus_hub_planner::/gui/bus_hub_planner/trace.lua"
local read = require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_read.lua"
-- base's "Select Terminals" from a built group's stop row (spec 11.47 stage 2)
local terminal = require "hummer_bus_hub_planner::/gui/bus_hub_planner/terminal.lua"
-- a vehicle row's right-click menu (spec 11.72)
local vehmenu = require "hummer_bus_hub_planner::/gui/bus_hub_planner/vehmenu.lua"

local T = model.T
local controls = {}

------------------------------------------------------------------------
-- the map
------------------------------------------------------------------------

-- What the last click on the map chose, for the e2e's state (lastPick,
-- read only, also in the player's own game): clicks and drags cannot be
-- sent by a tool, so the player's own clicks are read to see whether the
-- line clicks land (spec 11.9). rec: { via ("stop": a
-- stop's mark; "mouse": a press on the map; "pick": the e2e's pick),
-- stop, screen = {x, y} (screen px), map = {px, py} (map px), world =
-- {x, y} (metres), group (chosen; nil: none), why, distPx (to the nearest
-- line, screen px), nearest (its group), tied (the groups as near) }; n
-- counts them.
local function notePick(m, rec)
	rec.n = ((type(m.lastPick) == "table" and m.lastPick.n) or 0) + 1
	rec.tab = m.tab
	m.lastPick = rec
	-- a click on the map (a line's or nothing), in the record (BHP-67)
	pcall(trace.add, "ui.pick", { via = rec.via, tab = rec.tab, stop = rec.stop, group = rec.group, why = rec.why,
		distPx = rec.distPx })
end

-- Asks the window to scroll the group list to group gid's section once
-- the window drew again (m.scrollTo, ui.lua scrollToCurrent): when the map
-- made the group current (a stop's or a line's click, a new group made
-- there; spec 11.9), not on a click on a section, which is in view.
-- now: at once, with no draw first (the e2e's scrollto, BHP-40).
-- mark: the row mark's n (controls.markRow): the list scrolls to that
-- row instead of the section, when the row is drawn.
local function askScroll(m, gid, now, mark)
	local at = m.plannerDraws or 0
	if now then at = at - 1 end
	m.scrollTo = { group = gid, n = ((type(m.scrollTo) == "table" and m.scrollTo.n) or 0) + 1, at = at, mark = mark }
end
controls.askScroll = askScroll

------------------------------------------------------------------------
-- the row a window's button opened the planner for (jump.lua)
------------------------------------------------------------------------

-- Pressed from a stop's or a vehicle's window, the planner opens a list
-- in which that one row is hard to find at a glance, so the row keeps a
-- ground of its own (ui.lua bhp-row-mark) until the player works on
-- another row or group, or closes the planner. It is the window's, not
-- the plan's: m.jumpMark, in no Undo step and no change of the plan.
-- { kind ("stop" or "vehicle"), group, stop (the plan's stop id) or
-- vehicle (its entity), vehK (the vehicle list's key), n, drawn (the
-- last draw made its row), hist (the Undo history's ends when it was
-- set) }. m.jumpMarkGone: what took the last one away.

-- The two ends of an Undo history: a step made, undone or redone changes
-- one of them (plan.commit, plan.undo, plan.redo), and a history made
-- anew with no steps (an open's turn of the loops) changes neither.
local function histEnds(h)
	if type(h) ~= "table" then return false, false end
	local u, r = h.undo, h.redo
	return type(u) == "table" and u[#u] or false, type(r) == "table" and r[#r] or false
end

-- Sets the mark (jump.apply). mark: { kind, group, stop | vehicle, vehK }.
-- Returns the mark's n, for the scroll asked with it.
function controls.markRow(m, mark)
	local n = ((type(m.jumpMark) == "table" and m.jumpMark.n) or (m.jumpMarkN or 0)) + 1
	m.jumpMarkN = n
	local u, r = histEnds(m.history)
	m.jumpMark = { kind = mark.kind, group = mark.group, stop = mark.stop, vehicle = mark.vehicle, vehK = mark.vehK,
		n = n, drawn = false, hist = { u, r } }
	m.jumpMarkGone = nil
	return n
end

-- Takes the mark away; by: what did (the action's name). Returns
-- whether there was one.
function controls.clearMark(m, by)
	if type(m) ~= "table" or type(m.jumpMark) ~= "table" then return false end
	m.jumpMark = nil
	m.jumpMarkGone = { by = by, draw = m.plannerDraws }
	pcall(trace.add, "ui.markGone", { by = by })
	return true
end

-- Whether the plan changed since the mark was set (an Undo step made,
-- undone or redone, by any action, the map's drags too).
local function planMoved(m)
	local mk = m.jumpMark
	if type(mk) ~= "table" or type(mk.hist) ~= "table" then return false end
	local u, r = histEnds(m.history)
	return u ~= mk.hist[1] or r ~= mk.hist[2]
end

-- Before each draw of the planner: the mark goes with a change of the plan
-- the actions below did not see (a stop dragged on the map), and its row
-- is to be found again (drawn). Returns the mark, nil when none.
function controls.markCheck(m)
	if type(m) ~= "table" or type(m.jumpMark) ~= "table" then return nil end
	if planMoved(m) then
		controls.clearMark(m, "plan changed")
		return nil
	end
	-- the group chosen by a way the actions below did not see: the mark is
	-- of the group it was set with (jump.apply made that one current)
	if type(m.state) == "table" and m.state.current ~= m.jumpMark.group then
		controls.clearMark(m, "group changed")
		return nil
	end
	m.jumpMark.drawn, m.jumpMark.row = false, nil
	return m.jumpMark
end

-- An action on group gid (nil: on no group) or on a row of a list (row:
-- { stop = the plan's stop id } or { vehicle = its entity }; nil: on no
-- row) takes the mark away when it is on another group, or on another
-- row than the marked one. The marked group's own heading's actions that
-- change no plan (colour, record, Line Manager, replace, one more
-- consist) and the marked row's own buttons keep it, as does what is on
-- no group and no row (the foot's consist, the zoom); its + and -, kind,
-- bus or tram, hub, suggested order and route change the plan, so they
-- take it (planMoved).
-- by: the action's name. Returns whether it took the mark.
function controls.markTouch(m, by, gid, row)
	local mk = type(m) == "table" and m.jumpMark or nil
	if type(mk) ~= "table" then return false end
	local other = gid ~= nil and gid ~= mk.group
	if not other and type(row) == "table" then
		if row.vehicle ~= nil then
			other = not (mk.kind == "vehicle" and row.vehicle == mk.vehicle)
		elseif row.stop ~= nil then
			other = not (mk.kind == "stop" and row.stop == mk.stop)
		end
	end
	if not other then return false end
	return controls.clearMark(m, by)
end

-- The actions that take the mark away when they did something (their
-- answer true): another group chosen, a list opened or closed, another
-- tab, the plan's own steps. A stop row's locate takes it unless the row
-- is the marked one. A change of the plan by any other action takes it
-- too (planMoved). Not: the zoom, a menu opened, the mouse over a row,
-- the map dragged, nor what did nothing.
local MARK_CLEARS = { setCurrent = true, doubleClickStop = true, toggleStops = true,
	toggleVehicles = true, moveStop = true, dropStop = true, setTab = true, undo = true, redo = true, build = true,
	place = true }
local MARK_ROW_CLEARS = { rowLocate = true, exLocate = true, hubLocate = true }
-- The actions on one group's heading that are no step of the plan: the
-- place of the group's id among their arguments (controls.markTouch).
-- (A stop's mark on the map, clickStop, takes it where it chooses
-- another group: chooseFromMap.)
local MARK_GROUP_ARG = { vehMinus = 2, vehPlus = 2, setColor = 3, toggleRecord = 2, addConsist = 3,
	replaceLine = 3, openLineManager = 3 }

-- the model among an action's arguments (the first, or openLineManager's
-- second after fireEvent)
local function modelOf(args)
	for i = 1, math.min(args.n or #args, 2) do
		local v = args[i]
		if type(v) == "table" and type(v.state) == "table" then return v end
	end
	return nil
end

-- After a traced action (the wrapper below): m, the action's arguments
-- and its answer.
local function markAfter(name, args, r)
	local m = modelOf(args)
	if type(m) ~= "table" or type(m.jumpMark) ~= "table" then return end
	if r and MARK_CLEARS[name] then
		controls.clearMark(m, name)
	elseif r and MARK_GROUP_ARG[name] then
		if not controls.markTouch(m, name, args[MARK_GROUP_ARG[name]]) and planMoved(m) then
			controls.clearMark(m, name)
		end
	elseif r and MARK_ROW_CLEARS[name] then
		local mk = m.jumpMark
		-- the marked row's own locate keeps it: a stop's row, or the
		-- group's own first stop heading the list (hubLocate, whose stop
		-- is its third argument and its row the fourth; the others' the
		-- second and the third). The same stop's row in another group's
		-- list, or again further down its own, is another row: the row
		-- (at: its group and place in the list) is the one the last draw
		-- marked (mk.row, ui.lua). With no row given, the stop alone
		local stop = name == "hubLocate" and args[3] or args[2]
		local at = args[3]
		if name == "hubLocate" then at = args[4] end
		local own = mk.kind == "stop" and (name == "rowLocate" or name == "hubLocate") and stop == mk.stop
		if own and at ~= nil then
			own = type(at) == "table" and at.group == mk.group and at.row == mk.row
		end
		if not own then controls.clearMark(m, name) end
	elseif planMoved(m) then
		controls.clearMark(m, name)
	end
end

-- Whether the list's scroll to a section is called again on the frames
-- after, until the section lies within the list (ui.lua scrollToCurrent,
-- BHP-40: after a double click's new group one call moved the list
-- only as far as the section before it). Off: the one call of before, so
-- the e2e can show the fault and what the calls again change.
local SCROLL_RETRY = true

function controls.scrollRetry() return SCROLL_RETRY end

-- on: true or false. Returns whether it changed.
function controls.setScrollRetry(on)
	on = on == true
	if on == SCROLL_RETRY then return false end
	SCROLL_RETRY = on
	return true
end

-- back to on (the unit tests)
function controls.resetScrollRetry() SCROLL_RETRY = true end

-- Whether a group's swatch is base's colour chooser (on, play's) or the
-- plain square of before (off): no record says the chooser works in a mod
-- window, so the e2e can take it away without a change of the code to
-- tell a fault of it from one of the rest. In
-- no save; back to on when the UI is read again.
local SWATCH_CHOOSER = true
function controls.swatchChooser() return SWATCH_CHOOSER end
function controls.setSwatchChooser(on)
	on = on == true
	if on == SWATCH_CHOOSER then return false end
	SWATCH_CHOOSER = on
	return true
end
function controls.resetSwatchChooser() SWATCH_CHOOSER = true end

-- Whether the stops' number badges are base's pictures (on, play's: the
-- line editor's stock_rule_quantity surface and contour, spec 11.24) or a
-- plain square of the group's colour (off): no record says a mod's CSS
-- can use those two pictures, so the e2e can tell from one frame which
-- way is drawn and take the pictures away without a change of the code.
-- In no save; back to on when the UI is read again.
local BADGE_IMAGE = true
function controls.badgeImage() return BADGE_IMAGE end
function controls.setBadgeImage(on)
	on = on == true
	if on == BADGE_IMAGE then return false end
	BADGE_IMAGE = on
	return true
end

-- Makes group gid the current one from the map. Not an Undo step. A
-- group chosen there takes away the row mark (controls.markRow) of the
-- group before: the map's line click comes through no traced action.
-- by: the action's name for the mark. Returns whether it changed.
local function chooseFromMap(m, gid, by)
	if not model.setCurrent(m, gid) then return false end
	controls.clearMark(m, by)
	askScroll(m, gid)
	return true
end

-- A click on a stop (its mark's button). The stops tab: nothing (spec
-- 11.13's B, back by 11.42: the stop info that took this click is taken
-- down); the click is still written in lastPick, the place the
-- player's own clicks are read from. Excluding and putting back stay the
-- menu's. The lines tab (spec 11.9): chooses the group
-- the stop is in as the current one, the plan unchanged and no Undo step; a
-- stop of two groups (two game lines stop there) goes round them
-- (plan.cycleGroup). Nothing for a stop in no group, the hub's, one not
-- placed yet or excluded (the lines tab does not show those). A click
-- while the menu is open only closes it.
-- The stops tab: a click takes up a stop still to place, or one in the game
-- no line stops at (model.holdStop); for another the map says why not.
-- While adding or with one held it is a click on the map under the mark
-- (controls.handClick; buildMod: game_build, asked there).
-- old: the mark where a moved stop is in the game still: nothing to take up.
function controls.clickStop(m, id, buildMod, old)
	local s = planMod.stop(m.state, id)
	if not s then return false end
	local rec = { via = "stop", stop = id }
	if controls.closeMenu(m) then
		rec.why = "menu closed"
		notePick(m, rec)
		return true
	end
	if m.tab == "stops" and model.handMode(m) then
		rec.why = "stops by hand: " .. model.handMode(m)
		notePick(m, rec)
		-- no move of the mouse since (the e2e's click): the mark's place
		controls.handStep(m)
		if model.handMode(m) == "add" and not m.hand.at then
			local p = old and s.from or s
			controls.handAimAt(m, p.x, p.y)
		end
		return controls.handClick(m, buildMod)
	end
	if m.tab == "stops" and not old then
		local noted = model.clearNote(m)
		if controls.holdStop(m, id) then
			rec.why = "taken up"
			notePick(m, rec)
			return true
		end
		local note = m.hand and m.hand.note
		if note or noted then
			rec.why = note and "not taken up: " .. note.why or nil
			notePick(m, rec)
			return true
		end
	end
	if m.tab == "stops" then
		rec.why = "the stops tab"
		notePick(m, rec)
		return false
	end
	local gid = nil
	if s.excluded or not s.phys then
		rec.why = "not shown on the lines tab"
	elseif s.id == planMod.hubStopId(m.state) then
		rec.why = "the hub"
	else
		gid = planMod.cycleGroup(m.state, planMod.groupsOf(m.state, s))
		rec.why = gid == nil and "in no group" or nil
	end
	rec.group = gid
	local changed = gid ~= nil and chooseFromMap(m, gid, "clickStop")
	if gid ~= nil then rec.why = changed and "chosen" or "already current" end
	notePick(m, rec)
	return changed
end

-- A new group of the stop, made current (the double click's own event,
-- and the menu's "new group with this stop"): an Undo step, and the group
-- list scrolls to the new section (the list's end). Only on the lines tab.
local function newGroupAt(m, id)
	if not model.doubleClick(m, id) then return false end
	askScroll(m, m.state.current)
	return true
end

-- The double click's own event (its first click came before as
-- clickStop, which only chose a group: the double click is an Undo step
-- of its own, spec 11.9). On the lines tab only: the stops tab has no
-- groups to make, and its clicks do nothing (spec 11.42).
function controls.doubleClickStop(m, id)
	local s = planMod.stop(m.state, id)
	if m.tab == "stops" then return false end
	if not s or s.excluded or not s.phys then return false end
	return newGroupAt(m, id)
end

------------------------------------------------------------------------
-- the map's mouse: a drag of the map, a click on a line (spec 11.9)
------------------------------------------------------------------------

-- The button that drags the map: "right", as base's own map (the base
-- map pans with the right button). The e2e's panbutton
-- puts it back to "left" in a game without a new build, should the right
-- button's moves not reach the map (no record of them [推測]);
-- for every planner of this Lua state, in no save, "right" when the UI loads
-- again. With "left" a press and release without a move is still a click.
controls.BUTTONS = { left = 0, right = 2 }
local PAN_BUTTON = "right"

function controls.panButton() return PAN_BUTTON end

-- b: "left" or "right". Returns whether it changed.
function controls.setPanButton(b)
	if controls.BUTTONS[b] == nil or b == PAN_BUTTON then return false end
	PAN_BUTTON = b
	return true
end

-- back to "right" (the unit tests)
function controls.resetPanButton() PAN_BUTTON = "right" end

local function buttonName(button)
	for k, v in pairs(controls.BUTTONS) do
		if v == button then return k end
	end
	return tostring(button)
end

-- Counts a mouse event the map got (typeName: "Pressed", "Moved", ...,
-- button its number or nil), for the e2e's state (mouse.counts): whether
-- the right button's moves reach the map is read from them, with no
-- command that changes the game.
function controls.countMouse(m, typeName, button)
	local key = tostring(typeName) .. (button ~= nil and ("." .. tostring(button)) or "")
	m.mouseCounts = m.mouseCounts or {}
	m.mouseCounts[key] = (m.mouseCounts[key] or 0) + 1
end

-- A press on the map, not on a mark that took it (screen px). Either
-- button closes the open menu (spec 11.9: a left click then only closes
-- it; a right press away from the stops closes it and may go on as a
-- drag). The pan button starts a drag; the left button may be a click on
-- a line (controls.mapRelease).
-- chart, chartWhy: the map's Chart on the screen read at this press
-- (e2e_bridge.chartNow), or nil and why: the measure after a draw is taken
-- only on its first frames, so a window moved since without a draw would
-- put a click on a line off by the move; nil keeps that measure.
-- Returns whether the map takes the press (true) and whether the window
-- must be drawn again (the menu went).
function controls.mapPress(m, button, sx, sy, chart, chartWhy)
	local closed = controls.closeMenu(m)
	-- (why a stop was not taken up is said till the next press)
	if model.clearNote(m) then closed = true end
	local pan = button == controls.BUTTONS[PAN_BUTTON]
	if button ~= 0 and not pan then
		m.press, m.dragging = nil, nil
		return closed, closed
	end
	m.pressSeq = (m.pressSeq or 0) + 1
	m.press = { button = button, sx = sx, sy = sy, x = sx, y = sy, pan = pan, closed = closed, seq = m.pressSeq,
		chart = type(chart) == "table" and chart or nil, chartWhy = chartWhy }
	if pan then m.dragging = true end
	return true, closed
end

-- A press a mark took (a stop's button: handled, so not the map's), of
-- button: a press of the map of the same button left by a Released that
-- never came (let go off the window) ends here, so the next moves do not
-- drag the map with no button held. Another button's press (a left click
-- on a stop while the right drags) leaves the drag going.
function controls.mapPressHandled(m, button)
	local p = m.press
	if p and button ~= nil and p.button ~= button then return end
	m.press, m.dragging = nil, nil
end

-- The mouse moved while a press on the map is held (screen px): the pan
-- button's drag moves the map (controls.pan); past SLOP_PX from the press
-- it is no click any more. Returns whether the map takes the move.
function controls.mapMove(m, sx, sy)
	local p = m.press
	if not p or type(sx) ~= "number" or type(sy) ~= "number" then return false end
	local dx, dy = sx - p.x, sy - p.y
	p.x, p.y = sx, sy
	if math.sqrt((sx - p.sx) ^ 2 + (sy - p.sy) ^ 2) > geometry.PICK.SLOP_PX then p.far = true end
	if p.pan and (dx ~= 0 or dy ~= 0) then
		controls.pan(m, dx, dy)
		-- the button that moved the map last (the e2e's state, mouse.lastPan)
		local lp = m.lastPan
		if not (type(lp) == "table" and lp.seq == p.seq) then
			lp = { seq = p.seq, button = buttonName(p.button), moves = 0, dx = 0, dy = 0 }
			m.lastPan = lp
		end
		lp.moves, lp.dx, lp.dy = lp.moves + 1, lp.dx + dx, lp.dy + dy
	end
	return true
end

-- The press ends (released, or pressed outside: outside = true). A left
-- press released within SLOP_PX of where it was, that did not only close
-- the menu, is a click on a line (controls.pickScreen, at the press's
-- place). button: the Released's; another button's than the press's (a
-- left click on a stop while the right drags) leaves the press going, as
-- controls.mapPressHandled does. Returns whether the map had the press,
-- and whether the window must be drawn again (a group was chosen).
-- While adding stops or with one held (the stops tab) a left click puts the
-- stop there (buildMod: game_build, asked once) and a right click, told
-- from the right drag by the same SLOP_PX, ends it.
function controls.mapRelease(m, sx, sy, outside, button, buildMod)
	local p = m.press
	if p and not outside and button ~= nil and p.button ~= button then return false, false end
	m.press, m.dragging = nil, nil
	if not p then return false, false end
	local byHand = not outside and model.handMode(m) ~= nil
	if outside or (p.button ~= 0 and not (byHand and p.button == controls.BUTTONS.right)) then return true, false end
	if type(sx) == "number" and type(sy) == "number"
		and math.sqrt((sx - p.sx) ^ 2 + (sy - p.sy) ^ 2) > geometry.PICK.SLOP_PX then
		p.far = true
	end
	if p.closed or p.far then
		notePick(m, { via = "mouse", screen = { x = p.sx, y = p.sy },
			why = p.closed and "menu closed" or "moved: a drag, no click" })
		return true, false
	end
	if byHand and p.button ~= 0 then return true, controls.handRight(m) end
	if byHand then
		controls.handMouse(m, p.sx, p.sy)
		controls.handStep(m, p.chart)
		return true, controls.handClick(m, buildMod)
	end
	return true, controls.pickScreen(m, p.sx, p.sy, p.chart, p.chartWhy)
end

------------------------------------------------------------------------
-- the stops placed by hand (the stops tab's map)
------------------------------------------------------------------------

-- The toolbar's "Add stops": on, true / false; nil switches it as the
-- button does. Returns whether it changed.
function controls.setAddMode(m, on)
	if on == nil then on = model.handMode(m) ~= "add" end
	return model.setAddMode(m, on == true)
end

function controls.canAdd(m) return m.tab == "stops" and not model.editBlocked(m) end

-- Takes up a stop (a click on its mark, model.holdStop). The mouse's place
-- then is kept: a stop follows it only past SLOP_PX, so a click that shakes
-- and one put down at once leave the stop where it was.
function controls.holdStop(m, id)
	if not model.holdStop(m, id) then return false end
	local at = m.mouseAt
	m.hand.from = at and { sx = at.sx, sy = at.sy } or nil
	m.hand.due = nil
	return true
end

-- The mouse is at screen pixel (sx, sy). Only noted, as a drag's moves:
-- the map's step works it out once a frame (controls.handStep).
function controls.handMouse(m, sx, sy)
	if type(sx) ~= "number" or type(sy) ~= "number" then return end
	m.mouseAt = { sx = sx, sy = sy }
	if model.handMode(m) then m.hand.due = true end
end

-- What was noted since the last frame, worked out: where the stop would go
-- (model.handAim), or none off the map and under an open menu; also with no
-- move when the map was zoomed or moved under the mouse. chart: the map's
-- Chart on the screen now, nil as last measured. Returns whether what is
-- drawn over the map changed.
function controls.handDue(m)
	local h = m.hand
	return model.handMode(m) ~= nil and (h.due == true or (h.moved == true and h.view ~= m.view))
end
function controls.handStep(m, chart)
	if not controls.handDue(m) then return false end
	local h = m.hand
	h.due, h.view = nil, m.view
	local at = m.mouseAt
	if not at then return false end
	if h.from then
		if math.sqrt((at.sx - h.from.sx) ^ 2 + (at.sy - h.from.sy) ^ 2) <= geometry.PICK.SLOP_PX then return false end
		h.from = nil
	end
	if m.menu then return model.handAway(m) end
	local px, py, k = geometry.screenToMap(type(chart) == "table" and chart or controls.mapChart(m), at.sx, at.sy)
	if not px or px < 0 or py < 0 or px > geometry.WIDTH or py > geometry.HEIGHT then return model.handAway(m) end
	local v = m.view
	local x, y = geometry.unproject(v, px, py)
	return model.handAim(m, x, y, hand.REACH_PX / k * geometry.scale(v))
end

-- The e2e's aim: the same at (x, y) in metres.
function controls.handAimAt(m, x, y)
	local c = controls.mapChart(m)
	local k = (c and type(c.w) == "number" and c.w > 0) and c.w / geometry.WIDTH or geometry.CHART_SCALE
	if m.hand then m.hand.from, m.hand.due, m.hand.view = nil, nil, m.view end
	return model.handAim(m, x, y, hand.REACH_PX / k * geometry.scale(m.view))
end

-- A left click on the map while adding or with a stop held. Returns whether
-- the window must be drawn again.
function controls.handClick(m, buildMod)
	return model.handClick(m, buildMod) == true
end

-- A right click: a stop held is let go where it was (anywhere), adding ends
-- (off the stops' marks: theirs is the menu).
function controls.handRight(m)
	return model.handEnd(m, "right")
end

-- What the mouse does on the map now, the text keys of the line over it
-- (the stops tab): while adding, with a stop held, else what the marks
-- there take. {} for nothing to say (no stop, a run going on).
function controls.guide(m)
	if m.tab ~= "stops" or model.editBlocked(m) then return {} end
	local mode = model.handMode(m)
	if mode == "add" then return { "BHP_HAND_G_ADD", "BHP_HAND_G_END" } end
	if mode == "hold" then return { "BHP_HAND_G_PUT", "BHP_HAND_G_CANCEL" } end
	for _, s in ipairs(m.state.stops) do
		if model.holdRefused(m, s.id) == nil then return { "BHP_HAND_G_MOVE", "BHP_HAND_G_MENU" } end
	end
	return #m.state.stops > 0 and { "BHP_HAND_G_MENU" } or {}
end

function controls.canErase(m, id)
	return model.eraseRefused(m, id) == nil and not model.editBlocked(m)
end

-- The menu's delete (the e2e's erase).
function controls.eraseStop(m, id)
	if not controls.canErase(m, id) then return false end
	return model.eraseStop(m, id)
end

-- The menu's "do not delete" and "do not move" (the e2e's unerase, unmove).
function controls.unerase(m, id)
	local s = planMod.stop(m.state, id)
	if not s or not s.erase or model.editBlocked(m) or model.unmarkRefused(m, id) then return false end
	return model.unerase(m, id)
end
function controls.unmove(m, id)
	local s = planMod.stop(m.state, id)
	if not s or not s.from or model.editBlocked(m) or model.unmarkRefused(m, id) then return false end
	return model.unmove(m, id)
end

-- The map's Chart on the screen as last measured (e2e_bridge.measureDraw
-- after each draw, also in play): { x0, y0, w, h } in screen px, or nil.
function controls.mapChart(m)
	local r = type(m) == "table" and m.mapRects or nil
	local px = type(r) == "table" and r.px or nil
	local c = type(px) == "table" and px.chart or nil
	return type(c) == "table" and c or nil
end

-- The marks a press on the map belongs to, not to a line under them (spec
-- 11.9): the hub's tag, the hub's H and the train stations' and the ports'
-- marks (one class), from the map's last draw (m.mapMarkers), in map px. Whether a press on them
-- reaches the map at all is not known [推測: a Component with a tooltip
-- and no button, ui.lua candMark], so they are left out here either way.
local function pressMarks(m, v)
	local out = {}
	for _, mk in ipairs(type(m.mapMarkers) == "table" and m.mapMarkers or {}) do
		local isHub = mk.key == "hub" or mk.class == "bhp-hubstop" or mk.class == "bhp-hubcand-rail"
		if isHub and mk.shown and type(mk.x) == "number" and type(mk.y) == "number" then
			local px, py = geometry.project(v, mk.x, mk.y)
			out[#out + 1] = { px = px, py = py, w = mk.size, h = mk.height or mk.size, key = mk.key }
		end
	end
	return out
end

-- A click on the map at map pixel (px, py) (k: screen px per map px):
-- the lines tab chooses the group of the nearest line within TOL_PX
-- (geometry.pickGroups; lines as near as each other go round their
-- groups, plan.cycleGroup), the lines as the map last drew them (off the
-- street's middle, the thin ones of new and changed groups too, not the
-- grey lines of others). Nothing on the stops tab, on the hub's or a
-- train station's mark, or with no line near. rec: the lastPick record
-- begun by the caller. Returns whether the current group changed.
function controls.pickAt(m, px, py, k, rec)
	local v = m.mapView or m.view
	local x, y = geometry.unproject(v, px, py)
	rec.map, rec.world = { px = px, py = py }, { x = x, y = y }
	local function done(why, changed)
		rec.why = why
		notePick(m, rec)
		return changed == true
	end
	if m.tab ~= "lines" then return done("the stops tab: no lines") end
	local mk = geometry.onMark(pressMarks(m, v), px, py)
	if mk then return done("on a mark (" .. tostring(mk.key) .. ")") end
	local lines = {}
	local ml = type(m.mapLines) == "table" and m.mapLines.descs or {}
	for _, d in ipairs(ml) do
		if d.kind == "route" and planMod.group(m.state, d.group) then lines[#lines + 1] = d end
	end
	local hits = geometry.routeHits(lines, x, y, k / geometry.scale(v))
	local groups, nearest = geometry.pickGroups(hits)
	rec.distPx, rec.nearest = nearest, hits[1] and hits[1].group or nil
	if #groups > 1 then rec.tied = groups end
	if #groups == 0 then
		return done(nearest and string.format("no line within %g px", geometry.PICK.TOL_PX) or "no line drawn")
	end
	local gid = planMod.cycleGroup(m.state, groups)
	rec.group = gid
	local changed = chooseFromMap(m, gid, "pickAt")
	return done(changed and "chosen" or "already current", changed)
end

-- A click on the map at screen pixel (sx, sy) (the mouse's): turned into
-- the map's pixels by the Chart's rectangle: chart, read at the press
-- (controls.mapPress), else the measure after the last draw (chartWhy: why
-- the press's read failed). lastPick.chart tells which: "press" or "draw".
-- Nothing until the map was measured once (the frames after its first
-- draw). Returns whether the current group changed.
function controls.pickScreen(m, sx, sy, chart, chartWhy)
	local rec = { via = "mouse", screen = { x = sx, y = sy } }
	if type(chart) == "table" then
		rec.chart = "press"
	else
		chart = controls.mapChart(m)
		rec.chart, rec.chartWhy = "draw", chartWhy
	end
	local px, py, k = geometry.screenToMap(chart, sx, sy)
	if not px then
		rec.why = py
		notePick(m, rec)
		return false
	end
	return controls.pickAt(m, px, py, k, rec)
end

-- The e2e's pick: a click at (x, y) in metres on the map as drawn last,
-- the screen px per map px from the Chart's measure (geometry.CHART_SCALE
-- before one), through the same choice as the mouse's.
function controls.pickMetres(m, x, y)
	local v = m.mapView or m.view
	local px, py = geometry.project(v, x, y)
	local c = controls.mapChart(m)
	local k = (c and type(c.w) == "number" and c.w > 0) and c.w / geometry.WIDTH or geometry.CHART_SCALE
	return controls.pickAt(m, px, py, k, { via = "pick" })
end

-- One press of the map's + is this much nearer, one of its - as much
-- farther (the mouse wheel's 1.2 is its own).
controls.ZOOM_STEP = 1.3

-- The map's + (steps > 0) and - (steps < 0) buttons, steps presses at
-- once (the e2e zoom command goes through here too). The view keeps its
-- middle and stays within MIN_ZOOM..controls.maxZoom. Returns whether the
-- view changed (false at the limit); the caller draws the window again.
function controls.zoom(m, steps)
	if type(steps) ~= "number" or steps ~= steps or steps % 1 ~= 0 or steps == 0 or not m.view then return false end
	local before = m.view.zoom
	m.view = geometry.zoom(m.view, controls.ZOOM_STEP ^ steps, nil, nil, controls.maxZoom(m.view))
	return m.view.zoom ~= before
end

-- A drag of the map by (dx, dy) pixels (the mouse's moves, the e2e pan
-- command). Only noted: the map's step takes it once per frame (takePan), so
-- many moves in one frame draw once, and it draws only the map, as a drag
-- (ui.lua: a drag shifts the lines worked out before). The pixels are
-- summed, not a view kept, so a zoom between a move and the frame is not
-- undone by it. Returns false.
function controls.pan(m, dx, dy)
	local p = m.panBy or { dx = 0, dy = 0 }
	m.panBy = { dx = p.dx + dx, dy = p.dy + dy }
	return false
end

-- The drag noted since the last frame, put into the view: true when the
-- view moved (the map draws again).
function controls.takePan(m)
	local p = m.panBy
	if not p then return false end
	m.panBy = nil
	if p.dx == 0 and p.dy == 0 then return false end
	m.view = geometry.pan(m.view, p.dx, p.dy)
	return true
end

-- The right button on a stop. On the lines tab, not on an excluded stop
-- or one not placed yet (as a click there does nothing), except an
-- excluded terminal: it may still be made the hub (not a tram-only one,
-- spec 11.75: its menu would have nothing), and the plan's hub, placed or
-- not: whether the current group stops there can be chosen as with the
-- group's HUB button (spec 11.95).
-- With a stop held it lets that go instead (anywhere on the map does).
-- old: on the mark where a moved stop is in the game still: the same menu
-- there (m.menu.from).
function controls.openMenu(m, id, old)
	if model.handHeld(m) then return controls.handRight(m) end
	local s = planMod.stop(m.state, id)
	if not s then return false end
	if m.tab ~= "stops" and s.id ~= planMod.hubStopId(m.state) and (s.excluded or not s.phys)
		and not (s.excluded and s.terminal and s.phys and not s.tramOnly) then return false end
	-- (whether it can be deleted: the lines that stop there now)
	if m.tab == "stops" and s.entity ~= nil then model.readStopLines(m, s.entity) end
	-- a menu with nothing to do (a station building's hub on the stops tab)
	-- does not open; the one open on another stop closes, as on a press
	-- away from it
	if #controls.menuItems(m, id) == 0 then return controls.closeMenu(m) end
	m.menu = { id = id, from = old and s.from ~= nil or nil }
	m.wpMenu = nil
	model.clearNote(m)
	return true
end

-- A press on the map away from the menu closes it (a waypoint mark's
-- too).
function controls.closeMenu(m)
	if not m.menu and not m.wpMenu then return false end
	m.menu = nil
	m.wpMenu = nil
	return true
end

-- The mouse on or off a waypoint row of a group's stop list (spec 3.6,
-- 11.30): its mark on the map lit (m.wpHover = { group,
-- wp, token }: model.waypointMarks' hot), the stop's range, the ground
-- circle and the map left as they are (m.hover is not touched). Only the
-- current group's marks are drawn (model.waypointMarkGroups), so a row of
-- another group's list lights nothing. token: the row's
-- part (ui.lua BhpWpRow): an old part's Exited after its new part's
-- Entered leaves it lit, as the stop rows' (controls.rowHover).
-- Returns whether what the map draws changed.
function controls.wpRowHover(m, gid, wk, on, token)
	local h = type(m.wpHover) == "table" and m.wpHover or nil
	if on then
		local g = gid ~= nil and planMod.group(m.state, gid) or nil
		if not g or wk == nil or gid ~= m.state.current or m.tab == "stops" then return false end
		if h and h.group == gid and h.wp == wk then
			h.token = token
			return false
		end
		m.wpHover = { group = gid, wp = wk, token = token }
		return true
	end
	if not h or h.group ~= gid or h.wp ~= wk then return false end
	if token ~= nil and h.token ~= nil and h.token ~= token then return false end
	m.wpHover = nil
	return true
end

-- The right button on a waypoint's mark on the lines tab's map (the
-- waypoints are shown and removed there, as marks on the map): its menu
-- by the mark (m.wpMenu = { group, wp, line,
-- visit, q }), sel the mark (model.waypointMarks' entry, or { line, visit,
-- q, wp }): that waypoint, not the first of its key (an out-and-back's way
-- back has the same key, spec 11.48). Only on a mark drawn now whose menu
-- has an entry (a live one, any group's: spec 11.48).
-- Returns whether the menu opened.
function controls.openWpMenu(m, gid, sel)
	local items = controls.wpMenuItems(m, gid, sel)
	if #items == 0 then return false end
	m.menu = nil
	m.wpMenu = { group = gid, wp = sel.wp, line = sel.line, visit = sel.visit, q = sel.q }
	return true
end

-- The entries of a waypoint mark's menu (by default the open one's), in
-- the order shown (menuItems' form). "wpdeleteone" (この通過点を削除: the
-- waypoint off the game's line at once, model.dropWaypoint with buildMod
-- and refresh, spec 11.48) on a live mark (on the game's line now, no
-- planned one) of a group the map marks (model.waypointMarkGroups), any
-- route (in place of 11.36's question 1).
function controls.wpMenuItems(m, gid, sel, buildMod, refresh)
	if gid == nil and m.wpMenu then gid, sel = m.wpMenu.group, m.wpMenu end
	local g = gid ~= nil and planMod.group(m.state, gid) or nil
	if not g or type(sel) ~= "table" then return {} end
	local marked = false
	for _, x in ipairs(model.waypointMarkGroups(m)) do if x.id == gid then marked = true end end
	if not marked then return {} end
	local mk = model.waypointMark(m, g, sel)
	if not mk then return {} end
	if not mk.live then return {} end
	local which = { line = mk.line, visit = mk.visit, q = mk.q, wp = mk.wp }
	return { { key = "wpdeleteone", icon = "trash", label = T("BHP_MENU_WPDELETE_ONE"), run = function()
		return (model.dropWaypoint(m, buildMod, gid, which, refresh))
	end } }
end

-- One entry of a waypoint mark's menu by its key (gid, sel: the mark the
-- menu was drawn for; nil: the open menu's). buildMod, refresh: as
-- model.dropWaypoint's. Returns true, or false when that menu has no such
-- entry or the entry did nothing (a busy window).
function controls.pickWpMenu(m, key, gid, sel, buildMod, refresh)
	for _, it in ipairs(controls.wpMenuItems(m, gid, sel, buildMod, refresh)) do
		if it.key == key then
			m.wpMenu = nil
			return it.run() ~= false
		end
	end
	return false
end

-- The widest a tooltip's line is let get (UI px): the game does not fold a
-- text tooltip, so a longer one can run off the screen
local TIP_WIDTH = 800
-- Names one after another in a tooltip, with(list) its whole sentence:
-- in one line, or, when that is wider than TIP_WIDTH, a line each (the words
-- the same)
local function namesTip(m, names, with)
	local sep = T("BHP_PLACE_SEP")
	local tip = with(table.concat(names, sep))
	-- (a tooltip's font is the body's size in each of the game's settings)
	if section.textWidth(tip, section.fonts(m.fontScale).body) <= TIP_WIDTH then return tip end
	return with(table.concat(names, (sep:gsub("%s+$", "")) .. "\n"))
end

-- A menu row's tooltip naming groups gids (key: BHP_MENU_TIP_OUT, the ones
-- the stop leaves; BHP_MENU_TIP_STAY, the ones it stays in); nil for none.
local function groupsTip(m, key, gids)
	local names = {}
	for i, gid in ipairs(gids) do names[i] = model.menuName(m, planMod.group(m.state, gid)) end
	if #names == 0 then return nil end
	return namesTip(m, names, function(list) return T(key, { groups = list }) end)
end

-- The entries of the menu of a stop (by default the open menu's), in the
-- order shown: { key, label, run, icon (section.ICON), group (the id of the
-- group whose colour square stands before the text), sep (a line over it),
-- tip (the tooltip), why (it cannot be pressed: the tooltip) }. Closing the
-- menu is no entry (its × and a press off it, spec 11.80).
function controls.menuItems(m, stopId)
	local id = stopId or (m.menu and m.menu.id)
	local s = id and planMod.stop(m.state, id)
	if not s then return {} end
	local items = {}
	local function item(key, icon, label, fn)
		local it = { key = key, icon = icon, label = label, run = fn }
		items[#items + 1] = it
		return it
	end
	-- the stops tab: in or out of the plan, nothing about groups or the hub
	if m.tab == "stops" then
		local refused, lines = model.eraseRefused(m, s.id)
		-- one the button deletes or moves: only taking that back
		if s.erase or s.from then
			local why = model.unmarkRefused(m, s.id) and T("BHP_HAND_TAKEN") or nil
			if s.erase then item("unerase", "undo", T("BHP_MENU_UNERASE"), function() model.unerase(m, s.id) end)
			else item("unmove", "undo", T("BHP_MENU_UNMOVE"), function() model.unmove(m, s.id) end) end
			items[#items].why = why
			return items
		end
		if s.excluded then
			item("restore", "undo", T("BHP_MENU_RESTORE"), function() model.restore(m, s.id) end)
			items[#items].why = controls.restoreWhy(m, s.id)
		elseif s.id ~= planMod.hubStopId(m.state) then
			item("exclude", "exclude", T("BHP_MENU_EXCLUDE"), function() model.exclude(m, s.id) end)
		end
		-- (none on a station building's: it is not this window's to delete)
		if refused ~= "building" then
			item("erase", "trash", T("BHP_MENU_ERASE"), function() model.eraseStop(m, s.id) end)
			if refused == "hub" then items[#items].why = T("BHP_MENU_ERASE_HUB")
			elseif refused == "line" then items[#items].why = T("BHP_MENU_ERASE_LINES", { n = lines })
			elseif refused then items[#items].why = T("BHP_MENU_ERASE_NO") end
		end
		return items
	end
	local current = m.state.current
	-- an entry about the current group: its name in the text, its colour
	-- square before it
	local function groupItem(key, icon, textKey, fn)
		local it = item(key, icon, T(textKey, { group = model.menuName(m, planMod.group(m.state, current)) }), fn)
		it.group = current
		return it
	end
	-- the plan's hub, whatever stop it is (spec 11.95): only whether the
	-- current group stops there, the group's HUB button. on is given, not
	-- switched: a row drawn before the button was pressed does what it says
	if s.id == planMod.hubStopId(m.state) then
		local g = planMod.group(m.state, current)
		if not g then return items end
		if g.noHub then groupItem("hubcall", "add", "BHP_MENU_HUBCALL", function() controls.setNoHub(m, current, false) end)
		else groupItem("hubskip", "quit", "BHP_MENU_HUBSKIP", function() controls.setNoHub(m, current, true) end) end
		return items
	end
	-- an excluded terminal (a freight one, excluded from the start): only
	-- the hub, as its square chose it before the list of 2026-11-30
	if s.excluded and s.terminal and s.phys and not s.tramOnly then
		item("hub", "stations", T("BHP_MENU_HUB"), function() model.stopToHub(m, s) end)
		return items
	end
	if s.excluded or not s.phys then return {} end
	-- the groups the stop is in: the current one, the others, and those an
	-- entry takes it out of for good. A group whose lines start at the stop
	-- (start) stops there whatever group it is in, so it is not said to
	-- lose it
	local inCurrent, others, leaves = false, {}, {}
	for _, gid in ipairs(planMod.groupsOf(m.state, s)) do
		local g = planMod.group(m.state, gid)
		if gid == current then inCurrent = true else others[#others + 1] = gid end
		if not (type(g.start) == "table" and g.start.stop == s.id) then leaves[#leaves + 1] = gid end
	end
	local otherLeaves = {}
	for _, gid in ipairs(leaves) do
		if gid ~= current then otherLeaves[#otherLeaves + 1] = gid end
	end
	-- first: putting a stop into the current group is this entry's now,
	-- not a click's (spec 11.9). Shown unless the stop is in the current
	-- group alone; a stop of other groups leaves them, so the text says what
	-- the one act (model.join) comes to (spec 11.80). "Work on its
	-- group" is gone: a click on the stop does that
	if planMod.canJoin(m.state, s.id) and not (inCurrent and #others == 0) then
		local icon, textKey = "add", "BHP_MENU_JOIN"
		if inCurrent then icon, textKey = "only", "BHP_MENU_ONLY"
		elseif #others > 0 then icon, textKey = "move", "BHP_MENU_MOVE" end
		groupItem("join", icon, textKey, function() model.join(m, s.id) end).tip =
			groupsTip(m, "BHP_MENU_TIP_OUT", otherLeaves)
	end
	if planMod.canShare(m.state, s.id) then
		groupItem("share", "add", "BHP_MENU_SHARE", function() model.share(m, s.id) end).tip =
			groupsTip(m, "BHP_MENU_TIP_STAY", others)
	end
	-- excluding is the stops tab's (it is for the coverage plan); here the
	-- stop only leaves the current group (spec 3.3).
	-- Shown only for a stop of the current group (plan.canLeave)
	if planMod.canLeave(m.state, s.id) then
		groupItem("leave", "quit", "BHP_MENU_LEAVE", function() model.leave(m, s.id) end).tip =
			groupsTip(m, "BHP_MENU_TIP_STAY", others)
	end
	-- (the line between the current group's entries and the rest)
	local sep = #items > 0 or nil
	local new = item("newgroup", "lineplus", T("BHP_MENU_NEWGROUP"), function() newGroupAt(m, s.id) end)
	new.sep, new.tip = sep, groupsTip(m, "BHP_MENU_TIP_OUT", leaves)
	-- a terminal becomes the hub as a station (model.stopToHub); a
	-- tram-only stop is no hub (spec 11.75)
	if not s.tramOnly then item("hub", "stations", T("BHP_MENU_HUB"), function() model.stopToHub(m, s) end) end
	return items
end

-- The groups a menu's head names, at most; the rest as "+n"
local HEAD_GROUPS = 2

-- The head of the open menu (spec 11.80): { name (cut to the menu's width),
-- tip (the whole name, only when cut), none (the stop is in no group and no
-- group's lines start at it: its sentence), groups =
-- { { id, name (cut) } }, more ("+n"), groupsTip (every name whole, when
-- one is cut or left out) }; nil when no menu is open or
-- its stop or waypoint is gone. A stop's: its name; on the lines tab, but
-- for an excluded one and the plan's hub (the groups' lines start there, so
-- it is in no group's list; spec 11.95), the groups it is in too. A
-- waypoint's: "Waypoint after {stop}", only the stop's name in it cut.
function controls.menuHead(m)
	local F = section.fonts(m.fontScale)
	if m.wpMenu then
		local g = planMod.group(m.state, m.wpMenu.group)
		local mk = g and model.waypointMark(m, g, m.wpMenu)
		if not mk then return nil end
		local stop = tostring(model.waypointStopName(m, g, mk) or "")
		local function with(name) return T("BHP_TIP_WPMARK", { stop = name }) end
		local head = { name = with(section.fitIn(stop, F.body, model.MENU_NAME, with, "...")) }
		if head.name ~= with(stop) then head.tip = with(stop) end
		return head
	end
	local s = m.menu and planMod.stop(m.state, m.menu.id)
	if not s then return nil end
	local whole = tostring(s.name or "")
	local head = { name = section.fit(whole, F.body, model.MENU_NAME) }
	if head.name ~= whole then head.tip = whole end
	if m.tab == "stops" or s.excluded or s.id == planMod.hubStopId(m.state) then return head end
	local gids = planMod.groupsOf(m.state, s)
	if #gids == 0 then
		-- a stop some group's lines start at is in no group's list, but the
		-- lines do stop there: nothing said
		for _, g in ipairs(m.state.groups) do
			if type(g.start) == "table" and g.start.stop == s.id then return head end
		end
		head.none = T("BHP_MENU_NOGROUP")
		return head
	end
	local names, cut = {}, #gids > HEAD_GROUPS
	head.groups = {}
	for i, gid in ipairs(gids) do
		names[i] = tostring(planMod.groupName(planMod.group(m.state, gid)) or "?")
		if i <= HEAD_GROUPS then
			local name = section.fit(names[i], F.annotation, #gids > 1 and model.MENU_NAME_TWO or model.MENU_NAME)
			cut = cut or name ~= names[i]
			head.groups[i] = { id = gid, name = name }
		end
	end
	if #gids > HEAD_GROUPS then head.more = "+" .. (#gids - HEAD_GROUPS) end
	if cut then head.groupsTip = namesTip(m, names, function(list) return list end) end
	return head
end

-- One menu entry by its key. stopId: the stop the menu was drawn for (nil:
-- the open menu's). Returns true, or false when that menu has no such entry
-- (nothing done then). "close" is the menu's × (no entry of its own).
function controls.pickMenu(m, key, stopId)
	if key == "close" then return controls.closeMenu(m) end
	for _, it in ipairs(controls.menuItems(m, stopId)) do
		if it.key == key then
			if it.why then return false end
			m.menu = nil
			it.run()
			return true
		end
	end
	return false
end

-- A hub candidate's square on the map (station group id): the lines tab
-- draws them. A terminal's makes it the hub; a train station's is drawn
-- but chooses nothing (model.pickStation).
function controls.pickHub(m, candId)
	for _, c in ipairs(m.snap.hubs) do
		if c.id == candId then return model.pickStation(m, c) end
	end
	return false
end

-- Whether a hub candidate can be chosen as the hub: not a train station
-- (shown on the map, not a hub to choose; the hub
-- list leaves them out too).
function controls.hubChoosable(c)
	return type(c) == "table" and c.kind ~= "rail"
end

-- The toolbar's hub list: its i-th candidate (snap.hubs' index). A train
-- station is not in the list and chooses nothing here either.
function controls.pickHubIndex(m, i)
	local c = m.snap.hubs[i]
	if not controls.hubChoosable(c) then return false end
	return model.setHub(m, { kind = "cand", id = c.id }, c.name)
end

------------------------------------------------------------------------
-- the tabs and the stops tab
------------------------------------------------------------------------

-- The tabs ("stops", "lines"): only a click on one switches them.
function controls.setTab(m, tab)
	local changed = model.setTab(m, tab)
	-- a vehicle row's menu goes with the lines tab (spec 11.72)
	if changed then pcall(vehmenu.prune, m) end
	return changed
end

-- The stops tab's range toggle under the map: the range of every stop in
-- the plan on the map, or only the one under the mouse. on: true / false,
-- nil switches it as the button does. Returns whether it changed.
function controls.setRanges(m, on)
	if on == nil then on = not m.showRanges end
	on = on == true
	if (m.showRanges == true) == on then return false end
	m.showRanges = on
	return true
end

-- The placement options can be chosen again with lines in the game too:
-- the stops of the game stay, the new ones join no group.
function controls.canChooseOption(m)
	return not model.editBlocked(m)
end

function controls.chooseOption(m, i)
	if not controls.canChooseOption(m) then return false end
	return model.changeOption(m, i)
end

-- Why an excluded stop's "back" cannot be pressed (the button's and the
-- menu's tooltip), or nil.
function controls.restoreWhy(m, id)
	return model.restoreRefused(m, id) and T("BHP_HAND_TAKEN") or nil
end

-- An excluded stop's "back" button in the stops tab's list.
function controls.restoreStop(m, id)
	local s = planMod.stop(m.state, id)
	if not s or not s.excluded or s.erase or s.from then return false end
	return model.restore(m, id)
end

-- "Place stops (n to add)": only when the plan has stops to place
-- (model.toPlaceCount), to move
-- (model.toMoveCount) or to delete (model.toDeleteCount).
function controls.canPlace(m)
	return model.toPlaceCount(m) + model.toMoveCount(m) + model.toDeleteCount(m) > 0 and not model.editBlocked(m)
end

-- Its words and tooltip: what it adds, moves and deletes; one kind has a
-- sentence of its own, two or three are listed, only the ones there are.
function controls.placeWords(m)
	local add, move, del = model.toPlaceCount(m), model.toMoveCount(m), model.toDeleteCount(m)
	local tip = T((move > 0 and "BHP_TIP_PLACE_MOVE") or (del > 0 and "BHP_TIP_PLACE_DELETE") or "BHP_TIP_PLACE")
	if move + del == 0 then return T("BHP_PLACE", { n = add }), tip end
	if add + del == 0 then return T("BHP_PLACE_MOVE", { n = move }), tip end
	if add + move == 0 then return T("BHP_PLACE_DELETE", { n = del }), tip end
	local parts = {}
	if add > 0 then parts[#parts + 1] = T("BHP_PLACE_PART_ADD", { n = add }) end
	if move > 0 then parts[#parts + 1] = T("BHP_PLACE_PART_MOVE", { n = move }) end
	if del > 0 then parts[#parts + 1] = T("BHP_PLACE_PART_DELETE", { n = del }) end
	return T("BHP_PLACE_MIXED", { parts = table.concat(parts, T("BHP_PLACE_SEP")) }), tip
end

-- At a press, before anything is sent: the stops deleted in the game since
-- the last read go off the plan (model.pressGone). Returns whether the press
-- goes on. Not with another hub than the one on the screen: every group that
-- stops there would be written with it, so the player sees it first and
-- presses again. Nor when it failed: the dialog says so, as of a build or a
-- placing that stops on an error. can: the button's own question, asked
-- again without them.
local function withoutGone(m, by, refresh, can)
	local out = model.pressGone(m, by)
	if not out or (not out.failed and not out.hub and can(m)) then return true end
	if out.failed then
		if by == "place" then model.say(m, T("BHP_PLACE_WHY_ERROR"), "stops", "fail")
		else model.say(m, T("BHP_WHY_ERROR"), "lines", "fail") end
	end
	refresh()
	return false
end

-- Changes the stops only: no line, no vehicle (model.placeStops). refresh
-- is called as it goes and when it ends.
function controls.place(m, buildMod, refresh)
	if model.editBlocked(m) or not withoutGone(m, "place", refresh, controls.canPlace) then return false end
	if not controls.canPlace(m) then return false end
	model.placeStops(m, buildMod, refresh)
	return true
end

------------------------------------------------------------------------
-- Undo / Redo (under the map, for both tabs)
------------------------------------------------------------------------

-- With a stop held Undo only lets it go: also with no step to undo.
function controls.canUndo(m)
	return (planMod.canUndo(m.history) or model.handHeld(m) ~= nil) and not model.editBlocked(m)
end
function controls.canRedo(m) return planMod.canRedo(m.history) and not model.editBlocked(m) end

function controls.undo(m)
	if not controls.canUndo(m) then return false end
	if model.handHeld(m) then return model.handEnd(m, "undo") end
	m.wpMenu, m.wpHover = nil, nil
	model.undo(m)
	return true
end

function controls.redo(m)
	if not controls.canRedo(m) then return false end
	m.wpMenu, m.wpHover = nil, nil
	model.redo(m)
	return true
end

------------------------------------------------------------------------
-- the groups
------------------------------------------------------------------------

function controls.setCurrent(m, gid)
	return model.setCurrent(m, gid)
end

function controls.setKind(m, gid, kind)
	return model.setKind(m, gid, kind)
end

-- "Does not stop at the hub" (plan.setNoHub): an Undo step; a built group
-- becomes changed. on: true / false, nil switches it as the button does.
function controls.setNoHub(m, gid, on)
	local g = planMod.group(m.state, gid)
	if not g or model.editBlocked(m) then return false end
	if on == nil then on = not g.noHub end
	return model.setNoHub(m, gid, on == true)
end

-- The swatch's colour chooser (model.setColor): a colour of the chooser's
-- (rgb {r, g, b} or the Vec3f it hands over). No Undo step; a built
-- group's lines take it in the game at once. Returns whether it changed,
-- and how many lines the command went to.
function controls.canSetColor(m, gid)
	return planMod.group(m.state, gid) ~= nil and not model.editBlocked(m)
end

function controls.setColor(m, buildMod, gid, rgb)
	if not controls.canSetColor(m, gid) then return false, 0 end
	return model.setColor(m, buildMod, gid, rgb)
end

-- The pencil after the group's name in the bar over the map: the name's
-- place becomes a field (model.startNameEdit). Not while a build or a
-- purchase runs.
function controls.canRename(m) return model.canNameEdit(m) end

function controls.openRename(m)
	return model.startNameEdit(m)
end

-- What the field does: each key (typed), Enter or the focus gone (done:
-- the text is the group's name), Esc (cancelled: the name stays). seq: the
-- opening the field was drawn for.
function controls.renameTyped(m, seq, text) model.typeName(m, seq, text) end

function controls.renameDone(m, seq, text)
	return model.commitName(m, seq, text)
end

function controls.renameCancelled(m, seq)
	return model.cancelName(m, seq)
end

-- Bus or tram (plan.setMode): an Undo step; a built group becomes changed.
function controls.setMode(m, gid, mode)
	return model.setMode(m, gid, mode)
end

-- The route switch (part "mode", "vanilla" / "bhp") and a weight row's level
-- control (part "turn", "homes" or "hub", 0..3; a tram group's "track" too) of
-- the lines tab (spec 3.9): one part a press, so the record has it as two
-- plain args.
function controls.setRoute(m, gid, part, value)
	if type(part) ~= "string" then return false end
	return model.setRoute(m, gid, { [part] = value })
end

-- What the lines tab's route bar shows (spec 3.9, 11.36), for the bar over the
-- map, the weight rows on it and the e2e's state.routeBar: shown (the current
-- group's colour square and name: the lines tab with a group), switch ("経路"
-- and "標準｜カスタム": a bus group's and a tram group's alike, spec 3.9 11.51),
-- rowsShown (the weight rows: the switch on カスタム), tram (its group is a
-- tram group: four rows), group (its id), mode (the route its lines are
-- made by, plan.routeUsed: a tram group's 標準｜カスタム), vanillaBlocked (a
-- tram group's grey 標準: model.vanillaBlocked's { why, legs } and tip, its
-- reason's line; nil when it can be pressed), enabled (the switch and rows
-- can be pressed: no build or purchase runs, model.editBlocked), nameEdit (the
-- name's field open: model's m.nameEdit, nil when not). No group, the
-- stops tab, no plan: nothing shown.
function controls.routeBar(m)
	local out = { shown = false, switch = false, rowsShown = false, enabled = false }
	if type(m) ~= "table" or m.tab ~= "lines" or type(m.state) ~= "table" then return out end
	local g = planMod.group(m.state, m.state.current)
	if not g then return out end
	out.shown, out.group = true, g.id
	out.enabled = not model.editBlocked(m)
	-- the name's field in place of the name (model.startNameEdit)
	if m.nameEdit and m.nameEdit.group == g.id then out.nameEdit = m.nameEdit end
	local r = planMod.routeUsed(g)
	out.switch, out.mode = true, r.mode
	out.rowsShown = r.mode == "bhp"
	if planMod.mode(g) == "tram" then
		out.tram = true
		local okB, vb = pcall(model.vanillaBlocked, m, g)
		if not okB then vb = { why = "noSearch", legs = {} } end
		if vb then
			vb.tip = model.vanillaBlockedTip(m, g, vb)
			out.vanillaBlocked = vb
		end
	end
	return out
end

-- - and + are on a group with no lines in the game only (spec 3.6,
-- 11.11): they change the planned number, the build buys it. A group with
-- lines has "1 編成増やす" per line instead.
function controls.canVehMinus(m, gid)
	local g = planMod.group(m.state, gid)
	return g ~= nil and not model.hasLineRows(g) and g.veh > 0
end

function controls.vehMinus(m, gid)
	if not controls.canVehMinus(m, gid) then return false end
	local g = planMod.group(m.state, gid)
	return model.setVehicles(m, gid, g.veh - 1)
end

function controls.canVehPlus(m, gid)
	local g = planMod.group(m.state, gid)
	return g ~= nil and not model.hasLineRows(g) and not model.editBlocked(m)
end

function controls.vehPlus(m, gid)
	if not controls.canVehPlus(m, gid) then return false end
	local g = planMod.group(m.state, gid)
	return model.setVehicles(m, gid, g.veh + 1)
end

-- The consist chosen in the lines tab's foot (spec 3.5 6): buys nothing,
-- no Undo step.
function controls.chooseConsist(m, kind, key)
	if kind ~= "bus" and kind ~= "tram" then return false end
	return model.chooseConsist(m, kind, key)
end

-- The "+" beside a consist list (spec 11.85): base's vehicle store at the
-- player's depot nearest the hub, looked for again now; what is bought there
-- comes to the list (consistadd.lua). Main thread. Returns whether the store
-- will open, and why not (model.canAddConsist's, "error").
function controls.openConsistStore(m, kind, gameCtx)
	if kind ~= "bus" and kind ~= "tram" then return false, "kind" end
	model.refreshAddDepots(m, true)
	local can, why = model.canAddConsist(m, kind)
	if not can then return false, why end
	local x, y = model.addPlace(m)
	return consistadd.open(kind, x, y, gameCtx)
end

-- "1 編成増やす" of line k of a group with lines (spec 3.7): buys at once
-- (refresh is called when it is in).
function controls.addConsist(m, buildMod, gid, k, refresh)
	return model.addConsist(m, buildMod, gid, k, refresh)
end

-- "入れ替える" of the replace dialog of line k (spec 3.7).
function controls.replaceLine(m, buildMod, gid, k, refresh, dialog)
	return model.replaceLine(m, buildMod, gid, k, refresh, dialog)
end

-- Opening a group's stop list also asks the list to scroll to its section
-- once it is drawn (askScroll, as the e2e's scrollto): with the large font
-- and the rows above it the list opened below the visible part, not one
-- row seen (an e2e, S11). Scrolling to it does not depend on
-- the font or the number of rows, which an estimate of the room would.
-- Closing asks nothing.
function controls.toggleStops(m, gid)
	if not planMod.group(m.state, gid) then return false end
	m.openStops[gid] = (not m.openStops[gid]) or nil
	-- a mark's menu goes (a menu not drawn would take the map's next
	-- click, controls.closeMenu), and the hover of a waypoint row that
	-- goes with its list (its Exited may not come)
	m.wpMenu, m.wpHover = nil, nil
	if m.openStops[gid] then askScroll(m, gid) end
	return true
end

-- The ↑ (delta -1) and ↓ (delta 1) of a row of a group's stop list. The
-- first and the last stop cannot go further; the hub rows have none.
function controls.canMoveStop(m, gid, stopId, delta)
	local g = planMod.group(m.state, gid)
	if not g or model.editBlocked(m) or (delta ~= 1 and delta ~= -1) then return false end
	local ids = model.orderIds(m, g)
	for i, id in ipairs(ids) do
		if id == stopId then return ids[i + delta] ~= nil end
	end
	return false
end

function controls.moveStop(m, gid, stopId, delta)
	if not controls.canMoveStop(m, gid, stopId, delta) then return false end
	return model.moveStop(m, gid, stopId, delta)
end

------------------------------------------------------------------------
-- dragging a stop row onto another (spec 3.6, 11.23)
------------------------------------------------------------------------

-- The drag's type: a res of the mod's own (an empty "drag_and_drop" res,
-- as base's dnd_line_stop.res). Whether the game takes a mod's res name
-- for a DataTransferItem is not on record, so a failed one falls back to
-- the mod selector's (shown only in the main menu, never beside the
-- planner); the data's bhp mark tells ours from a real mod order there.
controls.DND_RES = "hummer_bus_hub_planner::/gui/bus_hub_planner/dnd_bhp_stop.res"
controls.DND_RES_BORROWED = "::/gui/menu/dnd_mod_order.res"

-- What the drags did while the window is open (the e2e's state.dnd, read
-- only, also in the player's own game: a drag cannot be sent by a tool,
-- so the player's own drags tell where it stopped). Kept on
-- the window's model, not in the plan: not saved, not in the Undo history.
-- grabs: rows taken; drops: drops that moved a stop; refused: grabs and
-- drops the planner said no to; held: the live redraws held back while a
-- drag ran (a redraw makes the rows again and might end the drag); res:
-- the res name the last grab's item was made with, err: why the mod's own
-- failed (nil: it did not); grab: the last row taken { group, stop };
-- last: the last drop or refusal { via ("mouse", "e2e"), group, stop,
-- onto, place ("before", "after"), result ("moved", "refused"), why }.
local function dndOf(m)
	if type(m.dnd) ~= "table" then m.dnd = { grabs = 0, drops = 0, refused = 0, held = 0 } end
	return m.dnd
end

-- the place of stop id in the group's list (model.orderIds), or nil
local function listIndex(ids, id)
	for i, x in ipairs(ids) do
		if x == id then return i end
	end
	return nil
end

-- Whether stop stopId of group gid may be dropped onto ontoId (a stop id,
-- "hub", or a waypoint row's wp): ok, why not, and where it would go ("before" the row going
-- up, "after" it going down). The rows are the list's (model.orderIds: the
-- placed stops not excluded), as ↑ ↓'s.
function controls.dropCheck(m, gid, stopId, ontoId)
	local g = planMod.group(m.state, gid)
	if not g then return false, "no group " .. tostring(gid) end
	if model.editBlocked(m) then return false, "busy" end
	local ids = model.orderIds(m, g)
	local i = listIndex(ids, stopId)
	if not i then return false, "stop " .. tostring(stopId) .. " is not in the group's list" end
	if ontoId == "hub" then return false, "onto the hub" end
	-- a waypoint row (its wp, plan.waypointKey; spec 11.30): no place to
	-- drop a stop, as the hub, turn-back and order rows
	if planMod.waypointKeyStop(ontoId) then return false, "onto a waypoint row" end
	if ontoId == stopId then return false, "onto itself" end
	local j = listIndex(ids, ontoId)
	if not j then return false, "onto " .. tostring(ontoId) .. ", not in the group's list" end
	return true, nil, j < i and "before" or "after"
end

-- Whether the row of stop stopId can be taken: a stop of the list, not
-- while a build runs (as ↑ ↓).
function controls.canGrabStop(m, gid, stopId)
	local g = planMod.group(m.state, gid)
	if not g then return false, "no group " .. tostring(gid) end
	if model.editBlocked(m) then return false, "busy" end
	if not listIndex(model.orderIds(m, g), stopId) then
		return false, "stop " .. tostring(stopId) .. " is not in the group's list"
	end
	return true
end

-- A row taken (the mouse's grab): the drag's item, or nil (refused, or no
-- item could be made). make(res, data) makes the game's item; the mod's
-- res first, the borrowed one when it raises.
function controls.grabStop(m, gid, stopId, make)
	local d = dndOf(m)
	local ok, why = controls.canGrabStop(m, gid, stopId)
	if not ok then
		d.refused = d.refused + 1
		d.last = { via = "mouse", group = gid, stop = stopId, result = "refused", why = "grab: " .. tostring(why) }
		return nil
	end
	local data = { bhp = true, group = gid, stop = stopId }
	local item, res, err = nil, nil, nil
	for _, r in ipairs({ controls.DND_RES, controls.DND_RES_BORROWED }) do
		local okM, v = pcall(make, r, data)
		if okM and v ~= nil then
			item, res = v, r
			break
		end
		err = err or (tostring(r) .. ": " .. tostring(okM and "no item" or v))
	end
	d.res, d.err = res, err
	if not item then
		d.refused = d.refused + 1
		d.last = { via = "mouse", group = gid, stop = stopId, result = "refused", why = "grab: no item made" }
		return nil
	end
	d.grabs = d.grabs + 1
	d.grab = { group = gid, stop = stopId }
	return item
end

-- A drop of stop stopId of group gid onto ontoId (the mouse's drop on a
-- row, or the e2e's drop: the same function). via: "mouse" or "e2e".
-- Returns changed, why not, place.
function controls.dropStop(m, gid, stopId, ontoId, via)
	local d = dndOf(m)
	local ok, why, place = controls.dropCheck(m, gid, stopId, ontoId)
	local changed = ok and model.dropStop(m, gid, stopId, ontoId) or false
	if ok and not changed then why = "nothing moved" end
	if changed then d.drops = d.drops + 1 else d.refused = d.refused + 1 end
	d.last = { via = via, group = gid, stop = stopId, onto = ontoId, place = place,
		result = changed and "moved" or "refused", why = why }
	return changed, why, place
end

-- A live redraw held back while a drag ran (ui.lua's step)
function controls.dndHeld(m)
	local d = dndOf(m)
	d.held = d.held + 1
end

-- Ours among a drag's items ({ type, data }, base's DataTransferItem):
-- the data, or nil. Told by the data's bhp mark only, not the type's name:
-- whether the game hands a mod's res name back as the same text is not on
-- record (base compares only its own "::/dnd_line_stop.res"), and a name
-- changed on the way would make every enter and drop look foreign.
-- The list and the data are read as base reads them (# and [i], no type
-- check: react.lua:675-688): the game may hand a container that is no
-- Lua table, and a check would make its items look like none.
local function eachItem(items, fn)
	local okN, n = pcall(function() return #items end)
	if not okN or type(n) ~= "number" then return end
	for i = 1, n do
		local okI, it = pcall(function() return items[i] end)
		if okI and it ~= nil and fn(it) then return end
	end
end

function controls.dndData(items)
	local found = nil
	eachItem(items, function(it)
		local ok, data = pcall(function()
			local d = it.data
			if d.bhp == true and d.stop ~= nil then return d end
			return nil
		end)
		if ok and data ~= nil then
			found = data
			return true
		end
		return false
	end)
	return found
end

-- The types of a drag's items as text (the mouse trace's: whether the
-- game hands the res name back as it was made)
function controls.dndTypes(items)
	local out = {}
	eachItem(items, function(it)
		local okT, ty = pcall(function() return it.type end)
		out[#out + 1] = okT and tostring(ty) or "?"
		return false
	end)
	return table.concat(out, " ")
end

-- state.dnd: a copy (the answer is written out while the window goes on)
function controls.dndRead(m)
	local d = dndOf(m)
	local function copy(t)
		if type(t) ~= "table" then return t end
		local out = {}
		for k, v in pairs(t) do out[k] = v end
		return out
	end
	return { grabs = d.grabs, drops = d.drops, refused = d.refused, held = d.held, res = d.res, err = d.err,
		grab = copy(d.grab), last = copy(d.last) }
end

------------------------------------------------------------------------
-- the mouse over a stop row (spec 3.6, 11.24)
------------------------------------------------------------------------

-- What the rows' mouse did while the window is open (the e2e's
-- state.rowHover, read only, also in the player's own game: a redraw makes
-- the rows again, and whether that sends them Entered again and again is
-- read here). enter, leave: the mouse's Entered and Exited
-- (and the e2e's rowhover); held: those while a stop row was dragged;
-- last: the last row entered { group, stop }. On the window's model: not
-- saved, not in the Undo history.
local function rowHoverOf(m)
	if type(m.rowHover) ~= "table" then m.rowHover = { enter = 0, leave = 0, held = 0 } end
	return m.rowHover
end

-- The row the mouse is over, kept while a drag runs too (its end hovers
-- that row's stop, or nothing): m.rowOver { group, stop, token } or nil. A
-- leave of another row (its Exited after the next row's Entered) leaves it.
-- token: the row's own part (ui.lua StopRow), nil for the e2e.
function controls.rowOver(m, gid, stopId, on, token)
	if on then
		m.rowOver = { group = gid, stop = stopId, token = token }
	elseif type(m.rowOver) == "table" and m.rowOver.group == gid and m.rowOver.stop == stopId then
		m.rowOver = nil
	end
end

-- Which row part the mouse entered and the stop it hovered there:
-- m.rowIn { group, stop, token }. The stop is kept here, not read from the
-- part: a redraw may give the same part another stop (after ↑ ↓ or a drop,
-- the row under the mouse shows the next stop), and its Exited is then that
-- of the stop it hovered (base's LineStopItem keeps its hover in the
-- recipe's own state, line_manager_panel.tl:669-675). A part made again by
-- a redraw is another token: its old part's Exited, come after the new
-- part's Entered, is only counted.
local function hoverRowStop(m, gid, stopId, token, zone)
	local changed = m.hover ~= stopId
	if changed then m.hoverKept = nil end
	-- a row's (a drag's end clears only a row's, not a map mark's)
	m.hover, m.hoverRow = stopId, true
	-- a row's stop replaces the hub's name label
	m.hoverHub = nil
	m.rowIn = { group = gid, stop = stopId, token = token }
	m.rowLeaving = nil
	zone.show(m, stopId)
	return changed
end

-- The mouse entering (on) or leaving the row of stop stopId of group gid:
-- the same as over the stop's mark on the map (the map's range disc,
-- m.hover, and the game's ground circle, zone.show(m, id) / zone.clear()).
-- The map does not move. dragging: a stop row is dragged (spec 11.23): the
-- hover stays as it is, as a redraw makes the rows again and might end the
-- drag; its end hovers the row it ends over (controls.rowDragEnd).
-- A leave does not clear at once: it waits for the next step
-- (controls.rowLeaveStep), and an Entered of the same stop before it (the
-- row made again by a redraw, its old part's Exited first) keeps the range,
-- so a redraw cannot clear and draw it again and again. A stop the locate
-- button showed (m.hoverKept) keeps its disc when the mouse leaves its row;
-- its ground circle goes. token: the row's part (nil: the e2e). Returns
-- whether the map is to be drawn again.
function controls.rowHover(m, gid, stopId, on, zone, dragging, token)
	local h = rowHoverOf(m)
	if on then
		h.enter = h.enter + 1
		h.last = { group = gid, stop = stopId }
	else
		h.leave = h.leave + 1
	end
	controls.rowOver(m, gid, stopId, on, token)
	if dragging then
		h.held = h.held + 1
		return false
	end
	if on then return hoverRowStop(m, gid, stopId, token, zone) end
	local into = m.rowIn
	if type(into) ~= "table" then return false end
	-- an old part's Exited after its new part's Entered: counted only
	if token ~= nil and into.token ~= nil and into.token ~= token then
		-- (counted as stale only for the same stop: a move to the next
		-- row, its Entered first, is another part of another stop)
		if stopId == into.stop then h.stale = (h.stale or 0) + 1 end
		return false
	end
	-- the stop this part hovered (not the one it shows now); hovered no
	-- more (another stop or a map mark took it): nothing left to follow
	if m.hover ~= into.stop then
		if token == nil or into.token == token then m.rowIn = nil end
		return false
	end
	m.rowLeaving = { stop = into.stop }
	return false
end

-- The leave a row's Exited left for the step (controls.rowHover): the
-- range and the ground circle go, unless the mouse entered a row since.
-- Run once a frame (ui.lua's BhpMap step). Returns whether the map is to be
-- drawn again.
function controls.rowLeaveStep(m, zone)
	local leaving = m.rowLeaving
	if type(leaving) ~= "table" then return false end
	m.rowLeaving = nil
	if m.hover ~= leaving.stop then return false end
	m.rowIn = nil
	zone.clear()
	if m.hoverKept == leaving.stop then return false end
	m.hover, m.hoverRow = nil, nil
	return true
end

-- A row part now showing another stop than the one it hovered (a redraw
-- after ↑ ↓ or a drop: the parts kept their places, the stops moved): the
-- mouse is still on it, so its new stop is hovered. Returns whether the
-- map is to be drawn again.
function controls.rowFollow(m, gid, stopId, token, zone)
	local into = m.rowIn
	if type(into) ~= "table" or token == nil or into.token ~= token or into.stop == stopId then return false end
	-- its stop no longer hovered: nothing to follow (else the step that
	-- asks would be set again every frame)
	if m.hover ~= into.stop then
		m.rowIn = nil
		return false
	end
	controls.rowOver(m, gid, stopId, true, token)
	return hoverRowStop(m, gid, stopId, token, zone)
end

-- Whether row part token hovered a stop other than stopId (ui.lua: the
-- step that follows it is set only then)
function controls.rowFollows(m, stopId, token)
	local into = m.rowIn
	return type(into) == "table" and token ~= nil and into.token == token and into.stop ~= stopId
end

-- A stop row's drag ended (dropped, or let go anywhere): the row the mouse
-- is over now is hovered, as if entered; over no row, the disc and the
-- ground circle a row showed go (spec 3.6; m.hoverRow: one a map mark
-- showed while the drag ran stays, the mouse being on that mark). Once a
-- drag: the drop on a row ends it, and the taken row's step that sees it
-- end (or a drag exit coming after the drop) changes nothing then.
-- Returns whether the map is to be drawn again.
function controls.rowDragEnd(m, zone)
	local d = dndOf(m)
	if m.rowDragEnded == d.grabs then return false end
	m.rowDragEnded = d.grabs
	local over = type(m.rowOver) == "table" and m.rowOver or nil
	if over ~= nil then
		return hoverRowStop(m, over.group, over.stop, over.token, zone)
	end
	-- a stop the map's mark hovered during the drag stays (the mouse is on
	-- it, not on a row)
	m.rowIn, m.rowLeaving = nil, nil
	if m.hover == nil or not m.hoverRow then return false end
	zone.clear()
	m.hover, m.hoverKept, m.hoverRow = nil, nil, nil
	return true
end

-- A stop row's locate button (spec 3.6): the map goes to the stop and its
-- disc is shown until another stop or row is hovered, also after the mouse
-- leaves the row (m.hoverKept). No ground circle (as before). at: the row
-- pressed, { group, row (its place in the list) }, for the row mark
-- (markAfter). Returns whether it did (a stop of the plan).
function controls.rowLocate(m, stopId, at)
	local s = planMod.stop(m.state, stopId)
	if not s then return false end
	-- the map and the game's camera (spec 11.29 3, model.locate)
	model.locate(m, stopId, s.x, s.y)
	m.hover, m.hoverKept, m.hoverRow = stopId, stopId, true
	return true
end

-- The hub row's locate button (spec 3.6, 11.29 3): the map and the game's
-- camera to the hub (target: the row's place, model.groupHub's), its
-- range shown. stop: the hub's id as the state's hub.id says it. at: the
-- row pressed, as rowLocate's.
function controls.hubLocate(m, target, stop, at)
	if type(target) ~= "table" then return false end
	if not model.locate(m, stop, target.x, target.y) then return false end
	m.hover = target.id
	return true
end

-- An excluded stop's locate button on the stops tab (spec 3.4 4, 11.29 3):
-- the map and the game's camera to the stop, its range shown (no kept
-- range: the row is no stop list's). The e2e's exlocate calls it.
function controls.exLocate(m, stopId)
	local s = planMod.stop(m.state, stopId)
	if not s or not s.excluded then return false end
	model.locate(m, stopId, s.x, s.y)
	m.hover = stopId
	return true
end

-- state.rowHover: a copy
function controls.rowHoverRead(m)
	local h = rowHoverOf(m)
	local over = type(m.rowOver) == "table" and { group = m.rowOver.group, stop = m.rowOver.stop } or nil
	return { enter = h.enter, leave = h.leave, held = h.held, stale = h.stale or 0, over = over,
		last = h.last and { group = h.last.group, stop = h.last.stop } or nil }
end

------------------------------------------------------------------------
-- the mouse over a group's 両回りループ (spec 11.28)
------------------------------------------------------------------------

-- The count of the button's hover while the window is open (the e2e's
-- state.onewayHover, read only, also in the player's own game): whether
-- a redraw sends the button its hover again and
-- again is read here. On the window's model: not saved, not in the Undo
-- history.
local function kindHoverOf(m)
	if type(m.kindHoverCount) ~= "table" then m.kindHoverCount = { enter = 0, leave = 0 } end
	return m.kindHoverCount
end

-- The mouse entering (on) or leaving the 両回りループ button of group gid
-- (its meta.onMouseOver): the map draws that group's one-way
-- streets and the legend names them while it is on (model.onewayDrawn).
-- A leave does not clear at once: it waits for the next step
-- (controls.kindLeaveStep), and an enter before it (the button made again
-- by the redraw the hover asked) keeps it, so a redraw cannot clear and
-- draw it again and again (as a stop row's, controls.rowHover). Returns
-- whether the map is to be drawn again.
function controls.kindHover(m, gid, on)
	if type(m) ~= "table" then return false end
	local h = kindHoverOf(m)
	if on then
		h.enter = h.enter + 1
		m.onewayLeaving = nil
		if m.onewayHover == gid then return false end
		local before = #model.onewayDrawn(m)
		m.onewayHover = gid
		return before > 0 or #model.onewayDrawn(m) > 0
	end
	h.leave = h.leave + 1
	-- the leave of another group's button (its Exited after this one's
	-- Entered): nothing to clear
	if m.onewayHover == gid then m.onewayLeaving = gid end
	return false
end

-- The leave kindHover left for the step: the streets and the legend entry
-- go, unless the mouse entered the button since. Run once a frame
-- (ui.lua's BhpMap step). Returns whether the map is to be drawn again.
function controls.kindLeaveStep(m)
	if type(m) ~= "table" or m.onewayLeaving == nil then return false end
	local leaving = m.onewayLeaving
	m.onewayLeaving = nil
	if m.onewayHover ~= leaving then return false end
	local before = #model.onewayDrawn(m)
	m.onewayHover = nil
	return before > 0
end

-- The mouse entering (on) or leaving the notice of a better way of group
-- gid (spec 11.89): the map draws the way it would be made on while it is on
-- (model.updateDrawn). The leave waits for the next step (updateLeaveStep)
-- as kindHover's, for the same reason. Returns whether the map is to be
-- drawn again.
function controls.updateHover(m, gid, on)
	if type(m) ~= "table" then return false end
	if on then
		m.updateLeaving = nil
		if m.updateHover == gid then return false end
		local before = model.updateDrawn(m)
		m.updateHover = gid
		return before ~= nil or model.updateDrawn(m) ~= nil
	end
	if m.updateHover == gid then m.updateLeaving = gid end
	return false
end

-- The leave updateHover left for the step, unless the mouse entered the row
-- since. Returns whether the map is to be drawn again.
function controls.updateLeaveStep(m)
	if type(m) ~= "table" or m.updateLeaving == nil then return false end
	local leaving = m.updateLeaving
	m.updateLeaving = nil
	if m.updateHover ~= leaving then return false end
	local before = model.updateDrawn(m)
	m.updateHover = nil
	return before ~= nil
end

-- state.onewayHover: the group whose button the mouse is on (nil: none),
-- whether the map draws its one-way streets now (shown, the count of
-- them), and the enters and leaves counted
function controls.kindHoverRead(m)
	local h = kindHoverOf(m)
	local drawn = model.onewayDrawn(m)
	return { group = m.onewayHover, shown = #drawn > 0, streets = #drawn, enter = h.enter, leave = h.leave }
end

-- "Reorder as recommended": the order row always draws the button; only a
-- group with a hand order (game or hand, spec 3.6) can press it.
function controls.canAutoOrder(m, gid)
	local g = planMod.group(m.state, gid)
	return g ~= nil and g.order ~= nil and not model.editBlocked(m)
end

function controls.autoOrder(m, gid)
	if not controls.canAutoOrder(m, gid) then return false end
	return model.autoOrder(m, gid)
end

-- The vehicle list under a group's vehicles button: k, the line row's
-- (a group with lines: each line its own list, spec 3.6), nil or 0 for the
-- group's one button (no lines yet). m.openVeh[gid] = { [k] = true }.
function controls.toggleVehicles(m, gid, k)
	if not planMod.group(m.state, gid) then return false end
	k = tonumber(k) or 0
	local open = m.openVeh[gid] or {}
	open[k] = (not open[k]) or nil
	m.openVeh[gid] = next(open) ~= nil and open or nil
	-- a vehicle row's menu of the list closed goes with it (spec 11.72),
	-- and so do the list's rows the e2e's vehmenu opens through: closed or
	-- opened again, they are the next draw's
	pcall(vehmenu.prune, m)
	if type(m.vehMenuRows) == "table" then
		for e, o in pairs(m.vehMenuRows) do
			if type(o) == "table" and o.group == gid and o.k == k then m.vehMenuRows[e] = nil end
		end
	end
	return true
end

function controls.vehiclesOpen(m, gid, k)
	local open = m.openVeh[gid]
	return open ~= nil and open[tonumber(k) or 0] == true
end

-- The occupancy record's field under line row k of a built group (spec
-- 11.40 3): the row's occupancy is its button; a press opens the field or
-- closes it. The window's only: not saved, no Undo step, the record goes
-- on either way. Every built line's row has the button (spec 11.66,
-- model.recordAvailable: vehicles or not). Returns whether it changed and,
-- when it did not, why: "group" (no such group), "line" (not built, no
-- line k).
function controls.toggleRecord(m, gid, k)
	local g = planMod.group(m.state, gid)
	if not g then return false, "group" end
	k = tonumber(k) or 1
	if not model.recordAvailable(m, g, k) then return false, "line" end
	local open = model.recordOpen(m, g, k)
	return model.setRecordOpen(m, g, k, not open)
end

function controls.recordOpen(m, gid, k)
	local g = planMod.group(m.state, gid)
	return g ~= nil and model.recordOpen(m, g, tonumber(k) or 1)
end

-- A built group's line manager icon k (a loop has two). fireEvent:
-- react.fireEvent. The line window's "Manage Line" button sends the same
-- event (entity_window/line/line.tl).
function controls.openLineManager(fireEvent, m, gid, k)
	local g = planMod.group(m.state, gid)
	local line = g and g.built and g.lines and g.lines[k or 1]
	if not line then return false end
	pcall(fireEvent, nil, "openVehicleManager", { openWithLineEntity = line })
	return true
end

-- A stop row's terminal button (spec 3.6, 11.47 stage 2): the row's stop
-- on group gid's
-- game line now (terminal.row; stop: a stop id or "hub"). One stop there:
-- base's Select Terminals for it at x, y (the button's bottom left, shares
-- of the screen). Two or more (a loop both ways, an out-and-back's way
-- back, a line stopping there twice) and no visit asked: a small menu of
-- them at x, y, each opening its own. visit: the one to open (1-based,
-- the e2e; a menu's line calls the same open). The change the popover
-- sends is the game line's (build.setStopPlatform); while a build runs it
-- is not sent ("busy"). A press while that row's popover or menu is open
-- closes it (closed; terminal.toggleOff). Returns { opened, menu (the menu
-- opened), closed, why, visits, visit (the stop opened) }. Main thread.
function controls.terminalPress(m, gid, stop, visit, x, y)
	local g = planMod.group(m.state, gid)
	if not g then return { opened = false, why = "noGroup" } end
	-- a stop row's button: the row mark of another row goes (the hub
	-- row's is the group's first stop when its lines start there)
	controls.markTouch(m, "terminalPress", gid,
		{ stop = stop == "hub" and (type(g.start) == "table" and g.start.stop or "hub") or stop })
	local row = terminal.row(m, g, stop)
	local out = { opened = false, visits = row.visits }
	if not row.shown then
		out.why = row.why
		pcall(trace.add, "ui.terminal", { group = gid, stop = stop, why = row.why })
		return out
	end
	-- a press while this row's popover or menu is open closes it, as base's
	-- toggle button (a real click passes no visit; the e2e's with a visit
	-- opens that one)
	if visit == nil and terminal.toggleOff(gid, stop) then
		out.closed = true
		pcall(trace.add, "ui.terminal", { group = gid, stop = stop, closed = true })
		return out
	end
	local kind = planMod.mode(g)
	local function ctxOf(v, i)
		return { line = v.line, k = v.k, stopIndex = v.stopIndex, stopNumber = v.stopNumber, stopCount = v.stopCount,
			stationGroup = v.stationGroup, kind = kind, group = gid, row = stop, visit = i,
			busy = function() return model.editBlocked(m) end }
	end
	if visit ~= nil or #row.visits == 1 then
		local i = visit or 1
		local v = row.visits[i]
		if not v then
			out.why = "noVisit"
			return out
		end
		local ok, why = terminal.open(ctxOf(v, i), x, y)
		out.opened, out.why, out.visit = ok == true, why, ctxOf(v, i)
		out.visit.busy = nil
		pcall(trace.add, "ui.terminal", { group = gid, stop = stop, visit = i, line = v.line, opened = out.opened, why = why })
		return out
	end
	local items = {}
	for i, it in ipairs(terminal.menuItems(m, g, row.visits, model.lineTurn)) do
		local n = tostring(it.n)
		local text = it.dir and T("BHP_TERM_PICK", { dir = T(it.dir), n = n }) or T("BHP_TERM_PICK_N", { n = n })
		items[i] = { text = text, ctx = ctxOf(row.visits[i], i) }
	end
	local ok, why = terminal.openMenu(items, x, y, { group = gid, row = stop })
	out.opened, out.menu, out.why = ok == true, ok == true, why
	pcall(trace.add, "ui.terminal", { group = gid, stop = stop, menu = #items, opened = out.opened, why = why })
	return out
end

-- The right button on a vehicle row (ui.lua BhpVehRow, spec 11.72):
-- kept for the e2e's state (m.vehMenu), so that one read in the game
-- tells whether the planner stays open once the row takes it. The press
-- opens the row's menu besides (ui.lua, controls.openVehMenu); this
-- record changes nothing: no plan, Undo, current group or row mark.
-- gid, k, entity:
-- the row's; kind: "Pressed", "Released" or "Clicked"; evt: the
-- engine's event (x, y read on the press only: where the menu would go);
-- entry: the mouse trace's entry of it (its seq and wall time), or nil.
-- m.vehMenu = { n (right events taken), last = { vehicle, group, k, type,
-- seq, at }, lastPress = { vehicle, group, k, x, y, seq, at } }.
function controls.vehRowRight(m, gid, k, entity, kind, evt, entry)
	if type(m) ~= "table" then return end
	local vm = type(m.vehMenu) == "table" and m.vehMenu or {}
	local at = type(entry) == "table" and entry.at or nil
	if at == nil then
		local ok, t = pcall(function() return os.time() end)
		at = ok and t or nil
	end
	local seq = type(entry) == "table" and entry.seq or nil
	vm.n = (vm.n or 0) + 1
	vm.last = { vehicle = entity, group = gid, k = k, type = kind, seq = seq, at = at }
	if kind == "Pressed" then
		local function num(key)
			local ok, v = pcall(function() return evt[key] end)
			if ok and type(v) == "number" and v == v then return v end
			return nil
		end
		vm.lastPress = { vehicle = entity, group = gid, k = k, x = num("x"), y = num("y"), seq = seq, at = at }
	end
	m.vehMenu = vm
end

-- The right press on a vehicle row opens its menu (spec 11.72) at x, y
-- (shares of the screen: the row's bottom left; nil: the popover's
-- default place). The menu open before, of this row or another (or a stop
-- row's Select Terminals), closes first. Opening it changes nothing else
-- (no plan, Undo, current group; the row mark stays). ctx: what its lines
-- need (vehmenu.pick: gameCtx, refresh, replaceOne, buildMod). Returns
-- true, or false and why (vehmenu.open's). Main thread.
function controls.openVehMenu(m, gid, k, entity, x, y, ctx)
	ctx = type(ctx) == "table" and ctx or {}
	local c = {}
	for key, v in pairs(ctx) do c[key] = v end
	c.pick = function(key) return controls.vehMenuPick(m, key, ctx) end
	local ok, why = vehmenu.open(m, gid, k, entity, x, y, c)
	pcall(trace.add, "ui.vehMenu", { group = gid, k = k, vehicle = entity, opened = ok == true, why = why })
	return ok == true, why
end

-- A line of the open vehicle row's menu pressed (spec 11.72,
-- vehmenu.pick). A line that did its work is an action on that row: the
-- row mark of another row goes (controls.markTouch; the replace at its
-- dialog's opening). Returns vehmenu.pick's answer.
function controls.vehMenuPick(m, key, ctx)
	local r = vehmenu.pick(m, key, ctx)
	if r.ran then
		controls.markTouch(m, "vehMenu", r.group, { vehicle = r.vehicle })
		if type(ctx) == "table" and type(ctx.refresh) == "function" then pcall(ctx.refresh) end
	end
	return r
end

-- A vehicle row's name (spec 2026-12-12): the vehicle's own
-- window, as base opens an entity's (selectEntity: stack
-- true keeps the other windows, the planner among them). fireEvent:
-- react.fireEvent. Kept for the e2e (m.lastVehWindow: entity, ok, why,
-- seq, fireType); a failure is a warn (read.log: the trace, the save
-- data's errors, the log). Returns whether it was sent.
--
-- fireEvent is only refused when nil, not when it is no Lua function
-- (BHP-89: in build 40460 a type check for "function" refused
-- react.fireEvent, which is api.gui.react.fireEvent, a value bound by the
-- game: it may be callable without being one). The call itself, in a
-- pcall, says whether it can be called; fireType keeps the value's type
-- on every press, so that the e2e reads what it was.
function controls.openVehicleWindow(fireEvent, m, entity)
	local seq = ((type(m.lastVehWindow) == "table" and m.lastVehWindow.seq) or 0) + 1
	local fireType = type(fireEvent)
	local ok, why
	if type(entity) ~= "number" then
		why = "noentity"
	elseif fireEvent == nil then
		why = "nofire"
	else
		local err
		ok, err = pcall(fireEvent, nil, "selectEntity", { entity = entity, stack = true })
		why = (not ok) and tostring(err) or nil
	end
	m.lastVehWindow = { entity = entity, ok = ok == true, why = why, seq = seq, fireType = fireType }
	-- a vehicle row's button: the row mark of another row goes
	if ok then controls.markTouch(m, "openVehicleWindow", nil, { vehicle = entity }) end
	if not ok then
		-- the logging policy's warn through read.log: in the
		-- trace, in the save data's errors (diag) and one log line; the
		-- same failure on the same vehicle again only counts in the trace
		pcall(read.log, "ui.vehwindow:" .. tostring(entity) .. ":" .. fireType .. ":" .. tostring(why),
			"vehicle window not opened: entity=" .. tostring(entity) .. " fireType=" .. fireType .. " why=" .. tostring(why),
			"warn", { entity = entity, why = why, fireType = fireType })
	end
	return ok == true
end

------------------------------------------------------------------------
-- the build button
------------------------------------------------------------------------

-- The build places no stop of the groups (the stops tab does): a group to
-- build with a stop not placed yet waits for it (plan.unplacedInBuild).
-- The hub's own stop is the stops tab's too (model.toPlaceCount); the
-- build's first step places it only when the hub was changed on the lines
-- tab since (game_build's hubStep, a way out).
function controls.canBuild(m)
	-- (a built tram group whose track is cut counts, spec 4.5, 11.50)
	local new, rebuild = model.buildCounts(m)
	return new + rebuild > 0 and planMod.unplacedInBuild(m.state) == 0 and not model.isBusy(m)
end

-- "Show depot" of the question about a far depot (model.showFarDepot).
-- planner(): the planner's rectangle on the screen now.
function controls.showFarDepot(m, index, planner)
	return model.showFarDepot(m, index, planner)
end

function controls.build(m, buildMod, refresh, opts)
	-- (a far depot asked about: its question first, model.askFar)
	-- (nor a switch between buses and trams, model.askSwitch)
	if model.isBusy(m) or model.asking(m) or not withoutGone(m, "build", refresh, controls.canBuild) then return false end
	if not controls.canBuild(m) then return false end
	return true, model.build(m, buildMod, refresh, opts)
end

------------------------------------------------------------------------
-- the game's lines changed since the window read them (spec 11.82)
------------------------------------------------------------------------

-- What the reading of the lines by itself waits for: it makes the model
-- anew, which would end what the player or the game is in the middle of.
-- nil when nothing is. dialog: whether the replace dialog is up. (A stop row
-- dragged is ui.lua's to tell.)
function controls.rereadWait(m, dialog)
	if model.isBusy(m) then return "busy" end
	-- (the made lines' ways not yet set against the build's plan)
	if m.wayCheck then return "wayCheck" end
	if m.press or m.dragging then return "mapDrag" end
	if model.handHeld(m) then return "hold" end
	if m.nameEdit then return "name" end
	if m.menu or m.wpMenu then return "menu" end
	local c = terminal.current
	if c then return type(c) == "table" and c.kind ~= nil and tostring(c.kind) or "terminal" end
	if dialog then return "dialog" end
	-- (a far depot to be asked about, also while a failure's dialog is up
	-- before it: what waits for the answer is the model's)
	if m.farAsk then return "farDepot" end
	if m.switchAsk then return "switch" end
	return nil
end

-- "読み直す" beside "路線が変更されています": not while a build or a
-- purchase runs, nor before its lines are checked, nor while a question waits
-- (a far depot, a switch between buses and trams).
function controls.canReread(m)
	return not model.isBusy(m) and m.wayCheck == nil and not model.asking(m)
end

------------------------------------------------------------------------
-- the current group's line, blinking (spike, present.FLOW)
------------------------------------------------------------------------

-- The settings of the blink, for every planner of this Lua state (a
-- try-out: in no save, back to present.FLOW_DEFAULT when the UI loads
-- again). rev counts the changes: the map works its lines out again on a
-- new one (ui.lua linesKey), as a new piece length or set count cuts the
-- line anew.
local function flowCopy(f)
	return { mode = f.mode, period = f.period, high = f.high, low = f.low, length = f.length, groups = f.groups,
		width = f.width, shape = f.shape }
end
local FLOW, FLOW_REV = flowCopy(present.FLOW_DEFAULT), 0

function controls.flow() return flowCopy(FLOW) end
function controls.flowRev() return FLOW_REV end

-- Sets the given values (a = { mode, period, high, low, length, groups, width, shape },
-- each optional, checked by e2e_proto's flow command); the others stay.
-- Returns whether anything changed, or nil and why (low not below high:
-- nothing is set then).
function controls.setFlow(a)
	if type(a) ~= "table" then return false end
	local f = flowCopy(FLOW)
	for _, k in ipairs({ "mode", "period", "high", "low", "length", "groups", "width", "shape" }) do
		if a[k] ~= nil then f[k] = a[k] end
	end
	if not (f.low < f.high) then
		return nil, string.format("flow: low (%g) must be below high (%g)", f.low, f.high)
	end
	local changed = false
	for k, v in pairs(f) do
		if FLOW[k] ~= v then changed = true end
	end
	if changed then
		FLOW = f
		FLOW_REV = FLOW_REV + 1
	end
	return changed
end

-- back to present.FLOW_DEFAULT (the unit tests)
function controls.resetFlow()
	FLOW = flowCopy(present.FLOW_DEFAULT)
	FLOW_REV = FLOW_REV + 1
end

------------------------------------------------------------------------
-- the calibration marks (the e2e's calib, geometry.calibPoints)
------------------------------------------------------------------------

-- On: the map draws a cross with its Chart and a mark as a FloatingLayout
-- child at each of five points, to see the two apart (a measure, no fix).
-- For every planner of this Lua state, in no save, off when the UI loads
-- again; off draws the map as before.
local CALIB = false

function controls.calib() return CALIB end

-- on: true, false, or nil to switch it. Returns whether it changed.
function controls.setCalib(on)
	if on == nil then on = not CALIB end
	on = on == true
	if on == CALIB then return false end
	CALIB = on
	return true
end

------------------------------------------------------------------------
-- the side column's height (the e2e's layout, BHP-34)
------------------------------------------------------------------------

-- side "cap" (the play's: the side is the left column's height and the
-- group list scrolls in it, BHP-35), "grow" (BHP-34's 9369598: no
-- height, the side stretches, and grows with the cards) or "fixed"
-- (heights in UI px: max for the side and the tabs, scroll for the group
-- list; nil takes section.fixedHeights' guess). The others are tried in a
-- game without a restart; for every planner of this Lua state, in no save,
-- "cap" when the UI loads again. It stays when the planner closes.
local LAYOUT = { side = "cap" }

function controls.layout() return { side = LAYOUT.side, scroll = LAYOUT.scroll, max = LAYOUT.max } end

-- a = { side, scroll, max } (each optional, checked by e2e_proto's layout
-- command); scroll or max 0 takes the guess again. Returns whether
-- anything changed.
function controls.setLayout(a)
	if type(a) ~= "table" then return false end
	local changed = false
	if a.side ~= nil and a.side ~= LAYOUT.side then
		LAYOUT.side = a.side
		changed = true
	end
	for _, k in ipairs({ "scroll", "max" }) do
		if a[k] ~= nil then
			local v = a[k] ~= 0 and a[k] or nil
			if v ~= LAYOUT[k] then
				LAYOUT[k] = v
				changed = true
			end
		end
	end
	return changed
end

-- back to "cap" with no heights (the unit tests)
function controls.resetLayout()
	LAYOUT = { side = "cap" }
end

------------------------------------------------------------------------
-- the stops' range discs (spec 11.5, present.FILL)
------------------------------------------------------------------------

-- The settings of the discs, for every planner of this Lua state, as the
-- blink's: the fill command changes them (a try-out), in no save, back to
-- present.FILL_DEFAULT (by size class) when the UI loads again. The map
-- places the discs on each draw (ui.lua), so no rev is needed.
local function fillCopy(f)
	return { mode = f.mode, alpha = f.alpha, order = f.order, overflow = f.overflow, force = f.force, chart = f.chart,
		image = f.image, measure = f.measure, only = f.only }
end
-- the e2e's switches to find BHP-33's cause: back to off when the planner
-- closes (resetFillProbe), so a test left half done does not change the
-- next window's map
local PROBE_KEYS = { "force", "chart", "image", "measure", "only" }
local FILL = fillCopy(present.FILL_DEFAULT)

function controls.fill() return fillCopy(FILL) end

-- Sets the given values (a = { mode, alpha, order, overflow, force, chart,
-- image, measure, only }, each optional, checked by e2e_proto's fill
-- command); the others stay. only = "all" puts every disc back (nil is
-- "not given"). Returns whether anything changed.
function controls.setFill(a)
	if type(a) ~= "table" then return false end
	local changed = false
	for _, k in ipairs({ "mode", "alpha", "order", "overflow", "force", "chart", "image", "measure" }) do
		if a[k] ~= nil and FILL[k] ~= a[k] then
			FILL[k] = a[k]
			changed = true
		end
	end
	if a.only ~= nil then
		local only = a.only ~= "all" and a.only or nil
		if FILL.only ~= only then
			FILL.only = only
			changed = true
		end
	end
	return changed
end

-- The BHP-33 switches back to present.FILL_DEFAULT's (the planner closed);
-- mode, alpha, order and overflow stay. Returns whether anything changed.
function controls.resetFillProbe()
	local changed = false
	for _, k in ipairs(PROBE_KEYS) do
		if FILL[k] ~= present.FILL_DEFAULT[k] then
			FILL[k] = present.FILL_DEFAULT[k]
			changed = true
		end
	end
	return changed
end

-- The zoom's upper limit for view v (the + button, the wheel, the e2e's
-- zoom): where the 175 m disc's frame reaches the size measured to draw
-- right (geometry.discZoom, BHP-33); MAX_ZOOM while the e2e's fill force is
-- on, so the wider frames that came out wrong can be zoomed to and measured.
function controls.maxZoom(v)
	if FILL.force then return geometry.MAX_ZOOM end
	return geometry.discZoom(type(v) == "table" and v.h or nil)
end

-- A view past controls.maxZoom (fill force turned off while zoomed past
-- the play's limit) back to that limit, keeping its middle, so play never
-- shows a zoom it could not reach. Returns whether the view changed.
function controls.holdZoom(m)
	local v = type(m) == "table" and m.view or nil
	if type(v) ~= "table" or type(v.zoom) ~= "number" then return false end
	local max = controls.maxZoom(v)
	if v.zoom <= max then return false end
	m.view = geometry.zoom(v, 1, nil, nil, max)
	return true
end

-- back to present.FILL_DEFAULT (the unit tests)
function controls.resetFill()
	FILL = fillCopy(present.FILL_DEFAULT)
end

------------------------------------------------------------------------
-- the record (trace.lua, BHP-67): what the player did
------------------------------------------------------------------------

-- The actions recorded, each call as "ui.<name>": its arguments that are
-- ids, keys and flags (not the model, the build module, the callbacks),
-- the tab and the current group it was done on, and its answer (true: the
-- window drew again). The mouse's moves, hovers and the can* checks are
-- not: they come on every frame. onlyDone: recorded only when it did
-- something (closeMenu runs on every press on the map).
controls.TRACED = { "clickStop", "doubleClickStop", "openMenu", "pickMenu",
	"openWpMenu", "pickWpMenu", "pickHub", "pickHubIndex", "setTab", "setRanges", "chooseOption", "restoreStop",
	"setAddMode", "holdStop", "eraseStop", "unerase", "unmove",
	"place", "undo", "redo", "setCurrent", "setKind", "setNoHub", "setColor", "openRename", "renameDone", "renameCancelled", "setMode", "setRoute", "vehMinus",
	"vehPlus", "chooseConsist", "openConsistStore", "addConsist", "replaceLine", "toggleStops", "moveStop", "dropStop", "autoOrder",
	"toggleVehicles", "toggleRecord", "openLineManager", "build", "rowLocate", "hubLocate", "exLocate", "zoom" }
local ONLY_DONE = { closeMenu = true }

local function packed(...)
	return { n = select("#", ...), ... }
end
-- t[i] .. t[j]: not table.unpack, which ignores i and j in the game's GUI
-- Lua (IWB-1)
local function unpacked(t, i, j)
	if i > j then return end
	return t[i], unpacked(t, i + 1, j)
end

-- a short list of numbers (a colour), or nil
local function smallList(v)
	if type(v) ~= "table" or #v == 0 or #v > 4 then return nil end
	for _, x in ipairs(v) do
		if type(x) ~= "number" then return nil end
	end
	return v
end

-- The entry is made before the call, so what the action sends to the game
-- (a build's steps) comes after it in the record; its answer is put in
-- after the call (in the record; a log line written at once has none).
-- onlyDone ones are made after, when they did something.
local function traced(name, fn)
	local function entry(args)
		local e = nil
		pcall(function()
			local data, a = {}, {}
			for i = 1, args.n do
				local v = args[i]
				local t = type(v)
				if t == "table" and type(v.state) == "table" then
					-- the model: where it was done
					data.tab = v.tab
					data.current = v.state.current
				elseif t == "number" or t == "string" or t == "boolean" then
					a[#a + 1] = v
				elseif smallList(v) then
					a[#a + 1] = v
				end
			end
			if #a > 0 then data.args = a end
			e = trace.add("ui." .. name, data)
		end)
		return e
	end
	return function(...)
		local args = packed(...)
		local e = not ONLY_DONE[name] and entry(args) or nil
		local res = packed(fn(...))
		if ONLY_DONE[name] and res[1] then e = entry(args) end
		local r = res[1]
		if e and type(e.data) == "table" and (type(r) == "number" or type(r) == "string" or type(r) == "boolean") then
			e.data.result = r
		end
		-- the row mark a window's button set (markAfter): guarded, as the
		-- record's entry, so the action's own answer always comes back
		pcall(markAfter, name, args, r)
		return unpacked(res, 1, res.n)
	end
end
for _, name in ipairs(controls.TRACED) do
	if type(controls[name]) == "function" then controls[name] = traced(name, controls[name]) end
end
for name in pairs(ONLY_DONE) do
	if type(controls[name]) == "function" then controls[name] = traced(name, controls[name]) end
end

return controls
