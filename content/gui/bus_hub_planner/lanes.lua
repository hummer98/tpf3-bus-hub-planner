-- Bus Hub Planner: the lane graph of a town, the ground BHP's own search
-- picks the ways of a "BHP" bus group on (spec 5.7 1,
-- 11.36). Pure Lua: game_read.readLanes reads the lanes from the
-- game as plain numbers, this file makes the graph of them.
--
-- "A lane is an edge": every lane that takes buses (TRANSPORT_NETWORK's
-- edges whose transportModes has BUS) of the town's streets, of the
-- junctions at their ends (a junction's turning lane is one edge of its
-- own), and of the stations of the hub's bus terminal and of the plan's
-- terminal stops with the parts tying their platforms to their mouths
-- (an entity with neither BASE_NODE nor BASE_EDGE, an e2e's
-- 31567). A lane runs from its conns[1] to its conns[2] [計測]: a one-way
-- street has no lane
-- the other way, so the graph keeps it.
--
-- The nodes are the transport network's nodes, a NodeId { entity, index }
-- that the game hands as userdata: each is keyed here by one number
-- (lanes.nodeKey), never by the userdata: those compare by identity, so
-- two reads of one node would be two nodes [推測].
--
-- A tram group's ways are picked on a graph of its own (lanes.tramGraph,
-- spec 5.7 7, 11.44): the lanes trams take now, and those
-- they will once BHP laid its track.
local lanes = {}

local P = "hummer_bus_hub_planner::/gui/bus_hub_planner/"
local coverage = require(P .. "coverage.lua")
local roads = require(P .. "roads.lua")
local weights = require(P .. "weights.lua")

