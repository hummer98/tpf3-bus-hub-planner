-- Bus Hub Planner: where a stop placed by hand goes (pure Lua): the street
-- under the mouse, the place along it, why a place is refused and how many
-- people it reaches. The placement options keep to the streets' middles; a
-- hand stop takes the place the player points at, so it needs the street's
-- own curve and a share along it (param, 0 at node0, 1 at node1: the game's
-- EdgeObject.param). No game API here: the game is asked once, on the click
-- (game_build.canPlaceAt).
local geometry = require "hummer_bus_hub_planner::/gui/bus_hub_planner/geometry.lua"
local coverage = require "hummer_bus_hub_planner::/gui/bus_hub_planner/coverage.lua"

local hand = {}

-- how far from a street the mouse may be, screen pixels (provisional)
hand.REACH_PX = 40
-- a stop keeps this far from its street's ends, metres (provisional): the
-- game refused one 8.8 m from the end of an 88 m street and took one at
-- 10.6 m
hand.END_M = 12
-- a street shorter than this takes no stop, as the options' candidates
hand.MIN_STREET = 30
-- closer to another stop than this is refused (provisional): what the
-- player may choose, not the options' own spacing
hand.SPACING = 20
-- a stop placed by hand this close to a place the player took a stop off
-- makes the options forget that place
hand.FORGET_M = 30
-- a street's curve in this many pieces
hand.PIECES = 16

local function finite(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function whole(e)
	return type(e) == "table" and finite(e.x0) and finite(e.y0) and finite(e.x1) and finite(e.y1)
end

-- The street's tangents (read.streets' tx0, ty0, tx1, ty1), or nil for one
-- without them (a straight line between its ends then).
local function tangents(e)
	if finite(e.tx0) and finite(e.ty0) and finite(e.tx1) and finite(e.ty1) then return e.tx0, e.ty0, e.tx1, e.ty1 end
	return nil
end

-- The point at share t of street e: on the cubic curve of its ends and
-- tangents, as the game's street runs, not on the straight line between
-- the ends (on a curved street that line is metres off).
function hand.pointAt(e, t)
	if not whole(e) or not finite(t) then return nil end
	local ax, ay, bx, by = tangents(e)
	if not ax then return e.x0 + (e.x1 - e.x0) * t, e.y0 + (e.y1 - e.y0) * t end
	local t2, t3 = t * t, t * t * t
	local h00, h10, h01, h11 = 2 * t3 - 3 * t2 + 1, t3 - 2 * t2 + t, -2 * t3 + 3 * t2, t3 - t2
	return h00 * e.x0 + h10 * ax + h01 * e.x1 + h11 * bx, h00 * e.y0 + h10 * ay + h01 * e.y1 + h11 * by
end

-- The street's way at share t (any length), for the stop's rectangles.
function hand.wayAt(e, t)
	if not whole(e) then return nil end
	local x0, y0 = hand.pointAt(e, math.max(0, t - 0.01))
	local x1, y1 = hand.pointAt(e, math.min(1, t + 0.01))
	if not (x0 and x1) then return nil end
	return x1 - x0, y1 - y0
end

-- How far the curve can be off the straight line between the ends: the most
-- of either tangent's weight is 4/27, taken from what each differs from the
-- line itself.
local function bulge(e)
	local ax, ay, bx, by = tangents(e)
	if not ax then return 0 end
	local cx, cy = e.x1 - e.x0, e.y1 - e.y0
	return 4 / 27 * (math.sqrt((ax - cx) ^ 2 + (ay - cy) ^ 2) + math.sqrt((bx - cx) ^ 2 + (by - cy) ^ 2))
end

