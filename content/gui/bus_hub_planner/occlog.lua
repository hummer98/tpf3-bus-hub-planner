-- Bus Hub Planner: the occupancy record's form, and its one place in the
-- GUI save data (spec 11.40, 4.3; D-20261211-05 and its 追記 1-5).
--
-- The record, per line: the line's stops (their station groups, in the
-- game's order: sig), and for each leg (stop i -> stop i + 1, the last
-- back to the first) the occupancy of its last KEEP passes (whole percent,
-- floor(100 * people / seats), 100 = full), and for each stop the people
-- waiting there at its last KEEP passes (read when a vehicle passed the
-- leg that leads to it).
--
-- This file alone reads and writes the save data's key (KEY) and alone
-- knows the text form (the condition aom-master set, 2026-12-11, spec
-- 11.40 10): the recording side (occrec.lua, the GUI script) and the
-- window call its functions, so a later change of the form (a key per leg,
-- say) is a change here only. No other file names the key; a unit test
-- checks that.
--
-- The entry: { v = V, lines = { ["<line id>"] = "<sig>|<legs>|<stops>" },
-- meta = { ... } }; string keys only and one text per line, as the plan's
-- entry (codec.lua) and the old residents' record, because whether number
-- keys and long lists survive a save is not known [ソース: spec 4.3].
--   sig:   the stops' station group ids joined by ";"
--   legs:  per leg its values oldest first joined by ",", legs by ";"
--   stops: per stop its waiting people, the same form
-- A line the game does not have (occfill's, for the e2e) has a key
-- starting FAKE.
--
-- Reading: an entry of another v is dropped unread; one with no v or no
-- lines (a key never written: getGuiSaveData gives a non-nil value then
-- [計測: TF3 notes/gui 11]) is an empty record, no warning; a line whose
-- legs or stops are not as many as its sig's stops is dropped; a value
-- outside its range or not a whole number is dropped alone; more than
-- KEEP values keep the newest KEEP (codec.lua and the old residents'
-- record lost the part that read wrong, not the whole, alike).
--
-- Pure Lua: the game's save data comes in as gui (api.gui.game by
-- default), so the unit tests give their own.
local occlog = {}

occlog.KEY = "hummer_bus_hub_planner.occupancy"
occlog.V = "1"
-- 【仮】 the passes kept per leg and per stop (spec 11.40 補った点: "直近
-- 10 回"; the mock's "記録 10 周"): to be set again after a look in the
-- game
occlog.KEEP_PROVISIONAL = 10
-- 【仮】 the entry's size past which no new line is taken in (spec 11.40
-- 補った点: 768 KB; 1 MB was written and read back in one Lua state
-- [計測 E-20261211-bhp-occ1], whether it survives a save is not known)
occlog.MAX_BYTES_PROVISIONAL = 768 * 1024
-- a pass at this occupancy or over is a full one (people >= seats)
occlog.FULL = 100
-- the key prefix of a line made up for the e2e (occfill)
occlog.FAKE = "fake:"

local KEEP = occlog.KEEP_PROVISIONAL

