-- Bus Hub Planner: the tram track of a plan (pure Lua).
--
-- A tram group's lines need track on every street they run along. The
-- window keeps those streets as the track to lay (the reservation): it is
-- worked out again whenever the plan changes, and nothing goes to the game
-- until the build lays it, one street after the other (game_build.lua).
--
-- A street's track, as game_read reads it from the lanes: "none", "plain"
-- (TRAM on a driving lane of each direction) or "electric" (also
-- ELECTRIC_TRAM). The track wanted follows the year: no catenary before
-- 1910 (the base game's tram track tool offers it from then on,
-- tram_track_tool.res.lua, param_util.tramCatenaryYearFrom), catenary from
-- then on.
local track = {}

track.ELECTRIC_FROM = 1910

local RANK = { none = 0, plain = 1, electric = 2 }

-- The track wanted in a year.
function track.want(year)
	if type(year) == "number" and year >= track.ELECTRIC_FROM then return "electric" end
	return "plain"
end

-- Whether a street's track (have) is enough for the track wanted: electric
-- track takes a horse tram too.
function track.satisfies(have, want)
	return (RANK[have] or 0) >= (RANK[want] or 1)
end

-- A key for a street by its two end nodes, the same both ways round. A
-- street laid again (a stop placed on it, its track laid) is a new edge
-- entity between the same two nodes, so the window keeps what failed by
-- this key, not by the edge id.
function track.pairKey(n0, n1)
	local a, b = tostring(n0), tostring(n1)
	if a > b then a, b = b, a end
	return a .. ":" .. b
end

