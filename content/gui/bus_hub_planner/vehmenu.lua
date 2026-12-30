-- Bus Hub Planner: the right-click menu of a vehicle row in an open
-- vehicle list of the lines tab (spec 11.72). Its lines:
--   sell         that one vehicle, at once (no confirmation: one vehicle)
--   replace      that one vehicle with the consist chosen in the foot,
--                through the line row's replace dialog for one vehicle
--                (any consist, any age: model.replaceOne)
--   sendCurrent  to the line of the group chosen now ("（選択中）")
--   sendLast     to the line of the group last in the list, the last one
--                built (spec 11.62's order; "（新規作成）")
-- To a loop both ways it goes to the line with fewer vehicles, the
-- clockwise one when they are as many. None of them is an Undo step or
-- makes a group "changed" (as 1 編成増やす, spec 3.7). A failure says so in
-- the failures' dialog (model.say "fail"); a success says nothing.
--
-- The window is base's PopoverWindow, in terminal.lua's one slot
-- (terminal.addPopover, kind "vehmenu"): one window at a time, the stop
-- rows' Select Terminals or this menu. Nothing of base's build list
-- (terminal.BUILDS) is asked: the menu is BHP's own recipe in base's
-- PopoverWindow, so it opens wherever that is there, and says why not
-- (noPopover) where it is not.
--
-- Read for the e2e (state.vehMenu, docs/e2e.md): the menu open (its
-- vehicle, group, line row, place, lines with shown / disabled / why /
-- dest), the last line pressed and the game's answer, why the last one did
-- not open, the last close.
local model = require "hummer_bus_hub_planner::/gui/bus_hub_planner/model.lua"
local planMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/plan.lua"
local consistMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consist.lua"
local terminal = require "hummer_bus_hub_planner::/gui/bus_hub_planner/terminal.lua"
local trace = require "hummer_bus_hub_planner::/gui/bus_hub_planner/trace.lua"

local T = model.T
local vehmenu = {}

vehmenu.KIND = "vehmenu"
-- The window's classes. base's Window!popover hangs above its point
-- (anchorPoint 0, 1: popover_react_util.css.lua 14-17) on the window's
-- see-through ground (builtin.css.lua 16, 1988: BaseDarkMedium with
-- transparency VeryLow) [ソース 40464]; base's line manager popovers
-- (management: Select Terminals, Send to line) hang from their top left
-- (line_vehicle_mgmt.css.lua 982-984) on BaseLight with an AccentLight
-- border (ibid. 997-1001) [ソース]. The menu is one of those: down from the
-- name's bottom left (bhp.css.lua Window!popover!bhp-vehmenu, which also
-- sets the anchor itself); bhp-term-menu: opaque, no title bar, as wide
-- as its widest line.
vehmenu.WINDOW_CLASS = terminal.MENU_CLASS .. ", management, bhp-vehmenu"
-- the lines in the menu's order
vehmenu.ITEMS = { "sell", "replace", "sendCurrent", "sendLast" }
vehmenu.TEXT = { sell = "BHP_VMENU_SELL", replace = "BHP_VMENU_REPLACE", sendCurrent = "BHP_VMENU_SEND_CURRENT",
	sendLast = "BHP_VMENU_SEND_LAST" }
-- a grey line's tooltip by its why (the ones the line rows' buttons have
-- are theirs: model.lua whyTip's keys)
vehmenu.WHY_TIP = { busy = "BHP_TIP_BUSY", protected = "BHP_VMENU_TIP_PROTECTED",
	protectedLine = "BHP_VMENU_TIP_PROTECTED_LINE", mode = "BHP_TIP_BUILD_FIRST", kind = "BHP_VMENU_TIP_REPLACE_KIND",
	onlyBus = "BHP_VMENU_TIP_ONLY_BUS", onlyTram = "BHP_VMENU_TIP_ONLY_TRAM", nowire = "BHP_TIP_NOWIRE",
	destNowire = "BHP_VMENU_TIP_SEND_NOWIRE" }
