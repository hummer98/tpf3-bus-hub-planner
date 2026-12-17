-- Bus Hub Planner: the occupancy record's round (spec 11.40 1, 2;
-- D-20261211-05 追記 3 "A": every bus and tram line, the window open or
-- not; 追記 4: a few vehicles a frame within a budget, a rest between two
-- rounds).
--
-- Each frame of the GUI script (guiUpdate) reads vehicles one at a time
-- until BUDGET_US is spent: a vehicle whose last departure (dep: the
-- lineStopDepartures time at the stop it came from, game_read's
-- occVehicle; not lastLineStopDeparture, BHP-84) changed since its last
-- read and that is moving now (state 1) has passed the leg
-- it is on (stopIndex - 1 -> stopIndex) once since: its occupancy
-- (floor(100 * people / seats)) goes to that leg's record and the people
-- waiting at the stop it heads for to that stop's (occlog.addPass). One
-- found at a stop with its departure changed has passed it unseen: counted
-- as skipped, not recorded. The departures since the last read beyond one
-- are skipped too. As the spike counted [計測 E-20261211-bhp-occ1: speed 4
-- and 16, 9 to 450 vehicles, skipped 0; its sweep.lua].
--
-- The list of lines and their vehicles is read again every
-- LIST_EVERY_S_PROVISIONAL, a line a unit, between two rounds only. When
-- every vehicle was read, the next round waits until REST_S_PROVISIONAL
-- after the last one started: the spike read without a rest and one
-- frame's work in most 10 s windows reached 3-10 ms whatever the number
-- of vehicles [計測, same], as if one read in a long while is slow; fewer
-- reads, fewer of those [推測].
--
-- What is kept here is this Lua state's only: the records themselves are
-- an occlog state (S.st), read from and written to the save data by the
-- GUI script (bhp_residents.script.lua, spec 11.40 S9), never here.
--
-- Pure Lua: the game's reads come in env (occrec.gameEnv in the GUI
-- script; the unit tests' own), so the round can be run with a made-up
-- clock and made-up vehicles.
local occlog = require "hummer_bus_hub_planner::/gui/bus_hub_planner/occlog.lua"

local occrec = {}

-- the work of one frame, µs: the spike's budget [計測 E-20261211-bhp-occ1:
-- one frame's work p95 0.34-0.39 ms with it, 7 to 350 lines]
occrec.BUDGET_US = 300
-- 【仮】 a round starts no sooner than this (s, real time) after the
-- one before started (spec 11.40 補った点)
occrec.REST_S_PROVISIONAL = 1.0
-- 【仮】 the list of lines and vehicles is read again this often (s),
-- between two rounds (spec 11.40 補った点 "消えた路線")
occrec.LIST_EVERY_S_PROVISIONAL = 10
-- the stats' window (s, real time; the occ read's work and int, as the
-- spike's 10 s windows)
occrec.WINDOW_S = 10
-- 【仮】 a window whose skipped passes are more than this share of what
-- was seen gives one warn (the plan's 5.4)
occrec.SKIPPED_WARN_PROVISIONAL = 0.05
-- a frame's work over this (µs) is counted (occ's over2ms: kept, no limit)
occrec.OVER_US = 2000
-- TRANSPORT_VEHICLE.state: 1 moving, 2 at a stop [計測 E-20261211-bhp-wait1]
occrec.STATE_MOVING = 1
-- units in one frame at most, whatever the clock says, and the units after
-- which a frame stops when the clock has not moved at all since its start
-- (a clock too coarse or stuck), as the spike's
occrec.MAX_UNITS = 20000
occrec.STALL_UNITS = 64
-- the carriers recorded (env.vehicle's carrier): buses (and the road's
-- other vehicles, which have no seats: noSeat) and trams. Another carrier
-- takes its line out of the round until the list is read again.
occrec.CARRIERS = { road = true, tram = true }