-- The streets of the ways, once each, in the order the ways take them.
--   ways: lists of edge ids (each a leg of a line, in its order)
--   byId: edge id -> street ({id, node0, node1, x0, y0, x1, y1, track})
--   want: track.want's answer
-- Returns { lay = streets that need track, laid = streets that have enough }.
-- An id byId does not know (a street the window did not read) is left out,
-- and so is a construction's street (con: a station's or a depot's own
-- piece; laying track there re-lays it without the construction's frozen
-- node and the game asserts, BHP-12 [計測]).
function track.reserve(ways, byId, want)
	local out = { lay = {}, laid = {} }
	local seen = {}
	for _, way in ipairs(type(ways) == "table" and ways or {}) do
		for _, id in ipairs(type(way) == "table" and way or {}) do
			local e = byId and byId[id]
			if e and e.con ~= true and not seen[id] then
				seen[id] = true
				if track.satisfies(e.track or "none", want) then
					out.laid[#out.laid + 1] = e
				else
					out.lay[#out.lay + 1] = e
				end
			end
		end
	end
	return out
end

------------------------------------------------------------------------
-- the lanes of a street (plain data: { {forward = bool, set = {[mode] = true}} })
------------------------------------------------------------------------

-- The modes' values (api.type.enum.TransportMode, read by game_build): what
-- the lane functions need. Defaults: the values Town Transit Planner and the
-- stubs use.
track.MODES = { BUS = 2, CAR = 3, TRUCK = 4, TRAM = 5, ELECTRIC_TRAM = 6 }

local function driving(set, M)
	return set[M.BUS] or set[M.CAR] or set[M.TRUCK] or set[M.TRAM] or set[M.ELECTRIC_TRAM] or false
end

-- The track of each direction of a street from its lanes: for the forward
-- lanes and the backward ones, "none", "plain" or "electric" (the best
-- lane of that direction), or nil when the street has no driving lane that
-- way (a one-way street).
function track.directions(lanes, M)
	M = M or track.MODES
	local best = {}
	for _, l in ipairs(lanes or {}) do
		local set = l.set or {}
		if driving(set, M) then
			local d = l.forward == true and "fwd" or "back"
			local kind = "none"
			if set[M.TRAM] and set[M.ELECTRIC_TRAM] then kind = "electric" elseif set[M.TRAM] then kind = "plain" end
			if not best[d] or RANK[kind] > RANK[best[d]] then best[d] = kind end
		end
	end
	return best.fwd, best.back
end

-- The street's track: the poorer of its two directions (a street with
-- track one way only has none for a tram that runs both ways), "none"
-- when it has no driving lane at all.
function track.kindOf(lanes, M)
	local f, b = track.directions(lanes, M)
	if not f and not b then return "none" end
	if not f then return b end
	if not b then return f end
	return RANK[f] <= RANK[b] and f or b
end

-- Whether a street's traffic runs on the left, from the order of its lanes
-- alone (a mod changes the lanes over; the game has no setting to read):
-- true when every forward lane is left of every backward one, false for any
-- other two-way street (as with traffic on the right), nil when the lanes
-- cannot tell (a one-way street, a footpath).
function track.trafficLeft(lanes, M)
	M = M or track.MODES
	local lastFwd, firstBack = nil, nil
	for i, l in ipairs(lanes or {}) do
		if driving(l.set or {}, M) then
			if l.forward == true then lastFwd = i else firstBack = firstBack or i end
		end
	end
	if not lastFwd or not firstBack then return nil end
	return lastFwd < firstBack
end

-- The side a town drives on, for its one-way streets, whose own lanes do
-- not tell: true (left) when most of its two-way streets do (streets as
-- game_read.streets has them: left, track.trafficLeft's answer), else false.
function track.townLeft(streets)
	local n = 0
	for _, e in ipairs(type(streets) == "table" and streets or {}) do
		local left = type(e) == "table" and e.left
		if left == true then n = n + 1 elseif type(e) == "table" and left == false then n = n - 1 end
	end
	return n > 0
end

-- Where track goes on each side of a street. Looking from node0 to node1,
-- laneConfigs run from the left kerb to the right one; with traffic on
-- the right the backward lanes are the low indices and the forward ones
-- the high ones, with traffic on the left the other way round
-- (track.trafficLeft; left: the town's side, for a one-way street).
-- Walking inwards from each kerb, a side notes:
--   kerb  the first lane cars use (where new track goes)
--   rail  the first lane with TRAM (track the side has already)
--   wire  the first lane with TRAM and ELECTRIC_TRAM
-- A side without a lane cars use is absent (a one-way street has one
-- side, a footpath none).
local function sides(lanes, M, left)
	lanes = lanes or {}
	local found = {}
	local function walk(name, forward, first, last, step)
		local s = nil
		for i = first, last, step do
			local l = lanes[i]
			local set = l.set or {}
			if (l.forward == true) == forward and driving(set, M) then
				s = s or {}
				s.kerb = s.kerb or i
				if set[M.TRAM] then
					s.rail = s.rail or i
					if set[M.ELECTRIC_TRAM] then s.wire = s.wire or i end
				end
			end
		end
		found[name] = s
	end
	local own = track.trafficLeft(lanes, M)
	if own ~= nil then left = own end
	if left == true then
		walk("fwd", true, 1, #lanes, 1)
		walk("back", false, #lanes, 1, -1)
	else
		walk("fwd", true, #lanes, 1, -1)
		walk("back", false, 1, #lanes, 1)
	end
	return found
end

-- The kerb lane of each side: { fwd = index or nil, back = index or nil }.
-- left: as sides.
function track.kerbLanes(lanes, M, left)
	local s = sides(lanes, M or track.MODES, left)
	return { fwd = s.fwd and s.fwd.kerb, back = s.back and s.back.kerb }
end

local function copy(set)
	local c = {}
	for k, v in pairs(set or {}) do if v then c[k] = true end end
	return c
end

-- The lanes' modes once each side has the track wanted (both sides). A
-- side that has it is left alone; a side with
-- plain track where electric is wanted gets the catenary on that lane;
-- any other side gets TRAM (and ELECTRIC_TRAM when wanted) on its kerb
-- lane, so no side ends up with two tram lanes. The lanes read are not
-- changed. left: the side the town drives on (track.townLeft), asked for a
-- one-way street only. Returns one mode set per lane and the number of
-- sides changed, or nil and "nolane" when the street has no lane cars use.
function track.laneWants(lanes, want, M, left)
	M = M or track.MODES
	local out = {}
	for i, l in ipairs(lanes or {}) do out[i] = copy(l.set) end
	local s = sides(lanes, M, left)
	if not s.fwd and not s.back then return nil, "nolane" end
	local electric = want == "electric"
	local changed = 0
	for _, side in pairs(s) do
		local has = electric and side.wire or (not electric and side.rail)
		if not has then
			local at = side.rail or side.kerb
			out[at][M.TRAM] = true
			if electric then out[at][M.ELECTRIC_TRAM] = true end
			changed = changed + 1
		end
	end
	return out, changed
end

-- A street's tram lanes where it meets a node, in the numbering of a lane
-- connection (type.d.tl LaneConnection: from 0, left to right looking from
-- the node along the street). atNode0: the node is the street's node0.
-- Returns arrive, leave: the slot of the tram lane coming into the node
-- and of the one going away from it; nil when there is none, false when
-- there are two or more (which one a tram takes is not known).
function track.tramEnds(lanes, atNode0, M)
	M = M or track.MODES
	lanes = lanes or {}
	local n = #lanes
	local ends = {}
	for i, l in ipairs(lanes) do
		if (l.set or {})[M.TRAM] then
			-- seen from node0 a forward lane goes away; from node1 it comes in
			local away = (l.forward == true) == (atNode0 == true)
			local slot = atNode0 and i - 1 or n - i
			local key = away and "leave" or "arrive"
			if ends[key] == nil then ends[key] = slot else ends[key] = false end
		end
	end
	return ends.arrive, ends.leave
end

-- The tram's ways through one node between the street just laid (piece)
-- and each other street there (others), in both directions, as lane
-- connections: { {segment0, lane0, segment1, lane1, withRoad} }.
-- A way is made where one street has a tram lane coming in and the other
-- one going out. The second value counts the ways skipped because a street
-- has two tram lanes one way.
--   piece, others[i]: { entity, lanes, atNode0 }
--
-- Each way also says withRoad: the flag the lane connection made for it
-- gets (game_build's tramOnly). The game makes no transport-network edge
-- inside the node for a connection with withRoad false: a tram-only
-- connection laid that way stayed without edges and the tram line had no
-- way (node 12452), while the game's own join of a
-- street to tram_new (node 12446) is withRoad true and withTram true and
-- gets edges for TRAM and ELECTRIC_TRAM only. So withRoad is true where
-- one of the two lanes carries no road vehicle (BUS, CAR, TRUCK, the
-- only road ones among TransportMode's 16, type.d.tl; tram_new):
-- the edges follow the modes both lanes share, so no car gets onto the
-- track-only street. Where both lanes carry road vehicles it stays false:
-- the street type's config has no connection there, so a turn the game
-- does not give cars, and withRoad true would open it to them.
local function roadLane(lanes, atNode0, slot, M)
	lanes = lanes or {}
	local i = atNode0 and slot + 1 or #lanes - slot
	local set = (lanes[i] or {}).set or {}
	return (set[M.BUS] or set[M.CAR] or set[M.TRUCK]) and true or false
end

function track.tramJoins(piece, others, M)
	M = M or track.MODES
	local joins, unsure = {}, 0
	local pIn, pOut = track.tramEnds(piece.lanes, piece.atNode0, M)
	local function join(fromS, fromSlot, toS, toSlot)
		if fromSlot == false or toSlot == false then
			if fromSlot ~= nil and toSlot ~= nil then unsure = unsure + 1 end
			return
		end
		if fromSlot and toSlot then
			local cars = roadLane(fromS.lanes, fromS.atNode0, fromSlot, M)
				and roadLane(toS.lanes, toS.atNode0, toSlot, M)
			joins[#joins + 1] = { segment0 = fromS.entity, lane0 = fromSlot, segment1 = toS.entity, lane1 = toSlot,
				withRoad = not cars }
		end
	end
	for _, o in ipairs(others or {}) do
		if o.entity ~= piece.entity then
			local oIn, oOut = track.tramEnds(o.lanes, o.atNode0, M)
			join(piece, pIn, o, oOut)
			join(o, oIn, piece, pOut)
		end
	end
	return joins, unsure
end

------------------------------------------------------------------------
-- the trams to buy
------------------------------------------------------------------------

-- The trams the planner can buy in a year, the most seats first, then the
-- newest, from the models as game_read reads them (with no tram running in
-- the game the quietest of them is bought: consist.quietest, spec 11.59):
--   { id, name, capacity, from, to, tram, engines, horse, electricOnly, onRoad, topSpeed, noise }
-- tram: the carrier is TRAM; engines: how many engines (0 for a trailer,
-- which cannot run alone); horse: an engine is a horse; electricOnly: it
-- runs on ELECTRIC_TRAM alone (needs the catenary); onRoad: false when it
-- runs on its own track only, not on a street's tram lane (a monorail mod
-- with carrier TRAM), nil when unknown.
-- A model is taken when it is a tram with seats and an engine, runs on the
-- street (onRoad not false: the planner lays tram lanes on streets), on sale
-- that year (from <= year < to; 0 = no limit), and fits the track the
-- planner lays then: before 1910 (no catenary) only
-- a horse tram (in the 1900s one horse car), from
-- 1910 any, the electric ones too.
function track.tramChoices(models, year)
	year = type(year) == "number" and year or 0
	local electric = track.want(year) == "electric"
	local out = {}
	for _, v in ipairs(type(models) == "table" and models or {}) do
		local from, to = v.from or 0, v.to or 0
		local onSale = (from == 0 or from <= year) and (to == 0 or to > year)
		local fits = electric or (v.horse == true and v.electricOnly ~= true)
		if v.tram == true and v.onRoad ~= false and (v.capacity or 0) > 0 and (v.engines or 0) > 0 and onSale and fits then
			out[#out + 1] = v
		end
	end
	table.sort(out, function(a, b)
		if a.capacity ~= b.capacity then return a.capacity > b.capacity end
		if (a.from or 0) ~= (b.from or 0) then return (a.from or 0) > (b.from or 0) end
		return (a.id or 0) < (b.id or 0)
	end)
	return out
end

-- The tram to buy from the choices (track.tramChoices' order): the first,
-- or, when the group's streets lack the catenary (wired false: track laid
-- before 1910, or electrifying failed), the first that runs without it.
-- nil when none does.
function track.pickTram(trams, wired)
	for _, v in ipairs(type(trams) == "table" and trams or {}) do
		if wired or v.electricOnly ~= true then return v end
	end
	return nil
end

return track