-- The street as points with the metres run: { {x, y, s, t} }, straight
-- between them, and its length. A straight street needs its ends only.
local function trail(e)
	local n = bulge(e) > 0.01 and hand.PIECES or 1
	local out, s = {}, 0
	for i = 0, n do
		local x, y = hand.pointAt(e, i / n)
		local p = out[#out]
		if p then s = s + math.sqrt((x - p.x) ^ 2 + (y - p.y) ^ 2) end
		out[#out + 1] = { x = x, y = y, s = s, t = i / n }
	end
	return out, s
end

function hand.lengthOf(e)
	if not whole(e) then return 0 end
	local _, L = trail(e)
	return L
end

-- The share t of the street where s metres are run
local function shareAt(pts, s)
	for i = 2, #pts do
		local a, b = pts[i - 1], pts[i]
		if s <= b.s or i == #pts then
			local d = b.s - a.s
			local f = d > 0 and math.max(0, math.min(1, (s - a.s) / d)) or 0
			return a.t + (b.t - a.t) * f
		end
	end
	return 0
end

-- The point of street e nearest to (x, y): { d (metres off), s (metres run
-- from node0), length, param, x, y }; nil for a street not whole.
-- margin: kept this far from both ends (hand.END_M), nil 0.
function hand.foot(e, x, y, margin)
	if not whole(e) or not (finite(x) and finite(y)) then return nil end
	local pts, L = trail(e)
	local best, bs = math.huge, 0
	for i = 2, #pts do
		local a, b = pts[i - 1], pts[i]
		local dx, dy = b.x - a.x, b.y - a.y
		local L2 = dx * dx + dy * dy
		local f = L2 > 0 and math.max(0, math.min(1, ((x - a.x) * dx + (y - a.y) * dy) / L2)) or 0
		local d = math.sqrt((a.x + dx * f - x) ^ 2 + (a.y + dy * f - y) ^ 2)
		if d < best then best, bs = d, a.s + (b.s - a.s) * f end
	end
	local k = math.min(margin or 0, L / 2)
	local s = math.max(k, math.min(L - k, bs))
	local t = shareAt(pts, s)
	local px, py = hand.pointAt(e, t)
	return { d = best, s = s, length = L, param = t, x = px, y = py }
end

-- How far (x, y) is from street e: from its curve, or from the straight
-- line between its ends where that is nearer (the options' places are on
-- that line, the map draws it).
function hand.distTo(e, x, y)
	if not whole(e) or not (finite(x) and finite(y)) then return math.huge end
	local d = geometry.pointSegDist(x, y, e.x0, e.y0, e.x1, e.y1)
	if d == 0 or bulge(e) <= 0.01 then return d end
	local f = hand.foot(e, x, y)
	return math.min(d, f and f.d or math.huge)
end

-- The street nearest to (x, y) within reach metres, any street a stop could
-- be asked for: the refused ones too, so the mouse is told why. Returns
-- the street and its foot (hand.foot with END_M), or nil.
function hand.nearest(streets, x, y, reach)
	local best, bestD = nil, reach
	for _, e in ipairs(type(streets) == "table" and streets or {}) do
		if whole(e) then
			-- the straight line first: the curve only where it can be nearer
			local d = geometry.pointSegDist(x, y, e.x0, e.y0, e.x1, e.y1)
			local off = bulge(e)
			if d - off <= bestD then
				if off > 0.01 then d = hand.foot(e, x, y).d end
				if d <= bestD and (best == nil or d < bestD) then best, bestD = e, d end
			end
		end
	end
	if not best then return nil end
	return best, hand.foot(best, x, y, hand.END_M)
end

-- Where a hand stop s ({ x, y, edge, param }) is on the streets as they are
-- read now: its own street while that is still at its place, else the
-- nearest within near metres (a street laid again is a new edge), its share
-- taken anew. Returns the street and the share, or nil.
function hand.resolve(streets, s, near, byId)
	if type(s) ~= "table" or not (finite(s.x) and finite(s.y)) then return nil end
	local own = nil
	if byId then
		own = s.edge ~= nil and byId[s.edge] or nil
	else
		for _, e in ipairs(streets or {}) do
			if e.id ~= nil and e.id == s.edge then own = e end
		end
	end
	if own and finite(s.param) then
		-- the same id at the same place: the share as chosen
		local x, y = hand.pointAt(own, s.param)
		if x and math.sqrt((x - s.x) ^ 2 + (y - s.y) ^ 2) <= near then return own, s.param end
	end
	local best, bestD = nil, near
	for _, e in ipairs(type(streets) == "table" and streets or {}) do
		local d = hand.distTo(e, s.x, s.y)
		if d <= bestD and (best == nil or d < bestD) then best, bestD = e, d end
	end
	if not best then return nil end
	return best, hand.foot(best, s.x, s.y, hand.END_M).param
end

-- Whether the street itself can take a stop, but for one already on it: the
-- options' own rule (free, not one read round a hub past the town,
-- hubArea) and what they do not look at (no road for a bus).
-- nil, or "street".
function hand.streetWhy(e, length)
	if e.hubArea or e.con or e.road == false then return "street" end
	-- (a waypoint or a signal is no stop, and leaves no room for one)
	if e.objects == "other" or (not e.free and not e.objects) then return "street" end
	if (length or 0) < hand.MIN_STREET then return "street" end
	return nil
end

-- The drawing of where the stop would go (map px): its two platforms bigger
-- than a planned stop's (geometry.STOP_RECT), a white edge round them; grey
-- with no edge where it cannot go
hand.RECT = { length = 13, width = 4.5, off = 4.5, border = 1 }
hand.BAD_RGB = { 0.502, 0.502, 0.502 }

-- Where the label beside a place at map px (px, py) goes, w x h: right of
-- it, or left in the map's right third; its top up beside the range (R map
-- px). nil when it is larger than the map (geometry.boxAt).
function hand.labelAt(px, py, R, w, h)
	local side = R * 0.35 + 12
	local left = px > geometry.WIDTH * 2 / 3 and px - side - w or px + side
	return geometry.boxAt(left, math.max(4, py - R * 0.9), w, h)
