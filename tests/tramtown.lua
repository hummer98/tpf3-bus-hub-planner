-- A town's lanes as game_read.readLanes reads them with req.trams (spec
-- 11.44), for the tests of the trams' graph: streets between named
-- junctions, the junctions' turns, a U-turn at a dead end, platforms on
-- the kerb lanes. The forms are the game's as measured (2026-12-13):
-- street lanes run between nodes { junction, i }, two-way lanes are 2 m to
-- the right of their own way (offset -2), a track-only street's dead end has
-- no lane at all, a turn has TRAM where both its streets have.
local town = {}

-- A Vec2f as the game hands it: userdata with x and y, and an exception on
-- any other field (z: "GetEntryOrNil: Exception calling std::stoi", a
-- minidump each, measured 2026-12-13, BUG.md BHP-94). town.badReads counts
-- them, as a pcall round the read hides the error.
town.badReads = 0
function town.vec2f(x, y)
	local u = newproxy(true)
	getmetatable(u).__index = function(_, k)
		if k == "x" then return x end
		if k == "y" then return y end
		town.badReads = town.badReads + 1
		error("std::exception: Vec2f has no " .. tostring(k), 0)
	end
	return u
end

-- nodes: { [id] = { x, y } }; streets: { { id, node0, node1, tram = nil |
-- "both" | "only" (trams alone), oneway = true (node0 -> node1), lanes =
-- n a way (1), con = true, speed, noJoin = true (its junctions have no
-- road lane to another street), length, double = true (two tram lanes a
-- way), node0Only.. } }; stops: { { entity, edge, t, sides = nil | "fwd" |
-- "back" } } platform nodes { edge, 100 + 10 * k + side (0 fwd, 1 back) }.
-- A stop's swapped goes on to its platforms (town.sides).
-- extra: entities appended. Returns r (readLanes' form), streets (as
-- game_read.streets has them) and platforms ({ [entity] = { fwd, back } =
-- { entity, index } }).
function town.make(nodes, streets, stops, extra)
	local r = { entities = {}, failed = {}, searches = 0, trams = true }
	local out, at, platforms = {}, {}, {}
	local count = {}
	local function nextIndex(n)
		count[n] = (count[n] or 0) + 1
		return count[n] - 1
	end
	for _, s in ipairs(streets) do
		local a, b = nodes[s.node0], nodes[s.node1]
		local dx, dy = b[1] - a[1], b[2] - a[2]
		local len = s.length or math.sqrt(dx * dx + dy * dy)
		local list = {}
		local n = s.lanes or 1
		for _, fwd in ipairs({ true, false }) do
			if fwd or not s.oneway then
				-- the kerb lane first: 1 the outermost
				for k = 1, n do
					local from, to = fwd and s.node0 or s.node1, fwd and s.node1 or s.node0
					local kerb = k == 1
					local tram = (s.tram == "both" and (kerb or s.double == true)) or s.tram == "only"
						or (s.tram == "fwd" and fwd and kerb)
					local road = s.tram ~= "only"
					local off = s.oneway and ((n + 1) / 2 - k) * -4 or -(2 + (n - k) * 4)
					local pts = { { E = from, I = nextIndex(from), at = 0 } }
					if kerb then
						for j, st in ipairs(stops or {}) do
							if st.edge == s.id and not (st.sides == "fwd" and not fwd) and not (st.sides == "back" and fwd) then
								local I = 100 + 10 * j + (fwd and 0 or 1)
								platforms[st.entity] = platforms[st.entity] or { swapped = st.swapped }
								platforms[st.entity][fwd and "fwd" or "back"] = { entity = s.id, index = I }
								pts[#pts + 1] = { E = s.id, I = I, at = fwd and st.t or 1 - st.t }
							end
						end
						table.sort(pts, function(x, y) return x.at < y.at end)
					end
					pts[#pts + 1] = { E = to, I = nextIndex(to), at = 1 }
					for i = 1, #pts - 1 do
						local function xy(t)
							if not fwd then t = 1 - t end
							return a[1] + dx * t, a[2] + dy * t
						end
						local x0, y0 = xy(pts[i].at)
						local x1, y1 = xy(pts[i + 1].at)
						list[#list + 1] = { index = #list, fromE = pts[i].E, fromI = pts[i].I, toE = pts[i + 1].E,
							toI = pts[i + 1].I, length = (pts[i + 1].at - pts[i].at) * len, speed = s.speed or 13.89,
							curve = s.speed or 13.89, offset = off, forward = true, bus = road, road = road, tram = tram,
							x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
					end
					local line = { street = s, kerb = kerb, tram = tram, road = road, first = pts[1].I, last = pts[#pts].I }
					at[from], at[to] = at[from] or { ins = {}, outs = {} }, at[to] or { ins = {}, outs = {} }
					table.insert(at[from].outs, line)
					table.insert(at[to].ins, line)
				end
			end
		end
		r.entities[#r.entities + 1] = { entity = s.id, kind = "street", lanes = list, mouth = s.mouth }
		local track = (s.tram == "both" or s.tram == "only") and "electric" or "none"
		out[#out + 1] = { id = s.id, node0 = s.node0, node1 = s.node1, x0 = a[1], y0 = a[2], x1 = b[1], y1 = b[2],
			free = s.con ~= true, dir = s.oneway and 1 or 0, road = s.tram ~= "only", tram = track ~= "none", track = track,
			con = s.con == true }
	end
	local ids = {}
	for n in pairs(at) do ids[#ids + 1] = n end
	table.sort(ids)
	for _, n in ipairs(ids) do
		local list, seen, many = {}, nil, false
		for _, l in ipairs(at[n].ins) do
			if seen ~= nil and seen ~= l.street.id then many = true end
			seen = seen or l.street.id
		end
		for _, l in ipairs(at[n].outs) do
			if seen ~= nil and seen ~= l.street.id then many = true end
			seen = seen or l.street.id
		end
		for _, a in ipairs(at[n].ins) do
			for _, b in ipairs(at[n].outs) do
				local turn = a.street.id == b.street.id
				local road = a.road and b.road and not (not turn and (a.street.noJoin or b.street.noJoin))
				local tram = a.tram and b.tram
				-- a track-only street's dead end: no lane
				local none = turn and (many or not a.road)
				if not none and (road or tram) then
					list[#list + 1] = { index = #list, fromE = n, fromI = a.last, toE = n, toI = b.first, length = 10,
						speed = 13.89, curve = 8, offset = 0, forward = true, bus = road, road = road, tram = tram }
				end
			end
		end
		r.entities[#r.entities + 1] = { entity = n, kind = "node", lanes = list }
	end
	for _, x in ipairs(extra or {}) do r.entities[#r.entities + 1] = x end
	return r, out, platforms
end

-- The platforms of a stop (town.make's) in the order of its group's
-- stations: the way node0 -> node1 first, back second; the other way round
-- when swapped. false for a side it has not.
function town.sides(p)
	local a, b = p and p.fwd or false, p and p.back or false
	if p and p.swapped then a, b = b, a end
	return { a, b }
end

-- The street id laid again with track as the game does it: a new id (now)
-- between the same nodes, its stops' platforms with it on nodes of the same
-- index, and each stop's two stations changed places in their group
-- (measured 2026-12-13, BUG.md BHP-95: 8998:1 of station 1 is 9177:1 of
-- station 0 after, 8998:3 of station 0 is 9177:3 of station 1; 9210:4 ->
-- 9014:4, 9195:5 -> 4745:5 the same). keep: the stations stay in their
-- places (not seen in the game: nothing may hang on the change). defs,
-- stops: town.make's. False when there is no such street.
function town.relay(defs, stops, id, now, keep)
	for _, d in ipairs(defs) do
		if d.id == id then
			d.id, d.tram = now, "both"
			for _, s in ipairs(stops) do
				if s.edge == id then
					s.edge = now
					if not keep then s.swapped = not s.swapped end
				end
			end
			return true
		end
	end
	return false
end

-- The lanes of streets as game_read.readLanes reads them: a lane each way
-- a street, cut at the platform of each stop on it (terms: { entity, edge,
-- t }, its vehicle nodes { stop, 0 } forward = node0 -> node1, { stop, 1 }
-- backward, as lanePaths and withVanilla have them); at a junction (the
-- street node) a lane of the street ends at { node, 2k } and the next
-- starts at { node, 2k + 1 } (k: the street's place there), and the
-- junction's turning lanes (kind "node", 10 m) join every street in to
-- every other street out (back the same street only at a dead end), as
-- lanePaths runs. opts: speed (by street id, m/s), skip (stops left out:
-- their platforms in no lane), extra (entities added). A lane takes buses
-- and other road vehicles unless its street's road is false, trams when the
-- street has track (game_read.streets' tram and track); a turn what both its
-- streets take, and back at a dead end only on a road street.
function town.laneRead(streets, terms, opts)
	opts = opts or {}
	local at, order = {}, {}
	local byId = {}
	local function trams(e) return e.tram == true or (e.track ~= nil and e.track ~= "none") end
	for _, e in ipairs(streets) do
		byId[e.id] = e
		for _, n in ipairs({ e.node0, e.node1 }) do
			if not at[n] then at[n] = {}; order[#order + 1] = n end
			table.insert(at[n], e.id)
		end
	end
	local function place(n, id)
		for k, x in ipairs(at[n]) do if x == id then return k - 1 end end
	end
	local ents = {}
	for _, e in ipairs(streets) do
		local len = math.sqrt((e.x1 - e.x0) ^ 2 + (e.y1 - e.y0) ^ 2)
		local speed = opts.speed and opts.speed[e.id] or 13.89
		local list = {}
		for _, fwd in ipairs({ true, false }) do
			local a, b = fwd and e.node0 or e.node1, fwd and e.node1 or e.node0
			local pts = { { E = a, I = place(a, e.id) * 2 + 1, at = 0 } }
			local on = {}
			for _, t in ipairs(terms) do
				if t.edge == e.id and not (opts.skip and opts.skip[t.entity]) then
					on[#on + 1] = { E = t.entity, I = fwd and 0 or 1, at = fwd and t.t or 1 - t.t }
				end
			end
			table.sort(on, function(x, y) return x.at < y.at end)
			for _, o in ipairs(on) do pts[#pts + 1] = o end
			pts[#pts + 1] = { E = b, I = place(b, e.id) * 2, at = 1 }
			for i = 1, #pts - 1 do
				list[#list + 1] = { index = #list, fromE = pts[i].E, fromI = pts[i].I, toE = pts[i + 1].E, toI = pts[i + 1].I,
					length = (pts[i + 1].at - pts[i].at) * len, speed = speed, curve = speed, offset = -2,
					forward = true, bus = e.road ~= false, road = e.road ~= false, tram = trams(e) }
				local x, y = list[#list], pts
				local sx, sy, dx, dy = fwd and e.x0 or e.x1, fwd and e.y0 or e.y1, e.x1 - e.x0, e.y1 - e.y0
				if not fwd then dx, dy = -dx, -dy end
				x.x0, x.y0 = sx + dx * y[i].at, sy + dy * y[i].at
				x.x1, x.y1 = sx + dx * y[i + 1].at, sy + dy * y[i + 1].at
			end
		end
		ents[#ents + 1] = { entity = e.id, kind = "street", lanes = list }
	end
	for _, n in ipairs(order) do
		local list, streetsAt = {}, at[n]
		for ki, a in ipairs(streetsAt) do
			for ko, b in ipairs(streetsAt) do
				local road = byId[a].road ~= false and byId[b].road ~= false
				local tram = trams(byId[a]) and trams(byId[b])
				if (a ~= b or (#streetsAt == 1 and road)) and (road or tram) then
					list[#list + 1] = { index = #list, fromE = n, fromI = (ki - 1) * 2, toE = n, toI = (ko - 1) * 2 + 1,
						length = 10, speed = 13.89, curve = 8, offset = 0, forward = true, bus = road, road = road, tram = tram }
				end
			end
		end
		ents[#ents + 1] = { entity = n, kind = "node", lanes = list }
	end
	for _, x in ipairs(opts.extra or {}) do ents[#ents + 1] = x end
	return { entities = ents, failed = {}, searches = 0, trams = true }
end

-- Runs fn with read.readLanes (the tests' game_read) answering the lanes of
-- m's streets as they are then (laneRead), so a tram group gets ways of its
-- own; put back after. Returns nothing: an error of fn is raised.
function town.withLanes(read, m, terms, fn, ...)
	local keep = read.readLanes
	read.readLanes = function() return town.laneRead(m.snap.streets, terms) end
	local ok, err = pcall(fn, ...)
	read.readLanes = keep
	if not ok then error(err, 0) end
end

return town
