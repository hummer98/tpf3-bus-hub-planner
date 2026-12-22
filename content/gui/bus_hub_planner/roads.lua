-- Bus Hub Planner: the town's streets as a graph, and the way a bus takes
-- between two points on them (pure Lua).
--
-- The planner read the streets for the map already (game_read.streets:
-- { {id, node0, node1, x0, y0, x1, y1, dir, road} }). Here they become a
-- graph of nodes and edges; a stop (or the hub) is tied to the nearest point
-- of the nearest edge, and the shortest way between two such points is found
-- with Dijkstra. An edge's length is the straight line between its ends: the
-- map draws the streets that way too, and a curved street is a little longer
-- than that [推測: the game's curves are not read].
--
-- dir: 0 or nil = both ways, 1 = only node0 -> node1, -1 = only node1 ->
-- node0 (one-way streets, when game_read could read the lanes). road =
-- false: no lane for buses (a footpath); left out of the graph. con: the
-- street belongs to a construction (a depot's or a station's own piece):
-- no way runs along it and no track goes there. Re-laying such a street as
-- a town street (replaceSegment) takes the construction's frozen node from
-- it and the game asserts (BHP-12, TransportNetworkSystem AreAllNodesEmpty
-- [計測]). A point nearer to a construction's street than to any town
-- street (a bus station hub: its centre is inside it) is tied to the
-- construction's way out, the node where its streets meet the town's.
--
-- The router keeps every way it found (by the two points), so the window
-- works out a group's ways once and a change of another group, a redraw or
-- an Undo back to an earlier plan costs nothing.
local roads = {}

roads.CELL = 100          -- m, the grid that finds the edges near a point
roads.SNAP_STOP = 80      -- m, a stop further than this from any street is not on the roads
roads.SNAP_HUB = 200      -- m, the hub (a station's centre is away from its street)

local function finite(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function key(v)
	local t = type(v)
	return t == "number" or t == "string"
end

local function cell(v) return math.floor(v / roads.CELL) end

-- How far around a hub its streets are read when the hub is off the town's
-- circle (roads.readAreas): SNAP_HUB, so the hub finds the street it is tied
-- to, and 100 m more, so that street's next node and the streets leading on
-- from it (towards the town) are read too [推測: a town street's piece is
-- about 100 m or shorter]. Newent's hub (2026-11-30 [計測]) stood 737 m from
-- the centre, 200 m past the town's read, its streets 33 and 73 m off: none
-- was read and every leg to the hub had no way.
roads.HUB_READ = roads.SNAP_HUB + 100
-- How far around a tram depot its streets are read when the depot is past
-- the town's read (roads.readAreas): its way out and the streets leading on
-- from it towards the town (spec 11.22: the depots are looked for up to
-- read.DEPOT_EXTRA past the town's circle, 100 m more than the streets are
-- read, and "路線を作る" lays the track to the nearest one, so its streets
-- must be on the routers). 150 m from a depot 300 m past the circle reaches
-- 50 m into the town's read [推測: a depot's own street and the next town
-- street piece are within it].
roads.DEPOT_READ = 150
-- A stop only trams stop at past the town's read (roads.tramStopAreas): the
-- streets STOP_MARGIN round it must be read for its ways to be found, and
-- those between it and the town, so its circle reaches STOP_MARGIN into the
-- town's; STOP_READ_MIN: no smaller than a hub's. One more than
-- STOP_PAST_MAX past the town's read gets none (a circle over 1000 m), and
-- all of them together read no more than STOP_AREA_MAX m2: each circle's
-- streets are read again at each reloadStreets [仮: not measured yet].
roads.STOP_MARGIN = 100
roads.STOP_READ_MIN = 300
roads.STOP_PAST_MAX = 900
roads.STOP_AREA_MAX = 6e6

local function apart(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end

-- Whether circle a reaches the town's (areas[1]) by STOP_MARGIN: only then
-- do its streets lead on into the town's.
local function joinsTown(town, a)
	return apart(town, a) - town.r + roads.STOP_MARGIN <= a.r
end

-- Whether the streets round (x, y) were read together with the town's: the
-- point and STOP_MARGIN round it are in the town's circle or in one that
-- reaches the town's. true with no circles (nothing says otherwise).
function roads.pointRead(areas, x, y)
	if type(areas) ~= "table" or #areas == 0 then return true end
	if not finite(x) or not finite(y) then return false end
	local p = { x = x, y = y }
	for i, a in ipairs(areas) do
		if apart(p, a) + roads.STOP_MARGIN <= a.r and (i == 1 or joinsTown(areas[1], a)) then return true end
	end
	return false
end

-- The circles for the tram-only stops past the town's read, on top of those
-- of readAreas (areas: the town's first): { {x, y, r, stop = entity} }. The
-- farthest stop first, so its circle takes in the nearer ones the same way;
-- a stop whose streets are read already (pointRead) adds none. Over
-- STOP_AREA_MAX the largest circle goes, and the stops it took in are looked
-- at again without its stop. Also the stops left unread by that.
local function tramStopAreas(areas, stops)
	local town = areas[1]
	local list = {}
	for _, s in ipairs(type(stops) == "table" and stops or {}) do
		if type(s) == "table" and s.tramOnly and finite(s.x) and finite(s.y) then
			local past = apart(s, town) - town.r
			if past + roads.STOP_MARGIN > 0 and past <= roads.STOP_PAST_MAX then
				list[#list + 1] = { x = s.x, y = s.y, r = math.max(roads.STOP_READ_MIN, past + roads.STOP_MARGIN),
					stop = s.entity, past = past, at = #list }
			end
		end
	end
	table.sort(list, function(a, b)
		if a.past ~= b.past then return a.past > b.past end
		return a.at < b.at
	end)
	local dropped = {}
	while true do
		local all, added, sum, largest = {}, {}, 0, nil
		for i, a in ipairs(areas) do all[i] = a end
		for _, c in ipairs(list) do
			if not dropped[c] and not roads.pointRead(all, c.x, c.y) then
				all[#all + 1], added[#added + 1] = c, c
				sum = sum + math.pi * c.r * c.r
				if not largest or c.r > largest.r then largest = c end
			end
		end
		if sum <= roads.STOP_AREA_MAX then
			local out = {}
			for i, c in ipairs(added) do out[i] = { x = c.x, y = c.y, r = c.r, stop = c.stop } end
			-- (one whose circle went is read all the same when another's
			-- takes it in)
			local left = {}
			for _, c in ipairs(list) do
				if dropped[c] and not roads.pointRead(all, c.x, c.y) then left[#left + 1] = c.stop end
			end
			return out, left
		end
		dropped[largest] = true
	end
end

-- The circles whose streets the window reads: { {x, y, r, hub = id} }. The
-- first is the town's (its radius + extra); then one per hub candidate whose
-- SNAP_HUB circle is not inside it (a hub that could find its street in the
-- town's read adds no read: each read walks every depot, read.streets), so
-- a hub the player may pick on the
-- lines tab (a station off the town's circle too, read.stations) is on the
-- roads whichever is picked, and the routers made at open (model.open) need
-- no reading again when the hub changes. The town's streets and the hub's
-- are joined only where the two circles meet: a hub more than about
-- HUB_READ past the town's read is tied to its street but has no way into
-- the town, and its legs stay without one (the stops are marked as before)
-- [推測: Newent's hub, 200 m past, is joined]. hubs: snap.hubs; a candidate
-- without a position is left out. depots: the tram depots read
-- (read.tramDepots, { {id, x, y} }); one whose DEPOT_READ circle is not
-- inside the town's adds that circle ({x, y, r, depot = id}), the same way
-- (spec 11.22: a depot up to 300 m past the town's circle is one the track
-- is laid to). stops: the plan's stops; those only trams stop at (tramOnly)
-- past the town's read add theirs (tramStopAreas), as they are no hub
-- candidates. nil shape: no circles. Also the stops (their entities) left
-- out by the area those may read, for the record.
function roads.readAreas(shape, hubs, extra, hubR, depots, stops)
	if type(shape) ~= "table" or not finite(shape.x) or not finite(shape.y) or not finite(shape.radius) then
		return {}
	end
	hubR = hubR or roads.HUB_READ
	local R = shape.radius + (extra or 200)
	local out = { { x = shape.x, y = shape.y, r = R } }
	for _, h in ipairs(type(hubs) == "table" and hubs or {}) do
		if type(h) == "table" and finite(h.x) and finite(h.y) then
			local d = math.sqrt((h.x - shape.x) ^ 2 + (h.y - shape.y) ^ 2)
			if d + roads.SNAP_HUB > R then out[#out + 1] = { x = h.x, y = h.y, r = hubR, hub = h.id } end
		end
	end
	for _, dp in ipairs(type(depots) == "table" and depots or {}) do
		if type(dp) == "table" and finite(dp.x) and finite(dp.y) then
			local d = math.sqrt((dp.x - shape.x) ^ 2 + (dp.y - shape.y) ^ 2)
			if d + roads.DEPOT_READ > R then
				out[#out + 1] = { x = dp.x, y = dp.y, r = roads.DEPOT_READ, depot = dp.id }
			end
		end
	end
	local more, left = tramStopAreas(out, stops)
	for _, a in ipairs(more) do out[#out + 1] = a end
	return out, left
end

-- Whether (x, y) is inside one of the circles (roads.readAreas): every
-- street there was read, so a street that ends there ends in the game.
function roads.inAreas(areas, x, y)
	if not finite(x) or not finite(y) then return false end
	for _, a in ipairs(type(areas) == "table" and areas or {}) do
		if (x - a.x) ^ 2 + (y - a.y) ^ 2 < a.r * a.r then return true end
	end
	return false
end

-- The streets of several reads (read.streets per circle of readAreas) as
-- one list, each edge once: the first read that has an edge gives it (the
-- town's first, so its streets stay as they were), and an edge a later read
-- tells is a construction's counts as one (the read around a station knows
-- its construction's streets better, BHP-12: no track and no stop goes on
-- one). The edges of the later reads only (around a hub or a tram depot,
-- readAreas) are marked hubArea: they take no stop of the placement
-- options (model.open), which stay in the town, and are drawn as the rest.
function roads.mergeStreets(lists)
	local out, byId = {}, {}
	for k, list in ipairs(type(lists) == "table" and lists or {}) do
		for _, e in ipairs(type(list) == "table" and list or {}) do
			if type(e) == "table" then
				local had = e.id ~= nil and byId[e.id] or nil
				if had then
					if e.con == true and had.con ~= true then had.con, had.free = true, false end
				else
					if k > 1 then e.hubArea = true end
					out[#out + 1] = e
					if e.id ~= nil then byId[e.id] = e end
				end
			end
		end
	end
	return out
end

-- The graph of the streets. Edges with a missing end or a position that is
-- not a number are left out, and so are those accept(edge) refuses (by
-- default those with no lane for buses, road = false; a tram's graph would
-- accept the streets with track). opts.throughCon: a construction's street
-- is a way to drive along (the buses' graph: nothing is laid on their ways,
-- and a bus may pass a station's forecourt); otherwise (the trams') no way
-- runs along one.
function roads.graph(edges, accept, opts)
	accept = accept or function(e) return e.road ~= false end
	local through = type(opts) == "table" and opts.throughCon == true
	local g = { nodes = {}, adj = {}, edges = {}, grid = {}, degree = {}, conAt = {}, openAt = {}, at = {} }
	for _, e in ipairs(type(edges) == "table" and edges or {}) do
		if type(e) == "table" and key(e.node0) and key(e.node1) and e.node0 ~= e.node1
			and finite(e.x0) and finite(e.y0) and finite(e.x1) and finite(e.y1) and accept(e) then
			local len = math.sqrt((e.x1 - e.x0) ^ 2 + (e.y1 - e.y0) ^ 2)
			local dir = (e.dir == 1 or e.dir == -1) and e.dir or 0
			local rec = { id = e.id, n0 = e.node0, n1 = e.node1, x0 = e.x0, y0 = e.y0, x1 = e.x1, y1 = e.y1,
				len = len, dir = dir, con = e.con == true, road = e.road ~= false, track = e.track }
			local i = #g.edges + 1
			g.edges[i] = rec
			-- how many streets meet at each node (either way): a node with
			-- one is the end of a street that goes nowhere
			g.degree[e.node0] = (g.degree[e.node0] or 0) + 1
			g.degree[e.node1] = (g.degree[e.node1] or 0) + 1
			-- nodes a construction's street meets, and those a street of the
			-- town meets
			local at = rec.con and g.conAt or g.openAt
			at[e.node0], at[e.node1] = true, true
			g.nodes[e.node0] = g.nodes[e.node0] or { x = e.x0, y = e.y0 }
			g.nodes[e.node1] = g.nodes[e.node1] or { x = e.x1, y = e.y1 }
			-- every street at each node (either way, a construction's too)
			for _, n in ipairs({ e.node0, e.node1 }) do
				g.at[n] = g.at[n] or {}
				table.insert(g.at[n], i)
			end
			-- a construction's street is no way to drive along: the ways
			-- (and the track on them) stay on the town's streets
			local drive = through or not rec.con
			if not drive then
				-- nothing in adj
			elseif dir ~= -1 then
				g.adj[e.node0] = g.adj[e.node0] or {}
				table.insert(g.adj[e.node0], { to = e.node1, len = len, edge = e.id, index = i })
			end
			if drive and dir ~= 1 then
				g.adj[e.node1] = g.adj[e.node1] or {}
				table.insert(g.adj[e.node1], { to = e.node0, len = len, edge = e.id, index = i })
			end
			for cx = cell(math.min(e.x0, e.x1)), cell(math.max(e.x0, e.x1)) do
				for cy = cell(math.min(e.y0, e.y1)), cell(math.max(e.y0, e.y1)) do
					local k = cx .. ":" .. cy
					g.grid[k] = g.grid[k] or {}
					table.insert(g.grid[k], i)
				end
			end
		end
	end
	return g
end

-- The way out of the construction whose street is edge index ci: the
-- node of its streets (those joined to ci through construction streets)
-- that a town street meets, nearest to (x, y). Returns a snapped point at
-- that node on the town street there (the first one read), with node set,
-- or nil when the construction meets no town street.
local function mouth(g, ci, x, y)
	local seen, queue, best, bestD = { [ci] = true }, { ci }, nil, math.huge
	local head = 1
	while queue[head] do
		local e = g.edges[queue[head]]
		head = head + 1
		for _, n in ipairs({ e.n0, e.n1 }) do
			for _, j in ipairs(g.at[n] or {}) do
				local o = g.edges[j]
				if not o.con then
					local p = g.nodes[n]
					local d = (p.x - x) ^ 2 + (p.y - y) ^ 2
					if d < bestD or (d == bestD and best and tostring(n) < tostring(best.node)) then
						best, bestD = { node = n, edge = j }, d
					end
				elseif not seen[j] then
					seen[j] = true
					queue[#queue + 1] = j
				end
			end
		end
	end
	if not best then return nil end
	local o = g.edges[best.edge]
	local p = g.nodes[best.node]
	return { edge = best.edge, t = (o.n0 == best.node) and 0 or 1, x = p.x, y = p.y,
		d = math.sqrt(bestD), node = best.node }
end

-- The nearest point on a town street within maxD of (x, y): { edge =
-- index, t (0 at node0, 1 at node1), x, y, d }, or nil. When a
-- construction's street is nearer than any town street, the point is the
-- construction's way out instead (mouth: node set, the way starts there).
function roads.snap(g, x, y, maxD)
	if type(g) ~= "table" or not finite(x) or not finite(y) then return nil end
	maxD = maxD or roads.SNAP_STOP
	local best, bestCon, seen = nil, nil, {}
	for cx = cell(x - maxD), cell(x + maxD) do
		for cy = cell(y - maxD), cell(y + maxD) do
			for _, i in ipairs(g.grid[cx .. ":" .. cy] or {}) do
				if not seen[i] then
					seen[i] = true
					local e = g.edges[i]
					local dx, dy = e.x1 - e.x0, e.y1 - e.y0
					local L2 = dx * dx + dy * dy
					local t = L2 > 0 and ((x - e.x0) * dx + (y - e.y0) * dy) / L2 or 0
					t = math.max(0, math.min(1, t))
					local px, py = e.x0 + t * dx, e.y0 + t * dy
					local d = math.sqrt((x - px) ^ 2 + (y - py) ^ 2)
					local cur
					if e.con then cur = bestCon else cur = best end
					if d <= maxD and (not cur or d < cur.d or (d == cur.d and i < cur.edge)) then
						cur = { edge = i, t = t, x = px, y = py, d = d }
						if e.con then bestCon = cur else best = cur end
					end
				end
			end
		end
	end
	if bestCon and (not best or bestCon.d < best.d) then
		return mouth(g, bestCon.edge, x, y) or best
	end
	return best
end

------------------------------------------------------------------------
-- Dijkstra
------------------------------------------------------------------------

-- a binary heap of { d, node }
local function push(h, d, n)
	local i = #h + 1
	h[i] = { d, n }
	while i > 1 do
		local p = math.floor(i / 2)
		if h[p][1] <= h[i][1] then break end
		h[p], h[i] = h[i], h[p]
		i = p
	end
end
local function pop(h)
	local top = h[1]
	local last = table.remove(h)
	if #h > 0 then
		h[1] = last
		local i = 1
		while true do
			local l, r, s = 2 * i, 2 * i + 1, i
			if h[l] and h[l][1] < h[s][1] then s = l end
			if h[r] and h[r][1] < h[s][1] then s = r end
			if s == i then break end
			h[s], h[i] = h[i], h[s]
			i = s
		end
	end
	return top
end

-- The heap, for lanes.lua's search on the lane graph (spec 5.7 3: the same
-- Dijkstra on the lanes). Only handed out: roads' own searches use it as
-- before.
roads.heapPush, roads.heapPop = push, pop

-- The ways from one snapped point to others. Returns a list in the order of
-- targets: { d, points = { {x, y}, ... }, edges = { edge id, ... } } or false
-- when there is no way. edges: the streets the way runs along, in its order,
-- the two it starts and ends on too (a tram's track goes there). Only as
-- much of the graph is searched as the targets need.
function roads.ways(g, from, targets)
	local out = {}
	if not from then
		for i = 1, #targets do out[i] = false end
		return out
	end
	local fe = g.edges[from.edge]
	local START = {}
	local dist, prev, inEdge, done = {}, {}, {}, {}
	local heap = {}
	local function relax(n, d, p, e)
		if dist[n] == nil or d < dist[n] then
			dist[n], prev[n], inEdge[n] = d, p, e
			push(heap, d, n)
		end
	end
	if from.node ~= nil then
		-- a construction's way out: every town street there, either way
		relax(from.node, 0, START, nil)
	else
		if fe.dir ~= -1 then relax(fe.n1, (1 - from.t) * fe.len, START, fe.id) end
		if fe.dir ~= 1 then relax(fe.n0, from.t * fe.len, START, fe.id) end
	end
	-- the nodes the targets need settled
	local need, left = {}, 0
	for _, t in ipairs(targets) do
		if t then
			local e = g.edges[t.edge]
			for _, n in ipairs(t.node ~= nil and { t.node } or { e.n0, e.n1 }) do
				if not need[n] then need[n], left = true, left + 1 end
			end
		end
	end
	while left > 0 and #heap > 0 do
		local top = pop(heap)
		local d, n = top[1], top[2]
		if not done[n] and d <= dist[n] then
			done[n] = true
			if need[n] then left = left - 1 end
			for _, a in ipairs(g.adj[n] or {}) do
				if not done[a.to] then relax(a.to, d + a.len, n, a.edge) end
			end
		end
	end
	local function nodePath(n)
		local list, edges = {}, {}
		local guard = 0
		while n ~= START and n ~= nil and guard < 100000 do
			guard = guard + 1
			list[#list + 1] = n
			edges[#edges + 1] = inEdge[n]
			n = prev[n]
		end
		local pts = { { x = from.x, y = from.y } }
		local ids = {}
		for i = #list, 1, -1 do
			local p = g.nodes[list[i]]
			pts[#pts + 1] = { x = p.x, y = p.y }
			if edges[i] ~= nil and ids[#ids] ~= edges[i] then ids[#ids + 1] = edges[i] end
		end
		return pts, ids
	end
	for i, t in ipairs(targets) do
		local best, via = nil, nil
		if t and t.node ~= nil then
			-- a construction's way out: the way ends at its node, the
			-- town street the point was tied to is not taken
			if from.node == t.node then
				best, via = 0, START
			elseif dist[t.node] then
				best, via = dist[t.node], t.node
			end
		elseif t then
			local e = g.edges[t.edge]
			-- along the same edge, when its direction allows
			if t.edge == from.edge and (e.dir == 0 or (e.dir == 1 and t.t >= from.t) or (e.dir == -1 and t.t <= from.t)) then
				best, via = math.abs(t.t - from.t) * e.len, START
			end
			-- into the edge at node0 (then towards node1) or at node1
			if e.dir ~= -1 and dist[e.n0] and (not best or dist[e.n0] + t.t * e.len < best) then
				best, via = dist[e.n0] + t.t * e.len, e.n0
			end
			if e.dir ~= 1 and dist[e.n1] and (not best or dist[e.n1] + (1 - t.t) * e.len < best) then
				best, via = dist[e.n1] + (1 - t.t) * e.len, e.n1
			end
		end
		if best then
			local pts, ids
			if via == START then
				pts, ids = { { x = from.x, y = from.y } }, (from.node ~= nil and t.node ~= nil) and {} or { fe.id }
			else
				pts, ids = nodePath(via)
			end
			pts[#pts + 1] = { x = t.x, y = t.y }
			local last = g.edges[t.edge].id
			if t.node == nil and ids[#ids] ~= last then ids[#ids + 1] = last end
			out[i] = { d = best, points = pts, edges = ids }
		else
			out[i] = false
		end
	end
	return out
end

------------------------------------------------------------------------
-- the tram's extra track: to the depot, and where it turns back
------------------------------------------------------------------------

-- How far from a stop (metres along the streets) the planner looks for a
-- place to turn back: the end of a street that goes nowhere at most this
-- far, a loop round a block that stays this close [推測: to be set on a
-- test map].
roads.TURN_REACH = 300

-- Dijkstra from starts ({ {node, d, edge index} }) over the streets that
-- are not a construction's, as far as limit; skip: an edge index left out;
-- pass(edge): the streets to go over instead (a construction's only on a
-- graph made with throughCon).
-- Returns dist, prev (node -> node before, START for a start), via (node
-- -> the edge index it was reached over).
local START = {}
local function search(g, starts, limit, skip, pass)
	pass = pass or function(e) return not (e and e.con) end
	local dist, prev, via, done, heap = {}, {}, {}, {}, {}
	local function relax(n, d, p, e)
		if d <= limit and (dist[n] == nil or d < dist[n]) then
			dist[n], prev[n], via[n] = d, p, e
			push(heap, d, n)
		end
	end
	for _, s in ipairs(starts) do relax(s[1], s[2], START, s[3]) end
	while #heap > 0 do
		local top = pop(heap)
		local d, n = top[1], top[2]
		if not done[n] and d <= dist[n] then
			done[n] = true
			for _, a in ipairs(g.adj[n] or {}) do
				local e = g.edges[a.index]
				if a.index ~= skip and pass(e) and not done[a.to] then relax(a.to, d + a.len, n, a.index) end
			end
		end
	end
	return dist, prev, via
end

-- The edge ids of the way to node, from its start on.
local function pathTo(g, prev, via, n)
	local list = {}
	local guard = 0
	while n ~= START and n ~= nil and guard < 100000 do
		guard = guard + 1
		local e = via[n]
		if e ~= nil then list[#list + 1] = g.edges[e].id end
		n = prev[n]
	end
	local out = {}
	for i = #list, 1, -1 do
		if out[#out] ~= list[i] then out[#out + 1] = list[i] end
	end
	return out
end

-- Whether node n is the end of a street that goes nowhere: one street
-- meets there, it is no construction's, and inside(x, y) (the area whose
-- streets were all read: at its rim a street seems to end where the read
-- stopped) holds.
local function deadEnd(g, n, inside)
	if g.degree[n] ~= 1 or g.conAt[n] then return false end
	local p = g.nodes[n]
	if inside and p and not inside(p.x, p.y) then return false end
	return true
end

-- Where a tram stopping at from (a snapped point, roads.snap) turns back,
-- the shortest of:
--   "end": the end of a street that goes nowhere; cost = twice the way
--     there (a tram turns back where the street and its track end),
--   "loop": round the streets back to the stop's own street (a block);
--     cost = one round: the stop's street and the way from one of its
--     ends to the other without it.
-- Only within reach (roads.TURN_REACH): the way to an end at most reach,
-- the way round at most twice reach. Returns { kind, cost, edges = the
-- street ids to lay track on, the stop's street first } or nil.
function roads.turnaround(g, from, reach, inside)
	if type(g) ~= "table" or type(from) ~= "table" or not g.edges[from.edge] then return nil end
	reach = reach or roads.TURN_REACH
	local fe = g.edges[from.edge]
	local best = nil
	local function offer(kind, cost, edges)
		if not best or cost < best.cost - 1e-9 then best = { kind = kind, cost = cost, edges = edges } end
	end
	-- the ends within reach, either way off the stop
	local starts = {}
	if fe.dir ~= -1 then starts[#starts + 1] = { fe.n1, (1 - from.t) * fe.len, from.edge } end
	if fe.dir ~= 1 then starts[#starts + 1] = { fe.n0, from.t * fe.len, from.edge } end
	local dist, prev, via = search(g, starts, reach)
	local ends = {}
	for n, d in pairs(dist) do
		if deadEnd(g, n, inside) then ends[#ends + 1] = { n = n, d = d } end
	end
	table.sort(ends, function(a, b)
		if a.d ~= b.d then return a.d < b.d end
		return tostring(a.n) < tostring(b.n)
	end)
	if ends[1] then offer("end", 2 * ends[1].d, pathTo(g, prev, via, ends[1].n)) end
	-- round the block: from one end of the stop's street to the other
	-- without it, both ways round when the street is two-way
	for _, pair in ipairs({ { fe.n1, fe.n0, fe.dir ~= -1 }, { fe.n0, fe.n1, fe.dir ~= 1 } }) do
		local a, b, ok = pair[1], pair[2], pair[3]
		if ok and a ~= b then
			local d2, p2, v2 = search(g, { { a, 0, nil } }, 2 * reach, from.edge)
			if d2[b] then
				local edges = { fe.id }
				for _, id in ipairs(pathTo(g, p2, v2, b)) do
					if id ~= fe.id then edges[#edges + 1] = id end
				end
				offer("loop", fe.len + d2[b], edges)
			end
		end
	end
	return best
end

-- The nodes of a depot that a tram leaves it by, among those given (the
-- depot's own reading of its way out), kept when a street that is no
-- construction's meets them; when none does, the node of such a street
-- nearest to (x, y) within maxD. Returns a list (may be empty).
function roads.entryNodes(g, nodes, x, y, maxD)
	local function open(n) return g.openAt[n] == true end
	local out = {}
	for _, n in ipairs(type(nodes) == "table" and nodes or {}) do
		if g.nodes[n] and open(n) then out[#out + 1] = n end
	end
	if #out > 0 or not finite(x) or not finite(y) then return out end
	local best, bestD = nil, (maxD or 80) ^ 2
	for n, p in pairs(g.nodes) do
		local d = (p.x - x) ^ 2 + (p.y - y) ^ 2
		if open(n) and (d < bestD or (d == bestD and (best == nil or tostring(n) < tostring(best)))) then best, bestD = n, d end
	end
	if best ~= nil then out[1] = best end
	return out
end

-- The shortest way from any of the nodes to a street of targets (a set of
-- edge ids), over streets that are no construction's (or those pass(edge)
-- takes, search). Returns { d, edges
-- = the street ids from the first node up to the target street, that
-- street not included } or nil when none is reached. A node on a target
-- street is a way of length 0.
function roads.reachLine(g, nodes, targets, pass)
	if type(g) ~= "table" or type(targets) ~= "table" or next(targets) == nil then return nil end
	local starts = {}
	for _, n in ipairs(type(nodes) == "table" and nodes or {}) do
		if g.nodes[n] then starts[#starts + 1] = { n, 0, nil } end
	end
	if #starts == 0 then return nil end
	local onTarget = {}
	for _, e in ipairs(g.edges) do
		if targets[e.id] then onTarget[e.n0], onTarget[e.n1] = true, true end
	end
	local dist, prev, via = search(g, starts, math.huge, nil, pass)
	local best, bestD = nil, math.huge
	for n, d in pairs(dist) do
		if onTarget[n] and (d < bestD or (d == bestD and tostring(n) < tostring(best))) then best, bestD = n, d end
	end
	if best == nil then return nil end
	local edges = {}
	for _, id in ipairs(pathTo(g, prev, via, best)) do
		if not targets[id] then edges[#edges + 1] = id end
	end
	return { d = bestD, edges = edges, node = best }
end

------------------------------------------------------------------------
-- the base game's ways (read.findPath) on the streets read
------------------------------------------------------------------------

local function project(e, x, y)
	local dx, dy = e.x1 - e.x0, e.y1 - e.y0
	local L2 = dx * dx + dy * dy
	local t = L2 > 0 and ((x - e.x0) * dx + (y - e.y0) * dy) / L2 or 0
	t = math.max(0, math.min(1, t))
	return { x = e.x0 + t * dx, y = e.y0 + t * dy }, t
end

local function endAt(e, n)
	if n == e.node0 then return { x = e.x0, y = e.y0 } end
	return { x = e.x1, y = e.y1 }
end

local function sharedNode(a, b)
	if a.node0 == b.node0 or a.node0 == b.node1 then return a.node0 end
	if a.node1 == b.node0 or a.node1 == b.node1 then return a.node1 end
	return nil
end

local function nearestEnd(e, p)
	local d0 = (e.x0 - p.x) ^ 2 + (e.y0 - p.y) ^ 2
	local d1 = (e.x1 - p.x) ^ 2 + (e.y1 - p.y) ^ 2
	return d0 <= d1 and e.node0 or e.node1
end

local function otherEnd(e, n)
	return n == e.node0 and e.node1 or e.node0
end

-- below this many metres from the street's middle a lane says no side
-- (a node's lanes, a lane on the middle)
roads.LANE_SIDE_MIN = 0.1

-- The side of street e's middle the path's lane on it is on, for the way
-- from node entry to node exit: 1 = left of that direction, -1 = right,
-- nil when no step on e carries its lane (read.findPath's off, ax, ay). from,
-- to: only steps[from..to] (the steps of that one pass along e).
-- The lane lies off (metres) to the left of its own direction ax, ay
-- [計測: 2026-11-30, St Mary Cray's lines 43117 and 73972: a street's lane
-- with off -2 ends 2 m to the right of where its next lane, on a node with
-- off 0, starts; every bus and tram lane read -2, in right-hand traffic]:
-- its own direction against the way's gives the side, so either rule of
-- the road gives its own side.
function roads.laneSide(steps, byId, e, entry, exit, from, to)
	if type(steps) ~= "table" or type(e) ~= "table" then return nil end
	local p0, p1 = endAt(e, entry), endAt(e, exit)
	local tx, ty = p1.x - p0.x, p1.y - p0.y
	for i = from or 1, to or #steps do
		local st = steps[i]
		if type(st) == "table" and byId[st.entity] == e and finite(st.off) and math.abs(st.off) >= roads.LANE_SIDE_MIN
			and finite(st.ax) and finite(st.ay) then
			local dot = st.ax * tx + st.ay * ty
			if dot ~= 0 then
				local left = st.off * (dot > 0 and 1 or -1)
				return left > 0 and 1 or -1
			end
		end
	end
	return nil
end

-- A way of the base game's path search (read.findPath's steps) as the
-- router's ways are: { d, points, edges, enter, leave }. byId: the streets
-- read (model.streetById); a step on an entity that is no street read
-- (inside a station, past the read) has no shape here: the streets on both
-- sides of it are joined by a straight line. a, b: where the leg starts
-- and ends ({x, y}, the stops'
-- working points). points: from a's place on its street (when the path
-- starts on a street read: its stop is on it) or the first street's end
-- the path comes in by, along the streets' ends, to b's place on its
-- street or the last street's end it leaves by; with no street read at all
-- a and b. d: the length of points (the streets as straight lines, as the
-- router counts them). edges: the street ids in order, each once in a row
-- (a street split by a stop's node comes as several steps). enter = {
-- edge, node }: the last street and the node it is entered by; leave = {
-- edge, node }: the first street and the node it is left by, when the
-- path starts on it (roads.turnsBack). sides: per piece of points (points[i]
-- -> points[i + 1]) the side of the street's middle its lane is on, 1 =
-- left of the way's direction, -1 = right, nil = not known (geometry.
-- sideOffset; roads.laneSide). nil when steps is no list.
function roads.stepsWay(byId, steps, a, b)
	if type(steps) ~= "table" then return nil end
	byId = type(byId) == "table" and byId or {}
	local known, firstKnown, lastKnown, span = {}, nil, nil, {}
	for i, st in ipairs(steps) do
		local e = type(st) == "table" and byId[st.entity] or nil
		if e and finite(e.x0) and finite(e.y0) and finite(e.x1) and finite(e.y1) then
			-- the steps each known street stands for (from, to): a street
			-- passed again later in the leg gets its own lane there
			if known[#known] ~= e then
				known[#known + 1] = e
				span[#known] = { i, i }
			else
				span[#known][2] = i
			end
			firstKnown = firstKnown or i
			lastKnown = i
		end
	end
	if #known == 0 then
		local pts = { { x = a.x, y = a.y }, { x = b.x, y = b.y } }
		return { d = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2), points = pts, edges = {} }
	end
	-- each street's entry and exit node: the node it shares with the next
	-- one, else the end nearest to it (a street the read has not between)
	local entry, exit = {}, {}
	if #known == 1 then
		local e = known[1]
		local _, ta = project(e, a.x, a.y)
		local _, tb = project(e, b.x, b.y)
		entry[1] = ta <= tb and e.node0 or e.node1
		exit[1] = otherEnd(e, entry[1])
	else
		local e1, e2 = known[1], known[2]
		local s = sharedNode(e1, e2)
		if s == nil then
			local d0 = math.min((e1.x0 - e2.x0) ^ 2 + (e1.y0 - e2.y0) ^ 2, (e1.x0 - e2.x1) ^ 2 + (e1.y0 - e2.y1) ^ 2)
			local d1 = math.min((e1.x1 - e2.x0) ^ 2 + (e1.y1 - e2.y0) ^ 2, (e1.x1 - e2.x1) ^ 2 + (e1.y1 - e2.y1) ^ 2)
			s = d0 <= d1 and e1.node0 or e1.node1
		end
		exit[1] = s
		entry[1] = otherEnd(e1, s)
		for j = 2, #known do
			local e, prev = known[j], exit[j - 1]
			if prev == e.node0 or prev == e.node1 then
				entry[j] = prev
			else
				entry[j] = nearestEnd(e, endAt(known[j - 1], prev))
			end
			exit[j] = otherEnd(e, entry[j])
		end
	end
	local pts, sides = {}, {}
	-- the path starts on its first street (the stop is on it) or comes
	-- onto it from inside a station
	if firstKnown == 1 then
		pts[1] = (project(known[1], a.x, a.y))
	else
		pts[1] = endAt(known[1], entry[1])
	end
	for j = 1, #known - 1 do
		sides[#pts] = roads.laneSide(steps, byId, known[j], entry[j], exit[j], span[j][1], span[j][2])
		pts[#pts + 1] = endAt(known[j], exit[j])
		-- between two streets that do not meet (inside a station): no lane
		if entry[j + 1] ~= exit[j] then pts[#pts + 1] = endAt(known[j + 1], entry[j + 1]) end
	end
	local last = known[#known]
	sides[#pts] = roads.laneSide(steps, byId, last, entry[#known], exit[#known], span[#known][1], span[#known][2])
	if lastKnown == #steps then
		pts[#pts + 1] = (project(last, b.x, b.y))
	else
		pts[#pts + 1] = endAt(last, exit[#known])
	end
	local d = 0
	for i = 2, #pts do d = d + math.sqrt((pts[i].x - pts[i - 1].x) ^ 2 + (pts[i].y - pts[i - 1].y) ^ 2) end
	local ids = {}
	for j, e in ipairs(known) do ids[j] = e.id end
	local out = { d = d, points = pts, edges = ids, enter = { edge = last.id, node = entry[#known] }, sides = sides }
	if firstKnown == 1 then out.leave = { edge = known[1].id, node = exit[1] } end
	return out
end

-- Whether way after leaves its first stop back along the street way
-- before came in on (both roads.stepsWay's): the same street, left by the
-- node it was entered by. No vehicle turns round at a stop in the middle
-- of a street; the planner's own search drew it so (St Mary Cray,
-- 2026-11-30 [計測]).
function roads.turnsBack(before, after)
	if type(before) ~= "table" or type(after) ~= "table" then return false end
	local i, o = before.enter, after.leave
	if type(i) ~= "table" or type(o) ~= "table" then return false end
	return i.edge == o.edge and i.node ~= nil and i.node == o.node
end

-- Whether roads.turnsBack can tell anything for these two ways: both
-- carry the node their street is entered / left by (roads.stepsWay's
-- enter and leave). The planner's own search gives none, so turnsBack
-- answers false there even when its way turns round (2026-11-30).
function roads.turnKnown(before, after)
	if type(before) ~= "table" or type(after) ~= "table" then return false end
	local i, o = before.enter, after.leave
	return type(i) == "table" and type(o) == "table" and i.node ~= nil and o.node ~= nil
end

------------------------------------------------------------------------
-- the router: ways between plan points, kept
------------------------------------------------------------------------

local function pkey(p, maxD)
	return string.format("%.1f,%.1f,%d", p.x, p.y, maxD or roads.SNAP_STOP)
end

-- r = roads.router(graph); points are { x, y, snap = max metres }.
function roads.router(g)
	local r = { graph = g, snaps = {}, ways = {}, searches = 0 }
	local function snapOf(p)
		local k = pkey(p, p.snap)
		local s = r.snaps[k]
		if s == nil then
			s = roads.snap(g, p.x, p.y, p.snap or roads.SNAP_STOP) or false
			r.snaps[k] = s
		end
		return s, k
	end
	r.snapOf = snapOf
	-- Finds the ways between every two of the points (both directions) that
	-- are not known yet: one search from each point that misses some.
	function r.prepare(points)
		for _, a in ipairs(points) do
			local sa, ka = snapOf(a)
			local want, wantKeys = {}, {}
			for _, b in ipairs(points) do
				local sb, kb = snapOf(b)
				local wk = ka .. ">" .. kb
				if kb ~= ka and r.ways[wk] == nil then
					if not sa or not sb then
						r.ways[wk] = false
					else
						want[#want + 1], wantKeys[#wantKeys + 1] = sb, wk
					end
				end
			end
			if #want > 0 then
				r.searches = r.searches + 1
				local res = roads.ways(g, sa, want)
				for i, wk in ipairs(wantKeys) do r.ways[wk] = res[i] end
			end
		end
	end
	-- The way from a to b: { d, points } or false (none, or a point is not
	-- on the roads). The same point: a way of length 0.
	function r.way(a, b)
		local sa, ka = snapOf(a)
		local sb, kb = snapOf(b)
		if not sa or not sb then return false end
		if ka == kb then
			-- a construction's way out is a node: no street of its own
			return { d = 0, points = { { x = sa.x, y = sa.y } }, edges = sa.node ~= nil and {} or { g.edges[sa.edge].id } }
		end
		local wk = ka .. ">" .. kb
		if r.ways[wk] == nil then r.prepare({ a, b }) end
		return r.ways[wk]
	end
	return r
end

return roads
