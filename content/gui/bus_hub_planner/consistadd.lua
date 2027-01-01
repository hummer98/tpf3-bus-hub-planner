-- Bus Hub Planner: a consist added to the lists from base's vehicle store
-- (spec 11.85). The "+" beside a list opens the store at a depot of the
-- player's; what is bought there is remembered (consiststore.lua), chosen,
-- and sold again at once: base's store has no way to choose without buying.
--
-- The store is base's one window recipe, shared by whoever asks for it, so
-- which one is on the screen is kept here, outside the model (that is
-- replaced when the lines are read again): last, a new table each open.
-- Base's x only calls onClose, and leaves the closing to it; onClose also
-- comes when the store was taken off from outside, and may come twice [計測].
-- So only the first onClose of the store open now closes, and with it the
-- record is over; any other closes nothing, or it would close a store the
-- player or another mod opened since. The store to modify vehicles has a key
-- of its own (KEY), so an onClose of mine that comes when that one took its
-- place closes nothing. The store to replace vehicles has my key: opened
-- over mine it shows my store's content and its purchase does nothing, so it
-- is taken off and asked for again (heard, replay).
--
-- Selling is what must never go wrong: sellBought is the one function that
-- sells, and looks at the vehicle anew before it. It is reached from the
-- store's callback and from the e2e's consistgot only (receive).
--
-- Main thread only, but for step (a count) and heard (a record): no game call.
local consistMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consist.lua"
local consiststore = require "hummer_bus_hub_planner::/gui/bus_hub_planner/consiststore.lua"
local guard = require "hummer_bus_hub_planner::/gui/bus_hub_planner/guard.lua"
local model = require "hummer_bus_hub_planner::/gui/bus_hub_planner/model.lua"
local read = require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_read.lua"
local trace = require "hummer_bus_hub_planner::/gui/bus_hub_planner/trace.lua"

local M = {}

-- the window's steps between closing the store that is open and asking for
-- the next: asked for in the same step, base's window keeps the first one's
-- carrier and filter [計測]
M.WAIT_STEPS = 2
-- base's window key of the store to buy (vehicle_store_window.tl,
-- "buyVehicles" [ソース, 40444 and 40464]). The store to replace vehicles has
-- the same one: opened over mine it takes its window without an onClose of
-- mine, and its purchase button then does nothing (BHP-141) [計測]; that it
-- keeps the buyer's cart is the likely reason [推測]. Nothing tells the two windows apart, only the event does
-- (M.heard).
M.KEY = "replaceVehicle"
-- base's events that open its stores, all heard by the planner (ui.lua)
M.EVENTS = { "replaceVehicles", "modifyVehicles", "buyVehicles" }
-- the vehicles kept for state()
M.KEPT = 20

local function storeRecipe()
	local recipe = (ug_require "::/gui/line_vehicle_mgmt/vehicle_store_window.tl").VehicleStoreWindow
	assert(recipe ~= nil, "base's vehicle store window not found")
	return recipe
end

-- the game's side, replaceable for the unit tests
M.env = {
	fire = function(name, param) (ug_require "::/gui/main/react.lua").fireEvent(nil, name, param) end,
	-- my store goes
	close = function(windows) windows.removeWindow(storeRecipe(), M.KEY) end,
	-- every store goes, before mine is opened: base does the same before each
	-- of its own, and the ones to replace and to modify close all stores in
	-- their onClose, mine too if it were open by then
	clear = function(windows) windows.removeAllWindows(storeRecipe()) end,
	build = function() return require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_build.lua" end,
	-- the model of the planner open now and its refresh; nil: none is open
	-- (ui.lua sets it)
	planner = function() return nil end,
	-- a day in game ms with the calendar stopped (millisPerDay is 0 then)
	usualDay = function()
		local ok, y = pcall(function() return api.util.getDefaultYearDuration() end)
		return ok and type(y) == "number" and y > 0 and y / 365 or nil
	end,
}

-- the last store asked for: { kind, depot, windows, steps, phase: "waiting"
-- (for its steps), "open", "closed", "dropped" (given up while it waited),
-- "failed", why }; nil before the first
local last = nil
-- base's replace store that came over mine, to be asked for again: { param
-- (the event's own), windows, off (the stores are taken off), steps (since),
-- phase: "waiting", "sent", "dropped", "failed", why }; nil before the first
local replay = nil
local replayed = 0
local got, sold, kept = {}, {}, {}

function M._reset()
	last = nil
	replay, replayed = nil, 0
	got, sold, kept = {}, {}, {}
end