local function finite(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function whole(v)
	return finite(v) and v == math.floor(v)
end

-- s split at every sep (one character), the empty pieces kept: k seps give
-- k + 1 pieces ("" gives { "" })
local function split(s, sep)
	local out, from = {}, 1
	while true do
		local at = s:find(sep, from, true)
		if not at then
			out[#out + 1] = s:sub(from)
			return out
		end
		out[#out + 1] = s:sub(from, at - 1)
		from = at + 1
	end
end

------------------------------------------------------------------------
-- keys
------------------------------------------------------------------------

-- The save data's key of a line: its id as "%d", or a fake line's key as
-- given. nil for anything else.
function occlog.lineKey(id)
	if whole(id) and id >= 0 then return string.format("%d", id) end
	if occlog.isKey(id) then return id end
	return nil
end

function occlog.isFake(k)
	return type(k) == "string" and #k > #occlog.FAKE and k:sub(1, #occlog.FAKE) == occlog.FAKE
end

-- A key the entry keeps: a line id's digits or a fake line's key.
function occlog.isKey(k)
	if type(k) ~= "string" then return false end
	return k:match("^%d+$") ~= nil or (occlog.isFake(k) and k:match("^[%w:_%-]+$") ~= nil)
end

-- The id of a real line's key, nil for a fake one.
function occlog.lineId(k)
	if type(k) == "string" and k:match("^%d+$") then return tonumber(k) end
	return nil
end

------------------------------------------------------------------------
-- one line's record
------------------------------------------------------------------------

-- The stops as a list of station group ids, nil when one is not a
-- whole number >= 0 or there are none. stops: a list or a sig text.
local function stopList(stops)
	if type(stops) == "string" then
		if stops == "" then return nil end
		local out = {}
		for _, p in ipairs(split(stops, ";")) do
			if not p:match("^%d+$") then return nil end
			out[#out + 1] = tonumber(p)
		end
		return out
	end
	if type(stops) ~= "table" then return nil end
	local out = {}
	for i = 1, #stops do
		local g = stops[i]
		if not (whole(g) and g >= 0) then return nil end
		out[i] = g
	end
	if #out == 0 then return nil end
	return out
end
occlog.stopList = stopList

-- The sig of a list of stops (their station groups joined by ";"), nil
-- when the list is no list of stops.
function occlog.sigOf(stops)
	local l = stopList(stops)
	if not l then return nil end
	local parts = {}
	for i, g in ipairs(l) do parts[i] = string.format("%d", g) end
	return table.concat(parts, ";")
end

-- An empty record for a line of these stops, nil when they are none.
function occlog.newRec(stops)
	local l = stopList(stops)
	if not l then return nil end
	local rec = { sig = occlog.sigOf(l), stops = l, legs = {}, waits = {} }
	for i = 1, #l do
		rec.legs[i] = {}
		rec.waits[i] = {}
	end
	return rec
end

local function push(list, v)
	list[#list + 1] = v
	while #list > KEEP do table.remove(list, 1) end
end

-- The stop a leg leads to (1-based both): the next one, the first after
-- the last.
function occlog.legTo(rec, leg)
	local n = type(rec) == "table" and type(rec.stops) == "table" and #rec.stops or 0
	if n == 0 or not whole(leg) or leg < 1 or leg > n then return nil end
	return leg % n + 1
end

-- One pass of leg (1-based) at pct (whole percent, 0..100 kept) with wait
-- people waiting at the stop it leads to (nil: not read, no value kept).
-- The oldest value goes past KEEP. Returns true when the pass was taken.
function occlog.addPass(rec, leg, pct, wait)
	local to = occlog.legTo(rec, leg)
	if not to or not finite(pct) then return false end
	local p = math.floor(pct)
	if p < 0 then p = 0 end
	if p > occlog.FULL then p = occlog.FULL end
	push(rec.legs[leg], p)
	if finite(wait) and wait >= 0 then push(rec.waits[to], math.floor(wait)) end
	return true
end

local function values(rec, field, i)
	local l = type(rec) == "table" and type(rec[field]) == "table" and rec[field][i]
	return type(l) == "table" and l or {}
end

local function round(x) return math.floor(x + 0.5) end

local function mean(list)
	local s, n = 0, 0
	for _, v in ipairs(list) do
		if finite(v) then s, n = s + v, n + 1 end
	end
	if n == 0 then return nil end
	return s / n, n
end

-- A leg's average occupancy, rounded half up (as present.average), nil
-- with no pass; and how many passes it is of.
function occlog.legAvg(rec, leg)
	local m, n = mean(values(rec, "legs", leg))
	if not m then return nil, 0 end
	return round(m), n
end

-- How many of a leg's passes were full.
function occlog.fullCount(rec, leg)
	local k = 0
	for _, v in ipairs(values(rec, "legs", leg)) do
		if finite(v) and v >= occlog.FULL then k = k + 1 end
	end
	return k
end

-- A stop's average waiting people, rounded half up, nil with none; and
-- how many reads it is of.
function occlog.waitAvg(rec, stop)
	local m, n = mean(values(rec, "waits", stop))
	if not m then return nil, 0 end
	return round(m), n
end

-- The passes the line's record is of: its legs' least (KEEP at most;
-- the window's "記録 {n} 回"). 0 when a leg has none.
function occlog.laps(rec)
	if type(rec) ~= "table" or type(rec.legs) ~= "table" or #rec.legs == 0 then return 0 end
	local least = nil
	for i = 1, #rec.legs do
		local n = #values(rec, "legs", i)
		if least == nil or n < least then least = n end
	end
	return least or 0
end

-- The line's average for the e2e's occ only: its legs' averages averaged
-- (each leg alike), rounded; nil when no leg has a pass.
function occlog.lineAvg(rec)
	local avgs = {}
	for i = 1, type(rec) == "table" and type(rec.legs) == "table" and #rec.legs or 0 do
		local a = mean(values(rec, "legs", i))
		if a then avgs[#avgs + 1] = a end
	end
	local m = mean(avgs)
	return m and round(m) or nil
end

-- Whether two stop lists are the same line: "same"; "rotated" and k when
-- b is a turned so it starts k stops later (b[i] = a[i + k], the hub put
-- first, spec 11.26 11b; the record is kept, D-20261211-05 追記 5);
-- "different" otherwise (the record is dropped and taken again). a, b:
-- lists or sigs.
function occlog.sameSig(a, b)
	local la, lb = stopList(a), stopList(b)
	if not la or not lb or #la ~= #lb then return "different" end
	local n = #la
	local same = true
	for i = 1, n do
		if la[i] ~= lb[i] then
			same = false
			break
		end
	end
	if same then return "same" end
	for k = 1, n - 1 do
		local ok = true
		for i = 1, n do
			if lb[i] ~= la[(i - 1 + k) % n + 1] then
				ok = false
				break
			end
		end
		if ok then return "rotated", k end
	end
	return "different"
end

local function copyList(l)
	local out = {}
	for i, v in ipairs(type(l) == "table" and l or {}) do out[i] = v end
	return out
end

-- The record turned by k (occlog.sameSig's "rotated"): leg i and stop i of
-- the new order are leg and stop i + k of the old.
function occlog.rotate(rec, k)
	local n = #rec.stops
	local out = { stops = {}, legs = {}, waits = {} }
	for i = 1, n do
		local j = (i - 1 + k) % n + 1
		out.stops[i] = rec.stops[j]
		out.legs[i] = copyList(rec.legs[j])
		out.waits[i] = copyList(rec.waits[j])
	end
	out.sig = occlog.sigOf(out.stops)
	return out
end

-- The record of a line whose stops are now stops: rec as it is ("same"),
-- turned ("rotated"), or a new empty one ("reset": the order changed, the
-- record is taken again; "new": there was none). nil, "none" when stops
-- are no stops.
function occlog.adopt(rec, stops)
	local l = stopList(stops)
	if not l then return nil, "none" end
	if type(rec) ~= "table" or type(rec.stops) ~= "table" then return occlog.newRec(l), "new" end
	local how, k = occlog.sameSig(rec.stops, l)
	if how == "same" then return rec, "same" end
	if how == "rotated" then return occlog.rotate(rec, k), "rotated" end
	return occlog.newRec(l), "reset"
end

-- An out-and-back's legs in pairs (spec 11.40 5: the window draws the way
-- out over the way back): stops "H, 2, 3, 4, 3, 2" (route.lua: the far end
-- once, the others twice) give { {go = 1, back = 6}, {2, 5}, {3, 4} } and
-- turn = 4 (the far end's stop). nil when the stops do not mirror so
-- (changed in the Line Manager, say: drawn as one row, as a figure eight),
-- or are fewer than 2 or odd in number.
function occlog.roundTrip(stops)
	local l = stopList(stops)
	if not l or #l < 2 or #l % 2 ~= 0 then return nil end
	local n = #l
	for k = 2, n do
		if l[k] ~= l[n + 2 - k] then return nil end
	end
	local pairs_ = {}
	for i = 1, n / 2 do pairs_[i] = { go = i, back = n + 1 - i } end
	return { pairs = pairs_, turn = n / 2 + 1 }
end

------------------------------------------------------------------------
-- the text form
------------------------------------------------------------------------

local function joinValues(list)
	local parts = {}
	local n = type(list) == "table" and #list or 0
	-- the newest KEEP only, whole numbers only (a list that is not one,
	-- or holds itself, gives no values: nothing below is followed deeper)
	for i = math.max(1, n - KEEP + 1), n do
		local v = list[i]
		if whole(v) then parts[#parts + 1] = string.format("%d", v) end
	end
	return table.concat(parts, ",")
end

-- The text of one line's record, nil when it is no record.
function occlog.encode(rec)
	if type(rec) ~= "table" then return nil end
	local sig = occlog.sigOf(rec.stops)
	if not sig then return nil end
	local n = #rec.stops
	local legs, waits = {}, {}
	for i = 1, n do
		legs[i] = joinValues(type(rec.legs) == "table" and rec.legs[i] or nil)
		waits[i] = joinValues(type(rec.waits) == "table" and rec.waits[i] or nil)
	end
	return sig .. "|" .. table.concat(legs, ";") .. "|" .. table.concat(waits, ";")
end

-- values of one leg or stop out of its text: those in range (lo..hi, hi
-- nil: no top) kept, the rest counted as dropped; the newest KEEP
local function readValues(text, lo, hi)
	local out, dropped = {}, 0
	if text == "" then return out, 0 end
	for _, p in ipairs(split(text, ",")) do
		local v = p:match("^%d+$") and tonumber(p) or nil
		if v and v >= lo and (hi == nil or v <= hi) then out[#out + 1] = v else dropped = dropped + 1 end
	end
	while #out > KEEP do
		table.remove(out, 1)
		dropped = dropped + 1
	end
	return out, dropped
end

-- One line's record out of its text: the record and how many values were
-- dropped, or nil and why the line is dropped whole.
function occlog.decode(text)
	if type(text) ~= "string" then return nil, "not a text" end
	local parts = split(text, "|")
	if #parts ~= 3 then return nil, "not 3 parts" end
	local stops = stopList(parts[1])
	if not stops then return nil, "no stops" end
	local n = #stops
	local legs, waits = split(parts[2], ";"), split(parts[3], ";")
	if #legs ~= n then return nil, "legs " .. #legs .. " for " .. n .. " stops" end
	if #waits ~= n then return nil, "stops " .. #waits .. " for " .. n .. " stops" end
	local rec = { sig = occlog.sigOf(stops), stops = stops, legs = {}, waits = {} }
	local dropped = 0
	for i = 1, n do
		local d1, d2
		rec.legs[i], d1 = readValues(legs[i], 0, occlog.FULL)
		rec.waits[i], d2 = readValues(waits[i], 0, nil)
		dropped = dropped + d1 + d2
	end
	return rec, dropped
end

-- A number of the text (a checksum's part): the same text, the same
-- number. key in it, so the same text under another line differs.
function occlog.hash(key, text)
	local h = 0
	local s = tostring(key) .. "=" .. tostring(text)
	for i = 1, #s do h = (h * 31 + s:byte(i)) % 2147483647 end
	return h
end

-- The size of a line's row in the entry (bytes: its key, its text and a
-- little for the table), as the cap counts it.
local function rowBytes(key, text)
	return #key + #text + 8
end

-- The bytes a line of n stops takes when every leg and stop holds KEEP
-- values (the cap's check before a new line is taken in): sig of 10
-- digits a stop, a leg of KEEP "100", a stop of KEEP 3-digit numbers.
function occlog.fullLineBytes(n)
	n = whole(n) and n > 0 and n or 1
	return 20 + n * (11 + (4 * KEEP) + (4 * KEEP))
end

------------------------------------------------------------------------
-- the records of every line, and their texts
------------------------------------------------------------------------

-- An empty set of records. lines: key -> record; texts, hashes, sizes:
-- key -> the text last made of it and its numbers (remade for a line
-- marked dirty only); total the sum of sizes; unsaved: changed since the
-- last write that went through (occlog.changed; apart from dirty, which a
-- read of bytes or checksum clears as it makes the texts: the review of
-- S5-S8, a read must not decide whether a write is due); encodes counts
-- the texts made (the unit tests').
function occlog.newState()
	return { lines = {}, texts = {}, hashes = {}, sizes = {}, dirty = {}, total = 0, unsaved = false, encodes = 0 }
end

function occlog.get(st, key)
	return st.lines[key]
end

-- Puts a line's record (a new one, or one turned or taken again), marked
-- to have its text made again.
function occlog.set(st, key, rec)
	st.lines[key] = rec
	st.dirty[key] = true
	st.unsaved = true
end

-- Marks a line whose record changed (a pass added).
function occlog.touch(st, key)
	if st.lines[key] then
		st.dirty[key] = true
		st.unsaved = true
	end
end

function occlog.remove(st, key)
	if st.lines[key] or st.texts[key] then st.unsaved = true end
	st.total = st.total - (st.sizes[key] or 0)
	st.lines[key], st.texts[key], st.hashes[key], st.sizes[key], st.dirty[key] = nil, nil, nil, nil, nil
end

function occlog.count(st)
	local n = 0
	for _ in pairs(st.lines) do n = n + 1 end
	return n
end

function occlog.changed(st)
	return st.unsaved == true
end

-- Makes the texts of the lines marked dirty again; the others keep theirs.
local function refresh(st)
	for key in pairs(st.dirty) do
		local rec = st.lines[key]
		local text = rec and occlog.encode(rec) or nil
		st.total = st.total - (st.sizes[key] or 0)
		if text then
			st.texts[key], st.hashes[key], st.sizes[key] = text, occlog.hash(key, text), rowBytes(key, text)
			st.total = st.total + st.sizes[key]
			st.encodes = st.encodes + 1
		else
			st.lines[key], st.texts[key], st.hashes[key], st.sizes[key] = nil, nil, nil, nil
		end
	end
	st.dirty = {}
end

-- The sum of the lines' text numbers (occlog.hash): the same records, the
-- same number, before and after a save; 0 for none.
function occlog.checksum(st)
	refresh(st)
	local c = 0
	for _, h in pairs(st.hashes) do c = (c + h) % 2147483647 end
	return c
end

-- The entry's size (bytes): the rows and a little for the meta.
function occlog.bytes(st)
	refresh(st)
	return 64 + st.total
end

-- The size as the cap counts it, made no text (a unit of the round may
-- ask it: the texts are made at the 10 s write, not in a frame): the
-- texts made so far, and a line with none yet at its full size
-- (fullLineBytes). A changed line's growth since its text is not counted:
-- at most KEEP values a leg, it stays near.
function occlog.estimateBytes(st)
	local b = 64 + st.total
	for key in pairs(st.dirty) do
		local rec = st.lines[key]
		if rec and not st.sizes[key] then b = b + occlog.fullLineBytes(type(rec.stops) == "table" and #rec.stops or 1) end
	end
	return b
end

-- a copy of a meta table: string keys and plain values only (one level:
-- nothing below is followed)
local function plainMeta(meta)
	local out = {}
	if type(meta) ~= "table" and type(meta) ~= "userdata" then return out end
	pcall(function()
		for k, v in pairs(meta) do
			local t = type(v)
			if type(k) == "string" and (t == "string" or t == "boolean" or (t == "number" and finite(v))) then
				out[k] = v
			end
		end
	end)
	return out
end

-- What setGuiSaveData(KEY, ...) gets: { v, lines (the texts), meta } (the
-- texts of lines unchanged since the last time not made again), its size
-- and checksum.
function occlog.toSave(st, meta)
	refresh(st)
	local lines = {}
	for key, text in pairs(st.texts) do lines[key] = text end
	return { v = occlog.V, lines = lines, meta = plainMeta(meta) }, occlog.bytes(st), occlog.checksum(st)
end

-- The records out of the save data's value: the state, and what was read
-- { empty (no record there, not a fault), why (a fault: the value could
-- not be read, or another v), broken (v is ours but the lines could not
-- be read: the window's "記録を読めません"), dropped (lines dropped whole),
-- droppedValues, meta (the entry's meta, a copy), passed (lines not
-- wanted, left unread) }. want (optional): the keys to read, { [key] =
-- true }; the others are not decoded (the window reads its town's lines
-- only, spec 11.40 S11).
function occlog.fromSave(data, want)
	local st = occlog.newState()
	local info = { empty = false, why = nil, broken = false, dropped = 0, droppedValues = 0, meta = {}, passed = 0 }
	if type(want) ~= "table" then want = nil end
	if data == nil then
		info.empty = true
		return st, info
	end
	if type(data) ~= "table" and type(data) ~= "userdata" then
		info.why, info.broken = "not a table: " .. type(data), true
		return st, info
	end
	local okV, v = pcall(function() return data.v end)
	local okL, lines = pcall(function() return data.lines end)
	-- no v or no lines: a key never written (or written by no one we
	-- know): empty, no warning
	if not okV or v == nil or (okL and lines == nil) then
		info.empty = true
		return st, info
	end
	if v ~= occlog.V then
		info.empty, info.why = true, "version " .. tostring(v)
		return st, info
	end
	local okM, meta = pcall(function() return data.meta end)
	info.meta = okM and plainMeta(meta) or {}
	if not okL or (type(lines) ~= "table" and type(lines) ~= "userdata") then
		info.why, info.broken = "lines unread: " .. (okL and type(lines) or tostring(lines)), true
		return st, info
	end
	local okP, err = pcall(function()
		for k, text in pairs(lines) do
			local rec, d = nil, nil
			local skip = want ~= nil and not want[k]
			if skip then
				info.passed = info.passed + 1
			elseif occlog.isKey(k) then
				rec, d = occlog.decode(text)
			end
			if skip then
				-- (not wanted: neither read nor dropped)
			elseif rec then
				st.lines[k] = rec
				if d == 0 then
					-- the text as read is the record's (its values all
					-- kept): taken as it is, not made again (a load of 500
					-- lines: about a third of its time [計測, the unit
					-- tests' luajit])
					st.texts[k], st.hashes[k], st.sizes[k] = text, occlog.hash(k, text), rowBytes(k, text)
					st.total = st.total + st.sizes[k]
				else
					st.dirty[k] = true
				end
				info.droppedValues = info.droppedValues + d
			else
				info.dropped = info.dropped + 1
			end
		end
	end)
	if not okP then
		info.why, info.broken = "lines unread: " .. tostring(err), true
		return occlog.newState(), info
	end
	refresh(st)
	st.encodes, st.unsaved = 0, false
	return st, info
end

------------------------------------------------------------------------
-- the save data (this file only)
------------------------------------------------------------------------

-- The game's GUI save data, or the gui given (the unit tests': a table of
-- getGuiSaveData and setGuiSaveData).
local function guiOf(gui)
	if gui ~= nil then return gui end
	local ok, g = pcall(function() return api.gui.game end)
	return ok and g or nil
end

local function getData(gui)
	local g = guiOf(gui)
	if g == nil then return false, "no api.gui.game" end
	return pcall(function() return g.getGuiSaveData(occlog.KEY) end)
end

-- Reads the record from the save data: { ok (false: getGuiSaveData
-- failed, nothing may be written over the entry then), st, meta, empty,
-- why, broken, dropped, droppedValues, passed }. want: as fromSave's (only
-- those lines; a state read so must never be written back whole).
function occlog.load(gui, want)
	local ok, data = getData(gui)
	if not ok then
		return { ok = false, st = occlog.newState(), meta = {}, empty = false, broken = true,
			why = "getGuiSaveData failed: " .. tostring(data), dropped = 0, droppedValues = 0 }
	end
	local st, info = occlog.fromSave(data, want)
	return { ok = true, st = st, meta = info.meta, empty = info.empty, why = info.why, broken = info.broken,
		dropped = info.dropped, droppedValues = info.droppedValues, passed = info.passed }
end

-- The entry's lines counted and summed (occlog.hash) as they are, none
-- decoded (the e2e's occ, every call: a read back as cheap as it can be):
-- { ok (false: getGuiSaveData failed), lines, checksum, meta, why }. The
-- same numbers as count and checksum of the state written, as long as the
-- texts are the ones written (a line dropped by a load is not told here).
function occlog.peek(gui)
	local ok, data = getData(gui)
	if not ok then return { ok = false, why = "getGuiSaveData failed: " .. tostring(data) } end
	local out = { ok = true, lines = 0, checksum = 0, meta = {} }
	if data == nil or (type(data) ~= "table" and type(data) ~= "userdata") then
		out.why = data ~= nil and ("not a table: " .. type(data)) or nil
		return out
	end
	local okV, v = pcall(function() return data.v end)
	if not okV or v ~= occlog.V then
		out.why = okV and v ~= nil and ("version " .. tostring(v)) or nil
		return out
	end
	local okM, meta = pcall(function() return data.meta end)
	out.meta = okM and plainMeta(meta) or {}
	local okP, err = pcall(function()
		for k, text in pairs(data.lines) do
			if occlog.isKey(k) and type(text) == "string" then
				out.lines = out.lines + 1
				out.checksum = (out.checksum + occlog.hash(k, text)) % 2147483647
			end
		end
	end)
	if not okP then out.why = "lines unread: " .. tostring(err) end
	return out
end

-- The entry's meta alone (the recording side's check before a write: was
-- it written by someone else since?). ok false when getGuiSaveData
-- failed; meta nil when there is none of our v (a key never written, or
-- another v).
function occlog.readMeta(gui)
	local ok, data = getData(gui)
	if not ok then return false, nil, "getGuiSaveData failed: " .. tostring(data) end
	if data == nil or (type(data) ~= "table" and type(data) ~= "userdata") then return true, nil end
	local okV, v = pcall(function() return data.v end)
	if not okV or v ~= occlog.V then return true, nil end
	local okM, meta = pcall(function() return data.meta end)
	if not okM or meta == nil then return true, nil end
	return true, plainMeta(meta)
end

-- Writes every line's record and meta. Returns ok, the error, the
-- entry's bytes and checksum.
function occlog.store(gui, st, meta)
	local data, bytes, sum = occlog.toSave(st, meta)
	data.meta.bytes, data.meta.checksum, data.meta.lines = bytes, sum, occlog.count(st)
	local g = guiOf(gui)
	if g == nil then return false, "no api.gui.game", bytes, sum end
	local ok, err = pcall(function() g.setGuiSaveData(occlog.KEY, data) end)
	if ok then st.unsaved = false end
	return ok, (not ok) and tostring(err) or nil, bytes, sum
end

return occlog