end

-- Why no stop goes at foot f of street e: "taken" (a stop on the street or
-- one planned there), "near" (another stop within SPACING), "street"; nil
-- when it can.
--   taken: { [edge id] = true } the streets of the stops that count
--   stops: { {x, y} } the stops that count for the distance
--   vacant: { [edge id] = ... } the streets whose stops all go (deleted,
--     moved away or held): what is on them is not in the way
-- The stop held, and the planned ones excluded, are left out of both by the
-- caller, so a stop can be moved along its own street.
function hand.why(e, f, taken, stops, vacant)
	if hand.streetWhy(e, f.length) then return "street" end
	if (e.objects and not (vacant and vacant[e.id])) or (taken and taken[e.id]) then return "taken" end
	for _, s in ipairs(stops or {}) do
		if finite(s.x) and finite(s.y) and (s.x - f.x) ^ 2 + (s.y - f.y) ^ 2 < hand.SPACING * hand.SPACING then
			return "near"
		end
	end
	return nil
end

-- The people a stop at p would reach (coverage.numbersOfStopOn's two
-- numbers), and those of them no other stop reaches: { cap, visit, newCap,
-- newVisit }; visit and newVisit nil when one of those buildings was not
-- read, as coverage.visitorsOfStop. hits: coverage.hitSet of the other stops.
function hand.people(grid, buildings, hits, p)
	local out = { cap = 0, visit = 0, newCap = 0, newVisit = 0 }
	for _, i in ipairs(coverage.reachedOn(grid, buildings, p)) do
		local b = buildings[i]
		local home = coverage.peopleIn(b)
		local fresh = not (hits and hits[i])
		out.cap = out.cap + home
		if fresh then out.newCap = out.newCap + home end
		if coverage.isVisited(b) then
			local come = finite(b.visitors) and b.visitors or nil
			out.visit = out.visit and come and out.visit + come
			if fresh then out.newVisit = out.newVisit and come and out.newVisit + come end
		end
	end
	return out
end

return hand