local function finite(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function list(v)
	if type(v) == "table" then return v end
	return {}
end

------------------------------------------------------------------------
-- the window's numbers
------------------------------------------------------------------------

-- the q-th quantile (0 < q <= 1) by the nearest rank, nil for none
function occrec.quantile(l, q)
	local v = {}
	for _, x in ipairs(type(l) == "table" and l or {}) do
		if finite(x) then v[#v + 1] = x end
	end
	if #v == 0 then return nil end
	table.sort(v)
	local rank = math.ceil(q * #v)
	if rank < 1 then rank = 1 end
	return v[rank]
end

local function maxOf(l)
	local m = nil
	for _, x in ipairs(l) do
		if finite(x) and (m == nil or x > m) then m = x end
	end
	return m
end

local function newWindow(t)
	return { start = t, frames = 0, work = {}, int = {}, busy = {}, over = 0, passes = 0, skipped = 0, sweeps = 0,
		sweepUs = 0 }
end

-- A window's summary (µs; the occ read's work).
function occrec.summary(w)
	if type(w) ~= "table" then return nil end
	return {
		frames = w.frames,
		p50 = occrec.quantile(w.work, 0.5), p95 = occrec.quantile(w.work, 0.95), max = maxOf(w.work),
		int = { p50 = occrec.quantile(w.int, 0.5), p95 = occrec.quantile(w.int, 0.95), max = maxOf(w.int) },
		busy = { frames = #w.busy, p50 = occrec.quantile(w.busy, 0.5), p95 = occrec.quantile(w.busy, 0.95) },
		over2ms = w.over, over2msWindow = w.over > 0,
		passes = w.passes, skipped = w.skipped,
		sweepS = w.sweeps > 0 and (w.sweepUs / w.sweeps) / 1e6 or nil,
	}
end

------------------------------------------------------------------------
-- the state
------------------------------------------------------------------------

-- A new round over st (an occlog state: the records it adds to).
function occrec.new(st)
	return {
		st = st or occlog.newState(),
		list = nil, -- { [i] = { line, key, stops, n, vehicles } } of the last list read
		byLine = {}, -- line id -> its entry in list
		veh = {}, -- { { line entry, vehicle } } of a round
		build = nil, -- the list being read: { lines (ids), i, out, ok }
		listAt = nil, -- µs the last list was done
		cursor = 1, roundStart = nil, lastRoundAt = nil,
		prev = {}, -- vehicle -> { dep, line, stopIndex, epoch } of its last read
		epoch = {}, -- line key -> a number bumped when its record was turned or taken again
		skipLine = {}, -- line id -> true: not a bus or tram line until the list is read again
		paused = false,
		win = nil, last = nil, -- the window going on and the last one done (occrec.summary)
		lastFrameAt = nil,
		lastPass = {}, -- line key -> the last pass counted on it (occ's lastPass)
		warned = {},
		counts = { passes = 0, skipped = 0, noSeat = 0, notRunning = 0, capped = 0, rotations = 0, removed = 0,
			resets = { n = 0, last = nil }, failures = {}, rounds = 0, lists = 0, noClock = 0 },
	}
end

local function fail(S, where)
	S.counts.failures[where] = (S.counts.failures[where] or 0) + 1
end

-- one warn or info of a kind for this Lua state (env.log: the GUI
-- script's read.log, once a key there too)
local function log(S, env, kind, msg, level, data)
	if S.warned[kind] then return end
	S.warned[kind] = true
	if env.log then pcall(env.log, "occ:" .. kind, msg, level or "warn", data) end
end

-- Stops or starts the round (occpause, the e2e's). Started again, every
-- vehicle is one seen for the first time: the departures while it was
-- stopped are not counted (spec 11.40 補った点).
function occrec.setPaused(S, on)
	on = on == true
	if S.paused == on then return false end
	S.paused = on
	if not on then S.prev = {} end
	return true
end

------------------------------------------------------------------------
-- the list
------------------------------------------------------------------------

-- The list is read a unit at a time (the review of S5-S8: its end done
-- in one unit was 1.4 ms for 350 lines): the player's lines; then a line
-- a unit (its LINE's stops, its vehicles, and its record against them:
-- a line whose stops turned keeps its record turned, one whose stops
-- changed starts again, D-20261211-05 追記 5; either way its vehicles
-- are seen anew); then, the list read and not empty, a record a unit of a
-- line not in it, which goes when its LINE is not read either (a fake
-- line's, occfill, stays). Nothing goes on a list not read or empty.
-- The new list is taken (S.veh) only when all of it is done.
--
-- Between a line's stops changing and the next list (10 s at most and a
-- round), its vehicles' passes go to the legs of its old order: a record
-- taken again drops them; one only turned keeps them turned, a few
-- passes on the wrong legs until they go past KEEP [推測: rare, the
-- review of S5-S8].
local function adoptLine(S, env, e)
	local rec = occlog.get(S.st, e.key)
	if not rec then return end
	local nrec, how = occlog.adopt(rec, e.stops)
	if how ~= "rotated" and how ~= "reset" then return end
	occlog.set(S.st, e.key, nrec)
	S.epoch[e.key] = (S.epoch[e.key] or 0) + 1
	S.lastPass[e.key] = nil
	if how == "rotated" then
		S.counts.rotations = S.counts.rotations + 1
	else
		S.counts.resets.n = S.counts.resets.n + 1
		S.counts.resets.last = e.line
	end
	if env.log then
		pcall(env.log, "occ:" .. how .. ":" .. e.key, "a line's record " .. (how == "rotated" and "turned" or "taken again"),
			"info", { line = e.line, from = #rec.stops, to = #nrec.stops })
	end
end

local function finishList(S, now)
	local b = S.build
	S.build = nil
	S.list, S.byLine, S.veh, S.skipLine = b.out, {}, b.veh, {}
	for _, e in ipairs(S.list) do S.byLine[e.line] = e end
	S.listAt = now
	S.cursor, S.roundStart = 1, nil
	S.counts.lists = S.counts.lists + 1
end

-- the records of lines not in the list, to ask about one a unit
local function startCheck(S, b)
	b.check, b.j = {}, 1
	if not b.ok or #b.lines == 0 then return end
	for key in pairs(S.st.lines) do
		if occlog.lineId(key) and not b.listed[key] then b.check[#b.check + 1] = key end
	end
end

local function listUnit(S, env, now)
	local b = S.build
	if b.lines == nil then
		local ok, lines = pcall(env.lines)
		b.lines = {}
		if not ok or type(lines) ~= "table" then
			-- not read: nothing is taken out (spec 11.40 補った点 "消えた路線")
			fail(S, "lines")
			b.ok = false
			log(S, env, "lines", "the player's lines not read: " .. tostring(lines), "warn",
				{ what = "reading the player's lines for the occupancy record", got = tostring(lines) })
		else
			for _, l in ipairs(lines) do
				if finite(l) then b.lines[#b.lines + 1] = l end
			end
			b.ok = true
			if #b.lines == 0 then fail(S, "lines empty") end
		end
		if #b.lines == 0 then
			startCheck(S, b)
			finishList(S, now)
		end
		return
	end
	if b.check then
		local key = b.check[b.j]
		if key then
			local okI, info = pcall(env.lineInfo, occlog.lineId(key))
			if okI and info == nil then
				occlog.remove(S.st, key)
				S.lastPass[key] = nil
				S.counts.removed = S.counts.removed + 1
			end
			b.j = b.j + 1
		end
		if b.j > #b.check then finishList(S, now) end
		return
	end
	local line = b.lines[b.i]
	local key = occlog.lineKey(line)
	if key then b.listed[key] = true end
	local okI, info = pcall(env.lineInfo, line)
	if not okI or type(info) ~= "table" then
		fail(S, "line")
	else
		local stops = occlog.stopList(info.stops)
		local okV, vs = pcall(env.lineVehicles, line)
		if not okV or type(vs) ~= "table" then fail(S, "vehicles") end
		if stops and key then
			local e = { line = line, key = key, stops = stops, n = #stops, vehicles = {} }
			for _, v in ipairs(okV and list(vs) or {}) do
				if finite(v) then
					e.vehicles[#e.vehicles + 1] = v
					b.veh[#b.veh + 1] = { e = e, v = v }
				end
			end
			b.out[#b.out + 1] = e
			adoptLine(S, env, e)
		end
	end
	b.i = b.i + 1
	if b.i > #b.lines then
		startCheck(S, b)
		if #b.check == 0 then finishList(S, now) end
	end
end

------------------------------------------------------------------------
-- one vehicle
------------------------------------------------------------------------

-- A new line's record when there is room (spec 11.40 補った点 "大きさの
-- 上限": past the cap no new line, the lines kept go on).
local function recordOf(S, env, e)
	local rec = occlog.get(S.st, e.key)
	if rec then return rec end
	-- (estimateBytes: no text made in a frame, the review of S5-S8)
	local est = occlog.estimateBytes(S.st)
	if est + occlog.fullLineBytes(e.n) > occlog.MAX_BYTES_PROVISIONAL then
		S.counts.capped = S.counts.capped + 1
		if not S.warned.cap then
			log(S, env, "cap", "the occupancy record is full: no new line taken in", "warn",
				{ what = "taking a new line into the occupancy record", got = est, line = e.line })
		end
		return nil
	end
	rec = occlog.newRec(e.stops)
	occlog.set(S.st, e.key, rec)
	return rec
end

-- What one read of a vehicle says against its read before: the
-- departures since (how far stopIndex went on, a whole round when it is
-- back where it was), and whether the leg it is on now was counted.
local function detect(prev, cur, n)
	local adv = (cur.stopIndex - prev.stopIndex) % n
	if adv == 0 then adv = n end
	if cur.state == occrec.STATE_MOVING then return adv - 1, true end
	return adv, false
end

-- One vehicle. Returns true when it was the last of a round.
local function readUnit(S, env, now)
	local u = S.veh[S.cursor]
	if S.cursor == 1 then S.roundStart = now end
	local e, v = u.e, u.v
	if not S.skipLine[e.line] then
		local okR, cur = pcall(env.vehicle, v)
		if not okR or type(cur) ~= "table" or not finite(cur.stopIndex) then
			fail(S, "vehicle")
		elseif not finite(cur.dep) then
			-- its last departure not read (lineStopDepartures missing, not a
			-- list, or no slot at stopIndex: game_read's lastDeparture):
			-- counted apart, and said once, since with it no pass is ever
			-- counted and the field stays "まだ 1 周していません" (the review
			-- of BHP-84)
			fail(S, "departures")
			log(S, env, "departures", "occupancy record: a vehicle's last departure not read", "warn",
				{ what = "reading lineStopDepartures at stopIndex", line = e.line, vehicle = v, stopIndex = cur.stopIndex,
					got = tostring(cur.dep) })
		elseif cur.carrier ~= nil and not occrec.CARRIERS[cur.carrier] then
			-- a train's, a ship's or a plane's line: out until the next list
			S.skipLine[e.line] = true
			S.counts.notRunning = S.counts.notRunning + 1
		else
			local prev = S.prev[v]
			local epoch = S.epoch[e.key] or 0
			local seen = { dep = cur.dep, line = e.line, stopIndex = cur.stopIndex, epoch = epoch }
			if cur.stopIndex < 0 or cur.stopIndex >= e.n or cur.stopIndex % 1 ~= 0 then
				-- a stop the list does not have (the line changed since the
				-- list was read): seen anew at the next read
				S.prev[v] = nil
				fail(S, "stopIndex")
			elseif not prev or prev.line ~= e.line or prev.epoch ~= epoch or prev.dep == cur.dep
				or cur.dep <= 0 or cur.dep < prev.dep then
				-- first seen, moved to another line, its line's record turned
				-- or taken again, or no departure since: nothing to count.
				-- A departure time of 0 or one gone back is no departure: the
				-- line written back (makeLineUpdateCmd, the same stops too)
				-- sets every lineStopDepartures to 0 [計測: TF3 notes/routing
				-- 188], which would read as a departure from where it is
				S.prev[v] = seen
			else
				S.prev[v] = seen
				local missed, onLeg = detect(prev, cur, e.n)
				S.counts.skipped = S.counts.skipped + missed
				if S.win then S.win.skipped = S.win.skipped + missed end
				if onLeg then
					local from = (cur.stopIndex - 1) % e.n -- 0-based
					local cap = cur.cap
					-- (the people read only for a vehicle with seats: a
					-- truck's line is a road line too and stays in the
					-- round, its passes noSeat)
					local okP, pax = false, nil
					if finite(cap) and cap > 0 then okP, pax = pcall(env.pax, v) end
					if not finite(cap) or cap <= 0 then
						S.counts.noSeat = S.counts.noSeat + 1
					elseif not okP or not finite(pax) then
						fail(S, "pax")
					else
						local rec = recordOf(S, env, e)
						if rec then
							local okW, wait = pcall(env.waiting, e.line, cur.stopIndex)
							if not okW or not finite(wait) then
								fail(S, "waiting")
								wait = nil
							end
							local pct = math.floor(100 * math.max(0, pax) / cap)
							if pct > occlog.FULL then pct = occlog.FULL end
							occlog.addPass(rec, from + 1, pct, wait)
							occlog.touch(S.st, e.key)
							S.counts.passes = S.counts.passes + 1
							if S.win then S.win.passes = S.win.passes + 1 end
							local okT, gt = pcall(env.gameTime or function() return nil end)
							S.lastPass[e.key] = { vehicle = v, leg = from + 1, dep = cur.dep, stopIndex = cur.stopIndex,
								pax = pax, cap = cap, pct = pct, waitStop = e.stops[cur.stopIndex + 1], wait = wait,
								gameTime = okT and gt or nil }
						end
					end
				end
			end
		end
	end
	S.cursor = S.cursor + 1
	if S.cursor > #S.veh then
		local okT, t = pcall(env.now or function() return nil end)
		if okT and finite(t) and finite(S.roundStart) and S.win then
			S.win.sweeps = S.win.sweeps + 1
			S.win.sweepUs = S.win.sweepUs + (t - S.roundStart)
		end
		S.lastRoundAt = S.roundStart
		S.cursor, S.roundStart = 1, nil
		S.counts.rounds = S.counts.rounds + 1
		return true
	end
	return false
end

-- Whether the list is to be read again now (between two rounds only: read
-- in the middle of one, a round longer than the list's time would start
-- over and never reach its last vehicles).
local function stale(S, t)
	if S.list == nil then return true end
	if S.cursor ~= 1 or S.roundStart ~= nil then return false end
	return finite(t) and finite(S.listAt) and t - S.listAt >= occrec.LIST_EVERY_S_PROVISIONAL * 1e6
end

-- Whether the next round must wait (REST: since the last one started).
local function resting(S, t)
	if not finite(S.lastRoundAt) then return false end
	if not finite(t) then return false end
	return t - S.lastRoundAt < occrec.REST_S_PROVISIONAL * 1e6
end

------------------------------------------------------------------------
-- the frame
------------------------------------------------------------------------

local function closeWindow(S, env, t)
	local w = S.win
	if not w then return end
	S.last = occrec.summary(w)
	S.last.at = t
	local seen = w.passes + w.skipped
	if seen > 0 and w.skipped / seen > occrec.SKIPPED_WARN_PROVISIONAL then
		log(S, env, "skipped", "more passes skipped than counted in a window", "warn",
			{ passes = w.passes, skipped = w.skipped, sweepS = S.last.sweepS })
	end
end

-- One frame (guiUpdate). Returns the units done. With no clock, one unit
-- a frame (and no rest: it cannot be told).
function occrec.frame(S, env)
	local function now()
		if not env.now then return nil end
		local ok, t = pcall(env.now)
		return ok and t or nil
	end
	local t0 = now()
	if not finite(t0) then
		t0 = nil
		S.counts.noClock = S.counts.noClock + 1
		log(S, env, "clock", "no clock: one vehicle a frame", "warn", { what = "reading the clock for the occupancy record" })
	end
	-- the window: a new one each WINDOW_S
	if t0 and (not S.win or not finite(S.win.start) or t0 - S.win.start >= occrec.WINDOW_S * 1e6) then
		closeWindow(S, env, t0)
		S.win = newWindow(t0)
	elseif not S.win then
		S.win = newWindow(nil)
	end
	local w = S.win
	w.frames = w.frames + 1
	if t0 and finite(S.lastFrameAt) then w.int[#w.int + 1] = t0 - S.lastFrameAt end
	S.lastFrameAt = t0
	if S.paused then return 0 end
	local deadline = t0 and t0 + occrec.BUDGET_US or nil
	local n = 0
	while n < occrec.MAX_UNITS do
		local t = t0
		if n > 0 then
			if not t0 then break end
			t = now()
			if not finite(t) or t >= deadline then break end
			if n >= occrec.STALL_UNITS and t == t0 then break end
		end
		local done = false
		if S.build then
			listUnit(S, env, t)
		elseif stale(S, t) then
			S.build = { lines = nil, i = 1, out = {}, veh = {}, listed = {}, ok = false }
			listUnit(S, env, t)
		elseif #S.veh > 0 then
			if S.cursor == 1 and resting(S, t) then break end
			-- once round the vehicles, the frame is over
			done = readUnit(S, env, t)
		else
			break
		end
		n = n + 1
		if done then break end
	end
	if t0 then
		local t1 = now()
		if finite(t1) then
			local work = t1 - t0
			w.work[#w.work + 1] = work
			if n > 0 then w.busy[#w.busy + 1] = work end
			if work > occrec.OVER_US then w.over = w.over + 1 end
		end
	end
	return n
end

-- The numbers of the round as the e2e's occ reads them (spec 11.40 4.1).
function occrec.view(S)
	local c = S.counts
	local failures = {}
	for k, v in pairs(c.failures) do failures[k] = v end
	return {
		paused = S.paused, lines = occlog.count(S.st), vehicles = #S.veh, listed = S.list and #S.list or 0,
		passes = c.passes, skipped = c.skipped, noSeat = c.noSeat, notRunning = c.notRunning, capped = c.capped,
		rotations = c.rotations, removed = c.removed, resets = { n = c.resets.n, last = c.resets.last },
		failures = failures, rounds = c.rounds, lists = c.lists, noClock = c.noClock,
		work = S.last, budgetUs = occrec.BUDGET_US, restS = occrec.REST_S_PROVISIONAL, lastSweepAt = S.lastRoundAt,
	}
end

return occrec
