-- Bus Hub Planner: buses and trams switched on lines that run vehicles
-- (spec 11.87). What there is to buy and to sell, which vehicle may be sold,
-- and the chain of one line: one vehicle bought, then one of the old kind
-- sold, so wherever it stops the line keeps vehicles that can run it.
-- game_build.lua makes and rewrites the lines round it, model.lua asks
-- before it.
--
-- A group in the middle of it has a mark, g.switch: targets ({ [k] = n }: how
-- many vehicles its lines 1 and 2 had when it began), added ({ [k] = n }: those
-- of the old kind agreed to at a later press, come since or not to be sold
-- before, and what kindswitch.fill moves between the lines), counted ({ [v] = true }: the vehicles in either, and those bought
-- for them) and left ({ [v] = "late" | "unsold" }: those not in them when it
-- stopped). By the line's place, not its id: a line deleted on the way and
-- made again goes on with its number. Counted from now instead, a press after
-- a stop would buy for the vehicles bought before; not counting one that came
-- later, it would be sold with none bought for it, and the line could end with
-- no vehicle at all.
local read = require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_read.lua"
local planMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/plan.lua"

local kindswitch = {}

-- protectedReader(): a function that reads the entities base keeps from being
-- sold through the window open now, also once that one is closed: the table,
-- nil when the window has none, false when it has one that does not read.
-- ui.lua gives it.
kindswitch.env = { protectedReader = function() return function() return nil end end }