-- base's own words for why the game would not send a vehicle to a line
-- (manager_window.tl 5568-5583 in 40444: the line manager's message for
-- api.engine.util.line.getFailedPathReason) [ソース]
vehmenu.REASON_TEXT = { NoElectric = "Missing electric tracks.", NoTram = "Missing tram tracks.",
	NoTramButTramTrack = "Incompatible tracks.", NoTramTrackButRail = "Missing tram support on tracks." }

local function buildMod() return require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_build.lua" end

-- The game, replaceable for the unit tests. Each is called in a pcall.
vehmenu.env = {
	-- the vehicles on a line now: their entities
	lineVehicles = function(line) return api.engine.system.transportVehicleSystem.getLineVehicles(line) end,
	sell = function(vehicle, done, line) return buildMod().sellVehicle(vehicle, done, line) end,
	setLine = function(vehicle, line, done, from) return buildMod().setVehicleLine(vehicle, line, done, from) end,
	-- base's sentence for why vehicle cannot run line (nil when none
	-- of REASON_TEXT's)
	failReason = function(vehicle, line)
		local f = api.engine.util.line.getFailedPathReason(vehicle, line, true)
		if f == nil then return nil end
		for name, text in pairs(vehmenu.REASON_TEXT) do
			local okR, r = pcall(function() return api.type.Failure.Reason[name] end)
			if okR and r ~= nil and f.reason == r then return _(text) end
		end
		return nil
	end,
	-- base's protected entities (the missions' guard: base's vehicle window
	-- sells none of them, vehicle.tl 361 in 40444 [ソース]). Only the GUI's
	-- gameCtx holds them (filters, game.tl 149, 160-163); a planner opened
	-- with none (the game bar's button, the e2e: gamebar.lua) cannot read
	-- them: nil then, and nothing is greyed for them
	protected = function(gameCtx)
		local p = gameCtx.filters:get().protectedEntities
		return type(p) == "table" and p or nil
	end,
	now = function() return os.time() end,
	log = function(key, msg, level, data)
		return require("hummer_bus_hub_planner::/gui/bus_hub_planner/game_read.lua").log(key, msg, level, data)
	end,
}

local function env(name, ...)
	local fn = vehmenu.env[name]
	if type(fn) ~= "function" then return false, "no env." .. tostring(name) end
	return pcall(fn, ...)
end

local function record(data) pcall(trace.add, "vehmenu", data) end

local function stateOf(m)
	if type(m.vehMenu) ~= "table" then m.vehMenu = {} end
	return m.vehMenu
end