-- a node's key: entity * INDEX_SPAN + index; an index past it is no node
-- (a node of a station's network reached 93 in an e2e)
lanes.INDEX_SPAN = 65536
-- the entities' kinds, as game_read.readLanes names them
lanes.KINDS = { street = true, node = true, station = true, part = true }

-- A plain number, else nil (nil, NaN, a text, a userdata).
function lanes.num(v)
	if type(v) ~= "number" or v ~= v then return nil end
	return v
end

local function whole(v)
	v = lanes.num(v)
	if v == nil or v % 1 ~= 0 or v < 0 then return nil end
	return v
end

local function finite(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- The number a NodeId { entity, index } is keyed by; nil when either is no
-- whole number (or the index is past INDEX_SPAN).
function lanes.nodeKey(entity, index)
	local e, i = whole(entity), whole(index)
	if e == nil or i == nil or i >= lanes.INDEX_SPAN then return nil end
	return e * lanes.INDEX_SPAN + i
end

-- The entity and index of a key (nodeKey's).
function lanes.nodeOf(key)
	if lanes.num(key) == nil then return nil end
	local i = key % lanes.INDEX_SPAN
	return (key - i) / lanes.INDEX_SPAN, i
end

-- The graph of what game_read.readLanes read (r: { entities = { { entity,
-- kind, lanes = { { index, fromE, fromI, toE, toI, length, speed, curve,
-- offset, forward } } } }, failed = { entity } }; nil, a junk r or junk
-- parts give an empty graph or are left out):
--   edges[i] = { from, to (node keys), entity, index (the lane's 0-based
--     index in its entity's TRANSPORT_NETWORK edges: EdgeId's), kind,
--     length, speed (speedLimit), curve (curveSpeedLimit), offset,
--     forward (forwardOnly) } -- a value that did not read is nil; the
--     costs (stage 4) guard them
--   out[key], into[key]: the edges leaving / reaching the node (indices)
--   nodes: how many nodes; entities[kind]: how many entities of each kind
--   with a lane; bad: lanes left out (their conns did not read); loops:
--   lanes from a node to itself (kept: a cost of 0 or more adds nothing
--   to a search) [補った点]
-- Each entity once (the first of a repeat). A lane read for the trams only
-- (bus false: readLanes' req.trams) is not in it.
function lanes.build(r)
	local g = { edges = {}, out = {}, into = {}, nodes = 0, bad = 0, loops = 0,
		entities = { street = 0, node = 0, station = 0, part = 0 } }
	if type(r) ~= "table" or type(r.entities) ~= "table" then return g end
	local seen = {}
	local function node(key)
		if g.out[key] == nil then
			g.out[key], g.into[key] = {}, {}
			g.nodes = g.nodes + 1
		end
	end
	for _, ent in ipairs(r.entities) do
		local e = type(ent) == "table" and whole(ent.entity) or nil
		local kind = type(ent) == "table" and lanes.KINDS[ent.kind] and ent.kind or nil
		if e ~= nil and kind ~= nil and not seen[e] and type(ent.lanes) == "table" then
			seen[e] = true
			local any = false
			for _, l in ipairs(ent.lanes) do if not (type(l) == "table" and l.bus == false) then
				local from = type(l) == "table" and lanes.nodeKey(l.fromE, l.fromI) or nil
				local to = type(l) == "table" and lanes.nodeKey(l.toE, l.toI) or nil
				local index = type(l) == "table" and whole(l.index) or nil
				if from == nil or to == nil or index == nil then
					g.bad = g.bad + 1
				else
					node(from)
					node(to)
					local i = #g.edges + 1
					g.edges[i] = { from = from, to = to, entity = e, index = index, kind = kind,
						length = lanes.num(l.length), speed = lanes.num(l.speed), curve = lanes.num(l.curve),
						offset = lanes.num(l.offset), forward = l.forward == true }
					local o, n = g.out[from], g.into[to]
					o[#o + 1] = i
					n[#n + 1] = i
					if from == to then g.loops = g.loops + 1 end
					any = true
				end
			end end
			if any then g.entities[kind] = g.entities[kind] + 1 end
		end
	end
	return g
end

-- What the e2e's state.lanes shows of a graph (counts only): edges, nodes,
-- and of the entities with a lane: streets, junctions, stations, parts;
-- bad, loops. Zeros for nil.
function lanes.summary(g)
	g = type(g) == "table" and g or lanes.build(nil)
	local e = g.entities or {}
	return { edges = #(g.edges or {}), nodes = g.nodes or 0, streets = e.street or 0, junctions = e.node or 0,
		stations = e.station or 0, parts = e.part or 0, bad = g.bad or 0, loops = g.loops or 0 }
end

------------------------------------------------------------------------
-- The graph of the trams (spec 5.7 7, 11.44: the trams' way is
-- searched here, the track laid, then the way settled). The game's own search
-- takes TRAM lanes only, so it has no way over a street BHP is still to lay
-- track on, and BUS answers with U-turns no tram makes.
------------------------------------------------------------------------

-- m: a predicted turn whose length nothing tells (no road lane between its
-- two streets, their ends not read) [補った点]
lanes.TURN_LENGTH = 10
-- the index of a predicted turn that is no lane of the game: past any
-- lane's, so it meets none in waypoints.laneIndex
lanes.MADE_INDEX = 1000000

-- The graph a tram group's ways are searched on, from what
-- game_read.readLanes read with req.trams (r: each lane also bus, road,
-- tram; a street's x0 .. y1; group and mouth on a station's entities) and
-- opts = { streets (as read: { id, con, road }), predict ({ [station
-- group] = true }: a bus terminal BHP gives tram track at the build, spec
-- 5.6), left (the side the town drives on, track.townLeft: for the one-way
-- streets) }. lanes.build's form, each edge also:
--   lay: true on a lane of a street that has no track yet that way (W4
--     counts it, lanes.costs) and on a turn predicted at such a street
--   back: true on a U-turn at a dead end: the only place but a terminal a
--     way turns round in
--   hub: true on a lane of a station in predict and on the turns at its
--     mouths: no tram goes there before the build
-- What is in it (spec 5.7 7):
--   (a) the lanes with TRAM of streets, junctions and stations; a
--     junction's U-turn only at a dead end (a street is never turned on)
--   (b) of a street with no track one way (opts.streets has it, no
--     construction's, road lanes there): the road lane that way where
--     track.laneWants puts the track (the one by the kerb, on the side
--     driven on); a street with two tram lanes
--     one way is left out (track.tramEnds cannot tell which a tram takes)
--   (c) at a junction of such a street, what track.tramJoins joins and the
--     game makes a lane of: from each street's tram lane in to every other
--     street's out, when road vehicles go that way too or one of the two
--     carries trams only [計測 2026-12-13, bhp_tram_measure M2: every such
--     pair of 11 junctions got its TRAM lane]
--   (d) at a dead end of such a street with a road U-turn there, that turn
--     [計測, the same, M1: 7 dead ends of 6 street types; a tram-only
--     street's has no lane at all, so it is none]
--   (e) the stations' TRAM lanes; of a station group in predict its road
--     lanes, its parts' and its mouths' [計測, the same, M3: the BUS lanes
--     before and the TRAM lanes after are the same 78]
-- g.tram: { have (lanes with TRAM), lay (street lanes to lay), turns
-- (turns predicted), deadEnds (places to turn back, there or predicted),
-- hubPredicted (lanes of a station in predict) }. nil, a junk r or a read
-- without trams give a graph with no lane.
function lanes.tramGraph(r, opts)
	opts = type(opts) == "table" and opts or {}
	local g = lanes.build(nil)
	g.tram = { have = 0, lay = 0, turns = 0, deadEnds = 0, hubPredicted = 0 }
	if type(r) ~= "table" or type(r.entities) ~= "table" or r.trams ~= true then return g end
	local predict = type(opts.predict) == "table" and opts.predict or {}
	local streets = {}
	for _, s in ipairs(type(opts.streets) == "table" and opts.streets or {}) do
		if type(s) == "table" and lanes.num(s.id) ~= nil then streets[s.id] = s end
	end
	local function node(key)
		if g.out[key] == nil then
			g.out[key], g.into[key] = {}, {}
			g.nodes = g.nodes + 1
		end
	end
	local any = {}
	local function put(entity, kind, l, from, to, extra)
		node(from)
		node(to)
		local i = #g.edges + 1
		g.edges[i] = { from = from, to = to, entity = entity, index = l.index, kind = kind, length = lanes.num(l.length),
			speed = lanes.num(l.speed), curve = lanes.num(l.curve), offset = lanes.num(l.offset),
			forward = l.forward == true, lay = extra and extra.lay or nil, back = extra and extra.back or nil,
			hub = extra and extra.hub or nil }
		local o, n = g.out[from], g.into[to]
		o[#o + 1] = i
		n[#n + 1] = i
		if from == to then g.loops = g.loops + 1 end
		if not any[entity] then
			any[entity] = true
			g.entities[kind] = g.entities[kind] + 1
		end
	end

	-- the lanes read, with their keys; what does not read is left out
	local ents, seen = {}, {}
	for _, ent in ipairs(r.entities) do
		local e = type(ent) == "table" and whole(ent.entity) or nil
		local kind = type(ent) == "table" and lanes.KINDS[ent.kind] and ent.kind or nil
		if e ~= nil and kind ~= nil and not seen[e] and type(ent.lanes) == "table" then
			seen[e] = true
			local x = { entity = e, kind = kind, lanes = {}, group = ent.group, mouth = ent.mouth }
			for _, l in ipairs(ent.lanes) do
				local from = type(l) == "table" and lanes.nodeKey(l.fromE, l.fromI) or nil
				local to = type(l) == "table" and lanes.nodeKey(l.toE, l.toI) or nil
				if from == nil or to == nil or whole(l.index) == nil then
					g.bad = g.bad + 1
				else
					x.lanes[#x.lanes + 1] = { l = l, from = from, to = to, fromE = l.fromE, toE = l.toE }
				end
			end
			ents[#ents + 1] = x
		end
	end

	-- A street's lanes as lines: a lane cut at stops is several lanes one
	-- after another, each starting at the node the one before ends at (a
	-- junction's node is never both: its own lanes join the streets there).
	local function linesOf(x)
		local byFrom, goesOn, out, used = {}, {}, {}, {}
		for _, t in ipairs(x.lanes) do byFrom[t.from] = byFrom[t.from] or t end
		for _, t in ipairs(x.lanes) do goesOn[t.to] = true end
		for _, t in ipairs(x.lanes) do
			if t.fromE ~= x.entity and not goesOn[t.from] then
				local line = { entity = x.entity, lanes = {}, tram = true, road = true, start = t.from, startE = t.fromE }
				local at = t
				while at ~= nil and not used[at] do
					used[at] = true
					line.lanes[#line.lanes + 1] = at
					if at.l.tram ~= true then line.tram = false end
					if at.l.road ~= true then line.road = false end
					line.stop, line.stopE = at.to, at.toE
					at = byFrom[at.to]
				end
				line.offset = lanes.num(t.l.offset) or 0
				-- whole: it runs from one end of the street to the other
				if #line.lanes > 0 and line.stopE ~= x.entity and line.stopE ~= line.startE then out[#out + 1] = line end
			end
		end
		return out
	end

	-- the streets: (a), (b) and the mouths of (e)
	local arrive, leave = {}, {} -- [junction entity] = the street lines reaching / leaving it
	local reach, starts = {}, {} -- [node key] = the line that ends / starts there
	for _, x in ipairs(ents) do
		if x.kind == "street" then
			local lines = linesOf(x)
			for _, t in ipairs(x.lanes) do
				if t.l.tram == true then
					put(x.entity, x.kind, t.l, t.from, t.to)
					g.tram.have = g.tram.have + 1
				end
			end
			local ways = {}
			for _, ln in ipairs(lines) do
				ways[ln.startE] = ways[ln.startE] or { tram = 0 }
				local w = ways[ln.startE]
				if ln.tram then w.tram = w.tram + 1 end
				if ln.road or ln.tram then w.right = math.min(w.right or ln.offset, ln.offset) end
				if ln.road then w.lines = w.lines or {}; w.lines[#w.lines + 1] = ln end
			end
			-- the lane track.laneWants writes the track on, or the way would
			-- be told on a lane the build gives no track: each way the one by
			-- the kerb, farthest to its own right (the offset is to the left)
			-- with traffic on the right, to its own left with traffic on the
			-- left. On the left (track.trafficLeft): all the lanes of a way are
			-- left of all those of the other, seen along the street, so the two
			-- ways' rightmost offsets add up to more than 0. A one-way street
			-- tells nothing: the town's side (opts.left)
			local onLeft, n, sum = opts.left == true, 0, 0
			for _, w in pairs(ways) do if w.right then n, sum = n + 1, sum + w.right end end
			if n > 1 then onLeft = sum > 0 end
			for _, w in pairs(ways) do
				for _, ln in ipairs(w.lines or {}) do
					if w.kerb == nil or (onLeft and ln.offset > w.kerb.offset)
						or (not onLeft and ln.offset < w.kerb.offset) then w.kerb = ln end
				end
			end
			local double = false
			for _, w in pairs(ways) do if w.tram > 1 then double = true end end
			local s = streets[x.entity]
			local hub = x.mouth ~= nil and predict[x.mouth] == true
			local mayLay = s ~= nil and s.con ~= true and s.road ~= false
			for _, ln in ipairs(lines) do
				local w = ways[ln.startE]
				if not double and w.tram == 0 and w.kerb == ln and (hub or mayLay) then
					ln.made, ln.lay, ln.hub = true, not hub, hub or nil
					for _, t in ipairs(ln.lanes) do
						if t.l.tram ~= true then
							put(x.entity, x.kind, t.l, t.from, t.to, { lay = not hub or nil, hub = hub or nil })
							local k = hub and "hubPredicted" or "lay"
							g.tram[k] = g.tram[k] + 1
						end
					end
				end
				ln.one = w.tram + (ln.made and 1 or 0) == 1
				arrive[ln.stopE], leave[ln.startE] = arrive[ln.stopE] or {}, leave[ln.startE] or {}
				table.insert(arrive[ln.stopE], ln)
				table.insert(leave[ln.startE], ln)
				reach[ln.stop], starts[ln.start] = ln, ln
			end
		end
	end

	-- the junctions, stations and parts
	for _, x in ipairs(ents) do
		local hub = x.group ~= nil and predict[x.group] == true
		if x.kind == "station" or x.kind == "part" then
			for _, t in ipairs(x.lanes) do
				if t.l.tram == true then
					put(x.entity, x.kind, t.l, t.from, t.to)
					g.tram.have = g.tram.have + 1
				elseif hub and t.l.bus == true then
					put(x.entity, x.kind, t.l, t.from, t.to, { hub = true })
					g.tram.hubPredicted = g.tram.hubPredicted + 1
				end
			end
		elseif x.kind == "node" then
			local ins, outs = arrive[x.entity] or {}, leave[x.entity] or {}
			-- a dead end: one street alone, and no lane of one not read
			local only, dead = nil, true
			for _, list in ipairs({ ins, outs }) do
				for _, ln in ipairs(list) do
					if only ~= nil and only ~= ln.entity then dead = false end
					only = only or ln.entity
				end
			end
			-- the turns there, by the two lines they join; road: a road
			-- lane between the two streets, whichever lanes it joins
			local exact, road, trams, uturn = {}, {}, {}, nil
			for _, t in ipairs(x.lanes) do
				local a, b = reach[t.from], starts[t.to]
				if a == nil or b == nil then
					dead = false
				else
					if t.l.road == true then
						local k = a.entity .. ">" .. b.entity
						local had = road[k]
						if had == nil or (lanes.num(t.l.length) or math.huge) < (lanes.num(had.length) or math.huge) then
							road[k] = t.l
						end
					end
					exact[t.from .. ">" .. t.to] = t.l
				end
			end
			dead = dead and only ~= nil
			for _, t in ipairs(x.lanes) do
				local a, b = reach[t.from], starts[t.to]
				local turn = a ~= nil and b ~= nil and a.entity == b.entity
				if t.l.tram == true and (not turn or dead) then
					put(x.entity, x.kind, t.l, t.from, t.to, { back = turn or nil })
					g.tram.have = g.tram.have + 1
					trams[t.from .. ">" .. t.to] = true
					if turn then uturn = true end
				end
			end
			local made = 0
			for _, a in ipairs(ins) do
				for _, b in ipairs(outs) do
					local key = a.stop .. ">" .. b.start
					local tramA, tramB = a.tram or a.made, b.tram or b.made
					if tramA and tramB and a.one and b.one and (a.made or b.made) and not trams[key] then
						local turn = a.entity == b.entity
						local way = road[a.entity .. ">" .. b.entity]
						local ok = (turn and dead and way ~= nil)
							or (not turn and (way ~= nil or not a.road or not b.road))
						if ok then
							local own = exact[key]
							local l = own
							if l == nil then
								-- no lane of the game's is there yet: as long
								-- as the two ends are apart
								made = made + 1
								local p, q = a.lanes[#a.lanes].l, b.lanes[1].l
								local len = nil
								if finite(p.x1) and finite(p.y1) and finite(q.x0) and finite(q.y0) then
									len = math.sqrt((p.x1 - q.x0) ^ 2 + (p.y1 - q.y0) ^ 2)
								end
								l = { index = lanes.MADE_INDEX + made, offset = 0, forward = true,
									length = len or (way and lanes.num(way.length)) or lanes.TURN_LENGTH,
									speed = way and way.speed or p.speed, curve = way and way.curve or nil }
							end
							put(x.entity, x.kind, l, a.stop, b.start, { lay = (a.lay or b.lay) and true or nil, back = turn or nil,
								hub = (a.hub or b.hub) and true or nil })
							g.tram.turns = g.tram.turns + 1
							if turn then uturn = true end
						end
					end
				end
			end
			if uturn then g.tram.deadEnds = g.tram.deadEnds + 1 end
		end
	end
	return g
end

------------------------------------------------------------------------
-- Costs and search (spec 5.7 2・3, 11.36 補った点 1). A way's cost is in
-- seconds: the time it drives plus the corners and the homes (the hub's
-- U-turn is lanes.hubCosts'), each 0 or more. The values (a, the 60 m, the
-- levels' table weights.LEVELS) are 仮: changed once the game is seen
-- (spec 9.4 15).
------------------------------------------------------------------------

-- m/s: a lane whose speedLimit and curveSpeedLimit both do not read
-- (0, nil, NaN) drives at 50 km/h; nothing is divided by 0
lanes.FALLBACK_SPEED = 13.89
-- m/s²: the slowing and speeding up of a bus at a corner [仮]
lanes.ACCEL = 1
-- m: a home counts on the nearest street edge within this [仮]
lanes.HOMES_REACH = 60
-- W2 is seconds per this many residents
lanes.HOMES_PER = 100

-- v when it is a number above 0 that is not infinite, else nil
local function positive(v)
	v = lanes.num(v)
	if v == nil or v <= 0 or v == math.huge then return nil end
	return v
end

-- The speed a bus drives a lane at (m/s): min(speedLimit, curveSpeedLimit,
-- maxSpeed); a limit that does not read is left out, and with neither the
-- lane's limits read FALLBACK_SPEED. maxSpeed nil or no number above 0
-- (the list of consists is empty, spec 3.5 6): no cap of the bus.
function lanes.speedOf(e, maxSpeed)
	local s = type(e) == "table" and positive(e.speed) or nil
	local c = type(e) == "table" and positive(e.curve) or nil
	local v = (s and c) and math.min(s, c) or s or c or lanes.FALLBACK_SPEED
	local m = positive(maxSpeed)
	if m and m < v then v = m end
	return v
end

-- The time lost slowing from v to vc for a corner and back (s):
-- (v − vc)² ÷ (a v); 0 when v ≤ vc or a value does not read (vc below 0
-- too: no corner loses more than slowing to a stop).
function lanes.turnLoss(v, vc, a)
	v, vc, a = positive(v), lanes.num(vc), positive(a) or lanes.ACCEL
	if v == nil or vc == nil or vc < 0 or v <= vc then return 0 end
	return (v - vc) ^ 2 / (a * v)
end

-- How far (x, y) is from the segment of s (x0, y0, x1, y1).
local function segDist(s, x, y)
	local dx, dy = s.x1 - s.x0, s.y1 - s.y0
	local L2 = dx * dx + dy * dy
	local t = L2 > 0 and ((x - s.x0) * dx + (y - s.y0) * dy) / L2 or 0
	t = math.max(0, math.min(1, t))
	local px, py = s.x0 + t * dx, s.y0 + t * dy
	return math.sqrt((x - px) ^ 2 + (y - py) ^ 2)
end

-- The residents of each street edge (spec 5.7 2, 住宅街): every home's
-- people (coverage.peopleIn: its residents, else its capacity) go to the
-- one street edge nearest to it (its x, y) within reach (HOMES_REACH); a
-- home with no street that near counts nowhere. streets: the street
-- edges as read (game_read.streets: { id, x0, y0, x1, y1, road }); a
-- footpath (road = false) and a street whose id or ends do not read take
-- none [補った点: a bus never drives a footpath]. A tie goes to the street
-- first in the list. Returns { [street id] = residents } (nil or junk
-- lists give {}) and { placed, missed = homes with people placed / with
-- no street within reach } for the record (stage 6).
function lanes.homes(streets, buildings, reach)
	reach = positive(reach) or lanes.HOMES_REACH
	local out, grid, stats = {}, {}, { placed = 0, missed = 0 }
	local function cell(v) return math.floor(v / reach) end
	local list = {}
	for _, s in ipairs(type(streets) == "table" and streets or {}) do
		if type(s) == "table" and lanes.num(s.id) ~= nil and s.road ~= false
			and finite(s.x0) and finite(s.y0) and finite(s.x1) and finite(s.y1) then
			list[#list + 1] = s
			local n = #list
			for cx = cell(math.min(s.x0, s.x1)), cell(math.max(s.x0, s.x1)) do
				for cy = cell(math.min(s.y0, s.y1)), cell(math.max(s.y0, s.y1)) do
					local k = cx .. ":" .. cy
					grid[k] = grid[k] or {}
					table.insert(grid[k], n)
				end
			end
		end
	end
	for _, b in ipairs(type(buildings) == "table" and buildings or {}) do
		local people = type(b) == "table" and coverage.peopleIn(b) or 0
		if people > 0 and finite(b.x) and finite(b.y) then
			local best, bestD = nil, nil
			for cx = cell(b.x) - 1, cell(b.x) + 1 do
				for cy = cell(b.y) - 1, cell(b.y) + 1 do
					for _, n in ipairs(grid[cx .. ":" .. cy] or {}) do
						local d = segDist(list[n], b.x, b.y)
						if d <= reach and (bestD == nil or d < bestD or (d == bestD and n < best)) then
							best, bestD = n, d
						end
					end
				end
			end
			if best then
				local id = list[best].id
				out[id] = (out[id] or 0) + people
				stats.placed = stats.placed + 1
			else
				stats.missed = stats.missed + 1
			end
		end
	end
	return out, stats
end

-- The costs of each lane of g (lanes.build's) for one route and bus:
-- opts = { route (weights: the levels of W1, W2; nil or junk is the
-- default's), maxSpeed (m/s, the chosen consist's top speed; nil: none),
-- homes (lanes.homes' { [street id] = residents }), streets (the street
-- edges as read, for the ends of each: the direction of a way's edges) }.
-- On the graph of the trams (lanes.tramGraph's) also track = per lane: W4 ×
-- the lane's time where track is still to lay (spec 5.7 2, 11.44), in total.
-- Returns { time, turn, homes, total = per lane (by g.edges' index; total
-- nil: a lane whose length does not read, left out of the search),
-- noLength = how many such, noSpeed = lanes driven at FALLBACK_SPEED
-- (neither limit read; for the record, stage 6), ends = { [street id] = { node0, node1 } } }.
--   time: length ÷ lanes.speedOf
--   turn: a junction's lane (kind "node") W1 × turnLoss(v, vc), vc its own
--     speed, v the slowest of the street lanes (kind "street", with a
--     length: a station's slow lanes inside it are no street) reaching its
--     start and leaving its end (with one of each, the two: spec 5.7 2's
--     guard for more), capped by maxSpeed; none of them: 0
--   homes: a street's lane W2 × (residents ÷ HOMES_PER) × (its length ÷
--     the length of its line along the edge: the edge's lanes of the same
--     offset, so a lane cut at a stop counts its share and a whole drive
--     along the edge counts the edge once) [補った点: a lane whose offset
--     does not read is its own line]
function lanes.costs(g, opts)
	opts = type(opts) == "table" and opts or {}
	local edges = type(g) == "table" and type(g.edges) == "table" and g.edges or {}
	local into = type(g) == "table" and type(g.into) == "table" and g.into or {}
	local out = type(g) == "table" and type(g.out) == "table" and g.out or {}
	local w1 = weights.value(opts.route, "turn")
	local w2 = weights.value(opts.route, "homes")
	local maxSpeed = positive(opts.maxSpeed)
	local homes = type(opts.homes) == "table" and opts.homes or {}
	local c = { time = {}, turn = {}, homes = {}, total = {}, noLength = 0, noSpeed = 0, ends = {} }
	local w4 = nil
	if type(g) == "table" and type(g.tram) == "table" then
		w4 = weights.value(opts.route, "track")
		c.track = {}
	end
	for _, s in ipairs(type(opts.streets) == "table" and opts.streets or {}) do
		if type(s) == "table" and lanes.num(s.id) ~= nil then c.ends[s.id] = { s.node0, s.node1 } end
	end
	-- the length of each street edge's lines (entity, offset in cm)
	local line = {}
	local function lineKey(e)
		if e.offset == nil then return nil end
		return e.entity .. ":" .. math.floor(e.offset * 100 + 0.5)
	end
	for _, e in ipairs(edges) do
		local len = positive(e.length)
		local k = e.kind == "street" and len and lineKey(e) or nil
		if k then line[k] = (line[k] or 0) + len end
	end
	for i, e in ipairs(edges) do
		local len = lanes.num(e.length)
		if len == nil or len < 0 or len == math.huge then
			c.noLength = c.noLength + 1
		else
			if positive(e.speed) == nil and positive(e.curve) == nil then c.noSpeed = c.noSpeed + 1 end
			local time = len / lanes.speedOf(e, maxSpeed)
			local turn, home = 0, 0
			if e.kind == "node" and w1 > 0 then
				local v = nil
				for _, list in ipairs({ into[e.from] or {}, out[e.to] or {} }) do
					for _, j in ipairs(list) do
						local o = edges[j]
						if j ~= i and o and o.kind == "street" and positive(o.length) then
							local s = lanes.speedOf(o, maxSpeed)
							if v == nil or s < v then v = s end
						end
					end
				end
				if v then turn = w1 * lanes.turnLoss(v, lanes.speedOf(e, maxSpeed)) end
			elseif e.kind == "street" and w2 > 0 and len > 0 then
				local people = positive(homes[e.entity])
				if people then
					local k = lineKey(e)
					local whole = k and line[k] or len
					home = w2 * (people / lanes.HOMES_PER) * (len / whole)
				end
			end
			c.time[i], c.turn[i], c.homes[i] = time, turn, home
			c.total[i] = time + turn + home
			if w4 then
				c.track[i] = e.lay == true and w4 * time or 0
				c.total[i] = c.total[i] + c.track[i]
			end
		end
	end
	return c
end

-- The key of a NodeId as the game hands it (userdata with entity and
-- index) or as a table of them; nil when they do not read. The key is a
-- number (lanes.nodeKey), never the userdata, and not game_read.nodeKey's
-- text "e.i" (model.searchLine's): a leg's arrive given on to the next leg
-- must be turned by this one.
function lanes.keyOf(x)
	if type(x) == "number" then return lanes.num(x) end
	if type(x) ~= "table" and type(x) ~= "userdata" then return nil end
	local ok, e, i = pcall(function() return tonumber(x.entity), tonumber(x.index) end)
	if not ok then return nil end
	return lanes.nodeKey(e, i)
end

-- A node key or a list of them (or of NodeIds) as a set of keys; what does
-- not read is left out.
local function keySet(v)
	local set, any = {}, false
	local function add(x)
		local k = lanes.keyOf(x)
		if k ~= nil then set[k], any = true, true end
	end
	if type(v) == "table" and v.entity == nil then
		for _, x in ipairs(v) do add(x) end
	else
		add(v)
	end
	return set, any
end

local ZERO_KEYS = { "time", "turn", "homes", "hub" }

-- Dijkstra on g with the lanes' costs total (a lane whose total is nil is
-- not driven) from the node keys starts until every key of targets is
-- settled (want: how many) or no node is left. Returns dist, via (the lane
-- each node was reached by) and the targets settled, in the order settled.
local function walk(g, total, starts, targets, want)
	local dist, via, done, heap, settled = {}, {}, {}, {}, {}
	for k in pairs(starts) do
		dist[k] = 0
		roads.heapPush(heap, 0, k)
	end
	while #heap > 0 do
		local top = roads.heapPop(heap)
		local d, n = top[1], top[2]
		if not done[n] and d <= dist[n] then
			done[n] = true
			if targets[n] then
				settled[#settled + 1] = n
				if #settled >= want then break end
			end
			for _, i in ipairs(g.out[n] or {}) do
				local e, w = g.edges[i], total[i]
				if e and w and e.to ~= n and not done[e.to] then
					local nd = d + w
					if dist[e.to] == nil or nd < dist[e.to] then
						dist[e.to], via[e.to] = nd, i
						roads.heapPush(heap, nd, e.to)
					end
				end
			end
		end
	end
	return dist, via, settled
end

-- The answer of the way over the lanes order (places in g.edges) from node
-- key n to arrived, in lanes.search's form.
local function wayOver(g, c, total, order, n, arrived)
	local res = { cost = { time = 0, turn = 0, homes = 0, hub = 0, total = 0 }, from = n, to = arrived,
		lanes = {}, edges = {} }
	local ends = type(c) == "table" and type(c.ends) == "table" and c.ends or {}
	-- the hub's loop entered (lanes.hubCosts' hubEntry): only with them,
	-- so the answer of costs with no hub is as it was
	local entry = type(c) == "table" and type(c.hubEntry) == "table" and c.hubEntry or nil
	if entry then res.hubLoops = 0 end
	-- the trams' graph: what its streets without track add, and the dead
	-- ends it turns back at (turnBack, nil for none)
	local track = type(c) == "table" and type(c.track) == "table" and c.track or nil
	if track then res.cost.track = 0 end
	local run = nil -- the street edge being driven: { id, fromE, toE }
	local function close()
		if run == nil then return end
		local e = ends[run.id]
		local dir = nil
		if e then
			if run.fromE == e[1] or run.toE == e[2] then
				dir = 1
			elseif run.fromE == e[2] or run.toE == e[1] then
				dir = -1
			end
		end
		res.edges[#res.edges + 1] = { id = run.id, dir = dir }
		run = nil
	end
	for _, i in ipairs(order) do
		local e = g.edges[i]
		res.lanes[#res.lanes + 1] = { entity = e.entity, index = e.index, kind = e.kind, edge = i }
		for _, k in ipairs(ZERO_KEYS) do
			res.cost[k] = res.cost[k] + ((c[k] or {})[i] or 0)
		end
		res.cost.total = res.cost.total + total[i]
		if track then res.cost.track = res.cost.track + (track[i] or 0) end
		if e.back then
			res.turnBack = res.turnBack or {}
			res.turnBack[#res.turnBack + 1] = e.entity
		end
		if entry and entry[i] then res.hubLoops = res.hubLoops + 1 end
		if e.kind == "street" then
			local fromE, toE = lanes.nodeOf(e.from), lanes.nodeOf(e.to)
			if run and run.id == e.entity then
				run.toE = toE
			else
				close()
				run = { id = e.entity, fromE = fromE, toE = toE }
			end
		else
			close()
		end
	end
	close()
	return res
end

-- The answer of a way walk found to arrived (lanes.search's form).
local function wayTo(g, c, total, via, starts, arrived)
	local order, n = {}, arrived
	while via[n] ~= nil and not starts[n] do
		local i = via[n]
		table.insert(order, 1, i)
		n = g.edges[i].from
	end
	return wayOver(g, c, total, order, n, arrived)
end

-- A way of no lane at a node (a start that is a target).
local function stay(c, k)
	local res = { cost = { time = 0, turn = 0, homes = 0, hub = 0, total = 0 }, from = k, to = k, lanes = {}, edges = {} }
	if type(c) == "table" and type(c.hubEntry) == "table" then res.hubLoops = 0 end
	if type(c) == "table" and type(c.track) == "table" then res.cost.track = 0 end
	return res
end

local function graphOk(g)
	return type(g) == "table" and type(g.edges) == "table" and type(g.out) == "table"
end

local function totals(c)
	return type(c) == "table" and type(c.total) == "table" and c.total or {}
end

-- The cheapest way on g (lanes.build's) with the costs c (lanes.costs',
-- or lanes.hubCosts') from one of the nodes from to one of to (spec 5.7 3:
-- a leg from where the last arrived, or from each platform of its first
-- stop, to each platform of the next stop: one on either side of the
-- street, the cheaper is taken). from, to: a node key, a NodeId (the
-- game's userdata or a table { entity, index }: lanes.keyOf) or a list of
-- them. Dijkstra (roads' heap), stopped at the first platform of to it
-- settles. Returns nil when there is no way (or no node of from or to
-- reads), else
--   { cost = { time, turn, homes, hub (W3s of the hub's loop: costs of
--       lanes.hubCosts; else 0), total },
--     from, to = the node keys it left and arrived at,
--     lanes = { { entity, index, kind, edge } } the lanes in order (EdgeId's
--       entity and 0-based index; edge: the lane's place in g.edges),
--     edges = { { id, dir } } the street edges in order (a street's lanes
--       one after another are one edge; a junction's or a station's are
--       none), dir 1 when it runs node0 → node1, -1 the other way, nil
--       when the ends of c.ends do not tell,
--     hubLoops = how many times it enters the hub's loop (costs of
--       lanes.hubCosts only),
--     turnBack = the dead ends (junction entities) it turns back at, in
--       order, nil for none (lanes.tramGraph's; its cost has track too) }.
-- A leg from a platform that is one of to: no lane, cost 0.
function lanes.search(g, c, from, to)
	local starts, anyS = keySet(from)
	local targets, anyT = keySet(to)
	if not anyS or not anyT then return nil end
	for k in pairs(starts) do
		if targets[k] then return stay(c, k) end
	end
	if not graphOk(g) then return nil end
	local total = totals(c)
	local _, via, settled = walk(g, total, starts, targets, 1)
	if settled[1] == nil then return nil end
	return wayTo(g, c, total, via, starts, settled[1])
end

-- The lanes of g by the game's name of them ("entity:index"): the places in
-- g.edges, made once a graph. More than one where the trams' graph has a
-- lane more than once.
local function lanesByName(g)
	if g.byName == nil then
		local by = {}
		for i, e in ipairs(g.edges) do
			local k = tostring(e.entity) .. ":" .. tostring(e.index)
			by[k] = by[k] or {}
			table.insert(by[k], i)
		end
		g.byName = by
	end
	return g.byName
end

-- What a way not searched here costs by c, counted as the search counts:
-- steps, the lanes the game's search gave ({ { entity, index } } in order,
-- read.findPath's), from the node key or NodeId from. The same lanes as a
-- way of lanes.search give its cost, so the two can be set against each
-- other. Returns lanes.search's answer; else nil, why ("notRead": no graph,
-- costs, steps or node; "notInGraph": a lane the graph or its costs have
-- not; "notJoined": a lane that does not start where the one before ended)
-- and the step's place.
function lanes.over(g, c, steps, from)
	local n = lanes.keyOf(from)
	if not graphOk(g) or type(c) ~= "table" or type(c.total) ~= "table" or type(steps) ~= "table" or n == nil then
		return nil, "notRead"
	end
	local by, order, cur = lanesByName(g), {}, n
	for p, st in ipairs(steps) do
		if type(st) ~= "table" then return nil, "notRead", p end
		local at, any = nil, false
		for _, i in ipairs(by[tostring(st.entity) .. ":" .. tostring(st.index)] or {}) do
			if c.total[i] ~= nil then
				any = true
				if g.edges[i].from == cur and (at == nil or c.total[i] < c.total[at]) then at = i end
			end
		end
		if at == nil then return nil, any and "notJoined" or "notInGraph", p end
		order[#order + 1] = at
		cur = g.edges[at].to
	end
	if #order == 0 then return stay(c, n) end
	return wayOver(g, c, c.total, order, n, cur)
end

-- At most this many street edges of a way lanes.along follows.
lanes.ALONG_MAX = 1023

-- The way on g that runs a given list of street edges and no other: from
-- the node key from to the node key to, over the streets of seq ({ { id,
-- dir } } in order, lanes.search's edges), each the way it says (dir nil:
-- either), through whatever junction, station and dead-end lanes join them.
-- For a way planned before its streets were laid again (spec 4.5 の順,
-- 11.44): the streets have new ids and lanes by now and the way is not to
-- be picked again, so the lanes are looked up on the new streets. ends: {
-- [street id] = { node0, node1 } }. Of two lanes that do, the shorter way
-- by time. Returns lanes.search's answer (its cost the time alone), nil
-- when the lanes are not there.
function lanes.along(g, ends, seq, from, to)
	if not graphOk(g) or type(seq) ~= "table" or #seq > lanes.ALONG_MAX then return nil end
	from, to = lanes.num(from), lanes.num(to)
	if from == nil or to == nil then return nil end
	ends = type(ends) == "table" and ends or {}
	local c = { ends = ends, total = {} }
	if #seq == 0 and from == to then return stay(c, from) end
	local function dirOf(e)
		local n = ends[e.entity]
		if type(n) ~= "table" then return nil end
		local a, b = lanes.nodeOf(e.from), lanes.nodeOf(e.to)
		if a == n[1] or b == n[2] then return 1 end
		if a == n[2] or b == n[1] then return -1 end
		return nil
	end
	local function fits(e, dir, p)
		local s = seq[p]
		return type(s) == "table" and s.id == e.entity and (dir == nil or s.dir == nil or dir == s.dir)
	end
	-- a node with how many of the streets are behind it: one number
	local W = lanes.ALONG_MAX + 1
	local start, goal = from * W, to * W + #seq
	local dist, via, done, heap = { [start] = 0 }, {}, {}, {}
	roads.heapPush(heap, 0, start)
	while #heap > 0 do
		local top = roads.heapPop(heap)
		local d, s = top[1], top[2]
		if s == goal then break end
		if not done[s] then
			done[s] = true
			local p = s % W
			for _, i in ipairs(g.out[(s - p) / W] or {}) do
				local e = g.edges[i]
				if e and e.to ~= e.from then
					local w = math.max(lanes.num(e.length) or 0, 0.01) / lanes.speedOf(e)
					local function go(q)
						local t = e.to * W + q
						if not done[t] and (dist[t] == nil or d + w < dist[t]) then
							dist[t], via[t] = d + w, { i = i, s = s }
							c.total[i] = w
							roads.heapPush(heap, d + w, t)
						end
					end
					if e.kind ~= "street" then
						go(p)
					else
						local dir = dirOf(e)
						if p > 0 and fits(e, dir, p) then go(p) end
						if fits(e, dir, p + 1) then go(p + 1) end
					end
				end
			end
		end
	end
	if via[goal] == nil then return nil end
	local order, s = {}, goal
	while via[s] ~= nil do
		table.insert(order, 1, via[s].i)
		s = via[s].s
	end
	c.time = c.total
	return wayOver(g, c, c.total, order, from, to)
end

-- The cheapest way from one of the nodes from to each node of to, in one
-- walk (the carry-over of stage 4: the hub's platforms, spec 5.7 4, and
-- the stops' order, 5.7 5, ask one place for many): from and to as
-- lanes.search's. Returns { [node key of to] = lanes.search's answer of
-- the way to it } with the nodes of to it reaches (a node of to that is
-- one of from: its way of no lane, cost 0); nil when no node of from or
-- to reads. Each answer is the one lanes.search gives with that node
-- alone for to [補った点: a tie of two ways of one cost may take either].
function lanes.searchAll(g, c, from, to)
	local starts, anyS = keySet(from)
	local targets, anyT = keySet(to)
	if not anyS or not anyT then return nil end
	local out, left, want = {}, {}, 0
	for k in pairs(targets) do
		if starts[k] then
			out[k] = stay(c, k)
		else
			left[k] = true
			want = want + 1
		end
	end
	if want == 0 or not graphOk(g) then return out end
	local total = totals(c)
	local _, via, settled = walk(g, total, starts, left, want)
	for _, k in ipairs(settled) do out[k] = wayTo(g, c, total, via, starts, k) end
	return out
end

------------------------------------------------------------------------
-- The hub (spec 5.7 4, 11.36). A hub that is a bus terminal has rows of
-- platforms one way: a bus in from the other mouth, or out to it, drives
-- the loop round its rim [計測: the modular_terminal
-- of 2 mouths and 4 platforms]. W3 is added once each time a way enters
-- the loop, and the two legs at the hub (the one arriving, the one
-- leaving) are picked together, platform by platform.
------------------------------------------------------------------------

-- The lanes of g found the hub's (h = { terminal = true when the hub is a
-- bus terminal buses stop at (false: a stop by the street), stations =
-- the station entity or a list of them, platforms = the platforms: { {
-- terminal = the STATION.terminals index (0-based, Line.Stop's terminal),
-- node = its vehicleNodeId (a key, a NodeId or a table of entity, index)
-- } } or a list of nodes alone (the terminal is then the place in the
-- list, from 0) }). Returns
--   kind: "terminal", "street" (h.terminal not true: no loop, no W3),
--     "none" (no h)
--   platforms = { { terminal, key } } those whose node is in g, in h's order
--   inside[i]: the hub's lanes: those of its stations (h.stations and the
--     platforms' own entities) and of the parts (kind "part") joined to a
--     platform through them, either way
--   mouthsIn, mouthsOut: the nodes of inside lanes a lane from outside
--     reaches / a lane to outside leaves (how many)
--   loop[i]: the loop's lanes: a part's inside lane on no shortest way (by
--     length; every way of a tie) from a mouth in to a platform nor from a
--     platform to a mouth out (spec 5.7 4: "口と列を最短でつなぐ車線に入らないもの") [仮: read of
--     1 hub]
--   entry[i]: the loop's lanes a way enters it by: one with a lane into its
--     start that is not the loop's (or none). W3 is added on these, so a
--     loop of 4 lanes or 8 costs one W3
--   loops, entries: how many of each; mixed: entries also reached from the
--     loop (a way through one counts it again [推測: none in the measured
--     hub]; for the record)
--   unknown: true when the hub is a terminal whose loop is not found (no
--     platform in g, no mouth in or out, no loop lane): W3 is 0 there and
--     the leg says hubLoopUnknown (spec 5.7 4) [補った点]; why: which
-- nil, a junk g or h give kind "none" or an empty hub.
function lanes.hub(g, h)
	local info = { kind = "none", platforms = {}, inside = {}, loop = {}, entry = {}, mouthsIn = 0, mouthsOut = 0,
		loops = 0, entries = 0, mixed = 0 }
	if type(h) ~= "table" then return info end
	info.kind = h.terminal == true and "terminal" or "street"
	local ok = graphOk(g) and type(g.into) == "table"
	local stations = {}
	if type(h.stations) == "table" then
		for _, s in ipairs(h.stations) do
			local e = whole(s)
			if e then stations[e] = true end
		end
	elseif whole(h.stations) then
		stations[h.stations] = true
	end
	for pos, p in ipairs(type(h.platforms) == "table" and h.platforms or {}) do
		local node, term = p, pos - 1
		-- a platform with its terminal: one that does not read (the game's
		-- -1, no number) is left out, not given another platform's number
		if type(p) == "table" and p.node ~= nil then node, term = p.node, whole(p.terminal) end
		local k = term ~= nil and lanes.keyOf(node) or nil
		if k ~= nil and ok and g.out[k] ~= nil then
			info.platforms[#info.platforms + 1] = { terminal = term, key = k }
			stations[(lanes.nodeOf(k))] = true
		end
	end
	if info.kind ~= "terminal" then return info end
	local function why(w)
		info.unknown, info.why = true, w
		return info
	end
	if #info.platforms == 0 then return why("no platform in the graph") end
	local edges = g.edges
	local function isInside(e) return e.kind == "part" or (e.kind == "station" and stations[e.entity] == true) end
	-- the inside: from the platforms over the stations' and parts' lanes
	local seen, queue = {}, {}
	for _, p in ipairs(info.platforms) do
		if not seen[p.key] then
			seen[p.key] = true
			queue[#queue + 1] = p.key
		end
	end
	local q = 1
	while q <= #queue do
		local n = queue[q]
		q = q + 1
		for _, list in ipairs({ g.out[n] or {}, g.into[n] or {} }) do
			for _, i in ipairs(list) do
				local e = edges[i]
				if e and isInside(e) then
					info.inside[i] = true
					for _, m in ipairs({ e.from, e.to }) do
						if not seen[m] then
							seen[m] = true
							queue[#queue + 1] = m
						end
					end
				end
			end
		end
	end
	-- the mouths: inside nodes a lane from outside reaches / one to it leaves
	local into, outOf = {}, {}
	for n in pairs(seen) do
		for _, i in ipairs(g.into[n] or {}) do
			if not info.inside[i] then into[n] = true end
		end
		for _, i in ipairs(g.out[n] or {}) do
			if not info.inside[i] then outOf[n] = true end
		end
	end
	for _ in pairs(into) do info.mouthsIn = info.mouthsIn + 1 end
	for _ in pairs(outOf) do info.mouthsOut = info.mouthsOut + 1 end
	-- (the mouths' keys: lanes.hubWays walks from each)
	info.ins, info.outs = into, outOf
	if info.mouthsIn == 0 or info.mouthsOut == 0 then return why("no mouth in or out") end
	-- the shortest ways (by length) inside from the mouths in to the
	-- platforms and from the platforms to the mouths out: their lanes are
	-- the direct ones. Every way of the shortest length counts (a tie of
	-- two is both), so the loop found does not hang on the order a walk
	-- settles them in
	local direct = {}
	local function insideLength(i)
		local e = edges[i]
		local len = info.inside[i] and e.from ~= e.to and lanes.num(e.length) or nil
		if len and len >= 0 and len ~= math.huge then return len end
		return nil
	end
	local function shortest(sources, forward)
		local dist, done, heap = {}, {}, {}
		for n in pairs(sources) do
			dist[n] = 0
			roads.heapPush(heap, 0, n)
		end
		while #heap > 0 do
			local top = roads.heapPop(heap)
			local d, n = top[1], top[2]
			if not done[n] and d <= dist[n] then
				done[n] = true
				for _, i in ipairs((forward and g.out or g.into)[n] or {}) do
					local len = insideLength(i)
					if len then
						local m = forward and edges[i].to or edges[i].from
						local nd = d + len
						if not done[m] and (dist[m] == nil or nd < dist[m]) then
							dist[m] = nd
							roads.heapPush(heap, nd, m)
						end
					end
				end
			end
		end
		-- back from each platform over the lanes that keep to the shortest
		local back, stack = {}, {}
		for _, p in ipairs(info.platforms) do
			if dist[p.key] ~= nil and not back[p.key] then
				back[p.key] = true
				stack[#stack + 1] = p.key
			end
		end
		while #stack > 0 do
			local m = stack[#stack]
			stack[#stack] = nil
			for _, i in ipairs((forward and g.into or g.out)[m] or {}) do
				local len = insideLength(i)
				local u = forward and edges[i].from or edges[i].to
				if len and dist[u] ~= nil and math.abs(dist[u] + len - dist[m]) <= 1e-6 then
					direct[i] = true
					if not back[u] then
						back[u] = true
						stack[#stack + 1] = u
					end
				end
			end
		end
	end
	shortest(into, true)
	shortest(outOf, false)
	for i in pairs(info.inside) do
		if edges[i].kind == "part" and not direct[i] then
			info.loop[i] = true
			info.loops = info.loops + 1
		end
	end
	if info.loops == 0 then return why("no loop lane") end
	for i in pairs(info.loop) do
		local fromLoop, fromOther = false, false
		for _, j in ipairs(g.into[edges[i].from] or {}) do
			if info.loop[j] then fromLoop = true else fromOther = true end
		end
		if fromOther or not fromLoop then
			info.entry[i] = true
			info.entries = info.entries + 1
			if fromLoop then info.mixed = info.mixed + 1 end
		end
	end
	return info
end

-- How far a tie of lengths may be apart in lanes.hubWays (m).
local TIE = 1e-6

-- The ways inside a terminal hub (info: lanes.hub's) between its mouths
-- and each platform, by platform: { [platform key] = { ins = { [mouth in
-- key] = loops }, outs = { [mouth out key] = loops } } }: the shortest way
-- over the hub's inside lanes (by length; of a tie, the one entering the
-- loop fewer times) from each mouth in to the platform and from the
-- platform to each mouth out, and how many times it enters the loop
-- (info.entry). A mouth with no inside way to or from it is missing.
-- What a platform reaches with 0 loops is the mouth it is entered or
-- left by "without going round" (the carry-over of stages 5 and 6: each
-- platform's own way, where lanes.hub's loop is of all the mouths at
-- once). Worked out once an info (kept as info.ways). nil for a hub that
-- is no terminal or whose loop is not found, or a junk g or info.
function lanes.hubWays(g, info)
	if type(info) ~= "table" or info.kind ~= "terminal" or info.unknown then return nil end
	if type(info.ways) == "table" then return info.ways end
	if not graphOk(g) or type(g.into) ~= "table" or type(info.inside) ~= "table" then return nil end
	local edges, inside = g.edges, info.inside
	local entry = type(info.entry) == "table" and info.entry or {}
	local function length(i)
		local e = edges[i]
		local len = e and inside[i] and e.from ~= e.to and lanes.num(e.length) or nil
		if len and len >= 0 and len ~= math.huge then return len end
		return nil
	end
	-- from one mouth over the inside lanes, forward (a mouth in) or back (a
	-- mouth out): the loops of every node reached
	local function walkIn(src, forward)
		local dist, loops, done, heap = { [src] = 0 }, { [src] = 0 }, {}, {}
		roads.heapPush(heap, 0, src)
		while #heap > 0 do
			local top = roads.heapPop(heap)
			local d, n = top[1], top[2]
			if not done[n] and d <= dist[n] + TIE then
				done[n] = true
				for _, i in ipairs((forward and g.out or g.into)[n] or {}) do
					local len = length(i)
					if len then
						local m = forward and edges[i].to or edges[i].from
						local nd, nl = d + len, loops[n] + (entry[i] and 1 or 0)
						if not done[m] and (dist[m] == nil or nd < dist[m] - TIE
							or (math.abs(nd - dist[m]) <= TIE and nl < loops[m])) then
							dist[m], loops[m] = nd, nl
							roads.heapPush(heap, nd, m)
						end
					end
				end
			end
		end
		return loops
	end
	local ways = {}
	for _, p in ipairs(type(info.platforms) == "table" and info.platforms or {}) do
		if type(p) == "table" and p.key ~= nil then ways[p.key] = { ins = {}, outs = {} } end
	end
	for _, side in ipairs({ { set = info.ins, forward = true, name = "ins" },
		{ set = info.outs, forward = false, name = "outs" } }) do
		for mouth in pairs(type(side.set) == "table" and side.set or {}) do
			local loops = walkIn(mouth, side.forward)
			for key, w in pairs(ways) do
				if loops[key] ~= nil then w[side.name][mouth] = loops[key] end
			end
		end
	end
	info.ways = ways
	return ways
end

-- The mouths of the hub a way runs through (info: lanes.hub's): the mouth
-- in the leg arriving at the platform (arrive: lanes.search's) entered the
-- hub's inside by (the start of its last run of inside lanes; the platform
-- itself when its last lane is from outside), and the mouth out the leg
-- leaving it (depart) left by (the end of its first run of inside lanes;
-- the platform itself when its first lane goes outside). nil for a leg of
-- no lane, or a junk one.
function lanes.hubMouths(g, info, arrive, depart)
	if not graphOk(g) or type(info) ~= "table" or type(info.inside) ~= "table" then return nil, nil end
	local inside = info.inside
	local function isIn(l) return type(l) == "table" and inside[l.edge] == true end
	local mouthIn, mouthOut = nil, nil
	local al = type(arrive) == "table" and type(arrive.lanes) == "table" and arrive.lanes or {}
	if #al > 0 then
		local k = #al
		while k >= 1 and isIn(al[k]) do k = k - 1 end
		if k == #al then
			mouthIn = arrive.to
		else
			local e = g.edges[al[k + 1].edge]
			mouthIn = e and e.from or nil
		end
	end
	local dl = type(depart) == "table" and type(depart.lanes) == "table" and depart.lanes or {}
	if #dl > 0 then
		local k = 1
		while k <= #dl and isIn(dl[k]) do k = k + 1 end
		if k == 1 then
			mouthOut = depart.from
		else
			local e = g.edges[dl[k - 1].edge]
			mouthOut = e and e.to or nil
		end
	end
	return mouthIn, mouthOut
end

-- The other platforms of the hub a line's buses may stop at instead of
-- key, the one picked (spec 4.5 5, 11.36: another
-- platform only the same way round). With the mouths the line's way enters
-- and leaves the hub by (lanes.hubMouths): a platform whose way from that
-- mouth in and to that mouth out enters the loop no more often than the
-- picked one's, and of its rows' direction: entered and left without going
-- round by the same mouths as the picked one, when the picked one has such
-- mouths (a line in and out by one side drives the loop at every
-- platform: the rows the other way are not taken) (how "mouths").
-- Without them: a platform entered and left without
-- going round (lanes.hubWays' 0 loops) by the same mouths as the picked
-- one (how "sides"). Returns the list ({ { terminal, key } } in info's
-- order, the picked one left out) and how; nil and why when it cannot be
-- told ("noWays": no terminal hub or its loop not found, "noPick": key is
-- none of its platforms, "noSides": no mouths given and the picked one
-- has no mouth in or out without going round).
function lanes.sameWay(g, info, key, mouthIn, mouthOut)
	local ways = lanes.hubWays(g, info)
	if ways == nil then return nil, "noWays" end
	local own = ways[key]
	if own == nil then return nil, "noPick" end
	local out = {}
	local function loopsOf(w)
		local a, b = w.ins[mouthIn], w.outs[mouthOut]
		if a == nil or b == nil then return nil end
		return a + b
	end
	local function straight(set)
		local s, any = {}, false
		for mth, l in pairs(set) do if l == 0 then s[mth], any = true, true end end
		return s, any
	end
	local function same(a, b)
		for k in pairs(a) do if not b[k] then return false end end
		for k in pairs(b) do if not a[k] then return false end end
		return true
	end
	local ownIn, anyIn = straight(own.ins)
	local ownOut, anyOut = straight(own.outs)
	local function sameSides(w)
		return same(ownIn, (straight(w.ins))) and same(ownOut, (straight(w.outs)))
	end
	local mine = (mouthIn ~= nil and mouthOut ~= nil) and loopsOf(own) or nil
	if mine ~= nil then
		for _, p in ipairs(info.platforms) do
			local w = type(p) == "table" and p.key ~= key and ways[p.key] or nil
			local l = w and loopsOf(w)
			if l ~= nil and l <= mine and (not (anyIn or anyOut) or sameSides(w)) then
				out[#out + 1] = { terminal = p.terminal, key = p.key }
			end
		end
		return out, "mouths"
	end
	if not (anyIn and anyOut) then return nil, "noSides" end
	for _, p in ipairs(info.platforms) do
		local w = type(p) == "table" and p.key ~= key and ways[p.key] or nil
		if w and sameSides(w) then
			out[#out + 1] = { terminal = p.terminal, key = p.key }
		end
	end
	return out, "sides"
end

-- The costs c (lanes.costs') for a group with the hub info (lanes.hub's)
-- and opts = { route (weights: W3 at its hub level; nil or junk is the
-- default's), skip = true for a group that does not stop at the hub }.
-- A new table (c is left as it is): c's tables and values, with
--   total: a copy; + W3 on each entry of the hub's loop (a terminal hub
--     whose loop is found); nil on every inside lane when skip (spec 5.7
--     4: "「ハブに停車しない」グループは、ハブの中の車線を使わない")
--   hub[i]: W3 on each entry (lanes.search adds them up as cost.hub)
--   hubEntry[i]: the entries (lanes.search counts them as hubLoops, W3 of
--     0 too: the record says how often a way drives the loop)
--   hubLoopUnknown: true when the hub is a terminal whose loop is not
--     found (W3 is then 0)
-- A hub by the street, "none" or a junk info: W3 is nowhere (spec 5.7 4).
-- Made once for a group and used for all its legs (it copies every lane's
-- total). Costs that are hubCosts' already are given back as they are (W3
-- is not added twice).
-- lanes.search with these costs gives cost.hub and hubLoops; the
-- hubLoopUnknown of a leg is lanes.hubLegs' (a leg searched alone reads it
-- here, on the costs).
function lanes.hubCosts(c, info, opts)
	if type(c) == "table" and type(c.hubEntry) == "table" then return c end
	c = type(c) == "table" and c or {}
	opts = type(opts) == "table" and opts or {}
	info = type(info) == "table" and info or {}
	local out = {}
	for k, v in pairs(c) do out[k] = v end
	out.total, out.hub, out.hubEntry = {}, {}, {}
	for i, v in pairs(totals(c)) do out.total[i] = v end
	if info.kind == "terminal" and info.unknown then out.hubLoopUnknown = true end
	if opts.skip == true then
		for i in pairs(type(info.inside) == "table" and info.inside or {}) do out.total[i] = nil end
		return out
	end
	if info.kind ~= "terminal" or info.unknown then return out end
	local w3 = weights.value(opts.route, "hub") or 0
	for i in pairs(type(info.entry) == "table" and info.entry or {}) do
		out.hubEntry[i] = true
		out.hub[i] = w3
		if out.total[i] ~= nil then out.total[i] = out.total[i] + w3 end
	end
	return out
end

-- The two legs at the hub picked together (spec 5.7 4): for each
-- platform of info (lanes.hub's) the way from one of from to it plus the
-- way from it to one of to, with c (lanes.hubCosts' for the group: their
-- totals hold W3), and the cheapest sum (a tie: the first platform of
-- info's). Picking each leg alone can take the cheaper platform to
-- arrive at and then drive the loop to leave it; this does not when the
-- loop's W3 is more than what it saves. from, to as lanes.search's.
-- A hub that is no bus terminal (a stop by the street, "none") is not
-- picked together: as any stop (spec 5.7 3), the leg arrives at its
-- cheaper platform and the next leaves from there.
-- Returns nil when no platform has both ways (or from or to do not read),
-- else { arrive, depart (lanes.search's answers, each with hubTerminal,
-- its own hubLoops and hubLoopUnknown), hubTerminal, hubNode (the
-- platform's key), hubLoops (both legs'), hubLoopUnknown (true or nil),
-- hubWhy (info.why: why the loop was not found), together (true: picked
-- together), cost = the two legs' summed (time, turn, homes, hub, total),
-- tried (the platforms), reached (those with both ways), mouthIn,
-- mouthOut (lanes.hubMouths: picked together only), same, sameHow
-- (lanes.sameWay's: the other platforms of the same way and how they were
-- told; same nil and sameHow its why, or "street" for a hub not picked
-- together) }.
function lanes.hubLegs(g, c, info, from, to)
	info = type(info) == "table" and info or {}
	local platforms = {}
	for _, p in ipairs(type(info.platforms) == "table" and info.platforms or {}) do
		if type(p) == "table" and lanes.num(p.key) ~= nil then platforms[#platforms + 1] = p end
	end
	if #platforms == 0 then return nil end
	local keys = {}
	for _, p in ipairs(platforms) do keys[#keys + 1] = p.key end
	local unknown = (info.kind == "terminal" and info.unknown) and true or nil
	local together = info.kind == "terminal"
	local best, reached = nil, 0
	if together then
		local arrive = lanes.searchAll(g, c, from, keys)
		if arrive == nil then return nil end
		for _, p in ipairs(platforms) do
			local a = arrive[p.key]
			local d = a and lanes.search(g, c, p.key, to) or nil
			if a and d then
				reached = reached + 1
				local sum = a.cost.total + d.cost.total
				if best == nil or sum < best.sum then best = { sum = sum, a = a, d = d, p = p } end
			end
		end
	else
		local a = lanes.search(g, c, from, keys)
		local d = a and lanes.search(g, c, a.to, to) or nil
		if a and d then
			reached = 1
			for _, p in ipairs(platforms) do
				if p.key == a.to and best == nil then best = { a = a, d = d, p = p } end
			end
		end
	end
	if best == nil then return nil end
	local res = { arrive = best.a, depart = best.d, hubTerminal = best.p.terminal, hubNode = best.p.key,
		hubLoops = 0, hubLoopUnknown = unknown, hubWhy = info.why, together = together or nil, cost = { total = 0 },
		tried = #platforms, reached = reached }
	for _, leg in ipairs({ best.a, best.d }) do
		leg.hubTerminal, leg.hubLoops, leg.hubLoopUnknown = best.p.terminal, leg.hubLoops or 0, unknown
		res.hubLoops = res.hubLoops + leg.hubLoops
		for _, k in ipairs(ZERO_KEYS) do res.cost[k] = (res.cost[k] or 0) + (leg.cost[k] or 0) end
		if leg.cost.track then res.cost.track = (res.cost.track or 0) + leg.cost.track end
		res.cost.total = res.cost.total + leg.cost.total
	end
	-- the platforms of the same way (the build's alternativeTerminals, spec
	-- 4.5 5): a terminal hub's whose loop is found; else none told (why)
	if together then
		res.mouthIn, res.mouthOut = lanes.hubMouths(g, info, best.a, best.d)
		res.same, res.sameHow = lanes.sameWay(g, info, best.p.key, res.mouthIn, res.mouthOut)
	else
		res.sameHow = "street"
	end
	return res
end

return lanes