local function note(list, item)
	list[#list + 1] = item
	if #list > M.KEPT then table.remove(list, 1) end
end

local function noteStore(w)
	pcall(trace.add, "consist.store", { phase = w.phase, kind = w.kind, depot = w.depot, why = w.why }, { level = "info" })
end

local function noteReplay(phase, why)
	replay.phase, replay.why = phase, why
	-- (the param is held no longer than needed)
	if phase ~= "waiting" then replay.param = nil end
	pcall(trace.add, "consist.store", { replay = phase, why = why }, { level = "info" })
end

local function replayWaits()
	return replay ~= nil and replay.phase == "waiting"
end

-- Takes stores off with fn (env.close, env.clear) and ends w's record, w
-- being the one open; false when it failed: the record stays, so the x of a
-- store still there closes it. An onClose that comes from inside the closing
-- does nothing (closing).
local function takeOff(w, windows, fn, why)
	w.closing = true
	local ok = guard.call("consist store close", function() fn(windows()) end)
	w.closing = nil
	if ok then w.phase, w.why = "closed", why end
	return ok
end

-- Closes my store when it is open, or gives up the one waiting.
local function closeMine(why)
	local w = last
	if not w then return end
	if w.phase == "waiting" then
		w.phase, w.why = "dropped", why
		noteStore(w)
	elseif w.phase == "open" and not w.closing then
		takeOff(w, w.windows, M.env.close, why)
		noteStore(w)
	end
end

-- The planner goes: my store too, and the replace store to be asked for
-- again is not (no step counts for it any more).
function M.close(why)
	if replayWaits() then
		-- one that came over another waited for, not taken off yet: it may
		-- show the other's content, and my store's record is over already
		if not replay.off and not (last and last.phase == "open") then
			takeOff({}, replay.windows, M.env.clear, why)
		end
		noteReplay("dropped", why)
	end
	closeMine(why)
end

------------------------------------------------------------------------
-- the vehicles bought
------------------------------------------------------------------------

-- Why a vehicle is not the player's own, just bought and still in its depot;
-- nil when it is. What could not be read is a reason too.
local function notJustBought(v)
	local okP, player = pcall(read.player)
	if not okP or type(player) ~= "number" or v.player ~= player then return "owner" end
	if type(v.line) ~= "number" or v.line >= 0 then return "line" end
	if v.inDepot ~= true then return "notindepot" end
	local now, day = read.gameTime()
	if day == 0 then day = M.env.usualDay() end
	if type(now) ~= "number" or type(day) ~= "number" or type(v.oldest) ~= "number" or type(v.purchase) ~= "number" then
		return "notime"
	end
	if math.abs(now - v.oldest) > day or math.abs(now - v.purchase) > day then return "old" end
	return nil
end

-- Sells a vehicle bought to be remembered, when it is one (notJustBought):
-- the vehicle is read here, not taken from the caller. done(ok, why, value)
-- once; value: what it brings. It is not read after the sale (the game
-- raises for one that is gone).
local function sellBought(vehicle, done)
	local answered = false
	local value = nil
	local function finish(ok, why)
		if answered then return end
		answered = true
		done(ok, why, value)
	end
	local ran = guard.call("consist sell", function()
		local v = read.boughtVehicle(vehicle)
		local why = notJustBought(v)
		if why then
			read.log("consistadd:" .. why, "a vehicle from the store was not sold: " .. why, "warn",
				{ what = "selling a vehicle bought for the consist list", vehicle = vehicle, got = why, line = v.line,
					player = v.player, inDepot = v.inDepot, purchase = v.purchase, oldest = v.oldest })
			return finish(false, why)
		end
		value = v.value
		M.env.build().sellVehicle(vehicle, function(ok, reason) finish(ok == true, reason) end)
	end)
	if not ran then finish(false, "error") end
end

-- Why the consist of a vehicle is not one for the kind's list: "unread" (and
-- what), else "kind" (a tram always: theirs are put together in a window of
-- their own), "freight", "offroad"; nil when it is one.
local function notForList(v, kind)
	if v.err or not consistMod.key(v.models) then return "unread", v.err or "its models" end
	if v.kind == nil then return "unread", "its carrier" end
	for _, id in ipairs(v.models) do
		if read.modelInfo(id).capacity == nil then return "unread", "model " .. tostring(id) end
	end
	if v.kind ~= kind or kind == "tram" then return "kind" end
	if not consistMod.passenger(v.models, read.modelInfo) then return "freight" end
	if not consistMod.onRoad(v.models, read.modelInfo) then return "offroad" end
	return nil
end

local TEXT_ORDER = { "BHP_CONSIST_ADD_WRONG", "BHP_CONSIST_ADD_FAILED", "BHP_CONSIST_ADD_UNREAD",
	"BHP_CONSIST_ADD_UNSOLD" }

-- What a bought vehicle is for the kind's list (nil: its own kind's): the
-- vehicle as read, the entry to keep, or why none and what was not read.
local function look(id, kind)
	local v = read.boughtVehicle(id)
	local why, what = notForList(v, kind or v.kind)
	if why then return v, nil, why, what end
	local entry
	entry, what = consiststore.entryOf(v)
	return v, entry, not entry and "unread" or nil, what
