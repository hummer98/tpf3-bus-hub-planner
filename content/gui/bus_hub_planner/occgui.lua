-- Bus Hub Planner: the GUI script's side of the occupancy record (spec
-- 11.40 1, 2; D-20261211-05 追記 3 "A": every bus and tram line, the
-- window open or not). Called on every frame by guiUpdate
-- (content/bhp_residents.script.lua); not in the map editor.
--
-- A frame: the game's time (to tell a load: the time went back, or on by a
-- day or more), then one round's frame (occrec.frame, the budget), then,
-- when the record changed, a write at most every WRITE_EVERY_S_PROVISIONAL
-- (real time). The save data is read and written through occlog only
-- (occlog.load, readMeta, store: the condition aom-master set, spec 11.40
-- 10); nothing here names the key.
--
-- Another save loaded in this Lua state (whether the GUI script's Lua state
-- is made again on a load is not on record [推測]; the e2e's occ tells by
-- reloads or token): before each write the entry's meta is read again,
-- and when its token, writes and seq are not the ones last written or read
-- here, the memory is dropped and the record read from the save data, and
-- nothing is written that time (the next WRITE_EVERY_S_PROVISIONAL does:
-- the meta read is the mark then). The time going back reads it again at
-- once; the time on by a day or more does too unless the entry's meta is
-- still the one last written (the e2e's steps move it so in one frame).
-- A read again starts the failures from 0 and the record on again (spec
-- 11.40 8: "読み込み直すと再開"); a meta that says off is written over at
-- the next write window, so it goes with the first write.
--
-- A getGuiSaveData that fails writes nothing (it would wipe what is
-- there): the read is tried again every WRITE_EVERY_S_PROVISIONAL and the
-- round waits for it. An error of a frame is counted (failures): one log
-- line a kind; at MAX_FAILURES the record stops (off, why and failures
-- written into the meta) until the next load.
local P = "hummer_bus_hub_planner::/gui/bus_hub_planner/"
local occlog = require(P .. "occlog.lua")
local occrec = require(P .. "occrec.lua")

local occgui = {}

occgui.MAX_FAILURES = 20
-- 【仮】 a changed record is written this often at most (s, real time;
-- spec 11.40 補った点 "保存の時機")
occgui.WRITE_EVERY_S_PROVISIONAL = 10
-- 【仮】 a write slower than this (ms, the texts made included) warns once
-- (the plan's 5.4)
occgui.WRITE_WARN_MS_PROVISIONAL = 5
-- a day's game ms when GAME_SPEED cannot say (the calendar stopped: 0):
-- calendar speed 1 [計測: TF3 notes/script 53]
occgui.DAY_MS = 4000

local function finite(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- the game's reads (game_read.lua), made on the first frame: the module
-- needs api, which the unit tests set up before
local function gameEnv()
	local read = require(P .. "game_read.lua")
	return {
		-- occrec's clock, µs of real time (api.type.Clock; os.clock is the
		-- CPU time on Linux)
		now = function()
			local s = read.clockNow()
			return s and s * 1e6 or nil
		end,
		lines = read.playerLines,
		lineInfo = function(line)
			local stops = read.lineSig(line)
			if stops == nil then return nil end
			return { stops = stops }
		end,
		lineVehicles = read.lineVehicleIds,
		vehicle = read.occVehicle,
		pax = read.occPax,
		waiting = read.waiting,
		gameTime = function() return (read.gameTime()) end,
		gameClock = read.gameTime,
		editor = read.isMapEditor,
		log = read.log,
		name = read.name,
	}
end

local D = nil

-- this Lua state's mark in the meta: the wall clock and the address of a
-- table of its own (two Lua states made in the same second differ there)
local function newToken()
	local okT, t = pcall(os.time)
	local addr = tostring({}):match("0x(%x+)") or tostring({}):match("(%x+)$") or "0"
	return string.format("%d-%s", okT and finite(t) and t or 0, addr)
end

-- Back to a fresh Lua state's (the unit tests'); opts.env: the reads (the
-- game's by default), opts.gui: the save data (api.gui.game by default).
function occgui.reset(opts)
	opts = opts or {}
	D = {
		env = opts.env, gui = opts.gui, token = opts.token or newToken(),
		S = nil, -- the round (occrec), nil until the record was read
		base = nil, -- { token, writes }: the meta last written or read here
		loaded = nil, -- the meta read with the record: its totals go on
		paused = false, editor = nil,
		failures = 0, off = false, why = nil, -- the errors (MAX_FAILURES: off)
		fails = {}, -- the save data's reads and writes that failed, by kind
		lastGt = nil, dayMs = nil, triedAt = nil, tried = false, writeAt = nil, mustWrite = false,
		reloads = { n = 0, why = nil }, loads = 0, started = false,
		writes = 0, writeMs = nil, writeMsMax = nil, bytes = nil, checksum = nil, writtenAt = nil, warned = {},
	}
	return D
end

-- for the tests and the e2e's occ: this state's (read only)
function occgui.state()
	return D
end

local function envOf()
	if not D.env then D.env = gameEnv() end
	return D.env
end

-- one warn (or error, info) a kind for this Lua state; each: an info that
-- is a new record entry every time (a read again)
local function log(env, kind, msg, level, data, each)
	if not each then
		if D.warned[kind] then return end
		D.warned[kind] = true
	end
	if env.log then pcall(env.log, "occ:" .. kind, msg, level or "warn", data, each) end
end

local function fail(kind)
	D.fails[kind] = (D.fails[kind] or 0) + 1
end

local function realS(env)
	if not env.now then return nil end
	local ok, t = pcall(env.now)
	if ok and finite(t) then return t / 1e6 end
	return nil
end

-- (seq: this Lua state's writes, never back: writes alone goes back with a
-- load, so a save written here before the load and one after it could
-- hold the same token and writes)
local function sameBase(meta)
	local b = D.base or {}
	local m = type(meta) == "table" and meta or {}
	return m.token == b.token and m.writes == b.writes and m.seq == b.seq
end

-- Reads the record from the save data into a new round. why: "start" (the
-- first), "retry" (the read before failed), else a read again (counted in
-- reloads). Returns what the frame did.
local function load(env, why, t)
	D.triedAt = t
	local r = occlog.load(D.gui)
	if not r.ok then
		-- not read: nothing may be written over the entry; tried again
		fail("load")
		log(env, "load", "occupancy record: the save data not read, nothing written: " .. tostring(r.why), "warn",
			{ what = "reading the occupancy record", got = tostring(r.why) })
		D.S = nil
		return "unread"
	end
	if r.why then
		-- another v (dropped, the record starts empty) or lines that could
		-- not be read (written over at the first write)
		log(env, "drop", "occupancy record: the save data's record dropped: " .. tostring(r.why), "warn",
			{ what = "reading the occupancy record", got = tostring(r.why) })
	end
	D.S = occrec.new(r.st)
	occrec.setPaused(D.S, D.paused)
	D.base = { token = r.meta.token, writes = r.meta.writes, seq = r.meta.seq }
	D.loaded = r.meta
	-- what is in the save data now (the e2e's occ before and after a save
	-- and a load, acceptance l): the read's, until the next write
	D.writes = r.meta.writes
	D.bytes, D.checksum = occlog.bytes(r.st), occlog.checksum(r.st)
	D.startTime = nil
	-- a load starts the record again (spec 11.40 8), and a meta that says
	-- off is written over at the next write window
	D.failures, D.off, D.why = 0, false, nil
	-- (a broken entry, or one of another v, is written over too, when no
	-- line changes)
	D.mustWrite = r.meta.off == true or r.broken == true or r.why ~= nil
	D.writeAt = t
	D.started = false
	D.loads = D.loads + 1
	if why ~= "start" and why ~= "retry" then
		-- another save: its own warnings once more (off above all)
		D.warned = {}
		D.reloads.n = D.reloads.n + 1
		D.reloads.why = why
		log(env, "reload", "occupancy record read again: " .. tostring(why), "info",
			{ why = why, lines = occlog.count(r.st), token = r.meta.token, writes = r.meta.writes }, true)
		return "reloaded"
	end
	return "loaded"
end

local function total(field)
	local before = D.loaded and D.loaded[field]
	return (finite(before) and before or 0) + (D.S and D.S.counts[field] or 0)
end

-- Writes the record when the meta is still ours; reads it again when not.
-- Returns what the frame did.
local function write(env, t)
	D.writeAt = t
	-- the write's time counts the meta's read (getGuiSaveData hands the
	-- whole entry over) [推測: what it costs in the game is not measured]
	local w0 = env.now and select(2, pcall(env.now)) or nil
	local okM, meta, why = occlog.readMeta(D.gui)
	local wm = env.now and select(2, pcall(env.now)) or nil
	D.readMetaMs = finite(w0) and finite(wm) and (wm - w0) / 1000 or nil
	if not okM then
		fail("readMeta")
		log(env, "readmeta", "occupancy record: the save data not read before writing, nothing written: " .. tostring(why),
			"warn", { what = "reading the occupancy record's meta", got = tostring(why) })
		return "unread"
	end
	if not sameBase(meta) then
		-- written since by another (a save loaded, the e2e): its record
		-- is read, nothing written this time
		return load(env, "meta " .. tostring(meta and meta.token) .. "/" .. tostring(meta and meta.writes), t)
	end
	local writes = (finite(D.base and D.base.writes) and D.base.writes or 0) + 1
	local loaded = D.loaded or {}
	D.seq = (D.seq or 0) + 1
	local m = {
		token = D.token, writes = writes, seq = D.seq,
		-- the first write's time: the meta read's, else this state's first
		startTime = finite(loaded.startTime) and loaded.startTime or D.startTime or D.lastGt,
		lastTime = D.lastGt,
		writeMs = D.writeMs, -- the write before (this one is measured after)
		skipped = total("skipped"), passes = total("passes"), capped = D.S.counts.capped,
		off = D.off or nil, why = D.why, failures = D.failures,
	}
	local ok, err, bytes, sum = occlog.store(D.gui, D.S.st, m)
	local w1 = env.now and select(2, pcall(env.now)) or nil
	local ms = finite(w0) and finite(w1) and (w1 - w0) / 1000 or nil
	if not ok then
		fail("store")
		log(env, "store", "occupancy record not written: " .. tostring(err), "warn",
			{ what = "writing the occupancy record", got = tostring(err), bytes = bytes })
		return "unwritten"
	end
	D.base = { token = D.token, writes = writes, seq = m.seq }
	D.writes = writes
	D.startTime = m.startTime
	D.mustWrite = false
	D.bytes, D.checksum = bytes, sum
	D.writeMs = ms
	if ms and (D.writeMsMax == nil or ms > D.writeMsMax) then D.writeMsMax = ms end
	D.writtenAt = { gameTime = D.lastGt, real = t }
	if ms and ms > occgui.WRITE_WARN_MS_PROVISIONAL then
		log(env, "slowwrite", string.format("occupancy record: a write took %.1f ms", ms), "warn",
			{ what = "writing the occupancy record", ms = ms, bytes = bytes, lines = occlog.count(D.S.st) })
	end
	if finite(bytes) and bytes > occlog.MAX_BYTES_PROVISIONAL then
		log(env, "bigwrite", "occupancy record: " .. string.format("%d", bytes) .. " bytes written", "warn",
			{ what = "writing the occupancy record", bytes = bytes, lines = occlog.count(D.S.st) })
	end
	return "written"
end

local function tick(env)
	local okC, gt, day = pcall(env.gameClock or function() return nil end)
	if not okC then gt, day = nil, nil end
	if finite(day) and day > 0 then D.dayMs = day end
	local jump = nil
	if finite(gt) then
		if finite(D.lastGt) then
			if gt < D.lastGt then jump = "time back"
			elseif gt - D.lastGt >= (D.dayMs or occgui.DAY_MS) then jump = "time on" end
		end
		D.lastGt = gt
	end
	local t = realS(env)
	if t == nil then
		-- no clock (api.type.Clock not read): the frames instead, 60 a
		-- second, so the record is still written and read again
		D.frameS = (D.frameS or 0) + 1 / 60
		t = D.frameS
	end
	if D.S == nil then
		-- the first frame, or a read that failed: tried again after a while
		-- (with no clock, every frame)
		if finite(D.triedAt) and t - D.triedAt < occgui.WRITE_EVERY_S_PROVISIONAL then return "unread" end
		local first = D.loads == 0 and not D.tried
		D.tried = true
		return load(env, first and "start" or "retry", t)
	end
	if jump == "time on" then
		-- the e2e's steps move the time on in one frame: the same game while
		-- the meta is still the one last written or read here
		local okM, meta = occlog.readMeta(D.gui)
		if okM and sameBase(meta) then jump = nil end
	end
	if jump then return load(env, jump, t) end
	if D.off then
		-- stopped: another save loaded is still told (its meta), every
		-- WRITE_EVERY_S_PROVISIONAL, and read (the record on again)
		if D.writeAt == nil or t - D.writeAt >= occgui.WRITE_EVERY_S_PROVISIONAL then
			D.writeAt = t
			local okM, meta = occlog.readMeta(D.gui)
			if okM and not sameBase(meta) then
				return load(env, "meta " .. tostring(meta and meta.token) .. "/" .. tostring(meta and meta.writes), t)
			end
		end
		return "off"
	end
	occrec.frame(D.S, env)
	if not D.started and D.S.list and #D.S.list > 0 then
		D.started = true
		log(env, "start", "occupancy record: the round runs", "info",
			{ lines = D.S.list and #D.S.list or 0, vehicles = #D.S.veh, records = occlog.count(D.S.st) }, true)
	end
	if (occlog.changed(D.S.st) or D.mustWrite)
		and (D.writeAt == nil or t - D.writeAt >= occgui.WRITE_EVERY_S_PROVISIONAL) then
		return write(env, t)
	end
	return "ran"
end

-- guiUpdate's call: one frame, guarded. Returns what it did, for the tests:
-- "editor", "unread", "loaded", "reloaded", "ran", "written", "unwritten",
-- "off", "error".
function occgui.update()
	if not D then occgui.reset() end
	local env = envOf()
	if D.editor == nil then
		local okE, e = pcall(env.editor or function() return false end)
		D.editor = okE and e == true
	end
	if D.editor then return "editor" end
	local ok, out = pcall(tick, env)
	if ok then return out end
	D.failures = D.failures + 1
	D.why = tostring(out)
	-- one line a place (the message's head: a line of a source file)
	local kind = "error:" .. (D.why:match("^([^:]+:%d+)") or D.why:sub(1, 60))
	log(env, kind, "occupancy record: " .. D.why, "warn", { what = "a frame of the occupancy record", got = D.why })
	if D.failures >= occgui.MAX_FAILURES and not D.off then
		D.off = true
		log(env, "off", "occupancy record: off until the next load after " .. D.failures .. " errors: " .. D.why, "error",
			{ what = "the occupancy record", failures = D.failures, got = D.why })
		-- off, why and failures into the meta now (the window's "記録が止まっ
		-- ています"), when the save data is still ours
		if D.S then pcall(write, env, realS(env) or D.frameS) end
	end
	return "error"
end

-- Stops or starts the round (the e2e's occpause): nothing is read while
-- stopped; started again, every vehicle is seen anew (occrec.setPaused).
-- Returns whether it changed.
function occgui.setPaused(on)
	if not D then occgui.reset() end
	on = on == true
	local changed = D.paused ~= on
	D.paused = on
	if D.S then occrec.setPaused(D.S, on) end
	return changed
end

-- The e2e's occfill: n made-up lines of stops stops each, every leg and
-- stop full (KEEP values), keys FAKE..i (occlog: never taken for a line
-- of the game, kept through a save); n = 0 takes every made-up line out.
-- Returns how many made-up lines there are, or nil and why.
function occgui.fill(n, stops)
	if not (D and D.S) then return nil, "the record is not read yet (no frame of the GUI script since the load)" end
	local st = D.S.st
	for key in pairs(st.lines) do
		if occlog.isFake(key) then occlog.remove(st, key) end
	end
	local made = 0
	for i = 1, n do
		local list = {}
		for j = 1, stops do list[j] = 1000000 + i * 100 + j end
		local rec = occlog.newRec(list)
		for leg = 1, stops do
			for k = 1, occlog.KEEP_PROVISIONAL do occlog.addPass(rec, leg, (i * 7 + leg * 3 + k * 11) % 101, 100 + (k * 37) % 900) end
		end
		occlog.set(st, occlog.FAKE .. string.format("%d", i), rec)
		made = made + 1
	end
	-- (occlog.set and remove mark the record changed: written with the
	-- next write window.) The texts are made here, in the command, not in
	-- the write: the game makes a line's text when it changed only, so the
	-- write that follows is timed as the game's are (acceptance l; 500
	-- lines made at once: about 14 ms [計測, the unit tests' luajit])
	occlog.bytes(st)
	return made
end

-- The e2e's occ (spec 11.40, the plan's 4.1): the round's numbers and the
-- save data's, as plain tables (lists as Lua lists). line: one line's
-- record in full (its id, or a made-up line's key).
function occgui.view(a)
	a = a or {}
	local out = { on = D ~= nil and D.S ~= nil and not D.off, editor = D and D.editor or false }
	if not D then
		out.note = "no frame of the GUI script yet"
		return out
	end
	out.off, out.why, out.paused, out.errors = D.off, D.why, D.paused, D.failures
	out.token, out.writes, out.writtenAt = D.token, D.writes, D.writtenAt
	out.writeMs = { last = D.writeMs, max = D.writeMsMax, readMeta = D.readMetaMs }
	out.bytes, out.checksum = D.bytes, D.checksum
	out.reloads = { n = D.reloads.n, why = D.reloads.why }
	out.loads = D.loads
	out.base = D.base and { token = D.base.token, writes = D.base.writes } or nil
	local failures = {}
	for k, v in pairs(D.fails) do failures[k] = v end
	if not D.S then
		out.failures = failures
		out.note = "the record is not read (getGuiSaveData failed, or no frame yet)"
		return out
	end
	local S = D.S
	local v = occrec.view(S)
	for k, x in pairs(v.failures) do failures[k] = (failures[k] or 0) + x end
	out.failures = failures
	out.vehicles, out.listed = v.vehicles, v.listed
	out.passes, out.skipped, out.noSeat, out.notRunning = v.passes, v.skipped, v.noSeat, v.notRunning
	out.resets, out.rotations, out.capped, out.removed = v.resets, v.rotations, v.capped, v.removed
	out.rounds, out.lists, out.noClock = v.rounds, v.lists, v.noClock
	out.totals = { passes = total("passes"), skipped = total("skipped") }
	local w = v.work or {}
	out.work = { frames = w.frames, p50 = w.p50, p95 = w.p95, max = w.max, int = w.int, busy = w.busy,
		over2ms = w.over2ms, over2msWindow = w.over2msWindow, sweepS = w.sweepS, at = w.at,
		budgetUs = v.budgetUs, restS = v.restS, lastSweepAt = v.lastSweepAt }
	-- the save data now, against the memory: the same right after a write
	-- (paused, WRITE_EVERY_S_PROVISIONAL waited); a save's survival is told
	-- by lines, bytes and checksum before and after it
	-- (counted and summed as they are, nothing decoded: occ is called
	-- while the round's cost is measured, acceptance b)
	local r = occlog.peek(D.gui)
	if r.ok then
		out.readBack = { lines = r.lines, checksum = r.checksum,
			same = r.lines == occlog.count(S.st) and r.checksum == occlog.checksum(S.st), why = r.why, meta = r.meta }
	else
		out.readBack = { why = r.why, unread = true }
	end
	local list = {}
	local env = D.env or {}
	for key, rec in pairs(S.st.lines) do
		local id = occlog.lineId(key)
		local name = nil
		if id and env.name then
			local okN, nm = pcall(env.name, id)
			name = okN and nm or nil
		end
		list[#list + 1] = { line = id or key, name = name, stops = type(rec.stops) == "table" and #rec.stops or 0,
			laps = occlog.laps(rec), avg = occlog.lineAvg(rec), fake = occlog.isFake(key) or nil }
	end
	table.sort(list, function(x, y) return tostring(x.line) < tostring(y.line) end)
	-- lines: the list (spec 11.40 a, d: "occ の lines に…路線が全部あり");
	-- lineCount: how many
	out.lines, out.lineCount = list, #list
	if a.line ~= nil then
		local key = occlog.lineKey(a.line)
		local rec = key and S.st.lines[key] or nil
		if not rec then
			out.line = { line = a.line, none = true }
		else
			local legs, stops = {}, {}
			for i = 1, #rec.stops do
				local avg, n = occlog.legAvg(rec, i)
				local vals = {}
				for j, x in ipairs(rec.legs[i] or {}) do vals[j] = x end
				legs[i] = { from = rec.stops[i], to = rec.stops[occlog.legTo(rec, i)], n = n, avg = avg,
					full = occlog.fullCount(rec, i), values = vals }
				local wavg, wn = occlog.waitAvg(rec, i)
				local wv = {}
				for j, x in ipairs(rec.waits[i] or {}) do wv[j] = x end
				stops[i] = { group = rec.stops[i], n = wn, avg = wavg, values = wv }
			end
			local lp = S.lastPass[key]
			out.line = { line = a.line, sig = rec.sig, laps = occlog.laps(rec), avg = occlog.lineAvg(rec), legs = legs,
				stops = stops, lastPass = lp and { vehicle = lp.vehicle, leg = lp.leg, dep = lp.dep, stopIndex = lp.stopIndex,
					pax = lp.pax, cap = lp.cap, pct = lp.pct, waitStop = lp.waitStop, wait = lp.wait,
					gameTime = lp.gameTime } or nil }
		end
	end
	return out
end

return occgui