-- The menu open now (terminal.lua's slot): its me, nil when none is
-- (another kind, or none). m: only m's.
function vehmenu.current(m)
	local c = terminal.current
	if type(c) ~= "table" or c.kind ~= vehmenu.KIND then return nil end
	if m ~= nil and c.m ~= m then return nil end
	return c
end

-- base's protected entities through the planner's gameCtx: the table, or
-- nil when it cannot be read
function vehmenu.protectedOf(gameCtx)
	if type(gameCtx) ~= "table" then return nil end
	local ok, p = env("protected", gameCtx)
	return ok and type(p) == "table" and p or nil
end

-- The same told apart for a sale nobody looks at (kindswitch.guard): nil only
-- for a gameCtx without the table (the game bar's, the e2e's), false for one
-- that has it and does not give it.
function vehmenu.protectedRead(gameCtx)
	if type(gameCtx) ~= "table" or gameCtx.filters == nil then return nil end
	return vehmenu.protectedOf(gameCtx) or false
end

-- line's vehicles now (entities): a list, nil when not read
local function onLine(line)
	local ok, list = env("lineVehicles", line)
	if not ok or type(list) ~= "table" then return nil end
	local out = {}
	for i = 1, #list do out[i] = list[i] end
	return out
end

local function has(list, e)
	for _, x in ipairs(list or {}) do if x == e then return true end end
	return false
end

-- The vehicle record of entity on line k of g as the window's live read
-- has it (model.liveVehicles: { entity, kind, models, value, life, k }),
-- nil when it is not in that list.
function vehmenu.vehicleOf(m, g, k, entity)
	if not g then return nil end
	for _, v in ipairs(model.liveVehicles(m, g)) do
		if v.entity == entity and v.k == k then return v end
	end
	return nil
end

-- Whether the tram's consist needs the catenary: its row in the tram list
-- (the consists running, consist.collect: needsWire). nil when it is not
-- listed (not known: the game refuses one sent to a line without it).
local function needsWire(m, v)
	local key = consistMod.key(v.models)
	local c = m.consists and m.consists.tram
	local row = key and c and consistMod.find(c.list, key) or nil
	if not row then return nil end
	return row.needsWire == true
end

local function modeChanged(m, g)
	for _, d in ipairs(planMod.builtDiff(m.state, g) or {}) do
		if d == "mode" then return true end
	end
	return false
end

-- Where a vehicle sent to group d goes: { group, line, k, lane, n (its
-- vehicles now), counts } . A loop both ways: the line with fewer vehicles
-- read now, the one that runs clockwise (model.lineTurn) when as many or
-- not read; else its first line.
function vehmenu.destOf(m, d)
	local lines = d.lines or {}
	local counts = {}
	for i, line in ipairs(lines) do
		local list = onLine(line)
		counts[i] = list and #list or nil
	end
	local k = 1
	if #lines > 1 then
		if model.lineTurn(m, d, 1) ~= "cw" and model.lineTurn(m, d, 2) == "cw" then k = 2 end
		local other = 3 - k
		if counts[k] ~= nil and counts[other] ~= nil and counts[other] < counts[k] then k = other end
	end
	return { group = d.id, line = lines[k], k = k, lane = #lines > 1 and model.lineTurn(m, d, k) or nil,
		n = counts[k], counts = counts }
end

-- The menu's lines for the vehicle entity on line k of group gid, worked
-- out now (at the open, and again at a press): in vehmenu.ITEMS' order,
-- each { key, shown, disabled, why, text, tip, dest }. protected: base's
-- protected entities (vehmenu.protectedOf), nil when not read: then none
-- is greyed for them. nil and why ("noGroup", "gone": not on that list)
-- when there is no menu for it.
function vehmenu.items(m, gid, k, entity, protected)
	local g = planMod.group(m.state, gid)
	if not g or not model.hasLineRows(g) then return nil, "noGroup" end
	local v = vehmenu.vehicleOf(m, g, k, entity)
	if not v then return nil, "gone" end
	local busy = model.editBlocked(m)
	local guarded = type(protected) == "table" and protected[entity] ~= nil and protected[entity] ~= false
	local common = (busy and "busy") or (guarded and "protected") or nil
	local out = {}
	local function item(key, shown, why, dest, textArgs)
		local it = { key = key, shown = shown == true, disabled = why ~= nil, why = why, dest = dest }
		if it.shown then
			it.text = T(vehmenu.TEXT[key], textArgs)
			if why then
				if why == "empty" then
					it.tip = T(planMod.mode(g) == "tram" and "BHP_NO_TRAM_CONSIST" or "BHP_NO_BUS_CONSIST")
				elseif vehmenu.WHY_TIP[why] then
					it.tip = T(vehmenu.WHY_TIP[why])
				end
			elseif dest then
				local name = model.lineName(m, dest.line)
				if type(name) ~= "string" or not name:match("%S") then name = dest.name end
				-- (its vehicles not read: the line's name alone, no "?")
				if dest.n ~= nil then
					it.tip = T("BHP_VMENU_TIP_SEND", { line = name, n = tostring(dest.n) })
				else
					it.tip = name
				end
			end
		end
		out[#out + 1] = it
		return it
	end
	-- sell: grey only for another job running or a protected vehicle
	item("sell", true, common)
	-- replace: as the line row's replace (model.lineRows' common reasons),
	-- with no "same" (any consist, any age) and the vehicle's own kind
	local kind = planMod.mode(g)
	local repWhy = common or (modeChanged(m, g) and "mode") or (v.kind ~= kind and "kind") or nil
	local repTip = nil
	if not repWhy then
		-- the line row's 入れ替え greys it for the same reasons, with the same
		-- tooltip (model.replaceRowWhy: busy, mode, empty, novehicles,
		-- nowire); not for "same", one vehicle being replaced whatever its
		-- consist and age
		repWhy, repTip = model.replaceRowWhy(m, g, k)
	end
	local repItem = item("replace", true, repWhy)
	if repTip then repItem.tip = repTip end
	-- send: the group chosen now and the last one, each with lines, not the
	-- vehicle's own; the same group once (as chosen now)
	local cur = planMod.group(m.state, m.state.current)
	local groups = m.state.groups or {}
	local last = groups[#groups]
	local function sendWhy(d, dest)
		if common then return common end
		if modeChanged(m, d) then return "mode" end
		local dk = planMod.mode(d)
		if v.kind ~= dk then return dk == "tram" and "onlyTram" or "onlyBus" end
		-- the catenary as the line rows read it (model.noWireOf as it is: a
		-- group the planner made by its own way and left alone, with the
		-- standard search on, its game line's way; any other, the way drawn
		-- for it, model.lineTramLegs). A changed group's drawn way may not be
		-- the one its trams run: then the game decides, and says no as a
		-- failure (vehmenu.REASON_TEXT)
		if dk == "tram" and needsWire(m, v) == true and #model.noWireOf(m, d, dest.k) > 0 then return "destNowire" end
		-- a line protected whole (true); a table protects stops only, which
		-- base checks stop by stop (line_util.tl 1733-1750) [ソース]
		if type(protected) == "table" and dest.line ~= nil and protected[dest.line] == true then return "protectedLine" end
		return nil
	end
	local function send(key, d, shown)
		if not shown then return item(key, false) end
		local dest = vehmenu.destOf(m, d)
		dest.name = planMod.groupName(d)
		-- (a long name cut: the menu is as wide as its widest line)
		return item(key, true, sendWhy(d, dest), dest, { group = model.menuName(m, d) })
	end
	local curShown = cur ~= nil and cur.id ~= gid and model.hasLineRows(cur)
	local lastShown = last ~= nil and last.id ~= gid and not (cur ~= nil and last.id == cur.id) and model.hasLineRows(last)
	send("sendCurrent", cur, curShown)
	send("sendLast", last, lastShown)
	return out
end

-- a plain copy of items (no function: the state's save data)
local function plainItems(items)
	local out = {}
	for i, it in ipairs(items or {}) do
		local d = nil
		if type(it.dest) == "table" then
			d = { group = it.dest.group, line = it.dest.line, k = it.dest.k, lane = it.dest.lane, n = it.dest.n }
			if type(it.dest.counts) == "table" then
				d.counts = {}
				for j, c in pairs(it.dest.counts) do d.counts[j] = c end
			end
		end
		out[i] = { key = it.key, shown = it.shown, disabled = it.disabled, why = it.why, text = it.text, tip = it.tip,
			dest = d }
	end
	return out
end

-- the reasons warned once already (a menu that cannot open on this build
-- or window says so once, as terminal.lua's refusals: read.log's key)
local warned = {}
function vehmenu._resetWarned() warned = {} end
local WARN = { noPopover = true, noMenu = true, noWindow = true }

local function refused(m, why, data)
	local reason = tostring(why)
	if (WARN[reason] or reason:sub(1, 6) == "pcall:") and not warned[reason:sub(1, 40)] then
		warned[reason:sub(1, 40)] = true
		env("log", "vehmenu:open:" .. reason:sub(1, 40), "the vehicle row's menu did not open: " .. reason, "warn",
			{ vehicle = data.vehicle, group = data.group, k = data.k })
	end
	local s = stateOf(m)
	local okN, now = env("now")
	s.notOpened = { why = why, vehicle = data.vehicle, group = data.group, k = data.k, at = okN and now or nil }
	record({ what = "notOpened", why = why, vehicle = data.vehicle, group = data.group, k = data.k })
	return false, why
end

-- The recipe the menu draws (ui.lua BhpVehMenu, set by the window):
-- params { items = { {key, text, tip, disabled, pick} } }
vehmenu.menuRecipe = nil

-- Opens the menu of the vehicle entity on line k of group gid at x, y
-- (shares of the screen: the row's bottom left; nil: terminal.X, Y). The
-- one open before closes first (terminal.addPopover's one slot), so a
-- right press on another row while it is open opens that row's.
-- ctx: { gameCtx (its protected entities), pick(key) (what a line's press
-- calls; nil: vehmenu.pick with ctx) }. true, or false and why
-- ("noVehicle", "noGroup", "gone", "noPopover", "noMenu", "noWindow",
-- "pcall:<error>").
-- Main thread.
function vehmenu.open(m, gid, k, entity, x, y, ctx)
	ctx = type(ctx) == "table" and ctx or {}
	local data = { vehicle = entity, group = gid, k = k }
	-- (a row whose vehicle's entity was not read: nothing to sell or send)
	if entity == nil then return refused(m, "noVehicle", data) end
	local items, why = vehmenu.items(m, gid, k, entity, vehmenu.protectedOf(ctx.gameCtx))
	if not items then return refused(m, why, data) end
	-- base's PopoverWindow, whatever the build (no terminal.BUILDS)
	local okP, pop = pcall(function() return terminal.env.popover() end)
	if not okP or pop == nil then return refused(m, "noPopover", data) end
	if type(vehmenu.menuRecipe) ~= "function" and type(vehmenu.menuRecipe) ~= "table" then
		return refused(m, "noMenu", data)
	end
	if type(x) ~= "number" or type(y) ~= "number" or x ~= x or y ~= y then x, y = terminal.X, terminal.Y end
	local s = stateOf(m)
	local me = { kind = vehmenu.KIND, m = m, group = gid, k = k, vehicle = entity }
	local rows = {}
	for _, it in ipairs(items) do
		if it.shown then
			local key = it.key
			rows[#rows + 1] = { key = key, text = it.text, tip = it.tip, disabled = it.disabled, why = it.why,
				pick = function()
					if type(ctx.pick) == "function" then return ctx.pick(key) end
					return vehmenu.pick(m, key, ctx)
				end }
		end
	end
	me.rows = rows
	-- the groups the sends point at now: a press after the chosen or the
	-- newest group changed sends nothing (vehmenu.pick, "changed")
	me.dests = {}
	for _, it in ipairs(items) do
		if it.shown and type(it.dest) == "table" then me.dests[it.key] = it.dest.group end
	end
	-- its own state goes back however the window goes (a click outside,
	-- Esc, another row, the planner closed, base's removeAllWindows)
	me.onClosed = function(why2)
		if s.menu and s.menu.key == me.key then
			s.menu = nil
			local okN, now = env("now")
			s.closed = { why = why2, vehicle = entity, group = gid, k = k, at = okN and now or nil }
		end
	end
	-- the box the game drew it in (BhpVehMenu's step), for the e2e; a step
	-- that could not read it leaves why (drawnWhy) and the last good box
	local function report(r, why)
		if not (s.menu and s.menu.key == me.key) then return end
		if type(r) == "table" then s.menu.drawn, s.menu.drawnWhy = r, nil
		else s.menu.drawnWhy = tostring(why) end
	end
	local ok, whyW = terminal.addPopover(me, { recipe = vehmenu.menuRecipe, params = { items = rows, report = report },
		x = x, y = y, windowClass = vehmenu.WINDOW_CLASS })
	if not ok then return refused(m, whyW, data) end
	s.opens = (s.opens or 0) + 1
	s.notOpened = nil
	s.menu = { key = me.key, vehicle = entity, group = gid, k = k, at = { x = x, y = y }, items = plainItems(items),
		protectedRead = vehmenu.protectedOf(ctx.gameCtx) ~= nil }
	-- the row's box (its name's button) at the open, nil when not read
	if type(ctx.rowRect) == "function" then
		local okR, r = pcall(ctx.rowRect)
		if okR and type(r) == "table" then s.menu.row = r end
	end
	record({ what = "opened", vehicle = entity, group = gid, k = k, key = me.key, x = x, y = y })
	return true
end

-- Closes the menu (of m, or any), why: the record. true when one was open.
function vehmenu.close(why, m)
	if not vehmenu.current(m) then return false end
	return terminal.close(why)
end

-- The menu of m closes when its row is gone (every live read, model.
-- refreshLive): its group gone or without lines, its list closed, another
-- tab, its vehicle no longer on that line. true when it closed.
function vehmenu.prune(m)
	local c = vehmenu.current(m)
	if not c then return false end
	local g = planMod.group(m.state, c.group)
	local why = nil
	if not g or not model.hasLineRows(g) then why = "groupGone"
	elseif m.tab ~= "lines" then why = "tab"
	elseif not (type(m.openVeh) == "table" and type(m.openVeh[c.group]) == "table" and m.openVeh[c.group][c.k] == true) then
		why = "listClosed"
	elseif not vehmenu.vehicleOf(m, g, c.k, c.vehicle) then why = "vehicleGone" end
	if not why then return false end
	return terminal.close(why)
end

-- A line of the open menu pressed (its button; the e2e's vehmenu item):
-- worked out again now (another job may have started, the vehicle may
-- have left the line), so a line grey now sends nothing, as one that is
-- not shown. Then the menu closes and the line does its work:
--   sell, sendCurrent, sendLast: the command; the game's answer in
--     state.vehMenu.lastSent (ok nil until it came); a refusal in the
--     failures' dialog; the live read and the redraw after it
--   replace: ctx.replaceOne(gid, k, entity) opens the replace dialog for
--     that one vehicle (ui.lua); its 入れ替える replaces (model.replaceOne)
-- ctx: { gameCtx, refresh, replaceOne, buildMod (only handed on to
-- model.refreshLive, which no longer uses it) }.
-- Returns { ran (the line did its work: the command went or the dialog
-- opened), why, key, group, vehicle }.
function vehmenu.pick(m, key, ctx)
	ctx = type(ctx) == "table" and ctx or {}
	local c = vehmenu.current(m)
	if not c then return { ran = false, why = "noMenu", key = key } end
	local gid, k, entity = c.group, c.k, c.vehicle
	local out = { ran = false, key = key, group = gid, vehicle = entity, k = k }
	local items, whyI = vehmenu.items(m, gid, k, entity, vehmenu.protectedOf(ctx.gameCtx))
	local it = nil
	for _, x in ipairs(items or {}) do if x.key == key then it = x end end
	local s = stateOf(m)
	local okN, now = env("now")
	local sent = { item = key, vehicle = entity, group = gid, k = k, at = okN and now or nil,
		seq = (type(s.lastSent) == "table" and s.lastSent.seq or 0) + 1 }
	local function stop(why)
		sent.why = why
		s.lastSent = sent
		record({ what = "notSent", item = key, vehicle = entity, group = gid, why = why })
		out.why = why
		return out
	end
	if not items then
		vehmenu.close("picked", m)
		return stop(whyI)
	end
	-- a send whose group is not the one its line said at the open (the
	-- group chosen or the newest one changed since): nothing sent
	local was = type(c.dests) == "table" and c.dests[key] or nil
	if was ~= nil and not (it and it.shown and type(it.dest) == "table" and it.dest.group == was) then
		vehmenu.close("picked", m)
		return stop("changed")
	end
	if not it or not it.shown then return stop("notShown") end
	if it.disabled then return stop(it.why) end
	-- still on its line (read now: the live read is up to 2 s old)
	local g = planMod.group(m.state, gid)
	local line = g.lines[k]
	sent.line = line
	if not has(onLine(line), entity) then
		vehmenu.close("picked", m)
		return stop("gone")
	end
	vehmenu.close("picked", m)
	-- (its lines lose or get a vehicle by the planner, no change of theirs;
	-- told when it is sent too: a read may come before the answer)
	local function own()
		model.ownVehicles(m, line)
		if sent.to ~= nil then model.ownVehicles(m, sent.to) end
	end
	local function answered(ok, why, failText)
		sent.ok, sent.why = ok == true, why
		own()
		record({ what = "answer", item = key, vehicle = entity, group = gid, line = line, to = sent.to, ok = ok == true,
			why = why })
		pcall(function()
			if ok ~= true then model.say(m, failText, "lines", "fail") end
			-- the list without it (sold), or under its new line, at once
			model.refreshLive(m, ctx.buildMod)
		end)
		if type(ctx.refresh) == "function" then pcall(ctx.refresh) end
	end
	if key == "sell" then
		sent.sent = true
		s.lastSent = sent
		record({ what = "send", item = key, vehicle = entity, group = gid, line = line })
		own()
		local okS, errS = env("sell", entity, function(ok, why)
			answered(ok, why, T("BHP_VMENU_SELL_FAILED", { group = planMod.groupName(g) }))
		end, line)
		if not okS then answered(false, "error:" .. tostring(errS), T("BHP_VMENU_SELL_FAILED", { group = planMod.groupName(g) })) end
		out.ran = true
		return out
	end
	if key == "replace" then
		sent.dialog = true
		s.lastSent = sent
		local okR, opened = false, false
		if type(ctx.replaceOne) == "function" then okR, opened = pcall(ctx.replaceOne, gid, k, entity) end
		sent.sent = okR and opened == true
		if not sent.sent then sent.why = okR and "noDialog" or ("error:" .. tostring(opened)) end
		record({ what = "dialog", item = key, vehicle = entity, group = gid, line = line, opened = sent.sent })
		out.ran = sent.sent
		if not out.ran then out.why = sent.why end
		return out
	end
	-- send: to the destination worked out now (the fewer of a loop both
	-- ways), only to the group the line said at the open
	local dest = it.dest
	local d = planMod.group(m.state, dest.group)
	sent.to, sent.toGroup, sent.toK, sent.counts = dest.line, dest.group, dest.k, plainItems({ it })[1].dest.counts
	sent.sent = true
	s.lastSent = sent
	record({ what = "send", item = key, vehicle = entity, group = gid, line = line, to = dest.line, toGroup = dest.group,
		toK = dest.k })
	local function failText()
		local text = T("BHP_VMENU_SEND_FAILED", { group = planMod.groupName(d) or "?" })
		-- the game's reason when it gives one (base's words)
		local okF, reason = env("failReason", entity, dest.line)
		if okF and type(reason) == "string" and reason ~= "" then
			sent.reason = reason
			text = text .. "\n" .. reason
		end
		return text
	end
	own()
	local okS, errS = env("setLine", entity, dest.line, function(ok, why)
		answered(ok, why, ok ~= true and failText() or nil)
	end, line)
	if not okS then answered(false, "error:" .. tostring(errS), failText()) end
	out.ran = true
	return out
end

-- state.vehMenu's part of this module: open (a menu of m is up), menu
-- (its vehicle, group, k, at, items; nil when none), lastSent, notOpened,
-- closed, opens. Plain values (copies).
function vehmenu.read(m)
	local s = type(m) == "table" and type(m.vehMenu) == "table" and m.vehMenu or {}
	local function copy(t)
		if type(t) ~= "table" then return nil end
		local o = {}
		for key, v in pairs(t) do o[key] = type(v) == "table" and copy(v) or v end
		return o
	end
	return { open = s.menu ~= nil, menu = copy(s.menu), lastSent = copy(s.lastSent), notOpened = copy(s.notOpened),
		closed = copy(s.closed), opens = s.opens }
end

return vehmenu