end

-- The vehicles bought for the kind's list (nil: each its own kind's): every
-- one that can be listed is remembered, the last is chosen in the planner
-- open now, and each is sold but those that could not be read. by: "store" or
-- "consistgot". Returns the items, each { vehicle, kind, key, models, listed,
-- sold, why, value }; sold is filled when the game answered. An error on the
-- way stops neither the sale nor the next vehicle: it is told, with one warn.
-- One while the vehicle is looked at counts as not read.
local function receive(vehicles, kind, by)
	local items, texts, waiting = {}, {}, 1
	local function answered()
		waiting = waiting - 1
		if waiting > 0 then return end
		-- told once all are answered, on the planner open by then
		local lines = {}
		for _, k in ipairs(TEXT_ORDER) do
			if texts[k] then lines[#lines + 1] = model.T(k) end
		end
		local m, refresh = M.env.planner()
		if not m then return end
		if #lines > 0 then model.tellAside(m, table.concat(lines, "\n")) end
		if refresh and (#lines > 0 or #items > 0) then refresh() end
	end
	-- (pcall and a warn with the ids, not guard.call: that would be a second
	-- line for the same failure)
	local function attempt(what, fn)
		local ok, err = pcall(fn)
		if ok then return true end
		texts.BHP_CONSIST_ADD_FAILED = true
		read.log("consistadd:error", what .. " failed: " .. tostring(err), "warn",
			{ what = what, vehicles = table.concat(vehicles, ","), got = tostring(err) })
		return false
	end
	local m, store, newest = nil, nil, nil
	attempt("asking for the planner open", function()
		m = M.env.planner()
		store = m and m.added or nil
	end)
	for _, id in ipairs(vehicles) do
		local ok, v, entry, why, what = pcall(look, id, kind)
		if not ok then v, entry, why, what = { models = {} }, nil, "unread", v end
		local it = { vehicle = id, kind = v.kind, key = consistMod.key(v.models), models = v.models, by = by, listed = entry ~= nil,
			why = why }
		items[#items + 1] = it
		if entry then
			it.listed = attempt("remembering a bought consist", function() store = consiststore.add(entry, store) end)
			if it.listed then
				newest = it
				note(got, it)
			end
		elseif why == "unread" then
			texts.BHP_CONSIST_ADD_UNREAD = true
			read.log("consistadd:unread", "a vehicle from the store was not read, left in its depot: " .. tostring(what), "warn",
				{ what = "reading a vehicle bought for the consist list", vehicle = id, got = tostring(what) })
		else
			texts.BHP_CONSIST_ADD_WRONG = true
		end
	end
	if m and newest then
		attempt("listing a bought consist", function() model.consistsAdded(m, store, newest.kind, newest.key) end)
	end
	for _, it in ipairs(items) do
		local function record()
			pcall(trace.add, "consist.add", { by = by, vehicle = it.vehicle, kind = it.kind, models = it.models, listed = it.listed,
				sold = it.sold, value = it.value, why = it.why }, { level = "info" })
		end
		if it.why == "unread" then
			it.sold = false
			note(kept, it)
			record()
		else
			waiting = waiting + 1
			sellBought(it.vehicle, function(ok, why, value)
				it.sold, it.value = ok, value
				if ok then
					note(sold, it)
				else
					it.why = why or "refused"
					texts.BHP_CONSIST_ADD_UNSOLD = true
					note(kept, it)
				end
				record()
				answered()
			end)
		end
	end
	answered()
	return items
end

-- The test command's way in (consistgot): one vehicle, as the store hands it.
function M.got(vehicle)
	return receive({ vehicle }, nil, "consistgot")[1]
end

-- the vehicles' ids in what the store hands over ({ { vehicle, revision }, ... })
local function vehiclesIn(changes)
	local out = {}
	pcall(function()
		for _, change in ipairs(changes) do
			local v = nil
			pcall(function() v = change[1] end)
			if type(v) == "number" and v >= 0 then out[#out + 1] = v end
		end
	end)
	return out
end

------------------------------------------------------------------------
-- the store
------------------------------------------------------------------------

-- The "+" of the kind's list: closes the store that is open, whoever opened
-- it, and asks for mine WAIT_STEPS steps later. x, y: the hub, whose nearest
-- depot is taken; gameCtx: the planner's. Returns whether it will open, and
-- why not ("nodepot", "error").
function M.open(kind, x, y, gameCtx)
	local depot = nil
	local ok = guard.call("consist store depot", function() depot = read.nearestDepots(x, y)[kind] end)
	if not ok then return false, "error" end
	if not depot then return false, "nodepot" end
	local w = { kind = kind, depot = depot, steps = 0, phase = "waiting",
		windows = function() return gameCtx.windowContainer:get():getApi() end }
	if replayWaits() then noteReplay("dropped", "plus") end
	-- not closed: not opened either, it would keep the other's filter
	local before = last and (last.phase == "open" or last.phase == "waiting") and last or {}
	if not takeOff(before, w.windows, M.env.clear, "again") then return false, "error" end
	last = w
	return true
end

-- One of base's events that open a store (M.EVENTS), mine among them. Only
-- recorded: base may hear it before or after this. A replace store over mine
-- is taken off at the next step and asked for again WAIT_STEPS later; any
-- store the player asks for while mine waits is the one wanted, mine is given
-- up. My own events find nothing to do: fire sets the phase before it sends.
function M.heard(name, param)
	local w = last
	local mine = w ~= nil and w.phase == "open"
	if name == "replaceVehicles" and (mine or replayWaits()) then
		if replayWaits() then noteReplay("dropped", name) end
		replay = { param = param, windows = w.windows, steps = 0, off = false }
		return noteReplay("waiting")
	end
	if replayWaits() then
		noteReplay("dropped", name)
		-- the replace store had taken my window: no onClose of mine tells
		if mine then
			w.phase, w.why = "closed", "replaced"
			noteStore(w)
		end
	elseif w and w.phase == "waiting" then
		w.phase, w.why = "dropped", name
		noteStore(w)
	end
end

-- One step of the planner's window counted. true when fire is due: once for
-- a store to open, once more to take off the ones a replay needs gone.
function M.step()
	if replayWaits() then
		if not replay.off then return true end
		if replay.steps >= M.WAIT_STEPS then return false end
		replay.steps = replay.steps + 1
		return replay.steps == M.WAIT_STEPS
	end
	local w = last
	if not w or w.phase ~= "waiting" or w.steps >= M.WAIT_STEPS then return false end
	w.steps = w.steps + 1
	return w.steps == M.WAIT_STEPS
end

-- The replace store that came over mine: every store off first, then its own
-- event again. One that fails is given up: tried at every step it would be
-- an error a frame.
local function fireReplay()
	if not replay.off then
		local w = last and last.phase == "open" and last or {}
		if not takeOff(w, replay.windows, M.env.clear, "replaced") then return noteReplay("failed", "error") end
		if w == last then noteStore(w) end
		replay.off = true
		return
	end
	if replay.steps < M.WAIT_STEPS then return end
	local param = replay.param
	-- (over before it is sent: heard must not take it for another)
	replay.phase = "sent"
	if not guard.call("consist store replay", function() M.env.fire("replaceVehicles", param) end) then
		return noteReplay("failed", "error")
	end
	replayed = replayed + 1
	noteReplay("sent")
end

-- Asks base for the store.
function M.fire()
	if replayWaits() then return fireReplay() end
	local w = last
	if not w or w.phase ~= "waiting" or w.steps < M.WAIT_STEPS then return end
	-- (pulled down while it waited)
	if not read.isDepot(w.depot) then
		w.phase, w.why = "dropped", "nodepot"
		return noteStore(w)
	end
	local ok = guard.call("consist store open", function()
		local param = M.env.build().consistStoreParam(w.kind, w.depot)
		param.onClose = guard.wrap("consist store onClose", function()
			if last ~= w or w.phase ~= "open" or w.closing then return end
			takeOff(w, w.windows, M.env.close, "onClose")
			noteStore(w)
		end)
		-- (it also comes late: after the store is closed, after another is
		-- opened, once for each vehicle of the cart)
		param.buyCallback = guard.wrap("consist store bought", function(changes)
			local list = vehiclesIn(changes)
			if #list == 0 then
				read.log("consistadd:novehicle", "the store told of a purchase without a vehicle", "warn",
					{ what = "base's store's buyCallback", kind = w.kind, depot = w.depot })
				return
			end
			guard.call("consist receive", function() receive(list, w.kind, "store") end)
			if last == w then closeMine("bought") end
		end)
		w.phase = "open"
		M.env.fire("buyVehicles", param)
	end)
	if not ok then w.phase = "failed" end
	noteStore(w)
end

-- For the e2e's state: plain data.
function M.state()
	local function copy(list)
		local out = {}
		for i, it in ipairs(list) do
			out[i] = { vehicle = it.vehicle, kind = it.kind, key = it.key, by = it.by, listed = it.listed, value = it.value, why = it.why }
		end
		return out
	end
	local w = last or {}
	return { open = w.phase == "open", phase = w.phase, why = w.why, kind = w.kind, depot = w.depot,
		replay = replay and { phase = replay.phase, why = replay.why, sent = replayed } or nil, got = copy(got),
		sold = copy(sold), kept = copy(kept) }
end

return M
