-- Bus Hub Planner: what the e2e's series and paths commands read of the open
-- planner (react Lua state), made only when such a command asks
-- (e2e_bridge.lua, e2e_proto.ASK_KEY), never on the window's heartbeat:
-- the map's lines with their points and the groups' ways leg by leg are far
-- more than the state's counts, and the window writes the state every
-- second while a test runs.
--
-- Pure Lua on the window's model (m): the map's records of what it drew
-- (ui.lua workOutLines' descs, m.mapMarkers) and the ways the model worked
-- out and keeps (model.routeInfo, m.routers). Nothing here works a way out
-- again unless the router lost it, and nothing changes the plan or the map.
local coverage = require "hummer_bus_hub_planner::/gui/bus_hub_planner/coverage.lua"
local coverstat = require "hummer_bus_hub_planner::/gui/bus_hub_planner/coverstat.lua"
local geometry = require "hummer_bus_hub_planner::/gui/bus_hub_planner/geometry.lua"
local model = require "hummer_bus_hub_planner::/gui/bus_hub_planner/model.lua"
local planMod = require "hummer_bus_hub_planner::/gui/bus_hub_planner/plan.lua"
local present = require "hummer_bus_hub_planner::/gui/bus_hub_planner/present.lua"
local read = require "hummer_bus_hub_planner::/gui/bus_hub_planner/game_read.lua"
local roads = require "hummer_bus_hub_planner::/gui/bus_hub_planner/roads.lua"
local route = require "hummer_bus_hub_planner::/gui/bus_hub_planner/route.lua"

local dump = {}

-- entries listed at most (the probe takes an answer of 1,000,000 characters)
dump.LIMIT = 300
-- the kinds that are many (up to 350 building cells, 400 street lines):
-- counted only, unless kind names them or points is true; listed, they
-- would fill the limit before the routes and the marks (bottom up)
dump.HEAVY = { road = true, building = true }

local function r1(v)
	if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return nil end
	return math.floor(v * 10 + 0.5) / 10
end
local function r3(v)
	if type(v) ~= "number" or v ~= v then return nil end
	return math.floor(v * 1000 + 0.5) / 1000
end

-- points { {x, y} } as one flat list x1, y1, x2, y2 ... in metres (0.1 m):
-- one table instead of one per point, as the GUI save data carries it
local function flat(points)
	local out = {}
	for _, p in ipairs(type(points) == "table" and points or {}) do
		local x, y = r1(p.x), r1(p.y)
		if x and y then
			out[#out + 1] = x
			out[#out + 1] = y
		end
	end
	return out
end

local function copyList(t)
	local out = {}
	for _, v in ipairs(type(t) == "table" and t or {}) do out[#out + 1] = v end
	return out
end

local function color(rgb, alpha)
	if type(rgb) ~= "table" then return nil end
	return { r3(rgb[1]), r3(rgb[2]), r3(rgb[3]), r3(alpha or 1) }
end

-- the kind of a mark from its key (ui.lua's place keys)
local function markOf(mk)
	local key = tostring(mk.key)
	local out = { kind = "marker", key = key, x = r1(mk.x), y = r1(mk.y), size = mk.size, shown = mk.shown == true,
		class = mk.class, layer = mk.layer }
	-- layer: the map's layer it is in (ui.lua MAP_LAYERS; the marks are
	-- listed bottom up)
	-- the hub and its candidates: x, y are where the mark is drawn (the
	-- station's middle); calcX, calcY where the window works from; station
	-- "rail" or "bus" ("harbour", "airport": a port's), choosable false for
	-- a train station and a port; apart: on no road, drawn yellow
	if mk.calcX ~= nil then out.calcX, out.calcY = r1(mk.calcX), r1(mk.calcY) end
	if mk.station ~= nil then out.station, out.choosable = mk.station, mk.choosable == true end
	if mk.apart then out.apart = true end
	-- the train station mark's tooltip, "{name} (station)" (spec 11.6)
	if mk.tooltip ~= nil then out.tooltip = mk.tooltip end
	-- the same tooltip on the train station mark's icon inside it (the
	-- part that may take the mouse, 2026-12-09); none: no icon drawn
	if mk.iconTooltip ~= nil then out.iconTooltip = mk.iconTooltip end
	if key:match("^s") then
		out.mark, out.stop = "stop", key:sub(2)
		-- a terminal among the stops (drawn at its middle, x, y)
		if mk.terminal then out.terminal = true end
		-- a street stop drawn as rectangles (stopRect): this mark has no
		-- picture, only takes the mouse (spec 11.7)
		if mk.target then out.target = true end
		-- the number of the badge in it (spec 11.24)
		if mk.number then out.number = mk.number end
		-- why it has its colour (a mark with its picture only):
		-- current, owner, loose (lines tab), neutral, planned, loose,
		-- delete (stops tab), excluded (model.stopGroup)
		if mk.colourFrom ~= nil then out.colourFrom = mk.colourFrom end
		-- an excluded stop's ×: base's window close icon as the legend's
		-- (icon: its path, class bhp-map-x, size and margin in UI px)
		if type(mk.xIcon) == "table" then
			out.xIcon = { icon = mk.xIcon.icon, class = mk.xIcon.class, size = mk.xIcon.size, margin = mk.xIcon.margin }
		end
	elseif key:match("^o[gn]%d+$") then
		-- where a stop to move is still: target and colourFrom (moveFrom)
		-- as a stop's
		out.mark, out.stop = "stopFrom", key:sub(2)
		if mk.target then out.target = true end
		if mk.colourFrom ~= nil then out.colourFrom = mk.colourFrom end
	elseif key:match("^h%d+$") then
		out.mark, out.candidate = "candidate", tonumber(key:sub(2))
	elseif key:match("^p%d+$") then
		out.mark, out.port = "port", tonumber(key:sub(2))
	else
		out.mark = key -- hub, hoverlabel
		-- the hovered stop's label (spec 11.26 2, 3b): its stop, name and
		-- people in reach
		if mk.hoverLabel then
			out.hoverLabel = true
			-- right over its mark:
			-- the mark it is over (markX, markY, world), the mark's top
			-- (markTop, map px over its middle), how far the label's
			-- bottom is over the mark's middle (lift: markTop + 2 unless
			-- kept inside at the map's top), on a ground (the mock's .tip);
			-- hub: the hub's tag or H
			out.markX, out.markY, out.markTop, out.lift = r1(mk.markX), r1(mk.markY), r1(mk.markTop), r1(mk.lift)
			out.ground = mk.ground == true
			if mk.hub then out.hub = true end
			-- whether the label was moved to stay inside the map (keptX:
			-- across, keptY: up or down; nil: where labelAbove puts it)
			if mk.keptX then out.keptX = true end
			if mk.keptY then out.keptY = true end
			-- under the mark, as it does not fit over it (item 5)
			if mk.below then out.below, out.markBottom = true, mk.markBottom end
		end
		if mk.stop ~= nil then out.stop = mk.stop end
		if mk.name ~= nil then out.name = mk.name end
		if mk.n ~= nil then out.n = mk.n end
		-- the stops tab's label's second number (spec 11.41: the people
		-- whose destination is a reached shop or work; absent on the
		-- lines tab and when not read: twoNumbers tells those apart) and
		-- the icons before the numbers ("town", "industry" / "person")
		if mk.visit ~= nil then out.visit = mk.visit end
		if mk.twoNumbers then out.twoNumbers = true end
		if type(mk.icons) == "table" then
			out.icons = {}
			for i, k in ipairs(mk.icons) do out.icons[i] = k end
		end
	end
	return out
end

-- The map's lines, bottom up (order 1 = drawn under every other; the Chart
-- gets them the other way round, ui.lua BHP-8), then the stop marks.
-- args: kind (one kind only), group (only that group's route, and the
-- marks and rectangles of its stops), points (true: the points of every entry; false:
-- none; nil: all but the roads' and the buildings'), limit. The roads and
-- the buildings are listed only when kind names them or points is true.
-- Returns the answer, or nil and why.
function dump.series(m, args)
	args = args or {}
	local c = m.mapLines
	if type(c) ~= "table" or type(c.descs) ~= "table" then
		return nil, "the map has drawn no lines yet (open the planner with parts map, markers or all, and wait a frame)"
	end
	local limit = args.limit or dump.LIMIT
	local entries, counts, total = {}, {}, 0
	local truncated = false
	local function want(e)
		if args.kind and e.kind ~= args.kind then return false end
		if args.group ~= nil then
			if e.kind == "route" or e.kind == "stopNumber" then return e.group == args.group end
			if (e.kind == "marker" and e.mark == "stop") or e.kind == "stopRect" then
				-- its stops, also those it shares with another group
				-- (alsoIn: drawn as its own when it is the current one)
				local s = planMod.stop(m.state, e.stop)
				return s ~= nil and planMod.inGroup(s, args.group)
			end
			return false
		end
		return true
	end
	local function push(e, pts)
		counts[e.kind] = (counts[e.kind] or 0) + 1
		total = total + 1
		e.order = total
		if not want(e) then return end
		if #entries >= limit then
			truncated = true
			return
		end
		if dump.HEAVY[e.kind] and args.kind ~= e.kind and args.points ~= true then return end
		local withPoints = args.points
		if withPoints == nil then withPoints = not dump.HEAVY[e.kind] end
		if pts then
			e.n = #pts
			if withPoints then e.xy = flat(pts) end
		end
		if not withPoints then e.edges = nil end
		entries[#entries + 1] = e
	end
	for _, d in ipairs(c.descs) do
		local e = { kind = d.kind, color = color(d.rgb, d.alpha), width = d.width, dashed = d.dashed == true,
			strokes = d.strokes }
		if d.kind == "building" then
			e.x, e.y, e.size, e.use, e.level = r1(d.x), r1(d.y), d.size, d.use, d.level
			e.dashed = nil
			push(e, nil)
		else
			e.group, e.leg, e.road, e.built, e.current = d.group, d.leg, d.road, d.built, d.current
			e.line, e.name, e.stop, e.state, e.side = d.line, d.name, d.stop, d.state, d.side
			-- a route: "solid" or "faint" (width and color's alpha above),
			-- where its way came from, and whether it waits for it
			e.style, e.source, e.pending = d.style, d.source, d.pending
			-- a route's side of the street's middle ("left", "right",
			-- "mixed", "none": not moved) and by how many map pixels
			e.offsetPx = d.offsetPx
			if d.edges then e.edges = copyList(d.edges) end
			-- a stop's rectangle (spec 11.7): its stop and station (nil for
			-- one to place), its middle (m), its size (map px), whether it
			-- is to place (orange, spec 11.8), the colour of its edge (a piece on a
			-- route line); its ends are xy
			if d.kind == "stopRect" then
				e.dashed = nil
				e.station, e.x, e.y = d.station, r1(d.x), r1(d.y)
				e.lengthPx, e.widthPx, e.planned = d.lengthPx, d.widthPx, d.planned == true
				e.border = color(d.border, 1)
				-- why its colour (model.stopRectsOf): current, owner,
				-- loose on the lines tab; neutral, planned, loose, delete,
				-- moveFrom on the stops tab
				e.colourFrom = d.colourFrom
				-- a frame with nothing in it (the old place of one moved or held)
				if d.outline then e.outline = true end
			end
			push(e, d.points)
		end
	end
	-- the stop under the mouse: its range is a disc (fillstate), no line;
	-- x, y where it is counted from and drawn (coverage.at)
	if m.mapHover ~= nil then
		local s = planMod.stop(m.state, m.mapHover)
		local hx, hy = nil, nil
		if s then hx, hy = coverage.at(s) end
		push({ kind = "hover", stop = m.mapHover, x = r1(hx), y = r1(hy) }, nil)
	end
	-- the current group's stops' number badges (spec 11.24, 11.45), bottom
	-- up, each drawn in its stop's mark (BHP-91): stop, group, n (the list's number), x, y (its
	-- mark, cx, cy), sizePx, color (its ground), look (image: base's
	-- pictures, plain or class: the square of the fallback, why), shown (inside the view), terminal, tooltip (its mark's)
	for _, b in ipairs(m.mapNumbers or {}) do
		push({ kind = "stopNumber", stop = b.stop, group = b.group, n = b.n, x = r1(b.x), y = r1(b.y),
			sizePx = b.sizePx, color = color(b.rgb, 1), look = b.look, why = b.why, shown = b.shown == true, terminal = b.terminal, tooltip = b.tooltip }, nil)
	end
	-- the marks over the Chart (stops, the hub, its candidates, labels)
	for _, mk in ipairs(m.mapMarkers or {}) do push(markOf(mk), nil) end
	local v = m.mapView
	local view = nil
	if type(v) == "table" then
		local okB, b = pcall(geometry.bounds, v)
		view = { zoom = v.zoom, cx = r1(v.cx), cy = r1(v.cy),
			box = okB and { r1(b.minx), r1(b.miny), r1(b.maxx), r1(b.maxy) } or nil }
	end
	local box = c.box and { r1(c.box.minx), r1(c.box.miny), r1(c.box.maxx), r1(c.box.maxy) } or nil
	return { town = m.town, tab = m.tab, view = view, margin = box, total = total, counts = counts,
		listed = #entries, truncated = truncated or nil, entries = entries }
end

------------------------------------------------------------------------
-- the groups' ways
------------------------------------------------------------------------

-- where a point is tied to the streets (roads.snap through the router):
-- { x, y, d, edge (the street's id), t, mouth (a construction's way out, at
-- node) } or { none = true } when no street is within reach
local function snapOut(r, p)
	local s = r and r.snapOf(p)
	if not s then return { none = true, reach = p.snap } end
	local ge = r.graph.edges[s.edge]
	return { x = r1(s.x), y = r1(s.y), d = r1(s.d), t = r3(s.t), edge = ge and ge.id, mouth = s.node ~= nil or nil,
		node = s.node, reach = p.snap }
end

local function straight(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

-- The ways of each group's lines, leg by leg, as the window worked them out
-- (model.routeInfo: the base game's path search, model.prepareWays; the
-- kept router of the group's kind where it could not be asked). args:
-- group (one group), k (one line of it), points (false: no points of the
-- legs).
-- Returns the answer, or nil and why.
function dump.paths(m, args)
	args = args or {}
	local groups = {}
	if args.group ~= nil and not planMod.group(m.state, args.group) then
		local ids = {}
		for _, g in ipairs(m.state.groups) do ids[#ids + 1] = tostring(g.id) end
		return nil, "no group " .. tostring(args.group) .. " (groups: " .. table.concat(ids, ", ") .. ")"
	end
	local hub = model.hub(m)
	-- the track the window reads for each street, and what the tram groups
	-- would lay (model.track: the track command's lay and laid)
	local okT, tr = pcall(model.track, m)
	local plan = {}
	if okT and tr then
		for _, e in ipairs(tr.lay or {}) do if e.id ~= nil then plan[e.id] = "lay" end end
		for _, e in ipairs(tr.laid or {}) do if e.id ~= nil then plan[e.id] = "laid" end end
	end
	local townHub = hub
	for _, g in ipairs(m.state.groups) do
		if args.group == nil or g.id == args.group then
			-- the group's lines start at its own first stop when the game's
			-- line does (model.groupHub)
			local hub = model.groupHub(m, g)
			local mode = planMod.mode(g)
			local info = model.routeInfo(m, g)
			local r = m.routers and m.routers[mode]
			local hubPt = { x = hub.x, y = hub.y, snap = hub.snap or roads.SNAP_HUB }
			-- a group that does not stop at the hub: its lines start at its
			-- first stop (route.lineStops), no "hub" in them
			local noHub = g.noHub == true
			local pts = {}
			local function pt(s)
				if s == hub then return hubPt end
				local p = pts[s]
				if not p then
					p = { x = s.x, y = s.y, snap = roads.SNAP_STOP }
					pts[s] = p
				end
				return p
			end
			local function idOf(s) return s == hub and "hub" or s.id end
			-- the hub and the group's placed stops, where they meet the streets
			local snaps = { { stop = "hub", at = snapOut(r, hubPt) } }
			for _, s in ipairs(planMod.placedGroupStops(m.state, g.id)) do
				snaps[#snaps + 1] = { stop = s.id, at = snapOut(r, pt(s)) }
			end
			local built = type(g.builtOrder) == "table" and planMod.status(m.state, g) == "built" and g.order == nil
			local lines = {}
			local streets, seen = {}, {}
			-- a BHP group's planned waypoints (spec 4.5, 8, 11.36:
			-- model.bhpWaypoints; nil: none worked out), only while the
			-- group is not built as it is (model.bhpPlanned): a built
			-- group's are the game line's, not a plan of before its build
			local okWp, wpPlan = pcall(function()
				return model.bhpPlanned(m, g) and model.bhpWaypoints(m, g) or nil
			end)
			if not okWp then wpPlan = nil end
			-- built as it is: what the last build in this window sent its
			-- lines (model.noteBuiltWaypoints; the carry-over of stage 8:
			-- paths' waypoints are those sent), wpFrom "sent"; none when this
			-- window did not build it
			local wpFrom = wpPlan and "plan" or nil
			if wpPlan == nil and planMod.status(m.state, g) == "built" and type(m.wpBuilt) == "table"
				and type(m.wpBuilt[g.id]) == "table" then
				local sentLines = {}
				for k, r in pairs(m.wpBuilt[g.id].lines or {}) do
					if type(r) == "table" and type(r.legs) == "table" then sentLines[k] = r.legs end
				end
				if next(sentLines) ~= nil then
					wpPlan, wpFrom = { lines = sentLines }, "sent"
				end
			end
			-- (spec 11.50: the game's problems by leg, the cut legs)
			local okLP, legProblems = pcall(model.legProblems, m, g)
			if not okLP then legProblems = {} end
			local cutLegs = {}
			local okCut, cut = pcall(model.trackCut, m, g)
			for _, l in ipairs(okCut and cut and cut.legs or {}) do cutLegs[l.k .. ":" .. l.i] = true end
			for k, order in ipairs(info.orders or {}) do
				if args.k == nil or args.k == k then
					local seq = route.lineStops(g.kind, hub, order, noHub)
					local stops, legs = {}, {}
					for _, s in ipairs(seq) do stops[#stops + 1] = idOf(s) end
					-- every leg of the line as the game runs it: back to the
					-- hub at the end (model.routeInfo's legs: where each way
					-- came from, source)
					local kept = info.legs and info.legs[k] or {}
					for i = 1, #seq do
						local a, b = seq[i], seq[i % #seq + 1]
						local lg = kept[i] or {}
						local w = lg.w
						local leg = { i = i, from = idOf(a), to = idOf(b), road = w and true or false,
							source = lg.source or "self", ms = lg.ms and r1(lg.ms) or nil }
						-- a BHP group's leg (spec 5.7, 11.36; model.searchBhp): its
						-- cost in seconds, the hub's platform and loops; bhpMiss
						-- and missWhy on a leg the lane graph did not reach
						if type(lg.cost) == "table" then
							leg.cost = {}
							for _, ck in ipairs({ "time", "turn", "homes", "hub", "track", "total" }) do
								leg.cost[ck] = type(lg.cost[ck]) == "number" and r1(lg.cost[ck]) or nil
							end
						end
						leg.hubTerminal, leg.hubLoops = lg.hubTerminal, lg.hubLoops
						leg.hubLoopUnknown = lg.hubLoopUnknown == true or nil
						leg.bhpMiss = lg.bhpMiss == true or nil
						leg.missWhy = lg.missWhy
						-- a tram group's leg (spec 5.7 7, 11.44): its graph, the
						-- streets the build lays track on for it, the dead ends
						-- it turns back at (nil: none), and whether it runs
						-- through the hub's station before that has its track
						leg.graph = lg.graph
						leg.newTrack = lg.newTrack and copyList(lg.newTrack) or nil
						leg.turnBack = lg.turnBack and copyList(lg.turnBack) or nil
						leg.hubPredicted = lg.hubPredicted == true or nil
						-- where a leg left and arrived (spec 4.5 5b, 11.37; a
						-- standard group's leg too, 11.47): { node
						-- ("entity:index"), station, terminal }; the stop's
						-- platform is its leg in's arrive (bhpMiss: its leg out's
						-- depart)
						local function at(x)
							if type(x) ~= "table" then return nil end
							return { node = x.node, station = x.station, terminal = x.terminal }
						end
						leg.depart, leg.arrive = at(lg.departAt), at(lg.arriveAt)
						-- a built BHP group's leg drawn as the game's line runs it
						-- (source "line", spec 11.47 R7): the waypoints it runs
						-- through and the nodes the BHP leg had
						-- (lineBhp, spec 11.50: BHP's own way between the game's
						-- terminals, where the game's way does not read)
						if lg.source == "line" or lg.source == "lineBhp" then
							leg.lineWaypoints, leg.planDepart, leg.planArrive = lg.lineWaypoints, lg.planDepart, lg.planArrive
						end
						-- a built group's leg the game tells a problem of, and
						-- whether its track is cut (spec 3.3, 8, 11.50)
						-- (a built line's: BHP's way by the settings now, which
						-- 路線を作る would make it on, spec 11.89)
						if type(lg.calc) == "table" then
							local ways = {}
							for _, e in ipairs(lg.calc.bhpEdges or {}) do ways[#ways + 1] = e.id end
							leg.calc = { source = lg.calc.source, edges = ways, missWhy = lg.calc.missWhy,
								cost = type(lg.calc.cost) == "table" and type(lg.calc.cost.total) == "number"
									and r1(lg.calc.cost.total) or nil,
								newTrack = lg.calc.newTrack and copyList(lg.calc.newTrack) or nil }
						end
						leg.problem = legProblems[k] and legProblems[k][i] or nil
						leg.cut = cutLegs[k .. ":" .. i] or nil
						-- its planned waypoints ({ entity, lane, param }, in the
						-- order passed), engineSame (the game's way was BHP's
						-- with none), capped (past the cap: none), wpWhy
						local wl = wpPlan and wpPlan.lines[k] and wpPlan.lines[k][i]
						if type(wl) == "table" then
							local ws = {}
							for _, w in ipairs(wl.waypoints or {}) do
								ws[#ws + 1] = { entity = w.entity, lane = w.lane, param = w.param }
							end
							leg.waypoints = ws
							leg.wpFrom = wpFrom
							-- (a loop's second line too: its own BHP way set
							-- against the engine, spec 4.5 6, 11.37)
							if wl.same ~= nil then leg.engineSame = wl.same == true end
							leg.capped = wl.capped == true or nil
							leg.wpWhy = wl.why
							leg.wpSplits = wl.splits
						end
						-- whether the leg leaves its first stop back along the
						-- street the leg before came in on (roads.turnsBack).
						-- Only the base game's ways carry the nodes to tell it
						-- by; next to a leg of the own search ("self") it is
						-- not known: uturn left out (null), uturnKnown false,
						-- never a false that reads as "no U-turn"
						local before = kept[(i - 2) % #seq + 1]
						if w and before and before.w then
							local known = leg.source ~= "self" and (before.source or "self") ~= "self"
								and roads.turnKnown(before.w, w)
							leg.uturnKnown = known
							if known then leg.uturn = roads.turnsBack(before.w, w) end
						end
						if w then
							leg.length = r1(w.d)
							leg.edges = copyList(w.edges)
							-- per piece of the way: the side of the street its
							-- lane is on (roads.stepsWay): L left, R right, - not
							-- known (the planner's own search: all -)
							local sd = {}
							for j = 1, math.max(0, #(w.points or {}) - 1) do
								local v = w.sides and w.sides[j]
								sd[j] = v == 1 and "L" or (v == -1 and "R" or "-")
							end
							leg.sides = table.concat(sd)
							if args.points ~= false then leg.xy = flat(w.points) end
							for _, id in ipairs(w.edges or {}) do
								if not seen[id] then
									seen[id] = true
									local st = m.streetById and m.streetById[id]
									streets[#streets + 1] = { edge = id, track = st and (st.track or "none") or nil,
										con = st and st.con == true or nil, plan = plan[id], known = st ~= nil }
								end
							end
						else
							-- no way on the streets: counted as the straight line
							-- times route.DETOUR (model.routeInfo's lengths)
							leg.length = r1(straight(a, b) * route.DETOUR)
							leg.edges = {}
							if args.points ~= false then leg.xy = flat({ a, b }) end
						end
						legs[#legs + 1] = leg
					end
					-- how the line's platforms were picked (spec 5.8, 8):
					-- platforms.lua's record of its search (nil: built and
					-- read from the game's line, or not searched)
					local pc = info.platformChoice and info.platformChoice[k] or nil
					local pcOut = nil
					if type(pc) == "table" then
						pcOut = {}
						for _, f in ipairs({ "mode", "searches", "greedySearches", "ms", "dpMs", "round", "greedy",
							"roundM", "greedyM", "changed", "capped", "dead", "why", "greedyAgain", "lenGuessed", "lenUnread" }) do
							local v = pc[f]
							pcOut[f] = type(v) == "number" and r1(v) or v
						end
					end
					lines[#lines + 1] = { k = k, line = g.lines and g.lines[k] or nil, stops = stops,
						length = r1(info.lengths and info.lengths[k]), legs = legs, platformChoice = pcOut }
				end
			end
			local tooFar = {}
			for id in pairs(info.tooFar or {}) do tooFar[#tooFar + 1] = id end
			table.sort(tooFar)
			groups[#groups + 1] = { id = g.id, name = g.name, customName = g.customName, kind = g.kind, mode = mode,
				status = planMod.status(m.state, g), noHub = noHub,
				-- whose ways the legs are: "bhp" (the lane graph's, spec 5.5)
				-- or "vanilla" (a built tram line BHP did not make by its own
				-- way: the game's, spec 3.3)
				route = model.ownWays(m, g) and "bhp" or "vanilla",
				-- whose order the lines follow: "hand" the group's own (the
				-- line's since its build or the opening, or set by hand:
				-- orderKind tells them apart), the one built with (model's
				-- builtOrder), or the automatic one by road
				order = g.order ~= nil and "hand" or (built and "built" or "auto"),
				-- what the automatic order weighs the stops apart by: "bhp"
				-- (BHP's costs, spec 5.7 5), nil (the streets' metres)
				orderBy = info.orderBy,
				-- how a loop's automatic order was chosen (BHP-112,
				-- route.evalRecord): method all / twoOpt / angle, n, count,
				-- order, cost, dir (the way it runs: cw, or nearFirst when
				-- nearly on one line with one end clearly nearer the hub;
				-- farFirst: such a one turned for its cost),
				-- dirWhy (near, round, even, single: route.orient; cost: the
				-- other way round is clearly shorter), flat, top (the best orders and their rounds), pairs
				-- (each pair's cost, est: guessed), est, ways (a loop one
				-- way's: asked and back, its round the way route.orient set
				-- and the other, unit s or m; why when they were not
				-- compared). nil for an
				-- out-and-back and a fixed order (hand, built)
				orderEval = info.orderEval,
				-- where the last stop joined to the group's line went
				-- (BHP-115, the record route.insert's fields): each place and
				-- what it adds; nil when none was in this window
				insertEval = type(m.insertEval) == "table" and m.insertEval[g.id] or nil,
				graph = { mode = mode, throughCon = (model.GRAPH[mode] or {}).throughCon == true,
					edges = r and #r.graph.edges or 0, searches = r and r.searches or 0 },
				hubOff = info.hubOff == true, hubNoRoad = info.hubNoRoad == true, noWayLegs = info.noWayLegs or 0,
				-- the tram-only stops too far for their streets to be read
				tooFar = tooFar,
				-- the base game's search could be asked (the legs' source
				-- "vanilla" / "bus"), and whether a leg still waits for it
				vanilla = m.vanillaOn == true, pending = info.pending == true,
				-- the group's own first stop ("hub" in its stops), nil when
				-- it is the plan's hub
				start = g.start ~= nil and { group = hub.group, name = hub.name, x = r1(hub.x), y = r1(hub.y),
					stop = g.start.stop } or nil,
				snaps = snaps, lines = lines, streets = streets }
		end
	end
	local hub = townHub
	return { town = m.town, hub = { x = r1(hub.x), y = r1(hub.y), name = hub.name, group = hub.group,
		snap = hub.snap or roads.SNAP_HUB }, trackWant = okT and tr and tr.want or nil, groups = groups }
end

------------------------------------------------------------------------
-- one stop's range as the window counts it
------------------------------------------------------------------------

-- The buildings the window counts in a stop's range (coverage.reachedBy:
-- through its catchment areas), to set beside the game's own list
-- (catchmentAreaSystem.getStationCatchables of every station of the
-- group, spec 11.5). args.stop: the stop's id. Returns { stop, entity, x,
-- y, cx, cy, radius (the widest area's), areas ({x, y, r} each, as
-- counted), n, cap (every use), people (the homes' residents, their
-- capacity when not read: what the stop's label and the people beside the
-- tabs count, coverage.peopleIn), peopleBy ("residents" or "capacity"),
-- byCentre (of them, those
-- whose centre is in one of the circles), noBox (of them, those read
-- without a box), buildings (the entities, sorted), noEntity (of them,
-- those with no entity) }, or nil
-- and why.
function dump.reach(m, args)
	local s = planMod.stop(m.state, args and args.stop)
	if not s then return nil, "no stop " .. tostring(args and args.stop) .. " in the plan" end
	local cx, cy = coverage.at(s)
	local areas = coverage.areasOf(s) or {}
	local list = m.buildings or {}
	local ids, cap, people, byCentre, noBox, noEntity = {}, 0, 0, 0, 0, 0
	for _, i in ipairs(coverage.reachedBy(list, s)) do
		local b = list[i]
		cap = cap + (b.cap or 0)
		people = people + coverage.peopleIn(b)
		for _, a in ipairs(areas) do
			if (b.x - a.x) ^ 2 + (b.y - a.y) ^ 2 <= a.r * a.r then
				byCentre = byCentre + 1
				break
			end
		end
		if b.x0 == nil then noBox = noBox + 1 end
		if type(b.entity) == "number" then ids[#ids + 1] = b.entity else noEntity = noEntity + 1 end
	end
	table.sort(ids)
	local outAreas = {}
	for _, a in ipairs(areas) do outAreas[#outAreas + 1] = { x = r1(a.x), y = r1(a.y), r = a.r } end
	return { stop = s.id, entity = s.entity, x = r1(s.x), y = r1(s.y), cx = r1(cx), cy = r1(cy),
		radius = coverage.maxRadius(s), areas = outAreas,
		n = #ids + noEntity, cap = cap, people = people, peopleBy = m.peopleBy or "capacity", byCentre = byCentre, noBox = noBox, noEntity = noEntity, buildings = ids }
end

------------------------------------------------------------------------
-- what the cover share is made of (coverstat.lua)
------------------------------------------------------------------------

-- The open planner's town counted several ways (coverstat.measure), to
-- find which way of counting the cover matches the town: the plan's stops
-- (not excluded, still to place too: what the window's share counts), the
-- stops in the game now (phys, not excluded), and each placement option's
-- stops; per use, per distance band from the centre; the buildings not
-- reached; and what the game says of the town (read.townFigures). Worked
-- out only when asked; reads m only (the plan, the options and the window
-- stay as they are). args: list, bands, sort, set (coverstat.measure's
-- list, bands, sort, missedOf).
function dump.coverstat(m, args)
	args = args or {}
	local plan, now = {}, {}
	for _, s in ipairs(m.state and m.state.stops or {}) do
		if not s.excluded then
			plan[#plan + 1] = s
			if s.phys then now[#now + 1] = s end
		end
	end
	local options = {}
	local base = m.options and #m.options > 0 and model.optionBase(m) or nil
	for i, o in ipairs(m.options or {}) do
		options[i] = { target = o.target, newCount = o.newCount, share = o.share,
			stops = model.optionStops(m, i, base) or {} }
	end
	local okF, game = pcall(read.townFigures, m.town)
	if not okF then game = { why = { all = tostring(game) } } end
	local out = coverstat.measure(m.buildings or {}, { plan = plan, now = now }, options, game.centre,
		{ list = args.list, bands = args.bands, sort = args.sort, missedOf = args.set })
	out.town, out.name = m.town, m.snap and m.snap.name or nil
	-- how the people (byUse's people, hitPeople) were counted: the homes'
	-- residents, or their capacity when those were not read (peopleWhy);
	-- peopleMs the read's ms at open
	out.peopleBy, out.peopleWhy, out.peopleMs = m.peopleBy or "capacity", m.peopleWhy, m.peopleMs
	-- the share the window shows, to set beside sets.plan.rates[windowRate]
	-- (out.windowRate, coverage.RATE: "count" since spec 11.16)
	out.windowShare = model.coverageShare(m)
	local byUse = out.sets.plan.byUse
	out.game = { population = game.population, landUse = game.landUse, usage = game.usage, why = game.why,
		-- the window's buildings' capacity per use, beside the game's
		read = { R = byUse.R.cap, C = byUse.C.cap, I = byUse.I.cap } }
	return out
end

return dump