-- What a switch holds its vehicles back by, taken when it is worked out for
-- the player's question and kept to its end, the planner open or closed (a
-- build goes on without it): a function that gives kindswitch.judge's
-- protected. The table as it is at each call, so one protected meanwhile stays
-- too; not to be read any more: the copy made here. nil (nothing held back, as
-- base's own menus) only where the window had no table to begin with.
function kindswitch.guard()
	local okR, reader = pcall(kindswitch.env.protectedReader)
	local function now()
		if not okR or type(reader) ~= "function" then return false end
		local ok, p = pcall(reader)
		if not ok then return false end
		return p
	end
	local first = now()
	if first == nil then return function() return nil end end
	local copy = false
	if type(first) == "table" then
		copy = {}
		for v, x in pairs(first) do copy[v] = x end
	end
	return function()
		local p = now()
		return type(p) == "table" and p or copy
	end
end

local function other(kind) return kind == "tram" and "bus" or "tram" end

local function isLine(l) return l ~= nil and read.exists(l) and read.comp(l, "LINE") ~= nil end

-- What vehicle v is to a switch away from kind from: "old" (it may be sold),
-- "new" (of the other kind), "unsold" (another's, protected, no passengers',
-- or not told for certain: it stays). protected: a guard's answer
-- (kindswitch.guard), false: which ones are is not known, so none is sold.
function kindswitch.judge(v, from, protected)
	local ok, f = pcall(read.vehicleFacts, v)
	if not ok or type(f) ~= "table" then return "unsold" end
	if f.kind == other(from) then return "new" end
	if f.kind ~= from or not f.mine or not f.passenger then return "unsold" end
	if protected == false then return "unsold" end
	if type(protected) == "table" and protected[v] ~= nil and protected[v] ~= false then return "unsold" end
	return "old"
end

-- A line's vehicles for a switch to kind to: { old, new, unsold (ids) },
-- without those of gone (sold or moved here already: the game's list may not
-- have it yet); unread when the list did not read. agreed: { [v] = true }, the
-- vehicles the player was told would be sold; the others of the old kind are
-- in late then, not in old. nil: no question yet.
function kindswitch.survey(line, to, protected, gone, agreed)
	local out = { old = {}, new = {}, unsold = {}, late = {} }
	local ok, vs = pcall(read.lineVehicleIds, line)
	if not ok or type(vs) ~= "table" then
		read.log("switch:vehicles:" .. tostring(line), "a line's vehicles not read, its buses and trams left as they are: "
			.. tostring(vs), "warn", { what = "read.lineVehicleIds (the switch between buses and trams)", line = line,
			got = tostring(vs) })
		out.unread = true
		return out
	end
	for _, v in ipairs(vs) do
		if not (gone and gone[v]) then
			local is = kindswitch.judge(v, other(to), protected)
			local list = out[is == "old" and agreed and not agreed[v] and "late" or is]
			list[#list + 1] = v
		end
	end
	return out
end

-- The numbers of a mark's (or a work's) lines, what was added in them.
function kindswitch.targets(mark)
	local out = {}
	for k, t in pairs(mark.targets) do out[k] = t end
	for k, t in pairs(mark.added or {}) do out[k] = (out[k] or 0) + t end
	return out
end

-- How many vehicles line k of n is to have, by mark's numbers.
function kindswitch.target(mark, k, n)
	local all = kindswitch.targets(mark)
	if n == 1 then
		local sum = 0
		for _, t in pairs(all) do sum = sum + t end
		return sum
	end
	-- (a line the group did not have: as many as its other, and its own added)
	if mark.targets[k] == nil then return (all[3 - k] or 0) + (all[k] or 0) end
	return all[k]
end

-- Gives each of the count lines that has vehicles of the old kind to sell and
-- none of the new one a number of 1 at least, in mark.added: with 0 (those were
-- sent there since it began) nothing would be bought for it, and its last one
-- never be sold. Taken from the other line where that is short of more than it
-- has to sell (they were counted there), else one more. have, old: { [k] = n },
-- the vehicles of the new kind and those to sell; none for a line to make.
function kindswitch.fill(mark, count, have, old)
	for k = 1, count do
		if (old[k] or 0) > 0 and (have[k] or 0) == 0 and kindswitch.target(mark, k, count) < 1 then
			local from = 3 - k
			local spare = from <= count and have[from] ~= nil
				and kindswitch.target(mark, from, count) > have[from] + (old[from] or 0)
			mark.added[k] = (mark.added[k] or 0) + 1
			if spare then mark.added[from] = (mark.added[from] or 0) - 1 end
		end
	end
end

-- What the switch of group g has to do, nil for a group with none: { group,
-- to, from, buy, sell, unsold, late (counts), n (the vehicles its lines are to
-- have), unread, targets, added, counted (the mark's once it is begun), left,
-- lines = { [k] = { k, line (nil: to make), target, need, sell, unsold, move
-- (ids: vehicles of the new kind on the line that goes) } } }. A group is
-- switched when its kind is another than its lines were made for and vehicles
-- of that one run, or when an earlier switch stopped on the way (g.switch).
-- gone, agreed: kindswitch.survey's. One come late is not in the target
-- either: the next press tells of it, and of another to buy for it.
function kindswitch.work(state, g, protected, gone, agreed)
	if type(g) ~= "table" or not g.built then return nil end
	local mark = type(g.switch) == "table" and g.switch or nil
	if not mark then
		local mode = false
		for _, d in ipairs(planMod.builtDiff(state, g) or {}) do if d == "mode" then mode = true end end
		if not mode then return nil end
	end
	local to = planMod.mode(g)
	local surveys, had, unread, olds, late = {}, {}, false, 0, 0
	local added, counted, left = {}, {}, {}
	for k, n in pairs(mark and mark.added or {}) do added[k] = n end
	for v in pairs(mark and mark.counted or {}) do counted[v] = true end
	for k = 1, #(g.lines or {}) do
		if isLine(g.lines[k]) then
			local s = kindswitch.survey(g.lines[k], to, protected, gone, agreed)
			surveys[#surveys + 1] = { k = k, line = g.lines[k], s = s }
			had[k] = #s.old + #s.new
			for _, v in ipairs(s.old) do
				if mark and not counted[v] then added[k] = (added[k] or 0) + 1 end
				counted[v] = true
			end
			for _, v in ipairs(s.new) do
				-- (of the kind it is turned back to: one it left before is a
				-- vehicle more. Another was put here in place of an old one)
				if mark and not counted[v] and mark.left and mark.left[v] then added[k] = (added[k] or 0) + 1 end
				counted[v] = true
			end
			for _, v in ipairs(s.late) do left[v] = "late" end
			for _, v in ipairs(s.unsold) do left[v] = "unsold" end
			olds, late = olds + #s.old + #s.unsold + #s.late, late + #s.late
			unread = unread or s.unread == true
		end
	end
	if not mark and olds == 0 and not unread then return nil end
	local targets = mark and mark.targets or had
	local count = planMod.lineCount(g.kind)
	local out = { group = g.id, to = to, from = other(to), buy = 0, sell = 0, unsold = 0, late = late, n = 0, unread = unread or nil,
		targets = targets, added = added, counted = counted, left = left, lines = {} }
	for k = 1, count do
		out.lines[k] = { k = k, sell = {}, unsold = {}, move = {}, have = 0 }
	end
	for _, x in ipairs(surveys) do
		local it = out.lines[x.k]
		if it then
			it.line = x.line
			it.have = it.have + #x.s.new
		else
			-- (the line that goes: its own are sold first, those of the new
			-- kind go over to the line that stays)
			it = out.lines[1]
			for _, v in ipairs(x.s.new) do it.move[#it.move + 1] = { v = v, line = x.line } end
			it.have = it.have + #x.s.new
		end
		for i, v in ipairs(x.s.old) do
			if x.k > count then table.insert(it.sell, i, v) else it.sell[#it.sell + 1] = v end
		end
		for _, v in ipairs(x.s.unsold) do it.unsold[#it.unsold + 1] = v end
	end
	local have, old = {}, {}
	for k, it in ipairs(out.lines) do if it.line then have[k], old[k] = it.have, #it.sell end end
	kindswitch.fill(out, count, have, old)
	for k, it in ipairs(out.lines) do
		it.target = kindswitch.target(out, k, count)
		it.need = math.max(0, it.target - it.have)
		out.buy, out.sell, out.unsold, out.n = out.buy + it.need, out.sell + #it.sell, out.unsold + #it.unsold,
			out.n + it.target
	end
	return out
end

-- What a work would do as a text: another text, another thing to do. (The
-- vehicles in the order of their ids: the game's list has no order to keep.)
function kindswitch.print(w)
	local parts = { tostring(w.group), w.to }
	for _, it in ipairs(w.lines) do
		local ids = {}
		for i, v in ipairs(it.sell) do ids[i] = v end
		table.sort(ids)
		parts[#parts + 1] = string.format("%s:%d:%s", tostring(it.line), it.need, table.concat(ids, "+"))
	end
	return table.concat(parts, "/")
end

-- Why a vehicle to sell is not (nil: it may be sold now): "gone" (on none of
-- lines any more), "unsold" (kindswitch.judge's); and the line it is on. Read
-- anew before each sale: it cannot be taken back. protected: judge's.
function kindswitch.blocked(v, lines, from, protected)
	local on = nil
	for _, l in ipairs(lines) do
		local ok, vs = pcall(read.lineVehicleIds, l)
		for _, x in ipairs(ok and type(vs) == "table" and vs or {}) do if x == v then on = on or l end end
	end
	if not on then return "gone" end
	local is = kindswitch.judge(v, from, protected)
	if is ~= "old" then return "unsold", on end
	return nil, on
end

-- Whether a vehicle of kind runs on line: by its list, or one of got (bought
-- for it or moved to it just now: the list may not have it yet).
local function runs(line, kind, run, got)
	if #kindswitch.survey(line, kind, nil, run.gone).new > 0 then return true end
	for _, v in ipairs(got or {}) do
		local ok, f = pcall(read.vehicleFacts, v)
		if ok and type(f) == "table" and f.kind == kind and (f.line == nil or f.line == line) then return true end
	end
	return false
end

-- Whether v is the last one that keeps its line on running: no other of the
-- old kind there, and none of the new one (on a line that goes: none on the
-- one that stays, for which its vehicles are changed).
local function last(v, on, o)
	local s = kindswitch.survey(on, other(o.run.from), nil, o.run.gone)
	for _, list in ipairs({ s.old, s.unsold }) do
		for _, x in ipairs(list) do if x ~= v then return false end end
	end
	local stays = false
	for _, l in pairs(o.run.stay) do stays = stays or l == on end
	local line = stays and on or o.line
	return not runs(line, other(o.run.from), o.run, line == o.line and o.item.got)
end

-- One line's chain. o: game_build's line to buy for ({ g, name, k, kind (the
-- new one), line, row, want, seqLen, x, y, at }) with item (work's line) and
-- run ({ lines (the group's in the game), stay (those it goes on with), gone
-- (sold), moved, from, guard (kindswitch.guard's), count (fn(v): one bought,
-- into the mark) }). ctx: progress, noteBuy, noteSell; result: a build's
-- counts; sink: the purchases' failures. Only item.sell's are sold, told to
-- the player before, and one just bought that its line does not take.
-- Whatever stops it is in item.why; next() always.
function kindswitch.chain(build, o, ctx, result, sink, next)
	local item, run = o.item, o.run
	item.bought, item.sold, item.got = item.bought or 0, item.sold or 0, item.got or {}
	-- an answer's own work: an error in it must not leave the build waiting
	local function safely(fn)
		local ok, err = pcall(fn)
		if ok then return true end
		read.log("switch:" .. tostring(err), "switching a line stopped on an error: " .. tostring(err), "warn",
			{ what = "the chain of purchases and sales", line = o.line, group = o.g.id, got = tostring(err) })
		item.why, result.buyError, result.reason = "error", tostring(err), result.reason or "error"
		return false
	end
	local function sell(v, line, done)
		build.sellVehicle(v, function(ok)
			local went = safely(function()
				if ok then
					run.gone[v] = true
					result.sold = (result.sold or 0) + 1
				end
				if ctx.noteSell then ctx.noteSell(line) end
			end)
			done(ok and went)
		end, line)
	end
	local buyNext, sellNext

	-- one of the old kind; none: more: true goes on with the purchases,
	-- false ends the chain
	function sellNext(more)
		local v = item.sell[1]
		if v == nil then
			if more then return buyNext() end
			return next()
		end
		local why, line = kindswitch.blocked(v, run.lines, run.from, run.guard())
		if why then
			table.remove(item.sell, 1)
			return sellNext(more)
		end
		-- (the new ones sold or sent off meanwhile: the next press buys again)
		if last(v, line, o) then
			item.why = "last"
			return next()
		end
		sell(v, line, function(ok)
			if item.why then return next() end
			if not ok then
				item.why = "sell"
				return next()
			end
			item.sold = item.sold + 1
			table.remove(item.sell, 1)
			if item.need > 0 then return buyNext() end
			sellNext(false)
		end)
	end

	function buyNext()
		if item.need <= 0 then return sellNext(false) end
		if not o.row then
			item.why = "consist"
			build.missing(result, o.kind, item.need, o.kind == "tram" and "none" or "nobus")
			return next()
		end
		if ctx.progress then ctx.progress(o.kind == "tram" and "BHP_PROGRESS_TRAM" or "BHP_PROGRESS_BUS", { name = o.name }, o.g) end
		-- (spread over the line as a build's)
		local at = math.floor((item.target - item.need) * o.seqLen / math.max(item.target, 1)) % math.max(o.seqLen, 1)
		build.buyConsist(o.kind, o.line, o.row, at, o.x, o.y, function(ok, why, info)
			info = type(info) == "table" and info or {}
			if not safely(function()
				-- (also one its line did not take: put there by hand later, it
				-- stands for the one it was bought for)
				if type(info.vehicle) == "number" and info.vehicle >= 0 then
					run.count(info.vehicle)
					if ok then item.got[#item.got + 1] = info.vehicle end
				end
				if ctx.noteBuy then ctx.noteBuy(o.g, o.k, o.row, ok, why, info) end
				if ok then
					item.bought, item.need = item.bought + 1, item.need - 1
					result.bought = result.bought + 1
					if o.kind == "tram" then result.boughtTrams = result.boughtTrams + 1 end
				else
					item.why = why
					-- (no depot: told by the switch's own words, as the
					-- build's send the player to 1 編成増やす)
					if why ~= "nodepot" then build.missing(result, o.kind, item.need, why) end
				end
			end) then return next() end
			if ok then return sellNext(true) end
			local v = info.vehicle
			if why ~= "setline" or type(v) ~= "number" or v < 0 then return next() end
			-- bought, but its line does not take it: sold at once (the game
			-- gives the whole price back for one just bought), or it would
			-- stand in the depot and cost
			if kindswitch.judge(v, o.kind, run.guard()) ~= "old" then
				item.stuck = (item.stuck or 0) + 1
				return next()
			end
			sell(v, o.line, function(gone)
				if not gone then item.stuck = (item.stuck or 0) + 1 end
				next()
			end)
		end, sink, o.at)
	end

	-- the new kind's of the line that goes, over to the one that stays
	local function moveNext()
		local x = table.remove(item.move, 1)
		if not x then return buyNext() end
		build.setVehicleLine(x.v, o.line, function(ok)
			if not safely(function()
				if ok then
					run.moved[x.v] = true
					item.got[#item.got + 1] = x.v
				end
				if ctx.noteSell then
					ctx.noteSell(x.line)
					ctx.noteSell(o.line)
				end
			end) then return next() end
			if not ok then
				item.why = "move"
				return next()
			end
			moveNext()
		end, x.line)
	end
	moveNext()
end

return kindswitch
